--!strict

local GridCodec = require(script.Parent:WaitForChild("GridCodec"))
local Types = require(script.Parent:WaitForChild("Types"))

type ChunkKey = Types.ChunkKey
type MemberData = Types.MemberData
type CarveShape = Types.CarveShape
type CarveResult = Types.CarveResult

local CHUNK_SIZE = GridCodec.CHUNK_SIZE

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

	local function applyToCell(gx: number, gy: number, gz: number, damage: number)
		if
			gx < 0
			or gx >= member.GridX
			or gy < 0
			or gy >= member.GridY
			or gz < 0
			or gz >= member.GridZ
		then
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
		local damaged, removed =
			GridCodec.ApplyCellDamage(chunk, lx, ly, lz, damage, member.MaxCellHP)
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
		local function cellAt(point: Vector3): Vector3
			local x, y, z = clampGridRange(member, point + halfExt, point + halfExt)
			return Vector3.new(x, y, z)
		end

		local first = shape.FirstCell or cellAt(shape.StartLocal)
		applyToCell(first.X, first.Y, first.Z, shape.Damage)

		-- Only the next layer along the hit normal can receive secondary damage.
		local stroke = shape.EndLocal - shape.StartLocal
		local reach = math.clamp(shape.Radius, 0, 1.35)
		if stroke.Magnitude > 0 and reach > 0 then
			local second =
				cellAt(shape.StartLocal + stroke.Unit * math.min(stroke.Magnitude, reach))
			local delta = second - first
			if
				member.Role == "Wall"
				and math.abs(delta.X) + math.abs(delta.Y) + math.abs(delta.Z) == 1
			then
				applyToCell(second.X, second.Y, second.Z, shape.Damage * 0.5)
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
					if dist <= (if shape.StrictRadius then r else r + cellHalfMag * 0.35) then
						local norm = math.clamp(dist / r, 0, 1)
						local factor = 1 - norm * (1 - minFactor)
						applyToCell(gx, gy, gz, shape.Damage * factor)
					end
				end
			end
		end
	else
		local aabbMin, aabbMax = computeBoxAABB(shape.LocalCFrame, shape.HalfExtents)
		local minGX, minGY, minGZ, maxGX, maxGY, maxGZ =
			clampGridRange(member, aabbMin + halfExt, aabbMax + halfExt)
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
