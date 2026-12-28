local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Combat = {}

function Combat.Start(map)
	local shared = ReplicatedStorage.FpsSpike
	local rifle = require(shared.Rifle)
	local worldTools = require(shared.WorldTools)
	local remote = Instance.new("RemoteEvent")
	remote.Name = "Combat"
	local states = {}
	local activeGrapples = {}
	local activeGrenades = {}
	local resetting = false

	local function isFriendly(shooter: Player, targetModel: Model?): boolean
		if not targetModel or not shooter.Team then
			return false
		end
		local victimPlayer = Players:GetPlayerFromCharacter(targetModel)
		if victimPlayer and victimPlayer.Team then
			return victimPlayer.Team == shooter.Team
		end
		local botTeam = targetModel:GetAttribute("TeamName")
		return typeof(botTeam) == "string" and botTeam == shooter.Team.Name
	end

	local function clearAllGrenades()
		for _, g in activeGrenades do
			if g.Parent then
				g:Destroy()
			end
		end
		table.clear(activeGrenades)
	end

	local function publish(player, state)
		player:SetAttribute("Magazine", state.ammo)
		player:SetAttribute("Reserve", state.reserve)
		player:SetAttribute("Reloading", state.reloading)
		player:SetAttribute("Shots", state.shots)
		player:SetAttribute("Grenades", state.grenades)
	end

	local function clearGrapple(player, reason)
		local grapple = activeGrapples[player]
		if not grapple then
			return
		end
		activeGrapples[player] = nil
		player:SetAttribute("GrapplePoint", nil)
		player:SetAttribute("GrappleActive", false)
		remote:FireAllClients(player, "grappleEnd", reason or "Cancelled")
	end

	local function clearAllGrapples(reason)
		local list = {}
		for player in activeGrapples do
			table.insert(list, player)
		end
		for _, player in list do
			clearGrapple(player, reason)
		end
	end

	local equip = require(shared.Equipment)
	local poses = {
		Normal = true,
		Ar = true,
		Gancho = true,
		Sprint = true,
		Slide = true,
		Agachado = true,
		Dive = true,
		Deitado = true,
	}

	local function register(player)
		if map.SpawnFor then
			player.RespawnLocation = map.SpawnFor(player)
		end
		local function reset(character)
			clearGrapple(player, "Respawn")
			player:SetAttribute("EquippedTool", "Rifle")
			player:SetAttribute("MovementState", "Normal")
			player:SetAttribute("AimPitch", 0)
			task.defer(function()
				local hand = character:WaitForChild(
					if character:FindFirstChild("Right Arm") then "Right Arm" else "RightHand",
					10
				)
				if hand and player.Character == character then
					equip(character, player:GetAttribute("EquippedTool"))
				end
			end)
			local state = {
				character = character,
				ammo = rifle.Magazine,
				reserve = rifle.Reserve,
				grenades = worldTools.GrenadeCount,
				nextShot = 0,
				nextSledge = 0,
				nextGrapple = 0,
				nextGrenade = 0,
				reloading = false,
				shots = 0,
			}
			states[player] = state
			player:SetAttribute("GrappleActive", false)
			publish(player, state)
		end
		player.CharacterAdded:Connect(reset)
		if player.Character then
			reset(player.Character)
		end
	end

	Players.PlayerAdded:Connect(register)
	Players.PlayerRemoving:Connect(function(player)
		clearGrapple(player, "PlayerLeft")
		states[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		register(player)
	end

	-- A member survives remeshing, but its specific anchor still needs a solid face.
	local function anchorContainer(part)
		local chunk = part.Parent
		local member = chunk and chunk.Parent
		if part.Name == "Surface" and member and member.Parent and member:IsA("Folder") then
			return member
		end
		return part
	end

	local function isAnchorSolid(grapple)
		local container = grapple.container
		if not container:IsDescendantOf(workspace) then
			return false
		end
		local normal = grapple.normal
		local result =
			workspace:Raycast(grapple.position + normal * 0.12, -normal * 0.27, grapple.params)
		return result ~= nil and result.Instance.Anchored
	end
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for player, grapple in activeGrapples do
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if not isAnchorSolid(grapple) then
				clearGrapple(player, "AnchorDestroyed")
			elseif not humanoid or humanoid.Health <= 0 then
				clearGrapple(player, "Dead")
			elseif now - grapple.startedAt >= worldTools.GrappleMaxDuration then
				clearGrapple(player, "Timeout")
			end
		end
	end)

	remote.OnServerEvent:Connect(function(player, action, direction, eye)
		if resetting then
			return
		end
		if
			action == "reset"
			and map.Reset
			and player.Parent == Players
			and RunService:IsStudio()
		then
			resetting = true
			clearAllGrapples("ArenaReset")
			clearAllGrenades()
			local roster = Players:GetPlayers()
			table.clear(states)
			map.Reset()
			-- Load concurrently so one player loading cannot delay everyone else.
			local remaining = #roster
			for _, participant in roster do
				task.spawn(function()
					if participant.Parent == Players then
						local ok, problem = pcall(participant.LoadCharacterAsync, participant)
						if not ok then
							warn("[BloxWars] Reset character", problem)
						end
					end
					remaining -= 1
				end)
			end
			while remaining > 0 do
				task.wait()
			end
			resetting = false
			return
		end
		local state = states[player]
		local character = player.Character
		local head = character and character:FindFirstChild("Head")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if
			not state
			or state.character ~= character
			or not head
			or not humanoid
			or humanoid.Health <= 0
		then
			return
		end

		if action == "grappleCancel" then
			clearGrapple(player, "Cancelled")
			return
		end

		if action == "tool" and (direction == "Rifle" or direction == "Sledge") then
			if player:GetAttribute("EquippedTool") == direction then
				return
			end
			player:SetAttribute("EquippedTool", direction)
			equip(character, direction)
			return
		end

		if action == "aim" and type(direction) == "number" and math.abs(direction) <= 90 then
			if os.clock() >= (state.nextAim or 0) then
				state.nextAim = os.clock() + 0.07
				player:SetAttribute("AimPitch", math.clamp(direction, -60, 60))
			end
			return
		end
		if action == "state" and poses[direction] then
			player:SetAttribute("MovementState", direction)
			return
		end

		local now = os.clock()

		if action == "grapple" then
			if
				now < state.nextGrapple
				or typeof(direction) ~= "Vector3"
				or not (math.abs(direction.Magnitude - 1) < 0.02)
			then
				return
			end
			clearGrapple(player, "Replaced")
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { character }
			params.RespectCanCollide = true
			local result =
				workspace:Raycast(head.Position, direction.Unit * worldTools.GrappleRange, params)
			if not result or not result.Instance.CanCollide or not result.Instance.Anchored then
				return
			end
			-- Não ancorar em outro jogador
			local hitModel = result.Instance:FindFirstAncestorOfClass("Model")
			if hitModel and hitModel:FindFirstChildOfClass("Humanoid") then
				return
			end
			state.nextGrapple = now + worldTools.GrappleCooldown
			local container = anchorContainer(result.Instance)
			local anchorParams = RaycastParams.new()
			anchorParams.FilterType = Enum.RaycastFilterType.Include
			anchorParams.FilterDescendantsInstances = { container }
			anchorParams.RespectCanCollide = true
			activeGrapples[player] = {
				container = container,
				params = anchorParams,
				normal = result.Normal,
				position = result.Position,
				startedAt = now,
			}
			player:SetAttribute("GrapplePoint", result.Position)
			player:SetAttribute("GrappleActive", true)
			remote:FireAllClients(player, "grappleStart", result.Position)
			return
		end

		if action == "grenade" then
			if
				state.grenades <= 0
				or now < state.nextGrenade
				or typeof(direction) ~= "Vector3"
				or not (math.abs(direction.Magnitude - 1) < 0.05)
			then
				return
			end
			state.grenades -= 1
			state.nextGrenade = now + worldTools.GrenadeCooldown
			publish(player, state)

			local nade = Instance.new("Part")
			nade.Name = "LiveGrenade"
			nade.Shape = Enum.PartType.Ball
			nade.Size = Vector3.new(0.75, 0.75, 0.75)
			nade.Color = Color3.fromRGB(48, 62, 52)
			nade.Material = Enum.Material.Metal
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { character }
			params.RespectCanCollide = true
			local obstruction =
				workspace:Spherecast(head.Position, 0.4, direction.Unit * 2.5, params)
			local launchDistance = if obstruction
				then math.max(0, obstruction.Distance - 0.1)
				else 2.5
			nade.Position = head.Position + direction.Unit * launchDistance
			nade.CustomPhysicalProperties = PhysicalProperties.new(1, 0.82, 0.08, 20, 100)
			nade.Parent = workspace
			nade:SetNetworkOwner(nil)
			nade.AssemblyLinearVelocity = direction.Unit * worldTools.GrenadeThrowSpeed
				+ Vector3.yAxis * worldTools.GrenadeUpBoost
				+ head.AssemblyLinearVelocity * 0.45
			nade.AssemblyAngularVelocity = Vector3.new(8, 3, 5)
			character:SetAttribute("ThrowAt", workspace:GetServerTimeNow())
			local trail = Instance.new("Trail")
			for i, side in { -1, 1 } do
				local pin = Instance.new("Attachment")
				pin.Position = Vector3.new(0.1 * side, 0, 0)
				pin.Parent = nade
				if i == 1 then
					trail.Attachment0 = pin
				else
					trail.Attachment1 = pin
				end
			end
			trail.Lifetime = 0.16
			trail.Transparency = NumberSequence.new(0.35, 1)
			trail.Parent = nade
			activeGrenades[nade] = nade
			params.FilterDescendantsInstances = { character, nade }
			-- A sphere rolls indefinitely on the flat terraces without contact drag.
			local rolling
			rolling = RunService.Heartbeat:Connect(function(dt)
				if not activeGrenades[nade] or not nade.Parent then
					rolling:Disconnect()
					return
				end
				local ground = workspace:Raycast(nade.Position, -Vector3.yAxis * 0.49, params)
				if ground and ground.Normal.Y > 0.7 then
					local drag = math.exp(-worldTools.GrenadeRollDrag * dt)
					local velocity = nade.AssemblyLinearVelocity
					nade.AssemblyLinearVelocity =
						Vector3.new(velocity.X * drag, velocity.Y, velocity.Z * drag)
					nade.AssemblyAngularVelocity *= drag
				end
			end)

			task.delay(worldTools.GrenadeFuse, function()
				if not activeGrenades[nade] then
					return
				end
				activeGrenades[nade] = nil
				if not nade.Parent then
					return
				end
				local blastPos = nade.Position
				if nade.Parent then
					nade:Destroy()
				end

				-- Dano em área com redução linear por distância (jogadores + bots, sem friendly fire)
				local blastRadius = worldTools.GrenadeBlastRadius
				local function damageModel(model: Model)
					if isFriendly(player, model) then
						return
					end
					local hum = model:FindFirstChildOfClass("Humanoid")
					local hrp = model:FindFirstChild("HumanoidRootPart")
					if not hum or not hrp or not hrp:IsA("BasePart") or hum.Health <= 0 then
						return
					end
					local dist = (hrp.Position - blastPos).Magnitude
					if dist <= blastRadius then
						local cover = RaycastParams.new()
						cover.RespectCanCollide = true
						cover.FilterDescendantsInstances = { model }
						if workspace:Raycast(blastPos, hrp.Position - blastPos, cover) then
							return
						end
						local falloff = math.clamp(1 - dist / blastRadius, 0, 1)
						hum:TakeDamage(worldTools.GrenadePlayerDamage * falloff)
					end
				end

				for _, targetPlayer in Players:GetPlayers() do
					if targetPlayer.Character then
						damageModel(targetPlayer.Character)
					end
				end
				local mapFolder = workspace:FindFirstChild("IlhaDePedraNegra")
				local botsFolder = mapFolder and mapFolder:FindFirstChild("Bots")
				if botsFolder then
					for _, bot in botsFolder:GetChildren() do
						if bot:IsA("Model") then
							damageModel(bot)
						end
					end
				end

				-- Dano estrutural agrupado via autoridade única existente
				if map.WorldHit then
					-- Select one nearest contact per voxel member before any remesh.
					local contacts = {}
					local radius = worldTools.GrenadeStructuralRadius
					for _, part in workspace:GetPartBoundsInRadius(blastPos, radius) do
						local key = if part.Name == "Surface" then part.Parent.Parent else part
						if not part.Anchored or not part.CanQuery then
							continue
						end
						local point = part:GetClosestPointOnSurface(blastPos)
						local delta = blastPos - point
						local distance = delta.Magnitude
						if
							distance <= radius
							and (not contacts[key] or distance < contacts[key].distance)
						then
							contacts[key] = {
								Instance = part,
								Position = point,
								Normal = if distance > 0.001 then delta.Unit else Vector3.yAxis,
								distance = distance,
							}
						end
					end
					for _, contact in contacts do
						if contact.Instance:IsDescendantOf(workspace) then
							local factor = 1 - contact.distance / radius
							map.WorldHit(
								contact,
								worldTools.GrenadeStructuralDamage * factor,
								math.max(1, radius * factor),
								"Grenade"
							)
						end
					end
				end

				remote:FireAllClients(player, "explode", blastPos, blastRadius)
			end)
			return
		end

		if action == "sledge" and player:GetAttribute("EquippedTool") == "Sledge" then
			if
				now < state.nextSledge
				or typeof(direction) ~= "Vector3"
				or not (math.abs(direction.Magnitude - 1) < 0.02)
			then
				return
			end
			character:SetAttribute("SwingAt", workspace:GetServerTimeNow())
			state.nextSledge = now + worldTools.SledgeCooldown - 0.02
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { character }
			local origin = head.Position
			local result =
				workspace:Raycast(origin, direction.Unit * worldTools.SledgeRange, params)
			local endpoint = result and result.Position
				or origin + direction.Unit * worldTools.SledgeRange
			local hit = false
			local hitMaterial: string? = nil
			if result then
				local part = result.Instance
				local model = part:FindFirstAncestorOfClass("Model")
				local victim = model and model:FindFirstChildOfClass("Humanoid")
				if victim then
					if victim.Health > 0 and not isFriendly(player, model) then
						local before = victim.Health
						victim:TakeDamage(worldTools.SledgePlayerDamage)
						hit = victim.Health < before
						hitMaterial = "Player"
					end
				elseif map.WorldHit then
					local didHit, matName = map.WorldHit(
						result,
						worldTools.SledgeDamage,
						worldTools.SledgeRadius,
						"Sledge"
					)
					hit = didHit == true
					if matName then
						hitMaterial = matName
					end
				end
			end
			remote:FireAllClients(player, "sledge", origin, endpoint, hit, hitMaterial)
			return
		end

		if state.reloading or player:GetAttribute("EquippedTool") ~= "Rifle" then
			return
		end
		if action == "reload" and state.ammo < rifle.Magazine and state.reserve > 0 then
			state.reloading = true
			publish(player, state)
			task.delay(rifle.Reload, function()
				if states[player] ~= state or humanoid.Health <= 0 then
					return
				end
				local count = math.min(rifle.Magazine - state.ammo, state.reserve)
				state.ammo += count
				state.reserve -= count
				state.reloading = false
				publish(player, state)
			end)
			return
		end
		if
			action ~= "fire"
			or state.ammo <= 0
			or now < state.nextShot
			or typeof(direction) ~= "Vector3"
			or not (math.abs(direction.Magnitude - 1) < 0.01)
		then
			return
		end
		local params = RaycastParams.new()
		params.FilterDescendantsInstances = { character }
		local origin = head.Position
		if eye ~= nil then
			if typeof(eye) ~= "Vector3" then
				return
			end
			local offset = eye - origin
			if not (offset.Magnitude <= 2.5) then
				return
			end
			if offset.Magnitude > 0.02 and workspace:Raycast(origin, offset, params) then
				return
			end
			origin = eye
		end
		state.nextShot = now + rifle.Interval - 0.005
		state.ammo -= 1
		state.shots += 1
		character:SetAttribute("ShotAt", workspace:GetServerTimeNow())
		publish(player, state)

		local result = workspace:Raycast(origin, direction.Unit * rifle.Range, params)
		local endpoint = result and result.Position or origin + direction.Unit * rifle.Range
		local hit = false
		local hitMaterial: string? = nil
		if result then
			local part = result.Instance
			local model = part:FindFirstAncestorOfClass("Model")
			local victim = model and model:FindFirstChildOfClass("Humanoid")
			if victim then
				if victim.Health > 0 and not isFriendly(player, model) then
					local before = victim.Health
					victim:TakeDamage(rifle.Damage * rifle.Modifiers.Damage)
					hit = victim.Health < before
					hitMaterial = "Player"
				end
			elseif map.WorldHit then
				local didHit, matName = map.WorldHit(
					result,
					rifle.StructuralDamage * rifle.Modifiers.StructuralDamage,
					rifle.StructuralRadius,
					"Rifle"
				)
				hit = didHit == true
				if matName then
					hitMaterial = matName
				end
			end
		end
		remote:FireAllClients(player, "fire", origin, endpoint, hit, hitMaterial)
	end)
	local resetEvent = game:GetService("ServerStorage"):FindFirstChild("ConquestResetEvent")
	if resetEvent then
		resetEvent.Event:Connect(function()
			clearAllGrenades()
			clearAllGrapples("MatchReset")
		end)
	end
	remote.Parent = shared
end

return Combat
