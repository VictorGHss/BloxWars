--!strict

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MovementFolder = Shared:WaitForChild("Movement")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local InputFrame = require(MovementFolder:WaitForChild("InputFrame"))
local MotorStep = require(MovementFolder:WaitForChild("MotorStep"))
local StateReducer = require(MovementFolder:WaitForChild("StateReducer"))
local Tuning = require(MovementFolder:WaitForChild("Tuning"))
local Types = require(MovementFolder:WaitForChild("Types"))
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

type PoseJoint = Motor6D | AnimationConstraint

local SYNC_INTERVAL_SECONDS = 1 / 15
local CEILING_STAND_DIST = 3.4
local CEILING_CROUCH_DIST = 1.9
local CLEARANCE_RAY_DIST = 60
local WALL_RAY_DIST = 3.5
local MANTLE_FRONT_DIST = 3.0
local MANTLE_TOP_CLEAR_Y = 3.6
local MANTLE_MIN_HEIGHT = 0.4
local MANTLE_MAX_HEIGHT = 3.6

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
local characterTrove: TroveLike? = nil
local moveStateRemote: UnreliableRemoteEvent? = nil
local ewRemote: RemoteEvent? = nil

local isInitialized = false
local isStarted = false

local motorState: Types.MotorState = StateReducer.CreateInitialState()

-- Referências de física do personagem atual
local activeCharacter: Model? = nil
local activeHumanoid: Humanoid? = nil
local activeRoot: BasePart? = nil
local controllerManager: ControllerManager? = nil
local groundController: GroundController? = nil
local airController: AirController? = nil
local partSensor: ControllerPartSensor? = nil
local motorForce: VectorForce? = nil
local defaultAirMoveMaxForce = 10000
local standingGroundOffset = 3
local defaultGroundFriction = 0
local vehicleSuspended = false
local lastHookTelemetryTime = 0
local lastLoggedMode: Types.MotorMode = "Ground"

-- Visuais do Zip-Hook
local hookBeam: Beam? = nil
local hookStartAttachment: Attachment? = nil
local hookDart: Part? = nil

-- Áudio e estado auxiliar
local windSound: Sound? = nil
local savedToolSlot: unknown = nil
local flightBlocked = false
local diveImpactPending = false
local syncAccum = 0
local enemyPullTargetUserId: number? = nil

-- Estado de entrada
local moveSpeedModifier = 1.0
local sprintHeld = false
local sprintPressedQueued = false
local jumpHeld = false
local jumpPressedQueued = false
local crouchHeld = false
local crouchPressedQueued = false
local crouchReleasedQueued = false
local divePressedQueued = false
local adsHeld = false
local adsPressedQueued = false
local wingsuitToggleQueued = false
local hookCancelQueued = false

-- Animação procedural R15 (Motor6D / AnimationConstraint)
local motors: { [string]: PoseJoint } = {}
local savedTransforms: { [PoseJoint]: CFrame } = {}

type RemotePose = {
	Character: Model,
	Joints: { [string]: PoseJoint },
	Mode: string,
	Supine: boolean,
	Blend: number,
	SupineBlend: number,
	LastUpdate: number,
}
local remotePoses: { [number]: RemotePose } = {}
local poseOffsets: { [string]: CFrame } = {}

local function isInputBlocked(): boolean
	return localPlayer:GetAttribute("CursorUnlocked") == true
		or localPlayer:GetAttribute("PlusMenuOpen") == true
		or localPlayer:GetAttribute("GadgetMenuOpen") == true
		or localPlayer:GetAttribute("ActiveToolSlot") == "HackerDrone"
		or localPlayer:GetAttribute("InVehicleControl") == true
end

local function clearQueuedEdges()
	sprintPressedQueued = false
	jumpPressedQueued = false
	crouchPressedQueued = false
	crouchReleasedQueued = false
	divePressedQueued = false
	adsPressedQueued = false
	wingsuitToggleQueued = false
	hookCancelQueued = false
end

local function restoreFlight()
	if flightBlocked then
		if localPlayer:GetAttribute("ActiveToolSlot") == "Wingsuit" then
			localPlayer:SetAttribute("ActiveToolSlot", savedToolSlot)
		end
		flightBlocked = false
		savedToolSlot = nil
	end
	if windSound ~= nil and windSound.IsPlaying then
		windSound:Stop()
	end
end

local function hideHookVisuals()
	if hookBeam ~= nil then
		hookBeam.Enabled = false
	end
	if hookDart ~= nil then
		hookDart.Transparency = 1
	end
end

local function restoreTransforms()
	for motor, transform in pairs(savedTransforms) do
		if motor.Parent ~= nil then
			motor.Transform = transform
		end
	end
	table.clear(savedTransforms)
end

local function cleanupCharacter()
	if activeHumanoid ~= nil then
		activeHumanoid.EvaluateStateMachine = true
		activeHumanoid.AutoRotate = true
	end
	if ewRemote ~= nil then
		if motorState.Mode == "HookPending" or motorState.Mode == "Grapple" then
			ewRemote:FireServer({
				actionType = "ZipHookRelease",
				position = Vector3.zero,
				actionSeq = motorState.Hook.ActionSeq,
				spawnEpoch = motorState.Hook.SpawnEpoch,
			})
		end
		if motorState.Mode == "Rail" then
			ewRemote:FireServer({ actionType = "RailLeave", position = Vector3.zero, railId = motorState.Rail.RailId })
		end
		if motorState.EnemyPull.Active then
			ewRemote:FireServer({
				actionType = "EnemyPullCancel",
				position = Vector3.zero,
				pullId = motorState.EnemyPull.PullId,
			})
		end
	end
	restoreTransforms()
	restoreFlight()
	hideHookVisuals()
	if characterTrove ~= nil then
		characterTrove:Destroy()
		characterTrove = nil
	end
	activeCharacter = nil
	activeHumanoid = nil
	activeRoot = nil
	controllerManager = nil
	groundController = nil
	airController = nil
	partSensor = nil
	motorForce = nil
	hookBeam = nil
	hookStartAttachment = nil
	hookDart = nil
	windSound = nil
	vehicleSuspended = false
	enemyPullTargetUserId = nil
	diveImpactPending = false
	table.clear(motors)
	table.clear(poseOffsets)
	motorState = StateReducer.CreateInitialState()
end

local function setupCharacter(character: Model)
	cleanupCharacter()

	local humanoidInst = character:WaitForChild("Humanoid", 5)
	local rootInst = character:WaitForChild("HumanoidRootPart", 5)
	if
		character ~= localPlayer.Character
		or not isStarted
		or humanoidInst == nil
		or not humanoidInst:IsA("Humanoid")
		or rootInst == nil
		or not rootInst:IsA("BasePart")
	then
		return
	end

	local humanoid = humanoidInst
	local rootPart = rootInst
	local trove = newTrove()
	characterTrove = trove
	trove:Connect(humanoid.Died, function()
		cleanupCharacter()
	end)

	activeCharacter = character
	activeHumanoid = humanoid
	activeRoot = rootPart
	vehicleSuspended = false
	motorState = StateReducer.CreateInitialState()

	local vehicleState = localPlayer:GetAttribute("VehicleState")
	local onFoot = (vehicleState == nil or vehicleState == "OnFoot")
		and localPlayer:GetAttribute("InVehicleControl") ~= true
		and humanoid.SeatPart == nil
	humanoid.EvaluateStateMachine = not onFoot
	humanoid.AutoRotate = not onFoot

	-- Sensor de solo
	local sensor = trove:Add(Instance.new("ControllerPartSensor"))
	sensor.Name = "BloxWarsGroundSensor"
	sensor.SensorMode = Enum.SensorMode.Floor
	sensor.Parent = rootPart
	partSensor = sensor

	-- ControllerManager + GroundController + AirController
	local manager = trove:Add(Instance.new("ControllerManager"))
	manager.Name = "BloxWarsControllerManager"
	manager.RootPart = rootPart
	manager.GroundSensor = sensor
	manager.BaseMoveSpeed = Tuning.WalkSpeed

	local groundCtrl = trove:Add(Instance.new("GroundController"))
	groundCtrl.Name = "BloxWarsGroundController"
	groundCtrl.AccelerationTime = Tuning.AccelerationTime
	groundCtrl.DecelerationTime = Tuning.DecelerationTime
	groundCtrl.MoveSpeedFactor = 1
	standingGroundOffset = humanoid.HipHeight + (rootPart.Size.Y * 0.5)
	groundCtrl.GroundOffset = standingGroundOffset
	groundCtrl.BalanceSpeed = 100
	sensor.SearchDistance = standingGroundOffset + 0.6
	defaultGroundFriction = groundCtrl.Friction
	groundCtrl.Parent = manager

	local airCtrl = trove:Add(Instance.new("AirController"))
	airCtrl.Name = "BloxWarsAirController"
	airCtrl.MaintainLinearMomentum = true
	airCtrl.Parent = manager
	defaultAirMoveMaxForce = airCtrl.MoveMaxForce

	manager.ActiveController = if onFoot then groundCtrl else nil
	vehicleSuspended = not onFoot
	manager.Parent = character

	controllerManager = manager
	groundController = groundCtrl
	airController = airCtrl

	-- Attachment central + VectorForce para Grapple, Wingsuit e forças controladas
	local centerAttachment = trove:Add(Instance.new("Attachment"))
	centerAttachment.Name = "BloxWarsMotorAttachment"
	centerAttachment.Parent = rootPart

	local vForce = trove:Add(Instance.new("VectorForce"))
	vForce.Name = "BloxWarsMotorForce"
	vForce.Attachment0 = centerAttachment
	vForce.RelativeTo = Enum.ActuatorRelativeTo.World
	vForce.ApplyAtCenterOfMass = true
	vForce.Force = Vector3.zero
	vForce.Parent = rootPart
	motorForce = vForce

	-- Visuais do cabo e dardo do Zip-Hook
	local handPart = character:FindFirstChild("RightHand")
		or character:FindFirstChild("RightUpperArm")
		or character:FindFirstChild("Right Arm")
		or rootPart
	local startParent: BasePart = if handPart ~= nil and handPart:IsA("BasePart") then handPart else rootPart

	local startAtt = trove:Add(Instance.new("Attachment"))
	startAtt.Name = "BloxWarsHookStart"
	startAtt.Position = if startParent == rootPart then Vector3.new(1.1, 0.6, -0.3) else Vector3.zero
	startAtt.Parent = startParent
	hookStartAttachment = startAtt

	local dart = trove:Add(Instance.new("Part"))
	dart.Name = "BloxWarsHookDart"
	dart.Size = Vector3.new(0.35, 0.35, 0.9)
	dart.Anchored = true
	dart.CanCollide = false
	dart.CanQuery = false
	dart.CanTouch = false
	dart.Material = Enum.Material.Neon
	dart.Color = Color3.fromRGB(255, 196, 72)
	dart.Transparency = 1
	dart.Parent = workspace
	hookDart = dart

	local endAtt = trove:Add(Instance.new("Attachment"))
	endAtt.Name = "BloxWarsHookEnd"
	endAtt.Parent = dart

	local beam = trove:Add(Instance.new("Beam"))
	beam.Name = "BloxWarsHookBeam"
	beam.Attachment0 = startAtt
	beam.Attachment1 = endAtt
	beam.Width0 = 0.09
	beam.Width1 = 0.06
	beam.FaceCamera = true
	beam.Color = ColorSequence.new(Color3.fromRGB(230, 240, 250), Color3.fromRGB(255, 196, 72))
	beam.LightEmission = 0.6
	beam.Enabled = false
	beam.Parent = dart
	hookBeam = beam

	-- Som de vento do Wingsuit
	local sound = trove:Add(Instance.new("Sound"))
	sound.Name = "WingsuitWind"
	sound.SoundId = "rbxasset://sounds/action_falling.mp3"
	sound.Looped = true
	sound.Volume = 0.3
	sound.RollOffMaxDistance = 45
	sound.Parent = rootPart
	windSound = sound

	-- Cache de juntas R15
	table.clear(motors)
	table.clear(poseOffsets)
	if humanoid.RigType == Enum.HumanoidRigType.R15 then
		for _, descendant in ipairs(character:GetDescendants()) do
			if
				(descendant:IsA("Motor6D") or descendant:IsA("AnimationConstraint"))
				and descendant.Parent ~= nil
				and descendant.Parent.Parent == character
			then
				motors[descendant.Name] = descendant :: PoseJoint
			end
		end
	end
end

local function buildRaycastParams(character: Model): RaycastParams
	local ignore: { Instance } = { character }
	if hookDart ~= nil then
		table.insert(ignore, hookDart)
	end
	return RaycastUtil.CreateParams(ignore, Enum.RaycastFilterType.Exclude, true, nil)
end

local function collectSensors(
	character: Model,
	rootPart: BasePart,
	sensor: ControllerPartSensor,
	camForward: Vector3,
	camRight: Vector3
): Types.SensorSnapshot
	local position = rootPart.Position
	local velocity = rootPart.AssemblyLinearVelocity
	local params = buildRaycastParams(character)

	local sensedPart = sensor.SensedPart
	local grounded = sensedPart ~= nil
	local groundNormal = if grounded and sensor.HitNormal.Magnitude > 1e-4 then sensor.HitNormal.Unit else Vector3.yAxis
	local groundVelocity = Vector3.zero
	if sensedPart ~= nil and sensedPart:IsA("BasePart") then
		groundVelocity = sensedPart:GetVelocityAtPosition(sensor.HitFrame.Position)
	end

	local floorY = if grounded
		then sensor.HitFrame.Position.Y
		else position.Y - (if groundController ~= nil then groundController.GroundOffset else standingGroundOffset)
	local clearanceParams = OverlapParams.new()
	clearanceParams.FilterType = Enum.RaycastFilterType.Exclude
	clearanceParams.FilterDescendantsInstances = { character }
	clearanceParams.RespectCanCollide = true
	local function blocked(height: number): boolean
		local center = Vector3.new(position.X, floorY + height / 2 + 0.1, position.Z)
		return #workspace:GetPartBoundsInBox(
				CFrame.new(center),
				Vector3.new(1.6, height - 0.1, 1.6),
				clearanceParams
			) > 0
	end
	local standBlocked = blocked(standingGroundOffset + CEILING_STAND_DIST)
	local crouchBlocked = blocked(standingGroundOffset + CEILING_CROUCH_DIST)

	local clearanceBelow = 0
	if not grounded then
		local downHit = workspace:Raycast(position, Vector3.new(0, -CLEARANCE_RAY_DIST, 0), params)
		clearanceBelow = if downHit ~= nil then downHit.Distance else CLEARANCE_RAY_DIST
	end

	-- Detecção de parede para Wall Bounce
	local wallContact: Types.WallContactInfo = {
		Touching = false,
		Normal = Vector3.zero,
		PartId = nil,
		Position = Vector3.zero,
	}
	if not grounded then
		local probeDirs = {
			camForward,
			camRight,
			-camRight,
			-camForward,
			(camForward + camRight).Unit,
			(camForward - camRight).Unit,
			(-camForward + camRight).Unit,
			(-camForward - camRight).Unit,
		}
		local bestDist = math.huge
		for _, dir in ipairs(probeDirs) do
			local wallHit = workspace:Raycast(position, dir * WALL_RAY_DIST, params)
			if
				wallHit ~= nil
				and wallHit.Distance < bestDist
				and math.abs(wallHit.Normal.Y) <= Tuning.WallBounceMaxNormalY
			then
				bestDist = wallHit.Distance
				wallContact = {
					Touching = true,
					Normal = wallHit.Normal.Unit,
					PartId = tostring(wallHit.Instance:GetAttribute("VoxelMemberId") or wallHit.Instance:GetFullName())
						.. string.format(
							":%.0f:%.0f:%.0f",
							wallHit.Normal.X * 10,
							wallHit.Normal.Y * 10,
							wallHit.Normal.Z * 10
						),
					Position = wallHit.Position,
				}
			end
		end
	end

	-- Detecção de Mantle (borda frontal com topo livre)
	local mantleAvailable = false
	local mantleTopPos = Vector3.zero
	local mantleNormal = Vector3.zero
	if not grounded and camForward.Magnitude > 1e-4 then
		local frontHit = workspace:Raycast(position + Vector3.new(0, 0.5, 0), camForward * MANTLE_FRONT_DIST, params)
		if frontHit ~= nil and math.abs(frontHit.Normal.Y) <= 0.35 then
			local highHit = workspace:Raycast(
				position + Vector3.new(0, MANTLE_TOP_CLEAR_Y, 0),
				camForward * (MANTLE_FRONT_DIST + 0.4),
				params
			)
			if highHit == nil then
				local topProbeOrigin = frontHit.Position
					+ camForward * 0.9
					+ Vector3.new(0, MANTLE_TOP_CLEAR_Y + 0.2, 0)
				local topHit = workspace:Raycast(topProbeOrigin, Vector3.new(0, -(MANTLE_TOP_CLEAR_Y + 1.5), 0), params)
				if topHit ~= nil and topHit.Normal.Y >= 0.65 then
					local feetY = position.Y - 3.0
					local heightDelta = topHit.Position.Y - feetY
					if heightDelta >= MANTLE_MIN_HEIGHT and heightDelta <= MANTLE_MAX_HEIGHT then
						mantleAvailable = true
						mantleTopPos = topHit.Position + Vector3.new(0, 3.0, 0)
						mantleNormal = frontHit.Normal.Unit
					end
				end
			end
		end
	end

	local mantleStillValid = mantleAvailable
	if motorState.Mode == "Mantle" then
		local top = motorState.Mantle.TopPos
		local support = workspace:Raycast(top, Vector3.new(0, -4, 0), params)
		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Exclude
		overlap.FilterDescendantsInstances = { character }
		overlap.RespectCanCollide = true
		mantleStillValid = support ~= nil
			and support.Normal.Y >= 0.65
			and #workspace:GetPartBoundsInBox(CFrame.new(top), Vector3.new(2, 4.8, 2), overlap) == 0
	end
	local railBlocked = false
	if motorState.Mode == "Rail" and motorState.Rail.Active then
		local span = motorState.Rail.EndPos - motorState.Rail.StartPos
		if span.Magnitude > 0.01 then
			params.RespectCanCollide = true
			railBlocked = workspace:Blockcast(rootPart.CFrame, Vector3.new(2, 4, 2), span.Unit * 4, params) ~= nil
		end
	end

	return {
		Grounded = grounded,
		GroundNormal = groundNormal,
		GroundVelocity = groundVelocity,
		Position = position,
		Velocity = velocity,
		CeilingBlockedStand = standBlocked,
		CeilingBlockedCrouch = crouchBlocked,
		ClearanceBelow = clearanceBelow,
		WallContact = wallContact,
		MantleAvailable = mantleAvailable,
		MantleTopPos = mantleTopPos,
		MantleNormal = mantleNormal,
		MantleStillValid = mantleStillValid,
		RailBlocked = railBlocked,
	}
end

local function buildInputCommand(
	humanoid: Humanoid,
	camForward: Vector3,
	camRight: Vector3,
	camLook: Vector3
): Types.InputCommand
	local blocked = isInputBlocked()
	local moveVec = Vector2.zero

	if not blocked then
		local x = 0
		local y = 0
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			y += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			y -= 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			x += 1
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			x -= 1
		end
		local rawMove = Vector2.new(x, y)
		if rawMove.Magnitude > 1 then
			rawMove = rawMove.Unit
		elseif rawMove.Magnitude < 1e-4 then
			local humDir = humanoid.MoveDirection
			local flatHum = Vector3.new(humDir.X, 0, humDir.Z)
			if flatHum.Magnitude > 0.05 then
				rawMove = Vector2.new(flatHum:Dot(camRight), flatHum:Dot(camForward))
				if rawMove.Magnitude > 1 then
					rawMove = rawMove.Unit
				end
			end
		end
		moveVec = InputFrame.ApplyDeadzone(rawMove, Tuning.AnalogDeadzone)
	end

	local moveWorldDir = InputFrame.ComputeWorldMoveDir(moveVec, camForward, camRight)

	local cmd: Types.InputCommand = {
		MoveVector = moveVec,
		MoveWorldDir = moveWorldDir,
		CameraForward = camForward,
		CameraRight = camRight,
		CameraLook = camLook,
		SprintHeld = not blocked and sprintHeld,
		SprintPressed = not blocked and sprintPressedQueued,
		JumpHeld = not blocked and jumpHeld,
		JumpPressed = not blocked and jumpPressedQueued,
		CrouchHeld = not blocked and crouchHeld,
		CrouchPressed = not blocked and crouchPressedQueued,
		CrouchReleased = not blocked and crouchReleasedQueued,
		DivePressed = not blocked and divePressedQueued,
		ADSHeld = not blocked and adsHeld,
		ADSPressed = not blocked and adsPressedQueued,
		WingsuitTogglePressed = not blocked and wingsuitToggleQueued,
		HookCancelPressed = hookCancelQueued,
		SpeedModifier = moveSpeedModifier,
	}

	clearQueuedEdges()
	return cmd
end

local function updateHookDynamicAnchor()
	if not motorState.Hook.Active then
		return
	end
	if motorState.Hook.MemberId ~= nil then
		return
	end
	local anchorPart = motorState.Hook.AnchorPart
	if anchorPart ~= nil then
		if not anchorPart:IsDescendantOf(workspace) then
			motorState.Hook.Active = false
			return
		end
		local localPoint = motorState.Hook.AnchorLocalPoint
		if localPoint ~= nil then
			local worldPos = anchorPart.CFrame:PointToWorldSpace(localPoint)
			motorState.Hook.AnchorPosition = worldPos
			motorState.Hook.AnchorVelocity = anchorPart:GetVelocityAtPosition(worldPos)
		else
			motorState.Hook.AnchorPosition = anchorPart.Position
			motorState.Hook.AnchorVelocity = anchorPart.AssemblyLinearVelocity
		end
	end
end

local function updateEnemyPullDynamicTarget()
	if not motorState.EnemyPull.Active then
		enemyPullTargetUserId = nil
		return
	end
	local userId = enemyPullTargetUserId
	if userId == nil then
		return
	end
	local targetPlayer = Players:GetPlayerByUserId(userId)
	local targetCharacter = if targetPlayer then targetPlayer.Character else nil
	local targetHumanoid = if targetCharacter then targetCharacter:FindFirstChildOfClass("Humanoid") else nil
	local targetRoot = if targetCharacter then targetCharacter:FindFirstChild("HumanoidRootPart") else nil
	if
		targetHumanoid == nil
		or targetHumanoid.Health <= 0
		or targetHumanoid.SeatPart ~= nil
		or targetRoot == nil
		or not targetRoot:IsA("BasePart")
	then
		if ewRemote ~= nil then
			ewRemote:FireServer({
				actionType = "EnemyPullCancel",
				position = Vector3.zero,
				pullId = motorState.EnemyPull.PullId,
			})
		end
		motorState.EnemyPull.Active = false
		return
	end
	if targetRoot ~= nil and targetRoot:IsA("BasePart") then
		motorState.EnemyPull.TargetPosition = targetRoot.Position
	end
end

local function updateHookVisuals()
	local beam = hookBeam
	local dart = hookDart
	local startAtt = hookStartAttachment
	if beam == nil or dart == nil or startAtt == nil then
		return
	end

	local mode = motorState.Mode
	if (mode == "HookPending" or mode == "Grapple") and motorState.Hook.Active then
		local tipPos = if mode == "HookPending" then motorState.Hook.DartPosition else motorState.Hook.AnchorPosition
		local startPos = startAtt.WorldPosition
		local span = tipPos - startPos
		if span.Magnitude > 0.05 then
			dart.CFrame = CFrame.lookAt(tipPos, tipPos + span.Unit)
		else
			dart.CFrame = CFrame.new(tipPos)
		end
		dart.Transparency = 0
		beam.Enabled = mode == "Grapple"
	else
		beam.Enabled = false
		dart.Transparency = 1
	end
end

local function updateWingsuitFeedback(rootPart: BasePart)
	if motorState.Mode == "Wingsuit" then
		if not flightBlocked then
			savedToolSlot = localPlayer:GetAttribute("ActiveToolSlot")
			localPlayer:SetAttribute("ActiveToolSlot", "Wingsuit")
			flightBlocked = true
		end
		if windSound ~= nil then
			windSound.Volume = math.clamp(rootPart.AssemblyLinearVelocity.Magnitude / 100, 0.15, 0.65)
			if not windSound.IsPlaying then
				windSound:Play()
			end
		end
	else
		restoreFlight()
	end
end

local function computeSignedYaw(fromDir: Vector3, toDir: Vector3): number
	local a = Vector3.new(fromDir.X, 0, fromDir.Z)
	local b = Vector3.new(toDir.X, 0, toDir.Z)
	if a.Magnitude <= 1e-4 or b.Magnitude <= 1e-4 then
		return 0
	end
	a = a.Unit
	b = b.Unit
	local dot = math.clamp(a:Dot(b), -1, 1)
	local crossY = a.X * b.Z - a.Z * b.X
	return math.atan2(crossY, dot)
end

local function applyPose(dt: number, camForward: Vector3)
	local mode = motorState.Mode
	local angles: { [string]: Vector3 } = {}
	local rad = math.rad

	if mode == "Slide" or mode == "LandingSlide" then
		angles = {
			Root = Vector3.new(rad(28), 0, rad(8) * motorState.SlideRollSign),
			Waist = Vector3.new(rad(-20), 0, 0),
			LeftHip = Vector3.new(rad(-55), 0, 0),
			RightHip = Vector3.new(rad(-85), 0, 0),
			LeftKnee = Vector3.new(rad(75), 0, 0),
			RightKnee = Vector3.new(rad(8), 0, 0),
		}
	elseif mode == "Dive" then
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
	elseif mode == "Prone" then
		local supineBlend = math.clamp(motorState.SupineBlend, 0, 1)
		local rootPitch = rad(-85)
		local baseBodyDir = motorState.ProneBodyForward
		local relYaw = math.clamp(computeSignedYaw(baseBodyDir, camForward), rad(-75), rad(75))
		local waistYaw = relYaw * 0.45
		local neckYaw = relYaw * 0.55

		angles = {
			Root = Vector3.new(rootPitch, 0, 0),
			Waist = Vector3.new(rad(12) * supineBlend, waistYaw, 0),
			Neck = Vector3.new(rad(-18) * supineBlend, neckYaw, 0),
			LeftShoulder = Vector3.new(rad(115) * (1 - supineBlend) + rad(35) * supineBlend, 0, rad(-10)),
			RightShoulder = Vector3.new(rad(115) * (1 - supineBlend) + rad(35) * supineBlend, 0, rad(10)),
			LeftHip = Vector3.new(rad(-8) * supineBlend, 0, 0),
			RightHip = Vector3.new(rad(-8) * supineBlend, 0, 0),
			LeftKnee = Vector3.new(rad(12) * supineBlend, 0, 0),
			RightKnee = Vector3.new(rad(12) * supineBlend, 0, 0),
		}
	elseif mode == "Ground" and motorState.Posture == "Crouch" then
		angles = {
			Root = Vector3.new(rad(-14), 0, 0),
			Waist = Vector3.new(rad(-12), 0, 0),
			LeftHip = Vector3.new(rad(42), 0, 0),
			RightHip = Vector3.new(rad(42), 0, 0),
			LeftKnee = Vector3.new(rad(-52), 0, 0),
			RightKnee = Vector3.new(rad(-52), 0, 0),
		}
	elseif mode == "Mantle" then
		angles = {
			Root = Vector3.new(rad(-20), 0, 0),
			Waist = Vector3.new(rad(-25), 0, 0),
			LeftShoulder = Vector3.new(rad(55), 0, 0),
			RightShoulder = Vector3.new(rad(55), 0, 0),
			LeftHip = Vector3.new(rad(-40), 0, 0),
			RightHip = Vector3.new(rad(-40), 0, 0),
		}
	elseif mode == "Wingsuit" then
		angles = {
			Root = Vector3.new(rad(-45), 0, 0),
			LeftShoulder = Vector3.new(0, 0, rad(-80)),
			RightShoulder = Vector3.new(0, 0, rad(80)),
			LeftHip = Vector3.new(0, 0, rad(-12)),
			RightHip = Vector3.new(0, 0, rad(12)),
		}
	end

	local blendAlpha = math.clamp(dt * 18, 0, 1)
	for name, motor in pairs(motors) do
		if motor.Parent == nil then
			continue
		end
		local isRootJoint = name == "Root" or (name == "RootJoint" and motors.Root == nil)
		local angle = angles[if isRootJoint then "Root" else name]
		if
			mode == "Prone"
			and (string.find(name, "Shoulder") or string.find(name, "Elbow") or string.find(name, "Wrist"))
		then
			continue
		end
		local target = if angle ~= nil then CFrame.Angles(angle.X, angle.Y, angle.Z) else CFrame.identity
		if isRootJoint and mode == "Prone" then
			target *= CFrame.Angles(0, math.pi * math.clamp(motorState.SupineBlend, 0, 1), 0)
		end

		if isRootJoint and mode == "Prone" then
			local jointFrame = if motor:IsA("Motor6D") then motor.C0 else CFrame.identity
			target = target + jointFrame:VectorToObjectSpace(Vector3.new(0, -2.15, 0))
		elseif isRootJoint and mode == "Ground" and motorState.Posture == "Crouch" then
			local jointFrame = if motor:IsA("Motor6D") then motor.C0 else CFrame.identity
			target = target + jointFrame:VectorToObjectSpace(Vector3.new(0, -0.85, 0))
		end

		local offset = (poseOffsets[name] or CFrame.identity):Lerp(target, blendAlpha)
		poseOffsets[name] = offset
		if angle ~= nil or offset ~= CFrame.identity then
			savedTransforms[motor] = motor.Transform
			local isProneOrDive = mode == "Dive" or mode == "Prone"
			motor.Transform = if isProneOrDive and angle ~= nil
				then motor.Transform:Lerp(offset, math.clamp(motorState.ModeElapsed * 30 + 0.5, 0, 1))
				else offset * motor.Transform
		end
	end
end

function MovementController.OnRemoteMovementState(payload: { [string]: unknown })
	local userId, mode = payload.userId, payload.state
	if type(userId) ~= "number" or userId == localPlayer.UserId or type(mode) ~= "string" then
		return
	end
	if mode ~= "Slide" and mode ~= "DolphinDive" and mode ~= "ProneLanding" then
		return
	end
	local player = Players:GetPlayerByUserId(userId)
	local character = if player then player.Character else nil
	if character == nil then
		return
	end
	local pose = remotePoses[userId]
	if pose == nil or pose.Character ~= character then
		local joints: { [string]: PoseJoint } = {}
		for _, joint in ipairs(character:GetDescendants()) do
			if
				(joint:IsA("Motor6D") or joint:IsA("AnimationConstraint"))
				and joint.Parent ~= nil
				and joint.Parent.Parent == character
			then
				joints[joint.Name] = joint :: PoseJoint
			end
		end
		pose = {
			Character = character,
			Joints = joints,
			Mode = mode,
			Supine = false,
			Blend = 0,
			SupineBlend = 0,
			LastUpdate = 0,
		}
		remotePoses[userId] = pose
	end
	pose.Mode = mode
	pose.Supine = payload.supine == true
	pose.LastUpdate = os.clock()
end

local function stepRemotePoses(dt: number)
	for userId, pose in pairs(remotePoses) do
		local player = Players:GetPlayerByUserId(userId)
		if player == nil or player.Character ~= pose.Character or pose.Character.Parent == nil then
			remotePoses[userId] = nil
			continue
		end
		local fresh = os.clock() - pose.LastUpdate < 0.3
		local alpha = 1 - math.exp(-dt / 0.12)
		pose.Blend += ((if fresh then 1 else 0) - pose.Blend) * alpha
		pose.SupineBlend += ((if pose.Supine and fresh then 1 else 0) - pose.SupineBlend) * alpha
		if not fresh and pose.Blend < 0.01 then
			remotePoses[userId] = nil
			continue
		end
		local prone = pose.Mode == "ProneLanding"
		local root = if prone or pose.Mode == "DolphinDive"
			then CFrame.Angles(math.rad(-85), 0, 0)
			else CFrame.Angles(math.rad(28), 0, math.rad(8))
		if prone then
			root *= CFrame.Angles(0, math.pi * pose.SupineBlend, 0)
		end
		local targets: { [string]: CFrame } = {
			Root = root,
			RootJoint = root,
			Waist = CFrame.Angles(math.rad(if prone then 12 * pose.SupineBlend else -20), 0, 0),
			LeftHip = CFrame.Angles(math.rad(if pose.Mode == "Slide" then -55 else -8 * pose.SupineBlend), 0, 0),
			RightHip = CFrame.Angles(math.rad(if pose.Mode == "Slide" then -85 else -8 * pose.SupineBlend), 0, 0),
			LeftKnee = CFrame.Angles(math.rad(if pose.Mode == "Slide" then 75 else 12 * pose.SupineBlend), 0, 0),
			RightKnee = CFrame.Angles(math.rad(if pose.Mode == "Slide" then 8 else 12 * pose.SupineBlend), 0, 0),
		}
		for name, target in pairs(targets) do
			if name == "RootJoint" and pose.Joints.Root ~= nil then
				continue
			end
			local joint = pose.Joints[name]
			if joint ~= nil and joint.Parent ~= nil then
				savedTransforms[joint] = joint.Transform
				local identity = CFrame.new()
				joint.Transform = identity:Lerp(target, pose.Blend) * joint.Transform
			end
		end
	end
end

local function stepSimulation(dt: number)
	local character = activeCharacter
	local humanoid = activeHumanoid
	local rootPart = activeRoot
	local manager = controllerManager
	local groundCtrl = groundController
	local airCtrl = airController
	local sensor = partSensor
	local vForce = motorForce

	if
		character == nil
		or humanoid == nil
		or rootPart == nil
		or manager == nil
		or groundCtrl == nil
		or airCtrl == nil
		or sensor == nil
		or vForce == nil
		or character.Parent == nil
		or humanoid.Health <= 0
	then
		restoreFlight()
		hideHookVisuals()
		clearQueuedEdges()
		return
	end

	-- Suspensão automática em veículos (CRÍTICO: nunca escrever no rootPart quando em veículo)
	local vehicleState = localPlayer:GetAttribute("VehicleState")
	if
		(vehicleState ~= nil and vehicleState ~= "OnFoot")
		or localPlayer:GetAttribute("InVehicleControl") == true
		or humanoid.SeatPart ~= nil
	then
		manager.ActiveController = nil
		vForce.Force = Vector3.zero
		humanoid.EvaluateStateMachine = true
		humanoid.AutoRotate = true
		restoreFlight()
		if
			not vehicleSuspended
			and (motorState.Hook.Active or motorState.Mode == "HookPending" or motorState.Mode == "Grapple")
		then
			StateReducer.ReleaseHook(motorState, true, nil)
			if ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "ZipHookRelease",
					actionSeq = motorState.Hook.ActionSeq,
					spawnEpoch = motorState.Hook.SpawnEpoch,
					position = Vector3.zero,
				})
			end
		end
		if not vehicleSuspended then
			if motorState.Mode == "Rail" and ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "RailLeave",
					position = Vector3.zero,
					railId = motorState.Rail.RailId,
				})
			end
			if motorState.EnemyPull.Active and ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "EnemyPullCancel",
					position = Vector3.zero,
					pullId = motorState.EnemyPull.PullId,
				})
			end
			motorState = StateReducer.CreateInitialState()
			enemyPullTargetUserId = nil
		end
		hideHookVisuals()
		clearQueuedEdges()
		vehicleSuspended = true
		return
	elseif vehicleSuspended then
		vehicleSuspended = false
		humanoid.AutoRotate = false
		humanoid.EvaluateStateMachine = false
		manager.ActiveController = groundCtrl
	end

	-- Atualiza âncora móvel e alvo de EnemyPull antes do step
	updateHookDynamicAnchor()
	updateEnemyPullDynamicTarget()

	local camera = workspace.CurrentCamera
	local camCFrame = if camera ~= nil then camera.CFrame else rootPart.CFrame
	local camForward, camRight = InputFrame.ProjectCameraAxes(camCFrame, motorState.LastYawForward)
	local camLook = camCFrame.LookVector

	local sensors = collectSensors(character, rootPart, sensor, camForward, camRight)
	local input = buildInputCommand(humanoid, camForward, camRight, camLook)
	local mass = math.max(rootPart.AssemblyMass, 0.1)
	local gravity = workspace.Gravity

	local useOSSAttr = localPlayer:GetAttribute("UseOSSMovement")
	local useOSSPendulum = if type(useOSSAttr) == "boolean" then useOSSAttr else true
	local output = MotorStep.Step(motorState, input, sensors, mass, gravity, dt, useOSSPendulum)

	-- Eventos do step
	for _, ev in ipairs(output.Events) do
		if ev == "DiveLanded" then
			diveImpactPending = true
		elseif ev == "WallBounced" then
			localPlayer:SetAttribute("MovementFeedback", "WALL BOUNCE")
			localPlayer:SetAttribute("MovementFeedbackTime", os.clock())
		elseif ev == "RailExited" then
			if ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "RailLeave",
					position = Vector3.zero,
					railId = motorState.Rail.RailId,
				})
			end
		elseif ev == "EnemyPullEnded" then
			if ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "EnemyPullCancel",
					position = Vector3.zero,
					pullId = motorState.EnemyPull.PullId,
				})
			end
			motorState.EnemyPull.PullId = nil
		elseif ev == "HookReleased" then
			hideHookVisuals()
			if ewRemote ~= nil then
				ewRemote:FireServer({
					actionType = "ZipHookRelease",
					actionSeq = motorState.Hook.ActionSeq,
					spawnEpoch = motorState.Hook.SpawnEpoch,
					position = Vector3.zero,
				})
			end
		end
	end

	-- Aplica ControllerManager (único escritor de física)
	local sliding = motorState.Mode == "Slide" or motorState.Mode == "LandingSlide"
	local proning = motorState.Mode == "Prone"
	local horizSpeedNow = Vector3.new(rootPart.AssemblyLinearVelocity.X, 0, rootPart.AssemblyLinearVelocity.Z).Magnitude
	local preservingSlideAuth = motorState.Mode == "Ground"
		and motorState.SimTime <= motorState.LandingSlideAuthUntil
		and horizSpeedNow > Tuning.SprintSpeed
	manager.ActiveController = if output.UseAirController then airCtrl else groundCtrl
	groundCtrl.Friction = if sliding or preservingSlideAuth then 0 else defaultGroundFriction
	standingGroundOffset = humanoid.HipHeight + (rootPart.Size.Y * 0.5)
	local postureDrop = if motorState.Posture == "Prone" then 0.9 elseif motorState.Posture == "Crouch" then 0.75 else 0
	local targetOffset = math.max(rootPart.Size.Y * 0.5 + 0.35, standingGroundOffset - postureDrop)
	groundCtrl.GroundOffset += (targetOffset - groundCtrl.GroundOffset) * (1 - math.exp(-dt / 0.1))
	sensor.SearchDistance = math.max(standingGroundOffset + 0.6, groundCtrl.GroundOffset + 0.8)
	airCtrl.MaintainLinearMomentum = output.MaintainLinearMomentum
	manager.MovingDirection = output.MovingDirection
	manager.FacingDirection = if output.FacingDirection.Magnitude > 1e-4
		then output.FacingDirection.Unit
		else motorState.LastYawForward
	manager.BaseMoveSpeed = if preservingSlideAuth then math.max(output.MoveSpeed, horizSpeedNow) else output.MoveSpeed

	if output.DisableControllerMoveForce then
		groundCtrl.MoveSpeedFactor = 0
		airCtrl.MoveMaxForce = 0
	else
		groundCtrl.MoveSpeedFactor = 1
		airCtrl.MoveMaxForce = defaultAirMoveMaxForce
	end

	if sliding then
		local target = output.TargetHorizontalVelocity
		if motorState.Mode == "Slide" then
			target += sensors.GroundVelocity
		end
		local delta = target - rootPart.AssemblyLinearVelocity
		delta -= sensors.GroundNormal * delta:Dot(sensors.GroundNormal)
		if delta.Magnitude > 1e-4 then
			rootPart:ApplyImpulse(delta * mass)
		end
	end

	if output.OneShotImpulse ~= nil and output.OneShotImpulse.Magnitude > 1e-4 then
		rootPart:ApplyImpulse(output.OneShotImpulse * mass)
	end

	-- Forças contínuas (Grapple, Wingsuit, compensação de gravidade e trilho/mantle via VectorForce)
	local totalForce = output.Force
	if output.GravityScale ~= 1 then
		totalForce += Vector3.new(0, (1 - output.GravityScale) * mass * gravity, 0)
	end

	if motorState.Mode == "Rail" and motorState.Rail.Active then
		local span = motorState.Rail.EndPos - motorState.Rail.StartPos
		local railLen = math.max(motorState.Rail.Length, 1e-4)
		local tangent = if span.Magnitude > 1e-4 then span.Unit else motorState.LastYawForward
		local remaining = math.max(0, railLen - motorState.Rail.ArcS)
		-- Nos últimos 6 studs de uma tirolesa em subida, eleva o offset de -2 para +2.5 para desembarcar acima da beirada
		local endLiftAlpha = if tangent.Y > 0.05 then math.clamp(1 - remaining / 6, 0, 1) else 0
		local verticalOffset = -2 + 4.5 * endLiftAlpha
		local targetPos = motorState.Rail.StartPos
			+ tangent * math.min(motorState.Rail.ArcS, railLen)
			+ Vector3.new(0, verticalOffset, 0)
		local posError = targetPos - rootPart.Position
		local lateral = posError - tangent * posError:Dot(tangent)
		local correction = lateral * 12
		if correction.Magnitude > 14 then
			correction = correction.Unit * 14
		end
		local desiredVel = tangent * motorState.Rail.Speed + correction
		totalForce += (desiredVel - rootPart.AssemblyLinearVelocity) * mass * 16
	elseif proning and sensors.Grounded and input.MoveWorldDir.Magnitude > 0.1 then
		-- Força horizontal controlada para locomoção em Prone sem depender de atrito dos membros R15
		local curHoriz = Vector3.new(rootPart.AssemblyLinearVelocity.X, 0, rootPart.AssemblyLinearVelocity.Z)
		local desiredHoriz = input.MoveWorldDir.Unit * output.MoveSpeed
		totalForce += (desiredHoriz - curHoriz) * mass * 12
	elseif motorState.Mode == "Mantle" and motorState.Mantle.Active then
		local alpha = math.clamp(motorState.Mantle.Elapsed / math.max(motorState.Mantle.Duration, 1e-4), 0, 1)
		local targetPos = motorState.Mantle.StartPos:Lerp(motorState.Mantle.TopPos, alpha)
		local desiredVel = (targetPos - rootPart.Position) * 14
		if desiredVel.Magnitude > 48 then
			desiredVel = desiredVel.Unit * 48
		end
		totalForce += (desiredVel - rootPart.AssemblyLinearVelocity) * mass * 14
	end

	vForce.Force = totalForce

	-- Visuais, áudio e pose R15
	updateHookVisuals()
	updateWingsuitFeedback(rootPart)
	applyPose(dt, camForward)

	-- Telemetria opt-in a 5 Hz e transições de modo para diagnóstico de runtime do Zip-Hook
	if localPlayer:GetAttribute("DebugZipHook") == true then
		if motorState.Mode ~= lastLoggedMode then
			if
				lastLoggedMode == "Grapple"
				or motorState.Mode == "Grapple"
				or motorState.Mode == "LandingSlide"
				or lastLoggedMode == "HookPending"
			then
				local dist = (motorState.Hook.AnchorPosition - rootPart.Position).Magnitude
				print(
					string.format(
						"[ZipHook:Transition] %s -> %s seq=%d grounded=%s dist=%.1f vel=%.1f auth=%.2f",
						lastLoggedMode,
						motorState.Mode,
						motorState.Hook.ActionSeq,
						tostring(sensors.Grounded),
						dist,
						rootPart.AssemblyLinearVelocity.Magnitude,
						math.max(0, motorState.LandingSlideAuthUntil - motorState.SimTime)
					)
				)
			end
			lastLoggedMode = motorState.Mode
		end

		local nowT = os.clock()
		if
			(motorState.Mode == "HookPending" or motorState.Mode == "Grapple" or motorState.Mode == "LandingSlide")
			and nowT - lastHookTelemetryTime >= 0.2
		then
			lastHookTelemetryTime = nowT
			local dist = (motorState.Hook.AnchorPosition - rootPart.Position).Magnitude
			local ctrlName = if manager.ActiveController == airCtrl
				then "Air"
				elseif manager.ActiveController == groundCtrl then "Ground"
				else "None"
			print(
				string.format(
					"[ZipHook:5Hz] mode=%s spd=%.1f tgt=%.1f grounded=%s dist=%.1f gScale=%.2f ctrl=%s",
					motorState.Mode,
					rootPart.AssemblyLinearVelocity.Magnitude,
					output.MoveSpeed,
					tostring(sensors.Grounded),
					dist,
					output.GravityScale,
					ctrlName
				)
			)
		end
	end

	-- Telemetria Movement_StateSync (throttled 1/15s)
	syncAccum += dt
	if syncAccum >= SYNC_INTERVAL_SECONDS then
		syncAccum = 0
		local remote = moveStateRemote
		if remote ~= nil then
			local lookPitch = math.asin(math.clamp(camLook.Y, -1, 1))
			remote:FireServer({
				stateEnum = MovementController.GetState(),
				staminaRatio = MovementController.GetStaminaRatio(),
				lookPitch = lookPitch,
				supine = motorState.IsSupine,
				posture = motorState.Posture,
			})
		end
	end
end

-- Getters públicos preservados para CameraRecoilController e HUDController

function MovementController.GetState(): MovementState
	local mode = motorState.Mode
	if mode == "Slide" or mode == "LandingSlide" then
		return "Slide"
	elseif mode == "Dive" then
		return "DolphinDive"
	elseif mode == "Prone" then
		return "ProneLanding"
	elseif mode == "Mantle" then
		return "Vault"
	elseif mode == "Grapple" or mode == "HookPending" then
		return "ZipHook"
	elseif mode == "Rail" then
		return "Zipline"
	elseif mode == "Wingsuit" then
		return "Wingsuit"
	elseif mode == "Ground" then
		if motorState.Posture == "Stand" and motorState.SprintElapsed > 0 and motorState.CurrentHorizontalSpeed > 1 then
			return "Sprint"
		elseif motorState.CurrentHorizontalSpeed > 1 then
			return "Run"
		end
		return "Idle"
	end

	if motorState.SprintElapsed > 0 then
		return "Sprint"
	end
	return "Run"
end

function MovementController.GetCameraHeightOffset(): number
	return motorState.CamOffsetY
end

function MovementController.GetCameraOffset(): number
	return MovementController.GetCameraHeightOffset()
end

function MovementController.GetCameraRollRadians(): number
	return motorState.CamRollRad
end

function MovementController.GetHorizontalSpeed(): number
	return motorState.CurrentHorizontalSpeed
end

function MovementController.IsSprinting(): boolean
	return MovementController.GetState() == "Sprint"
end

function MovementController.GetStaminaRatio(): number
	return motorState.Stamina / Tuning.StaminaMax
end

function MovementController.IsExhausted(): boolean
	return motorState.IsExhausted
end

function MovementController.IsSupineProne(): boolean
	return motorState.Mode == "Prone" and motorState.IsSupine
end

function MovementController.SetExperimentalOSSMode(enabled: boolean)
	localPlayer:SetAttribute("UseOSSMovement", enabled)
end

function MovementController.IsExperimentalOSSMode(): boolean
	local attr = localPlayer:GetAttribute("UseOSSMovement")
	return if type(attr) == "boolean" then attr else true
end

function MovementController.SetMoveSpeedModifier(mod: number)
	moveSpeedModifier = math.clamp(mod, 0.6, 1.25)
end

function MovementController.NotifyADSStarted()
	adsPressedQueued = true
	adsHeld = true
end

function MovementController.ConsumeDiveImpact(): boolean
	local pending = diveImpactPending
	diveImpactPending = false
	return pending
end

-- API de integração com GadgetClientController

local function debugHookLog(stage: string, detail: string)
	if localPlayer:GetAttribute("DebugZipHook") == true then
		print(string.format("[ZipHook:%s] %s", stage, detail))
	end
end

function MovementController.RequestZipHook(
	aimOrigin: Vector3,
	aimDirection: Vector3,
	actionSeq: number,
	spawnEpoch: number
): boolean
	local vehicleState = localPlayer:GetAttribute("VehicleState")
	if vehicleState ~= nil and vehicleState ~= "OnFoot" then
		return false
	end
	local rootPart = activeRoot
	if
		rootPart == nil
		or activeHumanoid == nil
		or activeHumanoid.Health <= 0
		or activeHumanoid.SeatPart ~= nil
		or localPlayer:GetAttribute("InVehicleControl") == true
		or motorState.Mode == "Rail"
		or motorState.Mode == "Mantle"
		or motorState.Mode == "Wingsuit"
	then
		return false
	end
	local dir = if aimDirection.Magnitude > 1e-4 then aimDirection.Unit else motorState.LastYawForward
	local startPos = if hookStartAttachment ~= nil then hookStartAttachment.WorldPosition else aimOrigin

	motorState.Hook.Active = true
	motorState.Hook.Committed = false
	motorState.Hook.MemberId = nil
	motorState.Hook.CellId = nil
	motorState.Hook.LocalPoint = nil
	motorState.Hook.SpawnEpoch = spawnEpoch
	motorState.Hook.Mode = "WorldAnchor"
	motorState.Hook.ActionSeq = actionSeq
	motorState.Hook.DartOrigin = startPos
	motorState.Hook.DartPosition = startPos
	motorState.Hook.DartDirection = dir
	motorState.Hook.DartElapsed = 0
	motorState.Hook.AnchorPosition = aimOrigin + dir * Tuning.HookMaxRangeStructure
	motorState.Hook.AnchorVelocity = Vector3.zero
	motorState.Hook.AnchorPart = nil
	motorState.Hook.AnchorLocalPoint = nil
	motorState.Hook.TargetUserId = nil
	motorState.Hook.RailId = nil
	motorState.Hook.RailStart = nil
	motorState.Hook.RailEnd = nil
	motorState.Mode = "HookPending"
	motorState.ModeElapsed = 0
	debugHookLog("Request", string.format("seq=%d epoch=%d", actionSeq, spawnEpoch))
	return true
end

function MovementController.CancelZipHook()
	debugHookLog("Cancel", string.format("mode=%s seq=%d", motorState.Mode, motorState.Hook.ActionSeq))
	StateReducer.ReleaseHook(motorState, partSensor ~= nil and partSensor.SensedPart ~= nil, nil)
	hideHookVisuals()
end

function MovementController.OnZipHookCommit(payload: Types.ZipHookCommitPayload)
	local hook = motorState.Hook
	if
		motorState.Mode ~= "HookPending"
		or not hook.Active
		or payload.actionSeq ~= hook.ActionSeq
		or payload.spawnEpoch ~= hook.SpawnEpoch
	then
		debugHookLog(
			"CommitIgnored",
			string.format(
				"mode=%s active=%s seq=%s/%d epoch=%s/%d",
				motorState.Mode,
				tostring(hook.Active),
				tostring(payload.actionSeq),
				hook.ActionSeq,
				tostring(payload.spawnEpoch),
				hook.SpawnEpoch
			)
		)
		return
	end
	if payload.mode == "EnemyPull" then
		hook.Active = false
		StateReducer.ReleaseHook(motorState, partSensor ~= nil and partSensor.SensedPart ~= nil, nil)
		hideHookVisuals()
		if motorState.Mode == "Rail" or motorState.Mode == "Mantle" or motorState.Mode == "Wingsuit" then
			return
		end
		enemyPullTargetUserId = payload.targetUserId
		motorState.EnemyPull.Active = true
		motorState.EnemyPull.PullId = payload.pullId
		motorState.EnemyPull.TargetPosition = payload.anchorPos or hook.AnchorPosition
		motorState.EnemyPull.IsTarget = false
		motorState.EnemyPull.Elapsed = 0
		motorState.EnemyPull.Duration = payload.duration or Tuning.EnemyPullDuration
		motorState.EnemyPull.ClosingSpeed = payload.closingSpeed or Tuning.EnemyPullClosingSpeed
		motorState.EnemyPull.Share = payload.casterShare or Tuning.EnemyPullCasterShare
		motorState.EnemyPull.StopDistance = payload.stopDistance or Tuning.EnemyPullStopDistance
		return
	end
	if payload.mode == "Rail" and payload.startPos ~= nil and payload.endPos ~= nil and payload.railId ~= nil then
		hook.RailId = payload.railId
		hook.RailStart = payload.startPos
		hook.RailEnd = payload.endPos
		hook.AnchorPosition = payload.startPos or hook.AnchorPosition
	elseif payload.mode == "WorldAnchor" and payload.anchorPos ~= nil then
		hook.AnchorPosition = payload.anchorPos
		hook.AnchorPart = payload.anchorPart
		hook.AnchorLocalPoint = payload.anchorLocalPoint
		hook.MemberId = payload.memberId
		hook.CellId = payload.cellId
		hook.LocalPoint = payload.localPoint
	else
		return
	end
	hook.Mode = payload.mode
	hook.Committed = true
	debugHookLog("Commit", string.format("mode=%s seq=%d", payload.mode, hook.ActionSeq))
end

function MovementController.OnZipHookReject(actionSeq: number, reason: string?)
	debugHookLog("Reject", string.format("seq=%d/%d reason=%s", actionSeq, motorState.Hook.ActionSeq, tostring(reason)))
	if actionSeq ~= motorState.Hook.ActionSeq or motorState.Mode ~= "HookPending" then
		return
	end
	MovementController.CancelZipHook()
end

function MovementController.OnZipHookRelease(reason: string?, actionSeq: number?, spawnEpoch: number?)
	debugHookLog(
		"ServerRelease",
		string.format("seq=%s/%d reason=%s", tostring(actionSeq), motorState.Hook.ActionSeq, tostring(reason))
	)
	if actionSeq == nil or actionSeq ~= motorState.Hook.ActionSeq or spawnEpoch ~= motorState.Hook.SpawnEpoch then
		return
	end
	MovementController.CancelZipHook()
end

function MovementController.OnEnemyPullApplied(payload: Types.EnemyPullPayload)
	if
		motorState.Mode == "Rail"
		or motorState.Mode == "Mantle"
		or motorState.Mode == "Wingsuit"
		or localPlayer:GetAttribute("InVehicleControl") == true
		or (localPlayer:GetAttribute("VehicleState") ~= nil and localPlayer:GetAttribute("VehicleState") ~= "OnFoot")
		or (activeHumanoid ~= nil and activeHumanoid.SeatPart ~= nil)
	then
		if ewRemote ~= nil then
			ewRemote:FireServer({ actionType = "EnemyPullCancel", position = Vector3.zero, pullId = payload.pullId })
		end
		return
	end
	enemyPullTargetUserId = payload.casterUserId
	motorState.EnemyPull.Active = true
	motorState.EnemyPull.PullId = payload.pullId
	motorState.EnemyPull.TargetPosition = payload.targetPosition
	motorState.EnemyPull.IsTarget = payload.isTarget
	motorState.EnemyPull.Elapsed = 0
	motorState.EnemyPull.Duration = payload.duration
	motorState.EnemyPull.ClosingSpeed = payload.closingSpeed
	motorState.EnemyPull.Share = payload.share
	motorState.EnemyPull.StopDistance = payload.stopDistance
end

function MovementController.OnRailEnded(railId: string)
	if motorState.Mode == "HookPending" and motorState.Hook.RailId == railId then
		MovementController.CancelZipHook()
		return
	end
	if motorState.Mode == "Rail" and motorState.Rail.RailId == railId then
		motorState.Rail.Active = false
		motorState.Mode = "Air"
		motorState.ModeElapsed = 0
		motorState.LandingSlideAuthUntil = motorState.SimTime + Tuning.LandingSlideAuthDuration
	end
end

function MovementController.OnEnemyPullEnded(pullId: string)
	if motorState.EnemyPull.PullId == pullId then
		motorState.EnemyPull.Active = false
	end
end

function MovementController.OnZiplineCommit(startPos: Vector3, endPos: Vector3, railId: string)
	local span = endPos - startPos
	if span.Magnitude <= 0.1 then
		return
	end
	motorState.Hook.Active = false
	hideHookVisuals()
	motorState.Rail.Active = true
	motorState.Rail.RailId = railId
	motorState.Rail.StartPos = startPos
	motorState.Rail.EndPos = endPos
	motorState.Rail.Length = span.Magnitude
	motorState.Rail.ArcS = 0
	motorState.Rail.Speed = math.clamp(motorState.CurrentHorizontalSpeed, Tuning.RailMinSpeed, Tuning.RailMaxSpeed)
	motorState.Posture = "Stand"
	motorState.Mode = "Rail"
	motorState.ModeElapsed = 0
end

function MovementController.IsHookActive(): boolean
	return motorState.Hook.Active or motorState.Mode == "HookPending" or motorState.Mode == "Grapple"
end

-- Ciclo de vida padrão

function MovementController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	moveStateRemote = Remotes.GetUnreliableRemoteEvent("Movement_StateSync")
	ewRemote = Remotes.GetRemoteEvent("EW_Action")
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
	local movementRemote = moveStateRemote
	if movementRemote ~= nil then
		trove:Connect(movementRemote.OnClientEvent, function(raw: unknown)
			if type(raw) == "table" then
				MovementController.OnRemoteMovementState(raw :: { [string]: unknown })
			end
		end)
	end

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true then
			return
		end
		local input = inputObj :: InputObject
		if isInputBlocked() then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			adsHeld = true
			adsPressedQueued = true
			return
		end

		local key = input.KeyCode
		if key == Enum.KeyCode.LeftShift then
			sprintHeld = true
			sprintPressedQueued = true
		elseif key == Enum.KeyCode.Space then
			jumpHeld = true
			jumpPressedQueued = true
		elseif key == Enum.KeyCode.C or key == Enum.KeyCode.LeftControl then
			crouchHeld = true
			crouchPressedQueued = true
		elseif key == Enum.KeyCode.LeftAlt then
			divePressedQueued = true
		elseif key == Enum.KeyCode.Z then
			wingsuitToggleQueued = true
			if localPlayer:GetAttribute("DebugZipHook") == true and activeRoot ~= nil and motorState.Mode == "Air" then
				print(
					string.format(
						"[Wingsuit:Check] fallTime=%.2f/%.2f velY=%.1f",
						motorState.FallTime,
						Tuning.WingsuitMinFallTime,
						activeRoot.AssemblyLinearVelocity.Y
					)
				)
			end
		elseif key == Enum.KeyCode.Y then
			local character = activeCharacter
			local camera = workspace.CurrentCamera
			if character ~= nil and camera ~= nil and ewRemote ~= nil then
				local hit = workspace:Raycast(
					camera.CFrame.Position,
					camera.CFrame.LookVector * 12,
					buildRaycastParams(character)
				)
				if hit ~= nil then
					ewRemote:FireServer({
						actionType = "TraverseZipline",
						targetId = "",
						position = hit.Position,
					})
				end
			end
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			adsHeld = false
			return
		end

		local key = input.KeyCode
		if key == Enum.KeyCode.LeftShift then
			sprintHeld = false
		elseif key == Enum.KeyCode.Space then
			jumpHeld = false
		elseif key == Enum.KeyCode.C or key == Enum.KeyCode.LeftControl then
			if crouchHeld then
				crouchHeld = false
				crouchReleasedQueued = true
			end
		end
	end)

	trove:Connect(localPlayer.CharacterRemoving, function(_charObj: unknown)
		cleanupCharacter()
	end)

	trove:Connect(localPlayer.CharacterAdded, function(charObj: unknown)
		task.spawn(setupCharacter, charObj :: Model)
	end)

	if localPlayer.Character ~= nil then
		task.spawn(setupCharacter, localPlayer.Character)
	end

	trove:Connect(RunService.PreAnimation, function()
		restoreTransforms()
	end)

	trove:Connect(RunService.PreSimulation, function(dtObj: unknown)
		stepSimulation(dtObj :: number)
		stepRemotePoses(dtObj :: number)
	end)

	ContextActionService:BindActionAtPriority("BloxWarsFlightFire", function()
		return if motorState.Mode == "Wingsuit" then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
	end, false, 3100, Enum.UserInputType.MouseButton1)
end

function MovementController.Destroy()
	cleanupCharacter()
	table.clear(remotePoses)
	ContextActionService:UnbindAction("BloxWarsFlightFire")
	sprintHeld = false
	jumpHeld = false
	crouchHeld = false
	adsHeld = false
	clearQueuedEdges()

	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end

	isStarted = false
	isInitialized = false
end

return table.freeze(MovementController)
