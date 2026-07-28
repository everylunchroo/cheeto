--!nonstrict
--> TEMPORARY verification controller. Delete once the migration is signed off.
--> Lives in Controllers rather than StarterPlayerScripts because ScriptHider
--> reparents everything in PlayerScripts, which kills a script's thread. Being
--> a controller also makes this a real test of connection injection.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local SmokeController = {}
SmokeController.StartOrder = -1000 --> last to Start

local TAG = "[CHEETO-TEST][C]"
local function Report(Name: string, Ok: boolean, Detail: any)
	print(`{TAG} {if Ok then "PASS" else "FAIL"} {Name} :: {tostring(Detail)}`)
end

function SmokeController:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection
	Report("Init received a connection", NetworkConnection ~= nil, typeof(NetworkConnection))
end

function SmokeController:Start()
	local Connection = self._NetworkConnection

	task.spawn(function()
		Report("connection is live", Connection:IsConnected(), "IsConnected")

		--> every gameplay route bound under its schema name, and -- the property
		--> that actually matters -- the anti-cheat routes deliberately NOT bound,
		--> so the session secret stays with SecureChannel.
		local Bound, Leaked = 0, {}
		for Name in Connection.Routes do
			Bound += 1
			if Name:sub(1, 3) == "Sec" then
				table.insert(Leaked, Name)
			end
		end
		Report("gameplay routes bound on the connection", Bound > 0, `{Bound} routes`)
		Report(
			"security routes excluded from the shared connection",
			#Leaked == 0,
			if #Leaked == 0 then "none bound" else "LEAKED: " .. table.concat(Leaked, ",")
		)

		--> receive through the INJECTED connection, not the raw proxy
		local GotViaConnection = nil
		Connection:On("PowerGain", function(Amount)
			GotViaConnection = Amount
		end)

		--> state read through the connection
		local Ok, State = pcall(function()
			return Connection:GetState("Crates")
		end)
		Report(
			"connection:GetState(Crates)",
			Ok,
			if Ok and State then `RefreshAt={State.RefreshAt} rare1={State.Stock.RareCrate.Slot1}` else tostring(State)
		)

		--> client is read-only on a channel; writing must error, not no-op
		Report("client SetState refused", not pcall(function()
			Connection:SetState("Crates", {})
		end), "errored as expected")

		task.wait(4)

		print(`{TAG} ==== client->server begin ====`)

		--> function shape, incl. multi-return, through the connection
		local Ok1, Bal = pcall(function()
			return Connection:Send("GetBalance")
		end)
		Report("connection:Send(GetBalance)", Ok1, Bal)

		local Ok2, Inv, Equipped = pcall(function()
			return Connection:Send("GetInventory")
		end)
		Report(
			"connection:Send(GetInventory)",
			Ok2,
			if Ok2 then `count={if Inv then #Inv else "nil"} equipped={tostring(Equipped)}` else Inv
		)

		--> unreliable round trip through the proxy's signal shim
		local Got, T0 = nil, os.clock()
		local TickSync = Network:GetRemote("TickSync")
		TickSync.OnClientEvent:Once(function(UTC)
			Got = UTC
		end)
		TickSync:FireServer()
		local Deadline = os.clock() + 5
		repeat
			task.wait()
		until Got ~= nil or os.clock() > Deadline
		Report(
			"TickSync round trip",
			Got ~= nil,
			if Got
				then `serverUTC={string.format("%.1f", Got)} rtt={string.format("%.3fs", os.clock() - T0)}`
				else "TIMEOUT"
		)

		--> empty payload + typed C2S, sent through the connection
		Report(
			"connection:Send(Jail) empty payload",
			pcall(function()
				Connection:Send("Jail")
			end),
			"sent"
		)
		Report(
			"connection:Send(PaintTerritory,false)",
			pcall(function()
				Connection:Send("PaintTerritory", false)
			end),
			"sent"
		)
		Report(
			"connection:Send(EquipAura)",
			pcall(function()
				Connection:Send("EquipAura", "None")
			end),
			"sent"
		)

		--> an unknown route must be refused rather than silently downgraded
		Report("unknown route refused", not pcall(function()
			return Network:GetRemote("NotARealRemote")
		end), "errored as expected")
		Report("retired GetUnreliableEvent refused", not pcall(function()
			return Network:GetUnreliableEvent("Sync")
		end), "errored as expected")

		task.wait(1)
		Report("recv via injected connection", GotViaConnection ~= nil, `PowerGain={tostring(GotViaConnection)}`)

		--> Disconnect must release subscriptions and refuse later sends
		local Scratch = Network:CreateConnection({ Only = { "PowerGain" } })
		Scratch:Disconnect()
		Report("disconnected connection refuses sends", not pcall(function()
			Scratch:Send("PowerGain", 1)
		end), "errored as expected")

		print(`{TAG} ==== end ====`)
	end)
end

return SmokeController
