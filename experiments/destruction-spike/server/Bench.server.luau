local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local Scene =
	require(ReplicatedStorage:FindFirstChild("VoxelValidation") or ReplicatedStorage.SpikeScene)
local SupportGraph = Scene.VoxelOnly and require(script.Parent.VoxelLegacy.SupportGraph)
local Candidates = require(script.Parent.Candidates)
local WORLD_NAME = "DestructionBench"
local LABEL = "[DESTRUCTION-SPIKE]"
local modes = { A = true, B = true, C = true }
local colors = {
	Wall = Color3.fromRGB(90, 113, 127),
	Pillar = Color3.fromRGB(172, 116, 74),
	Slab = Color3.fromRGB(125, 129, 123),
}

local function create(className, parent, name)
	local object = Instance.new(className)
	object.Name = name
	object.Parent = parent
	return object
end

local function fixture(className, name, size, pos, color, parent)
	local part = Instance.new(className)
	part.Name = name
	part.Anchored = true
	part.Size = size
	part.Position = pos
	part.Color = color
	part.Parent = parent
	return part
end

local root = create("Folder", workspace, WORLD_NAME)
local ground = Color3.fromRGB(62, 72, 77)
fixture("Part", "Floor", Vector3.new(52, 1, 40), Vector3.new(0, -0.5, 0), ground, root)
fixture("SpawnLocation", "Start", Vector3.new(5, 0.5, 5), Vector3.new(-10, 0.25, -12), ground, root)
for step = 1, (Scene.VoxelOnly and 0 or 8) do
	fixture(
		"Part",
		"Step",
		Vector3.new(4, step * 1.25, 1.5),
		Vector3.new(16, step * 0.625, 19 - step * 1.5),
		ground,
		root
	)
end
local structure = create("Folder", root, "Structure")
local anchorMarker = fixture(
	"Part",
	"RappelPoint",
	Vector3.new(0.48, 0.48, 0.48),
	Scene.Anchor - Vector3.zAxis * 2.25,
	Color3.fromRGB(82, 230, 164),
	root
)
anchorMarker.Shape = Enum.PartType.Ball
anchorMarker.Material = Enum.Material.Neon
anchorMarker.CanCollide = false
anchorMarker.CanTouch = false
anchorMarker.CanQuery = false

local remote = create("RemoteEvent", ReplicatedStorage, "SpikeControl")
local probe = create("BindableFunction", script.Parent, "BenchCommand")

local mode = "C"
local apply = {}
local members = {}
local supports
local revision = 0
local baseline
local busy = false
local lastRequest = {}

local function platformState()
	if Scene.VoxelOnly then
		supports = {}
		for _, name in Scene.Supports do
			local analysis = SupportGraph.AnalyzeMember(members[name])
			for _, component in analysis.Components do
				if component.TouchesBottom and component.TouchesTop then
					table.insert(supports, name)
					break
				end
			end
		end
		if #supports == 0 and structure:FindFirstChild("Platform") then
			for _, folder in structure:GetChildren() do
				if folder.Name == "Platform" or string.sub(folder.Name, 1, 5) == "Upper" then
					apply[folder.Name] = nil
					folder:Destroy()
				end
			end
		end
		return
	end
	local pillar = structure.Pillar
	local params = Scene.Params(pillar)
	for _, x in { 14.5, 16, 17.5 } do
		if workspace:Raycast(Vector3.new(x, 0.55, -3), Vector3.zAxis * 6, params) then
			return
		end
	end
	local platform = structure:FindFirstChild("Platform")
	if platform then
		platform:Destroy()
		apply.Platform = nil
	end
end

local function publish(action, detail, elapsed, generated)
	revision += 1
	local signature, colliders = Scene.Signature(structure)
	local checks = Scene.Probe(structure)
	local debris = Candidates.DebrisCount()
	local instances = #structure:GetDescendants() + debris
	local snapshot = {
		revision = revision,
		mode = mode,
		action = action,
		ms = elapsed,
		generated = generated,
		colliders = colliders,
		instances = instances,
		debris = debris,
		breach = checks.breach,
		center = checks.center,
		edge = checks.edge,
		window = checks.window,
		anchor = checks.anchor,
		platform = structure:FindFirstChild("Platform") ~= nil,
		detail = detail,
		supports = supports,
		upper = Scene.VoxelOnly and structure:FindFirstChild("UpperWall") ~= nil or nil,
	}
	if action == "reset" then
		snapshot.reset = signature == baseline.signature
			and instances == baseline.instances
			and debris == 0
			and checks.anchor
			and checks.window
			and checks.edge
			and not checks.breach
	end
	anchorMarker.Transparency = checks.anchor and 0 or 1
	local data = HttpService:JSONEncode(snapshot)
	root:SetAttribute("ColliderSignature", signature)
	root:SetAttribute("Snapshot", data)
	print(LABEL .. " " .. data)
	return snapshot
end

local function reset(nextMode, action)
	Candidates.Reset()
	structure:ClearAllChildren()
	table.clear(apply)
	table.clear(members)
	mode = nextMode
	for _, definition in Scene.Members do
		apply[definition[1]], members[definition[1]] =
			Candidates.Create(mode, structure, definition, colors[definition[4]])
	end
	if Scene.VoxelOnly then
		platformState()
	end
	local signature = Scene.Signature(structure)
	baseline = if action == "reset"
		then baseline
		else { signature = signature, instances = #structure:GetDescendants() }
	return publish(action or "baseline", "cena inicial", 0, 0)
end

local function restore()
	return reset(mode, "reset")
end

local function hit(member, point, label)
	local generated = 0
	local connection = structure.DescendantAdded:Connect(function(object)
		if object:IsA("BasePart") then
			generated += 1
		end
	end)
	local start = os.clock()
	local ok, detail = pcall(function()
		local result = apply[member] and apply[member](point) or "sem superfície"
		if member == "Pillar" or member == "PillarWest" then
			platformState()
		end
		return result
	end)
	local elapsed = (os.clock() - start) * 1000
	-- Deferred DescendantAdded callbacks run before the measurement is published.
	task.wait()
	connection:Disconnect()
	if not ok then
		warn(LABEL, detail)
		detail = "erro: " .. tostring(detail)
	end
	return publish(label, detail, elapsed, generated)
end

local function run()
	restore()
	task.wait(1.2)
	local wallHits = 0
	for _, target in
		{
			"Wall",
			"Wall",
			"Wall",
			"Wall",
			"Wall",
			"Wall",
			"Wall",
			"Wall",
			"Window",
			"Window",
			"Window",
			"Anchor",
			"Anchor",
			"Anchor",
			"Pillar",
			"Pillar",
			"Pillar",
		}
	do
		local member = target
		if target == "Anchor" then
			member = "Pillar"
		elseif target == "Window" then
			member = "WindowLeft"
		end
		local point = Scene.Targets[target]
		if target == "Wall" then
			wallHits += 1
			if wallHits > 4 then
				point += Vector3.new(0, 1.35, 0)
			end
		end
		hit(member, point, target)
		task.wait(0.25)
	end
	if Scene.VoxelOnly then
		for _, key in { "CutEast", "CutWest" } do
			for _ = 1, 3 do
				hit(Scene.CutMembers[key], Scene.Targets[key], key)
				task.wait(0.25)
			end
		end
	end
	return publish("fim", "estado preservado para inspeção", 0, 0)
end

local function command(action, argument, player, direction)
	if busy then
		return
	end
	busy = true
	local ok, result = pcall(function()
		if action == "mode" and modes[argument] and not Scene.VoxelOnly then
			return reset(argument)
		elseif action == "reset" then
			return restore()
		elseif action == "run" then
			return run()
		elseif action == "burst" and Scene.Targets[argument] then
			local member = if argument == "Anchor"
				then "Pillar"
				elseif argument == "Window" then "WindowLeft"
				else argument
			return hit(
				(Scene.CutMembers and Scene.CutMembers[argument]) or member,
				Scene.Targets[argument],
				argument
			)
		elseif
			action == "click"
			and player
			and typeof(argument) == "Vector3"
			and typeof(direction) == "Vector3"
			and math.abs(direction.Magnitude - 1) < 0.01
		then
			local head = player.Character and player.Character:FindFirstChild("Head")
			if not head or not ((argument - head.Position).Magnitude <= 22) then
				return
			end
			local aim = workspace:Raycast(argument, direction * 90, Scene.Params(structure))
			if not aim or (aim.Position - head.Position).Magnitude > 75 then
				return
			end
			local ray = aim.Position - head.Position
			local contact = workspace:Raycast(
				head.Position,
				ray.Unit * (ray.Magnitude + 0.1),
				Scene.Params(structure)
			)
			if contact then
				local folder = contact.Instance
				repeat
					folder = folder.Parent
				until folder.Parent == structure
				return hit(folder.Name, contact.Position, folder.Name)
			end
		end
	end)
	busy = false
	if not ok then
		warn(LABEL, result)
		return
	end
	return result
end

reset(mode)
probe.OnInvoke = command
remote.OnServerEvent:Connect(function(player, action, argument, direction)
	local now = os.clock()
	if now - (lastRequest[player] or -1) < 0.12 then
		return
	end
	lastRequest[player] = now
	command(action, argument, player, direction)
end)
Players.PlayerRemoving:Connect(function(player)
	lastRequest[player] = nil
end)
