local ControllerTemplate = {}
ControllerTemplate.StartOrder = 1

--[[
	Init receives the shared Cheeto connection. Routes and state channels are
	bound under their schema names, so:

		self._NetworkConnection:Send("EquipAura", AuraName)
		self._NetworkConnection:On("RollAura", function(Names) ... end)
		self._NetworkConnection:OnState("Crates", function(State) ... end, true)

	Keep the disconnect functions On/OnState hand back if this controller needs
	to stop listening; the connection itself is torn down by the runtime.
]]
-- Init start order isnt guarenteed
function ControllerTemplate:Init(NetworkConnection)
	self._NetworkConnection = NetworkConnection

	-- Hide module --
	getfenv().script.Name = "\0"
	getfenv().script.Parent = Instance.new("Decal")
	getfenv().script = nil
end

function ControllerTemplate:Start()

end

return ControllerTemplate
