--!nonstrict
--[[
	Network -- Cheeto transport chokepoint.

	Same four accessors the game already calls, so no call site had to change:
	`:GetRemote` and `:GetFunction` now hand back proxies that ride Cheeto's
	buffer transport instead of RemoteEvent/RemoteFunction instances, while
	`:GetBindable`/`:GetBindableFunction` stay instance-backed (a bindable never
	crosses the network, so there is nothing to pack).

	Generated endpoints are split across four modules only because Studio
	rejects a Script.Source over 200,000 chars and every generated module
	inlines the whole Cheeto runtime. The manifest below maps a name to its
	group, and is GENERATED from gen.js -- do not hand-edit it. To add an
	endpoint, edit gen.js and run `node gen.js`; that is the only place.

	Source of truth: C:\dev\cheeto\integrations\aura-battles-recode\split\Network.luau
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IS_SERVER = RunService:IsServer()

--> name -> { Group, C2S, S2C }. A direction absent here is absent from the
--> schema, so calling it is a bug rather than a silent no-op.
--<< GENERATED MANIFEST -- do not edit, run `node gen.js` >>
local EVENTS = {
	--> group 1
	TerritoryCells = { Group = 1, S2C = true },
	TerritoryReady = { Group = 1, C2S = true },
	PaintTerritory = { Group = 1, C2S = true },
	RevengeStrikeFX = { Group = 1, S2C = true },
	RollAura = { Group = 1, S2C = true },
	RegisterKill = { Group = 1, S2C = true },
	PowerGain = { Group = 1, S2C = true },
	AuraGain = { Group = 1, S2C = true },
	EquipClass = { Group = 1, C2S = true, S2C = true },
	DeathOptions = { Group = 1, S2C = true },
	--> group 2
	UpdateUI = { Group = 2, S2C = true },
	UpdateInventory = { Group = 2, S2C = true },
	UpdateClasses = { Group = 2, S2C = true },
	EquipAura = { Group = 2, C2S = true },
	CratesReady = { Group = 2, C2S = true, S2C = true },
	--> group 3
	ClanDataPacket = { Group = 3, S2C = true },
	ClanAction = { Group = 3, C2S = true },
	CreateClan = { Group = 3, C2S = true, S2C = true },
	RequestClanJoin = { Group = 3, C2S = true },
	UpdateClanUI = { Group = 3, S2C = true },
	GetConfirmation = { Group = 3, C2S = true, S2C = true },
	Jail = { Group = 3, C2S = true },
	--> group 4
	ServerMessage = { Group = 4, S2C = true },
	GlobalMessage = { Group = 4, S2C = true },
	Spectate = { Group = 4, S2C = true },
	Track = { Group = 4, S2C = true },
	Untrack = { Group = 4, S2C = true },
	SwapRemote = { Group = 4, C2S = true },
	TickSync = { Group = 4, C2S = true, S2C = true },
	SecHello = { Group = 4, C2S = true },
	SecChallenge = { Group = 4, S2C = true },
	SecReport = { Group = 4, C2S = true },
	SecControl = { Group = 4, S2C = true },
	AdminSetPower = { Group = 4, C2S = true },
	AdminGrantCurrency = { Group = 4, C2S = true },
}

local FUNCTIONS = {
	GetBalance = 2,
	GetInventory = 2,
	GetClasses = 2,
	RequestClanData = 3,
	GetClanList = 3,
}

local CHANNELS = {
}
--<< END GENERATED MANIFEST >>

--> Kept off the shared controller connection: the anti-cheat channel is owned
--> by SecureChannel, which holds the session secret. Reachable via GetRemote
--> when explicitly named, so the detectors still work.
-->
--> The honeypots are excluded for the opposite reason: they must NOT look like
--> usable endpoints. Auto-binding them would put them in the connection API next
--> to the real routes, where a `:Send("AdminSetPower", ...)` typo would report one
--> of our own players as an exploiter.
local SECURITY_ROUTES = {
	SecHello = true,
	SecChallenge = true,
	SecReport = true,
	SecControl = true,
	AdminSetPower = true,
	AdminGrantCurrency = true,
}

local NetworkFolder = ReplicatedStorage:WaitForChild("NetworkFolder")

--[[
	Rules are registered per generated module, and requiring a module is what
	starts its receive listeners. So a rule registered AFTER the module loaded has
	a window where packets arrive with the rule still missing -- and Cheeto fails
	closed, so those packets are dropped. That is not theoretical: the first live
	boot logged `Unknown auth rule "Session", every packet on it is dropped`
	because a client fired an authed event before CheetoPolicies had run, and
	Script execution order in ServerScriptService is not ordered.

	So rules are held here and applied to each module as part of building it, and
	CheetoPolicies is required at the BOTTOM of this file -- before anything can
	call GetModule. A late registration still works (it applies to modules already
	built), but the boot path no longer depends on script ordering.
]]
local PendingAuth: { [string]: (any) -> boolean } = {}
local PendingPolicies: { [string]: (any) -> (boolean, string?) } = {}
--> Middleware is a list, not a map: several hooks can share a name.
local PendingHooks: { { Name: string, Callback: (any) -> any } } = {}

local Modules = {}
local function GetModule(Group: number)
	local Cached = Modules[Group]
	if Cached then
		return Cached
	end

	local Folder = ReplicatedStorage:WaitForChild("CheetoNet")
	local Module = if IS_SERVER
		then require(game:GetService("ServerScriptService"):WaitForChild("CheetoNet"):WaitForChild("Server" .. Group))
		else require(Folder:WaitForChild("Client" .. Group))

	Modules[Group] = Module

	--> Before this function returns, so the module cannot have processed a packet
	--> under a missing rule.
	if IS_SERVER then
		for Name, Callback in PendingAuth do
			Module.UseAuth(Name, Callback)
		end
		for Name, Callback in PendingPolicies do
			Module.Security.RegisterPolicy(Name, Callback)
		end
		for _, Entry in PendingHooks do
			Module.Use(Entry.Name, Entry.Callback)
		end
	end

	return Module
end

--[[ Signal shim -------------------------------------------------------------

	Cheeto's `.On(listener)` returns a plain disconnect function, but the game
	calls `.OnServerEvent:Connect(...)` and hands those signals to Trove, which
	expects something with `:Disconnect()`. This wraps one into the other.
]]
local function MakeSignal(Subscribe: ((...any) -> ()) -> (() -> ())?)
	local Signal = {}

	function Signal:Connect(Listener: (...any) -> ())
		if Subscribe == nil then
			error("[Network]: this event has no such direction in the schema.", 2)
		end

		local Disconnect = Subscribe(Listener)
		local Connection = { Connected = true }

		function Connection:Disconnect()
			if not self.Connected then
				return
			end
			self.Connected = false
			if type(Disconnect) == "function" then
				Disconnect()
			end
		end

		Connection.Destroy = Connection.Disconnect
		return Connection
	end

	function Signal:Once(Listener: (...any) -> ())
		local Connection
		Connection = self:Connect(function(...)
			Connection:Disconnect()
			Listener(...)
		end)
		return Connection
	end

	function Signal:Wait()
		local Thread = coroutine.running()
		local Connection
		Connection = self:Connect(function(...)
			Connection:Disconnect()
			task.spawn(Thread, ...)
		end)
		return coroutine.yield()
	end

	return Signal
end

local function Missing(Name: string, What: string): any
	return function()
		error(`[Network]: "{Name}" has no {What} direction in the schema.`, 2)
	end
end

local RemoteCache = {}
local FunctionCache = {}

local function Network_GetRemote(_, Name: string)
	local Cached = RemoteCache[Name]
	if Cached then
		return Cached
	end

	local Entry = EVENTS[Name]
	if not Entry then
		--> Loud on purpose: falling back to a raw RemoteEvent would quietly put
		--> this traffic back in the clear, which is the thing we are removing.
		error(`[Network]: "{Name}" is not in the Cheeto manifest. Add it to gen.js and regenerate.`, 2)
	end

	local Module = GetModule(Entry.Group)
	local C2S = if Entry.C2S then Module[Name .. "C2S"] else nil
	local S2C = if Entry.S2C then Module[Name .. "S2C"] else nil

	local Proxy = {}

	if IS_SERVER then
		Proxy.FireClient = if S2C
			then function(_, Player: Player, ...)
				return S2C.Fire(Player, ...)
			end
			else Missing(Name, "server-to-client")
		Proxy.FireAllClients = if S2C
			then function(_, ...)
				return S2C.FireAll(...)
			end
			else Missing(Name, "server-to-client")
		Proxy.OnServerEvent = MakeSignal(if C2S then C2S.On else nil)
	else
		Proxy.FireServer = if C2S
			then function(_, ...)
				return C2S.Fire(...)
			end
			else Missing(Name, "client-to-server")
		Proxy.OnClientEvent = MakeSignal(if S2C then S2C.On else nil)
	end

	Proxy.Name = Name
	RemoteCache[Name] = Proxy
	return Proxy
end

local function Network_GetFunction(_, Name: string)
	local Cached = FunctionCache[Name]
	if Cached then
		return Cached
	end

	local Group = FUNCTIONS[Name]
	if not Group then
		error(`[Network]: "{Name}" is not in the Cheeto manifest. Add it to gen.js and regenerate.`, 2)
	end

	local Endpoint = GetModule(Group)[Name .. "Fn"]
	local Proxy = { Name = Name }

	if IS_SERVER then
		--> `OnServerInvoke = f` is an assignment in the game code, so the
		--> handler has to be trapped by __newindex rather than stored. Only one
		--> listener is ever registered: reassigning replaces the handler, which
		--> is what a real RemoteFunction does.
		local Registered = false
		setmetatable(Proxy, {
			__newindex = function(self, Key, Value)
				if Key == "OnServerInvoke" then
					rawset(self, "_Handler", Value)
					if not Registered then
						Registered = true
						Endpoint.On(function(Player: Player, ...)
							local Handler = rawget(Proxy, "_Handler")
							if Handler then
								return Handler(Player, ...)
							end
							return nil
						end)
					end
					return
				end
				rawset(self, Key, Value)
			end,
			__index = function(self, Key)
				if Key == "OnServerInvoke" then
					return rawget(self, "_Handler")
				end
				return nil
			end,
		})
	else
		function Proxy:InvokeServer(...)
			return Endpoint.Invoke(...)
		end
	end

	FunctionCache[Name] = Proxy
	return Proxy
end

--[[
	Middleware, fanned out across every generated module and recorded so a module
	built later picks it up too -- same ordering guarantee as policies and auth.

	The hook that matters here is "Validate": it runs AFTER deserialization and can
	reject, which is the only point where a constraint about the packet's CONTENT can
	be enforced. Policies run before the payload exists.
]]
local function Network_Use(_, Name: string, Callback: (any) -> any)
	table.insert(PendingHooks, { Name = Name, Callback = Callback })

	local Releases = {}
	for _, Module in Modules do
		table.insert(Releases, Module.Use(Name, Callback))
	end

	return function()
		for Index = #PendingHooks, 1, -1 do
			if PendingHooks[Index].Callback == Callback then
				table.remove(PendingHooks, Index)
			end
		end
		for _, Release in Releases do
			Release()
		end
		table.clear(Releases)
	end
end

--> Lets a caller tell an event from a function without catching an error, which
--> the Packets shim needs to pick the right adapter for a name.
--> Every endpoint the game may legitimately reach, for callers that need to build
--> an adapter per endpoint up front rather than on demand. Excludes the anti-cheat
--> channel and the honeypots: a honeypot must never look like a usable endpoint.
local function Network_EndpointNames(): { { Name: string, Kind: string } }
	local List = {}
	for Name in EVENTS do
		if not SECURITY_ROUTES[Name] then
			table.insert(List, { Name = Name, Kind = "event" })
		end
	end
	for Name in FUNCTIONS do
		table.insert(List, { Name = Name, Kind = "function" })
	end
	return List
end

local function Network_IsFunction(_, Name: string): boolean
	return FUNCTIONS[Name] ~= nil
end

local function Network_IsEvent(_, Name: string): boolean
	return EVENTS[Name] ~= nil
end

--> State channels are read through the same accessor style so a plain
--> LocalScript can reach them without waiting on controller injection.
local function Network_GetChannel(_, Name: string)
	local Group = CHANNELS[Name]
	if not Group then
		error(`[Network]: "{Name}" is not a Cheeto state channel.`, 2)
	end
	return GetModule(Group)[Name]
end

--[[ Controller connections --------------------------------------------------

	Cheeto's `Connection` wants one object per route exposing `Fire`/`On`, but a
	route here is two schema entries (NameC2S and NameS2C) living in a generated
	module. These adapters glue the pair back together so a controller can say
	`connection:Send("EquipAura", name)` and `connection:On("RollAura", fn)`
	against the same friendly name.

	Every manifest entry is bound by default: a controller should not have to be
	registered anywhere to talk on a route it already knows the name of.
]]

local function BuildRoutes(Only: { [string]: boolean }?)
	local Routes = {}

	for Name, Entry in EVENTS do
		if Only and not Only[Name] then
			continue
		end
		if not Only and SECURITY_ROUTES[Name] then
			continue
		end

		local Module = GetModule(Entry.Group)
		local C2S = if Entry.C2S then Module[Name .. "C2S"] else nil
		local S2C = if Entry.S2C then Module[Name .. "S2C"] else nil
		local Route = {}

		if IS_SERVER then
			--> S2C.Fire is (Player, ...), which is exactly what Connection:Send
			--> feeds it when the connection carries a Target.
			if S2C then
				Route.Fire = S2C.Fire
				Route.FireAll = S2C.FireAll
			end
			if C2S then
				Route.On = C2S.On
			end
		else
			if C2S then
				Route.Fire = C2S.Fire
			end
			if S2C then
				Route.On = S2C.On
			end
		end

		if next(Route) ~= nil then
			Routes[Name] = Route
		end
	end

	for Name, Group in FUNCTIONS do
		if Only and not Only[Name] then
			continue
		end
		local Endpoint = GetModule(Group)[Name .. "Fn"]
		Routes[Name] = if IS_SERVER then { On = Endpoint.On } else { Invoke = Endpoint.Invoke }
	end

	return Routes
end

local function BuildState(Only: { [string]: boolean }?)
	local State = {}
	for Name, Group in CHANNELS do
		if Only and not Only[Name] then
			continue
		end
		State[Name] = GetModule(Group)[Name]
	end
	return State
end

--> Policy rules live per generated module, so a rule has to be registered on
--> every group. This matters more than it looks: an event that declares a Policy
--> the server never registered has EVERY packet dropped, so a missed
--> registration fails closed and silently.
local GROUP_COUNT = 4

--> Recorded first so a module built later picks the rule up in GetModule, then
--> applied to whatever is already built. Registering before any module exists is
--> the normal case and costs nothing.
local function Network_RegisterPolicy(_, Name: string, Callback: (any) -> (boolean, string?))
	PendingPolicies[Name] = Callback
	for _, Module in Modules do
		Module.Security.RegisterPolicy(Name, Callback)
	end
end

--> Same per-module story as policies, and the same failure mode: an event with
--> `Auth: "X"` and no registered rule X drops every packet on that event.
local function Network_UseAuth(_, Name: string, Callback: (any) -> boolean)
	PendingAuth[Name] = Callback
	for _, Module in Modules do
		Module.UseAuth(Name, Callback)
	end
end

--> Kill switches are per module too, so a name has to be killed on all of them or
--> the event stays live in whichever group actually carries it.
local function Network_Kill(_, Name: string, Reason: string?)
	for Group = 1, GROUP_COUNT do
		GetModule(Group).Security.Kill(Name, Reason)
	end
end

local function Network_Unkill(_, Name: string)
	for Group = 1, GROUP_COUNT do
		GetModule(Group).Security.Unkill(Name)
	end
end

--> Violation reporting is a hook per module, so a single listener has to be
--> attached to each. Returns one disconnect that releases all of them.
local function Network_OnViolation(_, Callback: (any) -> ())
	local Releases = {}
	for Group = 1, GROUP_COUNT do
		table.insert(Releases, GetModule(Group).Security.OnViolation(Callback))
	end

	return function()
		for _, Release in Releases do
			Release()
		end
		table.clear(Releases)
	end
end

--> Client-side tamper probes. One module runs them; they watch the environment,
--> not a particular event, so starting them per group would just duplicate work.
local function Network_StartClientShield()
	GetModule(1).Security.StartClientShield()
end

local AllRoutes, AllState

--> Target is the player for a per-player server connection; omit it on the
--> client and for server-wide broadcast connections.
local function Network_CreateConnection(_, Options: { Target: any?, Only: { string }? }?)
	Options = Options or {}

	local Only: { [string]: boolean }? = nil
	if Options.Only then
		Only = {}
		for _, Name in Options.Only do
			Only[Name] = true
		end
	end

	--> The server builds one connection per player, so the adapter tables are
	--> built once and shared; Connection.new clones them and only Target differs.
	local Routes, State
	if Only then
		Routes, State = BuildRoutes(Only), BuildState(Only)
	else
		if not AllRoutes then
			AllRoutes, AllState = BuildRoutes(nil), BuildState(nil)
		end
		Routes, State = AllRoutes, AllState
	end

	--> Connection.new is the same RuntimeSupport function in every generated
	--> module, so which group supplies it does not matter.
	return GetModule(1).Connection.new({
		Target = Options.Target,
		Routes = Routes,
		State = State,
	})
end

local Network = {}

Network.GetRemote = Network_GetRemote
Network.GetFunction = Network_GetFunction
Network.GetChannel = Network_GetChannel
Network.CreateConnection = Network_CreateConnection
Network.IsFunction = Network_IsFunction
Network.IsEvent = Network_IsEvent
Network.EndpointNames = Network_EndpointNames
Network.RegisterPolicy = Network_RegisterPolicy
Network.UseAuth = Network_UseAuth
Network.Use = Network_Use
Network.Kill = Network_Kill
Network.Unkill = Network_Unkill
Network.OnViolation = Network_OnViolation
Network.StartClientShield = Network_StartClientShield

--> Bindables never leave the machine, so they stay real instances.
local function InstanceAccessor(ClassName: string)
	return function(_, Name: string)
		if IS_SERVER then
			local Existing = NetworkFolder:FindFirstChild(Name)
			if not Existing then
				Existing = Instance.new(ClassName)
				Existing.Name = Name
				Existing.Parent = NetworkFolder
			end
			return Existing
		end
		return NetworkFolder:WaitForChild(Name, 10)
	end
end

Network.GetBindable = InstanceAccessor("BindableEvent")
Network.GetBindableFunction = InstanceAccessor("BindableFunction")

--> Nothing uses this any more (TickModule.Sync became the TickSync event), but
--> the accessor stays so an unmigrated caller fails loudly instead of silently.
function Network:GetUnreliableEvent(Name: string): never
	error(`[Network]: GetUnreliableEvent("{Name}") is retired; declare it in gen.js as Type: Unreliable.`, 2)
end

--[[
	Policies and auth rules are registered HERE rather than by a standalone Script,
	because ServerScriptService gives no ordering guarantee and a rule that lands
	after its module has started listening drops real packets (fail-closed).
	Requiring it at the bottom of this module means the rules are in PendingAuth /
	PendingPolicies before anything can reach GetModule.

	CheetoPolicies takes Network as an argument instead of requiring it, which is
	what keeps this from being a cycle.
]]
if IS_SERVER then
	local Policies = game:GetService("ServerScriptService"):FindFirstChild("CheetoPolicies")
	if Policies and Policies:IsA("ModuleScript") then
		local Ok, Err = pcall(function()
			require(Policies)(Network)
		end)
		if not Ok then
			--> Loud: with no rules registered, every authed or policied event drops
			--> every packet, and the symptom is "that feature stopped working".
			warn(`[Network]: CheetoPolicies failed to register -- authed events will drop. {Err}`)
		end
	else
		warn("[Network]: ServerScriptService.CheetoPolicies (ModuleScript) is missing; authed events will drop.")
	end

	--> The server OWNS the transport remotes -- each generated module creates its
	--> own pair on load. Loading lazily meant a client that touched group 3 before
	--> anything on the server did would sit on
	--> `WaitForChild("ABRNet3_CHEETO_RELIABLE_REMOTE")` forever, because the object
	--> it was waiting for is created by the very module nobody had required. So the
	--> server builds all four up front. This runs AFTER the rules are registered
	--> above, which is what makes GetModule apply them.
	for Group = 1, GROUP_COUNT do
		GetModule(Group)
	end
end

return Network
