--!strict

if not game:GetService("RunService"):IsStudio() then return end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local remote = ReplicatedStorage:WaitForChild("DestructionComparison", 15) :: RemoteFunction?
if not remote then return end

local gui = Instance.new("ScreenGui")
gui.Name = "DestructionComparison"
gui.ResetOnSpawn = false
gui.DisplayOrder = 50
gui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Size = UDim2.new(0.9, 0, 0, 108)
panel.AnchorPoint = Vector2.new(0.5, 0)
panel.Position = UDim2.new(0.5, 0, 0, 32)
panel.BackgroundColor3 = Color3.fromRGB(24, 30, 39)
panel.Parent = gui
local constraint = Instance.new("UISizeConstraint")
constraint.MaxSize = Vector2.new(720, 108)
constraint.Parent = panel

local engine, target, size, offset = "VoxBreaker", "Wall", "Large", 0
local engines = { "VoxBreaker", "Vex" }
local targets = { "Wall", "House", "Roof", "Building", "Upper" }
local targetLabels = { "Parede", "Casa", "Telhado", "Predio", "Piso 2" }
local sizes = { "Small", "Medium", "Large" }
local targetIndex, sizeIndex = 1, 3
local status = Instance.new("TextLabel")
status.Position = UDim2.fromOffset(8, 54)
status.Size = UDim2.new(1, -16, 0, 48)
status.TextWrapped = true
status.BackgroundTransparency = 1
status.TextColor3 = Color3.new(1, 1, 1)
status.TextSize = 14
status.Text = "F8 alterna o cursor. Selecione a arena e o alvo, depois clique em Visitar."
status.Parent = panel

local busy = false
local function invoke(action: string)
	if busy then return end
	busy = true
	local engineName, targetName, impactSize, impactOffset = engine, target, size, offset
	local ok, result = pcall(function()
		return remote:InvokeServer(engineName, action, targetName, impactSize, impactOffset)
	end)
	status.Text = if ok and result then result else "Interacao indisponivel. Tente novamente."
	busy = false
end

local function button(index: number, title: string, callback: (TextButton) -> ())
	local control = Instance.new("TextButton")
	control.Name = title
	control.Position = UDim2.new((index - 1) / 8, 2, 0, 6)
	control.Size = UDim2.new(1 / 8, -4, 0, 44)
	control.BackgroundColor3 = Color3.fromRGB(55, 72, 95)
	control.TextColor3 = Color3.new(1, 1, 1)
	control.TextSize = 12
	control.TextWrapped = true
	control.Text = title
	control.Parent = panel
	control.Activated:Connect(function()
		callback(control)
	end)
end

button(1, engine, function(control)
	engine = if engine == engines[1] then engines[2] else engines[1]
	control.Text = engine
end)
button(2, "Parede", function(control)
	targetIndex = targetIndex % #targets + 1
	target = targets[targetIndex]
	control.Text = targetLabels[targetIndex]
end)
button(3, "10 studs", function(control)
	sizeIndex = sizeIndex % #sizes + 1
	size = sizes[sizeIndex]
	control.Text = ({ "3 studs", "6 studs", "10 studs" })[sizeIndex]
end)
button(4, "Centro", function(control)
	offset = if offset == 2 then -2 else offset + 2
	control.Text = if offset == 0 then "Centro" elseif offset == 2 then "Direita" else "Esquerda"
end)
button(5, "Visitar", function()
	invoke("Visit")
end)
button(6, "Impacto", function()
	invoke("Impact")
end)
button(7, "Medir", function()
	invoke("Measure")
end)
button(8, "Reset", function()
	invoke("Reset")
end)

local modal = Instance.new("TextButton")
modal.Name = "ComparisonCursor"
modal.Size = UDim2.fromOffset(1, 1)
modal.BackgroundTransparency = 1
modal.Text = ""
modal.Parent = gui
local input = game:GetService("UserInputService")
local runService = game:GetService("RunService")
local cursorBinding = "DestructionComparisonCursor"
local previousIcon = true

game:GetService("ContextActionService"):BindAction("DestructionComparisonCursor", function(_, state)
	if state == Enum.UserInputState.Begin then
		modal.Modal = not modal.Modal
		if modal.Modal then
			previousIcon = input.MouseIconEnabled
			-- The game uses a first-person lock. Release it only while using this panel.
			runService:BindToRenderStep(cursorBinding, Enum.RenderPriority.Last.Value, function()
				input.MouseBehavior = Enum.MouseBehavior.Default
				input.MouseIconEnabled = true
			end)
		else
			runService:UnbindFromRenderStep(cursorBinding)
			input.MouseIconEnabled = previousIcon
		end
		status.Text = if modal.Modal then "Cursor ativo. Pressione F8 para voltar a caminhar." else "F8 libera o cursor."
	end
	return Enum.ContextActionResult.Sink
end, false, Enum.KeyCode.F8)
