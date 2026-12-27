--!strict

-- Manifesto persistente do AK12_Viewmodel (sem arquivos brutos restritos no Git).
-- MeshIds privados obtidos via importação manual autorizada em 2026-12-27.

local AK12Manifest = {
	ModelName = "AK12_Viewmodel",
	TargetParent = "ReplicatedStorage.FpsSpike",
	TargetLengthStuds = 3.4,
	ForwardAxis = Vector3.new(0, 0, -1),

	Attachments = table.freeze({
		Grip = Vector3.new(0.0085, -0.2601, -0.3962),
		AimPoint = Vector3.new(-0.0670, 0.1700, 0.1818),
		Muzzle = Vector3.new(0.0005, 0.0930, 0.9388),
		MagMount = Vector3.new(0.0048, -0.4088, 0.2011),
		OpticMount = Vector3.new(-0.0670, 0.0900, 0.1818),
	}),

	-- 8 MeshParts privadas do AK12_Base.fbx (sem redistribuição de arquivos brutos)
	Parts = table.freeze({
		table.freeze({
			Name = "Stock",
			MeshId = "rbxassetid://81887243077715",
			Color = Color3.fromRGB(48, 52, 56),
		}),
		table.freeze({
			Name = "Handguard",
			MeshId = "rbxassetid://117440656507408",
			Color = Color3.fromRGB(48, 52, 56),
		}),
		table.freeze({
			Name = "Barrel",
			MeshId = "rbxassetid://70373197890435",
			Color = Color3.fromRGB(36, 42, 48),
		}),
		table.freeze({
			Name = "Grip",
			MeshId = "rbxassetid://128793375173941",
			Color = Color3.fromRGB(48, 52, 56),
		}),
		table.freeze({
			Name = "Selector",
			MeshId = "rbxassetid://108018042806432",
			Color = Color3.fromRGB(36, 42, 48),
		}),
		table.freeze({
			Name = "Receiver",
			MeshId = "rbxassetid://86350352751363",
			Color = Color3.fromRGB(36, 42, 48),
		}),
		table.freeze({
			Name = "Rail",
			MeshId = "rbxassetid://120233883130094",
			Color = Color3.fromRGB(36, 42, 48),
		}),
		table.freeze({
			Name = "Magazine",
			MeshId = "rbxassetid://83509484210531",
			Color = Color3.fromRGB(48, 52, 56),
		}),
	}),

	-- Texturas pendentes de upload manual (aplicar via SurfaceAppearance/TextureID se desejado)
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
