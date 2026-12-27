--!strict

if not game:GetService("RunService"):IsStudio() or workspace:FindFirstChild("DestructibleBuildings") then
	return
end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Vox = require(script.Parent.VoxBreakerDemoBuilder)
local Vex = require(script.Parent.VexDemoBuilder)

local targets = {
	Wall = Vector3.new(-36, 2.75, 0),
	House = Vector3.new(0, 2.75, -7),
	Roof = Vector3.new(0, 10.75, 0),
	Building = Vector3.new(44, 2.75, -8),
	Upper = Vector3.new(44, 14, -8),
}
local arenas = {
	VoxBreaker = { builder = Vox, origin = Vector3.new(160, 50, 0), color = Color3.fromRGB(0, 115, 178), root = nil :: Folder? },
	Vex = { builder = Vex, origin = Vector3.new(160, 50, 85), color = Color3.fromRGB(166, 77, 0), root = nil :: Folder? },
}

local function part(name: string, size: Vector3, position: Vector3, color: Color3): Part
	local result = Instance.new("Part")
	result.Name = name
	result.Size = size
	result.Position = position
	result.Anchored = true
	result.Color = color
	result.Parent = workspace
	return result
end

for name, arena in arenas do
	arena.root = arena.builder.Build(arena.origin)
	part(name .. "Floor", Vector3.new(120, 1, 46), arena.origin + Vector3.new(4, -0.5, 0), Color3.fromRGB(77, 90, 100))
	local board = part(name .. "Sign", Vector3.new(12, 3, 0.5), arena.origin + Vector3.new(-16, 3, -10), arena.color)
	local sign = Instance.new("SurfaceGui")
	sign.Face = Enum.NormalId.Back
	sign.Parent = board
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextScaled = true
	label.TextColor3 = Color3.new(1, 1, 1)
	label.Text = name
	label.Parent = sign
end

-- A generated Rojo place has no authored spawn.
if not workspace:FindFirstChildWhichIsA("SpawnLocation", true) then
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "DestructionComparisonSpawn"
	spawn.Position = arenas.VoxBreaker.origin + Vector3.new(-36, 0.1, 17)
	spawn.Size = Vector3.new(6, 0.2, 6)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Parent = workspace
end

local function measure(arena, targetName: string, position: Vector3): (number, number, number)
	local filter = RaycastParams.new()
	filter.FilterType = Enum.RaycastFilterType.Include
	filter.FilterDescendantsInstances = { arena.root }
	filter.RespectCanCollide = true
	local direction = if targetName == "Roof" then Vector3.yAxis else Vector3.zAxis
	local function clear(point: Vector3): boolean
		return workspace:Raycast(point + direction * 2, -direction * 4, filter) == nil
	end
	local open = 0
	for x = -1, 1 do
		for row = -1, 1 do
			local step = if targetName == "Roof" then Vector3.zAxis else Vector3.yAxis
			if clear(position + Vector3.xAxis * x + step * row) then
				open += 1
			end
		end
	end
	local preserved = if not clear(arena.origin + targets[targetName] + Vector3.xAxis * 7) then 1 else 0
	return #arena.root:GetDescendants(), open, preserved
end

local remote = Instance.new("RemoteFunction")
remote.Name = "DestructionComparison"
local lastRequest: { [Player]: number } = {}
game:GetService("Players").PlayerRemoving:Connect(function(player)
	lastRequest[player] = nil
end)
remote.OnServerInvoke = function(player, engine, action, targetName, sizeKey, offset)
	local arena = arenas[engine]
	local target = targets[targetName]
	if not arena or not target or not Vox.ImpactSizes[sizeKey] or (offset ~= -2 and offset ~= 0 and offset ~= 2) then
		return nil
	end
	local now = os.clock()
	if now - (lastRequest[player] or -1) < 0.15 then return nil end
	lastRequest[player] = now
	local position = arena.origin + target + Vector3.xAxis * offset
	local before, oldOpen = measure(arena, targetName, position)
	local fragments = 0
	if action == "Visit" then
		local feet = Vector3.new(position.X, arena.origin.Y + 3, position.Z + 15)
		if player.Character then
			player.Character:PivotTo(CFrame.lookAt(feet, feet - Vector3.zAxis))
		end
	elseif action == "Reset" then
		arena.root = arena.builder.Build(arena.origin)
	elseif action == "Impact" then
		fragments = arena.builder.Impact(position, sizeKey)
	elseif action ~= "Measure" then
		return nil
	end
	local after, open, preserved = measure(arena, targetName, position)
	local pool = Vex.PoolStats()
	local result = string.format("%s %s %s %s %+d | ray %d> %d/9 | edge %d | instances %d> %d | debris %d | Vex active/pool %d/%d",
		engine, action, targetName, sizeKey, offset, oldOpen, open, preserved, before, after, fragments, pool.active, pool.pooled)
	print("[DestructionComparison] " .. result)
	return result
end
remote.Parent = ReplicatedStorage
