--!strict

local InputFrame = require(script.Parent.InputFrame)
local TraversalPhysics = require(script.Parent.TraversalPhysics)
local Tuning = require(script.Parent.Tuning)
local Types = require(script.Parent.Types)

local StateReducer = {}

local function flatUnit(vec: Vector3, fallback: Vector3): Vector3
	local flat = Vector3.new(vec.X, 0, vec.Z)
	if flat.Magnitude > 1e-4 then
		return flat.Unit
	end
	local fbFlat = Vector3.new(fallback.X, 0, fallback.Z)
	if fbFlat.Magnitude > 1e-4 then
		return fbFlat.Unit
	end
	return Vector3.new(0, 0, -1)
end

local function setMode(state: Types.MotorState, mode: Types.MotorMode)
	if state.Mode ~= mode then
		state.Mode = mode
		state.ModeElapsed = 0
	end
end

function StateReducer.ReleaseHook(state: Types.MotorState, grounded: boolean, events: { Types.StepEvent }?)
	local wasGrappling = state.Mode == "Grapple"
	if not wasGrappling and state.Mode ~= "HookPending" then
		return
	end
	state.Hook.Active = false
	state.Hook.Committed = false
	if wasGrappling then
		state.LandingSlideAuthUntil = state.SimTime + Tuning.LandingSlideAuthDuration
	end
	state.Posture = "Stand"
	setMode(state, if grounded then "Ground" else "Air")
	if events ~= nil then
		table.insert(events, "HookReleased")
	end
end

local function consumeStamina(state: Types.MotorState, cost: number)
	state.Stamina = math.max(0, state.Stamina - cost)
	state.LastAcrobaticTime = state.SimTime
	if state.Stamina <= 0 then
		state.IsExhausted = true
		state.ExhaustedUntil = state.SimTime + Tuning.StaminaExhaustionLockout
	end
end

local function startNormalSlide(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot,
	events: { Types.StepEvent }
)
	local relativeVelocity = sensors.Velocity - sensors.GroundVelocity
	local normal = if sensors.GroundNormal.Magnitude > 1e-4 then sensors.GroundNormal.Unit else Vector3.yAxis
	local horizVel = relativeVelocity - normal * relativeVelocity:Dot(normal)
	local tangSpeed = horizVel.Magnitude
	local dir = if horizVel.Magnitude > 1e-4 then horizVel.Unit else flatUnit(input.MoveWorldDir, state.LastYawForward)

	state.SlideDir = dir
	state.SlideEntrySpeed =
		math.clamp(tangSpeed * Tuning.SlideEntryMult, Tuning.SlideMinEntrySpeed, Tuning.SlideMaxEntrySpeed)
	state.SlideCooldownUntil = state.SimTime + Tuning.SlideCooldown
	state.SlideRollSign = if input.MoveVector.X < -0.1 then -1 else 1
	state.Posture = "Crouch"
	consumeStamina(state, Tuning.StaminaSlideCost)
	setMode(state, "Slide")
	table.insert(events, "SlideStarted")
end

local function startDive(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot,
	events: { Types.StepEvent }
): Vector3
	local dir = if input.MoveWorldDir.Magnitude > 1e-4
		then flatUnit(input.MoveWorldDir, state.LastYawForward)
		else flatUnit(state.LastYawForward, Vector3.new(0, 0, -1))

	state.DiveDir = dir
	state.DiveCooldownUntil = state.SimTime + Tuning.DiveCooldown
	state.DiveGroundIgnoreUntil = state.SimTime + Tuning.DiveGroundIgnoreTime
	state.DiveLandElapsed = 0
	state.DiveStandPending = false
	state.DiveImpactPending = false
	state.SlideRollSign = if input.MoveVector.X < -0.1 then -1 else 1
	state.Posture = "Prone"
	consumeStamina(state, Tuning.StaminaDiveCost)
	setMode(state, "Dive")
	table.insert(events, "DiveStarted")

	local targetVel =
		Vector3.new(dir.X * Tuning.DiveHorizontalSpeed, Tuning.DiveVerticalImpulse, dir.Z * Tuning.DiveHorizontalSpeed)
	return targetVel - sensors.Velocity
end

function StateReducer.CreateInitialState(): Types.MotorState
	return {
		Mode = "Ground",
		Posture = "Stand",
		ModeElapsed = 0,
		SimTime = 0,
		SprintElapsed = 0,
		TacSprintElapsed = 0,
		CoyoteRemaining = 0,
		AirTime = 0,
		FallTime = 0,
		LastYawForward = Vector3.new(0, 0, -1),
		SlideDir = Vector3.new(0, 0, -1),
		SlideEntrySpeed = 0,
		SlideCooldownUntil = 0,
		SlideRollSign = 1,
		LandingSlideAuthUntil = 0,
		LandingSlideJumpUsed = false,
		LandingSlideDir = Vector3.new(0, 0, -1),
		LandingSlideSpeed = 0,
		DiveDir = Vector3.new(0, 0, -1),
		DiveCooldownUntil = 0,
		DiveExitBufferUntil = 0,
		DiveLandElapsed = 0,
		DiveGroundIgnoreUntil = 0,
		DiveStandPending = false,
		ProneBodyForward = Vector3.new(0, 0, -1),
		IsSupine = false,
		SupineBlend = 0,
		JumpBufferUntil = 0,
		CrouchBufferUntil = 0,
		CrouchHoldElapsed = 0,
		CrouchHoldUsed = false,
		WallBounceCooldownUntil = 0,
		LastWallPartId = nil,
		WallContactActive = false,
		SuperglideJumpTime = 0,
		LastConsumedMantleId = 0,
		MantleSeq = 0,
		Stamina = Tuning.StaminaMax,
		IsExhausted = false,
		ExhaustedUntil = 0,
		LastAcrobaticTime = 0,
		HookCooldownUntil = 0,
		Hook = {
			Active = false,
			Committed = false,
			MemberId = nil,
			CellId = nil,
			LocalPoint = nil,
			Mode = "WorldAnchor",
			ActionSeq = 0,
			SpawnEpoch = 0,
			DartOrigin = Vector3.zero,
			DartPosition = Vector3.zero,
			DartDirection = Vector3.new(0, 0, -1),
			DartElapsed = 0,
			AnchorPosition = Vector3.zero,
			AnchorVelocity = Vector3.zero,
			AnchorPart = nil,
			AnchorLocalPoint = nil,
			RestLength = 0,
			Elapsed = 0,
			InitialHorizDir = Vector3.new(0, 0, -1),
			TargetUserId = nil,
			RailId = nil,
			RailStart = nil,
			RailEnd = nil,
		},
		Rail = {
			Active = false,
			RailId = "",
			StartPos = Vector3.zero,
			EndPos = Vector3.zero,
			Length = 0,
			ArcS = 0,
			Speed = Tuning.RailMinSpeed,
		},
		EnemyPull = {
			Active = false,
			PullId = nil,
			TargetPosition = Vector3.zero,
			IsTarget = false,
			Elapsed = 0,
			Duration = Tuning.EnemyPullDuration,
			ClosingSpeed = Tuning.EnemyPullClosingSpeed,
			Share = Tuning.EnemyPullTargetShare,
			StopDistance = Tuning.EnemyPullStopDistance,
		},
		Mantle = {
			Active = false,
			Elapsed = 0,
			Duration = Tuning.MantleDuration,
			StartPos = Vector3.zero,
			TopPos = Vector3.zero,
			EntrySpeed = 0,
			MantleId = 0,
			ForwardDir = Vector3.new(0, 0, -1),
		},
		CamOffsetY = 0,
		CamRollRad = 0,
		CamPitchRad = 0,
		CamFovDelta = 0,
		CurrentHorizontalSpeed = 0,
		DiveImpactPending = false,
	}
end

function StateReducer.UpdateSupine(state: Types.MotorState, input: Types.InputCommand, dt: number)
	if state.Mode == "Prone" then
		local bodyFwd = Vector3.new(state.ProneBodyForward.X, 0, state.ProneBodyForward.Z)
		local camFwd = Vector3.new(input.CameraForward.X, 0, input.CameraForward.Z)
		if bodyFwd.Magnitude > 1e-4 and camFwd.Magnitude > 1e-4 then
			bodyFwd = bodyFwd.Unit
			camFwd = camFwd.Unit
			local dot = math.clamp(bodyFwd:Dot(camFwd), -1, 1)
			local crossY = bodyFwd.X * camFwd.Z - bodyFwd.Z * camFwd.X
			local absDeg = math.abs(math.deg(math.atan2(crossY, dot)))
			if not state.IsSupine and absDeg > Tuning.SupineEnterDeg then
				state.IsSupine = true
			elseif state.IsSupine and absDeg < Tuning.SupineExitDeg then
				state.IsSupine = false
			end
		end
	else
		state.IsSupine = false
	end

	local target = if state.IsSupine then 1 else 0
	local alpha = InputFrame.ExpSmoothAlpha(dt, Tuning.SupineCrossfadeTime)
	state.SupineBlend += (target - state.SupineBlend) * alpha
end

function StateReducer.Reduce(
	state: Types.MotorState,
	input: Types.InputCommand,
	sensors: Types.SensorSnapshot,
	dt: number
): ({ Types.StepEvent }, Vector3?)
	local events: { Types.StepEvent } = {}

	state.SimTime += dt
	state.ModeElapsed += dt

	if input.CameraForward.Magnitude > 1e-4 then
		state.LastYawForward = flatUnit(input.CameraForward, state.LastYawForward)
	end

	if sensors.Grounded or not sensors.WallContact.Touching then
		state.LastWallPartId = nil
		state.WallContactActive = false
	end

	-- Buffers de entrada
	if input.JumpPressed then
		state.JumpBufferUntil = state.SimTime + Tuning.InputBuffer
		if state.Mode == "Mantle" then
			state.SuperglideJumpTime = state.SimTime
		end
	end

	if input.CrouchPressed then
		state.CrouchBufferUntil = state.SimTime + Tuning.LandingSlidePreBuffer
		state.CrouchHoldElapsed = 0
		state.CrouchHoldUsed = false
	end

	if input.CrouchHeld then
		state.CrouchHoldElapsed += dt
	end

	if state.Mode == "Dive" or (state.Mode == "Prone" and state.DiveImpactPending) then
		if input.JumpPressed or input.SprintPressed then
			state.DiveExitBufferUntil = state.SimTime + Tuning.DiveExitBuffer
			state.DiveStandPending = true
		end
	end

	-- Stamina leve
	if state.IsExhausted and state.SimTime >= state.ExhaustedUntil then
		state.IsExhausted = false
	end
	if state.SimTime - state.LastAcrobaticTime >= 0.45 then
		state.Stamina = math.min(Tuning.StaminaMax, state.Stamina + 30 * dt)
	end

	-- Timers de solo/ar e sprint
	local horizVel = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)
	local horizSpeed = horizVel.Magnitude

	if sensors.Grounded then
		state.CoyoteRemaining = Tuning.CoyoteTime
		state.AirTime = 0
		state.FallTime = 0
	else
		state.CoyoteRemaining = math.max(0, state.CoyoteRemaining - dt)
		state.AirTime += dt
		if sensors.Velocity.Y < -1 then
			state.FallTime += dt
		else
			state.FallTime = 0
		end
	end

	if
		state.Mode == "Ground"
		and state.Posture == "Stand"
		and input.SprintHeld
		and not input.ADSHeld
		and input.MoveWorldDir.Magnitude > 0.1
	then
		state.SprintElapsed += dt
		if InputFrame.IsWithinTacSprintCone(input.MoveWorldDir, input.CameraForward) then
			state.TacSprintElapsed = math.min(Tuning.TacSprintDuration, state.TacSprintElapsed + dt)
		else
			state.TacSprintElapsed = 0
		end
	elseif state.Mode ~= "Slide" and state.Mode ~= "Dive" then
		state.SprintElapsed = 0
		state.TacSprintElapsed = 0
	end

	-- Prioridade 1: EnemyPull ativo não bloqueia mira/defesa nem interrompe o reducer

	-- Prioridade 2: HookPending -> Grapple / Rail
	if state.Mode == "HookPending" then
		if not state.Hook.Active or input.HookCancelPressed or state.ModeElapsed >= 1.5 then
			StateReducer.ReleaseHook(state, sensors.Grounded, events)
			return events, nil
		end

		state.Hook.DartElapsed += dt
		local span = state.Hook.AnchorPosition - state.Hook.DartOrigin
		local dist = span.Magnitude
		local travelled = state.Hook.DartElapsed * Tuning.HookDartSpeed
		if dist > 1e-4 then
			local alpha = math.min(travelled / dist, 1)
			state.Hook.DartPosition = state.Hook.DartOrigin + span * alpha
		else
			state.Hook.DartPosition = state.Hook.AnchorPosition
		end

		if state.Hook.Committed and travelled >= dist then
			if state.Hook.Mode == "Rail" and state.Hook.RailStart ~= nil and state.Hook.RailEnd ~= nil then
				local railSpan = state.Hook.RailEnd - state.Hook.RailStart
				state.Rail.Active = true
				state.Rail.RailId = state.Hook.RailId or ""
				state.Rail.StartPos = state.Hook.RailStart
				state.Rail.EndPos = state.Hook.RailEnd
				state.Rail.Length = railSpan.Magnitude
				state.Rail.ArcS = 0
				state.Rail.Speed = math.clamp(horizSpeed, Tuning.RailMinSpeed, Tuning.RailMaxSpeed)
				state.Hook.Active = false
				state.Posture = "Stand"
				setMode(state, "Rail")
			else
				state.Hook.RestLength = (state.Hook.AnchorPosition - sensors.Position).Magnitude
				state.Hook.Elapsed = 0
				state.Hook.InitialHorizDir =
					flatUnit(state.Hook.AnchorPosition - sensors.Position, state.LastYawForward)
				state.Posture = "Stand"
				setMode(state, "Grapple")
				-- Descola do chão ao engatar âncora elevada para iniciar o balanço Pathfinder sem atrito de solo
				if sensors.Grounded and state.Hook.AnchorPosition.Y > sensors.Position.Y + 1 then
					return events, Vector3.new(0, math.max(0, 14 - sensors.Velocity.Y), 0)
				end
			end
		end
		return events, nil
	end

	-- Prioridade 3: Grapple
	if state.Mode == "Grapple" then
		local bounced, bounceVel = TraversalPhysics.TryWallBounce(state, input, sensors)
		if bounced and bounceVel ~= nil then
			StateReducer.ReleaseHook(state, false, events)
			state.WallBounceCooldownUntil = state.SimTime + Tuning.WallBounceCooldown
			state.LastWallPartId = sensors.WallContact.PartId
			state.WallContactActive = true
			state.JumpBufferUntil = 0
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "WallBounced")
			return events, bounceVel - sensors.Velocity
		end

		local distToAnchor = (state.Hook.AnchorPosition - sensors.Position).Magnitude
		if
			state.Hook.Active
			and state.Hook.Committed
			and sensors.MantleAvailable
			and sensors.MantleStillValid
			and distToAnchor <= Tuning.HookLedgeHopDistance
			and state.Hook.AnchorPosition.Y > sensors.Position.Y - 1.5
		then
			local fwd = flatUnit(state.Hook.AnchorPosition - sensors.Position, state.Hook.InitialHorizDir)
			local curHoriz = Vector3.new(sensors.Velocity.X, 0, sensors.Velocity.Z)
			local fwdSpeed = math.max(curHoriz:Dot(fwd), Tuning.HookLedgeHopForwardSpeed)
			local perpHoriz = curHoriz - fwd * curHoriz:Dot(fwd)
			local targetVel = fwd * fwdSpeed
				+ perpHoriz
				+ Vector3.new(0, math.max(sensors.Velocity.Y, Tuning.HookLedgeHopUpSpeed), 0)
			StateReducer.ReleaseHook(state, false, events)
			return events, targetVel - sensors.Velocity
		end

		if
			not state.Hook.Active
			or input.HookCancelPressed
			or input.JumpPressed
			or state.Hook.Elapsed >= Tuning.HookMaxDuration
			or distToAnchor <= Tuning.HookMinLength
		then
			local jumpBoost: Vector3? = nil
			if input.JumpPressed then
				state.JumpBufferUntil = 0
				-- Grapple Jump (Pathfinder): impulso vertical preservando momentum horizontal para LandingSlide
				if sensors.Velocity.Y < 20 then
					jumpBoost = Vector3.new(0, 20 - sensors.Velocity.Y, 0)
				end
			end
			StateReducer.ReleaseHook(state, if jumpBoost ~= nil then false else sensors.Grounded, events)
			return events, jumpBoost
		end
		return events, nil
	end

	-- Prioridade 4: Rail
	if state.Mode == "Rail" then
		if
			not state.Rail.Active
			or sensors.RailBlocked
			or input.JumpPressed
			or state.Rail.ArcS >= state.Rail.Length
		then
			local span = state.Rail.EndPos - state.Rail.StartPos
			local tangent = if span.Magnitude > 1e-4 then span.Unit else state.LastYawForward
			local exitVel = tangent * (state.Rail.Speed * Tuning.RailExitRetain)
			if input.JumpPressed then
				exitVel = Vector3.new(exitVel.X, math.max(exitVel.Y, Tuning.SlideJumpVertical), exitVel.Z)
				state.JumpBufferUntil = 0
			end
			state.Rail.Active = false
			state.LandingSlideAuthUntil = state.SimTime + Tuning.LandingSlideAuthDuration
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "RailExited")
			return events, exitVel - sensors.Velocity
		end
		return events, nil
	end

	-- Prioridade 5: Mantle
	if state.Mode == "Mantle" then
		state.Mantle.Elapsed += dt
		local sgOk, sgVel = TraversalPhysics.TrySuperglide(state, input, sensors)
		if sgOk and sgVel ~= nil then
			state.LastConsumedMantleId = state.Mantle.MantleId
			state.Mantle.Active = false
			state.LandingSlideAuthUntil = state.SimTime + Tuning.LandingSlideAuthDuration
			state.JumpBufferUntil = 0
			state.CrouchBufferUntil = 0
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "Superglided")
			return events, sgVel - sensors.Velocity
		end

		if not state.Mantle.Active or state.Mantle.Elapsed >= state.Mantle.Duration then
			state.Mantle.Active = false
			state.Posture = "Stand"
			setMode(state, if sensors.Grounded then "Ground" else "Air")
		end
		return events, nil
	end

	-- A autorização também vale quando o hook termina já no chão.
	if state.Mode == "Ground" or state.Mode == "Air" then
		local canSlide, dir, speed = TraversalPhysics.CanStartLandingSlide(state, input, sensors)
		if canSlide then
			state.LandingSlideAuthUntil = 0
			state.LandingSlideDir = dir
			state.LandingSlideSpeed = speed
			state.LandingSlideJumpUsed = false
			state.CrouchBufferUntil = 0
			state.Posture = "Crouch"
			setMode(state, "LandingSlide")
			table.insert(events, "SlideStarted")
			return events, nil
		end
	end

	-- Prioridade 6: Air e Wingsuit
	if state.Mode == "Wingsuit" then
		if sensors.Grounded then
			table.insert(events, "WingsuitClosed")
			local canLandingSlide, lsDir, lsSpeed = TraversalPhysics.CanStartLandingSlide(state, input, sensors)
			if canLandingSlide then
				state.LandingSlideAuthUntil = 0
				state.LandingSlideDir = lsDir
				state.LandingSlideSpeed = lsSpeed
				state.LandingSlideJumpUsed = false
				state.CrouchBufferUntil = 0
				state.Posture = "Crouch"
				setMode(state, "LandingSlide")
				table.insert(events, "SlideStarted")
			else
				state.Posture = "Stand"
				setMode(state, "Ground")
				table.insert(events, "Landed")
			end
			return events, nil
		end

		if input.WingsuitTogglePressed or sensors.ClearanceBelow < 4 then
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "WingsuitClosed")
		end
		return events, nil
	end

	if state.Mode == "Air" or state.Mode == "WallBounce" or state.Mode == "Superglide" then
		if sensors.Grounded then
			-- Checa LandingSlide ANTES da frenagem normal ao tocar o chão
			local canLandingSlide, lsDir, lsSpeed = TraversalPhysics.CanStartLandingSlide(state, input, sensors)
			if canLandingSlide then
				state.LandingSlideAuthUntil = 0
				state.LandingSlideDir = lsDir
				state.LandingSlideSpeed = lsSpeed
				state.LandingSlideJumpUsed = false
				state.CrouchBufferUntil = 0
				state.Posture = "Crouch"
				setMode(state, "LandingSlide")
				table.insert(events, "SlideStarted")
				return events, nil
			end

			state.Posture = if input.CrouchHeld and not sensors.CeilingBlockedCrouch then "Crouch" else "Stand"
			setMode(state, "Ground")
			table.insert(events, "Landed")
			return events, nil
		end

		local bounced, bounceVel = TraversalPhysics.TryWallBounce(state, input, sensors)
		if bounced and bounceVel ~= nil then
			state.WallBounceCooldownUntil = state.SimTime + Tuning.WallBounceCooldown
			state.LastWallPartId = sensors.WallContact.PartId
			state.WallContactActive = true
			state.LandingSlideAuthUntil = state.SimTime + Tuning.LandingSlideAuthDuration
			state.JumpBufferUntil = 0
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "WallBounced")
			return events, bounceVel - sensors.Velocity
		end

		if sensors.MantleAvailable and (input.JumpHeld or input.JumpPressed or input.MoveVector.Y > 0.3) then
			state.MantleSeq += 1
			state.Mantle.Active = true
			state.Mantle.Elapsed = 0
			state.Mantle.Duration = Tuning.MantleDuration
			state.Mantle.StartPos = sensors.Position
			state.Mantle.TopPos = sensors.MantleTopPos
			state.Mantle.EntrySpeed = math.max(horizSpeed, Tuning.SprintSpeed)
			state.Mantle.MantleId = state.MantleSeq
			state.Mantle.ForwardDir = flatUnit(-sensors.MantleNormal, state.LastYawForward)
			state.Posture = "Stand"
			setMode(state, "Mantle")
			return events, nil
		end

		if
			input.WingsuitTogglePressed
			and state.FallTime >= Tuning.WingsuitMinFallTime
			and sensors.ClearanceBelow >= Tuning.WingsuitMinClearance
		then
			state.Posture = "Prone"
			setMode(state, "Wingsuit")
			return events, nil
		end

		if (input.JumpPressed or state.SimTime <= state.JumpBufferUntil) and state.CoyoteRemaining > 0 then
			state.CoyoteRemaining = 0
			state.JumpBufferUntil = 0
			local jumpSpeed = if state.IsExhausted then Tuning.ExhaustedJumpSpeed else Tuning.JumpSpeed
			consumeStamina(state, Tuning.StaminaJumpCost)
			return events, Vector3.new(0, jumpSpeed - sensors.Velocity.Y, 0)
		end

		return events, nil
	end

	-- Prioridade 7: Dive
	if state.Mode == "Dive" then
		if state.SimTime >= state.DiveGroundIgnoreUntil and sensors.Grounded and sensors.Velocity.Y <= 1 then
			state.Posture = "Prone"
			state.DiveLandElapsed = 0
			state.DiveStandPending = state.DiveStandPending or input.JumpPressed or input.SprintPressed
			state.DiveImpactPending = true
			state.ProneBodyForward = flatUnit(state.DiveDir, state.LastYawForward)
			setMode(state, "Prone")
			table.insert(events, "DiveLanded")
		end
		return events, nil
	end

	-- Prioridade 8: Slide e LandingSlide (com Slide Cancel instantâneo)
	if state.Mode == "Slide" then
		if not sensors.Grounded then
			state.Posture = "Stand"
			setMode(state, "Air")
			return events, nil
		end

		if input.SprintPressed and state.ModeElapsed >= Tuning.SlideCancelShiftWindow then
			state.Posture = if sensors.CeilingBlockedStand then "Crouch" else "Stand"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		if
			(input.JumpPressed or state.SimTime <= state.JumpBufferUntil)
			and state.ModeElapsed >= Tuning.SlideCancelJumpWindow
			and not sensors.CeilingBlockedStand
		then
			state.JumpBufferUntil = 0
			state.CoyoteRemaining = 0
			consumeStamina(state, Tuning.StaminaJumpCost)
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "SlideCancelled")

			local outHorizSpeed = math.min(horizSpeed * Tuning.SlideJumpRetain, Tuning.SlideJumpCap)
			local targetVel = Vector3.new(
				state.SlideDir.X * outHorizSpeed,
				Tuning.SlideJumpVertical,
				state.SlideDir.Z * outHorizSpeed
			)
			return events, targetVel - sensors.Velocity
		end

		if input.CrouchPressed and state.ModeElapsed >= Tuning.SlideCancelCrouchWindow then
			state.Posture = "Crouch"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		if input.ADSPressed and state.ModeElapsed >= Tuning.SlideCancelADSWindow then
			state.Posture = if sensors.CeilingBlockedStand then "Crouch" else "Stand"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		return events, nil
	end

	if state.Mode == "LandingSlide" then
		if not sensors.Grounded then
			state.Posture = "Stand"
			setMode(state, "Air")
			return events, nil
		end

		if input.SprintPressed and state.ModeElapsed >= Tuning.SlideCancelShiftWindow then
			state.Posture = if sensors.CeilingBlockedStand then "Crouch" else "Stand"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		if
			(input.JumpPressed or state.SimTime <= state.JumpBufferUntil)
			and state.ModeElapsed >= Tuning.LandingSlideJumpMinTime
			and not state.LandingSlideJumpUsed
			and not sensors.CeilingBlockedStand
		then
			state.LandingSlideJumpUsed = true
			state.JumpBufferUntil = 0
			state.CoyoteRemaining = 0
			consumeStamina(state, Tuning.StaminaJumpCost)
			state.Posture = "Stand"
			setMode(state, "Air")
			table.insert(events, "SlideCancelled")

			local outHorizSpeed = state.LandingSlideSpeed * Tuning.LandingSlideJumpRetain
			local targetVel = Vector3.new(
				state.LandingSlideDir.X * outHorizSpeed,
				Tuning.LandingSlideJumpVertical,
				state.LandingSlideDir.Z * outHorizSpeed
			)
			return events, targetVel - sensors.Velocity
		end

		if input.CrouchPressed and state.ModeElapsed >= Tuning.SlideCancelCrouchWindow then
			state.Posture = "Crouch"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		if input.ADSPressed and state.ModeElapsed >= Tuning.SlideCancelADSWindow then
			state.Posture = if sensors.CeilingBlockedStand then "Crouch" else "Stand"
			setMode(state, "Ground")
			table.insert(events, "SlideCancelled")
			return events, nil
		end

		return events, nil
	end

	-- Prioridade 9: Prone (incluindo recovery de Dive em 0.24s)
	if state.Mode == "Prone" then
		-- Usa CoyoteRemaining para evitar que uma piscada de 1 frame do sensor ao pousar do Dive expulse de Prone
		if not sensors.Grounded and state.CoyoteRemaining <= 0 then
			state.DiveImpactPending = false
			state.DiveStandPending = false
			state.Posture = "Stand"
			setMode(state, "Air")
			return events, nil
		end

		if state.DiveImpactPending then
			state.DiveLandElapsed += dt
			if state.SimTime <= state.DiveExitBufferUntil or input.JumpPressed or input.SprintPressed then
				state.DiveStandPending = true
			end

			local totalRecovery = Tuning.DiveRecoveryGroundLock + Tuning.DiveRecoveryStandTime
			if state.DiveLandElapsed >= totalRecovery then
				state.DiveImpactPending = false
				if state.DiveStandPending then
					state.DiveStandPending = false
					state.DiveExitBufferUntil = 0
					if not sensors.CeilingBlockedStand then
						state.Posture = "Stand"
						setMode(state, "Ground")
					elseif not sensors.CeilingBlockedCrouch then
						state.Posture = "Crouch"
						setMode(state, "Ground")
					end
				end
			end
			return events, nil
		end

		if input.JumpPressed or input.SprintPressed then
			if not sensors.CeilingBlockedStand then
				state.Posture = "Stand"
				setMode(state, "Ground")
			elseif not sensors.CeilingBlockedCrouch then
				state.Posture = "Crouch"
				setMode(state, "Ground")
			end
			return events, nil
		end

		if input.CrouchPressed and not sensors.CeilingBlockedCrouch then
			state.Posture = "Crouch"
			setMode(state, "Ground")
		elseif input.WingsuitTogglePressed then
			-- Z no chão alterna saída de Prone (mantendo Z no ar para Wingsuit)
			if not sensors.CeilingBlockedStand then
				state.Posture = "Stand"
				setMode(state, "Ground")
			elseif not sensors.CeilingBlockedCrouch then
				state.Posture = "Crouch"
				setMode(state, "Ground")
			end
		end
		return events, nil
	end

	-- Prioridade 10: Ground
	if not sensors.Grounded then
		setMode(state, "Air")
		return events, nil
	end

	-- LandingSlide a partir de Ground caso o gancho/trilho solte já no chão (sem depender de Sprint/Shift)
	local canGroundLandingSlide, glsDir, glsSpeed = TraversalPhysics.CanStartLandingSlide(state, input, sensors)
	if canGroundLandingSlide then
		state.LandingSlideAuthUntil = 0
		state.LandingSlideDir = glsDir
		state.LandingSlideSpeed = glsSpeed
		state.LandingSlideJumpUsed = false
		state.CrouchBufferUntil = 0
		state.Posture = "Crouch"
		setMode(state, "LandingSlide")
		table.insert(events, "SlideStarted")
		return events, nil
	end

	-- Tecla Z no chão entra em Prone diretamente (GDD 06 / BO6)
	if input.WingsuitTogglePressed then
		state.CrouchHoldUsed = true
		state.Posture = "Prone"
		state.ProneBodyForward = state.LastYawForward
		state.DiveImpactPending = false
		setMode(state, "Prone")
		return events, nil
	end

	-- Dive dedicado (LeftAlt)
	if input.DivePressed and state.Posture == "Stand" and state.SimTime >= state.DiveCooldownUntil then
		local diveImpulse = startDive(state, input, sensors, events)
		return events, diveImpulse
	end

	-- Tecla compartilhada Crouch/Slide/Dive
	local canAcrobaticSprint = state.Posture == "Stand"
		and state.SprintElapsed >= Tuning.SlideMinSprintTime
		and horizSpeed >= Tuning.SlideMinSpeed

	if canAcrobaticSprint then
		if
			input.CrouchHeld
			and not state.CrouchHoldUsed
			and state.CrouchHoldElapsed >= Tuning.DiveHoldThreshold
			and state.SimTime >= state.DiveCooldownUntil
		then
			state.CrouchHoldUsed = true
			local diveImpulse = startDive(state, input, sensors, events)
			return events, diveImpulse
		elseif
			input.CrouchReleased
			and not state.CrouchHoldUsed
			and state.CrouchHoldElapsed < Tuning.DiveHoldThreshold
			and state.SimTime >= state.SlideCooldownUntil
		then
			state.CrouchHoldUsed = true
			startNormalSlide(state, input, sensors, events)
			return events, nil
		end
	else
		if input.CrouchPressed then
			if state.Posture == "Crouch" then
				if not sensors.CeilingBlockedStand then
					state.Posture = "Stand"
				end
			else
				state.Posture = "Crouch"
			end
		elseif input.CrouchHeld and not state.CrouchHoldUsed and state.CrouchHoldElapsed >= 0.30 then
			state.CrouchHoldUsed = true
			state.Posture = "Prone"
			state.ProneBodyForward = state.LastYawForward
			state.DiveImpactPending = false
			setMode(state, "Prone")
			return events, nil
		end
	end

	-- Jump no chão
	if input.JumpPressed or state.SimTime <= state.JumpBufferUntil then
		if not (state.Posture == "Crouch" and sensors.CeilingBlockedStand) then
			state.JumpBufferUntil = 0
			state.CoyoteRemaining = 0
			local jumpSpeed = if state.IsExhausted then Tuning.ExhaustedJumpSpeed else Tuning.JumpSpeed
			consumeStamina(state, Tuning.StaminaJumpCost)
			state.Posture = "Stand"
			setMode(state, "Air")
			return events, Vector3.new(0, jumpSpeed - sensors.Velocity.Y, 0)
		end
	end

	return events, nil
end

return table.freeze(StateReducer)
