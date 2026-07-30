--!nonstrict
--[[
	CheetoPolicies -- registers the transport-level policy rules the schemas
	declare.

	This script is load-bearing: an event that declares `Policy: "X"` with no
	registered rule X has EVERY packet dropped. Cheeto fails closed, so a missing
	registration looks like "that feature silently stopped working". If you add a
	Policy in gen.js, add its rule here in the same change.

	Scope is deliberately narrow. The game's own handlers already do the
	meaningful authorization -- the swap tool checks owner, equipped, safe zones
	and a server-side radius; EquipAura checks the player actually owns the aura;
	EquipClass checks group membership and kill cost. Re-checking those here would
	duplicate stricter logic and risk the two copies drifting apart. What is left
	for the transport is the cheap precondition those handlers all assume.

	Source of truth: C:\dev\cheeto\integrations\aura-battles-recode\security\CheetoPolicies.server.luau
]]

--> Takes Network as an argument rather than requiring it: Network requires THIS
--> module at its own load time so the rules exist before any generated module can
--> start listening, and requiring Network back would be a cycle.
return function(Network)
	local function ResolvePlayer(Context): (Player?, string?)
		local Source = Context.Source
		if typeof(Source) ~= "Instance" or not Source:IsA("Player") then
			return nil, "NoPlayer"
		end
		return Source, nil
	end

	--[[
		Rejects traffic from a player with no character at all: a client that has not
		spawned (or has been removed) cannot legitimately paint territory, use the
		swap tool, or ask to be jailed, and every one of those handlers assumes a
		character exists.

		Deliberately NOT an "is alive" check. PaintTerritory sends `false` on input
		release, and a player who dies mid-paint would have that release rejected and
		stay stuck in the server's Painting set. Requiring only that the character
		exists blocks the pre-spawn/no-character case without that race.

		Also deliberately not applied to the boot-time ready-pings (TerritoryCells,
		CratesReady) -- those legitimately fire before the character exists.
	]]
	Network:RegisterPolicy("HasCharacter", function(Context)
		local Player, Reason = ResolvePlayer(Context)
		if not Player then
			return false, Reason
		end

		if Player.Character == nil then
			return false, "NoCharacter"
		end

		return true
	end)

	--[[
		Enforces the constraint FIELDS. Cheeto parses MaxDistance, RequireOwnership,
		RequireTeam, RequireZone, RequireMatch, RequireInventoryOwnership,
		RequireCharacterState, RequireObjectHandle and RequireServerKnownId, and hands
		them to policies in Context.Constraints -- it enforces none of them itself.
		Declaring one without a policy that reads it does nothing at all, which is why
		this rule exists rather than the fields being sprinkled around.

		A superset of HasCharacter: SwapRemote used to declare HasCharacter and now
		declares this instead, so everything HasCharacter rejected must still be
		rejected here.
	]]
	Network:RegisterPolicy("Constraints", function(Context)
		local Player, Reason = ResolvePlayer(Context)
		if not Player then
			return false, Reason
		end

		local Character = Player.Character
		if Character == nil then
			return false, "NoCharacter"
		end

		local Constraints = Context.Constraints or {}

		--> "Alive" is the only state used here. Checked via Humanoid health rather
		--> than a Died flag so a respawning character is not briefly treated as alive.
		if Constraints.RequireCharacterState == "Alive" then
			local Humanoid = Character:FindFirstChildOfClass("Humanoid")
			if Humanoid == nil or Humanoid.Health <= 0 then
				return false, "NotAlive"
			end
		end

		--> RequireCharacterState is about the SENDER, known before decoding, so it
		--> belongs here. The payload-dependent constraints (MaxDistance and the other
		--> Require*) cannot be checked at this point -- the payload has not been
		--> deserialised yet -- and are handled by the "Validate" middleware below.

		return true
	end)

	--[[
		Validate: post-decode middleware, and the only place a constraint about the
		CONTENT of a packet can be enforced. Policies and BeforeReceive both run before
		deserialisation, which is why the payload-dependent constraint fields were
		parsed, handed to policies and then acted on by nothing.

		Context is { Name, Source, Channel, Size, Constraints, Payload }, where Payload
		is the decoded argument list. Returning false drops the packet before the
		listener runs and records a ConstraintRejected violation.
	]]
	local function PositionOf(Value: any): Vector3?
		if typeof(Value) ~= "Instance" then
			return nil
		end

		if Value:IsA("Player") then
			local Character = Value.Character
			local Root = Character and Character:FindFirstChild("HumanoidRootPart")
			return Root and (Root :: BasePart).Position or nil
		elseif Value:IsA("BasePart") then
			return (Value :: BasePart).Position
		elseif Value:IsA("Model") then
			local Primary = Value.PrimaryPart or Value:FindFirstChild("HumanoidRootPart")
			return Primary and (Primary :: BasePart).Position or nil
		end

		return nil
	end

	Network:Use("Validate", function(Context)
		local Constraints = Context.Constraints or {}

		local MaxDistance = Constraints.MaxDistance
		if MaxDistance and MaxDistance > 0 then
			local Player = Context.Source
			if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
				return false
			end

			local Character = Player.Character
			local Root = Character and Character:FindFirstChild("HumanoidRootPart")
			if not Root then
				return false
			end

			--> The payload may name a player, a part or a model. If it names none of
			--> those there is nothing to measure, and the constraint abstains rather
			--> than inventing a reason to drop: a distance rule must not silently
			--> reject an event whose payload simply has no position in it.
			local Payload = Context.Payload
			if Payload ~= nil then
				for Index = 1, (Payload.n or #Payload) do
					local Position = PositionOf(Payload[Index])
					if Position then
						if ((Root :: BasePart).Position - Position).Magnitude > MaxDistance then
							return false
						end
						break
					end
				end
			end
		end

		--> RequireOwnership / RequireTeam / RequireZone / RequireMatch /
		--> RequireInventoryOwnership / RequireObjectHandle / RequireServerKnownId are
		--> reachable here too, and this is where they belong. None are declared by this
		--> game's schemas, so nothing implements them -- add the check here in the same
		--> change that declares the field, or it is a silent no-op all over again.

		return true
	end)

	--[[
		Auth: the per-event authentication hook. An event declaring `Auth: "Session"`
		runs this before its policy, and Cheeto fails closed -- if this rule is not
		registered, every packet on every authed event is dropped.

		REPORT-ONLY on purpose. ENFORCE is false, so a player with no established
		SecureChannel session is recorded and allowed through. This game has already
		been broken once by traffic silently not arriving, and an auth gate that
		depends on a handshake winning a race against the first gameplay input is
		exactly how that happens again: a slow handshake would drop real inputs with no
		error anywhere.

		Flip ENFORCE to true once the reports have been watched on a live server and
		the "no session" count for real players is zero.
	]]
	local ENFORCE_SESSION = false

	local MissingSession: { [Player]: number } = {}

	Network:UseAuth("Session", function(Context)
		local Source = Context.Source
		if typeof(Source) ~= "Instance" or not Source:IsA("Player") then
			return not ENFORCE_SESSION
		end

		--> Read through `shared` on every call rather than capturing it at load time:
		--> IYGuard publishes this and there is no guaranteed order between the two
		--> scripts. A missing function means the guard has not initialised yet, which
		--> is treated as "no session" rather than as permission.
		local HasSession = shared.hasSecureSession
		if type(HasSession) == "function" and HasSession(Source) then
			return true
		end

		--> Rate the log, not the packet: an unauthenticated flood would otherwise
		--> produce one output line per packet.
		local Now = os.clock()
		local Last = MissingSession[Source]
		if Last == nil or Now - Last > 5 then
			MissingSession[Source] = Now
			warn(
				`[CheetoPolicies]: no SecureChannel session for {Source.Name} on "{Context.Name}"`
					.. (ENFORCE_SESSION and " -- dropped." or " -- allowed (report-only).")
			)
		end

		return not ENFORCE_SESSION
	end)

	game:GetService("Players").PlayerRemoving:Connect(function(Player)
		MissingSession[Player] = nil
	end)
end
