--!strict

-- VoxBreakerDemoBuilder.luau
-- Isolated native VoxBreaker demonstration arena (no SupportGraph / legacy destruction interference).
-- Builds a simple wall, a house (walls + roof), and a 2-story building (pillars + slabs + walls).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThirdParty = Shared:WaitForChild("ThirdParty")
local VoxBreaker = require(ThirdParty:WaitForChild("VoxBreaker")) :: any

export type ImpactSize = "Small" | "Medium" | "Large"

local DEMO_FOLDER_NAME = "VoxBreakerDemo"
local IMPACT_SIZES: { [ImpactSize]: Vector3 } = table.freeze({
	Small = Vector3.new(3, 3, 3),
	Medium = Vector3.new(6, 6, 6),
	Large = Vector3.new(10, 10, 10),
})

local VoxBreakerDemoBuilder = {}

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = true
	part:SetAttribute("Destroyable", true)
	part:SetAttribute("VoxBreakerDemoTarget", true)
	part.Parent = parent
	return part
end

function VoxBreakerDemoBuilder.Build(origin: Vector3?, folderName: string?): Folder
	if folderName == nil then
		VoxBreakerDemoBuilder.Clear()
	end
	local base = origin or Vector3.new(160, 1, 0)
	local root = Instance.new("Folder")
	root.Name = folderName or DEMO_FOLDER_NAME
	root.Parent = Workspace

	-- 1. Parede simples
	local wallModel = Instance.new("Model")
	wallModel.Name = "SimpleWall"
	wallModel.Parent = root
	makePart(
		"Wall_Panel",
		Vector3.new(20, 12, 2),
		CFrame.new(base + Vector3.new(-36, 6, 0)),
		Color3.fromRGB(168, 172, 178),
		Enum.Material.Concrete,
		wallModel
	)

	-- 2. Casa (paredes + teto)
	local houseModel = Instance.new("Model")
	houseModel.Name = "DemoHouse"
	houseModel.Parent = root
	local hPos = base + Vector3.new(0, 0, 0)
	makePart(
		"House_Back",
		Vector3.new(18, 10, 2),
		CFrame.new(hPos + Vector3.new(0, 5, -7)),
		Color3.fromRGB(190, 176, 152),
		Enum.Material.Brick,
		houseModel
	)
	makePart(
		"House_Left",
		Vector3.new(2, 10, 12),
		CFrame.new(hPos + Vector3.new(-8, 5, 0)),
		Color3.fromRGB(190, 176, 152),
		Enum.Material.Brick,
		houseModel
	)
	makePart(
		"House_Right",
		Vector3.new(2, 10, 12),
		CFrame.new(hPos + Vector3.new(8, 5, 0)),
		Color3.fromRGB(190, 176, 152),
		Enum.Material.Brick,
		houseModel
	)
	makePart(
		"House_Roof",
		Vector3.new(20, 1.5, 18),
		CFrame.new(hPos + Vector3.new(0, 10.75, 0)),
		Color3.fromRGB(120, 96, 84),
		Enum.Material.Concrete,
		houseModel
	)

	-- 3. Prédio de dois andares (pilares + lajes + paredes)
	local bModel = Instance.new("Model")
	bModel.Name = "DemoBuilding"
	bModel.Parent = root
	local bPos = base + Vector3.new(44, 0, 0)
	local corners = {
		Vector3.new(-10, 0, -8),
		Vector3.new(10, 0, -8),
		Vector3.new(-10, 0, 8),
		Vector3.new(10, 0, 8),
	}
	for index, offset in ipairs(corners) do
		local p1 = makePart(
			"Pillar_F1_" .. tostring(index),
			Vector3.new(3, 10, 3),
			CFrame.new(bPos + offset + Vector3.new(0, 5, 0)),
			Color3.fromRGB(84, 88, 94),
			Enum.Material.Metal,
			bModel
		)
		p1:SetAttribute("ImmuneToRam", true)

		local p2 = makePart(
			"Pillar_F2_" .. tostring(index),
			Vector3.new(3, 10, 3),
			CFrame.new(bPos + offset + Vector3.new(0, 16, 0)),
			Color3.fromRGB(84, 88, 94),
			Enum.Material.Metal,
			bModel
		)
		p2:SetAttribute("ImmuneToRam", true)
	end

	makePart(
		"Slab_F2",
		Vector3.new(24, 1, 20),
		CFrame.new(bPos + Vector3.new(0, 10.5, 0)),
		Color3.fromRGB(128, 132, 138),
		Enum.Material.Concrete,
		bModel
	)
	makePart(
		"Slab_Roof",
		Vector3.new(24, 1, 20),
		CFrame.new(bPos + Vector3.new(0, 21.5, 0)),
		Color3.fromRGB(92, 96, 102),
		Enum.Material.Concrete,
		bModel
	)
	makePart(
		"Wall_F1_Back",
		Vector3.new(18, 10, 2),
		CFrame.new(bPos + Vector3.new(0, 5, -8)),
		Color3.fromRGB(168, 172, 178),
		Enum.Material.Concrete,
		bModel
	)
	makePart(
		"Wall_F2_Back",
		Vector3.new(18, 10, 2),
		CFrame.new(bPos + Vector3.new(0, 16, -8)),
		Color3.fromRGB(168, 172, 178),
		Enum.Material.Concrete,
		bModel
	)

	print(string.format("[%s] Built isolated arena at (%.1f, %.1f, %.1f)", root.Name, base.X, base.Y, base.Z))
	return root
end

local debris = Instance.new("Folder")
debris.Name = "VoxBreakerDemoDebris"

local leases: { [BasePart]: {} } = {}

local function release(voxel: BasePart)
	leases[voxel] = nil
	voxel.CanCollide = false
	voxel.CanTouch = false
	voxel.CanQuery = false
	voxel.AssemblyLinearVelocity = Vector3.zero
	voxel.AssemblyAngularVelocity = Vector3.zero
	voxel:ClearAllChildren()
	for name in voxel:GetAttributes() do
		voxel:SetAttribute(name, nil)
	end
	if VoxBreaker:ReturnPart(voxel) then
		-- Detach the returned part before the old arena can be destroyed.
		voxel.Parent = nil
	end
end

function VoxBreakerDemoBuilder.Clear()
	for _, part in debris:GetChildren() do
		release(part :: BasePart)
	end
	local root = Workspace:FindFirstChild(DEMO_FOLDER_NAME)
	if root then
		for _, part in root:GetDescendants() do
			if part:IsA("BasePart") then
				release(part)
			end
		end
		root:Destroy()
	end
end

VoxBreakerDemoBuilder.ImpactSizes = IMPACT_SIZES

function VoxBreakerDemoBuilder.Impact(position: Vector3, sizeKey: ImpactSize): number
	local root = Workspace:FindFirstChild(DEMO_FOLDER_NAME)
	if not root then
		return 0
	end
	local filter = OverlapParams.new()
	filter.FilterType = Enum.RaycastFilterType.Include
	filter.FilterDescendantsInstances = { root }
	local voxels = VoxBreaker:CreateHitbox(IMPACT_SIZES[sizeKey], CFrame.new(position), Enum.PartType.Ball, 2, -1, filter, root)
	for _, voxel in voxels do
		local lease = {}
		leases[voxel] = lease
		debris.Parent = Workspace
		voxel.Parent = debris
		voxel.CanCollide = false
		voxel.CanTouch = false
		voxel.CanQuery = false
		voxel.Anchored = false
		voxel:SetNetworkOwner(nil)
		voxel.AssemblyLinearVelocity = Vector3.new(math.random(-8, 8), 14, 15)
		task.delay(0.8, function()
			if leases[voxel] == lease then
				release(voxel)
			end
		end)
	end
	return #voxels
end

return table.freeze(VoxBreakerDemoBuilder)
