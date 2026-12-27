--!strict

-- HUD mínimo do modo Conquista MVP (tickets, tempo e status A–E)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

local player = Players.LocalPlayer
local state = ReplicatedStorage:WaitForChild("ConquestState", 15)
if not state then
	return
end

local gui = Instance.new("ScreenGui")
gui.Name = "ConquestHUD"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")

local bar = Instance.new("Frame")
bar.AnchorPoint = Vector2.new(0.5, 0)
bar.Position = UDim2.new(0.5, 0, 0, 96)
bar.Size = UDim2.fromOffset(420, 56)
bar.BackgroundColor3 = Color3.fromRGB(16, 24, 28)
bar.BackgroundTransparency = 0.22
bar.BorderSizePixel = 0
bar.Parent = gui

local scoreLabel = Instance.new("TextLabel")
scoreLabel.Size = UDim2.new(1, 0, 0, 26)
scoreLabel.BackgroundTransparency = 1
scoreLabel.Font = Enum.Font.GothamBold
scoreLabel.TextSize = 16
scoreLabel.TextColor3 = Color3.fromRGB(240, 248, 250)
scoreLabel.Text = "ALPHA 500   |   15:00   |   BRAVO 500"
scoreLabel.Parent = bar

local objLabel = Instance.new("TextLabel")
objLabel.Position = UDim2.fromOffset(0, 26)
objLabel.Size = UDim2.new(1, 0, 0, 26)
objLabel.BackgroundTransparency = 1
objLabel.Font = Enum.Font.GothamBold
objLabel.TextSize = 14
objLabel.TextColor3 = Color3.fromRGB(215, 232, 236)
objLabel.Text = "[A] [B] [C] [D] [E]"
objLabel.Parent = bar

local function formatTime(sec: number): string
	local m = math.floor(sec / 60)
	local s = sec % 60
	return string.format("%02d:%02d", m, s)
end

RunService.Heartbeat:Connect(function()
	local a = (state:GetAttribute("AlphaTickets") :: number?) or 0
	local b = (state:GetAttribute("BravoTickets") :: number?) or 0
	local t = (state:GetAttribute("TimeLeft") :: number?) or 0
	local phase = (state:GetAttribute("Phase") :: string?) or "Active"
	local win = (state:GetAttribute("Winner") :: string?) or ""
	if phase == "Ended" then
		scoreLabel.Text = string.format("FIM DE PARTIDA — %s", string.upper(win))
	else
		scoreLabel.Text = string.format("ALPHA %03d   |   %s   |   BRAVO %03d", a, formatTime(t), b)
	end
	local badges = {}
	for _, id in { "A", "B", "C", "D", "E" } do
		local owner = (state:GetAttribute("Obj_" .. id) :: string?) or ""
		local cont = state:GetAttribute("Cont_" .. id) == true
		local tag = if cont
			then id .. "!"
			elseif owner == "Alpha" then id .. "●"
			elseif owner == "Bravo" then id .. "▲"
			else id
		table.insert(badges, "[" .. tag .. "]")
	end
	objLabel.Text = table.concat(badges, "  ")
end)
