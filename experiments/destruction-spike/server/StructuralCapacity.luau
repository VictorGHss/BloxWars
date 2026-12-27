--!strict

-- DESTR-02 — Avaliação simplificada de capacidade estrutural por seção mínima e material.
-- Não tenta simular engenharia realista; usa parâmetros configuráveis de gameplay.

local SupportGraph = require(script.Parent.VoxelLegacy.SupportGraph)

export type MaterialThresholds = {
	MinCrossSectionRatio: number, -- Abaixo desta fração na seção mais fina, o apoio cede
	MinSolidRatio: number, -- Abaixo desta fração de volume sólido restante, o apoio cede
}

local DEFAULT_THRESHOLDS: MaterialThresholds = {
	MinCrossSectionRatio = 0.35,
	MinSolidRatio = 0.40,
}

local THRESHOLDS_BY_MATERIAL: { [string]: MaterialThresholds } = {
	Concrete = table.freeze({ MinCrossSectionRatio = 0.35, MinSolidRatio = 0.40 }),
	ReinforcedConcrete = table.freeze({ MinCrossSectionRatio = 0.25, MinSolidRatio = 0.32 }),
	Brick = table.freeze({ MinCrossSectionRatio = 0.45, MinSolidRatio = 0.48 }),
	Wood = table.freeze({ MinCrossSectionRatio = 0.50, MinSolidRatio = 0.52 }),
	Metal = table.freeze({ MinCrossSectionRatio = 0.25, MinSolidRatio = 0.30 }),
}

local StructuralCapacity = {}

StructuralCapacity.Thresholds = table.freeze(THRESHOLDS_BY_MATERIAL)

function StructuralCapacity.GetThresholds(materialKind: string?): MaterialThresholds
	if materialKind and THRESHOLDS_BY_MATERIAL[materialKind] then
		return THRESHOLDS_BY_MATERIAL[materialKind]
	end
	return DEFAULT_THRESHOLDS
end

-- Retorna: (isCapable, bestCrossSectionRatio, solidRatio)
function StructuralCapacity.EvaluateSupport(
	memberData: any,
	materialKind: string?
): (boolean, number, number)
	local thresholds = StructuralCapacity.GetThresholds(materialKind)
	local totalCells = math.max(1, memberData.GridX * memberData.GridY * memberData.GridZ)
	local analysis = SupportGraph.AnalyzeMember(memberData)
	local solidRatio = analysis.TotalSolidCells / totalCells

	if analysis.TotalSolidCells <= 0 or solidRatio < thresholds.MinSolidRatio then
		return false, 0, solidRatio
	end

	local bestCross = 0
	local hasConnectingComponent = false
	for _, component in analysis.Components do
		if component.TouchesBottom and component.TouchesTop then
			hasConnectingComponent = true
			if component.MinCrossSectionRatio > bestCross then
				bestCross = component.MinCrossSectionRatio
			end
		end
	end

	if not hasConnectingComponent then
		return false, 0, solidRatio
	end

	return bestCross >= thresholds.MinCrossSectionRatio, bestCross, solidRatio
end

return table.freeze(StructuralCapacity)
