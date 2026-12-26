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

export type DirectionalArc = "Front" | "Side" | "Top" | "Rear"

export type CountermeasureType = "APS" | "ECMJammer" | "Flares"

export type VehicleInteractionAction = "Enter" | "Exit" | "SwitchSeat" | "DeployCountermeasure"

export type VehicleSeatConfig = {
	Role: VehicleSeatRole,
	AllowsPrimaryWeapon: boolean,
	FreeLook360: boolean,
	WeaponMountId: string?,
}

export type DirectionalArmorMultipliers = {
	Front: number,
	Side: number,
	Top: number,
	Rear: number,
}

export type CountermeasureState = {
	Type: CountermeasureType,
	IsActive: boolean,
	CooldownUntil: number,
	EmpDisabledUntil: number,
}

export type VehicleRuntimeState = {
	VehicleId: string,
	ConfigId: string,
	ChassisType: VehicleChassisType,
	TeamId: string?,
	Health: number,
	MaxHealth: number,
	LastDamageTime: number,
	MobilityHitUntil: number,
	LaserDesignatedUntil: number,
	Occupants: { [VehicleSeatRole]: number },
	Countermeasures: { [CountermeasureType]: CountermeasureState },
}

export type DirectionalHitResult = {
	Arc: DirectionalArc,
	Multiplier: number,
	TriggersMobilityHit: boolean,
}

return table.freeze({})
