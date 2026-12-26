--!strict

-- TestRangeBuilder.luau
-- Idempotent dev test-range generator for Roblox Studio Command Bar or ServerScript.
-- Builds SmoothTerrain strips (Grass/Sand/Asphalt), a destructible house, a 2-story
-- destructible building with StructuralColumn pillars, NoBuildZones, VehicleSpawns,
-- Objectives, and a SpawnLocation (Doc 07 Sec 3, TEC-02/03/04).

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

export type BuildOptions = {
	Origin: Vector3?,
	ClearExisting: boolean?,
	ClearTerrain: boolean?,
}

export type BuildResult = {
	Root: Folder,
	House: Model,
	Building: Model,
	NoBuildZonesCount: number,
	Spawn: SpawnLocation,
}

local GENERATED_ATTR = "TestRangeGenerated"
local MAX_DIG_DEPTH = 12
local TERRAIN_THICKNESS = 24
local TERRAIN_LENGTH = 160
local GRASS_WIDTH = 120
local SAND_WIDTH = 48
local ASPHALT_WIDTH = 36
local TOTAL_TERRAIN_WIDTH = GRASS_WIDTH + SAND_WIDTH + ASPHALT_WIDTH

local MANAGED_FOLDER_NAMES = table.freeze({
	"DestructibleHouses",
	"DestructibleBuildings",
	"NoBuildZones",
	"VehicleSpawns",
	"Objectives",
})

local TestRangeBuilder = {}

local function markGenerated(instance: Instance)
	instance:SetAttribute(GENERATED_ATTR, true)
end

local function ensureFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function createPart(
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
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	markGenerated(part)
	part.Parent = parent
	return part
end

local function createGroundMarker(
	name: string,
	text: string,
	position: Vector3,
	color: Color3,
	parent: Instance
): Part
	local marker = createPart(
		name,
		Vector3.new(18, 0.25, 5),
		CFrame.new(position + Vector3.new(0, 0.125, 0)),
		color,
		Enum.Material.SmoothPlastic,
		parent
	)
	marker.CanCollide = false

	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "LabelGui"
	surfaceGui.Face = Enum.NormalId.Top
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	surfaceGui.PixelsPerStud = 20
	surfaceGui.Parent = marker

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = surfaceGui

	return marker
end

local function createNoBuildZone(
	name: string,
	size: Vector3,
	cframe: CFrame,
	reason: string,
	parent: Instance
): Part
	local zone = Instance.new("Part")
	zone.Name = name
	zone.Size = size
	zone.CFrame = cframe
	zone.Anchored = true
	zone.Transparency = 1
	zone.CanCollide = false
	zone.CanTouch = false
	zone.CanQuery = true
	zone.CastShadow = false
	zone:SetAttribute("ZoneReason", reason)
	markGenerated(zone)
	zone.Parent = parent
	return zone
end

local function buildTerrain(origin: Vector3, testRangeFolder: Folder)
	local terrain = Workspace.Terrain
	terrain:SetAttribute("MaxDigDepth", MAX_DIG_DEPTH)
	testRangeFolder:SetAttribute("MaxDigDepth", MAX_DIG_DEPTH)

	local centerY = origin.Y - (TERRAIN_THICKNESS * 0.5)
	local leftEdgeX = origin.X - (TOTAL_TERRAIN_WIDTH * 0.5)

	local grassCenterX = leftEdgeX + (GRASS_WIDTH * 0.5)
	local sandCenterX = leftEdgeX + GRASS_WIDTH + (SAND_WIDTH * 0.5)
	local asphaltCenterX = leftEdgeX + GRASS_WIDTH + SAND_WIDTH + (ASPHALT_WIDTH * 0.5)

	terrain:FillBlock(
		CFrame.new(grassCenterX, centerY, origin.Z),
		Vector3.new(GRASS_WIDTH, TERRAIN_THICKNESS, TERRAIN_LENGTH),
		Enum.Material.Grass
	)
	terrain:FillBlock(
		CFrame.new(sandCenterX, centerY, origin.Z),
		Vector3.new(SAND_WIDTH, TERRAIN_THICKNESS, TERRAIN_LENGTH),
		Enum.Material.Sand
	)
	terrain:FillBlock(
		CFrame.new(asphaltCenterX, centerY, origin.Z),
		Vector3.new(ASPHALT_WIDTH, TERRAIN_THICKNESS, TERRAIN_LENGTH),
		Enum.Material.Asphalt
	)

	testRangeFolder:SetAttribute("TerrainCenter", Vector3.new(origin.X, centerY, origin.Z))
	testRangeFolder:SetAttribute(
		"TerrainSize",
		Vector3.new(TOTAL_TERRAIN_WIDTH + 8, TERRAIN_THICKNESS + 8, TERRAIN_LENGTH + 8)
	)

	createGroundMarker(
		"Marker_Grass",
		"GRASS (DIGGABLE)",
		Vector3.new(grassCenterX, origin.Y, origin.Z + 62),
		Color3.fromRGB(58, 125, 68),
		testRangeFolder
	)
	createGroundMarker(
		"Marker_Sand",
		"SAND (DIGGABLE)",
		Vector3.new(sandCenterX, origin.Y, origin.Z + 62),
		Color3.fromRGB(184, 154, 92),
		testRangeFolder
	)
	createGroundMarker(
		"Marker_Asphalt",
		"ASPHALT (NO DIG)",
		Vector3.new(asphaltCenterX, origin.Y, origin.Z + 62),
		Color3.fromRGB(56, 60, 66),
		testRangeFolder
	)
end

local function buildDestructibleHouse(position: Vector3, parent: Folder): (Model, CFrame)
	local house = Instance.new("Model")
	house.Name = "TestHouse_01"
	house:SetAttribute("StructureType", "House")
	markGenerated(house)

	local width = 24
	local depth = 24
	local wallHeight = 12
	local wallThickness = 1.5
	local foundationHeight = 1
	local cols = 4
	local rows = 3

	local chunkWidth = width / cols
	local chunkHeight = wallHeight / rows
	local floorTopY = position.Y + foundationHeight

	local foundation = createPart(
		"Foundation",
		Vector3.new(width + 2, foundationHeight, depth + 2),
		CFrame.new(position.X, position.Y + foundationHeight * 0.5, position.Z),
		Color3.fromRGB(115, 118, 122),
		Enum.Material.Concrete,
		house
	)
	foundation:SetAttribute("IsFoundation", true)
	foundation:SetAttribute("Destructible", false)
	house.PrimaryPart = foundation

	local wallsFolder = Instance.new("Folder")
	wallsFolder.Name = "Walls"
	markGenerated(wallsFolder)
	wallsFolder.Parent = house

	local function addWallGrid(
		wallName: string,
		startCenter: Vector3,
		axisRight: Vector3,
		isXAligned: boolean,
		skipDoorway: boolean
	)
		for row = 1, rows do
			for col = 1, cols do
				if skipDoorway and (row == 1 or row == 2) and (col == 2 or col == 3) then
					continue
				end

				local offsetAlong = ((col - 0.5) - (cols * 0.5)) * chunkWidth
				local offsetUp = ((row - 0.5) * chunkHeight)
				local chunkPos = startCenter + axisRight * offsetAlong + Vector3.new(0, offsetUp, 0)
				local chunkSize = if isXAligned
					then Vector3.new(chunkWidth - 0.05, chunkHeight - 0.05, wallThickness)
					else Vector3.new(wallThickness, chunkHeight - 0.05, chunkWidth - 0.05)

				local chunk = createPart(
					string.format("Chunk_%s_%d_%d", wallName, row, col),
					chunkSize,
					CFrame.new(chunkPos),
					Color3.fromRGB(186, 152, 122),
					Enum.Material.Brick,
					wallsFolder
				)
				chunk:SetAttribute("DestructibleChunk", true)
				chunk:SetAttribute("MaxHP", 100)
				chunk:SetAttribute("HP", 100)
				chunk:SetAttribute("SledgehammerHits", 4)
				chunk:SetAttribute("StructureType", "House")
			end
		end
	end

	local halfW = (width - wallThickness) * 0.5
	local halfD = (depth - wallThickness) * 0.5

	addWallGrid("Front", Vector3.new(position.X, floorTopY, position.Z + halfD), Vector3.xAxis, true, true)
	addWallGrid("Back", Vector3.new(position.X, floorTopY, position.Z - halfD), Vector3.xAxis, true, false)
	addWallGrid("Left", Vector3.new(position.X - halfW, floorTopY, position.Z), Vector3.zAxis, false, false)
	addWallGrid("Right", Vector3.new(position.X + halfW, floorTopY, position.Z), Vector3.zAxis, false, false)

	local roof = createPart(
		"Roof",
		Vector3.new(width + 2, 1, depth + 2),
		CFrame.new(position.X, floorTopY + wallHeight + 0.5, position.Z),
		Color3.fromRGB(82, 74, 70),
		Enum.Material.Slate,
		house
	)
	roof:SetAttribute("Destructible", false)

	house.Parent = parent

	local doorwayCFrame = CFrame.new(position.X, floorTopY + chunkHeight, position.Z + halfD)
	return house, doorwayCFrame
end

local function buildDestructibleBuilding(position: Vector3, parent: Folder): (Model, CFrame)
	local building = Instance.new("Model")
	building.Name = "TestBuilding_01"
	building:SetAttribute("StructureType", "Building")
	building:SetAttribute("CollapseThresholdRatio", 0.35)
	building:SetAttribute("CollapseWarningSeconds", 1.75)
	markGenerated(building)

	local width = 36
	local depth = 24
	local floorHeight = 12
	local slabThickness = 1.5
	local wallThickness = 1.5
	local foundationHeight = 1
	local floors = 2

	local floor1BaseY = position.Y + foundationHeight
	local floor2SlabY = floor1BaseY + floorHeight + slabThickness * 0.5
	local floor2BaseY = floor1BaseY + floorHeight + slabThickness
	local roofY = floor2BaseY + floorHeight + slabThickness * 0.5
	local totalColumnHeight = (floorHeight * floors) + slabThickness

	local foundation = createPart(
		"Foundation",
		Vector3.new(width + 2, foundationHeight, depth + 2),
		CFrame.new(position.X, position.Y + foundationHeight * 0.5, position.Z),
		Color3.fromRGB(102, 106, 112),
		Enum.Material.Concrete,
		building
	)
	foundation:SetAttribute("IsFoundation", true)
	foundation:SetAttribute("Destructible", false)
	building.PrimaryPart = foundation

	local floor2Slab = createPart(
		"Floor_02_Slab",
		Vector3.new(width, slabThickness, depth),
		CFrame.new(position.X, floor2SlabY, position.Z),
		Color3.fromRGB(128, 132, 138),
		Enum.Material.Concrete,
		building
	)
	floor2Slab:SetAttribute("Destructible", false)

	local roofSlab = createPart(
		"Roof_Slab",
		Vector3.new(width + 1, slabThickness, depth + 1),
		CFrame.new(position.X, roofY, position.Z),
		Color3.fromRGB(92, 96, 102),
		Enum.Material.Concrete,
		building
	)
	roofSlab:SetAttribute("Destructible", false)

	local wallsFolder = Instance.new("Folder")
	wallsFolder.Name = "Walls"
	markGenerated(wallsFolder)
	wallsFolder.Parent = building

	local columnsFolder = Instance.new("Folder")
	columnsFolder.Name = "Columns"
	markGenerated(columnsFolder)
	columnsFolder.Parent = building

	local function addFloorWalls(floorIndex: number, baseY: number)
		local colsX = 6
		local colsZ = 4
		local rows = 2
		local panelWidthX = width / colsX
		local panelWidthZ = depth / colsZ
		local panelHeight = floorHeight / rows
		local halfW = (width - wallThickness) * 0.5
		local halfD = (depth - wallThickness) * 0.5

		for row = 1, rows do
			local y = baseY + (row - 0.5) * panelHeight
			for col = 1, colsX do
				local x = position.X + ((col - 0.5) - colsX * 0.5) * panelWidthX

				local isEntrance = floorIndex == 1 and (col == 3 or col == 4)
				if not isEntrance then
					local frontChunk = createPart(
						string.format("Wall_F%d_Front_%d_%d", floorIndex, row, col),
						Vector3.new(panelWidthX - 0.05, panelHeight - 0.05, wallThickness),
						CFrame.new(x, y, position.Z + halfD),
						Color3.fromRGB(168, 172, 178),
						Enum.Material.Concrete,
						wallsFolder
					)
					frontChunk:SetAttribute("DestructibleChunk", true)
					frontChunk:SetAttribute("MaxHP", 150)
					frontChunk:SetAttribute("HP", 150)
					frontChunk:SetAttribute("StructureType", "BuildingWall")
				end

				local backChunk = createPart(
					string.format("Wall_F%d_Back_%d_%d", floorIndex, row, col),
					Vector3.new(panelWidthX - 0.05, panelHeight - 0.05, wallThickness),
					CFrame.new(x, y, position.Z - halfD),
					Color3.fromRGB(168, 172, 178),
					Enum.Material.Concrete,
					wallsFolder
				)
				backChunk:SetAttribute("DestructibleChunk", true)
				backChunk:SetAttribute("MaxHP", 150)
				backChunk:SetAttribute("HP", 150)
				backChunk:SetAttribute("StructureType", "BuildingWall")
			end

			for col = 1, colsZ do
				local z = position.Z + ((col - 0.5) - colsZ * 0.5) * panelWidthZ

				local leftChunk = createPart(
					string.format("Wall_F%d_Left_%d_%d", floorIndex, row, col),
					Vector3.new(wallThickness, panelHeight - 0.05, panelWidthZ - 0.05),
					CFrame.new(position.X - halfW, y, z),
					Color3.fromRGB(168, 172, 178),
					Enum.Material.Concrete,
					wallsFolder
				)
				leftChunk:SetAttribute("DestructibleChunk", true)
				leftChunk:SetAttribute("MaxHP", 150)
				leftChunk:SetAttribute("HP", 150)
				leftChunk:SetAttribute("StructureType", "BuildingWall")

				local rightChunk = createPart(
					string.format("Wall_F%d_Right_%d_%d", floorIndex, row, col),
					Vector3.new(wallThickness, panelHeight - 0.05, panelWidthZ - 0.05),
					CFrame.new(position.X + halfW, y, z),
					Color3.fromRGB(168, 172, 178),
					Enum.Material.Concrete,
					wallsFolder
				)
				rightChunk:SetAttribute("DestructibleChunk", true)
				rightChunk:SetAttribute("MaxHP", 150)
				rightChunk:SetAttribute("HP", 150)
				rightChunk:SetAttribute("StructureType", "BuildingWall")
			end
		end
	end

	addFloorWalls(1, floor1BaseY)
	addFloorWalls(2, floor2BaseY)

	local colHalfW = width * 0.5 - 1.5
	local colHalfD = depth * 0.5 - 1.5
	local columnOffsets = {
		{ Name = "Column_FL", X = -colHalfW, Z = colHalfD },
		{ Name = "Column_FR", X = colHalfW, Z = colHalfD },
		{ Name = "Column_BL", X = -colHalfW, Z = -colHalfD },
		{ Name = "Column_BR", X = colHalfW, Z = -colHalfD },
		{ Name = "Column_MidFront", X = 0, Z = colHalfD },
		{ Name = "Column_MidBack", X = 0, Z = -colHalfD },
	}

	local columnCenterY = floor1BaseY + totalColumnHeight * 0.5
	for _, info in ipairs(columnOffsets) do
		local column = createPart(
			info.Name,
			Vector3.new(2.5, totalColumnHeight, 2.5),
			CFrame.new(position.X + info.X, columnCenterY, position.Z + info.Z),
			Color3.fromRGB(84, 88, 94),
			Enum.Material.Metal,
			columnsFolder
		)
		CollectionService:AddTag(column, "StructuralColumn")
		column:SetAttribute("ImmuneToRam", true)
		column:SetAttribute("MaxHP", 500)
		column:SetAttribute("HP", 500)
		column:SetAttribute("IsStructuralColumn", true)
	end

	building:SetAttribute("TotalStructuralColumns", #columnOffsets)
	building.Parent = parent

	local entranceCFrame = CFrame.new(
		position.X,
		floor1BaseY + floorHeight * 0.5,
		position.Z + (depth - wallThickness) * 0.5
	)
	return building, entranceCFrame
end

function TestRangeBuilder.Clear(clearTerrain: boolean?)
	local terrainCenter: Vector3? = nil
	local terrainSize: Vector3? = nil

	local existingTestRange = Workspace:FindFirstChild("TestRange")
	if existingTestRange ~= nil then
		local centerAttr = existingTestRange:GetAttribute("TerrainCenter")
		local sizeAttr = existingTestRange:GetAttribute("TerrainSize")
		if typeof(centerAttr) == "Vector3" and typeof(sizeAttr) == "Vector3" then
			terrainCenter = centerAttr
			terrainSize = sizeAttr
		end
		if existingTestRange:GetAttribute(GENERATED_ATTR) == true or existingTestRange:IsA("Folder") then
			existingTestRange:Destroy()
		end
	end

	for _, folderName in ipairs(MANAGED_FOLDER_NAMES) do
		local folder = Workspace:FindFirstChild(folderName)
		if folder ~= nil then
			for _, child in ipairs(folder:GetChildren()) do
				if child:GetAttribute(GENERATED_ATTR) == true then
					child:Destroy()
				end
			end
		end
	end

	if clearTerrain ~= false then
		if terrainCenter ~= nil and terrainSize ~= nil then
			Workspace.Terrain:FillBlock(CFrame.new(terrainCenter), terrainSize, Enum.Material.Air)
		else
			Workspace.Terrain:FillBlock(
				CFrame.new(0, -TERRAIN_THICKNESS * 0.5, 0),
				Vector3.new(TOTAL_TERRAIN_WIDTH + 8, TERRAIN_THICKNESS + 8, TERRAIN_LENGTH + 8),
				Enum.Material.Air
			)
		end
	end
end

function TestRangeBuilder.Build(options: BuildOptions?): BuildResult
	local origin = if options and options.Origin ~= nil then options.Origin else Vector3.new(0, 0, 0)
	local shouldClear = if options and options.ClearExisting ~= nil then options.ClearExisting else true

	if shouldClear then
		TestRangeBuilder.Clear(if options then options.ClearTerrain else nil)
	end

	local housesFolder = ensureFolder(Workspace, "DestructibleHouses")
	local buildingsFolder = ensureFolder(Workspace, "DestructibleBuildings")
	local noBuildZonesFolder = ensureFolder(Workspace, "NoBuildZones")
	local vehicleSpawnsFolder = ensureFolder(Workspace, "VehicleSpawns")
	local objectivesFolder = ensureFolder(Workspace, "Objectives")
	local testRangeFolder = ensureFolder(Workspace, "TestRange")
	markGenerated(testRangeFolder)

	buildTerrain(origin, testRangeFolder)

	local leftEdgeX = origin.X - (TOTAL_TERRAIN_WIDTH * 0.5)
	local grassCenterX = leftEdgeX + (GRASS_WIDTH * 0.5)
	local asphaltCenterX = leftEdgeX + GRASS_WIDTH + SAND_WIDTH + (ASPHALT_WIDTH * 0.5)

	local housePosition = Vector3.new(grassCenterX - 28, origin.Y, origin.Z - 18)
	local house, houseDoorwayCFrame = buildDestructibleHouse(housePosition, housesFolder)

	local buildingPosition = Vector3.new(grassCenterX + 24, origin.Y, origin.Z - 26)
	local building, buildingEntranceCFrame = buildDestructibleBuilding(buildingPosition, buildingsFolder)

	local spawnLocation = Instance.new("SpawnLocation")
	spawnLocation.Name = "TestRangeSpawn"
	spawnLocation.Size = Vector3.new(10, 1, 10)
	spawnLocation.CFrame = CFrame.new(grassCenterX, origin.Y + 0.5, origin.Z + 48)
	spawnLocation.Anchored = true
	spawnLocation.Neutral = true
	spawnLocation.Material = Enum.Material.SmoothPlastic
	spawnLocation.Color = Color3.fromRGB(66, 135, 245)
	markGenerated(spawnLocation)
	spawnLocation.Parent = testRangeFolder

	createNoBuildZone(
		"NoBuild_HouseDoorway",
		Vector3.new(14, 10, 8),
		houseDoorwayCFrame,
		"Doorway",
		noBuildZonesFolder
	)
	createNoBuildZone(
		"NoBuild_BuildingDoorway",
		Vector3.new(16, 12, 8),
		buildingEntranceCFrame,
		"Doorway",
		noBuildZonesFolder
	)
	createNoBuildZone(
		"NoBuild_SpawnProtection",
		Vector3.new(24, 14, 24),
		CFrame.new(spawnLocation.Position + Vector3.new(0, 6.5, 0)),
		"SpawnProtection",
		noBuildZonesFolder
	)

	local vehicleSpawn = createPart(
		"Spawn_MBT_01",
		Vector3.new(14, 1, 22),
		CFrame.new(asphaltCenterX, origin.Y + 0.5, origin.Z),
		Color3.fromRGB(255, 196, 0),
		Enum.Material.SmoothPlastic,
		vehicleSpawnsFolder
	)
	vehicleSpawn.Transparency = 1
	vehicleSpawn.CanCollide = false
	vehicleSpawn.CanTouch = false
	vehicleSpawn.CanQuery = true
	vehicleSpawn.CastShadow = false
	vehicleSpawn:SetAttribute("VehicleType", "MBT")
	vehicleSpawn:SetAttribute("RespawnCooldown", 60)
	vehicleSpawn:SetAttribute("TeamId", "Neutral")

	local objectiveA = createPart(
		"Objective_A",
		Vector3.new(40, 16, 40),
		CFrame.new(grassCenterX, origin.Y + 8, origin.Z + 12),
		Color3.fromRGB(64, 178, 255),
		Enum.Material.ForceField,
		objectivesFolder
	)
	objectiveA.Transparency = 0.85
	objectiveA.CanCollide = false
	objectiveA.CanTouch = false
	objectiveA.CanQuery = true
	objectiveA.CastShadow = false
	objectiveA:SetAttribute("ObjectiveId", "A")
	objectiveA:SetAttribute("CaptureRadius", 20)

	return {
		Root = testRangeFolder,
		House = house,
		Building = building,
		NoBuildZonesCount = 3,
		Spawn = spawnLocation,
	}
end

return TestRangeBuilder
