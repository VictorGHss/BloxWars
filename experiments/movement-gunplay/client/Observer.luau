local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local function pitch(angle)
	return CFrame.Angles(math.rad(angle), 0, 0)
end

local function pose(character, owner, joints, dt)
	local state = owner:GetAttribute("MovementState")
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
	local raise = if hammer
		then 68 - 58 * swing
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
	if sliding or flat or crouch then
		apply("LeftHip", pitch(if flat then 0 elseif sliding then 78 else 46))
		apply("RightHip", pitch(if flat then 0 elseif sliding then 55 else 46))
		apply("RightKnee", pitch(if flat then -6 else -78))
		apply("LeftKnee", pitch(if crouch then -78 else -10))
	end
end

local function start(localPlayer)
	local cache = {}
	Players.PlayerRemoving:Connect(function(owner)
		cache[owner] = nil
	end)
	RunService.PreSimulation:Connect(function(dt)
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
