--!strict

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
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

local function getImpactPosition(payload: { [string]: unknown }): Vector3?
	local position = extractVector3(payload, "ImpactPos")
		or extractVector3(payload, "impactPos")
		or extractVector3(payload, "Center")
		or extractVector3(payload, "Origin")
		or extractVector3(payload, "center")
		or extractVector3(payload, "origin")
		or extractVector3(payload, "position")
	if position ~= nil then
		return position
	end
	local boxes = payload.RemovedBoxes
	if type(boxes) == "table" then
		local first = (boxes :: { unknown })[1]
		if type(first) == "table" then
			local frame = (first :: { [string]: unknown }).CFrame
			if typeof(frame) == "CFrame" then
				return (frame :: CFrame).Position
			end
		end
	end
	return nil
end

local function getVisibleImpactPosition(payload: { [string]: unknown }): Vector3?
	local position = getImpactPosition(payload)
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
	local color = extractColor(payload, "Color", extractColor(payload, "color", Color3.fromRGB(165, 155, 140)))
	local anchor, scale = createImpactEffects(payload, position, size, color, false)
	local source = extractString(payload, "SourceType") or extractString(payload, "ToolType")
	attachSound(
		anchor,
		if source == "Sledgehammer" then "SledgehammerHit" else "ConcreteImpact",
		0.55,
		if source == "Sledgehammer" then rng:NextNumber(1.15, 1.3) else rng:NextNumber(0.9, 1.05)
	)
	startCameraShake(position, 0.14, 0.15 * scale)
end

type Fragment = {
	Part: Part,
	Generation: number,
	Lease: number,
	Expires: number,
	TTL: number,
}

local fragments: { Fragment } = {}

local function releaseFragment(fragment: Fragment, generation: number)
	if fragment.Lease ~= generation or generation == 0 then
		return
	end
	fragment.Lease = 0
	local part = fragment.Part
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.AssemblyLinearVelocity = Vector3.zero
	part.AssemblyAngularVelocity = Vector3.zero
	part.Anchored = true
	part.Transparency = 1
	part:SetAttribute("FragmentGeneration", nil)
	part:SetAttribute("FragmentExpires", nil)
end

local function acquireFragment(): Fragment?
	local folder = effectsFolder
	if folder == nil then
		return nil
	end
	local limit = if UserInputService.TouchEnabled then 24 else 64
	local now = os.clock()
	local oldest: Fragment? = nil
	for _, fragment in ipairs(fragments) do
		if fragment.Lease == 0 or fragment.Expires <= now then
			if fragment.Lease ~= 0 then
				releaseFragment(fragment, fragment.Lease)
			end
			return fragment
		end
		if oldest == nil or fragment.Expires < oldest.Expires then
			oldest = fragment
		end
	end
	if #fragments >= limit then
		if oldest ~= nil then
			releaseFragment(oldest, oldest.Lease)
		end
		return oldest
	end
	local part = Instance.new("Part")
	part.Name = "VoxelFragment"
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Massless = true
	part.Transparency = 1
	part.Parent = folder
	local fragment: Fragment = { Part = part, Generation = 0, Lease = 0, Expires = 0, TTL = 0 }
	table.insert(fragments, fragment)
	return fragment
end

local function emitFragment(
	frame: CFrame,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	variant: string,
	center: Vector3
)
	local fragment = acquireFragment()
	if fragment == nil then
		return
	end
	fragment.Generation += 1
	fragment.Lease = fragment.Generation
	fragment.TTL = if UserInputService.TouchEnabled then 0.6 else 1
	fragment.Expires = os.clock() + fragment.TTL
	local part = fragment.Part
	part.Size = size
	part.CFrame = frame
	part.Color = color
	part.Material = material
	part.MaterialVariant = variant
	part.Transparency = 0
	part:SetAttribute("FragmentGeneration", fragment.Lease)
	part:SetAttribute("FragmentExpires", fragment.Expires)
	part.Anchored = false
	local direction = frame.Position - center
	if direction.Magnitude < 0.1 then
		direction = Vector3.new(rng:NextNumber(-1, 1), 1, rng:NextNumber(-1, 1))
	end
	part.AssemblyLinearVelocity = direction.Unit * rng:NextNumber(10, 22) + Vector3.new(0, rng:NextNumber(3, 8), 0)
	part.AssemblyAngularVelocity =
		Vector3.new(rng:NextNumber(-12, 12), rng:NextNumber(-12, 12), rng:NextNumber(-12, 12))
end

local function stepFragmentPool()
	local now = os.clock()
	for _, fragment in ipairs(fragments) do
		local generation = fragment.Lease
		if generation == 0 then
			continue
		end
		local remaining = fragment.Expires - now
		if remaining <= 0 then
			releaseFragment(fragment, generation)
		else
			fragment.Part.Transparency = 1 - math.clamp(remaining / (fragment.TTL * 0.25), 0, 1)
		end
	end
end

local function emitRemovedBoxes(payload: { [string]: unknown })
	local boxes = payload.RemovedBoxes
	if type(boxes) ~= "table" then
		return
	end
	local entries = boxes :: { unknown }
	local center = getImpactPosition(payload)
	local camera = Workspace.CurrentCamera
	if center == nil or camera == nil or (camera.CFrame.Position - center).Magnitude > MAX_SHAKE_DISTANCE then
		return
	end
	local limit = if UserInputService.TouchEnabled then 4 else 10
	local count = if #entries > 0 then limit else 0
	for index = 1, count do
		local raw = entries[math.min(#entries, math.floor((index - 0.5) * #entries / count) + 1)]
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
		local offset = Vector3.new(rng:NextNumber(-0.4, 0.4), rng:NextNumber(-0.4, 0.4), rng:NextNumber(-0.4, 0.4))
			* dimensions
		local fragmentSize = Vector3.new(
			math.clamp(dimensions.X * 0.45, 0.15, 1.2),
			math.clamp(dimensions.Y * 0.45, 0.15, 1.2),
			math.clamp(dimensions.Z * 0.45, 0.15, 1.2)
		)
		emitFragment(
			(frame :: CFrame) * CFrame.new(offset),
			fragmentSize,
			extractColor(box, "Color", Color3.fromRGB(145, 138, 128)),
			extractMaterial(box, "Material", Enum.Material.Concrete),
			extractString(box, "MaterialVariant") or "",
			center
		)
	end
end

local function handleChunkDestroyed(payload: { [string]: unknown })
	local position = getVisibleImpactPosition(payload)
	if position == nil then
		return
	end
	local color = extractColor(payload, "Color", extractColor(payload, "color", Color3.fromRGB(145, 138, 128)))
	local material = extractMaterial(payload, "Material", extractMaterial(payload, "material", Enum.Material.Concrete))
	local size = extractVector3(payload, "size") or Vector3.new(4, 4, 4)
	local anchor, scale, normal = createImpactEffects(payload, position, size, color, true)
	attachSound(anchor, "ChunkRupture", 0.75, rng:NextNumber(0.85, 1.05))
	startCameraShake(position, 0.18, 0.26 * scale)
	if type(payload.RemovedBoxes) == "table" then
		emitRemovedBoxes(payload)
		return
	end
	local count = if UserInputService.TouchEnabled then 4 else math.clamp(math.ceil(5 * scale), 4, 10)
	for _ = 1, count do
		local fragmentSize = Vector3.new(
			rng:NextNumber(0.35, 0.8),
			rng:NextNumber(0.35, 0.8),
			rng:NextNumber(0.35, 0.8)
		) * scale
		local frame = CFrame.new(position + normal * 0.12)
			* CFrame.Angles(rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi))
		emitFragment(frame, fragmentSize, color, material, "", position - normal)
	end
end

local function handleStructureCollapseWarning(payload: { [string]: unknown })
	local center = getImpactPosition(payload)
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
	local center = getImpactPosition(payload)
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

local lastSourceAudio: { [string]: number } = {}
local sourceAudioCount = 0

local MAX_SURFACE_MARKS = 24
local surfaceMarks: { Part } = {}
local surfaceMarkCursor = 0

local function spawnSurfaceHitMark(position: Vector3, color: Color3, material: Enum.Material)
	local camera = Workspace.CurrentCamera
	if camera ~= nil and (camera.CFrame.Position - position).Magnitude > MAX_SHAKE_DISTANCE then
		return
	end
	local mark: Part
	if #surfaceMarks < MAX_SURFACE_MARKS then
		mark = Instance.new("Part")
		mark.Name = "SurfaceHitMark"
		mark.Anchored = true
		mark.CanCollide = false
		mark.CanQuery = false
		mark.CanTouch = false
		mark.CastShadow = false
		mark.Size = Vector3.new(0.45, 0.45, 0.08)
		mark.Material = Enum.Material.Concrete
		mark.Color = Color3.fromRGB(40, 38, 36)
		mark.Transparency = 0.25
		mark.Parent = Workspace
		table.insert(surfaceMarks, mark)
	else
		surfaceMarkCursor = (surfaceMarkCursor % MAX_SURFACE_MARKS) + 1
		mark = surfaceMarks[surfaceMarkCursor]
	end
	mark.CFrame = CFrame.new(position)
	mark.Material = material
	local anchor = createAnchorPart(position, 0.6)
	emitDustBurst(anchor, color, 5, 0.15, 0.45, 2, 7, 0.15, 0.35)
end

local function onDestructionEvent(rawPayload: unknown)
	if typeof(rawPayload) ~= "table" then
		return
	end

	local payload = rawPayload :: { [string]: unknown }
	local eventType = extractString(payload, "eventType")
	local action = extractString(payload, "Action")

	if action == "SourceAudio" then
		local position = extractVector3(payload, "Position")
		local source = extractString(payload, "SourceType")
		if not position or (source ~= "VehicleImpact" and source ~= "Explosive") then
			return
		end
		local camera = Workspace.CurrentCamera
		if camera and (camera.CFrame.Position - position).Magnitude > MAX_SHAKE_DISTANCE then
			return
		end
		local key = source .. ":" .. tostring(math.floor(position.X / 8)) .. ":" .. tostring(math.floor(position.Z / 8))
		local stamp = os.clock()
		if stamp - (lastSourceAudio[key] or -math.huge) < 0.3 then
			return
		end
		if sourceAudioCount >= 128 then
			table.clear(lastSourceAudio)
			sourceAudioCount = 0
		end
		if lastSourceAudio[key] == nil then
			sourceAudioCount += 1
		end
		lastSourceAudio[key] = stamp
		local anchor = createAnchorPart(position, 2)
		attachSound(
			anchor,
			source,
			if source == "Explosive" then 0.9 else 0.7,
			if source == "Explosive" then 0.55 else 0.78
		)
	elseif action == "SurfaceHit" then
		local origin = extractVector3(payload, "Origin")
		if origin ~= nil then
			local color = extractColor(payload, "Color", Color3.fromRGB(165, 160, 152))
			local material = extractMaterial(payload, "Material", Enum.Material.Concrete)
			spawnSurfaceHitMark(origin, color, material)
		end
	elseif action == "Collapse" or eventType == "StructureCollapsed" then
		emitRemovedBoxes(payload)
		handleStructureCollapsed(payload)
	elseif action == "Carve" or eventType == "VoxelCarved" or action == "Break" or eventType == "ChunkDestroyed" then
		handleChunkDestroyed(payload)
	elseif action == "Hit" or eventType == "ChunkDamaged" then
		handleChunkDamaged(payload)
	elseif eventType == "StructureCollapseWarning" then
		handleStructureCollapseWarning(payload)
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

	trove:Add(RunService.Heartbeat:Connect(stepFragmentPool))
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
	table.clear(fragments)
	initialized = false
	started = false
end

return table.freeze(DestructionVFXController)
