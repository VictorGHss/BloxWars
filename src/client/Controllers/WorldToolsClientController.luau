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

local activeTrove: TroveLike? = nil
local previewPart: Part? = nil
local previewConnection: RBXScriptConnection? = nil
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

local function setToolMode(mode: ToolMode)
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

	updateHUDText()
end

function WorldToolsClientController.EquipPrimary()
	currentTool = "None"
	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil then
		localPlayer:SetAttribute("ActiveToolSlot", "Primary")
	end
	destroyPreview()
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

local function handlePrimaryAction()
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

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil and localPlayer:GetAttribute("PlusMenuOpen") == true then
		return
	end

	if input.UserInputType == Enum.UserInputType.Keyboard then
		if input.KeyCode == Enum.KeyCode.One or input.KeyCode == Enum.KeyCode.Zero then
			WorldToolsClientController.EquipPrimary()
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
	end

	createHUD()

	local fortificationRemote = Remotes.GetRemoteEvent("Fortification_Place")
	trove:Add(UserInputService.InputBegan:Connect(onInputBegan))
	trove:Add(fortificationRemote.OnClientEvent:Connect(onFortificationFeedback))
end

function WorldToolsClientController.Destroy()
	destroyPreview()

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
