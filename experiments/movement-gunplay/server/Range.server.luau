local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local Combat = require(script.Parent.Combat)
local shared = ReplicatedStorage.FpsSpike
local rifle = require(shared.Rifle)
local range = Instance.new("Folder")
range.Name = "FpsRange"
range.Parent = workspace

local function block(name, position, size, color, spawn)
	local part = if spawn then Instance.new("SpawnLocation") else Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.Position = position
	part.Color = color
	part.Material = Enum.Material.Concrete
	part.Parent = range
	return part
end

local concrete = Color3.fromRGB(72, 90, 96)
local accent = Color3.fromRGB(80, 190, 175)
block("Floor", Vector3.new(0, -1, -20), Vector3.new(110, 2, 150), concrete)
block("Start", Vector3.new(0, 0.25, 17), Vector3.new(9, 0.5, 7), accent, true).Duration = 0
block("Stop", Vector3.new(0, 8, -73), Vector3.new(106, 16, 2), concrete)
block("Cover", Vector3.new(17, 3, -18), Vector3.new(8, 6, 2), concrete)
for step = 1, 4 do
	block(
		"Step",
		Vector3.new(-18, step * 0.6, 3 - step * 3),
		Vector3.new(9, step * 1.2, 3),
		concrete
	)
end
block("Landing", Vector3.new(-18, 2, -20), Vector3.new(9, 4, 8), concrete)
block("JumpGap", Vector3.new(-18, 2, -31), Vector3.new(9, 4, 7), accent)
local targets = {}
for index, position in
	{ Vector3.new(0, 3.5, -28), Vector3.new(-31, 3.5, -37), Vector3.new(17, 3.5, -28) }
do
	local target = block("Target" .. index, position, Vector3.new(4, 6, 1), accent)
	target:SetAttribute("Health", 100)
	targets[target] = true
end

Combat.Start({
	WorldHit = function(result)
		local part = result.Instance
		if not targets[part] or part:GetAttribute("Health") <= 0 then
			return false
		end
		local health = math.max(part:GetAttribute("Health") - rifle.Damage, 0)
		part:SetAttribute("Health", health)
		part.Color = accent:Lerp(Color3.fromRGB(240, 109, 68), 1 - health / 100)
		if health == 0 then
			task.delay(3, function()
				part:SetAttribute("Health", 100)
				part.Color = accent
			end)
		end
		return true
	end,
})
