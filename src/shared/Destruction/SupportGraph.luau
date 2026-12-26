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
local CONTACT_TOLERANCE_STUDS = 0.6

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
	elseif member.Role == "Wall" and totalCells - solidCount > 4 then
		severed = not hasPathBaseToTop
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
	local hasPillars = false

	for _, member in pairs(members) do
		hasPillars = hasPillars or member.Role == "Pillar"
		local minP, maxP = getMemberWorldAABB(member)
		table.insert(list, { Member = member, Min = minP, Max = maxP })
	end

	local function connect(from: MemberData, to: MemberData, area: number, horizontal: boolean)
		if to.IsFoundation or (from.Role == "Wall" and hasPillars and to.Role ~= "Wall") then
			return
		end
		table.insert(ports, {
			FromMemberId = from.MemberId,
			ToMemberId = to.MemberId,
			ContactArea = area,
			IsHorizontal = horizontal,
		})
	end

	local function supportAtHeight(lower: typeof(list[1]), upper: typeof(list[1]), footprint: number)
		-- A continuous pillar can pass through the slab it carries.
		local insetIntoFoundation = lower.Member.IsFoundation
			and upper.Min.Y >= lower.Min.Y
			and upper.Min.Y <= lower.Max.Y + CONTACT_TOLERANCE_STUDS
			and upper.Max.Y > lower.Max.Y
		local crossesSlab = lower.Member.Role == "Pillar" and upper.Member.Role == "Slab" and lower.Min.Y < upper.Min.Y
		if
			insetIntoFoundation
			or (lower.Min.Y < upper.Min.Y and math.abs(lower.Max.Y - upper.Min.Y) <= CONTACT_TOLERANCE_STUDS)
			or (crossesSlab and lower.Max.Y >= upper.Min.Y - CONTACT_TOLERANCE_STUDS)
		then
			connect(lower.Member, upper.Member, footprint, false)
		end
	end

	for i, a in ipairs(list) do
		for j = i + 1, #list do
			local b = list[j]
			local x = math.min(a.Max.X, b.Max.X) - math.max(a.Min.X, b.Min.X)
			local y = math.min(a.Max.Y, b.Max.Y) - math.max(a.Min.Y, b.Min.Y)
			local z = math.min(a.Max.Z, b.Max.Z) - math.max(a.Min.Z, b.Min.Z)
			local tolerance = CONTACT_TOLERANCE_STUDS
			if x < -tolerance or y < -tolerance or z < -tolerance then
				continue
			end
			if x > 0.01 and z > 0.01 then
				supportAtHeight(a, b, x * z)
				supportAtHeight(b, a, x * z)
			end

			-- Adjacent panels support lintels and keep old, tiled walls connected.
			-- Two near faces still need shared area, so corners alone cannot carry load.
			local contactArea = if y > 0.01
					and math.abs(x) <= tolerance
					and z > 0.01
				then y * z
				elseif y > 0.01 and math.abs(z) <= tolerance and x > 0.01 then y * x
				else 0
			if contactArea > 0 and not a.Member.IsFoundation and not b.Member.IsFoundation then
				connect(a.Member, b.Member, contactArea, true)
				connect(b.Member, a.Member, contactArea, true)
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
		if fromA.IsSeveredVertically and (members[port.FromMemberId].Role == "Pillar" or not port.IsHorizontal) then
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

	local wall = makeMember(
		"Wall",
		"Wall",
		Vector3.new(0, 6.55, 0),
		Vector3.new(8, 10, 2),
		Vector3.new(2, 2, 2),
		false,
		9999,
		10
	)
	local roof =
		makeMember("Roof", "Slab", Vector3.new(0, 12.6, 0), Vector3.new(10, 1, 6), Vector3.new(2, 1, 2), false, 300, 35)
	local house = { Ground = members.Ground, Wall = wall, Roof = roof }
	local housePorts = SupportGraph.BuildContactPorts(house)
	local houseChunk = wall.Chunks[GridCodec.MakeChunkKey(0, 0, 0)]
	for gx = 0, 3 do
		GridCodec.ForceClearCell(houseChunk, gx, 2, 0, wall.MaxCellHP)
	end
	local opening = SupportGraph.EvaluateBuilding(house, housePorts, {}, {}, 0.2)
	if #opening.DisconnectedIds > 0 or #opening.FailedOverloadIds > 0 then
		return false, "A four-cell opening in a grounded house wall must not drop its roof."
	end

	-- Some pillars span multiple storeys and their centres align with the intermediate floor.
	local through = makeMember(
		"Through",
		"Pillar",
		Vector3.new(0, 6, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		260,
		25
	)
	local floor =
		makeMember("Floor", "Slab", Vector3.new(0, 6, 0), Vector3.new(14, 1, 8), Vector3.new(2, 1, 2), false, 420, 30)
	local framed = { Ground = members.Ground, Wall = wall, Floor = floor, Through = through }
	local framedPorts = SupportGraph.BuildContactPorts(framed)
	local framedHit = SupportGraph.EvaluateBuilding(framed, framedPorts, { Wall = true }, {}, 0.2)
	if #framedHit.DisconnectedIds > 0 or #framedHit.FailedOverloadIds > 0 then
		return false, "The intermediate floor must remain on its pillar after losing a wall."
	end
	local framedBreak = SupportGraph.EvaluateBuilding(framed, framedPorts, { Through = true }, {}, 0.2)
	if not table.find(framedBreak.DisconnectedIds, "Floor") then
		return false, "An infill wall must not replace a failed pillar."
	end

	return true, "SupportGraph OK (BFS multiorigem, seção mínima e sobrecarga 0.15s)."
end

return table.freeze(SupportGraph)
