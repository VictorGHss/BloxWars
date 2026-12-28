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
	GrappleRange = 95,
	GrappleCooldown = 0.45,
	GrappleMinDistance = 4.5,
	GrappleMaxDuration = 3.8,
	GrappleReelSpeed = 46,
	GrapplePreload = 3,
	GrappleLiftSpeed = 31,
	GrappleLaunchSpeed = 35,
	GrappleSkin = 0.18,
	GrappleMaxApproachSpeed = 92,
	GrappleMaxPullAccel = 390,
	GrappleTangentAccel = 115,
	GrappleTangentSpeed = 96,
	GrappleAirAccel = 32,
	GrappleGravityScale = 0.55,
	GrappleReleaseGroundGrace = 0.12,

	-- Granada experimental (ALPHA-03)
	GrenadeCount = 2,
	GrenadeRollDrag = 5.5,
	GrenadeFuse = 2.0,
	GrenadeThrowSpeed = 98,
	GrenadeUpBoost = 30,
	GrenadeCooldown = 1.0,
	GrenadeBlastRadius = 18,
	GrenadePlayerDamage = 95,
	GrenadeStructuralDamage = 190,
	GrenadeStructuralRadius = 6.5,
	GrenadeExplosionAudio = "rbxassetid://139210252225248",
}

-- Radial tension and tangential steering adapted from the BloxWars legacy
-- GrapplePhysics and OSSGrapplePendulum (61c5ea7). Gravity stays in the engine.
function WorldTools.StepGrapple(
	position: Vector3,
	anchor: Vector3,
	length: number,
	moveDirection: Vector3,
	velocity: Vector3,
	gravity: number,
	dt: number
): (Vector3, number)
	dt = math.min(dt, 1 / 30)
	local separation = anchor - position
	local distance = separation.Magnitude
	if distance < 0.001 then
		return velocity, length
	end

	local inward = separation / distance
	local newLength =
		math.max(WorldTools.GrappleMinDistance, length - WorldTools.GrappleReelSpeed * dt)
	local radialSpeed = velocity:Dot(inward)
	local tangent = velocity - inward * radialSpeed
	local stretch = distance - newLength
	local pull = 0
	if stretch >= -0.08 then
		local reelSpeed = if dt > 0 then (length - newLength) / dt else 0
		local approach = math.clamp(reelSpeed + 10 * stretch, 0, WorldTools.GrappleMaxApproachSpeed)
		local centripetal = tangent:Dot(tangent) / math.max(distance, WorldTools.GrappleMinDistance)
		pull = math.clamp(
			12 * (approach - radialSpeed) + centripetal + math.max(0, -radialSpeed) * 8,
			0,
			WorldTools.GrappleMaxPullAccel
		)
	end

	local steer = moveDirection - inward * moveDirection:Dot(inward)
	local lateral = Vector3.zero
	if steer.Magnitude > 0.01 then
		local direction = steer.Unit
		local room = math.max(0, WorldTools.GrappleTangentSpeed - tangent:Dot(direction))
		lateral = direction * math.min(room, WorldTools.GrappleTangentAccel * steer.Magnitude * dt)
	end
	local lift = Vector3.yAxis * gravity * (1 - WorldTools.GrappleGravityScale)
	return velocity + (inward * pull + lift) * dt + lateral, newLength
end

return table.freeze(WorldTools)
