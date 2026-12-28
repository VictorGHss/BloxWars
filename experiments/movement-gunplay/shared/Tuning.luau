return table.freeze({
	-- Input e câmera
	AnalogDeadzone = 0.12,
	SprintMinAnalog = 0.15,
	SprintStopGrace = 0.32,
	GamepadDiveHold = 0.22,
	SprintModeDefault = "Toggle", -- "Toggle" | "Hold"
	TacSprintConeDeg = 30,

	-- Velocidades base
	WalkSpeed = 22,
	SprintSpeed = 46,
	CrouchSpeed = 10,
	ProneSpeed = 6,
	ADSSpeed = 10,
	JumpSpeed = 52,

	-- Slide 360° (ALPHA-06)
	SlideDuration = 1.52,
	SlideEntryMultiplier = 1.45,
	SlideMaxEntrySpeed = 72,
	SlideEndSpeed = 24,
	SlideMinSpeed = 26,
	SlideCooldown = 0.25,

	-- Dolphin Dive multidirecional
	DiveHorizontalSpeed = 44,
	DiveUpwardSpeed = 31,
	DiveMinDuration = 0.16,
	DiveMaxDuration = 0.85,
	DiveRecoveryDuration = 0.13,
	DiveCooldown = 0.65,

	-- Posturas (offsets de HipHeight e CameraOffset)
	CrouchHipOffset = 0.65,
	CrouchCameraY = -0.38,
	ProneHipOffset = 1.45,
	ProneCameraY = -1.25,

	-- Suavização
	MoveSmoothGround = 0.03,
	MoveSmoothAir = 0.10,
	SpeedSmooth = 0.055,
	BrakeSmooth = 0.09,
	SlideSteer = 1.25,
	AirSteer = 29,
})
