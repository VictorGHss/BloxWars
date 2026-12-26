--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")

local VehiclesConfig = require(Config:WaitForChild("VehiclesConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))

type VehicleConfig = VehiclesConfig.VehicleConfig

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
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
local alignOri: AlignOrientation? = nil
local currentYaw = 0
local currentWheelie = 0

local hudFrame: Frame? = nil
local hudTitle: TextLabel? = nil
local hudHpFill: Frame? = nil
local hudStatus: TextLabel? = nil
local isInitialized = false
local isStarted = false

local function clearConstraints()
	if linearVel ~= nil then
		linearVel:Destroy()
		linearVel = nil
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

	local att = Instance.new("Attachment")
	att.Name = "ClientVehicleDriveAttachment"
	att.Parent = chassis

	local lv = Instance.new("LinearVelocity")
	lv.Name = "ClientVehicleLinearVelocity"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	if config.ChassisType == "Air" then
		lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
		lv.VectorVelocity = Vector3.zero
	else
		lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		lv.PrimaryTangentAxis = Vector3.new(1, 0, 0)
		lv.SecondaryTangentAxis = Vector3.new(0, 0, 1)
		lv.PlaneVelocity = Vector2.zero
	end
	lv.MaxForce = 180000
	lv.Parent = chassis

	local ao = Instance.new("AlignOrientation")
	ao.Name = "ClientVehicleAlignOrientation"
	ao.Attachment0 = att
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.MaxTorque = 180000
	ao.Responsiveness = 14
	ao.CFrame = chassis.CFrame
	ao.Parent = chassis

	local _, yaw, _ = chassis.CFrame:ToEulerAnglesYXZ()
	currentYaw = yaw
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
	if hudFrame ~= nil then
		hudFrame.Visible = false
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

	if role == "Driver" or role == "PilotSeat" then
		setupConstraints(chassis, config)
	else
		clearConstraints()
	end

	if hudFrame ~= nil then
		hudFrame.Visible = true
	end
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
	frame.Size = UDim2.fromOffset(300, 78)
	frame.Position = UDim2.new(0.5, -150, 1, -135)
	frame.BackgroundColor3 = Color3.fromRGB(14, 18, 24)
	frame.BackgroundTransparency = 0.25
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
	status.Size = UDim2.new(1, -16, 0, 26)
	status.Position = UDim2.fromOffset(8, 44)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamMedium
	status.TextSize = 11
	status.TextXAlignment = Enum.TextXAlignment.Left
	status.TextColor3 = Color3.fromRGB(190, 205, 220)
	status.Text = ""
	status.Parent = frame
	hudStatus = status
end

local function stepVehicle(dt: number)
	local model = activeVehicle
	local chassis = activeChassis
	local config = activeConfig
	if model == nil or chassis == nil or config == nil or model.Parent == nil then
		detachVehicle()
		return
	end

	local now = os.clock()
	local isMobilityHit = (model:GetAttribute("MobilityHitUntil") or 0) > now
	local isEMP = (model:GetAttribute("EMPDisabledUntil") or 0) > now
	local isEMPSlow = (model:GetAttribute("EMPMobilitySlowUntil") or 0) > now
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

	if (activeSeatRole == "Driver" or activeSeatRole == "PilotSeat") and linearVel ~= nil and alignOri ~= nil then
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
				-- Auto-nivelamento suave ao soltar controles
				local pitch = math.rad(-throttle * 12)
				local roll = math.rad(-steer * 14)
				alignOri.CFrame = yawCF * CFrame.Angles(pitch, 0, roll)
			end
		elseif config.ChassisType == "Naval" then
			currentYaw -= steer * 2.0 * dt
			local yawCF = CFrame.Angles(0, currentYaw, 0)
			local vel = yawCF.LookVector * (throttle * maxSpeed)
			linearVel.PlaneVelocity = Vector2.new(vel.X, vel.Z)
			alignOri.CFrame = yawCF * CFrame.Angles(math.rad(-throttle * 4), 0, math.rad(-steer * 8))
		else
			currentYaw -= steer * (if config.Id == "Moto" then 2.6 else 1.9) * dt
			local yawCF = CFrame.Angles(0, currentYaw, 0)
			local vel = yawCF.LookVector * (throttle * maxSpeed)
			linearVel.PlaneVelocity = Vector2.new(vel.X, vel.Z)

			local targetWheelie = 0
			if
				config.CanWheelie
				and throttle > 0
				and (
					UserInputService:IsKeyDown(Enum.KeyCode.Space)
					or UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
				)
			then
				targetWheelie = math.rad(28)
			end
			currentWheelie += (targetWheelie - currentWheelie) * math.clamp(dt * 10, 0, 1)
			local lean = if config.Id == "Moto" then math.rad(-steer * 16) else 0
			alignOri.CFrame = yawCF * CFrame.Angles(currentWheelie, 0, lean)
		end
	end

	-- HUD discreto do veículo
	if hudTitle ~= nil and hudHpFill ~= nil and hudStatus ~= nil then
		local hp = model:GetAttribute("Health")
		local maxHp = config.MaxHealth
		local hpRatio = if type(hp) == "number" then math.clamp(hp / math.max(1, maxHp), 0, 1) else 1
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
		local wheelieHint = if config.CanWheelie then "  |  Shift/Espaço: Empinar" else ""
		local weaponHint = if activeMountedWeapon ~= nil then "  |  LMB: Disparar" else ""
		hudStatus.Text = string.format("[F] Sair%s%s  %s", wheelieHint, weaponHint, flags)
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

	local function bindCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 5)
		if humanoid ~= nil and humanoid:IsA("Humanoid") then
			trove:Connect(humanoid.Seated, function(activeObj: unknown, seatObj: unknown)
				if activeObj == true and typeof(seatObj) == "Instance" and (seatObj :: Instance):IsA("Seat") then
					attachVehicleSeat(seatObj :: Seat)
				else
					detachVehicle()
				end
			end)
		end
	end

	trove:Connect(localPlayer.CharacterAdded, function(charObj: unknown)
		if typeof(charObj) == "Instance" and (charObj :: Instance):IsA("Model") then
			bindCharacter(charObj :: Model)
		end
	end)
	if localPlayer.Character ~= nil then
		bindCharacter(localPlayer.Character)
	end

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
			local camera = workspace.CurrentCamera
			if camera ~= nil then
				remote:FireServer({
					action = "FireWeapon",
					vehicleId = "",
					seatName = "",
					direction = camera.CFrame.LookVector,
				})
			end
		end
	end)

	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		stepVehicle(dtObj :: number)
	end)
end

function VehicleClientController.Destroy()
	detachVehicle()
	hudFrame = nil
	hudTitle = nil
	hudHpFill = nil
	hudStatus = nil
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(VehicleClientController)
