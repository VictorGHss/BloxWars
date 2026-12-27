--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

print(
	string.format(
		"[%s][Client] Foundation bootstrap pronto (%s)",
		Config.ProjectName,
		Config.FoundationVersion
	)
)
