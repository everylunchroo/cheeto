--!nonstrict
--[[
	Network chokepoint, retired onto Cheeto's hardened buffer transport.

	GetRemote / GetFunction no longer create raw RemoteEvents/RemoteFunctions.
	They return thin proxies that preserve the legacy Roblox API
	(:FireServer / :FireClient / :FireAllClients / .OnServerEvent:Connect /
	.OnClientEvent:Connect / :InvokeServer / .OnServerInvoke) but transmit over
	the generated Cheeto modules. Each remote is its own typed Cheeto event
	(own WireId, rate limit, replay protection) carrying one `unknown` payload
	(a table.pack of the original args) so arbitrary game payloads round-trip
	losslessly.

	Payloads are packed with table.pack so arg count / trailing nils survive.

	GetBindable / GetBindableFunction / GetUnreliableEvent keep their original
	instance-backed behaviour (bindables are same-side, not remotes).
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IS_SERVER = RunService:IsServer()

-- remote name -> split module group. Keep in sync with integrations/aura-battles/split.
local EVENT_GROUP = {
	PaintTerritory = 1, MinimapData = 1, RevengeStrikeFX = 1, RollAura = 1, RegisterKill = 1, PowerGain = 1,
	UpdateCrates = 2, UpdateBalance = 2, ClanDataPacket = 2, ClanAction = 2, GetConfirmation = 2, DeathOptions = 2,
	EquipClass = 3, UpdateInventory = 3, EquipAura = 3, UpdateUI = 3, CreateClan = 3, RequestClanJoin = 3, UpdateClanUI = 3,
	-- group 4: retired direct-instance remotes (adminRemotes / ClassRemotes)
	ServerMessage = 4, GlobalMessage = 4, Spectate = 4, Track = 4, Untrack = 4, SwapRemote = 4,
	TickSync = 4, -- unreliable clock sync
}
local FUNCTION_GROUP = {
	GetCrateInfo = 1, GetBalance = 1,
	RequestClanData = 2, GetInventory = 2,
	GetClanList = 3,
}

-- Field-typed hot remotes: schema Data is a precise type pack, so the proxy passes
-- args through natively (no table.pack) for real buffer packing. Everything else
-- uses the lossless unknown-packed path.
local TYPED = {
	UpdateBalance = true, -- (f64, f64?)
	PowerGain = true,     -- f64
	RegisterKill = true,  -- empty
	TickSync = true,      -- C2S empty / S2C f64
}

-- Require the 3 generated Cheeto modules for this side. Server modules live in
-- ServerScriptService (never shipped to clients); client modules in Rep.Storage.
local nets = {}
do
	local container
	local prefix
	if IS_SERVER then
		container = game:GetService("ServerScriptService"):WaitForChild("CheetoNet")
		prefix = "Server"
	else
		container = ReplicatedStorage:WaitForChild("CheetoNet")
		prefix = "Client"
	end
	for i = 1, 4 do
		nets[i] = require(container:WaitForChild(prefix .. i))
	end
end

local Network = {}

local remoteCache = {}
local functionCache = {}

local function makeConnection(disconnect)
	return {
		Connected = true,
		Disconnect = function(self)
			self.Connected = false
			if disconnect then disconnect() end
		end,
	}
end

-- Signal-like object exposing :Connect and :Once over a raw register(fn)->disconnect.
local function makeSignal(register)
	return {
		Connect = function(_, fn)
			return makeConnection(register(fn))
		end,
		Once = function(_, fn)
			local disconnect
			local fired = false
			disconnect = register(function(...)
				if fired then return end
				fired = true
				if disconnect then disconnect() end
				fn(...)
			end)
			return makeConnection(disconnect)
		end,
	}
end

local function newEventProxy(c2s, s2c, typed)
	local proxy = {}

	if typed then
		-- native passthrough: schema types the args, real buffer packing
		function proxy:FireServer(...) c2s.Fire(...) end
		function proxy:FireClient(player, ...) s2c.Fire(player, ...) end
		function proxy:FireAllClients(...) s2c.FireAll(...) end
		proxy.OnServerEvent = makeSignal(function(fn) return c2s.On(fn) end)
		proxy.OnClientEvent = makeSignal(function(fn) return s2c.On(fn) end)
	else
		-- lossless unknown-packed: one table.pack payload, any shape survives
		function proxy:FireServer(...) c2s.Fire(table.pack(...)) end
		function proxy:FireClient(player, ...) s2c.Fire(player, table.pack(...)) end
		function proxy:FireAllClients(...) s2c.FireAll(table.pack(...)) end
		proxy.OnServerEvent = makeSignal(function(fn)
			return c2s.On(function(player, packed) fn(player, table.unpack(packed, 1, packed.n)) end)
		end)
		proxy.OnClientEvent = makeSignal(function(fn)
			return s2c.On(function(packed) fn(table.unpack(packed, 1, packed.n)) end)
		end)
	end

	return proxy
end

local function newFunctionProxy(fn)
	local proxy = {
		InvokeServer = function(_, ...)
			local packed = fn.Invoke(table.pack(...))
			if type(packed) == "table" then
				return table.unpack(packed, 1, packed.n or #packed)
			end
			return packed
		end,
	}
	return setmetatable(proxy, {
		__newindex = function(_, key, value)
			if key == "OnServerInvoke" then
				fn.On(function(player, packed)
					return table.pack(value(player, table.unpack(packed, 1, packed.n)))
				end)
			else
				rawset(proxy, key, value)
			end
		end,
	})
end

function Network:GetRemote(Name: string)
	if remoteCache[Name] then return remoteCache[Name] end
	local group = EVENT_GROUP[Name]
	assert(group, "[Network] unknown remote '" .. tostring(Name) .. "' - add it to the Cheeto schema + manifest")
	local net = nets[group]
	local proxy = newEventProxy(net[Name .. "C2S"], net[Name .. "S2C"], TYPED[Name])
	remoteCache[Name] = proxy
	return proxy
end

function Network:GetFunction(Name: string)
	if functionCache[Name] then return functionCache[Name] end
	local group = FUNCTION_GROUP[Name]
	assert(group, "[Network] unknown function '" .. tostring(Name) .. "' - add it to the Cheeto schema + manifest")
	local net = nets[group]
	local proxy = newFunctionProxy(net[Name .. "Fn"])
	functionCache[Name] = proxy
	return proxy
end

-- Bindables are same-side (not remotes) and stay instance-backed, exactly as before.
local NetworkFolder = ReplicatedStorage:WaitForChild("NetworkFolder")

function Network:GetBindable(Name: string): BindableEvent?
	if IS_SERVER then
		local Event = NetworkFolder:FindFirstChild(Name)
		if not Event then
			Event = Instance.new("BindableEvent")
			Event.Name = Name
			Event.Parent = NetworkFolder
		end
		return Event
	else
		return NetworkFolder:WaitForChild(Name, 10)
	end
end

function Network:GetBindableFunction(Name: string): BindableFunction?
	if IS_SERVER then
		local Function = NetworkFolder:FindFirstChild(Name)
		if not Function then
			Function = Instance.new("BindableFunction")
			Function.Name = Name
			Function.Parent = NetworkFolder
		end
		return Function
	else
		return NetworkFolder:WaitForChild(Name, 10)
	end
end

-- Unused by the game today; kept instance-backed for compatibility.
function Network:GetUnreliableEvent(Name: string): UnreliableRemoteEvent?
	if IS_SERVER then
		local Event = NetworkFolder:FindFirstChild(Name)
		if not Event then
			Event = Instance.new("UnreliableRemoteEvent")
			Event.Name = Name
			Event.Parent = NetworkFolder
		end
		return Event
	else
		return NetworkFolder:WaitForChild(Name, 10)
	end
end

return Network
