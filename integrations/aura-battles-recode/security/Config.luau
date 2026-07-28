--[[
	Shared configuration for the security channel, required by both the client
	detector and the server guard so the two never drift.
]]

return {
	--> No RemoteName here: this channel rides Cheeto (the SecHello / SecChallenge
	--> / SecReport / SecControl events in schema group 6), so there is no
	--> RemoteEvent instance to name. Reports stay HMAC-signed on top of the
	--> buffer transport -- packing is not authentication.

	--> How often the client sweeps readable GUI containers for IY fingerprints.
	ScanInterval = 3,

	--> Signed heartbeat cadence and the server-side timeout before a silent client
	--> (detector removed/blocked) is kicked. Timeout comfortably exceeds several
	--> missed heartbeats to tolerate network jitter.
	HeartbeatInterval = 3,
	HeartbeatTimeout = 15,

	--> Grace after handshake before timeout enforcement begins, so a freshly joined
	--> or still-loading client is never kicked.
	JoinGraceSeconds = 20,

	--> A single server frame slower than this is treated as a lag hitch: heartbeat
	--> timers are forgiven for that tick so a laggy server never mass-kicks.
	LagHitchSeconds = 2,

	--> Neutral kick text — never reveal which signal fired to the exploiter.
	KickMessage = "Disconnected.",
}
