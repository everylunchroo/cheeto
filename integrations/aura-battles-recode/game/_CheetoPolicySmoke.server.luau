--!nonstrict
--> TEMPORARY verification script. Delete once signed off.
--> The failure this exists to catch: a declared-but-unregistered Policy drops
--> every packet on that event, which looks like the feature quietly breaking.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local TAG = "[CHEETO-POL][S]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

local Player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
if not Player.Character then
	Player.CharacterAdded:Wait()
end
task.wait(6)

print(`{TAG} ==== begin ====`)

--> Policy-gated events must still work for a normal spawned player. If the rule
--> were missing these would all be silently dropped.
local Landed = { Jail = 0, PaintTerritory = 0 }
Network:GetRemote("Jail").OnServerEvent:Connect(function()
	Landed.Jail += 1
end)
Network:GetRemote("PaintTerritory").OnServerEvent:Connect(function()
	Landed.PaintTerritory += 1
end)

--> ask the client to exercise them
Network:GetRemote("ServerMessage"):FireClient(Player, "__policy_probe__")

task.wait(6)

Report("policy-gated PaintTerritory still delivered", Landed.PaintTerritory > 0, `{Landed.PaintTerritory} received`)
Report("policy-gated Jail still delivered", Landed.Jail > 0, `{Landed.Jail} received (cooldown 1s caps the rest)`)

--> Jail declares CooldownSeconds = 1, so a burst must be throttled at the
--> transport, well below what the client actually sent.
Report("Jail cooldown throttled the burst", Landed.Jail < 8, `{Landed.Jail} of 8 sends survived the 1s cooldown`)

print(`{TAG} ==== end ====`)
