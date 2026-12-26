--!strict

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local DestructionDir = Shared:WaitForChild("Destruction")

local Constants = require(Config:WaitForChild("Constants"))
local Remotes = require(Net:WaitForChild("Remotes"))
local Types = require(DestructionDir:WaitForChild("Types"))
local GridCodec = require(DestructionDir:WaitForChild("GridCodec"))
local Carve = require(DestructionDir:WaitForChild("Carve"))
local GreedyBoxes = require(DestructionDir:WaitForChild("GreedyBoxes"))
local SupportGraph = require(DestructionDir:WaitForChild("SupportGraph"))

type BuildingId = Types.BuildingId
type MemberId = Types.MemberId
type ChunkKey = Types.ChunkKey
type CellId = Types.CellId
type MemberRole = Types.MemberRole
type MemberData = Types.MemberData
type BoxSpec = Types.BoxSpec
type ContactPort = Types.ContactPort
type RemovedBoxSnapshot = Types.RemovedBoxSnapshot

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type SignalConnectionLike = {
	Disconnect: (self: SignalConnectionLike) -> (),
}

type SignalLike<T...> = {
	Connect: (self: SignalLike<T...>, callback: (T...) -> ()) -> SignalConnectionLike,
	Fire: (self: SignalLike<T...>, T...) -> (),
	Destroy: (self: SignalLike<T...>) -> (),
}

type MemberRecord = {
	Data: MemberData,
	Container: Instance,
	ChunkParts: { [ChunkKey]: { [string]: BasePart } },
	Broken: boolean,
}

type BuildingRecord = {
	BuildingId: BuildingId,
	Model: Instance,
	Members: { [MemberId]: MemberData },
	MemberRecords: { [MemberId]: MemberRecord },
	Ports: { ContactPort },
	BrokenMembers: { [MemberId]: boolean },
	OverloadTimers: { [string]: number },
	AnalysisCache: SupportGraph.AnalysisCache,
	ContactCache: SupportGraph.ContactCache,
	PortsDirty: boolean,
	NeedsSupportEval: boolean,
	LastAttacker: Player?,
	LastDamageTool: string?,
	CollapsedPillars: { [MemberId]: boolean },
	CollapsedFloors: { [number]: boolean },
	IsStandalone: boolean,
}

type PendingPublish = {
	MemberRec: MemberRecord,
	ChunkKey: ChunkKey,
}

local MAX_PUBLISH_CHANGES_PER_STEP = 64
local SLEDGEHAMMER_MAX_DISTANCE = 10
local SLEDGEHAMMER_COOLDOWN = 0.25
local LETHAL_DROP_SWEEP_STUDS = 12
local MAX_VFX_DISTANCE = 200
local MAX_VFX_BOXES = 10
local FORTIFICATIONS_FOLDER_NAME = "Fortifications"

local SLEDGE_DAMAGE_BY_ROLE: { [MemberRole]: number } = {
	Wall = 55,
	Slab = 60,
	Pillar = 40,
	Foundation = 0,
}

local MAX_HP_BY_ROLE: { [MemberRole]: number } = {
	Wall = 100,
	Slab = 120,
	Pillar = 160,
	Foundation = 255,
}

local function createFallbackTrove(): TroveLike
	local connections: { RBXScriptConnection } = {}
	local cleanups: { () -> () } = {}
	local trove = {} :: TroveLike

	function trove:Connect(signal: RBXScriptSignal, callback: (...unknown) -> ()): RBXScriptConnection
		local conn = signal:Connect(callback)
		table.insert(connections, conn)
		return conn
	end

	function trove:Add<T>(object: T, _cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
		elseif typeof(object) == "Instance" then
			table.insert(cleanups, function()
				(object :: Instance):Destroy()
			end)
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
			cleanups[index]()
		end
		table.clear(cleanups)
	end

	return trove
end

local function createFallbackSignal<T...>(): SignalLike<T...>
	local listeners: { [(T...) -> ()]: boolean } = {}
	local signal = {} :: SignalLike<T...>

	function signal:Connect(callback: (T...) -> ()): SignalConnectionLike
		listeners[callback] = true
		local conn = {} :: SignalConnectionLike
		conn.Disconnect = function(_selfConn: SignalConnectionLike)
			listeners[callback] = nil
		end
		return conn
	end

	function signal:Fire(...: T...)
		local snapshot: { (T...) -> () } = {}
		for cb in pairs(listeners) do
			table.insert(snapshot, cb)
		end
		for _, cb in ipairs(snapshot) do
			if listeners[cb] then
				task.spawn(cb, ...)
			end
		end
	end

	function signal:Destroy()
		table.clear(listeners)
	end

	return signal
end

local function newTrove(): TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return (newFn :: () -> TroveLike)()
				end
			end
		end
	end
	return createFallbackTrove()
end

local function isPartInAncestorNamed(part: BasePart, folderName: string): boolean
	local current: Instance? = part.Parent
	while current ~= nil and current ~= Workspace do
		if current.Name == folderName then
			return true
		end
		current = current.Parent
	end
	return false
end

local function classifyPartRole(part: BasePart): MemberRole
	local name = string.lower(part.Name)
	local role = part:GetAttribute("VoxelRole")
	if part:GetAttribute("IsFoundation") == true or string.sub(name, 1, 10) == "foundation" or role == "Foundation" then
		return "Foundation"
	end
	if
		part:HasTag(Constants.TAGS.StructuralColumn)
		or part:GetAttribute("IsStructuralColumn") == true
		or role == "Pillar"
		or isPartInAncestorNamed(part, Constants.BUILDING_SUBFOLDERS.Columns)
	then
		return "Pillar"
	end
	if
		role == "Slab"
		or part:GetAttribute("DestructibleSlab") == true
		or isPartInAncestorNamed(part, "Slabs")
		or string.find(name, "slab", 1, true)
		or string.find(name, "floor_", 1, true)
		or string.find(name, "roof", 1, true)
	then
		return "Slab"
	end
	return "Wall"
end

local function computeCellPitchForPart(role: MemberRole, extents: Vector3): Vector3
	if role == "Foundation" then
		return Vector3.new(math.max(2, extents.X), math.max(2, extents.Y), math.max(2, extents.Z))
	elseif role == "Pillar" then
		-- 1x1 na seção transversal, 2 studs na altura
		return Vector3.new(1, 2, 1)
	elseif role == "Slab" then
		-- 2x2 no plano horizontal, 1 stud vertical
		return Vector3.new(2, 1, 2)
	end

	-- Wall: 2x2 no plano, 1 stud na espessura (2 camadas em paredes de 2 studs)
	if extents.X <= extents.Z then
		return Vector3.new(1, 2, 2)
	end
	return Vector3.new(2, 2, 1)
end

local function makeBoxPart(member: MemberData, box: BoxSpec, parent: Instance): BasePart
	local part = Instance.new("Part")
	part.Name = string.format("V_%s_%s", member.MemberId, box.Key)
	part.Anchored = true
	part.CanCollide = true
	part.Color = member.Color
	part.Material = member.Material
	part.MaterialVariant = member.MaterialVariant
	part.Size = box.Size
	part.CFrame = member.OriginCFrame * CFrame.new(box.LocalCenter)
	part:SetAttribute("VoxelMemberId", member.MemberId)
	part:SetAttribute("VoxelBuildingId", member.BuildingId)
	part:SetAttribute("VoxelRole", member.Role)
	part:SetAttribute("VoxelBoxKey", box.Key)
	part:SetAttribute("Destructible", not member.IsFoundation)
	part:SetAttribute("DestructibleChunk", not member.IsFoundation)
	part:SetAttribute("DestructibleSlab", member.Role == "Slab")
	part:SetAttribute("HP", member.MaxCellHP)
	part:SetAttribute("MaxHP", member.MaxCellHP)
	if member.IsFoundation then
		part:SetAttribute("IsFoundation", true)
	end
	if member.ImmuneToRam then
		part:SetAttribute(Constants.ATTRIBUTES.ImmuneToRam, true)
	end
	if member.Role == "Pillar" then
		part:SetAttribute("IsStructuralColumn", true)
		CollectionService:AddTag(part, Constants.TAGS.StructuralColumn)
	end
	part.Parent = parent
	return part
end

local DestructionService = {}

local onAnchorInvalidatedSignal = createFallbackSignal() :: SignalLike<MemberId, CellId>
DestructionService.OnAnchorInvalidated = onAnchorInvalidatedSignal

local serviceTrove: TroveLike? = nil
local destructionRemote: RemoteEvent? = nil

local buildingsById: { [BuildingId]: BuildingRecord } = {}
local buildingsByModel: { [Instance]: BuildingRecord } = {}
local membersById: { [MemberId]: MemberRecord } = {}
local partToMemberRecord: { [BasePart]: MemberRecord } = {}
local watchedFolders: { [Instance]: boolean } = {}
local bakedParts: { [BasePart]: boolean } = {}

local pendingPublishes: { PendingPublish } = {}
local pendingReadHead = 1
local pendingPublishSet: { [string]: boolean } = {}

local sledgeCooldowns: { [number]: number } = {}
local vfxSeedCounter = 0

local isInitialized = false
local isStarted = false
local isShuttingDown = false
local nextIdCounter = 0

local function allocateId(prefix: string): string
	nextIdCounter += 1
	return string.format("%s_%d_%s", prefix, nextIdCounter, string.sub(HttpService:GenerateGUID(false), 1, 6))
end

-- P1-03: remove todas as referências fortes de um proxy antes de destruí-lo.
local function retirePart(part: BasePart, destroyInstance: boolean?)
	partToMemberRecord[part] = nil
	bakedParts[part] = nil
	if destroyInstance ~= false and part.Parent ~= nil then
		part:Destroy()
	end
end

local function queueChunkPublish(memberRec: MemberRecord, chunkKey: ChunkKey)
	local token = memberRec.Data.MemberId .. "|" .. chunkKey
	if pendingPublishSet[token] then
		return
	end
	pendingPublishSet[token] = true
	table.insert(pendingPublishes, {
		MemberRec = memberRec,
		ChunkKey = chunkKey,
	})
end

local function dequeueChunkPublish(): PendingPublish?
	if pendingReadHead > #pendingPublishes then
		if #pendingPublishes > 0 then
			table.clear(pendingPublishes)
			pendingReadHead = 1
		end
		return nil
	end
	local job = pendingPublishes[pendingReadHead]
	pendingReadHead += 1
	if pendingReadHead > #pendingPublishes then
		table.clear(pendingPublishes)
		pendingReadHead = 1
	end
	return job
end

-- P1-01: publicação atômica por chunk — prepara novas Parts fora do Workspace e troca sem yield.
local function publishChunkBoxes(
	memberRec: MemberRecord,
	chunkKey: ChunkKey,
	budgetRemaining: number
): (number, boolean)
	local member = memberRec.Data
	local chunk = member.Chunks[chunkKey]
	if chunk == nil or memberRec.Broken then
		return 0, true
	end

	local desiredBoxes = GreedyBoxes.MeshChunk(member, chunk)
	local desiredByKey: { [string]: BoxSpec } = {}
	for _, spec in ipairs(desiredBoxes) do
		desiredByKey[spec.Key] = spec
	end

	local existingMap = memberRec.ChunkParts[chunkKey]
	if existingMap == nil then
		existingMap = {}
		memberRec.ChunkParts[chunkKey] = existingMap
	end

	local toRemoveKeys: { string } = {}
	for key in pairs(existingMap) do
		if desiredByKey[key] == nil then
			table.insert(toRemoveKeys, key)
		end
	end

	local toCreateSpecs: { BoxSpec } = {}
	for key, spec in pairs(desiredByKey) do
		if existingMap[key] == nil then
			table.insert(toCreateSpecs, spec)
		end
	end

	local totalOps = #toRemoveKeys + #toCreateSpecs
	if totalOps == 0 then
		chunk.Dirty = false
		return 0, true
	end

	-- Nunca remove caixas antigas sem orçamento para publicar o lote completo do chunk
	if budgetRemaining > 0 and budgetRemaining < MAX_PUBLISH_CHANGES_PER_STEP and totalOps > budgetRemaining then
		queueChunkPublish(memberRec, chunkKey)
		return 0, false
	end

	-- 1. Prepara TODAS as novas BaseParts fora do Workspace
	local stagedNew: { { Key: string, Part: BasePart } } = {}
	for _, spec in ipairs(toCreateSpecs) do
		local part = makeBoxPart(member, spec, memberRec.Container)
		-- makeBoxPart já parenteia em Container; criamos fora desvinculando e re-parentando atomicamente
		part.Parent = nil
		table.insert(stagedNew, { Key = spec.Key, Part = part })
	end

	-- 2. Troca atômica sem yield: publica novas e aposenta antigas
	local targetParent = memberRec.Container
	for _, item in ipairs(stagedNew) do
		item.Part.Parent = targetParent
		existingMap[item.Key] = item.Part
		partToMemberRecord[item.Part] = memberRec
		bakedParts[item.Part] = true
	end

	for _, key in ipairs(toRemoveKeys) do
		local oldPart = existingMap[key]
		existingMap[key] = nil
		if oldPart ~= nil then
			retirePart(oldPart, true)
		end
	end

	chunk.Dirty = false
	return totalOps, true
end

local function bakePartIntoBuilding(building: BuildingRecord, sourcePart: BasePart)
	if bakedParts[sourcePart] or sourcePart:GetAttribute("VoxelBoxKey") ~= nil then
		return
	end
	if not sourcePart:IsA("BasePart") or sourcePart.Size.Magnitude < 0.5 then
		return
	end
	local role = classifyPartRole(sourcePart)
	if
		role == "Wall"
		and (
			sourcePart.Transparency >= 0.99
			or (sourcePart:GetAttribute("Destructible") == false and not isPartInAncestorNamed(sourcePart, "Walls"))
		)
	then
		return
	end
	bakedParts[sourcePart] = true
	local extents = sourcePart.Size
	local pitch = computeCellPitchForPart(role, extents)
	local gridX = math.max(1, math.ceil(extents.X / pitch.X))
	local gridY = math.max(1, math.ceil(extents.Y / pitch.Y))
	local gridZ = math.max(1, math.ceil(extents.Z / pitch.Z))

	local memberId = allocateId(role)
	local volume = extents.X * extents.Y * extents.Z
	local isFoundation = role == "Foundation"
	local intactCapacity = if role == "Pillar" then 260 elseif role == "Slab" then 420 else 9999
	local selfWeight = if isFoundation then 0 else math.max(8, volume * 0.08)

	local memberData: MemberData = {
		BuildingId = building.BuildingId,
		MemberId = memberId,
		Role = role,
		OriginCFrame = sourcePart.CFrame,
		Extents = extents,
		CellPitch = pitch,
		GridX = gridX,
		GridY = gridY,
		GridZ = gridZ,
		MaxCellHP = MAX_HP_BY_ROLE[role],
		Color = sourcePart.Color,
		Material = sourcePart.Material,
		MaterialVariant = sourcePart.MaterialVariant,
		IsFoundation = isFoundation,
		ImmuneToRam = isFoundation
			or role == "Pillar"
			or sourcePart:GetAttribute(Constants.ATTRIBUTES.ImmuneToRam) == true,
		IntactCapacity = intactCapacity,
		SelfWeight = selfWeight,
		Chunks = GridCodec.CreateMemberChunks(gridX, gridY, gridZ),
	}

	local container = Instance.new("Folder")
	container.Name = "VoxelMember_" .. memberId
	container.Parent = sourcePart.Parent or building.Model

	local memberRec: MemberRecord = {
		Data = memberData,
		Container = container,
		ChunkParts = {},
		Broken = false,
	}

	building.Members[memberId] = memberData
	building.MemberRecords[memberId] = memberRec
	membersById[memberId] = memberRec
	building.PortsDirty = true

	if isFoundation then
		sourcePart:SetAttribute("VoxelRole", "Foundation")
		sourcePart:SetAttribute("IsFoundation", true)
		sourcePart:SetAttribute("Destructible", false)
		sourcePart:SetAttribute("DestructibleChunk", false)
		sourcePart:SetAttribute(Constants.ATTRIBUTES.ImmuneToRam, true)
		return
	end

	-- Remove peça original após registrar dados
	sourcePart:Destroy()
	bakedParts[sourcePart] = nil

	-- Publica caixas iniciais (intactas -> 1 Part por chunk)
	for chunkKey in pairs(memberData.Chunks) do
		publishChunkBoxes(memberRec, chunkKey, 0)
	end
end

local function ensureBuildingFoundationRoot(building: BuildingRecord)
	local hasFoundation = false
	local minY = math.huge
	local minX = math.huge
	local maxX = -math.huge
	local minZ = math.huge
	local maxZ = -math.huge

	for _, member in pairs(building.Members) do
		if member.IsFoundation then
			hasFoundation = true
			break
		end
		local pos = member.OriginCFrame.Position
		local half = member.Extents * 0.5
		minY = math.min(minY, pos.Y - half.Y)
		minX = math.min(minX, pos.X - half.X)
		maxX = math.max(maxX, pos.X + half.X)
		minZ = math.min(minZ, pos.Z - half.Z)
		maxZ = math.max(maxZ, pos.Z + half.Z)
	end

	if hasFoundation or minY == math.huge then
		return
	end

	-- Fundação virtual no solo para manter compatibilidade com prédios do TestRangeBuilder
	local widthX = math.max(4, maxX - minX + 2)
	local widthZ = math.max(4, maxZ - minZ + 2)
	local center = Vector3.new((minX + maxX) * 0.5, minY - 0.5, (minZ + maxZ) * 0.5)
	local fId = allocateId("VirtualFoundation")
	local fData: MemberData = {
		BuildingId = building.BuildingId,
		MemberId = fId,
		Role = "Foundation",
		OriginCFrame = CFrame.new(center),
		Extents = Vector3.new(widthX, 1.0, widthZ),
		CellPitch = Vector3.new(widthX, 1.0, widthZ),
		GridX = 1,
		GridY = 1,
		GridZ = 1,
		MaxCellHP = 255,
		Color = Color3.fromRGB(90, 90, 90),
		Material = Enum.Material.Concrete,
		MaterialVariant = "",
		IsFoundation = true,
		ImmuneToRam = true,
		IntactCapacity = 99999,
		SelfWeight = 0,
		Chunks = GridCodec.CreateMemberChunks(1, 1, 1),
	}
	building.Members[fId] = fData
	building.PortsDirty = true
end

local function cleanupBuildingRecord(building: BuildingRecord)
	if buildingsById[building.BuildingId] == nil then
		return
	end
	buildingsById[building.BuildingId] = nil
	buildingsByModel[building.Model] = nil

	for memberId, rec in pairs(building.MemberRecords) do
		rec.Broken = true
		membersById[memberId] = nil
		for _, chunkMap in pairs(rec.ChunkParts) do
			for _, part in pairs(chunkMap) do
				retirePart(part, false)
			end
		end
		table.clear(rec.ChunkParts)
	end
	table.clear(building.MemberRecords)
	table.clear(building.Members)
	table.clear(building.Ports)
	table.clear(building.BrokenMembers)
	table.clear(building.OverloadTimers)
	table.clear(building.AnalysisCache)
	table.clear(building.ContactCache)
end

-- P1-03: registra BasePart avulsa (ex.: Workspace.Fortifications) sem destruir a peça original.
local function registerStandalonePart(folder: Instance, sourcePart: BasePart)
	if
		bakedParts[sourcePart]
		or buildingsByModel[sourcePart] ~= nil
		or sourcePart:GetAttribute("VoxelBoxKey") ~= nil
	then
		return
	end
	if sourcePart.Size.Magnitude < 0.5 then
		return
	end

	local role = classifyPartRole(sourcePart)
	local extents = sourcePart.Size
	local pitch = computeCellPitchForPart(role, extents)
	local gridX = math.max(1, math.ceil(extents.X / pitch.X))
	local gridY = math.max(1, math.ceil(extents.Y / pitch.Y))
	local gridZ = math.max(1, math.ceil(extents.Z / pitch.Z))

	local bId = allocateId("FortBuilding")
	local memberId = allocateId("Fort_" .. role)
	local isFoundation = role == "Foundation"

	local memberData: MemberData = {
		BuildingId = bId,
		MemberId = memberId,
		Role = role,
		OriginCFrame = sourcePart.CFrame,
		Extents = extents,
		CellPitch = pitch,
		GridX = gridX,
		GridY = gridY,
		GridZ = gridZ,
		MaxCellHP = MAX_HP_BY_ROLE[role],
		Color = sourcePart.Color,
		Material = sourcePart.Material,
		MaterialVariant = sourcePart.MaterialVariant,
		IsFoundation = isFoundation,
		ImmuneToRam = isFoundation or sourcePart:GetAttribute(Constants.ATTRIBUTES.ImmuneToRam) == true,
		IntactCapacity = 9999,
		SelfWeight = 0,
		Chunks = GridCodec.CreateMemberChunks(gridX, gridY, gridZ),
	}

	local memberRec: MemberRecord = {
		Data = memberData,
		Container = folder,
		ChunkParts = {
			[GridCodec.MakeChunkKey(0, 0, 0)] = {
				["INITIAL_" .. memberId] = sourcePart,
			},
		},
		Broken = false,
	}

	local building: BuildingRecord = {
		BuildingId = bId,
		Model = sourcePart,
		Members = { [memberId] = memberData },
		MemberRecords = { [memberId] = memberRec },
		Ports = {},
		BrokenMembers = {},
		OverloadTimers = {},
		AnalysisCache = {},
		ContactCache = {},
		PortsDirty = false,
		NeedsSupportEval = false,
		LastAttacker = nil,
		LastDamageTool = nil,
		CollapsedPillars = {},
		CollapsedFloors = {},
		IsStandalone = true,
	}

	sourcePart:SetAttribute("VoxelMemberId", memberId)
	sourcePart:SetAttribute("VoxelBuildingId", bId)
	sourcePart:SetAttribute("VoxelRole", role)
	sourcePart:SetAttribute("Destructible", not isFoundation)
	sourcePart:SetAttribute("DestructibleChunk", not isFoundation)

	buildingsById[bId] = building
	buildingsByModel[sourcePart] = building
	membersById[memberId] = memberRec
	partToMemberRecord[sourcePart] = memberRec
	bakedParts[sourcePart] = true

	local trove = serviceTrove
	if trove ~= nil then
		trove:Connect(sourcePart.Destroying, function()
			retirePart(sourcePart, false)
			cleanupBuildingRecord(building)
		end)
	end
end

local function registerBuildingModel(model: Model)
	if buildingsByModel[model] ~= nil then
		return
	end

	local bId = allocateId("Building")
	local building: BuildingRecord = {
		BuildingId = bId,
		Model = model,
		Members = {},
		MemberRecords = {},
		Ports = {},
		BrokenMembers = {},
		OverloadTimers = {},
		AnalysisCache = {},
		ContactCache = {},
		PortsDirty = true,
		NeedsSupportEval = false,
		LastAttacker = nil,
		LastDamageTool = nil,
		CollapsedPillars = {},
		CollapsedFloors = {},
		IsStandalone = false,
	}
	buildingsById[bId] = building
	buildingsByModel[model] = building

	local partsToBake: { BasePart } = {}
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			table.insert(partsToBake, desc)
		end
	end
	for _, part in ipairs(partsToBake) do
		bakePartIntoBuilding(building, part)
	end

	ensureBuildingFoundationRoot(building)
	building.Ports = SupportGraph.BuildContactPorts(building.Members)
	building.PortsDirty = false

	local trove = serviceTrove
	if trove ~= nil then
		trove:Connect(model.DescendantAdded, function(descObj: unknown)
			local desc = descObj :: Instance
			if
				desc:IsA("BasePart")
				and desc:IsDescendantOf(model)
				and not bakedParts[desc]
				and desc:GetAttribute("VoxelBoxKey") == nil
			then
				bakePartIntoBuilding(building, desc)
			end
		end)
		trove:Connect(model.Destroying, function()
			cleanupBuildingRecord(building)
		end)
	end
end

local function watchManagedFolder(folder: Instance)
	if watchedFolders[folder] then
		return
	end
	watchedFolders[folder] = true

	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("Model") then
			registerBuildingModel(child)
		elseif child:IsA("BasePart") and folder.Name == FORTIFICATIONS_FOLDER_NAME then
			registerStandalonePart(folder, child)
		end
	end

	local trove = serviceTrove
	if trove ~= nil then
		trove:Connect(folder.ChildAdded, function(childObj: unknown)
			local child = childObj :: Instance
			if child:IsA("Model") then
				registerBuildingModel(child)
			elseif child:IsA("BasePart") and folder.Name == FORTIFICATIONS_FOLDER_NAME then
				registerStandalonePart(folder, child)
			end
		end)
	end
end

-- P1-04: amostra limitada e envio apenas para clientes dentro de MAX_VFX_DISTANCE.
local function sampleBoxSnapshots(boxes: { RemovedBoxSnapshot }, maxCount: number): { RemovedBoxSnapshot }
	if #boxes <= maxCount then
		return boxes
	end
	local sampled: { RemovedBoxSnapshot } = {}
	for index = 1, maxCount do
		local pick = math.min(#boxes, math.floor((index - 0.5) * #boxes / maxCount) + 1)
		table.insert(sampled, boxes[pick])
	end
	return sampled
end

local function fireNearbyClients(origin: Vector3, payload: { [string]: unknown })
	local remote = destructionRemote
	if remote == nil then
		return
	end
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		if root == nil or not root:IsA("BasePart") or (root.Position - origin).Magnitude <= MAX_VFX_DISTANCE then
			remote:FireClient(player, payload)
		end
	end
end

local function broadcastHitVFX(member: MemberData, origin: Vector3)
	vfxSeedCounter += 1
	fireNearbyClients(origin, {
		Action = "Hit",
		eventType = "ChunkDamaged",
		BuildingId = member.BuildingId,
		MemberId = member.MemberId,
		ImpactPos = origin,
		Center = origin,
		Origin = origin,
		Color = member.Color,
		Material = member.Material,
		MaterialVariant = member.MaterialVariant,
		Seed = vfxSeedCounter,
	})
end

local function broadcastCarveVFX(member: MemberData, removedBoxes: { RemovedBoxSnapshot }, origin: Vector3)
	if #removedBoxes == 0 then
		return
	end
	vfxSeedCounter += 1
	fireNearbyClients(origin, {
		Action = "Carve",
		eventType = "VoxelCarved",
		BuildingId = member.BuildingId,
		MemberId = member.MemberId,
		RemovedBoxes = sampleBoxSnapshots(removedBoxes, MAX_VFX_BOXES),
		Center = origin,
		Origin = origin,
		Color = member.Color,
		Material = member.Material,
		MaterialVariant = member.MaterialVariant,
		Seed = vfxSeedCounter,
	})
end

-- P0-01 + P0-02: colapso por ilha física independente (suporta remoção parcial dentro do mesmo membro)
-- e confirmação de letalidade contra as caixas realmente sólidas da ilha (ignorando buracos).
local function collapseDisconnectedIsland(building: BuildingRecord, island: Types.DisconnectedIsland)
	local removedBoxes: { RemovedBoxSnapshot } = {}
	local solidBoxesForSweep: { { CFrame: CFrame, Size: Vector3 } } = {}
	local fullMemberSet: { [MemberId]: boolean } = {}
	for _, mId in ipairs(island.FullMemberIds) do
		fullMemberSet[mId] = true
	end
	local affectedMemberIds: { MemberId } = {}
	local firstColor: Color3? = nil
	local firstMaterial: Enum.Material? = nil

	for memberId, cellIds in pairs(island.CellsByMember) do
		local rec = building.MemberRecords[memberId]
		if rec == nil or rec.Broken then
			continue
		end
		local member = rec.Data
		if firstColor == nil then
			firstColor = member.Color
			firstMaterial = member.Material
		end
		table.insert(affectedMemberIds, memberId)

		if fullMemberSet[memberId] then
			building.BrokenMembers[memberId] = true
			rec.Broken = true
			building.AnalysisCache[memberId] = nil

			for _, chunkMap in pairs(rec.ChunkParts) do
				for _, part in pairs(chunkMap) do
					table.insert(removedBoxes, {
						CFrame = part.CFrame,
						Size = part.Size,
						Color = part.Color,
						Material = part.Material,
						MaterialVariant = part.MaterialVariant,
					})
					table.insert(solidBoxesForSweep, { CFrame = part.CFrame, Size = part.Size })
					retirePart(part, true)
				end
			end
			table.clear(rec.ChunkParts)
			if not building.IsStandalone and rec.Container.Parent ~= nil then
				rec.Container:Destroy()
			end
			onAnchorInvalidatedSignal:Fire(memberId, -1)
		else
			-- Colapso parcial: remove apenas as células desconectadas desta ilha e mantém o membro vivo
			local dirtyChunks: { [ChunkKey]: boolean } = {}
			for _, cellId in ipairs(cellIds) do
				local gx, gy, gz = GridCodec.UnpackCellId(member, cellId)
				local cellCenterLocal, cellSize = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
				local worldCF = member.OriginCFrame * CFrame.new(cellCenterLocal)
				table.insert(removedBoxes, {
					CFrame = worldCF,
					Size = cellSize,
					Color = member.Color,
					Material = member.Material,
					MaterialVariant = member.MaterialVariant,
				})
				table.insert(solidBoxesForSweep, { CFrame = worldCF, Size = cellSize })

				local cx = math.floor(gx / GridCodec.CHUNK_SIZE)
				local cy = math.floor(gy / GridCodec.CHUNK_SIZE)
				local cz = math.floor(gz / GridCodec.CHUNK_SIZE)
				local chunkKey = GridCodec.MakeChunkKey(cx, cy, cz)
				local chunk = member.Chunks[chunkKey]
				if chunk ~= nil then
					GridCodec.ForceClearCell(
						chunk,
						gx - cx * GridCodec.CHUNK_SIZE,
						gy - cy * GridCodec.CHUNK_SIZE,
						gz - cz * GridCodec.CHUNK_SIZE,
						member.MaxCellHP
					)
					dirtyChunks[chunkKey] = true
				end
				onAnchorInvalidatedSignal:Fire(memberId, cellId)
			end
			for chunkKey in pairs(dirtyChunks) do
				queueChunkPublish(rec, chunkKey)
			end
		end
	end

	if #removedBoxes == 0 then
		return
	end

	local boundsCenter = (island.WorldMin + island.WorldMax) * 0.5
	local boundsSize = island.WorldMax - island.WorldMin + Vector3.new(2, LETHAL_DROP_SWEEP_STUDS, 2)

	-- P0-02 + Hotfix Marreta: esmagamento letal exige laje/seção grande acima do jogador; nunca por abrir buraco de parede na Marreta.
	local allowLethalCrush = island.HasSubstantialSlab and building.LastDamageTool ~= "Sledgehammer"
	if allowLethalCrush then
		local broadCenter = boundsCenter - Vector3.new(0, LETHAL_DROP_SWEEP_STUDS * 0.5, 0)
		local broadHitParts = Workspace:GetPartBoundsInBox(CFrame.new(broadCenter), boundsSize)
		local candidateHumanoids: { [Humanoid]: Model } = {}
		for _, part in ipairs(broadHitParts) do
			local model = part:FindFirstAncestorOfClass("Model")
			local hum = if model then model:FindFirstChildOfClass("Humanoid") else nil
			local hrp = if model then model:FindFirstChild("HumanoidRootPart") else nil
			if hum and hum.Health > 0 and hrp and hrp:IsA("BasePart") and hrp.Position.Y <= island.WorldMax.Y then
				candidateHumanoids[hum] = model :: Model
			end
		end

		local killed: { [Humanoid]: boolean } = {}
		if next(candidateHumanoids) ~= nil then
			for _, box in ipairs(solidBoxesForSweep) do
				local sweptCF = box.CFrame - Vector3.new(0, LETHAL_DROP_SWEEP_STUDS * 0.5, 0)
				local sweptSize = box.Size + Vector3.new(0, LETHAL_DROP_SWEEP_STUDS, 0)
				for _, part in ipairs(Workspace:GetPartBoundsInBox(sweptCF, sweptSize)) do
					local model = part:FindFirstAncestorOfClass("Model")
					local hum = if model then model:FindFirstChildOfClass("Humanoid") else nil
					if hum and candidateHumanoids[hum] ~= nil and not killed[hum] and hum.Health > 0 then
						killed[hum] = true
						hum:TakeDamage(hum.MaxHealth)
					end
				end
			end
		end
	end

	vfxSeedCounter += 1
	fireNearbyClients(boundsCenter, {
		Action = "Collapse",
		eventType = "StructureCollapsed",
		BuildingId = building.BuildingId,
		MemberIds = affectedMemberIds,
		RemovedBoxes = sampleBoxSnapshots(removedBoxes, MAX_VFX_BOXES),
		Center = boundsCenter,
		Origin = boundsCenter,
		Color = firstColor or Color3.fromRGB(130, 122, 112),
		Material = firstMaterial or Enum.Material.Concrete,
		WorldBoundsCenter = boundsCenter,
		WorldBoundsSize = boundsSize,
		Reason = island.Reason,
		Seed = vfxSeedCounter,
	})
end

local function applyCarveToMember(
	memberRec: MemberRecord,
	shape: Types.CarveShape,
	worldOrigin: Vector3,
	attacker: Player?
): boolean
	local member = memberRec.Data
	if member.IsFoundation or memberRec.Broken then
		return false
	end

	local carveRes = Carve.ApplyShape(member, shape)
	if carveRes.RemovedCells <= 0 then
		-- P2-01: feedback imediato em danos parciais (ex.: 1º golpe da Marreta)
		if carveRes.DamagedCells > 0 then
			broadcastHitVFX(member, worldOrigin)
			return true
		end
		return false
	end

	local removedSnapshots: { RemovedBoxSnapshot } = {}
	for _, cellId in ipairs(carveRes.RemovedCellIds) do
		local gx, gy, gz = GridCodec.UnpackCellId(member, cellId)
		local cellCenterLocal, cellSize = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
		table.insert(removedSnapshots, {
			CFrame = member.OriginCFrame * CFrame.new(cellCenterLocal),
			Size = cellSize,
			Color = member.Color,
			Material = member.Material,
			MaterialVariant = member.MaterialVariant,
		})
	end

	for _, cellId in ipairs(carveRes.RemovedCellIds) do
		onAnchorInvalidatedSignal:Fire(member.MemberId, cellId)
	end

	for _, chunkKey in ipairs(carveRes.DirtyChunks) do
		queueChunkPublish(memberRec, chunkKey)
	end

	local building = buildingsById[member.BuildingId]
	if building ~= nil then
		building.LastAttacker = attacker
		building.NeedsSupportEval = true
	end

	broadcastCarveVFX(member, removedSnapshots, worldOrigin)
	return true
end

function DestructionService.IsWorldAnchorSolid(memberId: string, cellId: number): boolean
	local memberRec = membersById[memberId]
	if memberRec == nil or memberRec.Broken then
		return false
	end
	local member = memberRec.Data
	if cellId < 0 then
		for _, chunk in pairs(member.Chunks) do
			if chunk.SolidCount > 0 then
				return true
			end
		end
		return false
	end
	local gx, gy, gz = GridCodec.UnpackCellId(member, cellId)
	return GridCodec.IsMemberCellSolid(member, gx, gy, gz)
end

function DestructionService.ApplyAuthoritativeDamage(
	targetPart: BasePart,
	damage: number,
	toolType: string,
	attacker: Player?,
	impactPos: Vector3,
	impactNormal: Vector3?
): boolean
	local memberRec = partToMemberRecord[targetPart]
	if memberRec == nil then
		local memberIdAttr = targetPart:GetAttribute("VoxelMemberId")
		if type(memberIdAttr) == "string" then
			memberRec = membersById[memberIdAttr]
		end
	end
	if memberRec == nil or memberRec.Broken then
		return false
	end

	local member = memberRec.Data
	if member.IsFoundation then
		return false
	end
	if (toolType == "Ram" or toolType == "VehicleRam") and member.ImmuneToRam then
		return false
	end

	local parentBuilding = buildingsById[member.BuildingId]
	if parentBuilding ~= nil then
		parentBuilding.LastDamageTool = toolType
	end

	local localCenter = member.OriginCFrame:PointToObjectSpace(impactPos)
	local effectiveDamage = if toolType == "Sledgehammer" then SLEDGE_DAMAGE_BY_ROLE[member.Role] else damage
	if toolType == "Sledgehammer" then
		local normal = impactNormal
		if not normal then
			local hit = targetPart.CFrame:PointToObjectSpace(impactPos)
			local margin = targetPart.Size * 0.5 - Vector3.new(math.abs(hit.X), math.abs(hit.Y), math.abs(hit.Z))
			local face = if margin.X <= margin.Y and margin.X <= margin.Z
				then Vector3.xAxis * (if hit.X < 0 then -1 else 1)
				elseif margin.Y <= margin.Z then Vector3.yAxis * (if hit.Y < 0 then -1 else 1)
				else Vector3.zAxis * (if hit.Z < 0 then -1 else 1)
			normal = targetPart.CFrame:VectorToWorldSpace(face)
		end
		local localDir = member.OriginCFrame:VectorToObjectSpace(-normal)
		local surfaceCell = localCenter + localDir * 0.02
		return applyCarveToMember(memberRec, {
			Kind = "Capsule",
			StartLocal = surfaceCell,
			EndLocal = surfaceCell + localDir * 1.35,
			Radius = 1.35,
			Damage = effectiveDamage,
			FirstCell = nil,
		}, impactPos, attacker)
	elseif toolType == "BreachCharge" then
		return applyCarveToMember(memberRec, {
			Kind = "OrientedBox",
			LocalCFrame = CFrame.new(localCenter),
			HalfExtents = Vector3.new(3.0, 3.0, 2.2),
			Damage = math.max(effectiveDamage, 180),
		}, impactPos, attacker)
	end

	return applyCarveToMember(memberRec, {
		Kind = "Sphere",
		CenterLocal = localCenter,
		Radius = if toolType == "TankCannon" then 5.5 else 3.8,
		Damage = effectiveDamage,
		MinDamageFactor = 0.45,
	}, impactPos, attacker)
end

function DestructionService.ApplyExplosion(
	origin: Vector3,
	radius: number,
	damage: number,
	attacker: Player?,
	sourceType: string?
)
	local isVehicleRam = sourceType == "Ram" or sourceType == "VehicleRam"
	local effectiveRadius = math.max(1.0, radius)
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	local roots: { Instance } = {}
	for _, folderName in ipairs({
		Constants.WORKSPACE_FOLDERS.DestructibleHouses,
		Constants.WORKSPACE_FOLDERS.DestructibleBuildings,
		FORTIFICATIONS_FOLDER_NAME,
	}) do
		local folder = Workspace:FindFirstChild(folderName)
		if folder ~= nil then
			table.insert(roots, folder)
		end
	end
	if #roots == 0 then
		return
	end
	overlap.FilterDescendantsInstances = roots

	local hitParts = Workspace:GetPartBoundsInRadius(origin, effectiveRadius, overlap)
	local touchedMembers: { [MemberId]: boolean } = {}
	for _, part in ipairs(hitParts) do
		local memberRec = partToMemberRecord[part]
		if memberRec == nil or memberRec.Broken or touchedMembers[memberRec.Data.MemberId] then
			continue
		end
		if isVehicleRam and memberRec.Data.ImmuneToRam then
			continue
		end
		touchedMembers[memberRec.Data.MemberId] = true
		local bRec = buildingsById[memberRec.Data.BuildingId]
		if bRec ~= nil then
			bRec.LastDamageTool = sourceType or "Explosion"
		end
		local localCenter = memberRec.Data.OriginCFrame:PointToObjectSpace(origin)
		applyCarveToMember(memberRec, {
			Kind = "Sphere",
			CenterLocal = localCenter,
			Radius = effectiveRadius,
			Damage = damage,
			MinDamageFactor = 0.35,
		}, origin, attacker)
	end
end

local PARTIAL_COLLAPSE_RADIUS_STUDS = 11.0
local PILLAR_COMPROMISED_RATIO = 0.40

local function evaluateProgressivePillarCollapse(building: BuildingRecord)
	if building.CollapsedPillars == nil then
		building.CollapsedPillars = {}
	end
	if building.CollapsedFloors == nil then
		building.CollapsedFloors = {}
	end

	local foundationTopY = -math.huge
	for _, member in pairs(building.Members) do
		if member.IsFoundation then
			local topY = member.OriginCFrame.Position.Y + member.Extents.Y * 0.5
			if topY > foundationTopY then
				foundationTopY = topY
			end
		end
	end
	if foundationTopY == -math.huge then
		return
	end

	local pillarsByFloor: { [number]: { Total: number, Compromised: number, BaseY: number } } = {}
	local newlyCompromised: { { Id: MemberId, TopPos: Vector3, FloorIndex: number } } = {}

	for memberId, member in pairs(building.Members) do
		if member.Role ~= "Pillar" then
			continue
		end
		local rec = building.MemberRecords[memberId]
		local floorIndex = math.max(0, math.floor((member.OriginCFrame.Position.Y - foundationTopY) / 10))
		local floorStats = pillarsByFloor[floorIndex]
		if floorStats == nil then
			floorStats = {
				Total = 0,
				Compromised = 0,
				BaseY = member.OriginCFrame.Position.Y - member.Extents.Y * 0.5,
			}
			pillarsByFloor[floorIndex] = floorStats
		end
		floorStats.Total += 1

		local isCompromised = (rec == nil or rec.Broken or building.BrokenMembers[memberId] == true)
		if not isCompromised then
			local analysis = SupportGraph.AnalyzeMemberCached(member, building.AnalysisCache)
			if
				analysis.TotalSolidCells == 0
				or analysis.IsSeveredVertically
				or analysis.MinCrossSectionRatio < PILLAR_COMPROMISED_RATIO
			then
				isCompromised = true
			end
		end

		if isCompromised then
			floorStats.Compromised += 1
			if not building.CollapsedPillars[memberId] then
				building.CollapsedPillars[memberId] = true
				local topPos = member.OriginCFrame.Position + Vector3.new(0, member.Extents.Y * 0.5, 0)
				table.insert(newlyCompromised, { Id = memberId, TopPos = topPos, FloorIndex = floorIndex })
			end
		end
	end

	-- 1) Colapso localizado em balanço acima de cada coluna recém-comprometida (raio ~11 studs)
	for _, entry in ipairs(newlyCompromised) do
		for targetId, targetMember in pairs(building.Members) do
			if targetMember.IsFoundation or (targetMember.Role ~= "Slab" and targetMember.Role ~= "Wall") then
				continue
			end
			if targetMember.OriginCFrame.Position.Y < entry.TopPos.Y - 2.5 then
				continue
			end
			local targetRec = building.MemberRecords[targetId]
			if targetRec == nil or targetRec.Broken then
				continue
			end
			local localCenter = targetMember.OriginCFrame:PointToObjectSpace(entry.TopPos)
			applyCarveToMember(targetRec, {
				Kind = "Sphere",
				CenterLocal = localCenter,
				Radius = PARTIAL_COLLAPSE_RADIUS_STUDS,
				Damage = 9999,
				MinDamageFactor = 1.0,
			}, entry.TopPos, building.LastAttacker)
		end
	end

	-- 2) Colapso total do pavimento quando >= 50% das colunas daquele pavimento forem comprometidas
	for floorIndex, stats in pairs(pillarsByFloor) do
		if stats.Total >= 2 and stats.Compromised * 2 >= stats.Total and not building.CollapsedFloors[floorIndex] then
			building.CollapsedFloors[floorIndex] = true
			local floorBaseY = stats.BaseY - 1.5
			local floorCellsByMember: { [MemberId]: { Types.CellId } } = {}
			local fullMemberIds: { MemberId } = {}
			local totalSolid = 0
			local hasSlab = false
			local minP = Vector3.new(math.huge, math.huge, math.huge)
			local maxP = Vector3.new(-math.huge, -math.huge, -math.huge)

			for targetId, targetMember in pairs(building.Members) do
				if targetMember.IsFoundation or building.BrokenMembers[targetId] then
					continue
				end
				if targetMember.OriginCFrame.Position.Y < floorBaseY then
					continue
				end
				local cellList: { Types.CellId } = {}
				for gz = 0, targetMember.GridZ - 1 do
					for gy = 0, targetMember.GridY - 1 do
						for gx = 0, targetMember.GridX - 1 do
							if GridCodec.IsMemberCellSolid(targetMember, gx, gy, gz) then
								table.insert(cellList, GridCodec.PackCellId(targetMember, gx, gy, gz))
							end
						end
					end
				end
				if #cellList > 0 then
					floorCellsByMember[targetId] = cellList
					table.insert(fullMemberIds, targetId)
					totalSolid += #cellList
					if targetMember.Role == "Slab" then
						hasSlab = true
					end
					local half = targetMember.Extents * 0.5
					local p = targetMember.OriginCFrame.Position
					minP = Vector3.new(
						math.min(minP.X, p.X - half.X),
						math.min(minP.Y, p.Y - half.Y),
						math.min(minP.Z, p.Z - half.Z)
					)
					maxP = Vector3.new(
						math.max(maxP.X, p.X + half.X),
						math.max(maxP.Y, p.Y + half.Y),
						math.max(maxP.Z, p.Z + half.Z)
					)
				end
			end

			if totalSolid > 0 then
				collapseDisconnectedIsland(building, {
					Components = {},
					CellsByMember = floorCellsByMember,
					FullMemberIds = fullMemberIds,
					TotalSolidCells = totalSolid,
					HasSubstantialSlab = hasSlab,
					WorldMin = minP,
					WorldMax = maxP,
					Reason = "Overload",
				})
				building.NeedsSupportEval = true
			end
		end
	end
end

local function stepSupportAndPublish(dt: number)
	-- 1. Publica chunks sujos atomicamente respeitando orçamento de ~64 alterações/passo (fila O(1))
	local budget = MAX_PUBLISH_CHANGES_PER_STEP
	while budget > 0 do
		local job = dequeueChunkPublish()
		if job == nil then
			break
		end
		local token = job.MemberRec.Data.MemberId .. "|" .. job.ChunkKey
		pendingPublishSet[token] = nil
		local used, published = publishChunkBoxes(job.MemberRec, job.ChunkKey, budget)
		budget -= used
		if not published then
			break
		end
	end

	-- 2. Avalia BFS por componentes + cache incremental + janela 0.15s nos prédios afetados ou sob sobrecarga
	for _, building in pairs(buildingsById) do
		if building.IsStandalone then
			continue
		end
		local hasActiveOverload = false
		for _, timer in pairs(building.OverloadTimers) do
			if timer > 0 then
				hasActiveOverload = true
				break
			end
		end
		if not building.NeedsSupportEval and not hasActiveOverload then
			continue
		end

		if building.PortsDirty then
			building.Ports = SupportGraph.BuildContactPorts(building.Members)
			table.clear(building.ContactCache)
			building.PortsDirty = false
		end

		evaluateProgressivePillarCollapse(building)

		local eval = SupportGraph.EvaluateBuilding(
			building.Members,
			building.Ports,
			building.BrokenMembers,
			building.OverloadTimers,
			dt,
			building.AnalysisCache,
			building.ContactCache
		)
		building.NeedsSupportEval = #eval.OverloadedIds > 0

		for _, island in ipairs(eval.DisconnectedIslands) do
			collapseDisconnectedIsland(building, island)
		end
		if #eval.FailedOverloadIslands > 0 then
			for _, island in ipairs(eval.FailedOverloadIslands) do
				collapseDisconnectedIsland(building, island)
			end
			building.NeedsSupportEval = true
		end
	end
end

local function handleClientDamageRequest(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end
	local payload = rawPayload :: { [string]: unknown }
	local impactPos, targetPartId = payload.impactPos, payload.targetPartId
	if payload.toolType ~= "Sledgehammer" or typeof(impactPos) ~= "Vector3" or type(targetPartId) ~= "string" then
		return
	end

	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local head = if character then character:FindFirstChild("Head") else nil
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if not character or not root or not root:IsA("BasePart") or not humanoid or humanoid.Health <= 0 then
		return
	end

	local distance = (root.Position - impactPos).Magnitude
	local now = os.clock()
	if distance ~= distance or distance > SLEDGEHAMMER_MAX_DISTANCE or (sledgeCooldowns[player.UserId] or 0) > now then
		return
	end
	sledgeCooldowns[player.UserId] = now + SLEDGEHAMMER_COOLDOWN

	local origin = if head and head:IsA("BasePart") then head.Position else root.Position
	local direction = impactPos - origin
	if direction.Magnitude < 0.01 then
		return
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true
	local hit = Workspace:Raycast(origin, direction + direction.Unit * 0.25, params)
	if not hit or not hit.Instance:IsA("BasePart") or (hit.Position - impactPos).Magnitude > 0.5 then
		return
	end
	local part = hit.Instance
	if part:GetAttribute("DestructibleId") ~= targetPartId and part:GetFullName() ~= targetPartId then
		return
	end
	DestructionService.ApplyAuthoritativeDamage(part, 55, "Sledgehammer", player, hit.Position, hit.Normal)
end

function DestructionService.RunSelfTests(): (boolean, string)
	local okG, msgG = GreedyBoxes.RunRegressionTest()
	if not okG then
		return false, msgG
	end
	local okS, msgS = SupportGraph.RunSelfTest()
	if not okS then
		return false, msgS
	end
	return true, msgG .. " | " .. msgS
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

	for _, folderName in ipairs({
		Constants.WORKSPACE_FOLDERS.DestructibleHouses,
		Constants.WORKSPACE_FOLDERS.DestructibleBuildings,
		FORTIFICATIONS_FOLDER_NAME,
	}) do
		local folder = Workspace:FindFirstChild(folderName)
		if folder ~= nil then
			watchManagedFolder(folder)
		end
	end

	trove:Connect(Workspace.ChildAdded, function(childObj: unknown)
		local child = childObj :: Instance
		if
			child.Name == Constants.WORKSPACE_FOLDERS.DestructibleHouses
			or child.Name == Constants.WORKSPACE_FOLDERS.DestructibleBuildings
			or child.Name == FORTIFICATIONS_FOLDER_NAME
		then
			watchManagedFolder(child)
		end
	end)

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleClientDamageRequest(playerObj :: Player, rawPayload)
		end
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		sledgeCooldowns[player.UserId] = nil
	end)

	trove:Connect(RunService.Heartbeat, function(dtObj: unknown)
		stepSupportAndPublish(dtObj :: number)
	end)
end

function DestructionService.Shutdown()
	if isShuttingDown then
		return
	end
	isShuttingDown = true

	table.clear(buildingsById)
	table.clear(buildingsByModel)
	table.clear(membersById)
	table.clear(partToMemberRecord)
	table.clear(watchedFolders)
	table.clear(bakedParts)
	table.clear(pendingPublishes)
	pendingReadHead = 1
	table.clear(pendingPublishSet)
	table.clear(sledgeCooldowns)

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
