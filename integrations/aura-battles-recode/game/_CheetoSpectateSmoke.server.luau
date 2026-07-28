--!nonstrict
--> TEMPORARY verification script. Delete once signed off.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))
local Spectate = Network:GetRemote("Spectate")

local TAG = "[CHEETO-SPEC][S]"
local Player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not Player.Character then
	Player.CharacterAdded:Wait()
end
task.wait(10)

print(`{TAG} ==== begin ====`)

--> self-target: the client guard must ignore it (the server refuses too, but the
--> client should not trust that)
print(`{TAG} firing Spectate(self) -- client must ignore`)
Spectate:FireClient(Player, Player)
task.wait(2)

--> stop path
print(`{TAG} firing Spectate(nil, "STOP")`)
Spectate:FireClient(Player, nil, "STOP")
task.wait(2)

print(`{TAG} ==== end ====`)
