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

--[[
	Built EAGERLY, at module load. This looks wasteful next to building on first
	access, and the lazy version is not merely slower -- it is illegal. Resolving an
	endpoint calls WaitForChild, and doing that from inside an `__index` metamethod
	raises `attempt to yield across metamethod/C-call boundary`, then leaves the
	requiring thread in a state that produces `cannot resume non-suspended awaiting
	coroutine`. Both were observed on the first live boot.

	So every endpoint is constructed here, in ordinary code that is allowed to
	yield, and the metatable below only ever does a table lookup.
]]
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

for _, Endpoint in Network:EndpointNames() do
	local Ok, Built = pcall(function()
		if Endpoint.Kind == "function" then
			return BuildFunction(Endpoint.Name)
		end
		return BuildEvent(Endpoint.Name)
	end)

	if Ok then
		Cache[Endpoint.Name] = Built
	else
		--> One bad endpoint must not take the whole module -- and therefore every
		--> other endpoint in the game -- down with it. Loud, but survivable.
		warn(`[Packets]: could not build "{Endpoint.Name}": {Built}`)
	end
end

local Packets = {}

setmetatable(Packets, {
	--> Lookup only. Raising here is deliberate: the previous plain table returned
	--> nil for an undeclared name, so `Packets.AuraGain:FireClient(...)` failed at
	--> the call with no hint that the endpoint had never existed. GameHandler had
	--> exactly that bug, erroring on every kill that granted aura.
	__index = function(_, Name: string)
		error(
			`[Packets]: "{Name}" is not a Cheeto endpoint. Declare it in gen.js and run \`node gen.js\`.`
				.. " (Sec* and honeypot endpoints are deliberately excluded.)",
			2
		)
	end,

	__newindex = function()
		error("[Packets]: this table is generated from the Cheeto manifest; add endpoints in gen.js.", 2)
	end,
})

for Name, Built in Cache do
	rawset(Packets, Name, Built)
end

return Packets
