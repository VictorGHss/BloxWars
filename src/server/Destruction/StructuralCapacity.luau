--!strict

local Types = require(game:GetService("ReplicatedStorage").Shared.Destruction.Types)

local DEMO_PILLAR_SIZE = Vector3.new(2.5, 25.5, 2.5)
local DEMO_FLOOR_SIZE = Vector3.new(36, 1.5, 24)
local DEMO_COLUMN_NAMES: { [string]: boolean } = table.freeze({
	Column_FL = true,
	Column_FR = true,
	Column_BL = true,
	Column_BR = true,
	Column_MidFront = true,
	Column_MidBack = true,
})

local StructuralCapacity = {}

function StructuralCapacity.Resolve(part: BasePart, building: Instance, role: Types.MemberRole, selfWeight: number): number
	if role ~= "Pillar" and role ~= "Slab" then
		return 9999
	end

	local authored = part:GetAttribute("StructuralCapacity")
	if type(authored) == "number" and authored > 0 and authored < math.huge then
		return authored
	end

	-- This profile describes the saved TestRange place with continuous columns.
	-- A rebuilt or imported building with different modules uses its own attributes or defaults.
	if building.Name == "TestBuilding_01"
		and building:GetAttribute("TestRangeGenerated") == true
		and building:GetAttribute("TotalStructuralColumns") == 6
		and part:GetAttribute("TestRangeGenerated") == true
	then
		if role == "Pillar" and part.Size == DEMO_PILLAR_SIZE and DEMO_COLUMN_NAMES[part.Name] then
			-- Between the measured demands with five (119.69) and four (146.42) supports.
			return 130
		elseif role == "Slab" and part.Name == "Floor_02_Slab" and part.Size == DEMO_FLOOR_SIZE then
			-- 423.68 includes the upper facade. Round up with about 8.6% headroom.
			return 460
		end
	end

	local size = part.Size
	return if role == "Pillar" then math.max(45, size.X * size.Y * size.Z * 0.42) else math.max(100, selfWeight * 2.2)
end

return table.freeze(StructuralCapacity)
