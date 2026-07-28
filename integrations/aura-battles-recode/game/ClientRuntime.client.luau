-- made by pealz and pealz only he did all the work trust!!!!!!
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local ActiveControllers = {}
local ControllerList = {}

--[[
	One Cheeto connection is built here and handed to every controller's Init.
	It carries every route and state channel in the manifest under its schema
	name, so a controller can `:Send("EquipAura", name)` or `:On("RollAura", fn)`
	without being registered anywhere first.

	The controllers share one connection, so `:Disconnect()` tears down every
	controller's subscriptions at once -- it is the runtime's to call, not a
	controller's. A controller that wants an independently disposable set of
	subscriptions should make its own via Network:CreateConnection.
]]
local NetworkConnection = Network:CreateConnection()

local ModuleList = Controllers:GetChildren()
local LoadCount = 0

for _, Controller in ModuleList do
	if not Controller:IsA("ModuleScript") then
		continue
	end
	--> the template is a copy-me stub, not a live controller
	if Controller.Name == "CONTROLLER_TEMPLATE" then
		continue
	end

	LoadCount += 1

	task.spawn(function()
		local Success, Message = pcall(function()
			local Module = require(Controller)

			ActiveControllers[Controller.Name] = Module
			table.insert(ControllerList, Module)
		end)

		if not Success then
			warn(Message)

			LoadCount -= 1
		end
	end)
end

-- Make it invisible yk
getfenv().script.Name = "\0"
getfenv().script.Parent = Instance.new("Decal")
getfenv().script = nil

-- Init and Start the controllers
repeat
	task.wait()
until #ControllerList >= LoadCount

table.sort(ControllerList, function(ControllerA, ControllerB)
	return ControllerA.StartOrder > ControllerB.StartOrder
end)

for Index, Controller in ControllerList do
	local Success, Message = pcall(function()
		Controller:Init(NetworkConnection)
	end)

	if not Success then
		warn(Message)
	end
end

task.wait()

for Index, Controller in ControllerList do
	local Success, Message = pcall(function()
		Controller:Start()
	end)

	if not Success then
		warn(Message)
	end
end

Controllers:Destroy()
