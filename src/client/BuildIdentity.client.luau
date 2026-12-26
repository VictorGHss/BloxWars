--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local build = require(ReplicatedStorage:WaitForChild("BuildInfo"))
local identity = string.format("%s | %s | dirty=%s", build.Commit, build.Branch, tostring(build.Dirty))
print("[Build][Client] " .. identity)

if RunService:IsStudio() then
	local gui = Instance.new("ScreenGui")
	gui.Name = "BuildIdentity"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1000
	local label = Instance.new("TextLabel")
	label.Name = "Identity"
	label.AnchorPoint = Vector2.new(1, 1)
	label.Position = UDim2.new(1, -8, 1, -8)
	label.Size = UDim2.fromOffset(440, 22)
	label.BackgroundColor3 = Color3.fromRGB(20, 24, 30)
	label.BackgroundTransparency = 0.25
	label.TextColor3 = Color3.fromRGB(210, 230, 240)
	label.TextSize = 12
	label.Font = Enum.Font.Code
	label.Text = identity
	label.Parent = gui
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
end
