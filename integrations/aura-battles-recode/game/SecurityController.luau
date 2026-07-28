--!nonstrict
--[[
	SecurityController -- boots the client-side detectors.

	ClientRuntime's own note said the anti-cheat should probably be a controller,
	and here it has to be: ScriptHider reparents everything in PlayerScripts into
	an orphan folder, which kills the thread of any LocalScript placed there. The
	detectors are ModuleScripts under ReplicatedStorage.CheetoSecurity and start
	their own task.spawn loops on require.

	Requires happen in Init rather than Start so the handshake is already in
	flight while the rest of the controllers are still starting up.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SecurityController = {}
SecurityController.StartOrder = 1000 --> first to Init/Start

function SecurityController:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection

	local Security = ReplicatedStorage:WaitForChild("CheetoSecurity")

	--> Each detector is pcall'd separately: one failing must not stop the other.
	for _, Name in { "IYDetector", "MovementAnticheat" } do
		local Ok, Err = pcall(function()
			require(Security:WaitForChild(Name))
		end)
		if not Ok then
			warn(`[CheetoSecurity]: {Name} failed to start -- {Err}`)
		end
	end
end

function SecurityController:Start() end

return SecurityController
