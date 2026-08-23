--!nonstrict
-- One idempotent client bootstrap: controller connection, Maximum ClientShield,
-- signed session heartbeat, persistent ping/FPS probes, schema helpers, and
-- state-channel readiness. No UI or privileged game state is created here.

return function(Network)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local SecureReport = require(script.Parent:WaitForChild("SecureReport"))
	local player = Players.LocalPlayer

	Network:Use("Drop", function(context)
		player:SetAttribute(
			"CheetoLastDrop",
			string.format(
				"%s:%s:%s:%s",
				tostring(context.Name),
				tostring(context.Channel),
				tostring(context.Reason),
				tostring(context.Size)
			)
		)
	end)
	Network:Use("Error", function(context)
		player:SetAttribute("CheetoLastError", string.format("%s:%s", tostring(context.Name), tostring(context.Error)))
	end)
	Network:Use("Telemetry", function(context)
		if context.Name == "transport.fragment" or context.Name == "transport.reassembled" then
			player:SetAttribute(
				"CheetoLastTransport",
				context.Name .. ":" .. tostring(context.Payload and context.Payload.Size)
			)
		end
	end)

	Network:StartClientShield()

	local connection = Network:CreateConnection()
	shared.CheetoConnection = connection

	Network:GetRemote("System_PingProbe").OnClientEvent:Connect(function(id)
		Network:GetRemote("System_PingReply"):FireServer(id, os.clock())
	end)

	Network:GetRemote("System_FpsProbe").OnClientEvent:Connect(function(id)
		local fps = 60
		pcall(function()
			fps = workspace:GetRealPhysicsFPS()
		end)
		Network:GetRemote("System_FpsReply"):FireServer(id, fps)
	end)

	local secret, nonce, sequence
	local challenge = Network:GetRemote("SecChallenge")
	local hello = Network:GetRemote("SecHello")
	local report = Network:GetRemote("SecReport")
	challenge.OnClientEvent:Connect(function(newSecret, newNonce)
		secret, nonce, sequence = newSecret, newNonce, 0
	end)

	local function send(kind, payload)
		if not secret or not nonce then
			return false
		end
		sequence += 1
		payload = payload or ""
		report:FireServer({
			Seq = sequence,
			Kind = kind,
			Payload = payload,
			Sig = SecureReport.sign(secret, nonce, sequence, kind, payload),
		})
		return true
	end

	task.spawn(function()
		while not secret do
			hello:FireServer()
			task.wait(2)
		end
		while RunService:IsRunning() do
			task.wait(3)
			send("heartbeat", "")
		end
	end)

	-- These helpers make v1 -> v2 migrations explicit for captured/offline state.
	local schema = Network.Runtime.Schema
	schema.SetDefault("CheetoSchemaVersion", 1)
	schema.RenameField("BlinkVersion", "CheetoSchemaVersion")
	schema.DeprecateField("LegacyRemoteName")

	shared.CheetoSecurityReport = send
	shared.CheetoClientReady = true
end
