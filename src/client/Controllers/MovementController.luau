--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local Constants = require(Config:WaitForChild("Constants"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))

export type MovementState = "Idle" | "Run" | "Sprint" | "Slide" | "SlideCancel" | "Vault" | "DolphinDive"

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local BASE_WALK_SPEED = 16
local SPRINT_WALK_SPEED = 23
local DEFAULT_JUMP_POWER = 50
local EXHAUSTED_JUMP_POWER = 32
local SLIDE_DURATION_SECONDS = 0.55
local SLIDE_SPEED_NORMAL = 34
local SLIDE_SPEED_EXHAUSTED = SLIDE_SPEED_NORMAL * 0.4
local DIVE_DURATION_SECONDS = 0.65
local DIVE_RECOVERY_EXHAUSTED = 0.35
local DIVE_SPEED = 30
local VAULT_DURATION_SECONDS = 0.28
local VAULT_MAX_HEIGHT = 2.2
local VAULT_MIN_HEIGHT = 0.5
local LOCKOUT_DURATION = (Constants.STAMINA_EXHAUSTION_LOCKOUT_MIN + Constants.STAMINA_EXHAUSTION_LOCKOUT_MAX) * 0.5
local STAMINA_REGEN_PER_SEC = Constants.STAMINA_MAX / LOCKOUT_DURATION
local SYNC_INTERVAL_SECONDS = 1 / 15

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

local MovementController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local moveStateRemote: UnreliableRemoteEvent? = nil

local currentState: MovementState = "Idle"
local stamina = Constants.STAMINA_MAX
local isExhausted = false
local exhaustedUntil = 0
local lastAcrobaticTime = 0
local sprintHeld = false
local moveSpeedModifier = 1.0

local stateTimer = 0
local slideDirection = Vector3.zero
local diveDirection = Vector3.zero
local currentCamOffset = 0
local targetCamOffset = 0
local syncAccum = 0
local isInitialized = false
local isStarted = false

local function getCharacterParts(): (Model?, Humanoid?, BasePart?)
	local character = localPlayer.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or rootPart == nil or not rootPart:IsA("BasePart") then
		return character, humanoid, nil
	end
	return character, humanoid, rootPart
end

local function consumeStamina(cost: number)
	local now = os.clock()
	lastAcrobaticTime = now

	stamina = math.max(Constants.STAMINA_MIN, stamina - cost)
	if stamina <= 0 then
		isExhausted = true
		exhaustedUntil = now + LOCKOUT_DURATION
	end
end

local function tryVault(): boolean
	local character, humanoid, rootPart = getCharacterParts()
	if character == nil or humanoid == nil or rootPart == nil then
		return false
	end
	if humanoid.MoveDirection.Magnitude < 0.1 then
		return false
	end

	local forward = rootPart.CFrame.LookVector
	local params = RaycastUtil.CreateParams({ character }, Enum.RaycastFilterType.Exclude, true, nil)
	local lowOrigin = rootPart.Position - Vector3.new(0, 1.8, 0)
	local lowHit = RaycastUtil.CastFiltered(lowOrigin, forward * 3.8, params)
	if lowHit == nil then
		return false
	end

	local highOrigin = rootPart.Position + Vector3.new(0, VAULT_MAX_HEIGHT, 0)
	local highHit = RaycastUtil.CastFiltered(highOrigin, forward * 3.8, params)
	if highHit ~= nil then
		return false
	end

	local topProbeOrigin = lowHit.Position + forward * 0.8 + Vector3.new(0, VAULT_MAX_HEIGHT + 1.0, 0)
	local topHit = RaycastUtil.CastFiltered(topProbeOrigin, Vector3.new(0, -(VAULT_MAX_HEIGHT + 2.5), 0), params)
	if topHit == nil then
		return false
	end

	local heightDelta = topHit.Position.Y - (rootPart.Position.Y - 3.0)
	if heightDelta < VAULT_MIN_HEIGHT or heightDelta > VAULT_MAX_HEIGHT then
		return false
	end

	currentState = "Vault"
	stateTimer = VAULT_DURATION_SECONDS
	targetCamOffset = 0.25
	rootPart.AssemblyLinearVelocity =
		Vector3.new(forward.X * 20, math.clamp(22 + heightDelta * 6, 22, 34), forward.Z * 20)
	return true
end

local function startSlide()
	local _, humanoid, rootPart = getCharacterParts()
	if humanoid == nil or rootPart == nil or humanoid.FloorMaterial == Enum.Material.Air then
		return
	end
	if currentState == "Slide" or currentState == "DolphinDive" or currentState == "Vault" then
		return
	end

	local moveDir = humanoid.MoveDirection
	if moveDir.Magnitude < 0.1 then
		moveDir = rootPart.CFrame.LookVector
	end
	slideDirection = Vector3.new(moveDir.X, 0, moveDir.Z).Unit
	consumeStamina(Constants.STAMINA_COSTS.Slide)
	currentState = "Slide"
	stateTimer = SLIDE_DURATION_SECONDS
	targetCamOffset = -1.55
end

local function cancelSlide()
	if currentState ~= "Slide" then
		return
	end
	currentState = "SlideCancel"
	stateTimer = 0.12
	targetCamOffset = 0
end

local function startDolphinDive()
	local _, humanoid, rootPart = getCharacterParts()
	if humanoid == nil or rootPart == nil or humanoid.FloorMaterial == Enum.Material.Air then
		return
	end
	if currentState == "DolphinDive" or currentState == "Vault" then
		return
	end

	local moveDir = humanoid.MoveDirection
	if moveDir.Magnitude < 0.1 then
		moveDir = rootPart.CFrame.LookVector
	end
	diveDirection = Vector3.new(moveDir.X, 0, moveDir.Z).Unit
	local wasExhausted = isExhausted
	consumeStamina(Constants.STAMINA_COSTS.DolphinDive)
	currentState = "DolphinDive"
	stateTimer = DIVE_DURATION_SECONDS + (if wasExhausted then DIVE_RECOVERY_EXHAUSTED else 0)
	targetCamOffset = -2.0
	rootPart.AssemblyLinearVelocity = Vector3.new(diveDirection.X * DIVE_SPEED, 16, diveDirection.Z * DIVE_SPEED)
end

local function stepMovement(dt: number)
	local now = os.clock()
	local _, humanoid, rootPart = getCharacterParts()

	if isExhausted and now >= exhaustedUntil and stamina >= Constants.STAMINA_MAX * 0.99 then
		isExhausted = false
	end

	if currentState ~= "Slide" and currentState ~= "DolphinDive" then
		if now - lastAcrobaticTime >= 0.45 and stamina < Constants.STAMINA_MAX then
			stamina = math.min(Constants.STAMINA_MAX, stamina + STAMINA_REGEN_PER_SEC * dt)
			if stamina >= Constants.STAMINA_MAX then
				isExhausted = false
			end
		end
	end

	if humanoid ~= nil and rootPart ~= nil and humanoid.Health > 0 then
		humanoid.UseJumpPower = true
		humanoid.JumpPower = if isExhausted then EXHAUSTED_JUMP_POWER else DEFAULT_JUMP_POWER

		if currentState == "Slide" then
			stateTimer -= dt
			local slideSpeed = (if isExhausted then SLIDE_SPEED_EXHAUSTED else SLIDE_SPEED_NORMAL) * moveSpeedModifier
			local currentVel = rootPart.AssemblyLinearVelocity
			rootPart.AssemblyLinearVelocity =
				Vector3.new(slideDirection.X * slideSpeed, currentVel.Y, slideDirection.Z * slideSpeed)
			if stateTimer <= 0 then
				currentState = if sprintHeld then "Sprint" else "Run"
				targetCamOffset = 0
			end
		elseif currentState == "DolphinDive" or currentState == "Vault" then
			stateTimer -= dt
			if stateTimer <= 0 then
				currentState = if sprintHeld then "Sprint" else "Run"
				targetCamOffset = 0
			end
		elseif currentState == "SlideCancel" then
			stateTimer -= dt
			if stateTimer <= 0 then
				currentState = if sprintHeld and humanoid.MoveDirection.Magnitude > 0.1 then "Sprint" else "Idle"
				targetCamOffset = 0
			end
		else
			local moving = humanoid.MoveDirection.Magnitude > 0.1
			if moving and sprintHeld then
				currentState = "Sprint"
				humanoid.WalkSpeed = SPRINT_WALK_SPEED * moveSpeedModifier
			elseif moving then
				currentState = "Run"
				humanoid.WalkSpeed = BASE_WALK_SPEED * moveSpeedModifier
			else
				currentState = "Idle"
				humanoid.WalkSpeed = BASE_WALK_SPEED * moveSpeedModifier
			end
			targetCamOffset = 0
		end
	end

	local lerpAlpha = math.clamp(dt * 12, 0, 1)
	currentCamOffset += (targetCamOffset - currentCamOffset) * lerpAlpha

	syncAccum += dt
	if syncAccum >= SYNC_INTERVAL_SECONDS then
		syncAccum = 0
		local remote = moveStateRemote
		if remote ~= nil then
			local camera = workspace.CurrentCamera
			local lookPitch = if camera ~= nil then math.asin(math.clamp(camera.CFrame.LookVector.Y, -1, 1)) else 0
			remote:FireServer({
				stateEnum = currentState,
				staminaRatio = stamina / Constants.STAMINA_MAX,
				lookPitch = lookPitch,
			})
		end
	end
end

function MovementController.GetState(): MovementState
	return currentState
end

function MovementController.GetStaminaRatio(): number
	return stamina / Constants.STAMINA_MAX
end

function MovementController.IsExhausted(): boolean
	return isExhausted
end

function MovementController.GetCameraHeightOffset(): number
	return currentCamOffset
end

function MovementController.SetMoveSpeedModifier(mod: number)
	moveSpeedModifier = math.clamp(mod, 0.6, 1.25)
end

function MovementController.NotifyADSStarted()
	if currentState == "Slide" then
		cancelSlide()
	end
end

function MovementController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	moveStateRemote = Remotes.GetUnreliableRemoteEvent("Movement_StateSync")
	isInitialized = true
end

function MovementController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		MovementController.Init()
	end

	local trove = controllerTrove
	if trove == nil then
		error("[MovementController] Controller não inicializado.")
	end

	isStarted = true

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true then
			return
		end
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.LeftShift then
			sprintHeld = true
		elseif input.KeyCode == Enum.KeyCode.C or input.KeyCode == Enum.KeyCode.LeftControl then
			if currentState == "Sprint" then
				startSlide()
			end
		elseif input.KeyCode == Enum.KeyCode.Z then
			if currentState == "Sprint" then
				startDolphinDive()
			end
		elseif input.KeyCode == Enum.KeyCode.Space then
			if currentState == "Slide" then
				cancelSlide()
			elseif not tryVault() then
				consumeStamina(Constants.STAMINA_COSTS.Jump)
			end
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.LeftShift then
			sprintHeld = false
		end
	end)

	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		stepMovement(dtObj :: number)
	end)
end

function MovementController.Destroy()
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(MovementController)
