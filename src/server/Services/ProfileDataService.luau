--!strict

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TypesFolder = Shared:WaitForChild("Types")
local ProfileTypes = require(TypesFolder:WaitForChild("ProfileTypes"))

export type PlayerProfile = ProfileTypes.PlayerProfile
export type ClassLoadout = ProfileTypes.ClassLoadout
export type GunsmithPreset = ProfileTypes.GunsmithPreset

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type SignalConnectionLike = {
	Disconnect: (self: SignalConnectionLike) -> (),
}

type SignalLike<T...> = {
	Connect: (self: SignalLike<T...>, callback: (T...) -> ()) -> SignalConnectionLike,
	Fire: (self: SignalLike<T...>, T...) -> (),
	Destroy: (self: SignalLike<T...>) -> (),
}

type ProfileSessionLike = {
	Data: PlayerProfile,
	OnSessionEnd: SignalLike<>,
	AddUserId: (self: ProfileSessionLike, userId: number) -> (),
	Reconcile: (self: ProfileSessionLike) -> (),
	EndSession: (self: ProfileSessionLike) -> (),
}

type ProfileStoreHandleLike = {
	StartSessionAsync: (
		self: ProfileStoreHandleLike,
		key: string,
		params: { Cancel: (() -> boolean)? }?
	) -> ProfileSessionLike?,
}

type ProfileStoreModuleLike = {
	New: (
		storeName: string,
		template: PlayerProfile
	) -> ProfileStoreHandleLike & { Mock: ProfileStoreHandleLike },
}

local PROFILE_STORE_NAME = "BloxWars_PlayerProfiles_v1"
local CURRENT_SCHEMA_VERSION = 1
local PROFILE_KEY_PREFIX = "Player_"
local DEFAULT_WAIT_TIMEOUT_SECONDS = 15

local function makeDefaultGunsmithPreset(): GunsmithPreset
	return {
		Barrel = "DefaultBarrel",
		Stock = "DefaultStock",
		PlusPresets = {
			Optic = { "IronSights" },
			Muzzle = { "DefaultMuzzle" },
			Underbarrel = { "DefaultUnderbarrel" },
			MagAmmo = { "DefaultMag" },
		},
		EquippedCamoId = nil,
	}
end

local function makeDefaultClassLoadout(
	primaryWeaponId: string,
	secondaryWeaponId: string,
	tacticalSlotId: string,
	gadgetSlots: { string }
): ClassLoadout
	local gunsmith: { [string]: GunsmithPreset } = {}
	gunsmith[primaryWeaponId] = makeDefaultGunsmithPreset()

	return {
		PrimaryWeaponId = primaryWeaponId,
		SecondaryWeaponId = secondaryWeaponId,
		TacticalSlotId = tacticalSlotId,
		GadgetSlots = gadgetSlots,
		Gunsmith = gunsmith,
	}
end

local DEFAULT_PROFILE_TEMPLATE: PlayerProfile = {
	SchemaVersion = CURRENT_SCHEMA_VERSION,
	SoldierLevel = 1,
	SoldierXP = 0,
	Classes = {
		Assault = { Level = 1, XP = 0, ActivePath = nil },
		Engineer = { Level = 1, XP = 0, ActivePath = nil },
		Support = { Level = 1, XP = 0, ActivePath = nil },
		Recon = { Level = 1, XP = 0, ActivePath = nil },
	},
	Loadouts = {
		Assault = makeDefaultClassLoadout("MP-5A", "M9", "FragM67", { "Defibrillator", "MedBag" }),
		Engineer = makeDefaultClassLoadout("M4A1", "M9", "FragM67", { "RepairTool", "RPG7" }),
		Support = makeDefaultClassLoadout("M249 SAW", "M9", "FragM67", { "AmmoCrate", "FreeFortifications" }),
		Recon = makeDefaultClassLoadout("M40A5", "M9", "ThrowingKnife", { "SpawnBeacon", "BidirectionalZipline" }),
	},
	ScorestreakSlots = { "UAV", "ArtilleryBarrage", "AttackHelicopter" },
	CamoProgress = {},
	BattlePass = {
		SeasonId = 1,
		Tier = 1,
		XP = 0,
		HasPremium = false,
	},
	Stats = {
		TotalKills = 0,
		TotalDeaths = 0,
		Revives = 0,
		VehiclesDestroyed = 0,
		StructuresCollapsed = 0,
		GadgetsHacked = 0,
	},
}

local function deepCopyTable(source: { [string]: unknown }): { [string]: unknown }
	local copy: { [string]: unknown } = {}
	for key, value in pairs(source) do
		if type(value) == "table" then
			copy[key] = deepCopyTable(value :: { [string]: unknown })
		else
			copy[key] = value
		end
	end
	return copy
end

local function createFallbackTrove(): TroveLike
	local connections: { RBXScriptConnection } = {}
	local cleanups: { () -> () } = {}

	local trove = {} :: TroveLike

	function trove:Connect(signal: RBXScriptSignal, callback: (...unknown) -> ()): RBXScriptConnection
		local conn = signal:Connect(callback)
		table.insert(connections, conn)
		return conn
	end

	function trove:Add<T>(object: T, cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
		elseif typeof(object) == "RBXScriptConnection" then
			table.insert(connections, object :: RBXScriptConnection)
		elseif typeof(object) == "Instance" then
			table.insert(cleanups, function()
				(object :: Instance):Destroy()
			end)
		elseif type(object) == "table" then
			local methodName = cleanupMethod or "Destroy"
			local objTable = object :: { [string]: unknown }
			local candidate = objTable[methodName]
			if type(candidate) == "function" then
				local methodFn = candidate :: (unknown) -> ()
				table.insert(cleanups, function()
					methodFn(object)
				end)
			end
		end
		return object
	end

	function trove:Destroy()
		for _, conn in ipairs(connections) do
			if conn.Connected then
				conn:Disconnect()
			end
		end
		table.clear(connections)

		for index = #cleanups, 1, -1 do
			local cleanup = cleanups[index]
			cleanup()
		end
		table.clear(cleanups)
	end

	return trove
end

local function createFallbackSignal<T...>(): SignalLike<T...>
	local listeners: { [(T...) -> ()]: boolean } = {}
	local signal = {} :: SignalLike<T...>

	function signal:Connect(callback: (T...) -> ()): SignalConnectionLike
		listeners[callback] = true
		local connection = {} :: SignalConnectionLike
		connection.Disconnect = function(_conn: SignalConnectionLike)
			listeners[callback] = nil
		end
		return connection
	end

	function signal:Fire(...: T...)
		local snapshot: { (T...) -> () } = {}
		for callback in pairs(listeners) do
			table.insert(snapshot, callback)
		end
		for _, callback in ipairs(snapshot) do
			if listeners[callback] then
				task.spawn(callback, ...)
			end
		end
	end

	function signal:Destroy()
		table.clear(listeners)
	end

	return signal
end

local function resolveTroveConstructor(): () -> TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return newFn :: () -> TroveLike
				end
			end
		end
	end
	return createFallbackTrove
end

local function resolveSignalConstructor(): () -> SignalLike<...unknown>
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local signalModule = packages:FindFirstChild("Signal")
		if signalModule ~= nil and signalModule:IsA("ModuleScript") then
			local ok, result = pcall(require, signalModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return newFn :: () -> SignalLike<...unknown>
				end
			end
		end
	end
	return createFallbackSignal
end

local function resolveProfileStoreModule(): ProfileStoreModuleLike?
	local serverPackages = ServerScriptService:FindFirstChild("ServerPackages")
	if serverPackages ~= nil then
		local psModule = serverPackages:FindFirstChild("ProfileStore")
		if psModule ~= nil and psModule:IsA("ModuleScript") then
			local ok, result = pcall(require, psModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).New
				if type(newFn) == "function" then
					return result :: ProfileStoreModuleLike
				end
			end
		end
	end
	return nil
end

local newTrove = resolveTroveConstructor()
local newSignal = resolveSignalConstructor()

local function isDataStoreAccessibleInStudio(): boolean
	if not RunService:IsStudio() then
		return true
	end

	local ok, err = pcall(function()
		local probeStore = DataStoreService:GetDataStore("__BloxWars_ApiProbe__")
		probeStore:GetAsync("__probe__")
	end)

	if ok then
		return true
	end

	local errText = tostring(err)
	if
		string.find(errText, "StudioAccessToApisNotAllowed", 1, true) ~= nil
		or string.find(errText, "API Services", 1, true) ~= nil
		or string.find(errText, "502", 1, true) ~= nil
	then
		return false
	end

	warn(string.format("[ProfileDataService] Sonda de DataStore retornou erro inesperado no Studio: %s", errText))
	return false
end

local function createInternalMockStore(template: PlayerProfile): ProfileStoreHandleLike
	local savedRecords: { [string]: { [string]: unknown } } = {}
	local activeLocks: { [string]: boolean } = {}

	local store = {} :: ProfileStoreHandleLike

	function store:StartSessionAsync(key: string, params: { Cancel: (() -> boolean)? }?): ProfileSessionLike?
		if params ~= nil and params.Cancel ~= nil and params.Cancel() then
			return nil
		end

		if activeLocks[key] then
			return nil
		end

		activeLocks[key] = true

		local rawData: { [string]: unknown }
		local existing = savedRecords[key]
		if existing ~= nil then
			rawData = deepCopyTable(existing)
		else
			rawData = deepCopyTable((template :: unknown) :: { [string]: unknown })
		end

		local onSessionEnd = newSignal()
		local ended = false

		local session = {} :: ProfileSessionLike
		session.Data = (rawData :: unknown) :: PlayerProfile
		session.OnSessionEnd = onSessionEnd :: SignalLike<>

		session.AddUserId = function(_session: ProfileSessionLike, _userId: number)
			-- Sem operação adicional no mock em memória.
		end

		session.Reconcile = function(targetSession: ProfileSessionLike)
			local templateMap = (template :: unknown) :: { [string]: unknown }
			local dataMap = (targetSession.Data :: unknown) :: { [string]: unknown }
			for fieldKey, fieldValue in pairs(templateMap) do
				if dataMap[fieldKey] == nil then
					if type(fieldValue) == "table" then
						dataMap[fieldKey] = deepCopyTable(fieldValue :: { [string]: unknown })
					else
						dataMap[fieldKey] = fieldValue
					end
				end
			end
		end

		session.EndSession = function(targetSession: ProfileSessionLike)
			if ended then
				return
			end
			ended = true
			savedRecords[key] = deepCopyTable((targetSession.Data :: unknown) :: { [string]: unknown })
			activeLocks[key] = nil
			onSessionEnd:Fire()
			onSessionEnd:Destroy()
		end

		return session
	end

	return store
end

local function makeProfileKey(userId: number): string
	return PROFILE_KEY_PREFIX .. tostring(userId)
end

local ProfileDataService = {}

local serviceTrove: TroveLike? = nil
local profileStoreHandle: ProfileStoreHandleLike? = nil
local isMockMode = false
local isInitialized = false
local isStarted = false
local isShuttingDown = false

local activeSessions: { [number]: ProfileSessionLike } = {}
local loadingUsers: { [number]: boolean } = {}
local playerTroves: { [number]: TroveLike } = {}

local onProfileLoadedSignal = newSignal()
local onProfileReleasedSignal = newSignal()

ProfileDataService.OnProfileLoaded = onProfileLoadedSignal :: SignalLike<Player, PlayerProfile>
ProfileDataService.OnProfileReleased = onProfileReleasedSignal :: SignalLike<Player>

function ProfileDataService.GetDefaultProfile(): PlayerProfile
	local rawCopy = deepCopyTable((DEFAULT_PROFILE_TEMPLATE :: unknown) :: { [string]: unknown })
	return (rawCopy :: unknown) :: PlayerProfile
end

function ProfileDataService.ReconcileProfile(
	data: { [string]: unknown },
	template: { [string]: unknown }
): { [string]: unknown }
	for key, templateValue in pairs(template) do
		local currentValue = data[key]
		if currentValue == nil then
			if type(templateValue) == "table" then
				data[key] = deepCopyTable(templateValue :: { [string]: unknown })
			else
				data[key] = templateValue
			end
		elseif type(currentValue) == "table" and type(templateValue) == "table" then
			ProfileDataService.ReconcileProfile(
				currentValue :: { [string]: unknown },
				templateValue :: { [string]: unknown }
			)
		end
	end

	data["SchemaVersion"] = CURRENT_SCHEMA_VERSION
	return data
end

local function releasePlayerSession(userId: number)
	local playerTrove = playerTroves[userId]
	if playerTrove ~= nil then
		playerTroves[userId] = nil
		playerTrove:Destroy()
	end

	local session = activeSessions[userId]
	if session ~= nil then
		activeSessions[userId] = nil
		session:EndSession()
	end

	loadingUsers[userId] = nil
end

local function loadPlayerProfile(player: Player)
	local userId = player.UserId
	if loadingUsers[userId] or activeSessions[userId] ~= nil then
		return
	end

	local store = profileStoreHandle
	if store == nil then
		warn("[ProfileDataService] Store não inicializado; ignorando carregamento para " .. player.Name)
		return
	end

	loadingUsers[userId] = true

	local key = makeProfileKey(userId)
	local session = store:StartSessionAsync(key, {
		Cancel = function(): boolean
			return player.Parent ~= Players or isShuttingDown
		end,
	})

	if session == nil then
		loadingUsers[userId] = nil
		if player.Parent == Players and not isShuttingDown then
			if isMockMode then
				warn(
					string.format(
						"[ProfileDataService] Sessão mock já travada ou cancelada para %s (%d).",
						player.Name,
						userId
					)
				)
			else
				player:Kick("Não foi possível carregar seu perfil com segurança. Tente novamente.")
			end
		end
		return
	end

	session:AddUserId(userId)
	session:Reconcile()
	ProfileDataService.ReconcileProfile(
		(session.Data :: unknown) :: { [string]: unknown },
		(DEFAULT_PROFILE_TEMPLATE :: unknown) :: { [string]: unknown }
	)

	if player.Parent ~= Players or isShuttingDown then
		loadingUsers[userId] = nil
		session:EndSession()
		return
	end

	local playerTrove = newTrove()
	playerTroves[userId] = playerTrove
	activeSessions[userId] = session
	loadingUsers[userId] = nil

	local endConnection = session.OnSessionEnd:Connect(function()
		local trackedTrove = playerTroves[userId]
		if trackedTrove ~= nil then
			playerTroves[userId] = nil
			trackedTrove:Destroy()
		end

		if activeSessions[userId] == session then
			activeSessions[userId] = nil
		end

		ProfileDataService.OnProfileReleased:Fire(player)

		if player.Parent == Players and not isShuttingDown and not isMockMode then
			player:Kick("Sua sessão de perfil foi encerrada por outro servidor. Reconecte para continuar.")
		end
	end)

	playerTrove:Add(function()
		endConnection:Disconnect()
	end)

	ProfileDataService.OnProfileLoaded:Fire(player, session.Data)
end

function ProfileDataService.Init()
	if isInitialized then
		return
	end

	serviceTrove = newTrove()

	local profileStoreModule = resolveProfileStoreModule()
	local apiAccessible = isDataStoreAccessibleInStudio()

	if profileStoreModule ~= nil then
		local baseStore = profileStoreModule.New(PROFILE_STORE_NAME, ProfileDataService.GetDefaultProfile())
		if apiAccessible then
			profileStoreHandle = baseStore
			isMockMode = false
		else
			profileStoreHandle = baseStore.Mock
			isMockMode = true
			warn(
				"[ProfileDataService] API Services indisponível no Studio; "
					.. "usando ProfileStore.Mock (sem persistência real)."
			)
		end
	else
		profileStoreHandle = createInternalMockStore(ProfileDataService.GetDefaultProfile())
		isMockMode = true
		warn(
			"[ProfileDataService] ProfileStore não encontrado em ServerPackages; "
				.. "usando Mock Store interno com Session Locking. Execute `wally install`."
		)
	end

	isInitialized = true
end

function ProfileDataService.Start()
	if isStarted then
		return
	end

	if not isInitialized then
		ProfileDataService.Init()
	end

	local trove = serviceTrove
	if trove == nil then
		error("[ProfileDataService] serviceTrove não inicializado.")
	end

	isStarted = true

	trove:Connect(Players.PlayerAdded, function(playerObj: unknown)
		loadPlayerProfile(playerObj :: Player)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		releasePlayerSession(player.UserId)
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(loadPlayerProfile, player)
	end

	game:BindToClose(function()
		ProfileDataService.Shutdown()
	end)
end

function ProfileDataService.Shutdown()
	if isShuttingDown then
		return
	end
	isShuttingDown = true

	local userIds: { number } = {}
	for userId in pairs(activeSessions) do
		table.insert(userIds, userId)
	end

	for _, userId in ipairs(userIds) do
		releasePlayerSession(userId)
	end

	table.clear(loadingUsers)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	isStarted = false
	isInitialized = false
end

function ProfileDataService.IsMockMode(): boolean
	return isMockMode
end

function ProfileDataService.GetProfile(player: Player): PlayerProfile?
	local session = activeSessions[player.UserId]
	if session == nil then
		return nil
	end
	return session.Data
end

function ProfileDataService.GetProfileAsync(player: Player, timeoutSeconds: number?): PlayerProfile?
	local existing = ProfileDataService.GetProfile(player)
	if existing ~= nil then
		return existing
	end

	local deadline = os.clock() + (timeoutSeconds or DEFAULT_WAIT_TIMEOUT_SECONDS)
	while os.clock() < deadline do
		if player.Parent ~= Players or isShuttingDown then
			return nil
		end
		local profile = ProfileDataService.GetProfile(player)
		if profile ~= nil then
			return profile
		end
		task.wait(0.1)
	end

	return nil
end

function ProfileDataService.UpdateProfile(player: Player, mutator: (profile: PlayerProfile) -> ()): boolean
	local profile = ProfileDataService.GetProfile(player)
	if profile == nil then
		return false
	end
	mutator(profile)
	return true
end

function ProfileDataService.RunSelfTest(): (boolean, string)
	-- 1. Valida template default e as 4 classes / armas piloto
	local defaultProfile = ProfileDataService.GetDefaultProfile()
	if defaultProfile.SchemaVersion ~= CURRENT_SCHEMA_VERSION then
		return false, "SchemaVersion padrão inválida."
	end
	if defaultProfile.Loadouts.Assault.PrimaryWeaponId ~= "MP-5A" then
		return false, "Arma inicial de Assault esperada: MP-5A."
	end
	if defaultProfile.Loadouts.Engineer.PrimaryWeaponId ~= "M4A1" then
		return false, "Arma inicial de Engineer esperada: M4A1."
	end
	if defaultProfile.Loadouts.Support.PrimaryWeaponId ~= "M249 SAW" then
		return false, "Arma inicial de Support esperada: M249 SAW."
	end
	if defaultProfile.Loadouts.Recon.PrimaryWeaponId ~= "M40A5" then
		return false, "Arma inicial de Recon esperada: M40A5."
	end
	if #defaultProfile.ScorestreakSlots ~= 3 then
		return false, "ScorestreakSlots deve conter exatamente 3 slots."
	end

	-- 2. Valida reconciliação recursiva preservando valores existentes
	local partialData: { [string]: unknown } = {
		SchemaVersion = 0,
		SoldierLevel = 7,
		Stats = {
			TotalKills = 42,
		},
	}
	local reconciled =
		ProfileDataService.ReconcileProfile(partialData, (DEFAULT_PROFILE_TEMPLATE :: unknown) :: { [string]: unknown })
	local reconciledStats = reconciled["Stats"] :: { [string]: unknown }
	if reconciled["SchemaVersion"] ~= CURRENT_SCHEMA_VERSION then
		return false, "ReconcileProfile não atualizou SchemaVersion."
	end
	if reconciled["SoldierLevel"] ~= 7 then
		return false, "ReconcileProfile sobrescreveu SoldierLevel existente."
	end
	if reconciledStats["TotalKills"] ~= 42 then
		return false, "ReconcileProfile sobrescreveu Stats.TotalKills existente."
	end
	if reconciledStats["Revives"] ~= 0 then
		return false, "ReconcileProfile não preencheu Stats.Revives ausente."
	end
	if reconciled["Classes"] == nil or reconciled["Loadouts"] == nil then
		return false, "ReconcileProfile não preencheu tabelas Classes/Loadouts."
	end

	-- 3. Valida session locking, persistência mock e liberação limpa
	local mockStore = createInternalMockStore(ProfileDataService.GetDefaultProfile())
	local testKey = makeProfileKey(999999001)
	local sessionA = mockStore:StartSessionAsync(testKey, nil)
	if sessionA == nil then
		return false, "Falha ao abrir primeira sessão mock."
	end
	local sessionDuplicate = mockStore:StartSessionAsync(testKey, nil)
	if sessionDuplicate ~= nil then
		sessionA:EndSession()
		return false, "Session Locking falhou: sessão duplicada foi concedida."
	end

	sessionA.Data.SoldierXP = 250
	sessionA:EndSession()

	local sessionB = mockStore:StartSessionAsync(testKey, nil)
	if sessionB == nil then
		return false, "Falha ao readquirir sessão após EndSession."
	end
	local persistedXP = sessionB.Data.SoldierXP
	sessionB:EndSession()

	if persistedXP ~= 250 then
		return false,
			string.format("Mock não preservou SoldierXP após EndSession (esperado 250, obtido %d).", persistedXP)
	end

	return true, "Self-test concluído: template, reconciliação e session locking validados."
end

return table.freeze(ProfileDataService)
