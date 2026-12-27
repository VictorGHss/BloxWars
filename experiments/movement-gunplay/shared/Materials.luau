--!strict

export type MaterialStats = {
	DisplayName: string,
	RifleMultiplier: number, -- Multiplicador aplicado a Rifle.StructuralDamage
	SledgeMultiplier: number, -- Multiplicador aplicado a WorldTools.SledgeDamage
	RadiusMultiplier: number,
	ImpactColor: Color3,
}

local Materials: { [string]: MaterialStats } = {
	Glass = {
		DisplayName = "Vidro",
		RifleMultiplier = 4.0, -- Quebra com facilidade (20 dmg vs 36 HP)
		SledgeMultiplier = 2.5,
		RadiusMultiplier = 1.2,
		ImpactColor = Color3.fromRGB(165, 240, 248),
	},
	Wood = {
		DisplayName = "Madeira",
		RifleMultiplier = 2.8, -- Material leve: ~14 dmg por tiro
		SledgeMultiplier = 1.35,
		RadiusMultiplier = 1.1,
		ImpactColor = Color3.fromRGB(186, 134, 82),
	},
	Brick = {
		DisplayName = "Tijolo",
		RifleMultiplier = 1.6, -- ~8 dmg por tiro
		SledgeMultiplier = 1.15,
		RadiusMultiplier = 1.0,
		ImpactColor = Color3.fromRGB(184, 96, 74),
	},
	Concrete = {
		DisplayName = "Concreto",
		RifleMultiplier = 1.0, -- 5 dmg por tiro (~5.6x menor que 28)
		SledgeMultiplier = 1.0, -- Marreta preservada forte (48 dmg)
		RadiusMultiplier = 1.0,
		ImpactColor = Color3.fromRGB(162, 174, 182),
	},
	ReinforcedConcrete = {
		DisplayName = "Concreto Reforçado",
		RifleMultiplier = 0.55, -- ~2.75 dmg por tiro
		SledgeMultiplier = 0.72,
		RadiusMultiplier = 0.85,
		ImpactColor = Color3.fromRGB(122, 136, 146),
	},
	Metal = {
		DisplayName = "Metal",
		RifleMultiplier = 0.35, -- ~1.75 dmg por tiro
		SledgeMultiplier = 0.55,
		RadiusMultiplier = 0.75,
		ImpactColor = Color3.fromRGB(255, 214, 128),
	},
}

local function get(name: string?): MaterialStats
	if name and Materials[name] then
		return Materials[name]
	end
	return Materials.Concrete
end

return table.freeze({
	List = table.freeze(Materials),
	Get = get,
})
