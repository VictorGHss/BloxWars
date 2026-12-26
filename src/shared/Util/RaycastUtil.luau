--!strict

export type ZiplineValidationResult = {
	Valid: boolean,
	Reason: string?,
	StartPosition: Vector3?,
	EndPosition: Vector3?,
	StartInstance: BasePart?,
	EndInstance: BasePart?,
	Distance: number,
	SlopeDegrees: number,
}

local RaycastUtil = {}

function RaycastUtil.CreateParams(
	filterList: { Instance }?,
	filterType: Enum.RaycastFilterType?,
	ignoreWater: boolean?,
	collisionGroup: string?
): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = filterType or Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = filterList or {}
	params.IgnoreWater = if ignoreWater == nil then true else ignoreWater
	if collisionGroup ~= nil then
		params.CollisionGroup = collisionGroup
	end
	return params
end

function RaycastUtil.CastFiltered(origin: Vector3, direction: Vector3, params: RaycastParams): RaycastResult?
	return workspace:Raycast(origin, direction, params)
end

function RaycastUtil.HasLineOfSight(
	origin: Vector3,
	targetPosition: Vector3,
	ignoreList: { Instance }?,
	allowedTargetRoot: Instance?
): boolean
	local direction = targetPosition - origin
	if direction.Magnitude <= 0.001 then
		return true
	end

	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	local result = RaycastUtil.CastFiltered(origin, direction, params)
	if result == nil then
		return true
	end

	if
		allowedTargetRoot ~= nil
		and (result.Instance == allowedTargetRoot or result.Instance:IsDescendantOf(allowedTargetRoot))
	then
		return true
	end

	return false
end

function RaycastUtil.CastGroundDistance(
	origin: Vector3,
	maxDistance: number,
	ignoreList: { Instance }?
): (boolean, number, RaycastResult?)
	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	local result = RaycastUtil.CastFiltered(origin, Vector3.new(0, -maxDistance, 0), params)
	if result == nil then
		return false, maxDistance, nil
	end
	return true, (origin - result.Position).Magnitude, result
end

function RaycastUtil.ValidateZiplineAnchors(
	origin: Vector3,
	aimDirection: Vector3,
	maxRange: number,
	minRange: number,
	maxSlopeDegrees: number,
	ignoreList: { Instance }?
): ZiplineValidationResult
	if aimDirection.Magnitude <= 0.001 then
		return {
			Valid = false,
			Reason = "InvalidAimDirection",
			StartPosition = nil,
			EndPosition = nil,
			StartInstance = nil,
			EndInstance = nil,
			Distance = 0,
			SlopeDegrees = 0,
		}
	end

	local unitDir = aimDirection.Unit
	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)

	-- Forward raycast to locate the distal anchor
	local endHit = RaycastUtil.CastFiltered(origin, unitDir * maxRange, params)
	if endHit == nil or not endHit.Instance:IsA("BasePart") then
		return {
			Valid = false,
			Reason = "NoEndAnchor",
			StartPosition = nil,
			EndPosition = nil,
			StartInstance = nil,
			EndInstance = nil,
			Distance = 0,
			SlopeDegrees = 0,
		}
	end

	-- Reverse raycast from origin to locate the proximal anchor
	local startHit = RaycastUtil.CastFiltered(origin, -unitDir * maxRange, params)
	if startHit == nil or not startHit.Instance:IsA("BasePart") then
		return {
			Valid = false,
			Reason = "NoStartAnchor",
			StartPosition = nil,
			EndPosition = endHit.Position,
			StartInstance = nil,
			EndInstance = endHit.Instance,
			Distance = 0,
			SlopeDegrees = 0,
		}
	end

	local span = endHit.Position - startHit.Position
	local distance = span.Magnitude
	if distance < minRange then
		return {
			Valid = false,
			Reason = "TooClose",
			StartPosition = startHit.Position,
			EndPosition = endHit.Position,
			StartInstance = startHit.Instance,
			EndInstance = endHit.Instance,
			Distance = distance,
			SlopeDegrees = 0,
		}
	end

	if distance > maxRange then
		return {
			Valid = false,
			Reason = "TooFar",
			StartPosition = startHit.Position,
			EndPosition = endHit.Position,
			StartInstance = startHit.Instance,
			EndInstance = endHit.Instance,
			Distance = distance,
			SlopeDegrees = 0,
		}
	end

	local spanUnit = span.Unit
	local horizontalLength = Vector3.new(spanUnit.X, 0, spanUnit.Z).Magnitude
	local slopeDegrees = math.deg(math.atan2(math.abs(spanUnit.Y), horizontalLength))
	if slopeDegrees > maxSlopeDegrees then
		return {
			Valid = false,
			Reason = "SlopeTooSteep",
			StartPosition = startHit.Position,
			EndPosition = endHit.Position,
			StartInstance = startHit.Instance,
			EndInstance = endHit.Instance,
			Distance = distance,
			SlopeDegrees = slopeDegrees,
		}
	end

	return {
		Valid = true,
		Reason = nil,
		StartPosition = startHit.Position,
		EndPosition = endHit.Position,
		StartInstance = startHit.Instance,
		EndInstance = endHit.Instance,
		Distance = distance,
		SlopeDegrees = slopeDegrees,
	}
end

return table.freeze(RaycastUtil)
