--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local Constants = require(Config:WaitForChild("Constants"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))

export type MovementState =
	"Idle"
	| "Run"
	| "Sprint"
	| "Slide"
	| "SlideCancel"
	| "Vault"
	| "DolphinDive"
	| "ProneLanding"
	| "Parachute"
	| "Wingsuit"
	| "LandingRoll"
	| "ZipHook"
	| "Zipline"

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local WALK_SPEED = Constants.WALK_SPEED
local SPRINT_SPEED = Constants.SPRINT_SPEED
local TAC_SPRINT_SPEED = Constants.TAC_SPRINT_SPEED
local TAC_SPRINT_DELAY_SECONDS = 0.85
local MIN_SPRINT_SPEED = 22

local DEFAULT_JUMP_POWER = 52
local EXHAUSTED_JUMP_POWER = 34

local SLIDE_DURATION_SECONDS = 0.65
local SLIDE_BURST_SPEED = Constants.SLIDE_BURST_SPEED
local SLIDE_END_SPEED = 18
local SLIDE_EXHAUSTED_FACTOR = 0.4
local SLIDE_CANCEL_BUFFER_SECONDS = 0.08
local SLIDE_CANCEL_JUMP_MOMENTUM = 24
local SLIDE_CAM_OFFSET = -2.2
local SLIDE_CAM_ROLL_RAD = math.rad(3.5)
local STRAFE_CAM_ROLL_RAD = math.rad(1.2)
local SLIDE_LINEAR_MAX_FORCE = 120000

local DIVE_HOLD_THRESHOLD_SECONDS = 0.22
local DIVE_HORIZONTAL_SPEED = 38
local DIVE_VERTICAL_IMPULSE = 20
local DIVE_GRAVITY = 85
local DIVE_LIFT_SECONDS = 0.42
local PRONE_DRAG_SECONDS = 0.45
local DIVE_CAM_OFFSET = -3.1
local DIVE_CAM_ROLL_RAD = math.rad(2.2)

local VAULT_DURATION_SECONDS = 0.28
local VAULT_MAX_HEIGHT = 2.2
local VAULT_MIN_HEIGHT = 0.5

local STAMINA_COST_SLIDE = 32
local STAMINA_COST_JUMP = 28
local STAMINA_COST_DIVE = 40
local LOCKOUT_DURATION = Constants.STAMINA_EXHAUSTION_LOCKOUT_MIN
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
local sprintElapsed = 0
local moveSpeedModifier = 1.0

local crouchHoldActive = false
local crouchHoldStart = 0

local slideElapsed = 0
local slideRemaining = 0
local slideDirection = Vector3.zero
local slideRollSign = 1
local slideVelocity: LinearVelocity? = nil
local slideAttachment: Attachment? = nil

local diveElapsed = 0
local diveScope: TroveLike? = nil
local diveLift: VectorForce? = nil
local diveDrive: LinearVelocity? = nil
local diveImpactPending = false
local diveStandRequested = false
local diveHasLeftGround = false
local diveDirection = Vector3.zero

local vaultRemaining = 0
local slideCancelRemaining = 0

local currentCamOffset = 0
local targetCamOffset = 0
local currentCamRoll = 0
local targetCamRoll = 0
local currentHorizontalSpeed = 0
local syncAccum = 0
local isInitialized = false
local isStarted = false
local fallPeak: number? = nil
local rollRemaining = 0

local savedToolSlot: unknown = nil
local flightBlocked = false
local wind: Sound? = nil
type PoseJoint = Motor6D | AnimationConstraint
local motors: { [string]: PoseJoint } = {}
local transforms: { [PoseJoint]: CFrame } = {}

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

local function getHorizontalDirection(humanoid: Humanoid, rootPart: BasePart): Vector3
	local moveDir = humanoid.MoveDirection
	local flatMove = Vector3.new(moveDir.X, 0, moveDir.Z)
	if flatMove.Magnitude > 0.05 then
		return flatMove.Unit
	end

	local camera = workspace.CurrentCamera
	if camera ~= nil then
		local camLook = camera.CFrame.LookVector
		local flatCam = Vector3.new(camLook.X, 0, camLook.Z)
		if flatCam.Magnitude > 0.05 then
			return flatCam.Unit
		end
	end

	local rootLook = rootPart.CFrame.LookVector
	local flatRoot = Vector3.new(rootLook.X, 0, rootLook.Z)
	if flatRoot.Magnitude > 0.05 then
		return flatRoot.Unit
	end

	return Vector3.new(0, 0, -1)
end

local function computeSprintSpeed(): number
	local baseSprint = if sprintElapsed >= TAC_SPRINT_DELAY_SECONDS then TAC_SPRINT_SPEED else SPRINT_SPEED
	return math.max(MIN_SPRINT_SPEED, baseSprint * moveSpeedModifier)
end

local function clearSlideConstraint()
	if slideVelocity ~= nil then
		slideVelocity:Destroy()
		slideVelocity = nil
	end
	if slideAttachment ~= nil then
		slideAttachment:Destroy()
		slideAttachment = nil
	end
end

local function ensureSlideConstraint(rootPart: BasePart): LinearVelocity
	clearSlideConstraint()

	local attachment = Instance.new("Attachment")
	attachment.Name = "BloxWarsSlideAttachment"
	attachment.Parent = rootPart

	local linearVel = Instance.new("LinearVelocity")
	linearVel.Name = "BloxWarsSlideVelocity"
	linearVel.Attachment0 = attachment
	linearVel.RelativeTo = Enum.ActuatorRelativeTo.World
	linearVel.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	linearVel.PrimaryTangentAxis = Vector3.new(1, 0, 0)
	linearVel.SecondaryTangentAxis = Vector3.new(0, 0, 1)
	linearVel.MaxForce = SLIDE_LINEAR_MAX_FORCE
	linearVel.PlaneVelocity = Vector2.zero
	linearVel.Parent = rootPart

	slideAttachment = attachment
	slideVelocity = linearVel
	return linearVel
end

local function consumeStamina(cost: number)
	local now = os.clock()
	if now - lastAcrobaticTime > Constants.STAMINA_COMBO_WINDOW_SECONDS then
		stamina = math.min(Constants.STAMINA_MAX, stamina + 20)
	end
	lastAcrobaticTime = now

	stamina = math.max(Constants.STAMINA_MIN, stamina - cost)
	if stamina <= 0 then
		isExhausted = true
		exhaustedUntil = now + LOCKOUT_DURATION
	end
end

local function canTriggerFastManeuver(humanoid: Humanoid, rootPart: BasePart): boolean
	if currentState == "Sprint" or sprintHeld then
		return true
	end
	local vel = rootPart.AssemblyLinearVelocity
	local flatSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
	return flatSpeed >= WALK_SPEED * 0.85 or humanoid.MoveDirection.Magnitude > 0.1
end

local function tryVault(): boolean
	local character, humanoid, rootPart = getCharacterParts()
	if character == nil or humanoid == nil or rootPart == nil then
		return false
	end
	if humanoid.MoveDirection.Magnitude < 0.1 then
		return false
	end

	local forward = getHorizontalDirection(humanoid, rootPart)
	local params = RaycastUtil.CreateParams({ character }, Enum.RaycastFilterType.Exclude, true, nil)
	local lowOrigin = rootPart.Position - Vector3.new(0, 1.8, 0)
	local lowHit = RaycastUtil.CastFiltered(lowOrigin, forward * 4.0, params)
	if lowHit == nil then
		return false
	end

	local highOrigin = rootPart.Position + Vector3.new(0, VAULT_MAX_HEIGHT, 0)
	local highHit = RaycastUtil.CastFiltered(highOrigin, forward * 4.0, params)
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

	clearSlideConstraint()
	currentState = "Vault"
	vaultRemaining = VAULT_DURATION_SECONDS
	targetCamOffset = 0.25
	targetCamRoll = 0
	rootPart.AssemblyLinearVelocity =
		Vector3.new(forward.X * 24, math.clamp(24 + heightDelta * 6, 24, 36), forward.Z * 24)
	return true
end

local function startSlide()
	local _, humanoid, rootPart = getCharacterParts()
	if humanoid == nil or rootPart == nil or humanoid.Health <= 0 then
		return
	end
	if humanoid.FloorMaterial == Enum.Material.Air then
		return
	end
	if currentState == "Slide" or currentState == "DolphinDive" or currentState == "Vault" then
		return
	end
	if not canTriggerFastManeuver(humanoid, rootPart) then
		return
	end

	slideDirection = getHorizontalDirection(humanoid, rootPart)

	local camera = workspace.CurrentCamera
	if camera ~= nil then
		local rightDot = camera.CFrame.RightVector:Dot(slideDirection)
		slideRollSign = if rightDot >= 0 then -1 else 1
	else
		slideRollSign = 1
	end

	consumeStamina(STAMINA_COST_SLIDE)
	currentState = "Slide"
	slideElapsed = 0
	slideRemaining = SLIDE_DURATION_SECONDS
	targetCamOffset = SLIDE_CAM_OFFSET
	targetCamRoll = SLIDE_CAM_ROLL_RAD * slideRollSign

	local burstSpeed = SLIDE_BURST_SPEED * moveSpeedModifier
	if isExhausted then
		burstSpeed *= SLIDE_EXHAUSTED_FACTOR
	end

	local constraint = ensureSlideConstraint(rootPart)
	constraint.PlaneVelocity = Vector2.new(slideDirection.X * burstSpeed, slideDirection.Z * burstSpeed)
	local curVel = rootPart.AssemblyLinearVelocity
	rootPart.AssemblyLinearVelocity =
		Vector3.new(slideDirection.X * burstSpeed, curVel.Y, slideDirection.Z * burstSpeed)
end

local function performSlideCancel(mode: "Sprint" | "Jump" | "ADS")
	if currentState ~= "Slide" or slideElapsed < SLIDE_CANCEL_BUFFER_SECONDS then
		return
	end

	local _, humanoid, rootPart = getCharacterParts()
	clearSlideConstraint()
	crouchHoldActive = false
	targetCamOffset = 0
	targetCamRoll = 0
	currentCamOffset = 0
	currentCamRoll = 0

	if mode == "Sprint" then
		sprintHeld = true
		currentState = "Sprint"
		slideCancelRemaining = 0
		if humanoid ~= nil and rootPart ~= nil then
			local sprintSpd = computeSprintSpeed()
			humanoid.WalkSpeed = sprintSpd
			local curVel = rootPart.AssemblyLinearVelocity
			rootPart.AssemblyLinearVelocity =
				Vector3.new(slideDirection.X * sprintSpd, curVel.Y, slideDirection.Z * sprintSpd)
		end
	elseif mode == "Jump" then
		currentState = "SlideCancel"
		slideCancelRemaining = 0.1
		if humanoid ~= nil and rootPart ~= nil then
			local jumpPower = if isExhausted then EXHAUSTED_JUMP_POWER else DEFAULT_JUMP_POWER
			humanoid.UseJumpPower = true
			humanoid.JumpPower = jumpPower
			humanoid.WalkSpeed = computeSprintSpeed()
			humanoid:ChangeState(Enum.HumanoidStateType.Freefall)
			humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
			rootPart.AssemblyLinearVelocity = Vector3.new(
				slideDirection.X * SLIDE_CANCEL_JUMP_MOMENTUM,
				jumpPower,
				slideDirection.Z * SLIDE_CANCEL_JUMP_MOMENTUM
			)
		end
	else
		currentState = "SlideCancel"
		slideCancelRemaining = 0.06
		if humanoid ~= nil then
			humanoid.WalkSpeed = WALK_SPEED * moveSpeedModifier
		end
	end
end

local function endDive()
	if diveScope then
		diveScope:Destroy()
		diveScope = nil
	end
	diveLift = nil
	diveDrive = nil
	diveStandRequested = false
end

local function startDolphinDive()
	local _, humanoid, root = getCharacterParts()
	if humanoid == nil or root == nil or humanoid.Health <= 0 or humanoid.MoveDirection.Magnitude <= 0.05 then
		return
	end
	if
		currentState == "DolphinDive"
		or currentState == "ProneLanding"
		or currentState == "Vault"
		or humanoid.FloorMaterial == Enum.Material.Air
	then
		return
	end

	clearSlideConstraint()
	endDive()
	crouchHoldActive = false
	diveDirection = getHorizontalDirection(humanoid, root)
	consumeStamina(STAMINA_COST_DIVE)

	currentState = "DolphinDive"
	diveElapsed = 0
	diveHasLeftGround = false
	targetCamOffset = -0.8
	local camera = workspace.CurrentCamera
	targetCamRoll = if camera and camera.CFrame.RightVector:Dot(diveDirection) >= 0
		then -DIVE_CAM_ROLL_RAD
		else DIVE_CAM_ROLL_RAD

	local trove = newTrove()
	diveScope = trove
	local autoRotate = humanoid.AutoRotate
	local jumpingEnabled = humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping)
	trove:Add(function()
		if humanoid.Parent then
			humanoid.AutoRotate = autoRotate
			humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, jumpingEnabled)
		end
	end)
	humanoid.AutoRotate = false
	humanoid.WalkSpeed = 0
	local attachment = trove:Add(Instance.new("Attachment"))
	attachment.Parent = root
	local lift = trove:Add(Instance.new("VectorForce"))
	lift.Attachment0 = attachment
	lift.RelativeTo = Enum.ActuatorRelativeTo.World
	lift.ApplyAtCenterOfMass = true
	lift.Force = Vector3.yAxis * root.AssemblyMass * math.max(0, workspace.Gravity - DIVE_GRAVITY)
	lift.Parent = root
	diveLift = lift
	local drive = trove:Add(Instance.new("LinearVelocity"))
	drive.Attachment0 = attachment
	drive.RelativeTo = Enum.ActuatorRelativeTo.World
	drive.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
	drive.PrimaryTangentAxis = Vector3.xAxis
	drive.SecondaryTangentAxis = Vector3.zAxis
	drive.PlaneVelocity = Vector2.new(diveDirection.X, diveDirection.Z) * DIVE_HORIZONTAL_SPEED
	drive.MaxForce = root.AssemblyMass * 160
	drive.Parent = root
	diveDrive = drive

	root.CFrame = CFrame.lookAlong(root.Position, diveDirection)
	humanoid:ChangeState(Enum.HumanoidStateType.Freefall)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	root.AssemblyLinearVelocity = diveDirection * DIVE_HORIZONTAL_SPEED + Vector3.yAxis * DIVE_VERTICAL_IMPULSE
end

local function stepMovement(dt: number)
	local now = os.clock()
	local _, humanoid, rootPart = getCharacterParts()

	if
		crouchHoldActive
		and (localPlayer:GetAttribute("CursorUnlocked") == true or localPlayer:GetAttribute("PlusMenuOpen") == true)
	then
		crouchHoldActive = false
	end
	if crouchHoldActive then
		if now - crouchHoldStart >= DIVE_HOLD_THRESHOLD_SECONDS then
			crouchHoldActive = false
			if humanoid ~= nil and rootPart ~= nil and canTriggerFastManeuver(humanoid, rootPart) then
				startDolphinDive()
			else
				startSlide()
			end
		end
	end

	if isExhausted and now >= exhaustedUntil and stamina >= Constants.STAMINA_MAX * 0.99 then
		isExhausted = false
	end

	-- Sprint e Tac-Sprint NUNCA drenam stamina
	if currentState ~= "Slide" and currentState ~= "DolphinDive" and currentState ~= "ProneLanding" then
		if now - lastAcrobaticTime >= 0.35 and stamina < Constants.STAMINA_MAX then
			stamina = math.min(Constants.STAMINA_MAX, stamina + STAMINA_REGEN_PER_SEC * dt)
			if stamina >= Constants.STAMINA_MAX then
				isExhausted = false
			end
		end
	end

	if humanoid ~= nil and rootPart ~= nil and humanoid.Health > 0 then
		humanoid.UseJumpPower = true
		humanoid.JumpPower = if isExhausted then EXHAUSTED_JUMP_POWER else DEFAULT_JUMP_POWER

		local flatVel = rootPart.AssemblyLinearVelocity
		currentHorizontalSpeed = Vector3.new(flatVel.X, 0, flatVel.Z).Magnitude

		if
			currentState == "Parachute"
			or currentState == "Wingsuit"
			or currentState == "LandingRoll"
			or currentState == "ZipHook"
			or currentState == "Zipline"
		then
			targetCamOffset = 0
			targetCamRoll = 0
			if currentState == "LandingRoll" then
				humanoid.WalkSpeed = WALK_SPEED * 0.55
			end
		elseif currentState == "Slide" then
			slideElapsed += dt
			slideRemaining -= dt
			sprintElapsed = 0

			local progress = math.clamp(slideElapsed / SLIDE_DURATION_SECONDS, 0, 1)
			local eased = 1 - ((1 - progress) ^ 2)
			local startSpeed = SLIDE_BURST_SPEED * moveSpeedModifier
			if isExhausted then
				startSpeed *= SLIDE_EXHAUSTED_FACTOR
			end
			local slideSpeed = startSpeed + (SLIDE_END_SPEED - startSpeed) * eased

			if slideVelocity ~= nil then
				slideVelocity.PlaneVelocity = Vector2.new(slideDirection.X * slideSpeed, slideDirection.Z * slideSpeed)
			else
				local curVel = rootPart.AssemblyLinearVelocity
				rootPart.AssemblyLinearVelocity =
					Vector3.new(slideDirection.X * slideSpeed, curVel.Y, slideDirection.Z * slideSpeed)
			end

			targetCamOffset = SLIDE_CAM_OFFSET
			targetCamRoll = SLIDE_CAM_ROLL_RAD * slideRollSign

			if slideRemaining <= 0 then
				clearSlideConstraint()
				targetCamOffset = 0
				targetCamRoll = 0
				currentState = if sprintHeld then "Sprint" else "Run"
			end
		elseif currentState == "DolphinDive" then
			diveElapsed += dt
			sprintElapsed = 0
			if diveElapsed >= DIVE_LIFT_SECONDS then
				if diveLift then
					diveLift.Enabled = false
				end
				if diveDrive then
					diveDrive.Enabled = false
				end
			end
			if humanoid.FloorMaterial == Enum.Material.Air then
				diveHasLeftGround = true
			elseif (diveHasLeftGround and flatVel.Y <= 0) or diveElapsed >= 0.28 then
				if diveLift then
					diveLift.Enabled = false
				end
				if diveDrive then
					diveDrive.Enabled = false
				end
				currentState = "ProneLanding"
				diveElapsed = 0
				diveImpactPending = true
				targetCamOffset = DIVE_CAM_OFFSET
				targetCamRoll = 0
			end
		elseif currentState == "ProneLanding" then
			diveElapsed += dt
			local remaining = 1 - math.clamp(diveElapsed / PRONE_DRAG_SECONDS, 0, 1)
			rootPart.AssemblyLinearVelocity = diveDirection * (18 * remaining * remaining) + Vector3.yAxis * flatVel.Y
			local camera = workspace.CurrentCamera
			if camera then
				local look = camera.CFrame.LookVector
				local flatLook = Vector3.new(look.X, 0, look.Z)
				if flatLook.Magnitude > 0.05 then
					rootPart.CFrame = CFrame.lookAlong(rootPart.Position, flatLook.Unit)
				end
			end
			if (diveStandRequested and remaining <= 0) or humanoid.FloorMaterial == Enum.Material.Air then
				endDive()
				targetCamOffset = 0
				currentState = "Run"
			end
		elseif currentState == "Vault" then
			vaultRemaining -= dt
			if vaultRemaining <= 0 then
				targetCamOffset = 0
				targetCamRoll = 0
				currentState = if sprintHeld then "Sprint" else "Run"
			end
		elseif currentState == "SlideCancel" then
			slideCancelRemaining -= dt
			if slideCancelRemaining <= 0 then
				targetCamOffset = 0
				targetCamRoll = 0
				currentState = if sprintHeld and humanoid.MoveDirection.Magnitude > 0.1 then "Sprint" else "Run"
			end
		else
			local moving = humanoid.MoveDirection.Magnitude > 0.1
			if moving and sprintHeld then
				sprintElapsed += dt
				currentState = "Sprint"
				humanoid.WalkSpeed = computeSprintSpeed()
			elseif moving then
				sprintElapsed = 0
				currentState = "Run"
				humanoid.WalkSpeed = WALK_SPEED * moveSpeedModifier
			else
				sprintElapsed = 0
				currentState = "Idle"
				humanoid.WalkSpeed = WALK_SPEED * moveSpeedModifier
			end

			targetCamOffset = 0
			local camera = workspace.CurrentCamera
			if moving and camera ~= nil then
				local strafeDot = camera.CFrame.RightVector:Dot(humanoid.MoveDirection)
				targetCamRoll = -strafeDot * STRAFE_CAM_ROLL_RAD
			else
				targetCamRoll = 0
			end
		end
	else
		clearSlideConstraint()
		endDive()
		if currentState == "DolphinDive" or currentState == "ProneLanding" then
			currentState = "Idle"
		end
		currentHorizontalSpeed = 0
		targetCamOffset = 0
		targetCamRoll = 0
	end

	local offsetAlpha = math.clamp(dt * 15, 0, 1)
	currentCamOffset += (targetCamOffset - currentCamOffset) * offsetAlpha

	local rollAlpha = math.clamp(dt * 12, 0, 1)
	currentCamRoll += (targetCamRoll - currentCamRoll) * rollAlpha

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

local poseOffsets: { [string]: CFrame } = {}

local function restoreFlight()
	if flightBlocked then
		if localPlayer:GetAttribute("ActiveToolSlot") == "Wingsuit" then
			localPlayer:SetAttribute("ActiveToolSlot", savedToolSlot)
		end
		flightBlocked = false
		savedToolSlot = nil
	end
	if wind and wind.IsPlaying then
		wind:Stop()
	end
end

local function restoreTransforms()
	for motor, transform in pairs(transforms) do
		if motor.Parent then
			motor.Transform = transform
		end
	end
	table.clear(transforms)
end

local function cacheMotors(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 5)
	if character ~= localPlayer.Character or not isStarted then
		return
	end
	restoreTransforms()
	table.clear(motors)
	table.clear(poseOffsets)
	if not humanoid or not humanoid:IsA("Humanoid") or humanoid.RigType ~= Enum.HumanoidRigType.R15 then
		return
	end
	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:IsA("Motor6D") or descendant:IsA("AnimationConstraint") then
			motors[descendant.Name] = descendant :: PoseJoint
		end
	end
	local root = character:WaitForChild("HumanoidRootPart", 5)
	if root and root:IsA("BasePart") and character == localPlayer.Character then
		if wind then
			wind:Destroy()
		end
		local sound = Instance.new("Sound")
		sound.Name = "WingsuitWind"
		sound.SoundId = "rbxasset://sounds/action_falling.mp3"
		sound.Looped = true
		sound.Volume = 0.3
		sound.RollOffMaxDistance = 45
		sound.Parent = root
		wind = sound
	end
end

local function applyPose(dt: number)
	local angles: { [string]: Vector3 } = {}
	local rad = math.rad
	if currentState == "Slide" then
		angles = {
			Root = Vector3.new(rad(28), 0, 0),
			Waist = Vector3.new(rad(-20), 0, 0),
			LeftHip = Vector3.new(rad(-55), 0, 0),
			RightHip = Vector3.new(rad(-85), 0, 0),
			LeftKnee = Vector3.new(rad(75), 0, 0),
			RightKnee = Vector3.new(rad(8), 0, 0),
		}
	elseif currentState == "DolphinDive" or currentState == "ProneLanding" then
		angles = {
			Root = Vector3.new(rad(-85), 0, 0),
			Waist = Vector3.new(0, 0, 0),
			LeftShoulder = Vector3.new(rad(145), 0, rad(-10)),
			RightShoulder = Vector3.new(rad(145), 0, rad(10)),
			LeftElbow = Vector3.new(rad(20), 0, 0),
			RightElbow = Vector3.new(rad(20), 0, 0),
			LeftHip = Vector3.zero,
			RightHip = Vector3.zero,
			LeftKnee = Vector3.zero,
			RightKnee = Vector3.zero,
		}
	elseif currentState == "Vault" then
		angles = {
			Root = Vector3.new(rad(-20), 0, 0),
			Waist = Vector3.new(rad(-25), 0, 0),
			LeftShoulder = Vector3.new(rad(45), 0, 0),
			RightShoulder = Vector3.new(rad(45), 0, 0),
			LeftHip = Vector3.new(rad(-40), 0, 0),
			RightHip = Vector3.new(rad(-40), 0, 0),
		}
	elseif currentState == "Wingsuit" then
		angles = {
			Root = Vector3.new(rad(-45), 0, 0),
			LeftShoulder = Vector3.new(0, 0, rad(-80)),
			RightShoulder = Vector3.new(0, 0, rad(80)),
			LeftHip = Vector3.new(0, 0, rad(-12)),
			RightHip = Vector3.new(0, 0, rad(12)),
		}
	elseif currentState == "LandingRoll" then
		angles = { Root = Vector3.new(rad(-65), 0, 0), Waist = Vector3.new(rad(-25), 0, 0) }
	end
	for name, motor in pairs(motors) do
		if not motor.Parent then
			continue
		end
		local rootJoint = name == "Root" or (name == "RootJoint" and motors.Root == nil)
		local angle = angles[if rootJoint then "Root" else name]
		local target = if angle then CFrame.Angles(angle.X, angle.Y, angle.Z) else CFrame.identity
		if rootJoint and currentState == "ProneLanding" then
			local jointFrame = if motor:IsA("Motor6D") then motor.C0 else CFrame.identity
			target = target + jointFrame:VectorToObjectSpace(Vector3.new(0, -2.15, 0))
		end
		local offset = (poseOffsets[name] or CFrame.identity):Lerp(target, math.clamp(dt * 18, 0, 1))
		poseOffsets[name] = offset
		if angle or offset ~= CFrame.identity then
			transforms[motor] = motor.Transform
			local diving = currentState == "DolphinDive" or currentState == "ProneLanding"
			motor.Transform = if diving and angle
				then motor.Transform:Lerp(offset, math.clamp(diveElapsed * 30 + 0.5, 0, 1))
				else offset * motor.Transform
		end
	end
end

local function stepAdvanced(dt: number)
	local _, humanoid, root = getCharacterParts()
	if not humanoid or not root or humanoid.Health <= 0 then
		restoreFlight()
		fallPeak = nil
		return
	end
	local airborne = humanoid.FloorMaterial == Enum.Material.Air
	if airborne then
		fallPeak = math.max(fallPeak or root.Position.Y, root.Position.Y)
	else
		fallPeak = nil
	end
	local traversalUntil = localPlayer:GetAttribute("TraversalUntil")
	local traversalKind = localPlayer:GetAttribute("TraversalKind")
	if type(traversalUntil) == "number" and traversalUntil > workspace:GetServerTimeNow() then
		if diveScope then
			endDive()
		end
		currentState = if traversalKind == "Zipline" then "Zipline" else "ZipHook"
	elseif currentState == "Zipline" or currentState == "ZipHook" then
		currentState = "Idle"
	end
	if currentState == "Wingsuit" or currentState == "Parachute" then
		if not airborne then
			currentState = "LandingRoll"
			rollRemaining = 0.6
			restoreFlight()
		else
			local velocity = root.AssemblyLinearVelocity
			if currentState == "Wingsuit" then
				if not flightBlocked then
					savedToolSlot = localPlayer:GetAttribute("ActiveToolSlot")
					localPlayer:SetAttribute("ActiveToolSlot", "Wingsuit")
					flightBlocked = true
				end
				local direction = getHorizontalDirection(humanoid, root)
				local desired = direction * 42
				local horizontal = Vector3.new(velocity.X, 0, velocity.Z):Lerp(desired, math.clamp(dt * 3, 0, 1))
				root.AssemblyLinearVelocity = horizontal + Vector3.new(0, math.max(velocity.Y, -22), 0)
				if wind then
					wind.Volume = math.clamp(velocity.Magnitude / 100, 0.15, 0.65)
					if not wind.IsPlaying then
						wind:Play()
					end
				end
			else
				restoreFlight()
				root.AssemblyLinearVelocity = Vector3.new(velocity.X, math.max(velocity.Y, -12), velocity.Z)
			end
		end
	elseif currentState == "LandingRoll" then
		rollRemaining -= dt
		if rollRemaining <= 0 then
			currentState = "Idle"
		end
	else
		restoreFlight()
	end
end

function MovementController.ConsumeDiveImpact(): boolean
	local pending = diveImpactPending
	diveImpactPending = false
	return pending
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

function MovementController.IsSprinting(): boolean
	return currentState == "Sprint"
end

function MovementController.GetHorizontalSpeed(): number
	return currentHorizontalSpeed
end

function MovementController.GetCameraHeightOffset(): number
	return currentCamOffset
end

function MovementController.GetCameraRollRadians(): number
	return currentCamRoll
end

function MovementController.SetMoveSpeedModifier(mod: number)
	moveSpeedModifier = math.clamp(mod, 0.6, 1.25)
end

function MovementController.NotifyADSStarted()
	if currentState == "Slide" then
		performSlideCancel("ADS")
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
		local key = input.KeyCode
		if
			localPlayer:GetAttribute("CursorUnlocked") == true
			or localPlayer:GetAttribute("PlusMenuOpen") == true
			or localPlayer:GetAttribute("ActiveToolSlot") == "HackerDrone"
			or localPlayer:GetAttribute("InVehicleControl") == true
		then
			return
		end
		if currentState == "ProneLanding" then
			if
				key == Enum.KeyCode.W
				or key == Enum.KeyCode.A
				or key == Enum.KeyCode.S
				or key == Enum.KeyCode.D
				or key == Enum.KeyCode.Space
				or key == Enum.KeyCode.C
				or key == Enum.KeyCode.LeftControl
			then
				diveStandRequested = true
			end
			return
		elseif currentState == "DolphinDive" and (key == Enum.KeyCode.Z or key == Enum.KeyCode.Space) then
			return
		end
		if input.KeyCode == Enum.KeyCode.Z then
			local _, humanoid, root = getCharacterParts()
			if
				humanoid
				and root
				and humanoid.Health > 0
				and humanoid.FloorMaterial == Enum.Material.Air
				and fallPeak
				and fallPeak - root.Position.Y > 10
			then
				currentState = if currentState == "Wingsuit" then "Parachute" else "Wingsuit"
			end
		elseif input.KeyCode == Enum.KeyCode.Y then
			local _, _, root = getCharacterParts()
			local camera = workspace.CurrentCamera
			if root and camera then
				local hit = workspace:Raycast(
					camera.CFrame.Position,
					camera.CFrame.LookVector * 12,
					RaycastUtil.CreateParams({ localPlayer.Character :: Model })
				)
				if hit then
					Remotes.GetRemoteEvent("EW_Action")
						:FireServer({ actionType = "TraverseZipline", targetId = "", position = hit.Position })
				end
			end
		elseif input.KeyCode == Enum.KeyCode.LeftShift then
			if currentState == "Slide" then
				performSlideCancel("Sprint")
			else
				sprintHeld = true
			end
		elseif input.KeyCode == Enum.KeyCode.C or input.KeyCode == Enum.KeyCode.LeftControl then
			local _, humanoid, rootPart = getCharacterParts()
			if currentState == "Slide" or currentState == "DolphinDive" or currentState == "Vault" then
				return
			end
			if humanoid ~= nil and rootPart ~= nil and canTriggerFastManeuver(humanoid, rootPart) then
				crouchHoldActive = true
				crouchHoldStart = os.clock()
			end
		elseif input.KeyCode == Enum.KeyCode.LeftAlt then
			local _, humanoid, rootPart = getCharacterParts()
			if humanoid ~= nil and rootPart ~= nil and canTriggerFastManeuver(humanoid, rootPart) then
				startDolphinDive()
			end
		elseif input.KeyCode == Enum.KeyCode.Space then
			local _, humanoid, root = getCharacterParts()
			if
				humanoid
				and root
				and humanoid.FloorMaterial == Enum.Material.Air
				and fallPeak
				and fallPeak - root.Position.Y > 10
			then
				currentState = "Parachute"
			elseif currentState == "Slide" then
				performSlideCancel("Jump")
			elseif not tryVault() then
				consumeStamina(STAMINA_COST_JUMP)
			end
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.LeftShift then
			sprintHeld = false
		elseif input.KeyCode == Enum.KeyCode.C or input.KeyCode == Enum.KeyCode.LeftControl then
			if crouchHoldActive then
				local heldDuration = os.clock() - crouchHoldStart
				crouchHoldActive = false
				if heldDuration < DIVE_HOLD_THRESHOLD_SECONDS then
					startSlide()
				end
			end
		end
	end)

	trove:Connect(localPlayer.CharacterRemoving, function(_charObj: unknown)
		clearSlideConstraint()
		restoreFlight()
		restoreTransforms()
		if wind then
			wind:Destroy()
			wind = nil
		end
		table.clear(motors)
		fallPeak = nil
		crouchHoldActive = false
		endDive()
		diveImpactPending = false
		currentState = "Idle"
	end)

	trove:Connect(localPlayer.CharacterAdded, function(char: unknown)
		cacheMotors(char :: Model)
	end)
	if localPlayer.Character then
		task.spawn(cacheMotors, localPlayer.Character)
	end
	trove:Connect(RunService.PreAnimation, function()
		restoreTransforms()
	end)
	trove:Connect(RunService.PreSimulation, function(dt: unknown)
		applyPose(dt :: number)
	end)
	ContextActionService:BindActionAtPriority("BloxWarsFlightFire", function()
		return if currentState == "Wingsuit" then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
	end, false, 3100, Enum.UserInputType.MouseButton1)
	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		stepAdvanced(dtObj :: number)
		stepMovement(dtObj :: number)
	end)
end

function MovementController.Destroy()
	endDive()
	diveImpactPending = false
	clearSlideConstraint()
	restoreFlight()
	restoreTransforms()
	if wind then
		wind:Destroy()
		wind = nil
	end
	ContextActionService:UnbindAction("BloxWarsFlightFire")
	crouchHoldActive = false
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(MovementController)
