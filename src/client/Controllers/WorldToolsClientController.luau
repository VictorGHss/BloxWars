--!strict

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))
local RaycastUtil = require(Shared:WaitForChild("Util"):WaitForChild("RaycastUtil"))

type TroveLike = {
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type TroveConstructor = () -> TroveLike

export type ToolMode = "None" | "Sledgehammer" | "Shovel" | "Fortification"
export type PieceType = "SandbagWall" | "WoodBarricade" | "DeployableShield"

local SLEDGEHAMMER_MAX_DISTANCE = 8
local SHOVEL_MAX_DISTANCE = 12
local FORTIFICATION_MAX_DISTANCE = 12
local RAYCAST_LENGTH = 60
local HAMMER_IMPACT_TIME = 0.22
local SHOVEL_IMPACT_TIME = 0.30
local SWING_DURATION = 0.46

local VALID_COLOR = Color3.fromRGB(46, 204, 113)
local INVALID_COLOR = Color3.fromRGB(231, 76, 60)

local PIECE_ORDER: { PieceType } = {
	"SandbagWall",
	"WoodBarricade",
	"DeployableShield",
}

local PIECE_SIZES: { [PieceType]: Vector3 } = {
	SandbagWall = Vector3.new(8, 3.5, 2.2),
	WoodBarricade = Vector3.new(8, 6, 1.5),
	DeployableShield = Vector3.new(6, 4.5, 1.0),
}

local PIECE_LABELS: { [PieceType]: string } = {
	SandbagWall = "Sacos de Areia",
	WoodBarricade = "Barricada",
	DeployableShield = "Escudo",
}

local WorldToolsClientController = {}

type ViewmodelPartEntry = {
	part: Part,
	offset: CFrame,
}

local activeTrove: TroveLike? = nil
local previewPart: Part? = nil
local previewConnection: RBXScriptConnection? = nil
local viewmodelModel: Model? = nil
local viewmodelParts: { ViewmodelPartEntry } = {}
local viewmodelTrove: TroveLike? = nil
local viewmodelTool: ToolMode = "None"
local swingStartTime = -10
local pendingImpact: (() -> ())? = nil
local hudGui: ScreenGui? = nil
local hudLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil

local currentTool: ToolMode = "None"
local currentPieceIndex = 1
local currentYawDegrees = 0
local previewValid = false
local previewCFrame = CFrame.new()
local statusMessage = ""
local statusExpireAt = 0

local initialized = false
local started = false

local function resolveTroveConstructor(): TroveConstructor
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return newFn :: TroveConstructor
				end
			end
		end
	end

	return function(): TroveLike
		local cleanups: { () -> () } = {}
		local fallback = {} :: TroveLike

		function fallback:Add<T>(object: T, cleanupMethod: string?): T
			if type(object) == "function" then
				table.insert(cleanups, object :: () -> ())
			elseif typeof(object) == "RBXScriptConnection" then
				local connection = object :: RBXScriptConnection
				table.insert(cleanups, function()
					connection:Disconnect()
				end)
			elseif typeof(object) == "Instance" then
				local instance = object :: Instance
				local method = cleanupMethod or "Destroy"
				table.insert(cleanups, function()
					if method == "Destroy" then
						instance:Destroy()
					end
				end)
			end
			return object
		end

		function fallback:Destroy()
			for index = #cleanups, 1, -1 do
				cleanups[index]()
			end
			table.clear(cleanups)
		end

		return fallback
	end
end

local function getCurrentPieceType(): PieceType
	return PIECE_ORDER[currentPieceIndex]
end

local function getCharacterAndRoot(): (Model?, BasePart?)
	local localPlayer = Players.LocalPlayer
	if localPlayer == nil then
		return nil, nil
	end

	local character = localPlayer.Character
	if character == nil then
		return nil, nil
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return character, root
	end

	return character, nil
end

local function castFromCamera(ignoreList: { Instance }): RaycastResult?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end

	local mouseLocation = UserInputService:GetMouseLocation()
	local unitRay = camera:ViewportPointToRay(mouseLocation.X, mouseLocation.Y)
	local params = RaycastUtil.CreateParams(ignoreList, Enum.RaycastFilterType.Exclude, true, nil)
	return RaycastUtil.CastFiltered(unitRay.Origin, unitRay.Direction * RAYCAST_LENGTH, params)
end

local function setStatus(message: string, duration: number)
	statusMessage = message
	statusExpireAt = os.clock() + duration
	if statusLabel ~= nil then
		statusLabel.Text = message
		statusLabel.Visible = message ~= ""
	end
end

local function updateHUDText()
	if hudLabel == nil then
		return
	end

	local toolLabel = "Arma"
	if currentTool == "Sledgehammer" then
		toolLabel = "Marreta"
	elseif currentTool == "Shovel" then
		toolLabel = "Pá"
	elseif currentTool == "Fortification" then
		local pieceType = getCurrentPieceType()
		toolLabel = string.format("Fortificação (%s, %d°)", PIECE_LABELS[pieceType], currentYawDegrees)
	end

	hudLabel.Text =
		string.format("[%s]  1: Arma | 3: Marreta | 4: Pá | 5: Fortificação [Q: Peça | R: Girar]", toolLabel)
end

local function createHUD()
	local localPlayer = Players.LocalPlayer
	if localPlayer == nil then
		return
	end

	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local existing = playerGui:FindFirstChild("WorldToolsHUD")
	if existing ~= nil then
		existing:Destroy()
	end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "WorldToolsHUD"
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = false
	screenGui.Parent = playerGui

	local container = Instance.new("Frame")
	container.Name = "Toolbar"
	container.AnchorPoint = Vector2.new(0.5, 1)
	container.Position = UDim2.new(0.5, 0, 1, -18)
	container.Size = UDim2.fromOffset(620, 34)
	container.BackgroundColor3 = Color3.fromRGB(20, 24, 30)
	container.BackgroundTransparency = 0.25
	container.BorderSizePixel = 0
	container.Parent = screenGui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = container

	local label = Instance.new("TextLabel")
	label.Name = "Info"
	label.BackgroundTransparency = 1
	label.Size = UDim2.new(1, -16, 1, 0)
	label.Position = UDim2.fromOffset(8, 0)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = 13
	label.TextColor3 = Color3.fromRGB(240, 244, 248)
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.Parent = container

	local status = Instance.new("TextLabel")
	status.Name = "Status"
	status.AnchorPoint = Vector2.new(0.5, 1)
	status.Position = UDim2.new(0.5, 0, 1, -56)
	status.Size = UDim2.fromOffset(420, 22)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamBold
	status.TextSize = 13
	status.TextColor3 = Color3.fromRGB(255, 255, 255)
	status.Visible = false
	status.Parent = screenGui

	hudGui = screenGui
	hudLabel = label
	statusLabel = status
	updateHUDText()
end

local function isPartInsideNoBuildZone(part: BasePart): boolean
	if CollectionService:HasTag(part, "NoBuildZone") then
		return true
	end

	local noBuildFolder = Workspace:FindFirstChild("NoBuildZones")
	if noBuildFolder ~= nil and part:IsDescendantOf(noBuildFolder) then
		return true
	end

	local ancestor = part.Parent
	while ancestor ~= nil and ancestor ~= Workspace do
		if CollectionService:HasTag(ancestor, "NoBuildZone") then
			return true
		end
		ancestor = ancestor.Parent
	end

	return false
end

local function isPartCharacterOrVehicle(part: BasePart): boolean
	local model = part:FindFirstAncestorOfClass("Model")
	if model ~= nil then
		if model:FindFirstChildOfClass("Humanoid") ~= nil then
			return true
		end
		if
			model:FindFirstChildOfClass("VehicleSeat") ~= nil
			or CollectionService:HasTag(model, "Vehicle")
			or model.Name:lower():find("vehicle") ~= nil
		then
			return true
		end
	end

	if part:IsA("VehicleSeat") or CollectionService:HasTag(part, "Vehicle") then
		return true
	end

	return false
end

local function destroyPreview()
	if previewConnection ~= nil then
		previewConnection:Disconnect()
		previewConnection = nil
	end
	if previewPart ~= nil then
		previewPart:Destroy()
		previewPart = nil
	end
	previewValid = false
end

local function updatePreview()
	local part = previewPart
	if part == nil then
		return
	end

	if statusMessage ~= "" and os.clock() >= statusExpireAt then
		statusMessage = ""
		if statusLabel ~= nil then
			statusLabel.Visible = false
		end
	end

	local character, rootPart = getCharacterAndRoot()
	if character == nil or rootPart == nil then
		part.Transparency = 1
		previewValid = false
		return
	end

	local pieceType = getCurrentPieceType()
	local size = PIECE_SIZES[pieceType]
	part.Size = size

	local ignoreList: { Instance } = { character, part }
	local hitResult = castFromCamera(ignoreList)
	if hitResult == nil then
		part.Transparency = 1
		previewValid = false
		return
	end

	local targetPosition = hitResult.Position + Vector3.new(0, size.Y * 0.5, 0)
	local cframe = CFrame.new(targetPosition) * CFrame.Angles(0, math.rad(currentYawDegrees), 0)
	part.CFrame = cframe
	part.Transparency = 0.45
	previewCFrame = cframe

	local distance = (rootPart.Position - hitResult.Position).Magnitude
	local valid = distance <= FORTIFICATION_MAX_DISTANCE and hitResult.Normal.Y >= 0.4

	if valid then
		local overlapParams = OverlapParams.new()
		overlapParams.FilterType = Enum.RaycastFilterType.Exclude
		overlapParams.FilterDescendantsInstances = { character, part }

		local overlappingParts = Workspace:GetPartsInPart(part, overlapParams)
		for _, otherPart in ipairs(overlappingParts) do
			if isPartInsideNoBuildZone(otherPart) or isPartCharacterOrVehicle(otherPart) then
				valid = false
				break
			end
		end
	end

	previewValid = valid
	part.Color = if valid then VALID_COLOR else INVALID_COLOR
end

local function ensurePreview()
	if previewPart == nil then
		local part = Instance.new("Part")
		part.Name = "FortificationPreview"
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.ForceField
		part.Transparency = 0.45
		part.Color = VALID_COLOR
		part.Size = PIECE_SIZES[getCurrentPieceType()]
		part.Parent = Workspace
		previewPart = part
	end

	if previewConnection == nil then
		previewConnection = RunService.RenderStepped:Connect(updatePreview)
	end
end

local function destroyViewmodel()
	pendingImpact = nil
	swingStartTime = -10
	if viewmodelTrove ~= nil then
		viewmodelTrove:Destroy()
		viewmodelTrove = nil
	end
	viewmodelModel = nil
	table.clear(viewmodelParts)
	viewmodelTool = "None"
end

local function isToolsBlocked(): boolean
	local localPlayer = Players.LocalPlayer
	if localPlayer == nil then
		return false
	end
	local vehicleState = localPlayer:GetAttribute("VehicleState")
	local activeSlot = localPlayer:GetAttribute("ActiveToolSlot")
	return localPlayer:GetAttribute("CursorUnlocked") == true
		or localPlayer:GetAttribute("GadgetMenuOpen") == true
		or localPlayer:GetAttribute("PlusMenuOpen") == true
		or localPlayer:GetAttribute("InVehicleControl") == true
		or (vehicleState ~= nil and vehicleState ~= "OnFoot")
		or activeSlot == "HackerDrone"
end

local function hideVisuals()
	destroyPreview()
	destroyViewmodel()
end

local function addViewmodelPart(
	model: Model,
	name: string,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	offset: CFrame,
	shape: Enum.PartType?
)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Shape = shape or Enum.PartType.Block
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = model
	table.insert(viewmodelParts, {
		part = part,
		offset = offset,
	})
end

local function addTacticalArm(model: Model, grip: CFrame)
	local fabric = Color3.fromRGB(60, 66, 52)
	local rubber = Color3.fromRGB(28, 31, 29)
	local wrist = grip.Position + Vector3.new(0.16, -0.11, 0.12)
	local elbow = Vector3.new(0.61, -1.02, 0.72)
	local armFrame = CFrame.lookAt((wrist + elbow) / 2, wrist) * CFrame.Angles(0, math.pi / 2, 0)

	addViewmodelPart(
		model,
		"Sleeve",
		Vector3.new((elbow - wrist).Magnitude, 0.33, 0.35),
		fabric,
		Enum.Material.Fabric,
		armFrame,
		Enum.PartType.Cylinder
	)
	addViewmodelPart(
		model,
		"Cuff",
		Vector3.new(0.12, 0.34, 0.35),
		rubber,
		Enum.Material.Fabric,
		armFrame.Rotation + wrist,
		Enum.PartType.Cylinder
	)
	addViewmodelPart(
		model,
		"GlovePalm",
		Vector3.new(0.27, 0.34, 0.24),
		rubber,
		Enum.Material.Fabric,
		grip * CFrame.new(0.13, 0, 0.08)
	)
	addViewmodelPart(
		model,
		"KnuckleGuard",
		Vector3.new(0.24, 0.27, 0.09),
		fabric,
		Enum.Material.Rubber,
		grip * CFrame.new(0.13, 0, -0.055)
	)
	addViewmodelPart(
		model,
		"CurledFingers",
		Vector3.new(0.13, 0.27, 0.18),
		rubber,
		Enum.Material.Fabric,
		grip * CFrame.new(-0.11, -0.025, 0.04)
	)
	addViewmodelPart(
		model,
		"Thumb",
		Vector3.new(0.16, 0.12, 0.20),
		rubber,
		Enum.Material.Fabric,
		grip * CFrame.new(-0.02, 0.15, 0.06) * CFrame.Angles(0, 0, math.rad(-28))
	)
end

local function computeSwingOffset(mode: ToolMode, elapsed: number): CFrame
	if elapsed < 0 or elapsed > SWING_DURATION then
		return CFrame.new()
	end

	if mode == "Sledgehammer" then
		if elapsed <= 0.11 then
			local t = elapsed / 0.11
			return CFrame.new(0.05 * t, 0.18 * t, 0.15 * t) * CFrame.Angles(math.rad(38 * t), 0, math.rad(-10 * t))
		elseif elapsed <= HAMMER_IMPACT_TIME then
			local t = (elapsed - 0.11) / (HAMMER_IMPACT_TIME - 0.11)
			return CFrame.new(0.05 - 0.14 * t, 0.18 - 0.42 * t, 0.15 - 0.48 * t)
				* CFrame.Angles(math.rad(38 - 102 * t), 0, math.rad(-10 + 18 * t))
		else
			local t = (elapsed - HAMMER_IMPACT_TIME) / (SWING_DURATION - HAMMER_IMPACT_TIME)
			local inv = 1 - t
			return CFrame.new(-0.09 * inv, -0.24 * inv, -0.33 * inv)
				* CFrame.Angles(math.rad(-64 * inv), 0, math.rad(8 * inv))
		end
	elseif mode == "Shovel" then
		if elapsed <= 0.16 then
			local t = elapsed / 0.16
			return CFrame.new(-0.06 * t, -0.18 * t, -0.36 * t) * CFrame.Angles(math.rad(-32 * t), 0, 0)
		elseif elapsed <= SHOVEL_IMPACT_TIME then
			local t = (elapsed - 0.16) / (SHOVEL_IMPACT_TIME - 0.16)
			return CFrame.new(-0.06 + 0.12 * t, -0.18 + 0.30 * t, -0.36 + 0.24 * t)
				* CFrame.Angles(math.rad(-32 + 56 * t), math.rad(-12 * t), 0)
		else
			local t = (elapsed - SHOVEL_IMPACT_TIME) / (SWING_DURATION - SHOVEL_IMPACT_TIME)
			local inv = 1 - t
			return CFrame.new(0.06 * inv, 0.12 * inv, -0.12 * inv)
				* CFrame.Angles(math.rad(24 * inv), math.rad(-12 * inv), 0)
		end
	end

	return CFrame.new()
end

local function updateViewmodelPose()
	local camera = Workspace.CurrentCamera
	local model = viewmodelModel
	if camera == nil or model == nil then
		return
	end

	if model.Parent ~= camera then
		model.Parent = camera
	end

	local now = os.clock()
	local swayX = math.sin(now * 2.1) * 0.018
	local swayY = math.cos(now * 4.2) * 0.012
	local baseOffset = CFrame.new(1.05 + swayX, -0.82 + swayY, -1.65)
	local swingOffset = computeSwingOffset(viewmodelTool, now - swingStartTime)
	local rootCFrame = camera.CFrame * baseOffset * swingOffset

	for _, entry in ipairs(viewmodelParts) do
		entry.part.CFrame = rootCFrame * entry.offset
	end

	local impact = pendingImpact
	local impactTime = if viewmodelTool == "Shovel" then SHOVEL_IMPACT_TIME else HAMMER_IMPACT_TIME
	if impact ~= nil and now - swingStartTime >= impactTime then
		pendingImpact = nil
		impact()
	end
end

local function buildViewmodelForTool(mode: ToolMode)
	destroyViewmodel()

	local camera = Workspace.CurrentCamera
	if camera == nil or mode == "None" then
		return
	end

	local trove = resolveTroveConstructor()()
	viewmodelTrove = trove
	local model = trove:Add(Instance.new("Model"))
	model.Name = "WorldToolViewmodel"
	model.Parent = camera
	viewmodelModel = model
	viewmodelTool = mode

	if mode == "Sledgehammer" then
		addTacticalArm(model, CFrame.new(0.08, -0.45, 0.18) * CFrame.Angles(math.rad(-14), 0, math.rad(10)))
		addViewmodelPart(
			model,
			"Handle",
			Vector3.new(0.18, 2.2, 0.18),
			Color3.fromRGB(48, 52, 58),
			Enum.Material.Metal,
			CFrame.new(0, 0.25, 0) * CFrame.Angles(math.rad(-14), 0, math.rad(10))
		)
		addViewmodelPart(
			model,
			"Grip",
			Vector3.new(0.22, 0.65, 0.22),
			Color3.fromRGB(28, 30, 34),
			Enum.Material.Rubber,
			CFrame.new(0.08, -0.45, 0.18) * CFrame.Angles(math.rad(-14), 0, math.rad(10))
		)
		addViewmodelPart(
			model,
			"Collar",
			Vector3.new(0.28, 0.22, 0.28),
			Color3.fromRGB(110, 114, 120),
			Enum.Material.Metal,
			CFrame.new(-0.14, 1.08, -0.22) * CFrame.Angles(math.rad(-14), 0, math.rad(10))
		)
		addViewmodelPart(
			model,
			"HammerHead",
			Vector3.new(0.55, 0.45, 1.15),
			Color3.fromRGB(82, 86, 92),
			Enum.Material.DiamondPlate,
			CFrame.new(-0.19, 1.32, -0.28) * CFrame.Angles(math.rad(-14), 0, math.rad(10))
		)
	elseif mode == "Shovel" then
		local shaft = CFrame.new(0, 0.2, 0) * CFrame.Angles(math.rad(-22), 0, math.rad(8))
		addTacticalArm(model, shaft * CFrame.new(0, -0.69, 0))
		addViewmodelPart(
			model,
			"WoodShaft",
			Vector3.new(0.14, 2.35, 0.14),
			Color3.fromRGB(122, 86, 52),
			Enum.Material.Wood,
			CFrame.new(0, 0.2, 0) * CFrame.Angles(math.rad(-22), 0, math.rad(8))
		)
		addViewmodelPart(
			model,
			"DHandleTop",
			Vector3.new(0.42, 0.10, 0.10),
			Color3.fromRGB(45, 48, 52),
			Enum.Material.Metal,
			CFrame.new(0.14, -0.78, 0.36) * CFrame.Angles(math.rad(-22), 0, math.rad(8))
		)
		addViewmodelPart(
			model,
			"Blade",
			Vector3.new(0.62, 0.85, 0.08),
			Color3.fromRGB(95, 100, 108),
			Enum.Material.Metal,
			CFrame.new(-0.16, 1.34, -0.52) * CFrame.Angles(math.rad(-6), 0, math.rad(8))
		)
	elseif mode == "Fortification" then
		addViewmodelPart(
			model,
			"TabletBody",
			Vector3.new(0.68, 0.48, 0.08),
			Color3.fromRGB(36, 40, 46),
			Enum.Material.Metal,
			CFrame.new(0, 0.08, 0) * CFrame.Angles(math.rad(-26), math.rad(-18), 0)
		)
		addViewmodelPart(
			model,
			"TabletScreen",
			Vector3.new(0.56, 0.36, 0.02),
			Color3.fromRGB(46, 204, 113),
			Enum.Material.Neon,
			CFrame.new(-0.01, 0.09, -0.04) * CFrame.Angles(math.rad(-26), math.rad(-18), 0)
		)
	end

	trove:Add(RunService.RenderStepped:Connect(updateViewmodelPose))
	updateViewmodelPose()
end

local function setToolMode(mode: ToolMode)
	if isToolsBlocked() then
		hideVisuals()
		return
	end

	if currentTool == mode then
		currentTool = "None"
	else
		currentTool = mode
	end

	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		localPlayer:SetAttribute("ActiveToolSlot", if currentTool == "None" then "Primary" else currentTool)
	end

	if currentTool == "Fortification" then
		ensurePreview()
	else
		destroyPreview()
	end

	if currentTool ~= "None" then
		buildViewmodelForTool(currentTool)
	else
		destroyViewmodel()
	end

	updateHUDText()
end

function WorldToolsClientController.EquipPrimary()
	currentTool = "None"
	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		localPlayer:SetAttribute("ActiveToolSlot", "Primary")
	end
	hideVisuals()
	updateHUDText()
end

local function cyclePieceType()
	currentPieceIndex = (currentPieceIndex % #PIECE_ORDER) + 1
	updateHUDText()
end

local function rotatePreview()
	currentYawDegrees = (currentYawDegrees + 45) % 360
	updateHUDText()
end

local function performPrimaryAction()
	local character, rootPart = getCharacterAndRoot()
	if character == nil or rootPart == nil then
		return
	end

	if currentTool == "Sledgehammer" then
		local result = castFromCamera({ character })
		if result == nil or not result.Instance:IsA("BasePart") then
			return
		end

		local hitPart = result.Instance
		if hitPart:IsDescendantOf(character) then
			return
		end

		if (rootPart.Position - result.Position).Magnitude > SLEDGEHAMMER_MAX_DISTANCE then
			return
		end

		local attr = hitPart:GetAttribute("DestructibleId")
		local targetPartId = if type(attr) == "string" then attr else hitPart:GetFullName()

		local remote = Remotes.GetRemoteEvent("Destruction_Damage")
		remote:FireServer({
			targetPartId = targetPartId,
			toolType = "Sledgehammer",
			impactPos = result.Position,
		})
	elseif currentTool == "Shovel" then
		local result = castFromCamera({ character })
		if result == nil or result.Instance ~= Workspace.Terrain then
			return
		end

		if (rootPart.Position - result.Position).Magnitude > SHOVEL_MAX_DISTANCE then
			return
		end

		local remote = Remotes.GetRemoteEvent("Terrain_DigRequest")
		remote:FireServer({
			targetPos = result.Position,
			surfaceNormal = result.Normal,
		})
	elseif currentTool == "Fortification" then
		if previewPart == nil or not previewValid then
			setStatus("Local inválido para fortificação", 1.5)
			return
		end

		local remote = Remotes.GetRemoteEvent("Fortification_Place")
		remote:FireServer({
			pieceType = getCurrentPieceType(),
			cframe = previewCFrame,
		})
	end
end

local function handlePrimaryAction()
	if currentTool == "Sledgehammer" or currentTool == "Shovel" then
		local now = os.clock()
		if viewmodelTool ~= currentTool or now - swingStartTime < SWING_DURATION then
			return
		end
		local character = getCharacterAndRoot()
		if character == nil then
			return
		end
		swingStartTime = now
		pendingImpact = function()
			if getCharacterAndRoot() == character then
				performPrimaryAction()
			end
		end
	else
		performPrimaryAction()
	end
end

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	if gameProcessed or isToolsBlocked() then
		return
	end

	if input.UserInputType == Enum.UserInputType.Keyboard then
		if
			input.KeyCode == Enum.KeyCode.One
			or input.KeyCode == Enum.KeyCode.Zero
			or input.KeyCode == Enum.KeyCode.Six
			or input.KeyCode == Enum.KeyCode.Seven
			or input.KeyCode == Enum.KeyCode.Eight
			or input.KeyCode == Enum.KeyCode.Nine
		then
			WorldToolsClientController.EquipPrimary()
		elseif input.KeyCode == Enum.KeyCode.T then
			destroyPreview()
			destroyViewmodel()
		elseif input.KeyCode == Enum.KeyCode.Three then
			setToolMode("Sledgehammer")
		elseif input.KeyCode == Enum.KeyCode.Four then
			setToolMode("Shovel")
		elseif input.KeyCode == Enum.KeyCode.Five then
			setToolMode("Fortification")
		elseif input.KeyCode == Enum.KeyCode.R and currentTool == "Fortification" then
			rotatePreview()
		elseif input.KeyCode == Enum.KeyCode.Q and currentTool == "Fortification" then
			cyclePieceType()
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		if currentTool == "Fortification" then
			cyclePieceType()
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		if currentTool ~= "None" then
			handlePrimaryAction()
		end
	end
end

local function onFortificationFeedback(rawPayload: unknown)
	if typeof(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local accepted = payload.accepted
	if type(accepted) == "boolean" then
		if accepted then
			setStatus("Fortificação posicionada", 1.5)
		else
			local reason = payload.reason
			if type(reason) == "string" and reason ~= "" then
				setStatus("Fortificação rejeitada: " .. reason, 2.0)
			else
				setStatus("Fortificação rejeitada", 1.8)
			end
		end
	end
end

local function onTerrainDigFeedback(rawPayload: unknown)
	if typeof(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	if payload.Success ~= false then
		return
	end

	local reason = payload.Reason
	if reason == "Asphalt" then
		setStatus("Asfalto não pode ser escavado", 1.8)
	elseif reason == "BlockedMaterial" then
		setStatus("Solo rochoso/pavimentado não pode ser escavado", 1.8)
	elseif reason == "MaxDepth" then
		setStatus("Limite máximo de profundidade atingido (12 studs)", 2.0)
	else
		setStatus("Não é possível escavar aqui", 1.8)
	end
end

function WorldToolsClientController.Init()
	if initialized then
		return
	end
	initialized = true

	local createTrove = resolveTroveConstructor()
	activeTrove = createTrove()
end

function WorldToolsClientController.Start()
	if started then
		return
	end
	if not initialized then
		WorldToolsClientController.Init()
	end
	started = true

	local trove = activeTrove
	if trove == nil then
		return
	end

	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		localPlayer:SetAttribute("ActiveToolSlot", "Primary")
		local function syncBlockedVisuals()
			if isToolsBlocked() then
				hideVisuals()
			elseif currentTool ~= "None" then
				if currentTool == "Fortification" then
					ensurePreview()
				end
				buildViewmodelForTool(currentTool)
			end
		end
		for _, attrName in ipairs({
			"InVehicleControl",
			"VehicleState",
			"CursorUnlocked",
			"GadgetMenuOpen",
			"PlusMenuOpen",
		}) do
			trove:Add(localPlayer:GetAttributeChangedSignal(attrName):Connect(syncBlockedVisuals))
		end
		trove:Add(localPlayer:GetAttributeChangedSignal("ActiveToolSlot"):Connect(function()
			if currentTool == "None" then
				return
			end
			local slot = localPlayer:GetAttribute("ActiveToolSlot")
			if slot ~= currentTool then
				currentTool = "None"
				hideVisuals()
				updateHUDText()
			end
		end))
	end

	createHUD()

	local fortificationRemote = Remotes.GetRemoteEvent("Fortification_Place")
	local terrainRemote = Remotes.GetRemoteEvent("Terrain_DigRequest")
	trove:Add(UserInputService.InputBegan:Connect(onInputBegan))
	trove:Add(fortificationRemote.OnClientEvent:Connect(onFortificationFeedback))
	trove:Add(terrainRemote.OnClientEvent:Connect(onTerrainDigFeedback))
end

function WorldToolsClientController.Destroy()
	destroyPreview()
	destroyViewmodel()

	if hudGui ~= nil then
		hudGui:Destroy()
		hudGui = nil
		hudLabel = nil
		statusLabel = nil
	end

	if activeTrove ~= nil then
		activeTrove:Destroy()
		activeTrove = nil
	end

	currentTool = "None"
	initialized = false
	started = false
end

return table.freeze(WorldToolsClientController)
