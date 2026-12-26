--!strict

-- VoxBreakerDemoBuilder.luau
-- Isolated native VoxBreaker demonstration arena (no SupportGraph / legacy destruction interference).
-- Builds a simple wall, a house (walls + roof), and a 2-story building (pillars + slabs + walls).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ThirdParty = Shared:WaitForChild("ThirdParty")
local VoxBreaker = require(ThirdParty:WaitForChild("VoxBreaker")) :: { [string]: unknown }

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

function VoxBreakerDemoBuilder.Clear()
	local existing = Workspace:FindFirstChild(DEMO_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
end

function VoxBreakerDemoBuilder.Build(origin: Vector3?): Folder
	VoxBreakerDemoBuilder.Clear()

	local base = origin or Vector3.new(160, 1, 0)
	local root = Instance.new("Folder")
	root.Name = DEMO_FOLDER_NAME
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

	print(string.format("[VoxBreakerDemo] Built isolated arena at (%.1f, %.1f, %.1f)", base.X, base.Y, base.Z))
	return root
end

function VoxBreakerDemoBuilder.Impact(position: Vector3, sizeKey: ImpactSize): number
	local createHitbox = VoxBreaker.CreateHitbox :: ((
		self: { [string]: unknown },
		size: Vector3,
		cframe: CFrame,
		shape: Enum.PartType?,
		voxelSize: number?,
		resetTime: number?
	) -> { BasePart })?
	if type(createHitbox) ~= "function" then
		warn("[VoxBreakerDemo] VoxBreaker.CreateHitbox indisponível.")
		return 0
	end

	local hitboxSize = IMPACT_SIZES[sizeKey] or IMPACT_SIZES.Medium
	local voxels = createHitbox(VoxBreaker, hitboxSize, CFrame.new(position), Enum.PartType.Ball, 2, -1)
	local count = 0
	if type(voxels) == "table" then
		for _, voxel in ipairs(voxels) do
			if typeof(voxel) == "Instance" and voxel:IsA("BasePart") then
				count += 1
				local pooled = voxel
				pooled.Anchored = false
				pooled.CanCollide = false
				pooled.AssemblyLinearVelocity =
					Vector3.new((math.random() - 0.5) * 20, math.random() * 12 + 4, (math.random() - 0.5) * 20)
				task.delay(1.8, function()
					if pooled.Parent ~= nil then
						pooled.Anchored = true
						pooled.Transparency = 1
						pooled.CanQuery = false
						pooled.CFrame = CFrame.new(0, -10000, 0)
					end
				end)
			end
		end
	end

	print(string.format("[VoxBreakerDemo] Engine=VoxBreaker Size=%s Voxels=%d", sizeKey, count))
	return count
end

return table.freeze(VoxBreakerDemoBuilder)
