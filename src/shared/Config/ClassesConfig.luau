--!strict

export type SoldierClass = "Assault" | "Engineer" | "Support" | "Recon"
export type WeaponCategory = "SMG" | "AssaultRifle" | "LMG" | "Sniper" | "DMR" | "Shotgun" | "Sidearm"

export type TrainingPathConfig = {
	Id: string,
	DisplayName: string,
	Description: string,
}

export type ClassConfig = {
	Id: SoldierClass,
	DisplayName: string,
	RoleSummary: string,
	PrimaryCategories: { WeaponCategory },
	ExclusiveCategory: WeaponCategory?,
	Gadgets: { string },
	TrainingPaths: { TrainingPathConfig },
}

local function deepFreeze<T>(target: T): T
	if type(target) == "table" and not table.isfrozen(target) then
		for _, value in pairs(target :: { [any]: any }) do
			if type(value) == "table" then
				deepFreeze(value)
			end
		end
		table.freeze(target :: any)
	end
	return target
end

local Classes: { [SoldierClass]: ClassConfig } = {
	Assault = {
		Id = "Assault",
		DisplayName = "Assalto / Médico",
		RoleSummary = "Linha de frente, reanimação e mobilidade vertical.",
		PrimaryCategories = { "AssaultRifle", "SMG" },
		ExclusiveCategory = nil,
		Gadgets = {
			"Defibrillator",
			"RevivePistol",
			"MedBag",
			"MedCrate",
			"GrenadeLauncher",
			"ModularLadder",
			"ZipHook",
		},
		TrainingPaths = {
			{
				Id = "CombatMedic",
				DisplayName = "Médico de Combate",
				Description = "Foco em reanimação rápida e sustentação da equipe.",
			},
			{
				Id = "FrontlineBreacher",
				DisplayName = "Arrombador de Linha",
				Description = "Foco em avanço agressivo, mobilidade e brecha.",
			},
		},
	},
	Engineer = {
		Id = "Engineer",
		DisplayName = "Engenheiro",
		RoleSummary = "Antiveículo, reparos e DMRs táticos com telêmetro e AP.",
		PrimaryCategories = { "SMG", "DMR" },
		ExclusiveCategory = "DMR",
		Gadgets = {
			"RepairTool",
			"RPG7",
			"Stinger",
			"Javelin",
			"ATMine",
			"BreachCharge",
			"AutoTurret",
		},
		TrainingPaths = {
			{
				Id = "AntiArmor",
				DisplayName = "Antiblindagem",
				Description = "Maximiza eficiência contra veículos e defesas.",
			},
			{
				Id = "FieldMechanic",
				DisplayName = "Mecânico de Campo",
				Description = "Foco em reparo, manutenção e suporte técnico.",
			},
		},
	},
	Support = {
		Id = "Support",
		DisplayName = "Suporte",
		RoleSummary = "Supressão, reposição universal de munição/gadgets e fortificações.",
		PrimaryCategories = { "LMG", "AssaultRifle" },
		ExclusiveCategory = nil,
		Gadgets = {
			"AmmoCrate",
			"TrophySystem",
			"Mortar",
			"C4",
			"FreeFortifications",
			"TrenchShovel",
		},
		TrainingPaths = {
			{
				Id = "AmmoMaster",
				DisplayName = "Mestre de Munição",
				Description = "Foco em sustentação de fogo e reposição rápida.",
			},
			{
				Id = "FortressEngineer",
				DisplayName = "Engenheiro de Fortaleza",
				Description = "Foco em fortificações livres e controle de área.",
			},
		},
	},
	Recon = {
		Id = "Recon",
		DisplayName = "Reconhecimento",
		RoleSummary = "Snipers, Escopetas Spec Ops exclusivas e guerra eletrônica.",
		PrimaryCategories = { "Sniper", "Shotgun" },
		ExclusiveCategory = "Shotgun",
		Gadgets = {
			"SpawnBeacon",
			"BidirectionalZipline",
			"HackerDrone",
			"EMPGrenade",
			"TracerDart",
		},
		TrainingPaths = {
			{
				Id = "Sharpshooter",
				DisplayName = "Atirador de Elite",
				Description = "Foco em precisão de longo alcance e reconhecimento.",
			},
			{
				Id = "SpecOps",
				DisplayName = "Spec Ops",
				Description = "Foco em infiltração, furtividade e combate CQB.",
			},
		},
	},
}

local ClassesConfig = {
	MaxClassLevel = 20,
	DefaultSecondary = "M9",
	UniversalEquipment = {
		"Sledgehammer",
		"Shovel",
		"Parachute",
		"Wingsuit",
	},
	Order = { "Assault", "Engineer", "Support", "Recon" } :: { SoldierClass },
	Classes = Classes,
	Get = function(classId: SoldierClass): ClassConfig?
		return Classes[classId]
	end,
}

return deepFreeze(ClassesConfig)
