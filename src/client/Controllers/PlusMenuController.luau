--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local AttachmentsConfig = require(Config:WaitForChild("AttachmentsConfig"))
local WeaponClientController = require(script.Parent:WaitForChild("WeaponClientController"))

type ClientWeaponState = WeaponClientController.ClientWeaponState

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type AxisDescriptor = {
	Axis: string,
	Label: string,
	KeyHint: string,
	Position: UDim2,
}

local AXES: { AxisDescriptor } = {
	{ Axis = "Optic", Label = "MIRA", KeyHint = "[1]", Position = UDim2.new(0.5, -110, 0.5, -165) },
	{ Axis = "MagAmmo", Label = "MUNIÇÃO", KeyHint = "[2]", Position = UDim2.new(0.5, 115, 0.5, -35) },
	{ Axis = "Underbarrel", Label = "ACOPLAMENTO", KeyHint = "[3]", Position = UDim2.new(0.5, -110, 0.5, 95) },
	{ Axis = "Muzzle", Label = "BOCA", KeyHint = "[4]", Position = UDim2.new(0.5, -335, 0.5, -35) },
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

local function getDisplayName(attachmentId: string): string
	local config = AttachmentsConfig.Get(attachmentId)
	if config ~= nil then
		return config.DisplayName
	end
	return attachmentId
end

local PlusMenuController = {}

local localPlayer = Players.LocalPlayer
local controllerTrove: TroveLike? = nil
local rootFrame: Frame? = nil
local statusLabel: TextLabel? = nil
local axisContainers: { [string]: Frame } = {}
local isOpen = false
local isInitialized = false
local isStarted = false

local function cycleAxis(axis: string)
	local state = WeaponClientController.GetState()
	if state == nil then
		return
	end

	local presetsMap = state.PlusPresets :: { [string]: { string } }
	local equippedMap = state.Equipped :: { [string]: string }
	local options = presetsMap[axis]
	if options == nil or #options == 0 then
		return
	end

	local currentId = equippedMap[axis]
	local currentIndex = table.find(options, currentId) or 0
	local nextIndex = (currentIndex % #options) + 1
	WeaponClientController.RequestPlusSwap(axis, options[nextIndex])
end

local function renderMenu(state: ClientWeaponState?)
	if state == nil then
		return
	end

	local presetsMap = state.PlusPresets :: { [string]: { string } }
	local equippedMap = state.Equipped :: { [string]: string }

	for _, desc in ipairs(AXES) do
		local container = axisContainers[desc.Axis]
		if container == nil then
			continue
		end

		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("TextButton") then
				child:Destroy()
			end
		end

		local options = presetsMap[desc.Axis] or {}
		local equippedId = equippedMap[desc.Axis]
		for index, attachmentId in ipairs(options) do
			local btn = Instance.new("TextButton")
			btn.Size = UDim2.new(1, -12, 0, 22)
			btn.Position = UDim2.fromOffset(6, 22 + (index - 1) * 24)
			btn.AutoButtonColor = true
			btn.BorderSizePixel = 0
			btn.Font = Enum.Font.GothamMedium
			btn.TextSize = 12
			local isEquipped = attachmentId == equippedId
			btn.BackgroundColor3 = if isEquipped then Color3.fromRGB(48, 130, 86) else Color3.fromRGB(34, 38, 44)
			btn.TextColor3 = if isEquipped then Color3.fromRGB(255, 255, 255) else Color3.fromRGB(205, 212, 220)
			btn.Text = (if isEquipped then "• " else "") .. getDisplayName(attachmentId)
			btn.Parent = container

			local targetAxis = desc.Axis
			btn.MouseButton1Click:Connect(function()
				WeaponClientController.RequestPlusSwap(targetAxis, attachmentId)
			end)
		end
	end

	if statusLabel ~= nil then
		local lockRemaining = math.max(0, state.SwapLockUntil - os.clock())
		if lockRemaining > 0.02 then
			statusLabel.Text = string.format("Ajustando acessório... %.1fs", lockRemaining)
		else
			statusLabel.Text = string.format("%s  |  Segure [T] + [1-4] ou clique", state.WeaponId)
		end
	end
end

local function setOpen(open: boolean)
	if isOpen == open then
		return
	end
	isOpen = open
	if open then
		localPlayer:SetAttribute("GadgetMenuOpen", false)
	end
	localPlayer:SetAttribute("PlusMenuOpen", open)
	if rootFrame ~= nil then
		rootFrame.Visible = open
	end
	if open then
		renderMenu(WeaponClientController.GetState())
	end
end

local function buildUI(trove: TroveLike)
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "BloxWarsPlusMenu"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 15
	gui.Parent = playerGui
	trove:Add(gui)

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	frame.BackgroundTransparency = 0.72
	frame.Visible = false
	frame.Parent = gui
	rootFrame = frame

	local status = Instance.new("TextLabel")
	status.Size = UDim2.fromOffset(320, 28)
	status.Position = UDim2.new(0.5, -160, 0.5, -14)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamBold
	status.TextSize = 14
	status.TextColor3 = Color3.fromRGB(240, 244, 248)
	status.Text = "SISTEMA PLUS"
	status.Parent = frame
	statusLabel = status

	for _, desc in ipairs(AXES) do
		local container = Instance.new("Frame")
		container.Name = "Axis_" .. desc.Axis
		container.Size = UDim2.fromOffset(220, 100)
		container.Position = desc.Position
		container.BackgroundColor3 = Color3.fromRGB(18, 22, 28)
		container.BackgroundTransparency = 0.15
		container.BorderSizePixel = 0
		container.Parent = frame

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = container

		local header = Instance.new("TextLabel")
		header.Size = UDim2.new(1, -12, 0, 20)
		header.Position = UDim2.fromOffset(6, 2)
		header.BackgroundTransparency = 1
		header.Font = Enum.Font.GothamBold
		header.TextSize = 11
		header.TextXAlignment = Enum.TextXAlignment.Left
		header.TextColor3 = Color3.fromRGB(160, 198, 255)
		header.Text = string.format("%s %s", desc.KeyHint, desc.Label)
		header.Parent = container

		axisContainers[desc.Axis] = container
	end
end

function PlusMenuController.IsOpen(): boolean
	return isOpen
end

function PlusMenuController.Init()
	if isInitialized then
		return
	end
	controllerTrove = newTrove()
	isInitialized = true
end

function PlusMenuController.Start()
	if isStarted then
		return
	end
	if not isInitialized then
		PlusMenuController.Init()
	end

	local trove = controllerTrove
	if trove == nil then
		error("[PlusMenuController] Controller não inicializado.")
	end

	isStarted = true
	localPlayer:SetAttribute("PlusMenuOpen", false)
	buildUI(trove)

	local unsubscribe = WeaponClientController.SubscribeStateChanged(function(state: ClientWeaponState)
		if isOpen then
			renderMenu(state)
		end
	end)
	trove:Add(unsubscribe)

	trove:Connect(localPlayer:GetAttributeChangedSignal("GadgetMenuOpen"), function()
		if isOpen and localPlayer:GetAttribute("GadgetMenuOpen") == true then
			setOpen(false)
		end
	end)

	trove:Connect(localPlayer:GetAttributeChangedSignal("PlusMenuOpen"), function()
		if isOpen and localPlayer:GetAttribute("PlusMenuOpen") == false then
			isOpen = false
			if rootFrame ~= nil then
				rootFrame.Visible = false
			end
		end
	end)

	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processedObj: unknown)
		if processedObj == true then
			return
		end
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.T then
			setOpen(true)
		elseif isOpen then
			if input.KeyCode == Enum.KeyCode.One then
				cycleAxis("Optic")
			elseif input.KeyCode == Enum.KeyCode.Two then
				cycleAxis("MagAmmo")
			elseif input.KeyCode == Enum.KeyCode.Three then
				cycleAxis("Underbarrel")
			elseif input.KeyCode == Enum.KeyCode.Four then
				cycleAxis("Muzzle")
			end
		end
	end)

	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown, _processedObj: unknown)
		local input = inputObj :: InputObject
		if input.KeyCode == Enum.KeyCode.T then
			setOpen(false)
		end
	end)
end

function PlusMenuController.Destroy()
	setOpen(false)
	table.clear(axisContainers)
	rootFrame = nil
	statusLabel = nil
	local trove = controllerTrove
	if trove ~= nil then
		controllerTrove = nil
		trove:Destroy()
	end
	isStarted = false
	isInitialized = false
end

return table.freeze(PlusMenuController)
