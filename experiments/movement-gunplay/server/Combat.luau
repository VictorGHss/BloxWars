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

	local function attachThirdPersonWeapons(character: Model, toolName: string)
		local oldRifle = character:FindFirstChild("ThirdPersonRifle")
		if oldRifle then
			oldRifle:Destroy()
		end
		local oldSledge = character:FindFirstChild("ThirdPersonSledge")
		if oldSledge then
			oldSledge:Destroy()
		end
		local anchor = character:FindFirstChild("RightHand")
			or character:FindFirstChild("Right Arm")
			or character:FindFirstChild("HumanoidRootPart")
		if not anchor or not anchor:IsA("BasePart") then
			return
		end
		if toolName == "Sledge" then
			local sledge = Instance.new("Part")
			sledge.Name = "ThirdPersonSledge"
			sledge.Size = Vector3.new(0.22, 2.2, 0.45)
			sledge.Color = Color3.fromRGB(112, 82, 54)
			sledge.Material = Enum.Material.Wood
			sledge.CanCollide = false
			sledge.CanTouch = false
			sledge.CanQuery = false
			sledge.Massless = true
			sledge.CFrame = anchor.CFrame
				* CFrame.new(0, -0.35, -0.95)
				* CFrame.Angles(math.rad(-75), 0, 0)
			sledge.Parent = character
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = anchor
			weld.Part1 = sledge
			weld.Parent = sledge
		else
			local gun = Instance.new("Part")
			gun.Name = "ThirdPersonRifle"
			gun.Size = Vector3.new(0.24, 0.34, 2.4)
			gun.Color = Color3.fromRGB(36, 42, 48)
			gun.Material = Enum.Material.Metal
			gun.CanCollide = false
			gun.CanTouch = false
			gun.CanQuery = false
			gun.Massless = true
			gun.CFrame = anchor.CFrame * CFrame.new(0.05, 0.1, -1.0)
			gun.Parent = character
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = anchor
			weld.Part1 = gun
			weld.Parent = gun
		end
	end

	local function register(player)
		if map.SpawnFor then
			player.RespawnLocation = map.SpawnFor(player)
		end
		local function reset(character)
			clearGrapple(player, "Respawn")
			player:SetAttribute("EquippedTool", "Rifle")
			player:SetAttribute("MovementState", "Normal")
			attachThirdPersonWeapons(character, "Rifle")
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
		if
			part.Name == "Surface"
			and member
			and member.Parent
			and member.Parent.Name == "Structure"
		then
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
			player:SetAttribute("EquippedTool", direction)
			attachThirdPersonWeapons(character, direction)
			return
		end

		if action == "state" and typeof(direction) == "string" then
			player:SetAttribute("MovementState", string.sub(direction, 1, 16))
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
			nade.CFrame = CFrame.new(head.Position + direction.Unit * 2)
			nade.AssemblyLinearVelocity = direction.Unit * worldTools.GrenadeThrowSpeed
				+ Vector3.new(0, worldTools.GrenadeUpBoost, 0)
			nade.Parent = workspace
			activeGrenades[nade] = nade

			task.delay(worldTools.GrenadeFuse, function()
				if not activeGrenades[nade] then
					return
				end
				activeGrenades[nade] = nil
				local blastPos = if nade.Parent then nade.Position else head.Position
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
						local falloff = math.clamp(1 - dist / blastRadius, 0.15, 1)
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
					local overlap = OverlapParams.new()
					overlap.FilterType = Enum.RaycastFilterType.Exclude
					overlap.FilterDescendantsInstances = {}
					local hitParts = workspace:GetPartBoundsInRadius(
						blastPos,
						worldTools.GrenadeStructuralRadius,
						overlap
					)
					local hitModels: { [Instance]: boolean } = {}
					for _, hp in hitParts do
						local key = hp.Parent or hp
						if not hitModels[key] then
							hitModels[key] = true
							local delta = hp.Position - blastPos
							local normal = if delta.Magnitude > 0.01
								then -delta.Unit
								else Vector3.yAxis
							map.WorldHit(
								{
									Instance = hp,
									Position = hp.Position,
									Normal = normal,
								},
								worldTools.GrenadeStructuralDamage,
								worldTools.GrenadeStructuralRadius,
								"Grenade"
							)
						end
					end
				end

				remote:FireAllClients(player, "explode", blastPos, blastRadius)
			end)
			return
		end

		if action == "sledge" then
			if
				now < state.nextSledge
				or typeof(direction) ~= "Vector3"
				or not (math.abs(direction.Magnitude - 1) < 0.02)
			then
				return
			end
			state.nextSledge = now + worldTools.SledgeCooldown - 0.02
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { character }
			local origin = head.Position
			local result =
				workspace:Raycast(origin, direction.Unit * worldTools.SledgeRange, params)
			local endpoint = result and result.Position
				or origin + direction.Unit * worldTools.SledgeRange
			local hit = false
			local hitMaterial = "Concrete"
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

		if state.reloading then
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
		publish(player, state)

		local result = workspace:Raycast(origin, direction.Unit * rifle.Range, params)
		local endpoint = result and result.Position or origin + direction.Unit * rifle.Range
		local hit = false
		local hitMaterial = "Concrete"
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
	remote.Parent = shared
end

return Combat
