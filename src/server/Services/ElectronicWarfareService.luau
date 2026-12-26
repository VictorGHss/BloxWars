--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
local Trove = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Trove"))
local Squad = require(script.Parent:WaitForChild("SquadSpotService"))

type Cleanup = {
	Connect: (self: Cleanup, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: Cleanup, object: T, method: string?) -> T,
	Destroy: (self: Cleanup) -> (),
}
export type Callbacks = {
	OnEMP: ((number, Player) -> ())?,
	OnHack: ((Team) -> ())?,
}
type ActionHandler = (Player, { [string]: unknown }) -> ()

local Service = {}
local callbacks: { [Instance]: Callbacks } = {}
local scope: Cleanup? = nil
local actionHandler: ActionHandler? = nil
local started = false

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function numberAttribute(entity: Instance, key: string): number
	local value = entity:GetAttribute(key)
	return if type(value) == "number" then value else 0
end

local function invokeEvent(entity: Instance, name: string, ...: unknown)
	local event = entity:FindFirstChild(name)
	if event and event:IsA("BindableEvent") then
		event:Fire(...)
	end
end

function Service.Register(entity: Instance, handlers: Callbacks)
	callbacks[entity] = handlers
	CollectionService:AddTag(entity, "ElectronicEntity")
end

function Service.Unregister(entity: Instance)
	callbacks[entity] = nil
end

function Service.SetActionHandler(handler: ActionHandler?)
	actionHandler = handler
end

function Service.FindEntity(instance: Instance): Instance?
	local current: Instance? = instance
	while current and current ~= workspace do
		if CollectionService:HasTag(current, "ElectronicEntity") then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function positionOf(entity: Instance): Vector3?
	if entity:IsA("BasePart") then
		return entity.Position
	end
	if entity:IsA("Model") then
		return entity:GetPivot().Position
	end
	return nil
end

function Service.ApplyEMP(attacker: Player, position: Vector3, radius: number, duration: number)
	local seconds = math.clamp(duration, 4, 6)
	local untilTime = serverNow() + seconds
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= attacker and (attacker.Team == nil or player.Team ~= attacker.Team) then
			local character = player.Character
			local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
			if root and root:IsA("BasePart") and (root.Position - position).Magnitude <= radius then
				player:SetAttribute("EMPStaticUntil", math.max(numberAttribute(player, "EMPStaticUntil"), untilTime))
				player:SetAttribute(
					"GadgetsDisabledUntil",
					math.max(numberAttribute(player, "GadgetsDisabledUntil"), untilTime)
				)
			end
		end
	end
	for _, entity in ipairs(CollectionService:GetTagged("ElectronicEntity")) do
		local point = positionOf(entity)
		if point and (point - position).Magnitude <= radius then
			entity:SetAttribute("EMPDisabledUntil", math.max(numberAttribute(entity, "EMPDisabledUntil"), untilTime))
			if entity:GetAttribute("VehicleId") ~= nil or CollectionService:HasTag(entity, "Vehicle") then
				entity:SetAttribute(
					"EMPMobilitySlowUntil",
					math.max(numberAttribute(entity, "EMPMobilitySlowUntil"), serverNow() + 2.5)
				)
			end
			local handler = callbacks[entity]
			if handler and handler.OnEMP then
				handler.OnEMP(seconds, attacker)
			end
			invokeEvent(entity, "OnEMP", seconds, attacker)
		end
	end
end

function Service.Hack(attacker: Player, entity: Instance): boolean
	local team = attacker.Team
	if not team or not CollectionService:HasTag(entity, "ElectronicEntity") then
		return false
	end
	if entity:GetAttribute("TeamName") == team.Name then
		return false
	end
	local kind = entity:GetAttribute("ElectronicKind")
	if kind == "TrophySystem" then
		if numberAttribute(entity, "EMPDisabledUntil") > serverNow() then
			return false
		end
		entity:SetAttribute("EMPDisabledUntil", serverNow() + 30)
	elseif kind == "M15" or kind == "SLAM" or kind == "Claymore" or kind == "Sentinel" then
		entity:SetAttribute("TeamName", team.Name)
	else
		return false
	end
	local handler = callbacks[entity]
	if handler and handler.OnHack then
		handler.OnHack(team)
	end
	invokeEvent(entity, "OnHack", team)
	Squad.Award(attacker, "OnHack", 50)
	return true
end

function Service.Designate(attacker: Player, entity: Instance): boolean
	if entity == workspace or entity.Parent == nil then
		return false
	end
	local teamName = entity:GetAttribute("TeamName")
	if entity:IsA("Model") then
		local targetPlayer = Players:GetPlayerFromCharacter(entity)
		if
			targetPlayer and (targetPlayer == attacker or (attacker.Team ~= nil and targetPlayer.Team == attacker.Team))
		then
			return false
		end
	end
	if attacker.Team and teamName == attacker.Team.Name then
		return false
	end
	entity:SetAttribute(
		"LaserDesignatedUntil",
		math.max(numberAttribute(entity, "LaserDesignatedUntil"), serverNow() + 8)
	)
	entity:SetAttribute("LaserDesignatedTeam", if attacker.Team then attacker.Team.Name else "")
	return true
end

function Service.Init()
	if scope then
		return
	end
	scope = Trove.new() :: Cleanup
end

function Service.Start()
	Service.Init()
	if started then
		return
	end
	started = true
	local trove = scope :: Cleanup
	trove:Connect(Remotes.GetRemoteEvent("EW_Action").OnServerEvent, function(p: unknown, raw: unknown)
		if type(raw) ~= "table" then
			return
		end
		local handler = actionHandler
		if handler then
			handler(p :: Player, raw :: { [string]: unknown })
		end
	end)
	trove:Connect(CollectionService:GetInstanceRemovedSignal("ElectronicEntity"), function(entity: unknown)
		callbacks[entity :: Instance] = nil
	end)
end

function Service.Shutdown()
	if scope then
		scope:Destroy()
		scope = nil
	end
	table.clear(callbacks)
	actionHandler = nil
	started = false
end

return table.freeze(Service)
