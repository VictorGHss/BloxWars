--!strict

export type ScorestreakConfig = {
	Id: string,
	DisplayName: string,
	ScoreCost: number,
	DurationSeconds: number,
	CooldownSeconds: number,
	MaxActivePerTeam: number,
	MaxActiveGlobal: number,
	TriggersEMP: boolean,
	CanDamageStructuralColumns: boolean,
}

local function makeScorestreak(config: ScorestreakConfig): ScorestreakConfig
	return table.freeze({
		Id = config.Id,
		DisplayName = config.DisplayName,
		ScoreCost = config.ScoreCost,
		DurationSeconds = config.DurationSeconds,
		CooldownSeconds = config.CooldownSeconds,
		MaxActivePerTeam = config.MaxActivePerTeam,
		MaxActiveGlobal = config.MaxActiveGlobal,
		TriggersEMP = config.TriggersEMP,
		CanDamageStructuralColumns = config.CanDamageStructuralColumns,
	})
end

local MaxEquippedSlots = 3

local Order: { string } = table.freeze({
	"UAV",
	"CounterUAV",
	"PrecisionAirstrike",
	"ArtilleryBarrage",
	"CruiseMissile",
	"AttackHelicopter",
	"EMPStrike",
})

local Scorestreaks: { [string]: ScorestreakConfig } = table.freeze({
	UAV = makeScorestreak({
		Id = "UAV",
		DisplayName = "UAV de Reconhecimento",
		ScoreCost = 400,
		DurationSeconds = 25,
		CooldownSeconds = 15,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 2,
		TriggersEMP = false,
		CanDamageStructuralColumns = false,
	}),
	CounterUAV = makeScorestreak({
		Id = "CounterUAV",
		DisplayName = "Counter-UAV",
		ScoreCost = 500,
		DurationSeconds = 25,
		CooldownSeconds = 20,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 2,
		TriggersEMP = false,
		CanDamageStructuralColumns = false,
	}),
	PrecisionAirstrike = makeScorestreak({
		Id = "PrecisionAirstrike",
		DisplayName = "Ataque Aéreo de Precisão",
		ScoreCost = 750,
		DurationSeconds = 8,
		CooldownSeconds = 25,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 1,
		TriggersEMP = false,
		CanDamageStructuralColumns = true,
	}),
	ArtilleryBarrage = makeScorestreak({
		Id = "ArtilleryBarrage",
		DisplayName = "Barragem de Artilharia",
		ScoreCost = 900,
		DurationSeconds = 14,
		CooldownSeconds = 30,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 1,
		TriggersEMP = false,
		CanDamageStructuralColumns = true,
	}),
	CruiseMissile = makeScorestreak({
		Id = "CruiseMissile",
		DisplayName = "Míssil de Cruzeiro",
		ScoreCost = 1100,
		DurationSeconds = 10,
		CooldownSeconds = 30,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 1,
		TriggersEMP = false,
		CanDamageStructuralColumns = true,
	}),
	AttackHelicopter = makeScorestreak({
		Id = "AttackHelicopter",
		DisplayName = "Helicóptero de Ataque",
		ScoreCost = 1350,
		DurationSeconds = 40,
		CooldownSeconds = 45,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 2,
		TriggersEMP = false,
		CanDamageStructuralColumns = false,
	}),
	EMPStrike = makeScorestreak({
		Id = "EMPStrike",
		DisplayName = "Pulso Eletromagnético (EMP)",
		ScoreCost = 1500,
		DurationSeconds = 20,
		CooldownSeconds = 50,
		MaxActivePerTeam = 1,
		MaxActiveGlobal = 1,
		TriggersEMP = true,
		CanDamageStructuralColumns = false,
	}),
})

local ScorestreaksConfig = {}

ScorestreaksConfig.Scorestreaks = Scorestreaks
ScorestreaksConfig.Order = Order
ScorestreaksConfig.MaxEquippedSlots = MaxEquippedSlots

function ScorestreaksConfig.Get(id: string): ScorestreakConfig?
	return Scorestreaks[id]
end

return table.freeze(ScorestreaksConfig)
