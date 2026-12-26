--!strict

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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

local HIPFIRE_FOV = 70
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

local isInitialized = false
local isStarted = false

local function stepCamera(dt: number)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end

	local adsRate = if currentADSTime > 0.02 then dt / currentADSTime else 1
	local targetADS = if isADS then 1 else 0
	if adsAlpha < targetADS then
		adsAlpha = math.min(targetADS, adsAlpha + adsRate)
	else
		adsAlpha = math.max(targetADS, adsAlpha - adsRate)
	end

	local adsFOV = OPTIC_TARGET_FOV[currentOpticId] or 54
	local suppressionFOVKick = suppressionIntensity * 2.5
	local targetFOV = HIPFIRE_FOV + (adsFOV - HIPFIRE_FOV) * adsAlpha - suppressionFOVKick
	camera.FieldOfView = camera.FieldOfView + (targetFOV - camera.FieldOfView) * math.clamp(dt * 18, 0, 1)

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
	if suppressionIntensity > 0.02 then
		suppressionShakeTime += dt * 16
		shakePitch = math.sin(suppressionShakeTime) * suppressionIntensity * 0.008
		shakeYaw = math.cos(suppressionShakeTime * 0.7) * suppressionIntensity * 0.008
	end

	local character = localPlayer.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil then
		local heightOffset = MovementController.GetCameraHeightOffset()
		humanoid.CameraOffset = Vector3.new(0, heightOffset, 0)
	end

	if math.abs(recoilPitch) > 0.0001 or math.abs(recoilYaw) > 0.0001 or suppressionIntensity > 0.02 then
		camera.CFrame = camera.CFrame
			* CFrame.Angles(recoilPitch * dt * 2.2 + shakePitch, recoilYaw * dt * 2.2 + shakeYaw, 0)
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

	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		stepCamera(dtObj :: number)
	end)
end

function CameraRecoilController.Destroy()
	suppressionBlur = nil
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
