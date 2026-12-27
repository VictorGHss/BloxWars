local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

if not RunService:IsStudio() then
	return
end

local baseScene = ReplicatedStorage:WaitForChild("SpikeScene")
local Scene = require(ReplicatedStorage:FindFirstChild("VoxelValidation") or baseScene)
local player = Players.LocalPlayer
local root = workspace:WaitForChild("DestructionBench")
local structure = root:WaitForChild("Structure")
local remote = ReplicatedStorage:WaitForChild("SpikeControl")

local gui = Instance.new("ScreenGui")
gui.Name = "DestructionBench"
gui.ResetOnSpawn = false
gui.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Position = UDim2.fromOffset(14, 12)
panel.Size = UDim2.fromOffset(472, 160)
panel.BackgroundColor3 = Color3.fromRGB(22, 29, 35)
panel.Parent = gui

local function text(className, pos, size, value)
	local label = Instance.new(className)
	label.Position = pos
	label.Size = size
	label.Text = value
	label.TextColor3 = Color3.fromRGB(234, 241, 245)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 14
	label.BackgroundColor3 = Color3.fromRGB(48, 65, 75)
	label.Parent = panel
	return label
end

local function button(row, index, value, action, argument)
	local label = text(
		"TextButton",
		UDim2.fromOffset(8 + index * 115, 8 + row * 30),
		UDim2.fromOffset(110, 25),
		value
	)
	label.Activated:Connect(function()
		remote:FireServer(action, argument)
	end)
end

if Scene.VoxelOnly then
	button(0, 0, "Cortar leste", "burst", "CutEast")
	button(0, 1, "Cortar oeste", "burst", "CutWest")
else
	button(0, 0, "A · Rubble", "mode", "A")
	button(0, 1, "B · Painéis", "mode", "B")
	button(0, 2, "C · Voxel", "mode", "C")
end
button(0, 3, "Reset", "reset")
button(1, 0, "Parede", "burst", "Wall")
button(1, 1, "Janela", "burst", "Window")
button(1, 2, "Pilar", "burst", "Pillar")
button(1, 3, "Âncora", "burst", "Anchor")
button(2, 0, "Rodar série", "run")

local hint = text(
	"TextLabel",
	UDim2.fromOffset(126, 66),
	UDim2.fromOffset(333, 27),
	"Clique na estrutura para testar outros pontos."
)
hint.BackgroundTransparency = 1
hint.TextXAlignment = Enum.TextXAlignment.Left

local status =
	text("TextLabel", UDim2.fromOffset(9, 96), UDim2.fromOffset(454, 58), "Carregando…")
status.TextWrapped = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextYAlignment = Enum.TextYAlignment.Top
status.BackgroundTransparency = 1

UserInputService.InputBegan:Connect(function(input, processed)
	if processed or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	local camera = workspace.CurrentCamera
	local pixel = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(pixel.X, pixel.Y)
	remote:FireServer("click", ray.Origin, ray.Direction)
end)

local frames = table.create(360)
local cursor = 0
RunService.PreRender:Connect(function(dt)
	cursor = cursor % 360 + 1
	frames[cursor] = { os.clock(), dt * 1000 }
end)

local function frameTimes(lo, hi)
	local sample = {}
	for _, frame in frames do
		if frame[1] >= lo and frame[1] < hi then
			table.insert(sample, frame[2])
		end
	end
	table.sort(sample)
	if #sample == 0 then
		return nil
	end
	return {
		n = #sample,
		p95 = math.floor(sample[math.ceil(#sample * 0.95)] * 100 + 0.5) / 100,
		max = math.floor(sample[#sample] * 100 + 0.5) / 100,
	}
end

local firstHit
local function render(snapshot)
	local active = snapshot.anchor and "ativa" or "inválida"
	local breach = snapshot.breach and "livre" or "bloqueada"
	local stamp = string.format(
		"%s · rev %d · %s · %.2f ms · %d colisores",
		snapshot.mode,
		snapshot.revision,
		snapshot.action,
		snapshot.ms,
		snapshot.colliders
	)
	status.Text = stamp
		.. "\nPassagem "
		.. breach
		.. " · âncora "
		.. active
		.. "\n"
		.. snapshot.detail
end

local function read()
	local raw = root:GetAttribute("Snapshot")
	if not raw then
		return
	end
	local snapshot = HttpService:JSONDecode(raw)
	render(snapshot)
	local now = os.clock()
	if snapshot.action == "baseline" or snapshot.action == "reset" then
		firstHit = nil
	elseif snapshot.action ~= "fim" and not firstHit then
		firstHit = now
		local before = frameTimes(now - 1.10, now - 0.10)
		task.delay(1, function()
			local report = {
				mode = snapshot.mode,
				revision = snapshot.revision,
				before = before,
				after = frameTimes(now, now + 1),
			}
			gui:SetAttribute("FrameReport", HttpService:JSONEncode(report))
			print("[DESTRUCTION-FRAMES]", HttpService:JSONEncode(report))
		end)
	end

	task.delay(0.18, function()
		if root:GetAttribute("Snapshot") ~= raw then
			return
		end
		local signature, count = Scene.Signature(structure)
		local checks = Scene.Probe(structure)
		local same = signature == root:GetAttribute("ColliderSignature")
			and checks.anchor == snapshot.anchor
			and checks.breach == snapshot.breach
			and checks.center == snapshot.center
			and checks.edge == snapshot.edge
			and checks.window == snapshot.window
		local report = {
			mode = snapshot.mode,
			revision = snapshot.revision,
			colliders = count,
			matches = same,
		}
		gui:SetAttribute("ReplicationReport", HttpService:JSONEncode(report))
		print("[DESTRUCTION-CLIENT]", HttpService:JSONEncode(report))
	end)
end

root:GetAttributeChangedSignal("Snapshot"):Connect(read)
read()
