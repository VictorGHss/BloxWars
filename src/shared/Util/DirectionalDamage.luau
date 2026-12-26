--!strict

-- DirectionalDamage.luau
-- Pure arcade directional armor damage math for armored vehicles (TEC-07).
--
-- VECTOR CONVENTION:
--   `incomingDirection` is the travel direction vector of the projectile
--   (from the shooter's origin TOWARD the target vehicle).
--   - A shot coming FROM THE FRONT of the vehicle travels opposite to `vehicleLookVector` (dot < 0).
--   - A shot coming FROM THE REAR of the vehicle travels along `vehicleLookVector` (dot > 0).
--   - A shot coming FROM ABOVE travels along `-vehicleUpVector` (topDot > 0).

export type DirectionalArc = "Front" | "Side" | "Top" | "Rear"

export type DirectionalArmorMultipliers = {
	Front: number?,
	Side: number?,
	Top: number?,
	Rear: number?,
}

export type DirectionalHitResult = {
	Arc: DirectionalArc,
	Multiplier: number,
	MobilityHit: boolean,
	TriggersMobilityHit: boolean,
	DotProduct: number,
}

local EPSILON = 1e-5
local FRONT_DOT_THRESHOLD = -0.5
local REAR_DOT_THRESHOLD = 0.5
local TOP_DOT_THRESHOLD = 0.7

local DEFAULT_MULTIPLIERS = table.freeze({
	Front = 0.75,
	Side = 1.0,
	Top = 1.2,
	RearMin = 1.5,
	RearMax = 1.75,
})

local DirectionalDamage = {}
DirectionalDamage.FRONT_DOT_THRESHOLD = FRONT_DOT_THRESHOLD
DirectionalDamage.REAR_DOT_THRESHOLD = REAR_DOT_THRESHOLD
DirectionalDamage.TOP_DOT_THRESHOLD = TOP_DOT_THRESHOLD
DirectionalDamage.DEFAULT_MULTIPLIERS = DEFAULT_MULTIPLIERS

local function makeResult(
	arc: DirectionalArc,
	multiplier: number,
	mobilityHit: boolean,
	dotProduct: number
): DirectionalHitResult
	return {
		Arc = arc,
		Multiplier = multiplier,
		MobilityHit = mobilityHit,
		TriggersMobilityHit = mobilityHit,
		DotProduct = dotProduct,
	}
end

function DirectionalDamage.CalculateDirectionalHit(
	incomingDirection: Vector3,
	vehicleLookVector: Vector3,
	vehicleUpVector: Vector3?,
	customMultipliers: DirectionalArmorMultipliers?
): DirectionalHitResult
	local sideMult = if customMultipliers and customMultipliers.Side ~= nil
		then customMultipliers.Side
		else DEFAULT_MULTIPLIERS.Side

	if incomingDirection.Magnitude < EPSILON or vehicleLookVector.Magnitude < EPSILON then
		return makeResult("Side", sideMult, false, 0)
	end

	local upUnit = if vehicleUpVector ~= nil and vehicleUpVector.Magnitude >= EPSILON
		then vehicleUpVector.Unit
		else Vector3.yAxis

	local incomingUnit = incomingDirection.Unit
	local lookUnit = vehicleLookVector.Unit

	local topDot = math.clamp(incomingUnit:Dot(-upUnit), -1, 1)
	if topDot >= TOP_DOT_THRESHOLD then
		local rawTopMult = if customMultipliers and customMultipliers.Top ~= nil
			then customMultipliers.Top
			else DEFAULT_MULTIPLIERS.Top
		local topMult = math.clamp(rawTopMult, 1.0, 1.2)
		return makeResult("Top", topMult, false, topDot)
	end

	local flatIncoming = incomingUnit - upUnit * incomingUnit:Dot(upUnit)
	local flatLook = lookUnit - upUnit * lookUnit:Dot(upUnit)

	if flatIncoming.Magnitude < EPSILON or flatLook.Magnitude < EPSILON then
		return makeResult("Side", sideMult, false, 0)
	end

	local dot = math.clamp(flatIncoming.Unit:Dot(flatLook.Unit), -1, 1)

	if dot <= FRONT_DOT_THRESHOLD then
		local frontMult = if customMultipliers and customMultipliers.Front ~= nil
			then customMultipliers.Front
			else DEFAULT_MULTIPLIERS.Front
		return makeResult("Front", frontMult, false, dot)
	end

	if dot >= REAR_DOT_THRESHOLD then
		local rearMult: number
		if customMultipliers and customMultipliers.Rear ~= nil then
			rearMult = customMultipliers.Rear
		else
			local alpha = math.clamp((dot - REAR_DOT_THRESHOLD) / (1 - REAR_DOT_THRESHOLD), 0, 1)
			rearMult = DEFAULT_MULTIPLIERS.RearMin
				+ (DEFAULT_MULTIPLIERS.RearMax - DEFAULT_MULTIPLIERS.RearMin) * alpha
		end
		return makeResult("Rear", rearMult, true, dot)
	end

	return makeResult("Side", sideMult, false, dot)
end

function DirectionalDamage.ComputeFinalDamage(
	baseDamage: number,
	incomingDirection: Vector3,
	vehicleLookVector: Vector3,
	vehicleUpVector: Vector3?,
	customMultipliers: DirectionalArmorMultipliers?
): (number, DirectionalHitResult)
	local result = DirectionalDamage.CalculateDirectionalHit(
		incomingDirection,
		vehicleLookVector,
		vehicleUpVector,
		customMultipliers
	)
	local finalDamage = math.max(0, baseDamage) * result.Multiplier
	return finalDamage, result
end

return table.freeze(DirectionalDamage)
