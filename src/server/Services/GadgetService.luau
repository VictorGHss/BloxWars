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
}
type Drone = { Part: BasePart, LastUpdate: number, Scope: Cleanup }
type Cable = { Part: BasePart, Start: BasePart, Finish: BasePart, Owner: Player, Health: number, Scope: Cleanup }

local Service = {}
local scope: Cleanup? = nil
local started = false
local states: { [Player]: Loadout } = {}
local drones: { [Player]: Drone } = {}
local cables: { [BasePart]: Cable } = {}
local hookAnchors: { [Player]: Cleanup } = {}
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

local function sync(player: Player, state: Loadout)
	for index, id in ipairs(state.Slots) do
		player:SetAttribute("GadgetSlot" .. index, id)
		player:SetAttribute("GadgetCharges" .. index, state.Charges[id] or 0)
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
	gadget: boolean?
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
		if part:GetAttribute("DestructibleChunk") == true and not gadget then
			Destruction.ApplyAuthoritativeDamage(part, damage * 2, "Explosive", player, part.Position)
		end
	end
	if gadget then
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
	local railId = tostring(part:GetAttribute("EntityId") or part:GetFullName())
	Remotes.GetRemoteEvent("EW_Action"):FireClient(player, {
		kind = "ZiplineCommit",
		startPos = fromPos,
		endPos = toPos,
		railId = railId,
	})
end

local function makeCable(player: Player, start: Vector3, finish: Vector3, a: BasePart, b: BasePart): boolean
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
	local attachmentA = Instance.new("Attachment")
	attachmentA.WorldPosition = start
	attachmentA.Parent = part
	local attachmentB = Instance.new("Attachment")
	attachmentB.WorldPosition = finish
	attachmentB.Parent = part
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
	cables[part] = { Part = part, Start = a, Finish = b, Owner = player, Health = 100, Scope = child }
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
		cables[part] = nil
		task.defer(function()
			child:Destroy()
		end)
	end)
	for _, anchor in ipairs({ a, b }) do
		child:Connect(anchor.Destroying, function()
			if part.Parent then
				part:Destroy()
			end
		end)
		child:Connect(anchor.AncestryChanged, function()
			if not anchor:IsDescendantOf(workspace) and part.Parent then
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
	local targetCable = part
	if not cables[targetCable] and targetCable.Parent and targetCable.Parent:IsA("BasePart") then
		targetCable = targetCable.Parent
	end
	local cable = cables[targetCable]
	local _, hum, root = characterParts(player)
	if
		not cable
		or not hum
		or not root
		or hum.Health <= 0
		or player:GetAttribute("InVehicleControl") == true
		or hum.SeatPart ~= nil
	then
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
		return
	end
	traverseEndpoints(player, targetCable, closest, destination)
end

local function resolveZipHook(player: Player, state: Loadout, position: Vector3, raw: { [string]: unknown }?)
	local remote = Remotes.GetRemoteEvent("EW_Action")
	local actionSeq = if raw ~= nil and type(raw.actionSeq) == "number" then raw.actionSeq else 0
	local char, hum, root = characterParts(player)
	if
		not char
		or not hum
		or not root
		or hum.Health <= 0
		or player:GetAttribute("InVehicleControl") == true
		or hum.SeatPart ~= nil
		or attrNumber(player, "GadgetsDisabledUntil") > clock()
	then
		remote:FireClient(player, {
			kind = "ZipHookReject",
			actionSeq = actionSeq,
			reason = "InvalidState",
		})
		return
	end
	if raw ~= nil and raw.spawnEpoch ~= nil and type(raw.spawnEpoch) ~= "number" then
		remote:FireClient(player, {
			kind = "ZipHookReject",
			actionSeq = actionSeq,
			reason = "InvalidEpoch",
		})
		return
	end
	if clock() < (state.Ready["ZipHook"] or 0) then
		remote:FireClient(player, {
			kind = "ZipHookReject",
			actionSeq = actionSeq,
			reason = "Cooldown",
		})
		return
	end

	clearHookAnchor(player)

	local rayOrigin = root.Position
	local rayDir: Vector3? = nil
	if raw ~= nil and typeof(raw.origin) == "Vector3" and typeof(raw.direction) == "Vector3" then
		local reqOrigin = raw.origin :: Vector3
		local reqDir = raw.direction :: Vector3
		if (reqOrigin - root.Position).Magnitude <= 14 and reqDir.Magnitude > 1e-4 then
			rayOrigin = reqOrigin
			rayDir = reqDir.Unit
		end
	end
	if rayDir == nil then
		local delta = position - root.Position
		if delta.Magnitude > 1e-4 then
			rayDir = delta.Unit
		end
	end
	if rayDir == nil then
		state.Ready["ZipHook"] = clock() + Tuning.HookCooldownMiss
		remote:FireClient(player, {
			kind = "ZipHookReject",
			actionSeq = actionSeq,
			reason = "NoAnchor",
		})
		return
	end

	local hit = workspace:Raycast(rayOrigin, rayDir * Tuning.HookMaxRangeStructure, RaycastUtil.CreateParams({ char }))

	if hit ~= nil then
		local dist = (hit.Position - root.Position).Magnitude

		-- 1. Cabo de Tirolesa
		if CollectionService:HasTag(hit.Instance, "Zipline") and hit.Instance:IsA("BasePart") then
			local closest, destination = computeZiplineSpan(hit.Instance, hit.Position)
			local railId = tostring(hit.Instance:GetAttribute("EntityId") or hit.Instance:GetFullName())
			state.Ready["ZipHook"] = clock() + Tuning.HookCooldownHit
			remote:FireClient(player, {
				kind = "ZipHookCommit",
				mode = "Rail",
				actionSeq = actionSeq,
				startPos = closest,
				endPos = destination,
				railId = railId,
			})
			return
		end

		-- 2. Inimigo vivo (até 55 studs)
		local targetPlayer = identify(hit.Instance)
		if targetPlayer ~= nil then
			if dist <= Tuning.HookMaxRangeEnemy and not friendly(player, targetPlayer) then
				local _, targetHum, targetRoot = characterParts(targetPlayer)
				if
					targetHum ~= nil
					and targetRoot ~= nil
					and targetHum.Health > 0
					and attrNumber(targetPlayer, "EnemyPullImmuneUntil") <= clock()
				then
					targetPlayer:SetAttribute("EnemyPullImmuneUntil", clock() + Tuning.EnemyPullImmunity)
					state.Ready["ZipHook"] = clock() + Tuning.HookCooldownHit
					remote:FireClient(player, {
						kind = "ZipHookCommit",
						mode = "EnemyPull",
						isEnemy = true,
						targetType = "Enemy",
						actionSeq = actionSeq,
						targetUserId = targetPlayer.UserId,
						anchorPos = targetRoot.Position,
						duration = Tuning.EnemyPullDuration,
						closingSpeed = Tuning.EnemyPullClosingSpeed,
						targetShare = Tuning.EnemyPullTargetShare,
						casterShare = Tuning.EnemyPullCasterShare,
						stopDistance = Tuning.EnemyPullStopDistance,
					})
					remote:FireClient(targetPlayer, {
						kind = "EnemyPullApplied",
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
			end
		elseif dist <= Tuning.HookMaxRangeStructure and hit.Instance:IsA("BasePart") then
			-- 3. Estrutura sólida (até 110 studs) com watcher de destruição
			local anchorPart = hit.Instance
			local localPoint = anchorPart.CFrame:PointToObjectSpace(hit.Position)
			local anchorScope = Trove.new() :: Cleanup
			hookAnchors[player] = anchorScope
			local function onAnchorLost()
				if hookAnchors[player] ~= anchorScope then
					return
				end
				clearHookAnchor(player)
				remote:FireClient(player, {
					kind = "ZipHookRelease",
					reason = "AnchorDestroyed",
				})
			end
			anchorScope:Connect(anchorPart.Destroying, onAnchorLost)
			anchorScope:Connect(anchorPart.AncestryChanged, function()
				if not anchorPart:IsDescendantOf(workspace) then
					onAnchorLost()
				end
			end)
			state.Ready["ZipHook"] = clock() + Tuning.HookCooldownHit
			remote:FireClient(player, {
				kind = "ZipHookCommit",
				mode = "WorldAnchor",
				actionSeq = actionSeq,
				anchorPos = hit.Position,
				anchorPart = anchorPart,
				anchorLocalPoint = localPoint,
			})
			return
		end
	end

	-- 4. Erro / Sem âncora válida
	state.Ready["ZipHook"] = clock() + Tuning.HookCooldownMiss
	remote:FireClient(player, {
		kind = "ZipHookReject",
		actionSeq = actionSeq,
		reason = "NoAnchor",
	})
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
	if (state.Charges[id] or 0) <= 0 or clock() < (state.Ready[id] or 0) then
		return
	end
	local function consume()
		if not reusable[id] then
			state.Charges[id] = math.max(0, (state.Charges[id] or 0) - 1)
		end
		state.Ready[id] = clock() + (cooldowns[id] or 1)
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
		resolveZipHook(player, state, position, nil)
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
			return
		end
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
local lastCableShot: { [Player]: number } = {}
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
	local stamp = os.clock()
	local requests = if action == "DroneHack" or action == "DroneEMP" then droneCommandTimes else requestTimes
	if stamp - (requests[player] or -math.huge) < 0.06 then
		return
	end
	requests[player] = stamp
	local state = stateFor(player)
	if action == "Equip" then
		equip(player, state, raw)
		return
	elseif action == "ZipHookIntent" then
		resolveZipHook(player, state, pos, raw)
		return
	elseif action == "ZipHookRelease" then
		clearHookAnchor(player)
		return
	elseif action == "TraverseZipline" then
		local hit = hitAt(player, pos, 14)
		if hit and hit.Instance:IsA("BasePart") and CollectionService:HasTag(hit.Instance, "Zipline") then
			traverse(player, hit.Instance)
		else
			local _, _, root = characterParts(player)
			if root then
				local bestCable: BasePart? = nil
				local bestDist = 14
				for cablePart in pairs(cables) do
					local closest = computeZiplineSpan(cablePart, root.Position)
					local d = (root.Position - closest).Magnitude
					if d < bestDist then
						bestDist = d
						bestCable = cablePart
					end
				end
				if bestCable then
					traverse(player, bestCable)
				end
			end
		end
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
		local hum = char:WaitForChild("Humanoid", 5)
		if not hum or not hum:IsA("Humanoid") then
			return
		end
		child:Connect(hum.Died, function()
			player:SetAttribute("DeathAt", clock())
		end)
		local state = stateFor(player)
		for id, maximum in pairs(maxCharges) do
			if state.Charges[id] ~= nil then
				state.Charges[id] = maximum
			end
		end
		table.clear(state.Ready)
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
		clearHookAnchor(player)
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
	trove:Connect(Players.PlayerAdded, function(p: unknown)
		bindPlayer(p :: Player)
	end)
	trove:Connect(Players.PlayerRemoving, function(p: unknown)
		local player = p :: Player
		stopDrone(player)
		clearHookAnchor(player)
		if deathScopes[player] then
			deathScopes[player]:Destroy()
			deathScopes[player] = nil
		end
		states[player] = nil
		requestTimes[player] = nil
		lastCableShot[player] = nil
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
	trove:Connect(RunService.Heartbeat, function()
		local stamp = clock()
		if stamp - lastMineTick >= MINE_SCAN_INTERVAL then
			lastMineTick = stamp
			tickMines(stamp)
		end
		if stamp - lastTick >= 0.25 then
			lastTick = stamp
			tickDevices()
		end
	end)
	trove:Connect(Remotes.GetRemoteEvent("Combat_Fire").OnServerEvent, function(p: unknown, raw: unknown)
		if type(raw) ~= "table" then
			return
		end
		local player = p :: Player
		local payload = raw :: { [string]: unknown }
		local origin, direction = payload.origin, payload.direction
		local char, hum, root = characterParts(player)
		if
			not char
			or not hum
			or not root
			or hum.Health <= 0
			or typeof(origin) ~= "Vector3"
			or typeof(direction) ~= "Vector3"
		then
			return
		end
		if ((origin :: Vector3) - root.Position).Magnitude > 8 or (direction :: Vector3).Magnitude < 0.01 then
			return
		end
		local stamp = os.clock()
		if stamp - (lastCableShot[player] or -math.huge) < 0.1 then
			return
		end
		lastCableShot[player] = stamp
		local hit =
			workspace:Raycast(origin :: Vector3, (direction :: Vector3).Unit * 300, RaycastUtil.CreateParams({ char }))
		if hit and hit.Instance:IsA("BasePart") then
			local cable = cables[hit.Instance]
			if cable then
				cable.Health -= 25
				if cable.Health <= 0 then
					hit.Instance:Destroy()
				end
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
	table.clear(lastCableShot)
	table.clear(dronePulse)
	table.clear(droneCommandTimes)
	started = false
end

return table.freeze(Service)
