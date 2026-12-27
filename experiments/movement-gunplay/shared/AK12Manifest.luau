--!strict

-- Manifesto persistente do AK12_Viewmodel (sem arquivos brutos restritos no Git).
-- Preencha os rbxassetid:// após importar studio_ready\AK12_Base.fbx via 3D Importer do Roblox Studio.
-- Alternativa: salve o Model como experiments/movement-gunplay/shared/AK12_Viewmodel.rbxm
-- (ignorado pelo Git se contiver malhas restritas) ou publique privadamente no grupo do projeto.

local AK12Manifest = {
	ModelName = "AK12_Viewmodel",
	TargetParent = "ReplicatedStorage.FpsSpike",
	TargetLengthStuds = 3.4,
	ForwardAxis = Vector3.new(0, 0, -1),

	Attachments = table.freeze({
		Grip = Vector3.new(0, -0.26, 0.44),
		AimPoint = Vector3.new(0, 0.25, -0.16),
		Muzzle = Vector3.new(0, 0.06, -1.90),
		MagMount = Vector3.new(0, -0.14, -0.20),
		OpticMount = Vector3.new(0, 0.14, -0.16),
	}),

	-- IDs privados após upload via 3D Importer / Asset Manager (nenhum upload feito ainda)
	UploadedMeshIds = table.freeze({}),
	UploadedTextureIds = table.freeze({
		Body = "",
		Bolt = "",
		Handguard = "",
		Barrel = "",
		Stock = "",
		Selector = "",
		Magazine = "",
		IronSight = "",
		Collimator = "",
	}),

	-- IDs de áudio públicos gratuitos já ativos em Rifle.luau
	ActiveAudioIds = table.freeze({
		Fire = "rbxassetid://113879008765178",
		Reload = "rbxassetid://117963160131194",
		ImpactConcrete = "rbxassetid://85805517776968",
		ImpactMetal = "rbxassetid://110295421669790",
		SledgeHit = "rbxassetid://9125672726",
	}),
}

return table.freeze(AK12Manifest)
