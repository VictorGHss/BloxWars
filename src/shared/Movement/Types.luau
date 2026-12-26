--!strict

export type MotorMode =
	"Ground"
	| "Air"
	| "Slide"
	| "LandingSlide"
	| "Dive"
	| "Prone"
	| "Mantle"
	| "WallBounce"
	| "Superglide"
	| "HookPending"
	| "Grapple"
	| "Rail"
	| "Wingsuit"

export type Posture = "Stand" | "Crouch" | "Prone"

export type HookTargetKind = "WorldAnchor" | "EnemyPull" | "Rail"

export type HookContext = {
	Active: boolean,
	Committed: boolean,
	MemberId: string?,
	CellId: number?,
	LocalPoint: Vector3?,
	Mode: HookTargetKind,
	ActionSeq: number,
	SpawnEpoch: number,
	DartOrigin: Vector3,
	DartPosition: Vector3,
	DartDirection: Vector3,
	DartElapsed: number,
	AnchorPosition: Vector3,
	AnchorVelocity: Vector3,
	AnchorPart: BasePart?,
	AnchorLocalPoint: Vector3?,
	RestLength: number,
	Elapsed: number,
	InitialHorizDir: Vector3,
	TargetUserId: number?,
	RailId: string?,
	RailStart: Vector3?,
	RailEnd: Vector3?,
}

export type RailContext = {
	Active: boolean,
	RailId: string,
	StartPos: Vector3,
	EndPos: Vector3,
	Length: number,
	ArcS: number,
	Speed: number,
}

export type EnemyPullContext = {
	Active: boolean,
	PullId: string?,
	TargetPosition: Vector3,
	IsTarget: boolean,
	Elapsed: number,
	Duration: number,
	ClosingSpeed: number,
	Share: number,
	StopDistance: number,
}

export type WallContactInfo = {
	Touching: boolean,
	Normal: Vector3,
	PartId: string?,
	Position: Vector3,
}

export type MantleContext = {
	Active: boolean,
	Elapsed: number,
	Duration: number,
	StartPos: Vector3,
	TopPos: Vector3,
	EntrySpeed: number,
	MantleId: number,
	ForwardDir: Vector3,
}

export type InputCommand = {
	MoveVector: Vector2,
	MoveWorldDir: Vector3,
	CameraForward: Vector3,
	CameraRight: Vector3,
	CameraLook: Vector3,
	SprintHeld: boolean,
	SprintPressed: boolean,
	JumpHeld: boolean,
	JumpPressed: boolean,
	CrouchHeld: boolean,
	CrouchPressed: boolean,
	CrouchReleased: boolean,
	DivePressed: boolean,
	ADSHeld: boolean,
	ADSPressed: boolean,
	WingsuitTogglePressed: boolean,
	HookCancelPressed: boolean,
	SpeedModifier: number,
}

export type SensorSnapshot = {
	Grounded: boolean,
	GroundNormal: Vector3,
	GroundVelocity: Vector3,
	Position: Vector3,
	Velocity: Vector3,
	CeilingBlockedStand: boolean,
	CeilingBlockedCrouch: boolean,
	ClearanceBelow: number,
	WallContact: WallContactInfo,
	MantleAvailable: boolean,
	MantleTopPos: Vector3,
	MantleNormal: Vector3,
	MantleStillValid: boolean,
	RailBlocked: boolean,
}

export type MotorState = {
	Mode: MotorMode,
	Posture: Posture,
	ModeElapsed: number,
	SimTime: number,
	SprintElapsed: number,
	TacSprintElapsed: number,
	CoyoteRemaining: number,
	AirTime: number,
	FallTime: number,
	LastYawForward: Vector3,
	SlideDir: Vector3,
	SlideEntrySpeed: number,
	SlideCooldownUntil: number,
	SlideRollSign: number,
	LandingSlideAuthUntil: number,
	LandingSlideJumpUsed: boolean,
	LandingSlideDir: Vector3,
	LandingSlideSpeed: number,
	DiveDir: Vector3,
	DiveCooldownUntil: number,
	DiveExitBufferUntil: number,
	DiveLandElapsed: number,
	DiveGroundIgnoreUntil: number,
	DiveStandPending: boolean,
	ProneBodyForward: Vector3,
	IsSupine: boolean,
	SupineBlend: number,
	JumpBufferUntil: number,
	CrouchBufferUntil: number,
	CrouchHoldElapsed: number,
	CrouchHoldUsed: boolean,
	WallBounceCooldownUntil: number,
	LastWallPartId: string?,
	WallContactActive: boolean,
	SuperglideJumpTime: number,
	LastConsumedMantleId: number,
	MantleSeq: number,
	Stamina: number,
	IsExhausted: boolean,
	ExhaustedUntil: number,
	LastAcrobaticTime: number,
	HookCooldownUntil: number,
	Hook: HookContext,
	Rail: RailContext,
	EnemyPull: EnemyPullContext,
	Mantle: MantleContext,
	CamOffsetY: number,
	CamRollRad: number,
	CamPitchRad: number,
	CamFovDelta: number,
	CurrentHorizontalSpeed: number,
	DiveImpactPending: boolean,
}

export type StepEvent =
	"Landed"
	| "SlideStarted"
	| "SlideCancelled"
	| "DiveStarted"
	| "DiveLanded"
	| "WallBounced"
	| "Superglided"
	| "HookReleased"
	| "EnemyPullEnded"
	| "RailExited"
	| "WingsuitClosed"

export type StepOutput = {
	UseAirController: boolean,
	TargetHorizontalVelocity: Vector3,
	MovingDirection: Vector3,
	FacingDirection: Vector3,
	MoveSpeed: number,
	OneShotImpulse: Vector3?,
	Force: Vector3,
	DisableControllerMoveForce: boolean,
	MaintainLinearMomentum: boolean,
	GravityScale: number,
	CameraOffsetY: number,
	CameraRollRad: number,
	CameraPitchRad: number,
	CameraFovDelta: number,
	Events: { StepEvent },
}

export type ZipHookCommitPayload = {
	mode: HookTargetKind,
	actionSeq: number,
	spawnEpoch: number,
	memberId: string?,
	cellId: number?,
	localPoint: Vector3?,
	pullId: string?,
	anchorPos: Vector3?,
	anchorPart: BasePart?,
	anchorLocalPoint: Vector3?,
	targetUserId: number?,
	duration: number?,
	closingSpeed: number?,
	targetShare: number?,
	casterShare: number?,
	stopDistance: number?,
	startPos: Vector3?,
	endPos: Vector3?,
	railId: string?,
}

export type EnemyPullPayload = {
	pullId: string,
	casterUserId: number?,
	targetPosition: Vector3,
	duration: number,
	closingSpeed: number,
	share: number,
	stopDistance: number,
	isTarget: boolean,
}

export type ZiplineCommitPayload = {
	startPos: Vector3,
	endPos: Vector3,
	railId: string,
}

return table.freeze({})
