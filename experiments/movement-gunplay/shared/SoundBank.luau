local rifle = require(script.Parent.Rifle)
return table.freeze({
	-- Kenney Impact Sounds (CC0 1.0), Audio/<source>_000.ogg unless noted. Private BW_<key> by viteykk.
	Brick = "rbxassetid://81721962111746", -- impactMining
	Dirt = "rbxassetid://76250632169408", -- impactSoft_heavy
	Glass = "rbxassetid://115374114968567", -- BW_GlassLight, impactGlass_light_004.ogg
	Landing = "rbxassetid://129237161835545", -- impactSoft_medium
	Player = "rbxassetid://97382843169050", -- impactPunch_medium
	Slide = "rbxassetid://123273422718747", -- BW_SlideSnow, footstep_snow
	StepConcrete = "rbxassetid://137784792576000", -- footstep_concrete
	StepDirt = "rbxassetid://82414590980029", -- footstep_grass
	StepWood = "rbxassetid://139164554526319", -- footstep_wood
	Wood = "rbxassetid://105343959550694", -- impactWood_medium

	-- Existing BloxWars inventory.
	Concrete = rifle.Audio.ImpactConcrete,
	ReinforcedConcrete = rifle.Audio.ImpactConcrete,
	Metal = rifle.Audio.ImpactMetal,
	Fragment = "rbxassetid://138533090376585",
	Collapse = "rbxassetid://138533090376585",
	Grenade = require(script.Parent.WorldTools).GrenadeExplosionAudio,
})
