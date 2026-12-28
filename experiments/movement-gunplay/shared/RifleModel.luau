local function makePiece(parent, name, size, offset, color, material)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = CFrame.new(offset)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.Parent = parent
	return part
end

-- Helper para criar Attachments do Viewmodel (Grip, AimPoint, Muzzle, MagMount, OpticMount)
local function makeAttachment(parent: BasePart, name: string, offset: Vector3): Attachment
	local att = Instance.new("Attachment")
	att.Name = name
	att.Position = offset
	att.Parent = parent
	return att
end

local function findAttachment(model, name)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and descendant.Name == name then
			return descendant
		end
	end
	return nil
end

local function prepareImported(template)
	if not template or not template:IsA("Model") or not template.Archivable then
		return nil
	end
	local model = template:Clone()
	local receiver = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	local barrel = model:FindFirstChild("Barrel", true)
	local stock = model:FindFirstChild("Stock", true)
	local sight = findAttachment(model, "AimPoint")
	local grip = findAttachment(model, "Grip")
	if
		not receiver
		or not barrel
		or not barrel:IsA("BasePart")
		or not stock
		or not stock:IsA("BasePart")
		or not sight
		or not grip
	then
		model:Destroy()
		return nil
	end

	local _, bounds = model:GetBoundingBox()
	local length = math.max(bounds.X, bounds.Y, bounds.Z)
	local forward = barrel.CFrame.LookVector
	if forward:Dot(barrel.Position - stock.Position) < 0 then
		forward = -forward
	end
	local up = sight.WorldPosition - grip.WorldPosition
	up -= forward * up:Dot(forward)
	if length < 0.1 or up.Magnitude < 0.01 then
		model:Destroy()
		return nil
	end

	-- Normalize the presentation pivot without changing the persisted private mesh.
	local presentation = CFrame.lookAt(receiver.Position, receiver.Position + forward, up.Unit)
	model.PrimaryPart = receiver
	receiver.PivotOffset = receiver.CFrame:ToObjectSpace(presentation)
	model:ScaleTo(model:GetScale() * (2.35 / length))

	local muzzle = findAttachment(model, "Muzzle") or makeAttachment(barrel, "Muzzle", Vector3.zero)
	muzzle.Position =
		muzzle.Parent.CFrame:PointToObjectSpace(barrel.Position + forward * (barrel.Size.Z * 0.5))

	-- Open sight aligned to the rifle bore in the normalized presentation pivot.
	local pivot = model:GetPivot()
	local authored = pivot:PointToObjectSpace(sight.WorldPosition)
	local center = Vector3.new(
		pivot:PointToObjectSpace(muzzle.WorldPosition).X,
		authored.Y + 0.052,
		authored.Z
	)
	sight.Position = sight.Parent.CFrame:PointToObjectSpace(pivot:PointToWorldSpace(center))
	local color = Color3.fromRGB(38, 45, 46)
	for _, side in { -1, 1 } do
		local post =
			makePiece(model, "OpenSightPost", Vector3.new(0.024, 0.067, 0.04), Vector3.zero, color)
		post.CFrame = pivot * CFrame.new(center + Vector3.new(side * 0.079, -0.027, 0))
	end
	local bridge =
		makePiece(model, "OpenSightBase", Vector3.new(0.18, 0.029, 0.055), Vector3.zero, color)
	bridge.CFrame = pivot * CFrame.new(center + Vector3.new(0, -0.07, 0))
	return model, sight, muzzle
end

return { prepare = prepareImported, attachment = findAttachment }
