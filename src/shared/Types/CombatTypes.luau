--!strict

export type SoldierClass = "Assault" | "Engineer" | "Support" | "Recon"

export type WeaponCategory = "SMG" | "AssaultRifle" | "LMG" | "Sniper" | "DMR" | "Shotgun" | "Sidearm"

export type HitZone = "Head" | "Torso" | "Limb"

export type GunsmithSlot = "Optic" | "Muzzle" | "Barrel" | "Stock" | "Underbarrel" | "MagAmmo"

export type PlusAxis = "Optic" | "Muzzle" | "Underbarrel" | "MagAmmo"

export type DamageFalloffPoint = {
	Distance: number,
	Damage: number,
}

export type WeaponStats = {
	Id: string,
	DisplayName: string,
	Category: WeaponCategory,
	ClassRestriction: { SoldierClass }?,
	RPM: number,
	BaseDamage: number,
	HeadshotMultiplier: number,
	LimbMultiplier: number,
	MuzzleVelocity: number,
	MaxRange: number,
	MagazineSize: number,
	ReserveAmmo: number,
	ReloadTime: number,
	ADSTime: number,
	MoveSpeedMod: number,
	IsSuppressionWeapon: boolean,
	HasScopeGlint: boolean,
	FalloffCurve: { DamageFalloffPoint },
}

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
	ClassRestriction: { SoldierClass }?,
	Modifiers: AttachmentModifiers,
}

export type ShotRequest = {
	WeaponId: string,
	Origin: Vector3,
	Direction: Vector3,
	Timestamp: number,
	ShotId: string,
}

export type HitClaim = {
	ShotId: string,
	HitPart: BasePart,
	HitPosition: Vector3,
	TargetEntityId: string,
}

export type HitValidationResult = {
	Accepted: boolean,
	Reason: string?,
	DamageApplied: number,
	HitZone: HitZone?,
	IsKill: boolean,
}

export type SuppressionPing = {
	Intensity: number,
	SourcePos: Vector3,
}

return table.freeze({})
