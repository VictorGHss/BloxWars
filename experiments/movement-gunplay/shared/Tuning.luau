return table.freeze({
	-- Input e câmera
	AnalogDeadzone = 0.12,
	SprintMinAnalog = 0.15,
	SprintStopGrace = 0.24,
	GamepadDiveHold = 0.22,
	SprintModeDefault = "Toggle", -- "Toggle" | "Hold"
	TacSprintConeDeg = 30,

	-- Velocidades base
	WalkSpeed = 22,
	SprintSpeed = 34,
	CrouchSpeed = 10,
	ProneSpeed = 6,
	ADSSpeed = 10,
	JumpSpeed = 52,

	-- Slide 360° (ponto de partida experimental: 1.35x sprint, 0.95s)
	SlideDuration = 0.95,
	SlideEntryMultiplier = 1.35,
	SlideMaxEntrySpeed = 49,
	SlideEndSpeed = 15,
	SlideMinSpeed = 14,
	SlideCooldown = 0.25,

	-- Dolphin Dive multidirecional
	DiveHorizontalSpeed = 44,
	DiveUpwardSpeed = 22,
	DiveMinDuration = 0.32,
	DiveMaxDuration = 0.85,
	DiveRecoveryDuration = 0.28,
	DiveCooldown = 0.65,

	-- Posturas (offsets de HipHeight e CameraOffset)
	CrouchHipOffset = 0.65,
	CrouchCameraY = -0.38,
	ProneHipOffset = 1.45,
	ProneCameraY = -1.25,

	-- Suavização
	MoveSmoothGround = 0.040,
	MoveSmoothAir = 0.10,
	SpeedSmooth = 0.075,
})
