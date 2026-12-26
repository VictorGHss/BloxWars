--!strict

local Tuning = require(script.Parent.Tuning)
local Types = require(script.Parent.Types)

local GrapplePhysics = {}

function GrapplePhysics.StepGrapple(
	hook: Types.HookContext,
	input: Types.InputCommand,
	position: Vector3,
	velocity: Vector3,
	dt: number
): (Vector3, boolean, string?)
	if not hook.Active then
		return Vector3.zero, true, "Inactive"
	end

	if input.HookCancelPressed then
		return Vector3.zero, true, "Cancelled"
	end

	hook.Elapsed += dt
	if hook.Elapsed >= Tuning.HookMaxDuration then
		return Vector3.zero, true, "MaxDuration"
	end

	local r = hook.AnchorPosition - position
	local d = r.Magnitude
	if d <= Tuning.HookMinLength or d < 1e-4 then
		return Vector3.zero, true, "ReachedAnchor"
	end

	local n = r / d
	local relVel = velocity - hook.AnchorVelocity
	local vr = relVel:Dot(n)

	hook.RestLength = math.max(Tuning.HookMinLength, hook.RestLength - Tuning.HookReelSpeed * dt)

	local pullAccel = 0
	if d > hook.RestLength and vr < Tuning.HookMaxApproachSpeed then
		local effectiveReel = if hook.RestLength <= Tuning.HookMinLength then 0 else Tuning.HookReelSpeed
		pullAccel = math.clamp(
			Tuning.HookSpringK * (d - hook.RestLength) + Tuning.HookDampK * (effectiveReel - vr),
			0,
			Tuning.HookMaxPullAccel
		)
	end

	local latAccel = Vector3.zero
	local desired = input.MoveWorldDir
	local perp = desired - n * desired:Dot(n)
	local perpMag = perp.Magnitude
	if perpMag > 0.05 then
		local w = perp / perpMag
		local targetLatSpeed = Tuning.HookMaxHorizontalSpeed
		local addSpeed = math.min(Tuning.HookLateralAccel * dt, math.max(0, targetLatSpeed - relVel:Dot(w)))
		latAccel = w * (addSpeed / math.max(dt, 1e-4))
	end

	-- Apenas solta em SlingshotPass para cabos horizontais; nunca durante rapel vertical
	local initHoriz = Vector3.new(hook.InitialHorizDir.X, 0, hook.InitialHorizDir.Z)
	if r.Y < 3 and initHoriz.Magnitude > 1e-4 then
		local initUnit = initHoriz.Unit
		local horizPosOffset = Vector3.new(hook.AnchorPosition.X - position.X, 0, hook.AnchorPosition.Z - position.Z)
		local horizVel = Vector3.new(relVel.X, 0, relVel.Z)
		local hasOrbitIntent = math.abs(input.MoveVector.X) >= 0.25
		if horizPosOffset:Dot(initUnit) < 0 and horizVel:Dot(initUnit) > 10 and not hasOrbitIntent then
			return Vector3.zero, true, "SlingshotPass"
		end
	end

	local accel = n * pullAccel + latAccel
	local horizontal = Vector3.new(velocity.X, 0, velocity.Z)
	local predicted = horizontal + Vector3.new(accel.X, 0, accel.Z) * dt
	if dt > 0 and predicted.Magnitude > Tuning.HookMaxHorizontalSpeed then
		local correction = (predicted.Unit * Tuning.HookMaxHorizontalSpeed - horizontal) / dt
		accel = Vector3.new(correction.X, accel.Y, correction.Z)
	end
	return accel, false, nil
end

function GrapplePhysics.GetGravityScale(hook: Types.HookContext, position: Vector3): number
	local delta = hook.AnchorPosition - position
	local horizontal = Vector3.new(delta.X, 0, delta.Z).Magnitude
	return if delta.Y > 0 and delta.Y > horizontal * 1.5 then 0.35 else 1
end

function GrapplePhysics.StepEnemyPull(
	pull: Types.EnemyPullContext,
	position: Vector3,
	velocity: Vector3,
	dt: number
): (Vector3, boolean)
	if not pull.Active or pull.Elapsed >= pull.Duration then
		return Vector3.zero, true
	end

	pull.Elapsed += dt

	local r = pull.TargetPosition - position
	local d = r.Magnitude
	if d <= pull.StopDistance or d < 1e-4 then
		return Vector3.zero, true
	end

	local n = r / d
	local targetSpeed = pull.ClosingSpeed * pull.Share
	local addSpeed = math.min(math.max(0, targetSpeed - velocity:Dot(n)), 180 * math.max(dt, 0))
	return n * addSpeed, false
end

return table.freeze(GrapplePhysics)
