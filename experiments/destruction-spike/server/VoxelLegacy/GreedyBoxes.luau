--!strict

local Carve = require(script.Parent:WaitForChild("Carve"))
local GridCodec = require(script.Parent:WaitForChild("GridCodec"))
local Types = require(script.Parent:WaitForChild("Types"))

type ChunkData = Types.ChunkData
type MemberData = Types.MemberData
type BoxSpec = Types.BoxSpec

local CHUNK_SIZE = GridCodec.CHUNK_SIZE

local function isVisited(buf: buffer, index: number): boolean
	local byteIndex = bit32.rshift(index, 3)
	local bitMask = bit32.lshift(1, bit32.band(index, 7))
	return bit32.band(buffer.readu8(buf, byteIndex), bitMask) ~= 0
end

local function setVisited(buf: buffer, index: number)
	local byteIndex = bit32.rshift(index, 3)
	local bitMask = bit32.lshift(1, bit32.band(index, 7))
	buffer.writeu8(buf, byteIndex, bit32.bor(buffer.readu8(buf, byteIndex), bitMask))
end

local function makeBoxSpec(
	member: MemberData,
	chunk: ChunkData,
	minLX: number,
	minLY: number,
	minLZ: number,
	maxLX: number,
	maxLY: number,
	maxLZ: number
): BoxSpec
	local baseGX = chunk.ChunkX * CHUNK_SIZE
	local baseGY = chunk.ChunkY * CHUNK_SIZE
	local baseGZ = chunk.ChunkZ * CHUNK_SIZE

	local gMinX = baseGX + minLX
	local gMinY = baseGY + minLY
	local gMinZ = baseGZ + minLZ
	local gMaxX = baseGX + maxLX
	local gMaxY = baseGY + maxLY
	local gMaxZ = baseGZ + maxLZ

	local worldMinX = gMinX * member.CellPitch.X
	local worldMinY = gMinY * member.CellPitch.Y
	local worldMinZ = gMinZ * member.CellPitch.Z
	local worldMaxX = math.min(member.Extents.X, gMaxX * member.CellPitch.X)
	local worldMaxY = math.min(member.Extents.Y, gMaxY * member.CellPitch.Y)
	local worldMaxZ = math.min(member.Extents.Z, gMaxZ * member.CellPitch.Z)

	local size = Vector3.new(worldMaxX - worldMinX, worldMaxY - worldMinY, worldMaxZ - worldMinZ)
	local localCenter = Vector3.new(
		worldMinX + worldMaxX,
		worldMinY + worldMaxY,
		worldMinZ + worldMaxZ
	) * 0.5 - member.Extents * 0.5

	return {
		Key = string.format(
			"%s:%d,%d,%d-%d,%d,%d",
			chunk.Key,
			gMinX,
			gMinY,
			gMinZ,
			gMaxX,
			gMaxY,
			gMaxZ
		),
		ChunkKey = chunk.Key,
		MinX = gMinX,
		MinY = gMinY,
		MinZ = gMinZ,
		MaxX = gMaxX,
		MaxY = gMaxY,
		MaxZ = gMaxZ,
		LocalCenter = localCenter,
		Size = size,
	}
end

local GreedyBoxes = {}

-- Greedy Meshing 3D em ordem fixa: X (mais rápido) -> Y (intermediário) -> Z (externo).
-- Nunca atravessa fronteiras de chunk ou de elemento.
function GreedyBoxes.MeshChunk(member: MemberData, chunk: ChunkData): { BoxSpec }
	if chunk.State == "Empty" or chunk.SolidCount <= 0 then
		return {}
	end
	if chunk.State == "Intact" then
		return { makeBoxSpec(member, chunk, 0, 0, 0, chunk.SizeX, chunk.SizeY, chunk.SizeZ) }
	end

	local boxes: { BoxSpec } = {}
	local visited = buffer.create(GridCodec.OCCUPANCY_BYTES)
	local sizeX = chunk.SizeX
	local sizeY = chunk.SizeY
	local sizeZ = chunk.SizeZ

	for lz = 0, sizeZ - 1 do
		for ly = 0, sizeY - 1 do
			for lx = 0, sizeX - 1 do
				local startIdx = GridCodec.LocalCellIndex(lx, ly, lz)
				if isVisited(visited, startIdx) or not GridCodec.IsCellSolid(chunk, lx, ly, lz) then
					continue
				end

				-- 1. Expandir X
				local endX = lx + 1
				while endX < sizeX do
					local idx = GridCodec.LocalCellIndex(endX, ly, lz)
					if
						isVisited(visited, idx) or not GridCodec.IsCellSolid(chunk, endX, ly, lz)
					then
						break
					end
					endX += 1
				end

				-- 2. Expandir Y se toda a faixa [lx..endX-1] for sólida e não visitada
				local endY = ly + 1
				while endY < sizeY do
					local rowOK = true
					for tx = lx, endX - 1 do
						local idx = GridCodec.LocalCellIndex(tx, endY, lz)
						if
							isVisited(visited, idx)
							or not GridCodec.IsCellSolid(chunk, tx, endY, lz)
						then
							rowOK = false
							break
						end
					end
					if not rowOK then
						break
					end
					endY += 1
				end

				-- 3. Expandir Z se toda a camada [lx..endX-1] × [ly..endY-1] for sólida e não visitada
				local endZ = lz + 1
				while endZ < sizeZ do
					local sliceOK = true
					for ty = ly, endY - 1 do
						for tx = lx, endX - 1 do
							local idx = GridCodec.LocalCellIndex(tx, ty, endZ)
							if
								isVisited(visited, idx)
								or not GridCodec.IsCellSolid(chunk, tx, ty, endZ)
							then
								sliceOK = false
								break
							end
						end
						if not sliceOK then
							break
						end
					end
					if not sliceOK then
						break
					end
					endZ += 1
				end

				-- Marcar células consumidas
				for tz = lz, endZ - 1 do
					for ty = ly, endY - 1 do
						for tx = lx, endX - 1 do
							setVisited(visited, GridCodec.LocalCellIndex(tx, ty, tz))
						end
					end
				end

				table.insert(boxes, makeBoxSpec(member, chunk, lx, ly, lz, endX, endY, endZ))
			end
		end
	end

	return boxes
end

function GreedyBoxes.MeshMember(member: MemberData): { BoxSpec }
	local all: { BoxSpec } = {}
	for _, chunk in pairs(member.Chunks) do
		local chunkBoxes = GreedyBoxes.MeshChunk(member, chunk)
		for _, box in ipairs(chunkBoxes) do
			table.insert(all, box)
		end
	end
	return all
end

-- Autoteste determinístico reproduzindo exatamente o ensaio 48×24×3 (passo 2) da Seção 2.5 do Doc 11.
function GreedyBoxes.RunRegressionTest(): (boolean, string)
	local pitch = 2
	local extents = Vector3.new(48, 24, 3)
	local gridX = math.ceil(extents.X / pitch) -- 24
	local gridY = math.ceil(extents.Y / pitch) -- 12
	local gridZ = math.ceil(extents.Z / pitch) -- 2

	local member: MemberData = {
		BuildingId = "Test",
		MemberId = "Wall48x24x3",
		Role = "Wall",
		OriginCFrame = CFrame.identity,
		Extents = extents,
		CellPitch = Vector3.new(pitch, pitch, pitch),
		GridX = gridX,
		GridY = gridY,
		GridZ = gridZ,
		MaxCellHP = 100,
		Color = Color3.new(1, 1, 1),
		Material = Enum.Material.Concrete,
		MaterialVariant = "",
		IsFoundation = false,
		ImmuneToRam = false,
		IntactCapacity = 100,
		SelfWeight = 10,
		Chunks = GridCodec.CreateMemberChunks(gridX, gridY, gridZ),
	}

	local function verifyExactCellCoverage(
		target: MemberData,
		boxes: { BoxSpec }
	): (boolean, string)
		local marked: { [number]: boolean } = {}
		local markedCount = 0

		for _, box in ipairs(boxes) do
			if
				box.MinX < 0
				or box.MinY < 0
				or box.MinZ < 0
				or box.MaxX > target.GridX
				or box.MaxY > target.GridY
				or box.MaxZ > target.GridZ
				or box.MinX >= box.MaxX
				or box.MinY >= box.MaxY
				or box.MinZ >= box.MaxZ
			then
				return false, "Caixa fora dos limites da grade: " .. box.Key
			end

			if
				math.floor(box.MinX / CHUNK_SIZE) ~= math.floor((box.MaxX - 1) / CHUNK_SIZE)
				or math.floor(box.MinY / CHUNK_SIZE) ~= math.floor((box.MaxY - 1) / CHUNK_SIZE)
				or math.floor(box.MinZ / CHUNK_SIZE) ~= math.floor((box.MaxZ - 1) / CHUNK_SIZE)
			then
				return false, "Caixa atravessou fronteira de chunk: " .. box.Key
			end

			for gz = box.MinZ, box.MaxZ - 1 do
				for gy = box.MinY, box.MaxY - 1 do
					for gx = box.MinX, box.MaxX - 1 do
						local cid = GridCodec.PackCellId(target, gx, gy, gz)
						if marked[cid] then
							return false,
								string.format(
									"Sobreposição detectada na célula (%d,%d,%d).",
									gx,
									gy,
									gz
								)
						end
						if not GridCodec.IsMemberCellSolid(target, gx, gy, gz) then
							return false,
								string.format(
									"Falso sólido coberto na célula (%d,%d,%d).",
									gx,
									gy,
									gz
								)
						end
						marked[cid] = true
						markedCount += 1
					end
				end
			end
		end

		local solidTotal = 0
		for gz = 0, target.GridZ - 1 do
			for gy = 0, target.GridY - 1 do
				for gx = 0, target.GridX - 1 do
					if GridCodec.IsMemberCellSolid(target, gx, gy, gz) then
						solidTotal += 1
						local cid = GridCodec.PackCellId(target, gx, gy, gz)
						if not marked[cid] then
							return false,
								string.format("Buraco mascarado na célula (%d,%d,%d).", gx, gy, gz)
						end
					end
				end
			end
		end

		if markedCount ~= solidTotal then
			return false,
				string.format(
					"Contagem divergente: marcado=%d, sólido=%d.",
					markedCount,
					solidTotal
				)
		end

		return true, ""
	end

	local function countBoxesAndVerifyCoverage(): (number, boolean, string)
		local boxes = GreedyBoxes.MeshMember(member)
		local ok, err = verifyExactCellCoverage(member, boxes)
		return #boxes, ok, err
	end

	local intactCount, intactOK, intactErr = countBoxesAndVerifyCoverage()
	if not intactOK or intactCount ~= 2 then
		return false,
			string.format(
				"Intacto inválido: esperado 2 caixas, obtido %d (ok=%s, err=%s).",
				intactCount,
				tostring(intactOK),
				intactErr
			)
	end

	-- LCG determinístico da Seção 2.5 do Doc 11
	local s = 42
	local function nextHi(): number
		-- 1664525 * s + 1013904223 mod 2^32 (precisão exata em double IEEE-754 pois max < 2^53)
		s = (1664525 * s + 1013904223) % 4294967296
		return math.floor(s / 65536)
	end

	local function applySphericalCut(cutX: number, cutY: number, cutZ: number, radius: number)
		for gz = 0, gridZ - 1 do
			local cz = math.min(extents.Z, (gz + 1) * pitch)
			local zCenter = (gz * pitch + cz) * 0.5
			for gy = 0, gridY - 1 do
				local cy = math.min(extents.Y, (gy + 1) * pitch)
				local yCenter = (gy * pitch + cy) * 0.5
				for gx = 0, gridX - 1 do
					local cx = math.min(extents.X, (gx + 1) * pitch)
					local xCenter = (gx * pitch + cx) * 0.5
					local dx = xCenter - cutX
					local dy = yCenter - cutY
					local dz = zCenter - cutZ
					if dx * dx + dy * dy + dz * dz <= radius * radius then
						local chunkX = math.floor(gx / CHUNK_SIZE)
						local chunkY = math.floor(gy / CHUNK_SIZE)
						local chunkZ = math.floor(gz / CHUNK_SIZE)
						local chunk = member.Chunks[GridCodec.MakeChunkKey(chunkX, chunkY, chunkZ)]
						if chunk ~= nil then
							GridCodec.ForceClearCell(
								chunk,
								gx - chunkX * CHUNK_SIZE,
								gy - chunkY * CHUNK_SIZE,
								gz - chunkZ * CHUNK_SIZE,
								100
							)
						end
					end
				end
			end
		end
	end

	local count8 = 0
	local count32 = 0
	local count64 = 0
	for sample = 1, 64 do
		local x = 2 + (nextHi() % 45)
		local y = 2 + (nextHi() % 21)
		applySphericalCut(x, y, 1.5, 2.5)
		if sample == 8 then
			local c, ok, err = countBoxesAndVerifyCoverage()
			if not ok then
				return false, "Falha de cobertura após 8 cortes: " .. err
			end
			count8 = c
		elseif sample == 32 then
			local c, ok, err = countBoxesAndVerifyCoverage()
			if not ok then
				return false, "Falha de cobertura após 32 cortes: " .. err
			end
			count32 = c
		elseif sample == 64 then
			local c, ok, err = countBoxesAndVerifyCoverage()
			if not ok then
				return false, "Falha de cobertura após 64 cortes: " .. err
			end
			count64 = c
		end
	end

	if count8 ~= 20 or count32 ~= 35 or count64 ~= 37 then
		return false,
			string.format(
				"Regressão divergiu: 8=%d (esp 20), 32=%d (esp 35), 64=%d (esp 37).",
				count8,
				count32,
				count64
			)
	end

	-- Xadrez 3D: manter apenas índices de soma par -> 288 caixas
	local checkerMember: MemberData = {
		BuildingId = "Test",
		MemberId = "Checker",
		Role = "Wall",
		OriginCFrame = CFrame.identity,
		Extents = extents,
		CellPitch = Vector3.new(pitch, pitch, pitch),
		GridX = gridX,
		GridY = gridY,
		GridZ = gridZ,
		MaxCellHP = 100,
		Color = Color3.new(1, 1, 1),
		Material = Enum.Material.Concrete,
		MaterialVariant = "",
		IsFoundation = false,
		ImmuneToRam = false,
		IntactCapacity = 100,
		SelfWeight = 10,
		Chunks = GridCodec.CreateMemberChunks(gridX, gridY, gridZ),
	}
	for gz = 0, gridZ - 1 do
		for gy = 0, gridY - 1 do
			for gx = 0, gridX - 1 do
				if (gx + gy + gz) % 2 == 1 then
					local chunkX = math.floor(gx / CHUNK_SIZE)
					local chunk = checkerMember.Chunks[GridCodec.MakeChunkKey(chunkX, 0, 0)]
					if chunk ~= nil then
						GridCodec.ForceClearCell(chunk, gx - chunkX * CHUNK_SIZE, gy, gz, 100)
					end
				end
			end
		end
	end
	local checkerBoxes = GreedyBoxes.MeshMember(checkerMember)
	local checkerOK, checkerErr = verifyExactCellCoverage(checkerMember, checkerBoxes)
	if not checkerOK or #checkerBoxes ~= 288 then
		return false,
			string.format(
				"Xadrez 3D inválido: esperado 288 caixas, obtido %d (ok=%s, err=%s).",
				#checkerBoxes,
				tostring(checkerOK),
				checkerErr
			)
	end

	-- Chunks parciais (19×17×3 com pitch 2×2×1) + cortes reais via Carve (Capsule, Sphere, OrientedBox)
	local partialExt = Vector3.new(38, 34, 3)
	local partialPitch = Vector3.new(2, 2, 1)
	local partialGX = math.ceil(partialExt.X / partialPitch.X) -- 19
	local partialGY = math.ceil(partialExt.Y / partialPitch.Y) -- 17
	local partialGZ = math.ceil(partialExt.Z / partialPitch.Z) -- 3
	local partialMember: MemberData = {
		BuildingId = "Test",
		MemberId = "Partial19x17x3",
		Role = "Wall",
		OriginCFrame = CFrame.identity,
		Extents = partialExt,
		CellPitch = partialPitch,
		GridX = partialGX,
		GridY = partialGY,
		GridZ = partialGZ,
		MaxCellHP = 100,
		Color = Color3.new(1, 1, 1),
		Material = Enum.Material.Concrete,
		MaterialVariant = "",
		IsFoundation = false,
		ImmuneToRam = false,
		IntactCapacity = 100,
		SelfWeight = 10,
		Chunks = GridCodec.CreateMemberChunks(partialGX, partialGY, partialGZ),
	}

	Carve.ApplyShape(partialMember, {
		Kind = "Capsule",
		StartLocal = Vector3.new(12, 12, -1),
		EndLocal = Vector3.new(12, 12, 1),
		Radius = 1.35,
		Damage = 120,
		FirstCell = nil,
	})
	local capOK, capErr =
		verifyExactCellCoverage(partialMember, GreedyBoxes.MeshMember(partialMember))
	if not capOK then
		return false, "Chunk parcial após Capsule falhou: " .. capErr
	end

	Carve.ApplyShape(partialMember, {
		Kind = "Sphere",
		CenterLocal = Vector3.new(13, 14, 0),
		Radius = 4.0,
		Damage = 180,
		MinDamageFactor = 0.5,
	})
	local sphOK, sphErr =
		verifyExactCellCoverage(partialMember, GreedyBoxes.MeshMember(partialMember))
	if not sphOK then
		return false, "Chunk parcial após Sphere falhou: " .. sphErr
	end

	Carve.ApplyShape(partialMember, {
		Kind = "OrientedBox",
		LocalCFrame = CFrame.new(0, 0, 0) * CFrame.Angles(0, 0, math.rad(15)),
		HalfExtents = Vector3.new(3, 3, 2),
		Damage = 200,
	})
	local boxOK, boxErr =
		verifyExactCellCoverage(partialMember, GreedyBoxes.MeshMember(partialMember))
	if not boxOK then
		return false, "Chunk parcial após OrientedBox falhou: " .. boxErr
	end

	return true,
		"GreedyBoxes regressão 48x24x3 OK (2/20/35/37, xadrez 288 e chunks parciais via Carve)."
end

return table.freeze(GreedyBoxes)
