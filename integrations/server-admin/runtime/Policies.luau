--!nonstrict
-- Registered before any OLD GAME endpoint is requested. Cheeto fails closed on
-- a missing policy/auth rule, so every name emitted by gen.js is present here.

return function(Network)
	local Players = game:GetService("Players")

	local function playerFrom(context)
		local player = context and context.Source
		if typeof(player) ~= "Instance" or not player:IsA("Player") or player.Parent ~= Players then
			return nil, "missing-player"
		end
		return player
	end

	local function authenticated(context)
		local player, reason = playerFrom(context)
		if not player then
			return false, reason
		end
		return true
	end

	local function withCharacter(context)
		local player, reason = playerFrom(context)
		if not player then
			return false, reason
		end
		local character = player.Character
		if not character then
			return false, "missing-character"
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false, "character-not-alive"
		end
		return true
	end

	for _, name in
		{
			"AuthenticatedPlayer",
			"ReadOnlyQuery",
			"UIRequest",
			"AdminCommand",
			"RewardClaim",
			"MarketplaceRequest",
			"InventoryMutation",
			"CosmeticMutation",
			"OnboardingAction",
			"RulesMutation",
			"TeleportRequest",
			"AFKUpdate",
			"VoteKick",
			"ProbeReply",
		}
	do
		Network:RegisterPolicy(name, authenticated)
	end

	for _, name in { "BuildMutation", "CharacterInteraction", "ToolCapability" } do
		Network:RegisterPolicy(name, withCharacter)
	end

	-- The built-in honeypot guard drops before policy dispatch; this rule exists
	-- only to keep StrictProduction fail-closed if that implementation changes.
	Network:RegisterPolicy("Honeypot", function()
		return false, "honeypot"
	end)

	Network:RegisterPolicy("SecurityHandshake", authenticated)
	Network:RegisterPolicy("SecurityReport", authenticated)

	-- Session auth is report-only until live telemetry proves the handshake wins
	-- every respawn/rejoin race. The transport policy and the existing OLD GAME
	-- handler checks still block unauthorized state changes.
	local missingSessionLog = {}
	Network:UseAuth("Session", function(context)
		local player = playerFrom(context)
		if not player then
			return false
		end
		local hasSession = shared.hasSecureSession
		if type(hasSession) == "function" and hasSession(player) then
			return true
		end
		local now = os.clock()
		if not missingSessionLog[player] or now - missingSessionLog[player] > 10 then
			missingSessionLog[player] = now
			warn(
				string.format(
					"[Cheeto] session not established yet for %s on %s; allowed during rollout",
					player.Name,
					tostring(context.Name)
				)
			)
		end
		return true
	end)

	Players.PlayerRemoving:Connect(function(player)
		missingSessionLog[player] = nil
	end)

	-- Tool schemas declare RequireObjectHandle so this post-decode hook is emitted.
	-- The first two legacy arguments are the server-issued handle and capability;
	-- both must resolve to the same tool and the tool must still belong to the sender.
	Network:Use("Validate", function(context)
		if type(context.Name) ~= "string" or string.sub(context.Name, 1, 5) ~= "Tool_" then
			return true
		end
		local player = context.Source
		local decoded = context.Payload
		local packed = decoded and decoded[1]
		if type(packed) ~= "table" then
			return false
		end
		local handle, capability = packed[1], packed[2]
		if type(handle) ~= "number" or type(capability) ~= "number" then
			return false
		end
		local tool = Network:ResolveTool(player, handle, capability)
		if not tool or not tool:IsA("Tool") then
			return false
		end
		local character = player.Character
		local backpack = player:FindFirstChildOfClass("Backpack")
		if not tool:IsDescendantOf(character) and not (backpack and tool:IsDescendantOf(backpack)) then
			return false
		end
		return true
	end)
end
