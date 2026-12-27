--!strict

export type BuildingId = string
export type MemberId = string
export type ComponentId = string
export type ChunkKey = string
export type CellId = number

export type MemberRole = "Wall" | "Slab" | "Pillar" | "Foundation"

export type ChunkState = "Intact" | "Empty" | "Mixed"

export type ChunkData = {
	Key: ChunkKey,
	ChunkX: number,
	ChunkY: number,
	ChunkZ: number,
	SizeX: number,
	SizeY: number,
	SizeZ: number,
	State: ChunkState,
	SolidCount: number,
	Occupancy: buffer?,
	Health: buffer?,
	Revision: number,
	Dirty: boolean,
}

export type MemberData = {
	BuildingId: BuildingId,
	MemberId: MemberId,
	Role: MemberRole,
	OriginCFrame: CFrame,
	Extents: Vector3,
	CellPitch: Vector3,
	GridX: number,
	GridY: number,
	GridZ: number,
	MaxCellHP: number,
	Color: Color3,
	Material: Enum.Material,
	MaterialVariant: string,
	IsFoundation: boolean,
	ImmuneToRam: boolean,
	IntactCapacity: number,
	SelfWeight: number,
	Chunks: { [ChunkKey]: ChunkData },
}

export type BoxSpec = {
	Key: string,
	ChunkKey: ChunkKey,
	MinX: number,
	MinY: number,
	MinZ: number,
	MaxX: number,
	MaxY: number,
	MaxZ: number,
	LocalCenter: Vector3,
	Size: Vector3,
}

export type CapsuleCarveShape = {
	Kind: "Capsule",
	StartLocal: Vector3,
	EndLocal: Vector3,
	Radius: number,
	Damage: number,
	FirstCell: { X: number, Y: number, Z: number }?,
}

export type SphereCarveShape = {
	Kind: "Sphere",
	CenterLocal: Vector3,
	Radius: number,
	Damage: number,
	MinDamageFactor: number?,
	StrictRadius: boolean?,
}

export type OrientedBoxCarveShape = {
	Kind: "OrientedBox",
	LocalCFrame: CFrame,
	HalfExtents: Vector3,
	Damage: number,
}

export type CarveShape = CapsuleCarveShape | SphereCarveShape | OrientedBoxCarveShape

export type CarveResult = {
	DamagedCells: number,
	RemovedCells: number,
	DirtyChunks: { ChunkKey },
	RemovedCellCenters: { Vector3 },
	RemovedCellIds: { CellId },
}

export type ComponentNode = {
	ComponentId: ComponentId,
	MemberId: MemberId,
	LocalIndex: number,
	IsIntactFull: boolean,
	CellIds: { CellId },
	SolidCount: number,
	Mass: number,
	Capacity: number,
	MinCrossSectionRatio: number,
	WorldMin: Vector3,
	WorldMax: Vector3,
	TouchesBottom: boolean,
	TouchesTop: boolean,
	IsFoundation: boolean,
}

export type ContactPort = {
	FromMemberId: MemberId,
	ToMemberId: MemberId,
	ContactArea: number,
	IsHorizontal: boolean,
	FromComponentId: ComponentId?,
	ToComponentId: ComponentId?,
}

export type DisconnectedIsland = {
	Components: { ComponentNode },
	CellsByMember: { [MemberId]: { CellId } },
	FullMemberIds: { MemberId },
	TotalSolidCells: number,
	HasSubstantialSlab: boolean,
	WorldMin: Vector3,
	WorldMax: Vector3,
	Reason: "Disconnected" | "Overload",
}

export type RemovedBoxSnapshot = {
	CFrame: CFrame,
	Size: Vector3,
	Color: Color3,
	Material: Enum.Material,
	MaterialVariant: string,
}

export type CollapseEvent = {
	BuildingId: BuildingId,
	MemberIds: { MemberId },
	RemovedBoxes: { RemovedBoxSnapshot },
	WorldBoundsCenter: Vector3,
	WorldBoundsSize: Vector3,
	Reason: "Disconnected" | "Overload",
}

return table.freeze({})
