--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Config"):WaitForChild("Constants"))
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))

export type FortificationSpec = {
	DisplayName: string,
	Size: Vector3,
	MaxHP: number,
	Material: Enum.Material,
	Color: Color3,
}

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local FORTIFICATIONS_FOLDER_NAME = "Fortifications"
local PLACE_COOLDOWN_SECONDS = 0.4
local MAX_PLACE_DISTANCE_STUDS = 12
local SUPPORT_RAYCAST_DEPTH_STUDS = 2.5

local FORTIFICATION_CATALOG: { [string]: FortificationSpec } = table.freeze({
	SandbagWall = table.freeze({
		DisplayName = "Saco de Areia",
		Size = Vector3.new(8, 3.5, 2.2),
		MaxHP = 220,
		Material = Enum.Material.Sand,
		Color = Color3.fromRGB(194, 178, 128),
	}),
	WoodBarricade = table.freeze({
		DisplayName = "Barricada",
		Size = Vector3.new(8, 6, 1.5),
		MaxHP = 180,
		Material = Enum.Material.WoodPlanks,
		Color = Color3.fromRGB(139, 90, 43),
	}),
	DeployableShield = table.freeze({
		DisplayName = "Escudo Dobrável",
		Size = Vector3.new(6, 4.5, 1.0),
		MaxHP = 300,
		Material = Enum.Material.Metal,
		Color = Color3.fromRGB(95, 106, 114),
	}),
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

local FortificationService = {}

local serviceTrove: TroveLike? = nil
local fortificationRemote: RemoteEvent? = nil
local fortificationsFolder: Folder? = nil
local isInitialized = false
local isStarted = false
local isShuttingDown = false
local pieceCounter = 0

local playerQueues: { [number]: { Part } } = {}
local playerCooldowns: { [number]: number } = {}

local function isFiniteVector3(vec: Vector3): boolean
	local mag = vec.Magnitude
	return mag == mag and mag < 1e6
end

local function ensureFortificationsFolder(): Folder
	local existing = Workspace:FindFirstChild(FORTIFICATIONS_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = FORTIFICATIONS_FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

local function prunePlayerQueue(queue: { Part })
	local writeIndex = 1
	for readIndex = 1, #queue do
		local part = queue[readIndex]
		if part.Parent ~= nil then
			queue[writeIndex] = part
			writeIndex += 1
		end
	end
	for clearIndex = writeIndex, #queue do
		queue[clearIndex] = nil
	end
end

local function getOrCreateQueue(userId: number): { Part }
	local queue = playerQueues[userId]
	if queue == nil then
		queue = {}
		playerQueues[userId] = queue
	end
	return queue
end

local function sendPlacementFeedback(
	player: Player,
	accepted: boolean,
	reason: string?,
	pieceType: string?,
	activeCount: number?
)
	local remote = fortificationRemote
	if remote == nil or player.Parent ~= Players then
		return
	end

	remote:FireClient(player, {
		accepted = accepted,
		reason = reason,
		pieceType = pieceType,
		activeCount = activeCount,
	})
end

local function hasSolidSupportBelow(cframe: CFrame, size: Vector3, character: Model): boolean
	local origin = (cframe * CFrame.new(0, -size.Y * 0.5 + 0.5, 0)).Position
	local direction = Vector3.new(0, -SUPPORT_RAYCAST_DEPTH_STUDS, 0)

	local filterList: { Instance } = { character }
	local noBuildZones = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.NoBuildZones)
	if noBuildZones ~= nil then
		table.insert(filterList, noBuildZones)
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = filterList
	rayParams.IgnoreWater = true

	local result = Workspace:Raycast(origin, direction, rayParams)
	return result ~= nil
end

local function checkOverlapViolation(cframe: CFrame, size: Vector3): string?
	local probePart = Instance.new("Part")
	probePart.Name = "__FortificationProbe"
	probePart.Size = size
	probePart.CFrame = cframe
	probePart.Anchored = true
	probePart.CanCollide = false
	probePart.CanTouch = false
	probePart.CanQuery = false
	probePart.Transparency = 1
	probePart.Parent = Workspace

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = { probePart }

	local ok, overlappingOrErr = pcall(function()
		return Workspace:GetPartsInPart(probePart, overlapParams)
	end)

	probePart:Destroy()

	if not ok then
		return "OverlapCheckFailed"
	end

	local overlapping = overlappingOrErr :: { BasePart }
	local noBuildZones = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.NoBuildZones)
	local vehiclesFolder = Workspace:FindFirstChild("Vehicles")

	for _, hitPart in ipairs(overlapping) do
		if noBuildZones ~= nil and hitPart:IsDescendantOf(noBuildZones) then
			return "NoBuildZone"
		end
		if CollectionService:HasTag(hitPart, "NoBuildZone") then
			return "NoBuildZone"
		end

		local ancestorModel = hitPart:FindFirstAncestorOfClass("Model")
		if ancestorModel ~= nil then
			if Players:GetPlayerFromCharacter(ancestorModel) ~= nil then
				return "PlayerOverlap"
			end
			if ancestorModel:FindFirstChildOfClass("Humanoid") ~= nil then
				return "PlayerOverlap"
			end
		end

		if vehiclesFolder ~= nil and hitPart:IsDescendantOf(vehiclesFolder) then
			return "VehicleOverlap"
		end
		if CollectionService:HasTag(hitPart, "Vehicle") then
			return "VehicleOverlap"
		end
		if ancestorModel ~= nil then
			if CollectionService:HasTag(ancestorModel, "Vehicle") then
				return "VehicleOverlap"
			end
			if ancestorModel:FindFirstChildWhichIsA("VehicleSeat", true) ~= nil then
				return "VehicleOverlap"
			end
		end
	end

	return nil
end

local function cleanupPlayerFortifications(userId: number)
	local queue = playerQueues[userId]
	if queue ~= nil then
		playerQueues[userId] = nil
		for _, part in ipairs(queue) do
			if part.Parent ~= nil then
				part:Destroy()
			end
		end
		table.clear(queue)
	end
	playerCooldowns[userId] = nil
end

local function handlePlaceRequest(player: Player, rawPayload: unknown)
	if isShuttingDown then
		return
	end

	if type(rawPayload) ~= "table" then
		sendPlacementFeedback(player, false, "InvalidPayload", nil, nil)
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local pieceType = payload["pieceType"]
	local cframe = payload["cframe"]

	if type(pieceType) ~= "string" or typeof(cframe) ~= "CFrame" then
		sendPlacementFeedback(player, false, "InvalidPayload", nil, nil)
		return
	end

	if not isFiniteVector3(cframe.Position) then
		sendPlacementFeedback(player, false, "InvalidCFrame", pieceType, nil)
		return
	end

	local userId = player.UserId
	local queue = getOrCreateQueue(userId)
	prunePlayerQueue(queue)

	local now = os.clock()
	local lastPlace = playerCooldowns[userId]
	if lastPlace ~= nil and (now - lastPlace) < PLACE_COOLDOWN_SECONDS then
		sendPlacementFeedback(player, false, "Cooldown", pieceType, #queue)
		return
	end

	local spec = FORTIFICATION_CATALOG[pieceType]
	if spec == nil then
		sendPlacementFeedback(player, false, "InvalidPieceType", pieceType, #queue)
		return
	end

	local character = player.Character
	if character == nil then
		sendPlacementFeedback(player, false, "CharacterUnavailable", pieceType, #queue)
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.Health <= 0 or rootPart == nil or not rootPart:IsA("BasePart") then
		sendPlacementFeedback(player, false, "CharacterUnavailable", pieceType, #queue)
		return
	end

	if (rootPart.Position - cframe.Position).Magnitude > MAX_PLACE_DISTANCE_STUDS then
		sendPlacementFeedback(player, false, "OutOfRange", pieceType, #queue)
		return
	end

	if not hasSolidSupportBelow(cframe, spec.Size, character) then
		sendPlacementFeedback(player, false, "NoSolidSupport", pieceType, #queue)
		return
	end

	local overlapViolation = checkOverlapViolation(cframe, spec.Size)
	if overlapViolation ~= nil then
		sendPlacementFeedback(player, false, overlapViolation, pieceType, #queue)
		return
	end

	-- Fila FIFO por jogador (Constants.FORTIFICATION_FIFO_LIMIT)
	while #queue >= Constants.FORTIFICATION_FIFO_LIMIT do
		local oldest = table.remove(queue, 1)
		if oldest ~= nil and oldest.Parent ~= nil then
			oldest:Destroy()
		end
	end

	local folder = fortificationsFolder
	if folder == nil or folder.Parent == nil then
		folder = ensureFortificationsFolder()
		fortificationsFolder = folder
	end

	pieceCounter += 1
	local piece = Instance.new("Part")
	piece.Name = string.format("%s_%d_%d", pieceType, userId, pieceCounter)
	piece.Size = spec.Size
	piece.CFrame = cframe
	piece.Material = spec.Material
	piece.Color = spec.Color
	piece.Anchored = true
	piece.CanCollide = true
	piece.TopSurface = Enum.SurfaceType.Smooth
	piece.BottomSurface = Enum.SurfaceType.Smooth

	piece:SetAttribute("FortificationType", pieceType)
	piece:SetAttribute("OwnerUserId", userId)
	piece:SetAttribute("DestructibleChunk", true)
	piece:SetAttribute("StructureType", "Fortification")
	piece:SetAttribute("MaxHP", spec.MaxHP)
	piece:SetAttribute("HP", spec.MaxHP)
	piece:SetAttribute("SledgehammerHits", Constants.SLEDGEHAMMER_HITS_TO_BREACH)

	piece.Parent = folder
	table.insert(queue, piece)
	playerCooldowns[userId] = now

	sendPlacementFeedback(player, true, nil, pieceType, #queue)
end

function FortificationService.GetCatalog(): { [string]: FortificationSpec }
	return FORTIFICATION_CATALOG
end

function FortificationService.GetPlayerFortificationCount(player: Player): number
	local queue = playerQueues[player.UserId]
	if queue == nil then
		return 0
	end
	prunePlayerQueue(queue)
	return #queue
end

function FortificationService.Init()
	if isInitialized then
		return
	end

	isShuttingDown = false
	serviceTrove = newTrove()
	fortificationRemote = Remotes.GetRemoteEvent("Fortification_Place")
	fortificationsFolder = ensureFortificationsFolder()
	isInitialized = true
end

function FortificationService.Start()
	if isStarted then
		return
	end

	if not isInitialized then
		FortificationService.Init()
	end

	local trove = serviceTrove
	local remote = fortificationRemote
	if trove == nil or remote == nil then
		error("[FortificationService] Serviço não inicializado corretamente.")
	end

	isStarted = true

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		handlePlaceRequest(playerObj :: Player, rawPayload)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		cleanupPlayerFortifications(player.UserId)
	end)
end

function FortificationService.Shutdown()
	if isShuttingDown then
		return
	end
	isShuttingDown = true

	local userIds: { number } = {}
	for userId in pairs(playerQueues) do
		table.insert(userIds, userId)
	end
	for _, userId in ipairs(userIds) do
		cleanupPlayerFortifications(userId)
	end

	table.clear(playerCooldowns)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	fortificationRemote = nil
	fortificationsFolder = nil
	isStarted = false
	isInitialized = false
end

return table.freeze(FortificationService)
