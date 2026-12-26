--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Net = Shared:WaitForChild("Net")
local Util = Shared:WaitForChild("Util")

local AttachmentsConfig = require(Config:WaitForChild("AttachmentsConfig"))
local Constants = require(Config:WaitForChild("Constants"))
local WeaponsConfig = require(Config:WaitForChild("WeaponsConfig"))
local Remotes = require(Net:WaitForChild("Remotes"))
local GunsmithCalc = require(Util:WaitForChild("GunsmithCalc"))

type SoldierClass = WeaponsConfig.SoldierClass
type PlusAxis = AttachmentsConfig.PlusAxis
type AttachmentConfig = AttachmentsConfig.AttachmentConfig
type ComputedWeaponStats = GunsmithCalc.ComputedWeaponStats

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

export type PilotWeaponPreset = {
	WeaponId: string,
	SoldierClass: SoldierClass,
	DefaultEquipped: {
		Optic: string,
		Muzzle: string,
		Underbarrel: string,
		MagAmmo: string,
	},
	PlusPresets: {
		Optic: { string },
		Muzzle: { string },
		Underbarrel: { string },
		MagAmmo: { string },
	},
}

export type PlayerLoadoutState = {
	SoldierClass: SoldierClass,
	WeaponId: string,
	Equipped: {
		Optic: string,
		Muzzle: string,
		Underbarrel: string,
		MagAmmo: string,
	},
	PlusPresets: {
		Optic: { string },
		Muzzle: { string },
		Underbarrel: { string },
		MagAmmo: { string },
	},
	ComputedStats: ComputedWeaponStats,
	AmmoInMag: number,
	ReserveAmmo: number,
	SwapLockUntil: number,
	ReloadUntil: number,
	IsReloading: boolean,
	ReloadToken: number,
}

local VALID_PLUS_AXES: { [string]: boolean } = table.freeze({
	Optic = true,
	Muzzle = true,
	Underbarrel = true,
	MagAmmo = true,
})

local PILOT_PRESETS: { [string]: PilotWeaponPreset } = table.freeze({
	["MP-5A"] = table.freeze({
		WeaponId = "MP-5A",
		SoldierClass = "Assault" :: SoldierClass,
		DefaultEquipped = table.freeze({
			Optic = "RedDot1x",
			Muzzle = "DefaultMuzzle",
			Underbarrel = "AngledGrip",
			MagAmmo = "DefaultMag",
		}),
		PlusPresets = table.freeze({
			Optic = table.freeze({ "IronSights", "RedDot1x", "Holo1x" }),
			Muzzle = table.freeze({ "DefaultMuzzle", "MuzzleBrake", "TacticalSuppressor" }),
			Underbarrel = table.freeze({ "DefaultUnderbarrel", "AngledGrip", "TacticalLaser" }),
			MagAmmo = table.freeze({ "DefaultMag", "FastLightMag", "ExtendedMag" }),
		}),
	}),
	["M4A1"] = table.freeze({
		WeaponId = "M4A1",
		SoldierClass = "Engineer" :: SoldierClass,
		DefaultEquipped = table.freeze({
			Optic = "Holo1x",
			Muzzle = "DefaultMuzzle",
			Underbarrel = "VerticalGrip",
			MagAmmo = "DefaultMag",
		}),
		PlusPresets = table.freeze({
			Optic = table.freeze({ "IronSights", "Holo1x", "ACOG3x" }),
			Muzzle = table.freeze({ "DefaultMuzzle", "Compensator", "TacticalSuppressor" }),
			Underbarrel = table.freeze({ "DefaultUnderbarrel", "VerticalGrip", "AngledGrip" }),
			MagAmmo = table.freeze({ "DefaultMag", "ExtendedMag", "SubsonicAmmo" }),
		}),
	}),
	["M249 SAW"] = table.freeze({
		WeaponId = "M249 SAW",
		SoldierClass = "Support" :: SoldierClass,
		DefaultEquipped = table.freeze({
			Optic = "ACOG3x",
			Muzzle = "MuzzleBrake",
			Underbarrel = "Bipod",
			MagAmmo = "DefaultMag",
		}),
		PlusPresets = table.freeze({
			Optic = table.freeze({ "IronSights", "Holo1x", "ACOG3x" }),
			Muzzle = table.freeze({ "DefaultMuzzle", "MuzzleBrake", "Compensator" }),
			Underbarrel = table.freeze({ "DefaultUnderbarrel", "Bipod", "VerticalGrip" }),
			MagAmmo = table.freeze({ "DefaultMag", "ExtendedMag", "FastLightMag" }),
		}),
	}),
	["M40A5"] = table.freeze({
		WeaponId = "M40A5",
		SoldierClass = "Recon" :: SoldierClass,
		DefaultEquipped = table.freeze({
			Optic = "Scope8x",
			Muzzle = "DefaultMuzzle",
			Underbarrel = "DefaultUnderbarrel",
			MagAmmo = "DefaultMag",
		}),
		PlusPresets = table.freeze({
			Optic = table.freeze({ "RedDot1x", "ACOG4x", "Scope8x" }),
			Muzzle = table.freeze({ "DefaultMuzzle", "MuzzleBrake", "TacticalSuppressor" }),
			Underbarrel = table.freeze({ "DefaultUnderbarrel", "AngledGrip", "Bipod" }),
			MagAmmo = table.freeze({ "DefaultMag", "FastLightMag", "SubsonicAmmo" }),
		}),
	}),
})

local DEFAULT_PILOT_WEAPON_ID = "M4A1"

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

local function cloneStringList(list: { string }): { string }
	local out: { string } = {}
	for _, value in ipairs(list) do
		table.insert(out, value)
	end
	return out
end

local function computeStatsForState(
	weaponId: string,
	soldierClass: SoldierClass,
	equipped: { Optic: string, Muzzle: string, Underbarrel: string, MagAmmo: string }
): ComputedWeaponStats
	local weapon = WeaponsConfig.Get(weaponId)
	if weapon == nil then
		error(string.format("[LoadoutPlusService] Arma inexistente: %s", weaponId))
	end

	local attachmentList: { AttachmentConfig } = {}
	local equippedIds = { equipped.Optic, equipped.Muzzle, equipped.Underbarrel, equipped.MagAmmo }
	for _, attachmentId in ipairs(equippedIds) do
		local attachment = AttachmentsConfig.Get(attachmentId)
		if attachment ~= nil then
			table.insert(attachmentList, attachment)
		end
	end

	return GunsmithCalc.CalculateFinalStats(weapon, attachmentList, soldierClass, nil)
end

local function containsString(list: { string }, target: string): boolean
	for _, item in ipairs(list) do
		if item == target then
			return true
		end
	end
	return false
end

local LoadoutPlusService = {}

local serviceTrove: TroveLike? = nil
local playerStates: { [number]: PlayerLoadoutState } = {}
local plusSwapRemote: RemoteEvent? = nil
local isInitialized = false
local isStarted = false

local function sendLoadoutSync(player: Player, state: PlayerLoadoutState)
	local remote = plusSwapRemote
	if remote == nil or player.Parent ~= Players then
		return
	end

	local stats = state.ComputedStats
	local now = os.clock()
	local payload = {
		kind = "LoadoutSync",
		soldierClass = state.SoldierClass,
		weaponId = state.WeaponId,
		equipped = {
			Optic = state.Equipped.Optic,
			Muzzle = state.Equipped.Muzzle,
			Underbarrel = state.Equipped.Underbarrel,
			MagAmmo = state.Equipped.MagAmmo,
		},
		plusPresets = {
			Optic = cloneStringList(state.PlusPresets.Optic),
			Muzzle = cloneStringList(state.PlusPresets.Muzzle),
			Underbarrel = cloneStringList(state.PlusPresets.Underbarrel),
			MagAmmo = cloneStringList(state.PlusPresets.MagAmmo),
		},
		finalADSTime = stats.FinalADSTime,
		finalMoveSpeedMod = stats.FinalMoveSpeedMod,
		finalRecoilV = stats.FinalRecoilV,
		finalRecoilH = stats.FinalRecoilH,
		finalMuzzleVelocity = stats.FinalMuzzleVelocity,
		finalMaxRange = stats.FinalMaxRange,
		finalReloadTime = stats.FinalReloadTime,
		finalMagazineSize = stats.FinalMagazineSize,
		hasScopeGlint = stats.HasScopeGlint,
		isSuppressed = stats.IsSuppressed,
		ammoInMag = state.AmmoInMag,
		reserveAmmo = state.ReserveAmmo,
		swapLockRemaining = math.max(0, state.SwapLockUntil - now),
		isReloading = state.IsReloading,
	}

	remote:FireClient(player, payload)
end

local function sendAmmoSync(player: Player, state: PlayerLoadoutState)
	local remote = plusSwapRemote
	if remote == nil or player.Parent ~= Players then
		return
	end

	remote:FireClient(player, {
		kind = "AmmoSync",
		ammoInMag = state.AmmoInMag,
		reserveAmmo = state.ReserveAmmo,
		isReloading = state.IsReloading,
		reloadTime = state.ComputedStats.FinalReloadTime,
	})
end

local function assignPilotWeapon(player: Player, weaponId: string): boolean
	local preset = PILOT_PRESETS[weaponId]
	local weapon = WeaponsConfig.Get(weaponId)
	if preset == nil or weapon == nil then
		return false
	end

	local equipped = {
		Optic = preset.DefaultEquipped.Optic,
		Muzzle = preset.DefaultEquipped.Muzzle,
		Underbarrel = preset.DefaultEquipped.Underbarrel,
		MagAmmo = preset.DefaultEquipped.MagAmmo,
	}

	local stats = computeStatsForState(weaponId, preset.SoldierClass, equipped)
	local existing = playerStates[player.UserId]
	local nextToken = if existing ~= nil then existing.ReloadToken + 1 else 1

	local state: PlayerLoadoutState = {
		SoldierClass = preset.SoldierClass,
		WeaponId = weaponId,
		Equipped = equipped,
		PlusPresets = {
			Optic = cloneStringList(preset.PlusPresets.Optic),
			Muzzle = cloneStringList(preset.PlusPresets.Muzzle),
			Underbarrel = cloneStringList(preset.PlusPresets.Underbarrel),
			MagAmmo = cloneStringList(preset.PlusPresets.MagAmmo),
		},
		ComputedStats = stats,
		AmmoInMag = stats.FinalMagazineSize,
		ReserveAmmo = weapon.ReserveAmmo,
		SwapLockUntil = os.clock() + 0.25,
		ReloadUntil = 0,
		IsReloading = false,
		ReloadToken = nextToken,
	}

	playerStates[player.UserId] = state
	player:SetAttribute("SoldierClass", state.SoldierClass)
	player:SetAttribute("EquippedWeaponId", state.WeaponId)
	player:SetAttribute("HasScopeGlint", state.ComputedStats.HasScopeGlint)
	sendLoadoutSync(player, state)
	return true
end

local function startReload(player: Player)
	local state = playerStates[player.UserId]
	if state == nil or state.IsReloading then
		return
	end

	local maxMag = state.ComputedStats.FinalMagazineSize
	if state.AmmoInMag >= maxMag or state.ReserveAmmo <= 0 then
		return
	end

	local reloadTime = state.ComputedStats.FinalReloadTime
	state.IsReloading = true
	state.ReloadUntil = os.clock() + reloadTime
	state.ReloadToken += 1
	local token = state.ReloadToken
	sendAmmoSync(player, state)

	task.delay(reloadTime, function()
		local current = playerStates[player.UserId]
		if current == nil or current.ReloadToken ~= token or not current.IsReloading then
			return
		end

		local needed = current.ComputedStats.FinalMagazineSize - current.AmmoInMag
		local transfer = math.min(needed, current.ReserveAmmo)
		current.AmmoInMag += transfer
		current.ReserveAmmo -= transfer
		current.IsReloading = false
		current.ReloadUntil = 0
		sendAmmoSync(player, current)
	end)
end

local function applyPlusSwap(player: Player, axis: string, attachmentId: string)
	local state = playerStates[player.UserId]
	if state == nil or not VALID_PLUS_AXES[axis] then
		return
	end

	local axisOptions: { string }? = (state.PlusPresets :: { [string]: { string } })[axis]
	if axisOptions == nil or not containsString(axisOptions, attachmentId) then
		return
	end

	local attachment = AttachmentsConfig.Get(attachmentId)
	local weapon = WeaponsConfig.Get(state.WeaponId)
	if attachment == nil or weapon == nil then
		return
	end

	if not attachment.IsPlusSlot or attachment.Slot ~= axis then
		return
	end

	local valid, _reason = GunsmithCalc.ValidateAttachmentForLoadout(attachment, weapon, state.SoldierClass)
	if not valid then
		return
	end

	local equippedMap = state.Equipped :: { [string]: string }
	if equippedMap[axis] == attachmentId then
		return
	end

	equippedMap[axis] = attachmentId
	state.ComputedStats = computeStatsForState(state.WeaponId, state.SoldierClass, state.Equipped)
	state.IsReloading = false
	state.ReloadUntil = 0
	state.ReloadToken += 1
	state.SwapLockUntil = os.clock() + Constants.PLUS_SWAP_DURATION_DEFAULT

	if state.AmmoInMag > state.ComputedStats.FinalMagazineSize then
		local overflow = state.AmmoInMag - state.ComputedStats.FinalMagazineSize
		state.AmmoInMag = state.ComputedStats.FinalMagazineSize
		state.ReserveAmmo += overflow
	end

	player:SetAttribute("HasScopeGlint", state.ComputedStats.HasScopeGlint)
	sendLoadoutSync(player, state)
end

local function handlePlusSwapRemote(player: Player, rawPayload: unknown)
	if type(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local axis = payload["axis"]
	local attachmentId = payload["attachmentId"]
	if type(axis) ~= "string" then
		return
	end

	if axis == "Sync" then
		local state = playerStates[player.UserId]
		if state == nil then
			assignPilotWeapon(player, DEFAULT_PILOT_WEAPON_ID)
		else
			sendLoadoutSync(player, state)
		end
		return
	end

	if axis == "Reload" then
		startReload(player)
		return
	end

	if type(attachmentId) ~= "string" then
		return
	end

	if axis == "PilotWeapon" then
		assignPilotWeapon(player, attachmentId)
		return
	end

	applyPlusSwap(player, axis, attachmentId)
end

function LoadoutPlusService.GetState(player: Player): PlayerLoadoutState?
	return playerStates[player.UserId]
end

function LoadoutPlusService.CanFire(player: Player): (boolean, string?)
	local state = playerStates[player.UserId]
	if state == nil then
		return false, "NoLoadout"
	end

	local now = os.clock()
	if now < state.SwapLockUntil then
		return false, "PlusSwapLock"
	end
	if state.IsReloading or now < state.ReloadUntil then
		return false, "Reloading"
	end
	if state.AmmoInMag <= 0 then
		return false, "EmptyMag"
	end

	return true, nil
end

function LoadoutPlusService.ConsumeAmmo(player: Player): boolean
	local state = playerStates[player.UserId]
	if state == nil or state.AmmoInMag <= 0 then
		return false
	end

	state.AmmoInMag -= 1
	sendAmmoSync(player, state)
	return true
end

function LoadoutPlusService.SyncAmmo(player: Player)
	local state = playerStates[player.UserId]
	if state ~= nil then
		sendAmmoSync(player, state)
	end
end

function LoadoutPlusService.Init()
	if isInitialized then
		return
	end

	serviceTrove = newTrove()
	plusSwapRemote = Remotes.GetRemoteEvent("Loadout_PlusSwap")
	isInitialized = true
end

function LoadoutPlusService.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		LoadoutPlusService.Init()
	end

	local trove = serviceTrove
	local remote = plusSwapRemote
	if trove == nil or remote == nil then
		error("[LoadoutPlusService] Serviço não inicializado corretamente.")
	end

	isStarted = true

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		if typeof(playerObj) == "Instance" and (playerObj :: Instance):IsA("Player") then
			handlePlusSwapRemote(playerObj :: Player, rawPayload)
		end
	end)

	trove:Connect(Players.PlayerAdded, function(playerObj: unknown)
		local player = playerObj :: Player
		assignPilotWeapon(player, DEFAULT_PILOT_WEAPON_ID)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		playerStates[player.UserId] = nil
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		assignPilotWeapon(player, DEFAULT_PILOT_WEAPON_ID)
	end
end

function LoadoutPlusService.Shutdown()
	table.clear(playerStates)
	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(LoadoutPlusService)
