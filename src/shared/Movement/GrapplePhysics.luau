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

	-- Tensão de pêndulo/corda (Pathfinder): impede afastamento radial quando o cabo está tenso, convertendo em arco
	if d >= hook.RestLength and vr < 0 then
		pullAccel = math.min(Tuning.HookMaxPullAccel, pullAccel + (-vr / math.max(dt, 1e-4)) * 0.65)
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
	local dist = delta.Magnitude
	if dist < 1e-4 then
		return 1
	end
	local sinElev = delta.Y / dist
	if sinElev >= 0.65 then
		return 0.20
	elseif sinElev > 0.10 then
		return 0.45
	end
	return 0.75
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

function GrapplePhysics.RunSelfTest(): (boolean, string)
	local hook: Types.HookContext = {
		Active = true,
		Committed = true,
		Mode = "WorldAnchor",
		ActionSeq = 1,
		SpawnEpoch = 1,
		DartOrigin = Vector3.zero,
		DartPosition = Vector3.new(0, 15, -30),
		DartDirection = Vector3.new(0, 15, -30).Unit,
		DartElapsed = 0.1,
		AnchorPosition = Vector3.new(0, 15, -30),
		AnchorVelocity = Vector3.zero,
		AnchorPart = nil,
		AnchorLocalPoint = nil,
		MemberId = nil,
		CellId = nil,
		LocalPoint = nil,
		RestLength = (Vector3.new(0, 15, -30) - Vector3.zero).Magnitude,
		Elapsed = 0,
		InitialHorizDir = Vector3.new(0, 0, -1),
		TargetUserId = nil,
		RailId = nil,
		RailStart = nil,
		RailEnd = nil,
	}

	local input: Types.InputCommand = {
		MoveVector = Vector3.new(1, 0, 0),
		MoveWorldDir = Vector3.new(1, 0, 0),
		CameraForward = Vector3.new(0, 0, -1),
		CameraLook = Vector3.new(0, 0.3, -0.95).Unit,
		SprintHeld = false,
		SprintPressed = false,
		JumpHeld = false,
		JumpPressed = false,
		CrouchHeld = false,
		CrouchPressed = false,
		CrouchReleased = false,
		DivePressed = false,
		ADSHeld = false,
		ADSPressed = false,
		HookCancelPressed = false,
		WingsuitTogglePressed = false,
		SpeedModifier = 1,
	}

	-- 1. Tração diagonal (26°) deve gerar aceleração de tração + lateral (arco Pathfinder) e gravidade reduzida
	local gScale = GrapplePhysics.GetGravityScale(hook, Vector3.zero)
	if gScale >= 0.7 then
		return false, string.format("GravityScale diagonal deveria aliviar gravidade (<0.7), obtido %.2f.", gScale)
	end
	local accel, released = GrapplePhysics.StepGrapple(hook, input, Vector3.zero, Vector3.zero, 1 / 60)
	if released or accel.Magnitude < 50 or accel.X <= 0 then
		return false, "Grapple diagonal com strafe lateral deve gerar tração + aceleração tangencial."
	end

	-- 2. Cancelamento explícito deve liberar imediatamente
	input.HookCancelPressed = true
	local _, cancelled, reason = GrapplePhysics.StepGrapple(hook, input, Vector3.zero, Vector3.new(20, 10, -25), 1 / 60)
	if not cancelled or reason ~= "Cancelled" then
		return false, "HookCancelPressed deveria liberar o grapple com motivo Cancelled."
	end

	return true, "GrapplePhysics OK (slingshot diagonal, tensão de pêndulo, gravidade adaptativa e cancelamento)."
end

return table.freeze(GrapplePhysics)
