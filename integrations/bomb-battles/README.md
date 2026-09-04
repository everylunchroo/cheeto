# Bomb Battles native Cheeto integration

This schema replaces Bomb Battles' public raw RemoteEvents and RemoteFunctions with one Cheeto v2 Maximum-security transport. It covers every client-origin gameplay/economy/UI surface, server combat/result messages, strict policy/auth/rate/cooldown gates, protocol and schema handshakes, rotating opaque transport names, eight decoy remotes, three named honeypots, replay and decode guards, packet capture with production redaction, metrics, inspector, client liveness/integrity checks, and server-observed character correction.

The generated client/runtime modules must remain replicated because a Roblox client cannot communicate without receiving client code and transport instances. Server handlers, policies, UI templates, map templates, config, badge IDs, and gameplay assets stay server-owned.

Generate from the repository root:

```powershell
lune run src/CLI/init.luau "integrations/bomb-battles/schema.blink" -- --yes
lune run src/CLI/init.luau "integrations/bomb-battles/schema.blink" -- --check-lock --yes
```
