--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type ReliableRemoteName =
	"Combat_Fire"
	| "Combat_HitClaim"
	| "Destruction_Damage"
	| "Terrain_DigRequest"
	| "Fortification_Place"
	| "Loadout_PlusSwap"
	| "EW_Action"
	| "Vehicle_Interact"
	| "Squad_SpotOrOrder"
	| "Scorestreak_Activate"
	| "Progression_Sync"

export type UnreliableRemoteName = "Combat_SuppressionPing" | "Movement_StateSync"

export type RemoteName = ReliableRemoteName | UnreliableRemoteName

export type CombatFirePayload = {
	weaponId: string,
	origin: Vector3,
	direction: Vector3,
	timestamp: number,
	shotId: string,
}

export type CombatHitClaimPayload = {
	shotId: string,
	hitPart: BasePart,
	hitPosition: Vector3,
	targetEntityId: string,
}

export type CombatSuppressionPingPayload = {
	intensity: number,
	sourcePos: Vector3,
}

export type MovementStateSyncPayload = {
	stateEnum: string,
	staminaRatio: number,
	lookPitch: number,
	posture: string?,
	position: Vector3?,
	userId: number?,
}

export type DestructionDamagePayload = {
	targetPartId: string,
	toolType: string,
	impactPos: Vector3,
	origin: Vector3?,
	direction: Vector3?,
	stableId: string?,
}

export type TerrainDigRequestPayload = {
	targetPos: Vector3,
}

export type FortificationPlacePayload = {
	pieceType: string,
	cframe: CFrame,
}

export type LoadoutPlusSwapPayload = {
	axis: string,
	attachmentId: string,
}

export type EWActionZipHookIntentPayload = {
	actionType: "ZipHookIntent",
	position: Vector3,
	targetId: string,
	actionSeq: number,
	spawnEpoch: number?,
	origin: Vector3?,
	direction: Vector3?,
}

export type EWActionZipHookReleasePayload = {
	actionType: "ZipHookRelease",
	position: Vector3,
	targetId: string,
	reason: string?,
}

export type EWActionTraverseZiplinePayload = {
	actionType: "TraverseZipline",
	position: Vector3,
	targetId: string,
	railId: string?,
}

export type EWActionGenericPayload = {
	actionType: string,
	targetId: string,
	position: Vector3,
	actionSeq: number?,
	spawnEpoch: number?,
	direction: Vector3?,
	railId: string?,
	pullId: string?,
}

export type EWActionPayload =
	EWActionZipHookIntentPayload
	| EWActionZipHookReleasePayload
	| EWActionTraverseZiplinePayload
	| EWActionGenericPayload

export type EWZipHookCommitEvent = {
	kind: "ZipHookCommit",
	mode: string,
	actionSeq: number,
	anchorPos: Vector3,
	anchorPart: BasePart?,
	anchorLocalPoint: Vector3?,
	targetUserId: number?,
	pullId: string?,
	railId: string?,
	startPos: Vector3?,
	endPos: Vector3?,
	duration: number?,
	closingSpeed: number?,
	targetShare: number?,
	casterShare: number?,
	stopDistance: number?,
}

export type EWZipHookRejectEvent = {
	kind: "ZipHookReject",
	actionSeq: number?,
	reason: string?,
	cooldownRemaining: number?,
}

export type EWZipHookReleaseEvent = {
	kind: "ZipHookRelease",
	actionSeq: number?,
	reason: string?,
	pullId: string?,
}

export type EWEnemyPullAppliedEvent = {
	kind: "EnemyPullApplied",
	pullId: string,
	casterUserId: number?,
	targetUserId: number?,
	anchorPos: Vector3?,
	closingSpeed: number?,
	targetShare: number?,
	stopDistance: number?,
	duration: number?,
}

export type EWZiplineCommitEvent = {
	kind: "ZiplineCommit",
	railId: string,
	startPos: Vector3,
	endPos: Vector3,
	duration: number?,
}

export type EWDroneViewEvent = {
	kind: "DroneView",
	dronePosition: Vector3?,
	duration: number?,
	targetId: string?,
}

export type EWDroneOffEvent = {
	kind: "DroneOff",
	reason: string?,
}

export type EWGadgetFeedbackEvent = {
	kind: "GadgetFeedback",
	actionType: string?,
	success: boolean?,
	message: string?,
	cooldownRemaining: number?,
}

export type EWActionClientEvent =
	EWZipHookCommitEvent
	| EWZipHookRejectEvent
	| EWZipHookReleaseEvent
	| EWEnemyPullAppliedEvent
	| EWZiplineCommitEvent
	| EWDroneViewEvent
	| EWDroneOffEvent
	| EWGadgetFeedbackEvent

export type VehicleFireWeaponPayload = {
	vehicleId: string,
	seatName: string,
	action: "FireWeapon",
	direction: Vector3?,
	targetPos: Vector3?,
	turretYaw: number?,
	barrelPitch: number?,
}

export type VehicleStandardActionPayload = {
	vehicleId: string,
	seatName: string,
	action: "Enter" | "Exit" | "SwitchSeat" | "DeployCountermeasure" | string,
	direction: Vector3?,
	targetPos: Vector3?,
	turretYaw: number?,
	barrelPitch: number?,
}

export type VehicleInteractPayload = VehicleFireWeaponPayload | VehicleStandardActionPayload

export type VehicleBoardTransitionPayload = {
	kind: "BoardTransition",
	token: number,
	state: "OnFoot" | "Boarding" | "Mounted" | "Exiting",
	vehicleId: string,
	seatName: string,
	duration: number,
}

export type SquadSpotOrOrderPayload = {
	type: string,
	targetPos: Vector3,
	targetId: string?,
}

export type ScorestreakActivatePayload = {
	slotIndex: number,
	targetPos: Vector3,
	targetDir: Vector3?,
}

export type ProgressionSyncPayload = {
	soldierXP: number,
	classXP: { [string]: number },
	unlockedItems: { [string]: boolean },
	camoDeltas: { [string]: { [string]: number } },
}

export type RemoteRegistry = {
	Combat_Fire: RemoteEvent,
	Combat_HitClaim: RemoteEvent,
	Combat_SuppressionPing: UnreliableRemoteEvent,
	Movement_StateSync: UnreliableRemoteEvent,
	Destruction_Damage: RemoteEvent,
	Terrain_DigRequest: RemoteEvent,
	Fortification_Place: RemoteEvent,
	Loadout_PlusSwap: RemoteEvent,
	EW_Action: RemoteEvent,
	Vehicle_Interact: RemoteEvent,
	Squad_SpotOrOrder: RemoteEvent,
	Scorestreak_Activate: RemoteEvent,
	Progression_Sync: RemoteEvent,
}

local REMOTES_FOLDER_NAME = "Remotes"

local RELIABLE_REMOTE_NAMES: { ReliableRemoteName } = {
	"Combat_Fire",
	"Combat_HitClaim",
	"Destruction_Damage",
	"Terrain_DigRequest",
	"Fortification_Place",
	"Loadout_PlusSwap",
	"EW_Action",
	"Vehicle_Interact",
	"Squad_SpotOrOrder",
	"Scorestreak_Activate",
	"Progression_Sync",
}

local UNRELIABLE_REMOTE_NAMES: { UnreliableRemoteName } = {
	"Combat_SuppressionPing",
	"Movement_StateSync",
}

local cachedFolder: Folder? = nil
local cachedRegistry: RemoteRegistry? = nil

local function ensureInstance(
	parent: Folder,
	name: string,
	className: "RemoteEvent" | "UnreliableRemoteEvent"
): Instance
	local existing = parent:FindFirstChild(name)
	if existing ~= nil then
		if existing.ClassName ~= className then
			error(
				string.format(
					"[Remotes] Conflito de classe para '%s': esperado %s, encontrado %s",
					name,
					className,
					existing.ClassName
				)
			)
		end
		return existing
	end

	local created = Instance.new(className)
	created.Name = name
	created.Parent = parent
	return created
end

local function waitForRemoteEvent(folder: Folder, name: ReliableRemoteName): RemoteEvent
	local instance = if RunService:IsServer() then folder:FindFirstChild(name) else folder:WaitForChild(name)
	if instance == nil or not instance:IsA("RemoteEvent") then
		error(string.format("[Remotes] RemoteEvent inválido ou ausente: '%s'", name))
	end
	return instance
end

local function waitForUnreliableRemoteEvent(folder: Folder, name: UnreliableRemoteName): UnreliableRemoteEvent
	local instance = if RunService:IsServer() then folder:FindFirstChild(name) else folder:WaitForChild(name)
	if instance == nil or not instance:IsA("UnreliableRemoteEvent") then
		error(string.format("[Remotes] UnreliableRemoteEvent inválido ou ausente: '%s'", name))
	end
	return instance
end

local Remotes = {}

function Remotes.InitServer(): Folder
	assert(RunService:IsServer(), "[Remotes] InitServer() só pode ser executado no servidor.")

	local existing = ReplicatedStorage:FindFirstChild(REMOTES_FOLDER_NAME)
	local folder: Folder
	if existing ~= nil then
		if not existing:IsA("Folder") then
			error(
				string.format("[Remotes] '%s' já existe em ReplicatedStorage mas não é Folder.", REMOTES_FOLDER_NAME)
			)
		end
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = REMOTES_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end

	for _, name in ipairs(RELIABLE_REMOTE_NAMES) do
		ensureInstance(folder, name, "RemoteEvent")
	end

	for _, name in ipairs(UNRELIABLE_REMOTE_NAMES) do
		ensureInstance(folder, name, "UnreliableRemoteEvent")
	end

	cachedFolder = folder
	return folder
end

function Remotes.GetFolder(): Folder
	if cachedFolder ~= nil and cachedFolder.Parent == ReplicatedStorage then
		return cachedFolder
	end

	if RunService:IsServer() then
		return Remotes.InitServer()
	end

	local folder = ReplicatedStorage:WaitForChild(REMOTES_FOLDER_NAME)
	if not folder:IsA("Folder") then
		error(string.format("[Remotes] '%s' em ReplicatedStorage não é Folder.", REMOTES_FOLDER_NAME))
	end

	cachedFolder = folder
	return folder
end

function Remotes.GetRemoteEvent(name: ReliableRemoteName): RemoteEvent
	local folder = Remotes.GetFolder()
	return waitForRemoteEvent(folder, name)
end

function Remotes.GetUnreliableRemoteEvent(name: UnreliableRemoteName): UnreliableRemoteEvent
	local folder = Remotes.GetFolder()
	return waitForUnreliableRemoteEvent(folder, name)
end

function Remotes.GetAll(): RemoteRegistry
	if cachedRegistry ~= nil then
		return cachedRegistry
	end

	local folder = Remotes.GetFolder()
	local registry: RemoteRegistry = {
		Combat_Fire = waitForRemoteEvent(folder, "Combat_Fire"),
		Combat_HitClaim = waitForRemoteEvent(folder, "Combat_HitClaim"),
		Combat_SuppressionPing = waitForUnreliableRemoteEvent(folder, "Combat_SuppressionPing"),
		Movement_StateSync = waitForUnreliableRemoteEvent(folder, "Movement_StateSync"),
		Destruction_Damage = waitForRemoteEvent(folder, "Destruction_Damage"),
		Terrain_DigRequest = waitForRemoteEvent(folder, "Terrain_DigRequest"),
		Fortification_Place = waitForRemoteEvent(folder, "Fortification_Place"),
		Loadout_PlusSwap = waitForRemoteEvent(folder, "Loadout_PlusSwap"),
		EW_Action = waitForRemoteEvent(folder, "EW_Action"),
		Vehicle_Interact = waitForRemoteEvent(folder, "Vehicle_Interact"),
		Squad_SpotOrOrder = waitForRemoteEvent(folder, "Squad_SpotOrOrder"),
		Scorestreak_Activate = waitForRemoteEvent(folder, "Scorestreak_Activate"),
		Progression_Sync = waitForRemoteEvent(folder, "Progression_Sync"),
	}

	table.freeze(registry)
	cachedRegistry = registry
	return registry
end

return table.freeze(Remotes)
