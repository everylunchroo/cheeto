--!nonstrict
--> TEMPORARY verification script. Delete once the migration is signed off.
--> Runs in the real server VM (not the MCP sandbox) so it shares the game's
--> require cache and Cheeto invocation-id space.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))
local ServerConnections = require(ServerScriptService.CoreModules:WaitForChild("ServerConnections"))

local TAG = "[CHEETO-TEST][S]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

local function Try(Name: string, Fn: () -> any)
	local Ok, Result = pcall(Fn)
	Report(Name, Ok, Result)
	return Ok, Result
end

local Player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not Player.Character then
	Player.CharacterAdded:Wait()
end
task.wait(3)

print(`{TAG} ==== begin ====`)

--> 1. plain S2C event through the proxy
Try("FireClient PowerGain", function()
	Network:GetRemote("PowerGain"):FireClient(Player, 1234)
	return "sent"
end)

--> 2. broadcast + array payload
Try("FireAllClients RollAura(string[9])", function()
	Network:GetRemote("RollAura"):FireAllClients({ "a", "b", "c", "d", "e", "f", "g", "h", "Winner" })
	return "sent"
end)

--> 3. 4x f64 tuple
Try("FireClient UpdateUI(4xf64)", function()
	Network:GetRemote("UpdateUI"):FireClient(Player, 1, 2, 3, 4)
	return "sent"
end)

--> 4. buffer + typed enum (the TerritoryCells shape)
Try("FireAllClients TerritoryCells(buffer, CellMode)", function()
	local Buf = buffer.create(8)
	buffer.writeu16(Buf, 0, 5)
	buffer.writeu16(Buf, 2, 6)
	buffer.writeu16(Buf, 4, 7)
	buffer.writeu16(Buf, 6, 8)
	Network:GetRemote("TerritoryCells"):FireAllClients(Player.UserId, Buf, "animate")
	return "sent 2 cells + animate tag"
end)

--> 5. player-instance array with optional elements
Try("FireClient Track(Player?[])", function()
	Network:GetRemote("Track"):FireClient(Player, { Player })
	return "sent"
end)

--> 6. the 13-field struct
Try("FireAllClients RevengeStrikeFX(struct)", function()
	Network:GetRemote("RevengeStrikeFX"):FireAllClients({
		TargetName = Player.Name,
		TargetPosition = Vector3.new(1, 2, 3),
		Angle = 1.5,
		TilePositions = { Vector3.new(4, 5, 6) },
		Altitude = 100,
		Distance = 200,
		Speed = 50,
		LockLead = 0.5,
		BombCount = 8,
		BombWindow = 2,
		FallTime = 1,
		PlayerSpread = 3,
		TileSpread = 4,
	})
	return "sent"
end)

--> 7. nil-in-slot-1 normalisation for Spectate
Try("FireClient Spectate(nil, STOP)", function()
	Network:GetRemote("Spectate"):FireClient(Player, nil, "STOP")
	return "sent"
end)

--> 8. state channel write via the connection (the new SetState API)
Try("Broadcast:SetState(Crates)", function()
	ServerConnections.Broadcast:SetState("Crates", {
		Stock = {
			RareCrate = { Slot1 = "r1", Slot2 = "r2", Slot3 = "r3", Slot4 = "r4", Slot5 = "r5" },
			LegendaryCrate = { Slot1 = "l1", Slot2 = "l2", Slot3 = "l3", Slot4 = "l4", Slot5 = "l5" },
			MythicalCrate = { Slot1 = "m1", Slot2 = "m2", Slot3 = "m3", Slot4 = "m4", Slot5 = "m5" },
		},
		RefreshAt = 1234567,
	})
	ServerConnections.Broadcast:FlushState("Crates")
	return "set + flushed"
end)

--> 9. per-player connection send (Target auto-prefixes the player)
Try("For(Player):Send(UpdateClanUI)", function()
	ServerConnections:For(Player):Send("UpdateClanUI", "ClanSettings")
	return "sent"
end)

print(`{TAG} ==== end ====`)
