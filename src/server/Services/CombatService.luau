--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local Constants = require(Config:WaitForChild("Constants"))
local WeaponsConfig = require(Config:WaitForChild("WeaponsConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))
local LoadoutPlusService = require(script.Parent:WaitForChild("LoadoutPlusService"))

type WeaponStats = WeaponsConfig.WeaponStats
type DamageFalloffPoint = WeaponsConfig.DamageFalloffPoint

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type SignalConnectionLike = {
	Connected: boolean,
	Disconnect: (self: SignalConnectionLike) -> (),
}

export type SignalLike<A, B, C, D, E> = {
	Connect: (self: SignalLike<A, B, C, D, E>, callback: (A, B, C, D, E) -> ()) -> SignalConnectionLike,
	Fire: (self: SignalLike<A, B, C, D, E>, a: A, b: B, c: C, d: D, e: E) -> (),
	Destroy: (self: SignalLike<A, B, C, D, E>) -> (),
}

type CanonicalShotSignal = SignalLike<Player, Vector3, Vector3, BasePart?, string>

type ActiveShotRecord = {
	ShooterUserId: number,
	WeaponId: string,
	Origin: Vector3,
	Direction: Vector3,
	ServerTime: number,
	MaxRange: number,
	IsSuppressed: boolean,
	Consumed: boolean,
	CanonicalHitPart: BasePart?,
	CanonicalHitPos: Vector3,
	CanonicalTargetPlayer: Player?,
	CanonicalDistance: number,
}

type MovementCacheEntry = {
	lastPos: Vector3,
	lastTime: number,
	maxSpeedForMode: number,
	suspiciousCount: number,
}

local SHOT_TTL_SECONDS = 2.5
local HIT_CLAIM_MAX_AGE_SECONDS = 0.45
local MAX_ORIGIN_DISTANCE_STUDS = 8
local MAX_HIT_PART_OFFSET_STUDS = 6
local MAX_CANONICAL_RAY_DEVIATION_STUDS = 6.5
local MAX_CANONICAL_LAG_TOLERANCE_STUDS = 6.5
local RPM_TOLERANCE_FACTOR = 0.86
local SUPPRESSION_RADIUS_STUDS = 5.0

local DEFAULT_MAX_MOVE_SPEED = 26
local MOVE_SPEED_NETWORK_MARGIN = 1.5
local MOVE_MIN_DT_SECONDS = 0.05
local MAX_TELEPORT_GRACE_STUDS = 8

local MAX_SPEED_BY_MODE: { [string]: number } = {
	Idle = 26,
	Walk = 28,
	Crouch = 22,
	Prone = 18,
	Sprint = 40,
	TacticalSprint = 44,
	Slide = 52,
	Dive = 52,
	Vault = 44,
	Swim = 30,
	ZipHook = 86,
	Grapple = 86,
	Zipline = 86,
	Wingsuit = 86,
	Parachute = 65,
	Vehicle = 140,
}

local function createFallbackTrove(): TroveLike
	local connections: { RBXScriptConnection } = {}
	local cleanups: { () -> () } = {}
	local trove = {} :: TroveLike

	function trove:Connect(signal: RBXScriptSignal, callback: (...unknown) -> ()): RBXScriptConnection
		local conn = signal:Connect(callback)
		table.insert(connections, conn)
		return conn
	end

	function trove:Add<T>(object: T, _cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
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
			cleanups[index]()
		end
		table.clear(cleanups)
	end

	return trove
end

local function newTrove(): TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return (newFn :: () -> TroveLike)()
				end
			end
		end
	end
	return createFallbackTrove()
end

local function createFallbackCanonicalShotSignal(): CanonicalShotSignal
	local listeners: { (Player, Vector3, Vector3, BasePart?, string) -> () } = {}
	local signal = {} :: CanonicalShotSignal

	function signal:Connect(callback: (Player, Vector3, Vector3, BasePart?, string) -> ()): SignalConnectionLike
		table.insert(listeners, callback)
		local connection = {
			Connected = true,
		} :: SignalConnectionLike

		connection.Disconnect = function(conn: SignalConnectionLike)
			if not conn.Connected then
				return
			end
			conn.Connected = false
			local idx = table.find(listeners, callback)
			if idx ~= nil then
				table.remove(listeners, idx)
			end
		end

		return connection
	end

	function signal:Fire(shooter: Player, origin: Vector3, hitPos: Vector3, hitPart: BasePart?, weaponId: string)
		local snapshot = table.clone(listeners)
		for _, callback in ipairs(snapshot) do
			task.spawn(callback, shooter, origin, hitPos, hitPart, weaponId)
		end
	end

	function signal:Destroy()
		table.clear(listeners)
	end

	return signal
end

local function newCanonicalShotSignal(): CanonicalShotSignal
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local signalModule = packages:FindFirstChild("Signal")
		if signalModule ~= nil and signalModule:IsA("ModuleScript") then
			local ok, result = pcall(require, signalModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return (newFn :: () -> CanonicalShotSignal)()
				end
			end
		end
	end
	return createFallbackCanonicalShotSignal()
end

local function getMaxSpeedForMode(stateEnum: string): number
	return MAX_SPEED_BY_MODE[stateEnum] or DEFAULT_MAX_MOVE_SPEED
end

local function evaluateFalloffDamage(curve: { DamageFalloffPoint }, fallbackDamage: number, distance: number): number
	local count = #curve
	if count == 0 then
		return fallbackDamage
	end
	if distance <= curve[1].Distance then
		return curve[1].Damage
	end
	if distance >= curve[count].Distance then
		return curve[count].Damage
	end

	for index = 1, count - 1 do
		local a = curve[index]
		local b = curve[index + 1]
		if distance >= a.Distance and distance <= b.Distance then
			local span = b.Distance - a.Distance
			if span <= 0.001 then
				return b.Damage
			end
			local alpha = (distance - a.Distance) / span
			return a.Damage + (b.Damage - a.Damage) * alpha
		end
	end

	return curve[count].Damage
end

local function pointToSegmentDistance(point: Vector3, segStart: Vector3, segEnd: Vector3): number
	local segment = segEnd - segStart
	local lenSq = segment:Dot(segment)
	if lenSq <= 0.0001 then
		return (point - segStart).Magnitude
	end
	local t = math.clamp((point - segStart):Dot(segment) / lenSq, 0, 1)
	local closest = segStart + segment * t
	return (point - closest).Magnitude
end

local function isLimbPartName(partName: string): boolean
	return string.find(partName, "Arm", 1, true) ~= nil
		or string.find(partName, "Leg", 1, true) ~= nil
		or string.find(partName, "Hand", 1, true) ~= nil
		or string.find(partName, "Foot", 1, true) ~= nil
end

local function getCharacterRoot(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or rootPart == nil or not rootPart:IsA("BasePart") then
		return character, humanoid, nil
	end
	return character, humanoid, rootPart
end

local function isFriendly(shooter: Player, target: Player): boolean
	if shooter.Team ~= nil and target.Team ~= nil and shooter.Team == target.Team then
		return true
	end
	return false
end

local CombatService = {}
CombatService.OnCanonicalShot = newCanonicalShotSignal()

local serviceTrove: TroveLike? = nil
local combatFireRemote: RemoteEvent? = nil
local combatHitClaimRemote: RemoteEvent? = nil
local suppressionPingRemote: UnreliableRemoteEvent? = nil
local movementStateSyncRemote: UnreliableRemoteEvent? = nil

local activeShots: { [string]: ActiveShotRecord } = {}
local lastFireTimeByUser: { [number]: number } = {}
local lastCombatTimeByUser: { [number]: number } = {}
local lastMoveStateByUser: { [number]: string } = {}
local movementCacheByUser: { [number]: MovementCacheEntry } = {}
local lastCleanupTime = 0
local isInitialized = false
local isStarted = false

local function pruneExpiredShots(now: number)
	if now - lastCleanupTime < 1.0 then
		return
	end
	lastCleanupTime = now
	for shotId, shot in pairs(activeShots) do
		if now - shot.ServerTime > SHOT_TTL_SECONDS then
			activeShots[shotId] = nil
		end
	end
end

local function configureCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 5)
	if humanoid ~= nil and humanoid:IsA("Humanoid") then
		humanoid.MaxHealth = Constants.PLAYER_MAX_HP
		humanoid.Health = Constants.PLAYER_MAX_HP
	end
end

local function emitSuppressionPings(shooter: Player, origin: Vector3, endPosition: Vector3)
	local remote = suppressionPingRemote
	if remote == nil then
		return
	end

	for _, target in ipairs(Players:GetPlayers()) do
		if target == shooter or isFriendly(shooter, target) then
			continue
		end
		local character, humanoid = getCharacterRoot(target)
		if character == nil or humanoid == nil or humanoid.Health <= 0 then
			continue
		end
		local head = character:FindFirstChild("Head")
		if head == nil or not head:IsA("BasePart") then
			continue
		end

		local dist = pointToSegmentDistance(head.Position, origin, endPosition)
		if dist <= SUPPRESSION_RADIUS_STUDS then
			local intensity = math.clamp(1 - (dist / SUPPRESSION_RADIUS_STUDS), 0.25, 1.0)
			remote:FireClient(target, {
				intensity = intensity,
				sourcePos = origin,
			})
		end
	end
end

local function resolveTargetFromPart(hitPart: BasePart): (Player?, Model?, Humanoid?)
	local model = hitPart:FindFirstAncestorOfClass("Model")
	if model == nil then
		return nil, nil, nil
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil, nil, nil
	end
	local targetPlayer = Players:GetPlayerFromCharacter(model)
	return targetPlayer, model, humanoid
end

local function handleCombatFire(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local weaponId = payload["weaponId"]
	local origin = payload["origin"]
	local direction = payload["direction"]
	local shotId = payload["shotId"]

	if
		type(weaponId) ~= "string"
		or typeof(origin) ~= "Vector3"
		or typeof(direction) ~= "Vector3"
		or type(shotId) ~= "string"
		or #shotId == 0
		or #shotId > 64
	then
		return
	end

	if direction.Magnitude <= 0.001 then
		return
	end

	local character, humanoid, rootPart = getCharacterRoot(player)
	if character == nil or humanoid == nil or rootPart == nil or humanoid.Health <= 0 then
		return
	end

	local canFire, _reason = LoadoutPlusService.CanFire(player)
	if not canFire then
		return
	end

	local loadoutState = LoadoutPlusService.GetState(player)
	if loadoutState == nil or loadoutState.WeaponId ~= weaponId then
		return
	end

	local weapon = WeaponsConfig.Get(weaponId)
	if weapon == nil then
		return
	end

	local now = os.clock()
	local minInterval = (60 / weapon.RPM) * RPM_TOLERANCE_FACTOR
	local lastFire = lastFireTimeByUser[player.UserId]
	if lastFire ~= nil and (now - lastFire) < minInterval then
		return
	end

	if (origin - rootPart.Position).Magnitude > MAX_ORIGIN_DISTANCE_STUDS then
		return
	end

	if not LoadoutPlusService.ConsumeAmmo(player) then
		return
	end

	lastFireTimeByUser[player.UserId] = now
	lastCombatTimeByUser[player.UserId] = now

	local unitDir = direction.Unit
	local maxRange = loadoutState.ComputedStats.FinalMaxRange
	local params = RaycastUtil.CreateParams({ character }, Enum.RaycastFilterType.Exclude, true, nil)
	local hitResult = RaycastUtil.CastFiltered(origin, unitDir * maxRange, params)

	local canonicalHitPart: BasePart? = nil
	local canonicalHitPos = origin + unitDir * maxRange
	local canonicalTargetPlayer: Player? = nil
	if hitResult ~= nil then
		canonicalHitPos = hitResult.Position
		if hitResult.Instance ~= nil and hitResult.Instance:IsA("BasePart") then
			canonicalHitPart = hitResult.Instance
			local resolvedPlayer = resolveTargetFromPart(hitResult.Instance)
			if resolvedPlayer ~= nil and resolvedPlayer ~= player and not isFriendly(player, resolvedPlayer) then
				canonicalTargetPlayer = resolvedPlayer
			end
		end
	end
	local canonicalDistance = (canonicalHitPos - origin).Magnitude

	local shotRecord: ActiveShotRecord = {
		ShooterUserId = player.UserId,
		WeaponId = weaponId,
		Origin = origin,
		Direction = unitDir,
		ServerTime = now,
		MaxRange = maxRange,
		IsSuppressed = loadoutState.ComputedStats.IsSuppressed,
		Consumed = false,
		CanonicalHitPart = canonicalHitPart,
		CanonicalHitPos = canonicalHitPos,
		CanonicalTargetPlayer = canonicalTargetPlayer,
		CanonicalDistance = canonicalDistance,
	}
	activeShots[shotId] = shotRecord
	pruneExpiredShots(now)

	CombatService.OnCanonicalShot:Fire(player, origin, canonicalHitPos, canonicalHitPart, weaponId)

	local fireRemote = combatFireRemote
	if fireRemote ~= nil then
		fireRemote:FireAllClients({
			shooterUserId = player.UserId,
			weaponId = weaponId,
			origin = origin,
			endPosition = canonicalHitPos,
			isSuppressed = shotRecord.IsSuppressed,
		})
	end

	if weapon.IsSuppressionWeapon then
		emitSuppressionPings(player, origin, canonicalHitPos)
	end
end

local function computeFinalDamage(weapon: WeaponStats, hitPart: BasePart, distance: number): (number, boolean)
	local baseDamage = evaluateFalloffDamage(weapon.FalloffCurve, weapon.BaseDamage, distance)
	if hitPart.Name == "Head" then
		local headshotDamage = baseDamage * weapon.HeadshotMultiplier
		if weapon.Category == "Sniper" then
			return math.max(headshotDamage, Constants.PLAYER_MAX_HP), true
		end
		return headshotDamage, true
	end

	if isLimbPartName(hitPart.Name) then
		return baseDamage * weapon.LimbMultiplier, false
	end

	return baseDamage, false
end

local function handleHitClaim(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local shotId = payload["shotId"]
	local hitPart = payload["hitPart"]
	local hitPosition = payload["hitPosition"]

	if
		type(shotId) ~= "string"
		or typeof(hitPart) ~= "Instance"
		or not (hitPart :: Instance):IsA("BasePart")
		or typeof(hitPosition) ~= "Vector3"
	then
		return
	end

	local shot = activeShots[shotId]
	if shot == nil or shot.Consumed or shot.ShooterUserId ~= player.UserId then
		return
	end

	shot.Consumed = true
	activeShots[shotId] = nil

	local now = os.clock()
	if now - shot.ServerTime > HIT_CLAIM_MAX_AGE_SECONDS then
		return
	end

	local weapon = WeaponsConfig.Get(shot.WeaponId)
	if weapon == nil then
		return
	end

	local basePart = hitPart :: BasePart
	local targetPlayer, targetModel, targetHumanoid = resolveTargetFromPart(basePart)
	if targetModel == nil or targetHumanoid == nil then
		return
	end
	if targetPlayer == player then
		return
	end
	if targetPlayer ~= nil and isFriendly(player, targetPlayer) then
		return
	end

	if shot.CanonicalTargetPlayer ~= nil then
		if targetPlayer ~= shot.CanonicalTargetPlayer then
			return
		end
	else
		local rayDeviation = pointToSegmentDistance(hitPosition, shot.Origin, shot.CanonicalHitPos)
		if rayDeviation > MAX_CANONICAL_RAY_DEVIATION_STUDS then
			return
		end
	end

	local distance = (hitPosition - shot.Origin).Magnitude
	if distance > shot.MaxRange + 5 then
		return
	end
	if shot.CanonicalTargetPlayer == nil and distance > shot.CanonicalDistance + MAX_CANONICAL_LAG_TOLERANCE_STUDS then
		return
	end
	if (hitPosition - basePart.Position).Magnitude > (basePart.Size.Magnitude * 0.5 + MAX_HIT_PART_OFFSET_STUDS) then
		return
	end

	local shooterCharacter = player.Character
	local ignoreList: { Instance } = {}
	if shooterCharacter ~= nil then
		table.insert(ignoreList, shooterCharacter)
	end
	if not RaycastUtil.HasLineOfSight(shot.Origin, hitPosition, ignoreList, targetModel) then
		return
	end

	local damage, isHeadshot = computeFinalDamage(weapon, basePart, distance)
	local healthBefore = targetHumanoid.Health
	targetHumanoid:TakeDamage(damage)
	local isKill = healthBefore > 0 and targetHumanoid.Health <= 0

	if targetPlayer ~= nil then
		lastCombatTimeByUser[targetPlayer.UserId] = now
	end

	local hitRemote = combatHitClaimRemote
	if hitRemote ~= nil then
		local victimName = if targetPlayer ~= nil then targetPlayer.Name else targetModel.Name
		hitRemote:FireClient(player, {
			kind = "HitConfirm",
			damage = math.round(damage),
			isHeadshot = isHeadshot,
			isKill = isKill,
			targetName = victimName,
		})

		if isKill then
			hitRemote:FireAllClients({
				kind = "KillFeed",
				killerName = player.Name,
				victimName = victimName,
				weaponId = weapon.Id,
				isHeadshot = isHeadshot,
			})
		end
	end
end

local function handleMovementStateSync(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local stateEnum = payload["stateEnum"]
	if type(stateEnum) ~= "string" or #stateEnum == 0 or #stateEnum > 32 then
		return
	end

	local _, humanoid, rootPart = getCharacterRoot(player)
	if humanoid == nil or rootPart == nil or humanoid.Health <= 0 then
		return
	end

	local now = os.clock()
	local currentPos = rootPart.Position
	local modeMaxSpeed = getMaxSpeedForMode(stateEnum)
	local cache = movementCacheByUser[player.UserId]

	if cache ~= nil then
		local dt = now - cache.lastTime
		if dt >= MOVE_MIN_DT_SECONDS then
			local displacement = (currentPos - cache.lastPos).Magnitude
			local effectiveMaxSpeed = math.max(cache.maxSpeedForMode, modeMaxSpeed) * MOVE_SPEED_NETWORK_MARGIN
			local maxAllowedDistance = effectiveMaxSpeed * dt + MAX_TELEPORT_GRACE_STUDS

			cache.lastPos = currentPos
			cache.lastTime = now
			cache.maxSpeedForMode = modeMaxSpeed

			if displacement > maxAllowedDistance then
				cache.suspiciousCount += 1
				return
			end
		else
			cache.maxSpeedForMode = math.max(cache.maxSpeedForMode, modeMaxSpeed)
		end
	else
		movementCacheByUser[player.UserId] = {
			lastPos = currentPos,
			lastTime = now,
			maxSpeedForMode = modeMaxSpeed,
			suspiciousCount = 0,
		}
	end

	lastMoveStateByUser[player.UserId] = stateEnum

	local rawLookPitch = payload["lookPitch"]
	local safeLookPitch = 0
	if type(rawLookPitch) == "number" and rawLookPitch == rawLookPitch and math.abs(rawLookPitch) < math.huge then
		safeLookPitch = math.clamp(rawLookPitch, -1.6, 1.6)
	end

	local rawStaminaRatio = payload["staminaRatio"]
	local safeStaminaRatio = 1
	if
		type(rawStaminaRatio) == "number"
		and rawStaminaRatio == rawStaminaRatio
		and math.abs(rawStaminaRatio) < math.huge
	then
		safeStaminaRatio = math.clamp(rawStaminaRatio, 0, 1)
	end

	local rawPosture = payload["posture"]
	local safePosture: string? = nil
	if type(rawPosture) == "string" and #rawPosture > 0 and #rawPosture <= 24 then
		safePosture = rawPosture
	end

	local moveSyncRemote = movementStateSyncRemote
	if moveSyncRemote ~= nil then
		local broadcastPayload: Remotes.MovementStateSyncPayload = {
			userId = player.UserId,
			stateEnum = stateEnum,
			staminaRatio = safeStaminaRatio,
			lookPitch = safeLookPitch,
			posture = safePosture,
		}
		for _, otherPlayer in ipairs(Players:GetPlayers()) do
			if otherPlayer ~= player then
				moveSyncRemote:FireClient(otherPlayer, broadcastPayload)
			end
		end
	end
end

local function stepHealthRegen(dt: number)
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		local _, humanoid = getCharacterRoot(player)
		if humanoid == nil or humanoid.Health <= 0 or humanoid.Health >= humanoid.MaxHealth then
			continue
		end

		local lastCombat = lastCombatTimeByUser[player.UserId] or 0
		if now - lastCombat >= Constants.HEALTH_REGEN_DELAY_SECONDS then
			humanoid.Health =
				math.min(humanoid.MaxHealth, humanoid.Health + (Constants.HEALTH_REGEN_RATE_PER_SECOND * dt))
		end
	end
end

function CombatService.Init()
	if isInitialized then
		return
	end

	serviceTrove = newTrove()
	combatFireRemote = Remotes.GetRemoteEvent("Combat_Fire")
	combatHitClaimRemote = Remotes.GetRemoteEvent("Combat_HitClaim")
	suppressionPingRemote = Remotes.GetUnreliableRemoteEvent("Combat_SuppressionPing")
	movementStateSyncRemote = Remotes.GetUnreliableRemoteEvent("Movement_StateSync")
	isInitialized = true
end

function CombatService.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		CombatService.Init()
	end

	local trove = serviceTrove
	local fireRemote = combatFireRemote
	local hitRemote = combatHitClaimRemote
	local moveRemote = movementStateSyncRemote
	if trove == nil or fireRemote == nil or hitRemote == nil or moveRemote == nil then
		error("[CombatService] Serviço não inicializado corretamente.")
	end

	isStarted = true

	trove:Connect(fireRemote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleCombatFire(playerObj :: Player, rawPayload)
		end
	end)

	trove:Connect(hitRemote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleHitClaim(playerObj :: Player, rawPayload)
		end
	end)

	trove:Connect(moveRemote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleMovementStateSync(playerObj :: Player, rawPayload)
		end
	end)

	local function bindPlayer(player: Player)
		trove:Connect(player.CharacterAdded, function(characterObj: unknown)
			movementCacheByUser[player.UserId] = nil
			if typeof(characterObj) == "Instance" and (characterObj :: Instance):IsA("Model") then
				configureCharacter(characterObj :: Model)
			end
		end)
		if player.Character ~= nil then
			configureCharacter(player.Character)
		end
	end

	trove:Connect(Players.PlayerAdded, function(playerObj: unknown)
		bindPlayer(playerObj :: Player)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		lastFireTimeByUser[player.UserId] = nil
		lastCombatTimeByUser[player.UserId] = nil
		lastMoveStateByUser[player.UserId] = nil
		movementCacheByUser[player.UserId] = nil
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end

	local regenAccum = 0
	trove:Connect(RunService.Heartbeat, function(dtObj: unknown)
		local dt = dtObj :: number
		regenAccum += dt
		if regenAccum >= 0.2 then
			stepHealthRegen(regenAccum)
			regenAccum = 0
		end
	end)
end

function CombatService.Shutdown()
	table.clear(activeShots)
	table.clear(lastFireTimeByUser)
	table.clear(lastCombatTimeByUser)
	table.clear(lastMoveStateByUser)
	table.clear(movementCacheByUser)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	isStarted = false
	isInitialized = false
end

return table.freeze(CombatService)
