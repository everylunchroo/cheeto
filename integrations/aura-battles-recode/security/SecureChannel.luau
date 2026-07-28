--!nonstrict
--[[
	Shared client secure channel, carried over Cheeto.

	Owns the handshake, the signed heartbeat, and the signed `send`, so every
	client detector (IY, movement, ...) reports over ONE session instead of each
	opening its own. A ModuleScript is cached per environment, so all detectors
	that require this share the same secret/nonce/sequence.

	The transport is Cheeto (schema group 6) rather than a bare RemoteEvent, so
	the anti-cheat traffic is buffer-packed, rate-limited and type-validated like
	everything else. The HMAC still does the actual authentication -- packing is
	not encryption, and a signed sequence is what stops replay.

	Call `start()` once (idempotent); `send(kind, payload)` to report;
	`onControl(fn)` to receive server control messages (e.g. teleport grace).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(script.Parent.Config)
local SecureReport = require(script.Parent.SecureReport)

local Network = require(ReplicatedStorage:WaitForChild("ModuleScripts"):WaitForChild("Network"))

local Hello = Network:GetRemote("SecHello")
local Challenge = Network:GetRemote("SecChallenge")
local Report = Network:GetRemote("SecReport")
local Control = Network:GetRemote("SecControl")

local secret: string? = nil
local nonce: string? = nil
local sequence = 0
local started = false

local controlListeners: { (kind: string, seconds: number) -> () } = {}

local function established(): boolean
	return secret ~= nil and nonce ~= nil
end

local function send(kind: string, payload: string?): boolean
	if not established() then
		return false
	end
	sequence += 1
	local body = payload or ""
	Report:FireServer({
		Seq = sequence,
		Kind = kind,
		Payload = body,
		Sig = SecureReport.sign(secret :: string, nonce :: string, sequence, kind, body),
	})
	return true
end

--> Registered before start() by the detectors, so no control message is missed.
local function onControl(listener: (kind: string, seconds: number) -> ())
	table.insert(controlListeners, listener)
end

local function start()
	if started then
		return
	end
	started = true

	Challenge.OnClientEvent:Connect(function(newSecret: string, newNonce: string)
		secret = newSecret
		nonce = newNonce
		sequence = 0
	end)

	Control.OnClientEvent:Connect(function(kind: string, seconds: number)
		for _, listener in controlListeners do
			task.spawn(listener, kind, seconds)
		end
	end)

	--> Handshake, retried until the server answers.
	task.spawn(function()
		while not established() do
			Hello:FireServer()
			task.wait(2)
		end
	end)

	--> Heartbeat so the server can kick a client whose detectors were removed.
	task.spawn(function()
		while true do
			task.wait(Config.HeartbeatInterval)
			send("heartbeat")
		end
	end)
end

return {
	start = start,
	send = send,
	established = established,
	onControl = onControl,
}
