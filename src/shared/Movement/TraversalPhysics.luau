--!strict

local Tuning = require(script.Parent.Tuning)
local Types = require(script.Parent.Types)

local TraversalPhysics = {}

local function steerHorizontalDirection(
	currentDir: Vector3,
	desiredDir: Vector3,
	maxRateDeg: number,
	dt: number
): Vector3
	local curFlat = Vector3.new(currentDir.X, 0, currentDir.Z)
	if curFlat.Magnitude <= 1e-4 then
		curFlat = Vector3.new(0, 0, -1)
	else
		curFlat = curFlat.Unit
	end

	local desFlat = Vector3.new(desiredDir.X, 0, desiredDir.Z)
	if desFlat.Magnitude <= 1e-4 or dt <= 0 then
		return curFlat
	end
	desFlat = desFlat.Unit

	local dot = math.clamp(curFlat:Dot(desFlat), -1, 1)
	local crossY = curFlat.X * desFlat.Z - curFlat.Z * desFlat.X
	local signedAngle = math.atan2(crossY, dot)
	local maxStep = math.rad(maxRateDeg) * dt
	local stepAngle = math.clamp(signedAngle, -maxStep, maxStep)

	local cosA = math.cos(stepAngle)
	local sinA = math.sin(stepAngle)
	local rotated = Vector3.new(curFlat.X * cosA - curFlat.Z * sinA, 0, curFlat.X * sinA + curFlat.Z * cosA)
	if rotated.Magnitude <= 1e-4 then
		return curFlat
	end
	return rotated.Unit
end

function TraversalPhysics.CanStartLandingSlide(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot
): (boolean, Vector3, number)
	if state.LandingSlideAuthUntil <= 0 or state.SimTime > state.LandingSlideAuthUntil then
		return false, Vector3.zero, 0
	end

	if not sensors.Grounded then
		return false, Vector3.zero, 0
	end

	if not (input.CrouchHeld or state.SimTime <= state.CrouchBufferUntil) then
		return false, Vector3.zero, 0
	end

	local groundNormal = if sensors.GroundNormal.Magnitude > 1e-4 then sensors.GroundNormal.Unit else Vector3.yAxis
	local relativeVelocity = sensors.Velocity - sensors.GroundVelocity
	local vPlano = relativeVelocity - groundNormal * relativeVelocity:Dot(groundNormal)
	local planeSpeed = vPlano.Magnitude
	if planeSpeed < Tuning.LandingSlideMinSpeed then
		return false, Vector3.zero, 0
	end

	local s0 = math.min(Tuning.LandingSlideMaxSpeed, Tuning.LandingSlideRetain * planeSpeed)
	return true, vPlano / planeSpeed, s0
end

function TraversalPhysics.StepLandingSlide(
	state: Types.MotorState,
	input: Types.InputCommand,
	dt: number,
	groundVelocity: Vector3
): (Vector3, boolean)
	state.LandingSlideSpeed = math.max(0, state.LandingSlideSpeed - Tuning.LandingSlideDecel * dt)
	state.LandingSlideDir =
		steerHorizontalDirection(state.LandingSlideDir, input.MoveWorldDir, Tuning.LandingSlideSteerDeg, dt)

	local finished = state.ModeElapsed >= Tuning.LandingSlideMaxDuration
		or state.LandingSlideSpeed < Tuning.LandingSlideEndSpeed
	return state.LandingSlideDir * state.LandingSlideSpeed + groundVelocity, finished
end

function TraversalPhysics.StepNormalSlide(
	state: Types.MotorState,
	input: Types.InputCommand,
	dt: number
): (Vector3, boolean)
	local t = state.ModeElapsed
	local v0 = state.SlideEntrySpeed
	local speed: number

	if t <= Tuning.SlideHoldPeakTime then
		speed = v0
	else
		local decaySpan = math.max(Tuning.SlideDuration - Tuning.SlideHoldPeakTime, 1e-4)
		local u = math.clamp((t - Tuning.SlideHoldPeakTime) / decaySpan, 0, 1)
		local oneMinusU = 1 - u
		speed = Tuning.SlideEndSpeed + (v0 - Tuning.SlideEndSpeed) * oneMinusU * oneMinusU
	end

	state.SlideDir = steerHorizontalDirection(state.SlideDir, input.MoveWorldDir, Tuning.SlideSteerRateDeg, dt)
	local finished = t >= Tuning.SlideDuration or speed < Tuning.SlideEndSpeed
	return state.SlideDir * speed, finished
end

function TraversalPhysics.TryWallBounce(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot
): (boolean, Vector3?)
	if sensors.Grounded then
		return false, nil
	end

	if not sensors.WallContact.Touching then
		return false, nil
	end

	if state.SimTime < state.WallBounceCooldownUntil then
		return false, nil
	end

	if not (input.JumpPressed or state.SimTime <= state.JumpBufferUntil) then
		return false, nil
	end

	if
		state.WallContactActive
		and sensors.WallContact.PartId ~= nil
		and sensors.WallContact.PartId == state.LastWallPartId
	then
		return false, nil
	end

	local rawNormal = sensors.WallContact.Normal
	if rawNormal.Magnitude <= 1e-4 then
		return false, nil
	end

	local normal = rawNormal.Unit
	if math.abs(normal.Y) > Tuning.WallBounceMaxNormalY then
		return false, nil
	end

	local vel = sensors.Velocity
	local approach = -vel:Dot(normal)
	if approach < Tuning.WallBounceMinApproach then
		return false, nil
	end

	if vel.Y < Tuning.WallBounceMinVelY or vel.Y > Tuning.WallBounceMaxVelY then
		return false, nil
	end

	local normalHorizRaw = Vector3.new(normal.X, 0, normal.Z)
	if normalHorizRaw.Magnitude <= 1e-4 then
		return false, nil
	end

	local normalHoriz = normalHorizRaw.Unit
	local horizVel = Vector3.new(vel.X, 0, vel.Z)
	local tangentHoriz = horizVel - normalHoriz * horizVel:Dot(normalHoriz)
	local outHoriz = tangentHoriz * Tuning.WallBounceTangentRetain + normalHoriz * Tuning.WallBounceOutSpeed

	if outHoriz.Magnitude > Tuning.HookMaxHorizontalSpeed then
		outHoriz = outHoriz.Unit * Tuning.HookMaxHorizontalSpeed
	end

	return true, Vector3.new(outHoriz.X, Tuning.WallBounceUpSpeed, outHoriz.Z)
end

function TraversalPhysics.TrySuperglide(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot
): (boolean, Vector3?)
	if state.Mode ~= "Mantle" or not state.Mantle.Active or not sensors.MantleStillValid then
		return false, nil
	end

	local remaining = state.Mantle.Duration - state.Mantle.Elapsed
	if remaining > Tuning.SuperglideWindow or remaining < 0 then
		return false, nil
	end

	if state.Mantle.MantleId == state.LastConsumedMantleId then
		return false, nil
	end

	local jumpRecent = state.SuperglideJumpTime > 0
		and (state.SimTime - state.SuperglideJumpTime) <= Tuning.SuperglideSeqWindow
	local triggered = (input.JumpPressed and input.CrouchPressed) or (jumpRecent and input.CrouchPressed)
	if not triggered then
		return false, nil
	end

	local rawDir = if input.MoveWorldDir.Magnitude > 1e-4 then input.MoveWorldDir else state.Mantle.ForwardDir
	local flatDir = Vector3.new(rawDir.X, 0, rawDir.Z)
	local dir = if flatDir.Magnitude > 1e-4 then flatDir.Unit else Vector3.new(0, 0, -1)

	local horizSpeed = math.clamp(
		state.Mantle.EntrySpeed * Tuning.SuperglideRetain,
		Tuning.SuperglideMinSpeed,
		Tuning.SuperglideMaxSpeed
	)
	return true, Vector3.new(dir.X * horizSpeed, Tuning.SuperglideUpSpeed, dir.Z * horizSpeed)
end

function TraversalPhysics.StepRail(
	rail: Types.RailContext,
	_input: Types.InputCommand,
	dt: number
): (Vector3, boolean, Vector3)
	if not rail.Active then
		return Vector3.zero, true, Vector3.zero
	end

	local span = rail.EndPos - rail.StartPos
	local totalLen = if rail.Length > 1e-4 then rail.Length else span.Magnitude
	if totalLen <= 1e-4 then
		return Vector3.zero, true, Vector3.zero
	end

	local tangent = span.Unit
	rail.Speed = math.clamp(rail.Speed, Tuning.RailMinSpeed, Tuning.RailMaxSpeed)
	rail.ArcS += rail.Speed * dt

	local finished = rail.ArcS >= totalLen
	return tangent * rail.Speed, finished, tangent
end

function TraversalPhysics.ComputeWingsuitForce(
	input: Types.InputCommand,
	velocity: Vector3,
	mass: number,
	gravity: number
): Vector3
	local horizVel = Vector3.new(velocity.X, 0, velocity.Z)
	local horizSpeed = horizVel.Magnitude
	local speedRatio = math.min(horizSpeed / math.max(Tuning.WingsuitRefSpeed, 1e-4), 1)
	local pitchDown = math.clamp(-input.CameraLook.Y, 0, 1)

	local liftScale = 1 - 0.55 * pitchDown
	local liftForceY = (speedRatio * speedRatio) * Tuning.WingsuitMaxLiftRatio * liftScale * mass * gravity

	local camFwd = Vector3.new(input.CameraForward.X, 0, input.CameraForward.Z)
	local forwardDir = if camFwd.Magnitude > 1e-4 then camFwd.Unit else Vector3.new(0, 0, -1)
	local steerDir = forwardDir
	if input.MoveWorldDir.Magnitude > 1e-4 then
		local blended = forwardDir + input.MoveWorldDir * 0.45
		if blended.Magnitude > 1e-4 then
			steerDir = blended.Unit
		end
	end

	local thrustAccel = 6 + 38 * pitchDown
	local thrustForce = steerDir * (thrustAccel * mass)

	local dragForce = Vector3.zero
	if horizSpeed > 1e-4 then
		local maxHoriz = Tuning.WingsuitMaxHorizontalSpeed
		local overRatio = horizSpeed / maxHoriz
		local dragAccel = 18 * overRatio * overRatio
		if horizSpeed > maxHoriz then
			dragAccel += (horizSpeed - maxHoriz) * 8
		end
		dragForce = -(horizVel / horizSpeed) * (dragAccel * mass)
	end

	local verticalDampY = if velocity.Y < -8 then (-velocity.Y - 8) * 1.2 * mass else 0
	return Vector3.new(thrustForce.X + dragForce.X, liftForceY + verticalDampY, thrustForce.Z + dragForce.Z)
end

return table.freeze(TraversalPhysics)
