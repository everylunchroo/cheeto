# Networking in "aura battles recode"

How the transport is put together and how to add to it. Read the first two
sections; the rest is reference for when something surprises you.

## The short version

Game code talks to `Packets`, exactly as before. Cheeto is underneath.

```
your code            Packets.UpdateUI:FireClient(player, data)
                              |
RS.Packets           the shim -- same API, Cheeto underneath
                              |
RS.ModuleScripts.Network      resolves a name to an endpoint
                              |
RS.CheetoNet.Client1..4       generated: pack -> bytes
SSS.CheetoNet.Server1..4
                              |
                     2 RemoteEvents per group, batched per frame
```

You never touch the middle two layers. You edit **one** file, `gen.js`, and
regenerate.

### Why it is split into four modules

Studio rejects any script over 200,000 characters, and the Cheeto runtime is
~135KB whether you declare one event or a hundred. So the endpoints are spread
across four modules that share one runtime module per side. This is the only
reason for the split — it is not organisational.

## Adding an event

**One edit, in `gen.js`.** Nothing else has a list to update: the manifest inside
`split/Network.luau` is generated from this file.

```js
// in GROUPS -> pick a group -> events
MyThing: { c2s: "string", s2c: "f64?" },
```

- `c2s` — client sends, server receives.
- `s2c` — server sends, client receives.
- Both keys — bidirectional.
- `null` instead of a type — the direction exists but carries no payload.
- Key **absent** — that direction is not in the schema, and calling it raises
  instead of silently doing nothing.

Then:

```bash
cd integrations/aura-battles-recode && node gen.js
```

```bash
cd integrations/aura-battles-recode/split/g1 && lune run ../../../../src/CLI/init schema.blink -- --yes
```

Repeat the compile for whichever `gN` you edited, then:

```bash
cd integrations/aura-battles-recode && node verify-sizes.js
```

`verify-sizes.js` fails if a module got close to Studio's limit. Run it — it has
already caught a module Studio would have rejected. Finally copy the regenerated
`gN/generated/*.luau` into `RS.CheetoNet` / `SSS.CheetoNet` in Studio.

**Adding to `RS.Packets` is not a step.** The shim reads the manifest, so a new
endpoint appears automatically.

## Using it in game code

Identical to what the game already does.

```lua
local Packets = require(ReplicatedStorage:WaitForChild("Packets"))

-- SERVER
Packets.UpdateUI:FireClient(player, { Balance = 100 })  -- to one client
Packets.ServerMessage:Fire("hello")                     -- broadcast to everyone
Packets.PaintTerritory.OnServerEvent:Connect(function(player, painting) end)

-- CLIENT
Packets.PaintTerritory:Fire(true)
Packets.UpdateUI.OnClientEvent:Connect(function(data) end)

-- FUNCTIONS (request/response)
Packets.GetBalance.OnServerInvoke = function(player) return 100 end  -- server
local balance = Packets.GetBalance:Fire()                            -- client, returns
```

`:FireServer()` also works on the client as an alias for `:Fire()`.

Typing a name that is not an endpoint **raises**, naming the file and telling you
to declare it in `gen.js`. That is deliberate: the old plain table returned `nil`,
so `Packets.AuraGain:FireClient(...)` failed at the call with no hint that the
endpoint had never existed. That was a real bug — it errored on every kill.

## Per-event options

Put them on the event, next to the data:

```js
Jail: { c2s: null, rate: [2, 4], cooldown: 1, policy: "HasCharacter", auth: "Session" },
```

| Option | What it does |
|---|---|
| `rate: [perSecond, burst]` | Caps how often a client may fire it. Default `[20, 40]`. |
| `maxBytes` | Rejects an oversized packet **before** deserialising. Default 256. |
| `cooldown` | Minimum seconds between calls, server-enforced, also pre-deserialise. |
| `policy: "Name"` | A named rule in `CheetoPolicies`. Runs before the payload is decoded. |
| `auth: "Session"` | Per-event authentication hook. |
| `priority: "Critical"` | Wins bandwidth under load. The anti-cheat channel uses this. |
| `honeypot: true` | Fake endpoint; any traffic on it is reported as an exploiter. |
| `unreliable: true` | Fire-and-forget, for per-frame things. |
| `extra: { ... }` | Any other Cheeto attribute, emitted verbatim. |
| `raw: { Risk: "High" }` | Attributes taking a bare identifier rather than a string. |

Server-to-client needs none of these — the server is the trusted sender.

## Things that will bite you

**A policy or auth name that is not registered drops every packet on that event,
silently.** Cheeto fails closed on purpose. If you add `policy: "X"`, add rule `X`
to `security/CheetoPolicies.luau` in the same change. This is the single most
likely cause of "that feature just stopped working".

**Make a cooldown looser than the client's own retry.** If a client re-asks every
2s, `cooldown: 1` is fine and `cooldown: 3` silently eats legitimate retries.

**Mark an argument optional if it can ever be `nil`.** A non-optional value that
arrives `nil` raises a deserialize error and drops **the whole packet**. This is
why `Spectate` is `(Instance(Player)?, string?)` — `/unview` sends `(nil, "STOP")`.

**Declare every argument you pass.** A type list shorter than the arguments means
the extra ones are silently dropped on the wire. `UpdateInventory` and
`UpdateClasses` both had this: the equipped aura/class never reached the client.

**`Packet.Any` is `unknown` here.** That works but falls back to Roblox's own
serialisation, giving up most of Cheeto's size win for that field. Tightening one
into a real struct is a per-event improvement you can make any time.

## Where the security lives

- `security/CheetoPolicies.luau` — policies, the `Session` auth rule, and the
  `Validate` middleware. **Required by `Network`**, not a standalone Script, so
  rules are always registered before any packet can arrive.
- `security/IYGuard.server.luau` — the handshake and heartbeat; publishes
  `shared.hasSecureSession`.
- `RS.CheetoSecurity.*` — detectors and the client half of the secure channel.

Two switches worth knowing:

- **`Session` auth is report-only.** It logs players with no secure session and
  lets them through. Flip `ENFORCE_SESSION` in `CheetoPolicies` once the logs are
  clean on a live server — enforcing it early drops real traffic if the handshake
  loses a race against the player's first input.
- **ClientShield does not kick.** `ClientShieldKick = false` in `gen.js`. It
  reports and scores. A false positive here ejects a paying player.

### Constraints: where a check belongs

Depends on what it describes, because policies run *before* the payload is
decoded:

- About the **sender** (`RequireCharacterState`) → a policy.
- About the **payload** (`MaxDistance`, `RequireOwnership`, `RequireTeam`, ...) →
  the `Validate` middleware, which runs after decoding.

A constraint declared with nothing reading it does nothing at all. Add the check
in the same change that declares the field.

### Killing an endpoint live

```lua
Network:Kill("PaintTerritory", "abuse")   -- drops every packet on it
Network:Unkill("PaintTerritory")
```

## Rolling back

`ServerStorage.StaleCheetos` holds the pre-Cheeto instances, and
`game/Packets.legacy.luau` in this repo is the original hand-rolled module (the one
thing StaleCheetos did not preserve). Restoring both reverts the transport — and
also restores the six live bugs the audit found, listed in the reinstall commit.
