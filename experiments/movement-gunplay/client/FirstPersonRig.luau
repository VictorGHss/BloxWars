local Rig = {}

local sleeve = Color3.fromRGB(62, 76, 62)
local cuff = Color3.fromRGB(41, 49, 42)
local glove = Color3.fromRGB(103, 110, 90)
local pants = Color3.fromRGB(69, 76, 66)
local boot = Color3.fromRGB(36, 41, 42)

local poses = {
	Idle = CFrame.identity,
	Walk = CFrame.new(0, -0.02, -0.025),
	Sprint = CFrame.new(0.12, -0.29, 0.17) * CFrame.Angles(-0.26, -0.19, 0.36),
	Slide = CFrame.new(0.07, -0.14, -0.07) * CFrame.Angles(0.1, 0.07, -0.19),
	Dive = CFrame.new(0.12, -0.18, -0.27) * CFrame.Angles(-0.36, 0.16, -0.39),
	Prone = CFrame.new(-0.035, 0.06, -0.1) * CFrame.Angles(0.045, 0, 0),
}

local function piece(parent, name, size, color)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true
	p.CanCollide, p.CanTouch, p.CanQuery, p.CastShadow = false, false, false, false
	p.Parent = parent
	return p
end

local function link(part, start, finish)
	local offset = finish - start
	local center = (start + finish) / 2
	local direction = if offset.Magnitude > 0.0001 then offset.Unit else Vector3.yAxis
	local axis = if math.abs(direction.Z) > 0.95 then Vector3.xAxis else Vector3.zAxis
	local right = direction:Cross(axis).Unit
	part.Size = Vector3.new(part.Size.X, math.max(0.04, offset.Magnitude + 0.045), part.Size.Z)
	part.CFrame = CFrame.fromMatrix(center, right, direction)
end

local function arm(parent, side)
	return {
		upper = piece(parent, side .. "UpperArm", Vector3.new(0.3, 0.6, 0.33), sleeve),
		lower = piece(parent, side .. "Forearm", Vector3.new(0.24, 0.6, 0.25), sleeve),
		wrist = piece(parent, side .. "Cuff", Vector3.new(0.24, 0.12, 0.245), cuff),
		hand = piece(parent, side .. "Hand", Vector3.new(0.19, 0.215, 0.28), glove),
		fingers = piece(parent, side .. "Fingers", Vector3.new(0.115, 0.12, 0.215), cuff),
	}
end

function Rig.Create()
	local model = Instance.new("Model")
	model.Name = "FirstPersonRig"
	local body = Instance.new("Folder")
	body.Name = "LowerBody"
	body.Parent = model
	local legs = {}
	for i, side in { "Left", "Right" } do
		legs[i] = {
			upper = piece(body, side .. "Thigh", Vector3.new(0.54, 0.92, 0.56), pants),
			lower = piece(body, side .. "Shin", Vector3.new(0.42, 0.92, 0.46), cuff),
			boot = piece(body, side .. "Boot", Vector3.new(0.42, 0.34, 0.69), boot),
		}
	end
	return {
		model = model,
		right = arm(model, "Right"),
		left = arm(model, "Left"),
		legs = legs,
		pose = CFrame.identity,
		lowerPose = Vector2.zero,
		phase = 0,
	}
end

function Rig.Reset(rig)
	rig.model.Parent = nil
	rig.pose = CFrame.identity
	rig.lowerPose = Vector2.zero
	rig.phase = 0
end

function Rig.Pose(rig, dt, state, pace, aim)
	rig.phase += dt * (if state == "Sprint" then 15 else 10)
	local movement = math.clamp(pace, 0, 1)
	local amplitude = (if state == "Sprint" then 0.044 else 0.021) * movement * (1 - aim)
	local bob =
		CFrame.new(math.sin(rig.phase * 0.5) * amplitude, math.cos(rig.phase) * amplitude, 0)
	local target = poses[state] * bob
	rig.pose = rig.pose:Lerp(target, 1 - math.exp(-dt * 18))
	return rig.pose
end

local function placeArm(armParts, camera, weapon, target, side)
	local shoulder = camera:PointToWorldSpace(Vector3.new(side * 0.51, -0.52, 0.10))
	local reach = target - shoulder
	if reach.Magnitude < 0.001 then
		return
	end
	-- Bend towards the shoulder's outward and downward pole while the hand stays on its grip.
	local axis = reach.Unit
	local pole = camera:VectorToWorldSpace(Vector3.new(side * 0.48, -0.88, 0.1))
	local lateral = pole - axis * pole:Dot(axis)
	if lateral.Magnitude < 0.001 then
		local fallback = camera.RightVector * side
		lateral = fallback - axis * fallback:Dot(axis)
	end
	local bend = math.sqrt(math.max(0.02, 0.66 ^ 2 - (reach.Magnitude / 2) ^ 2))
	local elbow = (shoulder + target) / 2
		+ (if lateral.Magnitude > 0.001 then lateral.Unit else camera.UpVector) * bend
	local cuffPosition = target:Lerp(elbow, 0.16)
	link(armParts.upper, shoulder, elbow)
	link(armParts.lower, elbow, cuffPosition)
	armParts.wrist.CFrame = armParts.lower.CFrame + (cuffPosition - armParts.lower.Position)
	armParts.hand.CFrame = CFrame.new(target)
		* (weapon - weapon.Position)
		* CFrame.Angles(if side == 1 then -0.1 else 0.2, 0, if side == 1 then -0.1 else -1.15)
	armParts.fingers.CFrame = armParts.hand.CFrame * CFrame.new(-side * 0.08, -0.057, -0.025)
end

function Rig.Render(
	rig,
	camera,
	root,
	humanoid,
	state,
	pace,
	weapon,
	rightGrip,
	leftGrip,
	reload,
	dt
)
	if not root or not humanoid or humanoid.Health <= 0 then
		rig.model.Parent = nil
		return
	end
	if rig.model.Parent ~= camera then
		rig.model.Parent = camera
	end
	rig.model:SetAttribute("Pose", state)
	local view = camera.CFrame
	placeArm(rig.right, view, weapon, rightGrip, 1)
	local reach = leftGrip:Lerp(weapon:PointToWorldSpace(Vector3.new(-0.22, -0.62, 0.04)), reload)
	placeArm(rig.left, view, weapon, reach, -1)

	local forward = Vector3.new(view.LookVector.X, 0, view.LookVector.Z)
	if forward.Magnitude < 0.001 then
		forward = root.CFrame.LookVector
	end
	local flat = CFrame.lookAt(root.Position, root.Position + forward.Unit)
	local visibility = math.clamp((-view.LookVector.Y - 0.25) / 0.24, 0, 1)
	local target = if state == "Dive" or state == "Prone"
		then Vector2.new(0, 1)
		elseif state == "Slide" then Vector2.new(1, 0)
		else Vector2.zero
	rig.lowerPose = rig.lowerPose:Lerp(target, 1 - math.exp(-dt * 15))
	local slide, prone = rig.lowerPose.X, rig.lowerPose.Y
	local floor = -math.max(0.8, humanoid.HipHeight + root.Size.Y * 0.5)
	for i, leg in rig.legs do
		local side = (i * 2 - 3)
		local step = math.sin(rig.phase + i * math.pi)
			* math.clamp(pace, 0, 1)
			* (1 - slide)
			* (1 - prone)
		local hip = flat:PointToWorldSpace(
			Vector3.new(side * 0.31, -0.26 + slide * 0.14, -0.22 + prone * 0.48)
		)
		local knee = flat:PointToWorldSpace(
			Vector3.new(
				side * 0.35,
				floor * 0.49 + slide * 0.19 + math.max(step, 0) * 0.32,
				-0.44 - slide * 0.72 + prone * 1.04 + step * 0.36
			)
		)
		local ankle = flat:PointToWorldSpace(
			Vector3.new(
				side * 0.36,
				floor + 0.23 + math.max(step, 0) * 0.3,
				-0.72 - slide * 1.35 + prone * 1.92 + step * 0.53
			)
		)
		link(leg.upper, hip, knee)
		link(leg.lower, knee, ankle)
		local toe = math.max(step, 0) * 0.39 + slide * 0.68 - prone * 0.65
		leg.boot.CFrame = CFrame.new(ankle + flat.LookVector * 0.13)
			* (flat - flat.Position)
			* CFrame.Angles(toe, -side * 0.1, 0)
		leg.upper.Transparency, leg.lower.Transparency, leg.boot.Transparency =
			1 - visibility, 1 - visibility, 1 - visibility
	end
end

return Rig
