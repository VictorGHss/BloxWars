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
	Model: Model,
	Members: { [MemberId]: MemberData },
	MemberRecords: { [MemberId]: MemberRecord },
	Ports: { ContactPort },
	BrokenMembers: { [MemberId]: boolean },
	OverloadTimers: { [MemberId]: number },
	PortsDirty: boolean,
	NeedsSupportEval: boolean,
	LastAttacker: Player?,
}

type PendingPublish = {
	MemberRec: MemberRecord,
	ChunkKey: ChunkKey,
}

local MAX_PUBLISH_CHANGES_PER_STEP = 64
local SLEDGEHAMMER_MAX_DISTANCE = 10
local SLEDGEHAMMER_COOLDOWN = 0.25
local LETHAL_COLLAPSE_MIN_CELLS = 12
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
local buildingsByModel: { [Model]: BuildingRecord } = {}
local membersById: { [MemberId]: MemberRecord } = {}
local partToMemberRecord: { [BasePart]: MemberRecord } = {}
local watchedFolders: { [Instance]: boolean } = {}
local bakedParts: { [BasePart]: boolean } = {}

local pendingPublishes: { PendingPublish } = {}
local pendingPublishSet: { [string]: boolean } = {}

local sledgeCooldowns: { [number]: number } = {}

local isInitialized = false
local isStarted = false
local isShuttingDown = false
local nextIdCounter = 0

local function allocateId(prefix: string): string
	nextIdCounter += 1
	return string.format("%s_%d_%s", prefix, nextIdCounter, string.sub(HttpService:GenerateGUID(false), 1, 6))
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

local function publishChunkBoxes(memberRec: MemberRecord, chunkKey: ChunkKey, budgetRemaining: number): number
	local member = memberRec.Data
	local chunk = member.Chunks[chunkKey]
	if chunk == nil or memberRec.Broken then
		return 0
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

	local changes = 0

	-- Remove caixas obsoletas
	local toRemove: { string } = {}
	for key, part in pairs(existingMap) do
		if desiredByKey[key] == nil then
			table.insert(toRemove, key)
			partToMemberRecord[part] = nil
			part:Destroy()
			changes += 1
		end
	end
	for _, key in ipairs(toRemove) do
		existingMap[key] = nil
	end

	-- Cria apenas caixas novas (reaproveita caixas inalteradas)
	for key, spec in pairs(desiredByKey) do
		if existingMap[key] == nil then
			if changes >= budgetRemaining and budgetRemaining > 0 then
				-- Adia restante para o próximo frame se orçamento estourou
				queueChunkPublish(memberRec, chunkKey)
				break
			end
			local part = makeBoxPart(member, spec, memberRec.Container)
			existingMap[key] = part
			partToMemberRecord[part] = memberRec
			bakedParts[part] = true
			changes += 1
		end
	end

	chunk.Dirty = false
	return changes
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
		PortsDirty = true,
		NeedsSupportEval = false,
		LastAttacker = nil,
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
		end
	end

	local trove = serviceTrove
	if trove ~= nil then
		trove:Connect(folder.ChildAdded, function(childObj: unknown)
			local child = childObj :: Instance
			if child:IsA("Model") then
				registerBuildingModel(child)
			end
		end)
	end
end

local function broadcastCarveVFX(member: MemberData, removedBoxes: { RemovedBoxSnapshot }, origin: Vector3)
	local remote = destructionRemote
	if remote == nil or #removedBoxes == 0 then
		return
	end
	remote:FireAllClients({
		Action = "Carve",
		eventType = "VoxelCarved",
		BuildingId = member.BuildingId,
		MemberId = member.MemberId,
		RemovedBoxes = removedBoxes,
		Boxes = removedBoxes,
		Center = origin,
		Origin = origin,
		Color = member.Color,
		Material = member.Material,
	})
end

local function collapseMemberIsland(
	building: BuildingRecord,
	memberIds: { MemberId },
	reason: "Disconnected" | "Overload"
)
	if #memberIds == 0 then
		return
	end

	local removedBoxes: { RemovedBoxSnapshot } = {}
	local fallingMembers: { MemberData } = {}
	local fallingCells = 0
	local slabFalling = false
	local minP = Vector3.new(math.huge, math.huge, math.huge)
	local maxP = Vector3.new(-math.huge, -math.huge, -math.huge)

	for _, memberId in ipairs(memberIds) do
		if building.BrokenMembers[memberId] then
			continue
		end
		building.BrokenMembers[memberId] = true
		local rec = building.MemberRecords[memberId]
		if rec == nil or rec.Broken then
			continue
		end
		rec.Broken = true

		local member = rec.Data
		local solidCells = 0
		for _, chunk in pairs(member.Chunks) do
			solidCells += chunk.SolidCount
		end
		if solidCells > 0 then
			fallingCells += solidCells
			slabFalling = slabFalling
				or (
					member.Role == "Slab"
					and solidCells >= 4
					and solidCells * 2 >= member.GridX * member.GridY * member.GridZ
				)
			table.insert(fallingMembers, member)
		end
		building.OverloadTimers[memberId] = nil
		local half = member.Extents * 0.5
		local pos = member.OriginCFrame.Position
		minP = Vector3.new(
			math.min(minP.X, pos.X - half.X),
			math.min(minP.Y, pos.Y - half.Y),
			math.min(minP.Z, pos.Z - half.Z)
		)
		maxP = Vector3.new(
			math.max(maxP.X, pos.X + half.X),
			math.max(maxP.Y, pos.Y + half.Y),
			math.max(maxP.Z, pos.Z + half.Z)
		)

		for _, chunkMap in pairs(rec.ChunkParts) do
			for _, part in pairs(chunkMap) do
				table.insert(removedBoxes, {
					CFrame = part.CFrame,
					Size = part.Size,
					Color = part.Color,
					Material = part.Material,
					MaterialVariant = part.MaterialVariant,
				})
				partToMemberRecord[part] = nil
				part:Destroy()
			end
		end
		table.clear(rec.ChunkParts)
		if rec.Container.Parent ~= nil then
			rec.Container:Destroy()
		end

		onAnchorInvalidatedSignal:Fire(memberId, -1)
	end

	if #removedBoxes == 0 then
		return
	end

	local boundsCenter = (minP + maxP) * 0.5
	local boundsSize = maxP - minP + Vector3.new(2, 6, 2)

	if slabFalling or fallingCells >= LETHAL_COLLAPSE_MIN_CELLS then
		local damagedHumanoids: { [Humanoid]: boolean } = {}
		for _, member in ipairs(fallingMembers) do
			local sweptCFrame = member.OriginCFrame - Vector3.yAxis * 2
			local sweptSize = member.Extents + Vector3.new(0, 4, 0)
			for _, part in ipairs(Workspace:GetPartBoundsInBox(sweptCFrame, sweptSize)) do
				local model = part:FindFirstAncestorOfClass("Model")
				local hum = if model then model:FindFirstChildOfClass("Humanoid") else nil
				if hum and hum.Health > 0 and not damagedHumanoids[hum] then
					damagedHumanoids[hum] = true
					hum:TakeDamage(hum.MaxHealth)
				end
			end
		end
	end

	local remote = destructionRemote
	if remote ~= nil then
		remote:FireAllClients({
			Action = "Collapse",
			eventType = "StructureCollapsed",
			BuildingId = building.BuildingId,
			MemberIds = memberIds,
			RemovedBoxes = removedBoxes,
			Boxes = removedBoxes,
			Center = boundsCenter,
			Origin = boundsCenter,
			WorldBoundsCenter = boundsCenter,
			WorldBoundsSize = boundsSize,
			Reason = reason,
		})
	end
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
		return carveRes.DamagedCells > 0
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
	if toolType == "Ram" and member.ImmuneToRam then
		return false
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
	_sourceType: string?
)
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
		touchedMembers[memberRec.Data.MemberId] = true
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

local function stepSupportAndPublish(dt: number)
	-- 1. Publica chunks sujos respeitando orçamento de ~64 alterações/passo
	local budget = MAX_PUBLISH_CHANGES_PER_STEP
	while budget > 0 and #pendingPublishes > 0 do
		local job = table.remove(pendingPublishes, 1) :: PendingPublish
		pendingPublishSet[job.MemberRec.Data.MemberId .. "|" .. job.ChunkKey] = nil
		local used = publishChunkBoxes(job.MemberRec, job.ChunkKey, budget)
		budget -= used
	end

	-- 2. Avalia BFS + capacidade de carga (janela 0.15s) nos prédios afetados ou sob sobrecarga
	for _, building in pairs(buildingsById) do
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
			building.PortsDirty = false
		end

		local eval = SupportGraph.EvaluateBuilding(
			building.Members,
			building.Ports,
			building.BrokenMembers,
			building.OverloadTimers,
			dt
		)
		building.NeedsSupportEval = #eval.OverloadedIds > 0

		if #eval.DisconnectedIds > 0 then
			collapseMemberIsland(building, eval.DisconnectedIds, "Disconnected")
		end
		if #eval.FailedOverloadIds > 0 then
			collapseMemberIsland(building, eval.FailedOverloadIds, "Overload")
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
