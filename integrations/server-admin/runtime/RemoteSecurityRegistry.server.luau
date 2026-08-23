--!nonstrict
-- Read-only integrity audit for the native Server Admin Cheeto boundary.
-- Cheeto's rotating transports are expected replicated infrastructure; any
-- other Roblox remote in ReplicatedStorage or Workspace is a legacy leak.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local networkModule = ReplicatedStorage:WaitForChild("CheetoNetwork")
local Network = require(networkModule)

local function isCheetoTransport(instance)
	local node = instance.Parent
	while node and node ~= game do
		if string.match(node.Name, "^ServerAdmin%d+_CHEETO_REMOTE_ROOT$") then
			return true
		end
		node = node.Parent
	end
	return false
end

local function countRoutes(routes)
	local count = 0
	for _ in routes do
		count += 1
	end
	return count
end

local function audit()
	local leaks = {}
	local transportCount = 0
	for _, root in { ReplicatedStorage, Workspace } do
		for _, instance in root:GetDescendants() do
			if
				instance:IsA("RemoteEvent")
				or instance:IsA("RemoteFunction")
				or instance:IsA("UnreliableRemoteEvent")
			then
				if isCheetoTransport(instance) then
					transportCount += 1
				else
					table.insert(leaks, instance:GetFullName())
				end
			end
		end
	end
	table.sort(leaks)

	local boundFunctions = 0
	local functionCount = countRoutes(Network.Manifest.Functions)
	for name, spec in Network.Manifest.Functions do
		-- Tool functions bind lazily when that tool exists; all ordinary game
		-- functions should be bound during server startup.
		if networkModule:GetAttribute("BoundFunction_" .. name) == true then
			boundFunctions += 1
		elseif spec.Tree ~= nil then
			warn("[CheetoAudit] game function is not bound: " .. name)
		end
	end

	local eventCount = countRoutes(Network.Manifest.Events)
	local channelCount = countRoutes(Network.Manifest.Channels)
	script:SetAttribute("CheetoEventCount", eventCount)
	script:SetAttribute("CheetoFunctionCount", functionCount)
	script:SetAttribute("CheetoChannelCount", channelCount)
	script:SetAttribute("CheetoRouteCount", eventCount + functionCount + channelCount)
	script:SetAttribute("CheetoBoundFunctionCount", boundFunctions)
	script:SetAttribute("CheetoTransportCount", transportCount)
	script:SetAttribute("LegacyReplicatedRemoteCount", #leaks)
	script:SetAttribute("LastAuditUnix", os.time())
	shared.CheetoRemoteAudit = {
		LegacyLeaks = leaks,
		TransportCount = transportCount,
		BoundFunctions = boundFunctions,
		FunctionCount = functionCount,
	}

	if #leaks > 0 then
		warn("[CheetoAudit] legacy replicated remotes detected:\n" .. table.concat(leaks, "\n"))
	end
end

task.wait(5)
while true do
	audit()
	task.wait(30)
end
