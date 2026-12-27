local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
if not RunService:IsStudio() then
	return
end

local Combat = require(script.Parent.Combat)
local VoxelMember = require(script.Parent.VoxelMember)
local SupportGraph = require(script.Parent.VoxelLegacy.SupportGraph)
local GridCodec = require(script.Parent.VoxelLegacy.GridCodec)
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

local falling = Instance.new("Folder")
falling.Name = "Falling"
falling.Parent = arena

local marks = Instance.new("Folder")
marks.Name = "DamageMarks"
marks.Parent = arena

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
local floor = part(fixed, "Floor", Vector3.new(0, -1, 5), Vector3.new(100, 2, 90), ground)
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
local graphMembers = {}
local ports
local detachedCells = 0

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
	local platformAlive = false
	for _, bayName in { "Platform_W", "Platform_CW", "Platform_CE", "Platform_E", "Platform" } do
		local bay = graphMembers[bayName]
		if bay and SupportGraph.AnalyzeMember(bay).TotalSolidCells > 0 then
			platformAlive = true
			break
		end
	end
	arena:SetAttribute("UpperStanding", platformAlive)
	arena:SetAttribute("DetachedCells", detachedCells)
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
	local apply, data, detach = VoxelMember.Create(structure, definition, color)
	members[definition[1]] = { apply = apply, data = data, detach = detach, materialKind = matKind }
	graphMembers[definition[1]] = data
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
	falling:ClearAllChildren()
	marks:ClearAllChildren()
	table.clear(graphMembers)
	detachedCells = 0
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
	-- 4 pilares modulares + 4 lajes independentes para sustentação parcial real
	add({ "PillarWest", Vector3.new(-20, 5.5, 4), Vector3.new(4, 11, 4), "Pillar" }, "Concrete")
	add({ "PillarCenterWest", Vector3.new(-8, 5.5, 11), Vector3.new(3, 11, 3), "Pillar" }, "Brick")
	add({ "PillarCenterEast", Vector3.new(8, 5.5, 11), Vector3.new(3, 11, 3), "Pillar" }, "Brick")
	add({ "PillarEast", Vector3.new(18, 5.5, 4), Vector3.new(4, 11, 4), "Pillar" }, "Concrete")

	add({ "Platform_W", Vector3.new(-18, SLAB_Y, 7), Vector3.new(12, 1, 16), "Slab" }, "Concrete")
	add({ "Platform_CW", Vector3.new(-6, SLAB_Y, 7), Vector3.new(12, 1, 16), "Slab" }, "Concrete")
	add({ "Platform_CE", Vector3.new(6, SLAB_Y, 7), Vector3.new(12, 1, 16), "Slab" }, "Concrete")
	add({ "Platform_E", Vector3.new(18, SLAB_Y, 7), Vector3.new(12, 1, 16), "Slab" }, "Concrete")

	-- Cobertura industrial costeira (telhado acessível + parapeitos)
	local roofY = SLAB_Y + 11.5
	add(
		{ "Roof_W", Vector3.new(-12, roofY, 7), Vector3.new(22, 1, 14), "Slab" },
		"ReinforcedConcrete"
	)
	add({ "Roof_E", Vector3.new(12, roofY, 7), Vector3.new(22, 1, 14), "Slab" }, "Metal")
	add(
		{ "RoofParapetFront", Vector3.new(0, roofY + 2, 0), Vector3.new(44, 3, 1), "Wall" },
		"Brick"
	)
	add(
		{ "RoofParapetBack", Vector3.new(0, roofY + 2, 14), Vector3.new(44, 3, 1), "Wall" },
		"Brick"
	)

	-- Marcadores visuais de pontos de gancho (âncoras costeiras industriais)
	local trimAmber = part(
		structure,
		"GrappleTrim_SW",
		Vector3.new(-21, SLAB_Y + 1, 0),
		Vector3.new(2, 1.2, 1.2),
		amber
	)
	trimAmber.Material = Enum.Material.Metal
	local trimEast = part(
		structure,
		"GrappleTrim_NE",
		Vector3.new(21, SLAB_Y + 1, 14),
		Vector3.new(2, 1.2, 1.2),
		amber
	)
	trimEast.Material = Enum.Material.Metal
	local trimRoof = part(
		structure,
		"GrappleTrim_Roof",
		Vector3.new(0, roofY + 3.2, 0),
		Vector3.new(3, 1.0, 1.0),
		amber
	)
	trimRoof.Material = Enum.Material.Metal

	pane("Glass", 3.65)
	pane("UpperGlass", 15.65)

	-- Camada arquitetônica cosmética real (PrefabBuilding_C sem colisores invisíveis)
	local archAssets = game:GetService("ServerStorage"):FindFirstChild("ArchAssets")
	local prefabC = archAssets and archAssets:FindFirstChild("PrefabBuilding_C")
	if prefabC and prefabC:IsA("Model") then
		local cosmeticRef = prefabC:Clone()
		cosmeticRef.Name = "CoastalRef_PrefabBuilding_C"
		for _, desc in cosmeticRef:GetDescendants() do
			if desc:IsA("BasePart") then
				desc.Anchored = true
				desc.CanCollide = false
				desc.CanQuery = false
				desc.CanTouch = false
			end
		end
		local _, refSize = cosmeticRef:GetBoundingBox()
		local targetHeight = 26
		if refSize.Y > 0.1 then
			cosmeticRef:ScaleTo(cosmeticRef:GetScale() * (targetHeight / refSize.Y))
		end
		cosmeticRef:PivotTo(CFrame.new(-36, targetHeight * 0.5, -34))
		cosmeticRef.Parent = structure
	end

	-- Bancada experimental de materiais (lado oeste da arena)
	for _, b in BENCH_DEFS do
		add({ b.Name, Vector3.new(-38, 4, b.Z), Vector3.new(2, 8, 6), "Wall" }, b.Kind)
	end
	pane("BenchGlass", 3.65, -38, 30, "Glass")

	local foundation = table.clone(graphMembers.Platform)
	foundation.MemberId, foundation.Role, foundation.IsFoundation = "Ground", "Foundation", true
	foundation.OriginCFrame, foundation.Extents, foundation.CellPitch =
		floor.CFrame, floor.Size, floor.Size
	foundation.GridX, foundation.GridY, foundation.GridZ = 1, 1, 1
	foundation.Chunks = GridCodec.CreateMemberChunks(1, 1, 1)
	graphMembers.Ground = foundation
	ports = SupportGraph.BuildContactPorts(graphMembers)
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
end

local function release(model)
	local primary
	for _, fragment in model:GetChildren() do
		fragment.CanCollide = false
		fragment.CanQuery = false
		fragment.CanTouch = false
		if primary then
			local weld = Instance.new("WeldConstraint")
			weld.Part0, weld.Part1 = primary, fragment
			weld.Parent = primary
		else
			primary = fragment
		end
	end
	if not primary then
		model:Destroy()
		return
	end
	for _, fragment in model:GetChildren() do
		fragment.Anchored = false
	end
	model.Parent = falling
	primary:SetNetworkOwner(nil)
	primary.AssemblyAngularVelocity = Vector3.new(0.7, 0.18, 0.32)
	Debris:AddItem(model, 1.6)
end

local function collapse()
	local evaluation = SupportGraph.EvaluateBuilding(graphMembers, ports, {}, {}, 0)
	for _, island in evaluation.DisconnectedIslands do
		local model = Instance.new("Model")
		model.Name = "Detached"
		for name, cells in island.CellsByMember do
			members[name].detach(cells, model)
		end
		detachedCells += island.TotalSolidCells
		release(model)
	end
	local upstairs = structure:FindFirstChild("UpperGlass")
	if upstairs and SupportGraph.AnalyzeMember(graphMembers.Platform).TotalSolidCells == 0 then
		local model = Instance.new("Model")
		model.Name = "DetachedGlass"
		glass[upstairs] = nil
		upstairs.Parent = model
		release(model)
	end
	updateSupports()
end

local function refreshMarks()
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { structure }
	for _, mark in marks:GetChildren() do
		local normal = mark.CFrame.RightVector
		if not workspace:Raycast(mark.Position + normal * 0.08, -normal * 0.16, params) then
			mark:Destroy()
		end
	end
end

local function markImpact(folder, impact, damage)
	local p, n = impact.Position, impact.Normal
	local mark
	for _, existing in marks:GetChildren() do
		if
			existing:GetAttribute("Member") == folder.Name
			and existing.CFrame.RightVector:Dot(n) > 0.99
			and (existing.Position - p).Magnitude < 0.6
		then
			mark = existing
			break
		end
	end
	local damageSoFar = (mark and mark:GetAttribute("SurfaceDamage") or 0) + damage
	if not mark then
		local up = if math.abs(n.Y) > 0.9 then Vector3.xAxis else Vector3.yAxis
		local tangent = (up - n * up:Dot(n)).Unit
		mark =
			part(marks, "SledgeScar", p, Vector3.new(0.02, 0.6, 0.47), Color3.fromRGB(42, 39, 36))
		mark.Shape = Enum.PartType.Cylinder
		mark.CFrame = CFrame.fromMatrix(p + n * 0.012, n, tangent)
		mark.CanCollide, mark.CanQuery, mark.CanTouch = false, false, false
		mark:SetAttribute("Member", folder.Name)
	end
	local wear = math.clamp(damageSoFar / 100, 0, 1)
	mark:SetAttribute("SurfaceDamage", damageSoFar)
	mark.Transparency = 0.64 - 0.47 * wear
	mark.Size = Vector3.new(0.02, 0.4 + wear * 0.76, 0.3 + wear * 0.58)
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
	local localized = sourceKind == "Sledge"
	local inset = if localized then math.min(depth, 0.52) else math.min(depth, 1.75)
	local result =
		member.apply(impact.Position - normal * inset, finalRadius, finalDamage, localized)
	if localized and result.DamagedCells > 0 then
		markImpact(folder, impact, finalDamage)
	end
	if result.RemovedCells > 0 then
		collapse()
		refreshMarks()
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
