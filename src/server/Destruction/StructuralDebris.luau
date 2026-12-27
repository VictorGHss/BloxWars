--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage.Shared
local VoxBreaker = require(Shared.ThirdParty.VoxBreaker)
local Types = require(Shared.Destruction.Types)

local MAX_ACTIVE = 24
local MAX_SOURCES = 4
local LIFETIME = 0.85

local active: { [Part]: thread } = {}
local activeCount = 0
local staging = Instance.new("Folder")
local debris = Instance.new("Folder")
debris.Name = "StructuralDebris"

local Fragments = {}

local function release(part: Part)
	part.Anchored = true
	part.AssemblyLinearVelocity = Vector3.zero
	part.AssemblyAngularVelocity = Vector3.zero
	for name in part:GetAttributes() do
		part:SetAttribute(name, nil)
	end
	if VoxBreaker:ReturnPart(part) then
		part.Parent = nil
	end
end

function Fragments.Clear()
	for part, timer in active do
		task.cancel(timer)
		active[part] = nil
		release(part)
	end
	activeCount = 0
	debris.Parent = nil
end

function Fragments.Emit(boxes: { Types.RemovedBoxSnapshot }, origin: Vector3): boolean
	local count = math.min(#boxes, MAX_SOURCES, math.floor((MAX_ACTIVE - activeCount) / 2))
	for index = 1, count do
		local box = boxes[math.floor((index - 0.5) * #boxes / count) + 1]
		local source = Instance.new("Part")
		source.Size = box.Size
		source.CFrame = box.CFrame
		source.Color = box.Color
		source.Material = box.Material
		source.MaterialVariant = box.MaterialVariant or ""
		source.Anchored = true
		source.CanCollide = false
		source.CanQuery = false
		source.CanTouch = false
		-- Only disposable snapshots get the OSS tag. Structural proxies keep their own contract.
		source:SetAttribute("Destroyable", true)
		source.Parent = staging

		local ok, parts = pcall(VoxBreaker.CutInHalf, VoxBreaker, source, -1, staging)
		source:Destroy()
		if ok then
			debris.Parent = workspace
			for _, part in parts do
				part:SetAttribute("Destroyable", nil)
				part.Parent = debris
				part.Anchored = false
				part:SetNetworkOwner(nil)
				local spread = part.Position - origin
				part.AssemblyLinearVelocity = (if spread.Magnitude > 0.01 then spread.Unit * 6 else Vector3.zero) + Vector3.new(0, 12, 0)
				activeCount += 1
				active[part] = task.delay(LIFETIME, function()
					active[part] = nil
					activeCount -= 1
					release(part)
				end)
			end
		else
			warn("[StructuralDebris] VoxBreaker: " .. tostring(parts))
		end
		-- The holder is private to this call. Return any partial allocation on failure.
		for _, child in staging:GetDescendants() do
			if child:IsA("Part") then
				release(child)
			end
		end
		staging:ClearAllChildren()
		if not ok then
			return index > 1
		end
	end
	return count > 0
end

return Fragments
