--!strict

-- CosmeticShellBinder.luau
-- Associa módulos visuais em `CosmeticShell` ao membro mais próximo de `StructuralCore`
-- e à sua região local (nunca por fachada inteira), ocultando/desprendendo apenas os
-- módulos afetados quando `DestructionService.OnAnchorInvalidated` notifica perda de ocupação.

local ServerScriptService = game:GetService("ServerScriptService")

type ConnectionLike = {
	Disconnect: (self: ConnectionLike) -> (),
}

type SignalLike = {
	Connect: (self: SignalLike, callback: (string, number) -> ()) -> ConnectionLike,
}

type DestructionServiceLike = {
	OnAnchorInvalidated: SignalLike,
	IsWorldAnchorSolid: (memberId: string, cellId: number) -> boolean,
}

type CosmeticEntry = {
	Part: BasePart,
	OriginalTransparency: number,
	OriginalCanCollide: boolean,
	OriginalCanQuery: boolean,
	OriginalCanTouch: boolean,
	OriginalCastShadow: boolean,
	MemberId: string,
	LocalCenter: Vector3,
	LocalSize: Vector3,
	Detached: boolean,
	InvalidatedHits: number,
	MaxHitsBeforeDetach: number,
}

type BindingRecord = {
	Model: Model,
	Entries: { CosmeticEntry },
	ByMemberId: { [string]: { CosmeticEntry } },
	Connection: ConnectionLike?,
}

local CosmeticShellBinder = {}

local bindingsByModel: { [Model]: BindingRecord } = {}

local function resolveDestructionService(): DestructionServiceLike?
	local serverFolder = ServerScriptService:FindFirstChild("Server")
	local servicesFolder = if serverFolder ~= nil then serverFolder:FindFirstChild("Services") else nil
	local mod = if servicesFolder ~= nil then servicesFolder:FindFirstChild("DestructionService") else nil
	if mod == nil or not mod:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, mod)
	if ok and type(result) == "table" then
		local tbl = result :: { [string]: unknown }
		if type(tbl.OnAnchorInvalidated) == "table" then
			return result :: DestructionServiceLike
		end
	end
	return nil
end

local function distanceToPartBounds(part: BasePart, point: Vector3): number
	local localPt = part.CFrame:PointToObjectSpace(point)
	local half = part.Size * 0.5
	local clamped = Vector3.new(
		math.clamp(localPt.X, -half.X, half.X),
		math.clamp(localPt.Y, -half.Y, half.Y),
		math.clamp(localPt.Z, -half.Z, half.Z)
	)
	return (point - part.CFrame:PointToWorldSpace(clamped)).Magnitude
end

local function detachEntry(entry: CosmeticEntry)
	if entry.Detached then
		return
	end
	entry.Detached = true
	entry.Part.Transparency = 1
	entry.Part.CanCollide = false
	entry.Part.CanQuery = false
	entry.Part.CanTouch = false
	entry.Part.CastShadow = false
	entry.Part:SetAttribute("CosmeticDetached", true)
end

local function restoreEntry(entry: CosmeticEntry)
	entry.Detached = false
	entry.InvalidatedHits = 0
	entry.Part.Transparency = entry.OriginalTransparency
	entry.Part.CanCollide = entry.OriginalCanCollide
	entry.Part.CanQuery = entry.OriginalCanQuery
	entry.Part.CanTouch = entry.OriginalCanTouch
	entry.Part.CastShadow = entry.OriginalCastShadow
	entry.Part:SetAttribute("CosmeticDetached", false)
end

local function findNearestCorePart(coreParts: { BasePart }, targetPos: Vector3): BasePart?
	local best: BasePart? = nil
	local bestDist = math.huge
	for _, corePart in ipairs(coreParts) do
		local dist = distanceToPartBounds(corePart, targetPos)
		if dist < bestDist then
			bestDist = dist
			best = corePart
		end
	end
	return if bestDist <= 4.0 then best else nil
end

function CosmeticShellBinder.Unbind(buildingModel: Model)
	local record = bindingsByModel[buildingModel]
	if record == nil then
		return
	end
	if record.Connection ~= nil then
		record.Connection:Disconnect()
		record.Connection = nil
	end
	bindingsByModel[buildingModel] = nil
end

function CosmeticShellBinder.Bind(buildingModel: Model): (boolean, number)
	CosmeticShellBinder.Unbind(buildingModel)

	local shellFolder = buildingModel:FindFirstChild("CosmeticShell")
	local coreFolder = buildingModel:FindFirstChild("StructuralCore")
	if shellFolder == nil or coreFolder == nil then
		return false, 0
	end

	local coreParts: { BasePart } = {}
	for _, descendant in ipairs(coreFolder:GetDescendants()) do
		if descendant:IsA("BasePart") then
			table.insert(coreParts, descendant)
		end
	end
	if #coreParts == 0 then
		return false, 0
	end

	local entries: { CosmeticEntry } = {}
	local byMemberId: { [string]: { CosmeticEntry } } = {}

	for _, descendant in ipairs(shellFolder:GetDescendants()) do
		if not descendant:IsA("BasePart") then
			continue
		end
		local corePart = findNearestCorePart(coreParts, descendant.Position)
		if corePart == nil then
			continue
		end
		local memberAttr = corePart:GetAttribute("VoxelMemberId")
		local memberId = if type(memberAttr) == "string" and #memberAttr > 0 then memberAttr else corePart.Name
		local localCenter = corePart.CFrame:PointToObjectSpace(descendant.Position)
		local volume = descendant.Size.X * descendant.Size.Y * descendant.Size.Z
		local maxHits = if volume >= 18 then 3 elseif volume >= 6 then 2 else 1

		local entry: CosmeticEntry = {
			Part = descendant,
			OriginalTransparency = descendant.Transparency,
			OriginalCanCollide = descendant.CanCollide,
			OriginalCanQuery = descendant.CanQuery,
			OriginalCanTouch = descendant.CanTouch,
			OriginalCastShadow = descendant.CastShadow,
			MemberId = memberId,
			LocalCenter = localCenter,
			LocalSize = descendant.Size,
			Detached = false,
			InvalidatedHits = 0,
			MaxHitsBeforeDetach = maxHits,
		}
		descendant:SetAttribute("BoundMemberId", memberId)
		descendant:SetAttribute("CosmeticDetached", false)
		table.insert(entries, entry)

		local list = byMemberId[memberId]
		if list == nil then
			list = {}
			byMemberId[memberId] = list
		end
		table.insert(list, entry)
	end

	local record: BindingRecord = {
		Model = buildingModel,
		Entries = entries,
		ByMemberId = byMemberId,
		Connection = nil,
	}

	local destruction = resolveDestructionService()
	if destruction ~= nil then
		record.Connection = destruction.OnAnchorInvalidated:Connect(function(memberId: string, cellId: number)
			local memberEntries = record.ByMemberId[memberId]
			if memberEntries == nil then
				return
			end
			if cellId < 0 then
				-- Membro inteiro removido: desprende todos os módulos cosméticos vinculados a este membro.
				for _, entry in ipairs(memberEntries) do
					detachEntry(entry)
				end
				return
			end
			-- Remoção localizada: desprende apenas os módulos cuja região local ainda não foi removida.
			for _, entry in ipairs(memberEntries) do
				if not entry.Detached then
					entry.InvalidatedHits += 1
					if entry.InvalidatedHits >= entry.MaxHitsBeforeDetach then
						detachEntry(entry)
					end
				end
			end
		end)
	end

	bindingsByModel[buildingModel] = record
	return true, #entries
end

function CosmeticShellBinder.Reset(buildingModel: Model): boolean
	local record = bindingsByModel[buildingModel]
	if record == nil then
		return false
	end
	for _, entry in ipairs(record.Entries) do
		if entry.Part.Parent ~= nil then
			restoreEntry(entry)
		end
	end
	return true
end

function CosmeticShellBinder.GetStats(buildingModel: Model): (number, number)
	local record = bindingsByModel[buildingModel]
	if record == nil then
		return 0, 0
	end
	local detached = 0
	for _, entry in ipairs(record.Entries) do
		if entry.Detached then
			detached += 1
		end
	end
	return #record.Entries, detached
end

return table.freeze(CosmeticShellBinder)
