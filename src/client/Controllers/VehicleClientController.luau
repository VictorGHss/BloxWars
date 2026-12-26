--!strict

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local VehiclesConfig = require(Config:WaitForChild("VehiclesConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))

type VehicleConfig = VehiclesConfig.VehicleConfig

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local AUTO_FIRE_WEAPONS: { [string]: number } = {
	MountedLMG = 0.14,
	CoaxialHMG = 0.15,
	AACannon = 0.2,
	DoorMinigun = 0.09,
	JetAutocannon = 0.11,
	BowGun = 0.18,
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

local function spawnWeaponVFX(origin: Vector3, endPos: Vector3, isExplosive: boolean, explosionRadius: number)
	local delta = endPos - origin
	local dist = delta.Magnitude
	if dist > 0.5 then
		local length = math.min(dist, 550)
		local tracer = Instance.new("Part")
		tracer.Name = "VehicleTracerFX"
		tracer.Anchored = true
		tracer.CanCollide = false
		tracer.CanQuery = false
		tracer.CastShadow = false
		tracer.Material = Enum.Material.Neon
		tracer.Color = if isExplosive then Color3.fromRGB(255, 195, 75) else Color3.fromRGB(255, 225, 140)
		tracer.Size = if isExplosive then Vector3.new(0.65, 0.65, length) else Vector3.new(0.22, 0.22, length)
		tracer.CFrame = CFrame.lookAt(origin + delta.Unit * (length * 0.5), endPos)
		tracer.Parent = Workspace
		Debris:AddItem(tracer, if isExplosive then 0.14 else 0.08)
	end

	-- Clarão na boca do cano
	local flash = Instance.new("Part")
	flash.Name = "VehicleMuzzleFlashFX"
	flash.Anchored = true
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CastShadow = false
	flash.Shape = Enum.PartType.Ball
	flash.Material = Enum.Material.Neon
	flash.Color = Color3.fromRGB(255, 215, 100)
	local flashSize = if isExplosive then 4.0 else 1.4
	flash.Size = Vector3.new(flashSize, flashSize, flashSize)
	flash.Position = origin
	flash.Parent = Workspace
	Debris:AddItem(flash, 0.07)

	if isExplosive then
		local diameter = math.max(8, explosionRadius * 1.35)
		local blast = Instance.new("Part")
		blast.Name = "VehicleImpactBlastFX"
		blast.Anchored = true
		blast.CanCollide = false
		blast.CanQuery = false
		blast.CastShadow = false
		blast.Shape = Enum.PartType.Ball
		blast.Material = Enum.Material.Neon
		blast.Color = Color3.fromRGB(255, 120, 40)
		blast.Transparency = 0.2
		blast.Size = Vector3.new(diameter, diameter, diameter)
		blast.Position = endPos
		blast.Parent = Workspace
		Debris:AddItem(blast, 0.28)
	end
end

local VehicleClientController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local interactRemote: RemoteEvent? = nil

local activeVehicle: Model? = nil
local activeChassis: BasePart? = nil
local activeSeat: Seat? = nil
local activeConfig: VehicleConfig? = nil
local activeSeatRole = ""
local activeMountedWeapon: string? = nil

local driveAttachment: Attachment? = nil
local linearVel: LinearVelocity? = nil
local angularVel: AngularVelocity? = nil
local alignOri: AlignOrientation? = nil

local currentYaw = 0
local currentWheelie = 0
local currentTurretYaw = 0
local currentBarrelPitch = 0
local fireHeld = false
local lastFireSent = 0
local activeBoardToken = 0
local activeBoardState = "OnFoot"
local boardTransitionDeadline = 0

local hudFrame: Frame? = nil
local hudTitle: TextLabel? = nil
local hudHpFill: Frame? = nil
local hudStatus: TextLabel? = nil
local reticleFrame: Frame? = nil

local isInitialized = false
local isStarted = false

local function isMenuOrCursorBlocked(): boolean
	return localPlayer:GetAttribute("CursorUnlocked") == true
		or localPlayer:GetAttribute("PlusMenuOpen") == true
		or localPlayer:GetAttribute("GadgetMenuOpen") == true
end

local function clearConstraints()
	if linearVel ~= nil then
		linearVel:Destroy()
		linearVel = nil
	end
	if angularVel ~= nil then
		angularVel:Destroy()
		angularVel = nil
	end
	if alignOri ~= nil then
		alignOri:Destroy()
		alignOri = nil
	end
	if driveAttachment ~= nil then
		driveAttachment:Destroy()
		driveAttachment = nil
	end
end

local function setupConstraints(chassis: BasePart, config: VehicleConfig)
	clearConstraints()

	local mass = math.max(chassis.AssemblyMass, 1)
	local forceLimit = math.max(mass * 160, 350000)
	local torqueLimit = math.max(mass * 5000, 2000000)

	local att = Instance.new("Attachment")
	att.Name = "ClientVehicleDriveAttachment"
	att.Parent = chassis

	local lv = Instance.new("LinearVelocity")
	lv.Name = "ClientVehicleLinearVelocity"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.MaxForce = forceLimit
	if config.ChassisType == "Air" then
		lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		lv.VectorVelocity = Vector3.zero
	else
		lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		lv.PrimaryTangentAxis = Vector3.new(1, 0, 0)
		lv.SecondaryTangentAxis = Vector3.new(0, 0, 1)
		lv.PlaneVelocity = Vector2.zero
	end
	lv.Parent = chassis

	local ao = Instance.new("AlignOrientation")
	ao.Name = "ClientVehicleAlignOrientation"
	ao.Attachment0 = att
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.MaxTorque = torqueLimit
	ao.Responsiveness = 16

	if config.ChassisType == "Air" then
		ao.PrimaryAxisOnly = false
		ao.CFrame = chassis.CFrame
	else
		-- Mantém o chassi em pé sem brigar com o giro no eixo Y (AngularVelocity)
		att.CFrame = CFrame.Angles(0, 0, math.pi / 2)
		ao.AlignType = Enum.AlignType.PrimaryAxisParallel
		ao.PrimaryAxis = Vector3.yAxis
		local av = Instance.new("AngularVelocity")
		av.Name = "ClientVehicleAngularVelocity"
		av.Attachment0 = att
		av.RelativeTo = Enum.ActuatorRelativeTo.World
		av.MaxTorque = torqueLimit
		av.AngularVelocity = Vector3.zero
		av.Parent = chassis
		angularVel = av
	end
	ao.Parent = chassis

	local look = chassis.CFrame.LookVector
	currentYaw = math.atan2(-look.X, -look.Z)
	currentWheelie = 0

	driveAttachment = att
	linearVel = lv
	alignOri = ao
end

local function detachVehicle()
	clearConstraints()
	activeVehicle = nil
	activeChassis = nil
	activeSeat = nil
	activeConfig = nil
	activeSeatRole = ""
	activeMountedWeapon = nil
	fireHeld = false
	if hudFrame ~= nil then
		hudFrame.Visible = false
	end
	if reticleFrame ~= nil then
		reticleFrame.Visible = false
	end
end

local function attachVehicleSeat(seat: Seat)
	local model = seat:FindFirstAncestorOfClass("Model")
	if model == nil then
		return
	end
	local configId = model:GetAttribute("VehicleConfigId")
	if type(configId) ~= "string" then
		return
	end
	local config = VehiclesConfig.Get(configId)
	local chassis = model.PrimaryPart
	if config == nil or chassis == nil then
		return
	end

	local roleAttr = seat:GetAttribute("SeatRole")
	local role = if type(roleAttr) == "string" then roleAttr else seat.Name
	local weaponAttr = seat:GetAttribute("MountedWeaponId")

	activeVehicle = model
	activeChassis = chassis
	activeSeat = seat
	activeConfig = config
	activeSeatRole = role
	activeMountedWeapon = if type(weaponAttr) == "string" then weaponAttr else nil
	currentTurretYaw = 0
	currentBarrelPitch = 0
	fireHeld = false

	if role == "Driver" or role == "PilotSeat" then
		setupConstraints(chassis, config)
	else
		clearConstraints()
	end

	if hudFrame ~= nil then
		hudFrame.Visible = true
	end
	if reticleFrame ~= nil then
		reticleFrame.Visible = activeMountedWeapon ~= nil
	end
end

local function getCameraAimTarget(): (Vector3, Vector3)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return Vector3.new(0, 0, -1), Vector3.new(0, 0, -300)
	end

	local ignoreList: { Instance } = {}
	if activeVehicle ~= nil then
		table.insert(ignoreList, activeVehicle)
	end
	if localPlayer.Character ~= nil then
		table.insert(ignoreList, localPlayer.Character)
	end

	local origin = camera.CFrame.Position
	local dir = camera.CFrame.LookVector
	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	local hit = RaycastUtil.CastFiltered(origin, dir * 600, params)
	local targetPos = if hit ~= nil then hit.Position else origin + dir * 600
	return dir, targetPos
end

local function updateTurretAim(model: Model, chassis: BasePart, targetPos: Vector3)
	local yawMotor = model:FindFirstChild("TurretYawMotor", true)
	local pitchMotor = model:FindFirstChild("BarrelPitchMotor", true)
	if yawMotor == nil or not yawMotor:IsA("Motor6D") then
		return
	end

	local localTarget = chassis.CFrame:PointToObjectSpace(targetPos)
	local yaw = math.atan2(-localTarget.X, -localTarget.Z)
	currentTurretYaw = yaw

	local baseYawC0 = yawMotor:GetAttribute("BaseC0")
	if typeof(baseYawC0) == "CFrame" then
		yawMotor.C0 = baseYawC0 * CFrame.Angles(0, currentTurretYaw, 0)
	end

	if pitchMotor ~= nil and pitchMotor:IsA("Motor6D") then
		local horizDist = math.max(Vector2.new(localTarget.X, localTarget.Z).Magnitude, 0.1)
		local pitch = math.clamp(math.atan2(localTarget.Y - 2.0, horizDist), math.rad(-12), math.rad(32))
		currentBarrelPitch = pitch
		local basePitchC0 = pitchMotor:GetAttribute("BaseC0")
		if typeof(basePitchC0) == "CFrame" then
			pitchMotor.C0 = basePitchC0 * CFrame.Angles(currentBarrelPitch, 0, 0)
		end
	end
end

local function fireMountedWeapon()
	local remote = interactRemote
	if remote == nil or activeVehicle == nil or activeMountedWeapon == nil then
		return
	end
	local dir, targetPos = getCameraAimTarget()
	remote:FireServer({
		action = "FireWeapon",
		vehicleId = "",
		seatName = "",
		direction = dir,
		targetPos = targetPos,
		turretYaw = currentTurretYaw,
		barrelPitch = currentBarrelPitch,
	})
end

local function buildHUD(trove: TroveLike)
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "BloxWarsVehicleHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 12
	gui.Parent = playerGui
	trove:Add(gui)

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromOffset(330, 80)
	frame.Position = UDim2.new(0.5, -165, 1, -138)
	frame.BackgroundColor3 = Color3.fromRGB(14, 18, 24)
	frame.BackgroundTransparency = 0.22
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.Parent = gui
	hudFrame = frame

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -16, 0, 20)
	title.Position = UDim2.fromOffset(8, 6)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(240, 244, 248)
	title.Text = ""
	title.Parent = frame
	hudTitle = title

	local hpBg = Instance.new("Frame")
	hpBg.Size = UDim2.new(1, -16, 0, 10)
	hpBg.Position = UDim2.fromOffset(8, 30)
	hpBg.BackgroundColor3 = Color3.fromRGB(40, 46, 54)
	hpBg.BorderSizePixel = 0
	hpBg.Parent = frame

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(80, 210, 125)
	fill.BorderSizePixel = 0
	fill.Parent = hpBg
	hudHpFill = fill

	local status = Instance.new("TextLabel")
	status.Size = UDim2.new(1, -16, 0, 28)
	status.Position = UDim2.fromOffset(8, 44)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamMedium
	status.TextSize = 11
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextColor3 = Color3.fromRGB(190, 205, 220)
	status.Text = ""
	status.Parent = frame
	hudStatus = status

	-- Retículo central de tanque / arma montada
	local reticle = Instance.new("Frame")
	reticle.Name = "VehicleReticle"
	reticle.Size = UDim2.fromOffset(36, 36)
	reticle.Position = UDim2.new(0.5, -18, 0.5, -18)
	reticle.BackgroundTransparency = 1
	reticle.Visible = false
	reticle.Parent = gui
	reticleFrame = reticle

	local hBar = Instance.new("Frame")
	hBar.Size = UDim2.fromOffset(28, 2)
	hBar.Position = UDim2.new(0.5, -14, 0.5, -1)
	hBar.BackgroundColor3 = Color3.fromRGB(120, 255, 145)
	hBar.BorderSizePixel = 0
	hBar.Parent = reticle

	local vBar = Instance.new("Frame")
	vBar.Size = UDim2.fromOffset(2, 28)
	vBar.Position = UDim2.new(0.5, -1, 0.5, -14)
	vBar.BackgroundColor3 = Color3.fromRGB(120, 255, 145)
	vBar.BorderSizePixel = 0
	vBar.Parent = reticle
end

local function stepPhysics(dt: number)
	local model = activeVehicle
	local chassis = activeChassis
	local config = activeConfig
	if model == nil or chassis == nil or config == nil or model.Parent == nil then
		return
	end

	if (activeSeatRole ~= "Driver" and activeSeatRole ~= "PilotSeat") or linearVel == nil or alignOri == nil then
		return
	end

	local nowServer = Workspace:GetServerTimeNow()
	local mobilityHitUntil = model:GetAttribute("MobilityHitUntil")
	local empSlowUntil = model:GetAttribute("EMPMobilitySlowUntil")
	local isMobilityHit = type(mobilityHitUntil) == "number" and mobilityHitUntil > nowServer
	local isEMPSlow = type(empSlowUntil) == "number" and empSlowUntil > nowServer
	local speedScale = (if isMobilityHit then 0.5 else 1.0) * (if isEMPSlow then 0.6 else 1.0)

	local throttle = 0
	local steer = 0
	local vertical = 0
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		throttle += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		throttle -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		steer += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		steer -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
		vertical += 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
		vertical -= 1
	end

	local mass = math.max(chassis.AssemblyMass, 1)
	linearVel.MaxForce = math.max(mass * 160, 350000)

	local maxSpeed = config.MaxSpeedStudsPerSec * speedScale
	if config.ChassisType == "Air" then
		local camera = workspace.CurrentCamera
		if camera ~= nil and config.Id == "Jato" then
			local forward = camera.CFrame.LookVector
			local fwdSpeed = if throttle >= 0 then maxSpeed * (0.45 + 0.55 * throttle) else maxSpeed * 0.25
			linearVel.VectorVelocity = forward * fwdSpeed
			alignOri.CFrame = CFrame.lookAt(chassis.Position, chassis.Position + forward)
		else
			currentYaw -= steer * 1.8 * dt
			local yawCF = CFrame.Angles(0, currentYaw, 0)
			local horiz = (yawCF.LookVector * throttle * maxSpeed * 0.85) + (yawCF.RightVector * steer * 18)
			local vert = vertical * 36
			linearVel.VectorVelocity = Vector3.new(horiz.X, vert, horiz.Z)
			alignOri.CFrame = yawCF * CFrame.Angles(math.rad(-throttle * 12), 0, math.rad(-steer * 14))
		end
	else
		local turnRate = if config.Id == "Moto" then 2.8 elseif config.Id == "MBT" then 1.4 else 2.0
		if angularVel ~= nil then
			angularVel.AngularVelocity = Vector3.new(0, -steer * turnRate, 0)
		end

		local look = chassis.CFrame.LookVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		local dir = if flatLook.Magnitude > 0.01 then flatLook.Unit else Vector3.new(0, 0, -1)
		local targetVel = dir * (throttle * maxSpeed)
		linearVel.PlaneVelocity = Vector2.new(targetVel.X, targetVel.Z)

		local targetWheelie = 0
		if
			config.CanWheelie
			and throttle > 0
			and (UserInputService:IsKeyDown(Enum.KeyCode.Space) or UserInputService:IsKeyDown(Enum.KeyCode.LeftShift))
		then
			targetWheelie = math.rad(28)
		end
		currentWheelie += (targetWheelie - currentWheelie) * math.clamp(dt * 10, 0, 1)

		local upAxis = Vector3.yAxis
		if currentWheelie > 0.01 then
			upAxis = (chassis.CFrame * CFrame.Angles(currentWheelie, 0, 0)).UpVector
			upAxis = Vector3.new(upAxis.X, math.max(upAxis.Y, 0.5), upAxis.Z).Unit
		end
		alignOri.PrimaryAxis = upAxis
	end
end

local function stepVisualAndHUD()
	local model = activeVehicle
	local chassis = activeChassis
	local config = activeConfig
	if model == nil or chassis == nil or config == nil or model.Parent == nil then
		detachVehicle()
		return
	end

	if activeMountedWeapon ~= nil then
		local _, targetPos = getCameraAimTarget()
		updateTurretAim(model, chassis, targetPos)

		if isMenuOrCursorBlocked() or activeBoardState == "Boarding" or activeBoardState == "Exiting" then
			fireHeld = false
		else
			local autoRate = AUTO_FIRE_WEAPONS[activeMountedWeapon]
			if fireHeld and autoRate ~= nil and os.clock() - lastFireSent >= autoRate then
				lastFireSent = os.clock()
				fireMountedWeapon()
			end
		end
	end

	if hudTitle ~= nil and hudHpFill ~= nil and hudStatus ~= nil then
		local nowServer = Workspace:GetServerTimeNow()
		local hp = model:GetAttribute("Health")
		local maxHp = config.MaxHealth
		local hpRatio = if type(hp) == "number" then math.clamp(hp / math.max(1, maxHp), 0, 1) else 1
		local mobilityHitUntil = model:GetAttribute("MobilityHitUntil")
		local empDisabledUntil = model:GetAttribute("EMPDisabledUntil")
		local isMobilityHit = type(mobilityHitUntil) == "number" and mobilityHitUntil > nowServer
		local isEMP = type(empDisabledUntil) == "number" and empDisabledUntil > nowServer

		hudTitle.Text = string.format("%s  •  %s", config.DisplayName, activeSeatRole)
		hudHpFill.Size = UDim2.fromScale(hpRatio, 1)
		hudHpFill.BackgroundColor3 = if hpRatio < 0.35
			then Color3.fromRGB(235, 75, 75)
			else Color3.fromRGB(80, 210, 125)

		local flags = if isEMP
			then "PEM ATIVO"
			elseif isMobilityHit then "MOBILITY HIT"
			elseif #config.Countermeasures > 0 then "[X] Contramedida"
			else ""
		local wheelieHint = if config.CanWheelie then " | Shift/Espaço: Empinar" else ""
		local weaponHint = if activeMountedWeapon ~= nil then " | LMB: Disparar" else ""
		hudStatus.Text = string.format("WASD: Mover | [F] Sair%s%s %s", wheelieHint, weaponHint, flags)
	end
end

function VehicleClientController.IsInVehicle(): boolean
	return activeVehicle ~= nil
end

function VehicleClientController.CanUsePrimaryWeapon(): boolean
	if activeSeat == nil then
		return true
	end
	return activeSeat:GetAttribute("AllowsPrimaryWeapon") == true
end

function VehicleClientController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	interactRemote = Remotes.GetRemoteEvent("Vehicle_Interact")
	isInitialized = true
end

function VehicleClientController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		VehicleClientController.Init()
	end

	local trove = controllerTrove
	local remote = interactRemote
	if trove == nil or remote == nil then
		error("[VehicleClientController] Controller não inicializado.")
	end
	isStarted = true
	buildHUD(trove)

	local function syncSeat()
		local character = localPlayer.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		local seat = if humanoid and humanoid.Health > 0 then humanoid.SeatPart else nil
		local seatModel = if seat then seat:FindFirstAncestorOfClass("Model") else nil
		if not seatModel or seatModel:GetAttribute("VehicleId") == nil then
			seat = nil
		end

		if seat ~= activeSeat then
			detachVehicle()
			if seat and seat:IsA("Seat") then
				attachVehicleSeat(seat)
			end
		end
	end

	local function clearFireIfBlocked()
		if isMenuOrCursorBlocked() then
			fireHeld = false
		end
	end

	trove:Connect(localPlayer:GetAttributeChangedSignal("InVehicleControl"), syncSeat)
	trove:Connect(localPlayer:GetAttributeChangedSignal("VehicleState"), syncSeat)
	trove:Connect(localPlayer:GetAttributeChangedSignal("CursorUnlocked"), clearFireIfBlocked)
	trove:Connect(localPlayer:GetAttributeChangedSignal("PlusMenuOpen"), clearFireIfBlocked)
	trove:Connect(localPlayer:GetAttributeChangedSignal("GadgetMenuOpen"), clearFireIfBlocked)
	trove:Connect(UserInputService.WindowFocusReleased, function()
		fireHeld = false
	end)
	trove:Connect(localPlayer.CharacterRemoving, function()
		detachVehicle()
		activeBoardState = "OnFoot"
		boardTransitionDeadline = 0
	end)
	syncSeat()

	trove:Connect(remote.OnClientEvent, function(rawPayload: unknown)
		if type(rawPayload) ~= "table" then
			return
		end
		local payload = rawPayload :: { [string]: unknown }
		if payload["kind"] == "WeaponFired" then
			local origin = payload["origin"]
			local endPos = payload["endPosition"] or payload["endPos"]
			if typeof(origin) == "Vector3" and typeof(endPos) == "Vector3" then
				local isExplosive = payload["isExplosive"] == true
				local radius = if type(payload["explosionRadius"]) == "number"
					then payload["explosionRadius"] :: number
					else 0
				spawnWeaponVFX(origin :: Vector3, endPos :: Vector3, isExplosive, radius)
			end
		elseif payload["kind"] == "BoardTransition" then
			local tokenVal = payload["token"]
			local stateVal = payload["state"]
			local durationVal = payload["duration"]
			if type(tokenVal) == "number" then
				if tokenVal < activeBoardToken then
					return
				end
				activeBoardToken = tokenVal
			end
			local state = if type(stateVal) == "string" then stateVal else "OnFoot"
			local duration = if type(durationVal) == "number" then math.max(0, durationVal) else 0
			activeBoardState = state
			if state == "Boarding" or state == "Exiting" then
				fireHeld = false
				local timeoutSeconds = duration + 1.5
				boardTransitionDeadline = os.clock() + timeoutSeconds
				local capturedToken = activeBoardToken
				task.delay(timeoutSeconds, function()
					if
						activeBoardToken == capturedToken
						and (activeBoardState == "Boarding" or activeBoardState == "Exiting")
					then
						activeBoardState = "OnFoot"
						boardTransitionDeadline = 0
						syncSeat()
					end
				end)
			else
				boardTransitionDeadline = 0
				if state == "OnFoot" then
					fireHeld = false
				end
				syncSeat()
			end
		end
	end)

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true or activeVehicle == nil then
			return
		end
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.F then
			remote:FireServer({ action = "Exit", vehicleId = "", seatName = "" })
		elseif input.KeyCode == Enum.KeyCode.X then
			remote:FireServer({ action = "Countermeasure", vehicleId = "", seatName = "" })
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 and activeMountedWeapon ~= nil then
			if isMenuOrCursorBlocked() or activeBoardState == "Boarding" or activeBoardState == "Exiting" then
				fireHeld = false
				return
			end
			fireHeld = true
			lastFireSent = os.clock()
			fireMountedWeapon()
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			fireHeld = false
		end
	end)

	trove:Connect(RunService.Heartbeat, function(dtObj: unknown)
		if boardTransitionDeadline > 0 and os.clock() >= boardTransitionDeadline then
			activeBoardState = "OnFoot"
			boardTransitionDeadline = 0
		end
		syncSeat()
		stepPhysics(dtObj :: number)
	end)

	trove:Connect(RunService.RenderStepped, function(_dtObj: unknown)
		stepVisualAndHUD()
	end)
end

function VehicleClientController.Destroy()
	detachVehicle()
	activeBoardToken = 0
	activeBoardState = "OnFoot"
	boardTransitionDeadline = 0
	hudFrame = nil
	hudTitle = nil
	hudHpFill = nil
	hudStatus = nil
	reticleFrame = nil
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(VehicleClientController)
