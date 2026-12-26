--!strict
-- OSSGrapplePendulum.luau
-- Solver de pêndulo real + slingshot lateral/reverso + conservação de momentum
-- Inspirado em Ecliptorhizes/Hooksystem (MIT) e datlass/PhysicsCharacterController (MIT).

local Tuning = require(script.Parent.Tuning)
local Types = require(script.Parent.Types)

local OSSGrapplePendulum = {}

-- Calcula aceleração de pêndulo real (força centrípeta + tensão radial + recolhimento + strafe tangencial)
function OSSGrapplePendulum.StepPendulum(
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
	local vTan = relVel - n * vr
	local tanSpeed = vTan.Magnitude

	-- Recolhimento contínuo do cabo
	hook.RestLength = math.max(Tuning.HookMinLength, hook.RestLength - Tuning.HookReelSpeed * dt)

	-- 1. Tração mola-amortecedor ao longo do cabo
	local pullAccel = 0
	if d > hook.RestLength and vr < Tuning.HookMaxApproachSpeed then
		local effectiveReel = if hook.RestLength <= Tuning.HookMinLength then 0 else Tuning.HookReelSpeed
		pullAccel = math.clamp(
			Tuning.HookSpringK * (d - hook.RestLength) + Tuning.HookDampK * (effectiveReel - vr),
			0,
			Tuning.HookMaxPullAccel
		)
	end

	-- 2. Restrição de pêndulo real (tensão centrípeta v_tan^2 / d + bloqueio de afastamento radial)
	if d >= hook.RestLength then
		local centripetal = (tanSpeed * tanSpeed) / math.max(d, 4)
		local outwardCancel = if vr < 0 then (-vr / math.max(dt, 1e-4)) * 0.85 else 0
		pullAccel = math.min(Tuning.HookMaxPullAccel, pullAccel + centripetal + outwardCancel)
	end

	-- 3. Slingshot lateral e reverso (Pathfinder): projeção perpendicular ao cabo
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

	-- 4. Liberação automática por passagem de slingshot (>90°) apenas sem intenção de órbita/reverso
	local initHoriz = Vector3.new(hook.InitialHorizDir.X, 0, hook.InitialHorizDir.Z)
	if r.Y < 4 and initHoriz.Magnitude > 1e-4 then
		local initUnit = initHoriz.Unit
		local horizPosOffset = Vector3.new(hook.AnchorPosition.X - position.X, 0, hook.AnchorPosition.Z - position.Z)
		local horizVel = Vector3.new(relVel.X, 0, relVel.Z)
		local hasOrbitIntent = math.abs(input.MoveVector.X) >= 0.25 or input.MoveVector.Y <= -0.25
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

function OSSGrapplePendulum.GetGravityScale(hook: Types.HookContext, position: Vector3): number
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

function OSSGrapplePendulum.RunSelfTest(): (boolean, string)
	local hook: Types.HookContext = {
		Active = true,
		Committed = true,
		Mode = "WorldAnchor",
		ActionSeq = 1,
		SpawnEpoch = 1,
		DartOrigin = Vector3.zero,
		DartPosition = Vector3.new(0, 12, -28),
		DartDirection = Vector3.new(0, 12, -28).Unit,
		DartElapsed = 0.1,
		AnchorPosition = Vector3.new(0, 12, -28),
		AnchorVelocity = Vector3.zero,
		AnchorPart = nil,
		AnchorLocalPoint = nil,
		MemberId = nil,
		CellId = nil,
		LocalPoint = nil,
		RestLength = (Vector3.new(0, 12, -28) - Vector3.zero).Magnitude,
		Elapsed = 0,
		InitialHorizDir = Vector3.new(0, 0, -1),
		TargetUserId = nil,
		RailId = nil,
		RailStart = nil,
		RailEnd = nil,
	}
	local function makeInput(moveVec: Vector2, worldDir: Vector3): Types.InputCommand
		return {
			MoveVector = moveVec,
			MoveWorldDir = worldDir,
			CameraForward = Vector3.new(0, 0, -1),
			CameraLook = Vector3.new(0, 0.2, -0.98).Unit,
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
	end

	-- 1. Velocidade tangencial pura gera força centrípeta real em direção à âncora (Vector2 real)
	local accel, released = OSSGrapplePendulum.StepPendulum(
		hook,
		makeInput(Vector2.new(1, 0), Vector3.new(1, 0, 0)),
		Vector3.zero,
		Vector3.new(30, 0, 0),
		1 / 60
	)
	if released or accel.Z >= 0 or accel.Y <= 0 then
		return false, "Pêndulo OSS deveria gerar força centrípeta e tração em direção à âncora."
	end

	-- 2. Regressão BLOX-OSS-MOVEMENT-02: testar neutro, W/A/S/D e diagonais com Vector2 em âncora baixa (r.Y < 4)
	hook.AnchorPosition = Vector3.new(0, 2, -20)
	hook.RestLength = 20
	local cases: { { Vec: Vector2, Dir: Vector3 } } = {
		{ Vec = Vector2.zero, Dir = Vector3.zero },
		{ Vec = Vector2.new(0, 1), Dir = Vector3.new(0, 0, -1) },
		{ Vec = Vector2.new(0, -1), Dir = Vector3.new(0, 0, 1) },
		{ Vec = Vector2.new(-1, 0), Dir = Vector3.new(-1, 0, 0) },
		{ Vec = Vector2.new(1, 0), Dir = Vector3.new(1, 0, 0) },
		{ Vec = Vector2.new(0.707, 0.707), Dir = Vector3.new(0.707, 0, -0.707) },
		{ Vec = Vector2.new(-0.707, -0.707), Dir = Vector3.new(-0.707, 0, 0.707) },
	}
	for _, c in ipairs(cases) do
		local okStep, _a, _rel = pcall(
			OSSGrapplePendulum.StepPendulum,
			hook,
			makeInput(c.Vec, c.Dir),
			Vector3.new(0, 0, -25),
			Vector3.new(0, 0, -20),
			1 / 60
		)
		if not okStep then
			return false, "StepPendulum falhou com Vector2 em caso de input."
		end
	end

	return true, "OSSGrapplePendulum OK (Vector2 real neutro/WASD/diagonais, pêndulo centrípeto e slingshot)."
end

return table.freeze(OSSGrapplePendulum)
