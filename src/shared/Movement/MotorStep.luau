--!strict

local GrapplePhysics = require(script.Parent.GrapplePhysics)
local InputFrame = require(script.Parent.InputFrame)
local OSSGrapplePendulum = require(script.Parent.OSSGrapplePendulum)
local StateReducer = require(script.Parent.StateReducer)
local TraversalPhysics = require(script.Parent.TraversalPhysics)
local Tuning = require(script.Parent.Tuning)
local Types = require(script.Parent.Types)

local MotorStep = {}

local function addImpulse(current: Vector3?, delta: Vector3): Vector3
	if current ~= nil then
		return current + delta
	end
	return delta
end

local function computeGroundSpeed(state: Types.MotorState, input: Types.InputCommand): number
	local baseSpeed: number
	if input.ADSHeld then
		baseSpeed = Tuning.ADSSpeed
	elseif state.Posture == "Crouch" then
		baseSpeed = Tuning.CrouchSpeed
	elseif input.SprintHeld and input.MoveWorldDir.Magnitude > 0.1 then
		if
			InputFrame.IsWithinTacSprintCone(input.MoveWorldDir, input.CameraForward)
			and state.TacSprintElapsed < Tuning.TacSprintDuration
			and not state.IsExhausted
		then
			baseSpeed = Tuning.TacSprintSpeed
		else
			baseSpeed = InputFrame.ComputeOmnisprintSpeed(input.MoveWorldDir, input.CameraForward, Tuning.SprintSpeed)
		end
	else
		baseSpeed = Tuning.WalkSpeed
	end

	return baseSpeed * math.max(input.SpeedModifier, 0)
end

local function updateCameraSmoothing(state: Types.MotorState, dt: number)
	local targetOffsetY = 0
	local targetRoll = 0
	local targetPitch = 0
	local targetFov = 0
	local tau = Tuning.SlideCamExitTau

	if state.Mode == "Prone" then
		targetOffsetY = Tuning.ProneCamHeight
		tau = Tuning.SlideCamExitTau
	elseif state.Mode == "Slide" or state.Mode == "LandingSlide" then
		targetOffsetY = Tuning.SlideCamHeight
		targetRoll = math.rad(Tuning.SlideCamRollDeg) * state.SlideRollSign
		targetFov = Tuning.SlideCamFov
		tau = Tuning.SlideCamEnterTau
	elseif state.Mode == "Dive" then
		targetOffsetY = Tuning.SlideCamHeight
		targetRoll = math.rad(Tuning.DiveCamRollDeg) * state.SlideRollSign
		targetPitch = math.rad(Tuning.DiveCamPitchDeg)
		targetFov = Tuning.DiveCamFov
		tau = Tuning.SlideCamEnterTau
	elseif state.Mode == "Ground" and state.Posture == "Crouch" then
		targetOffsetY = Tuning.CrouchCamHeight
		tau = Tuning.SlideCamExitTau
	elseif state.Mode == "Grapple" or state.Mode == "Rail" or state.Mode == "Wingsuit" then
		targetFov = Tuning.DiveCamFov
		tau = Tuning.SlideCamEnterTau
	end

	local alpha = InputFrame.ExpSmoothAlpha(dt, tau)
	state.CamOffsetY += (targetOffsetY - state.CamOffsetY) * alpha
	state.CamRollRad += (targetRoll - state.CamRollRad) * alpha
	state.CamPitchRad += (targetPitch - state.CamPitchRad) * alpha
	state.CamFovDelta += (targetFov - state.CamFovDelta) * alpha
end

function MotorStep.Step(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot,
	mass: number,
	gravity: number,
	dt: number,
	useOSSPendulum: boolean?
): Types.StepOutput
	local events, impulse = StateReducer.Reduce(state, input, sensors, dt)
	StateReducer.UpdateSupine(state, input, dt)

	local useAirController = false
	local targetHorizVel = Vector3.zero
	local movingDir = input.MoveWorldDir
	local facingDir = state.LastYawForward
	local moveSpeed = 0
	local force = Vector3.zero
	local disableControllerMoveForce = false
	local maintainLinearMomentum = false
	local gravityScale = 1

	local mode = state.Mode
	if mode == "Ground" or (mode == "HookPending" and sensors.Grounded) then
		moveSpeed = computeGroundSpeed(state, input)
		targetHorizVel = input.MoveWorldDir * moveSpeed
		movingDir = input.MoveWorldDir
		facingDir = state.LastYawForward
	elseif mode == "Air" or mode == "WallBounce" or mode == "Superglide" or mode == "HookPending" then
		useAirController = true
		maintainLinearMomentum = true
		moveSpeed = Tuning.WalkSpeed * math.max(input.SpeedModifier, 0)
		movingDir = input.MoveWorldDir
		facingDir = state.LastYawForward
		local curHoriz = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)
		targetHorizVel = curHoriz + input.MoveWorldDir * (moveSpeed * 0.25)
	elseif mode == "Slide" then
		local slideVel, finished = TraversalPhysics.StepNormalSlide(state, input, dt)
		targetHorizVel = slideVel
		movingDir = state.SlideDir
		facingDir = state.SlideDir
		moveSpeed = slideVel.Magnitude
		if finished then
			state.Mode = "Ground"
			state.ModeElapsed = 0
			state.Posture = if input.CrouchHeld or sensors.CeilingBlockedStand then "Crouch" else "Stand"
		end
	elseif mode == "LandingSlide" then
		local slideVel, finished = TraversalPhysics.StepLandingSlide(state, input, dt, sensors.GroundVelocity)
		targetHorizVel = slideVel
		movingDir = state.LandingSlideDir
		facingDir = state.LandingSlideDir
		moveSpeed = slideVel.Magnitude
		if finished then
			state.Mode = "Ground"
			state.ModeElapsed = 0
			state.Posture = if input.CrouchHeld or sensors.CeilingBlockedStand then "Crouch" else "Stand"
		end
	elseif mode == "Dive" then
		useAirController = true
		disableControllerMoveForce = true
		maintainLinearMomentum = true
		movingDir = state.DiveDir
		facingDir = state.DiveDir
		moveSpeed = Tuning.DiveHorizontalSpeed
		targetHorizVel = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)

		local diveFlat = Vector3.new(state.DiveDir.X, 0, state.DiveDir.Z)
		if diveFlat.Magnitude > 1e-4 and input.MoveWorldDir.Magnitude > 1e-4 then
			local diveUnit = diveFlat.Unit
			local lat = input.MoveWorldDir - diveUnit * input.MoveWorldDir:Dot(diveUnit)
			if lat.Magnitude > 1e-4 then
				force = lat.Unit * (Tuning.DiveAirControlAccel * mass)
			end
		end
	elseif mode == "Prone" then
		moveSpeed = Tuning.ProneSpeed * math.max(input.SpeedModifier, 0)
		targetHorizVel = input.MoveWorldDir * moveSpeed
		movingDir = input.MoveWorldDir
		facingDir = state.ProneBodyForward
	elseif mode == "Mantle" then
		useAirController = true
		disableControllerMoveForce = true
		gravityScale = 0
		movingDir = state.Mantle.ForwardDir
		facingDir = state.Mantle.ForwardDir
		local span = state.Mantle.TopPos - state.Mantle.StartPos
		local mantleVel = span / math.max(state.Mantle.Duration, 1e-4)
		targetHorizVel = Vector3.new(mantleVel.X, 0, mantleVel.Z)
		moveSpeed = targetHorizVel.Magnitude
	elseif mode == "Grapple" then
		useAirController = true
		disableControllerMoveForce = true
		maintainLinearMomentum = true
		local accel: Vector3
		local shouldRelease: boolean
		if useOSSPendulum == true then
			gravityScale = OSSGrapplePendulum.GetGravityScale(state.Hook, sensors.Position)
			local okStep, stepAccel, stepRelease =
				pcall(OSSGrapplePendulum.StepPendulum, state.Hook, input, sensors.Position, sensors.Velocity, dt)
			if okStep then
				accel = stepAccel
				shouldRelease = stepRelease
			else
				-- Fallback seguro: nunca deixa forças residuais nem interrompe o loop de simulação
				accel = Vector3.zero
				shouldRelease = true
			end
		else
			gravityScale = GrapplePhysics.GetGravityScale(state.Hook, sensors.Position)
			accel, shouldRelease = GrapplePhysics.StepGrapple(state.Hook, input, sensors.Position, sensors.Velocity, dt)
		end
		if shouldRelease then
			StateReducer.ReleaseHook(state, sensors.Grounded, events)
		else
			force = accel * mass
		end
		targetHorizVel = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)
		moveSpeed = targetHorizVel.Magnitude
	elseif mode == "Rail" then
		useAirController = true
		disableControllerMoveForce = true
		gravityScale = 0
		local railVel, finished, tangent = TraversalPhysics.StepRail(state.Rail, input, dt)
		targetHorizVel = Vector3.new(railVel.X, 0, railVel.Z)
		movingDir = tangent
		facingDir = tangent
		moveSpeed = state.Rail.Speed
		if finished then
			state.Rail.Active = false
			state.LandingSlideAuthUntil = state.SimTime + Tuning.LandingSlideAuthDuration
			state.Mode = "Air"
			state.ModeElapsed = 0
			table.insert(events, "RailExited")
			local exitVel = tangent * (state.Rail.Speed * Tuning.RailExitRetain)
			-- Chegada segura ao topo do prédio quando a tirolesa termina em subida
			if tangent.Y > 0.05 then
				local flat = Vector3.new(tangent.X, 0, tangent.Z)
				local flatDir = if flat.Magnitude > 1e-4 then flat.Unit else state.LastYawForward
				local horizSpeed = math.max(Vector3.new(exitVel.X, 0, exitVel.Z).Magnitude, 18)
				exitVel = flatDir * horizSpeed + Vector3.new(0, math.max(exitVel.Y, 16), 0)
			end
			impulse = addImpulse(impulse, exitVel - sensors.Velocity)
		end
	elseif mode == "Wingsuit" then
		useAirController = true
		disableControllerMoveForce = true
		maintainLinearMomentum = true
		force = TraversalPhysics.ComputeWingsuitForce(input, sensors.Velocity, mass, gravity)
		targetHorizVel = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)
		moveSpeed = targetHorizVel.Magnitude
	end

	-- EnemyPull: soma impulso controlado sem apagar mira/defesa
	if state.EnemyPull.Active and (state.Mode == "Rail" or state.Mode == "Mantle" or state.Mode == "Wingsuit") then
		state.EnemyPull.Active = false
		table.insert(events, "EnemyPullEnded")
	end
	if state.EnemyPull.Active then
		local pullDelta, shouldStop =
			GrapplePhysics.StepEnemyPull(state.EnemyPull, sensors.Position, sensors.Velocity, dt)
		if shouldStop then
			state.EnemyPull.Active = false
			table.insert(events, "EnemyPullEnded")
		elseif pullDelta.Magnitude > 1e-4 then
			impulse = addImpulse(impulse, pullDelta)
		end
	end

	updateCameraSmoothing(state, dt)
	state.CurrentHorizontalSpeed = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z).Magnitude

	return {
		UseAirController = useAirController,
		TargetHorizontalVelocity = targetHorizVel,
		MovingDirection = movingDir,
		FacingDirection = facingDir,
		MoveSpeed = moveSpeed,
		OneShotImpulse = impulse,
		Force = force,
		DisableControllerMoveForce = disableControllerMoveForce,
		MaintainLinearMomentum = maintainLinearMomentum,
		GravityScale = gravityScale,
		CameraOffsetY = state.CamOffsetY,
		CameraRollRad = state.CamRollRad,
		CameraPitchRad = state.CamPitchRad,
		CameraFovDelta = state.CamFovDelta,
		Events = events,
	}
end

return table.freeze(MotorStep)
