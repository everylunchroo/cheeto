--!nonstrict
--> TEMPORARY verification script. Delete once the migration is signed off.
--> Runs in the real client VM so it shares the game's Cheeto invocation-id space.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local TAG = "[CHEETO-TEST][C]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

--> Listeners go up first so the server's sends (fired a few seconds in) land.
local Received = {}
local function Listen(Name: string, Describe: (...any) -> string)
	local Ok, Err = pcall(function()
		Network:GetRemote(Name).OnClientEvent:Connect(function(...)
			Received[Name] = true
			Report("recv " .. Name, true, Describe(...))
		end)
	end)
	if not Ok then
		Report("listen " .. Name, false, Err)
	end
end

Listen("PowerGain", function(Amount) return `Amount={Amount}` end)
Listen("RollAura", function(Names) return `count={#Names} winner={Names[#Names]}` end)
Listen("UpdateUI", function(a, b, c, d) return `{a},{b},{c},{d}` end)
Listen("TerritoryCells", function(UserId, Cells, Mode)
	return `UserId={UserId} bytes={if Cells then buffer.len(Cells) else "nil"} Mode={tostring(Mode)}`
end)
Listen("Track", function(List) return `players={#List} first={tostring(List[1])}` end)
Listen("RevengeStrikeFX", function(Data)
	return `Target={Data.TargetName} pos={tostring(Data.TargetPosition)} tiles={#Data.TilePositions} spread={Data.TileSpread}`
end)
Listen("Spectate", function(Target, Mode) return `Target={tostring(Target)} Mode={tostring(Mode)}` end)
Listen("UpdateClanUI", function(Which) return `Which={Which}` end)

--> state channel: subscribe, then read the snapshot the server publishes
local Ok, Err = pcall(function()
	Network:GetChannel("Crates").On(function(Value, Version)
		Report("state Crates", true, `v{Version} RefreshAt={Value.RefreshAt} rare1={Value.Stock.RareCrate.Slot1}`)
	end)
end)
if not Ok then
	Report("state Crates subscribe", false, Err)
end

task.wait(6)

print(`{TAG} ==== client->server begin ====`)

--> RemoteFunction shape, including a multi-return
local Ok1, Bal = pcall(function() return Network:GetFunction("GetBalance"):InvokeServer() end)
Report("InvokeServer GetBalance", Ok1, Bal)

local Ok2, Inv, Equipped = pcall(function() return Network:GetFunction("GetInventory"):InvokeServer() end)
Report("InvokeServer GetInventory", Ok2, if Ok2 then `count={if Inv then #Inv else "nil"} equipped={tostring(Equipped)}` else Inv)

--> unreliable round trip through the signal shim's :Once
local Got, T0 = nil, os.clock()
local TickSync = Network:GetRemote("TickSync")
TickSync.OnClientEvent:Once(function(UTC) Got = UTC end)
TickSync:FireServer()
local Deadline = os.clock() + 5
repeat task.wait() until Got ~= nil or os.clock() > Deadline
Report("TickSync round trip", Got ~= nil, if Got then `serverUTC={string.format("%.1f", Got)} rtt={string.format("%.3fs", os.clock() - T0)}` else "TIMEOUT")

--> empty-payload C2S
Report("FireServer Jail (empty payload)", pcall(function() Network:GetRemote("Jail"):FireServer() end), "sent")

--> typed C2S
Report("FireServer PaintTerritory(bool)", pcall(function() Network:GetRemote("PaintTerritory"):FireServer(false) end), "sent")

--> unknown name must be refused, not silently downgraded to a raw remote
local OkBad = pcall(function() return Network:GetRemote("NotARealRemote") end)
Report("unknown route refused", not OkBad, "errored as expected")

task.wait(2)
local Missing = {}
for _, Name in { "PowerGain", "RollAura", "UpdateUI", "TerritoryCells", "Track", "RevengeStrikeFX", "Spectate", "UpdateClanUI" } do
	if not Received[Name] then table.insert(Missing, Name) end
end
Report("all S2C received", #Missing == 0, if #Missing == 0 then "8/8" else "MISSING: " .. table.concat(Missing, ","))

print(`{TAG} ==== end ====`)
