--!strict

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local VehiclesConfig = require(Config:WaitForChild("VehiclesConfig"))

type VehicleConfig = VehiclesConfig.VehicleConfig
type VehicleSeatConfig = VehiclesConfig.VehicleSeatConfig
type VehicleSeatRole = VehiclesConfig.VehicleSeatRole

export type SpawnPointSpec = {
	ConfigId: string,
	CFrame: CFrame,
	TeamName: string?,
}

type HullSpec = {
	Size: Vector3,
	Color: Color3,
	Material: Enum.Material,
	HasTurret: boolean,
	HasRotor: boolean,
	HasWings: boolean,
	HasWheels: boolean,
	HasTreads: boolean,
}

local HULL_SPECS: { [string]: HullSpec } = {
	Moto = {
		Size = Vector3.new(2.2, 2.0, 6.2),
		Color = Color3.fromRGB(64, 72, 62),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = true,
		HasTreads = false,
	},
	Quadriciclo = {
		Size = Vector3.new(4.2, 2.1, 6.6),
		Color = Color3.fromRGB(82, 88, 70),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = true,
		HasTreads = false,
	},
	Caminhonete = {
		Size = Vector3.new(7.0, 3.0, 14.0),
		Color = Color3.fromRGB(98, 92, 74),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = true,
		HasTreads = false,
	},
	Transporte6 = {
		Size = Vector3.new(7.6, 3.6, 16.0),
		Color = Color3.fromRGB(72, 82, 66),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = true,
		HasTreads = false,
	},
	MBT = {
		Size = Vector3.new(11.0, 4.2, 18.0),
		Color = Color3.fromRGB(70, 78, 60),
		Material = Enum.Material.Metal,
		HasTurret = true,
		HasRotor = false,
		HasWings = false,
		HasWheels = false,
		HasTreads = true,
	},
	AA = {
		Size = Vector3.new(9.6, 4.0, 15.5),
		Color = Color3.fromRGB(84, 88, 78),
		Material = Enum.Material.Metal,
		HasTurret = true,
		HasRotor = false,
		HasWings = false,
		HasWheels = false,
		HasTreads = true,
	},
	HeliTransporte = {
		Size = Vector3.new(8.2, 5.2, 20.0),
		Color = Color3.fromRGB(58, 66, 60),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = true,
		HasWings = false,
		HasWheels = false,
		HasTreads = false,
	},
	Jato = {
		Size = Vector3.new(6.8, 3.0, 22.0),
		Color = Color3.fromRGB(96, 102, 110),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = true,
		HasWheels = false,
		HasTreads = false,
	},
	Jetski = {
		Size = Vector3.new(3.6, 1.8, 8.2),
		Color = Color3.fromRGB(52, 92, 128),
		Material = Enum.Material.SmoothPlastic,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = false,
		HasTreads = false,
	},
	Barco = {
		Size = Vector3.new(8.0, 2.6, 18.5),
		Color = Color3.fromRGB(62, 74, 86),
		Material = Enum.Material.Metal,
		HasTurret = false,
		HasRotor = false,
		HasWings = false,
		HasWheels = false,
		HasTreads = false,
	},
}

local function weldPart(chassis: BasePart, part: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = chassis
	weld.Part1 = part
	weld.Parent = part
end

local function makeVisualPart(
	parent: Model,
	chassis: BasePart,
	name: string,
	size: Vector3,
	offset: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean
): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.Anchored = false
	part.CanCollide = canCollide
	part.Massless = true
	part.CFrame = chassis.CFrame * offset
	part.Parent = parent
	weldPart(chassis, part)
	return part
end

local function makeDetachedPart(
	parent: Model,
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	canCollide: boolean
): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.Anchored = false
	part.CanCollide = canCollide
	part.Massless = true
	part.CFrame = cframe
	part.Parent = parent
	return part
end

local function createMuzzleAttachment(parentPart: BasePart, localOffset: Vector3): Attachment
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "MuzzleTip"
	muzzle.Position = localOffset
	muzzle.Parent = parentPart
	return muzzle
end

local function getSeatOffset(configId: string, role: VehicleSeatRole, hullSize: Vector3): CFrame
	local halfX = hullSize.X * 0.5
	local topY = hullSize.Y * 0.5 + 0.6

	if configId == "Moto" or configId == "Quadriciclo" or configId == "Jetski" then
		if role == "Driver" then
			return CFrame.new(0, topY, -0.5)
		end
		return CFrame.new(0, topY, 1.8)
	end

	if configId == "HeliTransporte" then
		if role == "PilotSeat" then
			return CFrame.new(0, 0.2, -5.8)
		elseif role == "GunnerLeft" then
			return CFrame.new(-(halfX - 0.8), 0.2, -0.8) * CFrame.Angles(0, math.rad(90), 0)
		elseif role == "GunnerRight" then
			return CFrame.new(halfX - 0.8, 0.2, -0.8) * CFrame.Angles(0, math.rad(-90), 0)
		elseif role == "RearLeft" then
			return CFrame.new(-1.8, 0.2, 3.2)
		end
		return CFrame.new(1.8, 0.2, 3.2)
	end

	if role == "PilotSeat" then
		return CFrame.new(0, topY - 0.2, -2.5)
	elseif role == "Driver" then
		return CFrame.new(if configId == "MBT" or configId == "AA" then 0 else -1.8, topY, -2.4)
	elseif role == "FrontPassenger" then
		return CFrame.new(1.8, topY, -2.4)
	elseif role == "RearLeft" then
		return CFrame.new(-1.8, topY, 2.8)
	elseif role == "RearRight" then
		return CFrame.new(1.8, topY, 2.8)
	elseif role == "SideHangLeft" then
		return CFrame.new(-(halfX + 1.0), topY - 0.6, 1.6) * CFrame.Angles(0, math.rad(90), 0)
	elseif role == "SideHangRight" then
		return CFrame.new(halfX + 1.0, topY - 0.6, 1.6) * CFrame.Angles(0, math.rad(-90), 0)
	elseif role == "GunnerLeft" then
		return CFrame.new(-halfX, topY, 0.5)
	end
	return CFrame.new(halfX, topY, 0.5)
end

local function createSeat(
	model: Model,
	chassis: BasePart,
	configId: string,
	seatConfig: VehicleSeatConfig,
	hullSize: Vector3
): Seat
	local seat = Instance.new("Seat")
	seat.Name = seatConfig.Role
	seat.Size = Vector3.new(1.8, 0.6, 1.8)
	seat.Color = Color3.fromRGB(32, 36, 42)
	seat.Material = Enum.Material.Fabric
	seat.Anchored = false
	seat.CanCollide = false
	seat.Massless = true
	seat.Disabled = true
	seat.Transparency = 0.25
	seat.CFrame = chassis.CFrame * getSeatOffset(configId, seatConfig.Role, hullSize)
	seat:SetAttribute("SeatRole", seatConfig.Role)
	seat:SetAttribute("AllowsPrimaryWeapon", seatConfig.AllowsPrimaryWeapon)
	seat:SetAttribute("FreeLook360", seatConfig.FreeLook360)
	if seatConfig.MountedWeaponId ~= nil then
		seat:SetAttribute("MountedWeaponId", seatConfig.MountedWeaponId)
	end
	seat.Parent = model
	weldPart(chassis, seat)
	return seat
end

local VehicleModelsBuilder = {}

function VehicleModelsBuilder.BuildVehicle(configId: string, spawnCFrame: CFrame, vehicleId: string): Model
	local config: VehicleConfig? = VehiclesConfig.Get(configId)
	if config == nil then
		error(string.format("[VehicleModelsBuilder] Veículo desconhecido: %s", configId))
	end

	local spec = HULL_SPECS[configId] or HULL_SPECS["Quadriciclo"]
	local model = Instance.new("Model")
	model.Name = string.format("%s_%s", configId, vehicleId)

	local chassis = Instance.new("Part")
	chassis.Name = "ChassisRoot"
	chassis.Size = spec.Size
	chassis.Color = spec.Color
	chassis.Material = spec.Material
	chassis.Anchored = false
	chassis.CanCollide = true
	-- Baixa fricção para o LinearVelocity vencer rampas/paredes sem engasgar
	chassis.CustomPhysicalProperties =
		PhysicalProperties.new(if configId == "MBT" or configId == "AA" then 3.2 else 1.4, 0.12, 0.05, 1.0, 1.0)
	chassis.CFrame = spawnCFrame + Vector3.new(0, spec.Size.Y * 0.5 + 2.0, 0)
	chassis.Parent = model
	model.PrimaryPart = chassis

	-- Frente visual (farol / nariz) indicando a direção LookVector
	makeVisualPart(
		model,
		chassis,
		"FrontIndicator",
		Vector3.new(spec.Size.X * 0.6, 0.5, 0.6),
		CFrame.new(0, spec.Size.Y * 0.15, -(spec.Size.Z * 0.5 + 0.15)),
		Color3.fromRGB(220, 210, 150),
		Enum.Material.Neon,
		false
	)

	if spec.HasWheels then
		local wheelRadius = if configId == "Moto" then 1.3 else 1.6
		local zOffset = spec.Size.Z * 0.34
		if configId == "Moto" then
			makeVisualPart(
				model,
				chassis,
				"WheelFront",
				Vector3.new(0.8, wheelRadius, wheelRadius),
				CFrame.new(0, -spec.Size.Y * 0.45, -zOffset),
				Color3.fromRGB(24, 26, 28),
				Enum.Material.Rubber,
				false
			)
			makeVisualPart(
				model,
				chassis,
				"WheelRear",
				Vector3.new(0.9, wheelRadius, wheelRadius),
				CFrame.new(0, -spec.Size.Y * 0.45, zOffset),
				Color3.fromRGB(24, 26, 28),
				Enum.Material.Rubber,
				false
			)
		else
			local xOffset = spec.Size.X * 0.52
			for _, side in ipairs({ -1, 1 }) do
				for _, endSign in ipairs({ -1, 1 }) do
					makeVisualPart(
						model,
						chassis,
						"Wheel",
						Vector3.new(1.0, wheelRadius, wheelRadius),
						CFrame.new(side * xOffset, -spec.Size.Y * 0.42, endSign * zOffset),
						Color3.fromRGB(24, 26, 28),
						Enum.Material.Rubber,
						false
					)
				end
			end
		end
	end

	if spec.HasTreads then
		local xOffset = spec.Size.X * 0.52
		for _, side in ipairs({ -1, 1 }) do
			makeVisualPart(
				model,
				chassis,
				"Tread",
				Vector3.new(1.8, 2.2, spec.Size.Z * 0.96),
				CFrame.new(side * xOffset, -spec.Size.Y * 0.25, 0),
				Color3.fromRGB(28, 30, 32),
				Enum.Material.Slate,
				false
			)
		end
	end

	if spec.HasTurret then
		local turretSize = Vector3.new(spec.Size.X * 0.62, 2.6, spec.Size.Z * 0.42)
		local turretBaseOffset = CFrame.new(0, spec.Size.Y * 0.5 + 1.3, -0.5)
		local turret = makeDetachedPart(
			model,
			"Turret",
			turretSize,
			chassis.CFrame * turretBaseOffset,
			Color3.fromRGB(58, 66, 52),
			Enum.Material.Metal,
			false
		)
		turret:SetAttribute("IsTurret", true)

		local yawMotor = Instance.new("Motor6D")
		yawMotor.Name = "TurretYawMotor"
		yawMotor.Part0 = chassis
		yawMotor.Part1 = turret
		yawMotor.C0 = turretBaseOffset
		yawMotor.C1 = CFrame.identity
		yawMotor.Parent = turret
		yawMotor:SetAttribute("BaseC0", turretBaseOffset)

		local barrelLength = if configId == "MBT" then 11.5 else 7.8
		local barrelPivotOffset = CFrame.new(0, 0.1, -(turretSize.Z * 0.45))
		local barrelC1 = CFrame.new(0, 0, barrelLength * 0.5)
		local barrel = makeDetachedPart(
			model,
			"CannonBarrel",
			Vector3.new(0.85, 0.85, barrelLength),
			turret.CFrame * barrelPivotOffset * barrelC1:Inverse(),
			Color3.fromRGB(40, 44, 42),
			Enum.Material.Metal,
			false
		)
		barrel:SetAttribute("IsCannon", true)

		local pitchMotor = Instance.new("Motor6D")
		pitchMotor.Name = "BarrelPitchMotor"
		pitchMotor.Part0 = turret
		pitchMotor.Part1 = barrel
		pitchMotor.C0 = barrelPivotOffset
		pitchMotor.C1 = barrelC1
		pitchMotor.Parent = barrel
		pitchMotor:SetAttribute("BaseC0", barrelPivotOffset)

		-- MuzzleTip posicionado FORA da ponta do cano para nunca acertar o próprio tanque
		createMuzzleAttachment(barrel, Vector3.new(0, 0, -(barrelLength * 0.5 + 1.4)))
	elseif configId == "Caminhonete" or configId == "HeliTransporte" or configId == "Jato" or configId == "Barco" then
		createMuzzleAttachment(chassis, Vector3.new(0, spec.Size.Y * 0.3, -(spec.Size.Z * 0.5 + 2.5)))
	end

	if spec.HasRotor then
		makeVisualPart(
			model,
			chassis,
			"TailBoom",
			Vector3.new(1.8, 1.8, 13.0),
			CFrame.new(0, 0.8, spec.Size.Z * 0.5 + 5.5),
			spec.Color,
			Enum.Material.Metal,
			false
		)
		makeVisualPart(
			model,
			chassis,
			"MainRotor",
			Vector3.new(26.0, 0.25, 1.2),
			CFrame.new(0, spec.Size.Y * 0.5 + 1.4, -0.5),
			Color3.fromRGB(24, 26, 28),
			Enum.Material.Metal,
			false
		)
	end

	if spec.HasWings then
		makeVisualPart(
			model,
			chassis,
			"MainWing",
			Vector3.new(26.0, 0.45, 5.2),
			CFrame.new(0, 0.0, 1.5),
			Color3.fromRGB(80, 86, 94),
			Enum.Material.Metal,
			false
		)
		makeVisualPart(
			model,
			chassis,
			"TailFin",
			Vector3.new(0.5, 4.6, 4.0),
			CFrame.new(0, 2.4, spec.Size.Z * 0.42),
			Color3.fromRGB(70, 76, 84),
			Enum.Material.Metal,
			false
		)
	end

	if configId == "Transporte6" then
		for _, side in ipairs({ -1, 1 }) do
			makeVisualPart(
				model,
				chassis,
				if side == -1 then "RunningBoardLeft" else "RunningBoardRight",
				Vector3.new(1.2, 0.35, 6.0),
				CFrame.new(side * (spec.Size.X * 0.5 + 0.55), -spec.Size.Y * 0.32, 1.5),
				Color3.fromRGB(42, 46, 50),
				Enum.Material.DiamondPlate,
				true
			)
		end
	end

	for _, seatConfig in ipairs(config.Seats) do
		createSeat(model, chassis, configId, seatConfig, spec.Size)
	end

	-- Garantia extra: nenhuma peça do veículo nasce ancorada
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
		end
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "VehicleEnterPrompt"
	prompt.ActionText = string.format("Entrar - %s [E]", config.Id)
	prompt.ObjectText = config.DisplayName
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.MaxActivationDistance = 14
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.Parent = chassis

	model:SetAttribute("VehicleId", vehicleId)
	model:SetAttribute("VehicleConfigId", configId)
	model:SetAttribute("ChassisType", config.ChassisType)
	model:SetAttribute("MaxHealth", config.MaxHealth)
	model:SetAttribute("Health", config.MaxHealth)
	model:SetAttribute("MobilityHitUntil", 0)
	model:SetAttribute("EMPDisabledUntil", 0)
	model:SetAttribute("EMPMobilitySlowUntil", 0)
	model:SetAttribute("LaserDesignatedUntil", 0)

	return model
end

function VehicleModelsBuilder.CollectSpawnPoints(spawnsFolder: Instance?): { SpawnPointSpec }
	local specs: { SpawnPointSpec } = {}

	if spawnsFolder ~= nil then
		for _, child in ipairs(spawnsFolder:GetChildren()) do
			if child:IsA("BasePart") then
				local attrType = child:GetAttribute("VehicleType")
				local teamAttr = child:GetAttribute("Team")
				local teamName = if type(teamAttr) == "string" then teamAttr else nil

				if type(attrType) == "string" and VehiclesConfig.Get(attrType) ~= nil then
					table.insert(specs, {
						ConfigId = attrType,
						CFrame = child.CFrame,
						TeamName = teamName,
					})
				elseif VehiclesConfig.Get(child.Name) ~= nil then
					table.insert(specs, {
						ConfigId = child.Name,
						CFrame = child.CFrame,
						TeamName = teamName,
					})
				else
					local baseCF = child.CFrame
					table.insert(
						specs,
						{ ConfigId = "Moto", CFrame = baseCF * CFrame.new(-22, 0, 0), TeamName = teamName }
					)
					table.insert(
						specs,
						{ ConfigId = "Transporte6", CFrame = baseCF * CFrame.new(-2, 0, 0), TeamName = teamName }
					)
					table.insert(
						specs,
						{ ConfigId = "MBT", CFrame = baseCF * CFrame.new(22, 0, 0), TeamName = teamName }
					)
					table.insert(
						specs,
						{ ConfigId = "HeliTransporte", CFrame = baseCF * CFrame.new(48, 0, 0), TeamName = teamName }
					)
				end
			end
		end
	end

	-- Fallback se VehicleSpawns estiver vazio
	if #specs == 0 then
		table.insert(specs, { ConfigId = "Moto", CFrame = CFrame.new(-20, 4, 24), TeamName = nil })
		table.insert(specs, { ConfigId = "MBT", CFrame = CFrame.new(12, 4, 24), TeamName = nil })
		table.insert(specs, { ConfigId = "HeliTransporte", CFrame = CFrame.new(42, 4, 24), TeamName = nil })
	end

	return specs
end

return table.freeze(VehicleModelsBuilder)
