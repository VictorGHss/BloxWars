--!strict

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = Shared:WaitForChild("Net")
local Remotes = require(Net:WaitForChild("Remotes"))
local MovementController = require(script.Parent:WaitForChild("MovementController"))

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local HIPFIRE_FOV = 75
local SPRINT_FOV = 86
local SLIDE_FOV = HIPFIRE_FOV + 4
local DIVE_FOV = HIPFIRE_FOV + 5
local LANDING_SECONDS = 0.10
local supineMovement = (MovementController :: unknown) :: { IsSupineProne: (() -> boolean)? }

local OPTIC_TARGET_FOV: { [string]: number } = {
	IronSights = 58,
	RedDot1x = 55,
	Holo1x = 55,
	ACOG3x = 38,
	ACOG4x = 32,
	Scope6x = 24,
	Scope8x = 18,
	Scope12x = 13,
	ShortThermal = 48,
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

local CameraRecoilController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local suppressionRemote: UnreliableRemoteEvent? = nil
local suppressionBlur: BlurEffect? = nil

local isADS = false
local adsAlpha = 0
local currentADSTime = 0.22
local currentOpticId = "IronSights"

local recoilPitch = 0
local recoilYaw = 0
local recoilTargetPitch = 0
local recoilTargetYaw = 0

local suppressionIntensity = 0
local suppressionShakeTime = 0

local impactShakeIntensity = 0
local impactShakeTime = 0

local bobTime = 0
local bobOffset = Vector3.zero
local movementHeight = 0
local movementPitch = 0
local movementRoll = 0
local lastUprightRight = Vector3.xAxis

local isInitialized = false
local isStarted = false

function CameraRecoilController.IsCursorUnlocked(): boolean
	return localPlayer:GetAttribute("CursorUnlocked") == true
		or localPlayer:GetAttribute("GadgetMenuOpen") == true
		or localPlayer:GetAttribute("PlusMenuOpen") == true
end

local menuCamera: Camera? = nil
local menuCameraType: Enum.CameraType? = nil
local menuMouseBehavior: Enum.MouseBehavior? = nil
local menuMouseIcon: boolean? = nil

local function releaseMenuCamera()
	if menuCamera and menuCameraType and menuCamera.CameraType == Enum.CameraType.Scriptable then
		menuCamera.CameraType = menuCameraType
	end
	menuCamera = nil
	menuCameraType = nil
	if menuMouseBehavior then
		UserInputService.MouseBehavior = menuMouseBehavior
		menuMouseBehavior = nil
	end
	if menuMouseIcon ~= nil then
		UserInputService.MouseIconEnabled = menuMouseIcon
		menuMouseIcon = nil
	end
end

local function updateMenuCamera()
	if not CameraRecoilController.IsCursorUnlocked() then
		releaseMenuCamera()
		return
	end
	local camera = workspace.CurrentCamera
	if camera ~= menuCamera then
		releaseMenuCamera()
		menuCamera = camera
		menuCameraType = if camera then camera.CameraType else nil
	end
	if camera and camera.CameraType ~= Enum.CameraType.Scriptable then
		menuCameraType = camera.CameraType
		camera.CameraType = Enum.CameraType.Scriptable
	end
	if menuMouseBehavior == nil then
		menuMouseBehavior = UserInputService.MouseBehavior
		menuMouseIcon = UserInputService.MouseIconEnabled
	end
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function getMovementTargetFOV(): number
	local moveState = MovementController.GetState()
	if moveState == "Slide" then
		return SLIDE_FOV
	elseif moveState == "DolphinDive" then
		return DIVE_FOV
	elseif moveState == "Sprint" then
		return SPRINT_FOV
	end
	return HIPFIRE_FOV
end

function CameraRecoilController.AddImpactShake(intensity: number)
	impactShakeIntensity = math.clamp(impactShakeIntensity + intensity, 0, 1.5)
end

local function isSupineProne(): boolean
	if type(supineMovement.IsSupineProne) == "function" and supineMovement.IsSupineProne() then
		return true
	end
	return (MovementController.GetState() :: string) == "SupineProne"
end

local function stabilizeHorizon(frame: CFrame): CFrame
	local look = frame.LookVector
	local right = look:Cross(Vector3.yAxis)
	if right.Magnitude < 0.001 then
		right = lastUprightRight - look * lastUprightRight:Dot(look)
		if right.Magnitude < 0.001 then
			right = Vector3.zAxis - look * look.Z
		end
	end
	right = right.Unit
	lastUprightRight = right
	return CFrame.fromMatrix(frame.Position, right, right:Cross(look).Unit, -look)
end

local function stepCamera(dt: number)
	local camera = workspace.CurrentCamera
	local diveImpact = MovementController.ConsumeDiveImpact()
	if
		camera == nil
		or CameraRecoilController.IsCursorUnlocked()
		or camera.CameraType == Enum.CameraType.Scriptable
	then
		return
	end
	if diveImpact then
		CameraRecoilController.AddImpactShake(0.85)
	end

	local adsRate = if currentADSTime > 0.02 then dt / currentADSTime else 1
	local targetADS = if isADS then 1 else 0
	if adsAlpha < targetADS then
		adsAlpha = math.min(targetADS, adsAlpha + adsRate)
	else
		adsAlpha = math.max(targetADS, adsAlpha - adsRate)
	end

	local baseFOV = getMovementTargetFOV()
	local adsFOV = OPTIC_TARGET_FOV[currentOpticId] or 54
	local suppressionFOVKick = suppressionIntensity * 2.5
	local targetFOV = baseFOV + (adsFOV - baseFOV) * adsAlpha - suppressionFOVKick
	camera.FieldOfView = camera.FieldOfView + (targetFOV - camera.FieldOfView) * math.clamp(dt * 14, 0, 1)

	-- Recuo com amortecimento e recuperação suave
	local snapAlpha = math.clamp(dt * 24, 0, 1)
	recoilPitch += (recoilTargetPitch - recoilPitch) * snapAlpha
	recoilYaw += (recoilTargetYaw - recoilYaw) * snapAlpha

	local recoverAlpha = math.clamp(dt * 10, 0, 1)
	recoilTargetPitch += (0 - recoilTargetPitch) * recoverAlpha
	recoilTargetYaw += (0 - recoilTargetYaw) * recoverAlpha

	-- Supressão sensorial (Blur + tremor leve)
	suppressionIntensity = math.max(0, suppressionIntensity - dt * 0.65)
	if suppressionBlur ~= nil then
		suppressionBlur.Size = suppressionIntensity * 14
		suppressionBlur.Enabled = suppressionIntensity > 0.02
	end

	local shakePitch = 0
	local shakeYaw = 0
	local shakeRoll = 0
	if suppressionIntensity > 0.02 then
		suppressionShakeTime += dt * 16
		shakePitch += math.sin(suppressionShakeTime) * suppressionIntensity * 0.008
		shakeYaw += math.cos(suppressionShakeTime * 0.7) * suppressionIntensity * 0.008
	end

	-- Impact shake (ferramentas / destruição / explosões)
	if impactShakeIntensity > 0.001 then
		impactShakeTime += dt * 42
		shakePitch += math.sin(impactShakeTime * 1.1) * impactShakeIntensity * 0.02
		shakeYaw += math.cos(impactShakeTime * 0.9) * impactShakeIntensity * 0.015
		shakeRoll += math.sin(impactShakeTime * 1.5) * impactShakeIntensity * 0.018
		impactShakeIntensity = math.max(0, impactShakeIntensity - dt * 6.0)
	end

	-- Viewbobbing leve no Sprint (reduzido em ADS e Slide/Dive)
	local sprinting = MovementController.IsSprinting()
	local speed = MovementController.GetHorizontalSpeed()
	local bobWeight = if sprinting and not isADS then math.clamp(speed / 28, 0, 1) else 0
	if bobWeight > 0.02 then
		bobTime += dt * 12.5
		local targetBob =
			Vector3.new(math.cos(bobTime * 0.5) * 0.08 * bobWeight, math.sin(bobTime) * 0.14 * bobWeight, 0)
		bobOffset = bobOffset:Lerp(targetBob, math.clamp(dt * 12, 0, 1))
	else
		bobOffset = bobOffset:Lerp(Vector3.zero, math.clamp(dt * 10, 0, 1))
	end

	local state = MovementController.GetState() :: string
	local supine = isSupineProne()
	local targetHeight = MovementController.GetCameraHeightOffset()
	local targetPitch = 0
	local targetRoll = MovementController.GetCameraRollRadians()
	if state == "Slide" then
		targetHeight = -1.15
		targetRoll = math.clamp(targetRoll, -math.rad(3), math.rad(3))
	elseif state == "DolphinDive" then
		targetHeight = -0.8
		targetPitch = -math.rad(4)
		targetRoll = math.clamp(targetRoll * (5 / 2.2), -math.rad(5), math.rad(5))
	elseif state == "ProneLanding" or state == "Prone" or supine then
		targetHeight = MovementController.GetCameraHeightOffset()
		targetRoll = 0
	end
	local previousPitch = movementPitch
	local tau = if state == "ProneLanding" then LANDING_SECONDS else 0.08
	local movementAlpha = 1 - math.exp(-dt / tau)
	movementHeight += (targetHeight - movementHeight) * movementAlpha
	movementPitch += (targetPitch - movementPitch) * movementAlpha
	movementRoll += (targetRoll - movementRoll) * movementAlpha
	if supine or state == "ProneLanding" then
		movementRoll = 0
		shakeRoll = 0
	end

	local character = localPlayer.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil then
		humanoid.CameraOffset = Vector3.new(bobOffset.X, movementHeight + bobOffset.Y, 0)
	end

	if supine or state == "ProneLanding" then
		camera.CFrame = stabilizeHorizon(camera.CFrame)
	end
	local totalRoll = movementRoll * (1 - adsAlpha) + shakeRoll
	local totalPitch = recoilPitch * dt * 2.2 + shakePitch + movementPitch - previousPitch
	local totalYaw = recoilYaw * dt * 2.2 + shakeYaw

	if math.abs(totalPitch) > 0.0001 or math.abs(totalYaw) > 0.0001 or math.abs(totalRoll) > 0.0001 then
		camera.CFrame = camera.CFrame * CFrame.Angles(totalPitch, totalYaw, totalRoll)
	end
	if supine or state == "ProneLanding" then
		camera.CFrame = stabilizeHorizon(camera.CFrame)
	end
end

function CameraRecoilController.SetADS(aiming: boolean, adsTime: number?, opticId: string?)
	if aiming and not isADS then
		MovementController.NotifyADSStarted()
	end
	isADS = aiming
	if adsTime ~= nil then
		currentADSTime = math.max(0.06, adsTime)
	end
	if opticId ~= nil then
		currentOpticId = opticId
	end
end

function CameraRecoilController.IsADS(): boolean
	return isADS
end

function CameraRecoilController.GetADSAlpha(): number
	return adsAlpha
end

function CameraRecoilController.ApplyRecoil(recoilV: number, recoilH: number)
	local pitchRad = math.rad(recoilV * 1.4)
	local yawRad = math.rad((math.random() * 2 - 1) * recoilH * 1.2)
	recoilTargetPitch = math.clamp(recoilTargetPitch + pitchRad, -0.25, 0.25)
	recoilTargetYaw = math.clamp(recoilTargetYaw + yawRad, -0.18, 0.18)
end

function CameraRecoilController.GetSuppressionIntensity(): number
	return suppressionIntensity
end

function CameraRecoilController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	suppressionRemote = Remotes.GetUnreliableRemoteEvent("Combat_SuppressionPing")
	isInitialized = true
end

function CameraRecoilController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		CameraRecoilController.Init()
	end

	local trove = controllerTrove
	local remote = suppressionRemote
	if trove == nil or remote == nil then
		error("[CameraRecoilController] Controller não inicializado.")
	end

	isStarted = true
	localPlayer.CameraMode = Enum.CameraMode.LockFirstPerson

	local blur = Instance.new("BlurEffect")
	blur.Name = "BloxWarsSuppressionBlur"
	blur.Size = 0
	blur.Enabled = false
	blur.Parent = Lighting
	suppressionBlur = blur
	trove:Add(blur)

	trove:Connect(remote.OnClientEvent, function(rawPayload: unknown)
		if type(rawPayload) ~= "table" then
			return
		end
		local payload = rawPayload :: { [string]: unknown }
		local intensity = payload["intensity"]
		if type(intensity) == "number" then
			suppressionIntensity = math.clamp(math.max(suppressionIntensity, intensity), 0, 1)
		end
	end)

	for _, attribute in ipairs({ "CursorUnlocked", "GadgetMenuOpen", "PlusMenuOpen" }) do
		trove:Connect(localPlayer:GetAttributeChangedSignal(attribute), updateMenuCamera)
	end
	local binding = "BloxWarsMenuCamera"
	RunService:BindToRenderStep(binding, Enum.RenderPriority.Camera.Value + 1, function(dt)
		updateMenuCamera()
		stepCamera(dt)
	end)
	trove:Add(function()
		RunService:UnbindFromRenderStep(binding)
		releaseMenuCamera()
	end)
end

function CameraRecoilController.Destroy()
	suppressionBlur = nil
	impactShakeIntensity = 0
	bobOffset = Vector3.zero
	movementHeight = 0
	movementPitch = 0
	movementRoll = 0
	lastUprightRight = Vector3.xAxis
	local character = localPlayer.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid then
		humanoid.CameraOffset = Vector3.zero
	end
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	localPlayer.CameraMode = Enum.CameraMode.Classic
	isStarted = false
	isInitialized = false
end

return table.freeze(CameraRecoilController)
