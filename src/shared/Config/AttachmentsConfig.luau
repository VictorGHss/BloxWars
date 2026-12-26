--!strict

export type SoldierClass = "Assault" | "Engineer" | "Support" | "Recon"
export type WeaponCategory = "SMG" | "AssaultRifle" | "LMG" | "Sniper" | "DMR" | "Shotgun" | "Sidearm"
export type GunsmithSlot = "Optic" | "Muzzle" | "Barrel" | "Stock" | "Underbarrel" | "MagAmmo"
export type PlusAxis = "Optic" | "Muzzle" | "Underbarrel" | "MagAmmo"

export type AttachmentModifiers = {
	ADSMod: number,
	MoveSpeedMod: number,
	RecoilVMod: number,
	RecoilHMod: number,
	BulletSpeedMod: number,
	RangeMod: number,
	ReloadMod: number,
}

export type AttachmentConfig = {
	Id: string,
	DisplayName: string,
	Slot: GunsmithSlot,
	IsPlusSlot: boolean,
	ClassRestriction: { SoldierClass }?,
	WeaponCategories: { WeaponCategory }?,
	GrantsScopeGlint: boolean?,
	SuppressesMinimap: boolean?,
	ConvertsToSlug: boolean?,
	IsArmorPiercing: boolean?,
	MagazineSizeDelta: number?,
	Modifiers: AttachmentModifiers,
}

local function deepFreeze<T>(target: T): T
	if type(target) == "table" and not table.isfrozen(target) then
		for _, value in pairs(target :: { [any]: any }) do
			if type(value) == "table" then
				deepFreeze(value)
			end
		end
		table.freeze(target :: any)
	end
	return target
end

local Slots: { GunsmithSlot } = {
	"Optic",
	"Muzzle",
	"Barrel",
	"Stock",
	"Underbarrel",
	"MagAmmo",
}

local PlusAxes: { PlusAxis } = {
	"Optic",
	"Muzzle",
	"Underbarrel",
	"MagAmmo",
}

local ModifierClamps = {
	-- Limites de soma percentual dos modificadores
	ADSModMin = -0.35,
	ADSModMax = 0.45,
	MoveSpeedModMin = -0.20,
	MoveSpeedModMax = 0.15,
	RecoilVModMin = -0.45,
	RecoilVModMax = 0.35,
	RecoilHModMin = -0.45,
	RecoilHModMax = 0.35,
	BulletSpeedModMin = -0.25,
	BulletSpeedModMax = 0.30,
	RangeModMin = -0.25,
	RangeModMax = 0.30,
	ReloadModMin = -0.30,
	ReloadModMax = 0.35,

	-- Limites absolutos finais
	MinADS = 0.10,
	MaxADS = 0.65,
	MinMoveSpeed = 0.72,
	MaxMoveSpeed = 1.12,
	MinRecoil = 0.05,
	MaxRecoil = 2.50,
	MinBulletSpeed = 240,
	MaxBulletSpeed = 1400,
	MinRange = 30,
	MaxRange = 1400,
	MinReload = 1.0,
	MaxReload = 6.5,
}

local function mods(
	ads: number,
	moveSpeed: number,
	recoilV: number,
	recoilH: number,
	bulletSpeed: number,
	range: number,
	reload: number
): AttachmentModifiers
	return {
		ADSMod = ads,
		MoveSpeedMod = moveSpeed,
		RecoilVMod = recoilV,
		RecoilHMod = recoilH,
		BulletSpeedMod = bulletSpeed,
		RangeMod = range,
		ReloadMod = reload,
	}
end

local Attachments: { [string]: AttachmentConfig } = {
	-- Optic (Plus)
	IronSights = {
		Id = "IronSights",
		DisplayName = "Mira de Ferro",
		Slot = "Optic",
		IsPlusSlot = true,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	RedDot1x = {
		Id = "RedDot1x",
		DisplayName = "Red Dot 1x",
		Slot = "Optic",
		IsPlusSlot = true,
		Modifiers = mods(-0.02, 0, 0, 0, 0, 0, 0),
	},
	Holo1x = {
		Id = "Holo1x",
		DisplayName = "Holográfica 1x",
		Slot = "Optic",
		IsPlusSlot = true,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	ACOG3x = {
		Id = "ACOG3x",
		DisplayName = "ACOG 3x",
		Slot = "Optic",
		IsPlusSlot = true,
		Modifiers = mods(0.05, 0, 0, 0, 0, 0, 0),
	},
	ACOG4x = {
		Id = "ACOG4x",
		DisplayName = "ACOG 4x",
		Slot = "Optic",
		IsPlusSlot = true,
		Modifiers = mods(0.07, 0, 0, 0, 0, 0, 0),
	},
	Scope6x = {
		Id = "Scope6x",
		DisplayName = "Luneta 6x",
		Slot = "Optic",
		IsPlusSlot = true,
		GrantsScopeGlint = true,
		Modifiers = mods(0.10, -0.02, 0, 0, 0, 0, 0),
	},
	Scope8x = {
		Id = "Scope8x",
		DisplayName = "Luneta 8x",
		Slot = "Optic",
		IsPlusSlot = true,
		GrantsScopeGlint = true,
		Modifiers = mods(0.12, -0.03, 0, 0, 0, 0, 0),
	},
	Scope12x = {
		Id = "Scope12x",
		DisplayName = "Luneta 12x",
		Slot = "Optic",
		IsPlusSlot = true,
		GrantsScopeGlint = true,
		Modifiers = mods(0.15, -0.04, 0, 0, 0, 0, 0),
	},
	ShortThermal = {
		Id = "ShortThermal",
		DisplayName = "Mira Térmica Curta",
		Slot = "Optic",
		IsPlusSlot = true,
		ClassRestriction = { "Recon" },
		WeaponCategories = { "Shotgun" },
		Modifiers = mods(0.08, -0.01, 0, 0, 0, 0, 0),
	},

	-- Muzzle (Plus)
	DefaultMuzzle = {
		Id = "DefaultMuzzle",
		DisplayName = "Bocal Padrão",
		Slot = "Muzzle",
		IsPlusSlot = true,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	MuzzleBrake = {
		Id = "MuzzleBrake",
		DisplayName = "Freio de Boca",
		Slot = "Muzzle",
		IsPlusSlot = true,
		Modifiers = mods(0.03, 0, -0.18, 0.04, 0, 0, 0),
	},
	Compensator = {
		Id = "Compensator",
		DisplayName = "Compensador",
		Slot = "Muzzle",
		IsPlusSlot = true,
		Modifiers = mods(0.03, 0, 0.04, -0.20, 0, 0, 0),
	},
	TacticalSuppressor = {
		Id = "TacticalSuppressor",
		DisplayName = "Silenciador Tático",
		Slot = "Muzzle",
		IsPlusSlot = true,
		SuppressesMinimap = true,
		Modifiers = mods(0.05, -0.01, -0.06, -0.04, -0.10, -0.08, 0),
	},
	HeavyIntegratedSuppressor = {
		Id = "HeavyIntegratedSuppressor",
		DisplayName = "Silenciador Pesado Integrado",
		Slot = "Muzzle",
		IsPlusSlot = true,
		ClassRestriction = { "Recon" },
		WeaponCategories = { "Shotgun" },
		SuppressesMinimap = true,
		Modifiers = mods(0.07, -0.03, -0.14, -0.10, -0.08, -0.05, 0),
	},

	-- Barrel (Gunsmith only)
	DefaultBarrel = {
		Id = "DefaultBarrel",
		DisplayName = "Cano Padrão",
		Slot = "Barrel",
		IsPlusSlot = false,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	ShortBarrel = {
		Id = "ShortBarrel",
		DisplayName = "Cano Curto",
		Slot = "Barrel",
		IsPlusSlot = false,
		Modifiers = mods(-0.12, 0.05, 0.08, 0.06, -0.12, -0.12, 0),
	},
	LongHeavyBarrel = {
		Id = "LongHeavyBarrel",
		DisplayName = "Cano Longo Pesado",
		Slot = "Barrel",
		IsPlusSlot = false,
		Modifiers = mods(0.12, -0.05, -0.12, -0.08, 0.18, 0.18, 0),
	},
	LightFlutedBarrel = {
		Id = "LightFlutedBarrel",
		DisplayName = "Cano Leve Estriado",
		Slot = "Barrel",
		IsPlusSlot = false,
		Modifiers = mods(-0.07, 0.03, 0.04, 0.03, 0.05, 0.05, 0),
	},

	-- Stock (Gunsmith only)
	DefaultStock = {
		Id = "DefaultStock",
		DisplayName = "Coronha Padrão",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	NoStock = {
		Id = "NoStock",
		DisplayName = "Sem Coronha",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(-0.15, 0.08, 0.18, 0.15, 0, 0, 0),
	},
	FoldedStock = {
		Id = "FoldedStock",
		DisplayName = "Coronha Dobrada",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(-0.10, 0.05, 0.12, 0.10, 0, 0, 0),
	},
	SkeletonStock = {
		Id = "SkeletonStock",
		DisplayName = "Coronha Esqueleto",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(-0.06, 0.04, 0.04, 0.04, 0, 0, 0),
	},
	ReinforcedTacticalStock = {
		Id = "ReinforcedTacticalStock",
		DisplayName = "Coronha Tática Reforçada",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(0.06, -0.03, -0.10, -0.10, 0, 0, 0),
	},
	PrecisionStock = {
		Id = "PrecisionStock",
		DisplayName = "Coronha de Precisão",
		Slot = "Stock",
		IsPlusSlot = false,
		Modifiers = mods(0.10, -0.05, -0.16, -0.14, 0, 0, 0),
	},

	-- Underbarrel (Plus)
	DefaultUnderbarrel = {
		Id = "DefaultUnderbarrel",
		DisplayName = "Sem Empunhadura",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	VerticalGrip = {
		Id = "VerticalGrip",
		DisplayName = "Empunhadura Vertical",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		Modifiers = mods(0.04, 0, -0.14, -0.06, 0, 0, 0),
	},
	AngledGrip = {
		Id = "AngledGrip",
		DisplayName = "Empunhadura Angular",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		Modifiers = mods(-0.08, 0.01, -0.05, -0.05, 0, 0, 0),
	},
	Bipod = {
		Id = "Bipod",
		DisplayName = "Bipé",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		Modifiers = mods(0.08, -0.04, -0.22, -0.20, 0, 0, 0),
	},
	TacticalLaser = {
		Id = "TacticalLaser",
		DisplayName = "Laser Tático",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		Modifiers = mods(-0.06, 0, 0, -0.04, 0, 0, 0),
	},
	TacticalRangefinder = {
		Id = "TacticalRangefinder",
		DisplayName = "Telêmetro Tático",
		Slot = "Underbarrel",
		IsPlusSlot = true,
		ClassRestriction = { "Engineer" },
		WeaponCategories = { "DMR" },
		Modifiers = mods(0.04, 0, -0.04, -0.04, 0.05, 0.05, 0),
	},

	-- MagAmmo (Plus)
	DefaultMag = {
		Id = "DefaultMag",
		DisplayName = "Carregador Padrão",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		MagazineSizeDelta = 0,
		Modifiers = mods(0, 0, 0, 0, 0, 0, 0),
	},
	ExtendedMag = {
		Id = "ExtendedMag",
		DisplayName = "Carregador Estendido",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		MagazineSizeDelta = 15,
		Modifiers = mods(0.06, -0.03, 0, 0, 0, 0, 0.14),
	},
	FastLightMag = {
		Id = "FastLightMag",
		DisplayName = "Carregador Leve Rápido",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		MagazineSizeDelta = -5,
		Modifiers = mods(-0.05, 0.02, 0, 0, 0, 0, -0.18),
	},
	SubsonicAmmo = {
		Id = "SubsonicAmmo",
		DisplayName = "Munição Subsônica",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		SuppressesMinimap = true,
		MagazineSizeDelta = 0,
		Modifiers = mods(0, 0, -0.08, -0.06, -0.15, -0.10, 0),
	},
	ArmorPiercingAmmo = {
		Id = "ArmorPiercingAmmo",
		DisplayName = "Munição Perfurante (AP)",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		ClassRestriction = { "Engineer" },
		WeaponCategories = { "DMR" },
		IsArmorPiercing = true,
		MagazineSizeDelta = 0,
		Modifiers = mods(0.04, -0.01, 0.06, 0.04, 0.12, 0.10, 0.05),
	},
	SlugAmmo = {
		Id = "SlugAmmo",
		DisplayName = "Munição Balote (Slug)",
		Slot = "MagAmmo",
		IsPlusSlot = true,
		ClassRestriction = { "Recon" },
		WeaponCategories = { "Shotgun" },
		ConvertsToSlug = true,
		MagazineSizeDelta = 0,
		Modifiers = mods(0.05, 0, 0.08, 0, 0.25, 0.28, 0.05),
	},
}

local AttachmentsConfig = {
	Attachments = Attachments,
	Slots = Slots,
	PlusAxes = PlusAxes,
	ModifierClamps = ModifierClamps,
	Get = function(id: string): AttachmentConfig?
		return Attachments[id]
	end,
}

return deepFreeze(AttachmentsConfig)
