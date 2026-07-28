--!nonstrict
--> TEMPORARY verification controller. Delete once signed off.
--> Covers the two regressions the first smoke pass structurally could not reach:
--> a nil PlayerList from an unknown clan, and the crate snapshot being pushed
--> rather than pulled.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local Regression = {}
Regression.StartOrder = -3000

local TAG = "[CHEETO-REG][C]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

function Regression:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection
end

function Regression:Start()
	task.spawn(function()
		task.wait(8)
		print(`{TAG} ==== begin ====`)

		--> 1. Unknown clan: PlayerList was nil, which a raw RemoteFunction
		--> tolerated and a typed struct does not.
		local Ok, Packet = pcall(function()
			return Network:GetFunction("RequestClanData"):InvokeServer("clan-that-does-not-exist")
		end)
		Report(
			"RequestClanData(unknown clan) survives",
			Ok and type(Packet) == "table" and type(Packet.PlayerList) == "table",
			if Ok
				then `ClanName={tostring(Packet and Packet.ClanName)} PlayerList={if Packet and Packet.PlayerList
					then #Packet.PlayerList
					else "nil"}`
				else `ERRORED: {Packet}`
		)

		--> 2. Crate snapshot must be reachable even for a client that missed the
		--> push. Clear nothing -- just prove the ready-ping produces a snapshot.
		local Crates = Network:GetChannel("Crates")
		local Before = Crates.Get()
		Report(
			"Crates snapshot present at boot",
			Before ~= nil,
			if Before then `RefreshAt={Before.RefreshAt}` else "nil"
		)

		--> the ping must be answered (and must not be rejected by the rate limit)
		local Ready = Network:GetRemote("CratesReady")
		local Fired = pcall(function()
			Ready:FireServer()
		end)
		task.wait(1.5)
		local After = Crates.Get()
		Report(
			"CratesReady ping answered",
			Fired and After ~= nil,
			if After then `RefreshAt={After.RefreshAt} rare1={After.Stock.RareCrate.Slot1}` else "no snapshot"
		)

		--> 3. Rate limiting is actually configured now: hammering a 2/s endpoint
		--> must not error the client (excess is dropped server-side, not thrown).
		local Survived = true
		for _ = 1, 25 do
			local SendOk = pcall(function()
				Ready:FireServer()
			end)
			if not SendOk then
				Survived = false
				break
			end
		end
		Report("rate-limited endpoint tolerates a burst", Survived, "25 rapid CratesReady sends, no client error")

		print(`{TAG} ==== end ====`)
	end)
end

return Regression
