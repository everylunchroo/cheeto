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

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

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
	local Source = Context.Source
	if typeof(Source) ~= "Instance" or not Source:IsA("Player") then
		return false, "NoPlayer"
	end

	if Source.Character == nil then
		return false, "NoCharacter"
	end

	return true
end)
