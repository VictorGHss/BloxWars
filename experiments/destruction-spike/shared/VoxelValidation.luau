local Scene = table.clone(require(script.Parent.SpikeScene))
Scene.VoxelOnly = true
Scene.Supports = { "Pillar", "PillarWest" }
Scene.Targets = table.clone(Scene.Targets)
Scene.Targets.CutEast = Vector3.new(16, 4.5, 0)
Scene.Targets.CutWest = Vector3.new(-21, 4.5, 0)
Scene.CutMembers = { CutEast = "Pillar", CutWest = "PillarWest" }
Scene.Members = {}
for _, definition in require(script.Parent.SpikeScene).Members do
	local name, position, size, role = table.unpack(definition)
	if role == "Wall" then
		table.insert(Scene.Members, definition)
		table.insert(Scene.Members, { "Upper" .. name, position + Vector3.yAxis * 12, size, role })
	end
end
table.insert(Scene.Members, { "Pillar", Vector3.new(16, 5.5, 0), Vector3.new(4, 11, 4), "Pillar" })
table.insert(
	Scene.Members,
	{ "PillarWest", Vector3.new(-21, 5.5, 0), Vector3.new(4, 11, 4), "Pillar" }
)
table.insert(Scene.Members, { "Platform", Vector3.new(0, 11.5, 2), Vector3.new(48, 1, 10), "Slab" })
return Scene
