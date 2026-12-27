local ArchitectureFinish = {}

-- Clip every band to the owning collider's front face. The collider remains visible
-- and no decorative geometry crosses a missing voxel interval.
local function band(owner, x0, x1, y0, y1, color, template)
	local half = owner.Size * 0.5
	local center = owner.Position
	local left, right = math.max(center.X - half.X, x0), math.min(center.X + half.X, x1)
	local bottom, top = math.max(center.Y - half.Y, y0), math.min(center.Y + half.Y, y1)
	local width, height = right - left, top - bottom
	if width <= 0.025 or height <= 0.025 then
		return
	end

	local detail
	if template then
		detail = template:Clone()
		for _, child in detail:GetChildren() do
			if not child:IsA("SurfaceAppearance") then
				child:Destroy()
			end
		end
		detail.Size = Vector3.new(0.09, height, width)
		detail.CFrame = CFrame.new(
			(left + right) * 0.5,
			(bottom + top) * 0.5,
			center.Z + half.Z + 0.04
		) * CFrame.Angles(0, math.pi * 0.5, 0)
	else
		detail = Instance.new("Part")
		detail.Material = Enum.Material.SmoothPlastic
		detail.Size = Vector3.new(width, height, 0.035)
		detail.Position =
			Vector3.new((left + right) * 0.5, (bottom + top) * 0.5, center.Z + half.Z + 0.016)
	end
	detail.Name = "VoxelFinish"
	detail.Color = color
	detail.Anchored = false
	detail.Massless = true
	detail.CanCollide = false
	detail.CanTouch = false
	detail.CanQuery = false
	detail.CastShadow = false
	local weld = Instance.new("WeldConstraint")
	weld.Part0, weld.Part1 = owner, detail
	weld.Parent = detail
	detail.Parent = owner
end

function ArchitectureFinish.Create(kit)
	local set = kit and kit:FindFirstChild("BLDG_B")
	local brick = set and set:FindFirstChild("Bldg_B_Bot_15_Window_a_wall", true)
	local frame = set and set:FindFirstChild("Bldg_B_Bot_15_Window_a_trim", true)
	local cap = set and set:FindFirstChild("Bldg_Cap_30_b", true)
	local metal = if frame and frame:IsA("BasePart")
		then frame.Color
		else Color3.fromRGB(58, 65, 57)
	local clay = if brick and brick:IsA("BasePart")
		then brick.Color
		else Color3.fromRGB(125, 92, 70)
	local limestone = Color3.fromRGB(181, 171, 145)
	local profile = if cap and cap:IsA("MeshPart") then cap else nil

	local kinds = {
		Wall = "Wall",
		WindowLeft = "Window",
		WindowRight = "Window",
		Sill = "Window",
		Lintel = "Window",
		PillarWest = "Pillar",
		Platform_W = "Slab",
	}
	return function(name)
		local kind = kinds[name]
		if not kind then
			return nil
		end
		return function(owner, member)
			local center = member.OriginCFrame.Position
			local extents = member.Extents
			local left, right = center.X - extents.X * 0.5, center.X + extents.X * 0.5
			local floor, top = center.Y - extents.Y * 0.5, center.Y + extents.Y * 0.5
			if kind == "Wall" or kind == "Window" then
				owner.Material = Enum.Material.Brick
				owner.Color = clay
			elseif kind == "Pillar" then
				owner.Color = limestone
			else
				owner.Color = metal:Lerp(limestone, 0.55)
			end

			if
				math.abs(owner.Position.Z + owner.Size.Z * 0.5 - (center.Z + extents.Z * 0.5))
				> 0.005
			then
				return
			end
			if kind == "Wall" then
				band(owner, left, right, floor, floor + 0.72, limestone)
				band(owner, left, right, top - 0.62, top - 0.18, metal, profile)
				band(owner, left + 0.65, left + 0.88, floor + 0.72, top - 0.62, limestone)
				band(owner, right - 0.88, right - 0.65, floor + 0.72, top - 0.62, limestone)
			elseif kind == "Window" then
				-- Four strips stay on their own structural jamb, sill or lintel.
				band(owner, 1.48, 2, 0, 7.32, metal)
				band(owner, 9, 9.52, 0, 7.32, metal)
				band(owner, 2, 9, 0.18, 0.5, metal, profile)
				band(owner, 2, 9, 6.8, 7.32, metal, profile)
			elseif kind == "Pillar" then
				band(owner, left + 0.25, right - 0.25, floor + 0.15, floor + 0.64, metal, profile)
				band(owner, left + 0.25, right - 0.25, top - 0.62, top - 0.12, metal, profile)
				band(owner, left + 0.28, left + 0.48, floor + 0.64, top - 0.62, metal)
			else
				band(owner, left, right, floor + 0.12, top - 0.12, metal, profile)
			end
		end
	end
end

return ArchitectureFinish
