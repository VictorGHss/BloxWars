--!strict

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local VoxelCarver = require(Shared:WaitForChild("Util"):WaitForChild("VoxelCarver"))
local Constants = require(Shared:WaitForChild("Config"):WaitForChild("Constants"))
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type StructureKind = "House" | "Building"

type StructureRecord = {
	model: Model,
	kind: StructureKind,
	initialWeight: number,
	activeParts: { [BasePart]: number },
	lastAttacker: Player?,
	isCollapsing: boolean,
	hasCollapsed: boolean,
}

local FORTIFICATIONS_FOLDER_NAME = "Fortifications"
local DEFAULT_HOUSE_CHUNK_HP = 100
local DEFAULT_BUILDING_WALL_HP = 150
local DEFAULT_COLUMN_HP = 500
local DEFAULT_FORTIFICATION_HP = 200

local SLEDGEHAMMER_COOLDOWN_SECONDS = 0.45
local SLEDGEHAMMER_MAX_PART_DISTANCE = 8
local SLEDGEHAMMER_MAX_IMPACT_DISTANCE = 10
local EXPLOSIVE_COOLDOWN_SECONDS = 0.25
local EXPLOSIVE_MAX_DISTANCE = 120
local EXPLOSIVE_MAX_PART_OFFSET = 20
local MIN_VOXEL_SIZE = 1.5
local MAX_CARVE_OUTPUT = 48
local MAX_REMOVED_PER_EXPLOSION = 120
local MAX_PARTS_PER_STRUCTURE = 260
local RAM_MAX_DISTANCE = 20
local SPATIAL_FALLBACK_RADIUS = 3
local ENGINEER_EXPLOSIVE_MULTIPLIER = 1.25
local DEFAULT_COLLAPSE_WARNING_SECONDS = 1.75
local COLLAPSE_DROP_DURATION_SECONDS = 0.6

local EXPLOSIVE_TOOLS: { [string]: boolean } = table.freeze({
	Explosive = true,
	BreachCharge = true,
	C4 = true,
	RPG = true,
	Cannon = true,
	Artillery = true,
})

local TOOL_BASE_DAMAGE: { [string]: number } = table.freeze({
	BreachCharge = 250,
	C4 = 300,
	RPG = 220,
	Cannon = 300,
	Artillery = 400,
	Explosive = 200,
	Ram = 150,
})

local function createFallbackTrove(): TroveLike
	local connections: { RBXScriptConnection } = {}
	local cleanups: { () -> () } = {}

	local trove = {} :: TroveLike

	function trove:Connect(signal: RBXScriptSignal, callback: (...unknown) -> ()): RBXScriptConnection
		local conn = signal:Connect(callback)
		table.insert(connections, conn)
		return conn
	end

	function trove:Add<T>(object: T, cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
		elseif typeof(object) == "RBXScriptConnection" then
			table.insert(connections, object :: RBXScriptConnection)
		elseif typeof(object) == "Instance" then
			table.insert(cleanups, function()
				(object :: Instance):Destroy()
			end)
		elseif type(object) == "table" then
			local methodName = cleanupMethod or "Destroy"
			local objTable = object :: { [string]: unknown }
			local candidate = objTable[methodName]
			if type(candidate) == "function" then
				local methodFn = candidate :: (unknown) -> ()
				table.insert(cleanups, function()
					methodFn(object)
				end)
			end
		end
		return object
	end

	function trove:Destroy()
		for _, conn in ipairs(connections) do
			if conn.Connected then
				conn:Disconnect()
			end
		end
		table.clear(connections)

		for index = #cleanups, 1, -1 do
			local cleanup = cleanups[index]
			cleanup()
		end
		table.clear(cleanups)
	end

	return trove
end

local function resolveTroveConstructor(): () -> TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return newFn :: () -> TroveLike
				end
			end
		end
	end
	return createFallbackTrove
end

local newTrove = resolveTroveConstructor()

local DestructionService = {}

local serviceTrove: TroveLike? = nil
local destructionRemote: RemoteEvent? = nil
local isInitialized = false
local isStarted = false
local isShuttingDown = false

local partsById: { [string]: BasePart } = {}
local partToId: { [BasePart]: string } = {}
local partToStructure: { [BasePart]: StructureRecord } = {}
local partDestroyingConns: { [BasePart]: RBXScriptConnection } = {}
local structuresByModel: { [Model]: StructureRecord } = {}
local watchedFolders: { [Instance]: boolean } = {}
local watchedModels: { [Model]: boolean } = {}

local hammerZones: { [BasePart]: { [string]: { HP: number, Updated: number } } } = {}
local sledgehammerCooldowns: { [number]: number } = {}
local explosiveCooldowns: { [number]: number } = {}

local function isFiniteVector3(vec: Vector3): boolean
	local mag = vec.Magnitude
	return mag == mag and mag < 1e6
end

local function getDistanceToPartSurface(part: BasePart, point: Vector3): number
	local localPoint = part.CFrame:PointToObjectSpace(point)
	local halfSize = part.Size * 0.5
	local clamped = Vector3.new(
		math.clamp(localPoint.X, -halfSize.X, halfSize.X),
		math.clamp(localPoint.Y, -halfSize.Y, halfSize.Y),
		math.clamp(localPoint.Z, -halfSize.Z, halfSize.Z)
	)
	local closestWorld = part.CFrame:PointToWorldSpace(clamped)
	return (point - closestWorld).Magnitude
end

local function isStructuralColumn(part: BasePart): boolean
	if CollectionService:HasTag(part, Constants.TAGS.StructuralColumn) then
		return true
	end
	if part:GetAttribute("IsStructuralColumn") == true then
		return true
	end
	local parent = part.Parent
	if parent ~= nil and parent.Name == Constants.BUILDING_SUBFOLDERS.Columns then
		return true
	end
	return false
end

local function isImmuneToRam(part: BasePart): boolean
	if isStructuralColumn(part) then
		return true
	end
	return part:GetAttribute(Constants.ATTRIBUTES.ImmuneToRam) == true
end

local function isPartDestructibleEligible(part: BasePart): boolean
	if part:GetAttribute("IsFoundation") == true or part:GetAttribute("Foundation") == true then
		return false
	end
	if part:GetAttribute("Destructible") == false then
		return false
	end
	return true
end

local function getDefaultMaxHP(part: BasePart, folderKind: string): number
	if isStructuralColumn(part) then
		return DEFAULT_COLUMN_HP
	end
	if folderKind == FORTIFICATIONS_FOLDER_NAME then
		return DEFAULT_FORTIFICATION_HP
	end
	if folderKind == Constants.WORKSPACE_FOLDERS.DestructibleBuildings then
		return DEFAULT_BUILDING_WALL_HP
	end
	return DEFAULT_HOUSE_CHUNK_HP
end

local function getPartMaxHP(part: BasePart): number
	local attr = part:GetAttribute("MaxHP")
	if type(attr) == "number" and attr > 0 then
		return attr
	end
	if isStructuralColumn(part) then
		return DEFAULT_COLUMN_HP
	end
	local structureType = part:GetAttribute("StructureType")
	if structureType == "Fortification" then
		return DEFAULT_FORTIFICATION_HP
	elseif structureType == "BuildingWall" then
		return DEFAULT_BUILDING_WALL_HP
	end
	return DEFAULT_HOUSE_CHUNK_HP
end

local function getPartHP(part: BasePart): number
	local attr = part:GetAttribute("HP")
	if type(attr) == "number" then
		return attr
	end
	return getPartMaxHP(part)
end

local function unregisterPart(part: BasePart)
	hammerZones[part] = nil
	local id = partToId[part]
	if id ~= nil then
		if partsById[id] == part then
			partsById[id] = nil
		end
		partToId[part] = nil
	end

	local record = partToStructure[part]
	if record ~= nil then
		record.activeParts[part] = nil
		partToStructure[part] = nil
	end

	local conn = partDestroyingConns[part]
	if conn ~= nil then
		partDestroyingConns[part] = nil
		if conn.Connected then
			conn:Disconnect()
		end
	end
end

local function ensureDestructibleId(part: BasePart): string
	local existing = part:GetAttribute("DestructibleId")
	if type(existing) == "string" and #existing > 0 then
		return existing
	end
	local generated = HttpService:GenerateGUID(false)
	part:SetAttribute("DestructibleId", generated)
	return generated
end

local function isLoadBearingForStructure(part: BasePart, kind: StructureKind): boolean
	if kind == "Building" then
		return isStructuralColumn(part)
	end
	return part:GetAttribute("DestructibleChunk") == true
end

local function registerDestructiblePart(
	part: BasePart,
	record: StructureRecord?,
	folderKind: string,
	replacementWeight: number?
)
	if not isPartDestructibleEligible(part) then
		return
	end

	local isColumn = isStructuralColumn(part)
	local isChunkAttr = part:GetAttribute("DestructibleChunk") == true
	local parentFolder = part.Parent
	local inWallsFolder = parentFolder ~= nil and parentFolder.Name == Constants.BUILDING_SUBFOLDERS.Walls

	if folderKind ~= FORTIFICATIONS_FOLDER_NAME then
		if not isColumn and not isChunkAttr and not inWallsFolder then
			return
		end
	end

	local defaultMaxHP = getDefaultMaxHP(part, folderKind)
	local existingMaxHP = part:GetAttribute("MaxHP")
	local maxHP = if type(existingMaxHP) == "number" and existingMaxHP > 0 then existingMaxHP else defaultMaxHP
	if type(existingMaxHP) ~= "number" or existingMaxHP <= 0 then
		part:SetAttribute("MaxHP", maxHP)
	end

	local existingHP = part:GetAttribute("HP")
	if type(existingHP) ~= "number" then
		part:SetAttribute("HP", maxHP)
	end

	local id = partToId[part]
	if id == nil then
		id = ensureDestructibleId(part)
		partsById[id] = part
		partToId[part] = id

		local conn = part.Destroying:Connect(function()
			unregisterPart(part)
		end)
		partDestroyingConns[part] = conn
	end

	if record ~= nil then
		partToStructure[part] = record
		if isLoadBearingForStructure(part, record.kind) and not record.activeParts[part] then
			local size = part.Size
			local weight = replacementWeight or (if record.kind == "Building" then 1 else size.X * size.Y * size.Z)
			record.activeParts[part] = weight
			if replacementWeight == nil then
				record.initialWeight += weight
			end
		end
	end
end

local function cleanupStructureModel(model: Model)
	local record = structuresByModel[model]
	if record ~= nil then
		structuresByModel[model] = nil
		for part in pairs(record.activeParts) do
			if partToStructure[part] == record then
				partToStructure[part] = nil
			end
		end
		table.clear(record.activeParts)
	end
	watchedModels[model] = nil
end

local function registerStructureModel(model: Model, kind: StructureKind, folderKind: string)
	if watchedModels[model] then
		return
	end
	watchedModels[model] = true

	local record: StructureRecord = {
		model = model,
		kind = kind,
		initialWeight = 0,
		activeParts = {},
		lastAttacker = nil,
		isCollapsing = false,
		hasCollapsed = false,
	}
	structuresByModel[model] = record

	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			registerDestructiblePart(descendant, record, folderKind)
		end
	end

	local trove = serviceTrove
	if trove ~= nil then
		trove:Connect(model.DescendantAdded, function(descObj: unknown)
			local desc = descObj :: Instance
			if desc:IsA("BasePart") and desc:IsDescendantOf(model) then
				registerDestructiblePart(desc, record, folderKind)
			end
		end)

		trove:Connect(model.Destroying, function()
			cleanupStructureModel(model)
		end)
	end
end

local function watchManagedFolder(folder: Instance, folderKind: string)
	if watchedFolders[folder] then
		return
	end
	watchedFolders[folder] = true

	local trove = serviceTrove
	if folderKind == FORTIFICATIONS_FOLDER_NAME then
		for _, descendant in ipairs(folder:GetDescendants()) do
			if descendant:IsA("BasePart") then
				registerDestructiblePart(descendant, nil, folderKind)
			end
		end

		if trove ~= nil then
			trove:Connect(folder.DescendantAdded, function(descObj: unknown)
				local desc = descObj :: Instance
				if desc:IsA("BasePart") then
					registerDestructiblePart(desc, nil, folderKind)
				end
			end)
		end
	else
		local kind: StructureKind = if folderKind == Constants.WORKSPACE_FOLDERS.DestructibleBuildings
			then "Building"
			else "House"

		for _, child in ipairs(folder:GetChildren()) do
			if child:IsA("Model") then
				registerStructureModel(child, kind, folderKind)
			end
		end

		if trove ~= nil then
			trove:Connect(folder.ChildAdded, function(childObj: unknown)
				local child = childObj :: Instance
				if child:IsA("Model") then
					registerStructureModel(child, kind, folderKind)
				end
			end)
		end
	end
end

local function isManagedFolderName(name: string): boolean
	return name == Constants.WORKSPACE_FOLDERS.DestructibleHouses
		or name == Constants.WORKSPACE_FOLDERS.DestructibleBuildings
		or name == FORTIFICATIONS_FOLDER_NAME
end

local function scanExistingFolders()
	local managedNames: { string } = {
		Constants.WORKSPACE_FOLDERS.DestructibleHouses,
		Constants.WORKSPACE_FOLDERS.DestructibleBuildings,
		FORTIFICATIONS_FOLDER_NAME,
	}
	for _, folderName in ipairs(managedNames) do
		local folder = Workspace:FindFirstChild(folderName)
		if folder ~= nil then
			watchManagedFolder(folder, folderName)
		end
	end
end

local function resolveTargetPart(targetPartId: string, impactPos: Vector3): BasePart?
	local direct = partsById[targetPartId]
	if direct ~= nil and direct.Parent ~= nil then
		return direct
	end

	for part in pairs(partToId) do
		if part.Parent ~= nil and part:GetFullName() == targetPartId then
			return part
		end
	end

	local closestPart: BasePart? = nil
	local closestDist = SPATIAL_FALLBACK_RADIUS
	for part in pairs(partToId) do
		if part.Parent ~= nil then
			local dist = getDistanceToPartSurface(part, impactPos)
			if dist <= closestDist then
				closestDist = dist
				closestPart = part
			end
		end
	end

	return closestPart
end

local function isPartInsideBuilding(part: BasePart): boolean
	local record = partToStructure[part]
	if record ~= nil and record.kind == "Building" then
		return true
	end
	local buildingsFolder = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleBuildings)
	if buildingsFolder ~= nil and part:IsDescendantOf(buildingsFolder) then
		return true
	end
	return false
end

local function getImpactNormal(part: BasePart, position: Vector3): Vector3
	local point = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	local dx = math.abs(math.abs(point.X) - half.X)
	local dy = math.abs(math.abs(point.Y) - half.Y)
	local dz = math.abs(math.abs(point.Z) - half.Z)
	local normal = if dx <= dy and dx <= dz
		then Vector3.new(if point.X < 0 then -1 else 1, 0, 0)
		elseif dy <= dz then Vector3.new(0, if point.Y < 0 then -1 else 1, 0)
		else Vector3.new(0, 0, if point.Z < 0 then -1 else 1)
	return part.CFrame:VectorToWorldSpace(normal)
end

local function creditCollapseKill(humanoid: Humanoid, attacker: Player?)
	if attacker == nil or attacker.Parent ~= Players then
		return
	end

	humanoid:SetAttribute("LastDamageByUserId", attacker.UserId)

	local existingCreator = humanoid:FindFirstChild("creator")
	if existingCreator ~= nil and existingCreator:IsA("ObjectValue") then
		existingCreator.Value = attacker
	else
		local creatorTag = Instance.new("ObjectValue")
		creatorTag.Name = "creator"
		creatorTag.Value = attacker
		creatorTag.Parent = humanoid
	end
end

local function spawnCollapseRubble(model: Model, foundation: BasePart?, fallbackCenter: Vector3, fallbackSize: Vector3)
	local rubbleParent: Instance = if model.Parent ~= nil then model else Workspace
	local rubbleFolder = Instance.new("Folder")
	rubbleFolder.Name = "CollapseRubble"
	rubbleFolder.Parent = rubbleParent

	local baseCenter: Vector3
	local footprintX: number
	local footprintZ: number
	local baseTopY: number

	if foundation ~= nil and foundation.Parent ~= nil then
		baseCenter = foundation.Position
		footprintX = math.max(6, foundation.Size.X * 0.7)
		footprintZ = math.max(6, foundation.Size.Z * 0.7)
		baseTopY = foundation.Position.Y + (foundation.Size.Y * 0.5)
	else
		baseCenter = fallbackCenter
		footprintX = math.max(6, fallbackSize.X * 0.6)
		footprintZ = math.max(6, fallbackSize.Z * 0.6)
		baseTopY = fallbackCenter.Y - (fallbackSize.Y * 0.5)
	end

	local rubbleSpecs = {
		{
			Name = "RubbleMound_Center",
			Size = Vector3.new(footprintX * 0.65, 2.6, footprintZ * 0.65),
			Offset = Vector3.new(0, 1.3, 0),
			RotY = math.rad(6),
			Material = Enum.Material.Concrete,
			Color = Color3.fromRGB(118, 120, 124),
		},
		{
			Name = "RubbleMound_Left",
			Size = Vector3.new(footprintX * 0.45, 1.8, footprintZ * 0.55),
			Offset = Vector3.new(-footprintX * 0.22, 0.9, footprintZ * 0.12),
			RotY = math.rad(-14),
			Material = Enum.Material.Slate,
			Color = Color3.fromRGB(98, 100, 106),
		},
		{
			Name = "RubbleMound_Right",
			Size = Vector3.new(footprintX * 0.48, 2.0, footprintZ * 0.5),
			Offset = Vector3.new(footprintX * 0.2, 1.0, -footprintZ * 0.14),
			RotY = math.rad(19),
			Material = Enum.Material.Concrete,
			Color = Color3.fromRGB(108, 110, 115),
		},
	}

	for _, spec in ipairs(rubbleSpecs) do
		local mound = Instance.new("Part")
		mound.Name = spec.Name
		mound.Size = spec.Size
		mound.CFrame = CFrame.new(baseCenter.X + spec.Offset.X, baseTopY + spec.Offset.Y, baseCenter.Z + spec.Offset.Z)
			* CFrame.Angles(0, spec.RotY, 0)
		mound.Anchored = true
		mound.CanCollide = true
		mound.Material = spec.Material
		mound.Color = spec.Color
		mound.TopSurface = Enum.SurfaceType.Smooth
		mound.BottomSurface = Enum.SurfaceType.Smooth
		mound:SetAttribute("Destructible", false)
		mound:SetAttribute("IsRubble", true)
		mound.Parent = rubbleFolder
	end
end

local function executeCollapse(record: StructureRecord, boxCFrame: CFrame, boxSize: Vector3)
	if isShuttingDown or record.model.Parent == nil then
		return
	end

	-- 1. Dano letal em todos os Humanoids dentro da zona de colapso
	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = { record.model }

	local partsInBox = Workspace:GetPartBoundsInBox(boxCFrame, boxSize, overlapParams)
	local hitHumanoids: { [Humanoid]: boolean } = {}

	for _, part in ipairs(partsInBox) do
		local parentModel = part:FindFirstAncestorOfClass("Model")
		if parentModel ~= nil then
			local humanoid = parentModel:FindFirstChildOfClass("Humanoid")
			if humanoid ~= nil and humanoid.Health > 0 and not hitHumanoids[humanoid] then
				hitHumanoids[humanoid] = true
				creditCollapseKill(humanoid, record.lastAttacker)
				humanoid:TakeDamage(humanoid.MaxHealth + 1000)
				if humanoid.Health > 0 then
					humanoid.Health = 0
				end
			end
		end
	end

	-- 2. Desce peças acima da fundação em ~0.6s e depois substitui por escombros baixos
	local foundationPart: BasePart? = nil
	local collapsingParts: { BasePart } = {}

	for _, descendant in ipairs(record.model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			if descendant:GetAttribute("IsFoundation") == true or descendant:GetAttribute("Foundation") == true then
				foundationPart = descendant
			else
				table.insert(collapsingParts, descendant)
			end
		end
	end

	local targetFloorY = if foundationPart ~= nil
		then foundationPart.Position.Y + (foundationPart.Size.Y * 0.5)
		else boxCFrame.Position.Y - (boxSize.Y * 0.5)

	local tweenInfo = TweenInfo.new(COLLAPSE_DROP_DURATION_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	for _, part in ipairs(collapsingParts) do
		unregisterPart(part)
		local dropAmount = math.max(1, part.Position.Y - targetFloorY)
		local goalCFrame = part.CFrame - Vector3.new(0, dropAmount, 0)
		local tween = TweenService:Create(part, tweenInfo, { CFrame = goalCFrame })
		tween:Play()
	end

	task.delay(COLLAPSE_DROP_DURATION_SECONDS, function()
		if isShuttingDown then
			return
		end

		for _, part in ipairs(collapsingParts) do
			if part.Parent ~= nil then
				part:Destroy()
			end
		end

		spawnCollapseRubble(record.model, foundationPart, boxCFrame.Position, boxSize)
		record.hasCollapsed = true

		local remote = destructionRemote
		if remote ~= nil then
			remote:FireAllClients({
				eventType = "StructureCollapsed",
				structureName = record.model.Name,
				center = boxCFrame.Position,
				size = boxSize,
			})
		end
	end)
end

local function checkStructureCollapse(record: StructureRecord)
	if record.isCollapsing or record.hasCollapsed or record.initialWeight <= 0 or record.model.Parent == nil then
		return
	end

	local activeWeight = 0
	for part, weight in pairs(record.activeParts) do
		if part.Parent ~= nil then
			activeWeight += weight
		else
			record.activeParts[part] = nil
		end
	end

	local thresholdAttr = record.model:GetAttribute("CollapseThresholdRatio")
	local threshold = if type(thresholdAttr) == "number"
			and thresholdAttr > 0
			and thresholdAttr < 1
		then thresholdAttr
		else Constants.COLLAPSE_THRESHOLD_RATIO

	local ratio = activeWeight / record.initialWeight
	if ratio >= threshold then
		return
	end

	record.isCollapsing = true

	local boxCFrame, boxSize = record.model:GetBoundingBox()
	local rawWarning = record.model:GetAttribute("CollapseWarningSeconds")
	local warningValue = if type(rawWarning) == "number" then rawWarning else DEFAULT_COLLAPSE_WARNING_SECONDS
	local warningDuration =
		math.clamp(warningValue, Constants.COLLAPSE_WARNING_MIN_SECONDS, Constants.COLLAPSE_WARNING_MAX_SECONDS)

	local remote = destructionRemote
	if remote ~= nil then
		remote:FireAllClients({
			eventType = "StructureCollapseWarning",
			structureName = record.model.Name,
			center = boxCFrame.Position,
			size = boxSize,
			duration = warningDuration,
		})
	end

	task.delay(warningDuration, function()
		executeCollapse(record, boxCFrame, boxSize)
	end)
end

type RemovedVolume = { CFrame: CFrame, Size: Vector3, Color: Color3, Material: Enum.Material, MaterialVariant: string }

local function emitRemoved(volumes: { RemovedVolume }, center: Vector3, radius: number)
	local remote = destructionRemote
	if remote and #volumes > 0 then
		local payload = { eventType = "VoxelCarved", RemovedBoxes = volumes, center = center, radius = radius }
		for _, player in ipairs(Players:GetPlayers()) do
			local character = player.Character
			local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
			if root and root:IsA("BasePart") and (root.Position - center).Magnitude <= 180 + radius then
				remote:FireClient(player, payload)
			end
		end
	end
end

local function countStructureParts(record: StructureRecord): number
	local count = 0
	for _, descendant in ipairs(record.model:GetDescendants()) do
		if descendant:IsA("BasePart") then
			count += 1
		end
	end
	return count
end

local function copyPart(source: BasePart, box: VoxelCarver.Box): Part
	local part = Instance.new("Part")
	part.Name = source.Name .. "_Voxel"
	part.Size = box.Size
	part.CFrame = box.CFrame
	part.Color = source.Color
	part.Material = source.Material
	part.MaterialVariant = source.MaterialVariant
	part.Anchored = source.Anchored
	part.CanCollide = source.CanCollide
	part.CanQuery = source.CanQuery
	part.CanTouch = source.CanTouch
	part.CollisionGroup = source.CollisionGroup
	part.CastShadow = source.CastShadow
	part.Transparency = source.Transparency
	part.Reflectance = source.Reflectance
	part.CustomPhysicalProperties = source.CustomPhysicalProperties
	for key, value in pairs(source:GetAttributes()) do
		if key ~= "DestructibleId" then
			part:SetAttribute(key, value)
		end
	end
	return part
end

local function carvePart(
	part: BasePart,
	center: Vector3,
	radius: number,
	volumes: { RemovedVolume },
	limit: number,
	counts: { [Model]: number }?
): boolean
	local parent = part.Parent
	if not parent or limit < 1 or isStructuralColumn(part) then
		return false
	end
	if not part:IsA("Part") or part.Shape ~= Enum.PartType.Block then
		return false
	end
	local record = partToStructure[part]
	if record and (record.isCollapsing or record.hasCollapsed) then
		return false
	end
	local outputLimit = math.min(MAX_CARVE_OUTPUT, limit)
	if record then
		local count = if counts then counts[record.model] else nil
		if count == nil then
			count = countStructureParts(record)
			if counts then
				counts[record.model] = count
			end
		end
		outputLimit = math.min(outputLimit, MAX_PARTS_PER_STRUCTURE - count + 1)
	end
	if outputLimit < 1 then
		return false
	end
	local result = VoxelCarver.CarvePartSphere(part.CFrame, part.Size, center, radius, MIN_VOXEL_SIZE, outputLimit)
	if #result.RemovedBoxes == 0 then
		return false
	end

	local weight = if record then record.activeParts[part] else nil
	local originalVolume = part.Size.X * part.Size.Y * part.Size.Z
	local folderKind = if record
		then (if record.kind == "Building"
			then Constants.WORKSPACE_FOLDERS.DestructibleBuildings
			else Constants.WORKSPACE_FOLDERS.DestructibleHouses)
		else FORTIFICATIONS_FOLDER_NAME
	local maxHP = getPartMaxHP(part)
	for _, box in ipairs(result.RemovedBoxes) do
		table.insert(volumes, {
			CFrame = box.CFrame,
			Size = box.Size,
			Color = part.Color,
			Material = part.Material,
			MaterialVariant = part.MaterialVariant,
		})
	end
	local children: { Part } = {}
	for _, box in ipairs(result.KeptBoxes) do
		local child = copyPart(part, box)
		child:SetAttribute("HP", maxHP)
		child:SetAttribute("MaxHP", maxHP)
		child:SetAttribute("DamageStage", 0)
		table.insert(children, child)
	end
	unregisterPart(part)
	part:Destroy()
	for _, child in ipairs(children) do
		local size = child.Size
		local childWeight = if weight then weight * (size.X * size.Y * size.Z) / originalVolume else nil
		registerDestructiblePart(child, record, folderKind, childWeight)
		child.Parent = parent
	end
	if record then
		if counts then
			counts[record.model] = (counts[record.model] or 0) + #children - 1
		end
		checkStructureCollapse(record)
	end
	return true
end

local function heavySource(source: string): boolean
	return source == "Explosive"
		or source == "BreachCharge"
		or source == "C4"
		or source == "RPG"
		or source == "Cannon"
		or source == "TankCannon"
		or source == "Artillery"
		or source == "Mine"
		or source == "C5"
		or source == "RPG7"
		or source == "MBTCannon"
		or source == "Airstrike"
end

function DestructionService.RegisterFortificationPart(part: BasePart, maxHP: number)
	local resolvedMaxHP = if maxHP > 0 then maxHP else DEFAULT_FORTIFICATION_HP
	part:SetAttribute("MaxHP", resolvedMaxHP)
	part:SetAttribute("HP", resolvedMaxHP)
	part:SetAttribute("DestructibleChunk", true)
	part:SetAttribute("StructureType", "Fortification")
	registerDestructiblePart(part, nil, FORTIFICATIONS_FOLDER_NAME)
end

local function applyDamage(
	targetPart: BasePart,
	damage: number,
	toolType: string,
	attacker: Player?,
	impactPos: Vector3?
): boolean
	if
		isShuttingDown
		or not targetPart.Parent
		or not partToId[targetPart]
		or damage <= 0
		or damage ~= damage
		or damage == math.huge
		or not isPartDestructibleEligible(targetPart)
	then
		return false
	end
	if (toolType == "Sledgehammer" or toolType == "Ram") and isImmuneToRam(targetPart) then
		return false
	end
	if toolType == "Ram" and isPartInsideBuilding(targetPart) then
		return false
	end
	if isStructuralColumn(targetPart) and not heavySource(toolType) then
		return false
	end

	local hitPos = impactPos or targetPart.Position
	if not isFiniteVector3(hitPos) then
		return false
	end
	local record = partToStructure[targetPart]
	if record and (record.isCollapsing or record.hasCollapsed) then
		return false
	end
	if record and attacker then
		record.lastAttacker = attacker
	end
	local finalDamage = damage
	if
		heavySource(toolType)
		and attacker
		and (attacker:GetAttribute("SoldierClass") == "Engineer" or attacker:GetAttribute("PlayerClass") == "Engineer")
	then
		finalDamage = math.ceil(damage * ENGINEER_EXPLOSIVE_MULTIPLIER)
	end
	local maxHP = getPartMaxHP(targetPart)
	local zoneKey: string? = nil
	local zones = hammerZones[targetPart]
	local currentHP = getPartHP(targetPart)
	if toolType == "Sledgehammer" then
		local p = targetPart.CFrame:PointToObjectSpace(hitPos) + targetPart.Size / 2
		zoneKey = string.format("%d:%d:%d", math.floor(p.X / 4), math.floor(p.Y / 4), math.floor(p.Z / 4))
		if not zones then
			zones = {}
			hammerZones[targetPart] = zones
		end
		local zone = zones[zoneKey]
		currentHP = if zone then zone.HP else maxHP
	end
	local newHP = math.max(0, currentHP - finalDamage)
	local ratio = newHP / math.max(maxHP, 1)
	local stage = if ratio > 0.75
		then 0
		elseif ratio > 0.5 then 1
		elseif ratio > 0.25 then 2
		elseif newHP > 0 then 3
		else 4
	local normal = getImpactNormal(targetPart, hitPos)
	local remote = destructionRemote
	if newHP > 0 then
		if zoneKey and zones then
			local count = 0
			local oldest: string? = nil
			local oldestTime = math.huge
			for key, zone in pairs(zones) do
				count += 1
				if zone.Updated < oldestTime then
					oldest, oldestTime = key, zone.Updated
				end
			end
			if count >= 64 and not zones[zoneKey] and oldest then
				zones[oldest] = nil
			end
			zones[zoneKey] = { HP = newHP, Updated = os.clock() }
			targetPart:SetAttribute("ZoneHP", newHP)
		else
			targetPart:SetAttribute("HP", newHP)
		end
		targetPart:SetAttribute("DamageStage", stage)
		if remote then
			remote:FireAllClients({
				eventType = "ChunkDamaged",
				Action = "Hit",
				Part = targetPart,
				ImpactPos = hitPos,
				impactNormal = normal,
				position = hitPos,
				size = targetPart.Size,
				DamageStage = stage,
				HPRatio = ratio,
				color = targetPart.Color,
				material = targetPart.Material,
				toolType = toolType,
			})
		end
		return true
	end

	if not isStructuralColumn(targetPart) and targetPart:GetAttribute("StructureType") ~= "Fortification" then
		local volumes: { RemovedVolume } = {}
		local radius = if toolType == "Sledgehammer"
			then 2.2
			elseif toolType == "Ram" then 3
			else math.clamp(math.sqrt(finalDamage) * 0.4, 2.2, 12)
		if carvePart(targetPart, hitPos, radius, volumes, MAX_CARVE_OUTPUT) then
			emitRemoved(volumes, hitPos, radius)
			return true
		end
		-- A full structure budget leaves the remaining solid intact.
		return false
	end

	local volume: RemovedVolume = {
		CFrame = targetPart.CFrame,
		Size = targetPart.Size,
		Color = targetPart.Color,
		Material = targetPart.Material,
		MaterialVariant = targetPart.MaterialVariant,
	}
	unregisterPart(targetPart)
	targetPart:Destroy()
	emitRemoved({ volume }, hitPos, math.max(volume.Size.Magnitude * 0.5, 2))
	if record then
		checkStructureCollapse(record)
	end
	return true
end

function DestructionService.ApplyExplosion(
	origin: Vector3,
	radius: number,
	damage: number,
	attacker: Player?,
	sourceType: string?
)
	if
		isShuttingDown
		or not isFiniteVector3(origin)
		or radius <= 0
		or radius ~= radius
		or radius == math.huge
		or damage <= 0
		or damage ~= damage
		or damage == math.huge
	then
		return
	end
	local resolvedRadius = math.min(radius, 40)
	local source = sourceType or "Explosive"
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local candidates: { { Part: BasePart, Distance: number } } = {}
	for _, part in ipairs(Workspace:GetPartBoundsInRadius(origin, resolvedRadius, params)) do
		if partToId[part] and isPartDestructibleEligible(part) then
			local distance = getDistanceToPartSurface(part, origin)
			if distance <= resolvedRadius then
				table.insert(candidates, { Part = part, Distance = distance })
			end
		end
	end
	table.sort(candidates, function(a, b)
		return a.Distance < b.Distance
	end)
	local volumes: { RemovedVolume } = {}
	local counts: { [Model]: number } = {}
	for index, candidate in ipairs(candidates) do
		if index > 256 then
			break
		end
		local part = candidate.Part
		if not part.Parent then
			continue
		end
		if isStructuralColumn(part) or part:GetAttribute("StructureType") == "Fortification" then
			local record = partToStructure[part]
			applyDamage(part, damage, source, attacker, origin)
			if record and counts[record.model] and not part.Parent then
				counts[record.model] -= 1
			end
		elseif #volumes < MAX_REMOVED_PER_EXPLOSION then
			local record = partToStructure[part]
			if record and attacker then
				record.lastAttacker = attacker
			end
			carvePart(part, origin, resolvedRadius, volumes, MAX_REMOVED_PER_EXPLOSION - #volumes, counts)
		end
	end
	emitRemoved(volumes, origin, resolvedRadius)
end

function DestructionService.ApplyAuthoritativeDamage(
	targetPart: BasePart,
	damage: number,
	toolType: string,
	attacker: Player?,
	impactPos: Vector3?
): boolean
	-- Older server callers provide a source and impact but no blast radius.
	-- Route named heavy sources through the same spatial carve as explicit explosions.
	if toolType ~= "Explosive" and heavySource(toolType) and impactPos and partToId[targetPart] then
		if not isFiniteVector3(impactPos) or damage <= 0 or damage ~= damage or damage == math.huge then
			return false
		end
		DestructionService.ApplyExplosion(
			impactPos,
			math.clamp(math.sqrt(damage) * 0.4, 2.2, 12),
			damage,
			attacker,
			toolType
		)
		return true
	end
	return applyDamage(targetPart, damage, toolType, attacker, impactPos)
end

local function handleClientDamageRequest(player: Player, rawPayload: unknown)
	if isShuttingDown or type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local targetPartId = payload["targetPartId"]
	local toolType = payload["toolType"]
	local impactPos = payload["impactPos"]

	if type(targetPartId) ~= "string" or type(toolType) ~= "string" or typeof(impactPos) ~= "Vector3" then
		return
	end
	if not isFiniteVector3(impactPos) then
		return
	end

	local character = player.Character
	if character == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or rootPart == nil or not rootPart:IsA("BasePart") then
		return
	end

	local targetPart = resolveTargetPart(targetPartId, impactPos)
	if targetPart == nil or targetPart.Parent == nil then
		return
	end

	local now = os.clock()
	local userId = player.UserId
	local damage = 0

	if toolType == "Sledgehammer" then
		local lastSwing = sledgehammerCooldowns[userId]
		if lastSwing ~= nil and (now - lastSwing) < SLEDGEHAMMER_COOLDOWN_SECONDS then
			return
		end

		local distToPart = getDistanceToPartSurface(targetPart, rootPart.Position)
		local distToImpact = (impactPos - rootPart.Position).Magnitude
		if
			distToPart > SLEDGEHAMMER_MAX_PART_DISTANCE
			or distToImpact > SLEDGEHAMMER_MAX_IMPACT_DISTANCE
			or getDistanceToPartSurface(targetPart, impactPos) > 1.5
		then
			return
		end

		sledgehammerCooldowns[userId] = now

		if isImmuneToRam(targetPart) then
			return
		end

		local maxHP = getPartMaxHP(targetPart)
		damage = math.ceil(maxHP / 3)
	elseif toolType == "Ram" then
		local lastUse = explosiveCooldowns[userId]
		if lastUse ~= nil and (now - lastUse) < EXPLOSIVE_COOLDOWN_SECONDS then
			return
		end

		if getDistanceToPartSurface(targetPart, rootPart.Position) > RAM_MAX_DISTANCE then
			return
		end

		if isImmuneToRam(targetPart) or isPartInsideBuilding(targetPart) then
			return
		end

		explosiveCooldowns[userId] = now
		damage = TOOL_BASE_DAMAGE["Ram"]
	elseif EXPLOSIVE_TOOLS[toolType] then
		if isStructuralColumn(targetPart) then
			return
		end
		local lastUse = explosiveCooldowns[userId]
		if lastUse and now - lastUse < EXPLOSIVE_COOLDOWN_SECONDS then
			return
		end
		if
			(rootPart.Position - impactPos).Magnitude > EXPLOSIVE_MAX_DISTANCE
			or getDistanceToPartSurface(targetPart, impactPos) > EXPLOSIVE_MAX_PART_OFFSET
		then
			return
		end
		explosiveCooldowns[userId] = now
		damage = TOOL_BASE_DAMAGE[toolType] or TOOL_BASE_DAMAGE.Explosive
	else
		return
	end
	applyDamage(targetPart, damage, toolType, player, impactPos)
end

function DestructionService.Init()
	if isInitialized then
		return
	end

	isShuttingDown = false
	serviceTrove = newTrove()
	destructionRemote = Remotes.GetRemoteEvent("Destruction_Damage")
	isInitialized = true
end

function DestructionService.Start()
	if isStarted then
		return
	end

	if not isInitialized then
		DestructionService.Init()
	end

	local trove = serviceTrove
	local remote = destructionRemote
	if trove == nil or remote == nil then
		error("[DestructionService] Serviço não inicializado corretamente.")
	end

	isStarted = true

	scanExistingFolders()

	trove:Connect(Workspace.ChildAdded, function(childObj: unknown)
		local child = childObj :: Instance
		if isManagedFolderName(child.Name) then
			watchManagedFolder(child, child.Name)
		end
	end)

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		handleClientDamageRequest(playerObj :: Player, rawPayload)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		local userId = player.UserId
		sledgehammerCooldowns[userId] = nil
		explosiveCooldowns[userId] = nil
	end)
end

function DestructionService.Shutdown()
	if isShuttingDown then
		return
	end
	isShuttingDown = true

	for part, conn in pairs(partDestroyingConns) do
		if conn.Connected then
			conn:Disconnect()
		end
		partDestroyingConns[part] = nil
	end

	table.clear(partsById)
	table.clear(partToId)
	table.clear(partToStructure)
	table.clear(structuresByModel)
	table.clear(watchedFolders)
	table.clear(watchedModels)
	table.clear(hammerZones)
	table.clear(sledgehammerCooldowns)
	table.clear(explosiveCooldowns)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	destructionRemote = nil
	isStarted = false
	isInitialized = false
end

return table.freeze(DestructionService)
