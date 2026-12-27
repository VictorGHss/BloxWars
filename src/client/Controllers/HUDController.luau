--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = Shared:WaitForChild("Net")
local Remotes = require(Net:WaitForChild("Remotes"))
local CameraRecoilController = require(script.Parent:WaitForChild("CameraRecoilController"))
local MovementController = require(script.Parent:WaitForChild("MovementController"))
local WeaponClientController = require(script.Parent:WaitForChild("WeaponClientController"))
local WorldToolsClientController = require(script.Parent:WaitForChild("WorldToolsClientController"))

type ClientWeaponState = WeaponClientController.ClientWeaponState

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

local PILOT_WEAPONS: { { Key: Enum.KeyCode, Id: string, Label: string } } = {
	{ Key = Enum.KeyCode.Six, Id = "MP-5A", Label = "[6] Assalto" },
	{ Key = Enum.KeyCode.Seven, Id = "M4A1", Label = "[7] Engenheiro" },
	{ Key = Enum.KeyCode.Eight, Id = "M249 SAW", Label = "[8] Suporte" },
	{ Key = Enum.KeyCode.Nine, Id = "M40A5", Label = "[9] Recon" },
}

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

local HUDController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local hitClaimRemote: RemoteEvent? = nil

local hpFill: Frame? = nil
local hpText: TextLabel? = nil
local staminaBg: Frame? = nil
local staminaFill: Frame? = nil
local moveStateBadge: TextLabel? = nil
local weaponNameLabel: TextLabel? = nil
local ammoLabel: TextLabel? = nil
local stateLabel: TextLabel? = nil
local crosshairFrame: Frame? = nil
local crosshairProngs: { Frame } = {}
local hitmarkerFrame: Frame? = nil
local killfeedFrame: Frame? = nil
local weaponButtons: { [string]: TextButton } = {}

local hitmarkerUntil = 0
local isInitialized = false
local isStarted = false

local function isAnyMenuOpen(): boolean
	return localPlayer:GetAttribute("CursorUnlocked") == true
		or localPlayer:GetAttribute("PlusMenuOpen") == true
		or localPlayer:GetAttribute("GadgetMenuOpen") == true
end

local function showHitmarker(isHeadshot: boolean, isKill: boolean)
	local hm = hitmarkerFrame
	if hm == nil then
		return
	end

	local color = if isKill
		then Color3.fromRGB(255, 70, 70)
		elseif isHeadshot then Color3.fromRGB(255, 200, 50)
		else Color3.fromRGB(255, 255, 255)

	for _, child in ipairs(hm:GetChildren()) do
		if child:IsA("Frame") then
			child.BackgroundColor3 = color
		end
	end

	hm.Visible = true
	hitmarkerUntil = os.clock() + (if isKill then 0.22 else 0.14)
end

local function pushKillfeed(killerName: string, victimName: string, weaponId: string, isHeadshot: boolean)
	local kf = killfeedFrame
	if kf == nil then
		return
	end

	local entries: { TextLabel } = {}
	for _, child in ipairs(kf:GetChildren()) do
		if child:IsA("TextLabel") then
			table.insert(entries, child)
		end
	end
	if #entries >= 5 then
		entries[1]:Destroy()
	end

	local entry = Instance.new("TextLabel")
	entry.Size = UDim2.new(1, 0, 0, 22)
	entry.BackgroundColor3 = Color3.fromRGB(16, 20, 26)
	entry.BackgroundTransparency = 0.35
	entry.BorderSizePixel = 0
	entry.Font = Enum.Font.GothamMedium
	entry.TextSize = 12
	entry.TextXAlignment = Enum.TextXAlignment.Right
	entry.TextColor3 = if isHeadshot then Color3.fromRGB(255, 215, 110) else Color3.fromRGB(235, 240, 245)
	entry.Text = string.format("%s  [%s%s]  %s  ", killerName, weaponId, if isHeadshot then " HS" else "", victimName)
	entry.Parent = kf

	task.delay(5, function()
		if entry.Parent ~= nil then
			entry:Destroy()
		end
	end)
end

local function updateWeaponHUD(state: ClientWeaponState?)
	if state == nil then
		return
	end
	if weaponNameLabel ~= nil then
		weaponNameLabel.Text = string.format("%s  •  %s", state.WeaponId, state.SoldierClass)
	end
	if ammoLabel ~= nil then
		ammoLabel.Text = string.format("%d / %d", state.AmmoInMag, state.ReserveAmmo)
	end
	for weaponId, button in pairs(weaponButtons) do
		local active = weaponId == state.WeaponId
		button.BackgroundColor3 = if active then Color3.fromRGB(48, 122, 188) else Color3.fromRGB(24, 28, 34)
		button.TextColor3 = if active then Color3.fromRGB(255, 255, 255) else Color3.fromRGB(190, 198, 208)
	end
end

local function buildUI(trove: TroveLike)
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "BloxWarsHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	gui.Parent = playerGui
	trove:Add(gui)

	-- Crosshair central (retículo legível com ponto + 4 traços e contorno suave)
	local crosshair = Instance.new("Frame")
	crosshair.Size = UDim2.fromOffset(26, 26)
	crosshair.Position = UDim2.new(0.5, -13, 0.5, -13)
	crosshair.BackgroundTransparency = 1
	crosshair.Parent = gui
	crosshairFrame = crosshair

	local dot = Instance.new("Frame")
	dot.Size = UDim2.fromOffset(4, 4)
	dot.Position = UDim2.new(0.5, -2, 0.5, -2)
	dot.BackgroundColor3 = Color3.fromRGB(240, 255, 240)
	dot.BorderSizePixel = 1
	dot.BorderColor3 = Color3.fromRGB(15, 20, 25)
	dot.Parent = crosshair

	local prongDefs = {
		{ UDim2.fromOffset(2, 6), UDim2.new(0.5, -1, 0, 0) },
		{ UDim2.fromOffset(2, 6), UDim2.new(0.5, -1, 1, -6) },
		{ UDim2.fromOffset(6, 2), UDim2.new(0, 0, 0.5, -1) },
		{ UDim2.fromOffset(6, 2), UDim2.new(1, -6, 0.5, -1) },
	}
	table.clear(crosshairProngs)
	for _, def in ipairs(prongDefs) do
		local prong = Instance.new("Frame")
		prong.Size = def[1]
		prong.Position = def[2]
		prong.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		prong.BackgroundTransparency = 0.15
		prong.BorderSizePixel = 1
		prong.BorderColor3 = Color3.fromRGB(15, 20, 25)
		prong.Parent = crosshair
		table.insert(crosshairProngs, prong)
	end

	-- Hitmarker
	local hm = Instance.new("Frame")
	hm.Size = UDim2.fromOffset(22, 22)
	hm.Position = UDim2.new(0.5, -11, 0.5, -11)
	hm.BackgroundTransparency = 1
	hm.Visible = false
	hm.Parent = gui
	hitmarkerFrame = hm

	for _, rotation in ipairs({ 45, -45 }) do
		local bar = Instance.new("Frame")
		bar.Size = UDim2.fromOffset(2, 16)
		bar.Position = UDim2.new(0.5, -1, 0.5, -8)
		bar.Rotation = rotation
		bar.BorderSizePixel = 0
		bar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		bar.Parent = hm
	end

	-- Barra de HP (inferior esquerda)
	local hpPanel = Instance.new("Frame")
	hpPanel.Size = UDim2.fromOffset(220, 42)
	hpPanel.Position = UDim2.new(0, 24, 1, -68)
	hpPanel.BackgroundColor3 = Color3.fromRGB(16, 20, 26)
	hpPanel.BackgroundTransparency = 0.25
	hpPanel.BorderSizePixel = 0
	hpPanel.Parent = gui

	local hpBarBg = Instance.new("Frame")
	hpBarBg.Size = UDim2.new(1, -16, 0, 10)
	hpBarBg.Position = UDim2.fromOffset(8, 24)
	hpBarBg.BackgroundColor3 = Color3.fromRGB(40, 46, 54)
	hpBarBg.BorderSizePixel = 0
	hpBarBg.Parent = hpPanel

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = Color3.fromRGB(72, 200, 120)
	fill.BorderSizePixel = 0
	fill.Parent = hpBarBg
	hpFill = fill

	local hpLbl = Instance.new("TextLabel")
	hpLbl.Size = UDim2.new(1, -16, 0, 18)
	hpLbl.Position = UDim2.fromOffset(8, 4)
	hpLbl.BackgroundTransparency = 1
	hpLbl.Font = Enum.Font.GothamBold
	hpLbl.TextSize = 13
	hpLbl.TextXAlignment = Enum.TextXAlignment.Left
	hpLbl.TextColor3 = Color3.fromRGB(240, 244, 248)
	hpLbl.Text = "100 HP"
	hpLbl.Parent = hpPanel
	hpText = hpLbl

	-- Barra discreta de Stamina (acima do HP)
	local stBg = Instance.new("Frame")
	stBg.Size = UDim2.fromOffset(220, 5)
	stBg.Position = UDim2.new(0, 24, 1, -78)
	stBg.BackgroundColor3 = Color3.fromRGB(30, 34, 40)
	stBg.BorderSizePixel = 0
	stBg.Visible = false
	stBg.Parent = gui
	staminaBg = stBg

	local stFill = Instance.new("Frame")
	stFill.Size = UDim2.fromScale(1, 1)
	stFill.BackgroundColor3 = Color3.fromRGB(115, 195, 255)
	stFill.BorderSizePixel = 0
	stFill.Parent = stBg
	staminaFill = stFill

	-- Badge discreto de estado de movimento (acima da barra de stamina)
	local moveBadge = Instance.new("TextLabel")
	moveBadge.Size = UDim2.fromOffset(96, 18)
	moveBadge.Position = UDim2.new(0, 24, 1, -100)
	moveBadge.BackgroundColor3 = Color3.fromRGB(16, 20, 26)
	moveBadge.BackgroundTransparency = 0.3
	moveBadge.BorderSizePixel = 0
	moveBadge.Font = Enum.Font.GothamBold
	moveBadge.TextSize = 11
	moveBadge.TextColor3 = Color3.fromRGB(220, 228, 236)
	moveBadge.Text = "IDLE"
	moveBadge.Parent = gui
	moveStateBadge = moveBadge

	-- Dicas curtas de controles (rodapé central)
	local hints = Instance.new("TextLabel")
	hints.Size = UDim2.fromOffset(720, 18)
	hints.Position = UDim2.new(0.5, -360, 1, -24)
	hints.BackgroundTransparency = 1
	hints.Font = Enum.Font.GothamMedium
	hints.TextSize = 11
	hints.TextTransparency = 0.25
	hints.TextColor3 = Color3.fromRGB(225, 232, 240)
	hints.Text =
		"[Q] Gadget 1  |  [X] Gadget 2  |  [G] Tático  |  [E] Interagir (Veículos/Tirolesa)  |  [F] Sair  |  [P] Menu"
	hints.Parent = gui

	-- Painel de arma / munição (inferior direita)
	local ammoPanel = Instance.new("Frame")
	ammoPanel.Size = UDim2.fromOffset(240, 64)
	ammoPanel.Position = UDim2.new(1, -264, 1, -90)
	ammoPanel.BackgroundColor3 = Color3.fromRGB(16, 20, 26)
	ammoPanel.BackgroundTransparency = 0.25
	ammoPanel.BorderSizePixel = 0
	ammoPanel.Parent = gui

	local wLabel = Instance.new("TextLabel")
	wLabel.Size = UDim2.new(1, -16, 0, 18)
	wLabel.Position = UDim2.fromOffset(8, 6)
	wLabel.BackgroundTransparency = 1
	wLabel.Font = Enum.Font.GothamBold
	wLabel.TextSize = 12
	wLabel.TextXAlignment = Enum.TextXAlignment.Right
	wLabel.TextColor3 = Color3.fromRGB(185, 200, 215)
	wLabel.Text = "M4A1 • Engineer"
	wLabel.Parent = ammoPanel
	weaponNameLabel = wLabel

	local aLabel = Instance.new("TextLabel")
	aLabel.Size = UDim2.new(1, -16, 0, 28)
	aLabel.Position = UDim2.fromOffset(8, 22)
	aLabel.BackgroundTransparency = 1
	aLabel.Font = Enum.Font.GothamBlack
	aLabel.TextSize = 24
	aLabel.TextXAlignment = Enum.TextXAlignment.Right
	aLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	aLabel.Text = "30 / 150"
	aLabel.Parent = ammoPanel
	ammoLabel = aLabel

	local sLabel = Instance.new("TextLabel")
	sLabel.Size = UDim2.new(1, -16, 0, 14)
	sLabel.Position = UDim2.fromOffset(8, 48)
	sLabel.BackgroundTransparency = 1
	sLabel.Font = Enum.Font.GothamMedium
	sLabel.TextSize = 11
	sLabel.TextXAlignment = Enum.TextXAlignment.Right
	sLabel.TextColor3 = Color3.fromRGB(255, 210, 120)
	sLabel.Text = ""
	sLabel.Parent = ammoPanel
	stateLabel = sLabel

	-- Seletor rápido das 4 armas piloto (topo esquerda)
	local selector = Instance.new("Frame")
	selector.Size = UDim2.fromOffset(420, 28)
	selector.Position = UDim2.fromOffset(24, 18)
	selector.BackgroundTransparency = 1
	selector.Parent = gui

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 6)
	layout.Parent = selector

	for _, entry in ipairs(PILOT_WEAPONS) do
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.fromOffset(98, 26)
		btn.BorderSizePixel = 0
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 11
		btn.BackgroundColor3 = Color3.fromRGB(24, 28, 34)
		btn.TextColor3 = Color3.fromRGB(190, 198, 208)
		btn.Text = entry.Label
		btn.Parent = selector
		weaponButtons[entry.Id] = btn

		local weaponId = entry.Id
		btn.MouseButton1Click:Connect(function()
			WorldToolsClientController.EquipPrimary()
			WeaponClientController.RequestPilotWeapon(weaponId)
		end)
	end

	-- Killfeed (topo direita)
	local kf = Instance.new("Frame")
	kf.Size = UDim2.fromOffset(300, 130)
	kf.Position = UDim2.new(1, -324, 0, 18)
	kf.BackgroundTransparency = 1
	kf.Parent = gui
	killfeedFrame = kf

	local kfLayout = Instance.new("UIListLayout")
	kfLayout.FillDirection = Enum.FillDirection.Vertical
	kfLayout.Padding = UDim.new(0, 4)
	kfLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	kfLayout.Parent = kf
end

local function stepHUD()
	local character = localPlayer.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil and hpFill ~= nil and hpText ~= nil then
		local ratio = math.clamp(humanoid.Health / math.max(1, humanoid.MaxHealth), 0, 1)
		hpFill.Size = UDim2.fromScale(ratio, 1)
		hpFill.BackgroundColor3 = if ratio < 0.35 then Color3.fromRGB(235, 75, 75) else Color3.fromRGB(72, 200, 120)
		hpText.Text = string.format("%d HP", math.ceil(humanoid.Health))
	end

	if staminaBg ~= nil and staminaFill ~= nil then
		local ratio = math.clamp(MovementController.GetStaminaRatio(), 0, 1)
		local exhausted = MovementController.IsExhausted()
		staminaBg.Visible = ratio < 0.99 or exhausted
		staminaFill.Size = UDim2.fromScale(ratio, 1)
		staminaFill.BackgroundColor3 = if exhausted then Color3.fromRGB(235, 110, 60) else Color3.fromRGB(115, 195, 255)
	end

	if moveStateBadge ~= nil then
		local feedbackText = localPlayer:GetAttribute("MovementFeedback")
		local feedbackTime = localPlayer:GetAttribute("MovementFeedbackTime")
		if type(feedbackText) == "string" and type(feedbackTime) == "number" and os.clock() - feedbackTime <= 0.9 then
			moveStateBadge.Text = feedbackText
			moveStateBadge.TextColor3 = Color3.fromRGB(255, 230, 110)
		else
			local moveState = MovementController.GetState()
			if moveState == "Run" then
				moveStateBadge.Text = "WALK"
				moveStateBadge.TextColor3 = Color3.fromRGB(210, 220, 230)
			elseif moveState == "Sprint" then
				moveStateBadge.Text = "SPRINT"
				moveStateBadge.TextColor3 = Color3.fromRGB(120, 225, 155)
			elseif moveState == "Slide" or moveState == "SlideCancel" then
				moveStateBadge.Text = "SLIDE"
				moveStateBadge.TextColor3 = Color3.fromRGB(120, 200, 255)
			elseif moveState == "DolphinDive" then
				moveStateBadge.Text = "DIVE"
				moveStateBadge.TextColor3 = Color3.fromRGB(255, 185, 90)
			elseif moveState == "Vault" then
				moveStateBadge.Text = "VAULT"
				moveStateBadge.TextColor3 = Color3.fromRGB(235, 210, 115)
			else
				moveStateBadge.Text = "IDLE"
				moveStateBadge.TextColor3 = Color3.fromRGB(175, 185, 198)
			end
		end
	end

	if crosshairFrame ~= nil then
		local menuOpen = isAnyMenuOpen()
		local inADS = CameraRecoilController.IsADS()
		crosshairFrame.Visible = not menuOpen
		for _, prong in ipairs(crosshairProngs) do
			prong.Visible = not inADS
		end
	end

	if hitmarkerFrame ~= nil and hitmarkerFrame.Visible and os.clock() >= hitmarkerUntil then
		hitmarkerFrame.Visible = false
	end

	local state = WeaponClientController.GetState()
	if state ~= nil and stateLabel ~= nil then
		local lockLeft = math.max(0, state.SwapLockUntil - os.clock())
		if state.IsReloading then
			stateLabel.Text = "RECARREGANDO..."
		elseif lockLeft > 0.02 then
			stateLabel.Text = string.format("TROCA PLUS (%.1fs)", lockLeft)
		else
			stateLabel.Text = "[T] Plus  •  [R] Recarga"
		end
	end
end

function HUDController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	hitClaimRemote = Remotes.GetRemoteEvent("Combat_HitClaim")
	isInitialized = true
end

function HUDController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		HUDController.Init()
	end

	local trove = controllerTrove
	local hRemote = hitClaimRemote
	if trove == nil or hRemote == nil then
		error("[HUDController] Controller não inicializado.")
	end

	isStarted = true
	buildUI(trove)

	local unsubscribe = WeaponClientController.SubscribeStateChanged(function(state: ClientWeaponState)
		updateWeaponHUD(state)
	end)
	trove:Add(unsubscribe)

	trove:Connect(hRemote.OnClientEvent, function(rawPayload: unknown)
		if type(rawPayload) ~= "table" then
			return
		end
		local payload = rawPayload :: { [string]: unknown }
		local kind = payload["kind"]
		if kind == "HitConfirm" then
			showHitmarker(payload["isHeadshot"] == true, payload["isKill"] == true)
		elseif kind == "KillFeed" then
			local killer = payload["killerName"]
			local victim = payload["victimName"]
			local weaponId = payload["weaponId"]
			if type(killer) == "string" and type(victim) == "string" and type(weaponId) == "string" then
				pushKillfeed(killer, victim, weaponId, payload["isHeadshot"] == true)
			end
		end
	end)

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true or isAnyMenuOpen() or localPlayer:GetAttribute("InVehicleControl") == true then
			return
		end
		local input = inputObj :: InputObject
		for _, entry in ipairs(PILOT_WEAPONS) do
			if input.KeyCode == entry.Key then
				WorldToolsClientController.EquipPrimary()
				WeaponClientController.RequestPilotWeapon(entry.Id)
				break
			end
		end
	end)

	trove:Connect(RunService.RenderStepped, function(_dtObj: unknown)
		stepHUD()
	end)
end

function HUDController.Destroy()
	table.clear(weaponButtons)
	hpFill = nil
	hpText = nil
	staminaBg = nil
	staminaFill = nil
	moveStateBadge = nil
	weaponNameLabel = nil
	ammoLabel = nil
	stateLabel = nil
	crosshairFrame = nil
	hitmarkerFrame = nil
	killfeedFrame = nil
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(HUDController)
