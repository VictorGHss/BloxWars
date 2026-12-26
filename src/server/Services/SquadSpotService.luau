--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
local RaycastUtil = require(Shared:WaitForChild("Util"):WaitForChild("RaycastUtil"))
local Trove = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Trove"))

type Cleanup = {
	Connect: (self: Cleanup, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: Cleanup, object: T, method: string?) -> T,
	Destroy: (self: Cleanup) -> (),
}
type Squad = { Id: number, Team: Team, Members: { Player }, Leader: Player }
export type ScoreKind = "OnRevive" | "OnResupply" | "OnRepair" | "OnHack" | "OnSpotAssist" | "OnOrder"

local Service = {}
local squads: { Squad } = {}
local membership: { [Player]: Squad } = {}
local lastRequest: { [Player]: number } = {}
local spotted: { [Player]: { Spotter: Player, Expires: number } } = {}
local playerScopes: { [Player]: Cleanup } = {}
local scope: Cleanup? = nil
local remote: RemoteEvent? = nil
local nextId = 0
local scoreEvent = Instance.new("BindableEvent")
scoreEvent.Name = "SquadScore"
Service.ScoreEvent = scoreEvent.Event

local function now(): number
	return workspace:GetServerTimeNow()
end

local function removeMember(player: Player)
	local squad = membership[player]
	membership[player] = nil
	player:SetAttribute("SquadId", nil)
	player:SetAttribute("SquadLeader", false)
	if squad == nil then
		return
	end
	local index = table.find(squad.Members, player)
	if index then
		table.remove(squad.Members, index)
	end
	if #squad.Members == 0 then
		local squadIndex = table.find(squads, squad)
		if squadIndex then
			table.remove(squads, squadIndex)
		end
	else
		squad.Leader = squad.Members[1]
		squad.Leader:SetAttribute("SquadLeader", true)
	end
end

local function assign(player: Player)
	removeMember(player)
	local team = player.Team
	if team == nil or player.Neutral then
		return
	end
	local squad: Squad? = nil
	for _, candidate in ipairs(squads) do
		if candidate.Team == team and #candidate.Members < 4 then
			squad = candidate
			break
		end
	end
	if squad == nil then
		nextId += 1
		squad = { Id = nextId, Team = team, Members = {}, Leader = player }
		table.insert(squads, squad)
	end
	table.insert(squad.Members, player)
	membership[player] = squad
	player:SetAttribute("SquadId", squad.Id)
	player:SetAttribute("SquadLeader", squad.Leader == player)
end

function Service.SameSquad(a: Player, b: Player): boolean
	return membership[a] ~= nil and membership[a] == membership[b]
end

function Service.Award(player: Player, kind: ScoreKind, amount: number)
	if player.Parent ~= Players or amount <= 0 or amount > 1000 then
		return
	end
	local key = "Score" .. kind
	local previous = player:GetAttribute(key)
	player:SetAttribute(key, (if type(previous) == "number" then previous else 0) + amount)
	scoreEvent:Fire(player, kind, amount)
end

function Service.Reveal(spotter: Player, target: Player)
	if not spotter.Team or target.Team == spotter.Team then
		return
	end
	local char = target.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not root or not root:IsA("BasePart") or not hum or hum.Health <= 0 then
		return
	end
	spotted[target] = { Spotter = spotter, Expires = now() + 3 }
	local event = remote
	if not event then
		return
	end
	for _, recipient in ipairs(Players:GetPlayers()) do
		if recipient.Team == spotter.Team then
			event:FireClient(
				recipient,
				{ type = "Enemy", position = root.Position, target = target, expires = now() + 3 }
			)
		end
	end
end

function Service.Decoy(owner: Player, position: Vector3)
	local event = remote
	if not event or not owner.Team then
		return
	end
	for _, recipient in ipairs(Players:GetPlayers()) do
		if recipient.Team and recipient.Team ~= owner.Team then
			event:FireClient(recipient, { type = "Enemy", position = position, expires = now() + 3 })
		end
	end
end

function Service.MarkCombat(player: Player)
	player:SetAttribute("LastCombatAt", now())
end

local function outOfCombat(player: Player): boolean
	local last = player:GetAttribute("LastCombatAt")
	return type(last) ~= "number" or now() - last >= 10
end

local function spawnFrame(player: Player, targetId: string, beacon: boolean): CFrame?
	local squad = membership[player]
	if squad == nil then
		return nil
	end
	if beacon then
		for _, entity in ipairs(CollectionService:GetTagged("SpawnBeacon")) do
			if
				entity:IsA("BasePart")
				and entity:GetAttribute("SquadId") == squad.Id
				and entity:GetAttribute("TeamName") == squad.Team.Name
				and entity:GetAttribute("EntityId") == targetId
				and (entity:GetAttribute("EMPDisabledUntil") or 0) <= now()
			then
				return entity.CFrame + Vector3.new(0, 4, 0)
			end
		end
	else
		for _, ally in ipairs(squad.Members) do
			if ally ~= player and tostring(ally.UserId) == targetId and outOfCombat(ally) then
				local char = ally.Character
				local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
				local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
				if root and root:IsA("BasePart") and hum and hum.Health > 0 then
					return root.CFrame + Vector3.new(3, 2, 0)
				end
			end
		end
	end
	return nil
end

local respawning: { [Player]: boolean } = {}
local function respawn(player: Player, id: string, beacon: boolean)
	local char = player.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if respawning[player] or (hum and hum.Health > 0) or not spawnFrame(player, id, beacon) then
		return
	end
	respawning[player] = true
	task.spawn(function()
		local ok, err = pcall(function()
			player:LoadCharacterAsync()
			local frame = spawnFrame(player, id, beacon)
			local newChar = player.Character
			if frame and newChar then
				newChar:PivotTo(frame)
			end
		end)
		respawning[player] = nil
		if not ok then
			warn("[SquadSpotService] Respawn: " .. tostring(err))
		end
	end)
end

local function handle(player: Player, raw: unknown)
	if type(raw) ~= "table" then
		return
	end
	local payload = raw :: { [string]: unknown }
	local kind, pos, id = payload.type, payload.targetPos, payload.targetId
	if type(kind) ~= "string" or typeof(pos) ~= "Vector3" or (id ~= nil and type(id) ~= "string") then
		return
	end
	local position = pos :: Vector3
	if position.Magnitude ~= position.Magnitude or position.Magnitude > 100000 then
		return
	end
	local stamp = os.clock()
	if stamp - (lastRequest[player] or -math.huge) < 1.5 then
		return
	end
	lastRequest[player] = stamp
	if kind == "SpawnAlly" or kind == "SpawnBeacon" then
		if type(id) == "string" then
			respawn(player, id, kind == "SpawnBeacon")
		end
		return
	end
	local char = player.Character
	local head = if char then char:FindFirstChild("Head") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not head or not head:IsA("BasePart") or not hum or hum.Health <= 0 then
		return
	end
	local direction = position - head.Position
	if direction.Magnitude > 300 or direction.Magnitude < 0.1 then
		return
	end
	local params = RaycastUtil.CreateParams({ char :: Model })
	local hit = workspace:Raycast(head.Position, direction.Unit * (direction.Magnitude + 0.5), params)
	if hit == nil then
		return
	end
	local targetPos = hit.Position
	local squad = membership[player]
	if kind == "Order" then
		local objectives = workspace:FindFirstChild("Objectives")
		if not squad or squad.Leader ~= player or not objectives or not hit.Instance:IsDescendantOf(objectives) then
			return
		end
		Service.Award(player, "OnOrder", 50)
	elseif kind ~= "Spot" then
		return
	end
	local target = hit.Instance:FindFirstAncestorOfClass("Model")
	local targetPlayer = if target then Players:GetPlayerFromCharacter(target) else nil
	if
		kind == "Spot"
		and targetPlayer
		and targetPlayer ~= player
		and player.Team ~= nil
		and targetPlayer.Team ~= player.Team
	then
		spotted[targetPlayer] = { Spotter = player, Expires = now() + 3 }
	end
	if targetPlayer and (targetPlayer == player or (player.Team ~= nil and targetPlayer.Team == player.Team)) then
		if kind == "Spot" then
			kind = "Ping"
		end
	elseif
		kind == "Spot"
		and (
			targetPlayer ~= nil
			or CollectionService:HasTag(hit.Instance, "Vehicle")
			or (
				target ~= nil
				and (CollectionService:HasTag(target, "Vehicle") or target:GetAttribute("VehicleId") ~= nil)
			)
		)
	then
		kind = "Enemy"
	end
	local event = remote
	if not event then
		return
	end
	for _, recipient in ipairs(Players:GetPlayers()) do
		if
			player.Team ~= nil
			and recipient.Team == player.Team
			and (kind ~= "Order" or Service.SameSquad(player, recipient))
		then
			event:FireClient(
				recipient,
				{ type = kind, position = targetPos, target = targetPlayer, expires = now() + 3 }
			)
		end
	end
end

function Service.Init()
	if scope then
		return
	end
	scope = Trove.new() :: Cleanup
	remote = Remotes.GetRemoteEvent("Squad_SpotOrOrder")
end

function Service.Start()
	Service.Init()
	local trove = scope :: Cleanup
	local function bind(player: Player)
		local child = Trove.new() :: Cleanup
		playerScopes[player] = child
		assign(player)
		child:Connect(player:GetPropertyChangedSignal("Team"), function()
			assign(player)
		end)
		child:Connect(player:GetPropertyChangedSignal("Neutral"), function()
			assign(player)
		end)
		local function character(char: Model)
			local hum = char:WaitForChild("Humanoid", 5)
			if hum and hum:IsA("Humanoid") then
				child:Connect(hum.Died, function()
					local mark = spotted[player]
					spotted[player] = nil
					if mark and mark.Expires >= now() and mark.Spotter.Parent == Players then
						Service.Award(mark.Spotter, "OnSpotAssist", 25)
					end
				end)
				local previous = hum.Health
				child:Connect(hum.HealthChanged, function(value: unknown)
					local health = value :: number
					if health < previous then
						Service.MarkCombat(player)
					end
					previous = health
				end)
			end
		end
		child:Connect(player.CharacterAdded, function(char: unknown)
			character(char :: Model)
		end)
		if player.Character then
			task.spawn(character, player.Character)
		end
	end
	trove:Connect((remote :: RemoteEvent).OnServerEvent, function(p: unknown, payload: unknown)
		handle(p :: Player, payload)
	end)
	trove:Connect(Remotes.GetRemoteEvent("Combat_Fire").OnServerEvent, function(p: unknown)
		Service.MarkCombat(p :: Player)
	end)
	trove:Connect(Players.PlayerAdded, function(p: unknown)
		bind(p :: Player)
	end)
	trove:Connect(Players.PlayerRemoving, function(p: unknown)
		local player = p :: Player
		removeMember(player)
		if playerScopes[player] then
			playerScopes[player]:Destroy()
			playerScopes[player] = nil
		end
		lastRequest[player] = nil
		spotted[player] = nil
		respawning[player] = nil
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		bind(player)
	end
end

function Service.Shutdown()
	for _, child in pairs(playerScopes) do
		child:Destroy()
	end
	table.clear(playerScopes)
	table.clear(membership)
	table.clear(squads)
	table.clear(lastRequest)
	table.clear(spotted)
	table.clear(respawning)
	if scope then
		scope:Destroy()
		scope = nil
	end
	remote = nil
end

return table.freeze(Service)
