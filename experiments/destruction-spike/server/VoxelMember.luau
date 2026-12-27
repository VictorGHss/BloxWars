local Carve = require(script.Parent.VoxelLegacy.Carve)
local GridCodec = require(script.Parent.VoxelLegacy.GridCodec)
local GreedyBoxes = require(script.Parent.VoxelLegacy.GreedyBoxes)
local SupportGraph = require(script.Parent.VoxelLegacy.SupportGraph)
local MATERIAL = Enum.Material.Concrete

local function box(parent, position, size, color)
	local part = Instance.new("Part")
	part.Name = "Surface"
	part.Anchored = true
	part.Size = size
	part.Position = position
	part.Color = color
	part.Material = MATERIAL
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function paint(parent, member, chunk)
	for _, spec in GreedyBoxes.MeshChunk(member, chunk) do
		box(
			parent,
			member.OriginCFrame:PointToWorldSpace(spec.LocalCenter),
			spec.Size,
			member.Color
		)
	end
end

local function detachUnsupportedIslands(member)
	if member.Role ~= "Wall" and member.Role ~= "Pillar" then
		return 0, {}
	end
	local analysis = SupportGraph.AnalyzeMember(member)
	if analysis.ComponentCount <= 1 then
		local single = analysis.Components[1]
		if not single or single.TouchesBottom then
			return 0, {}
		end
	end
	local dirty = {}
	local detachedCount = 0
	for _, comp in analysis.Components do
		if not comp.TouchesBottom then
			for _, cellId in comp.CellIds do
				local gx, gy, gz = GridCodec.UnpackCellId(cellId)
				local cx, cy, cz = GridCodec.CellToChunkCoords(gx, gy, gz)
				local key = GridCodec.ChunkKey(cx, cy, cz)
				local chunk = member.Chunks[key]
				if chunk then
					local lx, ly, lz = GridCodec.CellToLocalCoords(gx, gy, gz)
					local idx = GridCodec.LocalIndex(lx, ly, lz)
					local curHP = GridCodec.GetCellHP(chunk, idx)
					if curHP > 0 then
						GridCodec.SetCellHP(chunk, idx, 0)
						chunk.SolidCount -= 1
						chunk.Revision += 1
						dirty[key] = true
						detachedCount += 1
					end
				end
			end
		end
	end
	local dirtyList = {}
	for key in dirty do
		table.insert(dirtyList, key)
	end
	return detachedCount, dirtyList
end

local VoxelMember = {}

function VoxelMember.Create(parent, definition, color)
	local name, position, size, role = table.unpack(definition)
	local surface = Instance.new("Folder")
	surface.Name = name
	surface.Parent = parent
	local grid = Vector3.new(math.ceil(size.X), math.ceil(size.Y), math.ceil(size.Z))
	local member = {
		BuildingId = "Spike",
		MemberId = name,
		Role = role,
		OriginCFrame = CFrame.new(position),
		Extents = size,
		CellPitch = size / grid,
		GridX = grid.X,
		GridY = grid.Y,
		GridZ = grid.Z,
		MaxCellHP = 100,
		Color = color,
		Material = MATERIAL,
		MaterialVariant = "",
		IsFoundation = false,
		ImmuneToRam = false,
		IntactCapacity = 0,
		SelfWeight = 0,
		Chunks = GridCodec.CreateMemberChunks(grid.X, grid.Y, grid.Z),
	}
	local visible = {}
	for key, chunk in member.Chunks do
		local folder = Instance.new("Folder")
		folder.Name = name .. "_" .. key
		folder.Parent = surface
		visible[key] = folder
		paint(folder, member, chunk)
	end
	return function(point, radius, damage)
		local result = Carve.ApplyShape(member, {
			Kind = "Sphere",
			CenterLocal = member.OriginCFrame:PointToObjectSpace(point),
			Radius = radius,
			Damage = damage,
			MinDamageFactor = 0.65,
		})
		local dirtySet = {}
		for _, key in result.DirtyChunks do
			dirtySet[key] = true
		end
		local detached = 0
		if result.RemovedCells > 0 then
			local extraDetached, extraDirty = detachUnsupportedIslands(member)
			detached = extraDetached
			for _, key in extraDirty do
				dirtySet[key] = true
			end
		end
		for key in dirtySet do
			visible[key]:ClearAllChildren()
			paint(visible[key], member, member.Chunks[key])
		end
		result.DetachedCells = detached
		return result
	end,
		member
end

return VoxelMember
