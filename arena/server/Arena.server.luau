local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
if not RunService:IsStudio() then
	return
end

local Combat = require(script.Parent.Combat)
local VoxelMember = require(script.Parent.VoxelMember)
local SupportGraph = require(script.Parent.VoxelLegacy.SupportGraph)
local Materials = require(ReplicatedStorage:WaitForChild("FpsSpike"):WaitForChild("Materials"))

local GLASS_HEALTH = 36
local SLAB_Y = 11.5
local solid = Color3.fromRGB(107, 123, 132)
local column = Color3.fromRGB(161, 111, 78)
local teal = Color3.fromRGB(92, 200, 180)
local amber = Color3.fromRGB(230, 160, 81)

local arena = Instance.new("Folder")
arena.Name = "Arena"
arena.Parent = workspace
local fixed = Instance.new("Folder")
fixed.Name = "Fixed"
fixed.Parent = arena
local structure = Instance.new("Folder")
structure.Name = "Structure"
structure.Parent = arena

local function part(parent, name, position, size, color, spawn)
	local block = if spawn then Instance.new("SpawnLocation") else Instance.new("Part")
	block.Name = name
	block.Anchored = true
	block.Size = size
	block.Position = position
	block.Color = color
	block.Material = Enum.Material.Concrete
	block.TopSurface = Enum.SurfaceType.Smooth
	block.BottomSurface = Enum.SurfaceType.Smooth
	block.Parent = parent
	return block
end

local ground = Color3.fromRGB(57, 68, 72)
part(fixed, "Floor", Vector3.new(0, -1, 5), Vector3.new(100, 2, 90), ground)
local north =
	part(fixed, "NorthSpawn", Vector3.new(-6, 0.3, 30), Vector3.new(6, 0.6, 6), teal, true)
local south =
	part(fixed, "SouthSpawn", Vector3.new(6, 0.3, -24), Vector3.new(6, 0.6, 6), amber, true)
south.CFrame *= CFrame.Angles(0, math.pi, 0)
north.Duration, south.Duration = 0, 0
for _, point in
	{
		Vector3.new(-30, 2, 12),
		Vector3.new(-28, 2, -10),
		Vector3.new(31, 2, 19),
		Vector3.new(27, 2, -9),
		Vector3.new(1, 2, 17),
		Vector3.new(-2, 2, -15),
	}
do
	part(fixed, "Cover", point, Vector3.new(6, 4, 3), ground)
end

-- Open ground lanes outside either flank. The east lane also leads to the upper floor.
for index = 1, 11 do
	part(
		fixed,
		"EastStair",
		Vector3.new(24 + (12 - index) * 1.7, index * 0.5, 7),
		Vector3.new(1.7, index, 5),
		ground
	)
end

local definitions = {
	{ "Wall", Vector3.new(-10, 5, 0), Vector3.new(16, 10, 2), "Wall" },
	{ "WindowLeft", Vector3.new(0, 5, 0), Vector3.new(4, 10, 2), "Wall" },
	{ "WindowRight", Vector3.new(11, 5, 0), Vector3.new(4, 10, 2), "Wall" },
	{ "Sill", Vector3.new(5.5, 0.25, 0), Vector3.new(7, 0.5, 2), "Wall" },
	{ "Lintel", Vector3.new(5.5, 8.4, 0), Vector3.new(7, 3.2, 2), "Wall" },
	{ "WestWall", Vector3.new(-22, 5, 7), Vector3.new(2, 10, 8), "Wall" },
	{ "EastWall", Vector3.new(22, 5, 11), Vector3.new(2, 10, 5), "Wall" },
}
local members = {}
local glass = {}
local revision = 0

local function pane(name, y, posX, posZ, matName)
	local block = part(
		structure,
		name,
		Vector3.new(posX or 5.5, y, posZ or 0),
		Vector3.new(7, 6.3, 0.2),
		teal
	)
	block.Material = Enum.Material.Glass
	block.Transparency = 0.38
	block:SetAttribute("Health", GLASS_HEALTH)
	block:SetAttribute("MaterialKind", matName or "Glass")
	glass[block] = true
end

local function publish()
	local alive = 0
	for _, item in structure:GetDescendants() do
		if item:IsA("BasePart") and item.CanCollide then
			alive += 1
		end
	end
	revision += 1
	arena:SetAttribute("Colliders", alive)
	arena:SetAttribute("GlassIntact", structure:FindFirstChild("Glass") ~= nil)
	arena:SetAttribute("UpperStanding", members.Platform ~= nil)
	arena:SetAttribute("Revision", revision)
end

local function add(definition, materialKind)
	local matKind = materialKind or "Concrete"
	local color = if definition[4] == "Pillar" then column else solid
	if matKind == "Wood" then
		color = Color3.fromRGB(168, 120, 72)
	elseif matKind == "Brick" then
		color = Color3.fromRGB(164, 82, 62)
	elseif matKind == "ReinforcedConcrete" then
		color = Color3.fromRGB(82, 92, 98)
	elseif matKind == "Metal" then
		color = Color3.fromRGB(132, 146, 158)
	end
	local apply, data = VoxelMember.Create(structure, definition, color)
	members[definition[1]] = { apply = apply, data = data, materialKind = matKind }
end

local BENCH_DEFS = {
	{ Name = "BenchWood", Kind = "Wood", Z = 22 },
	{ Name = "BenchBrick", Kind = "Brick", Z = 14 },
	{ Name = "BenchConcrete", Kind = "Concrete", Z = 6 },
	{ Name = "BenchReinforced", Kind = "ReinforcedConcrete", Z = -2 },
	{ Name = "BenchMetal", Kind = "Metal", Z = -10 },
}

local function reset()
	structure:ClearAllChildren()
	table.clear(members)
	table.clear(glass)
	for _, definition in definitions do
		add(definition, "Concrete")
		add({
			"Upper" .. definition[1],
			definition[2] + Vector3.yAxis * 12,
			definition[3],
			definition[4],
		}, "Concrete")
	end
	add({ "PillarWest", Vector3.new(-20, 5.5, 4), Vector3.new(4, 11, 4), "Pillar" }, "Concrete")
	add({ "PillarEast", Vector3.new(18, 5.5, 4), Vector3.new(4, 11, 4), "Pillar" }, "Concrete")
	add({ "Platform", Vector3.new(0, SLAB_Y, 7), Vector3.new(48, 1, 16), "Slab" }, "Concrete")
	pane("Glass", 3.65)
	pane("UpperGlass", 15.65)

	-- Bancada experimental de materiais (lado oeste da arena)
	for _, b in BENCH_DEFS do
		add({ b.Name, Vector3.new(-38, 4, b.Z), Vector3.new(2, 8, 6), "Wall" }, b.Kind)
	end
	pane("BenchGlass", 3.65, -38, 30, "Glass")

	arena:SetAttribute("SupportCount", 2)
	publish()
end

local function updateSupports()
	local count = 0
	for _, name in { "PillarWest", "PillarEast" } do
		for _, component in SupportGraph.AnalyzeMember(members[name].data).Components do
			if component.TouchesBottom and component.TouchesTop then
				count += 1
				break
			end
		end
	end
	arena:SetAttribute("SupportCount", count)
	if count == 0 and members.Platform then
		for _, child in structure:GetChildren() do
			if child.Name == "Platform" or string.sub(child.Name, 1, 5) == "Upper" then
				members[child.Name] = nil
				glass[child] = nil
				child:Destroy()
			end
		end
	end
end

local function worldHit(impact, baseDamage, baseRadius, sourceKind)
	local collider = impact.Instance
	if glass[collider] then
		local mat = Materials.Get("Glass")
		local mult = if sourceKind == "Sledge" then mat.SledgeMultiplier else mat.RifleMultiplier
		local dmg = (baseDamage or 5) * mult
		local health = collider:GetAttribute("Health") - dmg
		if health <= 0 then
			glass[collider] = nil
			collider:Destroy()
		else
			collider:SetAttribute("Health", health)
			collider.Transparency = 0.61
		end
		publish()
		return true, "Glass"
	end
	if not collider:IsDescendantOf(structure) then
		return false, "Concrete"
	end
	local folder = collider
	repeat
		folder = folder.Parent
	until folder.Parent == structure
	local member = members[folder.Name]
	if not member then
		return false, "Concrete"
	end
	local matKind = member.materialKind or "Concrete"
	local mat = Materials.Get(matKind)
	local mult = if sourceKind == "Sledge" then mat.SledgeMultiplier else mat.RifleMultiplier
	local finalDamage = (baseDamage or 5) * mult
	local finalRadius = (baseRadius or 1.65) * mat.RadiusMultiplier

	-- Move the sphere within the struck face so both voxel layers can erode from a rifle or sledge hit.
	local normal = impact.Normal
	local size = member.data.Extents
	local depth = (
		math.abs(normal.X) * size.X
		+ math.abs(normal.Y) * size.Y
		+ math.abs(normal.Z) * size.Z
	) * 0.5
	local result =
		member.apply(impact.Position - normal * math.min(depth, 1.75), finalRadius, finalDamage)
	if result.RemovedCells > 0 then
		if member.data.Role == "Pillar" then
			updateSupports()
		end
		publish()
	end
	return result.DamagedCells > 0, matKind
end

reset()
ReplicatedStorage.FpsSpike:SetAttribute("ArenaMode", true)
Combat.Start({
	SpawnFor = function(player)
		return if player.UserId % 2 == 0 then north else south
	end,
	Reset = reset,
	WorldHit = worldHit,
})
