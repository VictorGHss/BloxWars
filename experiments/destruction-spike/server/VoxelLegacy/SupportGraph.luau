--!strict

local GridCodec = require(script.Parent:WaitForChild("GridCodec"))
local Types = require(script.Parent:WaitForChild("Types"))

type MemberId = Types.MemberId
type ComponentId = Types.ComponentId
type CellId = Types.CellId
type MemberData = Types.MemberData
type ComponentNode = Types.ComponentNode
type ContactPort = Types.ContactPort
type DisconnectedIsland = Types.DisconnectedIsland

export type MemberAnalysis = {
	MemberId: MemberId,
	ComponentCount: number,
	TotalSolidCells: number,
	MinCrossSectionRatio: number,
	IsSeveredVertically: boolean,
	RevisionSum: number,
	Components: { ComponentNode },
	CellToComponent: { [CellId]: ComponentId }?,
}

export type ContactCacheEntry = {
	FromRevision: number,
	FromSolid: number,
	ToRevision: number,
	ToSolid: number,
	Ports: { ContactPort },
}

export type AnalysisCache = { [MemberId]: MemberAnalysis }
export type ContactCache = { [string]: ContactCacheEntry }

export type EvaluationResult = {
	DisconnectedIds: { MemberId },
	DisconnectedIslands: { DisconnectedIsland },
	OverloadedIds: { MemberId },
	FailedOverloadIds: { MemberId },
	FailedOverloadIslands: { DisconnectedIsland },
	LoadByMember: { [MemberId]: number },
	CapacityByMember: { [MemberId]: number },
}

local OVERLOAD_DURATION_SECONDS = 0.15
local CONTACT_TOLERANCE_STUDS = 0.35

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

local function computeMemberStats(member: MemberData): (number, number)
	local solid = 0
	local rev = 0
	for _, chunk in pairs(member.Chunks) do
		solid += chunk.SolidCount
		rev += chunk.Revision
	end
	return solid, rev
end

local function aabbOverlap(
	aMin: Vector3,
	aMax: Vector3,
	bMin: Vector3,
	bMax: Vector3,
	tolerance: number
): (boolean, number, number, number)
	local x = math.min(aMax.X, bMax.X) - math.max(aMin.X, bMin.X)
	local y = math.min(aMax.Y, bMax.Y) - math.max(aMin.Y, bMin.Y)
	local z = math.min(aMax.Z, bMax.Z) - math.max(aMin.Z, bMin.Z)
	if x < -tolerance or y < -tolerance or z < -tolerance then
		return false, 0, 0, 0
	end
	return true, x, y, z
end

local function computeCellWorldBounds(
	member: MemberData,
	gx: number,
	gy: number,
	gz: number
): (Vector3, Vector3, Vector3)
	local localCenter, cellSize = GridCodec.GetCellLocalBounds(member, gx, gy, gz)
	local worldCenter = member.OriginCFrame:PointToWorldSpace(localCenter)
	local half = cellSize * 0.5
	local r = member.OriginCFrame.RightVector
	local u = member.OriginCFrame.UpVector
	local b = member.OriginCFrame.LookVector
	local ex = math.abs(r.X) * half.X + math.abs(u.X) * half.Y + math.abs(b.X) * half.Z
	local ey = math.abs(r.Y) * half.X + math.abs(u.Y) * half.Y + math.abs(b.Y) * half.Z
	local ez = math.abs(r.Z) * half.X + math.abs(u.Z) * half.Y + math.abs(b.Z) * half.Z
	local ext = Vector3.new(ex, ey, ez)
	return worldCenter, worldCenter - ext, worldCenter + ext
end

local function expandBounds(
	minP: Vector3,
	maxP: Vector3,
	cMin: Vector3,
	cMax: Vector3
): (Vector3, Vector3)
	return Vector3.new(math.min(minP.X, cMin.X), math.min(minP.Y, cMin.Y), math.min(minP.Z, cMin.Z)),
		Vector3.new(math.max(maxP.X, cMax.X), math.max(maxP.Y, cMax.Y), math.max(maxP.Z, cMax.Z))
end

local function makeComponentId(memberId: MemberId, localIndex: number): ComponentId
	return string.format("%s#%d", memberId, localIndex)
end

-- Flood fill 6-vizinhos (faces apenas; aresta/canto não sustentam) gerando ComponentNodes e seção mínima.
function SupportGraph.AnalyzeMember(member: MemberData): MemberAnalysis
	local gxMax = member.GridX
	local gyMax = member.GridY
	local gzMax = member.GridZ
	local totalCells = math.max(1, gxMax * gyMax * gzMax)
	local solidCount, revSum = computeMemberStats(member)
	local memberMin, memberMax = getMemberWorldAABB(member)

	if solidCount <= 0 then
		return {
			MemberId = member.MemberId,
			ComponentCount = 0,
			TotalSolidCells = 0,
			MinCrossSectionRatio = 0,
			IsSeveredVertically = true,
			RevisionSum = revSum,
			Components = {},
			CellToComponent = nil,
		}
	end

	-- Caminho rápido para membros totalmente intactos (zero alocação de mapa celular)
	if solidCount == totalCells then
		local node: ComponentNode = {
			ComponentId = makeComponentId(member.MemberId, 1),
			MemberId = member.MemberId,
			LocalIndex = 1,
			IsIntactFull = true,
			CellIds = {},
			SolidCount = solidCount,
			Mass = if member.IsFoundation then 0 else member.SelfWeight,
			Capacity = member.IntactCapacity,
			MinCrossSectionRatio = 1.0,
			WorldMin = memberMin,
			WorldMax = memberMax,
			TouchesBottom = true,
			TouchesTop = true,
			IsFoundation = member.IsFoundation,
		}
		return {
			MemberId = member.MemberId,
			ComponentCount = 1,
			TotalSolidCells = solidCount,
			MinCrossSectionRatio = 1.0,
			IsSeveredVertically = false,
			RevisionSum = revSum,
			Components = { node },
			CellToComponent = nil,
		}
	end

	local visited: { [CellId]: boolean } = {}
	local cellToComp: { [CellId]: ComponentId } = {}
	local components: { ComponentNode } = {}
	local queue: { CellId } = {}
	local sliceArea = math.max(1, gxMax * gzMax)
	local hasPathBaseToTop = false
	local touchesBottomAny = false
	local touchesTopAny = false
	local minGlobalRatio = 1.0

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

				local localIndex = #components + 1
				local compId = makeComponentId(member.MemberId, localIndex)
				local cellIds: { CellId } = {}
				local compBottom = false
				local compTop = false
				local compMin = Vector3.new(math.huge, math.huge, math.huge)
				local compMax = Vector3.new(-math.huge, -math.huge, -math.huge)
				local layerCounts: { [number]: number } = {}

				visited[startId] = true
				table.clear(queue)
				table.insert(queue, startId)
				local head = 1

				while head <= #queue do
					local cid = queue[head]
					head += 1
					table.insert(cellIds, cid)
					cellToComp[cid] = compId

					local cx, cy, cz = GridCodec.UnpackCellId(member, cid)
					if cy == 0 then
						compBottom = true
					end
					if cy == gyMax - 1 then
						compTop = true
					end
					if member.Role == "Pillar" then
						layerCounts[cy] = (layerCounts[cy] or 0) + 1
					end

					local _wc, cMin, cMax = computeCellWorldBounds(member, cx, cy, cz)
					compMin, compMax = expandBounds(compMin, compMax, cMin, cMax)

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

				local compSolid = #cellIds
				local compRatio = 1.0
				if member.Role == "Pillar" then
					for _, count in pairs(layerCounts) do
						compRatio = math.min(compRatio, count / sliceArea)
					end
					minGlobalRatio = math.min(minGlobalRatio, compRatio)
				elseif member.Role == "Slab" then
					compRatio = math.max(0.15, compSolid / totalCells)
				end

				if compBottom then
					touchesBottomAny = true
				end
				if compTop then
					touchesTopAny = true
				end
				if compBottom and compTop then
					hasPathBaseToTop = true
				end

				local mass = if member.IsFoundation
					then 0
					else member.SelfWeight * (compSolid / totalCells)
				local capacity = if member.Role == "Pillar" or member.Role == "Slab"
					then member.IntactCapacity * compRatio
					else member.IntactCapacity

				table.insert(components, {
					ComponentId = compId,
					MemberId = member.MemberId,
					LocalIndex = localIndex,
					IsIntactFull = false,
					CellIds = cellIds,
					SolidCount = compSolid,
					Mass = mass,
					Capacity = capacity,
					MinCrossSectionRatio = compRatio,
					WorldMin = compMin,
					WorldMax = compMax,
					TouchesBottom = compBottom,
					TouchesTop = compTop,
					IsFoundation = member.IsFoundation,
				})
			end
		end
	end

	local severed = false
	if member.Role == "Pillar" then
		severed = not hasPathBaseToTop
			or not touchesBottomAny
			or not touchesTopAny
			or minGlobalRatio <= 0
	elseif member.Role == "Wall" and totalCells - solidCount > 4 then
		severed = not hasPathBaseToTop
	end

	return {
		MemberId = member.MemberId,
		ComponentCount = #components,
		TotalSolidCells = solidCount,
		MinCrossSectionRatio = if severed then 0 else minGlobalRatio,
		IsSeveredVertically = severed,
		RevisionSum = revSum,
		Components = components,
		CellToComponent = cellToComp,
	}
end

-- P1-04: reaproveita análise de membros cujas revisões e contagens sólidas não mudaram.
function SupportGraph.AnalyzeMemberCached(member: MemberData, cache: AnalysisCache?): MemberAnalysis
	if cache ~= nil then
		local existing = cache[member.MemberId]
		if existing ~= nil then
			local solid, rev = computeMemberStats(member)
			if existing.RevisionSum == rev and existing.TotalSolidCells == solid then
				return existing
			end
		end
	end
	local analysis = SupportGraph.AnalyzeMember(member)
	if cache ~= nil then
		cache[member.MemberId] = analysis
	end
	return analysis
end

-- Calcula portas candidatas de contato direcionadas (From = apoio -> To = apoiado) entre membros.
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

	local function supportAtHeight(
		lower: typeof(list[1]),
		upper: typeof(list[1]),
		footprint: number
	)
		-- Suporte vertical: topo encostado na base, embutido na fundação ou pilar atravessando laje.
		local insetIntoFoundation = lower.Member.IsFoundation
			and upper.Min.Y >= lower.Min.Y
			and upper.Min.Y <= lower.Max.Y + CONTACT_TOLERANCE_STUDS
			and upper.Max.Y > lower.Max.Y
		local crossesSlab = lower.Member.Role == "Pillar"
			and upper.Member.Role == "Slab"
			and lower.Min.Y < upper.Min.Y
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
			local ok, x, y, z = aabbOverlap(a.Min, a.Max, b.Min, b.Max, CONTACT_TOLERANCE_STUDS)
			if not ok then
				continue
			end
			if x > 0.01 and z > 0.01 then
				supportAtHeight(a, b, x * z)
				supportAtHeight(b, a, x * z)
			end

			-- Faces verticais compartilhadas conectam painéis/lintéis (arestas puras não sustentam).
			local contactArea = if y > 0.01
					and math.abs(x) <= CONTACT_TOLERANCE_STUDS
					and z > 0.01
				then y * z
				elseif y > 0.01 and math.abs(z) <= CONTACT_TOLERANCE_STUDS and x > 0.01 then y * x
				else 0
			if contactArea > 0 and not a.Member.IsFoundation and not b.Member.IsFoundation then
				connect(a.Member, b.Member, contactArea, true)
				connect(b.Member, a.Member, contactArea, true)
			end
		end
	end

	return ports
end

local function boxesTouchWithFace(
	aMin: Vector3,
	aMax: Vector3,
	bMin: Vector3,
	bMax: Vector3,
	isHorizontal: boolean,
	tolerance: number
): boolean
	local ok, ox, oy, oz = aabbOverlap(aMin, aMax, bMin, bMax, tolerance)
	if not ok then
		return false
	end
	if isHorizontal then
		return oy > 0.01
			and (
				(math.abs(ox) <= tolerance and oz > 0.01)
				or (math.abs(oz) <= tolerance and ox > 0.01)
				or (ox > 0.01 and oz > 0.01)
			)
	end
	return ox > 0.01 and oz > 0.01
end

local function cellBoxTouchesComponent(
	targetMember: MemberData,
	targetComp: ComponentNode,
	targetAnalysis: MemberAnalysis,
	cMin: Vector3,
	cMax: Vector3,
	isHorizontal: boolean,
	tolerance: number
): boolean
	if
		not boxesTouchWithFace(
			cMin,
			cMax,
			targetComp.WorldMin,
			targetComp.WorldMax,
			isHorizontal,
			tolerance
		)
	then
		return false
	end
	if targetComp.IsIntactFull then
		return true
	end

	-- Projeta a caixa da célula (expandida apenas por tolerance) no espaço local do alvo
	local halfExt = targetMember.Extents * 0.5
	local invCF = targetMember.OriginCFrame:Inverse()
	local localMin = Vector3.new(math.huge, math.huge, math.huge)
	local localMax = Vector3.new(-math.huge, -math.huge, -math.huge)
	local xs = { cMin.X, cMax.X }
	local ys = { cMin.Y, cMax.Y }
	local zs = { cMin.Z, cMax.Z }
	for _, x in ipairs(xs) do
		for _, y in ipairs(ys) do
			for _, z in ipairs(zs) do
				local lp = invCF:PointToWorldSpace(Vector3.new(x, y, z)) + halfExt
				localMin = Vector3.new(
					math.min(localMin.X, lp.X),
					math.min(localMin.Y, lp.Y),
					math.min(localMin.Z, lp.Z)
				)
				localMax = Vector3.new(
					math.max(localMax.X, lp.X),
					math.max(localMax.Y, lp.Y),
					math.max(localMax.Z, lp.Z)
				)
			end
		end
	end

	if
		localMax.X < -tolerance
		or localMin.X > targetMember.Extents.X + tolerance
		or localMax.Y < -tolerance
		or localMin.Y > targetMember.Extents.Y + tolerance
		or localMax.Z < -tolerance
		or localMin.Z > targetMember.Extents.Z + tolerance
	then
		return false
	end

	local pitch = targetMember.CellPitch
	local minGX =
		math.clamp(math.floor((localMin.X - tolerance) / pitch.X), 0, targetMember.GridX - 1)
	local maxGX =
		math.clamp(math.floor((localMax.X + tolerance) / pitch.X), 0, targetMember.GridX - 1)
	local minGY =
		math.clamp(math.floor((localMin.Y - tolerance) / pitch.Y), 0, targetMember.GridY - 1)
	local maxGY =
		math.clamp(math.floor((localMax.Y + tolerance) / pitch.Y), 0, targetMember.GridY - 1)
	local minGZ =
		math.clamp(math.floor((localMin.Z - tolerance) / pitch.Z), 0, targetMember.GridZ - 1)
	local maxGZ =
		math.clamp(math.floor((localMax.Z + tolerance) / pitch.Z), 0, targetMember.GridZ - 1)

	local cellToComp = targetAnalysis.CellToComponent
	for gz = minGZ, maxGZ do
		for gy = minGY, maxGY do
			for gx = minGX, maxGX do
				if GridCodec.IsMemberCellSolid(targetMember, gx, gy, gz) then
					local cid = GridCodec.PackCellId(targetMember, gx, gy, gz)
					if cellToComp == nil or cellToComp[cid] == targetComp.ComponentId then
						local _owc, oMin, oMax = computeCellWorldBounds(targetMember, gx, gy, gz)
						if boxesTouchWithFace(cMin, cMax, oMin, oMax, isHorizontal, tolerance) then
							return true
						end
					end
				end
			end
		end
	end
	return false
end

local function computeSolidContactArea(
	fromMember: MemberData,
	fromComp: ComponentNode,
	fromAnalysis: MemberAnalysis,
	toMember: MemberData,
	toComp: ComponentNode,
	toAnalysis: MemberAnalysis,
	isHorizontal: boolean
): number
	local ok, ox, oy, oz = aabbOverlap(
		fromComp.WorldMin,
		fromComp.WorldMax,
		toComp.WorldMin,
		toComp.WorldMax,
		CONTACT_TOLERANCE_STUDS
	)
	if not ok then
		return 0
	end

	if fromComp.IsIntactFull and toComp.IsIntactFull then
		if isHorizontal then
			local area = if math.abs(ox) <= CONTACT_TOLERANCE_STUDS and oz > 0.01
				then oy * oz
				elseif math.abs(oz) <= CONTACT_TOLERANCE_STUDS and ox > 0.01 then oy * ox
				else 0
			return if oy > 0.01 then area else 0
		end
		return if ox > 0.01 and oz > 0.01 then ox * oz else 0
	end

	-- Amostra o componente com menos células sólidas (ou não-intacto) contra o outro na região de sobreposição
	local sampleMember: MemberData
	local sampleComp: ComponentNode
	local otherMember: MemberData
	local otherComp: ComponentNode
	local otherAnalysis: MemberAnalysis
	if
		not fromComp.IsIntactFull
		and (toComp.IsIntactFull or fromComp.SolidCount <= toComp.SolidCount)
	then
		sampleMember = fromMember
		sampleComp = fromComp
		otherMember = toMember
		otherComp = toComp
		otherAnalysis = toAnalysis
	else
		sampleMember = toMember
		sampleComp = toComp
		otherMember = fromMember
		otherComp = fromComp
		otherAnalysis = fromAnalysis
	end

	local ovMin = Vector3.new(
		math.max(fromComp.WorldMin.X, toComp.WorldMin.X) - CONTACT_TOLERANCE_STUDS,
		math.max(fromComp.WorldMin.Y, toComp.WorldMin.Y) - CONTACT_TOLERANCE_STUDS,
		math.max(fromComp.WorldMin.Z, toComp.WorldMin.Z) - CONTACT_TOLERANCE_STUDS
	)
	local ovMax = Vector3.new(
		math.min(fromComp.WorldMax.X, toComp.WorldMax.X) + CONTACT_TOLERANCE_STUDS,
		math.min(fromComp.WorldMax.Y, toComp.WorldMax.Y) + CONTACT_TOLERANCE_STUDS,
		math.min(fromComp.WorldMax.Z, toComp.WorldMax.Z) + CONTACT_TOLERANCE_STUDS
	)

	local pitch = sampleMember.CellPitch
	local cellArea = if isHorizontal
		then pitch.Y * math.max(pitch.X, pitch.Z)
		else pitch.X * pitch.Z
	local solidArea = 0

	if sampleComp.IsIntactFull then
		local _sa = fromAnalysis
		for gz = 0, sampleMember.GridZ - 1 do
			for gy = 0, sampleMember.GridY - 1 do
				for gx = 0, sampleMember.GridX - 1 do
					local _wc, cMin, cMax = computeCellWorldBounds(sampleMember, gx, gy, gz)
					local hitOv = aabbOverlap(cMin, cMax, ovMin, ovMax, 0)
					if
						hitOv
						and cellBoxTouchesComponent(
							otherMember,
							otherComp,
							otherAnalysis,
							cMin,
							cMax,
							isHorizontal,
							CONTACT_TOLERANCE_STUDS
						)
					then
						solidArea += cellArea
					end
				end
			end
		end
	else
		for _, cid in ipairs(sampleComp.CellIds) do
			local gx, gy, gz = GridCodec.UnpackCellId(sampleMember, cid)
			local _wc, cMin, cMax = computeCellWorldBounds(sampleMember, gx, gy, gz)
			local hitOv = aabbOverlap(cMin, cMax, ovMin, ovMax, 0)
			if
				hitOv
				and cellBoxTouchesComponent(
					otherMember,
					otherComp,
					otherAnalysis,
					cMin,
					cMax,
					isHorizontal,
					CONTACT_TOLERANCE_STUDS
				)
			then
				solidArea += cellArea
			end
		end
	end

	return solidArea
end

local function isMemberFullyBroken(
	analysis: MemberAnalysis,
	disconnectedComps: { [ComponentId]: boolean }
): boolean
	if analysis.TotalSolidCells <= 0 then
		return true
	end
	if #analysis.Components == 0 then
		return true
	end
	for _, comp in ipairs(analysis.Components) do
		if not disconnectedComps[comp.ComponentId] then
			return false
		end
	end
	return true
end

local function collectAllSolidCellIds(member: MemberData): { CellId }
	local ids: { CellId } = {}
	for gz = 0, member.GridZ - 1 do
		for gy = 0, member.GridY - 1 do
			for gx = 0, member.GridX - 1 do
				if GridCodec.IsMemberCellSolid(member, gx, gy, gz) then
					table.insert(ids, GridCodec.PackCellId(member, gx, gy, gz))
				end
			end
		end
	end
	return ids
end

local function buildIslandRecord(
	islandComps: { ComponentNode },
	members: { [MemberId]: MemberData },
	analyses: { [MemberId]: MemberAnalysis },
	reason: "Disconnected" | "Overload"
): DisconnectedIsland
	local cellsByMember: { [MemberId]: { CellId } } = {}
	local compCountByMember: { [MemberId]: number } = {}
	local totalSolidCells = 0
	local hasSubstantialSlab = false
	local minP = Vector3.new(math.huge, math.huge, math.huge)
	local maxP = Vector3.new(-math.huge, -math.huge, -math.huge)

	for _, comp in ipairs(islandComps) do
		compCountByMember[comp.MemberId] = (compCountByMember[comp.MemberId] or 0) + 1
		totalSolidCells += comp.SolidCount
		minP, maxP = expandBounds(minP, maxP, comp.WorldMin, comp.WorldMax)

		local member = members[comp.MemberId]
		if member ~= nil then
			if member.Role == "Slab" then
				local totalSlabCells = math.max(1, member.GridX * member.GridY * member.GridZ)
				if
					comp.SolidCount >= 4
					and (comp.SolidCount * 2 >= totalSlabCells or comp.SolidCount >= 12)
				then
					hasSubstantialSlab = true
				end
			end
			local list = cellsByMember[comp.MemberId]
			if list == nil then
				list = {}
				cellsByMember[comp.MemberId] = list
			end
			if comp.IsIntactFull then
				for _, cid in ipairs(collectAllSolidCellIds(member)) do
					table.insert(list, cid)
				end
			else
				for _, cid in ipairs(comp.CellIds) do
					table.insert(list, cid)
				end
			end
		end
	end

	local fullMemberIds: { MemberId } = {}
	for memberId, count in pairs(compCountByMember) do
		local analysis = analyses[memberId]
		if analysis ~= nil and count >= #analysis.Components then
			table.insert(fullMemberIds, memberId)
		end
	end

	return {
		Components = islandComps,
		CellsByMember = cellsByMember,
		FullMemberIds = fullMemberIds,
		TotalSolidCells = totalSolidCells,
		HasSubstantialSlab = hasSubstantialSlab,
		WorldMin = minP,
		WorldMax = maxP,
		Reason = reason,
	}
end

-- Executa BFS multiorigem por COMPONENTES sólidos + agrupamento por ilha + capacidade de carga (0.15s).
function SupportGraph.EvaluateBuilding(
	members: { [MemberId]: MemberData },
	ports: { ContactPort },
	brokenMembers: { [MemberId]: boolean },
	overloadTimers: { [string]: number },
	dt: number,
	analysisCache: AnalysisCache?,
	contactCache: ContactCache?
): EvaluationResult
	local analyses: { [MemberId]: MemberAnalysis } = {}
	local compById: { [ComponentId]: ComponentNode } = {}
	local capacityByMember: { [MemberId]: number } = {}
	local loadByMember: { [MemberId]: number } = {}
	local loadByComp: { [ComponentId]: number } = {}
	local outgoing: { [ComponentId]: { ContactPort } } = {}
	local incomingSupports: { [ComponentId]: { ContactPort } } = {}
	local undirected: { [ComponentId]: { ComponentId } } = {}

	for memberId, member in pairs(members) do
		if brokenMembers[memberId] then
			continue
		end
		local analysis = SupportGraph.AnalyzeMemberCached(member, analysisCache)
		analyses[memberId] = analysis
		capacityByMember[memberId] = member.IntactCapacity * analysis.MinCrossSectionRatio
		loadByMember[memberId] = 0
		for _, comp in ipairs(analysis.Components) do
			compById[comp.ComponentId] = comp
			loadByComp[comp.ComponentId] = comp.Mass
			outgoing[comp.ComponentId] = {}
			incomingSupports[comp.ComponentId] = {}
			undirected[comp.ComponentId] = {}
		end
	end

	-- Resolve contatos no nível de componentes com cache por par de membros
	for _, port in ipairs(ports) do
		local fromMember = members[port.FromMemberId]
		local toMember = members[port.ToMemberId]
		local fromA = analyses[port.FromMemberId]
		local toA = analyses[port.ToMemberId]
		if fromMember == nil or toMember == nil or fromA == nil or toA == nil then
			continue
		end
		if fromA.TotalSolidCells <= 0 or toA.TotalSolidCells <= 0 then
			continue
		end

		local resolvedPorts: { ContactPort }
		local cacheKey = port.FromMemberId
			.. "|"
			.. port.ToMemberId
			.. "|"
			.. (if port.IsHorizontal then "H" else "V")
		local cached = if contactCache ~= nil then contactCache[cacheKey] else nil
		if
			cached ~= nil
			and cached.FromRevision == fromA.RevisionSum
			and cached.FromSolid == fromA.TotalSolidCells
			and cached.ToRevision == toA.RevisionSum
			and cached.ToSolid == toA.TotalSolidCells
		then
			resolvedPorts = cached.Ports
		else
			resolvedPorts = {}
			for _, compFrom in ipairs(fromA.Components) do
				for _, compTo in ipairs(toA.Components) do
					local area = computeSolidContactArea(
						fromMember,
						compFrom,
						fromA,
						toMember,
						compTo,
						toA,
						port.IsHorizontal
					)
					if area > 0.01 then
						table.insert(resolvedPorts, {
							FromMemberId = port.FromMemberId,
							ToMemberId = port.ToMemberId,
							FromComponentId = compFrom.ComponentId,
							ToComponentId = compTo.ComponentId,
							ContactArea = area,
							IsHorizontal = port.IsHorizontal,
						})
					end
				end
			end
			if contactCache ~= nil then
				contactCache[cacheKey] = {
					FromRevision = fromA.RevisionSum,
					FromSolid = fromA.TotalSolidCells,
					ToRevision = toA.RevisionSum,
					ToSolid = toA.TotalSolidCells,
					Ports = resolvedPorts,
				}
			end
		end

		for _, rPort in ipairs(resolvedPorts) do
			local fromCompId = rPort.FromComponentId :: ComponentId
			local toCompId = rPort.ToComponentId :: ComponentId
			table.insert(outgoing[fromCompId], rPort)
			table.insert(incomingSupports[toCompId], rPort)
			table.insert(undirected[fromCompId], toCompId)
			table.insert(undirected[toCompId], fromCompId)
		end
	end

	-- 1. BFS multiorigem a partir dos componentes de fundação
	local reachable: { [ComponentId]: boolean } = {}
	local depthByComp: { [ComponentId]: number } = {}
	local queue: { ComponentId } = {}

	for compId, comp in pairs(compById) do
		if comp.IsFoundation then
			reachable[compId] = true
			depthByComp[compId] = 0
			table.insert(queue, compId)
		end
	end

	local head = 1
	while head <= #queue do
		local currentId = queue[head]
		head += 1
		local currentDepth = depthByComp[currentId] or 0
		for _, rPort in ipairs(outgoing[currentId]) do
			local nextId = rPort.ToComponentId :: ComponentId
			if not reachable[nextId] then
				reachable[nextId] = true
				depthByComp[nextId] = currentDepth + 1
				table.insert(queue, nextId)
			end
		end
	end

	-- Agrupa componentes desconectados em ilhas físicas independentes
	local disconnectedSet: { [ComponentId]: boolean } = {}
	local reachableOrder: { ComponentId } = {}
	for compId in pairs(compById) do
		if not reachable[compId] then
			disconnectedSet[compId] = true
		else
			table.insert(reachableOrder, compId)
		end
	end

	local disconnectedIslands: { DisconnectedIsland } = {}
	local islandVisited: { [ComponentId]: boolean } = {}
	for startCompId in pairs(disconnectedSet) do
		if islandVisited[startCompId] then
			continue
		end
		local islandComps: { ComponentNode } = {}
		local iQueue: { ComponentId } = { startCompId }
		islandVisited[startCompId] = true
		local iHead = 1
		while iHead <= #iQueue do
			local curId = iQueue[iHead]
			iHead += 1
			local node = compById[curId]
			if node ~= nil then
				table.insert(islandComps, node)
			end
			for _, neighborId in ipairs(undirected[curId]) do
				if disconnectedSet[neighborId] and not islandVisited[neighborId] then
					islandVisited[neighborId] = true
					table.insert(iQueue, neighborId)
				end
			end
		end
		table.insert(
			disconnectedIslands,
			buildIslandRecord(islandComps, members, analyses, "Disconnected")
		)
	end

	local disconnectedIds: { MemberId } = {}
	for memberId, analysis in pairs(analyses) do
		if isMemberFullyBroken(analysis, disconnectedSet) then
			table.insert(disconnectedIds, memberId)
		end
	end

	-- 2. Distribuição de carga do topo para a base proporcional às áreas ainda sólidas
	table.sort(reachableOrder, function(a: ComponentId, b: ComponentId): boolean
		return (depthByComp[a] or 0) > (depthByComp[b] or 0)
	end)

	for _, compId in ipairs(reachableOrder) do
		local comp = compById[compId]
		if comp.IsFoundation then
			continue
		end
		local depth = depthByComp[compId] or 0
		local validSupports: { ContactPort } = {}
		local totalArea = 0
		for _, rPort in ipairs(incomingSupports[compId]) do
			local fromCompId = rPort.FromComponentId :: ComponentId
			if reachable[fromCompId] and (depthByComp[fromCompId] or 0) < depth then
				table.insert(validSupports, rPort)
				totalArea += rPort.ContactArea
			end
		end
		if totalArea > 0 then
			local weight = loadByComp[compId] or 0
			for _, rPort in ipairs(validSupports) do
				local fromCompId = rPort.FromComponentId :: ComponentId
				loadByComp[fromCompId] = (loadByComp[fromCompId] or 0)
					+ weight * (rPort.ContactArea / totalArea)
			end
		end
		loadByMember[comp.MemberId] = (loadByMember[comp.MemberId] or 0) + (loadByComp[compId] or 0)
	end

	-- 3. Verifica capacidade de carga e janela contínua de sobrecarga (0.15s) por componente
	local overloadedMemberSet: { [MemberId]: boolean } = {}
	local overloadedIds: { MemberId } = {}
	local failedOverloadIds: { MemberId } = {}
	local failedOverloadIslands: { DisconnectedIsland } = {}

	for _, compId in ipairs(reachableOrder) do
		local comp = compById[compId]
		local member = members[comp.MemberId]
		if comp.IsFoundation or member.Role == "Wall" then
			overloadTimers[compId] = 0
			continue
		end
		local cap = comp.Capacity
		local load = loadByComp[compId] or 0
		if load > cap then
			if not overloadedMemberSet[comp.MemberId] then
				overloadedMemberSet[comp.MemberId] = true
				table.insert(overloadedIds, comp.MemberId)
			end
			local nextTimer = (overloadTimers[compId] or 0) + dt
			overloadTimers[compId] = nextTimer
			if nextTimer >= OVERLOAD_DURATION_SECONDS then
				table.insert(
					failedOverloadIslands,
					buildIslandRecord({ comp }, members, analyses, "Overload")
				)
				if comp.IsIntactFull or #analyses[comp.MemberId].Components == 1 then
					table.insert(failedOverloadIds, comp.MemberId)
				end
			end
		else
			overloadTimers[compId] = 0
		end
	end

	return {
		DisconnectedIds = disconnectedIds,
		DisconnectedIslands = disconnectedIslands,
		OverloadedIds = overloadedIds,
		FailedOverloadIds = failedOverloadIds,
		FailedOverloadIslands = failedOverloadIslands,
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
	local timers: { [string]: number } = {}
	local aCache: AnalysisCache = {}
	local cCache: ContactCache = {}

	-- 1. Ambos pilares intactos: nada desconectado
	local r1 = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.05, aCache, cCache)
	if #r1.DisconnectedIds > 0 or #r1.FailedOverloadIds > 0 then
		return false, "Edifício intacto não deveria falhar."
	end

	-- 2. Cortar PillarL: PillarR aguenta 60+10 = 70 <= 100
	broken["PillarL"] = true
	local r2 = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.2, aCache, cCache)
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
	local r3a = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.08, aCache, cCache)
	if #r3a.FailedOverloadIds > 0 then
		return false, "PillarR não deveria romper antes de 0.15s."
	end
	local r3b = SupportGraph.EvaluateBuilding(members, ports, broken, timers, 0.09, aCache, cCache)
	if #r3b.FailedOverloadIds ~= 1 or r3b.FailedOverloadIds[1] ~= "PillarR" then
		return false, "PillarR deveria romper por sobrecarga após >= 0.15s."
	end

	-- 4. P0-01: Anel cortado no meio de uma laje cruzando 2 chunks -> só o miolo cai
	local ringSlab = makeMember(
		"RingSlab",
		"Slab",
		Vector3.new(0, 11.5, 0),
		Vector3.new(40, 1, 12),
		Vector3.new(2, 1, 2),
		false,
		400,
		80
	)
	local supL = makeMember(
		"SupL",
		"Pillar",
		Vector3.new(-18, 6, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		300,
		10
	)
	local supR = makeMember(
		"SupR",
		"Pillar",
		Vector3.new(18, 6, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		300,
		10
	)
	local ringGround = makeMember(
		"RingGround",
		"Foundation",
		Vector3.new(0, 0, 0),
		Vector3.new(48, 2, 16),
		Vector3.new(2, 2, 2),
		true,
		9999,
		0
	)
	local ringBuilding = { RingGround = ringGround, SupL = supL, SupR = supR, RingSlab = ringSlab }
	local ringPorts = SupportGraph.BuildContactPorts(ringBuilding)
	-- Cortar anel fechado ao redor da região [gx=14..17, gz=2..3] cruzando fronteira de chunk (x=15|16)
	for gz = 1, 4 do
		for gx = 13, 18 do
			if gx == 13 or gx == 18 or gz == 1 or gz == 4 then
				local cx = math.floor(gx / GridCodec.CHUNK_SIZE)
				local c = ringSlab.Chunks[GridCodec.MakeChunkKey(cx, 0, 0)]
				if c ~= nil then
					GridCodec.ForceClearCell(c, gx - cx * GridCodec.CHUNK_SIZE, 0, gz, 160)
				end
			end
		end
	end
	local ringEval = SupportGraph.EvaluateBuilding(ringBuilding, ringPorts, {}, {}, 0.1)
	if #ringEval.DisconnectedIds ~= 0 then
		return false, "Anel cortado não deveria desconectar a laje inteira."
	end

	-- 5. R2: Progressão multi-pilar (4 pilares + laje pesada) com redistribuição de carga e cascata
	local quadGround = makeMember(
		"QGround",
		"Foundation",
		Vector3.new(0, 0, 0),
		Vector3.new(30, 2, 30),
		Vector3.new(2, 2, 2),
		true,
		9999,
		0
	)
	local pNW = makeMember(
		"PNW",
		"Pillar",
		Vector3.new(-8, 6, -8),
		Vector3.new(2, 10, 2),
		Vector3.new(1, 2, 1),
		false,
		90,
		8
	)
	local pNE = makeMember(
		"PNE",
		"Pillar",
		Vector3.new(8, 6, -8),
		Vector3.new(2, 10, 2),
		Vector3.new(1, 2, 1),
		false,
		90,
		8
	)
	local pSW = makeMember(
		"PSW",
		"Pillar",
		Vector3.new(-8, 6, 8),
		Vector3.new(2, 10, 2),
		Vector3.new(1, 2, 1),
		false,
		90,
		8
	)
	local pSE = makeMember(
		"PSE",
		"Pillar",
		Vector3.new(8, 6, 8),
		Vector3.new(2, 10, 2),
		Vector3.new(1, 2, 1),
		false,
		90,
		8
	)
	local qSlab = makeMember(
		"QSlab",
		"Slab",
		Vector3.new(0, 11.5, 0),
		Vector3.new(22, 1, 22),
		Vector3.new(2, 1, 2),
		false,
		500,
		200
	)
	local qBuilding =
		{ QGround = quadGround, PNW = pNW, PNE = pNE, PSW = pSW, PSE = pSE, QSlab = qSlab }
	local qPorts = SupportGraph.BuildContactPorts(qBuilding)
	local qBroken: { [MemberId]: boolean } = {}
	local qTimers: { [string]: number } = {}
	local qACache: AnalysisCache = {}
	local qCCache: ContactCache = {}

	-- 4 intactos: ~58 cada (<= 90) -> estável
	local q1 =
		SupportGraph.EvaluateBuilding(qBuilding, qPorts, qBroken, qTimers, 0.2, qACache, qCCache)
	if #q1.FailedOverloadIds > 0 or #q1.DisconnectedIds > 0 then
		return false, "4 pilares intactos não deveriam sobrecarregar."
	end

	-- Remove 1 pilar (3 restantes): ~74.6 cada (<= 90) -> ainda de pé
	qBroken["PNW"] = true
	local q2 =
		SupportGraph.EvaluateBuilding(qBuilding, qPorts, qBroken, qTimers, 0.2, qACache, qCCache)
	if #q2.FailedOverloadIds > 0 or #q2.DisconnectedIds > 0 then
		return false, "3 pilares ainda deveriam suportar a laje de peso 200."
	end

	-- Remove 2º pilar (2 restantes): ~108 cada (> 90) -> sobrecarga e ruptura após 0.15s
	qBroken["PNE"] = true
	local q3 =
		SupportGraph.EvaluateBuilding(qBuilding, qPorts, qBroken, qTimers, 0.2, qACache, qCCache)
	if #q3.OverloadedIds < 2 or #q3.FailedOverloadIds < 2 then
		return false, "2 pilares restantes deveriam sobrecarregar e falhar em cascata."
	end

	-- 6. Fixture de dois andares baseada no TestBuilding_01: isola a falha por capacidade dos pilares.
	local tbCap = 192 * 0.42
	local tbColW = 192 * 0.08
	local tbMembers: { [MemberId]: MemberData } = {
		TBFound = makeMember(
			"TBFound",
			"Foundation",
			Vector3.new(0, 0.5, 0),
			Vector3.new(38, 1, 26),
			Vector3.new(4, 1, 4),
			true,
			9999,
			0
		),
		TBS2 = makeMember(
			"TBS2",
			"Slab",
			Vector3.new(0, 13.5, 0),
			Vector3.new(36, 1, 24),
			Vector3.new(4, 1, 4),
			false,
			300, -- A laje transfere 235.28 unidades no caso intacto; este teste mede os pilares.
			69.12
		),
		TBRoof = makeMember(
			"TBRoof",
			"Slab",
			Vector3.new(0, 26.5, 0),
			Vector3.new(37, 1, 25),
			Vector3.new(4, 1, 4),
			false,
			165,
			74.0
		),
	}
	local tbCols = {
		{ "FL", -14, 8 },
		{ "FR", 14, 8 },
		{ "BL", -14, -8 },
		{ "BR", 14, -8 },
		{ "MF", -9, 8 },
		{ "MB", 0, -8 },
	}
	for _, c in ipairs(tbCols) do
		local id1 = "C_" .. c[1] .. "_F1"
		local id2 = "C_" .. c[1] .. "_F2"
		tbMembers[id1] = makeMember(
			id1,
			"Pillar",
			Vector3.new(c[2], 7, c[3]),
			Vector3.new(4, 12, 4),
			Vector3.new(2, 4, 2),
			false,
			tbCap,
			tbColW
		)
		tbMembers[id2] = makeMember(
			id2,
			"Pillar",
			Vector3.new(c[2], 20, c[3]),
			Vector3.new(4, 12, 4),
			Vector3.new(2, 4, 2),
			false,
			tbCap,
			tbColW
		)
	end
	local tbPorts = SupportGraph.BuildContactPorts(tbMembers)
	local tbBroken: { [MemberId]: boolean } = {}
	local tbTimers: { [string]: number } = {}
	local tbAC: AnalysisCache = {}
	local tbCC: ContactCache = {}

	local tb1 =
		SupportGraph.EvaluateBuilding(tbMembers, tbPorts, tbBroken, tbTimers, 0.2, tbAC, tbCC)
	if #tb1.FailedOverloadIds > 0 then
		return false, "TestBuilding intacto (6 colunas F1) não deveria falhar."
	end
	tbBroken["C_FL_F1"] = true
	tbBroken["C_FR_F1"] = true
	local tb2 =
		SupportGraph.EvaluateBuilding(tbMembers, tbPorts, tbBroken, tbTimers, 0.2, tbAC, tbCC)
	if #tb2.FailedOverloadIds > 0 then
		return false, "TestBuilding com 4 colunas F1 ainda deveria se sustentar."
	end
	tbBroken["C_BL_F1"] = true
	tbBroken["C_BR_F1"] = true
	local tb3 =
		SupportGraph.EvaluateBuilding(tbMembers, tbPorts, tbBroken, tbTimers, 0.2, tbAC, tbCC)
	if #tb3.OverloadedIds < 2 or #tb3.FailedOverloadIds < 2 then
		return false,
			"TestBuilding com apenas 2 colunas F1 deveria entrar em sobrecarga e colapsar."
	end
	if
		#ringEval.DisconnectedIslands ~= 1
		or ringEval.DisconnectedIslands[1].TotalSolidCells ~= 8
	then
		return false,
			string.format(
				"Anel deveria gerar 1 ilha de 8 células, obtido %d ilha(s).",
				#ringEval.DisconnectedIslands
			)
	end

	-- 5. P0-01: Pilar seccionado no 2º andar mantém o 1º andar sustentando o piso intermediário
	local pFloor1 = makeMember(
		"P1",
		"Pillar",
		Vector3.new(0, 6, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		300,
		10
	)
	local pFloor2 = makeMember(
		"P2",
		"Pillar",
		Vector3.new(0, 17, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		300,
		10
	)
	local midSlab = makeMember(
		"MidSlab",
		"Slab",
		Vector3.new(0, 11.5, 0),
		Vector3.new(14, 1, 8),
		Vector3.new(2, 1, 2),
		false,
		400,
		30
	)
	local twoStorey = { Ground = members.Ground, P1 = pFloor1, MidSlab = midSlab, P2 = pFloor2 }
	local twoPorts = SupportGraph.BuildContactPorts(twoStorey)
	local twoEval = SupportGraph.EvaluateBuilding(twoStorey, twoPorts, { P2 = true }, {}, 0.1)
	if #twoEval.DisconnectedIds > 0 then
		return false, "Cortar pilar do 2º andar não pode derrubar o piso intermediário."
	end

	-- 6. P0-02: Dois fragmentos distantes de 6 células retornam 2 ilhas separadas
	local fragSlab = makeMember(
		"FragSlab",
		"Slab",
		Vector3.new(0, 11.5, 0),
		Vector3.new(32, 1, 6),
		Vector3.new(2, 1, 2),
		false,
		300,
		20
	)
	-- Remove todas as células exceto 2 ilhas de 6 células cada (gx=0..1, gz=0..2 e gx=14..15, gz=0..2)
	local fragChunk = fragSlab.Chunks[GridCodec.MakeChunkKey(0, 0, 0)]
	for gz = 0, 2 do
		for gx = 2, 13 do
			GridCodec.ForceClearCell(fragChunk, gx, 0, gz, 160)
		end
	end
	local fragBuilding = { Ground = members.Ground, FragSlab = fragSlab }
	local fragEval = SupportGraph.EvaluateBuilding(fragBuilding, {}, {}, {}, 0.1)
	if #fragEval.DisconnectedIslands ~= 2 then
		return false,
			string.format(
				"Dois fragmentos distantes devem formar 2 ilhas separadas, obtido %d.",
				#fragEval.DisconnectedIslands
			)
	end

	-- 7. Regressão BLOX-HOTFIX-B-R1: duas marretadas consecutivas em parede sobre Foundation sem colapso indevido
	local sledgeWall = makeMember(
		"SledgeWall",
		"Wall",
		Vector3.new(0, 7, 0),
		Vector3.new(12, 12, 2),
		Vector3.new(2, 2, 1),
		false,
		9999,
		20
	)
	local swBuilding = { Ground = members.Ground, SledgeWall = sledgeWall }
	local swPorts = SupportGraph.BuildContactPorts(swBuilding)
	local swChunk = sledgeWall.Chunks[GridCodec.MakeChunkKey(0, 0, 0)]
	GridCodec.ApplyCellDamage(swChunk, 2, 2, 0, 55, 100)
	GridCodec.ApplyCellDamage(swChunk, 2, 2, 0, 55, 100) -- 2ª marretada remove a célula frontal
	local swEval = SupportGraph.EvaluateBuilding(swBuilding, swPorts, {}, {}, 0.1)
	if #swEval.DisconnectedIds > 0 or #swEval.DisconnectedIslands > 0 then
		return false, "Duas marretadas na parede sobre Foundation não podem derrubar a parede."
	end

	-- 8. Regressão BLOX-HOTFIX-B-R1: separação real de 1 célula vazia não cria contato fantasma
	local gapPillar = makeMember(
		"GapPillar",
		"Pillar",
		Vector3.new(0, 6, 0),
		Vector3.new(4, 10, 4),
		Vector3.new(1, 2, 1),
		false,
		200,
		10
	)
	local gapSlab = makeMember(
		"GapSlab",
		"Slab",
		Vector3.new(0, 11.5, 0),
		Vector3.new(10, 1, 6),
		Vector3.new(2, 1, 2),
		false,
		300,
		20
	)
	local gapBuilding = { Ground = members.Ground, GapPillar = gapPillar, GapSlab = gapSlab }
	local gapPorts = SupportGraph.BuildContactPorts(gapBuilding)
	-- Remove toda a camada superior (gy = 4, 2 studs de vão real) do pilar
	local gpChunk = gapPillar.Chunks[GridCodec.MakeChunkKey(0, 0, 0)]
	for gz = 0, 3 do
		for gx = 0, 3 do
			GridCodec.ForceClearCell(gpChunk, gx, 4, gz, 160)
		end
	end
	local gapEval = SupportGraph.EvaluateBuilding(gapBuilding, gapPorts, {}, {}, 0.1)
	if #gapEval.DisconnectedIslands == 0 then
		return false, "Separação real entre pilar e laje não pode manter contato fantasma."
	end

	return true,
		"SupportGraph OK (componentes, cache, contato célula-a-célula, marretadas, vão real, anel, pilares e sobrecarga 0.15s)."
end

return table.freeze(SupportGraph)
