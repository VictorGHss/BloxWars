--!strict

export type GunsmithPreset = {
	Barrel: string,
	Stock: string,
	PlusPresets: {
		Optic: { string },
		Muzzle: { string },
		Underbarrel: { string },
		MagAmmo: { string },
	},
	EquippedCamoId: string?,
}

export type ClassLoadout = {
	PrimaryWeaponId: string,
	SecondaryWeaponId: string,
	TacticalSlotId: string,
	GadgetSlots: { string },
	Gunsmith: { [string]: GunsmithPreset },
}

export type CamoWeaponRecord = {
	Kills: number,
	Headshots: number,
	CategoryChallenge: number,
	MultiKills: number,
	GoldChallenge: number,
	UnlockedCamos: { [string]: boolean },
}

export type ClassProgression = {
	Level: number,
	XP: number,
	ActivePath: string?,
}

export type PlayerProfile = {
	SchemaVersion: number,
	SoldierLevel: number,
	SoldierXP: number,
	Classes: {
		Assault: ClassProgression,
		Engineer: ClassProgression,
		Support: ClassProgression,
		Recon: ClassProgression,
	},
	Loadouts: {
		Assault: ClassLoadout,
		Engineer: ClassLoadout,
		Support: ClassLoadout,
		Recon: ClassLoadout,
		[string]: ClassLoadout,
	},
	ScorestreakSlots: { string },
	CamoProgress: {
		[string]: CamoWeaponRecord,
	},
	BattlePass: {
		SeasonId: number,
		Tier: number,
		XP: number,
		HasPremium: boolean,
	},
	Stats: {
		TotalKills: number,
		TotalDeaths: number,
		Revives: number,
		VehiclesDestroyed: number,
		StructuresCollapsed: number,
		GadgetsHacked: number,
	},
}

return table.freeze({})
