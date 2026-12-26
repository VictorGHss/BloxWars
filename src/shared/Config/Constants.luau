--!strict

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

local Constants = {
	-- Vitalidade
	PLAYER_MAX_HP = 100,
	HEALTH_REGEN_DELAY_SECONDS = 5,
	HEALTH_REGEN_RATE_PER_SECOND = 15,

	-- Partida 16v16
	MAX_PLAYERS = 32,
	TEAM_SIZE = 16,
	SQUAD_SIZE = 4,
	TARGET_CLIENT_FPS = 60,

	-- Terreno (TEC-03)
	MIN_DIG_DEPTH = 10,
	MAX_DIG_DEPTH = 12,
	DIGGABLE_TERRAIN_MATERIALS = {
		[Enum.Material.Grass] = true,
		[Enum.Material.LeafyGrass] = true,
		[Enum.Material.Mud] = true,
		[Enum.Material.Ground] = true,
		[Enum.Material.Sand] = true,
	} :: { [Enum.Material]: boolean },
	BLOCKED_TERRAIN_MATERIALS = {
		[Enum.Material.Asphalt] = true,
		[Enum.Material.Concrete] = true,
		[Enum.Material.Pavement] = true,
		[Enum.Material.Rock] = true,
		[Enum.Material.Basalt] = true,
	} :: { [Enum.Material]: boolean },

	-- Stamina & Mobilidade (TEC-05)
	WALK_SPEED = 18,
	SPRINT_SPEED = 27,
	TAC_SPRINT_SPEED = 31,
	SLIDE_BURST_SPEED = 42,
	DIVE_HORIZONTAL_SPEED = 36,
	DIVE_VERTICAL_IMPULSE = 18,
	STAMINA_MIN = 0,
	STAMINA_MAX = 100,
	SPRINT_STAMINA_DRAIN = 0,
	STAMINA_COMBO_WINDOW_SECONDS = 2.0,
	STAMINA_EXHAUSTION_LOCKOUT_MIN = 1.5,
	STAMINA_EXHAUSTION_LOCKOUT_MAX = 2.0,
	STAMINA_COSTS = {
		Slide = 30,
		Jump = 25,
		DolphinDive = 45,
	},
	VAULT_MAX_HEIGHT_STUDS = 1.5,
	ZIP_HOOK_MAX_RANGE_STUDS = 22,
	LANDING_ROLL_DURATION_MIN = 0.5,
	LANDING_ROLL_DURATION_MAX = 0.7,
	MAX_ACTIVE_ZIPLINES_PER_PLAYER = 2,

	-- Destruição & Colapso (TEC-02)
	COLLAPSE_THRESHOLD_RATIO = 0.35,
	COLLAPSE_WARNING_MIN_SECONDS = 1.5,
	COLLAPSE_WARNING_MAX_SECONDS = 2.0,
	SLEDGEHAMMER_HITS_TO_BREACH = 4,

	-- Fortificações (TEC-04)
	FORTIFICATION_FIFO_MIN = 6,
	FORTIFICATION_FIFO_MAX = 8,
	FORTIFICATION_FIFO_LIMIT = 8,

	-- Sistema Plus (TEC-06)
	PLUS_SWAP_DURATION_MIN = 0.6,
	PLUS_SWAP_DURATION_MAX = 0.8,
	PLUS_SWAP_DURATION_DEFAULT = 0.7,
	PLUS_MAX_OPTIONS_PER_AXIS = 3,

	-- Veículos (TEC-07)
	VEHICLE_BOARD_DURATION_MIN = 0.6,
	VEHICLE_BOARD_DURATION_MAX = 1.0,
	VEHICLE_AUTO_REPAIR_DELAY_MIN = 8.0,
	VEHICLE_AUTO_REPAIR_DELAY_MAX = 10.0,

	-- Pastas, Tags & Atributos Studio (Doc 07 Sec 3)
	WORKSPACE_FOLDERS = {
		DestructibleHouses = "DestructibleHouses",
		DestructibleBuildings = "DestructibleBuildings",
		NoBuildZones = "NoBuildZones",
		VehicleSpawns = "VehicleSpawns",
		Objectives = "Objectives",
	},
	BUILDING_SUBFOLDERS = {
		Columns = "Columns",
		Walls = "Walls",
	},
	TAGS = {
		StructuralColumn = "StructuralColumn",
		CamoSlot = "CamoSlot",
		ElectronicEntity = "ElectronicEntity",
	},
	ATTRIBUTES = {
		ImmuneToRam = "ImmuneToRam",
		MaxDigDepth = "MaxDigDepth",
	},
}

return deepFreeze(Constants)
