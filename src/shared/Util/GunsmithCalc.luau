--!strict

-- GunsmithCalc.luau
-- Pure math and validation for the 6-slot Gunsmith and 4-axis Plus System (TEC-06 / Doc 09).
-- Zero runtime Instance dependencies; fully unit-testable.

export type SoldierClass = "Assault" | "Engineer" | "Support" | "Recon"
export type WeaponCategory = "SMG" | "AssaultRifle" | "LMG" | "Sniper" | "DMR" | "Shotgun" | "Sidearm"
export type GunsmithSlot = "Optic" | "Muzzle" | "Barrel" | "Stock" | "Underbarrel" | "MagAmmo"
export type PlusAxis = "Optic" | "Muzzle" | "Underbarrel" | "MagAmmo"

export type ClampRange = {
	Min: number,
	Max: number,
}

export type AttachmentModifiers = {
	ADSMod: number?,
	MoveSpeedMod: number?,
	RecoilVMod: number?,
	RecoilHMod: number?,
	BulletSpeedMod: number?,
	RangeMod: number?,
	ReloadMod: number?,
	MagazineDelta: number?,
}

export type WeaponInput = {
	Id: string,
	Category: WeaponCategory,
	ClassRestriction: { SoldierClass }?,
	ADSTime: number?,
	MoveSpeedMod: number?,
	RecoilV: number?,
	RecoilH: number?,
	MuzzleVelocity: number?,
	MaxRange: number?,
	ReloadTime: number?,
	MagazineSize: number?,
	HasScopeGlint: boolean?,
	BaseADSTime: number?,
	BaseMoveSpeedMod: number?,
	BaseRecoilV: number?,
	BaseRecoilH: number?,
	BaseMuzzleVelocity: number?,
	BaseMaxRange: number?,
	BaseReloadTime: number?,
	BaseMagazineSize: number?,
}

export type AttachmentInput = {
	Id: string,
	Slot: GunsmithSlot,
	IsPlusSlot: boolean?,
	WeaponCategories: { WeaponCategory }?,
	ClassRestriction: { SoldierClass }?,
	Modifiers: AttachmentModifiers?,
	GrantsScopeGlint: boolean?,
	SuppressesMinimap: boolean?,
	ConvertsToSlug: boolean?,
	IsArmorPiercing: boolean?,
	MagazineSizeDelta: number?,
	ScopeGlint: boolean?,
	Suppressed: boolean?,
	UsesSlug: boolean?,
	ArmorPiercing: boolean?,
}

export type ModifierClamps = {
	ADSMod: ClampRange?,
	MoveSpeedMod: ClampRange?,
	RecoilVMod: ClampRange?,
	RecoilHMod: ClampRange?,
	BulletSpeedMod: ClampRange?,
	RangeMod: ClampRange?,
	ReloadMod: ClampRange?,
	MinADS: number?,
	MaxADS: number?,
	MinMoveSpeed: number?,
	MaxMoveSpeed: number?,
	MinRecoil: number?,
	MaxRecoil: number?,
	MinBulletSpeed: number?,
	MaxBulletSpeed: number?,
	MinRange: number?,
	MaxRange: number?,
	MinReload: number?,
	MaxReload: number?,
}

export type PlusPresets = {
	[PlusAxis]: { string },
}

export type TotalModifiers = {
	ADSMod: number,
	MoveSpeedMod: number,
	RecoilVMod: number,
	RecoilHMod: number,
	BulletSpeedMod: number,
	RangeMod: number,
	ReloadMod: number,
}

export type RejectedAttachment = {
	Id: string,
	Slot: GunsmithSlot,
	Reason: string,
}

export type ComputedWeaponStats = {
	TotalModifiers: TotalModifiers,
	FinalADSTime: number,
	FinalMoveSpeedMod: number,
	FinalRecoilV: number,
	FinalRecoilH: number,
	FinalMuzzleVelocity: number,
	FinalMaxRange: number,
	FinalReloadTime: number,
	FinalMagazineSize: number,
	HasScopeGlint: boolean,
	IsSuppressed: boolean,
	UsesSlug: boolean,
	IsArmorPiercing: boolean,
	AppliedAttachments: { string },
	RejectedAttachments: { RejectedAttachment },
}

local DEFAULT_CLAMPS = table.freeze({
	ADSMod = table.freeze({ Min = -0.40, Max = 0.50 }),
	MoveSpeedMod = table.freeze({ Min = -0.25, Max = 0.20 }),
	RecoilVMod = table.freeze({ Min = -0.45, Max = 0.45 }),
	RecoilHMod = table.freeze({ Min = -0.45, Max = 0.45 }),
	BulletSpeedMod = table.freeze({ Min = -0.30, Max = 0.45 }),
	RangeMod = table.freeze({ Min = -0.35, Max = 0.50 }),
	ReloadMod = table.freeze({ Min = -0.35, Max = 0.45 }),
	MinADS = 0.08,
	MaxADS = 1.2,
	MinMoveSpeed = 0.65,
	MaxMoveSpeed = 1.25,
	MinRecoil = 0.2,
	MaxRecoil = 3.0,
	MinBulletSpeed = 150,
	MaxBulletSpeed = 4000,
	MinRange = 12,
	MaxRange = 2000,
	MinReload = 0.7,
	MaxReload = 8.0,
})

local VALID_PLUS_AXES: { [string]: boolean } = table.freeze({
	Optic = true,
	Muzzle = true,
	Underbarrel = true,
	MagAmmo = true,
})

local DEFAULT_MAX_PLUS_OPTIONS = 3

local GunsmithCalc = {}
GunsmithCalc.DEFAULT_CLAMPS = DEFAULT_CLAMPS
GunsmithCalc.VALID_PLUS_AXES = VALID_PLUS_AXES

local function containsString(list: { string }, target: string): boolean
	for _, entry in ipairs(list) do
		if entry == target then
			return true
		end
	end
	return false
end

local function clampWithRange(value: number, customRange: ClampRange?, defaultRange: ClampRange): number
	local bounds = customRange or defaultRange
	return math.clamp(value, bounds.Min, bounds.Max)
end

function GunsmithCalc.ValidateAttachmentForLoadout(
	attachment: AttachmentInput,
	weapon: WeaponInput,
	soldierClass: SoldierClass?
): (boolean, string?)
	if weapon.ClassRestriction ~= nil and #weapon.ClassRestriction > 0 and soldierClass ~= nil then
		if not containsString(weapon.ClassRestriction :: { string }, soldierClass) then
			return false, string.format("Weapon '%s' is restricted for class '%s'", weapon.Id, soldierClass)
		end
	end

	if attachment.WeaponCategories ~= nil and #attachment.WeaponCategories > 0 then
		if not containsString(attachment.WeaponCategories :: { string }, weapon.Category) then
			return false,
				string.format(
					"Attachment '%s' is incompatible with weapon category '%s'",
					attachment.Id,
					weapon.Category
				)
		end
	end

	if attachment.ClassRestriction ~= nil and #attachment.ClassRestriction > 0 then
		if soldierClass == nil then
			return false,
				string.format("Attachment '%s' requires a soldier class to validate ClassRestriction", attachment.Id)
		end
		if not containsString(attachment.ClassRestriction :: { string }, soldierClass) then
			return false, string.format("Attachment '%s' is restricted for class '%s'", attachment.Id, soldierClass)
		end
	end

	return true, nil
end

function GunsmithCalc.ValidatePlusPresets(
	weapon: WeaponInput,
	plusPresets: PlusPresets,
	soldierClass: SoldierClass?,
	attachmentsLookup: { [string]: AttachmentInput },
	maxOptionsPerAxis: number?
): (boolean, { string })
	local maxOptions = maxOptionsPerAxis or DEFAULT_MAX_PLUS_OPTIONS
	local errors: { string } = {}
	local presetsMap = plusPresets :: { [string]: { string } }

	for axis, optionIds in pairs(presetsMap) do
		if not VALID_PLUS_AXES[axis] then
			table.insert(errors, string.format("Invalid Plus System axis '%s'", axis))
			continue
		end

		if #optionIds > maxOptions then
			table.insert(
				errors,
				string.format("Plus axis '%s' has %d options, exceeding maximum of %d", axis, #optionIds, maxOptions)
			)
		end

		local seenInAxis: { [string]: boolean } = {}
		for _, attachmentId in ipairs(optionIds) do
			if seenInAxis[attachmentId] then
				table.insert(errors, string.format("Duplicate attachment '%s' in Plus axis '%s'", attachmentId, axis))
				continue
			end
			seenInAxis[attachmentId] = true

			local attachment = attachmentsLookup[attachmentId]
			if attachment == nil then
				table.insert(
					errors,
					string.format("Attachment '%s' in Plus axis '%s' not found in lookup", attachmentId, axis)
				)
				continue
			end

			if attachment.Slot ~= axis then
				table.insert(
					errors,
					string.format(
						"Attachment '%s' has slot '%s' and cannot be assigned to Plus axis '%s'",
						attachment.Id,
						attachment.Slot,
						axis
					)
				)
				continue
			end

			if attachment.IsPlusSlot == false then
				table.insert(errors, string.format("Attachment '%s' is not allowed in the Plus System", attachment.Id))
				continue
			end

			local isValid, reason = GunsmithCalc.ValidateAttachmentForLoadout(attachment, weapon, soldierClass)
			if not isValid then
				table.insert(
					errors,
					string.format(
						"Attachment '%s' in Plus axis '%s' failed validation: %s",
						attachment.Id,
						axis,
						reason or "unknown reason"
					)
				)
			end
		end
	end

	return #errors == 0, errors
end

function GunsmithCalc.CalculateFinalStats(
	weapon: WeaponInput,
	equippedAttachments: { AttachmentInput },
	soldierClass: SoldierClass?,
	customClamps: ModifierClamps?
): ComputedWeaponStats
	local sumADSMod = 0
	local sumMoveSpeedMod = 0
	local sumRecoilVMod = 0
	local sumRecoilHMod = 0
	local sumBulletSpeedMod = 0
	local sumRangeMod = 0
	local sumReloadMod = 0
	local magazineDelta = 0

	local hasScopeGlint = weapon.HasScopeGlint == true
	local hasEquippedOptic = false
	local opticGrantsScopeGlint = false
	local isSuppressed = false
	local usesSlug = false
	local isArmorPiercing = false

	local seenSlots: { [string]: boolean } = {}
	local appliedAttachments: { string } = {}
	local rejectedAttachments: { RejectedAttachment } = {}

	for _, attachment in ipairs(equippedAttachments) do
		local isValid, reason = GunsmithCalc.ValidateAttachmentForLoadout(attachment, weapon, soldierClass)
		if not isValid then
			table.insert(rejectedAttachments, {
				Id = attachment.Id,
				Slot = attachment.Slot,
				Reason = reason or "Invalid attachment for loadout",
			})
			continue
		end

		if seenSlots[attachment.Slot] then
			table.insert(rejectedAttachments, {
				Id = attachment.Id,
				Slot = attachment.Slot,
				Reason = string.format("Duplicate attachment for slot '%s'", attachment.Slot),
			})
			continue
		end

		seenSlots[attachment.Slot] = true
		table.insert(appliedAttachments, attachment.Id)

		local modifiers = attachment.Modifiers
		if modifiers ~= nil then
			sumADSMod += modifiers.ADSMod or 0
			sumMoveSpeedMod += modifiers.MoveSpeedMod or 0
			sumRecoilVMod += modifiers.RecoilVMod or 0
			sumRecoilHMod += modifiers.RecoilHMod or 0
			sumBulletSpeedMod += modifiers.BulletSpeedMod or 0
			sumRangeMod += modifiers.RangeMod or 0
			sumReloadMod += modifiers.ReloadMod or 0
			magazineDelta += modifiers.MagazineDelta or 0
		end
		if attachment.MagazineSizeDelta ~= nil then
			magazineDelta += attachment.MagazineSizeDelta
		end

		if attachment.Slot == "Optic" then
			hasEquippedOptic = true
			if attachment.GrantsScopeGlint == true or attachment.ScopeGlint == true then
				opticGrantsScopeGlint = true
			end
		elseif attachment.GrantsScopeGlint == true or attachment.ScopeGlint == true then
			hasScopeGlint = true
		end
		if attachment.SuppressesMinimap == true or attachment.Suppressed == true then
			isSuppressed = true
		end
		if attachment.ConvertsToSlug == true or attachment.UsesSlug == true then
			usesSlug = true
		end
		if attachment.IsArmorPiercing == true or attachment.ArmorPiercing == true then
			isArmorPiercing = true
		end
	end

	local totalModifiers: TotalModifiers = {
		ADSMod = clampWithRange(sumADSMod, if customClamps then customClamps.ADSMod else nil, DEFAULT_CLAMPS.ADSMod),
		MoveSpeedMod = clampWithRange(
			sumMoveSpeedMod,
			if customClamps then customClamps.MoveSpeedMod else nil,
			DEFAULT_CLAMPS.MoveSpeedMod
		),
		RecoilVMod = clampWithRange(
			sumRecoilVMod,
			if customClamps then customClamps.RecoilVMod else nil,
			DEFAULT_CLAMPS.RecoilVMod
		),
		RecoilHMod = clampWithRange(
			sumRecoilHMod,
			if customClamps then customClamps.RecoilHMod else nil,
			DEFAULT_CLAMPS.RecoilHMod
		),
		BulletSpeedMod = clampWithRange(
			sumBulletSpeedMod,
			if customClamps then customClamps.BulletSpeedMod else nil,
			DEFAULT_CLAMPS.BulletSpeedMod
		),
		RangeMod = clampWithRange(
			sumRangeMod,
			if customClamps then customClamps.RangeMod else nil,
			DEFAULT_CLAMPS.RangeMod
		),
		ReloadMod = clampWithRange(
			sumReloadMod,
			if customClamps then customClamps.ReloadMod else nil,
			DEFAULT_CLAMPS.ReloadMod
		),
	}

	local minADS = if customClamps and customClamps.MinADS ~= nil then customClamps.MinADS else DEFAULT_CLAMPS.MinADS
	local maxADS = if customClamps and customClamps.MaxADS ~= nil then customClamps.MaxADS else DEFAULT_CLAMPS.MaxADS
	local minMoveSpeed = if customClamps and customClamps.MinMoveSpeed ~= nil
		then customClamps.MinMoveSpeed
		else DEFAULT_CLAMPS.MinMoveSpeed
	local maxMoveSpeed = if customClamps and customClamps.MaxMoveSpeed ~= nil
		then customClamps.MaxMoveSpeed
		else DEFAULT_CLAMPS.MaxMoveSpeed
	local minRecoil = if customClamps and customClamps.MinRecoil ~= nil
		then customClamps.MinRecoil
		else DEFAULT_CLAMPS.MinRecoil
	local maxRecoil = if customClamps and customClamps.MaxRecoil ~= nil
		then customClamps.MaxRecoil
		else DEFAULT_CLAMPS.MaxRecoil
	local minBulletSpeed = if customClamps and customClamps.MinBulletSpeed ~= nil
		then customClamps.MinBulletSpeed
		else DEFAULT_CLAMPS.MinBulletSpeed
	local maxBulletSpeed = if customClamps and customClamps.MaxBulletSpeed ~= nil
		then customClamps.MaxBulletSpeed
		else DEFAULT_CLAMPS.MaxBulletSpeed
	local minRange = if customClamps and customClamps.MinRange ~= nil
		then customClamps.MinRange
		else DEFAULT_CLAMPS.MinRange
	local maxRange = if customClamps and customClamps.MaxRange ~= nil
		then customClamps.MaxRange
		else DEFAULT_CLAMPS.MaxRange
	local minReload = if customClamps and customClamps.MinReload ~= nil
		then customClamps.MinReload
		else DEFAULT_CLAMPS.MinReload
	local maxReload = if customClamps and customClamps.MaxReload ~= nil
		then customClamps.MaxReload
		else DEFAULT_CLAMPS.MaxReload

	local baseADSTime = weapon.ADSTime or weapon.BaseADSTime or 0.25
	local baseMoveSpeed = weapon.MoveSpeedMod or weapon.BaseMoveSpeedMod or 1.0
	local baseRecoilV = weapon.RecoilV or weapon.BaseRecoilV or 0.4
	local baseRecoilH = weapon.RecoilH or weapon.BaseRecoilH or 0.2
	local baseMuzzleVelocity = weapon.MuzzleVelocity or weapon.BaseMuzzleVelocity or 600
	local baseMaxRange = weapon.MaxRange or weapon.BaseMaxRange or 300
	local baseReloadTime = weapon.ReloadTime or weapon.BaseReloadTime or 2.2
	local baseMagazineSize = weapon.MagazineSize or weapon.BaseMagazineSize or 30

	if hasEquippedOptic then
		hasScopeGlint = opticGrantsScopeGlint
	end

	local finalADSTime = math.clamp(baseADSTime * (1 + totalModifiers.ADSMod), minADS, maxADS)
	local finalMoveSpeedMod = math.clamp(baseMoveSpeed * (1 + totalModifiers.MoveSpeedMod), minMoveSpeed, maxMoveSpeed)
	local finalRecoilV = math.clamp(baseRecoilV * (1 + totalModifiers.RecoilVMod), minRecoil, maxRecoil)
	local finalRecoilH = math.clamp(baseRecoilH * (1 + totalModifiers.RecoilHMod), minRecoil, maxRecoil)
	local finalMuzzleVelocity =
		math.clamp(baseMuzzleVelocity * (1 + totalModifiers.BulletSpeedMod), minBulletSpeed, maxBulletSpeed)
	local finalMaxRange = math.clamp(baseMaxRange * (1 + totalModifiers.RangeMod), minRange, maxRange)
	local finalReloadTime = math.clamp(baseReloadTime * (1 + totalModifiers.ReloadMod), minReload, maxReload)
	local finalMagazineSize = math.max(1, math.floor(baseMagazineSize + magazineDelta))

	return {
		TotalModifiers = totalModifiers,
		FinalADSTime = finalADSTime,
		FinalMoveSpeedMod = finalMoveSpeedMod,
		FinalRecoilV = finalRecoilV,
		FinalRecoilH = finalRecoilH,
		FinalMuzzleVelocity = finalMuzzleVelocity,
		FinalMaxRange = finalMaxRange,
		FinalReloadTime = finalReloadTime,
		FinalMagazineSize = finalMagazineSize,
		HasScopeGlint = hasScopeGlint,
		IsSuppressed = isSuppressed,
		UsesSlug = usesSlug,
		IsArmorPiercing = isArmorPiercing,
		AppliedAttachments = appliedAttachments,
		RejectedAttachments = rejectedAttachments,
	}
end

return table.freeze(GunsmithCalc)
