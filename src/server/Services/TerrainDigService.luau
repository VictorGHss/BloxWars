--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Config"):WaitForChild("Constants"))
local Remotes = require(Shared:WaitForChild("Net"):WaitForChild("Remotes"))

type TroveLike = {
	Connect: (self: TroveLike, signal: RBXScriptSignal, callback: (...unknown) -> ()) -> RBXScriptConnection,
	Add: <T>(self: TroveLike, object: T, cleanupMethod: string?) -> T,
	Destroy: (self: TroveLike) -> (),
}

type DigBroadcastPayload = {
	eventType: string,
	position: Vector3,
	radius: number,
	material: Enum.Material,
}

local DIG_COOLDOWN_SECONDS = 0.8
local MAX_DIG_REACH_STUDS = 12
local DIG_RADIUS_STUDS = 4
local VOXEL_RESOLUTION = 4
local MIN_OCCUPANCY_THRESHOLD = 0.05
local SURFACE_RAYCAST_ORIGIN_OFFSET_Y = 64
local SURFACE_RAYCAST_DISTANCE = 256
local MIN_DEPTH_BUFFER_STUDS = 0.5

local function createFallbackTrove(): TroveLike
	local connections: { RBXScriptConnection } = {}
	local cleanups: { () -> () } = {}

	local trove = {} :: TroveLike

	function trove:Connect(signal: RBXScriptSignal, callback: (...unknown) -> ()): RBXScriptConnection
		local conn = signal:Connect(callback)
		table.insert(connections, conn)
		return conn
	end

	function trove:Add<T>(object: T, cleanupMethod: string?): T
		if type(object) == "function" then
			table.insert(cleanups, object :: () -> ())
		elseif typeof(object) == "RBXScriptConnection" then
			table.insert(connections, object :: RBXScriptConnection)
		elseif typeof(object) == "Instance" then
			table.insert(cleanups, function()
				(object :: Instance):Destroy()
			end)
		elseif type(object) == "table" then
			local methodName = cleanupMethod or "Destroy"
			local objTable = object :: { [string]: unknown }
			local candidate = objTable[methodName]
			if type(candidate) == "function" then
				local methodFn = candidate :: (unknown) -> ()
				table.insert(cleanups, function()
					methodFn(object)
				end)
			end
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
			local cleanup = cleanups[index]
			cleanup()
		end
		table.clear(cleanups)
	end

	return trove
end

local function resolveTroveConstructor(): () -> TroveLike
	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages ~= nil then
		local troveModule = packages:FindFirstChild("Trove")
		if troveModule ~= nil and troveModule:IsA("ModuleScript") then
			local ok, result = pcall(require, troveModule)
			if ok and type(result) == "table" then
				local newFn = (result :: { [string]: unknown }).new
				if type(newFn) == "function" then
					return newFn :: () -> TroveLike
				end
			end
		end
	end
	return createFallbackTrove
end

local newTrove = resolveTroveConstructor()

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) < math.huge
end

local function isFiniteVector3(vec: Vector3): boolean
	return isFiniteNumber(vec.X) and isFiniteNumber(vec.Y) and isFiniteNumber(vec.Z)
end

local function extractTargetPosition(rawPayload: unknown): Vector3?
	if typeof(rawPayload) ~= "table" then
		return nil
	end

	local payloadMap = rawPayload :: { [string]: unknown }
	local targetPos = payloadMap.targetPos
	if typeof(targetPos) ~= "Vector3" then
		return nil
	end

	local position = targetPos :: Vector3
	if not isFiniteVector3(position) then
		return nil
	end

	return position
end

local function getAliveRootPart(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil
	end

	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if rootPart == nil or not rootPart:IsA("BasePart") then
		return nil
	end

	return rootPart
end

local function getMaxDigDepth(terrain: Terrain): number
	local attrValue = terrain:GetAttribute(Constants.ATTRIBUTES.MaxDigDepth)
	if type(attrValue) == "number" and isFiniteNumber(attrValue) and attrValue > 0 then
		return attrValue
	end
	return Constants.MAX_DIG_DEPTH
end

local TerrainDigService = {}

local serviceTrove: TroveLike? = nil
local digRemoteEvent: RemoteEvent? = nil
local isInitialized = false
local isStarted = false

local lastDigTimeByUserId: { [number]: number } = {}
local surfaceBaselineByCell: { [string]: number } = {}

local function getOrCacheSurfaceBaselineY(terrain: Terrain, targetPos: Vector3): number
	local cellX = math.floor(targetPos.X / VOXEL_RESOLUTION)
	local cellZ = math.floor(targetPos.Z / VOXEL_RESOLUTION)
	local cellKey = string.format("%d:%d", cellX, cellZ)

	local cachedBaseline = surfaceBaselineByCell[cellKey]
	if cachedBaseline ~= nil then
		return cachedBaseline
	end

	local cellCenterX = (cellX + 0.5) * VOXEL_RESOLUTION
	local cellCenterZ = (cellZ + 0.5) * VOXEL_RESOLUTION
	local origin = Vector3.new(cellCenterX, targetPos.Y + SURFACE_RAYCAST_ORIGIN_OFFSET_Y, cellCenterZ)
	local direction = Vector3.new(0, -SURFACE_RAYCAST_DISTANCE, 0)

	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Include
	raycastParams.FilterDescendantsInstances = { terrain }

	local result = Workspace:Raycast(origin, direction, raycastParams)
	local baselineY = if result ~= nil then result.Position.Y else targetPos.Y

	surfaceBaselineByCell[cellKey] = baselineY
	return baselineY
end

local function validateAndFindPrimaryMaterial(terrain: Terrain, center: Vector3): Enum.Material?
	local halfExtent = Vector3.new(DIG_RADIUS_STUDS, DIG_RADIUS_STUDS, DIG_RADIUS_STUDS)
	local region = Region3.new(center - halfExtent, center + halfExtent):ExpandToGrid(VOXEL_RESOLUTION)

	local materials, occupancies = terrain:ReadVoxels(region, VOXEL_RESOLUTION)
	local size = materials.Size

	local diggableCount = 0
	local primaryMaterial: Enum.Material? = nil
	local highestMaterialCount = 0
	local materialCounts: { [Enum.Material]: number } = {}

	for x = 1, size.X do
		for y = 1, size.Y do
			for z = 1, size.Z do
				local occupancy = occupancies[x][y][z]
				if occupancy > MIN_OCCUPANCY_THRESHOLD then
					local mat = materials[x][y][z]
					if Constants.BLOCKED_TERRAIN_MATERIALS[mat] == true then
						return nil
					end
					if Constants.DIGGABLE_TERRAIN_MATERIALS[mat] ~= true then
						return nil
					end

					diggableCount += 1
					local nextCount = (materialCounts[mat] or 0) + 1
					materialCounts[mat] = nextCount
					if nextCount > highestMaterialCount then
						highestMaterialCount = nextCount
						primaryMaterial = mat
					end
				end
			end
		end
	end

	if diggableCount == 0 then
		return nil
	end

	return primaryMaterial
end

local function handleDigRequest(player: Player, rawPayload: unknown)
	local targetPos = extractTargetPosition(rawPayload)
	if targetPos == nil then
		return
	end

	local now = os.clock()
	local userId = player.UserId
	local lastDigTime = lastDigTimeByUserId[userId]
	if lastDigTime ~= nil and (now - lastDigTime) < DIG_COOLDOWN_SECONDS then
		return
	end

	local rootPart = getAliveRootPart(player)
	if rootPart == nil then
		return
	end

	if (targetPos - rootPart.Position).Magnitude > MAX_DIG_REACH_STUDS then
		return
	end

	local terrain = Workspace.Terrain
	local maxDigDepth = getMaxDigDepth(terrain)
	local baselineY = getOrCacheSurfaceBaselineY(terrain, targetPos)
	local minAllowedY = baselineY - maxDigDepth

	if targetPos.Y <= minAllowedY + MIN_DEPTH_BUFFER_STUDS then
		return
	end

	local clampedCenterY = math.max(targetPos.Y, minAllowedY + DIG_RADIUS_STUDS * 0.5)
	local clampedCenter = Vector3.new(targetPos.X, clampedCenterY, targetPos.Z)

	local primaryMaterial = validateAndFindPrimaryMaterial(terrain, clampedCenter)
	if primaryMaterial == nil then
		return
	end

	lastDigTimeByUserId[userId] = now
	terrain:FillBall(clampedCenter, DIG_RADIUS_STUDS, Enum.Material.Air)

	local remote = digRemoteEvent
	if remote ~= nil then
		local broadcast: DigBroadcastPayload = {
			eventType = "TerrainDug",
			position = clampedCenter,
			radius = DIG_RADIUS_STUDS,
			material = primaryMaterial,
		}
		remote:FireAllClients(broadcast)
	end
end

function TerrainDigService.Init()
	if isInitialized then
		return
	end

	serviceTrove = newTrove()
	digRemoteEvent = Remotes.GetRemoteEvent("Terrain_DigRequest")
	isInitialized = true
end

function TerrainDigService.Start()
	if isStarted then
		return
	end

	if not isInitialized then
		TerrainDigService.Init()
	end

	local trove = serviceTrove
	local remote = digRemoteEvent
	if trove == nil or remote == nil then
		error("[TerrainDigService] Serviço não inicializado corretamente.")
	end

	isStarted = true

	trove:Connect(remote.OnServerEvent, function(playerObj: unknown, rawPayload: unknown)
		handleDigRequest(playerObj :: Player, rawPayload)
	end)

	trove:Connect(Players.PlayerRemoving, function(playerObj: unknown)
		local player = playerObj :: Player
		lastDigTimeByUserId[player.UserId] = nil
	end)
end

function TerrainDigService.Shutdown()
	local trove = serviceTrove
	if trove ~= nil then
		serviceTrove = nil
		trove:Destroy()
	end

	digRemoteEvent = nil
	table.clear(lastDigTimeByUserId)
	table.clear(surfaceBaselineByCell)
	isStarted = false
	isInitialized = false
end

return table.freeze(TerrainDigService)
