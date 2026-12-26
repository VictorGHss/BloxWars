--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local CollectionService = game:GetService("CollectionService")
local ProximityPromptService = game:GetService("ProximityPromptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
local Classes = require(Shared:WaitForChild("Config"):WaitForChild("ClassesConfig"))
local RaycastUtil = require(Shared:WaitForChild("Util"):WaitForChild("RaycastUtil"))
local Trove = require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Trove"))
local MovementController = require(script.Parent:WaitForChild("MovementController"))

type Cleanup = {
	Connect: (self: Cleanup, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: Cleanup, object: T, method: string?) -> T,
	Destroy: (self: Cleanup) -> (),
}

local Controller = {}
local player = Players.LocalPlayer
local scope: Cleanup? = nil
local ui: ScreenGui? = nil
local panel: Frame? = nil
local status: TextLabel? = nil
local staticLayer: Frame? = nil
local preview: Part? = nil
local drone: BasePart? = nil
local savedCameraType: Enum.CameraType? = nil
local savedSubject: Instance? = nil
local savedMouse: Enum.MouseBehavior? = nil
local savedTool: unknown = nil
local droneCFrame = CFrame.identity
local heldSlot: number? = nil
local selectedSlot = 1
local menuOpen = false
local droneSend = 0
local noiseTime = 0
local feedback = ""
local feedbackUntil = 0
local anchorFeedback = ""
local hookActionSeq = 0
local hookReadyAt = 0

local function showFeedback(message: string)
	feedback = message
	feedbackUntil = os.clock() + 2
end

local visibleVehiclePrompts: { [ProximityPrompt]: boolean } = {}

local function aimedCable(): Vector3?
	local camera = workspace.CurrentCamera
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not camera or not root or not root:IsA("BasePart") then
		return nil
	end
	local center = camera.ViewportSize * 0.5
	local best: Vector3? = nil
	local bestDistance = 30
	for _, instance in ipairs(CollectionService:GetTagged("Zipline")) do
		if not instance:IsA("BasePart") or instance:GetAttribute("RailId") == nil then
			continue
		end
		local half = instance.Size.Z * 0.5
		local a = instance.CFrame:PointToWorldSpace(Vector3.new(0, 0, -half))
		local b = instance.CFrame:PointToWorldSpace(Vector3.new(0, 0, half))
		local sa, va = camera:WorldToViewportPoint(a)
		local sb, vb = camera:WorldToViewportPoint(b)
		if not va and not vb then
			continue
		end
		local start = Vector2.new(sa.X, sa.Y)
		local span = Vector2.new(sb.X, sb.Y) - start
		local t = if span:Dot(span) > 0.01 then math.clamp((center - start):Dot(span) / span:Dot(span), 0, 1) else 0
		local point = a:Lerp(b, t)
		local distance = (start + span * t - center).Magnitude
		if distance < bestDistance and (point - root.Position).Magnitude <= 14 then
			bestDistance = distance
			best = point
		end
	end
	return best
end

local function cursorUnlocked(): boolean
	return menuOpen or player:GetAttribute("CursorUnlocked") == true or player:GetAttribute("PlusMenuOpen") == true
end

local menuScope: Cleanup? = nil
local SLOT_KEYS = { "Q", "X", "G" }
local tactical = { "FragM67", "MedStim", "ThrowingKnife" }
local extraClass: { [string]: { string } } = { Engineer = { "MBTLAW", "VehicleSupply" } }
local variants: { [string]: { string } } = {
	GrenadeLauncher = { "Smoke", "HE", "Incendiary" },
	ATMine = { "M15", "SLAM", "PTKM-1R" },
	Javelin = { "Javelin", "MBTLAW" },
	TrophySystem = { "GPDIS", "MP-APS" },
	C4 = { "C4", "C5" },
}

local function ew(action: string, position: Vector3, fields: { [string]: unknown }?)
	local payload: { [string]: unknown } = { actionType = action, position = position, targetId = "" }
	if fields then
		for key, value in pairs(fields) do
			payload[key] = value
		end
	end
	Remotes.GetRemoteEvent("EW_Action"):FireServer(payload)
end

local function cameraAim(): Vector3
	local camera = workspace.CurrentCamera
	if not camera then
		return Vector3.zero
	end
	local ray = camera:ViewportPointToRay(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
	local ignore: { Instance } = {}
	if player.Character then
		table.insert(ignore, player.Character)
	end
	if preview then
		table.insert(ignore, preview)
	end
	if drone then
		table.insert(ignore, drone)
	end
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 300, RaycastUtil.CreateParams(ignore))
	return if hit then hit.Position else ray.Origin + ray.Direction * 300
end

local function squadAction(kind: string, position: Vector3, id: string?)
	Remotes.GetRemoteEvent("Squad_SpotOrOrder"):FireServer({ type = kind, targetPos = position, targetId = id })
end

local function stopDrone()
	drone = nil
	local camera = workspace.CurrentCamera
	if camera and savedCameraType then
		camera.CameraType = savedCameraType
		if savedSubject and savedSubject.Parent then
			camera.CameraSubject = savedSubject
		end
	end
	if savedMouse then
		UserInputService.MouseBehavior = savedMouse
	end
	if player:GetAttribute("ActiveToolSlot") == "HackerDrone" then
		player:SetAttribute("ActiveToolSlot", savedTool)
	end
	savedTool = nil
	savedCameraType = nil
	savedSubject = nil
	savedMouse = nil
	ContextActionService:UnbindAction("BloxWarsDroneFire")
end

local function startDrone(part: BasePart)
	stopDrone()
	local camera = workspace.CurrentCamera
	if not camera or cursorUnlocked() then
		ew("DroneExit", Vector3.zero)
		return
	end
	drone = part
	savedCameraType = camera.CameraType
	savedSubject = camera.CameraSubject
	savedMouse = UserInputService.MouseBehavior
	savedTool = player:GetAttribute("ActiveToolSlot")
	player:SetAttribute("ActiveToolSlot", "HackerDrone")
	droneCFrame = camera.CFrame.Rotation + part.Position
	camera.CameraType = Enum.CameraType.Scriptable
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	ContextActionService:BindActionAtPriority("BloxWarsDroneFire", function(_name: string, state: Enum.UserInputState)
		if cursorUnlocked() then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			ew("DroneHack", cameraAim())
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.UserInputType.MouseButton1)
end

local function label(parent: Instance, text: string, size: UDim2, position: UDim2): TextLabel
	local item = Instance.new("TextLabel")
	item.BackgroundColor3 = Color3.fromRGB(20, 27, 34)
	item.BackgroundTransparency = 0.18
	item.TextColor3 = Color3.fromRGB(235, 243, 249)
	item.Font = Enum.Font.GothamMedium
	item.TextSize = 14
	item.Text = text
	item.Size = size
	item.Position = position
	item.Parent = parent
	return item
end

local function button(parent: Instance, text: string, y: number, callback: () -> ()): TextButton
	local item = Instance.new("TextButton")
	item.BackgroundColor3 = Color3.fromRGB(38, 51, 62)
	item.TextColor3 = Color3.fromRGB(235, 243, 249)
	item.Font = Enum.Font.GothamMedium
	item.TextSize = 14
	item.Text = text
	item.Size = UDim2.new(1, -16, 0, 30)
	item.Position = UDim2.fromOffset(8, y)
	item.Parent = parent
	local child = menuScope
	if child then
		child:Connect(item.Activated, callback)
	end
	return item
end

local function closeMenu()
	if not menuOpen then
		return
	end
	if menuScope then
		menuScope:Destroy()
		menuScope = nil
	end
	if panel then
		panel:Destroy()
		panel = nil
	end
	menuOpen = false
	player:SetAttribute("GadgetMenuOpen", false)
	player:SetAttribute("CursorUnlocked", false)
end

local function openMenu(respawn: boolean)
	closeMenu()
	local root = ui
	if not root then
		return
	end
	menuScope = Trove.new() :: Cleanup
	menuOpen = true
	heldSlot = nil
	player:SetAttribute("PlusMenuOpen", false)
	player:SetAttribute("GadgetMenuOpen", true)
	player:SetAttribute("CursorUnlocked", true)

	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(0.5, 0.5)
	frame.Size = UDim2.fromOffset(340, 410)
	frame.BackgroundColor3 = Color3.fromRGB(20, 27, 34)
	frame.Parent = root
	panel = frame
	local modal = Instance.new("TextButton")
	modal.Name = "CursorModal"
	modal.Size = UDim2.fromScale(1, 1)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.Modal = true
	modal.Selectable = false
	modal.Parent = frame
	local scroll = Instance.new("ScrollingFrame")
	scroll.ZIndex = 2
	scroll.Size = UDim2.new(1, 0, 1, -42)
	scroll.Position = UDim2.fromOffset(0, 42)
	scroll.BackgroundTransparency = 1
	scroll.ScrollBarThickness = 5
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.new()
	scroll.Parent = frame
	local title = label(
		frame,
		if respawn then "Renascimento do pelotão" else "Equipamentos · selecione o slot",
		UDim2.new(1, 0, 0, 40),
		UDim2.new()
	)
	title.ZIndex = 2
	title.BackgroundTransparency = 1
	local y = 4
	if respawn then
		for _, ally in ipairs(Players:GetPlayers()) do
			if
				ally ~= player
				and ally:GetAttribute("SquadId") ~= nil
				and ally:GetAttribute("SquadId") == player:GetAttribute("SquadId")
			then
				button(scroll, "Aliado · " .. ally.DisplayName, y, function()
					squadAction("SpawnAlly", Vector3.zero, tostring(ally.UserId))
					closeMenu()
				end)
				y += 34
			end
		end
		for _, beacon in ipairs(CollectionService:GetTagged("SpawnBeacon")) do
			local id = beacon:GetAttribute("EntityId")
			if type(id) == "string" and beacon:GetAttribute("SquadId") == player:GetAttribute("SquadId") then
				button(scroll, "Beacon · " .. id:sub(1, 8), y, function()
					squadAction("SpawnBeacon", Vector3.zero, id)
					closeMenu()
				end)
				y += 34
			end
		end
	else
		for slot = 1, 3 do
			button(
				scroll,
				(if selectedSlot == slot then "● " else "○ ")
					.. SLOT_KEYS[slot]
					.. " · "
					.. tostring(player:GetAttribute("GadgetSlot" .. slot)),
				y,
				function()
					selectedSlot = slot
					openMenu(false)
				end
			)
			y += 34
		end
		local class = player:GetAttribute("SoldierClass")
		local classId = if class == "Engineer" or class == "Support" or class == "Recon" then class else "Assault"
		local items: { string } = if selectedSlot == 3 then tactical else table.clone(Classes.Classes[classId].Gadgets)
		if selectedSlot ~= 3 then
			local filtered: { string } = {}
			for _, id in ipairs(items) do
				if id ~= "FreeFortifications" then
					table.insert(filtered, id)
				end
			end
			items = filtered
			for _, id in ipairs(extraClass[classId] or {}) do
				table.insert(items, id)
			end
		end
		for _, id in ipairs(items) do
			local options = variants[id]
			if options then
				for _, variant in ipairs(options) do
					button(scroll, id .. " · " .. variant, y, function()
						ew("Equip", Vector3.zero, { slot = selectedSlot, item = id, variant = variant })
						closeMenu()
					end)
					y += 34
				end
			else
				button(scroll, id, y, function()
					ew("Equip", Vector3.zero, { slot = selectedSlot, item = id })
					closeMenu()
				end)
				y += 34
			end
		end
	end
end

local function mark(position: Vector3, kind: string)
	local root = ui
	if not root then
		return
	end
	local anchor = Instance.new("Part")
	anchor.Name = "SquadMarker"
	anchor.Size = Vector3.one * 0.1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Position = position
	anchor.Parent = workspace
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(110, 30)
	gui.AlwaysOnTop = true
	gui.StudsOffset = Vector3.new(0, 2, 0)
	gui.Adornee = anchor
	gui.Parent = anchor
	local text = label(
		gui,
		if kind == "Enemy" then "INIMIGO" elseif kind == "Order" then "ORDEM" else "PING",
		UDim2.fromScale(1, 1),
		UDim2.new()
	)
	text.TextColor3 = if kind == "Enemy" then Color3.fromRGB(255, 90, 75) else Color3.fromRGB(100, 210, 255)
	Debris:AddItem(anchor, 3)
end

local function activate(slot: number)
	if cursorUnlocked() or drone then
		return
	end
	ew("GadgetUse", cameraAim(), { targetId = tostring(slot) })
end

local function updatePreview()
	anchorFeedback = ""
	local part = preview
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if
		not part
		or not char
		or not root
		or not root:IsA("BasePart")
		or not heldSlot
		or player:GetAttribute("GadgetSlot" .. heldSlot) ~= "BidirectionalZipline"
	then
		if part then
			part.Transparency = 1
		end
		return
	end
	local aim = cameraAim() - root.Position
	local result = RaycastUtil.ValidateZiplineAnchors(root.Position, aim, 130, 6, 78, { char, part })
	anchorFeedback = if result.Valid
		then "Tirolesa · solte a tecla para instalar"
		else "Tirolesa · " .. (result.Reason or "buscando ancoragens")
	if result.StartPosition and result.EndPosition then
		local a, b = result.StartPosition, result.EndPosition
		part.Size = Vector3.new(0.15, 0.15, math.max(0.1, (b - a).Magnitude))
		part.CFrame = CFrame.lookAt((a + b) / 2, b)
		part.Color = if result.Valid then Color3.fromRGB(65, 235, 115) else Color3.fromRGB(245, 70, 65)
		part.Transparency = 0.25
	else
		part.Transparency = 1
	end
end

local function stepDrone(dt: number)
	local part = drone
	local camera = workspace.CurrentCamera
	if not part or not camera then
		return
	end
	if not part.Parent then
		stopDrone()
		return
	end
	local delta = UserInputService:GetMouseDelta()
	local rotation = droneCFrame.Rotation
	rotation = CFrame.fromAxisAngle(Vector3.yAxis, -delta.X * 0.003) * rotation
	rotation *= CFrame.Angles(-delta.Y * 0.003, 0, 0)
	local direction = Vector3.zero
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		direction += rotation.LookVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		direction -= rotation.LookVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		direction += rotation.RightVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		direction -= rotation.RightVector
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
		direction += Vector3.yAxis
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
		direction -= Vector3.yAxis
	end
	local position = droneCFrame.Position
	if direction.Magnitude > 0 then
		position += direction.Unit * math.min(dt, 0.05) * 25
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") and (position - root.Position).Magnitude > 98 then
		position = root.Position + (position - root.Position).Unit * 98
	end
	droneCFrame = rotation + position
	camera.CFrame = droneCFrame
	droneSend += dt
	if droneSend >= 0.1 then
		droneSend = 0
		ew("DroneMove", position)
	end
end

local function buildUi()
	local root = Instance.new("ScreenGui")
	root.Name = "GadgetHUD"
	root.ResetOnSpawn = false
	root.DisplayOrder = 16
	root.IgnoreGuiInset = true
	root.Parent = player:WaitForChild("PlayerGui")
	ui = root
	local info = label(root, "", UDim2.fromOffset(340, 72), UDim2.new(1, -352, 1, -84))
	info.TextXAlignment = Enum.TextXAlignment.Left
	info.TextWrapped = true
	status = info
	local noise = Instance.new("Frame")
	noise.Size = UDim2.fromScale(1, 1)
	noise.BackgroundTransparency = 1
	noise.Visible = false
	noise.ZIndex = 20
	noise.Parent = root
	staticLayer = noise
	for index = 1, 18 do
		local line = Instance.new("Frame")
		line.Name = tostring(index)
		line.BorderSizePixel = 0
		line.BackgroundColor3 = Color3.fromRGB(180, 210, 220)
		line.BackgroundTransparency = 0.88
		line.ZIndex = 21
		line.Parent = noise
	end
	local part = Instance.new("Part")
	part.Name = "ZiplinePreview"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Material = Enum.Material.Neon
	part.Transparency = 1
	part.Parent = workspace
	preview = part
	local trove = scope :: Cleanup
	trove:Add(root)
	trove:Add(part)
end

local function updateHud()
	local info = status
	if info then
		if drone then
			info.Text = "  DRONE · WASD: mover · Espaço/Ctrl: subir/descer\nClique: hack · R: PEM · E/Esc: sair"
		else
			local function slotText(slot: number): string
				local ready = player:GetAttribute("GadgetReadyAt" .. slot)
				local remaining = if type(ready) == "number"
					then math.max(0, ready - workspace:GetServerTimeNow())
					else 0
				return tostring(player:GetAttribute("GadgetSlot" .. slot) or "—")
					.. " ("
					.. tostring(player:GetAttribute("GadgetCharges" .. slot) or 0)
					.. ")"
					.. (if remaining > 0 then string.format(" %.1fs", remaining) else "")
			end
			info.Text = "  [Q] "
				.. slotText(1)
				.. "  |  [X] "
				.. slotText(2)
				.. "\n  [G] "
				.. slotText(3)
				.. "  |  [E] Interagir · [P] Menu"
		end
		local message = if anchorFeedback ~= ""
			then anchorFeedback
			elseif os.clock() < feedbackUntil then feedback
			else ""
		local remaining = hookReadyAt - workspace:GetServerTimeNow()
		if remaining > 0 then
			info.Text ..= string.format("\nZip-Hook · recarga %.1fs", remaining)
		end
		if message ~= "" then
			info.Text ..= "\n" .. message
		end
	end
	local layer = staticLayer
	if layer then
		local untilTime = player:GetAttribute("EMPStaticUntil")
		layer.Visible = type(untilTime) == "number" and untilTime > workspace:GetServerTimeNow()
		if layer.Visible then
			noiseTime += 1
			if noiseTime % 5 == 0 then
				local random = Random.new()
				for _, line in ipairs(layer:GetChildren()) do
					if line:IsA("Frame") then
						line.Position = UDim2.fromScale(random:NextNumber(0, 0.8), random:NextNumber())
						line.Size = UDim2.new(random:NextNumber(0.03, 0.25), 0, 0, random:NextInteger(1, 3))
					end
				end
			end
		end
	end
end

local function bindCharacter(char: Model)
	stopDrone()
	closeMenu()
	local hum = char:WaitForChild("Humanoid", 5)
	local trove = scope
	if hum and hum:IsA("Humanoid") and trove and char == player.Character then
		trove:Connect(hum.Died, function()
			stopDrone()
			openMenu(true)
		end)
	end
end

function Controller.Init()
	if scope then
		return
	end
	scope = Trove.new() :: Cleanup
	buildUi()
end

local started = false
function Controller.Start()
	Controller.Init()
	if started then
		return
	end
	started = true
	local trove = scope :: Cleanup
	trove:Connect(player:GetAttributeChangedSignal("GadgetReadyAt1"), function()
		local ready = player:GetAttribute("GadgetReadyAt1")
		if player:GetAttribute("GadgetSlot1") == "ZipHook" and type(ready) == "number" then
			hookReadyAt = ready
		end
	end)
	trove:Connect(Remotes.GetRemoteEvent("EW_Action").OnClientEvent, function(raw: unknown)
		if type(raw) ~= "table" then
			return
		end
		local data = raw :: { [string]: unknown }
		if data.kind == "DroneView" and typeof(data.part) == "Instance" and (data.part :: Instance):IsA("BasePart") then
			startDrone(data.part :: BasePart)
		elseif data.kind == "DroneOff" then
			stopDrone()
		elseif data.kind == "GadgetFeedback" and type(data.message) == "string" then
			showFeedback(data.message)
		elseif data.kind == "ZipHookCommit" then
			if type(data.readyAt) == "number" then
				hookReadyAt = data.readyAt
			end
			MovementController.OnZipHookCommit(data)
			showFeedback(
				if data.isEnemy == true or data.targetType == "Enemy" then "Enemy Grapple!" else "Zip-Hook engatado!"
			)
		elseif data.kind == "ZipHookReject" then
			if type(data.readyAt) == "number" then
				hookReadyAt = data.readyAt
			end
			local seq = if type(data.actionSeq) == "number" then data.actionSeq else 0
			local reason = if type(data.reason) == "string" then data.reason else ""
			MovementController.OnZipHookReject(seq, reason)
			showFeedback(
				if reason == "Cooldown"
					then "Zip-Hook em recarga"
					else if reason == "NoAnchor" then "Sem âncora no alcance" else "Zip-Hook recusado"
			)
		elseif data.kind == "ZipHookRelease" then
			local reason = if type(data.reason) == "string" then data.reason else ""
			MovementController.OnZipHookRelease(
				reason,
				if type(data.actionSeq) == "number" then data.actionSeq else nil,
				if type(data.spawnEpoch) == "number" then data.spawnEpoch else nil
			)
			if reason == "AnchorDestroyed" then
				showFeedback("Âncora destruída!")
			end
		elseif data.kind == "RailEnded" and type(data.railId) == "string" then
			MovementController.OnRailEnded(data.railId)
		elseif data.kind == "EnemyPullEnded" and type(data.pullId) == "string" then
			MovementController.OnEnemyPullEnded(data.pullId)
		elseif data.kind == "EnemyPullApplied" then
			MovementController.OnEnemyPullApplied(data)
			showFeedback("Puxado por Zip-Hook!")
		elseif
			data.kind == "ZiplineCommit"
			and typeof(data.startPos) == "Vector3"
			and typeof(data.endPos) == "Vector3"
		then
			local railId = if type(data.railId) == "string" then data.railId else ""
			MovementController.OnZiplineCommit(data.startPos :: Vector3, data.endPos :: Vector3, railId)
			showFeedback("Tirolesa engatada")
		end
	end)
	trove:Connect(Remotes.GetRemoteEvent("Squad_SpotOrOrder").OnClientEvent, function(raw: unknown)
		if type(raw) ~= "table" then
			return
		end
		local data = raw :: { [string]: unknown }
		if type(data.type) == "string" and typeof(data.position) == "Vector3" then
			mark(data.position :: Vector3, data.type)
		end
	end)
	local function slotForKey(key: Enum.KeyCode): number?
		return if key == Enum.KeyCode.Q
			then 1
			elseif key == Enum.KeyCode.X then 2
			elseif key == Enum.KeyCode.G then 3
			else nil
	end
	trove:Connect(player:GetAttributeChangedSignal("GadgetMenuOpen"), function()
		if player:GetAttribute("GadgetMenuOpen") == false and menuOpen then
			closeMenu()
		end
	end)
	trove:Connect(player:GetAttributeChangedSignal("PlusMenuOpen"), function()
		if player:GetAttribute("PlusMenuOpen") == true then
			closeMenu()
			heldSlot = nil
			if drone then
				ew("DroneExit", Vector3.zero)
				stopDrone()
			end
		end
	end)
	trove:Connect(player:GetAttributeChangedSignal("SoldierClass"), function()
		heldSlot = nil
		closeMenu()
	end)
	trove:Connect(ProximityPromptService.PromptShown, function(promptObj: unknown)
		local prompt = promptObj :: ProximityPrompt
		if prompt.Name == "VehicleEnterPrompt" then
			visibleVehiclePrompts[prompt] = true
		end
	end)
	trove:Connect(ProximityPromptService.PromptHidden, function(promptObj: unknown)
		visibleVehiclePrompts[promptObj :: ProximityPrompt] = nil
	end)
	trove:Connect(UserInputService.InputBegan, function(inputObj: unknown, processed: unknown)
		local input = inputObj :: InputObject
		local key = input.KeyCode
		if key == Enum.KeyCode.Escape and (menuOpen or drone) then
			if menuOpen then
				closeMenu()
			else
				ew("DroneExit", Vector3.zero)
				stopDrone()
			end
			return
		end
		if
			key == Enum.KeyCode.E
			and not drone
			and not cursorUnlocked()
			and player:GetAttribute("InVehicleControl") ~= true
			and not UserInputService:GetFocusedTextBox()
			and next(visibleVehiclePrompts) == nil
		then
			local point = aimedCable()
			if point then
				ew("TraverseZipline", point)
				return
			end
		end
		if processed == true or UserInputService:GetFocusedTextBox() then
			return
		end
		if drone then
			if key == Enum.KeyCode.E then
				ew("DroneExit", Vector3.zero)
				stopDrone()
			elseif key == Enum.KeyCode.R and not cursorUnlocked() then
				ew("DroneEMP", Vector3.zero)
			end
			return
		end
		if key == Enum.KeyCode.P then
			if menuOpen then
				closeMenu()
			elseif not cursorUnlocked() and player:GetAttribute("InVehicleControl") ~= true then
				openMenu(false)
			end
			return
		end
		if cursorUnlocked() or player:GetAttribute("InVehicleControl") == true then
			return
		end
		local slot = slotForKey(key)
		if slot then
			if key == Enum.KeyCode.Q and player:GetAttribute("ActiveToolSlot") == "Fortification" then
				return
			end
			local gadgetId = player:GetAttribute("GadgetSlot" .. slot)
			if slot == 1 and gadgetId == "ZipHook" then
				if MovementController.IsHookActive() then
					MovementController.CancelZipHook()
					local seq, epoch = hookActionSeq, player:GetAttribute("MovementSpawnEpoch")
					ew("ZipHookRelease", Vector3.zero, { actionSeq = seq, spawnEpoch = epoch })
					showFeedback("Zip-Hook solto")
				else
					local camera = workspace.CurrentCamera
					if camera then
						if workspace:GetServerTimeNow() < hookReadyAt then
							showFeedback("Zip-Hook em recarga")
							return
						end
						local epoch = player:GetAttribute("MovementSpawnEpoch")
						if type(epoch) ~= "number" then
							return
						end
						hookActionSeq += 1
						local ray = camera:ViewportPointToRay(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
						if not MovementController.RequestZipHook(ray.Origin, ray.Direction, hookActionSeq, epoch) then
							return
						end
						ew("ZipHookIntent", cameraAim(), {
							actionSeq = hookActionSeq,
							spawnEpoch = epoch,
							origin = ray.Origin,
							direction = ray.Direction,
						})
					end
				end
			elseif gadgetId == "BidirectionalZipline" then
				local aimedZipline: Vector3? = nil
				local camera = workspace.CurrentCamera
				if camera then
					local ray = camera:ViewportPointToRay(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
					local ignore: { Instance } = {}
					if player.Character then
						table.insert(ignore, player.Character)
					end
					if preview then
						table.insert(ignore, preview)
					end
					local hit = workspace:Raycast(ray.Origin, ray.Direction * 14, RaycastUtil.CreateParams(ignore))
					if hit and CollectionService:HasTag(hit.Instance, "Zipline") then
						aimedZipline = hit.Position
					end
				end
				if aimedZipline then
					ew("TraverseZipline", aimedZipline)
				else
					heldSlot = slot
				end
			else
				activate(slot)
				if type(gadgetId) == "string" and gadgetId ~= "" then
					showFeedback(gadgetId .. " acionado")
				end
			end
		elseif key == Enum.KeyCode.V or input.UserInputType == Enum.UserInputType.MouseButton3 then
			local order = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
				or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
			squadAction(if order then "Order" else "Spot", cameraAim(), nil)
		end
	end)
	trove:Connect(UserInputService.InputEnded, function(inputObj: unknown)
		local input = inputObj :: InputObject
		local slot = slotForKey(input.KeyCode)
		if slot and heldSlot == slot then
			heldSlot = nil
			if player:GetAttribute("InVehicleControl") ~= true then
				activate(slot)
			end
		end
	end)
	trove:Connect(player.CharacterAdded, function(char: unknown)
		hookReadyAt = 0
		bindCharacter(char :: Model)
	end)
	trove:Connect(player.CharacterRemoving, function()
		stopDrone()
		heldSlot = nil
	end)
	if player.Character then
		task.spawn(bindCharacter, player.Character)
	end
	local elapsed = 0
	trove:Connect(RunService.RenderStepped, function(dtObj: unknown)
		local dt = dtObj :: number
		if drone and not cursorUnlocked() then
			stepDrone(dt)
		end
		elapsed += dt
		if elapsed >= 0.1 then
			elapsed = 0
			updatePreview()
			updateHud()
		end
	end)
end

function Controller.Destroy()
	stopDrone()
	closeMenu()
	local trove = scope
	if trove then
		trove:Destroy()
		scope = nil
	end
	ui = nil
	status = nil
	staticLayer = nil
	preview = nil
	heldSlot = nil
	started = false
end

return table.freeze(Controller)
