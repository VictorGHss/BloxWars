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
	local resetting = false

	local function publish(player, state)
		player:SetAttribute("Magazine", state.ammo)
		player:SetAttribute("Reserve", state.reserve)
		player:SetAttribute("Reloading", state.reloading)
		player:SetAttribute("Shots", state.shots)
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

	local function register(player)
		if map.SpawnFor then
			player.RespawnLocation = map.SpawnFor(player)
		end
		local function reset(character)
			clearGrapple(player, "Respawn")
			local state = {
				character = character,
				ammo = rifle.Magazine,
				reserve = rifle.Reserve,
				nextShot = 0,
				nextSledge = 0,
				nextGrapple = 0,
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
					local victimPlayer = Players:GetPlayerFromCharacter(model)
					local isTeammate = victimPlayer
						and player.Team ~= nil
						and victimPlayer.Team == player.Team
					if victim.Health > 0 and not isTeammate then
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
				local victimPlayer = Players:GetPlayerFromCharacter(model)
				local isTeammate = victimPlayer
					and player.Team ~= nil
					and victimPlayer.Team == player.Team
				if victim.Health > 0 and not isTeammate then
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
