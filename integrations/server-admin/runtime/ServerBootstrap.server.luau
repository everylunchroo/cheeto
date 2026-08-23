--!nonstrict
-- Authoritative Cheeto startup for OLD GAME / Server Admin.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Network = require(ReplicatedStorage:WaitForChild("CheetoNetwork"))
local SecureReport = require(ReplicatedStorage.CheetoNetwork:WaitForChild("SecureReport"))

local audit = {}
local sessions = {}
local replicationState = {}

local function appendAudit(entry)
	entry.Time = os.time()
	table.insert(audit, entry)
	while #audit > 512 do
		table.remove(audit, 1)
	end
end

Network:OnViolation(function(entry)
	appendAudit({
		Kind = "transport",
		Player = entry.Player or entry.Source,
		Event = entry.Event or entry.Name,
		Reason = entry.Reason,
		Action = entry.Action,
		Score = entry.Score,
		PayloadSize = entry.PayloadSize or entry.Size,
	})
	warn(
		string.format(
			"[Cheeto] %s on %s (%s)",
			tostring(entry.Reason),
			tostring(entry.Event or entry.Name),
			tostring(entry.Player or entry.Source)
		)
	)
end)

-- Load every scope now so policies, protocol handshakes, rotation, decoys,
-- captures, inspectors, and diagnostics are active before gameplay handlers bind.
Network:ForEachModule(function(module)
	module.Inspector.Enable(true)
	module.Capture.Redact({ "Token", "Secret", "Password", "Code", "Webhook", "Key", "Capability", "Signature" })
end)

local hello = Network:GetRemote("SecHello")
local challenge = Network:GetRemote("SecChallenge")
local report = Network:GetRemote("SecReport")

local function token()
	return (HttpService:GenerateGUID(false):gsub("%-", ""))
end

hello.OnServerEvent:Connect(function(player)
	local now = os.clock()
	local session = { Secret = token(), Nonce = token(), Sequence = 0, LastSeen = now, Created = now }
	sessions[player] = session
	challenge:FireClient(player, session.Secret, session.Nonce)
end)

report.OnServerEvent:Connect(function(player, message)
	local session = sessions[player]
	if not session or type(message) ~= "table" then
		return
	end
	local sequence = message.Seq
	local kind = message.Kind
	local payload = message.Payload or ""
	if type(sequence) ~= "number" or sequence <= session.Sequence then
		return
	end
	if type(kind) ~= "string" or type(payload) ~= "string" then
		return
	end
	if not SecureReport.verify(session.Secret, session.Nonce, sequence, kind, payload, message.Sig) then
		appendAudit({ Kind = "security-session", Player = player, Reason = "bad-signature" })
		return
	end
	session.Sequence = sequence
	session.LastSeen = os.clock()
	if kind ~= "heartbeat" then
		appendAudit({ Kind = "security-report", Player = player, Reason = kind, Detail = payload })
		Network:GetModule(1).Security.ReportClientShield(player, "SignedDetector", payload, 20, false)
	end
end)

shared.hasSecureSession = function(player)
	return sessions[player] ~= nil
end
shared.CheetoAudit = audit

local changeSignText = Network:GetFunction("Build_ChangeSignText")
changeSignText.OnServerInvoke = function(player, textBox, text)
	if typeof(textBox) ~= "Instance" or not textBox:IsA("TextBox") or not textBox:IsDescendantOf(workspace) then
		return ""
	end
	local current = textBox.Text
	if type(text) ~= "string" or #text > 120 then
		return current
	end
	local cubes = workspace:FindFirstChild("Cubes")
	local loading = workspace:FindFirstChild("loadpsblocks")
	if not ((cubes and textBox:IsDescendantOf(cubes)) or (loading and textBox:IsDescendantOf(loading))) then
		return current
	end
	local signModel = textBox:FindFirstAncestorWhichIsA("Model")
	local owner = signModel and signModel:FindFirstChild("owner", true)
	local signPart = signModel and signModel:FindFirstChildWhichIsA("BasePart", true)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if
		not signModel
		or not owner
		or not owner:IsA("StringValue")
		or owner.Value ~= player.Name
		or not signPart
		or not root
		or (root.Position - signPart.Position).Magnitude > 40
	then
		return current
	end
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(text, player.UserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	if not ok or type(filtered) ~= "string" then
		return current
	end
	textBox.Text = filtered
	return filtered
end

local function updateReplication(player)
	local state = replicationState[player] or {}
	replicationState[player] = state
	local team = player.Team and player.Team.Name or "Neutral"
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local cell = root and string.format("%d:%d", math.floor(root.Position.X / 256), math.floor(root.Position.Z / 256))
		or "Loading"
	local admin = player.UserId == game.CreatorId or player:GetAttribute("IsAdmin") == true

	Network:ForEachModule(function(module)
		if state.Team and state.Team ~= team then
			module.Replication.SetTeam(state.Team, player, false)
		end
		if state.Cell and state.Cell ~= cell then
			module.Replication.SetStreamedCell(state.Cell, player, false)
		end
		module.Replication.SetTeam(team, player, true)
		module.Replication.SetStreamedCell(cell, player, true)
		module.Replication.SetMatch(game.JobId ~= "" and game.JobId or "Studio", player, true)
		module.AddToGroup("AllPlayers", player)
		if admin then
			module.AddToGroup("Admins", player)
		else
			module.RemoveFromGroup("Admins", player)
		end
	end)
	state.Team, state.Cell = team, cell
end

Players.PlayerAdded:Connect(function(player)
	player:GetPropertyChangedSignal("Team"):Connect(function()
		updateReplication(player)
	end)
	player:GetAttributeChangedSignal("IsAdmin"):Connect(function()
		updateReplication(player)
	end)
	player.CharacterAdded:Connect(function()
		task.defer(updateReplication, player)
	end)
	task.defer(updateReplication, player)
end)

Players.PlayerRemoving:Connect(function(player)
	sessions[player] = nil
	replicationState[player] = nil
	Network:ForEachModule(function(module)
		module.RemoveFromGroup("AllPlayers", player)
		module.RemoveFromGroup("Admins", player)
	end)
end)

for _, player in Players:GetPlayers() do
	task.defer(updateReplication, player)
end

task.spawn(function()
	while RunService:IsRunning() do
		task.wait(2)
		for _, player in Players:GetPlayers() do
			updateReplication(player)
		end
	end
end)

task.spawn(function()
	while RunService:IsRunning() do
		task.wait(30)
		local snapshots = {}
		Network:ForEachModule(function(module, group)
			local ok, snapshot = pcall(module.Inspector.Snapshot)
			snapshots[group] = ok and snapshot or { Error = tostring(snapshot) }
		end)
		shared.CheetoDiagnostics = snapshots
		for player, session in sessions do
			if os.clock() - session.LastSeen > 15 then
				appendAudit({ Kind = "security-session", Player = player, Reason = "heartbeat-timeout-report-only" })
			end
		end
	end
end)

print(
	string.format("[Cheeto] Server Admin native integration ready: %d scopes, protocol v2", Network.Manifest.GroupCount)
)
