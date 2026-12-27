--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Packages = ReplicatedStorage:WaitForChild("Packages")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Config = require(Shared:WaitForChild("Config"))
local Signal = require(Packages:WaitForChild("Signal"))
local Trove = require(Packages:WaitForChild("Trove"))

local serverTrove = Trove.new()
local readySignal = serverTrove:Construct(Signal)

readySignal:Once(function(version: string)
	print(
		string.format("[%s][Server] Foundation bootstrap pronto (%s)", Config.ProjectName, version)
	)
end)

readySignal:Fire(Config.FoundationVersion)
