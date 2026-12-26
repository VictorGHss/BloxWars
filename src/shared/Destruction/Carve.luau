--!strict

local GridCodec = require(script.Parent:WaitForChild("GridCodec"))
local Types = require(script.Parent:WaitForChild("Types"))

type ChunkKey = Types.ChunkKey
type CellId = Types.CellId
type MemberData = Types.MemberData
type CarveShape = Types.CarveShape
type CarveResult = Types.CarveResult

local CHUNK_SIZE = GridCodec.CHUNK_SIZE

local function pointToSegmentDistance(point: Vector3, segStart: Vector3, segEnd: Vector3): number
	local seg = segEnd - segStart
	local lenSq = seg:Dot(seg)
	if lenSq <= 0.00001 then
		return (point - segStart).Magnitude
	end
	local t = math.clamp((point - segStart):Dot(seg) / lenSq, 0, 1)
	return (point - (segStart + seg * t)).Magnitude
end

local function clampGridRange(
	member: MemberData,
	minLocal: Vector3,
	maxLocal: Vector3
): (number, number, number, number, number, number)
	local minGX = math.clamp(math.floor(minLocal.X / member.CellPitch.X), 0, member.GridX - 1)
	local minGY = math.clamp(math.floor(minLocal.Y / member.CellPitch.Y), 0, member.GridY - 1)
	local minGZ = math.clamp(math.floor(minLocal.Z / member.CellPitch.Z), 0, member.GridZ - 1)
	local maxGX = math.clamp(math.floor(maxLocal.X / member.CellPitch.X), 0, member.GridX - 1)
	local maxGY = math.clamp(math.floor(maxLocal.Y / member.CellPitch.Y), 0, member.GridY - 1)
	local maxGZ = math.clamp(math.floor(maxLocal.Z / member.CellPitch.Z), 0, member.GridZ - 1)
	return minGX, minGY, minGZ, maxGX, maxGY, maxGZ
end

local function computeBoxAABB(localCFrame: CFrame, halfExtents: Vector3): (Vector3, Vector3)
	local right = localCFrame.RightVector
	local up = localCFrame.UpVector
	local back = localCFrame.LookVector
	local extentX = math.abs(right.X) * halfExtents.X
		+ math.abs(up.X) * halfExtents.Y
		+ math.abs(back.X) * halfExtents.Z
	local extentY = math.abs(right.Y) * halfExtents.X
		+ math.abs(up.Y) * halfExtents.Y
		+ math.abs(back.Y) * halfExtents.Z
	local extentZ = math.abs(right.Z) * halfExtents.X
		+ math.abs(up.Z) * halfExtents.Y
		+ math.abs(back.Z) * halfExtents.Z
	local center = localCFrame.Position
	local half = Vector3.new(extentX, extentY, extentZ)
	return center - half, center + half
end

local Carve = {}

function Carve.ApplyShape(member: MemberData, shape: CarveShape): CarveResult
	local result: CarveResult = {
		DamagedCells = 0,
		RemovedCells = 0,
		DirtyChunks = {},
		RemovedCellCenters = {},
		RemovedCellIds = {},
	}

	if member.IsFoundation then
		return result
	end

	local halfExt = member.Extents * 0.5
	local cellHalfMag = member.CellPitch.Magnitude * 0.5
	local dirtySet: { [ChunkKey]: boolean } = {}
	local visitedFirst: { [CellId]: boolean } = {}

	local function applyToCell(gx: number, gy: number, gz: number, damage: number)
		if gx < 0 or gx >= member.GridX or gy < 0 or gy >= member.GridY or gz < 0 or gz >= member.GridZ then
			return
		end
		local cx = math.floor(gx / CHUNK_SIZE)
		local cy = math.floor(gy / CHUNK_SIZE)
		local cz = math.floor(gz / CHUNK_SIZE)
		local chunkKey = GridCodec.MakeChunkKey(cx, cy, cz)
		local chunk = member.Chunks[chunkKey]
		if chunk == nil or chunk.State == "Empty" then
			return
		end

		local lx = gx - cx * CHUNK_SIZE
		local ly = gy - cy * CHUNK_SIZE
		local lz = gz - cz * CHUNK_SIZE
		local damaged, removed = GridCodec.ApplyCellDamage(chunk, lx, ly, lz, damage, member.MaxCellHP)
		if not damaged then
			return
		end

		result.DamagedCells += 1
		if removed then
			result.RemovedCells += 1
			local cellCenter = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
			table.insert(result.RemovedCellCenters, cellCenter)
			table.insert(result.RemovedCellIds, GridCodec.PackCellId(member, gx, gy, gz))
			if not dirtySet[chunkKey] then
				dirtySet[chunkKey] = true
				table.insert(result.DirtyChunks, chunkKey)
			end
		end
	end

	if shape.Kind == "Capsule" then
		if shape.FirstCell ~= nil then
			local fc = shape.FirstCell
			visitedFirst[GridCodec.PackCellId(member, fc.X, fc.Y, fc.Z)] = true
			applyToCell(fc.X, fc.Y, fc.Z, shape.Damage)
		end

		local pad = Vector3.new(shape.Radius, shape.Radius, shape.Radius)
		local minLocal = Vector3.new(
			math.min(shape.StartLocal.X, shape.EndLocal.X),
			math.min(shape.StartLocal.Y, shape.EndLocal.Y),
			math.min(shape.StartLocal.Z, shape.EndLocal.Z)
		) + halfExt - pad
		local maxLocal = Vector3.new(
			math.max(shape.StartLocal.X, shape.EndLocal.X),
			math.max(shape.StartLocal.Y, shape.EndLocal.Y),
			math.max(shape.StartLocal.Z, shape.EndLocal.Z)
		) + halfExt + pad

		local minGX, minGY, minGZ, maxGX, maxGY, maxGZ = clampGridRange(member, minLocal, maxLocal)
		for gz = minGZ, maxGZ do
			for gy = minGY, maxGY do
				for gx = minGX, maxGX do
					local cellId = GridCodec.PackCellId(member, gx, gy, gz)
					if visitedFirst[cellId] then
						continue
					end
					local cellCenter = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
					local dist = pointToSegmentDistance(cellCenter, shape.StartLocal, shape.EndLocal)
					if dist <= shape.Radius + cellHalfMag * 0.45 then
						applyToCell(gx, gy, gz, shape.Damage)
					end
				end
			end
		end
	elseif shape.Kind == "Sphere" then
		local r = math.max(0.05, shape.Radius)
		local pad = Vector3.new(r, r, r)
		local minLocal = shape.CenterLocal + halfExt - pad
		local maxLocal = shape.CenterLocal + halfExt + pad
		local minFactor = shape.MinDamageFactor or 0.35

		local minGX, minGY, minGZ, maxGX, maxGY, maxGZ = clampGridRange(member, minLocal, maxLocal)
		for gz = minGZ, maxGZ do
			for gy = minGY, maxGY do
				for gx = minGX, maxGX do
					local cellCenter = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
					local dist = (cellCenter - shape.CenterLocal).Magnitude
					if dist <= r + cellHalfMag * 0.35 then
						local norm = math.clamp(dist / r, 0, 1)
						local factor = 1 - norm * (1 - minFactor)
						applyToCell(gx, gy, gz, shape.Damage * factor)
					end
				end
			end
		end
	else
		local aabbMin, aabbMax = computeBoxAABB(shape.LocalCFrame, shape.HalfExtents)
		local minGX, minGY, minGZ, maxGX, maxGY, maxGZ = clampGridRange(member, aabbMin + halfExt, aabbMax + halfExt)
		for gz = minGZ, maxGZ do
			for gy = minGY, maxGY do
				for gx = minGX, maxGX do
					local cellCenter, cellSize = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
					local boxLocal = shape.LocalCFrame:PointToObjectSpace(cellCenter)
					local limit = shape.HalfExtents + cellSize * 0.5
					if
						math.abs(boxLocal.X) <= limit.X
						and math.abs(boxLocal.Y) <= limit.Y
						and math.abs(boxLocal.Z) <= limit.Z
					then
						applyToCell(gx, gy, gz, shape.Damage)
					end
				end
			end
		end
	end

	return result
end

return table.freeze(Carve)
