--!strict
-- Defence-in-depth signing for the explicit Sec* heartbeat channel. The secret
-- is client-readable, so this is replay resistance, not proof against an
-- executor with arbitrary client access; server authority remains load-bearing.

local function hash(text: string, seed: number?): number
	local value = bit32.band(seed or 0x811C9DC5, 0xFFFFFFFF)
	for index = 1, #text do
		value = bit32.bxor(value, string.byte(text, index))
		value = bit32.band((value * 16777619) % 4294967296, 0xFFFFFFFF)
		value = bit32.bxor(value, bit32.rshift(value, 13))
	end
	return bit32.band(value, 0xFFFFFFFF)
end

local function canonical(secret: string, nonce: string, seq: number, kind: string, payload: string): string
	return table.concat({ secret, nonce, tostring(seq), kind, payload, "server_admin_cheeto_v1" }, "|")
end

local function sign(secret: string, nonce: string, seq: number, kind: string, payload: string): string
	return string.format("%08x", hash(canonical(secret, nonce, seq, kind, payload), 0x6D2B79F5))
end

return {
	sign = sign,
	verify = function(
		secret: string,
		nonce: string,
		seq: number,
		kind: string,
		payload: string,
		signature: string
	): boolean
		return type(signature) == "string"
			and #signature == 8
			and string.lower(signature) == sign(secret, nonce, seq, kind, payload)
	end,
}
