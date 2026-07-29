--!nonstrict
--[[
	Server guard for the security channel, carried over Cheeto.

	- Issues each client a per-session secret + nonce on handshake.
	- Verifies every signed client message (monotonic sequence blocks replay).
	- Kicks on a verified detection report.
	- Kicks a client that completed the handshake then goes silent past the
	  heartbeat timeout (detector removed or its reports blocked) -- with a grace
	  window after join and lag-hitch forgiveness so legitimate players are never
	  falsely kicked.

	Also exposes Grant(player, seconds), which CheetoBridge uses to tell a
	client's movement detectors to pause scoring across a legitimate teleport.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Security = ReplicatedStorage:WaitForChild("CheetoSecurity")
local Config = require(Security.Config)
local SecureReport = require(Security.SecureReport)

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local Hello = Network:GetRemote("SecHello")
local Challenge = Network:GetRemote("SecChallenge")
local Report = Network:GetRemote("SecReport")

type Session = {
	secret: string,
	nonce: string,
	seq: number,
	lastSeen: number,
	handshakeAt: number,
}

local sessions: { [Player]: Session } = {}

--> Exposed for the "Session" auth rule in CheetoPolicies, which needs to know
--> whether a player has completed the handshake. Published on `shared` to match
--> how CheetoBridge exports applyGrace/teleportPlayer, and read lazily there so
--> neither script has to win a load-order race against the other.
shared.hasSecureSession = function(player: Player): boolean
	return sessions[player] ~= nil
end

local function kick(player: Player)
	sessions[player] = nil
	pcall(function()
		player:Kick(Config.KickMessage)
	end)
end

local function newToken(): string
	return (HttpService:GenerateGUID(false):gsub("%-", ""))
end

--> Handshake: (re)issue a fresh session.
Hello.OnServerEvent:Connect(function(player: Player)
	local now = os.clock()
	sessions[player] = {
		secret = newToken(),
		nonce = newToken(),
		seq = 0,
		lastSeen = now,
		handshakeAt = now,
	}
	Challenge:FireClient(player, sessions[player].secret, sessions[player].nonce)
end)

--> Signed message: { Seq, Kind, Payload, Sig }. Cheeto has already enforced the
--> shape and rate limit by the time this runs; the HMAC proves authorship.
Report.OnServerEvent:Connect(function(player: Player, message)
	local session = sessions[player]
	if not session then
		return
	end

	local seq = message.Seq
	local kind = message.Kind
	local payload = message.Payload or ""

	--> Strictly increasing sequence rejects replays and reordered captures.
	if seq <= session.seq then
		return
	end
	if not SecureReport.verify(session.secret, session.nonce, seq, kind, payload, message.Sig) then
		return
	end

	session.seq = seq
	session.lastSeen = os.clock()

	if kind == "detect" then
		kick(player)
	end
	--> "heartbeat" only needs to refresh lastSeen, done above.
end)

Players.PlayerRemoving:Connect(function(player)
	sessions[player] = nil
end)

--> Timeout enforcement with lag forgiveness.
local lastTick = os.clock()
RunService.Heartbeat:Connect(function()
	local now = os.clock()
	local delta = now - lastTick
	lastTick = now

	--> Server hitched this frame: forgive everyone so lag never counts against a
	--> player's heartbeat timer.
	if delta > Config.LagHitchSeconds then
		for _, session in sessions do
			session.lastSeen = now
		end
		return
	end

	for player, session in sessions do
		if (now - session.handshakeAt) < Config.JoinGraceSeconds then
			continue
		end
		if (now - session.lastSeen) > Config.HeartbeatTimeout then
			kick(player)
		end
	end
end)
