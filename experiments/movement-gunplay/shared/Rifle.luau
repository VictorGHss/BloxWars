--!strict

-- Configuração centralizada do rifle piloto (preparada para modificadores futuros do Gunsmith)
local Rifle = {
	-- Munição e cadência
	Magazine = 30,
	Reserve = 150,
	Interval = 60 / 780,
	Reload = 2.2,
	AimDuration = 0.22,
	Range = 300,

	-- Dano separado: personagens vs. estrutura
	Damage = 25, -- Preservado em 25 HP contra personagens
	StructuralDamage = 5, -- ~5.6x menor que o antigo 28 no concreto (4x-8x)
	StructuralRadius = 1.65, -- Dano localizado do rifle

	-- Câmera e ADS
	HipFOV = 80,
	AimFOV = 58,
	SprintFOVBoost = 3,

	-- Recoil de câmera (altera efetivamente a direção da mira)
	RecoilPitchPerShot = 0.024, -- radianos por disparo (~1.38° vertical)
	RecoilYawRange = 0.008, -- variação horizontal controlada (~±0.46°)
	RecoilAccumulationCap = 0.24, -- limite máximo de acumulação em fogo automático
	RecoilADSMultiplier = 0.72, -- mais controlável em ADS
	RecoilSpringStiffness = 140,
	RecoilSpringDamping = 20,
	RecoilRecoveryRate = 7.5, -- recuperação suave ao parar de disparar

	-- Recoil visual independente no viewmodel
	ViewmodelKickBack = 0.14,
	ViewmodelKickPitch = 0.11,
	ViewmodelSpringStiffness = 190,
	ViewmodelSpringDamping = 22,

	-- Modificadores neutros (ponto de extensão para futuros acessórios do Gunsmith)
	Modifiers = table.freeze({
		RecoilVertical = 1.0,
		RecoilHorizontal = 1.0,
		AimDuration = 1.0,
		StructuralDamage = 1.0,
		Damage = 1.0,
	}),
}

return table.freeze(Rifle)
