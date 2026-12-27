local Carve = require(script.Parent.VoxelLegacy.Carve)
local GridCodec = require(script.Parent.VoxelLegacy.GridCodec)
local GreedyBoxes = require(script.Parent.VoxelLegacy.GreedyBoxes)
local CHUNK_SIZE = GridCodec.CHUNK_SIZE
local MATERIAL = Enum.Material.Concrete

local function box(parent, position, size, color)
	local part = Instance.new("Part")
	part.Name = "Surface"
	part.Anchored = true
	part.CanCollide = true
	part.CanQuery = true
	part.Size = size
	part.Position = position
	part.Color = color
	part.Material = MATERIAL
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function paint(parent, member, chunk, finish)
	for _, spec in GreedyBoxes.MeshChunk(member, chunk) do
		local collider = box(
			parent,
			member.OriginCFrame:PointToWorldSpace(spec.LocalCenter),
			spec.Size,
			member.Color
		)
		if finish then
			finish(collider, member)
		end
	end
end

local VoxelMember = {}

function VoxelMember.Create(parent, definition, color, finish)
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
		paint(folder, member, chunk, finish)
	end
	local function repaint(key)
		visible[key]:ClearAllChildren()
		paint(visible[key], member, member.Chunks[key], finish)
	end

	local function apply(point, radius, damage, localized)
		local result = Carve.ApplyShape(member, {
			Kind = "Sphere",
			CenterLocal = member.OriginCFrame:PointToObjectSpace(point),
			Radius = radius,
			Damage = damage,
			MinDamageFactor = if localized then 0.24 else 0.65,
			StrictRadius = localized,
		})
		for _, key in result.DirtyChunks do
			repaint(key)
		end
		return result
	end

	local function detach(cellIds, debrisParent)
		-- Mesh exactly the removed voxels, independently of the old static collider boxes.
		local selectedByChunk = {}
		for _, cellId in cellIds do
			local x, y, z = GridCodec.UnpackCellId(member, cellId)
			local key = GridCodec.MakeChunkKey(x // CHUNK_SIZE, y // CHUNK_SIZE, z // CHUNK_SIZE)
			local lx, ly, lz = x % CHUNK_SIZE, y % CHUNK_SIZE, z % CHUNK_SIZE
			local chunk = member.Chunks[key]
			if GridCodec.ForceClearCell(chunk, lx, ly, lz, member.MaxCellHP) then
				local selected = selectedByChunk[key]
				if not selected then
					selected = {}
					selectedByChunk[key] = selected
				end
				selected[GridCodec.LocalCellIndex(lx, ly, lz)] = true
			end
		end
		for key, selected in selectedByChunk do
			local live = member.Chunks[key]
			local mask = table.clone(live)
			mask.State = "Intact"
			mask.Occupancy, mask.Health = nil, nil
			mask.SolidCount = mask.SizeX * mask.SizeY * mask.SizeZ
			for z = 0, mask.SizeZ - 1 do
				for y = 0, mask.SizeY - 1 do
					for x = 0, mask.SizeX - 1 do
						if not selected[GridCodec.LocalCellIndex(x, y, z)] then
							GridCodec.ForceClearCell(mask, x, y, z, member.MaxCellHP)
						end
					end
				end
			end
			repaint(key)
			paint(debrisParent, member, mask, finish)
		end
	end

	return apply, member, detach
end

return VoxelMember
