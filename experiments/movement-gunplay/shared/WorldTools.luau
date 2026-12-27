--!strict

local WorldTools = {
	-- Marreta (dano estrutural progressivo, alcance limitado)
	SledgeRange = 8.5,
	SledgeCooldown = 0.65,
	SledgeSwingDuration = 0.44,
	SledgeDamage = 34,
	SledgeRadius = 1.85,
	SledgePlayerDamage = 45,

	-- Gancho vertical (mobilidade alternativa para 2º pavimento)
	GrappleRange = 55,
	GrappleCooldown = 0.45,
	GrappleMinDistance = 3.4,
	GrappleMaxDuration = 3.8,
	GrapplePullSpeed = 48,
	GrappleLateralSpeed = 14,
	GrappleReleaseJumpBoost = 18,
}

function WorldTools.ComputeGrappleVelocity(
	position: Vector3,
	anchorPosition: Vector3,
	moveDir: Vector3,
	currentVelocity: Vector3,
	dt: number
): (Vector3, boolean)
	local toAnchor = anchorPosition - position
	local dist = toAnchor.Magnitude
	if dist <= WorldTools.GrappleMinDistance or dist < 1e-4 then
		return Vector3.new(
			currentVelocity.X * 0.4,
			WorldTools.GrappleReleaseJumpBoost,
			currentVelocity.Z * 0.4
		),
			true
	end

	local dir = toAnchor / dist
	local pull = dir * WorldTools.GrapplePullSpeed

	-- Controle lateral perpendicular ao cabo (adaptado de GrapplePhysics)
	local lateral = Vector3.zero
	local perp = moveDir - dir * moveDir:Dot(dir)
	if perp.Magnitude > 0.05 then
		lateral = perp.Unit * WorldTools.GrappleLateralSpeed
	end

	local targetVel = pull + lateral
	local alpha = 1 - math.exp(-dt * 12)
	return currentVelocity:Lerp(targetVel, alpha), false
end

return table.freeze(WorldTools)
