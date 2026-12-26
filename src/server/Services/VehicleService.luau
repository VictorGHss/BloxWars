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
		impactPos: Vector3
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
local RAM_MIN_SPEED_STUDS = 16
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
}
local vehicleControls: { [Player]: VehicleControl } = {}

local function setPlayerVehicleControlAttributes(player: Player, seat: Seat?)
	player:SetAttribute("InVehicleControl", seat ~= nil)
	player:SetAttribute(
		"ActiveToolSlot",
		if seat and seat:GetAttribute("AllowsPrimaryWeapon") ~= true then "Vehicle" else "Primary"
	)
end

local function getSeatByRole(model: Model, role: string?): Seat?
	if role ~= nil then
		local candidate = model:FindFirstChild(role)
		if candidate ~= nil and candidate:IsA("Seat") and candidate.Occupant == nil then
			return candidate
		end
	end
	for _, name in ipairs({ "Driver", "PilotSeat" }) do
		local seat = model:FindFirstChild(name)
		if seat and seat:IsA("Seat") and seat.Occupant == nil then
			return seat
		end
	end
	for _, child in ipairs(model:GetChildren()) do
		if child:IsA("Seat") and child.Occupant == nil then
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

local function isUnderEMP(record: VehicleRecord, now: number): boolean
	local empUntil = record.Model:GetAttribute("EMPDisabledUntil")
	return type(empUntil) == "number" and now < empUntil
end

local function cancelCountermeasuresOnEMP(record: VehicleRecord, now: number)
	if not isUnderEMP(record, now) then
		return
	end
	for cmType, cmState in pairs(record.Countermeasures) do
		if cmState.ActiveUntil > now then
			cmState.ActiveUntil = 0
			record.Model:SetAttribute("CM_" .. cmType .. "_Active", false)
		end
	end
end

local function isAPSActive(record: VehicleRecord, now: number): boolean
	if isUnderEMP(record, now) then
		return false
	end
	local aps = record.Countermeasures["APS"]
	return aps ~= nil and now < aps.ActiveUntil
end

local function setNetworkOwnerSafe(chassis: BasePart, player: Player?)
	pcall(function()
		chassis:SetNetworkOwner(player)
	end)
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
	setPlayerVehicleControlAttributes(player, nil)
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
					setPlayerVehicleControlAttributes(occupantPlayer, nil)
				end
			end
			hum:TakeDamage(60)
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

	local now = os.clock()
	cancelCountermeasuresOnEMP(record, now)

	if isExplosive == true and isAPSActive(record, now) then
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
	record.LastDamageTime = now
	record.Model:SetAttribute("Health", math.round(record.Health))

	if hitResult.TriggersMobilityHit then
		record.MobilityHitUntil = now + MOBILITY_HIT_DURATION_SECONDS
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

	local now = os.clock()
	if (playerTransitionUntil[player.UserId] or 0) > now then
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

	local seat = getSeatByRole(record.Model, requestedSeat)
	if seat == nil then
		return
	end
	local boardDuration = math.clamp(record.Config.BoardDurationSeconds, 0.6, 1.0)
	playerTransitionUntil[player.UserId] = now + boardDuration + 0.3
	local control: VehicleControl = {
		Record = record,
		Seat = seat,
		Humanoid = humanoid,
		PreviousStateMachine = humanoid.EvaluateStateMachine,
		Mounted = false,
	}
	vehicleControls[player] = control
	setPlayerVehicleControlAttributes(player, seat)
	humanoid.EvaluateStateMachine = true
	seat.Disabled = false

	local remote = interactRemote
	if remote then
		remote:FireClient(player, {
			kind = "BoardTransition",
			action = "Enter",
			duration = boardDuration,
			vehicleId = vehicleId,
		})
	end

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
			return
		end
		control.Mounted = true
		if isDriver(seat) then
			setNetworkOwnerSafe(record.Chassis, player)
		end
		playerTransitionUntil[player.UserId] = nil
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
	local now = os.clock()
	if (playerTransitionUntil[player.UserId] or 0) > now then
		return
	end
	local character = player.Character
	local humanoid = seat.Occupant
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not character or not humanoid or not root or not root:IsA("BasePart") then
		return
	end

	playerTransitionUntil[player.UserId] = now + EXIT_TRANSITION_SECONDS + 0.15
	local remote = interactRemote
	if remote then
		remote:FireClient(player, {
			kind = "BoardTransition",
			action = "Exit",
			duration = EXIT_TRANSITION_SECONDS,
			vehicleId = record.VehicleId,
		})
	end
	task.delay(EXIT_TRANSITION_SECONDS, function()
		if record.IsDestroyed or seat.Occupant ~= humanoid or player.Character ~= character then
			return
		end
		local exitPos = findExitPosition(record, character, humanoid, root)
		if not exitPos then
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
			if isDriver(seat) then
				setNetworkOwnerSafe(record.Chassis, nil)
			end
			setPlayerVehicleControlAttributes(player, nil)
		end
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

	local now = os.clock()
	cancelCountermeasuresOnEMP(record, now)
	if isUnderEMP(record, now) then
		return
	end

	for _, cmType in ipairs(record.Config.Countermeasures) do
		local cmState = record.Countermeasures[cmType]
		local spec = COUNTERMEASURE_SPECS[cmType]
		if cmState ~= nil and spec ~= nil and now >= cmState.CooldownUntil then
			cmState.ActiveUntil = now + spec.Duration
			cmState.CooldownUntil = now + spec.Cooldown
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

local function applyExplosiveDamageAt(
	attacker: Player,
	shooterRecord: VehicleRecord,
	weaponId: string,
	weaponSpec: VehicleWeaponSpec,
	hitPos: Vector3,
	unitDir: Vector3
)
	local radius = weaponSpec.ExplosionRadius
	for _, target in ipairs(Players:GetPlayers()) do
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
	local now = os.clock()
	local destruction = resolveDestructionService()

	for _, record in pairs(vehiclesById) do
		if record.IsDestroyed then
			continue
		end

		cancelCountermeasuresOnEMP(record, now)

		-- Regeneração fora de combate (8–10s sem dano e sem PEM)
		if
			record.Health < record.Config.MaxHealth
			and (now - record.LastDamageTime) >= record.Config.AutoRepairDelaySeconds
			and not isUnderEMP(record, now)
		then
			record.Health = math.min(record.Config.MaxHealth, record.Health + record.Config.MaxHealth * 0.02 * dt)
			record.Model:SetAttribute("Health", math.round(record.Health))
		end

		-- Atropelamento MBT/AA em DestructibleHouses e Fortifications (respeita ImmuneToRam)
		if
			record.Config.CanRamDestructibleHouses
			and destruction ~= nil
			and destruction.ApplyAuthoritativeDamage ~= nil
			and now >= record.RamCooldownUntil
		then
			local speed = record.Chassis.AssemblyLinearVelocity.Magnitude
			if speed >= RAM_MIN_SPEED_STUDS then
				local includeList: { Instance } = {}
				local houses = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleHouses)
				local fortifications = Workspace:FindFirstChild("Fortifications")
				if houses ~= nil then
					table.insert(includeList, houses)
				end
				if fortifications ~= nil then
					table.insert(includeList, fortifications)
				end
				if #includeList > 0 then
					local overlap = OverlapParams.new()
					overlap.FilterType = Enum.RaycastFilterType.Include
					overlap.FilterDescendantsInstances = includeList
					local frontCF = record.Chassis.CFrame * CFrame.new(0, 0, -(record.Chassis.Size.Z * 0.5 + 1.4))
					local parts = Workspace:GetPartBoundsInBox(
						frontCF,
						Vector3.new(record.Chassis.Size.X * 1.1, record.Chassis.Size.Y, 4.2),
						overlap
					)
					if #parts > 0 then
						record.RamCooldownUntil = now + 0.3
						local driverSeat = record.Model:FindFirstChild("Driver")
						local driver: Player? = nil
						if driverSeat ~= nil and driverSeat:IsA("Seat") and driverSeat.Occupant ~= nil then
							driver = Players:GetPlayerFromCharacter(driverSeat.Occupant.Parent)
						end
						for _, part in ipairs(parts) do
							if
								part:HasTag(Constants.TAGS.StructuralColumn)
								or part:GetAttribute(Constants.ATTRIBUTES.ImmuneToRam) == true
							then
								continue
							end
							destruction.ApplyAuthoritativeDamage(part, 200, "Ram", driver, part.Position)
						end
					end
				end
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
			if
				control.Mounted
				and (
					control.Humanoid.Health <= 0
					or control.Humanoid.Parent ~= player.Character
					or control.Seat.Occupant ~= control.Humanoid
				)
			then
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

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(VehicleService)
