--!nonstrict
--> TEMPORARY verification controller. Delete once signed off.
--> Client half of the policy probe: fires the policy-gated events on request.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local PolicyProbe = {}
PolicyProbe.StartOrder = -5000

function PolicyProbe:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection
end

function PolicyProbe:Start()
	Network:GetRemote("ServerMessage").OnClientEvent:Connect(function(Message)
		if Message ~= "__policy_probe__" then
			return
		end

		--> a normal spawned client must get through the HasCharacter policy
		pcall(function()
			Network:GetRemote("PaintTerritory"):FireServer(true)
		end)
		pcall(function()
			Network:GetRemote("PaintTerritory"):FireServer(false)
		end)

		--> 8 rapid sends against a 1s cooldown: most must be dropped server-side
		for _ = 1, 8 do
			pcall(function()
				Network:GetRemote("Jail"):FireServer()
			end)
			task.wait(0.05)
		end
	end)
end

return PolicyProbe
