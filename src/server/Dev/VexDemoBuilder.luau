--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Vex = require(ReplicatedStorage.Shared.ThirdParty.Vex) :: any
local Geometry = require(script.Parent.VoxBreakerDemoBuilder)

local PANEL_SIZE = 2
local VOXEL_SIZE = 0.5
local Arena = {}
local root: Folder?
local active: { [any]: boolean } = {}

local function clear()
	for structure in active do
		structure:Cleanup()
		active[structure] = nil
	end
	if root then
		root:Destroy()
	end
end

function Arena.Build(origin: Vector3): Folder
	clear()
	local folder = Geometry.Build(origin, "VexDemo")
	root = folder
	for _, source in folder:GetDescendants() do
		if not source:IsA("Part") then continue end
		local min = -source.Size / 2
		for x = 0, source.Size.X - VOXEL_SIZE, PANEL_SIZE do
			for y = 0, source.Size.Y - VOXEL_SIZE, PANEL_SIZE do
				for z = 0, source.Size.Z - VOXEL_SIZE, PANEL_SIZE do
					local offset = Vector3.new(x, y, z)
					local remaining = source.Size - offset
					local size = Vector3.new(math.min(remaining.X, PANEL_SIZE), math.min(remaining.Y, PANEL_SIZE), math.min(remaining.Z, PANEL_SIZE))
					local panel = Instance.new("Model")
					panel.Name = source.Name
					panel.Parent = source.Parent
					local tile = source:Clone()
					tile:SetAttribute("Destroyable", nil)
					tile:SetAttribute("VoxBreakerDemoTarget", nil)
					tile.Size = size
					tile.CFrame = source.CFrame * CFrame.new(min + offset + size / 2)
					tile.Parent = panel
				end
			end
		end
		source:Destroy()
	end
	return folder
end

function Arena.Impact(position: Vector3, sizeKey: Geometry.ImpactSize): number
	local filter = OverlapParams.new()
	filter.FilterType = Enum.RaycastFilterType.Include
	filter.FilterDescendantsInstances = { root :: Folder }
	local probe = Instance.new("Part")
	probe.Shape = Enum.PartType.Ball
	probe.Size = Geometry.ImpactSizes[sizeKey]
	probe.Position = position
	probe.Anchored = true
	probe.Transparency = 1
	probe.CanCollide = false
	probe.CanTouch = false
	probe.CanQuery = false
	probe.Parent = workspace
	local tiles = workspace:GetPartsInPart(probe, filter)
	probe:Destroy()

	local count = 0
	for _, tile in tiles do
		local center = tile.Position
		local structure = Vex.new(tile.Parent, {
			voxelSize = VOXEL_SIZE,
			useGreedyMesh = true,
			weldAdjacent = false,
			anchored = true,
			collisionGroup = "Default",
		})
		structure:Destroy()
		active[structure] = true
		count += structure:GetVoxelCount()
		for _, fragment in structure.parts do
			-- The pinned fromModel path rounds cell centers upward by half a cell.
			fragment.Position -= Vector3.one * (VOXEL_SIZE / 2)
			fragment.CanCollide = false
			fragment.CanQuery = false
			fragment.CanTouch = false
			fragment.Anchored = false
			fragment:SetNetworkOwner(nil)
		end
		structure:ApplyForce(Vector3.new(0, 12, 0), center + Vector3.new(0, -4, -6))
		task.delay(0.8, function()
			if active[structure] then
				active[structure] = nil
				structure:Cleanup()
			end
		end)
	end
	return count
end

function Arena.PoolStats()
	return Vex.getPoolStats()
end

return Arena
