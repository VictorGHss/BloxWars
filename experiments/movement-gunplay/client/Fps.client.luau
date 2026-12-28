local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Debris = game:GetService("Debris")

local shared = ReplicatedStorage:WaitForChild("FpsSpike")
if not RunService:IsStudio() and shared:GetAttribute("PublishedFps") ~= true then
	return
end

local player = Players.LocalPlayer
player.CameraMode = Enum.CameraMode.LockFirstPerson
local tuning = require(shared.Tuning)
local inputFrame = require(shared.InputFrame)
local rifle = require(shared.Rifle)
local materials = require(shared.Materials)
local worldTools = require(shared.WorldTools)
local FirstPersonRig = require(script.Parent.FirstPersonRig)
local bodyRig = FirstPersonRig.Create()
local gui = Instance.new("ScreenGui")
gui.Name = "FpsSpike"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")

local function label(name, position, size, font, text)
	local object = Instance.new("TextLabel")
	object.Name = name
	object.AnchorPoint = Vector2.new(0.5, 0.5)
	object.Position = position
	object.Size = size
	object.Font = font
	object.Text = text
	object.TextSize = 17
	object.TextColor3 = Color3.fromRGB(238, 253, 252)
	object.BackgroundColor3 = Color3.fromRGB(19, 31, 34)
	object.BackgroundTransparency = 0.18
	object.Parent = gui
	return object
end

local status =
	label("Status", UDim2.new(0.5, 0, 1, -42), UDim2.fromOffset(330, 32), Enum.Font.GothamBold, "")
local build = shared:FindFirstChild("ArenaBuild")
if build and build:IsA("StringValue") then
	local badge = label(
		"Build",
		UDim2.new(1, -72, 1, -23),
		UDim2.fromOffset(126, 22),
		Enum.Font.Gotham,
		build.Value
	)
	badge.TextSize = 12
end

status.Text = "Carregando arena…"
local remote = shared:FindFirstChild("Combat") or shared:WaitForChild("Combat", 12)
if not remote or not remote:IsA("RemoteEvent") then
	local state = shared:GetAttribute("ArenaState") or "Remote ausente"
	status.Size = UDim2.fromOffset(460, 42)
	status.Text = "Arena indisponível · " .. state
	return
end
status.Text = ""
local keys = Enum.KeyCode
local context = Instance.new("InputContext")
context.Name = "FpsActions"
context.Priority = 100
context.Parent = player

local function action(name, inputs, direction)
	local item = Instance.new("InputAction")
	item.Name = name
	item.Type = if direction then Enum.InputActionType.Direction2D else Enum.InputActionType.Bool
	for _, key in inputs do
		local binding = Instance.new("InputBinding")
		binding.KeyCode = key
		binding.Parent = item
	end
	item.Parent = context
	return item
end

local move = action("Move", { keys.Thumbstick1 }, true)
local keyboard = Instance.new("InputBinding")
keyboard.Up, keyboard.Down, keyboard.Left, keyboard.Right = keys.W, keys.S, keys.A, keys.D
keyboard.Parent = move
local sprint = action("Sprint", { keys.LeftShift, keys.ButtonL3 })
local crouch = action("Crouch", { keys.LeftControl, keys.C })
local gamepadPosture = action("GamepadPosture", { keys.ButtonB })
local jump = action("Jump", { keys.Space, keys.ButtonA })
local aim = action("Aim", { keys.MouseRightButton, keys.ButtonL2 })
local fire = action("Fire", { keys.MouseLeftButton, keys.ButtonR2 })
local reload = action("Reload", { keys.R, keys.ButtonX })
local equipRifle = action("EquipRifle", { keys.One })
local equipSledge = action("EquipSledge", { keys.Two, keys.E })
local grappleAction = action("Grapple", { keys.Q, keys.ButtonL1 })
local diveAction = action("Dive", { keys.LeftAlt, keys.X, keys.ButtonR3 })
local grenadeAction = action("Grenade", { keys.G, keys.ButtonR1 })
local sprintModeToggle = action("SprintMode", { keys.V })
if RunService:IsStudio() and shared:GetAttribute("ArenaMode") then
	local reset = action("ResetArena", { keys.T })
	reset.Pressed:Connect(function()
		remote:FireServer("reset")
	end)
end

require(player.PlayerScripts:WaitForChild("PlayerModule")):GetControls():Disable()

local hint = label(
	"Controls",
	UDim2.new(0.5, 0, 0, 44),
	UDim2.fromOffset(820, 46),
	Enum.Font.Gotham,
	"WASD/LS 360°  ·  Shift/L3 Sprint (V: Toggle/Hold)  ·  C/B Slide/Agachar  ·  Alt/X/R3 ou segurar B em sprint: Dive  ·  Espaço/A Salto\n1 Rifle  ·  2/E Marreta  ·  Q/LB Gancho  ·  M1 Disparar/Golpear  ·  M2 Mira  ·  R Recarga"
)
hint.TextSize = 14
local crosshair = label(
	"AimPoint",
	UDim2.fromScale(0.5, 0.5),
	UDim2.fromOffset(28, 28),
	Enum.Font.GothamBold,
	"+"
)
crosshair.BackgroundTransparency = 1

local function makePiece(parent, name, size, offset, color, material)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(offset)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.Parent = parent
	return part
end

-- Helper para criar Attachments do Viewmodel (Grip, AimPoint, Muzzle, MagMount, OpticMount)
local function makeAttachment(parent: BasePart, name: string, offset: Vector3): Attachment
	local att = Instance.new("Attachment")
	att.Name = name
	att.Position = offset
	att.Parent = parent
	return att
end

-- Helper de áudio local com variação leve de pitch
local function playSound(
	soundId: string,
	volume: number,
	pitchJitter: number?,
	parent: Instance?,
	pitch: number?
)
	if not soundId or soundId == "" then
		return
	end
	local s = Instance.new("Sound")
	s.SoundId = soundId
	s.Volume = volume
	local jitter = pitchJitter or 0.04
	s.RollOffMinDistance, s.RollOffMaxDistance = 8, 115
	s.PlaybackSpeed = (pitch or 1) + (math.random() * 2 - 1) * jitter
	s.Parent = parent or workspace.CurrentCamera
	s:Play()
	Debris:AddItem(s, 2.5)
end

local sounds = require(shared.SoundBank)
local function spatial(category, position, volume, pitch)
	local asset = sounds[category]
	if not asset then
		return
	end
	local emitter = Instance.new("Attachment")
	emitter.Parent = workspace.Terrain
	emitter.WorldPosition = position
	playSound(asset, volume, 0.065, emitter, pitch)
	Debris:AddItem(emitter, 3)
end

local function impact(category, point, volume)
	local pitch = if category == "ReinforcedConcrete"
		then 0.75
		elseif category == "Brick" then 1.18
		else 1
	spatial(if sounds[category] then category else "Concrete", point, volume, pitch)
end

local island = workspace:FindFirstChild("IlhaDePedraNegra")
if island then
	local falling = island:FindFirstChild("Falling")
	local lastCollapse = 0
	if falling then
		falling.ChildAdded:Connect(function(fragment)
			local part = fragment:FindFirstChildWhichIsA("BasePart")
			if part and os.clock() - lastCollapse > 0.2 then
				lastCollapse = os.clock()
				spatial("Collapse", part.Position, 0.68, 0.74)
			end
		end)
	end
end

-- Viewmodel do Rifle (usa AK12_Viewmodel importado em ReplicatedStorage.FpsSpike se disponível;
-- caso contrário usa o modelo piloto com os 5 Attachments e mira aberta desobstruída)
local viewmodel: Model
local aimPointAtt: Attachment
local muzzleAtt: Attachment
local flash: Part

local rifleModel = require(shared.RifleModel)
local findAttachment = rifleModel.attachment
local prepareImported = rifleModel.prepare

local imported, importedAim, importedMuzzle =
	prepareImported(shared:FindFirstChild("AK12_Viewmodel"))
if imported then
	viewmodel = imported
	viewmodel.Name = "LocalRifle"
	for _, desc in viewmodel:GetDescendants() do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanTouch = false
			desc.CanQuery = false
			desc.CastShadow = false
		end
	end
	aimPointAtt = importedAim
	muzzleAtt = importedMuzzle
	flash = makePiece(
		viewmodel,
		"Flash",
		Vector3.new(0.18, 0.18, 0.22),
		Vector3.zero,
		Color3.fromRGB(255, 212, 111),
		Enum.Material.Neon
	)
	flash.Transparency = 1
else
	viewmodel = Instance.new("Model")
	viewmodel.Name = "LocalRifle"
	local dark = Color3.fromRGB(34, 40, 46)
	local gunmetal = Color3.fromRGB(54, 62, 70)
	local polymer = Color3.fromRGB(46, 52, 56)
	local receiver = makePiece(
		viewmodel,
		"Receiver",
		Vector3.new(0.24, 0.28, 1.35),
		Vector3.new(0, 0, -0.42),
		dark
	)
	viewmodel.PrimaryPart = receiver
	makePiece(
		viewmodel,
		"Handguard",
		Vector3.new(0.22, 0.22, 0.72),
		Vector3.new(0, 0.01, -1.25),
		polymer
	)
	makePiece(
		viewmodel,
		"Barrel",
		Vector3.new(0.08, 0.08, 0.65),
		Vector3.new(0, 0.06, -1.85),
		gunmetal
	)
	makePiece(
		viewmodel,
		"MuzzleBrake",
		Vector3.new(0.11, 0.11, 0.16),
		Vector3.new(0, 0.06, -2.22),
		dark
	)
	makePiece(
		viewmodel,
		"Magazine",
		Vector3.new(0.15, 0.48, 0.28),
		Vector3.new(0, -0.34, -0.62),
		polymer
	)
	makePiece(
		viewmodel,
		"Grip",
		Vector3.new(0.14, 0.34, 0.18),
		Vector3.new(0, -0.26, 0.02),
		polymer
	)
	makePiece(
		viewmodel,
		"Stock",
		Vector3.new(0.16, 0.26, 0.65),
		Vector3.new(0, -0.04, 0.48),
		polymer
	)
	-- Mira aberta estilo colimador (moldura vazada para visão 100% desobstruída no ADS)
	makePiece(
		viewmodel,
		"OpticBase",
		Vector3.new(0.16, 0.04, 0.28),
		Vector3.new(0, 0.16, -0.58),
		dark
	)
	makePiece(
		viewmodel,
		"OpticLeft",
		Vector3.new(0.025, 0.14, 0.18),
		Vector3.new(-0.075, 0.24, -0.58),
		dark
	)
	makePiece(
		viewmodel,
		"OpticRight",
		Vector3.new(0.025, 0.14, 0.18),
		Vector3.new(0.075, 0.24, -0.58),
		dark
	)
	makePiece(
		viewmodel,
		"OpticDot",
		Vector3.new(0.014, 0.014, 0.014),
		Vector3.new(0, 0.25, -0.58),
		Color3.fromRGB(255, 72, 64),
		Enum.Material.Neon
	)
	-- 5 Attachments canônicos para integração do viewmodel
	makeAttachment(receiver, "Grip", Vector3.new(0, -0.26, 0.44))
	aimPointAtt = makeAttachment(receiver, "AimPoint", Vector3.new(0, 0.25, -0.16))
	muzzleAtt = makeAttachment(receiver, "Muzzle", Vector3.new(0, 0.06, -1.90))
	makeAttachment(receiver, "MagMount", Vector3.new(0, -0.14, -0.20))
	makeAttachment(receiver, "OpticMount", Vector3.new(0, 0.14, -0.16))
	flash = makePiece(
		viewmodel,
		"Flash",
		Vector3.new(0.18, 0.18, 0.22),
		Vector3.new(0, 0.06, -2.36),
		Color3.fromRGB(255, 212, 111),
		Enum.Material.Neon
	)
	flash.Transparency = 1
	viewmodel.WorldPivot = CFrame.identity
end

-- Calcula o offset local exato do AimPoint em relação ao pivô do viewmodel (para alinhamento matemático do ADS)
local aimPointLocal = viewmodel:GetPivot():PointToObjectSpace(aimPointAtt.WorldPosition)
local rifleGrip = findAttachment(viewmodel, "Grip")
local rifleSupport = viewmodel:FindFirstChild("Handguard", true)

-- Viewmodel procedural da Marreta
local sledgeModel = Instance.new("Model")
sledgeModel.Name = "LocalSledge"
makePiece(
	sledgeModel,
	"Handle",
	Vector3.new(0.11, 1.85, 0.11),
	Vector3.new(0, 0.1, 0),
	Color3.fromRGB(142, 95, 58),
	Enum.Material.Wood
)
makePiece(
	sledgeModel,
	"Head",
	Vector3.new(0.32, 0.34, 0.82),
	Vector3.new(0, 1.02, -0.05),
	Color3.fromRGB(58, 66, 74),
	Enum.Material.Metal
)
makePiece(
	sledgeModel,
	"Collar",
	Vector3.new(0.18, 0.18, 0.22),
	Vector3.new(0, 0.84, 0),
	Color3.fromRGB(214, 152, 68),
	Enum.Material.Metal
)
sledgeModel.WorldPivot = CFrame.identity

-- Cabos visuais sincronizados entre clientes
local grappleCables: { [Player]: { cable: Part, anchor: Part, targetPos: Vector3 } } = {}

local function removeCable(owner: Player)
	local entry = grappleCables[owner]
	if not entry then
		return
	end
	grappleCables[owner] = nil
	entry.cable:Destroy()
	entry.anchor:Destroy()
end

local function createCable(owner: Player, targetPos: Vector3)
	removeCable(owner)
	local cable = Instance.new("Part")
	cable.Name = "GrappleCable_" .. owner.Name
	cable.Anchored = true
	cable.CanCollide = false
	cable.CanTouch = false
	cable.CanQuery = false
	cable.CastShadow = false
	cable.Material = Enum.Material.Neon
	cable.Color = Color3.fromRGB(92, 224, 210)
	cable.Size = Vector3.new(0.08, 0.08, 1)
	cable.Parent = workspace.CurrentCamera

	local anchor = Instance.new("Part")
	anchor.Name = "GrappleAnchor_" .. owner.Name
	anchor.Shape = Enum.PartType.Ball
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.CastShadow = false
	anchor.Material = Enum.Material.Neon
	anchor.Color = Color3.fromRGB(255, 198, 92)
	anchor.Size = Vector3.new(0.55, 0.55, 0.55)
	anchor.Position = targetPos
	anchor.Parent = workspace.CurrentCamera

	grappleCables[owner] = {
		cable = cable,
		anchor = anchor,
		targetPos = targetPos,
	}
end

local humanoid
local root
local baseHip = 2
local stance = false
local prone = false
local sprintMode = tuning.SprintModeDefault
local sprintToggled = false
local sprintLastMove: number? = nil
local gamepadDiveAt: number? = nil
local slideEnd = 0
local slideCooldownUntil = 0
local slideDirection = Vector3.zero
local slideSpeed = 0
local diveActive = false
local diveNeedsLaunch = false
local diveStartedAt = 0
local diveCooldownUntil = 0
local diveRecoveryUntil = 0
local diveDirection = Vector3.zero
local grappleNeedsLaunch = false
local grappleLength = 0
local grappleReleasedAt: number? = nil
local grappleBalance: AlignOrientation? = nil
local balanceUntil = 0
local grappleFloor = RaycastParams.new()
grappleFloor.RespectCanCollide = true
local movement = Vector3.zero
local speed = 0
local cameraOffset = Vector2.zero
local vmKick = 0
local vmKickVel = 0
local aimAlpha = 0
local reloadStartedAt: number? = nil
local shotAt = -math.huge
local hitAt = -math.huge
local nextShot = 0
local nextSledge = 0
local sledgeSwingAt = -math.huge
local equippedTool = "Rifle"
local lastSentTool = "Rifle"
local lastSentState = "Normal"
local sentPitch, nextAim = 0, 0
local grappleAnchor: Vector3? = nil
local currentState = "Normal"

local function attach(character)
	lastSentState, lastSentTool = "Normal", "Rifle"
	sentPitch, nextAim = 0, 0
	local nextHumanoid = character:WaitForChild("Humanoid", 10)
	local nextRoot = character:WaitForChild("HumanoidRootPart", 10)
	if not nextRoot or not nextHumanoid or player.Character ~= character then
		return
	end
	humanoid, root = nextHumanoid, nextRoot
	grappleFloor.FilterDescendantsInstances = { character }
	-- Physics mode has no Humanoid balance. Resist wall-induced roll without locking yaw.
	local axis = Instance.new("Attachment")
	axis.Name = "GrappleUp"
	axis.CFrame = CFrame.Angles(0, 0, math.pi / 2)
	axis.Parent = root
	local balance = Instance.new("AlignOrientation")
	balance.Name = "GrappleBalance"
	balance.Enabled = false
	balance.Mode = Enum.OrientationAlignmentMode.OneAttachment
	balance.AlignType = Enum.AlignType.PrimaryAxisParallel
	balance.CFrame = axis.CFrame
	balance.Attachment0 = axis
	balance.RigidityEnabled = true
	balance.Parent = root
	grappleBalance, balanceUntil = balance, 0
	baseHip = humanoid.HipHeight
	humanoid.UseJumpPower = true
	humanoid.JumpPower = tuning.JumpSpeed
	stance, prone, sprintToggled = false, false, false
	sprintLastMove, gamepadDiveAt = nil, nil
	grappleLength, grappleNeedsLaunch, grappleReleasedAt = 0, false, nil
	diveNeedsLaunch = false
	currentState = "Normal"
	slideEnd, slideCooldownUntil, speed, aimAlpha = 0, 0, 0, 0
	cameraOffset = Vector2.zero
	vmKick, vmKickVel = 0, 0
	reloadStartedAt = nil
	FirstPersonRig.Reset(bodyRig)
	diveActive, diveStartedAt, diveCooldownUntil, diveRecoveryUntil = false, 0, 0, 0
	movement = Vector3.zero
	grappleAnchor = nil
	equippedTool = "Rifle"
	player:SetAttribute("SprintMode", sprintMode)
	viewmodel.Parent = workspace.CurrentCamera
	sledgeModel.Parent = nil
end
player.CharacterAdded:Connect(attach)
if player.Character then
	attach(player.Character)
end

local function active()
	return humanoid
		and root
		and root.Parent == player.Character
		and humanoid.Health > 0
		and not GuiService.MenuIsOpen
		and not UserInputService:GetFocusedTextBox()
end

equipRifle.Pressed:Connect(function()
	if active() then
		equippedTool = "Rifle"
	end
end)

equipSledge.Pressed:Connect(function()
	if active() then
		equippedTool = if equippedTool == "Sledge" then "Rifle" else "Sledge"
	end
end)

local function releaseGrapple()
	if grappleAnchor then
		grappleReleasedAt = os.clock()
	end
	grappleAnchor = nil
	grappleNeedsLaunch = false
end
grappleAction.Pressed:Connect(function()
	if not active() then
		return
	end
	if grappleAnchor then
		releaseGrapple()
		remote:FireServer("grappleCancel")
	else
		local camera = workspace.CurrentCamera
		if camera then
			remote:FireServer("grapple", camera.CFrame.LookVector)
		end
	end
end)

grenadeAction.Pressed:Connect(function()
	if not active() then
		return
	end
	local camera = workspace.CurrentCamera
	if camera then
		remote:FireServer("grenade", camera.CFrame.LookVector)
	end
end)

local function hasClearance()
	local distance = math.max(0, baseHip - humanoid.HipHeight)
	if distance < 0.05 then
		return true
	end
	return not workspace:Blockcast(
		CFrame.new(root.Position + Vector3.yAxis * 1.3),
		Vector3.new(1.6, 0.5, 1.1),
		Vector3.yAxis * (distance + 1),
		grappleFloor
	)
end

sprint.Pressed:Connect(function()
	if not active() then
		return
	end
	local now = os.clock()
	local wasSliding = now < slideEnd
	if wasSliding or stance or prone then
		if not hasClearance() then
			return
		end
		-- Slide-cancel direto: Sprint -> Slide -> Sprint (sem exigir segundo toque em slide)
		slideEnd = 0
		stance = false
		prone = false
		if sprintMode == "Toggle" then
			sprintToggled = true
			sprintLastMove = nil
		end
		return
	end
	if sprintMode == "Toggle" then
		sprintToggled = not sprintToggled
		sprintLastMove = nil
	end
end)

sprintModeToggle.Pressed:Connect(function()
	if not active() then
		return
	end
	sprintMode = if sprintMode == "Toggle" then "Hold" else "Toggle"
	sprintToggled = false
	player:SetAttribute("SprintMode", sprintMode)
end)

local function startDive()
	if not active() or not root or grappleAnchor or diveActive then
		return
	end
	local now = os.clock()
	if
		humanoid.FloorMaterial == Enum.Material.Air
		or not hasClearance()
		or now < diveCooldownUntil
		or now < diveRecoveryUntil
	then
		return
	end
	local camera = workspace.CurrentCamera
	local forward, right = inputFrame.ProjectCameraAxes(camera.CFrame, root.CFrame.LookVector)
	local analog = inputFrame.ApplyDeadzone(move:GetState())
	local dir = inputFrame.ComputeWorldMoveDir(analog, forward, right)
	if dir.Magnitude <= 1e-4 then
		dir = forward
	end
	diveActive = true
	diveNeedsLaunch = true
	diveStartedAt = now
	diveCooldownUntil = now + tuning.DiveCooldown
	diveDirection = dir.Unit
	slideEnd, stance, prone, sprintToggled = 0, false, false, false
	sprintLastMove = nil
	grappleReleasedAt = nil
end

diveAction.Pressed:Connect(startDive)

local function changePosture()
	if not active() then
		return
	end
	if grappleAnchor then
		releaseGrapple()
		remote:FireServer("grappleCancel")
		return
	end
	if diveActive then
		return
	end
	local now = os.clock()
	if prone then
		if not hasClearance() then
			return
		end
		prone = false
		stance = true
		return
	end
	if stance and not hasClearance() then
		return
	end
	if now < slideEnd then
		-- Cancelamento responsivo do slide
		slideEnd = 0
		stance = false
		return
	end
	local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
	if
		grounded
		and now >= slideCooldownUntil
		and (currentState == "Sprint" or speed >= tuning.SlideMinSpeed)
		and movement.Magnitude > 0.1
	then
		slideEnd = now + tuning.SlideDuration
		slideCooldownUntil = now + tuning.SlideCooldown
		slideDirection = movement.Unit
		slideSpeed = math.min(
			tuning.SlideMaxEntrySpeed,
			math.max(root.AssemblyLinearVelocity:Dot(slideDirection), speed)
				* tuning.SlideEntryMultiplier
		)
		stance = true
		sprintToggled = false
	else
		stance = not stance
		slideEnd = 0
	end
end

crouch.Pressed:Connect(changePosture)

gamepadPosture.Pressed:Connect(function()
	if not active() then
		return
	end
	if currentState == "Sprint" and not grappleAnchor then
		gamepadDiveAt = os.clock() + tuning.GamepadDiveHold
	else
		changePosture()
	end
end)

gamepadPosture.Released:Connect(function()
	local deadline = gamepadDiveAt
	gamepadDiveAt = nil
	if deadline then
		if os.clock() >= deadline then
			startDive()
		else
			changePosture()
		end
	end
end)

jump.Pressed:Connect(function()
	if not active() then
		return
	end
	if grappleAnchor and root then
		releaseGrapple()
		remote:FireServer("grappleCancel")
		return
	end
	if diveActive then
		return
	end
	if not hasClearance() then
		return
	end
	if prone then
		prone, stance = false, false
		return
	end
	if humanoid.FloorMaterial ~= Enum.Material.Air then
		slideEnd, stance = 0, false
		humanoid.Jump = true
	end
end)

reload.Pressed:Connect(function()
	if active() and equippedTool == "Rifle" then
		remote:FireServer("reload")
		if
			(player:GetAttribute("Magazine") or 0) < rifle.Magazine
			and not player:GetAttribute("Reloading")
		then
			playSound(rifle.Audio.Reload, 0.55, 0.02)
		end
	end
end)

local function spawnImpactBurst(position: Vector3, color: Color3, size: number)
	local burst = Instance.new("Part")
	burst.Name = "ImpactBurst"
	burst.Shape = Enum.PartType.Ball
	burst.Size = Vector3.new(size, size, size)
	burst.CFrame = CFrame.new(position)
	burst.Anchored = true
	burst.CanCollide = false
	burst.CanTouch = false
	burst.CanQuery = false
	burst.CastShadow = false
	burst.Material = Enum.Material.Neon
	burst.Color = color
	burst.Transparency = 0.2
	burst.Parent = workspace.CurrentCamera
	Debris:AddItem(burst, 0.14)
end

-- Pool limitado de escombros cosméticos locais (sem colisão, sem replicação de física no servidor)
local MAX_LOCAL_DEBRIS = 48
local activeDebrisCount = 0
local function spawnLocalDebris(position: Vector3, color: Color3, count: number, scale: number)
	local toSpawn = math.min(count, MAX_LOCAL_DEBRIS - activeDebrisCount)
	for _ = 1, toSpawn do
		activeDebrisCount += 1
		local chip = Instance.new("Part")
		chip.Name = "LocalDebris"
		chip.Size = Vector3.new(scale, scale * 0.8, scale * 0.6)
		chip.CFrame = CFrame.new(
			position + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5)
		) * CFrame.Angles(math.random() * 6.28, math.random() * 6.28, math.random() * 6.28)
		chip.Color = color
		chip.Material = Enum.Material.Concrete
		chip.Anchored = false
		chip.CanCollide = false
		chip.CanTouch = false
		chip.CanQuery = false
		chip.CastShadow = false
		chip.AssemblyLinearVelocity = Vector3.new(
			(math.random() - 0.5) * 18,
			math.random() * 10 + 4,
			(math.random() - 0.5) * 18
		)
		chip.AssemblyAngularVelocity = Vector3.new(
			(math.random() - 0.5) * 12,
			(math.random() - 0.5) * 12,
			(math.random() - 0.5) * 12
		)
		chip.Parent = workspace.CurrentCamera
		task.delay(1.6, function()
			if chip.Parent then
				chip:Destroy()
			end
			activeDebrisCount = math.max(0, activeDebrisCount - 1)
		end)
	end
end

remote.OnClientEvent:Connect(function(actor, kind, arg1, arg2, arg3, arg4)
	if kind == "grappleStart" then
		if typeof(arg1) == "Vector3" then
			if actor == player then
				createCable(actor, arg1)
			end
			if actor == player and root then
				grappleAnchor = arg1
				grappleNeedsLaunch = true
				grappleReleasedAt = nil
				gamepadDiveAt = nil
				grappleLength = math.max(
					worldTools.GrappleMinDistance,
					(arg1 - root.Position).Magnitude - worldTools.GrapplePreload
				)
				stance, slideEnd, diveActive, prone = false, 0, false, false
			end
		end
		return
	elseif kind == "grappleEnd" then
		removeCable(actor)
		if actor == player then
			releaseGrapple()
		end
		return
	elseif kind == "explode" then
		local pos = arg1
		local radius = if type(arg2) == "number" then arg2 else 16
		if typeof(pos) == "Vector3" then
			spawnImpactBurst(pos, Color3.fromRGB(255, 168, 64), math.min(radius * 0.65, 10))
			spawnLocalDebris(pos, Color3.fromRGB(120, 118, 112), 14, 0.7)
			spatial("Grenade", pos, 0.85, 1)
			spatial("Fragment", pos, 0.36, 1.2)
		end
		return
	elseif kind == "sledge" then
		local endpoint = arg2
		local hit = arg3
		local matName = arg4
		if actor == player and hit then
			hitAt = os.clock()
		end
		if hit and typeof(endpoint) == "Vector3" then
			local color = if matName == "Player"
				then Color3.fromRGB(255, 110, 96)
				else materials.Get(if type(matName) == "string" then matName else nil).ImpactColor
			spawnImpactBurst(endpoint, color, 0.85)
			if matName ~= "Player" then
				spawnLocalDebris(endpoint, color, 6, 0.55)
			end
		end
		if matName and typeof(endpoint) == "Vector3" then
			impact(matName, endpoint, if hit then 0.65 else 0.35)
		end
		return
	end

	-- Evento padrão de disparo do rifle ("fire")
	local origin = arg1
	local endpoint = arg2
	local hit = arg3
	local matName = arg4
	if actor == player and hit then
		hitAt = os.clock()
	end
	if hit and typeof(endpoint) == "Vector3" then
		local color = if matName == "Player"
			then Color3.fromRGB(255, 110, 96)
			else materials.Get(if type(matName) == "string" then matName else nil).ImpactColor
		spawnImpactBurst(endpoint, color, 0.38)
		if matName ~= "Player" then
			spawnLocalDebris(endpoint, color, 2, 0.28)
		end
	end
	if matName and typeof(endpoint) == "Vector3" then
		impact(matName, endpoint, if hit then 0.42 else 0.22)
	end
	if typeof(origin) ~= "Vector3" or typeof(endpoint) ~= "Vector3" then
		return
	end
	local gun = actor.Character and actor.Character:FindFirstChild("ThirdPersonRifle")
	local muzzle = gun and gun:FindFirstChild("Muzzle", true)
	local visualOrigin = if actor == player and equippedTool == "Rifle"
		then muzzleAtt.WorldPosition
		elseif muzzle then muzzle.WorldPosition
		else origin
	if actor ~= player and muzzle then
		playSound(rifle.Audio.Fire, 0.45, 0.04, muzzle)
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 192, 104)
		light.Range, light.Brightness = 6, 3
		light.Parent = muzzle
		Debris:AddItem(light, 0.055)
	end
	local span = (endpoint - visualOrigin).Magnitude
	if span < 0.1 then
		return
	end
	local tracer = Instance.new("Part")
	tracer.Name = "ShotTrace"
	tracer.Size = Vector3.new(0.035, 0.035, span)
	tracer.CFrame = CFrame.lookAt((visualOrigin + endpoint) / 2, endpoint)
	tracer.Anchored = true
	tracer.CanCollide = false
	tracer.CanTouch = false
	tracer.CanQuery = false
	tracer.CastShadow = false
	tracer.Material = Enum.Material.Neon
	tracer.Color = Color3.fromRGB(255, 208, 109)
	tracer.Parent = workspace.CurrentCamera
	Debris:AddItem(tracer, 0.055)
end)

Players.PlayerRemoving:Connect(removeCable)
local function watchCable(owner)
	if owner == player then
		return
	end
	local function refresh()
		local point = owner:GetAttribute("GrapplePoint")
		removeCable(owner)
		if point then
			createCable(owner, point)
		end
	end
	owner:GetAttributeChangedSignal("GrapplePoint"):Connect(refresh)
	refresh()
end
Players.PlayerAdded:Connect(watchCable)
for _, owner in Players:GetPlayers() do
	watchCable(owner)
end
require(script.Parent.Observer).start(player)

-- Sweep the body, preserving velocity along a surface instead of stopping the swing.
local function sweep(velocity, dt)
	local skin = worldTools.GrappleSkin
	local step = math.clamp(dt, 1 / 120, 1 / 25)
	local height = humanoid.HipHeight + root.Size.Y / 2
	local drop = workspace:Raycast(
		root.Position,
		-Vector3.yAxis * (height + skin + math.max(0, -velocity.Y * step)),
		grappleFloor
	)
	if drop and drop.Normal.Y > 0.55 then
		local limit = (height + skin - drop.Distance) / step
		velocity += Vector3.yAxis * math.max(
			0,
			math.min(limit, worldTools.GrappleLiftSpeed) - velocity.Y
		)
	end
	local travel = velocity * step
	if travel.Magnitude > 0.001 then
		local hit = workspace:Blockcast(
			CFrame.new(root.Position),
			Vector3.new(1.7, math.min(height * 1.8, 3.4), 1.7),
			travel + travel.Unit * skin,
			grappleFloor
		)
		if hit and hit.Normal.Y < 0.55 then
			velocity -= hit.Normal * math.min(0, velocity:Dot(hit.Normal))
		end
	end
	return velocity
end

RunService.PreSimulation:Connect(function(dt)
	local now = os.clock()
	if grappleBalance and grappleBalance.Parent then
		local airborne = grappleAnchor ~= nil or grappleReleasedAt ~= nil
		grappleBalance.Enabled = humanoid.Health > 0 and (airborne or now < balanceUntil)
	end
	if
		not active()
		and not (
			root
			and root.Parent
			and humanoid.Health > 0
			and (grappleAnchor or grappleReleasedAt)
		)
	then
		gamepadDiveAt = nil
		if humanoid then
			humanoid:Move(Vector3.zero)
		end
		return
	end
	local camera = workspace.CurrentCamera
	local forward, right = inputFrame.ProjectCameraAxes(camera.CFrame, root.CFrame.LookVector)
	local analog = inputFrame.ApplyDeadzone(move:GetState())
	local desired = inputFrame.ComputeWorldMoveDir(analog, forward, right) * analog.Magnitude

	local grounded = humanoid.FloorMaterial ~= Enum.Material.Air
	if gamepadDiveAt and now >= gamepadDiveAt then
		gamepadDiveAt = nil
		if gamepadPosture:GetState() then
			startDive()
		end
	end

	if grappleAnchor then
		diveActive, diveNeedsLaunch, prone = false, false, false
		local velocity = root.AssemblyLinearVelocity
		if grappleNeedsLaunch then
			grappleNeedsLaunch = false
			humanoid:Move(Vector3.zero)
			-- The same movement script integrates velocity here; suspend Humanoid air braking.
			humanoid:ChangeState(Enum.HumanoidStateType.Physics)
			local delta = grappleAnchor - root.Position
			local horizontal = Vector3.new(delta.X, 0, delta.Z)
			if horizontal.Magnitude > 1 then
				local forwardSpeed = velocity:Dot(horizontal.Unit)
				velocity += horizontal.Unit * math.max(
					0,
					worldTools.GrappleLaunchSpeed - forwardSpeed
				)
			end
			if
				grounded
				or workspace:Raycast(root.Position, -Vector3.yAxis * (baseHip + 1.7), grappleFloor)
			then
				velocity = Vector3.new(
					velocity.X,
					math.max(velocity.Y, worldTools.GrappleLiftSpeed),
					velocity.Z
				)
			end
		end
		velocity, grappleLength = worldTools.StepGrapple(
			root.Position,
			grappleAnchor,
			grappleLength,
			desired,
			velocity,
			workspace.Gravity,
			dt
		)
		root.AssemblyLinearVelocity = sweep(velocity, dt)
		if (root.Position - grappleAnchor).Magnitude < worldTools.GrappleMinDistance then
			releaseGrapple()
			remote:FireServer("grappleCancel")
		end
		currentState = "Gancho"
		gui:SetAttribute("Movement", currentState)
		return
	end

	if grappleReleasedAt then
		local reach = humanoid.HipHeight + root.Size.Y * 0.5 + worldTools.GrappleSkin + 0.25
		local landed = root.AssemblyLinearVelocity.Y <= 1
			and workspace:Raycast(root.Position, -Vector3.yAxis * reach, grappleFloor)
		if landed and now - grappleReleasedAt >= worldTools.GrappleReleaseGroundGrace then
			grappleReleasedAt = nil
			balanceUntil = now + worldTools.GrappleReleaseGroundGrace
			root.AssemblyLinearVelocity = sweep(root.AssemblyLinearVelocity, dt)
			humanoid:ChangeState(Enum.HumanoidStateType.Running)
		else
			if desired.Magnitude > 0.01 then
				local velocity = root.AssemblyLinearVelocity
				local direction = desired.Unit
				local room = math.max(0, worldTools.GrappleTangentSpeed - velocity:Dot(direction))
				root.AssemblyLinearVelocity = velocity
					+ direction
						* math.min(
							room,
							worldTools.GrappleAirAccel * desired.Magnitude * math.min(dt, 1 / 30)
						)
			end
			root.AssemblyLinearVelocity = sweep(root.AssemblyLinearVelocity, dt)
			currentState = "Ar"
			gui:SetAttribute("Movement", currentState)
			return
		end
	end
	-- Dolphin Dive multidirecional (mantém impulso balístico real até o pouso)
	if diveActive then
		local elapsed = now - diveStartedAt
		if diveNeedsLaunch then
			diveNeedsLaunch = false
			humanoid:ChangeState(Enum.HumanoidStateType.Freefall)
			local velocity = root.AssemblyLinearVelocity
			local launch = diveDirection
					* math.max(tuning.DiveHorizontalSpeed, velocity:Dot(diveDirection))
				+ Vector3.yAxis * tuning.DiveUpwardSpeed
			root:ApplyImpulse((launch - velocity) * root.AssemblyMass)
			humanoid:Move(Vector3.zero)
		else
			local velocity = root.AssemblyLinearVelocity
			local steering = desired - diveDirection * desired:Dot(diveDirection)
			if velocity.Y > 0 or not grounded then
				root:ApplyImpulse(steering * tuning.AirSteer * dt * root.AssemblyMass)
			end
		end
		local landed = grounded
			and root.AssemblyLinearVelocity.Y <= 1
			and elapsed >= tuning.DiveMinDuration
		if landed or (elapsed >= tuning.DiveMaxDuration and grounded) then
			diveActive = false
			prone = true
			stance = false
			diveRecoveryUntil = now + tuning.DiveRecoveryDuration
		end
		humanoid.HipHeight += (math.max(0, baseHip - tuning.ProneHipOffset) - humanoid.HipHeight) * inputFrame.ExpSmoothAlpha(
			dt,
			0.06
		)
		humanoid.CameraOffset = humanoid.CameraOffset:Lerp(
			Vector3.new(0, tuning.ProneCameraY, 0),
			inputFrame.ExpSmoothAlpha(dt, 0.06)
		)
		currentState = "Dive"
		gui:SetAttribute("Movement", currentState)
		return
	end

	local hasMoveInput = analog.Magnitude >= tuning.SprintMinAnalog
	if sprintToggled then
		if hasMoveInput then
			sprintLastMove = now
		elseif sprintLastMove and now - sprintLastMove >= tuning.SprintStopGrace then
			sprintToggled = false
			sprintLastMove = nil
		end
	end
	local sprintInput = if sprintMode == "Toggle" then sprintToggled else sprint:GetState()
	local sliding = now < slideEnd
		and (
			grounded
			or workspace:Raycast(
					root.Position,
					-Vector3.yAxis * (humanoid.HipHeight + root.Size.Y / 2 + 0.45),
					grappleFloor
				)
				~= nil
		)
	local sprinting = not stance
		and not prone
		and sprintInput
		and not (aim:GetState() and equippedTool == "Rifle")
		and (hasMoveInput or (sprintToggled and sprintLastMove ~= nil))

	local target = tuning.WalkSpeed
	if sliding then
		local t = math.clamp((slideEnd - now) / tuning.SlideDuration, 0, 1)
		local blend = slideDirection:Lerp(desired, math.min(tuning.SlideSteer * dt, 0.1))
		if blend.Magnitude > 0.01 then
			slideDirection = blend.Unit
		end
		local carry = root.AssemblyLinearVelocity:Dot(slideDirection)
		target = math.max(
			tuning.SlideEndSpeed + (slideSpeed - tuning.SlideEndSpeed) * t,
			math.min(tuning.SlideMaxEntrySpeed, carry) * math.exp(-dt * 1.5)
		)
		desired = slideDirection
	elseif now < diveRecoveryUntil then
		target = tuning.ProneSpeed * 0.4
	elseif prone then
		target = tuning.ProneSpeed
	elseif stance then
		target = tuning.CrouchSpeed
	elseif aim:GetState() and equippedTool == "Rifle" then
		target = tuning.ADSSpeed
	elseif sprinting then
		target = inputFrame.ComputeOmnisprintSpeed(desired, forward)
	end
	if not sliding then
		slideEnd = 0
	end
	movement = movement:Lerp(
		desired,
		inputFrame.ExpSmoothAlpha(
			dt,
			if grounded then tuning.MoveSmoothGround else tuning.MoveSmoothAir
		)
	)
	speed += (target - speed) * inputFrame.ExpSmoothAlpha(
		dt,
		if sliding
			then tuning.MoveSmoothGround
			elseif speed > target then tuning.BrakeSmooth
			else tuning.SpeedSmooth
	)
	humanoid.WalkSpeed = speed
	local hipOffset = if prone
		then tuning.ProneHipOffset
		elseif stance then tuning.CrouchHipOffset
		else 0
	local camY = if prone then tuning.ProneCameraY elseif stance then tuning.CrouchCameraY else 0
	humanoid.HipHeight += (math.max(0, baseHip - hipOffset) - humanoid.HipHeight) * inputFrame.ExpSmoothAlpha(
		dt,
		0.09
	)
	humanoid.CameraOffset =
		humanoid.CameraOffset:Lerp(Vector3.new(0, camY, 0), inputFrame.ExpSmoothAlpha(dt, 0.08))
	humanoid:Move(movement)
	currentState = if not grounded
		then "Ar"
		elseif sliding then "Slide"
		elseif prone then "Deitado"
		elseif stance then "Agachado"
		elseif sprinting then "Sprint"
		else "Normal"
	gui:SetAttribute("Movement", currentState)
end)

local footDistance = 0
local previousState = "Normal"
local function footwork(dt)
	local velocity = root.AssemblyLinearVelocity
	local floor = humanoid.FloorMaterial
	local onGround = floor ~= Enum.Material.Air
	if currentState == "Slide" and previousState ~= "Slide" then
		spatial("Slide", root.Position, 0.55, 0.73)
	elseif
		onGround
		and (previousState == "Ar" or previousState == "Dive")
		and currentState ~= previousState
	then
		spatial("Landing", root.Position, 0.45, 0.83)
	elseif onGround and currentState ~= "Slide" and currentState ~= "Dive" then
		footDistance += (velocity * Vector3.new(1, 0, 1)).Magnitude * dt
		local running = currentState == "Sprint"
		if footDistance > (if running then 10 else 7) then
			footDistance = 0
			local kind = if floor == Enum.Material.Wood
					or floor == Enum.Material.WoodPlanks
				then "StepWood"
				elseif
					floor == Enum.Material.Grass
					or floor == Enum.Material.Ground
					or floor == Enum.Material.Slate
					or floor == Enum.Material.Sand
				then "StepDirt"
				elseif floor == Enum.Material.Metal then "Metal"
				else "StepConcrete"
			spatial(
				kind,
				root.Position,
				if running then 0.25 else 0.16,
				if running then 1.08 else 0.94
			)
		end
	end
	previousState = currentState
end

local unmodifiedCamera
local lastCamera
RunService:BindToRenderStep("FpsRestoreCamera", Enum.RenderPriority.Camera.Value - 1, function()
	local camera = workspace.CurrentCamera
	if camera == lastCamera and unmodifiedCamera then
		camera.CFrame = unmodifiedCamera
	end
end)
RunService:BindToRenderStep("FpsPresentation", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local camera = workspace.CurrentCamera
	local playing = active()
	if playing then
		footwork(dt)
	end
	local now = os.clock()
	local aiming = playing and equippedTool == "Rifle" and aim:GetState()
	local ammo = player:GetAttribute("Magazine") or 0
	local reloading = player:GetAttribute("Reloading")

	-- Compose the visible aim before sampling the center ray. A shot kicks the next frame.
	cameraOffset *= math.exp(-dt * rifle.RecoilRecoveryRate)
	unmodifiedCamera = camera.CFrame
	lastCamera = camera
	camera.CFrame = unmodifiedCamera * CFrame.Angles(cameraOffset.X, cameraOffset.Y, 0)
	local crosshairCenter = camera.ViewportSize * 0.5
	local aimRay = camera:ViewportPointToRay(crosshairCenter.X, crosshairCenter.Y, 0)

	if playing and equippedTool ~= lastSentTool then
		lastSentTool = equippedTool
		remote:FireServer("tool", equippedTool)
	end
	if playing and fire:GetState() then
		if equippedTool == "Sledge" then
			if now >= nextSledge then
				nextSledge = now + worldTools.SledgeCooldown
				sledgeSwingAt = now
				remote:FireServer("sledge", aimRay.Direction)
			end
		elseif now >= nextShot and ammo > 0 and not reloading then
			nextShot = now + rifle.Interval + 0.005
			shotAt = now
			remote:FireServer("fire", aimRay.Direction, aimRay.Origin)
			playSound(rifle.Audio.Fire, 0.62, 0.05)
			local adsMult = 1 - aimAlpha * (1 - rifle.RecoilADSMultiplier)
			local pitchKick = rifle.RecoilPitchPerShot * rifle.Modifiers.RecoilVertical * adsMult
			local yawKick = (math.random() * 2 - 1)
				* rifle.RecoilYawRange
				* rifle.Modifiers.RecoilHorizontal
				* adsMult
			cameraOffset = Vector2.new(
				math.min(cameraOffset.X + pitchKick, rifle.RecoilAccumulationCap),
				math.clamp(cameraOffset.Y + yawKick, -0.045, 0.045)
			)
			vmKickVel += rifle.ViewmodelSpringStiffness * 0.048 * adsMult
		end
	end
	-- Spring independente para o viewmodel
	local vk = rifle.ViewmodelSpringStiffness
	local vd = rifle.ViewmodelSpringDamping
	local visualDt = math.min(dt, 1 / 30)
	vmKickVel += ((0 - vmKick) * vk - vmKickVel * vd) * visualDt
	vmKick = math.clamp(vmKick + vmKickVel * visualDt, -0.25, 1.5)

	aimAlpha += ((aiming and 1 or 0) - aimAlpha) * inputFrame.ExpSmoothAlpha(
		dt,
		(rifle.AimDuration * rifle.Modifiers.AimDuration) / 3
	)
	camera.FieldOfView = rifle.HipFOV
		+ (rifle.AimFOV - rifle.HipFOV) * aimAlpha
		+ (currentState == "Sprint" and rifle.SprintFOVBoost or 0)

	local poseState = if diveActive
		then "Dive"
		elseif prone then "Prone"
		elseif currentState == "Slide" then "Slide"
		elseif currentState == "Sprint" then "Sprint"
		elseif movement.Magnitude > 0.1 then "Walk"
		else "Idle"
	local stancePose = FirstPersonRig.Pose(bodyRig, dt, poseState, movement.Magnitude, aimAlpha)
	if reloading then
		reloadStartedAt = reloadStartedAt or now
	else
		reloadStartedAt = nil
	end
	local reloadPhase = if reloadStartedAt
		then math.clamp((now - reloadStartedAt) / rifle.Reload, 0, 1)
		else 0
	local reloadReach = math.sin(reloadPhase * math.pi) ^ 2
	local throwAt = player.Character and player.Character:GetAttribute("ThrowAt")
	local throw = if throwAt
		then math.sin(math.pi * math.clamp((workspace:GetServerTimeNow() - throwAt) / 0.48, 0, 1))
		else 0
	stancePose *= CFrame.new(0, -throw * 0.38, 0.12 * throw) * CFrame.Angles(-throw * 0.27, 0, 0)
	local equippedTransform
	local rightGrip
	local leftGrip
	if equippedTool == "Sledge" then
		viewmodel.Parent = nil
		if sledgeModel.Parent ~= camera then
			sledgeModel.Parent = camera
		end
		local swingAlpha = math.clamp((now - sledgeSwingAt) / worldTools.SledgeSwingDuration, 0, 1)
		local swingPitch = 0
		local swingForward = 0
		if swingAlpha > 0 and swingAlpha < 1 then
			if swingAlpha < 0.35 then
				local windup = swingAlpha / 0.35
				swingPitch = 0.45 * windup
				swingForward = 0.15 * windup
			else
				local strike = (swingAlpha - 0.35) / 0.65
				local curve = math.sin(strike * math.pi)
				swingPitch = 0.45 * (1 - strike) - 1.35 * curve
				swingForward = -0.55 * curve
			end
		end
		sledgeModel:PivotTo(
			camera.CFrame
				* CFrame.new(0.68, -0.78, -0.95 + swingForward)
				* stancePose
				* CFrame.Angles(swingPitch, 0.2, -0.18)
		)
		equippedTransform = sledgeModel:GetPivot()
		rightGrip = equippedTransform:PointToWorldSpace(Vector3.new(0, -0.29, 0))
		leftGrip = equippedTransform:PointToWorldSpace(Vector3.new(0, 0.27, 0))
	else
		sledgeModel.Parent = nil
		if viewmodel.Parent ~= camera then
			viewmodel.Parent = camera
		end
		local hip = CFrame.new(0.43, -0.43, if imported then -1.02 else -0.6)
			* stancePose
			* CFrame.new(0, -0.14 * reloadReach, vmKick * rifle.ViewmodelKickBack)
			* CFrame.Angles(
				vmKick * rifle.ViewmodelKickPitch - 0.20 * reloadReach,
				0,
				0.1 * reloadReach
			)
		-- Pivot the ADS pose around the optic. Cosmetic recoil moves in depth only
		-- at full ADS, so the optic and center ray agree while the camera recoils.
		local ads = CFrame.new(0, 0, -1.08 + vmKick * rifle.ViewmodelKickBack * 0.4)
			* CFrame.new(-aimPointLocal)
		local adsWeight = aimAlpha * (1 - reloadReach) * (1 - throw)
		viewmodel:PivotTo(camera.CFrame * hip:Lerp(ads, adsWeight))
		flash.CFrame = muzzleAtt.WorldCFrame
		equippedTransform = viewmodel:GetPivot()
		rightGrip = if rifleGrip
			then rifleGrip.WorldPosition
			else equippedTransform:PointToWorldSpace(Vector3.new(0.03, -0.26, 0.23))
		leftGrip = if rifleSupport and rifleSupport:IsA("BasePart")
			then rifleSupport.Position - equippedTransform.UpVector * 0.09
			else equippedTransform:PointToWorldSpace(Vector3.new(-0.08, -0.12, -0.57))
	end
	FirstPersonRig.Render(
		bodyRig,
		camera,
		root,
		humanoid,
		poseState,
		movement.Magnitude,
		equippedTransform,
		rightGrip,
		leftGrip,
		reloadReach,
		dt
	)
	-- Atualiza cabos visuais de todos os jogadores com gancho ativo
	for owner, entry in grappleCables do
		local char = owner.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if hrp and hrp:IsA("BasePart") then
			local startPos = if owner == player
				then (camera.CFrame * CFrame.new(-0.45, -0.35, -0.8)).Position
				else hrp.Position + Vector3.new(0, 1.1, 0)
			local dist = (entry.targetPos - startPos).Magnitude
			if dist > 0.1 then
				entry.cable.Size = Vector3.new(0.08, 0.08, dist)
				entry.cable.CFrame =
					CFrame.lookAt((startPos + entry.targetPos) * 0.5, entry.targetPos)
			end
		end
	end

	flash.Transparency = if equippedTool == "Rifle" and now - shotAt < 0.025 then 0 else 1
	crosshair.Text = if now - hitAt < 0.18 then "×" elseif aimAlpha > 0.9 then "·" else "+"
	local toolLabel = if equippedTool == "Sledge"
		then "Marreta"
		elseif reloading then "Recarregando"
		else "Rifle"
	if playing and now >= nextAim then
		local angle = math.round(math.deg(math.asin(math.clamp(camera.CFrame.LookVector.Y, -1, 1))))
		if math.abs(angle - sentPitch) >= 2 then
			sentPitch, nextAim = angle, now + 0.1
			remote:FireServer("aim", angle)
		end
	end
	if currentState ~= lastSentState then
		lastSentState = currentState
		remote:FireServer("state", currentState)
	end

	local grenades = (player:GetAttribute("Grenades") :: number?) or 0
	status.Text = string.format(
		"%s    %02d / %03d    G:%d    %s",
		currentState,
		ammo,
		player:GetAttribute("Reserve") or 0,
		grenades,
		toolLabel
	)
end)
