--!strict

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local Constants = require(Config:WaitForChild("Constants"))
local VehiclesConfig = require(Config:WaitForChild("VehiclesConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local DirectionalDamage = require(Util:WaitForChild("DirectionalDamage"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))
local VehicleModelsBuilder = require(script.Parent.Parent:WaitForChild("Dev"):WaitForChild("VehicleModelsBuilder"))

type VehicleConfig = VehiclesConfig.VehicleConfig
type CountermeasureType = VehiclesConfig.CountermeasureType
type SpawnPointSpec = VehicleModelsBuilder.SpawnPointSpec

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type DestructionServiceLike = {
	ApplyAuthoritativeDamage: ((
		targetPart: BasePart,
		damage: number,
		toolType: string,
		attacker: Player?,
		impactPos: Vector3,
		impactNormal: Vector3?
	) -> boolean)?,
	ApplyExplosion: ((
		center: Vector3,
		radius: number,
		damage: number,
		attacker: Player?,
		toolType: string
	) -> ())?,
}

type ScorestreakServiceLike = {
	AddTeamScore: (player: Player, amount: number, reason: string?) -> (),
}

type VehicleWeaponSpec = {
	Damage: number,
	CooldownSeconds: number,
	Range: number,
	ExplosionRadius: number,
	CanDamageColumns: boolean,
	IsExplosive: boolean,
}

type CountermeasureRuntime = {
	ActiveUntil: number,
	CooldownUntil: number,
}

type VehicleRecord = {
	VehicleId: string,
	Config: VehicleConfig,
	Model: Model,
	Chassis: BasePart,
	SpawnSpec: SpawnPointSpec,
	Health: number,
	LastDamageTime: number,
	MobilityHitUntil: number,
	Countermeasures: { [CountermeasureType]: CountermeasureRuntime },
	WeaponCooldownBySeat: { [string]: number },
	RamCooldownUntil: number,
	RamVelocity: Vector3,
	RamMotionAt: number,
	RamContactUntil: number,
	RamContactActive: boolean,
	RamSamplePosition: Vector3,
	RamSampleAt: number,
	RamDiagnosticAt: number,
	IsDestroyed: boolean,
}

local VEHICLE_WEAPONS: { [string]: VehicleWeaponSpec } = {
	MountedLMG = {
		Damage = 24,
		CooldownSeconds = 0.14,
		Range = 320,
		ExplosionRadius = 0,

		IsExplosive = false,
	},
	MBTCannon = {
		Damage = 250,
		CooldownSeconds = 2.0,
		Range = 550,
		ExplosionRadius = 12,

		IsExplosive = true,
	},
	CoaxialHMG = {
		Damage = 32,
		CooldownSeconds = 0.15,
		Range = 360,
		ExplosionRadius = 0,

		IsExplosive = false,
	},
	AACannon = {
		Damage = 48,
		CooldownSeconds = 0.2,
		Range = 620,
		ExplosionRadius = 6,

		IsExplosive = true,
	},
	DoorMinigun = {
		Damage = 20,
		CooldownSeconds = 0.09,
		Range = 340,
		ExplosionRadius = 0,

		IsExplosive = false,
	},
	JetAutocannon = {
		Damage = 40,
		CooldownSeconds = 0.11,
		Range = 680,
		ExplosionRadius = 4,

		IsExplosive = true,
	},
	BowGun = {
		Damage = 34,
		CooldownSeconds = 0.18,
		Range = 360,
		ExplosionRadius = 0,

		IsExplosive = false,
	},
}

local COUNTERMEASURE_SPECS: { [CountermeasureType]: { Duration: number, Cooldown: number } } = {
	APS = { Duration = 2.5, Cooldown = 20.0 },
	Flares = { Duration = 2.0, Cooldown = 15.0 },
	ECMJammer = { Duration = 4.0, Cooldown = 18.0 },
}

local ENTER_MAX_DISTANCE_STUDS = 12
local EXIT_TRANSITION_SECONDS = 0.6
local MOBILITY_HIT_DURATION_SECONDS = 4.0
local RAM_MIN_SPEED_STUDS = 8
local ACTIVE_VEHICLES_FOLDER_NAME = "ActiveVehicles"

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

local function resolveDestructionService(): DestructionServiceLike?
	local mod = script.Parent:FindFirstChild("DestructionService")
	if mod ~= nil and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then
			return result :: DestructionServiceLike
		end
	end
	return nil
end

local function resolveScorestreakService(): ScorestreakServiceLike?
	local mod = script.Parent:FindFirstChild("ScorestreakService")
	if mod ~= nil and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then
			local fn = (result :: { [string]: unknown }).AddTeamScore
			if type(fn) == "function" then
				return result :: ScorestreakServiceLike
			end
		end
	end
	return nil
end

local VehicleService = {}

local serviceTrove: TroveLike? = nil
local interactRemote: RemoteEvent? = nil
local vehiclesFolder: Folder? = nil
local vehiclesById: { [string]: VehicleRecord } = {}
local vehiclesByModel: { [Model]: VehicleRecord } = {}
local playerTransitionUntil: { [number]: number } = {}
local isInitialized = false
local isStarted = false

type VehicleControl = {
	Record: VehicleRecord,
	Seat: Seat,
	Humanoid: Humanoid,
	PreviousStateMachine: boolean,
	Mounted: boolean,
	Token: number,
	State: VehiclePlayerState,
}
local vehicleControls: { [Player]: VehicleControl } = {}

type VehiclePlayerState = "OnFoot" | "Boarding" | "Mounted" | "Exiting"

type SeatReservation = {
	player: Player,
	token: number,
	expiresAt: number,
}

local seatReservations: { [string]: SeatReservation } = {}
local nextBoardToken = 0

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function getSeatReservationKey(vehicleId: string, seatName: string): string
	return vehicleId .. ":" .. seatName
end

local function getActiveSeatReservation(vehicleId: string, seatName: string, nowLocal: number): SeatReservation?
	local key = getSeatReservationKey(vehicleId, seatName)
	local reservation = seatReservations[key]
	if reservation == nil then
		return nil
	end
	if reservation.expiresAt <= nowLocal or reservation.player.Parent ~= Players then
		seatReservations[key] = nil
		return nil
	end
	return reservation
end

local function clearSeatReservation(vehicleId: string, seatName: string, expectedToken: number?)
	local key = getSeatReservationKey(vehicleId, seatName)
	local reservation = seatReservations[key]
	if reservation ~= nil and (expectedToken == nil or reservation.token == expectedToken) then
		seatReservations[key] = nil
	end
end

local function clearReservationsForVehicle(vehicleId: string)
	local prefix = vehicleId .. ":"
	for key in pairs(seatReservations) do
		if string.sub(key, 1, #prefix) == prefix then
			seatReservations[key] = nil
		end
	end
end

local function clearReservationsForPlayer(player: Player)
	for key, reservation in pairs(seatReservations) do
		if reservation.player == player then
			seatReservations[key] = nil
		end
	end
end

local function setPlayerVehicleState(player: Player, state: VehiclePlayerState, allowsPrimary: boolean?)
	local canUsePrimary = if allowsPrimary == nil then false else allowsPrimary
	player:SetAttribute("VehicleState", state)
	player:SetAttribute("InVehicleControl", state ~= "OnFoot")
	player:SetAttribute("VehicleAllowsPrimaryWeapon", canUsePrimary)
	player:SetAttribute("ActiveToolSlot", if state == "OnFoot" or canUsePrimary then "Primary" else "Vehicle")
end

local function fireBoardTransition(
	player: Player,
	action: string,
	state: VehiclePlayerState,
	token: number,
	vehicleId: string,
	seatName: string,
	duration: number
)
	local remote = interactRemote
	if remote ~= nil and player.Parent == Players then
		remote:FireClient(player, {
			kind = "BoardTransition",
			action = action,
			state = state,
			token = token,
			vehicleId = vehicleId,
			seatName = seatName,
			duration = duration,
		})
	end
end

local function isSeatAvailable(record: VehicleRecord, seat: Seat, nowLocal: number, requester: Player?): boolean
	if seat.Occupant ~= nil then
		return false
	end
	local reservation = getActiveSeatReservation(record.VehicleId, seat.Name, nowLocal)
	if reservation ~= nil and reservation.player ~= requester then
		return false
	end
	return true
end

local function getSeatByRole(record: VehicleRecord, role: string?, nowLocal: number, requester: Player?): Seat?
	local model = record.Model
	if role ~= nil then
		local candidate = model:FindFirstChild(role)
		if candidate ~= nil and candidate:IsA("Seat") then
			if isSeatAvailable(record, candidate, nowLocal, requester) then
				return candidate
			end
			return nil
		end
	end
	for _, name in ipairs({ "Driver", "PilotSeat" }) do
		local seat = model:FindFirstChild(name)
		if seat and seat:IsA("Seat") and isSeatAvailable(record, seat, nowLocal, requester) then
			return seat
		end
	end
	for _, child in ipairs(model:GetChildren()) do
		if child:IsA("Seat") and isSeatAvailable(record, child, nowLocal, requester) then
			return child
		end
	end
	return nil
end

local function findPlayerSeat(player: Player): (VehicleRecord?, Seat?)
	local character = player.Character
	if character == nil then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.SeatPart == nil or not humanoid.SeatPart:IsA("Seat") then
		return nil, nil
	end
	local seat = humanoid.SeatPart :: Seat
	local model = seat:FindFirstAncestorOfClass("Model")
	if model == nil then
		return nil, nil
	end
	return vehiclesByModel[model], seat
end

local function isUnderEMP(record: VehicleRecord, nowServer: number): boolean
	local empUntil = record.Model:GetAttribute("EMPDisabledUntil")
	return type(empUntil) == "number" and nowServer < empUntil
end

local function cancelCountermeasuresOnEMP(record: VehicleRecord, nowLocal: number, nowServer: number)
	if not isUnderEMP(record, nowServer) then
		return
	end
	for cmType, cmState in pairs(record.Countermeasures) do
		if cmState.ActiveUntil > nowLocal then
			cmState.ActiveUntil = 0
			record.Model:SetAttribute("CM_" .. cmType .. "_Active", false)
		end
	end
end

local function isAPSActive(record: VehicleRecord, nowLocal: number, nowServer: number): boolean
	if isUnderEMP(record, nowServer) then
		return false
	end
	local aps = record.Countermeasures["APS"]
	return aps ~= nil and nowLocal < aps.ActiveUntil
end

local function setNetworkOwnerSafe(chassis: BasePart, player: Player?): boolean
	local ownerName = if player ~= nil then player.Name else "Server"
	local canSet, reason = chassis:CanSetNetworkOwnership()
	if not canSet then
		warn(
			string.format(
				"[VehicleService] CanSetNetworkOwnership retornou false para %s (%s): %s",
				chassis:GetFullName(),
				ownerName,
				tostring(reason)
			)
		)
		return false
	end

	local ok, err = pcall(function()
		chassis:SetNetworkOwner(player)
	end)
	if not ok then
		warn(string.format("[VehicleService] Falha SetNetworkOwner (%s): %s", ownerName, tostring(err)))
		if player ~= nil then
			local fallbackOk, fallbackErr = pcall(function()
				chassis:SetNetworkOwner(nil)
			end)
			if not fallbackOk then
				warn(
					string.format("[VehicleService] Falha fallback SetNetworkOwner (Server): %s", tostring(fallbackErr))
				)
			end
		end
		return false
	end

	return true
end

local function isDriver(seat: Seat): boolean
	local role = seat:GetAttribute("SeatRole") or seat.Name
	return role == "Driver" or role == "PilotSeat"
end

local function releaseControl(player: Player, control: VehicleControl)
	if vehicleControls[player] ~= control then
		return
	end
	vehicleControls[player] = nil
	playerTransitionUntil[player.UserId] = nil
	clearSeatReservation(control.Record.VehicleId, control.Seat.Name, control.Token)
	if control.Seat.Parent ~= nil and (control.Seat.Occupant == nil or control.Seat.Occupant == control.Humanoid) then
		control.Seat.Disabled = true
	end
	if control.Humanoid.Parent ~= nil then
		control.Humanoid.EvaluateStateMachine = control.PreviousStateMachine
	end
	if
		control.Mounted
		and isDriver(control.Seat)
		and control.Record.Chassis.Parent ~= nil
		and (control.Seat.Occupant == nil or control.Seat.Occupant == control.Humanoid)
	then
		setNetworkOwnerSafe(control.Record.Chassis, nil)
	end
	setPlayerVehicleState(player, "OnFoot", false)
end

local function getMuzzleWorldPosition(model: Model, fallbackSeat: Seat): Vector3
	local muzzleInst = model:FindFirstChild("MuzzleTip", true)
	if muzzleInst ~= nil and muzzleInst:IsA("Attachment") then
		return muzzleInst.WorldPosition
	end
	if muzzleInst ~= nil and muzzleInst:IsA("BasePart") then
		return muzzleInst.Position
	end
	return fallbackSeat.Position + fallbackSeat.CFrame.LookVector * 4 + Vector3.new(0, 1.5, 0)
end

local function applyTurretAngles(model: Model, turretYaw: number?, barrelPitch: number?)
	if turretYaw ~= nil then
		local yawMotor = model:FindFirstChild("TurretYawMotor", true)
		if yawMotor ~= nil and yawMotor:IsA("Motor6D") then
			local baseC0 = yawMotor:GetAttribute("BaseC0")
			if typeof(baseC0) == "CFrame" then
				yawMotor.C0 = baseC0 * CFrame.Angles(0, turretYaw, 0)
			end
		end
	end
	if barrelPitch ~= nil then
		local pitchMotor = model:FindFirstChild("BarrelPitchMotor", true)
		if pitchMotor ~= nil and pitchMotor:IsA("Motor6D") then
			local baseC0 = pitchMotor:GetAttribute("BaseC0")
			if typeof(baseC0) == "CFrame" then
				local clampedPitch = math.clamp(barrelPitch, math.rad(-12), math.rad(32))
				pitchMotor.C0 = baseC0 * CFrame.Angles(clampedPitch, 0, 0)
			end
		end
	end
end

local function spawnVehicle(spawnSpec: SpawnPointSpec)
	if Workspace:GetAttribute("VehiclesEnabled") == false then
		return
	end
	local folder = vehiclesFolder
	local config = VehiclesConfig.Get(spawnSpec.ConfigId)
	if folder == nil or config == nil then
		return
	end

	local vehicleId = string.sub(HttpService:GenerateGUID(false), 1, 8)
	local model = VehicleModelsBuilder.BuildVehicle(spawnSpec.ConfigId, spawnSpec.CFrame, vehicleId)
	local chassis = model.PrimaryPart
	if chassis == nil then
		model:Destroy()
		return
	end

	if spawnSpec.TeamName ~= nil then
		model:SetAttribute("Team", spawnSpec.TeamName)
	end
	model.Parent = folder
	chassis.Anchored = false

	local countermeasures: { [CountermeasureType]: CountermeasureRuntime } = {}
	for _, cmType in ipairs(config.Countermeasures) do
		countermeasures[cmType] = { ActiveUntil = 0, CooldownUntil = 0 }
		model:SetAttribute("CM_" .. cmType .. "_Active", false)
		model:SetAttribute("CM_" .. cmType .. "_CooldownUntil", 0)
	end

	if #config.Countermeasures > 0 then
		CollectionService:AddTag(model, Constants.TAGS.ElectronicEntity)
	end

	local record: VehicleRecord = {
		VehicleId = vehicleId,
		Config = config,
		Model = model,
		Chassis = chassis,
		SpawnSpec = spawnSpec,
		Health = config.MaxHealth,
		LastDamageTime = 0,
		MobilityHitUntil = 0,
		Countermeasures = countermeasures,
		WeaponCooldownBySeat = {},
		RamCooldownUntil = 0,
		RamVelocity = Vector3.zero,
		RamMotionAt = -math.huge,
		RamContactUntil = 0,
		RamContactActive = false,
		RamSamplePosition = chassis.Position,
		RamSampleAt = os.clock(),
		RamDiagnosticAt = -math.huge,
		IsDestroyed = false,
	}

	vehiclesById[vehicleId] = record
	vehiclesByModel[model] = record

	local prompt = chassis:FindFirstChild("VehicleEnterPrompt")
	if prompt ~= nil and prompt:IsA("ProximityPrompt") and serviceTrove ~= nil then
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.RequiresLineOfSight = false
		prompt.MaxActivationDistance = ENTER_MAX_DISTANCE_STUDS
		prompt.ActionText = "Entrar"
		prompt.ObjectText = config.DisplayName
		prompt.Enabled = true
		serviceTrove:Connect(prompt.Triggered, function(playerObj: unknown)
			if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
				VehicleService.TryEnterVehicle(playerObj :: Player, vehicleId, nil)
			end
		end)
	end
end

local function destroyVehicle(record: VehicleRecord, attacker: Player?)
	if record.IsDestroyed then
		return
	end
	record.IsDestroyed = true
	vehiclesById[record.VehicleId] = nil
	vehiclesByModel[record.Model] = nil
	clearReservationsForVehicle(record.VehicleId)

	for _, child in ipairs(record.Model:GetChildren()) do
		if child:IsA("Seat") and child.Occupant ~= nil then
			local hum = child.Occupant
			local occupantPlayer = Players:GetPlayerFromCharacter(hum.Parent)
			hum.Sit = false
			if occupantPlayer ~= nil then
				local control = vehicleControls[occupantPlayer]
				if control then
					releaseControl(occupantPlayer, control)
				else
					child.Disabled = true
					setPlayerVehicleState(occupantPlayer, "OnFoot", false)
				end
			end
		end
	end

	local boom = Instance.new("Part")
	boom.Name = "VehicleExplosionFX"
	boom.Anchored = true
	boom.CanCollide = false
	boom.Material = Enum.Material.Neon
	boom.Color = Color3.fromRGB(255, 130, 45)
	boom.Shape = Enum.PartType.Ball
	boom.Size = Vector3.new(18, 18, 18)
	boom.Position = record.Chassis.Position
	boom.Parent = Workspace
	Debris:AddItem(boom, 0.35)

	if attacker ~= nil then
		local streak = resolveScorestreakService()
		if streak ~= nil then
			streak.AddTeamScore(attacker, 200, "VehicleDestroyed")
		end
	end

	for player, control in pairs(vehicleControls) do
		if control.Record == record then
			releaseControl(player, control)
		end
	end
	local spawnSpec = record.SpawnSpec
	local respawnDelay = record.Config.RespawnCooldownSeconds
	record.Model:Destroy()

	task.delay(respawnDelay, function()
		if isStarted then
			spawnVehicle(spawnSpec)
		end
	end)
end

function VehicleService.ApplyDamage(
	vehicleId: string,
	baseDamage: number,
	incomingDirection: Vector3,
	attacker: Player?,
	isExplosive: boolean?
): number
	local record = vehiclesById[vehicleId]
	if record == nil or record.IsDestroyed then
		return 0
	end

	local nowLocal = os.clock()
	local nowServer = serverNow()
	cancelCountermeasuresOnEMP(record, nowLocal, nowServer)

	if isExplosive == true and isAPSActive(record, nowLocal, nowServer) then
		return 0
	end

	local finalDamage, hitResult = DirectionalDamage.ComputeFinalDamage(
		baseDamage,
		incomingDirection,
		record.Chassis.CFrame.LookVector,
		record.Chassis.CFrame.UpVector,
		record.Config.ArmorMultipliers
	)

	record.Health = math.max(0, record.Health - finalDamage)
	record.LastDamageTime = nowLocal
	record.Model:SetAttribute("Health", math.round(record.Health))

	if hitResult.TriggersMobilityHit then
		record.MobilityHitUntil = nowServer + MOBILITY_HIT_DURATION_SECONDS
		record.Model:SetAttribute("MobilityHitUntil", record.MobilityHitUntil)
	end

	if record.Health <= 0 then
		destroyVehicle(record, attacker)
	end

	return finalDamage
end

function VehicleService.RepairVehicle(vehicleId: string, amount: number)
	local record = vehiclesById[vehicleId]
	if record == nil or record.IsDestroyed or amount <= 0 then
		return
	end
	record.Health = math.min(record.Config.MaxHealth, record.Health + amount)
	record.Model:SetAttribute("Health", math.round(record.Health))
end

function VehicleService.TryEnterVehicle(player: Player, vehicleId: string, requestedSeat: string?)
	local record = vehiclesById[vehicleId]
	if record == nil or record.IsDestroyed or vehicleControls[player] ~= nil then
		return
	end

	local nowLocal = os.clock()
	if (playerTransitionUntil[player.UserId] or 0) > nowLocal then
		return
	end
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not humanoid or humanoid.Health <= 0 or humanoid.SeatPart ~= nil or not root or not root:IsA("BasePart") then
		return
	end
	local function inRange(): boolean
		return (root.Position - record.Chassis.Position).Magnitude <= ENTER_MAX_DISTANCE_STUDS + 2
	end
	if not inRange() then
		return
	end

	local seat = getSeatByRole(record, requestedSeat, nowLocal, player)
	if seat == nil then
		return
	end
	local existingReservation = getActiveSeatReservation(vehicleId, seat.Name, nowLocal)
	if existingReservation ~= nil and existingReservation.player ~= player then
		return
	end

	local boardDuration = math.clamp(record.Config.BoardDurationSeconds, 0.6, 1.0)
	nextBoardToken += 1
	local token = nextBoardToken
	local seatKey = getSeatReservationKey(vehicleId, seat.Name)
	seatReservations[seatKey] = {
		player = player,
		token = token,
		expiresAt = nowLocal + boardDuration + 1.0,
	}

	local allowsPrimary = seat:GetAttribute("AllowsPrimaryWeapon") == true
	playerTransitionUntil[player.UserId] = nowLocal + boardDuration + 0.3
	local control: VehicleControl = {
		Record = record,
		Seat = seat,
		Humanoid = humanoid,
		PreviousStateMachine = humanoid.EvaluateStateMachine,
		Mounted = false,
		Token = token,
		State = "Boarding",
	}
	vehicleControls[player] = control
	setPlayerVehicleState(player, "Boarding", allowsPrimary)
	humanoid.EvaluateStateMachine = true
	seat.Disabled = false

	fireBoardTransition(player, "Enter", "Boarding", token, vehicleId, seat.Name, boardDuration)

	task.delay(boardDuration, function()
		RunService.Heartbeat:Wait()
		if vehicleControls[player] ~= control then
			return
		end
		if
			record.IsDestroyed
			or player.Parent ~= Players
			or player.Character ~= character
			or humanoid.Health <= 0
			or seat.Parent ~= record.Model
			or not inRange()
			or (seat.Occupant ~= nil and seat.Occupant ~= humanoid)
			or (humanoid.SeatPart ~= nil and humanoid.SeatPart ~= seat)
		then
			releaseControl(player, control)
			fireBoardTransition(player, "Enter", "OnFoot", token, vehicleId, seat.Name, 0)
			return
		end
		record.Chassis.Anchored = false
		if seat.Occupant ~= humanoid then
			seat:Sit(humanoid)
			RunService.Heartbeat:Wait()
		end

		if vehicleControls[player] ~= control then
			return
		end
		if seat.Occupant ~= humanoid or humanoid.Health <= 0 or player.Character ~= character then
			releaseControl(player, control)
			fireBoardTransition(player, "Enter", "OnFoot", token, vehicleId, seat.Name, 0)
			return
		end
		clearSeatReservation(vehicleId, seat.Name, token)
		control.Mounted = true
		control.State = "Mounted"
		setPlayerVehicleState(player, "Mounted", allowsPrimary)
		if isDriver(seat) then
			setNetworkOwnerSafe(record.Chassis, player)
		end
		playerTransitionUntil[player.UserId] = nil
		fireBoardTransition(player, "Enter", "Mounted", token, vehicleId, seat.Name, 0)
	end)
end

local function findExitPosition(record: VehicleRecord, character: Model, humanoid: Humanoid, root: BasePart): Vector3?
	local cf, size = record.Model:GetBoundingBox()
	local chassis = record.Chassis
	local look = chassis.CFrame.LookVector
	local yaw = Vector3.new(look.X, 0, look.Z)
	local forward = if yaw.Magnitude > 0.01 then yaw.Unit else -Vector3.zAxis
	local right = forward:Cross(Vector3.yAxis)
	local filters: { Instance } = { record.Model, character }
	local rayParams = RaycastUtil.CreateParams(filters)
	rayParams.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = filters
	overlap.RespectCanCollide = true
	local height = humanoid.HipHeight + root.Size.Y * 0.5
	for _, offset in ipairs({
		right * (size.X * 0.5 + 3),
		-right * (size.X * 0.5 + 3),
		-forward * (size.Z * 0.5 + 3),
	}) do
		local candidate = cf.Position + offset
		local ground = Workspace:Raycast(candidate + Vector3.yAxis * 3, -Vector3.yAxis * 14, rayParams)
		local position = if ground
			then ground.Position + Vector3.yAxis * (height + 0.25)
			else candidate + Vector3.yAxis * 2
		if #Workspace:GetPartBoundsInBox(CFrame.new(position), Vector3.new(3, 4.5, 3), overlap) == 0 then
			return position
		end
	end
	return nil
end

function VehicleService.TryExitVehicle(player: Player)
	local record, seat = findPlayerSeat(player)
	if not record or not seat then
		return
	end
	local nowLocal = os.clock()
	if (playerTransitionUntil[player.UserId] or 0) > nowLocal then
		return
	end
	local character = player.Character
	local humanoid = seat.Occupant
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not character or not humanoid or not root or not root:IsA("BasePart") then
		return
	end

	nextBoardToken += 1
	local exitToken = nextBoardToken
	local allowsPrimary = seat:GetAttribute("AllowsPrimaryWeapon") == true
	local existingControl = vehicleControls[player]
	if existingControl ~= nil then
		existingControl.Token = exitToken
		existingControl.State = "Exiting"
	end
	setPlayerVehicleState(player, "Exiting", allowsPrimary)
	playerTransitionUntil[player.UserId] = nowLocal + EXIT_TRANSITION_SECONDS + 0.15
	fireBoardTransition(player, "Exit", "Exiting", exitToken, record.VehicleId, seat.Name, EXIT_TRANSITION_SECONDS)

	task.delay(EXIT_TRANSITION_SECONDS, function()
		if record.IsDestroyed or seat.Occupant ~= humanoid or player.Character ~= character then
			return
		end
		local exitPos = findExitPosition(record, character, humanoid, root)
		if not exitPos then
			local currentControl = vehicleControls[player]
			if currentControl ~= nil and currentControl.Token == exitToken then
				currentControl.State = "Mounted"
			end
			playerTransitionUntil[player.UserId] = nil
			setPlayerVehicleState(player, "Mounted", allowsPrimary)
			fireBoardTransition(player, "Exit", "Mounted", exitToken, record.VehicleId, seat.Name, 0)
			return
		end
		humanoid.Sit = false
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
		root.CFrame = CFrame.new(exitPos) * root.CFrame.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
		local control = vehicleControls[player]
		if control then
			releaseControl(player, control)
		else
			seat.Disabled = true
			if isDriver(seat) then
				setNetworkOwnerSafe(record.Chassis, nil)
			end
			setPlayerVehicleState(player, "OnFoot", false)
		end
		fireBoardTransition(player, "Exit", "OnFoot", exitToken, record.VehicleId, seat.Name, 0)
	end)
end

local function handleCountermeasure(player: Player)
	local record, seat = findPlayerSeat(player)
	if record == nil or seat == nil then
		return
	end

	local role = seat:GetAttribute("SeatRole")
	if role ~= "Driver" and role ~= "PilotSeat" then
		return
	end

	local nowLocal = os.clock()
	local nowServer = serverNow()
	cancelCountermeasuresOnEMP(record, nowLocal, nowServer)
	if isUnderEMP(record, nowServer) then
		return
	end

	for _, cmType in ipairs(record.Config.Countermeasures) do
		local cmState = record.Countermeasures[cmType]
		local spec = COUNTERMEASURE_SPECS[cmType]
		if cmState ~= nil and spec ~= nil and nowLocal >= cmState.CooldownUntil then
			cmState.ActiveUntil = nowLocal + spec.Duration
			cmState.CooldownUntil = nowLocal + spec.Cooldown
			record.Model:SetAttribute("CM_" .. cmType .. "_Active", true)
			record.Model:SetAttribute("CM_" .. cmType .. "_CooldownUntil", cmState.CooldownUntil)
			task.delay(spec.Duration, function()
				if not record.IsDestroyed and os.clock() >= cmState.ActiveUntil then
					record.Model:SetAttribute("CM_" .. cmType .. "_Active", false)
				end
			end)
			break
		end
	end
end

local function broadcastSourceAudio(position: Vector3, source: string)
	for _, recipient in ipairs(Players:GetPlayers()) do
		local root = if recipient.Character then recipient.Character:FindFirstChild("HumanoidRootPart") else nil
		if root and root:IsA("BasePart") and (root.Position - position).Magnitude < 120 then
			Remotes.GetRemoteEvent("Destruction_Damage"):FireClient(recipient, {
				Action = "SourceAudio",
				SourceType = source,
				Position = position,
			})
		end
	end
end

local function applyExplosiveDamageAt(
	attacker: Player,
	shooterRecord: VehicleRecord,
	weaponId: string,
	weaponSpec: VehicleWeaponSpec,
	hitPos: Vector3,
	unitDir: Vector3
)
	local radius = weaponSpec.ExplosionRadius
	broadcastSourceAudio(hitPos, "Explosive")
	-- Protege o atirador e todos os ocupantes atualmente sentados no mesmo veículo contra auto-dano AOE
	local protectedPlayers: { [Player]: boolean } = { [attacker] = true }
	for _, desc in ipairs(shooterRecord.Model:GetDescendants()) do
		if (desc:IsA("Seat") or desc:IsA("VehicleSeat")) and desc.Occupant ~= nil then
			local occupantPlayer = Players:GetPlayerFromCharacter(desc.Occupant.Parent)
			if occupantPlayer ~= nil then
				protectedPlayers[occupantPlayer] = true
			end
		end
	end

	for _, target in ipairs(Players:GetPlayers()) do
		if protectedPlayers[target] then
			continue
		end
		local char = target.Character
		if char == nil then
			continue
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		local root = char:FindFirstChild("HumanoidRootPart")
		if hum == nil or hum.Health <= 0 or root == nil or not root:IsA("BasePart") then
			continue
		end
		local dist = (root.Position - hitPos).Magnitude
		if dist <= radius then
			local falloff = 1 - (dist / radius) * 0.6
			hum:TakeDamage(weaponSpec.Damage * falloff)
		end
	end

	for _, otherRecord in pairs(vehiclesById) do
		if otherRecord == shooterRecord or otherRecord.IsDestroyed then
			continue
		end
		local dist = (otherRecord.Chassis.Position - hitPos).Magnitude
		if dist <= radius + otherRecord.Chassis.Size.Magnitude * 0.5 then
			local dir = if dist > 0.1 then (otherRecord.Chassis.Position - hitPos).Unit else unitDir
			VehicleService.ApplyDamage(otherRecord.VehicleId, weaponSpec.Damage * 0.85, dir, attacker, true)
		end
	end

	local destruction = resolveDestructionService()
	if destruction ~= nil then
		local toolType = if weaponId == "MBTCannon" then "TankCannon" else "Explosive"
		if destruction.ApplyExplosion ~= nil then
			destruction.ApplyExplosion(hitPos, radius, weaponSpec.Damage, attacker, toolType)
		elseif destruction.ApplyAuthoritativeDamage ~= nil then
			local includeList: { Instance } = {}
			local houses = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleHouses)
			local buildings = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleBuildings)
			local fortifications = Workspace:FindFirstChild("Fortifications")
			if houses ~= nil then
				table.insert(includeList, houses)
			end
			if buildings ~= nil then
				table.insert(includeList, buildings)
			end
			if fortifications ~= nil then
				table.insert(includeList, fortifications)
			end
			if #includeList > 0 then
				local overlap = OverlapParams.new()
				overlap.FilterType = Enum.RaycastFilterType.Include
				overlap.FilterDescendantsInstances = includeList
				local parts = Workspace:GetPartBoundsInRadius(hitPos, radius, overlap)
				for _, part in ipairs(parts) do
					destruction.ApplyAuthoritativeDamage(part, weaponSpec.Damage * 1.4, toolType, attacker, hitPos)
				end
			end
		end
	end
end

local function handleFireVehicleWeapon(
	player: Player,
	direction: Vector3,
	targetPos: Vector3?,
	turretYaw: number?,
	barrelPitch: number?
)
	local record, seat = findPlayerSeat(player)
	if record == nil or seat == nil then
		return
	end

	local weaponIdAttr = seat:GetAttribute("MountedWeaponId")
	if type(weaponIdAttr) ~= "string" then
		return
	end
	local weaponSpec = VEHICLE_WEAPONS[weaponIdAttr]
	if weaponSpec == nil then
		return
	end

	local now = os.clock()
	local lastShot = record.WeaponCooldownBySeat[seat.Name] or 0
	if now < lastShot then
		return
	end
	record.WeaponCooldownBySeat[seat.Name] = now + weaponSpec.CooldownSeconds

	applyTurretAngles(record.Model, turretYaw, barrelPitch)

	local origin = getMuzzleWorldPosition(record.Model, seat)
	local aimVec = if targetPos ~= nil then (targetPos - origin) else direction
	if aimVec.Magnitude <= 0.01 then
		aimVec = direction
	end
	if aimVec.Magnitude <= 0.01 then
		return
	end
	local unitDir = aimVec.Unit

	local ignoreList: { Instance } = { record.Model }
	if player.Character ~= nil then
		table.insert(ignoreList, player.Character)
	end
	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	local hit = RaycastUtil.CastFiltered(origin, unitDir * weaponSpec.Range, params)
	local endPos = if hit ~= nil then hit.Position else origin + unitDir * weaponSpec.Range

	-- Replica clarão + traçante grosso + explosão para todos os clientes
	local remote = interactRemote
	if remote ~= nil then
		remote:FireAllClients({
			kind = "WeaponFired",
			weaponId = weaponIdAttr,
			origin = origin,
			endPos = endPos,
			isExplosive = weaponSpec.IsExplosive,
			explosionRadius = weaponSpec.ExplosionRadius,
		})
	end

	if weaponSpec.IsExplosive and weaponSpec.ExplosionRadius > 0 then
		applyExplosiveDamageAt(player, record, weaponIdAttr, weaponSpec, endPos, unitDir)
		return
	end

	if hit == nil or not hit.Instance:IsA("BasePart") then
		return
	end

	local hitModel = hit.Instance:FindFirstAncestorOfClass("Model")
	if hitModel ~= nil then
		local targetVehicle = vehiclesByModel[hitModel]
		if targetVehicle ~= nil and targetVehicle ~= record then
			VehicleService.ApplyDamage(targetVehicle.VehicleId, weaponSpec.Damage, unitDir, player, false)
			return
		end

		local humanoid = hitModel:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil and humanoid.Health > 0 then
			humanoid:TakeDamage(weaponSpec.Damage)
			return
		end
	end

	local destruction = resolveDestructionService()
	if destruction ~= nil and destruction.ApplyAuthoritativeDamage ~= nil then
		destruction.ApplyAuthoritativeDamage(hit.Instance, weaponSpec.Damage * 1.4, "Explosive", player, hit.Position)
	end
end

local function stepVehicles(dt: number)
	local nowLocal = os.clock()
	local nowServer = serverNow()
	local destruction = resolveDestructionService()

	for _, record in pairs(vehiclesById) do
		if record.IsDestroyed then
			continue
		end

		cancelCountermeasuresOnEMP(record, nowLocal, nowServer)

		-- Regeneração fora de combate (8–10s sem dano e sem PEM)
		if
			record.Health < record.Config.MaxHealth
			and (nowLocal - record.LastDamageTime) >= record.Config.AutoRepairDelaySeconds
			and not isUnderEMP(record, nowServer)
		then
			record.Health = math.min(record.Config.MaxHealth, record.Health + record.Config.MaxHealth * 0.02 * dt)
			record.Model:SetAttribute("Health", math.round(record.Health))
		end

		if nowLocal >= record.RamContactUntil then
			record.RamContactActive = false
		end
		if record.Config.CanRamDestructibleHouses then
			local chassis = record.Chassis
			local elapsed = nowLocal - record.RamSampleAt
			if elapsed >= 0.12 then
				local displacement = chassis.Position - record.RamSamplePosition
				local observed = Vector3.new(displacement.X, 0, displacement.Z) / elapsed
				record.RamSamplePosition = chassis.Position
				record.RamSampleAt = nowLocal
				if
					observed.Magnitude >= RAM_MIN_SPEED_STUDS
					and observed.Magnitude <= record.Config.MaxSpeedStudsPerSec * 1.5
					and observed:Dot(chassis.CFrame.LookVector) > observed.Magnitude * 0.5
				then
					record.RamVelocity = observed
					record.RamMotionAt = nowLocal
				end
			end
		end
		local function ramDiagnostic(reason: string, part: BasePart?, point: Vector3?, result: boolean?)
			if Workspace:GetAttribute("VehicleRamDiagnostics") ~= true or nowLocal < record.RamDiagnosticAt then
				return
			end
			record.RamDiagnosticAt = nowLocal + 0.75
			local owner = record.Chassis:GetNetworkOwner()
			warn(
				"[VehicleRam]",
				record.VehicleId,
				"speed",
				record.RamVelocity.Magnitude,
				"physicsSpeed",
				record.Chassis.AssemblyLinearVelocity.Magnitude,
				"owner",
				if owner then owner.UserId else "server",
				"collider",
				if part then part:GetFullName() else "-",
				"point",
				point,
				reason,
				"damage",
				result
			)
		end
		if
			record.Config.CanRamDestructibleHouses
			and destruction ~= nil
			and destruction.ApplyAuthoritativeDamage ~= nil
			and nowLocal >= record.RamCooldownUntil
			and (
				nowLocal - record.RamMotionAt <= 1.2 or (record.RamContactActive and nowLocal < record.RamContactUntil)
			)
		then
			record.RamCooldownUntil = nowLocal + 0.15
			local chassis = record.Chassis
			local cf = chassis.CFrame
			local half = chassis.Size * 0.5
			local contactFound = false
			local front = cf:PointToWorldSpace(Vector3.new(0, 0, -half.Z))
			local overlap = OverlapParams.new()
			overlap.FilterType = Enum.RaycastFilterType.Exclude
			overlap.FilterDescendantsInstances = { record.Model }
			overlap.RespectCanCollide = true
			local candidates = Workspace:GetPartBoundsInBox(
				cf * CFrame.new(0, 0, -half.Z - 0.7),
				Vector3.new(chassis.Size.X, chassis.Size.Y * 0.8, 2.1),
				overlap
			)
			local params = RaycastParams.new()
			params.FilterType = Enum.RaycastFilterType.Exclude
			params.FilterDescendantsInstances = { record.Model }
			params.RespectCanCollide = true
			if #candidates == 0 and chassis.AssemblyLinearVelocity.Magnitude >= RAM_MIN_SPEED_STUDS then
				ramDiagnostic("no frontal overlap", nil, nil, nil)
			end
			for _, part in ipairs(candidates) do
				if part:GetAttribute("VoxelMemberId") == nil then
					ramDiagnostic("not a voxel collider", part, nil, nil)
					continue
				end
				if
					part:HasTag(Constants.TAGS.StructuralColumn)
					or part:GetAttribute("IsStructuralColumn") == true
					or part:GetAttribute(Constants.ATTRIBUTES.ImmuneToRam) == true
					or part:GetAttribute("IsFoundation") == true
				then
					ramDiagnostic("protected structure", part, nil, nil)
					continue
				end
				local point = part:GetClosestPointOnSurface(front)
				local p = cf:PointToObjectSpace(point)
				if
					math.abs(p.X) > half.X + 0.1
					or math.abs(p.Y) > half.Y
					or p.Z + half.Z > 0.4
					or p.Z + half.Z < (if record.RamContactActive then -0.4 else -1.7)
				then
					ramDiagnostic("outside frontal contact", part, point, nil)
					continue
				end
				local delta = point - chassis.Position
				local hit = if delta.Magnitude > 0.01
					then Workspace:Raycast(chassis.Position, delta.Unit * (delta.Magnitude + 0.15), params)
					else nil
				if hit == nil or hit.Instance ~= part then
					ramDiagnostic("contact occluded", part, point, nil)
					continue
				end
				local driver: Player? = nil
				for _, control in pairs(vehicleControls) do
					if control.Record == record and isDriver(control.Seat) then
						driver = Players:GetPlayerFromCharacter(control.Humanoid.Parent)
						break
					end
				end
				if driver == nil then
					continue
				end
				local damaged = destruction.ApplyAuthoritativeDamage(part, 220, "Ram", driver, hit.Position, hit.Normal)
				ramDiagnostic("direct damage result", part, hit.Position, damaged)
				if damaged then
					contactFound = true
					if not record.RamContactActive then
						record.RamContactUntil = nowLocal + 3
						broadcastSourceAudio(hit.Position, "VehicleImpact")
					end
					record.RamContactActive = true
					record.RamCooldownUntil = nowLocal + 0.85
					break
				end
			end
			if not contactFound then
				record.RamContactActive = false
			end
		end
	end
end

local function handleInteractRemote(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end
	local payload = rawPayload :: { [string]: unknown }
	local action = payload["action"]
	if action == "Enter" then
		local vehicleId = payload["vehicleId"]
		local seatName = payload["seatName"]
		if type(vehicleId) == "string" then
			VehicleService.TryEnterVehicle(player, vehicleId, if type(seatName) == "string" then seatName else nil)
		end
	elseif action == "Exit" then
		VehicleService.TryExitVehicle(player)
	elseif action == "Countermeasure" then
		handleCountermeasure(player)
	elseif action == "FireWeapon" then
		local dir = payload["direction"]
		if typeof(dir) == "Vector3" then
			local targetPos = if typeof(payload["targetPos"]) == "Vector3" then payload["targetPos"] :: Vector3 else nil
			local turretYaw = if type(payload["turretYaw"]) == "number" then payload["turretYaw"] :: number else nil
			local barrelPitch = if type(payload["barrelPitch"]) == "number"
				then payload["barrelPitch"] :: number
				else nil
			handleFireVehicleWeapon(player, dir :: Vector3, targetPos, turretYaw, barrelPitch)
		end
	end
end

function VehicleService.Init()
	if isInitialized then
		return
	end
	serviceTrove = newTrove()
	interactRemote = Remotes.GetRemoteEvent("Vehicle_Interact")

	local existing = Workspace:FindFirstChild(ACTIVE_VEHICLES_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		vehiclesFolder = existing
	else
		local folder = Instance.new("Folder")
		folder.Name = ACTIVE_VEHICLES_FOLDER_NAME
		folder.Parent = Workspace
		vehiclesFolder = folder
	end
	isInitialized = true
end

function VehicleService.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		VehicleService.Init()
	end

	local trove = serviceTrove
	local remote = interactRemote
	if trove == nil or remote == nil then
		error("[VehicleService] Serviço não inicializado.")
	end
	isStarted = true

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleInteractRemote(playerObj :: Player, rawPayload)
		end
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		playerTransitionUntil[player.UserId] = nil
		clearReservationsForPlayer(player)
		local control = vehicleControls[player]
		if control then
			releaseControl(player, control)
		end
	end)

	local spawnsFolder = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.VehicleSpawns)
	local spawnSpecs = VehicleModelsBuilder.CollectSpawnPoints(spawnsFolder)
	for _, spec in ipairs(spawnSpecs) do
		spawnVehicle(spec)
	end

	local accum = 0
	trove:Connect(RunService.Heartbeat, function(dtObj: unknown)
		local dt = dtObj :: number
		for player, control in pairs(vehicleControls) do
			local shouldRelease = control.Record.IsDestroyed
				or player.Parent ~= Players
				or (control.State == "Boarding" and (control.Humanoid.Health <= 0 or control.Humanoid.Parent ~= player.Character))
				or (
					control.Mounted
					and (
						control.Humanoid.Health <= 0
						or control.Humanoid.Parent ~= player.Character
						or control.Seat.Occupant ~= control.Humanoid
					)
				)
			if shouldRelease then
				releaseControl(player, control)
			end
		end
		accum += dt
		if accum >= 0.15 then
			stepVehicles(accum)
			accum = 0
		end
	end)
end

function VehicleService.Shutdown()
	for player, control in pairs(vehicleControls) do
		releaseControl(player, control)
	end
	for _, record in pairs(vehiclesById) do
		if record.Model.Parent ~= nil then
			record.Model:Destroy()
		end
	end
	table.clear(vehiclesById)
	table.clear(vehiclesByModel)
	table.clear(playerTransitionUntil)
	table.clear(seatReservations)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(VehicleService)
