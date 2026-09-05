--!strict
-- Server-only bootstrap for Bomb Battles' generated Cheeto transport.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Network = require(script.Parent.Server)
local gameConfig = ServerStorage:FindFirstChild("GameConfig")

local audit = {}
local kicked = {} :: { [Player]: boolean }

local function activePlayer(context: any): (Player?, string?)
	local source = context and context.Source
	if typeof(source) ~= "Instance" or not source:IsA("Player") or source.Parent ~= Players then
		return nil, "missing-player"
	end
	return source, nil
end

local function authenticated(context: any): (boolean, string?)
	local player, reason = activePlayer(context)
	if not player then
		return false, reason
	end
	return true, nil
end

local function livingCharacter(context: any): (boolean, string?)
	local player, reason = activePlayer(context)
	if not player then
		return false, reason
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false, "character-not-alive"
	end
	return true, nil
end

Network.UseAuth("Session", function(context)
	return authenticated(context)
end)

for _, name in { "UIRequest", "ReadOnlyQuery", "EconomyAction", "InventoryAction", "TutorialAction" } do
	Network.Security.RegisterPolicy(name, authenticated)
end
Network.Security.RegisterPolicy("DuelSwing", livingCharacter)
Network.Security.RegisterPolicy("Honeypot", function()
	return false, "honeypot"
end)

Network.Capture.Redact({ "Token", "Secret", "Password", "Code", "Key", "Capability", "Signature" })
Network.Inspector.Enable(true)

Network.Security.OnViolation(function(entry)
	entry.Time = os.time()
	table.insert(audit, entry)
	while #audit > 256 do
		table.remove(audit, 1)
	end

	local player = entry.Player or entry.Source
	warn(
		string.format(
			"[Cheeto/BombBattles] %s on %s (%s)",
			tostring(entry.Reason),
			tostring(entry.Event or entry.Name),
			tostring(player)
		)
	)
	if entry.Reason == "Honeypot" and typeof(player) == "Instance" and player:IsA("Player") and not kicked[player] then
		kicked[player] = true
		task.defer(function()
			player:Kick("Exploit probe detected by the server.")
		end)
	end
end)

shared.CheetoBombBattlesAudit = audit

local function cloneClientTemplates(player: Player)
	local templates = ServerStorage:FindFirstChild("ClientTemplates")
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not templates or not playerGui then
		return
	end

	local function cloneMissing(template: Instance, target: Instance)
		if not target:FindFirstChild(template.Name) then
			template:Clone().Parent = target
		end
	end

	-- Keep the controller bundle under a non-resetting ScreenGui. PlayerScripts
	-- is client-only and cannot be populated by the server, while loose scripts
	-- parented directly to PlayerGui are removed by Roblox's spawn reset.
	local runtime = playerGui:FindFirstChild("BombBattlesClientRuntime")
	if not runtime then
		local screenGui = Instance.new("ScreenGui")
		screenGui.Name = "BombBattlesClientRuntime"
		screenGui.ResetOnSpawn = false
		screenGui.DisplayOrder = -1000
		screenGui.Parent = playerGui
		runtime = screenGui
	end

	for _, template in templates:GetChildren() do
		if not template:IsA("LuaSourceContainer") then
			cloneMissing(template, playerGui)
		end
	end
	for _, template in templates:GetChildren() do
		if template:IsA("ModuleScript") then
			cloneMissing(template, runtime)
		end
	end
	for _, template in templates:GetChildren() do
		if template:IsA("LocalScript") then
			cloneMissing(template, runtime)
		end
	end
	player:SetAttribute("BombBattlesUIReady", true)
end

Network.RequestUI.On(function(player, bundle)
	if bundle == "All" then
		cloneClientTemplates(player)
	end
end)

local replicationState = {} :: { [Player]: { Cell: string?, Team: string? } }
local function updateReplication(player: Player)
	local state = replicationState[player] or {}
	replicationState[player] = state
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local cell = if root
		then string.format("%d:%d", math.floor(root.Position.X / 128), math.floor(root.Position.Z / 128))
		else "Loading"
	local teamName = if player.Team then player.Team.Name else "Neutral"
	if state.Cell and state.Cell ~= cell then
		Network.Replication.SetStreamedCell(state.Cell, player, false)
	end
	if state.Team and state.Team ~= teamName then
		Network.Replication.SetTeam(state.Team, player, false)
	end
	Network.Replication.SetStreamedCell(cell, player, true)
	Network.Replication.SetTeam(teamName, player, true)
	Network.Replication.SetMatch(if game.JobId ~= "" then game.JobId else "Studio", player, true)
	Network.AddToGroup("AllPlayers", player)
	state.Cell = cell
	state.Team = teamName
end

local function playerAdded(player: Player)
	for _, name in { "GroupId", "GroupFirstPromptDelay", "GroupRepeatPromptDelay" } do
		local value = gameConfig and gameConfig:FindFirstChild(name)
		if value and value:IsA("ValueBase") then
			player:SetAttribute(name, value.Value)
		end
	end
	player.CharacterAdded:Connect(function()
		task.defer(updateReplication, player)
	end)
	player:GetPropertyChangedSignal("Team"):Connect(function()
		updateReplication(player)
	end)
	task.defer(updateReplication, player)
end

Players.PlayerAdded:Connect(playerAdded)
Players.PlayerRemoving:Connect(function(player)
	replicationState[player] = nil
	kicked[player] = nil
	Network.RemoveFromGroup("AllPlayers", player)
end)
for _, player in Players:GetPlayers() do
	playerAdded(player)
end

task.spawn(function()
	while RunService:IsRunning() do
		task.wait(2)
		for _, player in Players:GetPlayers() do
			updateReplication(player)
		end
	end
end)

return Network
