# Cheeto feature inventory

Every feature in the library, and whether "aura battles recode" uses it. Derived
from the source (parser tables, generator, runtime template), not from memory.

**Legend:** ✅ used in the recode · ⬜ available, not used here · ⚙️ always on

---

## 1. Core transport — ⚙️ always on

This is the bulk of the ~135KB runtime. You do not configure it.

| Feature | What it does |
|---|---|
| Buffer serialisation | Packs values into raw bytes instead of Roblox's tagged format. The schema is the shared shape agreement that lets both sides skip type tags. |
| Per-frame batching | Many events collected and flushed as **one** packet, instead of N remote calls. |
| Two remotes per scope | One Reliable + one Unreliable carry *everything*, multiplexed by `WireId`. |
| `WireId` | Each endpoint gets a numeric id on the wire — **names never travel**. |
| Fragmentation | Splits packets over Roblox's size limit and reassembles them. |
| Buffer pooling | Reuses buffers instead of allocating per packet. |
| Instance side-channel | Instances can't be packed into bytes, so they ride a parallel array. |
| Empty-instance optimisation | Skips the side-channel overhead when there are no instances. |

## 2. Type system — 38 primitives

`u8 u16 u32 i8 i16 i32 f16 f32 f64 boolean string buffer vector unknown`
`CFrame Color3 ColorSequence NumberSequence NumberRange UDim UDim2 Rect Ray
Region3 Vector2 Vector2int16 Vector3int16 Axes Faces Font BrickColor DateTime
DateTimeMillis EnumItem PhysicalProperties TweenInfo Instance`

Composites: `struct`, `enum` (plain + tagged unions), `map`, `set`, arrays,
optionals (`?`), tuples, generics, struct spreading (`..Other`), `import`,
`scope`, ranged types (`u8(0..10)`, `f32(-5.5..10.5)`), sized buffers/strings,
`Instance(ClassName)` narrowing, and encoded numerics (`vector<i16>`,
`CFrame<f32, f16>`).

**Recode uses:** `unknown` (mirrors the old `Packet.Any`), `string`, `f64`,
`boolean`, `buffer`, `Instance(Player)`, optionals, tuples, `struct`, `map`.
Notably **not** the compact numeric encodings — worth tightening per event later.

## 3. Encoding options

| Option | Status | Effect |
|---|---|---|
| `UseVarints` | ✅ | Small numbers take 1 byte instead of 4 |
| `UseBitPacking` | ✅ | Eight booleans share one byte |
| `UseBufferPooling` / `BufferPoolLimit` | ✅ | Buffer reuse |
| `UseEmptyInstanceOptimization` | ✅ | Skips instance overhead |
| `UseStringDictionaries` | ⬜ (off) | A repeated string sent once, then referenced by id |
| `Codecs` — `QuantizeNumber`/`Angle` | ⬜ | Lossy compression: trade precision for size |

## 4. Event / function / channel attributes

**Events — 32 attributes.** `From Type Call Poll Data MaxPacketBytes
RateLimitPerSecond RateLimitBurst MaxQueuedEvents Predict Auth Policy PolicyGroup
Risk Priority ReliabilityMode WireId DeprecatedId ReservedId CoalesceKey
CooldownSeconds MaxDistance RequireOwnership RequireTeam RequireZone RequireMatch
RequireInventoryOwnership RequireCharacterState RequireObjectHandle
RequireServerKnownId Idempotency Honeypot`

**Functions — 29.** Same minus the event-only ones, plus `Yield`, `Return`,
`MaxPendingInvokes`, `InvokeTimeoutSeconds`.

**Channels — 19.** Plus `Scope`, `TickRate`, `Delta`, `KeyframeRate`, `Interest`,
`InterestRadius`.

### Used in the recode

| Attribute | Where |
|---|---|
| `From` / `Type` / `Call` / `Data` | ✅ every endpoint |
| `RateLimitPerSecond` / `Burst` | ✅ all 20 inbound |
| `MaxPacketBytes` | ✅ 256, 512 for SecReport |
| `CooldownSeconds` | ✅ one-shot actions |
| `Policy` | ✅ `HasCharacter`, `Constraints` |
| `Auth` | ✅ `Session` (report-only) |
| `Risk` | ✅ Low/Normal/High/Critical tags |
| `Priority` | ✅ `Critical` on the Sec* channel |
| `Honeypot` | ✅ 2 fake admin endpoints |
| `RequireCharacterState` | ✅ SwapRemote |
| `MaxDistance` | ✅ SwapRemote (250) |
| `Yield: Coroutine` | ✅ all 5 functions |
| `Predict`, `CoalesceKey`, `ReliabilityMode`, `WireId`, `DeprecatedId`, `ReservedId`, `PolicyGroup`, `Idempotency`, `MaxQueuedEvents`, `MaxPendingInvokes`, `InvokeTimeoutSeconds` | ⬜ |
| `RequireOwnership`, `RequireTeam`, `RequireZone`, `RequireMatch`, `RequireInventoryOwnership`, `RequireObjectHandle`, `RequireServerKnownId` | ⬜ enforceable via `Validate`, nothing declares them |

## 5. File-level options — 74 total

Grouped by what they control.

**Output/codegen (11):** `Casing UseColon UsePolling Typescript TypesOutput
ClientOutput ServerOutput RuntimeOutput RuntimeRequire FutureLibrary
PromiseLibrary`
→ recode: ✅ `Casing=Pascal`, all four outputs, `RuntimeOutput`/`RuntimeRequire`
(the shared-runtime split).

**Size & flow control (12):** `MaxPacketBytes MaxReliablePacketBytes
MaxUnreliablePacketBytes ReliableFragmentBytes MaxInFlightFragments
FragmentTimeoutSeconds MaxQueuedEvents MaxQueuedBytes MaxBurstBytes
LowPriorityShedding RateLimitPerSecond RateLimitBurst`

**Decode bombs (4):** `MaxDecodeOperations MaxPayloadDepth MaxPayloadStringBytes
MaxTableKeys` → ✅ all four set explicitly.

**Anti-replay (2):** `ReplayWindowSize ReplayStaleSeconds` → ✅ set, but see the
caveat in §9.

**Security (17):** `SecurityProfile SecurityPreset RequirePolicies
NoRawCaptureInProduction StrictProduction EnableHoneypots EnableClientShield
ClientShieldStrict ClientShieldKick ClientShieldKickMessage
ClientShieldProbeIntervalSeconds ClientShieldReportCooldownSeconds
ClientShieldScoreThreshold EnableRemoteNameRotation RemoteNameRotationSeconds
EnableRemoteDecoys RemoteDecoyCount`
→ recode: ✅ `EnableHoneypots`, `EnableClientShield`, `ClientShieldKick=false`,
`ClientShieldStrict=false`. ⬜ remote name rotation, decoys, presets.

**Protocol/versioning (7):** `ProtocolVersion ProtocolMode
EnableProtocolHandshake AcceptProtocolVersion1 Version SchemaVersion
MinimumSchemaVersion` → ✅ `ProtocolVersion=2` only.

**Subsystems (9):** `ExposeMetrics EnableMiddleware EnablePrediction
EnableStateChannels EnableReplicationAdapters EnableInspector EnablePacketCapture
EnableMicroProfiler ManualReplication`

**Validation (2):** `SyncValidation WriteValidations` → recode has
`WriteValidations=false` **deliberately** (it validates on *send*, which an
exploiter just removes; the read-side check is the security-relevant one).

**Capture (3):** `CaptureRedactions CaptureLimit RemoteScope`

## 6. Security & anti-abuse

| Feature | Status | Notes |
|---|---|---|
| Rate limiting (per second + burst) | ✅ | All 20 inbound endpoints |
| `MaxPacketBytes` | ✅ | Rejects **before** deserialising |
| `CooldownSeconds` | ✅ | The one constraint the runtime enforces alone, pre-decode |
| Policies + policy groups | ✅ | `HasCharacter`, `Constraints`. **Fail-closed** |
| `Auth` / `UseAuth` | ✅ | `Session`, report-only |
| Kill switches (`Kill`/`Unkill`, + per policy group) | ✅ available | `Network:Kill("X")` |
| Honeypots | ✅ | 2 endpoints; drops pre-decode + raises a violation |
| Decode-bomb caps | ✅ | Depth, table keys, string bytes, operation budget |
| Canonical payload validation | ⚙️ | `ValidateDecodedPayload`, always on |
| `Validate` middleware (post-decode) | ✅ | **New.** The only place payload constraints can be enforced |
| Idempotency | ⬜ | Enforced, but needs a sequence number — see §9 |
| Anti-replay window | ⬜ | Same caveat |
| ClientShield | ✅ report-only | Probes for hooked services/metamethods |
| Abuse scoring + `OnViolation` | ✅ | Weighted per-player score |
| Object handles + capabilities | ⬜ | `Handles.Register/Resolve/Revoke/IssueCapability` |
| Remote name rotation, decoy remotes | ⬜ | |
| IY detection, movement anti-cheat, anti-knockback | ✅ | The forked `CheetoSecurity` suite |
| HMAC secure channel + heartbeat | ✅ | `IYGuard` + `SecureChannel` |

**29 drop reasons** are reported distinctly: `InvalidBuffer InvalidInstances
MaxPacketBytes MalformedPacket MalformedHandshake IncompatibleProtocol
FragmentTimeout FragmentOverflow ReplayDuplicate ReplayStale QueueFull
Backpressure RateLimit PolicyRejected ConstraintRejected AuthRejected KillSwitch
Honeypot Canonicalization DecodeBudget MiddlewareRejected ClientShield
ExploitEnvironment MetamethodHook InfiniteYield SaveInstance DexExplorer
RemoteSpy RemoteDecoy`

## 7. Reliability & priority

| Feature | Status |
|---|---|
| `Reliable` / `Unreliable` | ✅ both (TickSync is unreliable) |
| `Priority` — Critical/Gameplay/Cosmetic/Background | ✅ Critical on Sec* |
| `LowPriorityShedding` | ⬜ Drops cosmetic traffic under load instead of everything |
| `MaxQueuedEvents` / `MaxQueuedBytes` / `MaxBurstBytes` | ⬜ defaults |
| `CoalesceKey` | ⬜ Collapses repeated updates, newest wins |
| `ReliabilityMode` — Sequenced / Latest | ⬜ |

## 8. Functions (RemoteFunction equivalent)

| Feature | Status |
|---|---|
| `Yield: Coroutine` | ✅ all 5 |
| `Yield: Future` / `Promise` | ⬜ |
| `MaxPendingInvokes` | ⬜ default 256 |
| `InvokeTimeoutSeconds` | ⬜ default off |
| `CancelInvocations` | ✅ available |

## 9. Two preconditions worth knowing

**Anti-replay and `Idempotency` need a sequence number**, and a sequence only
reaches the wire when the sender attached a prediction id. On events without
prediction — which is all of them here — `ReplayWindowSize`, `ReplayStaleSeconds`
and `Idempotency: true` are **inert whatever you set them to**. `CooldownSeconds`
is what actually bounds a one-shot action.

**Constraints are enforced by rules you write, not the runtime.** Where depends on
what the constraint describes, because policies run *before* deserialisation:
sender-side (`RequireCharacterState`) → a policy; payload-side (`MaxDistance`,
`Require*`) → the `Validate` middleware.

## 10. State channels (replicated state, not events)

⬜ **Not used in the recode** — crate state moved back onto a normal event.

`channel` with `Scope` (Player/Global/Group/Zone/Party/Match/Team/Cell/Owner),
`TickRate`, `Delta` (send only what changed), `KeyframeRate`, `Interest` +
`InterestRadius`, `Tombstone` (explicit deletion), `Interpolator`,
`MakePatch`/`ApplyPatch`.

## 11. Prediction

⬜ **Unused.** `Predict`, `Prediction.Begin/Ack/Rollback/Pending` — client guesses,
server corrects.

## 12. Advanced replication

⬜ **All unused.** Replication graph, interest zones and distance, parties,
matches, teams, streamed cells, object ownership, and cross-server adapters
(MessagingService + MemoryStore).

## 13. Schema evolution

⬜ **Unused.** `SchemaVersion`, `MinimumSchemaVersion`, `Hash`,
`RegisterMigration`, `Migrate`, `SetDefault`, `RenameField`, `DeprecateField`,
`ReservedId`/`DeprecatedId`. Lets old and new clients coexist during a rollout.

## 14. Observability

| Feature | Status | Notes |
|---|---|---|
| Metrics — 14 counters | ✅ `ExposeMetrics` | `BytesSent BytesReceived EventBytesSent EventBytesReceived PacketsSent PacketsReceived DroppedPackets ValidationFailures RateLimitHits QueueDrops InvokeTimeouts HookErrors MiddlewareRejections ClientShieldReports` |
| `Stats()` / `Report()` / `StartReporter()` | ✅ available | |
| `OnViolation` | ✅ | Used by the security suite |
| Middleware — 13 hooks | ✅ | `BeforeSend AfterSend BeforeReceive AfterReceive Drop Error Predict Ack Rollback Violation Telemetry Listener Validate` |
| Network stats / transport snapshot | ✅ available | |
| Packet capture + replay + redaction | ⬜ | `Capture.Start/Stop/Entries/Replay/Redact` |
| Inspector snapshots | ⬜ | |
| MicroProfiler tags | ⬜ off | |
| Listener diagnostics | ✅ available | `Diagnostics.Listeners` |

## 15. Tooling

| Feature | Status |
|---|---|
| CLI compiler | ✅ |
| Roblox Studio plugin | ⬜ |
| TypeScript definition output | ⬜ (`Typescript` off) |
| Golden wire snapshots (regression gate) | ⚙️ in the library's own suite |
| `verify-sizes.js` build gate | ✅ recode-specific |
| `gen.js` single source of truth | ✅ recode-specific |

---

## Recode wire surface: 41 endpoints

**35 events** — TerritoryCells, TerritoryReady, PaintTerritory, RevengeStrikeFX,
RollAura, RegisterKill, PowerGain, AuraGain, EquipClass, DeathOptions, UpdateUI,
UpdateInventory, UpdateClasses, EquipAura, CratesReady, ClanDataPacket, ClanAction,
CreateClan, RequestClanJoin, UpdateClanUI, GetConfirmation, Jail, ServerMessage,
GlobalMessage, Spectate, Track, Untrack, SwapRemote, TickSync, SecHello,
SecChallenge, SecReport, SecControl, AdminSetPower ⚠️, AdminGrantCurrency ⚠️
(⚠️ = honeypot)

**5 functions** — GetBalance, GetInventory, GetClasses, RequestClanData,
GetClanList

**1 channel** — none (0)

Split across 4 groups + 1 shared runtime per side. Largest module 135,426 chars
against Studio's 200,000 limit.
