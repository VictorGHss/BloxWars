--!strict

local Tuning = require(script.Parent.Tuning)

local InputFrame = {}

function InputFrame.ApplyDeadzone(raw: Vector2, deadzone: number?): Vector2
	local dz = math.clamp(if deadzone ~= nil then deadzone else Tuning.AnalogDeadzone, 0, 0.99)
	local mag = raw.Magnitude
	if mag <= dz then
		return Vector2.zero
	end

	local scaled = math.min((mag - dz) / (1 - dz), 1)
	return (raw / mag) * scaled
end

function InputFrame.ProjectCameraAxes(
	cameraCFrame: CFrame,
	fallbackForward: Vector3
): (Vector3, Vector3)
	local look = cameraCFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	local forwardFlat: Vector3

	if flatLook.Magnitude > 1e-4 then
		forwardFlat = flatLook.Unit
	else
		local fallbackFlat = Vector3.new(fallbackForward.X, 0, fallbackForward.Z)
		if fallbackFlat.Magnitude > 1e-4 then
			forwardFlat = fallbackFlat.Unit
		else
			forwardFlat = Vector3.new(0, 0, -1)
		end
	end

	local rightRaw = forwardFlat:Cross(Vector3.yAxis)
	local rightFlat = if rightRaw.Magnitude > 1e-4 then rightRaw.Unit else Vector3.new(1, 0, 0)
	return forwardFlat, rightFlat
end

function InputFrame.ComputeWorldMoveDir(
	moveVec: Vector2,
	camForward: Vector3,
	camRight: Vector3
): Vector3
	local raw = camForward * moveVec.Y + camRight * moveVec.X
	local flat = Vector3.new(raw.X, 0, raw.Z)
	if flat.Magnitude <= 1e-4 then
		return Vector3.zero
	end
	return flat.Unit
end

function InputFrame.ComputeOmnisprintSpeed(
	moveDir: Vector3,
	camForward: Vector3,
	baseSprintSpeed: number?
): number
	local base = if baseSprintSpeed ~= nil then baseSprintSpeed else Tuning.SprintSpeed
	local flatMove = Vector3.new(moveDir.X, 0, moveDir.Z)
	local flatFwd = Vector3.new(camForward.X, 0, camForward.Z)
	if flatMove.Magnitude <= 1e-4 or flatFwd.Magnitude <= 1e-4 then
		return base
	end

	local dot = math.clamp(flatMove.Unit:Dot(flatFwd.Unit), -1, 1)
	return base * (0.95 + 0.05 * dot)
end

function InputFrame.IsWithinTacSprintCone(
	moveDir: Vector3,
	camForward: Vector3,
	coneDeg: number?
): boolean
	local flatMove = Vector3.new(moveDir.X, 0, moveDir.Z)
	local flatFwd = Vector3.new(camForward.X, 0, camForward.Z)
	if flatMove.Magnitude <= 1e-4 or flatFwd.Magnitude <= 1e-4 then
		return false
	end

	local deg = if coneDeg ~= nil then coneDeg else Tuning.TacSprintConeDeg
	local cosThreshold = math.cos(math.rad(deg))
	return flatMove.Unit:Dot(flatFwd.Unit) >= cosThreshold
end

function InputFrame.ExpSmoothAlpha(dt: number, tau: number): number
	if dt <= 0 then
		return 0
	end
	return 1 - math.exp(-dt / math.max(tau, 1e-4))
end

return table.freeze(InputFrame)
