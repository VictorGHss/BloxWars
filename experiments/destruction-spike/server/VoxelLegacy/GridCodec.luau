--!strict

local Types = require(script.Parent:WaitForChild("Types"))

type ChunkKey = Types.ChunkKey
type CellId = Types.CellId
type ChunkData = Types.ChunkData
type MemberData = Types.MemberData

local CHUNK_SIZE = 16
local QUANT_SCALE = 16
local OCCUPANCY_BYTES = 512 -- 16 * 16 * 16 = 4096 bits = 512 bytes

local GridCodec = {}

GridCodec.CHUNK_SIZE = CHUNK_SIZE
GridCodec.QUANT_SCALE = QUANT_SCALE
GridCodec.OCCUPANCY_BYTES = OCCUPANCY_BYTES

function GridCodec.QuantizeNumber(value: number): number
	return math.round(value * QUANT_SCALE) / QUANT_SCALE
end

function GridCodec.QuantizeVector3(vec: Vector3): Vector3
	return Vector3.new(
		GridCodec.QuantizeNumber(vec.X),
		GridCodec.QuantizeNumber(vec.Y),
		GridCodec.QuantizeNumber(vec.Z)
	)
end

-- Converte um ponto do mundo para coordenadas semiabertas [0..Extents] no espaço do membro.
function GridCodec.WorldPointToMemberLocal(
	originCFrame: CFrame,
	extents: Vector3,
	worldPoint: Vector3
): Vector3
	local localCentered = originCFrame:PointToObjectSpace(worldPoint)
	return GridCodec.QuantizeVector3(localCentered + extents * 0.5)
end

function GridCodec.MemberLocalToWorldPoint(
	originCFrame: CFrame,
	extents: Vector3,
	localPoint: Vector3
): Vector3
	return originCFrame:PointToWorldSpace(localPoint - extents * 0.5)
end

function GridCodec.WorldVectorToMemberLocal(originCFrame: CFrame, worldVec: Vector3): Vector3
	return GridCodec.QuantizeVector3(originCFrame:VectorToObjectSpace(worldVec))
end

function GridCodec.MakeChunkKey(chunkX: number, chunkY: number, chunkZ: number): ChunkKey
	return string.format("%d_%d_%d", chunkX, chunkY, chunkZ)
end

function GridCodec.LocalCellIndex(localX: number, localY: number, localZ: number): number
	return localX + localY * CHUNK_SIZE + localZ * CHUNK_SIZE * CHUNK_SIZE
end

function GridCodec.CreateMemberChunks(
	gridX: number,
	gridY: number,
	gridZ: number
): { [ChunkKey]: ChunkData }
	local chunks: { [ChunkKey]: ChunkData } = {}
	local numCX = math.max(1, math.ceil(gridX / CHUNK_SIZE))
	local numCY = math.max(1, math.ceil(gridY / CHUNK_SIZE))
	local numCZ = math.max(1, math.ceil(gridZ / CHUNK_SIZE))

	for cz = 0, numCZ - 1 do
		local sizeZ = math.min(CHUNK_SIZE, gridZ - cz * CHUNK_SIZE)
		for cy = 0, numCY - 1 do
			local sizeY = math.min(CHUNK_SIZE, gridY - cy * CHUNK_SIZE)
			for cx = 0, numCX - 1 do
				local sizeX = math.min(CHUNK_SIZE, gridX - cx * CHUNK_SIZE)
				local key = GridCodec.MakeChunkKey(cx, cy, cz)
				chunks[key] = {
					Key = key,
					ChunkX = cx,
					ChunkY = cy,
					ChunkZ = cz,
					SizeX = sizeX,
					SizeY = sizeY,
					SizeZ = sizeZ,
					State = "Intact",
					SolidCount = sizeX * sizeY * sizeZ,
					Occupancy = nil,
					Health = nil,
					Revision = 0,
					Dirty = false,
				}
			end
		end
	end

	return chunks
end

local function setOccupancyBit(occ: buffer, index: number, solid: boolean)
	local byteIndex = bit32.rshift(index, 3)
	local bitMask = bit32.lshift(1, bit32.band(index, 7))
	local current = buffer.readu8(occ, byteIndex)
	if solid then
		buffer.writeu8(occ, byteIndex, bit32.bor(current, bitMask))
	else
		buffer.writeu8(occ, byteIndex, bit32.band(current, bit32.bnot(bitMask)))
	end
end

local function readOccupancyBit(occ: buffer, index: number): boolean
	local byteIndex = bit32.rshift(index, 3)
	local bitMask = bit32.lshift(1, bit32.band(index, 7))
	return bit32.band(buffer.readu8(occ, byteIndex), bitMask) ~= 0
end

function GridCodec.EnsureMixedBuffers(chunk: ChunkData, maxCellHP: number)
	if chunk.State == "Mixed" and chunk.Occupancy ~= nil and chunk.Health ~= nil then
		return
	end

	local occ = buffer.create(OCCUPANCY_BYTES)
	local hpBuf = buffer.create(CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE)
	local clampedHP = math.clamp(math.floor(maxCellHP), 1, 255)

	if chunk.State == "Intact" then
		for lz = 0, chunk.SizeZ - 1 do
			for ly = 0, chunk.SizeY - 1 do
				for lx = 0, chunk.SizeX - 1 do
					local idx = GridCodec.LocalCellIndex(lx, ly, lz)
					setOccupancyBit(occ, idx, true)
					buffer.writeu8(hpBuf, idx, clampedHP)
				end
			end
		end
	end

	chunk.Occupancy = occ
	chunk.Health = hpBuf
	chunk.State = "Mixed"
end

function GridCodec.IsCellSolid(chunk: ChunkData, lx: number, ly: number, lz: number): boolean
	if
		lx < 0
		or lx >= chunk.SizeX
		or ly < 0
		or ly >= chunk.SizeY
		or lz < 0
		or lz >= chunk.SizeZ
	then
		return false
	end
	if chunk.State == "Intact" then
		return true
	elseif chunk.State == "Empty" then
		return false
	end
	local occ = chunk.Occupancy
	if occ == nil then
		return false
	end
	return readOccupancyBit(occ, GridCodec.LocalCellIndex(lx, ly, lz))
end

function GridCodec.GetCellHP(
	chunk: ChunkData,
	lx: number,
	ly: number,
	lz: number,
	maxCellHP: number
): number
	if not GridCodec.IsCellSolid(chunk, lx, ly, lz) then
		return 0
	end
	if chunk.State == "Intact" then
		return math.clamp(math.floor(maxCellHP), 1, 255)
	end
	local hpBuf = chunk.Health
	if hpBuf == nil then
		return 0
	end
	return buffer.readu8(hpBuf, GridCodec.LocalCellIndex(lx, ly, lz))
end

function GridCodec.ApplyCellDamage(
	chunk: ChunkData,
	lx: number,
	ly: number,
	lz: number,
	damage: number,
	maxCellHP: number
): (boolean, boolean)
	if chunk.State == "Empty" then
		return false, false
	end
	if
		lx < 0
		or lx >= chunk.SizeX
		or ly < 0
		or ly >= chunk.SizeY
		or lz < 0
		or lz >= chunk.SizeZ
	then
		return false, false
	end
	local intDamage = math.max(1, math.floor(damage + 0.5))
	if not GridCodec.IsCellSolid(chunk, lx, ly, lz) then
		return false, false
	end

	GridCodec.EnsureMixedBuffers(chunk, maxCellHP)
	local occ = chunk.Occupancy :: buffer
	local hpBuf = chunk.Health :: buffer
	local idx = GridCodec.LocalCellIndex(lx, ly, lz)
	local currentHP = buffer.readu8(hpBuf, idx)
	local nextHP = currentHP - intDamage

	if nextHP <= 0 then
		buffer.writeu8(hpBuf, idx, 0)
		setOccupancyBit(occ, idx, false)
		chunk.SolidCount = math.max(0, chunk.SolidCount - 1)
		chunk.Revision += 1
		chunk.Dirty = true
		if chunk.SolidCount == 0 then
			chunk.State = "Empty"
			chunk.Occupancy = nil
			chunk.Health = nil
		end
		return true, true
	end

	buffer.writeu8(hpBuf, idx, nextHP)
	return true, false
end

function GridCodec.ForceClearCell(
	chunk: ChunkData,
	lx: number,
	ly: number,
	lz: number,
	maxCellHP: number
): boolean
	local _, removed =
		GridCodec.ApplyCellDamage(chunk, lx, ly, lz, math.max(255, maxCellHP), maxCellHP)
	return removed
end

function GridCodec.IsMemberCellSolid(
	member: MemberData,
	gx: number,
	gy: number,
	gz: number
): boolean
	if
		gx < 0
		or gx >= member.GridX
		or gy < 0
		or gy >= member.GridY
		or gz < 0
		or gz >= member.GridZ
	then
		return false
	end
	local cx = math.floor(gx / CHUNK_SIZE)
	local cy = math.floor(gy / CHUNK_SIZE)
	local cz = math.floor(gz / CHUNK_SIZE)
	local chunk = member.Chunks[GridCodec.MakeChunkKey(cx, cy, cz)]
	if chunk == nil then
		return false
	end
	return GridCodec.IsCellSolid(
		chunk,
		gx - cx * CHUNK_SIZE,
		gy - cy * CHUNK_SIZE,
		gz - cz * CHUNK_SIZE
	)
end

function GridCodec.PackCellId(member: MemberData, gx: number, gy: number, gz: number): CellId
	return gx + gy * member.GridX + gz * member.GridX * member.GridY
end

function GridCodec.UnpackCellId(member: MemberData, cellId: CellId): (number, number, number)
	local gx = cellId % member.GridX
	local gy = math.floor(cellId / member.GridX) % member.GridY
	local gz = math.floor(cellId / (member.GridX * member.GridY))
	return gx, gy, gz
end

-- Retorna (localCenterCentered, size) da célula recortada na borda real de member.Extents.
function GridCodec.GetCellLocalBounds(
	member: MemberData,
	gx: number,
	gy: number,
	gz: number
): (Vector3, Vector3)
	local minX = gx * member.CellPitch.X
	local minY = gy * member.CellPitch.Y
	local minZ = gz * member.CellPitch.Z
	local maxX = math.min(member.Extents.X, minX + member.CellPitch.X)
	local maxY = math.min(member.Extents.Y, minY + member.CellPitch.Y)
	local maxZ = math.min(member.Extents.Z, minZ + member.CellPitch.Z)

	local size = Vector3.new(maxX - minX, maxY - minY, maxZ - minZ)
	local center = Vector3.new(minX + maxX, minY + maxY, minZ + maxZ) * 0.5 - member.Extents * 0.5
	return center, size
end

return table.freeze(GridCodec)
