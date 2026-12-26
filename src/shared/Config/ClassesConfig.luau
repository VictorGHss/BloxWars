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
	ExclusiveAttachmentCategories: { WeaponCategory }?,
	Gadgets: { string },
	TrainingPaths: { TrainingPathConfig },
}

local function deepFreeze<T>(target: T): T
	if type(target) == "table" and not table.isfrozen(target) then
		for _, value in pairs(target :: { [unknown]: unknown }) do
			if type(value) == "table" then
				deepFreeze(value)
			end
		end
		table.freeze((target :: unknown) :: { [unknown]: unknown })
	end
	return target
end

local Classes: { [SoldierClass]: ClassConfig } = {
	Assault = {
		Id = "Assault",
		DisplayName = "Assalto / Médico",
		RoleSummary = "Linha de frente, reanimação e mobilidade vertical.",
		PrimaryCategories = { "SMG", "Shotgun", "DMR" },
		ExclusiveCategory = "SMG",
		ExclusiveAttachmentCategories = nil,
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
		PrimaryCategories = { "AssaultRifle", "Shotgun", "DMR" },
		ExclusiveCategory = "AssaultRifle",
		ExclusiveAttachmentCategories = { "DMR" },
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
		PrimaryCategories = { "LMG", "Shotgun", "DMR" },
		ExclusiveCategory = "LMG",
		ExclusiveAttachmentCategories = nil,
		Gadgets = {
			"AmmoCrate",
			"AmmoBag",
			"FreeFortifications",
			"TrophySystem",
			"Mortar",
			"AirburstLauncher",
			"MountedMG",
			"C4",
			"Claymore",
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
		PrimaryCategories = { "Sniper", "Shotgun", "DMR" },
		ExclusiveCategory = "Sniper",
		ExclusiveAttachmentCategories = { "Shotgun" },
		Gadgets = {
			"SpawnBeacon",
			"HackerDrone",
			"EMPGrenade",
			"BidirectionalZipline",
			"LaserDesignator",
			"FlareGun",
			"TracerDart",
			"C4",
			"SniperDecoy",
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
