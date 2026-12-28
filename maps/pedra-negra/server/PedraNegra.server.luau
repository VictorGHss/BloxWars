--!strict

-- MAP-01 — Ilha de Pedra Negra (Blockout 1600 x 930 studs, 3 níveis, 5 objetivos Conquista)
-- Separado da arena de regressão; reutiliza Combat, VoxelMember, SupportGraph e Materials existentes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Combat = require(script.Parent.Combat)
local VoxelMember = require(script.Parent.VoxelMember)
local StructuralCapacity = require(script.Parent.StructuralCapacity)
local Materials = require(ReplicatedStorage:WaitForChild("FpsSpike"):WaitForChild("Materials"))

local mapFolder = Instance.new("Folder")
mapFolder.Name = "IlhaDePedraNegra"
mapFolder.Parent = workspace

local terrainFolder = Instance.new("Folder")
terrainFolder.Name = "TerrainBlockout"
terrainFolder.Parent = mapFolder

local objectivesFolder = Instance.new("Folder")
objectivesFolder.Name = "Objectives"
objectivesFolder.Parent = mapFolder

local blockoutFolder = Instance.new("Folder")
blockoutFolder.Name = "StaticBlockout"
blockoutFolder.Parent = mapFolder

local destructibleFolder = Instance.new("Folder")
destructibleFolder.Name = "Destructible"
destructibleFolder.Parent = mapFolder

local COL_OCEAN = Color3.fromRGB(22, 48, 68)
local COL_ROCK_LOW = Color3.fromRGB(58, 66, 70)
local COL_ROCK_MID = Color3.fromRGB(76, 84, 86)
local COL_ROCK_HIGH = Color3.fromRGB(94, 102, 104)
local COL_ROAD = Color3.fromRGB(44, 48, 52)
local COL_DOCK = Color3.fromRGB(112, 88, 64)
local COL_WALL = Color3.fromRGB(118, 130, 136)
local COL_BRICK = Color3.fromRGB(148, 82, 66)
local COL_TEAL = Color3.fromRGB(72, 198, 180)
local COL_AMBER = Color3.fromRGB(232, 162, 74)
local COL_GLASS = Color3.fromRGB(145, 224, 236)

local function makePart(
	parent: Instance,
	name: string,
	pos: Vector3,
	size: Vector3,
	color: Color3,
	material: Enum.Material?,
	isSpawn: boolean?
): BasePart
	local p = if isSpawn then Instance.new("SpawnLocation") else Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.Position = pos
	p.Color = color
	p.Material = material or Enum.Material.Concrete
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function makeRamp(
	parent: Instance,
	name: string,
	fromPos: Vector3,
	toPos: Vector3,
	width: number,
	color: Color3
)
	local delta = toPos - fromPos
	local len = delta.Magnitude
	local mid = (fromPos + toPos) * 0.5
	local wedge = Instance.new("Part")
	wedge.Name = name
	wedge.Anchored = true
	wedge.Size = Vector3.new(width, 2, len)
	wedge.CFrame = CFrame.lookAt(mid, toPos)
	wedge.Color = color
	wedge.Material = Enum.Material.Asphalt
	wedge.Parent = parent
end

-- Oceano e base irregular da ilha (3 níveis escalonados)
makePart(
	terrainFolder,
	"Ocean",
	Vector3.new(0, -8, 0),
	Vector3.new(3400, 4, 2600),
	COL_OCEAN,
	Enum.Material.Water
)

-- Nível 0 — Costa e praias (~1560 x 900) — offsets Y evitam z-fighting entre placas
makePart(
	terrainFolder,
	"Island_L0_Main",
	Vector3.new(0, -2, 0),
	Vector3.new(1500, 4, 820),
	COL_ROCK_LOW,
	Enum.Material.Slate
)
makePart(
	terrainFolder,
	"Island_L0_WestLobe",
	Vector3.new(-780, -2, 90),
	Vector3.new(60, 4, 520),
	COL_ROCK_LOW,
	Enum.Material.Slate
)
makePart(
	terrainFolder,
	"Island_L0_EastLobe",
	Vector3.new(780, -2, -90),
	Vector3.new(60, 4, 520),
	COL_ROCK_LOW,
	Enum.Material.Slate
)
makePart(
	terrainFolder,
	"Island_L0_DockA",
	Vector3.new(-460, -0.76, 380),
	Vector3.new(240, 2, 160),
	COL_DOCK,
	Enum.Material.WoodPlanks
)

-- Nível 1 — Terraço de infraestrutura (Y = 18)
makePart(
	terrainFolder,
	"Island_L1_Main",
	Vector3.new(0, 8, -50),
	Vector3.new(980, 20, 500),
	COL_ROCK_MID,
	Enum.Material.Slate
)

-- The quay stays on the coast, outside the elevated terrace.
makePart(
	terrainFolder,
	"TerraceSouth",
	Vector3.new(75, 8, 230),
	Vector3.new(830, 20, 60),
	COL_ROCK_MID,
	Enum.Material.Slate
)
makePart(
	terrainFolder,
	"TerraceBunker",
	Vector3.new(510, 8, -190),
	Vector3.new(40, 20, 112),
	COL_ROCK_MID,
	Enum.Material.Slate
)

-- Nível 2 — Platô prisional central elevado (Y = 38)
makePart(
	terrainFolder,
	"Island_L2_Plateau",
	Vector3.new(0, 28, 0),
	Vector3.new(440, 20, 280),
	COL_ROCK_HIGH,
	Enum.Material.Slate
)

-- Estrada principal + rampas de veículos e infantaria entre os 3 níveis
makeRamp(
	terrainFolder,
	"Ramp_HQW_To_L1",
	Vector3.new(-620, 0, -40),
	Vector3.new(-480, 18, -40),
	28,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_HQE_To_L1",
	Vector3.new(620, 0, 40),
	Vector3.new(480, 18, 40),
	28,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_A_To_L1",
	Vector3.new(-430, 0, 260),
	Vector3.new(-334, 18, 226),
	24,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_L1_To_C_West",
	Vector3.new(-320, 18, 0),
	Vector3.new(-215, 38, 0),
	26,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_L1_To_C_East",
	Vector3.new(320, 18, 0),
	Vector3.new(215, 38, 0),
	26,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_L1_To_C_North",
	Vector3.new(0, 18, -240),
	Vector3.new(0, 38, -135),
	18,
	COL_ROAD
)
makeRamp(
	terrainFolder,
	"Ramp_L1_To_C_South",
	Vector3.new(0, 18, 240),
	Vector3.new(0, 38, 135),
	18,
	COL_ROAD
)

-- HQs opostas com SpawnLocations e Helipontos
local hqWest = makePart(
	terrainFolder,
	"HQ_West_Spawn",
	Vector3.new(-710, 0.5, 90),
	Vector3.new(16, 1, 16),
	COL_TEAL,
	Enum.Material.Concrete,
	true
) :: SpawnLocation
local hqEast = makePart(
	terrainFolder,
	"HQ_East_Spawn",
	Vector3.new(710, 0.5, -90),
	Vector3.new(16, 1, 16),
	COL_AMBER,
	Enum.Material.Concrete,
	true
) :: SpawnLocation
hqWest.Duration = 0
hqEast.Duration = 0
hqEast.CFrame *= CFrame.Angles(0, math.pi, 0)

-- Helipontos (HQs)
makePart(
	blockoutFolder,
	"Helipad_West",
	Vector3.new(-710, 0.2, 160),
	Vector3.new(54, 0.4, 54),
	COL_ROAD,
	Enum.Material.Asphalt
)
makePart(
	blockoutFolder,
	"Helipad_East",
	Vector3.new(710, 0.2, -160),
	Vector3.new(54, 0.4, 54),
	COL_ROAD,
	Enum.Material.Asphalt
)

-- Marcadores reutilizáveis para futuro modo Conquista
local function addObjective(id: string, title: string, pos: Vector3, color: Color3)
	local zone = Instance.new("Part")
	zone.Name = "Objective_" .. id
	zone.Shape = Enum.PartType.Cylinder
	zone.Anchored = true
	zone.CanCollide = false
	zone.CanQuery = false
	zone.CanTouch = false
	zone.Transparency = 0.72
	zone.Material = Enum.Material.Neon
	zone.Color = color
	zone.Size = Vector3.new(0.6, 48, 48)
	zone.CFrame = CFrame.new(pos + Vector3.new(0, 0.4, 0)) * CFrame.Angles(0, 0, math.pi * 0.5)
	zone:SetAttribute("SectorId", id)
	zone:SetAttribute("SectorName", title)
	zone.Parent = objectivesFolder

	local beacon = makePart(
		objectivesFolder,
		"Beacon_" .. id,
		pos + Vector3.new(0, 28, 0),
		Vector3.new(1.5, 56, 1.5),
		color,
		Enum.Material.Neon
	)
	beacon.CanCollide = false
	beacon.CanQuery = false
	beacon.Transparency = 0.55
end

-- Setor A — Cais de Carga (Nível 0)
addObjective("A", "Cais de Carga", Vector3.new(-460, 0, 240), COL_TEAL)
makePart(
	blockoutFolder,
	"A_Container_1",
	Vector3.new(-500, 6, 220),
	Vector3.new(14, 12, 34),
	COL_BRICK,
	Enum.Material.Metal
)
makePart(
	blockoutFolder,
	"A_Container_2",
	Vector3.new(-420, 6, 288),
	Vector3.new(34, 12, 14),
	COL_WALL,
	Enum.Material.Metal
)
makePart(
	blockoutFolder,
	"A_CraneBase",
	Vector3.new(-480, 18.24, 340),
	Vector3.new(12, 36, 12),
	COL_AMBER,
	Enum.Material.Metal
)

-- Setor B — Usina Térmica (Nível 1)
addObjective("B", "Usina Térmica", Vector3.new(-260, 18, -190), COL_TEAL)
makePart(
	blockoutFolder,
	"B_Chimney_1",
	Vector3.new(-300, 56, -245),
	Vector3.new(12, 76, 12),
	COL_BRICK
)
makePart(
	blockoutFolder,
	"B_Chimney_2",
	Vector3.new(-220, 56, -245),
	Vector3.new(12, 76, 12),
	COL_BRICK
)

-- Setor C — Bloco Prisional (Nível 2 — ÁREA DESTRUTÍVEL VOXEL REPRESENTATIVA)
addObjective("C", "Bloco Prisional", Vector3.new(0, 38, 0), COL_AMBER)

-- Setor D — Alojamentos (Nível 1)
addObjective("D", "Alojamentos", Vector3.new(280, 18, 190), COL_AMBER)
makePart(
	blockoutFolder,
	"D_Barracks_2",
	Vector3.new(330, 28, 165),
	Vector3.new(28, 20, 58),
	COL_WALL
)

-- Setor E — Casamata e Farol (Nível 1/Costa Leste)
addObjective("E", "Casamata e Farol", Vector3.new(500, 18, -190), COL_AMBER)
makePart(
	blockoutFolder,
	"E_LighthouseTower",
	Vector3.new(540, 40, -220),
	Vector3.new(16, 80, 16),
	COL_WALL
)
local lightCap = makePart(
	blockoutFolder,
	"E_LighthouseBeacon",
	Vector3.new(540, 84, -220),
	Vector3.new(10, 8, 10),
	COL_AMBER,
	Enum.Material.Neon
)
lightCap.CanQuery = false

-- Sistema destrutível representativo no Setor C (reutiliza VoxelMember + SupportGraph + Materials)
local SupportGraph = require(script.Parent.VoxelLegacy.SupportGraph)
local GridCodec = require(script.Parent.VoxelLegacy.GridCodec)
local members = {}
local buildings = {}
local falling = Instance.new("Folder")
falling.Name = "Falling"
falling.Parent = mapFolder
local function release(island)
	local model = Instance.new("Model")
	model.Name = "Detached"
	for name, cells in island.CellsByMember do
		members[name].detach(cells, model)
	end
	local primary
	for _, part in model:GetChildren() do
		part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
		if primary then
			local weld = Instance.new("WeldConstraint")
			weld.Part0, weld.Part1, weld.Parent = primary, part, primary
		else
			primary = part
		end
		part.Anchored = false
	end
	if primary then
		model.Parent = falling
		primary:SetNetworkOwner(nil)
		primary.AssemblyAngularVelocity = Vector3.new(0.4, 0.2, 0.65)
		game:GetService("Debris"):AddItem(model, 1.8)
	else
		model:Destroy()
	end
end

local function settle(building, elapsed)
	local result =
		SupportGraph.EvaluateBuilding(building.graph, building.ports, {}, building.timers, elapsed)
	for _, island in result.DisconnectedIslands do
		release(island)
	end
	for _, island in result.FailedOverloadIslands do
		release(island)
	end
	if #result.FailedOverloadIslands > 0 then
		settle(building, 0)
		return
	end
	if #result.OverloadedIds > 0 and not building.pending then
		building.pending = true
		task.delay(0.16, function()
			if buildings[building.id] ~= building then
				return
			end
			building.pending = false
			settle(building, 0.16)
		end)
	end
end

local function foundation(id, center, size)
	local graph = buildings[id].graph
	local ground = table.clone(select(2, next(graph)))
	ground.MemberId, ground.Role, ground.IsFoundation = "Ground", "Foundation", true
	ground.OriginCFrame, ground.Extents, ground.CellPitch = CFrame.new(center), size, size
	ground.GridX, ground.GridY, ground.GridZ = 1, 1, 1
	ground.Chunks = GridCodec.CreateMemberChunks(1, 1, 1)
	graph.Ground = ground
	local ports = {}
	for _, port in SupportGraph.BuildContactPorts(graph) do
		-- Each slab bay needs its own support. A neighbouring bay is not a cantilever.
		if
			not (
				port.IsHorizontal
				and graph[port.FromMemberId].Role == "Slab"
				and graph[port.ToMemberId].Role == "Slab"
			)
		then
			table.insert(ports, port)
		end
	end
	buildings[id].ports = ports
end
local glass = {}
local GLASS_HEALTH = 36

local kit = game:GetService("ServerStorage"):FindFirstChild("ModularBuildingKit")
local trim = require(script.Parent.ArchitectureFinish).Create(kit)
local function addVoxel(def: { any }, matKind: string)
	local color = if matKind == "Brick" then COL_BRICK else COL_WALL
	local finish = trim(
		if def[4] == "Pillar" then "PillarWest" elseif def[4] == "Slab" then "Platform_W" else "Wall"
	)
	local function surface(part, member)
		if finish and member.Extents.X > member.Extents.Z * 0.5 then
			finish(part, member)
		end
		part.Material = if matKind == "Wood"
			then Enum.Material.WoodPlanks
			elseif matKind == "Metal" then Enum.Material.Metal
			elseif matKind == "Brick" then Enum.Material.Brick
			else Enum.Material.Concrete
		part.Color = if matKind == "Wood"
			then COL_DOCK
			elseif matKind == "ReinforcedConcrete" then COL_ROCK_HIGH
			else color
	end
	local apply, data, detach = VoxelMember.Create(destructibleFolder, def, color, surface)
	local id = string.split(def[1], "_")[1]
	local building = buildings[id] or { id = id, graph = {}, ports = {}, timers = {} }
	buildings[id] = building
	data.BuildingId = id
	data.SelfWeight = data.GridX * data.GridY * data.GridZ * 0.1
	local threshold = StructuralCapacity.GetThresholds(matKind)
	data.IntactCapacity = if data.Role == "Pillar"
		then data.GridX * data.GridZ * 3.1 / threshold.MinCrossSectionRatio
		else 10000
	building.graph[def[1]] = data
	members[def[1]] =
		{ apply = apply, data = data, detach = detach, materialKind = matKind, building = building }
end

local function addPane(name: string, pos: Vector3, size: Vector3)
	local pane = makePart(destructibleFolder, name, pos, size, COL_GLASS, Enum.Material.Glass)
	pane.Transparency = 0.42
	pane:SetAttribute("Health", GLASS_HEALTH)
	pane:SetAttribute("MaterialKind", "Glass")
	glass[pane] = true
end

-- Each sector owns independent contacts, overload timers and a local foundation.
local function shelter(id, origin, width, depth, height, material)
	local function add(name, x, y, z, sx, sy, sz, role, kind)
		addVoxel(
			{ id .. "_" .. name, origin + Vector3.new(x, y, z), Vector3.new(sx, sy, sz), role },
			kind
		)
	end
	local halfX, halfZ = width / 2, depth / 2
	local jamb = (width - 10) / 2
	add("Rear", 0, height / 2, -halfZ + 1, width, height, 2, "Wall", material)
	for _, side in { -1, 1 } do
		local suffix = if side < 0 then "W" else "E"
		add(
			"Facade" .. suffix,
			side * (5 + jamb / 2),
			height / 2,
			halfZ - 1,
			jamb,
			height,
			2,
			"Wall",
			material
		)
		add(
			"Side" .. suffix,
			side * (halfX - 1),
			height / 2,
			0,
			2,
			height,
			depth - 4,
			"Wall",
			material
		)
		for _, z in { -1, 1 } do
			add(
				"Post" .. suffix .. tostring(z),
				side * (halfX - 4),
				height / 2,
				z * (halfZ - 4),
				4,
				height,
				4,
				"Pillar",
				"Concrete"
			)
		end
		add(
			"Roof" .. suffix,
			side * width / 4,
			height + 0.5,
			0,
			width / 2,
			1,
			depth,
			"Slab",
			"Concrete"
		)
	end
	foundation(id, origin - Vector3.yAxis * 0.5, Vector3.new(width, 1, depth))
end

local function resetStructures()
	destructibleFolder:ClearAllChildren()
	falling:ClearAllChildren()
	table.clear(buildings)
	for key in destructibleFolder:GetAttributes() do
		destructibleFolder:SetAttribute(key, nil)
	end
	table.clear(members)
	table.clear(glass)

	shelter("A", Vector3.new(-460, 0, 210), 38, 26, 12, "Wood")
	shelter("B", Vector3.new(-260, 18, -230), 56, 36, 18, "Metal")
	shelter("D", Vector3.new(250, 18, 225), 46, 28, 14, "Brick")
	shelter("E", Vector3.new(463, 18, -180), 40, 32, 10, "ReinforcedConcrete")
	local baseY = 38
	-- Paredes principais destrutíveis do Bloco Prisional
	addVoxel(
		{ "C_Wall_N", Vector3.new(0, baseY + 6, -24), Vector3.new(44, 12, 2), "Wall" },
		"Concrete"
	)
	addVoxel(
		{ "C_Wall_S", Vector3.new(-12, baseY + 6, 24), Vector3.new(20, 12, 2), "Wall" },
		"Brick"
	)
	addVoxel(
		{ "C_Wall_SR", Vector3.new(14, baseY + 6, 24), Vector3.new(16, 12, 2), "Wall" },
		"Brick"
	)
	addVoxel(
		{ "C_Pillar_NW", Vector3.new(-20, baseY + 6, -20), Vector3.new(4, 12, 4), "Pillar" },
		"Concrete"
	)
	addVoxel(
		{ "C_Pillar_NE", Vector3.new(20, baseY + 6, -20), Vector3.new(4, 12, 4), "Pillar" },
		"Concrete"
	)
	addVoxel(
		{ "C_Pillar_SW", Vector3.new(-20, baseY + 6, 20), Vector3.new(4, 12, 4), "Pillar" },
		"Concrete"
	)
	addVoxel(
		{ "C_Pillar_SE", Vector3.new(20, baseY + 6, 20), Vector3.new(4, 12, 4), "Pillar" },
		"Concrete"
	)
	-- Laje modular (2º piso)
	addVoxel(
		{ "C_Slab_W", Vector3.new(-11, baseY + 12.5, 0), Vector3.new(22, 1, 44), "Slab" },
		"Concrete"
	)
	addVoxel(
		{ "C_Slab_E", Vector3.new(11, baseY + 12.5, 0), Vector3.new(22, 1, 44), "Slab" },
		"Concrete"
	)
	addVoxel({ "C_Anchor", Vector3.new(20, baseY + 14, 0), Vector3.new(3, 2, 3), "Wall" }, "Metal")
	foundation("C", Vector3.new(0, baseY - 0.5, 0), Vector3.new(50, 1, 54))
	-- Janelas quebráveis
	addPane("C_Glass_S", Vector3.new(2, baseY + 6, 24), Vector3.new(8, 7, 0.3))
end

local surfaceSounds = {
	[Enum.Material.WoodPlanks] = "Wood",
	[Enum.Material.Wood] = "Wood",
	[Enum.Material.Metal] = "Metal",
	[Enum.Material.Brick] = "Brick",
	[Enum.Material.Glass] = "Glass",
	[Enum.Material.Ground] = "Dirt",
	[Enum.Material.Grass] = "Dirt",
	[Enum.Material.Sand] = "Dirt",
	[Enum.Material.Slate] = "Dirt", -- Island blockout
}

local function worldHit(
	impact: RaycastResult,
	baseDamage: number?,
	baseRadius: number?,
	sourceKind: string?
): (boolean, string)
	local collider = impact.Instance
	if glass[collider] then
		local mat = Materials.Get("Glass")
		local mult = if sourceKind == "Sledge" then mat.SledgeMultiplier else mat.RifleMultiplier
		local health = (collider:GetAttribute("Health") :: number) - (baseDamage or 5) * mult
		if health <= 0 then
			glass[collider] = nil
			collider:Destroy()
		else
			collider:SetAttribute("Health", health)
			collider.Transparency = 0.65
		end
		return true, "Glass"
	end
	if not collider:IsDescendantOf(destructibleFolder) then
		return false, surfaceSounds[impact.Material] or "Concrete"
	end
	local folder: Instance = collider
	while folder.Parent and folder.Parent ~= destructibleFolder do
		folder = folder.Parent
	end
	local member = members[folder.Name]
	if not member then
		return false, "Concrete"
	end
	local matKind = member.materialKind or "Concrete"
	local mat = Materials.Get(matKind)
	local mult = if sourceKind == "Sledge" then mat.SledgeMultiplier else mat.RifleMultiplier
	local started = os.clock()
	local result = member.apply(
		impact.Position - impact.Normal * 1.25,
		(baseRadius or 1.65) * mat.RadiusMultiplier,
		(baseDamage or 5) * mult,
		sourceKind == "Sledge"
	)
	if result.RemovedCells > 0 and member.data.Role == "Pillar" then
		local isCapable, minCross, solidRatio =
			StructuralCapacity.EvaluateSupport(member.data, matKind)
		if not isCapable then
			member.data.IntactCapacity = 0
			destructibleFolder:SetAttribute("PillarLost_" .. folder.Name, true)
			destructibleFolder:SetAttribute(
				"PillarCross_" .. folder.Name,
				math.round(minCross * 100) / 100
			)
			destructibleFolder:SetAttribute(
				"PillarSolid_" .. folder.Name,
				math.round(solidRatio * 100) / 100
			)
		end
	end
	if result.RemovedCells > 0 then
		settle(member.building, 0)
	end
	destructibleFolder:SetAttribute(
		"LastImpactMs",
		math.round((os.clock() - started) * 100000) / 100
	)
	return result.DamagedCells > 0, matKind
end

resetStructures()
local resetEvent = game:GetService("ServerStorage"):FindFirstChild("ConquestResetEvent")
if not resetEvent then
	resetEvent = Instance.new("BindableEvent")
	resetEvent.Name = "ConquestResetEvent"
	resetEvent.Parent = game:GetService("ServerStorage")
end
(resetEvent :: BindableEvent).Event:Connect(resetStructures)
ReplicatedStorage.FpsSpike:SetAttribute("ArenaMode", true)
Combat.Start({
	SpawnFor = function(player: Player)
		return if player.Team and player.Team.Name == "Bravo" then hqEast else hqWest
	end,
	Reset = resetStructures,
	WorldHit = worldHit,
})
