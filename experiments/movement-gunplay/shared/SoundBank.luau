-- Creator Store IDs verified in the BloxWars audio inventory.
local rifle = require(script.Parent.Rifle)
return table.freeze({
	Concrete = rifle.Audio.ImpactConcrete,
	ReinforcedConcrete = rifle.Audio.ImpactConcrete,
	Metal = rifle.Audio.ImpactMetal,
	Fragment = "rbxassetid://138533090376585",
	Collapse = "rbxassetid://138533090376585",
	Grenade = require(script.Parent.WorldTools).GrenadeExplosionAudio,
})
