--!strict

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Teams = game:GetService("Teams")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Constants = require(Config:WaitForChild("Constants"))

export type GameMode = "Conquest" | "TDM" | "KillConfirmed"

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type ScorestreakServiceLike = {
	AddTeamScore: (player: Player, amount: number, reason: string?) -> (),
}

type ObjectiveState = {
	Part: BasePart,
	Id: string,
	Radius: number,
	Progress: number,
	OwnerTeam: string?,
}

local TEAM_ALPHA_NAME = "Alpha"
local TEAM_BRAVO_NAME = "Bravo"
local CONQUEST_START_TICKETS = 300
local TDM_SCORE_LIMIT = 75
local KILL_CONFIRMED_LIMIT = 65
local CAPTURE_RADIUS_DEFAULT = 18
local CAPTURE_RATE_PER_PLAYER = 22
local DOGTAG_LIFETIME_SECONDS = 25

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

local function resolveScorestreakService(): ScorestreakServiceLike?
	local mod = script.Parent:FindFirstChild("ScorestreakService")
	if mod ~= nil and mod:IsA("ModuleScript") then
		local ok, result = pcall(require, mod)
		if ok and type(result) == "table" then
			local fn = (result :: { [string]: unknown }).AddTeamScore
			if type(fn) == "function" then
				return result :: ScorestreakServiceLike
			end
		end
	end
	return nil
end

local function ensureTeam(name: string, color: BrickColor): Team
	local existing = Teams:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Team") then
		return existing
	end
	local team = Instance.new("Team")
	team.Name = name
	team.TeamColor = color
	team.AutoAssignable = false
	team.Parent = Teams
	return team
end

local MatchModeService = {}

local serviceTrove: TroveLike? = nil
local currentMode: GameMode = "Conquest"
local ticketsAlpha = CONQUEST_START_TICKETS
local ticketsBravo = CONQUEST_START_TICKETS
local scoreAlpha = 0
local scoreBravo = 0
local objectives: { ObjectiveState } = {}
local tickAccum = 0
local isInitialized = false
local isStarted = false

local function syncMatchAttributes()
	Workspace:SetAttribute("GameMode", currentMode)
	Workspace:SetAttribute("VehiclesEnabled", currentMode == "Conquest")
	Workspace:SetAttribute("TicketsAlpha", math.max(0, math.floor(ticketsAlpha)))
	Workspace:SetAttribute("TicketsBravo", math.max(0, math.floor(ticketsBravo)))
	Workspace:SetAttribute("ScoreAlpha", scoreAlpha)
	Workspace:SetAttribute("ScoreBravo", scoreBravo)
end

local function resetMatchState()
	ticketsAlpha = CONQUEST_START_TICKETS
	ticketsBravo = CONQUEST_START_TICKETS
	scoreAlpha = 0
	scoreBravo = 0
	for _, obj in ipairs(objectives) do
		obj.Progress = 0
		obj.OwnerTeam = nil
		obj.Part:SetAttribute("OwnerTeam", "Neutral")
		obj.Part:SetAttribute("CaptureProgress", 0)
		obj.Part.Color = Color3.fromRGB(220, 220, 220)
	end
	syncMatchAttributes()
end

local function loadObjectives()
	table.clear(objectives)
	local folder = Workspace:FindFirstChild(Constants.WORKSPACE_FOLDERS.Objectives)
	if folder == nil then
		return
	end

	for _, child in ipairs(folder:GetChildren()) do
		if child:IsA("BasePart") then
			local radiusAttr = child:GetAttribute("CaptureRadius")
			local radius = if type(radiusAttr) == "number" then radiusAttr else CAPTURE_RADIUS_DEFAULT
			local state: ObjectiveState = {
				Part = child,
				Id = child.Name,
				Radius = radius,
				Progress = 0,
				OwnerTeam = nil,
			}
			child:SetAttribute("OwnerTeam", "Neutral")
			child:SetAttribute("CaptureProgress", 0)
			table.insert(objectives, state)
		end
	end
end

local function assignBalancedTeam(player: Player)
	local alpha = ensureTeam(TEAM_ALPHA_NAME, BrickColor.new("Bright blue"))
	local bravo = ensureTeam(TEAM_BRAVO_NAME, BrickColor.new("Bright red"))
	if #alpha:GetPlayers() <= #bravo:GetPlayers() then
		player.Team = alpha
	else
		player.Team = bravo
	end
end

local function awardScorestreak(player: Player, amount: number, reason: string)
	local service = resolveScorestreakService()
	if service ~= nil then
		service.AddTeamScore(player, amount, reason)
	end
end

local function spawnDogtag(position: Vector3, victimTeamName: string)
	local tag = Instance.new("Part")
	tag.Name = "Dogtag_" .. victimTeamName
	tag.Size = Vector3.new(1.4, 1.4, 0.3)
	tag.Position = position + Vector3.new(0, 1.2, 0)
	tag.Anchored = true
	tag.CanCollide = false
	tag.Material = Enum.Material.Neon
	tag.Color = if victimTeamName == TEAM_ALPHA_NAME then Color3.fromRGB(80, 160, 255) else Color3.fromRGB(255, 90, 90)
	tag.Parent = Workspace
	Debris:AddItem(tag, DOGTAG_LIFETIME_SECONDS)

	local collected = false
	tag.Touched:Connect(function(hit: BasePart)
		if collected then
			return
		end
		local model = hit:FindFirstAncestorOfClass("Model")
		if model == nil then
			return
		end
		local collector = Players:GetPlayerFromCharacter(model)
		if collector == nil or collector.Team == nil then
			return
		end
		collected = true
		tag:Destroy()

		if collector.Team.Name == victimTeamName then
			awardScorestreak(collector, 50, "KillDenied")
		else
			if collector.Team.Name == TEAM_ALPHA_NAME then
				scoreAlpha += 1
			else
				scoreBravo += 1
			end
			awardScorestreak(collector, 100, "KillConfirmed")
			syncMatchAttributes()
			if scoreAlpha >= KILL_CONFIRMED_LIMIT or scoreBravo >= KILL_CONFIRMED_LIMIT then
				resetMatchState()
			end
		end
	end)
end

local function stepConquest(dt: number)
	local alphaFlags = 0
	local bravoFlags = 0

	for _, obj in ipairs(objectives) do
		local alphaCount = 0
		local bravoCount = 0
		local lastAlphaPlayer: Player? = nil
		local lastBravoPlayer: Player? = nil

		for _, player in ipairs(Players:GetPlayers()) do
			local character = player.Character
			if character == nil or player.Team == nil then
				continue
			end
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			local root = character:FindFirstChild("HumanoidRootPart")
			if humanoid == nil or humanoid.Health <= 0 or root == nil or not root:IsA("BasePart") then
				continue
			end
			if (root.Position - obj.Part.Position).Magnitude <= obj.Radius then
				if player.Team.Name == TEAM_ALPHA_NAME then
					alphaCount += 1
					lastAlphaPlayer = player
				elseif player.Team.Name == TEAM_BRAVO_NAME then
					bravoCount += 1
					lastBravoPlayer = player
				end
			end
		end

		local delta = (alphaCount - bravoCount) * CAPTURE_RATE_PER_PLAYER * dt
		if delta ~= 0 then
			obj.Progress = math.clamp(obj.Progress + delta, -100, 100)
			obj.Part:SetAttribute("CaptureProgress", math.round(obj.Progress))

			if obj.Progress >= 100 and obj.OwnerTeam ~= TEAM_ALPHA_NAME then
				obj.OwnerTeam = TEAM_ALPHA_NAME
				obj.Part:SetAttribute("OwnerTeam", TEAM_ALPHA_NAME)
				obj.Part.Color = Color3.fromRGB(70, 150, 255)
				if lastAlphaPlayer ~= nil then
					awardScorestreak(lastAlphaPlayer, 150, "ObjectiveCapture")
				end
			elseif obj.Progress <= -100 and obj.OwnerTeam ~= TEAM_BRAVO_NAME then
				obj.OwnerTeam = TEAM_BRAVO_NAME
				obj.Part:SetAttribute("OwnerTeam", TEAM_BRAVO_NAME)
				obj.Part.Color = Color3.fromRGB(255, 80, 80)
				if lastBravoPlayer ~= nil then
					awardScorestreak(lastBravoPlayer, 150, "ObjectiveCapture")
				end
			elseif math.abs(obj.Progress) < 15 then
				obj.OwnerTeam = nil
				obj.Part:SetAttribute("OwnerTeam", "Neutral")
				obj.Part.Color = Color3.fromRGB(220, 220, 220)
			end
		end

		if obj.OwnerTeam == TEAM_ALPHA_NAME then
			alphaFlags += 1
		elseif obj.OwnerTeam == TEAM_BRAVO_NAME then
			bravoFlags += 1
		end
	end

	if alphaFlags > bravoFlags then
		ticketsBravo = math.max(0, ticketsBravo - (alphaFlags - bravoFlags) * 1.2 * dt)
	elseif bravoFlags > alphaFlags then
		ticketsAlpha = math.max(0, ticketsAlpha - (bravoFlags - alphaFlags) * 1.2 * dt)
	end

	syncMatchAttributes()
	if ticketsAlpha <= 0 or ticketsBravo <= 0 then
		resetMatchState()
	end
end

function MatchModeService.SetMode(mode: GameMode)
	currentMode = mode
	resetMatchState()
end

function MatchModeService.GetMode(): GameMode
	return currentMode
end

function MatchModeService.GetMatchState()
	return {
		Mode = currentMode,
		TicketsAlpha = math.floor(ticketsAlpha),
		TicketsBravo = math.floor(ticketsBravo),
		ScoreAlpha = scoreAlpha,
		ScoreBravo = scoreBravo,
		ObjectivesCount = #objectives,
	}
end

function MatchModeService.Init()
	if isInitialized then
		return
	end
	serviceTrove = newTrove()
	ensureTeam(TEAM_ALPHA_NAME, BrickColor.new("Bright blue"))
	ensureTeam(TEAM_BRAVO_NAME, BrickColor.new("Bright red"))
	loadObjectives()
	syncMatchAttributes()
	isInitialized = true
end

function MatchModeService.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		MatchModeService.Init()
	end

	local trove = serviceTrove
	if trove == nil then
		error("[MatchModeService] Serviço não inicializado.")
	end
	isStarted = true

	local function bindPlayer(player: Player)
		if player.Team == nil then
			assignBalancedTeam(player)
		end
		trove:Connect(player.CharacterAdded, function(charObj: unknown)
			if typeof(charObj) ~= "Instance" or not (charObj :: Instance):IsA("Model") then
				return
			end
			local character = charObj :: Model
			local humanoid = character:WaitForChild("Humanoid", 5)
			if humanoid ~= nil and humanoid:IsA("Humanoid") then
				trove:Connect(humanoid.Died, function()
					local teamName = if player.Team ~= nil then player.Team.Name else TEAM_ALPHA_NAME
					if currentMode == "Conquest" then
						if teamName == TEAM_ALPHA_NAME then
							ticketsAlpha = math.max(0, ticketsAlpha - 1)
						else
							ticketsBravo = math.max(0, ticketsBravo - 1)
						end
					elseif currentMode == "TDM" then
						if teamName == TEAM_ALPHA_NAME then
							scoreBravo += 1
						else
							scoreAlpha += 1
						end
						if scoreAlpha >= TDM_SCORE_LIMIT or scoreBravo >= TDM_SCORE_LIMIT then
							resetMatchState()
						end
					elseif currentMode == "KillConfirmed" then
						local root = character:FindFirstChild("HumanoidRootPart")
						if root ~= nil and root:IsA("BasePart") then
							spawnDogtag(root.Position, teamName)
						end
					end
					syncMatchAttributes()
				end)
			end
		end)
	end

	trove:Connect(Players.PlayerAdded, function(playerObj: unknown)
		bindPlayer(playerObj :: Player)
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end

	trove:Connect(RunService.Heartbeat, function(dtObj: unknown)
		local dt = dtObj :: number
		tickAccum += dt
		if tickAccum >= 0.25 then
			if currentMode == "Conquest" then
				stepConquest(tickAccum)
			end
			tickAccum = 0
		end
	end)
end

function MatchModeService.Shutdown()
	table.clear(objectives)
	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(MatchModeService)
