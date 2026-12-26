--!strict

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))

type TroveLike = {
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type TroveConstructor = () -> TroveLike

local MAX_SHAKE_DISTANCE = 160
local WARNING_DEFAULT_DURATION = 1.75
local COLLAPSE_SHAKE_DURATION = 0.75
local COLLAPSE_SHAKE_INTENSITY = 1.6
local DAMAGE_TINT_COLOR = Color3.fromRGB(48, 42, 38)
local CRACK_OVERLAY_NAME = "DamageCrackOverlay"
local RECOIL_DURATION = 0.09

local TERRAIN_MATERIAL_COLORS: { [Enum.Material]: Color3 } = {
	[Enum.Material.Grass] = Color3.fromRGB(96, 128, 64),
	[Enum.Material.LeafyGrass] = Color3.fromRGB(82, 112, 54),
	[Enum.Material.Sand] = Color3.fromRGB(204, 184, 138),
	[Enum.Material.Mud] = Color3.fromRGB(88, 68, 48),
	[Enum.Material.Ground] = Color3.fromRGB(115, 92, 68),
}

local DestructionVFXController = {}

local activeTrove: TroveLike? = nil
local effectsFolder: Folder? = nil
local shakeConnection: RBXScriptConnection? = nil
local shakeTimeRemaining = 0
local shakeTotalDuration = 0
local shakePeakIntensity = 0
local shakeCenter = Vector3.zero
local originalColors: { [BasePart]: Color3 } = {}
local originalCFrames: { [BasePart]: CFrame } = {}
local trackedParts: { [BasePart]: RBXScriptConnection } = {}
local recoilTokens: { [BasePart]: number } = {}
local initialized = false
local started = false
local rng = Random.new()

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

local function createAnchorPart(position: Vector3, lifetime: number): Part
	local anchor = Instance.new("Part")
	anchor.Name = "DestructionVFXAnchor"
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(position)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Parent = effectsFolder
	Debris:AddItem(anchor, lifetime)
	return anchor
end

local function attachSound(parent: Instance, soundKey: string, volume: number, playbackSpeed: number): Sound
	local sound = Instance.new("Sound")
	sound.Name = soundKey
	sound.SoundId = "rbxasset://sounds/collide.wav"
	sound.Volume = volume
	sound.PlaybackSpeed = playbackSpeed
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMaxDistance = MAX_SHAKE_DISTANCE
	sound:SetAttribute("SoundKey", soundKey)
	sound.Parent = parent
	sound:Play()
	return sound
end

local function extractVector3(tbl: { [string]: unknown }, key: string): Vector3?
	local val = tbl[key]
	if typeof(val) == "Vector3" then
		return val
	end
	return nil
end

local function extractNumber(tbl: { [string]: unknown }, key: string, default: number): number
	local val = tbl[key]
	if type(val) == "number" then
		return val
	end
	return default
end

local function extractColor(tbl: { [string]: unknown }, key: string, default: Color3): Color3
	local val = tbl[key]
	if typeof(val) == "Color3" then
		return val
	end
	return default
end

local function extractMaterial(tbl: { [string]: unknown }, key: string, default: Enum.Material): Enum.Material
	local val = tbl[key]
	if typeof(val) == "EnumItem" then
		local enumItem = val :: EnumItem
		if enumItem.EnumType == Enum.Material then
			return val :: Enum.Material
		end
	elseif type(val) == "string" then
		for _, item in ipairs(Enum.Material:GetEnumItems()) do
			if item.Name == val then
				return item
			end
		end
	end
	return default
end

local function stopCameraShake()
	if shakeConnection ~= nil then
		shakeConnection:Disconnect()
		shakeConnection = nil
	end
	shakeTimeRemaining = 0
	shakeTotalDuration = 0
	shakePeakIntensity = 0
end

local function startCameraShake(center: Vector3, duration: number, intensity: number)
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local distance = (camera.CFrame.Position - center).Magnitude
	if distance > MAX_SHAKE_DISTANCE then
		return
	end

	local distanceFactor = math.clamp(1 - (distance / MAX_SHAKE_DISTANCE), 0.1, 1)
	local scaledIntensity = intensity * distanceFactor

	if shakeTimeRemaining > 0 then
		shakeCenter = center
		shakeTimeRemaining = math.max(shakeTimeRemaining, duration)
		shakeTotalDuration = math.max(shakeTotalDuration, duration)
		shakePeakIntensity = math.max(shakePeakIntensity, scaledIntensity)
		return
	end

	shakeCenter = center
	shakeTimeRemaining = duration
	shakeTotalDuration = duration
	shakePeakIntensity = scaledIntensity

	shakeConnection = RunService.RenderStepped:Connect(function(dt: number)
		shakeTimeRemaining -= dt
		if shakeTimeRemaining <= 0 then
			stopCameraShake()
			return
		end

		local currentCamera = Workspace.CurrentCamera
		if currentCamera == nil then
			stopCameraShake()
			return
		end

		local currentDistance = (currentCamera.CFrame.Position - shakeCenter).Magnitude
		if currentDistance > MAX_SHAKE_DISTANCE then
			return
		end

		local timeAlpha = math.clamp(shakeTimeRemaining / math.max(shakeTotalDuration, 0.01), 0, 1)
		local falloff = math.clamp(1 - (currentDistance / MAX_SHAKE_DISTANCE), 0, 1)
		local amplitude = shakePeakIntensity * timeAlpha * falloff

		local offsetX = (rng:NextNumber() * 2 - 1) * amplitude
		local offsetY = (rng:NextNumber() * 2 - 1) * amplitude
		local offsetZ = (rng:NextNumber() * 2 - 1) * (amplitude * 0.4)
		currentCamera.CFrame = currentCamera.CFrame * CFrame.new(offsetX, offsetY, offsetZ)
	end)
end

local function emitDustBurst(
	parent: Instance,
	color: Color3,
	count: number,
	sizeStart: number,
	sizeEnd: number,
	speedMin: number,
	speedMax: number,
	lifeMin: number,
	lifeMax: number,
	directed: boolean?
)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Color = ColorSequence.new(color)
	emitter.Size = NumberSequence.new(sizeStart, sizeEnd)
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(0.6, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(lifeMin, lifeMax)
	emitter.Speed = NumberRange.new(speedMin, speedMax)
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.SpreadAngle = if directed then Vector2.new(35, 35) else Vector2.new(180, 180)
	emitter.Drag = 3
	emitter.Rate = 0
	emitter.Enabled = false
	emitter.Parent = parent
	emitter:Emit(count)
end

local function extractString(tbl: { [string]: unknown }, key: string): string?
	local val = tbl[key]
	if type(val) == "string" then
		return val
	end
	return nil
end

local function extractBasePart(tbl: { [string]: unknown }, key: string): BasePart?
	local val = tbl[key]
	if typeof(val) == "Instance" then
		local inst = val :: Instance
		if inst:IsA("BasePart") then
			return inst
		end
	end
	return nil
end

local function cachePartBaseline(part: BasePart)
	if trackedParts[part] then
		return
	end
	originalColors[part] = part.Color
	originalCFrames[part] = part.CFrame

	trackedParts[part] = part.Destroying:Once(function()
		originalColors[part] = nil
		originalCFrames[part] = nil
		trackedParts[part] = nil
		recoilTokens[part] = nil
	end)
end

local function getCrackFaces(part: BasePart): { Enum.NormalId }
	if part.Size.Y <= part.Size.X and part.Size.Y <= part.Size.Z then
		return { Enum.NormalId.Top, Enum.NormalId.Bottom }
	end
	if part.Size.Z > part.Size.X then
		return { Enum.NormalId.Left, Enum.NormalId.Right }
	end
	return { Enum.NormalId.Front, Enum.NormalId.Back }
end

local function addCrackLine(
	parent: Instance,
	scale: number,
	name: string,
	posX: number,
	posY: number,
	lengthPx: number,
	thicknessPx: number,
	rotationDeg: number,
	transparency: number
)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Position = UDim2.fromScale(posX, posY)
	frame.Size = UDim2.fromOffset(lengthPx * scale, math.max(1, thicknessPx * scale))
	frame.Rotation = rotationDeg
	frame.BackgroundColor3 = Color3.fromRGB(24, 20, 18)
	frame.BackgroundTransparency = transparency
	frame.BorderSizePixel = 0
	frame.Parent = parent
end

local function updateCrackOverlay(part: BasePart, stage: number, impact: Vector3?)
	local faces = getCrackFaces(part)
	local clampedStage = math.clamp(stage, 1, 3)

	for _, face in ipairs(faces) do
		local horizontal = face == Enum.NormalId.Top or face == Enum.NormalId.Bottom
		local side = face == Enum.NormalId.Left or face == Enum.NormalId.Right
		local width = if side then part.Size.Z else part.Size.X
		local height = if horizontal then part.Size.Z else part.Size.Y
		local p = if impact then part.CFrame:PointToObjectSpace(impact) else Vector3.zero
		local u = if side then p.Z / math.max(width, 0.01) else p.X / math.max(width, 0.01)
		local v = if horizontal then p.Z / math.max(height, 0.01) else -p.Y / math.max(height, 0.01)
		local centerU, centerV = math.clamp(0.5 + u, 0.05, 0.95), math.clamp(0.5 + v, 0.05, 0.95)
		local scale = math.clamp(math.min(width, height) / 3, 0.1, 2)
		local function localLine(
			parent: Instance,
			lineScale: number,
			name: string,
			x: number,
			y: number,
			length: number,
			thickness: number,
			rotation: number,
			transparency: number
		)
			addCrackLine(
				parent,
				lineScale,
				name,
				x + centerU - 0.5,
				y + centerV - 0.5,
				length,
				thickness,
				rotation,
				transparency
			)
		end
		local guiName = CRACK_OVERLAY_NAME .. "_" .. face.Name
		local existing = part:FindFirstChild(guiName)
		local gui: SurfaceGui
		if existing ~= nil and existing:IsA("SurfaceGui") then
			gui = existing
			gui:ClearAllChildren()
		else
			gui = Instance.new("SurfaceGui")
			gui.Name = guiName
			gui.Face = face
			gui.AlwaysOnTop = false
			gui.ClipsDescendants = true
			gui.LightInfluence = 0.5
			gui.PixelsPerStud = 12
			gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			gui.Parent = part
		end

		if clampedStage == 1 then
			localLine(gui, scale, "Crack1", 0.44, 0.48, 22, 2, 28, 0.28)
			localLine(gui, scale, "Crack2", 0.58, 0.55, 18, 2, -36, 0.32)
		elseif clampedStage == 2 then
			localLine(gui, scale, "Crack1", 0.40, 0.44, 28, 3, 24, 0.18)
			localLine(gui, scale, "Crack2", 0.60, 0.56, 26, 3, -32, 0.2)
			localLine(gui, scale, "Crack3", 0.52, 0.36, 22, 2, 74, 0.24)
			localLine(gui, scale, "Crack4", 0.46, 0.66, 20, 2, -62, 0.26)
		else
			localLine(gui, scale, "Crack1", 0.38, 0.44, 34, 4, 22, 0.1)
			localLine(gui, scale, "Crack2", 0.62, 0.56, 32, 4, -34, 0.1)
			localLine(gui, scale, "Crack3", 0.50, 0.34, 28, 3, 76, 0.14)
			localLine(gui, scale, "Crack4", 0.46, 0.68, 26, 3, -64, 0.14)
			localLine(gui, scale, "Crack5", 0.30, 0.60, 24, 3, -18, 0.18)
			localLine(gui, scale, "Crack6", 0.68, 0.38, 22, 3, 42, 0.18)

			local smudge = Instance.new("Frame")
			smudge.Name = "ImpactSmudge"
			smudge.AnchorPoint = Vector2.new(0.5, 0.5)
			smudge.Position = UDim2.fromScale(centerU, centerV)
			smudge.Size = UDim2.fromOffset(18 * scale, 18 * scale)
			smudge.BackgroundColor3 = Color3.fromRGB(22, 18, 16)
			smudge.BackgroundTransparency = 0.28
			smudge.BorderSizePixel = 0
			smudge.Parent = gui

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = smudge
		end
	end
end

local function applyMicroRecoil(part: BasePart)
	if not part.Anchored then
		return
	end

	local baseCFrame = originalCFrames[part]
	if baseCFrame == nil then
		return
	end

	local token = (recoilTokens[part] or 0) + 1
	recoilTokens[part] = token

	local scale = math.min(1, math.max(part.Size.X, part.Size.Y, part.Size.Z) / 4)
	local offset = Vector3.new(rng:NextNumber(-0.08, 0.08), rng:NextNumber(-0.05, 0.05), rng:NextNumber(-0.08, 0.08))
		* scale
	part.CFrame = baseCFrame * CFrame.new(offset)

	task.delay(RECOIL_DURATION, function()
		if recoilTokens[part] ~= token then
			return
		end
		if part.Parent ~= nil and originalCFrames[part] ~= nil then
			part.CFrame = originalCFrames[part]
		end
	end)
end

local function applyProgressiveDamage(part: BasePart, stage: number, impact: Vector3?)
	cachePartBaseline(part)
	local baseColor = originalColors[part]
	if baseColor ~= nil then
		local alpha = 0.22
		if stage == 2 then
			alpha = 0.44
		elseif stage >= 3 then
			alpha = 0.66
		end
		part.Color = baseColor:Lerp(DAMAGE_TINT_COLOR, alpha)
	end

	updateCrackOverlay(part, stage, impact)
	applyMicroRecoil(part)
end

local function createImpactEffects(
	payload: { [string]: unknown },
	position: Vector3,
	size: Vector3,
	color: Color3,
	destroyed: boolean
): (Part, number, Vector3)
	local scale = math.clamp(math.max(size.X, size.Y, size.Z) / 4, 0.25, 1.5)
	local normal = extractVector3(payload, "impactNormal") or Vector3.yAxis
	local anchor = createAnchorPart(position, 1.1)
	anchor.CFrame = CFrame.lookAlong(position + normal * 0.04, normal)
	emitDustBurst(
		anchor,
		color,
		math.ceil((if destroyed then 16 else 9) * scale),
		0.45 * scale,
		1.4 * scale,
		5,
		14,
		0.12 + 0.1 * scale,
		0.18 + 0.35 * scale,
		true
	)

	local flash = Instance.new("ParticleEmitter")
	flash.Color = ColorSequence.new(color:Lerp(Color3.new(1, 1, 1), 0.7))
	flash.LightEmission = 0.65
	flash.Size = NumberSequence.new(0.45 * scale, 0)
	flash.Transparency = NumberSequence.new(0.35, 1)
	flash.Lifetime = NumberRange.new(0.07)
	flash.Speed = NumberRange.new(0)
	flash.Rate = 0
	flash.Enabled = false
	flash.Parent = anchor
	flash:Emit(1)

	return anchor, scale, normal
end

local function getVisibleImpactPosition(payload: { [string]: unknown }): Vector3?
	local position = extractVector3(payload, "ImpactPos")
		or extractVector3(payload, "impactPos")
		or extractVector3(payload, "position")
	local camera = Workspace.CurrentCamera
	if position == nil or camera == nil or (camera.CFrame.Position - position).Magnitude > MAX_SHAKE_DISTANCE then
		return nil
	end
	return position
end

local function handleChunkDamaged(payload: { [string]: unknown })
	local part = extractBasePart(payload, "part")
		or extractBasePart(payload, "Part")
		or extractBasePart(payload, "TargetPart")
	local stage = math.floor(
		extractNumber(payload, "DamageStage", extractNumber(payload, "stage", extractNumber(payload, "Stage", 1)))
	)
	if part ~= nil and stage > 0 then
		applyProgressiveDamage(part, stage, extractVector3(payload, "ImpactPos"))
	end

	local position = getVisibleImpactPosition(payload)
	if position == nil then
		return
	end
	local size = extractVector3(payload, "size") or (if part then part.Size else Vector3.new(4, 4, 4))
	local color = extractColor(payload, "color", Color3.fromRGB(165, 155, 140))
	local anchor, scale = createImpactEffects(payload, position, size, color, false)
	attachSound(anchor, "SledgehammerHit", 0.6, rng:NextNumber(0.9, 1.15))
	startCameraShake(position, 0.14, 0.15 * scale)
end

local function handleChunkDestroyed(payload: { [string]: unknown })
	local position = getVisibleImpactPosition(payload)
	if position == nil then
		return
	end

	local color = extractColor(payload, "color", Color3.fromRGB(145, 138, 128))
	local material = extractMaterial(payload, "material", Enum.Material.Concrete)
	local size = extractVector3(payload, "size") or Vector3.new(4, 4, 4)
	local anchor, scale, normal = createImpactEffects(payload, position, size, color, true)
	attachSound(anchor, "ChunkRupture", 0.75, rng:NextNumber(0.85, 1.05))
	startCameraShake(position, 0.18, 0.26 * scale)

	for _ = 1, math.clamp(math.ceil(5 * scale), 2, 6) do
		local fragment = Instance.new("Part")
		fragment.Name = "DestructionDebris"
		fragment.Size = Vector3.new(rng:NextNumber(0.35, 0.8), rng:NextNumber(0.35, 0.8), rng:NextNumber(0.35, 0.8))
			* scale
		fragment.Color = color
		fragment.Material = material
		fragment.CanCollide = false
		fragment.CanQuery = false
		fragment.CanTouch = false
		fragment.CastShadow = false
		fragment.CFrame = CFrame.new(anchor.Position + normal * 0.12)
			* CFrame.Angles(rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi))
		fragment.Parent = effectsFolder
		fragment.AssemblyLinearVelocity = normal * rng:NextNumber(10, 18)
			+ Vector3.new(rng:NextNumber(-5, 5), rng:NextNumber(2, 8), rng:NextNumber(-5, 5))
		fragment.AssemblyAngularVelocity =
			Vector3.new(rng:NextNumber(-14, 14), rng:NextNumber(-14, 14), rng:NextNumber(-14, 14))
		Debris:AddItem(fragment, 0.28 + 0.45 * scale)
	end
end

local function handleStructureCollapseWarning(payload: { [string]: unknown })
	local center = extractVector3(payload, "center") or extractVector3(payload, "position")
	if center == nil then
		return
	end

	local camera = Workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - center).Magnitude > MAX_SHAKE_DISTANCE then
		return
	end

	local duration = math.clamp(extractNumber(payload, "duration", WARNING_DEFAULT_DURATION), 1.5, 2.0)
	local distance = if camera ~= nil then (camera.CFrame.Position - center).Magnitude else MAX_SHAKE_DISTANCE
	local volume = math.clamp(1 - (distance / MAX_SHAKE_DISTANCE), 0.15, 0.9)

	startCameraShake(center, duration, 0.65)

	local anchor = createAnchorPart(center, duration + 1.0)
	emitDustBurst(anchor, Color3.fromRGB(160, 150, 138), 26, 1.4, 4.2, 5, 14, 0.8, 1.6)
	attachSound(anchor, "StructureCreak", volume, 0.72)
end

local function handleStructureCollapsed(payload: { [string]: unknown })
	local center = extractVector3(payload, "center") or extractVector3(payload, "position")
	if center == nil then
		return
	end

	local anchor = createAnchorPart(center, 4.0)
	emitDustBurst(anchor, Color3.fromRGB(130, 122, 112), 45, 2.5, 7.5, 8, 24, 1.2, 2.8)
	attachSound(anchor, "StructureCollapse", 1.0, 0.62)

	startCameraShake(center, COLLAPSE_SHAKE_DURATION, COLLAPSE_SHAKE_INTENSITY)
end

local function handleTerrainDug(payload: { [string]: unknown })
	local position = extractVector3(payload, "position") or extractVector3(payload, "targetPos")
	if position == nil then
		return
	end

	local successVal = payload.Success
	if successVal == nil then
		successVal = payload.success
	end

	if successVal == false then
		local anchor = createAnchorPart(position, 1.0)
		emitDustBurst(anchor, Color3.fromRGB(165, 168, 172), 6, 0.2, 0.55, 3, 9, 0.15, 0.35)
		attachSound(anchor, "ShovelClink", 0.55, rng:NextNumber(0.95, 1.15))
		return
	end

	local material = extractMaterial(payload, "material", extractMaterial(payload, "Material", Enum.Material.Ground))
	local defaultColor = TERRAIN_MATERIAL_COLORS[material] or Color3.fromRGB(115, 92, 68)
	local color = extractColor(payload, "color", defaultColor)
	local anchor = createAnchorPart(position, 1.5)
	emitDustBurst(anchor, color, 14, 0.4, 1.4, 4, 14, 0.3, 0.75)
	attachSound(anchor, "TerrainDig", 0.6, rng:NextNumber(0.92, 1.12))
end

type VoxelDebris = {
	Frame: CFrame,
	Size: Vector3,
	Color: Color3,
	Material: Enum.Material,
	Variant: string,
	Center: Vector3,
}
local pendingVoxels: { VoxelDebris } = {}
local activeVoxels = 0
local MAX_ACTIVE_VOXELS = 72
local MAX_PENDING_VOXELS = 144
local VOXELS_PER_FRAME = 10

local function queueVoxels(payload: { [string]: unknown })
	local center = extractVector3(payload, "center")
	local boxes = payload.RemovedBoxes
	local camera = Workspace.CurrentCamera
	if
		not center
		or type(boxes) ~= "table"
		or not camera
		or (camera.CFrame.Position - center).Magnitude > MAX_SHAKE_DISTANCE
	then
		return
	end
	local entries = boxes :: { unknown }
	local available = MAX_PENDING_VOXELS - #pendingVoxels
	local stride = math.max(1, math.ceil(#entries / math.max(available, 1)))
	local perBox = math.max(1, math.floor(available / math.max(1, math.min(#entries, available))))
	for index = 1, #entries, stride do
		if #pendingVoxels >= MAX_PENDING_VOXELS then
			break
		end
		local raw = entries[index]
		if type(raw) ~= "table" then
			continue
		end
		local box = raw :: { [string]: unknown }
		local frame, size = box.CFrame, box.Size
		if typeof(frame) ~= "CFrame" or typeof(size) ~= "Vector3" then
			continue
		end
		local dimensions = size :: Vector3
		if dimensions.X <= 0 or dimensions.Y <= 0 or dimensions.Z <= 0 then
			continue
		end
		local nx = math.max(1, math.ceil(dimensions.X / 3))
		local ny = math.max(1, math.ceil(dimensions.Y / 3))
		local nz = math.max(1, math.ceil(dimensions.Z / 3))
		local cell = Vector3.new(dimensions.X / nx, dimensions.Y / ny, dimensions.Z / nz)
		local total = nx * ny * nz
		local samples = math.min(total, perBox, MAX_PENDING_VOXELS - #pendingVoxels)
		for sample = 0, samples - 1 do
			-- Sample evenly across the removed volume when the effects budget is tight.
			local n = math.min(total - 1, math.floor((sample + 0.5) * total / samples))
			local x = n % nx
			local y = math.floor(n / nx) % ny
			local z = math.floor(n / (nx * ny))
			local offset = Vector3.new((x + 0.5) * cell.X, (y + 0.5) * cell.Y, (z + 0.5) * cell.Z) - dimensions / 2
			table.insert(pendingVoxels, {
				Frame = (frame :: CFrame) * CFrame.new(offset),
				Size = cell,
				Color = extractColor(box, "Color", Color3.fromRGB(145, 138, 128)),
				Material = extractMaterial(box, "Material", Enum.Material.Concrete),
				Variant = extractString(box, "MaterialVariant") or "",
				Center = center,
			})
		end
	end
	local anchor = createAnchorPart(center, 1.1)
	emitDustBurst(anchor, Color3.fromRGB(155, 145, 135), 18, 0.8, 2.5, 5, 16, 0.2, 0.7, true)
	attachSound(anchor, "ChunkRupture", 0.75, rng:NextNumber(0.85, 1.05))
	startCameraShake(center, 0.18, 0.3)
end

local function stepVoxels()
	if activeVoxels >= MAX_ACTIVE_VOXELS then
		return
	end
	local folder = effectsFolder
	if not folder then
		return
	end
	local count = math.min(VOXELS_PER_FRAME, MAX_ACTIVE_VOXELS - activeVoxels, #pendingVoxels)
	for _ = 1, count do
		local item = table.remove(pendingVoxels, 1) :: VoxelDebris
		local part = Instance.new("Part")
		part.Name = "VoxelDebris"
		part.Size = item.Size
		part.CFrame = item.Frame
		part.Color = item.Color
		part.Material = item.Material
		part.MaterialVariant = item.Variant
		part.Anchored = false
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Massless = true
		part.Parent = folder
		local direction = part.Position - item.Center
		if direction.Magnitude < 0.1 then
			direction = Vector3.new(rng:NextNumber(-1, 1), 1, rng:NextNumber(-1, 1))
		end
		part.AssemblyLinearVelocity = direction.Unit * rng:NextNumber(12, 28) + Vector3.new(0, rng:NextNumber(4, 10), 0)
		part.AssemblyAngularVelocity =
			Vector3.new(rng:NextNumber(-12, 12), rng:NextNumber(-12, 12), rng:NextNumber(-12, 12))
		activeVoxels += 1
		part.Destroying:Once(function()
			activeVoxels = math.max(0, activeVoxels - 1)
		end)
		task.delay(1.8, function()
			if part.Parent then
				local tween = game:GetService("TweenService"):Create(part, TweenInfo.new(0.7), { Transparency = 1 })
				tween:Play()
			end
		end)
		Debris:AddItem(part, 2.5)
	end
end

local function onDestructionEvent(rawPayload: unknown)
	if typeof(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local eventType = extractString(payload, "eventType")
	local action = extractString(payload, "Action")

	if eventType == "VoxelCarved" then
		queueVoxels(payload)
	elseif action == "Hit" or eventType == "ChunkDamaged" then
		handleChunkDamaged(payload)
	elseif action == "Break" or eventType == "ChunkDestroyed" then
		handleChunkDestroyed(payload)
	elseif eventType == "StructureCollapseWarning" then
		handleStructureCollapseWarning(payload)
	elseif eventType == "StructureCollapsed" then
		handleStructureCollapsed(payload)
	end
end

local function onTerrainEvent(rawPayload: unknown)
	if typeof(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local eventType = payload.eventType
	if type(eventType) ~= "string" then
		return
	end

	if eventType == "TerrainDug" then
		handleTerrainDug(payload)
	end
end

function DestructionVFXController.Init()
	if initialized then
		return
	end
	initialized = true

	local createTrove = resolveTroveConstructor()
	activeTrove = createTrove()
end

function DestructionVFXController.Start()
	if started then
		return
	end
	if not initialized then
		DestructionVFXController.Init()
	end
	started = true

	local trove = activeTrove
	if trove == nil then
		return
	end

	local folder = trove:Add(Instance.new("Folder"))
	folder.Name = "LocalDestructionEffects"
	folder.Parent = Workspace
	effectsFolder = folder
	trove:Add(function()
		for part, connection in pairs(trackedParts) do
			connection:Disconnect()
			if part.Parent ~= nil then
				part.Color = originalColors[part]
				part.CFrame = originalCFrames[part]
				for _, face in ipairs(getCrackFaces(part)) do
					local overlay = part:FindFirstChild(CRACK_OVERLAY_NAME .. "_" .. face.Name)
					if overlay ~= nil then
						overlay:Destroy()
					end
				end
			end
		end
		table.clear(originalColors)
		table.clear(originalCFrames)
		table.clear(trackedParts)
		table.clear(recoilTokens)
	end)

	local destructionRemote = Remotes.GetRemoteEvent("Destruction_Damage")
	local terrainRemote = Remotes.GetRemoteEvent("Terrain_DigRequest")

	trove:Add(RunService.Heartbeat:Connect(stepVoxels))
	trove:Add(destructionRemote.OnClientEvent:Connect(onDestructionEvent))
	trove:Add(terrainRemote.OnClientEvent:Connect(onTerrainEvent))
end

function DestructionVFXController.Destroy()
	stopCameraShake()

	if activeTrove ~= nil then
		activeTrove:Destroy()
		activeTrove = nil
	end

	effectsFolder = nil
	table.clear(pendingVoxels)
	activeVoxels = 0
	initialized = false
	started = false
end

return table.freeze(DestructionVFXController)
