local Scene = {}

Scene.Anchor = Vector3.new(16, 7.25, 0)
Scene.Targets = {
	Wall = Vector3.new(-10, 2.65, -1),
	Window = Vector3.new(1, 4.5, -1),
	Pillar = Vector3.new(16, 1, -2),
	Anchor = Vector3.new(16, 7.25, -2),
}
Scene.Members = {
	{ "Wall", Vector3.new(-10, 5, 0), Vector3.new(16, 10, 2), "Wall" },
	{ "WindowLeft", Vector3.new(1, 5, 0), Vector3.new(4, 10, 2), "Wall" },
	{ "WindowRight", Vector3.new(11, 5, 0), Vector3.new(4, 10, 2), "Wall" },
	{ "Sill", Vector3.new(6, 1.5, 0), Vector3.new(6, 3, 2), "Wall" },
	{ "Lintel", Vector3.new(6, 8.5, 0), Vector3.new(6, 3, 2), "Wall" },
	{ "Pillar", Vector3.new(16, 4.5, 0), Vector3.new(4, 9, 4), "Pillar" },
	{ "Platform", Vector3.new(16, 9.5, 3), Vector3.new(8, 1, 10), "Slab" },
}

function Scene.Params(container)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { container }
	params.RespectCanCollide = true
	return params
end

function Scene.Probe(structure)
	local params = Scene.Params(structure)
	local function clearAt(point)
		local start = Vector3.new(point.X, point.Y, -6)
		return workspace:Raycast(start, Vector3.new(0, 0, 12), params) == nil
	end
	local anchor = Scene.Anchor
	local pillar = structure:FindFirstChild("Pillar")
	local anchorValid = pillar ~= nil
		and workspace:Raycast(
				anchor - Vector3.zAxis * 3,
				Vector3.zAxis * 1.55,
				Scene.Params(pillar)
			)
			~= nil
	local breach = workspace:Blockcast(
		CFrame.new(-10, 2.65, -6),
		Vector3.new(2.4, 5.2, 1.5),
		Vector3.new(0, 0, 12),
		params
	) == nil
	return {
		breach = breach,
		center = clearAt(Scene.Targets.Wall),
		edge = not clearAt(Vector3.new(-16, 6, 0)),
		window = clearAt(Vector3.new(6, 5, 0)),
		anchor = anchorValid,
	}
end

function Scene.Signature(structure)
	local parts = {}
	for _, part in structure:GetDescendants() do
		if part:IsA("BasePart") and part.CanCollide then
			local p, s = part.Position, part.Size
			table.insert(
				parts,
				string.format(
					"%s:%s:%.2f,%.2f,%.2f:%.2f,%.2f,%.2f",
					part.Parent.Name,
					part.ClassName,
					p.X,
					p.Y,
					p.Z,
					s.X,
					s.Y,
					s.Z
				)
			)
		end
	end
	table.sort(parts)
	return table.concat(parts, "|"), #parts
end

return Scene
