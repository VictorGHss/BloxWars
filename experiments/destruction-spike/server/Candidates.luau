local Rubble = require(script.Parent.Rubble)
local VoxelMember = require(script.Parent.VoxelMember)

local Candidates = {}
local RADIUS = 3.2
local DAMAGE = 55
local MATERIAL = Enum.Material.Concrete

local function box(parent, position, size, color)
	local part = Instance.new("Part")
	part.Name = "Surface"
	part.Anchored = true
	part.Size = size
	part.Position = position
	part.Color = color
	part.Material = MATERIAL
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

function Candidates.Reset()
	Rubble.ResetSpike()
end

function Candidates.DebrisCount()
	return Rubble.SpikeDebrisCount()
end

function Candidates.Create(mode, parent, definition, color)
	if mode == "C" then
		local apply, member = VoxelMember.Create(parent, definition, color)
		return function(point)
			local result = apply(point, RADIUS, DAMAGE)
			return string.format("dano=%d remoção=%d", result.DamagedCells, result.RemovedCells)
		end,
			member
	end
	local name, position, size = table.unpack(definition)
	local surface = Instance.new("Folder")
	surface.Name = name
	surface.Parent = parent

	if mode == "A" then
		local source = box(surface, position, size, color)
		Rubble.Register(source, {
			ChunkSize = 1.9,
			ChipRadius = RADIUS,
			ChipPerHit = 4,
			ChipPower = 0,
			Crack = false,
			CollapseAt = 0,
			Lifetime = 1.5,
			Fade = 0,
			SpikeParent = surface,
		})
		return function(point)
			local nearest, distance = nil, math.huge
			for _, part in surface:GetChildren() do
				local delta = (part.Position - point).Magnitude
				if delta < distance then
					nearest, distance = part, delta
				end
			end
			if nearest then
				return Rubble.HitSpike(nearest, point, DAMAGE, Vector3.zAxis)
			end
			return "sem superfície"
		end
	end

	if mode == "B" then
		local nx, ny, nz = math.ceil(size.X / 4), math.ceil(size.Y / 2.5), math.ceil(size.Z / 2)
		local cell = size / Vector3.new(nx, ny, nz)
		local health = {}
		for x = 1, nx do
			for y = 1, ny do
				for z = 1, nz do
					local center = position
						- size * 0.5
						+ cell * Vector3.new(x - 0.5, y - 0.5, z - 0.5)
					health[box(surface, center, cell, color)] = 100
				end
			end
		end
		return function(point)
			local damaged, removed = 0, 0
			for part, hp in health do
				if (part.Position - point).Magnitude <= RADIUS then
					damaged += 1
					hp -= DAMAGE
					if hp <= 0 then
						health[part] = nil
						part:Destroy()
						removed += 1
					else
						health[part] = hp
						part.Color = color:Lerp(Color3.new(), 0.16)
					end
				end
			end
			return string.format("dano=%d remoção=%d", damaged, removed)
		end
	end
end

return Candidates
