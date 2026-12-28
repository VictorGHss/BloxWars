local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local clips = require(script.Parent.LegClips)
local function pitch(angle)
	return CFrame.Angles(math.rad(angle), 0, 0)
end

local function playLegs(character, joints, state, now, apply)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local speed = (root.AssemblyLinearVelocity * Vector3.new(1, 0, 1)).Magnitude
	if joints.state ~= state then
		joints.exit = if joints.state == "Slide" then now else nil
		joints.state, joints.started = state, now
	end
	local elapsed = now - joints.started
	local name = if speed > 2 then "Walk_Loop" else "Idle_Loop"
	local time = joints.clock or 0
	if state == "Slide" then
		name = if elapsed < 0.2 then "Slide_Start" else "Slide_Loop"
		time = if elapsed < 0.2 then elapsed / 0.2 * clips.Slide_Start.duration else elapsed - 0.2
	elseif joints.exit and now - joints.exit < 0.16 then
		name = "Slide_Exit"
		time = (now - joints.exit) / 0.16 * clips.Slide_Exit.duration
	elseif state == "Agachado" then
		name = if speed > 2 then "Crouch_Fwd_Loop" else "Crouch_Idle_Loop"
	elseif state == "Sprint" then
		name = "Sprint_Loop"
	end
	local clip = clips[name]
	local cursor = (time % clip.duration) / clip.duration * (#clip.frames - 1)
	local first = math.floor(cursor) + 1
	for i, joint in { "LeftHip", "LeftKnee", "RightHip", "RightKnee" } do
		local a, b = clip.frames[first][i], clip.frames[first + 1][i]
		local angle = a + (b - a) * (cursor % 1)
		if i % 2 == 1 then
			angle -= joints.lean
		end
		apply(joint, pitch(angle))
	end
end

-- Solve in the torso frame. Both joint classes expose Transform but use
-- different bind frames. Keep the authored attachments and joint offsets.
local function bind(joint)
	if joint:IsA("Motor6D") then
		return joint.C0, joint.C1
	end
	return joint.Attachment0.CFrame, joint.Attachment1.CFrame
end

local function align(from, to)
	local axis = from:Cross(to)
	if axis.Magnitude < 0.0001 then
		return CFrame.identity
	end
	return CFrame.fromAxisAngle(axis.Unit, from:Angle(to))
end

local function reach(joints, side, target, orientation)
	local shoulder, elbow, wrist =
		joints[side .. "Shoulder"], joints[side .. "Elbow"], joints[side .. "Wrist"]
	local s0, s1 = bind(shoulder)
	local e0, e1 = bind(elbow)
	local w0, w1 = bind(wrist)
	local upper = e0.Position - s1.Position
	local lower = w0.Position - e1.Position
	local a, b = upper.Magnitude, lower.Magnitude
	local offset = target - s0.Position
	if offset.Magnitude < 0.001 or a < 0.01 or b < 0.01 then
		return
	end
	local dir = offset.Unit
	local length = math.clamp(offset.Magnitude, math.abs(a - b) + 0.001, a + b - 0.001)
	local axis = Vector3.new(if side == "Right" then 0.65 else -0.65, -1, 0.15)
	local pole = axis - dir * axis:Dot(dir)
	if pole.Magnitude < 0.001 then
		return
	end
	local projection = (length * length + a * a - b * b) / (2 * length)
	local bend = dir * projection
		+ pole.Unit * math.sqrt(math.max(0, a * a - projection * projection))
	local upperRotation = align(upper, bend)
	local lowerRotation = align(lower, dir * length - bend)
	shoulder.Transform = s0.Rotation:Inverse() * upperRotation * s1.Rotation
	elbow.Transform = (upperRotation * e0.Rotation):Inverse() * lowerRotation * e1.Rotation
	wrist.Transform = (lowerRotation * w0.Rotation):Inverse() * orientation * w1.Rotation
end

local function gripRifle(character, joints, angle, reloading, kick)
	local hand = character:FindFirstChild("RightHand")
	local left = character:FindFirstChild("LeftHand")
	local socket = hand and hand:FindFirstChild("RightGripAttachment")
	if not socket or not left then
		return
	end
	for _, name in
		{ "RightShoulder", "LeftShoulder", "RightElbow", "LeftElbow", "RightWrist", "LeftWrist" }
	do
		if not joints[name] or not joints[name].Parent then
			local joint = character:FindFirstChild(name, true)
			if not joint or not (joint:IsA("Motor6D") or joint:IsA("AnimationConstraint")) then
				return
			end
			joints[name] = joint
		end
		-- Attachments can replicate after the constraint or disappear first on death.
		local joint = joints[name]
		if
			joint:IsA("AnimationConstraint") and (not joint.Attachment0 or not joint.Attachment1)
		then
			return
		end
	end
	local aim = pitch(angle)
	local palm = aim * Vector3.new(0.31, 0.34, -0.86 + 0.08 * kick)
	local handRotation = aim * pitch(90)
	local _, rightWrist = bind(joints.RightWrist)
	reach(
		joints,
		"Right",
		palm + handRotation * (rightWrist.Position - socket.Position),
		handRotation
	)
	local _, leftWrist = bind(joints.LeftWrist)
	local support = if reloading
		then Vector3.new(-0.12, -0.28, -0.27)
		else Vector3.new(-0.18, 0.04, -1.04)
	local supportRotation = handRotation * CFrame.Angles(0, 0, -0.65)
	reach(
		joints,
		"Left",
		palm + aim * support + supportRotation * leftWrist.Position,
		supportRotation
	)
end

local function pose(character, owner, joints, dt)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	joints.clock = (joints.clock or 0)
		+ dt * (if owner:GetAttribute("MovementState") == "Sprint" then 1.45 else 1)
	local state = owner:GetAttribute("MovementState") or "Normal"
	local flat = state == "Dive" or state == "Deitado"
	local sliding = state == "Slide"
	local crouch = state == "Agachado"
	local now = workspace:GetServerTimeNow()
	local kick = math.clamp(1 - (now - (character:GetAttribute("ShotAt") or 0)) / 0.15, 0, 1)
	local swing = math.sin(
		math.pi * math.clamp((now - (character:GetAttribute("SwingAt") or 0)) / 0.44, 0, 1)
	)
	local reload = owner:GetAttribute("Reloading")
	local hammer = owner:GetAttribute("EquippedTool") == "Sledge"
	local lean = if flat
		then -78
		elseif sliding then 30
		elseif crouch then -18
		elseif state == "Sprint" then -12
		else 0
	local throwPhase = (now - (character:GetAttribute("ThrowAt") or 0)) / 0.48
	local throwing = throwPhase >= 0 and throwPhase < 1
	local raise = if throwing
		then 85 + 68 * math.sin(math.pi * throwPhase)
		elseif hammer then 68 - 58 * swing
		elseif reload then 66
		elseif state == "Sprint" then 58
		else 85 + kick * 6
	local function apply(name, transform)
		local joint = joints[name]
		if not joint or not joint.Parent then
			joint = character:FindFirstChild(name, true)
			if not joint or not (joint:IsA("Motor6D") or joint:IsA("AnimationConstraint")) then
				return
			end
			joints[name] = joint
		end
		joint.Transform = transform
	end
	local alpha = 1 - math.exp(-dt * 16)
	joints.lean += (lean - joints.lean) * alpha
	joints.raise += (raise - joints.raise) * alpha
	apply("Root", pitch(joints.lean))
	apply("Neck", pitch(-joints.lean * 0.75))
	apply("RightShoulder", pitch(joints.raise - joints.lean) * CFrame.Angles(0, 0.22, 0))
	apply(
		"LeftShoulder",
		pitch((if state == "Gancho" then 132 elseif reload then 55 else 86) - joints.lean)
			* CFrame.Angles(0, -0.48, 0)
	)
	if not hammer and state ~= "Gancho" and not throwing then
		local aim = owner:GetAttribute("AimPitch") or 0
		gripRifle(character, joints, joints.raise - 85 - joints.lean + aim, reload, kick)
	else
		apply("RightElbow", CFrame.identity)
		apply("LeftElbow", CFrame.identity)
		apply("RightWrist", CFrame.identity)
		apply("LeftWrist", CFrame.identity)
	end
	if flat then
		apply("LeftHip", pitch(0))
		apply("RightHip", pitch(0))
		apply("RightKnee", pitch(-6))
		apply("LeftKnee", pitch(-10))
	else
		playLegs(character, joints, state, now, apply)
	end
end

local function start(localPlayer)
	local cache = {}
	local botJoints = setmetatable({}, { __mode = "k" })
	Players.PlayerRemoving:Connect(function(owner)
		cache[owner] = nil
	end)
	RunService.PreSimulation:Connect(function(dt)
		local map = workspace:FindFirstChild("IlhaDePedraNegra")
		local bots = map and map:FindFirstChild("Bots")
		if bots then
			for _, bot in bots:GetChildren() do
				local root = bot.PrimaryPart
				if
					root
					and (root.Position - workspace.CurrentCamera.CFrame.Position).Magnitude
						< 260
				then
					if not botJoints[bot] then
						botJoints[bot] = { lean = 0, raise = 0 }
					end
					pose(bot, bot, botJoints[bot], dt)
				end
			end
		end
		for _, owner in Players:GetPlayers() do
			local character = owner.Character
			if not character then
				continue
			end
			if owner == localPlayer then
				for _, name in { "ThirdPersonSledge", "ThirdPersonRifle" } do
					local weapon = character:FindFirstChild(name)
					if weapon then
						for _, part in weapon:GetChildren() do
							if part:IsA("BasePart") then
								part.LocalTransparencyModifier = 1
							end
						end
					end
				end
			else
				if not cache[owner] or cache[owner].character ~= character then
					cache[owner] = { character = character, lean = 0, raise = 0 }
				end
				pose(character, owner, cache[owner], dt)
			end
		end
	end)
end
return { start = start }
