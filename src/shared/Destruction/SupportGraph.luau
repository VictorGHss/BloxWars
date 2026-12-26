--!strict

local GridCodec = require(script.Parent:WaitForChild("GridCodec"))
local Types = require(script.Parent:WaitForChild("Types"))

type MemberId = Types.MemberId
type MemberData = Types.MemberData
type ContactPort = Types.ContactPort

export type MemberAnalysis = {
	MemberId: MemberId,
	ComponentCount: number,
	TotalSolidCells: number,
	MinCrossSectionRatio: number,
	IsSeveredVertically: boolean,
}

export type EvaluationResult = {
	DisconnectedIds: { MemberId },
	OverloadedIds: { MemberId },
	FailedOverloadIds: { MemberId },
	LoadByMember: { [MemberId]: number },
	CapacityByMember: { [MemberId]: number },
}

local OVERLOAD_DURATION_SECONDS = 0.15
local CONTACT_TOLERANCE_STUDS = 0.85

local SupportGraph = {}

SupportGraph.OVERLOAD_DURATION_SECONDS = OVERLOAD_DURATION_SECONDS

local function getMemberWorldAABB(member: MemberData): (Vector3, Vector3)
	local cf = member.OriginCFrame
	local half = member.Extents * 0.5
	local r = cf.RightVector
	local u = cf.UpVector
	local b = cf.LookVector
	local ex = math.abs(r.X) * half.X + math.abs(u.X) * half.Y + math.abs(b.X) * half.Z
	local ey = math.abs(r.Y) * half.X + math.abs(u.Y) * half.Y + math.abs(b.Y) * half.Z
	local ez = math.abs(r.Z) * half.X + math.abs(u.Z) * half.Y + math.abs(b.Z) * half.Z
	local ext = Vector3.new(ex, ey, ez)
	return cf.Position - ext, cf.Position + ext
end

local function computeTotalSolidCells(member: MemberData): number
	local total = 0
	for _, chunk in pairs(member.Chunks) do
		total += chunk.SolidCount
	end
	return total
end

-- Flood fill 6-vizinhos (faces apenas; aresta/canto não sustentam) + seção mínima de pilares.
function SupportGraph.AnalyzeMember(member: MemberData): MemberAnalysis
	local gxMax = member.GridX
	local gyMax = member.GridY
	local gzMax = member.GridZ
	local totalCells = gxMax * gyMax * gzMax
	local solidCount = computeTotalSolidCells(member)

	if solidCount <= 0 then
		return {
			MemberId = member.MemberId,
			ComponentCount = 0,
			TotalSolidCells = 0,
			MinCrossSectionRatio = 0,
			IsSeveredVertically = true,
		}
	end

	-- Otimização rápida para membros totalmente intactos
	if solidCount == totalCells then
		return {
			MemberId = member.MemberId,
			ComponentCount = 1,
			TotalSolidCells = solidCount,
			MinCrossSectionRatio = 1.0,
			IsSeveredVertically = false,
		}
	end

	local visited: { [number]: boolean } = {}
	local componentCount = 0
	local touchesBottom = false
	local touchesTop = false
	local queue: { number } = {}
	local hasPathBaseToTop = false

	local minSliceRatio = 1.0
	local sliceArea = math.max(1, gxMax * gzMax)
	if member.Role == "Pillar" then
		for gy = 0, gyMax - 1 do
			local rowSolid = 0
			for gz = 0, gzMax - 1 do
				for gx = 0, gxMax - 1 do
					if GridCodec.IsMemberCellSolid(member, gx, gy, gz) then
						rowSolid += 1
					end
				end
			end
			minSliceRatio = math.min(minSliceRatio, rowSolid / sliceArea)
		end
	end

	for gz = 0, gzMax - 1 do
		for gy = 0, gyMax - 1 do
			for gx = 0, gxMax - 1 do
				if not GridCodec.IsMemberCellSolid(member, gx, gy, gz) then
					continue
				end
				local startId = GridCodec.PackCellId(member, gx, gy, gz)
				if visited[startId] then
					continue
				end

				componentCount += 1
				visited[startId] = true
				table.clear(queue)
				table.insert(queue, startId)
				local compBottom = false
				local compTop = false
				local head = 1

				while head <= #queue do
					local cid = queue[head]
					head += 1
					local cx, cy, cz = GridCodec.UnpackCellId(member, cid)
					if cy == 0 then
						compBottom = true
					end
					if cy == gyMax - 1 then
						compTop = true
					end

					local neighbors = {
						{ cx - 1, cy, cz },
						{ cx + 1, cy, cz },
						{ cx, cy - 1, cz },
						{ cx, cy + 1, cz },
						{ cx, cy, cz - 1 },
						{ cx, cy, cz + 1 },
					}
					for _, n in ipairs(neighbors) do
						local nx, ny, nz = n[1], n[2], n[3]
						if GridCodec.IsMemberCellSolid(member, nx, ny, nz) then
							local nid = GridCodec.PackCellId(member, nx, ny, nz)
							if not visited[nid] then
								visited[nid] = true
								table.insert(queue, nid)
							end
						end
					end
				end

				if compBottom then
					touchesBottom = true
				end
				if compTop then
					touchesTop = true
				end
				if compBottom and compTop then
					hasPathBaseToTop = true
				end
			end
		end
	end

	local severed = false
	if member.Role == "Pillar" then
		severed = not hasPathBaseToTop or not touchesBottom or not touchesTop or minSliceRatio <= 0
	end

	return {
		MemberId = member.MemberId,
		ComponentCount = componentCount,
		TotalSolidCells = solidCount,
		MinCrossSectionRatio = if severed then 0 else minSliceRatio,
		IsSeveredVertically = severed,
	}
end

-- Calcula portas de contato direcionadas (From = apoio -> To = apoiado) a partir das caixas dos membros.
function SupportGraph.BuildContactPorts(members: { [MemberId]: MemberData }): { ContactPort }
	local ports: { ContactPort } = {}
	local list: { { Member: MemberData, Min: Vector3, Max: Vector3 } } = {}

	for _, member in pairs(members) do
		local minP, maxP = getMemberWorldAABB(member)
		table.insert(list, { Member = member, Min = minP, Max = maxP })
	end

	local count = #list
	for i = 1, count do
		local a = list[i]
		for j = i + 1, count do
			local b = list[j]
			-- Paredes de vedação recebem suporte, mas não transmitem carga para outros membros
			local aCanSupport = a.Member.IsFoundation or a.Member.Role == "Pillar" or a.Member.Role == "Slab"
			local bCanSupport = b.Member.IsFoundation or b.Member.Role == "Pillar" or b.Member.Role == "Slab"
			if not aCanSupport and not bCanSupport then
				continue
			end

			local overlapX = math.min(a.Max.X, b.Max.X) - math.max(a.Min.X, b.Min.X)
			local overlapY = math.min(a.Max.Y, b.Max.Y) - math.max(a.Min.Y, b.Min.Y)
			local overlapZ = math.min(a.Max.Z, b.Max.Z) - math.max(a.Min.Z, b.Min.Z)

			if
				overlapX > -CONTACT_TOLERANCE_STUDS
				and overlapY > -CONTACT_TOLERANCE_STUDS
				and overlapZ > -CONTACT_TOLERANCE_STUDS
			then
				local effX = math.max(0.1, overlapX)
				local effZ = math.max(0.1, overlapZ)
				local area = math.max(1.0, effX * effZ)

				local aCenterY = a.Member.OriginCFrame.Position.Y
				local bCenterY = b.Member.OriginCFrame.Position.Y
				local verticalDiff = math.abs(aCenterY - bCenterY)

				if a.Member.IsFoundation and not b.Member.IsFoundation then
					table.insert(ports, {
						FromMemberId = a.Member.MemberId,
						ToMemberId = b.Member.MemberId,
						ContactArea = area,
						IsHorizontal = false,
					})
				elseif b.Member.IsFoundation and not a.Member.IsFoundation then
					table.insert(ports, {
						FromMemberId = b.Member.MemberId,
						ToMemberId = a.Member.MemberId,
						ContactArea = area,
						IsHorizontal = false,
					})
				elseif verticalDiff >= 0.4 then
					if aCenterY < bCenterY and aCanSupport then
						table.insert(ports, {
							FromMemberId = a.Member.MemberId,
							ToMemberId = b.Member.MemberId,
							ContactArea = area,
							IsHorizontal = false,
						})
					elseif bCenterY < aCenterY and bCanSupport then
						table.insert(ports, {
							FromMemberId = b.Member.MemberId,
							ToMemberId = a.Member.MemberId,
							ContactArea = area,
							IsHorizontal = false,
						})
					end
				else
					if aCanSupport and bCanSupport then
						table.insert(ports, {
							FromMemberId = a.Member.MemberId,
							ToMemberId = b.Member.MemberId,
							ContactArea = area,
							IsHorizontal = true,
						})
						table.insert(ports, {
							FromMemberId = b.Member.MemberId,
							ToMemberId = a.Member.MemberId,
							ContactArea = area,
							IsHorizontal = true,
						})
					end
				end
			end
		end
	end

	return ports
end

-- Executa BFS multiorigem + verificação de capacidade de carga com janela de sobrecarga contínua (0.15s).
function SupportGraph.EvaluateBuilding(
	members: { [MemberId]: MemberData },
	ports: { ContactPort },
	brokenMembers: { [MemberId]: boolean },
	overloadTimers: { [MemberId]: number },
	dt: number
): EvaluationResult
	local analyses: { [MemberId]: MemberAnalysis } = {}
	local capacityByMember: { [MemberId]: number } = {}
	local loadByMember: { [MemberId]: number } = {}
	local outgoing: { [MemberId]: { ContactPort } } = {}
	local incomingSupports: { [MemberId]: { ContactPort } } = {}

	for memberId, member in pairs(members) do
		if brokenMembers[memberId] then
			continue
		end
		local analysis = SupportGraph.AnalyzeMember(member)
		analyses[memberId] = analysis
		capacityByMember[memberId] = member.IntactCapacity * analysis.MinCrossSectionRatio
		loadByMember[memberId] = member.SelfWeight
		outgoing[memberId] = {}
		incomingSupports[memberId] = {}
	end

	for _, port in ipairs(ports) do
		local fromA = analyses[port.FromMemberId]
		local toA = analyses[port.ToMemberId]
		if fromA == nil or toA == nil then
			continue
		end
		if fromA.TotalSolidCells <= 0 or toA.TotalSolidCells <= 0 then
			continue
		end
		if fromA.IsSeveredVertically then
			continue
		end
		table.insert(outgoing[port.FromMemberId], port)
		table.insert(incomingSupports[port.ToMemberId], port)
	end

	-- 1. BFS multiorigem a partir das fundações (O(V + E))
	local reachable: { [MemberId]: boolean } = {}
	local queue: { MemberId } = {}
	local depthByMember: { [MemberId]: number } = {}

	for memberId, member in pairs(members) do
		if not brokenMembers[memberId] and member.IsFoundation then
			reachable[memberId] = true
			depthByMember[memberId] = 0
			table.insert(queue, memberId)
		end
	end

	local head = 1
	while head <= #queue do
		local currentId = queue[head]
		head += 1
		local currentDepth = depthByMember[currentId] or 0
		for _, port in ipairs(outgoing[currentId]) do
			if not reachable[port.ToMemberId] then
				reachable[port.ToMemberId] = true
				depthByMember[port.ToMemberId] = currentDepth + 1
				table.insert(queue, port.ToMemberId)
			end
		end
	end

	local disconnectedIds: { MemberId } = {}
	local reachableOrder: { MemberId } = {}
	for memberId, analysis in pairs(analyses) do
		if not reachable[memberId] or analysis.TotalSolidCells <= 0 then
			table.insert(disconnectedIds, memberId)
		else
			table.insert(reachableOrder, memberId)
		end
	end

	-- 2. Distribuição de carga do topo para a base proporcional às áreas de apoio (sem ciclos)
	table.sort(reachableOrder, function(a: MemberId, b: MemberId): boolean
		return (depthByMember[a] or 0) > (depthByMember[b] or 0)
	end)

	for _, memberId in ipairs(reachableOrder) do
		local member = members[memberId]
		if member.IsFoundation then
			continue
		end
		local depth = depthByMember[memberId] or 0
		local validSupports: { ContactPort } = {}
		local totalArea = 0
		for _, port in ipairs(incomingSupports[memberId]) do
			if reachable[port.FromMemberId] and (depthByMember[port.FromMemberId] or 0) < depth then
				table.insert(validSupports, port)
				totalArea += port.ContactArea
			end
		end
		if totalArea > 0 then
			local weight = loadByMember[memberId] or 0
			for _, port in ipairs(validSupports) do
				loadByMember[port.FromMemberId] = (loadByMember[port.FromMemberId] or 0)
					+ weight * (port.ContactArea / totalArea)
			end
		end
	end

	-- 3. Verifica capacidade de carga e janela contínua de sobrecarga (0.15s)
	local overloadedIds: { MemberId } = {}
	local failedOverloadIds: { MemberId } = {}

	for _, memberId in ipairs(reachableOrder) do
		local member = members[memberId]
		if member.IsFoundation or member.Role == "Wall" then
			overloadTimers[memberId] = 0
			continue
		end
		local cap = capacityByMember[memberId] or 0
		local load = loadByMember[memberId] or 0
		if load > cap then
			table.insert(overloadedIds, memberId)
			local nextTimer = (overloadTimers[memberId] or 0) + dt
			overloadTimers[memberId] = nextTimer
			if nextTimer >= OVERLOAD_DURATION_SECONDS then
				table.insert(failedOverloadIds, memberId)
			end
		else
			overloadTimers[memberId] = 0
		end
	end

	return {
		DisconnectedIds = disconnectedIds,
		OverloadedIds = overloadedIds,
		FailedOverloadIds = failedOverloadIds,
		LoadByMember = loadByMember,
		CapacityByMember = capacityByMember,
	}
end

function SupportGraph.RunSelfTest(): (boolean, string)
	local function makeMember(
		id: MemberId,
		role: Types.MemberRole,
		pos: Vector3,
		ext: Vector3,
		pitch: Vector3,
		isFoundation: boolean,
		cap: number,
		weight: number
	): MemberData
		local gx = math.max(1, math.ceil(ext.X / pitch.X))
		local gy = math.max(1, math.ceil(ext.Y / pitch.Y))
		local gz = math.max(1, math.ceil(ext.Z / pitch.Z))
		return {
			BuildingId = "TestB",
			MemberId = id,
			Role = role,
			OriginCFrame = CFrame.new(pos),
			Extents = ext,
			CellPitch = pitch,
			GridX = gx,
			GridY = gy,
			GridZ = gz,
			MaxCellHP = 160,
			Color = Color3.new(1, 1, 1),
			Material = Enum.Material.Concrete,
			MaterialVariant = "",
			IsFoundation = isFoundation,
			ImmuneToRam = role == "Pillar",
			IntactCapacity = cap,
			SelfWeight = weight,
			Chunks = GridCodec.CreateMemberChunks(gx, gy, gz),
		}
	end

	local members: { [MemberId]: MemberData } = {
		Ground = makeMember(
			"Ground",
			"Foundation",
			Vector3.new(0, 0, 0),
			Vector3.new(30, 2, 10),
			Vector3.new(2, 2, 2),
			true,
			9999,
			0
		),
		PillarL = makeMember(
			"PillarL",
			"Pillar",
			Vector3.new(-8, 6, 0),
			Vector3.new(4, 10, 4),
			Vector3.new(1, 2, 1),
			false,
			100,
			10
		),
		PillarR = makeMember(
			"PillarR",
			"Pillar",
			Vector3.new(8, 6, 0),
			Vector3.new(4, 10, 4),
			Vector3.new(1, 2, 1),
			false,
			100,
			10
		),
		Beam = makeMember(
			"Beam",
			"Slab",
			Vector3.new(0, 11.5, 0),
			Vector3.new(22, 1, 6),
			Vector3.new(2, 1, 2),
			false,
			300,
			60
		),
	}

	local ports = SupportGraph.BuildContactPorts(members)
	local broken: { [MemberId]: boolean } = {}
	local timers: { [MemberId]: number } = {}

	-- 1. Ambos pilares intactos: nada desconectado
	local r1 = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.05)
	if #r1.DisconnectedIds > 0 or #r1.FailedOverloadIds > 0 then
		return false, "Edifício intacto não deveria falhar."
	end

	-- 2. Cortar PillarL: PillarR aguenta 60+10 = 70 <= 100
	broken["PillarL"] = true
	local r2 = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.2)
	if #r2.DisconnectedIds > 0 or #r2.FailedOverloadIds > 0 then
		return false, "Viga deveria permanecer suportada por PillarR."
	end

	-- 3. Entalhar PillarR para seção <= 6/16 (capacidade 37.5 < carga 70) -> deve falhar após 0.15s contínuos
	local pr = members["PillarR"]
	local chunk = pr.Chunks[GridCodec.MakeChunkKey(0, 0, 0)]
	for gz = 0, 3 do
		for gx = 0, 3 do
			if gx * 4 + gz < 10 then
				GridCodec.ForceClearCell(chunk, gx, 2, gz, 160)
			end
		end
	end
	local r3a = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.08)
	if #r3a.FailedOverloadIds > 0 then
		return false, "PillarR não deveria romper antes de 0.15s."
	end
	local r3b = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.09)
	if #r3b.FailedOverloadIds ~= 1 or r3b.FailedOverloadIds[1] ~= "PillarR" then
		return false, "PillarR deveria romper por sobrecarga após >= 0.15s."
	end

	return true, "SupportGraph OK (BFS multiorigem, seção mínima e sobrecarga 0.15s)."
end

return table.freeze(SupportGraph)
