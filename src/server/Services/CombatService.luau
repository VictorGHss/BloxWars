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

type ActiveShotRecord = {
	ShooterUserId: number,
	WeaponId: string,
	Origin: Vector3,
	Direction: Vector3,
	ServerTime: number,
	MaxRange: number,
	IsSuppressed: boolean,
	Consumed: boolean,
}

local SHOT_TTL_SECONDS = 2.5
local HIT_CLAIM_MAX_AGE_SECONDS = 0.45
local MAX_ORIGIN_DISTANCE_STUDS = 8
local MAX_HIT_PART_OFFSET_STUDS = 6
local RPM_TOLERANCE_FACTOR = 0.86
local SUPPRESSION_RADIUS_STUDS = 5.0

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

local serviceTrove: TroveLike? = nil
local combatFireRemote: RemoteEvent? = nil
local combatHitClaimRemote: RemoteEvent? = nil
local suppressionPingRemote: UnreliableRemoteEvent? = nil
local movementStateSyncRemote: UnreliableRemoteEvent? = nil

local activeShots: { [string]: ActiveShotRecord } = {}
local lastFireTimeByUser: { [number]: number } = {}
local lastCombatTimeByUser: { [number]: number } = {}
local lastMoveStateByUser: { [number]: string } = {}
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
	local shotRecord: ActiveShotRecord = {
		ShooterUserId = player.UserId,
		WeaponId = weaponId,
		Origin = origin,
		Direction = unitDir,
		ServerTime = now,
		MaxRange = maxRange,
		IsSuppressed = loadoutState.ComputedStats.IsSuppressed,
		Consumed = false,
	}
	activeShots[shotId] = shotRecord
	pruneExpiredShots(now)

	local params = RaycastUtil.CreateParams({ character }, Enum.RaycastFilterType.Exclude, true, nil)
	local hitResult = RaycastUtil.CastFiltered(origin, unitDir * maxRange, params)
	local endPosition = if hitResult ~= nil then hitResult.Position else (origin + unitDir * maxRange)

	local fireRemote = combatFireRemote
	if fireRemote ~= nil then
		fireRemote:FireAllClients({
			shooterUserId = player.UserId,
			weaponId = weaponId,
			origin = origin,
			endPosition = endPosition,
			isSuppressed = shotRecord.IsSuppressed,
		})
	end

	if weapon.IsSuppressionWeapon then
		emitSuppressionPings(player, origin, endPosition)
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

	local now = os.clock()
	if now - shot.ServerTime > HIT_CLAIM_MAX_AGE_SECONDS then
		activeShots[shotId] = nil
		return
	end

	local weapon = WeaponsConfig.Get(shot.WeaponId)
	if weapon == nil then
		activeShots[shotId] = nil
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

	local distance = (hitPosition - shot.Origin).Magnitude
	if distance > shot.MaxRange + 5 then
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

	shot.Consumed = true
	activeShots[shotId] = nil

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
	if type(stateEnum) == "string" and #stateEnum <= 32 then
		lastMoveStateByUser[player.UserId] = stateEnum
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

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	isStarted = false
	isInitialized = false
end

return table.freeze(CombatService)
