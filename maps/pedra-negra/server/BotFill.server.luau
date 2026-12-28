--!strict

-- BOT-01 — Conquest Bot Fill (NPCs reais, sem simular Players falsos)
-- Preenche equipes até ConquestConfig.BotsPerTeamTarget, navega com PathfindingService,
-- detecta inimigos com linha de visão, dispara com precisão imperfeita e respeita friendly fire.

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Teams = game:GetService("Teams")

local Config =
	require(ReplicatedStorage:WaitForChild("ConquestShared"):WaitForChild("ConquestConfig"))
local Rifle = require(ReplicatedStorage:WaitForChild("FpsSpike"):WaitForChild("Rifle"))
local ConquestState = ReplicatedStorage:WaitForChild("ConquestState")

local mapFolder = workspace:WaitForChild("IlhaDePedraNegra", 15)
if not mapFolder then
	return
end

local botsFolder = Instance.new("Folder")
botsFolder.Name = "Bots"
botsFolder.Parent = mapFolder

local TEAM_COLORS = {
	Alpha = Color3.fromRGB(72, 198, 180),
	Bravo = Color3.fromRGB(232, 162, 74),
}

type BotEntry = {
	Model: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	Head: BasePart,
	TeamName: string,
	Ammo: number,
	Reloading: boolean,
	NextFire: number,
	Target: BasePart?,
	Burst: number,
	NextRepath: number,
	TargetSector: string,
	LastPos: Vector3,
	StuckTime: number,
	Waypoints: { PathWaypoint },
	WaypointIndex: number,
	Alive: boolean,
	Destroyed: boolean,
}

local bots: { BotEntry } = {}
local botCounter = 0

local function getTeamSpawn(teamName: string): Vector3
	local terrain = mapFolder:FindFirstChild("TerrainBlockout")
	local name = if teamName == "Alpha" then "HQ_West_Spawn" else "HQ_East_Spawn"
	local sp = terrain and terrain:FindFirstChild(name)
	if sp and sp:IsA("BasePart") then
		return sp.Position + Vector3.new(math.random(-8, 8), 4, math.random(-8, 8))
	end
	return if teamName == "Alpha" then Vector3.new(-710, 4, 90) else Vector3.new(710, 4, -90)
end

local equip = require(ReplicatedStorage.FpsSpike.Equipment)
local casualty = ServerStorage:WaitForChild("BotCasualty") :: BindableEvent
local loaded, template = pcall(function()
	return Players:CreateHumanoidModelFromDescriptionAsync(
		Instance.new("HumanoidDescription"),
		Enum.HumanoidRigType.R15
	)
end)
if not loaded then
	warn("R15 unavailable", template)
end

local function createBotRig(
	name: string,
	teamName: string,
	spawnPos: Vector3
): (Model, Humanoid, BasePart, BasePart)
	if loaded then
		local soldier = template:Clone()
		soldier.Name = name
		soldier:SetAttribute("TeamName", teamName)
		soldier:SetAttribute("IsBot", true)
		local root = soldier.HumanoidRootPart
		local humanoid = soldier.Humanoid
		humanoid.DisplayName = name
		humanoid.WalkSpeed = 18
		for _, part in soldier:GetChildren() do
			if part:IsA("BasePart") and part.Name ~= "Head" then
				part.Color = if string.find(part.Name, "Torso")
					then TEAM_COLORS[teamName]
					else Color3.fromRGB(61, 69, 64)
			end
		end
		soldier:PivotTo(CFrame.new(spawnPos))
		equip(soldier, "Rifle")
		soldier.Parent = botsFolder
		root:SetNetworkOwner(nil)
		return soldier, humanoid, root, soldier.Head
	end
	local model = Instance.new("Model")
	model.Name = name
	model:SetAttribute("IsBot", true)
	model:SetAttribute("TeamName", teamName)

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.CFrame = CFrame.new(spawnPos)
	hrp.Transparency = 1
	hrp.CanCollide = true
	hrp.Parent = model

	local torso = Instance.new("Part")
	torso.Name = "UpperTorso"
	torso.Size = Vector3.new(2, 2, 1)
	torso.Color = TEAM_COLORS[teamName] or Color3.fromRGB(160, 160, 160)
	torso.Material = Enum.Material.SmoothPlastic
	torso.CanCollide = false
	torso.CFrame = hrp.CFrame
	torso.Parent = model

	local weldTorso = Instance.new("WeldConstraint")
	weldTorso.Part0 = hrp
	weldTorso.Part1 = torso
	weldTorso.Parent = torso

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.2, 1.2, 1.2)
	head.Color = Color3.fromRGB(220, 200, 180)
	head.CanCollide = false
	head.CFrame = hrp.CFrame * CFrame.new(0, 1.6, 0)
	head.Parent = model

	local weldHead = Instance.new("WeldConstraint")
	weldHead.Part0 = hrp
	weldHead.Part1 = head
	weldHead.Parent = head

	-- Capacete militar simples na cor da equipe
	local helmet = Instance.new("Part")
	helmet.Name = "Helmet"
	helmet.Size = Vector3.new(1.38, 0.55, 1.38)
	helmet.Color = (TEAM_COLORS[teamName] or Color3.fromRGB(90, 96, 100)):Lerp(
		Color3.new(0, 0, 0),
		0.35
	)
	helmet.Material = Enum.Material.SmoothPlastic
	helmet.CanCollide = false
	helmet.CFrame = head.CFrame * CFrame.new(0, 0.48, 0)
	helmet.Parent = model
	local weldHelmet = Instance.new("WeldConstraint")
	weldHelmet.Part0 = head
	weldHelmet.Part1 = helmet
	weldHelmet.Parent = helmet

	-- Rifle visível simples
	local weapon = Instance.new("Part")
	weapon.Name = "BotRifle"
	weapon.Size = Vector3.new(0.24, 0.32, 2.2)
	weapon.Color = Color3.fromRGB(34, 38, 42)
	weapon.Material = Enum.Material.Metal
	weapon.CanCollide = false
	weapon.CFrame = hrp.CFrame * CFrame.new(1.15, 0.15, -0.85)
	weapon.Parent = model
	local weldWeapon = Instance.new("WeldConstraint")
	weldWeapon.Part0 = hrp
	weldWeapon.Part1 = weapon
	weldWeapon.Parent = weapon

	-- Pernas simples para leitura visual
	for _, xOff in { -0.5, 0.5 } do
		local leg = Instance.new("Part")
		leg.Name = if xOff < 0 then "LeftLeg" else "RightLeg"
		leg.Size = Vector3.new(0.85, 2.0, 0.9)
		leg.Color = Color3.fromRGB(44, 48, 52)
		leg.Material = Enum.Material.Fabric
		leg.CanCollide = false
		leg.CFrame = hrp.CFrame * CFrame.new(xOff, -2.0, 0)
		leg.Parent = model
		local weldLeg = Instance.new("WeldConstraint")
		weldLeg.Part0 = hrp
		weldLeg.Part1 = leg
		weldLeg.Parent = leg
	end

	local hum = Instance.new("Humanoid")
	hum.RigType = Enum.HumanoidRigType.R15
	hum.WalkSpeed = 16
	hum.MaxHealth = 100
	hum.Health = 100
	hum.DisplayName = name
	hum.Parent = model

	model.PrimaryPart = hrp
	model.Parent = botsFolder
	return model, hum, hrp, head
end

local function countRealPlayers(teamName: string): number
	local team = Teams:FindFirstChild(teamName)
	if not team or not team:IsA("Team") then
		return 0
	end
	return #team:GetPlayers()
end

local function countBots(teamName: string): number
	local n = 0
	for _, b in bots do
		if not b.Destroyed and b.TeamName == teamName then
			n += 1
		end
	end
	return n
end

local function removeOneBot(teamName: string)
	for i = #bots, 1, -1 do
		local b = bots[i]
		if not b.Destroyed and b.TeamName == teamName then
			b.Destroyed = true
			if b.Model.Parent then
				b.Model:Destroy()
			end
			table.remove(bots, i)
			return
		end
	end
end

local function spawnBot(teamName: string)
	botCounter += 1
	local name = string.format("[BOT] %s-%d", teamName, botCounter)
	local pos = getTeamSpawn(teamName)
	local model, hum, hrp, head = createBotRig(name, teamName, pos)
	local entry: BotEntry = {
		Model = model,
		Humanoid = hum,
		Root = hrp,
		Head = head,
		TeamName = teamName,
		Ammo = Rifle.Magazine,
		Reloading = false,
		NextFire = 0,
		Burst = 0,
		NextRepath = 0,
		TargetSector = "",
		LastPos = pos,
		StuckTime = 0,
		Waypoints = {},
		WaypointIndex = 1,
		Alive = true,
		Destroyed = false,
	}
	table.insert(bots, entry)

	local function died()
		if entry.Destroyed or not entry.Alive then
			return
		end
		entry.Alive = false
		casualty:Fire(teamName)
		task.delay(Config.RespawnDelay, function()
			if entry.Destroyed then
				return
			end
			entry.Model:Destroy()
			local origin = getTeamSpawn(teamName)
			entry.Model, entry.Humanoid, entry.Root, entry.Head =
				createBotRig(name, teamName, origin)
			entry.Humanoid.Died:Once(died)
			entry.Target, entry.StuckTime, entry.LastPos = nil, 0, origin
			entry.Ammo, entry.Reloading, entry.Burst = Rifle.Magazine, false, 0
			entry.Waypoints, entry.WaypointIndex, entry.NextRepath = {}, 1, 0
			entry.Alive = true
		end)
	end
	hum.Died:Once(died)
end

local function rebalanceBots()
	for _, teamName in { "Alpha", "Bravo" } do
		local needed = math.max(0, Config.BotsPerTeamTarget - countRealPlayers(teamName))
		local current = countBots(teamName)
		while current < needed do
			spawnBot(teamName)
			current += 1
		end
		while current > needed do
			removeOneBot(teamName)
			current -= 1
		end
	end
end

local function pickObjectiveTarget(bot: BotEntry): Vector3?
	local objFolder = mapFolder:FindFirstChild("Objectives")
	if not objFolder then
		return nil
	end
	-- Conta quantos bots aliados já estão indo para cada setor (evita aglomeração)
	local sectorLoad: { [string]: number } = {}
	for _, other in bots do
		if
			not other.Destroyed
			and other.Alive
			and other ~= bot
			and other.TeamName == bot.TeamName
		then
			if other.TargetSector ~= "" then
				sectorLoad[other.TargetSector] = (sectorLoad[other.TargetSector] or 0) + 1
			end
		end
	end

	local bestPos: Vector3? = nil
	local bestId = ""
	local bestScore = math.huge
	for _, id in Config.SectorOrder do
		local owner = (ConquestState:GetAttribute("Obj_" .. id) :: string?) or ""
		if owner ~= bot.TeamName then
			local zone = objFolder:FindFirstChild("Objective_" .. id)
			if zone and zone:IsA("BasePart") then
				local d = (zone.Position - bot.Root.Position).Magnitude
				local loadPenalty = (sectorLoad[id] or 0) * 180
				local score = d + loadPenalty
				if score < bestScore then
					bestScore = score
					bestPos = zone.Position
					bestId = id
				end
			end
		end
	end
	if not bestPos then
		local fallback = objFolder:FindFirstChild("Objective_C")
		if fallback and fallback:IsA("BasePart") then
			bestPos = fallback.Position
			bestId = "C"
		end
	end
	bot.TargetSector = bestId
	if bestPos then
		local angle = math.random() * math.pi * 2
		local r = math.random(6, 16)
		return bestPos + Vector3.new(math.cos(angle) * r, 0, math.sin(angle) * r)
	end
	return nil
end

local function findVisibleEnemy(bot: BotEntry): (BasePart?, Humanoid?)
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { bot.Model }
	local bestPart: BasePart? = nil
	local bestHum: Humanoid? = nil
	local bestDist = Config.BotDetectionRange

	local function checkTarget(targetModel: Model, targetTeam: string)
		if targetTeam == bot.TeamName or targetTeam == "" then
			return
		end
		local hum = targetModel:FindFirstChildOfClass("Humanoid")
		local hrp = targetModel:FindFirstChild("HumanoidRootPart")
		if not hum or not hrp or not hrp:IsA("BasePart") or hum.Health <= 0 then
			return
		end
		local delta = hrp.Position - bot.Head.Position
		local dist = delta.Magnitude
		if dist >= bestDist or dist < 1 then
			return
		end
		local ray = workspace:Raycast(bot.Head.Position, delta, params)
		if ray and ray.Instance:IsDescendantOf(targetModel) then
			bestDist = dist
			bestPart = hrp
			bestHum = hum
		end
	end

	for _, p in Players:GetPlayers() do
		if p.Character and p.Team then
			checkTarget(p.Character, p.Team.Name)
		end
	end
	for _, other in bots do
		if not other.Destroyed and other.Alive and other ~= bot then
			checkTarget(other.Model, other.TeamName)
		end
	end
	return bestPart, bestHum
end

local function stepBot(bot: BotEntry, now: number)
	if bot.Destroyed or not bot.Alive or bot.Humanoid.Health <= 0 then
		return
	end
	local enemyPart, enemyHum = findVisibleEnemy(bot)
	if bot.Target ~= enemyPart then
		bot.Target = enemyPart
		bot.Burst = 0
		bot.NextFire =
			math.max(bot.NextFire, now + Config.BotReaction * (0.85 + 0.3 * math.random()))
	end
	if enemyPart and enemyHum and not bot.Reloading and now >= bot.NextFire then
		if bot.Ammo <= 0 then
			bot.Reloading = true
			local current = bot.Model
			current:SetAttribute("Reloading", true)
			task.delay(Rifle.Reload, function()
				if not bot.Destroyed and bot.Model == current then
					current:SetAttribute("Reloading", false)
					bot.Ammo = Rifle.Magazine
					bot.Reloading = false
				end
			end)
		else
			bot.Ammo -= 1
			bot.Model:SetAttribute("ShotAt", workspace:GetServerTimeNow())
			bot.Burst += 1
			if bot.Burst >= Config.BotBurstSize then
				bot.Burst = 0
				bot.NextFire = now + Config.BotPause
			else
				bot.NextFire = now + Config.BotFireInterval
			end
			local toEnemy = (enemyPart.Position - bot.Head.Position).Unit
			local spread = Vector3.new(
				(math.random() - 0.5) * Config.BotSpread,
				(math.random() - 0.5) * Config.BotSpread,
				(math.random() - 0.5) * Config.BotSpread
			)
			local dir = (toEnemy + spread).Unit
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { bot.Model }
			local res = workspace:Raycast(bot.Head.Position, dir * Rifle.Range, params)
			if res then
				local hitModel = res.Instance:FindFirstAncestorOfClass("Model")
				local hitHum = hitModel and hitModel:FindFirstChildOfClass("Humanoid")
				if hitHum and hitHum.Health > 0 and hitModel then
					local hitPlayer = Players:GetPlayerFromCharacter(hitModel)
					local targetTeam = if hitPlayer and hitPlayer.Team
						then hitPlayer.Team.Name
						else tostring(hitModel:GetAttribute("TeamName") or "")
					-- Friendly fire desativado
					if targetTeam ~= bot.TeamName then
						hitHum:TakeDamage(Config.BotDamage)
					end
				end
			end
		end
	end

	-- Detecção simples de bloqueio / bot preso
	local moved = (bot.Root.Position - bot.LastPos).Magnitude
	if moved < 1.2 then
		bot.StuckTime += Config.BotThinkInterval
		if bot.StuckTime >= 2.2 then
			bot.StuckTime = 0
			bot.NextRepath = 0
			bot.Humanoid.Jump = true
		end
	else
		bot.StuckTime = 0
		bot.LastPos = bot.Root.Position
	end

	-- Navegação por objetivo com recálculo limitado
	if now >= bot.NextRepath then
		bot.NextRepath = now + Config.BotRepathInterval + math.random() * 0.65
		local targetPos = pickObjectiveTarget(bot)
		if enemyPart and (bot.Reloading or bot.Humanoid.Health < 45) then
			local side = (enemyPart.Position - bot.Root.Position).Unit:Cross(Vector3.yAxis)
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { bot.Model, enemyPart.Parent }
			for _, sign in { -1, 1 } do
				local candidate = bot.Root.Position + side * sign * 12
				local hit = workspace:Raycast(candidate, enemyPart.Position - candidate, params)
				if hit and hit.Instance.Anchored and hit.Distance < 10 then
					targetPos = candidate
					break
				end
			end
		end
		if targetPos then
			local path = PathfindingService:CreatePath({ AgentCanJump = true })
			local ok = pcall(function()
				path:ComputeAsync(bot.Root.Position, targetPos)
			end)
			if bot.Destroyed or not bot.Alive then
				return
			end
			if ok and path.Status == Enum.PathStatus.Success then
				bot.Waypoints = path:GetWaypoints()
				bot.WaypointIndex = 2
			else
				bot.Waypoints = {}
				bot.Humanoid:MoveTo(targetPos)
			end
		end
	end

	if #bot.Waypoints > 0 and bot.WaypointIndex <= #bot.Waypoints then
		local wp = bot.Waypoints[bot.WaypointIndex]
		bot.Humanoid:MoveTo(wp.Position)
		if wp.Action == Enum.PathWaypointAction.Jump then
			bot.Humanoid.Jump = true
		end
		if (wp.Position - bot.Root.Position).Magnitude < 6 then
			bot.WaypointIndex += 1
		end
	end
end

-- Reset de bots entre partidas
local resetEvent = ServerStorage:FindFirstChild("ConquestResetEvent")
if resetEvent and resetEvent:IsA("BindableEvent") then
	resetEvent.Event:Connect(function()
		for _, b in bots do
			b.Destroyed = true
			if b.Model.Parent then
				b.Model:Destroy()
			end
		end
		table.clear(bots)
		rebalanceBots()
	end)
end

Players.PlayerAdded:Connect(function(player)
	player:GetPropertyChangedSignal("Team"):Connect(function()
		task.defer(rebalanceBots)
	end)
	task.defer(rebalanceBots)
end)
Players.PlayerRemoving:Connect(function()
	task.defer(rebalanceBots)
end)

rebalanceBots()

task.spawn(function()
	while true do
		local now = os.clock()
		for _, bot in bots do
			stepBot(bot, now)
		end
		task.wait(Config.BotThinkInterval)
	end
end)
