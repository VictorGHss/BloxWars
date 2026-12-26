--!strict

export type Box = { CFrame: CFrame, Size: Vector3 }
export type Result = { KeptBoxes: { Box }, RemovedBoxes: { Box } }

type Node = { Box: Box, Depth: number }
type Classifier = (Box) -> (number, boolean)

local MAX_DEPTH = 24
local HARD_OUTPUT_LIMIT = 512
local EPSILON = 1e-6

local Carver = {}

local function finitePositive(value: number): boolean
	return value > 0 and value < math.huge
end

local function validSize(size: Vector3): boolean
	return finitePositive(size.X) and finitePositive(size.Y) and finitePositive(size.Z)
end

local function halfProjection(frame: CFrame, half: Vector3, axis: Vector3): number
	return math.abs(frame.RightVector:Dot(axis)) * half.X
		+ math.abs(frame.UpVector:Dot(axis)) * half.Y
		+ math.abs(frame.LookVector:Dot(axis)) * half.Z
end

local function boxContainsPoint(frame: CFrame, half: Vector3, point: Vector3): boolean
	local p = frame:PointToObjectSpace(point)
	return math.abs(p.X) <= half.X and math.abs(p.Y) <= half.Y and math.abs(p.Z) <= half.Z
end

local function split(box: Box, minimum: number): (Box?, Box?)
	local size = box.Size
	local axis: Vector3
	if size.X >= size.Y and size.X >= size.Z then
		axis = Vector3.xAxis
	elseif size.Y >= size.Z then
		axis = Vector3.yAxis
	else
		axis = Vector3.zAxis
	end
	local length = size:Dot(axis)
	if length <= minimum + EPSILON then
		return nil, nil
	end
	local childSize = size - axis * (length * 0.5)
	local offset = axis * (length * 0.25)
	return { CFrame = box.CFrame * CFrame.new(-offset), Size = childSize }, {
		CFrame = box.CFrame * CFrame.new(offset),
		Size = childSize,
	}
end

local function carve(frame: CFrame, size: Vector3, minimum: number, limit: number, classify: Classifier): Result
	local original: Box = { CFrame = frame, Size = size }
	local result: Result = { KeptBoxes = {}, RemovedBoxes = {} }
	if not validSize(size) or not finitePositive(minimum) or not finitePositive(limit) then
		table.insert(result.KeptBoxes, original)
		return result
	end
	local budget = math.clamp(math.floor(limit), 1, HARD_OUTPUT_LIMIT)
	local queue: { Node } = { { Box = original, Depth = 0 } }
	local head = 1
	local emitted = 0
	while head <= #queue do
		local node = queue[head]
		head += 1
		local relation, centerInside = classify(node.Box)
		if relation == -1 then
			table.insert(result.KeptBoxes, node.Box)
			emitted += 1
		elseif relation == 1 then
			table.insert(result.RemovedBoxes, node.Box)
			emitted += 1
		else
			local a, b = split(node.Box, minimum)
			-- Reserve one output for each pending node. Unresolved nodes stay solid
			-- when the budget is exhausted, so the cap never creates extra holes.
			if a and b and node.Depth < MAX_DEPTH and emitted + (#queue - head + 1) + 2 <= budget then
				table.insert(queue, { Box = a, Depth = node.Depth + 1 })
				table.insert(queue, { Box = b, Depth = node.Depth + 1 })
			else
				if not a and centerInside then
					table.insert(result.RemovedBoxes, node.Box)
				else
					table.insert(result.KeptBoxes, node.Box)
				end
				emitted += 1
			end
		end
	end
	return result
end

function Carver.CarvePartSphere(
	partCFrame: CFrame,
	partSize: Vector3,
	hitCenter: Vector3,
	radius: number,
	minVoxelSize: number,
	maxOutputParts: number
): Result
	if not finitePositive(radius) or hitCenter.Magnitude ~= hitCenter.Magnitude or hitCenter.Magnitude >= math.huge then
		return { KeptBoxes = { { CFrame = partCFrame, Size = partSize } }, RemovedBoxes = {} }
	end
	local radiusSquared = radius * radius
	return carve(partCFrame, partSize, minVoxelSize, maxOutputParts, function(box: Box): (number, boolean)
		local p = box.CFrame:PointToObjectSpace(hitCenter)
		local h = box.Size * 0.5
		local x, y, z = math.abs(p.X), math.abs(p.Y), math.abs(p.Z)
		local near = Vector3.new(math.max(x - h.X, 0), math.max(y - h.Y, 0), math.max(z - h.Z, 0))
		local far = Vector3.new(x + h.X, y + h.Y, z + h.Z)
		if near:Dot(near) > radiusSquared then
			return -1, false
		end
		if far:Dot(far) <= radiusSquared then
			return 1, true
		end
		return 0, p:Dot(p) <= radiusSquared
	end)
end

function Carver.CarvePartBox(
	partCFrame: CFrame,
	partSize: Vector3,
	cutCFrame: CFrame,
	cutSize: Vector3,
	minVoxelSize: number,
	maxOutputParts: number
): Result
	if not validSize(cutSize) then
		return { KeptBoxes = { { CFrame = partCFrame, Size = partSize } }, RemovedBoxes = {} }
	end
	local cutHalf = cutSize * 0.5
	local cutAxes = { cutCFrame.RightVector, cutCFrame.UpVector, cutCFrame.LookVector }
	return carve(partCFrame, partSize, minVoxelSize, maxOutputParts, function(box: Box): (number, boolean)
		local half = box.Size * 0.5
		local delta = box.CFrame.Position - cutCFrame.Position
		local axes = { box.CFrame.RightVector, box.CFrame.UpVector, box.CFrame.LookVector }
		local fullyInside = true
		for index, axis in ipairs(cutAxes) do
			local extent = if index == 1 then cutHalf.X elseif index == 2 then cutHalf.Y else cutHalf.Z
			if math.abs(delta:Dot(axis)) + halfProjection(box.CFrame, half, axis) > extent + EPSILON then
				fullyInside = false
			end
		end
		if fullyInside then
			return 1, true
		end
		local function separated(axis: Vector3): boolean
			if axis:Dot(axis) < EPSILON then
				return false
			end
			return math.abs(delta:Dot(axis))
				> halfProjection(box.CFrame, half, axis) + halfProjection(cutCFrame, cutHalf, axis) + EPSILON
		end
		for _, axis in ipairs(cutAxes) do
			if separated(axis) then
				return -1, false
			end
		end
		for _, axis in ipairs(axes) do
			if separated(axis) then
				return -1, false
			end
			for _, cutAxis in ipairs(cutAxes) do
				if separated(axis:Cross(cutAxis)) then
					return -1, false
				end
			end
		end
		return 0, boxContainsPoint(cutCFrame, cutHalf, box.CFrame.Position)
	end)
end

return table.freeze(Carver)
