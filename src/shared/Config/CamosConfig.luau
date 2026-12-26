--!strict

export type WeaponCategory = "SMG" | "AssaultRifle" | "LMG" | "Sniper" | "DMR" | "Shotgun" | "Sidearm"

export type BaseChallengeConfig = {
	Id: string,
	DisplayName: string,
	Description: string,
	Targets: { number },
}

export type CategoryChallengeConfig = {
	Category: WeaponCategory,
	DisplayName: string,
	Description: string,
	TargetCount: number,
}

export type GoldMasteryConfig = {
	Id: string,
	DisplayName: string,
	RequiresAllBaseChallenges: boolean,
	ThreeKillStreaksRequired: number,
	FinishType: string,
	UsesSurfaceAppearance: boolean,
	CamoSlotTag: string,
}

export type PlatinumMasteryConfig = {
	Id: string,
	DisplayName: string,
	RequiresGoldInCategory: boolean,
	WeaponsPerCategory: number,
}

export type GlobalMasteryConfig = {
	Id: string,
	DisplayName: string,
	RequiresPlatinumInAllCategories: boolean,
	TotalCategories: number,
	TotalWeapons: number,
}

local CamoSlotTag = "CamoSlot"
local WeaponsPerCategory = 3
local TotalCategories = 7
local TotalWeapons = WeaponsPerCategory * TotalCategories

local CategoryChallenges: { [WeaponCategory]: CategoryChallengeConfig } = table.freeze({
	SMG = table.freeze({
		Category = "SMG",
		DisplayName = "Combate Aproximado",
		Description = "Baixas a menos de 8m ou logo após Slide Cancel / salto vertical.",
		TargetCount = 40,
	}),
	Shotgun = table.freeze({
		Category = "Shotgun",
		DisplayName = "Pressão de Curto Alcance",
		Description = "Baixas a menos de 8m ou logo após Slide Cancel / salto vertical.",
		TargetCount = 40,
	}),
	AssaultRifle = table.freeze({
		Category = "AssaultRifle",
		DisplayName = "Domínio de Média e Longa Distância",
		Description = "Baixas a mais de 35m de distância.",
		TargetCount = 40,
	}),
	DMR = table.freeze({
		Category = "DMR",
		DisplayName = "Fogo de Precisão",
		Description = "Baixas a mais de 35m de distância.",
		TargetCount = 35,
	}),
	LMG = table.freeze({
		Category = "LMG",
		DisplayName = "Fogo de Supressão",
		Description = "Baixas contra alvos sob supressão ou em zonas de objetivo.",
		TargetCount = 45,
	}),
	Sniper = table.freeze({
		Category = "Sniper",
		DisplayName = "Tiro Decisivo",
		Description = "Baixas em 1 disparo ou a mais de 75m de distância.",
		TargetCount = 30,
	}),
	Sidearm = table.freeze({
		Category = "Sidearm",
		DisplayName = "Saque Rápido",
		Description = "Baixas após troca rápida com a arma primária esgotada.",
		TargetCount = 25,
	}),
})

local BaseChallenges: { [string]: BaseChallengeConfig } = table.freeze({
	Volume = table.freeze({
		Id = "Volume",
		DisplayName = "Volume de Baixas",
		Description = "Acumule baixas confirmadas com a arma.",
		Targets = table.freeze({ 50, 100, 200 }),
	}),
	Precision = table.freeze({
		Id = "Precision",
		DisplayName = "Precisão",
		Description = "Acumule headshots com a arma.",
		Targets = table.freeze({ 30, 60 }),
	}),
	Category = table.freeze({
		Id = "Category",
		DisplayName = "Especialidade da Categoria",
		Description = "Cumpra o desafio tático específico da categoria da arma.",
		Targets = table.freeze({ 1 }),
	}),
	Consistency = table.freeze({
		Id = "Consistency",
		DisplayName = "Consistência",
		Description = "Conquiste Double Kills ou séries de 3 baixas consecutivas sem morrer.",
		Targets = table.freeze({ 15 }),
	}),
})

local Gold: GoldMasteryConfig = table.freeze({
	Id = "Gold",
	DisplayName = "Ouro",
	RequiresAllBaseChallenges = true,
	ThreeKillStreaksRequired = 10,
	FinishType = "Metallic",
	UsesSurfaceAppearance = true,
	CamoSlotTag = CamoSlotTag,
})

local Platinum: PlatinumMasteryConfig = table.freeze({
	Id = "Platinum",
	DisplayName = "Platina",
	RequiresGoldInCategory = true,
	WeaponsPerCategory = WeaponsPerCategory,
})

local GlobalMastery: GlobalMasteryConfig = table.freeze({
	Id = "ObsidianPrismatic",
	DisplayName = "Obsidiana Prismática",
	RequiresPlatinumInAllCategories = true,
	TotalCategories = TotalCategories,
	TotalWeapons = TotalWeapons,
})

local CamosConfig = {}

CamosConfig.CamoSlotTag = CamoSlotTag
CamosConfig.WeaponsPerCategory = WeaponsPerCategory
CamosConfig.TotalCategories = TotalCategories
CamosConfig.TotalWeapons = TotalWeapons
CamosConfig.BaseChallenges = BaseChallenges
CamosConfig.CategoryChallenges = CategoryChallenges
CamosConfig.Gold = Gold
CamosConfig.Platinum = Platinum
CamosConfig.GlobalMastery = GlobalMastery

function CamosConfig.GetCategoryChallenge(category: WeaponCategory): CategoryChallengeConfig?
	return CategoryChallenges[category]
end

return table.freeze(CamosConfig)
