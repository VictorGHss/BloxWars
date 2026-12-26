--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local build = require(ReplicatedStorage:WaitForChild("BuildInfo"))
print(string.format("[Build][Server] %s | %s | dirty=%s", build.Commit, build.Branch, tostring(build.Dirty)))
