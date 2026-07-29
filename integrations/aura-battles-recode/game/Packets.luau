--!nonstrict
--[[
	Packets -- the game's existing packet API, backed by Cheeto.

	This deliberately keeps the EXACT surface the 29 call sites already use, so
	migrating the transport touched none of them:

		Packets.X:Fire(...)                     -- client -> server
		Packets.X:Fire(...)                     -- ON THE SERVER: broadcast to all
		Packets.X:FireClient(player, ...)       -- server -> one client
		Packets.X.OnServerEvent:Connect(fn)     -- fn(player, ...)
		Packets.X.OnClientEvent:Connect(fn)     -- fn(...)
		Packets.X.OnServerInvoke = fn           -- functions, server side
		Packets.X:Fire(...)                     -- functions, client side, returns

	Server-side `:Fire` meaning "broadcast" is not an invention: the previous
	Packet library wrote to a shared cursor and its flush picked FireAllClients on
	the server and FireServer on the client, so five server scripts already rely on
	it (ServerMessage, GlobalMessage, RevengeStrikeFX, TerritoryCells, CratesReady).

	`:FireServer` is also accepted as an alias for the client-side `:Fire`.
	Two call sites (InventoryHandler's EquipAura and ContractHandler's Jail) still
	used the RemoteEvent-era name against a library that had no such method, so
	both were erroring at runtime. Keeping the alias repairs them rather than
	leaving a landmine for the next straggler.

	Names come from the Cheeto manifest, so this module needs no list of its own --
	add an endpoint in gen.js and it appears here. Anything not in the manifest
	raises on first access rather than silently doing nothing.

	Source of truth: C:\dev\cheeto\integrations\aura-battles-recode\game\Packets.luau
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IS_SERVER = RunService:IsServer()

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

--> Built lazily: touching an endpoint requires its generated module, and a game
--> that never uses a group should never pay to load it.
local Cache: { [string]: any } = {}

local function BuildEvent(Name: string)
	local Remote = Network:GetRemote(Name)
	local Packet = { Name = Name }

	if IS_SERVER then
		--> No Target: the broadcast form, matching the old library's flush.
		function Packet:Fire(...)
			return Remote:FireAllClients(...)
		end

		function Packet:FireClient(Player: Player, ...)
			return Remote:FireClient(Player, ...)
		end

		Packet.OnServerEvent = Remote.OnServerEvent
	else
		function Packet:Fire(...)
			return Remote:FireServer(...)
		end

		Packet.FireServer = Packet.Fire
		Packet.OnClientEvent = Remote.OnClientEvent
	end

	return Packet
end

local function BuildFunction(Name: string)
	local Endpoint = Network:GetFunction(Name)
	local Packet = { Name = Name }

	if IS_SERVER then
		--> OnServerInvoke is ASSIGNED by the game (`Packets.X.OnServerInvoke = fn`),
		--> so it has to be trapped rather than stored -- the proxy underneath does
		--> the same thing for the same reason.
		setmetatable(Packet, {
			__newindex = function(self, Key, Value)
				if Key == "OnServerInvoke" then
					Endpoint.OnServerInvoke = Value
					return
				end
				rawset(self, Key, Value)
			end,
			__index = function(_, Key)
				if Key == "OnServerInvoke" then
					return Endpoint.OnServerInvoke
				end
				return nil
			end,
		})
	else
		function Packet:Fire(...)
			return Endpoint:InvokeServer(...)
		end
	end

	return Packet
end

local Packets = {}

setmetatable(Packets, {
	__index = function(_, Name: string)
		local Existing = Cache[Name]
		if Existing then
			return Existing
		end

		--> GetFunction raises for a name that is not a manifest function, so try it
		--> as an event first and fall through. Both raise for an unknown name, which
		--> is the point: a typo must not look like a working endpoint.
		local Built
		if Network:IsFunction(Name) then
			Built = BuildFunction(Name)
		else
			Built = BuildEvent(Name)
		end

		Cache[Name] = Built
		return Built
	end,

	__newindex = function()
		error("[Packets]: this table is generated from the Cheeto manifest; add endpoints in gen.js.", 2)
	end,
})

return Packets
