--!nonstrict
--[[
	Native Cheeto transport facade for OLD GAME / Server Admin.

	The generated manifest gives every surface a distinct wire id and policy.
	This module keeps the old RemoteEvent/RemoteFunction calling style while the
	game is migrated, but never falls back to a raw Roblox remote and never sends
	an endpoint name inside a shared payload.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local IS_SERVER = RunService:IsServer()
local Manifest = require(script:WaitForChild("Manifest"))

local PendingAuth = {}
local PendingPolicies = {}
local PendingHooks = {}
local Modules = {}

local function getModule(group)
	local cached = Modules[group]
	if cached then
		return cached
	end

	local module
	if IS_SERVER then
		module = require(ServerScriptService:WaitForChild("CheetoServer"):WaitForChild("Server" .. group))
	else
		module = require(script:WaitForChild("Client" .. group))
	end
	Modules[group] = module

	if IS_SERVER then
		for name, callback in PendingAuth do
			module.UseAuth(name, callback)
		end
		for name, callback in PendingPolicies do
			module.Security.RegisterPolicy(name, callback)
		end
	end
	for _, entry in PendingHooks do
		module.Use(entry.Name, entry.Callback)
	end

	return module
end

local function pack(...)
	return table.pack(...)
end

local function unpackPacket(packet)
	if type(packet) ~= "table" then
		return packet
	end
	return table.unpack(packet, 1, packet.n or #packet)
end

local function missing(name, direction)
	return function()
		error(string.format('[CheetoNetwork] "%s" has no %s direction.', name, direction), 2)
	end
end

local function connectionObject(disconnect)
	local object = { Connected = true }
	function object:Disconnect()
		if not self.Connected then
			return
		end
		self.Connected = false
		if type(disconnect) == "function" then
			disconnect()
		end
	end
	object.Destroy = object.Disconnect
	return object
end

local function signal(subscribe, transform)
	local object = {}
	function object:Connect(listener)
		if not subscribe then
			error("[CheetoNetwork] this endpoint has no matching receive direction.", 2)
		end
		local disconnect = subscribe(function(...)
			if transform then
				transform(listener, ...)
			else
				listener(...)
			end
		end)
		return connectionObject(disconnect)
	end
	function object:Once(listener)
		local connection
		connection = self:Connect(function(...)
			connection:Disconnect()
			listener(...)
		end)
		return connection
	end
	function object:Wait()
		local thread = coroutine.running()
		local connection
		connection = self:Connect(function(...)
			connection:Disconnect()
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end
	-- Roblox keeps these lowercase aliases for older assets; several original
	-- Server Admin tools still call them.
	object.connect = object.Connect
	object.once = object.Once
	object.wait = object.Wait
	return object
end

local EventCache = {}
local FunctionCache = {}
local ChannelCache = {}

local Network = {
	Manifest = Manifest,
	IsServer = IS_SERVER,
	BoundFunctions = {},
}

local function eventProxy(name)
	if EventCache[name] then
		return EventCache[name]
	end
	local spec = Manifest.Events[name]
	if not spec or spec.Honeypot then
		error(string.format('[CheetoNetwork] "%s" is not a legitimate event.', tostring(name)), 2)
	end

	local module = getModule(spec.Group)
	local c2s = spec.C2S and module[name .. "C2S"] or nil
	local s2c = spec.S2C and module[name .. "S2C"] or nil
	local proxy = {
		Name = name,
		ClassName = "RemoteEvent",
	}

	function proxy:IsA(className)
		return className == "RemoteEvent" or className == "Instance"
	end

	if IS_SERVER then
		proxy.FireClient = if s2c
			then function(_, player, ...)
				if spec.Packed then
					return s2c.Fire(player, pack(...))
				end
				return s2c.Fire(player, ...)
			end
			else missing(name, "server-to-client")
		proxy.FireAllClients = if s2c
			then function(_, ...)
				if spec.Packed then
					return s2c.FireAll(pack(...))
				end
				return s2c.FireAll(...)
			end
			else missing(name, "server-to-client")
		proxy.OnServerEvent = signal(
			c2s and c2s.On,
			if spec.Packed
				then function(listener, player, packet)
					listener(player, unpackPacket(packet))
				end
				else nil
		)
	else
		proxy.FireServer = if c2s
			then function(_, ...)
				local endpoint = if spec.Predict and c2s.Predict then c2s.Predict else c2s.Fire
				if spec.Packed then
					return endpoint(pack(...))
				end
				return endpoint(...)
			end
			else missing(name, "client-to-server")
		proxy.Fire = proxy.FireServer
		proxy.OnClientEvent = signal(
			s2c and s2c.On,
			if spec.Packed
				then function(listener, packet)
					listener(unpackPacket(packet))
				end
				else nil
		)
	end

	EventCache[name] = proxy
	return proxy
end

local function functionProxy(name)
	if FunctionCache[name] then
		return FunctionCache[name]
	end
	local spec = Manifest.Functions[name]
	if not spec then
		error(string.format('[CheetoNetwork] "%s" is not a function.', tostring(name)), 2)
	end
	local endpoint = getModule(spec.Group)[name .. "Fn"]
	local proxy = { Name = name, ClassName = "RemoteFunction" }
	local registered = false
	local reverseConnection

	function proxy:IsA(className)
		return className == "RemoteFunction" or className == "Instance"
	end

	if IS_SERVER then
		proxy.InvokeClient = if spec.Reverse
			then function(_, player, ...)
				eventProxy(spec.Reverse):FireClient(player, ...)
				return nil
			end
			else missing(name, "server-to-client invoke")
		setmetatable(proxy, {
			__newindex = function(self, key, value)
				if key ~= "OnServerInvoke" then
					rawset(self, key, value)
					return
				end
				rawset(self, "_handler", value)
				Network.BoundFunctions[name] = value ~= nil
				script:SetAttribute("BoundFunction_" .. name, value ~= nil)
				if registered then
					return
				end
				registered = true
				endpoint.On(function(player, packet)
					script:SetAttribute("LastFunctionCall", name)
					script:SetAttribute(
						"FunctionCalls_" .. name,
						(script:GetAttribute("FunctionCalls_" .. name) or 0) + 1
					)
					local handler = rawget(proxy, "_handler")
					if not handler then
						return pack(nil)
					end
					local result = pack(handler(player, unpackPacket(packet)))
					local first = result[1]
					script:SetAttribute(
						"LastFunctionReturn",
						string.format("%s:%s:%d", name, typeof(first), if type(first) == "string" then #first else 0)
					)
					script:SetAttribute(
						"FunctionReturn_" .. name,
						string.format("%s:%d", typeof(first), if type(first) == "string" then #first else 0)
					)
					return if spec.DirectReturn then result[1] else result
				end)
			end,
			__index = function(self, key)
				if key == "OnServerInvoke" then
					return rawget(self, "_handler")
				end
				return nil
			end,
		})
	else
		function proxy:InvokeServer(...)
			return unpackPacket(endpoint.Invoke(pack(...)))
		end
		proxy.Invoke = proxy.InvokeServer
		setmetatable(proxy, {
			__newindex = function(self, key, value)
				if key ~= "OnClientInvoke" then
					rawset(self, key, value)
					return
				end
				rawset(self, "_clientHandler", value)
				if reverseConnection then
					reverseConnection:Disconnect()
					reverseConnection = nil
				end
				if value and spec.Reverse then
					reverseConnection = eventProxy(spec.Reverse).OnClientEvent:Connect(function(...)
						local handler = rawget(proxy, "_clientHandler")
						if handler then
							task.spawn(handler, ...)
						end
					end)
				end
			end,
			__index = function(self, key)
				if key == "OnClientInvoke" then
					return rawget(self, "_clientHandler")
				end
				return nil
			end,
		})
	end

	FunctionCache[name] = proxy
	return proxy
end

local function channelProxy(name)
	if ChannelCache[name] then
		return ChannelCache[name]
	end
	local spec = Manifest.Channels[name]
	if not spec then
		error(string.format('[CheetoNetwork] "%s" is not a state channel.', tostring(name)), 2)
	end
	local endpoint = getModule(spec.Group)[name]
	local proxy = { Name = name, ClassName = "CheetoStateChannel" }
	if IS_SERVER then
		function proxy:FireClient(player, ...)
			return endpoint.SetPlayer(player, pack(...))
		end
		function proxy:FireAllClients(...)
			return endpoint.SetAll(pack(...))
		end
		function proxy:PatchClient(player, patch)
			return endpoint.PatchPlayer(player, patch)
		end
		function proxy:PatchAllClients(patch)
			return endpoint.PatchAll(patch)
		end
	else
		proxy.OnClientEvent = signal(endpoint.On, function(listener, packet)
			listener(unpackPacket(packet))
		end)
		proxy.OnState = endpoint.On
		proxy.Get = endpoint.Get
		proxy.Version = endpoint.Version
	end
	ChannelCache[name] = proxy
	return proxy
end

local function descriptorProxy(descriptor)
	if descriptor.Kind == "event" then
		return eventProxy(descriptor.Name)
	elseif descriptor.Kind == "function" then
		return functionProxy(descriptor.Name)
	end
	return channelProxy(descriptor.Name)
end

local treeSpec = { Children = {} }
local function addTree(kind, routes)
	for name, spec in routes do
		if spec.Tree and not spec.Honeypot then
			local node = treeSpec
			for index, segment in spec.Tree do
				node.Children[segment] = node.Children[segment] or { Children = {} }
				node = node.Children[segment]
				if index == #spec.Tree then
					node.Descriptor = { Kind = kind, Name = name }
				end
			end
		end
	end
end
addTree("event", Manifest.Events)
addTree("function", Manifest.Functions)
addTree("channel", Manifest.Channels)

local function makeTree(node, name)
	local cache = {}
	local attributes = {}
	local object = { Name = name or "CheetoNetwork", ClassName = "Folder" }
	local function resolve(childName)
		if cache[childName] then
			return cache[childName]
		end
		local child = node.Children[childName]
		if not child then
			return nil
		end
		local value = if child.Descriptor then descriptorProxy(child.Descriptor) else makeTree(child, childName)
		cache[childName] = value
		return value
	end
	function object:WaitForChild(childName)
		local child = resolve(childName)
		if not child then
			error(string.format('[CheetoNetwork] "%s" has no child "%s".', tostring(name), tostring(childName)), 2)
		end
		return child
	end
	function object:FindFirstChild(childName)
		return resolve(childName)
	end
	function object:GetChildren()
		local out = {}
		for childName in node.Children do
			table.insert(out, resolve(childName))
		end
		return out
	end
	function object:GetAttribute(attributeName)
		return attributes[attributeName]
	end
	function object:SetAttribute(attributeName, value)
		attributes[attributeName] = value
	end
	function object:IsA(className)
		return className == "Folder" or className == "Instance"
	end
	return setmetatable(object, {
		__index = function(self, key)
			return rawget(self, key) or resolve(key)
		end,
	})
end

local rootTree = makeTree(treeSpec, "CheetoNetwork")
for key, value in rootTree do
	Network[key] = value
end
setmetatable(Network, getmetatable(rootTree))

function Network:GetRemote(name)
	return eventProxy(name)
end

function Network:GetFunction(name)
	return functionProxy(name)
end

function Network:GetChannel(name)
	return channelProxy(name)
end

function Network:GetModule(group)
	return getModule(group)
end

function Network:ForEachModule(callback)
	for group = 1, Manifest.GroupCount do
		callback(getModule(group), group)
	end
end

function Network:RegisterPolicy(name, callback)
	PendingPolicies[name] = callback
	for _, module in Modules do
		module.Security.RegisterPolicy(name, callback)
	end
end

function Network:UseAuth(name, callback)
	PendingAuth[name] = callback
	for _, module in Modules do
		module.UseAuth(name, callback)
	end
end

function Network:Use(name, callback)
	table.insert(PendingHooks, { Name = name, Callback = callback })
	local releases = {}
	for _, module in Modules do
		table.insert(releases, module.Use(name, callback))
	end
	return function()
		for index = #PendingHooks, 1, -1 do
			if PendingHooks[index].Callback == callback then
				table.remove(PendingHooks, index)
			end
		end
		for _, release in releases do
			release()
		end
	end
end

function Network:Kill(name, reason)
	local spec = Manifest.Events[name] or Manifest.Functions[name] or Manifest.Channels[name]
	if not spec then
		error(string.format('[CheetoNetwork] unknown kill-switch route "%s".', tostring(name)), 2)
	end
	getModule(spec.Group).Security.Kill(name, reason)
end

function Network:Unkill(name)
	local spec = Manifest.Events[name] or Manifest.Functions[name] or Manifest.Channels[name]
	if spec then
		getModule(spec.Group).Security.Unkill(name)
	end
end

function Network:OnViolation(callback)
	local releases = {}
	for group = 1, Manifest.GroupCount do
		table.insert(releases, getModule(group).Security.OnViolation(callback))
	end
	return function()
		for _, release in releases do
			release()
		end
	end
end

function Network:StartClientShield()
	if not IS_SERVER then
		getModule(1).Security.StartClientShield()
	end
end

local function buildRoutes(only)
	local routes = {}
	for name, spec in Manifest.Events do
		if not spec.Honeypot and not Manifest.SecurityRoutes[name] and (not only or only[name]) then
			local module = getModule(spec.Group)
			local route = {}
			if IS_SERVER then
				if spec.S2C then
					route.Fire = function(player, ...)
						eventProxy(name):FireClient(player, ...)
					end
					route.FireAll = function(...)
						eventProxy(name):FireAllClients(...)
					end
				end
				if spec.C2S then
					route.On = module[name .. "C2S"].On
				end
			else
				if spec.C2S then
					route.Fire = module[name .. "C2S"].Fire
				end
				if spec.S2C then
					route.On = module[name .. "S2C"].On
				end
			end
			routes[name] = route
		end
	end
	for name, spec in Manifest.Functions do
		if not only or only[name] then
			local endpoint = getModule(spec.Group)[name .. "Fn"]
			routes[name] = if IS_SERVER then { On = endpoint.On } else { Invoke = endpoint.Invoke }
		end
	end
	return routes
end

function Network:CreateConnection(options)
	options = options or {}
	local only
	if options.Only then
		only = {}
		for _, name in options.Only do
			only[name] = true
		end
	end
	local state = {}
	for name, spec in Manifest.Channels do
		if not only or only[name] then
			state[name] = getModule(spec.Group)[name]
		end
	end
	return getModule(1).Connection.new({
		Target = options.Target,
		Routes = buildRoutes(only),
		State = state,
	})
end

local probeCounter = 0
local pendingProbes = { Ping = {}, Fps = {} }
local probeBound = false

local function bindProbeReplies()
	if probeBound or not IS_SERVER then
		return
	end
	probeBound = true
	eventProxy("System_PingReply").OnServerEvent:Connect(function(player, id, value)
		local entry = pendingProbes.Ping[player] and pendingProbes.Ping[player][id]
		if entry then
			entry.Signal:Fire(value)
		end
	end)
	eventProxy("System_FpsReply").OnServerEvent:Connect(function(player, id, value)
		local entry = pendingProbes.Fps[player] and pendingProbes.Fps[player][id]
		if entry then
			entry.Signal:Fire(value)
		end
	end)
end

function Network:ProbeClient(player, kind, timeoutSeconds)
	assert(IS_SERVER, "ProbeClient is server-only")
	assert(kind == "Ping" or kind == "Fps", "ProbeClient kind must be Ping or Fps")
	bindProbeReplies()
	probeCounter = (probeCounter + 1) % 2147483647
	if probeCounter == 0 then
		probeCounter = 1
	end
	local id = probeCounter
	local signalObject = Instance.new("BindableEvent")
	pendingProbes[kind][player] = pendingProbes[kind][player] or {}
	pendingProbes[kind][player][id] = { Signal = signalObject }
	eventProxy("System_" .. kind .. "Probe"):FireClient(player, id, os.clock())
	task.delay(timeoutSeconds or 5, function()
		local entry = pendingProbes[kind][player] and pendingProbes[kind][player][id]
		if entry then
			entry.Signal:Fire(nil)
		end
	end)
	local value = signalObject.Event:Wait()
	pendingProbes[kind][player][id] = nil
	signalObject:Destroy()
	return value
end

function Network:RegisterTool(player, tool, ttl)
	assert(IS_SERVER, "RegisterTool is server-only")
	assert(typeof(player) == "Instance" and player:IsA("Player"), "RegisterTool requires a Player")
	assert(typeof(tool) == "Instance" and tool:IsA("Tool"), "RegisterTool requires a Tool")
	local module = getModule(5)
	local duration = ttl or 300
	local handle = module.Handles.Register(tool, player, os.clock() + duration)
	local capability = module.Handles.IssueCapability(tool, player, { Use = true }, duration)
	tool:SetAttribute("CheetoHandle", handle)
	tool:SetAttribute("CheetoCapability", capability)
	tool:SetAttribute("CheetoCapabilityExpiresAt", workspace:GetServerTimeNow() + duration)
	return handle, capability
end

function Network:ResolveTool(player, handle, capability)
	local module = getModule(5)
	local byHandle = module.Handles.Resolve(handle, player)
	local byCapability = module.Handles.ValidateCapability(capability, player, "Use")
	local function hasCurrentCredentials(candidate)
		return typeof(candidate) == "Instance"
			and candidate:IsA("Tool")
			and candidate:GetAttribute("CheetoHandle") == handle
			and candidate:GetAttribute("CheetoCapability") == capability
			and type(candidate:GetAttribute("CheetoCapabilityExpiresAt")) == "number"
			and candidate:GetAttribute("CheetoCapabilityExpiresAt") > workspace:GetServerTimeNow()
	end
	if byHandle and byHandle == byCapability and hasCurrentCredentials(byHandle) then
		return byHandle
	end

	-- ModuleScript state is isolated between Luau VMs (for example, Scripts
	-- under different Actors). Tool credentials are also written by the server
	-- onto the authoritative Tool instance, so resolve those exact credentials
	-- inside only this player's server-owned containers as a cross-VM fallback.
	-- Client-side attribute edits never change these server values.
	if not IS_SERVER or typeof(player) ~= "Instance" or not player:IsA("Player") then
		return nil
	end
	if type(handle) ~= "number" or type(capability) ~= "number" then
		return nil
	end
	local backpack = player:FindFirstChildOfClass("Backpack")
	for _, container in { backpack, player.Character } do
		if container then
			for _, candidate in container:GetDescendants() do
				if
					candidate:IsA("Tool")
					and candidate:GetAttribute("CheetoHandle") == handle
					and candidate:GetAttribute("CheetoCapability") == capability
					and hasCurrentCredentials(candidate)
				then
					return candidate
				end
			end
		end
	end
	return nil
end

-- Tool remotes are multiplexed by action, not by a client-supplied remote
-- name. The server-issued object handle and capability select the exact Tool;
-- the generated ToolCapability policy validates both before dispatch.
local TOOL_EVENT_ROUTES = {
	Action = "Tool_Action",
	Aim = "Tool_Aim",
	CharacterSound = "Tool_CharacterSound",
	CharacterSoundEvent = "Tool_CharacterSound",
	Click = "Tool_Click",
	Input = "Tool_Input",
	Mouse1 = "Tool_Click",
	MousePos = "Tool_MousePosition",
	MousePosition = "Tool_MousePosition",
	Remote = "Tool_Action",
	RevoltEvent = "Tool_Action",
	SetIcon = "Tool_SetIcon",
	SpawnSkeleton = "Tool_Action",
}

local TOOL_FUNCTION_ROUTES = {
	ChangeText = "Tool_ChangeText",
	ServerControl = "Tool_ServerControl",
	ServerEndpoint = "Tool_SyncAPI",
	SyncAPI = "Tool_SyncAPI",
}

local TOOL_CLIENT_RPC_ROUTES = {
	ClientControl = { Request = "Tool_ClientControlRequest", Reply = "Tool_ClientControlReply" },
	MouseLoc = { Request = "Tool_MouseLocationRequest", Reply = "Tool_MouseLocationReply" },
	MouseLocation = { Request = "Tool_MouseLocationRequest", Reply = "Tool_MouseLocationReply" },
}

local ToolEventCache = setmetatable({}, { __mode = "k" })
local ToolFunctionCache = setmetatable({}, { __mode = "k" })
local ToolEventDispatchers = {}
local ToolFunctionDispatchers = {}
local ToolClientRpcState = {}

local function toolOwner(tool)
	for _, player in Players:GetPlayers() do
		local backpack = player:FindFirstChildOfClass("Backpack")
		if
			(player.Character and tool:IsDescendantOf(player.Character))
			or (backpack and tool:IsDescendantOf(backpack))
		then
			return player
		end
	end
	return nil
end

local function toolCredentials(tool, shouldWait)
	local handle = tool:GetAttribute("CheetoHandle")
	local capability = tool:GetAttribute("CheetoCapability")
	if IS_SERVER and (type(handle) ~= "number" or type(capability) ~= "number") then
		local owner = toolOwner(tool)
		if owner then
			handle, capability = Network:RegisterTool(owner, tool)
		end
	end

	if shouldWait and (type(handle) ~= "number" or type(capability) ~= "number") then
		local deadline = os.clock() + 10
		repeat
			task.wait()
			handle = tool:GetAttribute("CheetoHandle")
			capability = tool:GetAttribute("CheetoCapability")
		until (type(handle) == "number" and type(capability) == "number") or os.clock() >= deadline or not tool.Parent
	end
	return handle, capability
end

local function toolEventDispatcher(route)
	local state = ToolEventDispatchers[route]
	if state then
		return state
	end
	state = { Listeners = setmetatable({}, { __mode = "k" }) }
	ToolEventDispatchers[route] = state
	eventProxy(route).OnServerEvent:Connect(function(player, handle, capability, ...)
		local tool = Network:ResolveTool(player, handle, capability)
		local listeners = tool and state.Listeners[tool]
		if not listeners then
			return
		end
		for listener in listeners do
			listener(player, ...)
		end
	end)
	return state
end

local function subscribeToolEvent(route, tool, listener)
	if IS_SERVER then
		local state = toolEventDispatcher(route)
		local listeners = state.Listeners[tool]
		if not listeners then
			listeners = {}
			state.Listeners[tool] = listeners
		end
		listeners[listener] = true
		return function()
			listeners[listener] = nil
		end
	end

	local connection = eventProxy(route).OnClientEvent:Connect(function(handle, ...)
		if handle == tool:GetAttribute("CheetoHandle") then
			listener(...)
		end
	end)
	return function()
		connection:Disconnect()
	end
end

local function makeToolEvent(tool, kind, route)
	local spec = Manifest.Events[route]
	assert(spec and not spec.Honeypot, string.format("unknown Cheeto tool event route %s", tostring(route)))
	local proxy = { Name = kind, ClassName = "RemoteEvent" }
	function proxy:IsA(className)
		return className == "RemoteEvent" or className == "UnreliableRemoteEvent" or className == "Instance"
	end
	if IS_SERVER then
		proxy.OnServerEvent = signal(if spec.C2S
			then function(listener)
				return subscribeToolEvent(route, tool, listener)
			end
			else nil)
		proxy.FireClient = if spec.S2C
			then function(_, player, ...)
				local handle = toolCredentials(tool, false)
				if type(handle) ~= "number" or toolOwner(tool) ~= player then
					return nil
				end
				return eventProxy(route):FireClient(player, handle, ...)
			end
			else missing(kind, "server-to-client")
		proxy.FireAllClients = if spec.S2C
			then function(_, ...)
				local owner = toolOwner(tool)
				if owner then
					return proxy:FireClient(owner, ...)
				end
				return nil
			end
			else missing(kind, "server-to-client")
	else
		proxy.FireServer = if spec.C2S
			then function(_, ...)
				local handle, capability = toolCredentials(tool, true)
				if type(handle) ~= "number" or type(capability) ~= "number" then
					error("[CheetoNetwork] tool authority was not issued before FireServer.", 2)
				end
				return eventProxy(route):FireServer(handle, capability, ...)
			end
			else missing(kind, "client-to-server")
		proxy.Fire = proxy.FireServer
		proxy.OnClientEvent = signal(if spec.S2C
			then function(listener)
				return subscribeToolEvent(route, tool, listener)
			end
			else nil)
	end
	return proxy
end

function Network:GetToolEvent(tool, kind)
	assert(typeof(tool) == "Instance" and tool:IsA("Tool"), "GetToolEvent requires a Tool")
	kind = tostring(kind)
	local route = TOOL_EVENT_ROUTES[kind] or (Manifest.Events[kind] and kind)
	assert(route, string.format('no Cheeto tool event mapping exists for "%s"', kind))
	local cache = ToolEventCache[tool]
	if not cache then
		cache = {}
		ToolEventCache[tool] = cache
	end
	if not cache[kind] then
		cache[kind] = makeToolEvent(tool, kind, route)
	end
	return cache[kind]
end

local function toolFunctionDispatcher(route)
	local state = ToolFunctionDispatchers[route]
	if state then
		return state
	end
	state = { Handlers = setmetatable({}, { __mode = "k" }) }
	ToolFunctionDispatchers[route] = state
	functionProxy(route).OnServerInvoke = function(player, handle, capability, ...)
		local tool = Network:ResolveTool(player, handle, capability)
		local handler = tool and state.Handlers[tool]
		if handler then
			return handler(player, ...)
		end
		return nil
	end
	return state
end

local function clientRpcState(routes)
	local state = ToolClientRpcState[routes.Request]
	if state then
		return state
	end
	state = {
		NextId = 0,
		Pending = setmetatable({}, { __mode = "k" }),
	}
	ToolClientRpcState[routes.Request] = state
	if IS_SERVER then
		eventProxy(routes.Reply).OnServerEvent:Connect(function(player, handle, capability, requestId, success, results)
			local tool = Network:ResolveTool(player, handle, capability)
			local pending = state.Pending[player]
			local entry = pending and pending[requestId]
			if not tool or not entry or entry.Tool ~= tool then
				return
			end
			pending[requestId] = nil
			entry.Signal:Fire(success == true, results)
		end)
	end
	return state
end

local function invokeToolClient(tool, routes, player, ...)
	local handle = toolCredentials(tool, false)
	if type(handle) ~= "number" or toolOwner(tool) ~= player then
		return nil
	end
	local state = clientRpcState(routes)
	state.NextId = (state.NextId % 2147483646) + 1
	local requestId = state.NextId
	local signalObject = Instance.new("BindableEvent")
	local pending = state.Pending[player]
	if not pending then
		pending = {}
		state.Pending[player] = pending
	end
	pending[requestId] = { Tool = tool, Signal = signalObject }
	task.delay(8, function()
		if pending[requestId] then
			pending[requestId] = nil
			signalObject:Fire(false, "timeout")
		end
	end)
	eventProxy(routes.Request):FireClient(player, handle, requestId, ...)
	local success, results = signalObject.Event:Wait()
	signalObject:Destroy()
	if success and type(results) == "table" then
		return unpackPacket(results)
	end
	return nil
end

local function makeToolFunction(tool, kind, route, rpcRoutes)
	local proxy = { Name = kind, ClassName = "RemoteFunction" }
	local clientHandler
	local requestConnection
	function proxy:IsA(className)
		return className == "RemoteFunction" or className == "Instance"
	end
	if IS_SERVER then
		if route then
			local state = toolFunctionDispatcher(route)
			setmetatable(proxy, {
				__index = function(_, key)
					if key == "OnServerInvoke" then
						return state.Handlers[tool]
					end
					return nil
				end,
				__newindex = function(self, key, value)
					if key == "OnServerInvoke" then
						state.Handlers[tool] = value
					else
						rawset(self, key, value)
					end
				end,
			})
		end
		proxy.InvokeClient = if rpcRoutes
			then function(_, player, ...)
				return invokeToolClient(tool, rpcRoutes, player, ...)
			end
			else missing(kind, "server-to-client invoke")
	else
		proxy.InvokeServer = if route
			then function(_, ...)
				local handle, capability = toolCredentials(tool, true)
				if type(handle) ~= "number" or type(capability) ~= "number" then
					error("[CheetoNetwork] tool authority was not issued before InvokeServer.", 2)
				end
				return functionProxy(route):InvokeServer(handle, capability, ...)
			end
			else missing(kind, "client-to-server invoke")
		proxy.Invoke = proxy.InvokeServer
		if rpcRoutes then
			setmetatable(proxy, {
				__index = function(_, key)
					if key == "OnClientInvoke" then
						return clientHandler
					end
					return nil
				end,
				__newindex = function(self, key, value)
					if key ~= "OnClientInvoke" then
						rawset(self, key, value)
						return
					end
					clientHandler = value
					if requestConnection then
						requestConnection:Disconnect()
						requestConnection = nil
					end
					if value then
						requestConnection = eventProxy(rpcRoutes.Request).OnClientEvent:Connect(
							function(handle, requestId, ...)
								if handle ~= tool:GetAttribute("CheetoHandle") then
									return
								end
								local success, results = pcall(function(...)
									return pack(value(...))
								end, ...)
								local currentHandle, capability = toolCredentials(tool, true)
								if type(currentHandle) == "number" and type(capability) == "number" then
									eventProxy(rpcRoutes.Reply):FireServer(
										currentHandle,
										capability,
										requestId,
										success,
										results
									)
								end
							end
						)
					end
				end,
			})
		end
	end
	return proxy
end

function Network:GetToolFunction(tool, kind)
	assert(typeof(tool) == "Instance" and tool:IsA("Tool"), "GetToolFunction requires a Tool")
	kind = tostring(kind)
	local route = TOOL_FUNCTION_ROUTES[kind]
	local rpcRoutes = TOOL_CLIENT_RPC_ROUTES[kind]
	assert(route or rpcRoutes, string.format('no Cheeto tool function mapping exists for "%s"', kind))
	local cache = ToolFunctionCache[tool]
	if not cache then
		cache = {}
		ToolFunctionCache[tool] = cache
	end
	if not cache[kind] then
		cache[kind] = makeToolFunction(tool, kind, route, rpcRoutes)
	end
	return cache[kind]
end

local toolAuthorityStarted = false
function Network:StartToolAuthority()
	assert(IS_SERVER, "StartToolAuthority is server-only")
	if toolAuthorityStarted then
		return
	end
	toolAuthorityStarted = true
	local authorityRoot = ServerScriptService:WaitForChild("CheetoServer")
	if authorityRoot:GetAttribute("CheetoToolAuthorityActive") == true then
		return
	end
	authorityRoot:SetAttribute("CheetoToolAuthorityActive", true)

	local function register(player, candidate, rotate)
		if
			candidate
			and candidate:IsA("Tool")
			and (
				rotate
				or type(candidate:GetAttribute("CheetoHandle")) ~= "number"
				or type(candidate:GetAttribute("CheetoCapability")) ~= "number"
			)
		then
			Network:RegisterTool(player, candidate, 300)
		end
	end

	local function watchCharacter(player, character)
		for _, child in character:GetChildren() do
			register(player, child)
		end
		character.ChildAdded:Connect(function(child)
			register(player, child)
		end)
	end

	local function watchPlayer(player)
		local backpack = player:WaitForChild("Backpack")
		for _, child in backpack:GetChildren() do
			register(player, child)
		end
		backpack.ChildAdded:Connect(function(child)
			register(player, child)
		end)
		player.CharacterAdded:Connect(function(character)
			watchCharacter(player, character)
		end)
		if player.Character then
			watchCharacter(player, player.Character)
		end
	end

	Players.PlayerAdded:Connect(watchPlayer)
	Players.DescendantAdded:Connect(function(candidate)
		if candidate:IsA("Tool") then
			local owner = toolOwner(candidate)
			if owner then
				register(owner, candidate)
			end
		end
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(watchPlayer, player)
	end
	-- A short reconciliation loop closes ordering races between Backpack
	-- creation, PlayerAdded, and bulk tool grants. It only issues missing
	-- credentials; the slower loop below rotates live capabilities.
	task.spawn(function()
		while task.wait(2) do
			for _, player in Players:GetPlayers() do
				local backpack = player:FindFirstChildOfClass("Backpack")
				for _, container in { backpack, player.Character } do
					if container then
						for _, child in container:GetChildren() do
							if
								child:IsA("Tool")
								and (
									type(child:GetAttribute("CheetoHandle")) ~= "number"
									or type(child:GetAttribute("CheetoCapability")) ~= "number"
								)
							then
								register(player, child)
							end
						end
					end
				end
			end
		end
	end)
	task.spawn(function()
		while task.wait(120) do
			for _, player in Players:GetPlayers() do
				local backpack = player:FindFirstChildOfClass("Backpack")
				for _, container in { backpack, player.Character } do
					if container then
						for _, child in container:GetChildren() do
							register(player, child, true)
						end
					end
				end
			end
		end
	end)
end

local clientStarted = false
function Network:StartClient()
	assert(not IS_SERVER, "StartClient is client-only")
	if clientStarted then
		return
	end
	clientStarted = true
	local bootstrap = require(script:WaitForChild("ClientBootstrap"))
	bootstrap(Network)
end

Network.Runtime = setmetatable({}, {
	__index = function(_, key)
		return getModule(1)[key]
	end,
})

if IS_SERVER then
	local installPolicies = require(ServerScriptService:WaitForChild("CheetoServer"):WaitForChild("Policies"))
	installPolicies(Network)
	Network:StartToolAuthority()
end

return Network
