--!strict

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local Constants = require(Config:WaitForChild("Constants"))
local ScorestreaksConfig = require(Config:WaitForChild("ScorestreaksConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local RaycastUtil = require(Util:WaitForChild("RaycastUtil"))

type ScorestreakConfig = ScorestreaksConfig.ScorestreakConfig

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type DestructionServiceLike = {
	ApplyExplosion: ((
		origin: Vector3,
		radius: number,
		damage: number,
		attacker: Player?,
		sourceType: string?
	) -> ())?,
	ApplyAuthoritativeDamage: ((
		targetPart: BasePart,
		damage: number,
		toolType: string,
		attacker: Player?,
		impactPos: Vector3
	) -> boolean)?,
}

type ActiveStreakEntry = {
	StreakId: string,
	OwnerUserId: number,
	TeamName: string,
	ExpiresAt: number,
	Instance: Instance?,
}

local DEFAULT_EQUIPPED_SLOTS: { string } = { "UAV", "PrecisionAirstrike", "AttackHelicopter" }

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
		elseif typeof(object) == "Instance" then
			table.insert(cleanups, function()
				(object :: Instance):Destroy()
			end)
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

local function resolveDestructionService(): DestructionServiceLike?
	local servicesFolder = script.Parent
	local mod = servicesFolder:FindFirstChild("DestructionService")
	if mod ~= nil and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then
			local tbl = result :: { [string]: unknown }
			local hasExplosion = type(tbl.ApplyExplosion) == "function"
			local hasAuthoritative = type(tbl.ApplyAuthoritativeDamage) == "function"
			if hasExplosion or hasAuthoritative then
				return result :: DestructionServiceLike
			end
		end
	end
	return nil
end

local function getTeamName(player: Player): string
	if player.Team ~= nil then
		return player.Team.Name
	end
	return "Neutral"
end

local function createMarkerPart(position: Vector3, color: Color3, size: Vector3, lifetime: number): Part
	local part = Instance.new("Part")
	part.Name = "ScorestreakFX"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = 0.25
	part.Size = size
	part.Position = position
	part.Parent = Workspace
	Debris:AddItem(part, lifetime)
	return part
end

local ScorestreakService = {}

local serviceTrove: TroveLike? = nil
local activateRemote: RemoteEvent? = nil
local streakScores: { [number]: number } = {}
local equippedSlotsByUser: { [number]: { string } } = {}
local cooldownsByUserAndId: { [string]: number } = {}
local activeEntries: { ActiveStreakEntry } = {}
local isInitialized = false
local isStarted = false

local function broadcastAlert(streakId: string, displayName: string, ownerName: string, teamName: string, pos: Vector3)
	local remote = activateRemote
	if remote ~= nil then
		remote:FireAllClients({
			kind = "Alert",
			streakId = streakId,
			displayName = displayName,
			ownerName = ownerName,
			teamName = teamName,
			targetPos = pos,
		})
	end
end

local function countActive(streakId: string, teamName: string?): number
	local now = os.clock()
	local count = 0
	for index = #activeEntries, 1, -1 do
		local entry = activeEntries[index]
		if now >= entry.ExpiresAt then
			if entry.Instance ~= nil and entry.Instance.Parent ~= nil then
				entry.Instance:Destroy()
			end
			table.remove(activeEntries, index)
		elseif entry.StreakId == streakId then
			if teamName == nil or entry.TeamName == teamName then
				count += 1
			end
		end
	end
	return count
end

local function applyExplosionDamage(
	owner: Player,
	center: Vector3,
	radius: number,
	maxDamage: number,
	canDamageColumns: boolean
)
	createMarkerPart(center, Color3.fromRGB(255, 140, 50), Vector3.new(radius * 0.7, radius * 0.7, radius * 0.7), 0.35)

	local ownerTeam = getTeamName(owner)
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= owner and getTeamName(player) == ownerTeam then
			continue
		end
		local character = player.Character
		if character == nil then
			continue
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local root = character:FindFirstChild("HumanoidRootPart")
		if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
			continue
		end
		local dist = (root.Position - center).Magnitude
		if dist <= radius then
			local falloff = 1 - (dist / radius) * 0.65
			humanoid:TakeDamage(maxDamage * falloff)
		end
	end

	local destruction = resolveDestructionService()
	if destruction ~= nil then
		if destruction.ApplyExplosion ~= nil then
			destruction.ApplyExplosion(center, radius, maxDamage * 1.4, owner, "Scorestreak")
		elseif destruction.ApplyAuthoritativeDamage ~= nil then
			local overlap = OverlapParams.new()
			overlap.FilterType = Enum.RaycastFilterType.Include
			local includeList: { Instance } = {}
			local houses = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleHouses)
			local buildings = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.DestructibleBuildings)
			if houses ~= nil then
				table.insert(includeList, houses)
			end
			if buildings ~= nil then
				table.insert(includeList, buildings)
			end
			if #includeList > 0 then
				overlap.FilterDescendantsInstances = includeList
				local parts = Workspace:GetPartBoundsInRadius(center, radius, overlap)
				for _, part in ipairs(parts) do
					if not canDamageColumns and part:HasTag(Constants.TAGS.StructuralColumn) then
						continue
					end
					destruction.ApplyAuthoritativeDamage(part, maxDamage * 1.4, "Explosive", owner, center)
				end
			end
		end
	end
end

local function executeStreak(owner: Player, config: ScorestreakConfig, targetPos: Vector3, targetDir: Vector3?)
	local teamName = getTeamName(owner)
	local expiresAt = os.clock() + config.DurationSeconds
	local entry: ActiveStreakEntry = {
		StreakId = config.Id,
		OwnerUserId = owner.UserId,
		TeamName = teamName,
		ExpiresAt = expiresAt,
		Instance = nil,
	}
	table.insert(activeEntries, entry)
	broadcastAlert(config.Id, config.DisplayName, owner.Name, teamName, targetPos)

	if config.Id == "UAV" then
		Workspace:SetAttribute("UAVActive_" .. teamName, true)
		local drone = createMarkerPart(
			targetPos + Vector3.new(0, 110, 0),
			Color3.fromRGB(90, 220, 255),
			Vector3.new(6, 2, 6),
			config.DurationSeconds
		)
		entry.Instance = drone
		task.delay(config.DurationSeconds, function()
			if countActive("UAV", teamName) == 0 then
				Workspace:SetAttribute("UAVActive_" .. teamName, false)
			end
		end)
	elseif config.Id == "CounterUAV" then
		Workspace:SetAttribute("CounterUAVActive_" .. teamName, true)
		local jammer = createMarkerPart(
			targetPos + Vector3.new(0, 100, 0),
			Color3.fromRGB(255, 95, 190),
			Vector3.new(6, 2, 6),
			config.DurationSeconds
		)
		entry.Instance = jammer
		task.delay(config.DurationSeconds, function()
			if countActive("CounterUAV", teamName) == 0 then
				Workspace:SetAttribute("CounterUAVActive_" .. teamName, false)
			end
		end)
	elseif config.Id == "FPVDrone" then
		local startPos = targetPos + Vector3.new(0, 45, -30)
		local drone = createMarkerPart(startPos, Color3.fromRGB(255, 190, 70), Vector3.new(2.5, 1.2, 2.5), 2.5)
		entry.Instance = drone
		task.delay(1.2, function()
			applyExplosionDamage(owner, targetPos, 24, 140, false)
			entry.ExpiresAt = os.clock()
		end)
	elseif config.Id == "PrecisionAirstrike" then
		local runDir = if targetDir ~= nil and targetDir.Magnitude > 0.1
			then Vector3.new(targetDir.X, 0, targetDir.Z).Unit
			else Vector3.new(1, 0, 0)
		task.delay(2.0, function()
			for i = -2, 2 do
				local strikePos = targetPos + runDir * (i * 18)
				applyExplosionDamage(owner, strikePos, 26, 180, config.CanDamageStructuralColumns)
				task.wait(0.25)
			end
		end)
	elseif config.Id == "CruiseMissile" then
		local warnMarker = createMarkerPart(
			targetPos + Vector3.new(0, 2, 0),
			Color3.fromRGB(255, 50, 50),
			Vector3.new(30, 0.5, 30),
			2.2
		)
		entry.Instance = warnMarker
		task.delay(2.2, function()
			applyExplosionDamage(owner, targetPos, 40, 260, config.CanDamageStructuralColumns)
		end)
	elseif config.Id == "ArtilleryBarrage" then
		task.delay(2.0, function()
			local shells = 8
			for _ = 1, shells do
				local offset = Vector3.new(math.random(-32, 32), 0, math.random(-32, 32))
				applyExplosionDamage(owner, targetPos + offset, 24, 160, config.CanDamageStructuralColumns)
				task.wait(1.1)
			end
		end)
	elseif config.Id == "AttackHelicopter" then
		local heli = Instance.new("Part")
		heli.Name = "AIAttackHelicopter_" .. teamName
		heli.Anchored = true
		heli.CanCollide = false
		heli.Color = Color3.fromRGB(48, 56, 48)
		heli.Material = Enum.Material.Metal
		heli.Size = Vector3.new(9, 4.5, 22)
		heli.Position = targetPos + Vector3.new(45, 70, 0)
		heli.Parent = Workspace
		entry.Instance = heli

		task.spawn(function()
			local angle = 0
			local lastShot = 0
			while os.clock() < expiresAt and heli.Parent ~= nil do
				angle += 0.04
				local orbitPos = targetPos + Vector3.new(math.cos(angle) * 55, 70, math.sin(angle) * 55)
				heli.CFrame = CFrame.lookAt(orbitPos, targetPos + Vector3.new(0, 8, 0))

				if os.clock() - lastShot >= 1.5 then
					for _, candidate in ipairs(Players:GetPlayers()) do
						if getTeamName(candidate) == teamName then
							continue
						end
						local char = candidate.Character
						if char == nil then
							continue
						end
						local hum = char:FindFirstChildOfClass("Humanoid")
						local root = char:FindFirstChild("HumanoidRootPart")
						if hum ~= nil and hum.Health > 0 and root ~= nil and root:IsA("BasePart") then
							if RaycastUtil.HasLineOfSight(orbitPos, root.Position, { heli }, char) then
								lastShot = os.clock()
								hum:TakeDamage(22)
								break
							end
						end
					end
				end
				task.wait(0.1)
			end
			if heli.Parent ~= nil then
				heli:Destroy()
			end
		end)
	end
end

local function handleActivateRequest(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local targetPos = payload["targetPos"]
	if typeof(targetPos) ~= "Vector3" then
		return
	end
	local targetDir = if typeof(payload["targetDir"]) == "Vector3" then payload["targetDir"] :: Vector3 else nil

	local streakId: string? = nil
	local rawStreakId = payload["streakId"]
	if type(rawStreakId) == "string" and ScorestreaksConfig.Get(rawStreakId) ~= nil then
		streakId = rawStreakId
	else
		local slotIndex = payload["slotIndex"]
		if type(slotIndex) == "number" then
			local slots = equippedSlotsByUser[player.UserId] or DEFAULT_EQUIPPED_SLOTS
			streakId = slots[math.floor(slotIndex)]
		end
	end

	if streakId == nil then
		return
	end

	local config = ScorestreaksConfig.Get(streakId)
	if config == nil then
		return
	end

	local score = streakScores[player.UserId] or 0
	if score < config.ScoreCost then
		return
	end

	local cooldownKey = string.format("%d_%s", player.UserId, config.Id)
	local now = os.clock()
	if (cooldownsByUserAndId[cooldownKey] or 0) > now then
		return
	end

	local teamName = getTeamName(player)
	if countActive(config.Id, teamName) >= config.MaxActivePerTeam then
		return
	end
	if countActive(config.Id, nil) >= config.MaxActiveGlobal then
		return
	end

	streakScores[player.UserId] = score - config.ScoreCost
	player:SetAttribute("CurrentStreakScore", streakScores[player.UserId])
	cooldownsByUserAndId[cooldownKey] = now + config.CooldownSeconds

	executeStreak(player, config, targetPos, targetDir)
end

function ScorestreakService.AddTeamScore(player: Player, amount: number, _reason: string?)
	if amount <= 0 then
		return
	end
	local userId = player.UserId
	local newScore = (streakScores[userId] or 0) + math.floor(amount)
	streakScores[userId] = newScore
	player:SetAttribute("CurrentStreakScore", newScore)
end

function ScorestreakService.GetStreakScore(player: Player): number
	return streakScores[player.UserId] or 0
end

function ScorestreakService.SetEquippedSlots(player: Player, slots: { string })
	local validated: { string } = {}
	for _, id in ipairs(slots) do
		if ScorestreaksConfig.Get(id) ~= nil and #validated < ScorestreaksConfig.MaxEquippedSlots then
			table.insert(validated, id)
		end
	end
	if #validated > 0 then
		equippedSlotsByUser[player.UserId] = validated
	end
end

function ScorestreakService.Init()
	if isInitialized then
		return
	end
	serviceTrove = newTrove()
	activateRemote = Remotes.GetRemoteEvent("Scorestreak_Activate")
	isInitialized = true
end

function ScorestreakService.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		ScorestreakService.Init()
	end

	local trove = serviceTrove
	local remote = activateRemote
	if trove == nil or remote == nil then
		error("[ScorestreakService] Serviço não inicializado corretamente.")
	end
	isStarted = true

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handleActivateRequest(playerObj :: Player, rawPayload)
		end
	end)

	local function bindPlayer(player: Player)
		streakScores[player.UserId] = 0
		equippedSlotsByUser[player.UserId] = DEFAULT_EQUIPPED_SLOTS
		player:SetAttribute("CurrentStreakScore", 0)

		local function bindCharacter(character: Model)
			local humanoid = character:WaitForChild("Humanoid", 5)
			if humanoid ~= nil and humanoid:IsA("Humanoid") then
				trove:Connect(humanoid.Died, function()
					streakScores[player.UserId] = 0
					player:SetAttribute("CurrentStreakScore", 0)
				end)
			end
		end

		trove:Connect(player.CharacterAdded, function(charObj: unknown)
			if typeof(charObj) == "Instance" and (charObj :: Instance):IsA("Model") then
				bindCharacter(charObj :: Model)
			end
		end)
		if player.Character ~= nil then
			bindCharacter(player.Character)
		end
	end

	trove:Connect(Players.PlayerAdded, function(playerObj: unknown)
		bindPlayer(playerObj :: Player)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		streakScores[player.UserId] = nil
		equippedSlotsByUser[player.UserId] = nil
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end

	trove:Connect(RunService.Heartbeat, function(_dtObj: unknown)
		local now = os.clock()
		for index = #activeEntries, 1, -1 do
			if now >= activeEntries[index].ExpiresAt then
				local inst = activeEntries[index].Instance
				if inst ~= nil and inst.Parent ~= nil then
					inst:Destroy()
				end
				table.remove(activeEntries, index)
			end
		end
	end)
end

function ScorestreakService.Shutdown()
	for _, entry in ipairs(activeEntries) do
		if entry.Instance ~= nil and entry.Instance.Parent ~= nil then
			entry.Instance:Destroy()
		end
	end
	table.clear(activeEntries)
	table.clear(streakScores)
	table.clear(equippedSlotsByUser)
	table.clear(cooldownsByUserAndId)

	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(ScorestreakService)
