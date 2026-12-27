--!strict

local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local WeaponsConfig = require(Config:WaitForChild("WeaponsConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))
local CameraRecoilController = require(script.Parent:WaitForChild("CameraRecoilController"))
local MovementController = require(script.Parent:WaitForChild("MovementController"))

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

export type ClientWeaponState = {
	SoldierClass: string,
	WeaponId: string,
	Equipped: {
		Optic: string,
		Muzzle: string,
		Underbarrel: string,
		MagAmmo: string,
	},
	PlusPresets: {
		Optic: { string },
		Muzzle: { string },
		Underbarrel: { string },
		MagAmmo: { string },
	},
	FinalADSTime: number,
	FinalMoveSpeedMod: number,
	FinalRecoilV: number,
	FinalRecoilH: number,
	FinalMuzzleVelocity: number,
	FinalMaxRange: number,
	FinalReloadTime: number,
	FinalMagazineSize: number,
	HasScopeGlint: boolean,
	IsSuppressed: boolean,
	AmmoInMag: number,
	ReserveAmmo: number,
	SwapLockUntil: number,
	IsReloading: boolean,
}

type StateListener = (state: ClientWeaponState) -> ()

local WEAPON_COLORS: { [string]: Color3 } = {
	["MP-5A"] = Color3.fromRGB(58, 62, 68),
	["M4A1"] = Color3.fromRGB(74, 72, 64),
	["M249 SAW"] = Color3.fromRGB(64, 76, 58),
	["M40A5"] = Color3.fromRGB(82, 84, 72),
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

local function spawnTracer(origin: Vector3, endPosition: Vector3, isSuppressed: boolean)
	local delta = endPosition - origin
	local length = math.min(delta.Magnitude, 600)
	if length <= 0.5 then
		return
	end

	local tracer = Instance.new("Part")
	tracer.Name = "BulletTracer"
	tracer.Anchored = true
	tracer.CanCollide = false
	tracer.CanQuery = false
	tracer.CanTouch = false
	tracer.CastShadow = false
	tracer.Material = Enum.Material.Neon
	tracer.Color = if isSuppressed then Color3.fromRGB(255, 224, 150) else Color3.fromRGB(255, 195, 75)
	tracer.Transparency = if isSuppressed then 0.5 else 0.15
	tracer.Size = Vector3.new(0.08, 0.08, length)
	tracer.CFrame = CFrame.lookAt(origin + delta.Unit * (length * 0.5), endPosition)
	tracer.Parent = workspace
	Debris:AddItem(tracer, 0.07)
end

local function createViewmodelPart(parent: Model, name: string, size: Vector3, color: Color3, offset: CFrame): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.Metal
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part:SetAttribute("BaseOffset", offset)
	part.Parent = parent
	return part
end

local WeaponClientController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local fireRemote: RemoteEvent? = nil
local hitClaimRemote: RemoteEvent? = nil
local plusSwapRemote: RemoteEvent? = nil

local currentState: ClientWeaponState? = nil
local listeners: { StateListener } = {}

local viewmodel: Model? = nil
local muzzlePoint: BasePart? = nil
local scopeGlintBillboard: BillboardGui? = nil

local fireHeld = false
local aimHeld = false
local lastShotTime = 0
local visualRecoilZ = 0
local visualRecoilPitch = 0
local isInitialized = false
local isStarted = false

local function notifyListeners()
	local state = currentState
	if state == nil then
		return
	end
	for _, listener in ipairs(listeners) do
		task.spawn(listener, state)
	end
end

local function rebuildViewmodel()
	if viewmodel ~= nil then
		viewmodel:Destroy()
		viewmodel = nil
		muzzlePoint = nil
		scopeGlintBillboard = nil
	end

	local camera = workspace.CurrentCamera
	local state = currentState
	if camera == nil or state == nil then
		return
	end

	local weaponColor = WEAPON_COLORS[state.WeaponId] or Color3.fromRGB(64, 64, 68)
	local barrelLength = if state.WeaponId == "M40A5"
		then 2.9
		elseif state.WeaponId == "M249 SAW" then 2.3
		elseif state.WeaponId == "MP-5A" then 1.25
		else 1.85

	local model = Instance.new("Model")
	model.Name = "FPSViewmodel"
	model.Parent = camera

	createViewmodelPart(model, "Receiver", Vector3.new(0.28, 0.32, 1.3), weaponColor, CFrame.new(0, 0, -0.4))
	createViewmodelPart(
		model,
		"Barrel",
		Vector3.new(0.11, 0.11, barrelLength),
		Color3.fromRGB(36, 38, 42),
		CFrame.new(0, 0.08, -(0.9 + barrelLength * 0.5))
	)
	local magSize = if state.WeaponId == "M249 SAW"
		then Vector3.new(0.38, 0.42, 0.48)
		else Vector3.new(0.16, 0.46, 0.24)
	createViewmodelPart(model, "Magazine", magSize, Color3.fromRGB(45, 45, 50), CFrame.new(0, -0.32, -0.55))

	local opticColor = if state.HasScopeGlint then Color3.fromRGB(28, 30, 34) else Color3.fromRGB(48, 52, 58)
	local opticSize = if state.HasScopeGlint then Vector3.new(0.22, 0.22, 0.95) else Vector3.new(0.18, 0.16, 0.35)
	createViewmodelPart(model, "Optic", opticSize, opticColor, CFrame.new(0, 0.26, -0.45))

	local muzzle = createViewmodelPart(
		model,
		"MuzzlePoint",
		Vector3.new(0.1, 0.1, 0.1),
		Color3.fromRGB(255, 255, 255),
		CFrame.new(0, 0.08, -(0.95 + barrelLength))
	)
	muzzle.Transparency = 1

	local glint = Instance.new("BillboardGui")
	glint.Name = "ScopeGlint"
	glint.Size = UDim2.fromOffset(48, 48)
	glint.AlwaysOnTop = false
	glint.Enabled = false
	glint.LightInfluence = 0
	glint.Parent = muzzle

	local flare = Instance.new("Frame")
	flare.Size = UDim2.fromScale(1, 1)
	flare.BackgroundColor3 = Color3.fromRGB(255, 250, 220)
	flare.BackgroundTransparency = 0.25
	flare.BorderSizePixel = 0
	flare.Parent = glint

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = flare

	viewmodel = model
	muzzlePoint = muzzle
	scopeGlintBillboard = glint
end

local function isPrimaryActive(): boolean
	local slot = localPlayer:GetAttribute("ActiveToolSlot")
	local inVehicle = localPlayer:GetAttribute("InVehicleControl") == true
	local allowsPrimaryInVehicle = localPlayer:GetAttribute("VehicleAllowsPrimaryWeapon") == true
	if inVehicle and not allowsPrimaryInVehicle then
		return false
	end
	if slot ~= nil and slot ~= "Primary" then
		return false
	end
	local character = localPlayer.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local seat = if humanoid then humanoid.SeatPart else nil
	local vehicle = if seat then seat:FindFirstAncestorOfClass("Model") else nil
	if vehicle ~= nil and vehicle:GetAttribute("VehicleId") ~= nil then
		return inVehicle and allowsPrimaryInVehicle
	end
	return true
end

local function fireSingleShot()
	if not isPrimaryActive() or CameraRecoilController.IsCursorUnlocked() then
		return
	end
	local state = currentState
	local camera = workspace.CurrentCamera
	local fRemote = fireRemote
	local hRemote = hitClaimRemote
	if state == nil or camera == nil or fRemote == nil or hRemote == nil then
		return
	end

	local now = os.clock()
	if now < state.SwapLockUntil or state.IsReloading or state.AmmoInMag <= 0 then
		return
	end

	local weapon = WeaponsConfig.Get(state.WeaponId)
	if weapon == nil then
		return
	end

	local minInterval = 60 / weapon.RPM
	if now - lastShotTime < minInterval then
		return
	end

	lastShotTime = now
	state.AmmoInMag = math.max(0, state.AmmoInMag - 1)
	visualRecoilZ = 0.16
	visualRecoilPitch = math.rad(math.clamp(state.FinalRecoilV * 4.5, 1.5, 8.0))
	CameraRecoilController.ApplyRecoil(state.FinalRecoilV, state.FinalRecoilH)
	notifyListeners()

	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector
	local shotId = HttpService:GenerateGUID(false)

	local ignoreList: { Instance } = {}
	if localPlayer.Character ~= nil then
		table.insert(ignoreList, localPlayer.Character)
	end
	if viewmodel ~= nil then
		table.insert(ignoreList, viewmodel)
	end

	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	local hitResult = RaycastUtil.CastFiltered(origin, direction * state.FinalMaxRange, params)
	local endPos = if hitResult ~= nil then hitResult.Position else (origin + direction * state.FinalMaxRange)
	local tracerOrigin = if muzzlePoint ~= nil then muzzlePoint.Position else origin
	spawnTracer(tracerOrigin, endPos, state.IsSuppressed)

	fRemote:FireServer({
		weaponId = state.WeaponId,
		origin = origin,
		direction = direction,
		timestamp = workspace:GetServerTimeNow(),
		shotId = shotId,
	})

	if hitResult ~= nil and hitResult.Instance:IsA("BasePart") then
		hRemote:FireServer({
			shotId = shotId,
			hitPart = hitResult.Instance,
			hitPosition = hitResult.Position,
			targetEntityId = hitResult.Instance:GetFullName(),
		})
	end

	if weapon.FireMode ~= "Auto" then
		fireHeld = false
	end
end

local function stepViewmodel(dt: number)
	local state = currentState
	local camera = workspace.CurrentCamera
	if state == nil or camera == nil then
		return
	end

	local menuOpen = CameraRecoilController.IsCursorUnlocked()
	local primaryActive = isPrimaryActive()
	if not primaryActive or menuOpen then
		fireHeld = false
		aimHeld = false
	end
	local isSwapping = os.clock() < state.SwapLockUntil
	local shouldADS = aimHeld and primaryActive and not menuOpen and not isSwapping and not state.IsReloading
	CameraRecoilController.SetADS(shouldADS, state.FinalADSTime, state.Equipped.Optic)

	local glint = scopeGlintBillboard
	if glint ~= nil then
		local glintActive = state.HasScopeGlint and shouldADS
		glint.Enabled = glintActive
		localPlayer:SetAttribute("ScopeGlintActive", glintActive)
	end

	if fireHeld and primaryActive and not menuOpen and not isSwapping and not state.IsReloading then
		local weapon = WeaponsConfig.Get(state.WeaponId)
		if weapon ~= nil and weapon.FireMode == "Auto" then
			fireSingleShot()
		end
	end

	local model = viewmodel
	if model == nil then
		return
	end

	for _, child in ipairs(model:GetChildren()) do
		if child:IsA("BasePart") and child.Name ~= "MuzzlePoint" then
			child.Transparency = if primaryActive then 0 else 1
		end
	end
	if not primaryActive then
		return
	end

	visualRecoilZ += (0 - visualRecoilZ) * math.clamp(dt * 18, 0, 1)
	visualRecoilPitch += (0 - visualRecoilPitch) * math.clamp(dt * 16, 0, 1)

	local adsAlpha = CameraRecoilController.GetADSAlpha()
	local hipOffset = CFrame.new(0.72, -0.64, -0.42)
	local adsOffset = CFrame.new(0, -0.22, -0.18)
	local swapDrop = if isSwapping then -0.55 else 0
	local reloadDrop = if state.IsReloading then -0.48 else 0
	local reloadRoll = if state.IsReloading then math.rad(-28) else 0
	local reloadPitch = if state.IsReloading then math.rad(16) else 0

	local baseCFrame = camera.CFrame
		* hipOffset:Lerp(adsOffset, adsAlpha)
		* CFrame.new(0, swapDrop + reloadDrop, visualRecoilZ)
		* CFrame.Angles(visualRecoilPitch + reloadPitch, 0, reloadRoll)

	for _, child in ipairs(model:GetChildren()) do
		if child:IsA("BasePart") then
			local offset = child:GetAttribute("BaseOffset")
			if typeof(offset) == "CFrame" then
				child.CFrame = baseCFrame * offset
			end
		end
	end
end

local function handleLoadoutMessage(rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local kind = payload["kind"]
	if kind == "AmmoSync" then
		local state = currentState
		if state == nil then
			return
		end
		if type(payload["ammoInMag"]) == "number" then
			state.AmmoInMag = payload["ammoInMag"] :: number
		end
		if type(payload["reserveAmmo"]) == "number" then
			state.ReserveAmmo = payload["reserveAmmo"] :: number
		end
		if type(payload["isReloading"]) == "boolean" then
			state.IsReloading = payload["isReloading"] :: boolean
		end
		notifyListeners()
		return
	end

	if kind ~= "LoadoutSync" then
		return
	end

	local equippedRaw = payload["equipped"] :: { [string]: unknown }
	local presetsRaw = payload["plusPresets"] :: { [string]: unknown }
	local lockRemaining = if type(payload["swapLockRemaining"]) == "number"
		then payload["swapLockRemaining"] :: number
		else 0

	local previousWeaponId = if currentState ~= nil then currentState.WeaponId else nil
	local previousGlint = if currentState ~= nil then currentState.HasScopeGlint else nil

	currentState = {
		SoldierClass = payload["soldierClass"] :: string,
		WeaponId = payload["weaponId"] :: string,
		Equipped = {
			Optic = equippedRaw["Optic"] :: string,
			Muzzle = equippedRaw["Muzzle"] :: string,
			Underbarrel = equippedRaw["Underbarrel"] :: string,
			MagAmmo = equippedRaw["MagAmmo"] :: string,
		},
		PlusPresets = {
			Optic = presetsRaw["Optic"] :: { string },
			Muzzle = presetsRaw["Muzzle"] :: { string },
			Underbarrel = presetsRaw["Underbarrel"] :: { string },
			MagAmmo = presetsRaw["MagAmmo"] :: { string },
		},
		FinalADSTime = payload["finalADSTime"] :: number,
		FinalMoveSpeedMod = payload["finalMoveSpeedMod"] :: number,
		FinalRecoilV = payload["finalRecoilV"] :: number,
		FinalRecoilH = payload["finalRecoilH"] :: number,
		FinalMuzzleVelocity = payload["finalMuzzleVelocity"] :: number,
		FinalMaxRange = payload["finalMaxRange"] :: number,
		FinalReloadTime = payload["finalReloadTime"] :: number,
		FinalMagazineSize = payload["finalMagazineSize"] :: number,
		HasScopeGlint = payload["hasScopeGlint"] == true,
		IsSuppressed = payload["isSuppressed"] == true,
		AmmoInMag = payload["ammoInMag"] :: number,
		ReserveAmmo = payload["reserveAmmo"] :: number,
		SwapLockUntil = os.clock() + lockRemaining,
		IsReloading = payload["isReloading"] == true,
	}

	MovementController.SetMoveSpeedModifier(currentState.FinalMoveSpeedMod)
	if previousWeaponId ~= currentState.WeaponId or previousGlint ~= currentState.HasScopeGlint then
		rebuildViewmodel()
	end
	notifyListeners()
end

function WeaponClientController.GetState(): ClientWeaponState?
	return currentState
end

function WeaponClientController.RequestPilotWeapon(weaponId: string)
	localPlayer:SetAttribute("ActiveToolSlot", "Primary")
	if plusSwapRemote ~= nil then
		plusSwapRemote:FireServer({
			axis = "PilotWeapon",
			attachmentId = weaponId,
		})
	end
end

function WeaponClientController.RequestPlusSwap(axis: string, attachmentId: string)
	if plusSwapRemote ~= nil then
		plusSwapRemote:FireServer({
			axis = axis,
			attachmentId = attachmentId,
		})
	end
end

function WeaponClientController.RequestReload()
	if plusSwapRemote ~= nil then
		plusSwapRemote:FireServer({
			axis = "Reload",
			attachmentId = "",
		})
	end
end

function WeaponClientController.SubscribeStateChanged(listener: StateListener): () -> ()
	table.insert(listeners, listener)
	if currentState ~= nil then
		task.spawn(listener, currentState)
	end
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function WeaponClientController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	fireRemote = Remotes.GetRemoteEvent("Combat_Fire")
	hitClaimRemote = Remotes.GetRemoteEvent("Combat_HitClaim")
	plusSwapRemote = Remotes.GetRemoteEvent("Loadout_PlusSwap")
	isInitialized = true
end

function WeaponClientController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		WeaponClientController.Init()
	end

	local trove = controllerTrove
	local fRemote = fireRemote
	local pRemote = plusSwapRemote
	if trove == nil or fRemote == nil or pRemote == nil then
		error("[WeaponClientController] Controller não inicializado.")
	end

	isStarted = true

	trove:Connect(pRemote.OnClientEvent, function(rawPayload: unknown)
		handleLoadoutMessage(rawPayload)
	end)

	trove:Connect(fRemote.OnClientEvent, function(rawPayload: unknown)
		if type(rawPayload) ~= "table" then
			return
		end
		local payload = rawPayload :: { [string]: unknown }
		if payload["shooterUserId"] == localPlayer.UserId then
			return
		end
		local origin = payload["origin"]
		local endPos = payload["endPosition"]
		if typeof(origin) == "Vector3" and typeof(endPos) == "Vector3" then
			spawnTracer(origin, endPos, payload["isSuppressed"] == true)
		end
	end)

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true then
			return
		end
		if CameraRecoilController.IsCursorUnlocked() or not isPrimaryActive() then
			return
		end
		local input = inputObj :: InputObject
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			fireHeld = true
			fireSingleShot()
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			aimHeld = true
		elseif input.KeyCode == Enum.KeyCode.R then
			WeaponClientController.RequestReload()
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			fireHeld = false
		elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
			aimHeld = false
		end
	end)

	local function cancelInputState()
		fireHeld = false
		aimHeld = false
		CameraRecoilController.SetADS(false)
	end

	for _, attrName in ipairs({ "CursorUnlocked", "PlusMenuOpen", "GadgetMenuOpen" }) do
		trove:Connect(localPlayer:GetAttributeChangedSignal(attrName), function()
			if CameraRecoilController.IsCursorUnlocked() then
				cancelInputState()
			end
		end)
	end

	trove:Connect(UserInputService.WindowFocusReleased, function()
		cancelInputState()
	end)

	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		stepViewmodel(dtObj :: number)
	end)

	pRemote:FireServer({ axis = "Sync", attachmentId = "" })
end

function WeaponClientController.Destroy()
	table.clear(listeners)
	if viewmodel ~= nil then
		viewmodel:Destroy()
		viewmodel = nil
	end
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(WeaponClientController)
