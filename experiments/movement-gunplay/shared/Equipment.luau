local rifleModel = require(script.Parent.RifleModel)

local function piece(model, name, size, color, offset)
	local part = Instance.new("Part")
	part.Name, part.Size, part.Color, part.CFrame = name, size, color, CFrame.new(offset)
	part.Parent = model
	return part
end

return function(character, tool)
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	if not hand then
		return
	end
	for _, name in { "ThirdPersonSledge", "ThirdPersonRifle" } do
		local old = character:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end
	local weapon
	if tool == "Rifle" then
		weapon = rifleModel.prepare(script.Parent:FindFirstChild("AK12_Viewmodel"))
		if weapon then
			-- Match the full R15 rig without changing the camera-space viewmodel.
			weapon:ScaleTo(weapon:GetScale() * 1.4)
		end
	end
	if not weapon then
		weapon = Instance.new("Model")
		if tool == "Sledge" then
			weapon.PrimaryPart = piece(
				weapon,
				"Handle",
				Vector3.new(0.16, 2.4, 0.16),
				Color3.fromRGB(108, 72, 43),
				Vector3.zero
			)
			piece(
				weapon,
				"Head",
				Vector3.new(0.42, 0.46, 0.86),
				Color3.fromRGB(55, 60, 65),
				Vector3.new(0, 1.12, 0)
			)
		else
			weapon.PrimaryPart = piece(
				weapon,
				"Receiver",
				Vector3.new(0.24, 0.34, 2.4),
				Color3.fromRGB(36, 42, 48),
				Vector3.zero
			)
			local muzzle = Instance.new("Attachment")
			muzzle.Name, muzzle.Position, muzzle.Parent =
				"Muzzle", Vector3.new(0, 0, -1.2), weapon.PrimaryPart
		end
	end
	weapon.Name = "ThirdPerson" .. tool
	local grip = rifleModel.attachment(weapon, "Grip")
	local pivot = weapon:GetPivot()
	local offset = if grip
		then pivot:PointToObjectSpace(grip.WorldPosition)
		elseif tool == "Sledge" then Vector3.new(0, -0.6, 0)
		else Vector3.new(0, -0.2, 0.55)
	local socket = hand:FindFirstChild("RightGripAttachment")
	local palm = if socket then socket.Position else Vector3.new(0, -0.8, 0)
	local motor = Instance.new("Motor6D")
	motor.Name = "EquipmentGrip"
	motor.Part0, motor.Part1 = hand, weapon.PrimaryPart
	motor.C0 = CFrame.new(palm) * CFrame.Angles(-math.pi / 2, 0, 0)
	motor.C1 = weapon.PrimaryPart.CFrame:ToObjectSpace(pivot * CFrame.new(offset))
	motor.Parent = weapon.PrimaryPart
	weapon:PivotTo(hand.CFrame * motor.C0 * CFrame.new(-offset))
	for _, part in weapon:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
			part.Massless, part.Anchored = true, false
			if part ~= weapon.PrimaryPart then
				local weld = Instance.new("WeldConstraint")
				weld.Part0, weld.Part1, weld.Parent = weapon.PrimaryPart, part, part
			end
		end
	end
	weapon.Parent = character
end
