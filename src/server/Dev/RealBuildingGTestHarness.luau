--!strict

-- RealBuildingGTestHarness.luau
-- Harness isolado para testar `RealBuilding_G_DestructibleRef` com `CosmeticShellBinder`
-- e uma prova de integração de prop urbano destrutível (`UrbanProp_ConcreteBarrier`).

local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local CosmeticShellBinder = require(ServerScriptService.Server.Destruction.CosmeticShellBinder)

local TARGET_PREFAB_NAME = "RealBuilding_G_DestructibleRef"
local TEST_PROP_NAME = "UrbanProp_ConcreteBarrier"

type PropSnapshot = {
	Part: Part,
	OriginalCFrame: CFrame,
	OriginalTransparency: number,
	OriginalCanCollide: boolean,
}

local RealBuildingGTestHarness = {}

local activePrefab: Model? = nil
local activeProp: PropSnapshot? = nil

local function ensureUrbanProp(origin: Vector3): Part
	local existing = Workspace:FindFirstChild(TEST_PROP_NAME)
	if existing ~= nil and existing:IsA("Part") then
		activeProp = {
			Part = existing,
			OriginalCFrame = existing.CFrame,
			OriginalTransparency = existing.Transparency,
			OriginalCanCollide = existing.CanCollide,
		}
		return existing
	end

	local prop = Instance.new("Part")
	prop.Name = TEST_PROP_NAME
	prop.Size = Vector3.new(6, 3, 1.8)
	prop.CFrame = CFrame.new(origin + Vector3.new(0, 1.5, 18))
	prop.Color = Color3.fromRGB(135, 138, 142)
	prop.Material = Enum.Material.Concrete
	prop.Anchored = true
	prop.CanCollide = true
	prop:SetAttribute("DestructibleUrbanProp", true)
	prop:SetAttribute("MaxHP", 100)
	prop:SetAttribute("HP", 100)
	prop.Parent = Workspace

	activeProp = {
		Part = prop,
		OriginalCFrame = prop.CFrame,
		OriginalTransparency = prop.Transparency,
		OriginalCanCollide = prop.CanCollide,
	}
	return prop
end

function RealBuildingGTestHarness.Setup(): (boolean, string)
	local prefab = Workspace:FindFirstChild(TARGET_PREFAB_NAME, true)
	if prefab == nil or not prefab:IsA("Model") then
		return false, string.format("Prefab '%s' não encontrado no Workspace.", TARGET_PREFAB_NAME)
	end

	activePrefab = prefab
	local boundOk, boundCount = CosmeticShellBinder.Bind(prefab)
	if not boundOk then
		return false, "Prefab sem pastas CosmeticShell e StructuralCore válidas."
	end

	local pivot = prefab:GetPivot()
	ensureUrbanProp(pivot.Position)

	return true,
		string.format("Bound %d cosmetic parts on %s + %s pronto.", boundCount, TARGET_PREFAB_NAME, TEST_PROP_NAME)
end

function RealBuildingGTestHarness.DamageUrbanProp(amount: number): boolean
	local snap = activeProp
	if snap == nil or snap.Part.Parent == nil then
		return false
	end
	local currentHP = snap.Part:GetAttribute("HP")
	local hp = if type(currentHP) == "number" then currentHP else 100
	local nextHP = math.max(0, hp - amount)
	snap.Part:SetAttribute("HP", nextHP)
	if nextHP <= 0 then
		snap.Part.Transparency = 1
		snap.Part.CanCollide = false
		snap.Part.CanQuery = false
		return true
	end
	return false
end

function RealBuildingGTestHarness.Reset()
	if activePrefab ~= nil and activePrefab.Parent ~= nil then
		CosmeticShellBinder.Reset(activePrefab)
	end
	if activeProp ~= nil and activeProp.Part.Parent ~= nil then
		activeProp.Part.CFrame = activeProp.OriginalCFrame
		activeProp.Part.Transparency = activeProp.OriginalTransparency
		activeProp.Part.CanCollide = activeProp.OriginalCanCollide
		activeProp.Part.CanQuery = true
		activeProp.Part:SetAttribute("HP", 100)
	end
end

function RealBuildingGTestHarness.GetDiagnostics(): { TotalCosmetic: number, DetachedCosmetic: number, PropHP: number }
	local total, detached = 0, 0
	if activePrefab ~= nil then
		total, detached = CosmeticShellBinder.GetStats(activePrefab)
	end
	local propHP = 0
	if activeProp ~= nil and activeProp.Part.Parent ~= nil then
		local hp = activeProp.Part:GetAttribute("HP")
		propHP = if type(hp) == "number" then hp else 0
	end
	return {
		TotalCosmetic = total,
		DetachedCosmetic = detached,
		PropHP = propHP,
	}
end

return table.freeze(RealBuildingGTestHarness)
