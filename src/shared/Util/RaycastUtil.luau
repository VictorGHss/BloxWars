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
	maxRange: number?,
	minRange: number?,
	maxSlopeDegrees: number?,
	ignoreList: { Instance }?
): ZiplineValidationResult
	local range = maxRange or 130
	local minDist = minRange or 6
	local maxSlope = maxSlopeDegrees or 78

	if aimDirection.Magnitude <= 0.001 then
		return {
			Valid = false,
			Reason = "Direcao invalida",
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

	-- Raycast frontal para encontrar a superfície de destino (até 130 studs)
	local endHit = RaycastUtil.CastFiltered(origin, unitDir * range, params)
	if endHit == nil or not endHit.Instance:IsA("BasePart") then
		return {
			Valid = false,
			Reason = "Sem superficie de destino (ate 130m)",
			StartPosition = nil,
			EndPosition = nil,
			StartInstance = nil,
			EndInstance = nil,
			Distance = 0,
			SlopeDegrees = 0,
		}
	end
	local endPos = endHit.Position + endHit.Normal * 0.5
	local endInstance = endHit.Instance

	-- Origem: tenta parede atrás (estilo Arkham, 12 studs); se não houver, ancora pino no chão/telhado abaixo
	local startPos: Vector3
	local startInstance: BasePart
	local backHit = RaycastUtil.CastFiltered(origin, -unitDir * 12, params)
	if backHit ~= nil and backHit.Instance:IsA("BasePart") then
		startPos = backHit.Position + backHit.Normal * 0.5
		startInstance = backHit.Instance
	else
		local downHit = RaycastUtil.CastFiltered(origin, Vector3.new(0, -12, 0), params)
		if downHit ~= nil and downHit.Instance:IsA("BasePart") then
			startPos = downHit.Position + Vector3.new(0, 2.5, 0)
			startInstance = downHit.Instance
		else
			return {
				Valid = false,
				Reason = "Sem apoio atras ou abaixo",
				StartPosition = nil,
				EndPosition = endPos,
				StartInstance = nil,
				EndInstance = endInstance,
				Distance = 0,
				SlopeDegrees = 0,
			}
		end
	end

	local span = endPos - startPos
	local distance = span.Magnitude
	if distance < minDist then
		return {
			Valid = false,
			Reason = "Distancia muito curta",
			StartPosition = startPos,
			EndPosition = endPos,
			StartInstance = startInstance,
			EndInstance = endInstance,
			Distance = distance,
			SlopeDegrees = 0,
		}
	end

	if distance > range then
		return {
			Valid = false,
			Reason = "Distancia acima do limite",
			StartPosition = startPos,
			EndPosition = endPos,
			StartInstance = startInstance,
			EndInstance = endInstance,
			Distance = distance,
			SlopeDegrees = 0,
		}
	end

	local spanUnit = span.Unit
	local horizontalLength = Vector3.new(spanUnit.X, 0, spanUnit.Z).Magnitude
	local slopeDegrees = math.deg(math.atan2(math.abs(spanUnit.Y), horizontalLength))
	if slopeDegrees > maxSlope then
		return {
			Valid = false,
			Reason = "Inclinacao muito vertical",
			StartPosition = startPos,
			EndPosition = endPos,
			StartInstance = startInstance,
			EndInstance = endInstance,
			Distance = distance,
			SlopeDegrees = slopeDegrees,
		}
	end

	-- Verifica linha de visão livre entre os pinos (margem de 0.6 studs nas pontas)
	if distance > 1.5 then
		local losIgnore: { Instance } = {}
		if ignoreList ~= nil then
			for _, inst in ipairs(ignoreList) do
				table.insert(losIgnore, inst)
			end
		end
		table.insert(losIgnore, startInstance)
		table.insert(losIgnore, endInstance)
		local losParams = RaycastUtil.CreateParams(losIgnore, Enum.RaycastFilterType.Exclude, true, nil)
		local losHit = RaycastUtil.CastFiltered(startPos + spanUnit * 0.6, spanUnit * (distance - 1.2), losParams)
		if losHit ~= nil then
			return {
				Valid = false,
				Reason = "Linha obstruida",
				StartPosition = startPos,
				EndPosition = endPos,
				StartInstance = startInstance,
				EndInstance = endInstance,
				Distance = distance,
				SlopeDegrees = slopeDegrees,
			}
		end
	end

	return {
		Valid = true,
		Reason = nil,
		StartPosition = startPos,
		EndPosition = endPos,
		StartInstance = startInstance,
		EndInstance = endInstance,
		Distance = distance,
		SlopeDegrees = slopeDegrees,
	}
end

return table.freeze(RaycastUtil)
