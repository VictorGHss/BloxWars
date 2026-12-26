--!strict

export type VehicleChassisType = "Ground" | "Air" | "Naval"

export type VehicleSeatRole =
	"Driver"
	| "FrontPassenger"
	| "RearLeft"
	| "RearRight"
	| "SideHangLeft"
	| "SideHangRight"
	| "PilotSeat"
	| "GunnerLeft"
	| "GunnerRight"

export type CountermeasureType = "APS" | "ECMJammer" | "Flares"

export type ArmorMultipliers = {
	Front: number,
	Side: number,
	Top: number,
	Rear: number,
}

export type VehicleSeatConfig = {
	Role: VehicleSeatRole,
	AllowsPrimaryWeapon: boolean,
	FreeLook360: boolean,
	MountedWeaponId: string?,
}

export type VehicleConfig = {
	Id: string,
	DisplayName: string,
	ChassisType: VehicleChassisType,
	MaxHealth: number,
	RespawnCooldownSeconds: number,
	MaxPerTeam: number,
	Seats: { VehicleSeatConfig },
	Countermeasures: { CountermeasureType },
	ArmorMultipliers: ArmorMultipliers,
	CanRamDestructibleHouses: boolean,
	CanWheelie: boolean,
	AutoRepairDelaySeconds: number,
	BoardDurationSeconds: number,
	MaxSpeedStudsPerSec: number,
}

local function makeSeat(
	role: VehicleSeatRole,
	allowsPrimaryWeapon: boolean,
	freeLook360: boolean,
	mountedWeaponId: string?
): VehicleSeatConfig
	return table.freeze({
		Role = role,
		AllowsPrimaryWeapon = allowsPrimaryWeapon,
		FreeLook360 = freeLook360,
		MountedWeaponId = mountedWeaponId,
	})
end

local function makeArmor(front: number, side: number, top: number, rear: number): ArmorMultipliers
	return table.freeze({
		Front = front,
		Side = side,
		Top = top,
		Rear = rear,
	})
end

local function makeVehicle(config: VehicleConfig): VehicleConfig
	return table.freeze({
		Id = config.Id,
		DisplayName = config.DisplayName,
		ChassisType = config.ChassisType,
		MaxHealth = config.MaxHealth,
		RespawnCooldownSeconds = config.RespawnCooldownSeconds,
		MaxPerTeam = config.MaxPerTeam,
		Seats = table.freeze(config.Seats),
		Countermeasures = table.freeze(config.Countermeasures),
		ArmorMultipliers = config.ArmorMultipliers,
		CanRamDestructibleHouses = config.CanRamDestructibleHouses,
		CanWheelie = config.CanWheelie,
		AutoRepairDelaySeconds = config.AutoRepairDelaySeconds,
		BoardDurationSeconds = config.BoardDurationSeconds,
		MaxSpeedStudsPerSec = config.MaxSpeedStudsPerSec,
	})
end

local Order: { string } = table.freeze({
	"Moto",
	"Quadriciclo",
	"Caminhonete",
	"Transporte6",
	"MBT",
	"AA",
	"HeliTransporte",
	"Jato",
	"Jetski",
	"Barco",
})

local Vehicles: { [string]: VehicleConfig } = table.freeze({
	Moto = makeVehicle({
		Id = "Moto",
		DisplayName = "Moto Tática",
		ChassisType = "Ground",
		MaxHealth = 220,
		RespawnCooldownSeconds = 20,
		MaxPerTeam = 3,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("RearLeft", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.0, 1.15, 1.5),
		CanRamDestructibleHouses = false,
		CanWheelie = true,
		AutoRepairDelaySeconds = 8,
		BoardDurationSeconds = 0.6,
		MaxSpeedStudsPerSec = 95,
	}),
	Quadriciclo = makeVehicle({
		Id = "Quadriciclo",
		DisplayName = "Quadriciclo ATV",
		ChassisType = "Ground",
		MaxHealth = 280,
		RespawnCooldownSeconds = 25,
		MaxPerTeam = 3,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("RearLeft", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.0, 1.15, 1.5),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 8,
		BoardDurationSeconds = 0.65,
		MaxSpeedStudsPerSec = 78,
	}),
	Caminhonete = makeVehicle({
		Id = "Caminhonete",
		DisplayName = "Caminhonete Armada",
		ChassisType = "Ground",
		MaxHealth = 520,
		RespawnCooldownSeconds = 35,
		MaxPerTeam = 2,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("FrontPassenger", true, true, nil),
			makeSeat("RearLeft", false, true, "MountedLMG"),
			makeSeat("RearRight", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.05, 1.15, 1.55),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 9,
		BoardDurationSeconds = 0.75,
		MaxSpeedStudsPerSec = 72,
	}),
	Transporte6 = makeVehicle({
		Id = "Transporte6",
		DisplayName = "Transporte de Esquadrão",
		ChassisType = "Ground",
		MaxHealth = 650,
		RespawnCooldownSeconds = 40,
		MaxPerTeam = 2,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("FrontPassenger", true, true, nil),
			makeSeat("RearLeft", true, true, nil),
			makeSeat("RearRight", true, true, nil),
			makeSeat("SideHangLeft", true, true, nil),
			makeSeat("SideHangRight", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.0, 1.1, 1.5),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 9,
		BoardDurationSeconds = 0.8,
		MaxSpeedStudsPerSec = 68,
	}),
	MBT = makeVehicle({
		Id = "MBT",
		DisplayName = "Tanque de Guerra MBT",
		ChassisType = "Ground",
		MaxHealth = 1400,
		RespawnCooldownSeconds = 75,
		MaxPerTeam = 1,
		Seats = {
			makeSeat("Driver", false, false, "MBTCannon"),
			makeSeat("FrontPassenger", false, true, "CoaxialHMG"),
		},
		Countermeasures = { "APS" },
		ArmorMultipliers = makeArmor(0.75, 1.0, 1.2, 1.65),
		CanRamDestructibleHouses = true,
		CanWheelie = false,
		AutoRepairDelaySeconds = 10,
		BoardDurationSeconds = 1.0,
		MaxSpeedStudsPerSec = 42,
	}),
	AA = makeVehicle({
		Id = "AA",
		DisplayName = "Antiaéreo Móvel",
		ChassisType = "Ground",
		MaxHealth = 950,
		RespawnCooldownSeconds = 65,
		MaxPerTeam = 1,
		Seats = {
			makeSeat("Driver", false, false, "AACannon"),
		},
		Countermeasures = { "APS" },
		ArmorMultipliers = makeArmor(0.75, 1.05, 1.2, 1.6),
		CanRamDestructibleHouses = true,
		CanWheelie = false,
		AutoRepairDelaySeconds = 10,
		BoardDurationSeconds = 0.9,
		MaxSpeedStudsPerSec = 48,
	}),
	HeliTransporte = makeVehicle({
		Id = "HeliTransporte",
		DisplayName = "Helicóptero de Transporte",
		ChassisType = "Air",
		MaxHealth = 850,
		RespawnCooldownSeconds = 60,
		MaxPerTeam = 1,
		Seats = {
			makeSeat("PilotSeat", false, false, nil),
			makeSeat("GunnerLeft", false, true, "DoorMinigun"),
			makeSeat("GunnerRight", false, true, "DoorMinigun"),
			makeSeat("RearLeft", true, true, nil),
			makeSeat("RearRight", true, true, nil),
		},
		Countermeasures = { "Flares", "ECMJammer" },
		ArmorMultipliers = makeArmor(0.75, 1.05, 1.15, 1.6),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 10,
		BoardDurationSeconds = 0.85,
		MaxSpeedStudsPerSec = 86,
	}),
	Jato = makeVehicle({
		Id = "Jato",
		DisplayName = "Caça a Jato",
		ChassisType = "Air",
		MaxHealth = 750,
		RespawnCooldownSeconds = 85,
		MaxPerTeam = 1,
		Seats = {
			makeSeat("PilotSeat", false, false, "JetAutocannon"),
		},
		Countermeasures = { "Flares", "ECMJammer" },
		ArmorMultipliers = makeArmor(0.75, 1.1, 1.2, 1.75),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 10,
		BoardDurationSeconds = 1.0,
		MaxSpeedStudsPerSec = 165,
	}),
	Jetski = makeVehicle({
		Id = "Jetski",
		DisplayName = "Jetski Tático",
		ChassisType = "Naval",
		MaxHealth = 240,
		RespawnCooldownSeconds = 20,
		MaxPerTeam = 2,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("RearLeft", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.0, 1.15, 1.5),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 8,
		BoardDurationSeconds = 0.6,
		MaxSpeedStudsPerSec = 82,
	}),
	Barco = makeVehicle({
		Id = "Barco",
		DisplayName = "Barco de Patrulha",
		ChassisType = "Naval",
		MaxHealth = 700,
		RespawnCooldownSeconds = 45,
		MaxPerTeam = 1,
		Seats = {
			makeSeat("Driver", false, false, nil),
			makeSeat("FrontPassenger", false, true, "BowGun"),
			makeSeat("RearLeft", true, true, nil),
			makeSeat("RearRight", true, true, nil),
		},
		Countermeasures = {},
		ArmorMultipliers = makeArmor(0.75, 1.05, 1.15, 1.55),
		CanRamDestructibleHouses = false,
		CanWheelie = false,
		AutoRepairDelaySeconds = 9,
		BoardDurationSeconds = 0.75,
		MaxSpeedStudsPerSec = 66,
	}),
})

local VehiclesConfig = {}

VehiclesConfig.Vehicles = Vehicles
VehiclesConfig.Order = Order

function VehiclesConfig.Get(id: string): VehicleConfig?
	return Vehicles[id]
end

return table.freeze(VehiclesConfig)
