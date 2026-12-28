--!strict

-- MODE-01 — Conquista MVP (servidor autoritativo)
-- Reaproveita os marcadores A–E de IlhaDePedraNegra e publica estado via ReplicatedStorage.ConquestState

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Teams = game:GetService("Teams")

local Config =
	require(ReplicatedStorage:WaitForChild("ConquestShared"):WaitForChild("ConquestConfig"))

Players.RespawnTime = Config.RespawnDelay

local function ensureTeam(name: string, color: BrickColor): Team
	local existing = Teams:FindFirstChild(name)
	if existing and existing:IsA("Team") then
		return existing
	end
	local t = Instance.new("Team")
	t.Name = name
	t.TeamColor = color
	t.AutoAssignable = false
	t.Parent = Teams
	return t
end

local teamAlpha = ensureTeam("Alpha", BrickColor.new("Teal"))
local teamBravo = ensureTeam("Bravo", BrickColor.new("Bright orange"))

local stateFolder = Instance.new("Folder")
stateFolder.Name = "ConquestState"
stateFolder.Parent = ReplicatedStorage

local tickets = { Alpha = Config.StartingTickets, Bravo = Config.StartingTickets }
local timeLeft = Config.MatchDuration
local phase = "Active" -- "Active" | "Ended"
local winner = ""
local bleedAccum = 0

type ObjectiveData = {
	Id: string,
	Position: Vector3,
	Owner: string, -- "" | "Alpha" | "Bravo"
	Progress: number, -- -1 (Bravo) .. 0 (Neutral) .. +1 (Alpha)
	Contested: boolean,
}

local objectives: { [string]: ObjectiveData } = {}

local function scanObjectives()
	table.clear(objectives)
	local mapFolder = workspace:WaitForChild("IlhaDePedraNegra", 10)
	local objFolder = mapFolder and mapFolder:WaitForChild("Objectives", 10)
	if not objFolder then
		return
	end
	for _, id in Config.SectorOrder do
		local zone = objFolder:FindFirstChild("Objective_" .. id)
		if zone and zone:IsA("BasePart") then
			objectives[id] = {
				Id = id,
				Position = zone.Position,
				Owner = "",
				Progress = 0,
				Contested = false,
			}
		end
	end
end

local function publishState()
	stateFolder:SetAttribute("AlphaTickets", math.max(0, math.floor(tickets.Alpha)))
	stateFolder:SetAttribute("BravoTickets", math.max(0, math.floor(tickets.Bravo)))
	stateFolder:SetAttribute("TimeLeft", math.max(0, math.ceil(timeLeft)))
	stateFolder:SetAttribute("Phase", phase)
	stateFolder:SetAttribute("Winner", winner)
	for _, id in Config.SectorOrder do
		local obj = objectives[id]
		if obj then
			stateFolder:SetAttribute("Obj_" .. id, obj.Owner)
			stateFolder:SetAttribute("Prog_" .. id, math.round(obj.Progress * 100) / 100)
			stateFolder:SetAttribute("Cont_" .. id, obj.Contested)
		end
	end
end

local casualty = Instance.new("BindableEvent")
casualty.Name = "BotCasualty"
casualty.Event:Connect(function(team)
	if phase == "Active" and (team == "Alpha" or team == "Bravo") then
		tickets[team] = math.max(0, tickets[team] - Config.TicketLossPerKill)
		publishState()
	end
end)
casualty.Parent = game:GetService("ServerStorage")

local function resetMatch()
	tickets.Alpha = Config.StartingTickets
	tickets.Bravo = Config.StartingTickets
	timeLeft = Config.MatchDuration
	phase = "Active"
	winner = ""
	bleedAccum = 0
	for _, obj in objectives do
		obj.Owner = ""
		obj.Progress = 0
		obj.Contested = false
	end
	local resetEvent = game:GetService("ServerStorage"):FindFirstChild("ConquestResetEvent")
	if resetEvent and resetEvent:IsA("BindableEvent") then
		resetEvent:Fire()
	end
	publishState()
	for _, p in Players:GetPlayers() do
		task.spawn(function()
			if p.Parent == Players then
				pcall(p.LoadCharacterAsync, p)
			end
		end)
	end
end

local function assignBalancedTeam(player: Player)
	local alphaCount = #teamAlpha:GetPlayers()
	local bravoCount = #teamBravo:GetPlayers()
	player.Team = if alphaCount <= bravoCount then teamAlpha else teamBravo
	local mapFolder = workspace:FindFirstChild("IlhaDePedraNegra")
	local terrain = mapFolder and mapFolder:FindFirstChild("TerrainBlockout")
	if terrain then
		local spawnName = if player.Team == teamAlpha then "HQ_West_Spawn" else "HQ_East_Spawn"
		local sp = terrain:FindFirstChild(spawnName)
		if sp and sp:IsA("SpawnLocation") then
			player.RespawnLocation = sp
		end
	end
end

local function onCharacterAdded(player: Player, char: Model)
	local hum = char:WaitForChild("Humanoid", 5)
	if hum and hum:IsA("Humanoid") then
		hum.Died:Connect(function()
			if phase ~= "Active" then
				return
			end
			if player.Team == teamAlpha then
				tickets.Alpha = math.max(0, tickets.Alpha - Config.TicketLossPerKill)
			elseif player.Team == teamBravo then
				tickets.Bravo = math.max(0, tickets.Bravo - Config.TicketLossPerKill)
			end
		end)
	end
end

local function registerPlayer(player: Player)
	assignBalancedTeam(player)
	player.CharacterAdded:Connect(function(char)
		onCharacterAdded(player, char)
	end)
	if player.Character then
		onCharacterAdded(player, player.Character)
	end
end

Players.PlayerAdded:Connect(registerPlayer)
for _, p in Players:GetPlayers() do
	registerPlayer(p)
end

scanObjectives()
publishState()

RunService.Heartbeat:Connect(function(dt: number)
	if phase ~= "Active" then
		return
	end
	timeLeft -= dt

	-- Captura progressiva e contestação
	local alphaOwned = 0
	local bravoOwned = 0
	for _, obj in objectives do
		local alphaHere = 0
		local bravoHere = 0
		for _, p in Players:GetPlayers() do
			local char = p.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if hrp and hrp:IsA("BasePart") and hum and hum.Health > 0 then
				if (hrp.Position - obj.Position).Magnitude <= Config.CaptureRadius then
					if p.Team == teamAlpha then
						alphaHere += 1
					elseif p.Team == teamBravo then
						bravoHere += 1
					end
				end
			end
		end
		local mapFolder = workspace:FindFirstChild("IlhaDePedraNegra")
		local botsFolder = mapFolder and mapFolder:FindFirstChild("Bots")
		if botsFolder then
			for _, bot in botsFolder:GetChildren() do
				local hrp = bot:FindFirstChild("HumanoidRootPart")
				local hum = bot:FindFirstChildOfClass("Humanoid")
				if hrp and hrp:IsA("BasePart") and hum and hum.Health > 0 then
					if (hrp.Position - obj.Position).Magnitude <= Config.CaptureRadius then
						local tName = bot:GetAttribute("TeamName")
						if tName == "Alpha" then
							alphaHere += 1
						elseif tName == "Bravo" then
							bravoHere += 1
						end
					end
				end
			end
		end

		obj.Contested = alphaHere > 0 and bravoHere > 0
		if not obj.Contested then
			local delta = alphaHere - bravoHere
			if delta ~= 0 then
				local rate = (dt / Config.CaptureTime) * math.clamp(math.abs(delta), 1, 3)
				local dir = if delta > 0 then 1 else -1
				obj.Progress = math.clamp(obj.Progress + dir * rate, -1, 1)
				if obj.Progress >= 1 then
					obj.Owner = "Alpha"
				elseif obj.Progress <= -1 then
					obj.Owner = "Bravo"
				elseif
					(obj.Owner == "Alpha" and obj.Progress <= 0)
					or (obj.Owner == "Bravo" and obj.Progress >= 0)
				then
					obj.Owner = ""
				end
			end
		end

		if obj.Owner == "Alpha" then
			alphaOwned += 1
		elseif obj.Owner == "Bravo" then
			bravoOwned += 1
		end
	end

	-- Bleed de tickets por domínio territorial
	bleedAccum += dt
	if bleedAccum >= Config.TicketBleedInterval then
		bleedAccum -= Config.TicketBleedInterval
		if alphaOwned > bravoOwned then
			tickets.Bravo = math.max(0, tickets.Bravo - (alphaOwned - bravoOwned))
		elseif bravoOwned > alphaOwned then
			tickets.Alpha = math.max(0, tickets.Alpha - (bravoOwned - alphaOwned))
		end
	end

	-- Condição de vitória/derrota
	if tickets.Alpha <= 0 or tickets.Bravo <= 0 or timeLeft <= 0 then
		phase = "Ended"
		if tickets.Alpha > tickets.Bravo then
			winner = "Alpha"
		elseif tickets.Bravo > tickets.Alpha then
			winner = "Bravo"
		else
			winner = "Empate"
		end
		publishState()
		task.delay(Config.IntermissionSeconds, resetMatch)
		return
	end

	publishState()
end)
