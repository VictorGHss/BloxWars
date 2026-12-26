--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
local Classes = require(Shared:WaitForChild("Config"):WaitForChild("ClassesConfig"))
local RaycastUtil = require(Shared:WaitForChild("Util"):WaitForChild("RaycastUtil"))
local Tuning = require(Shared:WaitForChild("Movement"):WaitForChild("Tuning"))
local Trove = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Trove"))
local Squad = require(script.Parent:WaitForChild("SquadSpotService"))
local EW = require(script.Parent:WaitForChild("ElectronicWarfareService"))

type Cleanup = {
	Connect: (self: Cleanup, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: Cleanup, object: T, method: string?) -> T,
	Destroy: (self: Cleanup) -> (),
}
type Loadout = {
	Class: string,
	Slots: { string },
	Charges: { [string]: number },
	Ready: { [string]: number },
	LastUse: { [string]: number },
	BaseCooldown: { [string]: number },
}
type Drone = { Part: BasePart, LastUpdate: number, Scope: Cleanup }
type Cable = {
	Part: BasePart,
	Start: BasePart,
	Finish: BasePart,
	Owner: Player,
	Health: number,
	Scope: Cleanup,
	Riders: { [Player]: { Destination: Vector3, Expires: number } },
}
type LogicalAnchor = { MemberId: string, CellId: number, LocalPoint: Vector3 }
type HookSession = { Seq: number, Epoch: number, RailId: string?, PullId: string? }
type PullSession = { Id: string, Caster: Player, Target: Player, Expires: number }

local Service = {}
local scope: Cleanup? = nil
local started = false
local states: { [Player]: Loadout } = {}
local drones: { [Player]: Drone } = {}
local cables: { [BasePart]: Cable } = {}
local hookAnchors: { [Player]: Cleanup } = {}
local hookSessions: { [Player]: HookSession } = {}
local lastHookSeq: { [Player]: number } = {}
local lastHookIntent: { [Player]: number } = {}
local spawnEpochs: { [Player]: number } = {}
local pulls: { [string]: PullSession } = {}
local voxelGrids: { [string]: Vector3 } = {}
local lastMovementState: { [Player]: string } = {}
local reviveLocks: { [Player]: boolean } = {}
local requestTimes: { [Player]: number } = {}
local instances = Instance.new("Folder")
instances.Name = "Sprint3Gadgets"

local tactical = { "FragM67", "MedStim", "ThrowingKnife" }
local maxCharges: { [string]: number } = {
	RevivePistol = 3,
	Defibrillator = 1,
	MedBag = 3,
	MedCrate = 1,
	GrenadeLauncher = 3,
	ModularLadder = 2,
	ZipHook = 1,
	RepairTool = 1,
	RPG7 = 3,
	Stinger = 2,
	Javelin = 2,
	MBTLAW = 2,
	ATMine = 3,
	BreachCharge = 2,
	AutoTurret = 1,
	VehicleSupply = 1,
	AmmoCrate = 1,
	AmmoBag = 3,
	TrophySystem = 1,
	Mortar = 3,
	AirburstLauncher = 3,
	MountedMG = 1,
	C4 = 3,
	Claymore = 2,
	SpawnBeacon = 1,
	HackerDrone = 1,
	EMPGrenade = 1,
	BidirectionalZipline = 2,
	LaserDesignator = 1,
	FlareGun = 3,
	TracerDart = 2,
	SniperDecoy = 2,
	FragM67 = 1,
	MedStim = 1,
	ThrowingKnife = 1,
}
local defaultSlots: { [string]: { string } } = {
	Assault = { "ZipHook", "RevivePistol" },
	Engineer = { "RPG7", "ATMine" },
	Support = { "AmmoCrate", "C4" },
	Recon = { "BidirectionalZipline", "HackerDrone" },
}
local extraClass: { [string]: { string } } = {
	Assault = {},
	Engineer = { "MBTLAW", "VehicleSupply" },
	Support = {},
	Recon = {},
}
local variants: { [string]: { string } } = {
	GrenadeLauncher = { "Smoke", "HE", "Incendiary" },
	ATMine = { "M15", "SLAM", "PTKM-1R" },
	Javelin = { "Javelin", "MBTLAW" },
	TrophySystem = { "GPDIS", "MP-APS" },
	C4 = { "C4", "C5" },
}
local cooldowns: { [string]: number } = {
	Defibrillator = 2,
	RevivePistol = 1,
	MedBag = 2,
	MedCrate = 15,
	GrenadeLauncher = 2,
	ModularLadder = 4,
	ZipHook = 7,
	RepairTool = 1,
	RPG7 = 2,
	Stinger = 3,
	Javelin = 3,
	MBTLAW = 3,
	ATMine = 2,
	BreachCharge = 3,
	AutoTurret = 15,
	VehicleSupply = 15,
	AmmoCrate = 15,
	AmmoBag = 2,
	TrophySystem = 15,
	Mortar = 3,
	AirburstLauncher = 2,
	MountedMG = 10,
	C4 = 2,
	Claymore = 3,
	SpawnBeacon = 15,
	HackerDrone = 8,
	EMPGrenade = 6,
	BidirectionalZipline = 3,
	LaserDesignator = 1,
	FlareGun = 2,
	TracerDart = 2,
	SniperDecoy = 4,
	FragM67 = 5,
	MedStim = 5,
	ThrowingKnife = 1,
}
local reusable: { [string]: boolean } = {
	Defibrillator = true,
	RepairTool = true,
	ZipHook = true,
	LaserDesignator = true,
	HackerDrone = true,
	MountedMG = true,
}
local sequence = 0

local function clock(): number
	return workspace:GetServerTimeNow()
end

local function attrNumber(instance: Instance, name: string): number
	local value = instance:GetAttribute(name)
	return if type(value) == "number" then value else 0
end

local function characterParts(player: Player): (Model?, Humanoid?, BasePart?)
	local char = player.Character
	if not char then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	return char, hum, if root and root:IsA("BasePart") then root else nil
end

local function classOf(player: Player): string
	local value = player:GetAttribute("SoldierClass")
	if value == "Assault" or value == "Engineer" or value == "Support" or value == "Recon" then
		return value
	end
	return "Assault"
end

local function allowed(class: string, id: string): boolean
	if id == "FreeFortifications" then
		return false
	end
	local config = Classes.Classes[class :: "Assault" | "Engineer" | "Support" | "Recon"]
	return config ~= nil and (table.find(config.Gadgets, id) ~= nil or table.find(extraClass[class] or {}, id) ~= nil)
end

local playtestGadgets: { [string]: boolean } = {
	ZipHook = true,
	RPG7 = true,
	FragM67 = true,
	GrenadeLauncher = true,
	BidirectionalZipline = true,
}

local function playtestEnabled(): boolean
	return RunService:IsStudio() and workspace:GetAttribute("BloxPlaytestMode") == true
end

local function effectiveCooldown(id: string, base: number): number
	if playtestEnabled() and playtestGadgets[id] then
		return if id == "ZipHook" then 0.25 else 0.5
	end
	return base
end

local function startCooldown(state: Loadout, id: string, base: number)
	local stamp = clock()
	state.LastUse[id] = stamp
	state.BaseCooldown[id] = base
	state.Ready[id] = stamp + effectiveCooldown(id, base)
end

local function sync(player: Player, state: Loadout)
	for index, id in ipairs(state.Slots) do
		player:SetAttribute("GadgetSlot" .. index, id)
		player:SetAttribute("GadgetCharges" .. index, state.Charges[id] or 0)
		player:SetAttribute("GadgetReadyAt" .. index, state.Ready[id] or 0)
	end
end

local function stateFor(player: Player): Loadout
	local class = classOf(player)
	local existing = states[player]
	if existing and existing.Class == class then
		return existing
	end
	local defaults = defaultSlots[class]
	local state: Loadout = {
		Class = class,
		Slots = { defaults[1], defaults[2], tactical[1] },
		Charges = {},
		Ready = {},
		LastUse = {},
		BaseCooldown = {},
	}
	for _, id in ipairs(state.Slots) do
		state.Charges[id] = maxCharges[id] or 1
	end
	states[player] = state
	for slot in ipairs(state.Slots) do
		player:SetAttribute("GadgetVariant" .. slot, nil)
	end
	sync(player, state)
	return state
end

local function idFor(): string
	sequence += 1
	return tostring(sequence) .. "-" .. HttpService:GenerateGUID(false)
end

local function partAt(name: string, position: Vector3, size: Vector3, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Position = position
	part.Anchored = true
	part.CanCollide = false
	part.Color = color
	part.Material = Enum.Material.Metal
	part.Parent = instances
	return part
end

local function identify(part: Instance): Player?
	local model = part:FindFirstAncestorOfClass("Model")
	return if model then Players:GetPlayerFromCharacter(model) else nil
end

local function friendly(a: Player, b: Player): boolean
	return a == b or (a.Team ~= nil and a.Team == b.Team)
end

local function hitAt(player: Player, position: Vector3, range: number): RaycastResult?
	local char, _, root = characterParts(player)
	if not char or not root then
		return nil
	end
	local delta = position - root.Position
	if delta.Magnitude < 0.01 or delta.Magnitude > range then
		return nil
	end
	return workspace:Raycast(root.Position, delta.Unit * (delta.Magnitude + 1), RaycastUtil.CreateParams({ char }))
end

local function setOwner(part: BasePart, player: Player, kind: string)
	part:SetAttribute("EntityId", idFor())
	part:SetAttribute("OwnerUserId", player.UserId)
	part:SetAttribute("TeamName", if player.Team then player.Team.Name else "")
	part:SetAttribute("SquadId", player:GetAttribute("SquadId"))
	part:SetAttribute("ElectronicKind", kind)
end

local function active(entity: Instance): boolean
	return attrNumber(entity, "EMPDisabledUntil") <= clock()
end

local function resupply(owner: Player, target: Player, full: boolean)
	local state = stateFor(target)
	for _, id in ipairs(state.Slots) do
		if id ~= "RevivePistol" or full then
			state.Charges[id] = maxCharges[id] or 1
		end
	end
	if full then
		target:SetAttribute("ReserveRefillAt", clock())
	end
	sync(target, state)
	if target ~= owner then
		Squad.Award(owner, "OnResupply", 15)
	end
end

local function nearbyPlayers(position: Vector3, radius: number, callback: (Player, Humanoid) -> ())
	for _, target in ipairs(Players:GetPlayers()) do
		local _, hum, root = characterParts(target)
		if hum and root and (root.Position - position).Magnitude <= radius then
			callback(target, hum)
		end
	end
end

local function heal(owner: Player, target: Player, hum: Humanoid, amount: number)
	if friendly(owner, target) and hum.Health > 0 then
		hum.Health = math.min(hum.MaxHealth, hum.Health + amount)
	end
end

local function revive(owner: Player, target: Player, fraction: number): boolean
	if not friendly(owner, target) or owner == target or reviveLocks[target] then
		return false
	end
	local char, hum, root = characterParts(target)
	if not char or not hum or not root or hum.Health > 0 then
		return false
	end
	local deathAt = target:GetAttribute("DeathAt")
	if type(deathAt) ~= "number" or clock() - deathAt > 10 then
		return false
	end
	local frame = root.CFrame
	reviveLocks[target] = true
	task.spawn(function()
		local ok, err = pcall(function()
			if target.Character ~= char or target.Parent ~= Players then
				return
			end
			target:LoadCharacterAsync()
			local newChar, newHum = characterParts(target)
			if newChar and newHum and newHum.Health > 0 then
				newChar:PivotTo(frame + Vector3.new(0, 2, 0))
				newHum.Health = newHum.MaxHealth * fraction
				Squad.Award(owner, "OnRevive", 100)
			end
		end)
		reviveLocks[target] = nil
		if not ok then
			warn("[GadgetService] Revive: " .. tostring(err))
		end
	end)
	return true
end

local function areaDamage(owner: Player, position: Vector3, radius: number, damage: number)
	nearbyPlayers(position, radius, function(target: Player, hum: Humanoid)
		if not friendly(owner, target) and hum.Health > 0 then
			hum:TakeDamage(damage)
			Squad.MarkCombat(target)
		end
	end)
end

local function deploy(player: Player, position: Vector3, kind: string, electronic: boolean, lifetime: number): BasePart
	local part =
		partAt(kind, position + Vector3.new(0, 0.6, 0), Vector3.new(1.5, 1.2, 1.5), Color3.fromRGB(85, 115, 105))
	setOwner(part, player, kind)
	if electronic then
		CollectionService:AddTag(part, "ElectronicEntity")
	end
	CollectionService:AddTag(part, kind)
	Debris:AddItem(part, lifetime)
	return part
end

local function stopDrone(player: Player)
	local drone = drones[player]
	if not drone then
		return
	end
	drones[player] = nil
	drone.Scope:Destroy()
	local remote = Remotes.GetRemoteEvent("EW_Action")
	remote:FireClient(player, { kind = "DroneOff" })
end

local Loadout = require(script.Parent:WaitForChild("LoadoutPlusService"))
local Weapons = require(Shared:WaitForChild("Config"):WaitForChild("WeaponsConfig"))
local Destruction = require(script.Parent:WaitForChild("DestructionService"))

type Device = {
	Owner: Player,
	Kind: string,
	Expires: number,
	Next: number,
	Model: Model?,
	Light: PointLight?,
	ArmedAt: number?,
}
local deployed: { [BasePart]: Device } = {}
local VehicleService = require(script.Parent:WaitForChild("VehicleService"))

local function isMine(kind: string): boolean
	return kind == "M15" or kind == "SLAM" or kind == "PTKM-1R" or kind == "Claymore"
end

local function removeDevice(part: BasePart, entry: Device)
	deployed[part] = nil
	if entry.Model then
		entry.Model:Destroy()
	else
		part:Destroy()
	end
end

local function feedback(player: Player, message: string)
	local remote = Remotes.GetRemoteEvent("EW_Action")
	remote:FireClient(player, { kind = "GadgetFeedback", message = message })
end

local function vehicleModel(part: BasePart): Model?
	local model = part:FindFirstAncestorOfClass("Model")
	if model and (model:GetAttribute("VehicleId") ~= nil or CollectionService:HasTag(model, "Vehicle")) then
		return model
	end
	return nil
end

local function vehicleTeam(vehicle: Model): string?
	local teamName = vehicle:GetAttribute("TeamName") or vehicle:GetAttribute("Team")
	if type(teamName) == "string" and teamName ~= "" and teamName ~= "Neutral" then
		return teamName
	end
	for _, child in ipairs(vehicle:GetChildren()) do
		if child:IsA("Seat") or child:IsA("VehicleSeat") then
			local occupant = child.Occupant
			local character = if occupant then occupant.Parent else nil
			if character and character:IsA("Model") then
				local driver = Players:GetPlayerFromCharacter(character)
				if driver and driver.Team then
					return driver.Team.Name
				end
			end
		end
	end
	return nil
end
local deathScopes: { [Player]: Cleanup } = {}

local function isMovingTestVehicle(vehicle: Model, chassis: BasePart): boolean
	local testRange = workspace:FindFirstChild("TestRange")
	local assignedTeam = vehicle:GetAttribute("TeamName") or vehicle:GetAttribute("Team")
	return testRange ~= nil
		and chassis.AssemblyLinearVelocity.Magnitude > 2
		and (
			vehicle:IsDescendantOf(testRange)
			or vehicle:GetAttribute("TestRangeGenerated") == true
			or assignedTeam == nil
			or assignedTeam == "Neutral"
		)
end

local function registerDevice(
	player: Player,
	position: Vector3,
	kind: string,
	electronic: boolean,
	lifetime: number
): BasePart
	local part = deploy(player, position, kind, electronic, lifetime)
	deployed[part] = { Owner = player, Kind = kind, Expires = clock() + lifetime, Next = clock() + 1 }
	return part
end

local function refill(owner: Player, target: Player, full: boolean)
	resupply(owner, target, full)
	local loadout = Loadout.GetState(target)
	if loadout then
		local weapon = Weapons.Get(loadout.WeaponId)
		if weapon then
			loadout.ReserveAmmo = weapon.ReserveAmmo
			Loadout.SyncAmmo(target)
		end
	end
end

local function blast(
	player: Player,
	position: Vector3,
	radius: number,
	damage: number,
	teamName: string?,
	gadget: boolean?,
	sourceType: string?
)
	if teamName then
		nearbyPlayers(position, radius, function(target: Player, hum: Humanoid)
			if target.Team and target.Team.Name ~= teamName and hum.Health > 0 then
				hum:TakeDamage(damage)
				Squad.MarkCombat(target)
			end
		end)
	else
		areaDamage(player, position, radius, damage)
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { instances }
	local damagedVehicles: { [Model]: boolean } = {}
	local friendlyTeam = teamName or (if player.Team then player.Team.Name else "")
	for _, part in ipairs(workspace:GetPartBoundsInRadius(position, radius, params)) do
		local vehicle = vehicleModel(part)
		if vehicle and not damagedVehicles[vehicle] then
			damagedVehicles[vehicle] = true
			local id = vehicle:GetAttribute("VehicleId")
			local direction = vehicle:GetPivot().Position - position
			local testTarget = gadget and isMovingTestVehicle(vehicle, vehicle.PrimaryPart or part)
			if type(id) == "string" and (vehicleTeam(vehicle) ~= friendlyTeam or testTarget) then
				VehicleService.ApplyDamage(
					id,
					damage,
					if direction.Magnitude > 0.01 then direction.Unit else Vector3.yAxis,
					player,
					true
				)
			end
		end
		if part:GetAttribute("DestructibleChunk") == true and not gadget and sourceType == nil then
			Destruction.ApplyAuthoritativeDamage(part, damage * 2, "Explosive", player, part.Position)
		end
	end
	if sourceType ~= nil then
		Destruction.ApplyExplosion(position, radius, damage * 2, player, sourceType)
	elseif gadget then
		local applyExplosion = (Destruction :: { [string]: unknown }).ApplyExplosion
		if type(applyExplosion) == "function" then
			local apply = applyExplosion :: (Vector3, number, number, Player, string) -> ()
			apply(position, 7, 180, player, "Explosive")
		else
			for _, part in ipairs(workspace:GetPartBoundsInRadius(position, 7, params)) do
				if part:GetAttribute("DestructibleChunk") == true or part:GetAttribute("StructuralColumn") == true then
					Destruction.ApplyAuthoritativeDamage(part, 180, "Explosive", player, part.Position)
				end
			end
		end
	end
	for part in pairs(deployed) do
		if
			part.Parent
			and part:GetAttribute("ExplosiveGadget") == true
			and (part.Position - position).Magnitude <= radius
		then
			part:SetAttribute("HP", 0)
		end
	end
	local flash = partAt("Effect", position, Vector3.one * 0.5, Color3.fromRGB(255, 175, 75))
	flash.Shape = Enum.PartType.Ball
	flash.Material = Enum.Material.Neon
	flash.CanQuery = false
	TweenService:Create(flash, TweenInfo.new(0.35), { Size = Vector3.one * radius * 1.5, Transparency = 1 }):Play()
	Debris:AddItem(flash, 0.4)
end

local function detonateDevice(part: BasePart, entry: Device, attacker: Player?)
	if deployed[part] ~= entry or not part.Parent or not instances.Parent then
		return
	end
	local position = part.Position
	removeDevice(part, entry)
	local owner = attacker or entry.Owner
	local teamName = if owner.Team then owner.Team.Name else nil
	blast(
		owner,
		position,
		if entry.Kind == "C4" then 16 else 12,
		if entry.Kind == "C4" then 100 else 90,
		teamName,
		true
	)
end

local function makeExplosive(part: BasePart, entry: Device, facing: Vector3)
	part:SetAttribute("MaxHP", 25)
	part:SetAttribute("HP", 25)
	part:SetAttribute("ExplosiveGadget", true)
	part:SetAttribute("ExplodableByShot", true)
	part.CFrame = CFrame.lookAlong(part.Position, facing)

	-- CombatService validates shots against Humanoids. This receiver uses that path
	-- and signals the device without generating a soldier death or kill feed.
	local model = Instance.new("Model")
	model.Name = entry.Kind
	entry.Model = model
	model.Parent = instances
	part.Parent = model
	model.PrimaryPart = part
	local receiver = Instance.new("Humanoid")
	receiver.RequiresNeck = false
	receiver.BreakJointsOnDeath = false
	receiver.EvaluateStateMachine = false
	receiver.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	receiver.MaxHealth = 10000
	receiver.Health = receiver.MaxHealth
	receiver.Parent = model
	-- These signals are owned by the model and its receiver; destroying the model
	-- disconnects them together with the device.
	receiver.HealthChanged:Connect(function(health)
		if health < receiver.MaxHealth and deployed[part] == entry then
			part:SetAttribute("HP", 0)
		end
	end)
	part:GetAttributeChangedSignal("HP"):Connect(function()
		if attrNumber(part, "HP") < 25 then
			-- Defer chain reactions so a dense group of charges cannot recurse.
			task.defer(detonateDevice, part, entry, nil)
		end
	end)

	if isMine(entry.Kind) then
		entry.ArmedAt = clock() + 1
		part:SetAttribute("Armed", false)
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 55, 48)
		light.Range = 5
		light.Brightness = 1.5
		light.Parent = part
		entry.Light = light
	end
end

local function projectile(player: Player, position: Vector3, kind: string)
	local _, _, root = characterParts(player)
	if not root then
		return
	end
	local start = root.Position + Vector3.new(0, 1, 0)
	local orb = partAt(kind, start, Vector3.one * 0.45, Color3.fromRGB(65, 65, 65))
	orb.Shape = Enum.PartType.Ball
	orb.CanQuery = false
	local travel = math.clamp((position - start).Magnitude / 85, 0.15, 1.5)
	TweenService:Create(orb, TweenInfo.new(travel, Enum.EasingStyle.Linear), { Position = position }):Play()
	Debris:AddItem(orb, travel + 0.1)
	task.delay(travel, function()
		if not instances.Parent then
			return
		end
		for _, device in ipairs(CollectionService:GetTagged("TrophySystem")) do
			local info = deployed[device :: BasePart]
			if
				device:IsA("BasePart")
				and info
				and not friendly(player, info.Owner)
				and active(device)
				and (device.Position - position).Magnitude <= 12
			then
				return
			end
		end
		if kind == "FlareGun" then
			local flare =
				partAt("Flare", position + Vector3.new(0, 8, 0), Vector3.one * 0.5, Color3.fromRGB(255, 75, 45))
			flare.Material = Enum.Material.Neon
			flare.CanQuery = false
			local light = Instance.new("PointLight")
			light.Range = 40
			light.Brightness = 4
			light.Color = flare.Color
			light.Parent = flare
			Debris:AddItem(flare, 8)
			task.spawn(function()
				for _ = 1, 3 do
					if not flare.Parent then
						break
					end
					nearbyPlayers(position, 25, function(target: Player, _hum: Humanoid)
						Squad.Reveal(player, target)
					end)
					task.wait(2)
				end
			end)
		elseif kind == "EMPGrenade" then
			EW.ApplyEMP(player, position, 20, 4.5)
			feedback(player, "PEM acionado")
		elseif kind == "Smoke" then
			local smoke =
				partAt("Smoke", position + Vector3.new(0, 4, 0), Vector3.one * 18, Color3.fromRGB(175, 180, 185))
			smoke.Shape = Enum.PartType.Ball
			smoke.Material = Enum.Material.SmoothPlastic
			smoke.Transparency = 0.35
			smoke.CanQuery = false
			Debris:AddItem(smoke, 8)
		elseif kind == "RPG7" then
			blast(player, position, 12, 65, nil, false, "RPG")
		elseif kind == "Incendiary" then
			local fire = partAt("Incendiary", position, Vector3.new(10, 0.2, 10), Color3.fromRGB(255, 95, 30))
			fire.Material = Enum.Material.Neon
			fire.CanQuery = false
			Debris:AddItem(fire, 5)
			task.spawn(function()
				for _ = 1, 5 do
					if not fire.Parent then
						break
					end
					areaDamage(player, position, 6, 12)
					task.wait(1)
				end
			end)
		else
			blast(player, position, if kind == "FragM67" then 16 else 12, 65)
		end
	end)
end

local function boxBounds(part: BasePart): (Vector3?, Vector3?)
	local key = part:GetAttribute("VoxelBoxKey")
	if type(key) ~= "string" then
		return nil, nil
	end
	local ax, ay, az, bx, by, bz = string.match(key, ":(%d+),(%d+),(%d+)%-(%d+),(%d+),(%d+)")
	if not ax or not ay or not az or not bx or not by or not bz then
		return nil, nil
	end
	return Vector3.new(tonumber(ax) :: number, tonumber(ay) :: number, tonumber(az) :: number),
		Vector3.new(tonumber(bx) :: number, tonumber(by) :: number, tonumber(bz) :: number)
end

local function observeVoxel(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	local memberId = part:GetAttribute("VoxelMemberId")
	local _, upper = boxBounds(part)
	if type(memberId) == "string" and upper ~= nil then
		local prior = voxelGrids[memberId] or Vector3.zero
		voxelGrids[memberId] =
			Vector3.new(math.max(prior.X, upper.X), math.max(prior.Y, upper.Y), math.max(prior.Z, upper.Z))
	end
end

local function resolveLogicalAnchor(part: BasePart, point: Vector3): LogicalAnchor?
	local memberId = part:GetAttribute("VoxelMemberId")
	local lower, upper = boxBounds(part)
	if type(memberId) ~= "string" or lower == nil or upper == nil then
		return nil
	end
	local grid = voxelGrids[memberId]
	if grid == nil or grid.X < upper.X or grid.Y < upper.Y or grid.Z < upper.Z then
		return nil
	end
	local count = upper - lower
	local role = part:GetAttribute("VoxelRole")
	local pitch = if role == "Pillar"
		then Vector3.new(1, 2, 1)
		elseif role == "Slab" then Vector3.new(2, 1, 2)
		else Vector3.new(
			math.clamp(math.round(part.Size.X / count.X), 1, 2),
			2,
			math.clamp(math.round(part.Size.Z / count.Z), 1, 2)
		)
	local relative = part.CFrame:PointToObjectSpace(point) + part.Size / 2
	local cell = Vector3.new(
		math.clamp(lower.X + math.floor(relative.X / pitch.X), lower.X, upper.X - 1),
		math.clamp(lower.Y + math.floor(relative.Y / pitch.Y), lower.Y, upper.Y - 1),
		math.clamp(lower.Z + math.floor(relative.Z / pitch.Z), lower.Z, upper.Z - 1)
	)
	local cellId = cell.X + cell.Y * grid.X + cell.Z * grid.X * grid.Y
	if not Destruction.IsWorldAnchorSolid(memberId, cellId) then
		return nil
	end
	return { MemberId = memberId, CellId = cellId, LocalPoint = lower * pitch + relative }
end

local function watchAnchor(owner: Cleanup, part: BasePart, point: Vector3, onLost: () -> ()): LogicalAnchor?
	local logical = resolveLogicalAnchor(part, point)
	if part:GetAttribute("VoxelMemberId") ~= nil then
		if logical == nil then
			onLost()
			return nil
		end
		local anchor = logical
		local connection = Destruction.OnAnchorInvalidated:Connect(function(memberId: string, cellId: number)
			if
				memberId == anchor.MemberId
				and (cellId == anchor.CellId or cellId < 0)
				and not Destruction.IsWorldAnchorSolid(anchor.MemberId, anchor.CellId)
			then
				onLost()
			end
		end)
		owner:Add(function()
			connection:Disconnect()
		end)
	else
		owner:Connect(part.Destroying, onLost)
		owner:Connect(part.AncestryChanged, function()
			if not part:IsDescendantOf(workspace) then
				onLost()
			end
		end)
	end
	return logical
end

local function resolveCable(part: BasePart): Cable?
	local direct = cables[part]
	if direct ~= nil then
		return direct
	end
	local parent = part.Parent
	if parent ~= nil and parent:IsA("BasePart") then
		return cables[parent]
	end
	return nil
end

local function zipReject(player: Player, reason: string)
	if workspace:GetAttribute("GadgetDiagnostics") == true then
		warn("[Zipline]", player.UserId, reason)
	end
end

local function traverseEndpoints(player: Player, part: BasePart, fromPos: Vector3, toPos: Vector3)
	local cable = cables[part]
	local _, hum, root = characterParts(player)
	if
		not cable
		or not hum
		or not root
		or hum.Health <= 0
		or player:GetAttribute("InVehicleControl") == true
		or hum.SeatPart ~= nil
	then
		zipReject(player, "invalid rider or missing cable")
		return
	end
	local sameTeam = player.Team ~= nil and cable.Owner.Team ~= nil and player.Team == cable.Owner.Team
	if
		player ~= cable.Owner
		and classOf(player) ~= "Recon"
		and not Squad.SameSquad(player, cable.Owner)
		and not sameTeam
	then
		zipReject(player, "rider not eligible")
		return
	end
	if cable.Riders[player] then
		return
	end
	local railId = tostring(part:GetAttribute("RailId"))
	cable.Riders[player] =
		{ Destination = toPos, Expires = clock() + (toPos - fromPos).Magnitude / Tuning.RailMinSpeed + 3 }
	Remotes.GetRemoteEvent("EW_Action"):FireClient(player, {
		kind = "ZiplineCommit",
		startPos = fromPos,
		endPos = toPos,
		railId = railId,
	})
end

local function makeCable(player: Player, start: Vector3, finish: Vector3, a: BasePart, b: BasePart): boolean
	if
		(a:GetAttribute("VoxelMemberId") ~= nil and resolveLogicalAnchor(a, start) == nil)
		or (b:GetAttribute("VoxelMemberId") ~= nil and resolveLogicalAnchor(b, finish) == nil)
	then
		return false
	end
	local owned: { BasePart } = {}
	for cablePart, cable in pairs(cables) do
		if cable.Owner == player then
			table.insert(owned, cablePart)
		end
	end
	if #owned >= 2 then
		local oldest = owned[1]
		if oldest.Parent then
			oldest:Destroy()
		end
	end
	local length = (finish - start).Magnitude
	if length < 1 then
		return false
	end
	local part = partAt("Zipline", (start + finish) / 2, Vector3.new(0.5, 0.5, length), Color3.fromRGB(55, 55, 55))
	part.CFrame = CFrame.lookAt((start + finish) / 2, finish)
	part.Transparency = 0.85
	part:SetAttribute("RailId", idFor())
	local attachmentA = Instance.new("Attachment")
	attachmentA.Parent = part
	attachmentA.WorldPosition = start
	local attachmentB = Instance.new("Attachment")
	attachmentB.Parent = part
	attachmentB.WorldPosition = finish
	local beam = Instance.new("Beam")
	beam.Attachment0 = attachmentA
	beam.Attachment1 = attachmentB
	beam.Width0 = 0.16
	beam.Width1 = 0.16
	beam.Color = ColorSequence.new(Color3.fromRGB(235, 200, 75))
	beam.FaceCamera = true
	beam.Parent = part

	local function makePin(name: string, pos: Vector3): (BasePart, ProximityPrompt)
		local pin = Instance.new("Part")
		pin.Name = name
		pin.Size = Vector3.new(0.8, 1.4, 0.8)
		pin.Color = Color3.fromRGB(235, 190, 55)
		pin.Material = Enum.Material.Metal
		pin.Anchored = true
		pin.CanCollide = false
		pin.CanQuery = true
		pin.CanTouch = false
		pin.Position = pos
		pin:SetAttribute("ZiplineCable", part.Name)
		pin.Parent = part
		CollectionService:AddTag(pin, "Zipline")

		local prompt = Instance.new("ProximityPrompt")
		prompt.ActionText = "Usar Tirolesa"
		prompt.ObjectText = "Tirolesa [E]"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = 0
		prompt.RequiresLineOfSight = false
		prompt.MaxActivationDistance = 10
		prompt.Parent = pin
		return pin, prompt
	end

	local pinStart, promptStart = makePin("PinStart", start)
	local pinEnd, promptEnd = makePin("PinEnd", finish)

	CollectionService:AddTag(part, "Zipline")
	local child = Trove.new() :: Cleanup
	cables[part] = { Part = part, Start = a, Finish = b, Owner = player, Health = 100, Scope = child, Riders = {} }
	child:Add(part)
	child:Add(pinStart)
	child:Add(pinEnd)
	child:Connect(promptStart.Triggered, function(triggerPlayer: unknown)
		if typeof(triggerPlayer) == "Instance" and triggerPlayer:IsA("Player") then
			traverseEndpoints(triggerPlayer, part, start, finish)
		end
	end)
	child:Connect(promptEnd.Triggered, function(triggerPlayer: unknown)
		if typeof(triggerPlayer) == "Instance" and triggerPlayer:IsA("Player") then
			traverseEndpoints(triggerPlayer, part, finish, start)
		end
	end)
	child:Connect(part.Destroying, function()
		local cable = cables[part]
		if cable ~= nil then
			for rider in pairs(cable.Riders) do
				local session = hookSessions[rider]
				if session ~= nil and session.RailId == part:GetAttribute("RailId") then
					hookSessions[rider] = nil
				end
				if rider.Parent == Players then
					Remotes.GetRemoteEvent("EW_Action")
						:FireClient(rider, { kind = "RailEnded", railId = part:GetAttribute("RailId") })
				end
			end
		end
		cables[part] = nil
		task.defer(function()
			child:Destroy()
		end)
	end)
	for _, endpoint in ipairs({ { Part = a, Point = start }, { Part = b, Point = finish } }) do
		watchAnchor(child, endpoint.Part, endpoint.Point, function()
			if part.Parent then
				part:Destroy()
			end
		end)
	end
	return true
end

local function clearHookAnchor(player: Player)
	local anchorScope = hookAnchors[player]
	if anchorScope ~= nil then
		hookAnchors[player] = nil
		anchorScope:Destroy()
	end
end

local function computeZiplineSpan(part: BasePart, refPos: Vector3): (Vector3, Vector3, Vector3)
	local a = part.CFrame:PointToWorldSpace(Vector3.new(0, 0, -part.Size.Z / 2))
	local b = part.CFrame:PointToWorldSpace(Vector3.new(0, 0, part.Size.Z / 2))
	local segment = b - a
	local segDot = segment:Dot(segment)
	local alpha = if segDot > 1e-4 then math.clamp((refPos - a):Dot(segment) / segDot, 0, 1) else 0
	local closest = a + segment * alpha
	local destination = if alpha < 0.5 then b else a
	return closest, destination, a
end

local function traverse(player: Player, part: BasePart)
	local cable = resolveCable(part)
	local targetCable = if cable ~= nil then cable.Part else part
	local _, hum, root = characterParts(player)
	if
		not cable
		or not hum
		or not root
		or hum.Health <= 0
		or player:GetAttribute("InVehicleControl") == true
		or hum.SeatPart ~= nil
	then
		zipReject(player, "invalid rider or missing cable")
		return
	end
	local sameTeam = player.Team ~= nil and cable.Owner.Team ~= nil and player.Team == cable.Owner.Team
	if
		player ~= cable.Owner
		and classOf(player) ~= "Recon"
		and not Squad.SameSquad(player, cable.Owner)
		and not sameTeam
	then
		return
	end
	local closest, destination = computeZiplineSpan(targetCable, root.Position)
	if (root.Position - closest).Magnitude > 14 then
		zipReject(player, "out of range")
		return
	end
	traverseEndpoints(player, targetCable, closest, destination)
end

local function endHook(player: Player, notify: boolean, reason: string)
	local session = hookSessions[player]
	hookSessions[player] = nil
	if session and session.RailId then
		for _, cable in pairs(cables) do
			if cable.Part:GetAttribute("RailId") == session.RailId then
				cable.Riders[player] = nil
			end
		end
	end
	clearHookAnchor(player)
	if notify and session ~= nil and player.Parent == Players then
		Remotes.GetRemoteEvent("EW_Action"):FireClient(player, {
			kind = "ZipHookRelease",
			actionSeq = session.Seq,
			spawnEpoch = session.Epoch,
			reason = reason,
		})
	end
end

local function endPull(id: string)
	local pull = pulls[id]
	if pull == nil then
		return
	end
	pulls[id] = nil
	local session = hookSessions[pull.Caster]
	if session ~= nil and session.PullId == id then
		endHook(pull.Caster, false, "PullEnded")
	end
	for _, participant in ipairs({ pull.Caster, pull.Target }) do
		if participant.Parent == Players then
			Remotes.GetRemoteEvent("EW_Action"):FireClient(participant, { kind = "EnemyPullEnded", pullId = id })
		end
	end
end

local function resolveZipHook(player: Player, state: Loadout, raw: { [string]: unknown })
	local remote = Remotes.GetRemoteEvent("EW_Action")
	local seq, epoch = raw.actionSeq, raw.spawnEpoch
	local function reject(reason: string)
		remote:FireClient(player, {
			kind = "ZipHookReject",
			actionSeq = seq,
			spawnEpoch = epoch,
			reason = reason,
			readyAt = state.Ready.ZipHook or 0,
		})
	end
	if
		type(seq) ~= "number"
		or seq % 1 ~= 0
		or seq <= 0
		or seq > 9007199254740991
		or type(epoch) ~= "number"
		or epoch ~= spawnEpochs[player]
	then
		reject("InvalidSequence")
		return
	end
	if seq <= (lastHookSeq[player] or 0) then
		reject("StaleSequence")
		return
	end
	lastHookSeq[player] = seq
	if clock() - (lastHookIntent[player] or -math.huge) < 0.06 then
		reject("RateLimited")
		return
	end
	lastHookIntent[player] = clock()
	local char, hum, root = characterParts(player)
	local vehicleState = player:GetAttribute("VehicleState")
	local movementState = lastMovementState[player]
	if
		not char
		or not hum
		or not root
		or hum.Health <= 0
		or hum.SeatPart ~= nil
		or player:GetAttribute("InVehicleControl") == true
		or (vehicleState ~= nil and vehicleState ~= "OnFoot")
		or attrNumber(player, "GadgetsDisabledUntil") > clock()
		or movementState == "Vault"
		or movementState == "Zipline"
		or movementState == "Wingsuit"
		or not table.find(state.Slots, "ZipHook")
	then
		reject("InvalidState")
		return
	end
	if clock() < (state.Ready.ZipHook or 0) then
		reject("Cooldown")
		return
	end
	if typeof(raw.origin) ~= "Vector3" or typeof(raw.direction) ~= "Vector3" then
		reject("InvalidAim")
		return
	end
	local origin, direction = raw.origin :: Vector3, raw.direction :: Vector3
	if
		origin.Magnitude ~= origin.Magnitude
		or direction.Magnitude ~= direction.Magnitude
		or (origin - root.Position).Magnitude > 14
		or direction.Magnitude < 0.01
		or direction.Magnitude > 100
	then
		reject("InvalidAim")
		return
	end
	endHook(player, false, "")
	local hit =
		workspace:Raycast(origin, direction.Unit * Tuning.HookMaxRangeStructure, RaycastUtil.CreateParams({ char }))
	if hit == nil then
		startCooldown(state, "ZipHook", Tuning.HookCooldownMiss)
		sync(player, state)
		reject("NoAnchor")
		return
	end
	local function commit(data: { [string]: unknown })
		hookSessions[player] = {
			Seq = seq,
			Epoch = epoch,
			RailId = if type(data.railId) == "string" then data.railId else nil,
			PullId = if type(data.pullId) == "string" then data.pullId else nil,
		}
		startCooldown(state, "ZipHook", Tuning.HookCooldownHit)
		sync(player, state)
		data.readyAt = state.Ready.ZipHook
		data.kind = "ZipHookCommit"
		data.actionSeq = seq
		data.spawnEpoch = epoch
		remote:FireClient(player, data)
	end
	local distance = (hit.Position - root.Position).Magnitude
	if hit.Instance:IsA("BasePart") then
		local cable = resolveCable(hit.Instance)
		if cable ~= nil then
			local closest, destination = computeZiplineSpan(cable.Part, hit.Position)
			cable.Riders[player] = {
				Destination = destination,
				Expires = clock() + (destination - closest).Magnitude / Tuning.RailMinSpeed + 5,
			}
			commit({
				mode = "Rail",
				startPos = closest,
				endPos = destination,
				railId = cable.Part:GetAttribute("RailId"),
			})
			return
		end
	end
	local target = identify(hit.Instance)
	if target ~= nil then
		local _, targetHum, targetRoot = characterParts(target)
		if
			distance <= Tuning.HookMaxRangeEnemy
			and not friendly(player, target)
			and targetHum ~= nil
			and targetRoot ~= nil
			and lastMovementState[target] ~= "Vault"
			and lastMovementState[target] ~= "Zipline"
			and lastMovementState[target] ~= "Wingsuit"
			and targetHum.Health > 0
			and targetHum.SeatPart == nil
			and attrNumber(target, "EnemyPullImmuneUntil") <= clock()
		then
			local id = idFor()
			pulls[id] = { Id = id, Caster = player, Target = target, Expires = clock() + Tuning.EnemyPullDuration }
			target:SetAttribute("EnemyPullImmuneUntil", clock() + Tuning.EnemyPullImmunity)
			commit({
				mode = "EnemyPull",
				pullId = id,
				targetUserId = target.UserId,
				anchorPos = targetRoot.Position,
				duration = Tuning.EnemyPullDuration,
				closingSpeed = Tuning.EnemyPullClosingSpeed,
				casterShare = Tuning.EnemyPullCasterShare,
				stopDistance = Tuning.EnemyPullStopDistance,
			})
			remote:FireClient(target, {
				kind = "EnemyPullApplied",
				pullId = id,
				casterUserId = player.UserId,
				targetPosition = root.Position,
				duration = Tuning.EnemyPullDuration,
				closingSpeed = Tuning.EnemyPullClosingSpeed,
				share = Tuning.EnemyPullTargetShare,
				stopDistance = Tuning.EnemyPullStopDistance,
				isTarget = true,
			})
			return
		end
	elseif hit.Instance:IsA("BasePart") and distance <= Tuning.HookMaxRangeStructure then
		local part = hit.Instance
		local logical = resolveLogicalAnchor(part, hit.Position)
		if part:GetAttribute("VoxelMemberId") ~= nil and logical == nil then
			reject("InvalidAnchor")
			return
		end
		local anchorScope = Trove.new() :: Cleanup
		hookAnchors[player] = anchorScope
		watchAnchor(anchorScope, part, hit.Position, function()
			endHook(player, true, "AnchorDestroyed")
		end)
		commit({
			mode = "WorldAnchor",
			anchorPos = hit.Position,
			anchorPart = if logical == nil then part else nil,
			anchorLocalPoint = if logical == nil then part.CFrame:PointToObjectSpace(hit.Position) else nil,
			memberId = if logical then logical.MemberId else nil,
			cellId = if logical then logical.CellId else nil,
			localPoint = if logical then logical.LocalPoint else nil,
		})
		return
	end
	startCooldown(state, "ZipHook", Tuning.HookCooldownMiss)
	sync(player, state)
	reject("NoAnchor")
end

local function startDrone(player: Player)
	if drones[player] then
		stopDrone(player)
		return
	end
	local _, _, root = characterParts(player)
	if not root then
		return
	end
	local child = Trove.new() :: Cleanup
	local part = partAt(
		"HackerDrone",
		root.Position + Vector3.new(0, 4, 0),
		Vector3.new(1.5, 0.5, 1.5),
		Color3.fromRGB(45, 65, 75)
	)
	part:SetAttribute("OwnerUserId", player.UserId)
	child:Add(part)
	drones[player] = { Part = part, LastUpdate = clock(), Scope = child }
	Remotes.GetRemoteEvent("EW_Action"):FireClient(player, { kind = "DroneView", part = part })
end

local function aimedEntity(player: Player, position: Vector3, range: number, from: Vector3?): Instance?
	local char, _, root = characterParts(player)
	if not char or not root then
		return nil
	end
	local origin = from or root.Position
	local delta = position - origin
	if delta.Magnitude < 0.01 or delta.Magnitude > range then
		return nil
	end
	local ignore: { Instance } = { char }
	if drones[player] then
		table.insert(ignore, drones[player].Part)
	end
	local result = workspace:Raycast(origin, delta.Unit * (delta.Magnitude + 1), RaycastUtil.CreateParams(ignore))
	if not result then
		return nil
	end
	return EW.FindEntity(result.Instance) or result.Instance:FindFirstAncestorOfClass("Model") or result.Instance
end

local function use(player: Player, state: Loadout, slot: number, position: Vector3, variant: string)
	local id = state.Slots[slot]
	local char, hum, root = characterParts(player)
	if not id or not char or not hum or not root or hum.Health <= 0 then
		return
	end
	if
		attrNumber(player, "GadgetsDisabledUntil") > clock()
		and id ~= "MedStim"
		and id ~= "FragM67"
		and id ~= "ThrowingKnife"
	then
		return
	end
	if id == "HackerDrone" and drones[player] then
		stopDrone(player)
		return
	end
	if id == "C4" then
		local found = false
		for part, entry in pairs(deployed) do
			if entry.Owner == player and entry.Kind == "C4" and part.Parent then
				detonateDevice(part, entry, player)
				found = true
			end
		end
		if found then
			return
		end
	end
	if
		(not (playtestEnabled() and playtestGadgets[id]) and (state.Charges[id] or 0) <= 0)
		or clock() < (state.Ready[id] or 0)
	then
		return
	end
	local function consume()
		if playtestEnabled() and playtestGadgets[id] then
			state.Charges[id] = maxCharges[id] or 1
		elseif not reusable[id] then
			state.Charges[id] = math.max(0, (state.Charges[id] or 0) - 1)
		end
		startCooldown(state, id, cooldowns[id] or 1)
		sync(player, state)
	end
	local hit = hitAt(player, position, 300)
	if id == "MountedMG" then
		for part, entry in pairs(deployed) do
			if
				entry.Owner == player
				and entry.Kind == "MountedMG"
				and (part.Position - root.Position).Magnitude <= 8
			then
				if not hit then
					return
				end
				local target = identify(hit.Instance)
				if target and not friendly(player, target) then
					local _, targetHum = characterParts(target)
					if targetHum then
						targetHum:TakeDamage(18)
					end
				end
				state.Ready[id] = clock() + 0.3
				return
			end
		end
	end
	local point = if hit then hit.Position else position
	local distance = (point - root.Position).Magnitude
	if id == "MedStim" then
		heal(player, player, hum, 50)
	elseif id == "Defibrillator" or id == "RevivePistol" then
		local target = if hit then identify(hit.Instance) else nil
		local range = if id == "Defibrillator" then 5 else 15
		if not target or distance > range or not revive(player, target, if id == "Defibrillator" then 1 else 0.5) then
			return
		end
	elseif id == "MedBag" or id == "AmmoBag" then
		local target = if hit then identify(hit.Instance) else nil
		if not target or not friendly(player, target) or distance > 18 then
			return
		end
		local _, targetHum = characterParts(target)
		if id == "MedBag" and targetHum then
			heal(player, target, targetHum, 50)
		else
			refill(player, target, false)
		end
	elseif id == "MedCrate" or id == "AmmoCrate" or id == "VehicleSupply" then
		if not hit or distance > 12 then
			return
		end
		registerDevice(player, point, id, false, 30)
	elseif id == "LaserDesignator" or id == "TracerDart" then
		local target = aimedEntity(player, position, 250, nil)
		if not target or target == workspace or not EW.Designate(player, target) then
			return
		end
	elseif id == "HackerDrone" then
		startDrone(player)
		state.Ready[id] = clock() + 8
		return
	elseif id == "ZipHook" then
		return
	elseif id == "BidirectionalZipline" then
		local validation =
			RaycastUtil.ValidateZiplineAnchors(root.Position, position - root.Position, 130, 6, 78, { char, instances })
		if
			not validation.Valid
			or not validation.StartPosition
			or not validation.EndPosition
			or not validation.StartInstance
			or not validation.EndInstance
		then
			feedback(player, "Tirolesa: " .. (validation.Reason or "ancoragem invalida"))
			return
		end
		if
			not makeCable(
				player,
				validation.StartPosition,
				validation.EndPosition,
				validation.StartInstance,
				validation.EndInstance
			)
		then
			feedback(player, "Tirolesa: distancia muito curta")
			return
		end
		feedback(player, "Tirolesa criada! Aperte E para usar")
	elseif id == "RepairTool" then
		if not hit or distance > 8 then
			return
		end
		local entity = EW.FindEntity(hit.Instance) or hit.Instance
		local teamName = entity:GetAttribute("TeamName")
		local hp, maxHp = attrNumber(entity, "Health"), attrNumber(entity, "MaxHealth")
		if teamName == (if player.Team then player.Team.Name else "") and maxHp > hp then
			entity:SetAttribute("Health", math.min(maxHp, hp + 20))
			Squad.Award(player, "OnRepair", 10)
		elseif hit.Instance:IsA("BasePart") and hit.Instance:GetAttribute("DestructibleChunk") == true then
			Destruction.ApplyAuthoritativeDamage(hit.Instance, 20, "Explosive", player, hit.Position)
		elseif maxHp > 0 and hp > 0 then
			entity:SetAttribute("Health", math.max(0, hp - 20))
		else
			return
		end
	elseif
		id == "SpawnBeacon"
		or id == "AutoTurret"
		or id == "TrophySystem"
		or id == "ATMine"
		or id == "Claymore"
		or id == "ModularLadder"
		or id == "MountedMG"
		or id == "SniperDecoy"
		or id == "C4"
	then
		if not hit or distance > 12 then
			return
		end
		local kind = if id == "AutoTurret"
			then "Sentinel"
			elseif id == "ATMine" then (if variant == "SLAM"
				then "SLAM"
				elseif variant == "PTKM-1R" then "PTKM-1R"
				else "M15")
			else id
		local electronic = id == "SpawnBeacon"
			or id == "AutoTurret"
			or id == "TrophySystem"
			or id == "ATMine"
			or id == "Claymore"
		local device = registerDevice(player, point, kind, electronic, if id == "SpawnBeacon" then 180 else 60)
		device:SetAttribute("DeviceVariant", variant)
		if isMine(kind) or kind == "C4" then
			local look = root.CFrame.LookVector
			local delta = point - root.Position
			local direction = Vector3.new(delta.X, 0, delta.Z)
			makeExplosive(device, deployed[device], if direction.Magnitude > 0.05 then direction.Unit else look)
		end
		if id == "SniperDecoy" then
			device:SetAttribute("Decoy", true)
		end
		if id == "ModularLadder" then
			device.Size = Vector3.new(2, 10, 0.5)
			device.Position = point + Vector3.new(0, 5, 0)
			device.CanCollide = true
		end
	elseif id == "BreachCharge" then
		if not hit or distance > 10 then
			return
		end
		local charge = registerDevice(player, point, "BreachCharge", false, 3)
		task.delay(1, function()
			if charge.Parent then
				if hit.Instance:IsA("BasePart") then
					Destruction.ApplyAuthoritativeDamage(hit.Instance, 250, "BreachCharge", player, point)
				end
				blast(player, point, 9, 35)
				charge:Destroy()
			end
		end)
	elseif id == "ThrowingKnife" then
		if not hit or distance > 35 then
			return
		end
		local target = identify(hit.Instance)
		if target and not friendly(player, target) then
			local _, targetHum = characterParts(target)
			if targetHum then
				targetHum:TakeDamage(65)
			end
		elseif cables[hit.Instance] then
			local cable = cables[hit.Instance]
			cable.Health -= 50
			if cable.Health <= 0 then
				hit.Instance:Destroy()
			end
		else
			return
		end
	else
		if not hit or distance > 180 then
			return
		end
		if id == "Javelin" or id == "MBTLAW" then
			local target = aimedEntity(player, position, 180, nil)
			if
				not target
				or attrNumber(target, "LaserDesignatedUntil") <= clock()
				or target:GetAttribute("LaserDesignatedTeam") ~= (if player.Team then player.Team.Name else "")
			then
				return
			end
		end
		projectile(player, point, if id == "EMPGrenade" then id elseif id == "GrenadeLauncher" then variant else id)
	end
	consume()
end

local lastTick = 0
local lastMovementRelay: { [Player]: number } = {}
local dronePulse: { [Player]: number } = {}
local droneCommandTimes: { [Player]: number } = {}

local MINE_RADIUS = 9
local MINE_SCAN_INTERVAL = 0.12
local mineOverlap = OverlapParams.new()
mineOverlap.FilterType = Enum.RaycastFilterType.Exclude
mineOverlap.FilterDescendantsInstances = { instances }

local function mineHasTarget(part: BasePart, entry: Device): boolean
	local origin = part.Position
	if entry.Kind == "Claymore" then
		for _, target in ipairs(Players:GetPlayers()) do
			local character, humanoid, root = characterParts(target)
			if character and humanoid and root and humanoid.Health > 0 and not friendly(entry.Owner, target) then
				local delta = root.Position - origin
				local horizontal = Vector3.new(delta.X, 0, delta.Z)
				if
					delta.Magnitude <= MINE_RADIUS
					and horizontal.Magnitude > 0.01
					and part.CFrame.LookVector:Dot(horizontal.Unit) >= 0.65
					and RaycastUtil.HasLineOfSight(origin, root.Position, { part }, character)
				then
					return true
				end
			end
		end
		return false
	end

	local enemyTeam = if entry.Owner.Team then entry.Owner.Team.Name else nil
	local checked: { [Model]: boolean } = {}
	for _, candidate in ipairs(workspace:GetPartBoundsInRadius(origin, MINE_RADIUS, mineOverlap)) do
		local vehicle = vehicleModel(candidate)
		if vehicle and not checked[vehicle] then
			checked[vehicle] = true
			local team = vehicleTeam(vehicle)
			local chassis = vehicle.PrimaryPart or candidate
			if (team ~= nil and team ~= enemyTeam) or isMovingTestVehicle(vehicle, chassis) then
				return true
			end
		end
	end
	return false
end

local function tickMines(stamp: number)
	local blink = math.floor(stamp * 5) % 2 == 0
	for part, entry in pairs(deployed) do
		local armedAt = entry.ArmedAt
		if armedAt and part.Parent and stamp < entry.Expires then
			local armed = stamp >= armedAt
			if entry.Light then
				entry.Light.Enabled = blink
				entry.Light.Color = if armed then Color3.fromRGB(75, 255, 110) else Color3.fromRGB(255, 55, 48)
			end
			if armed and part:GetAttribute("Armed") ~= true then
				part:SetAttribute("Armed", true)
			end
			if armed and active(part) and mineHasTarget(part, entry) then
				detonateDevice(part, entry, nil)
			end
		end
	end
end

local function tickDevices()
	local stamp = clock()
	for part, entry in pairs(deployed) do
		if not part.Parent or stamp >= entry.Expires then
			removeDevice(part, entry)
			continue
		end
		if stamp < entry.Next or not active(part) then
			continue
		end
		entry.Next = stamp + 1
		local teamName = part:GetAttribute("TeamName")
		if entry.Kind == "SniperDecoy" then
			if math.floor(stamp) % 8 == 0 then
				Squad.Decoy(entry.Owner, part.Position)
			end
		elseif entry.Kind == "MedCrate" or entry.Kind == "AmmoCrate" or entry.Kind == "VehicleSupply" then
			nearbyPlayers(part.Position, 12, function(target: Player, hum: Humanoid)
				if (if target.Team then target.Team.Name else "") ~= teamName or hum.Health <= 0 then
					return
				end
				if entry.Kind == "MedCrate" then
					heal(entry.Owner, target, hum, 12)
				elseif entry.Kind == "AmmoCrate" then
					local state = stateFor(target)
					local needs = false
					for _, id in ipairs(state.Slots) do
						if (state.Charges[id] or 0) < (maxCharges[id] or 1) then
							needs = true
						end
					end
					local weaponState = Loadout.GetState(target)
					local weapon = if weaponState then Weapons.Get(weaponState.WeaponId) else nil
					if weaponState and weapon and weaponState.ReserveAmmo < weapon.ReserveAmmo then
						needs = true
					end
					if needs then
						refill(entry.Owner, target, true)
					end
				end
			end)
			if entry.Kind == "VehicleSupply" then
				for _, entity in ipairs(CollectionService:GetTagged("ElectronicEntity")) do
					local position = if entity:IsA("BasePart")
						then entity.Position
						elseif entity:IsA("Model") then entity:GetPivot().Position
						else nil
					if
						position
						and (position - part.Position).Magnitude <= 12
						and entity:GetAttribute("TeamName") == teamName
					then
						local hp, maxHp = attrNumber(entity, "Health"), attrNumber(entity, "MaxHealth")
						if maxHp > hp then
							entity:SetAttribute("Health", math.min(maxHp, hp + 15))
							Squad.Award(entry.Owner, "OnRepair", 10)
						end
					end
				end
			end
		elseif entry.Kind == "Sentinel" then
			for _, target in ipairs(Players:GetPlayers()) do
				local char, hum, root = characterParts(target)
				if
					char
					and hum
					and root
					and hum.Health > 0
					and target.Team
					and target.Team.Name ~= teamName
					and (root.Position - part.Position).Magnitude <= 45
					and RaycastUtil.HasLineOfSight(part.Position, root.Position, { part }, char)
				then
					hum:TakeDamage(12)
					Squad.MarkCombat(target)
					break
				end
			end
		end
	end
	for player, drone in pairs(drones) do
		local _, hum, root = characterParts(player)
		if
			not root
			or not hum
			or hum.Health <= 0
			or attrNumber(player, "GadgetsDisabledUntil") > stamp
			or stamp - drone.LastUpdate > 15
			or (drone.Part.Position - root.Position).Magnitude > 110
		then
			stopDrone(player)
		end
	end
end

local function equip(player: Player, state: Loadout, raw: { [string]: unknown })
	local slot, id, variant = raw.slot, raw.item, raw.variant
	if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > 3 or type(id) ~= "string" then
		return
	end
	if slot == 3 then
		if not table.find(tactical, id) then
			return
		end
	elseif not allowed(state.Class, id) or table.find(state.Slots, id) and state.Slots[slot] ~= id then
		return
	end
	if variant ~= nil and type(variant) ~= "string" then
		return
	end
	local options = variants[id]
	local choice = if options
			and type(variant) == "string"
			and table.find(options, variant)
		then variant
		else if options then options[1] else id
	state.Slots[slot] = id
	if state.Charges[id] == nil then
		state.Charges[id] = maxCharges[id] or 1
	end
	player:SetAttribute("GadgetVariant" .. slot, choice)
	sync(player, state)
end

local function handle(player: Player, raw: { [string]: unknown })
	local action = raw.actionType
	local position = raw.position
	if type(action) ~= "string" or typeof(position) ~= "Vector3" then
		return
	end
	local pos = position :: Vector3
	if pos.Magnitude ~= pos.Magnitude or pos.Magnitude > 100000 then
		return
	end
	if action == "DroneExit" then
		stopDrone(player)
		return
	end
	local state = stateFor(player)
	if action == "ZipHookIntent" then
		resolveZipHook(player, state, raw)
		return
	elseif action == "ZipHookRelease" then
		local session = hookSessions[player]
		if session ~= nil and raw.actionSeq == session.Seq and raw.spawnEpoch == session.Epoch then
			endHook(player, false, "Released")
		end
		return
	elseif action == "EnemyPullCancel" then
		local id = raw.pullId
		local pull = if type(id) == "string" then pulls[id] else nil
		if pull ~= nil and (pull.Caster == player or pull.Target == player) then
			endPull(pull.Id)
		end
		return
	elseif action == "RailLeave" then
		local session = hookSessions[player]
		if session ~= nil and session.RailId ~= nil and session.RailId == raw.railId then
			endHook(player, false, "RailLeft")
		end
		for _, cable in pairs(cables) do
			if cable.Part:GetAttribute("RailId") == raw.railId then
				cable.Riders[player] = nil
			end
		end
		return
	end
	local stamp = os.clock()
	local requests = if action == "DroneHack" or action == "DroneEMP" then droneCommandTimes else requestTimes
	if stamp - (requests[player] or -math.huge) < 0.06 then
		if action == "TraverseZipline" then
			zipReject(player, "rate limited")
		end
		return
	end
	requests[player] = stamp
	if action == "Equip" then
		equip(player, state, raw)
		return
	elseif action == "TraverseZipline" then
		local char, _, root = characterParts(player)
		if not char or not root then
			zipReject(player, "missing character")
			return
		end
		local selected: BasePart? = nil
		local best = 2
		for part in pairs(cables) do
			if part.Parent == nil then
				continue
			end
			local closest = computeZiplineSpan(part, pos)
			local distance = (closest - pos).Magnitude
			if distance < best then
				best = distance
				selected = part
			end
		end
		if selected == nil then
			zipReject(player, "no cable at requested point")
			return
		end
		local closest = computeZiplineSpan(selected, root.Position)
		local delta = closest - root.Position
		if delta.Magnitude > 14 then
			zipReject(player, "out of range")
			return
		end
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { char, selected }
		params.RespectCanCollide = true
		if delta.Magnitude > 0.1 and workspace:Raycast(root.Position, delta, params) then
			zipReject(player, "blocked line of sight")
			return
		end
		traverse(player, selected)
		return
	elseif action == "DroneMove" then
		local drone = drones[player]
		local _, _, root = characterParts(player)
		if not drone or not root or (pos - root.Position).Magnitude > 100 then
			return
		end
		local dt = math.clamp(clock() - drone.LastUpdate, 0, 0.5)
		local delta = pos - drone.Part.Position
		if delta.Magnitude > 30 * dt and delta.Magnitude > 0 then
			delta = delta.Unit * 30 * dt
		end
		local params = RaycastUtil.CreateParams({ player.Character :: Model, drone.Part, instances })
		if not workspace:Raycast(drone.Part.Position, delta, params) then
			drone.Part.Position += delta
		end
		drone.LastUpdate = clock()
		return
	elseif action == "DroneHack" or action == "DroneEMP" then
		local drone = drones[player]
		if not drone or attrNumber(player, "GadgetsDisabledUntil") > clock() then
			return
		end
		if action == "DroneEMP" then
			if clock() - (dronePulse[player] or -math.huge) < 8 then
				return
			end
			dronePulse[player] = clock()
			EW.ApplyEMP(player, drone.Part.Position, 18, 4)
			feedback(player, "Pulso PEM acionado")
		else
			local target = aimedEntity(player, pos, 60, drone.Part.Position)
			if target then
				if EW.Hack(player, target) then
					feedback(player, "Hack acionado")
				end
			end
		end
		return
	elseif action == "GadgetUse" then
		local slotString = raw.targetId
		if type(slotString) ~= "string" then
			return
		end
		local slot = tonumber(slotString)
		if not slot or slot % 1 ~= 0 or slot < 1 or slot > 3 then
			return
		end
		local id = state.Slots[slot]
		local variant = player:GetAttribute("GadgetVariant" .. slot)
		local options = variants[id]
		use(player, state, slot, pos, if type(variant) == "string" then variant elseif options then options[1] else id)
	end
end

local function bindPlayer(player: Player)
	local trove = scope :: Cleanup
	local child = Trove.new() :: Cleanup
	deathScopes[player] = child
	trove:Add(function()
		child:Destroy()
	end)
	local function bindCharacter(char: Model)
		endHook(player, false, "Respawn")
		spawnEpochs[player] = (spawnEpochs[player] or 0) + 1
		lastHookSeq[player] = 0
		lastHookIntent[player] = nil
		player:SetAttribute("MovementSpawnEpoch", spawnEpochs[player])
		local hum = char:WaitForChild("Humanoid", 5)
		if not hum or not hum:IsA("Humanoid") then
			return
		end
		child:Connect(hum.Died, function()
			endHook(player, true, "Death")
			for id, pull in pairs(pulls) do
				if pull.Caster == player or pull.Target == player then
					endPull(id)
				end
			end
			for _, cable in pairs(cables) do
				cable.Riders[player] = nil
			end
			player:SetAttribute("DeathAt", clock())
		end)
		local state = stateFor(player)
		for id, maximum in pairs(maxCharges) do
			if state.Charges[id] ~= nil then
				state.Charges[id] = maximum
			end
		end
		table.clear(state.Ready)
		table.clear(state.LastUse)
		table.clear(state.BaseCooldown)
		lastMovementState[player] = nil
		sync(player, state)
	end
	child:Connect(player:GetAttributeChangedSignal("SoldierClass"), function()
		stopDrone(player)
		stateFor(player)
	end)
	child:Connect(player.CharacterAdded, function(char: unknown)
		bindCharacter(char :: Model)
	end)
	child:Connect(player.CharacterRemoving, function()
		stopDrone(player)
		endHook(player, false, "CharacterRemoving")
		for _, cable in pairs(cables) do
			cable.Riders[player] = nil
		end
	end)
	if player.Character then
		task.spawn(bindCharacter, player.Character)
	end
	stateFor(player)
end

function Service.Init()
	if scope then
		return
	end
	scope = Trove.new() :: Cleanup
	instances.Parent = workspace
	EW.SetActionHandler(handle)
end

function Service.Start()
	Service.Init()
	if started then
		return
	end
	started = true
	local trove = scope :: Cleanup
	trove:Connect(workspace:GetAttributeChangedSignal("BloxPlaytestMode"), function()
		if not RunService:IsStudio() then
			return
		end
		for player, state in pairs(states) do
			for id, base in pairs(state.BaseCooldown) do
				if playtestGadgets[id] then
					state.Ready[id] = (state.LastUse[id] or clock()) + effectiveCooldown(id, base)
				end
			end
			if playtestEnabled() then
				for _, id in ipairs(state.Slots) do
					if playtestGadgets[id] then
						state.Charges[id] = maxCharges[id] or 1
					end
				end
			end
			sync(player, state)
		end
	end)
	for _, instance in ipairs(workspace:GetDescendants()) do
		observeVoxel(instance)
	end
	trove:Connect(workspace.DescendantAdded, function(instance: unknown)
		if typeof(instance) == "Instance" then
			observeVoxel(instance :: Instance)
		end
	end)
	trove:Connect(Players.PlayerAdded, function(p: unknown)
		bindPlayer(p :: Player)
	end)
	trove:Connect(Players.PlayerRemoving, function(p: unknown)
		local player = p :: Player
		stopDrone(player)
		endHook(player, false, "Removing")
		for id, pull in pairs(pulls) do
			if pull.Caster == player or pull.Target == player then
				endPull(id)
			end
		end
		for _, cable in pairs(cables) do
			cable.Riders[player] = nil
		end
		spawnEpochs[player] = nil
		lastHookSeq[player] = nil
		lastHookIntent[player] = nil
		if deathScopes[player] then
			deathScopes[player]:Destroy()
			deathScopes[player] = nil
		end
		states[player] = nil
		requestTimes[player] = nil
		lastMovementRelay[player] = nil
		lastMovementState[player] = nil
		dronePulse[player] = nil
		droneCommandTimes[player] = nil
		for part, entry in pairs(deployed) do
			if entry.Owner == player then
				removeDevice(part, entry)
			end
		end
		for part, cable in pairs(cables) do
			if cable.Owner == player then
				part:Destroy()
			end
		end
	end)
	local lastMineTick = 0
	local lastPullTick = 0
	trove:Connect(RunService.Heartbeat, function()
		local stamp = clock()
		if stamp - lastPullTick >= 0.05 then
			lastPullTick = stamp
			for id, pull in pairs(pulls) do
				local ca, ha, ra = characterParts(pull.Caster)
				local cb, hb, rb = characterParts(pull.Target)
				local invalid = not ca
					or not cb
					or not ha
					or not hb
					or not ra
					or not rb
					or ha.Health <= 0
					or hb.Health <= 0
					or ha.SeatPart ~= nil
					or hb.SeatPart ~= nil
					or pull.Caster:GetAttribute("InVehicleControl") == true
					or pull.Target:GetAttribute("InVehicleControl") == true
					or (pull.Caster:GetAttribute("VehicleState") ~= nil and pull.Caster:GetAttribute("VehicleState") ~= "OnFoot")
					or (pull.Target:GetAttribute("VehicleState") ~= nil and pull.Target:GetAttribute("VehicleState") ~= "OnFoot")
					or (ra.Position - rb.Position).Magnitude > Tuning.HookMaxRangeEnemy
					or stamp >= pull.Expires
				if not invalid and ca and cb and ra and rb then
					local params = RaycastParams.new()
					params.FilterType = Enum.RaycastFilterType.Exclude
					params.FilterDescendantsInstances = { ca, cb }
					invalid = workspace:Raycast(ra.Position, rb.Position - ra.Position, params) ~= nil
				end
				if invalid then
					endPull(id)
				end
			end
		end
		if stamp - lastMineTick >= MINE_SCAN_INTERVAL then
			lastMineTick = stamp
			tickMines(stamp)
		end
		if stamp - lastTick >= 0.25 then
			for _, cable in pairs(cables) do
				for rider, ride in pairs(cable.Riders) do
					local _, hum, root = characterParts(rider)
					if
						rider.Parent ~= Players
						or not hum
						or hum.Health <= 0
						or not root
						or stamp >= ride.Expires
						or (root.Position - ride.Destination).Magnitude <= 5
					then
						cable.Riders[rider] = nil
						local session = hookSessions[rider]
						if session and session.RailId == cable.Part:GetAttribute("RailId") then
							endHook(rider, false, "RailArrived")
						end
					end
				end
			end
			lastTick = stamp
			tickDevices()
		end
	end)
	-- Only the combat service's validated shot stream may damage cables.
	local combat = require(script.Parent:WaitForChild("CombatService")) :: { [string]: unknown }
	local subscribe = combat.OnCanonicalShot
	local function onShot(_shooter: unknown, shot: unknown)
		if type(shot) ~= "table" then
			return
		end
		local data = shot :: { [string]: unknown }
		local hit = data.hit or data.Hit
		local part = if typeof(hit) == "RaycastResult" then (hit :: RaycastResult).Instance else data.hitPart
		if typeof(part) ~= "Instance" or not (part :: Instance):IsA("BasePart") then
			return
		end
		local cable = resolveCable(part :: BasePart)
		if cable ~= nil then
			cable.Health -= 25
			if cable.Health <= 0 then
				cable.Part:Destroy()
			end
		end
	end
	local connection: unknown = nil
	if type(subscribe) == "function" then
		connection = (subscribe :: ((unknown, unknown) -> ()) -> unknown)(onShot)
	elseif type(subscribe) == "table" then
		local signal = subscribe :: { Connect: (unknown, (unknown, unknown) -> ()) -> unknown }
		if type(signal.Connect) == "function" then
			connection = signal:Connect(onShot)
		end
	end
	if typeof(connection) == "RBXScriptConnection" then
		trove:Add(connection :: RBXScriptConnection)
	elseif type(connection) == "function" then
		trove:Add(connection :: () -> ())
	end

	local movementRemote = Remotes.GetUnreliableRemoteEvent("Movement_StateSync")
	trove:Connect(movementRemote.OnServerEvent, function(playerObj: unknown, raw: unknown)
		if typeof(playerObj) ~= "Instance" or not (playerObj :: Instance):IsA("Player") or type(raw) ~= "table" then
			return
		end
		local player = playerObj :: Player
		local data = raw :: { [string]: unknown }
		local state = data.stateEnum
		if type(state) ~= "string" or #state > 32 then
			return
		end
		if clock() - (lastMovementRelay[player] or 0) < 0.05 then
			return
		end
		local _, hum, root = characterParts(player)
		if not hum or not root or hum.Health <= 0 or hum.SeatPart ~= nil then
			return
		end
		lastMovementRelay[player] = clock()
		lastMovementState[player] = state
		if state ~= "Slide" and state ~= "DolphinDive" and state ~= "ProneLanding" then
			return
		end
		for _, other in ipairs(Players:GetPlayers()) do
			local _, _, otherRoot = characterParts(other)
			if other ~= player and otherRoot ~= nil and (otherRoot.Position - root.Position).Magnitude < 160 then
				movementRemote:FireClient(other, {
					userId = player.UserId,
					state = state,
					supine = data.supine == true,
				})
			end
		end
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		bindPlayer(player)
	end
end

function Service.Shutdown()
	EW.SetActionHandler(nil)
	for player in pairs(drones) do
		stopDrone(player)
	end
	for player in pairs(hookAnchors) do
		clearHookAnchor(player)
	end
	for _, cable in pairs(cables) do
		cable.Part:Destroy()
	end
	for _, child in pairs(deathScopes) do
		child:Destroy()
	end
	if scope then
		scope:Destroy()
		scope = nil
	end
	instances:Destroy()
	table.clear(states)
	table.clear(deployed)
	table.clear(cables)
	table.clear(deathScopes)
	table.clear(requestTimes)
	table.clear(lastMovementRelay)
	table.clear(lastMovementState)
	table.clear(hookSessions)
	table.clear(spawnEpochs)
	table.clear(lastHookSeq)
	table.clear(lastHookIntent)
	table.clear(pulls)
	table.clear(voxelGrids)
	table.clear(dronePulse)
	table.clear(droneCommandTimes)
	started = false
end

return table.freeze(Service)
