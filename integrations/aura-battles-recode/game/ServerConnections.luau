--!nonstrict
--[[
	ServerConnections -- the server half of the controller-connection API.

	The client has one connection shared by every controller. The server has no
	controller pattern, so it gets two shapes instead:

		ServerConnections.Broadcast          -- no Target: FireAll, global channels
		ServerConnections:For(Player)        -- Target = Player: per-player sends

	With a Target, Cheeto supplies the player for you, so a per-player
	connection reads the way the documented API intends:

		local Connection = ServerConnections:For(Player)
		Connection:Send("UpdateClanUI", "ClanSettings")
		Connection:SetState("SomePlayerChannel", Value)

	Broadcast keeps the player explicit, matching Send's untargeted contract:

		ServerConnections.Broadcast:Send("ServerMessage", Player, "hi")
		ServerConnections.Broadcast:SetState("Crates", { Stock = ..., RefreshAt = ... })

	Source of truth: C:\dev\cheeto\integrations\aura-battles-recode\game\ServerConnections.luau
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local ServerConnections = {}

--> Global-scope channels expose Set/SetAll, which take no player, so channel
--> writes belong on this one rather than a per-player connection.
ServerConnections.Broadcast = Network:CreateConnection()

local ByPlayer: { [Player]: any } = {}

--> Built on first use rather than on PlayerAdded: nothing has to win a race
--> against join order, and a player nobody sends to never allocates one.
function ServerConnections:For(Player: Player)
	local Existing = ByPlayer[Player]
	if Existing and Existing:IsConnected() then
		return Existing
	end

	local Connection = Network:CreateConnection({ Target = Player })
	ByPlayer[Player] = Connection
	return Connection
end

Players.PlayerRemoving:Connect(function(Player: Player)
	local Connection = ByPlayer[Player]
	ByPlayer[Player] = nil
	if Connection then
		--> releases every subscription this player's connection was holding
		Connection:Disconnect()
	end
end)

return ServerConnections
