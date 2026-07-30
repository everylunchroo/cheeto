// Spec of record for the "aura battles recode" Cheeto wire surface.
//
// THIS IS THE ONLY FILE YOU EDIT TO ADD AN ENDPOINT. `node gen.js` rewrites
// every split/gN/schema.blink AND the manifest block inside split/Network.luau,
// so there is no second list to keep in sync.
//
// Adding an event is one line:
//
//     MyThing: { c2s: "string", s2c: "f64?" }
//
// Everything else is a default: Reliable, ManyAsync, 20/s rate limit with a
// burst of 40, and a 256-byte cap on the inbound side. Override per event by
// putting the setting ON the event, next to the data:
//
//     Jail: { c2s: null, rate: [2, 4], cooldown: 1, policy: "HasCharacter" }
//
// `c2s`/`s2c` present => that direction exists. `null` => that direction exists
// but carries no payload. Absent => the direction is not in the schema at all,
// so calling it raises instead of silently doing nothing.
//
// Split into groups because Studio rejects a Script.Source over 200,000 chars
// and each generated module inlines the whole ~135KB Cheeto runtime, leaving
// only ~60KB per module for endpoints.
//
// After compiling, run `node verify-sizes.js` -- it fails loudly if a group has
// grown past the ceiling, so an added remote is caught at build time instead of
// being rejected by Studio at install time.

const fs = require("fs");
const path = require("path");

const HEADER = (scope) => `option Casing = Pascal
option ClientOutput = "generated/Client.luau"
option ServerOutput = "generated/Server.luau"
option TypesOutput = "generated/Types.luau"
option ProtocolVersion = 2
option WriteValidations = false
option EnableMicroProfiler = false
option RemoteScope = "${scope}"
option RuntimeOutput = "generated/Runtime.luau"
option RuntimeRequire = "script.Parent.Runtime"

-- Decode bombs. These bound how much work ONE packet can make the server do,
-- independently of how large it is: a small payload can still describe a deeply
-- nested or key-heavy structure. Set explicitly rather than left on defaults so
-- the numbers are a stated decision, and sized off the real schemas with room to
-- spare -- the deepest struct here nests 3, the widest map is one entry per
-- player, and the longest string field is 160 bytes.
option MaxPayloadDepth = 8
option MaxTableKeys = 512
option MaxPayloadStringBytes = 4096
-- Left at the default on purpose: the inventory is an unbounded Aura[] and a
-- player with a very large collection is legitimate, so a tight operation budget
-- would reject real traffic.
option MaxDecodeOperations = 100000

-- Anti-replay. NOTE: both are inert for these events -- the window keys on a
-- sequence number, and a sequence only reaches the wire when the sender attached
-- a prediction id, which nothing here does. Stated so the next person does not
-- read "configured" as "enforced". One-shot actions are bounded by
-- CooldownSeconds instead, which the runtime does enforce by itself.
option ReplayWindowSize = 128
option ReplayStaleSeconds = 30

-- A repeated string is sent once per packet and referenced by id afterwards. This
-- game sends the same aura and class names constantly (RollAura sends nine at a
-- time, EquipAura/EquipClass send one per action, TerritoryCells sends a mode
-- string on every board message), so the table pays for itself immediately.
option UseStringDictionaries = true

-- Under bandwidth pressure, shed Cosmetic traffic instead of degrading everything
-- equally. Only events tagged Cosmetic are eligible; the Sec* channel is Critical
-- and everything untagged is Gameplay, so a heartbeat can never be dropped in
-- favour of a floating damage number.
option LowPriorityShedding = true

option EnableHoneypots = true

-- Client-side tamper probes. REPORT-ONLY: ClientShieldKick is false, so a hit
-- raises a violation and scores abuse but never removes anybody. Turn kicking on
-- only after the reports have been watched on a live server for a while -- a
-- false positive here ejects a paying player.
option EnableClientShield = true
option ClientShieldKick = false
option ClientShieldStrict = false
`;

// Applied to every client-to-server event and every function. The server is the
// trusted sender, so server-to-client gets none of this. Limits are generous
// enough that real play never touches them; they exist so a spammed endpoint
// cannot be used to burn server CPU or reset anti-cheat sessions.
//
// maxBytes: everything the client legitimately sends here is tiny (a bool, a
// name, a player ref). The cap costs nothing in normal play and bounds what a
// crafted packet can make the server allocate.
const INBOUND_DEFAULTS = { rate: [20, 40], maxBytes: 256 };

// Only the types the schemas still reference. The rest of the payloads ride as
// `unknown`, which mirrors the live game's `Packet.Any` declarations exactly --
// behaviour-preserving on purpose. `unknown` falls back to Roblox's own
// serialization, so it gives up most of Cheeto's size win for those fields while
// keeping every security guarantee (rate limits, caps, policies, decode bounds).
// Tighten them into real structs one event at a time once this is proven live;
// doing it during the migration would mean a signature bug and a transport bug
// landing together with no way to tell them apart.
//
// Player-instance array ELEMENTS are optional on purpose. A non-optional
// Instance(Player) raises a deserialize error and drops the whole packet if a
// listed player leaves mid-send; raw remotes used to deliver a nil hole.
const TYPES = {
  1: `
-- Verified field-by-field against the RevengeStrikeFX:Fire{...} call in
-- CoreModules.RevengeStrike and the reads in Controllers.RevengeStrikeClient.
-- The largest single payload in the game (13 fields, one per strike), and it was
-- riding as \`unknown\` -- i.e. through Roblox's own serialisation.
struct RevengeData {
    TargetName: string,
    TargetPosition: vector,
    Angle: f32,
    TilePositions: vector[],
    Altitude: f32,
    Distance: f32,
    Speed: f32,
    LockLead: f32,
    BombCount: f32,
    BombWindow: f32,
    FallTime: f32,
    PlayerSpread: f32,
    TileSpread: f32
}
`,
  2: ``,
  3: `
struct ClanPacket { ClanName: string, PlayerList: Instance(Player)?[] }
map ClanListMap = { [string]: Instance(Player)?[] }
`,
  4: `
struct SecReportData { Seq: u32, Kind: string(0..24), Payload: string(0..160), Sig: string(0..96) }
`,
};

// Risk is a tag, not an enforcement: it rides along in the constraints table so a
// policy can scale strictness by it. See the "Constraints" policy in
// CheetoPolicies -- Cheeto's runtime does not act on Risk by itself.
//
// auth names a rule registered with Network:UseAuth. Fail-closed: an event whose
// rule is not registered drops every packet, same as Policy. The "Session" rule is
// deliberately REPORT-ONLY today (see CheetoPolicies) because this game has
// already been broken once by traffic silently not arriving.
//
// Deliberately NOT authed: the boot-time ready-pings (TerritoryCells,
// CratesReady) and the whole Sec* channel -- SecHello is what establishes a
// session, so gating it on having a session cannot work.
const GROUPS = {
  //> Territory and core combat.
  1: {
    events: {
      //> Server -> client board stream. Mode is a plain `string`, NOT the old
      //> CellMode enum: the handler sends "cells", "animate", "damage", "heal" and
      //> "clear", and the enum only ever listed three of those, so an enum here
      //> silently dropped the clear and snapshot messages.
      TerritoryCells: { s2c: "(f64, buffer, string)", raw: { Risk: "Low" } },
      //> Boot-time ready-ping, no payload. Deliberately no policy and no auth: it
      //> legitimately fires before the character or a session exists.
      TerritoryReady: { c2s: null, rate: [2, 4], cooldown: 1, raw: { Risk: "Low" } },
      //> Held input, needs real headroom.
      PaintTerritory: {
        c2s: "boolean",
        rate: [30, 60],
        policy: "HasCharacter",
        auth: "Session",
        raw: { Risk: "Normal" },
      },
      RevengeStrikeFX: { s2c: "RevengeData", priority: "Cosmetic" },
      //> AuraCrates sends an array and indexes DataTable[9], so: a list of names.
      RollAura: { s2c: "string[]" },
      RegisterKill: { s2c: null },
      //> Cosmetic: a floating notification. The aura value itself reaches the client
      //> through attributes and leaderstats regardless, so a shed one costs nothing.
      PowerGain: { s2c: "f64", priority: "Cosmetic" },
      //> GameHandler fires this on a kill. It was referenced but never declared in
      //> the Packet-era table, so it resolved to nil and `AuraGain:FireClient(...)`
      //> errored on every kill that granted aura. Nothing listens for it yet.
      AuraGain: { s2c: "f64", priority: "Cosmetic" },
      //> Bidirectional: the client asks, the server confirms. The s2c side is
      //> OPTIONAL because GameHandler sends `nil` to clear the equipped class --
      //> a non-optional string would drop that packet and leave the UI stuck.
      //> Also reached through Network:GetRemote by the 8 Purchase scripts.
      EquipClass: { c2s: "string", s2c: "string?", rate: [5, 10], auth: "Session", raw: { Risk: "High" } },
      //> Killer is nil on a death with no killer, so optional.
      DeathOptions: { s2c: "Instance(Player)?" },
    },
    functions: {},
    channels: {},
  },

  //> Economy, inventory and classes.
  2: {
    events: {
      UpdateUI: { s2c: "unknown" },
      //> TWO arguments. The Packet-era declaration named only one type, so the
      //> equipped-aura name was silently dropped on the wire while the client
      //> listener took `(NewInventory, Equipped)` -- Equipped was always nil.
      UpdateInventory: { s2c: "(unknown, string?)" },
      //> Same two-argument bug as UpdateInventory.
      UpdateClasses: { s2c: "(unknown, string?)" },
      EquipAura: { c2s: "string", rate: [5, 10], auth: "Session", raw: { Risk: "High" } },
      //> c2s is the ready-ping (no payload); s2c carries the crate state, which is
      //> how the live game does it rather than through a state channel.
      CratesReady: { c2s: null, s2c: "unknown", rate: [2, 4], cooldown: 1, raw: { Risk: "Low" } },
    },
    functions: {
      GetBalance: { data: null, ret: "f64", rate: [5, 10], auth: "Session", raw: { Risk: "Low" } },
      GetInventory: { data: null, ret: "unknown", rate: [5, 10], auth: "Session", raw: { Risk: "Low" } },
      GetClasses: { data: null, ret: "unknown", rate: [5, 10], auth: "Session", raw: { Risk: "Low" } },
    },
    channels: {},
  },

  //> Clans. Every one of these is reached through Network:GetRemote from
  //> ClanSystem / UIHandler, which is why they have to exist even though nothing
  //> in RS.Packets mentions them.
  3: {
    events: {
      ClanDataPacket: { s2c: "ClanPacket" },
      ClanAction: { c2s: "(string, Instance(Player)?)", rate: [5, 10], auth: "Session", raw: { Risk: "High" } },
      CreateClan: { c2s: "string", s2c: "string", rate: [2, 4], cooldown: 5, auth: "Session", raw: { Risk: "High" } },
      RequestClanJoin: { c2s: "string", rate: [2, 4], cooldown: 5, auth: "Session", raw: { Risk: "Normal" } },
      UpdateClanUI: { s2c: "string" },
      GetConfirmation: {
        c2s: "Instance(Player)",
        s2c: "Instance(Player)",
        rate: [5, 10],
        auth: "Session",
        raw: { Risk: "Normal" },
      },
      Jail: { c2s: null, rate: [2, 4], cooldown: 1, policy: "HasCharacter", auth: "Session", raw: { Risk: "High" } },
    },
    functions: {
      RequestClanData: { data: "string", ret: "ClanPacket", rate: [5, 10], auth: "Session", raw: { Risk: "Low" } },
      GetClanList: { data: null, ret: "ClanListMap", rate: [5, 10], auth: "Session", raw: { Risk: "Low" } },
    },
    channels: {},
  },

  //> Admin, session and the anti-cheat channel. The Sec* events carry
  //> Priority: Critical so a burst of gameplay traffic can never delay a heartbeat
  //> into the guard's timeout window and get a real player kicked.
  4: {
    events: {
      ServerMessage: { s2c: "string" },
      GlobalMessage: { s2c: "string" },
      //> TWO arguments, and this one was a live bug: /unview sends
      //> `(nil, "STOP")` and SpectateController listens for `(Target, Mode)`, but
      //> the Packet-era declaration named a single type, so "STOP" never arrived
      //> and Mode was always nil. Both optional -- Target is nil on a stop.
      Spectate: { s2c: "(Instance(Player)?, string?)" },
      //> trackServer builds a plain array of Players. Elements are OPTIONAL: a listed
      //> player leaving mid-send would otherwise drop the entire packet.
      Track: { s2c: "Instance(Player)?[]" },
      //> Fired with no arguments and the listener takes none.
      Untrack: { s2c: null },
      //> Reached through Network:GetRemote by ServerScriptService.Tools.Swap.
      //>
      //> RequireCharacterState is enforced by the "Constraints" policy (a superset of
      //> HasCharacter, which this used to declare). MaxDistance is enforced by the
      //> "Validate" middleware -- it CANNOT be done in a policy, because policies run
      //> ahead of deserialisation and the target has not been decoded yet. 250 is well
      //> past anything reachable in play, so it catches a teleport-swap rather than
      //> second-guessing the tool's own tighter radius check.
      SwapRemote: {
        c2s: "Instance(Player)",
        rate: [5, 10],
        policy: "Constraints",
        auth: "Session",
        raw: { Risk: "High" },
        extra: { RequireCharacterState: "Alive", MaxDistance: 250 },
      },
      TickSync: { c2s: null, s2c: "f64", unreliable: true, rate: [5, 10], raw: { Risk: "Low" } },
      //> Handshake must not be spammable: each one mints a new session. The 1s
      //> cooldown is looser than the client's 2s retry so a retry is never eaten.
      //> No auth anywhere on this channel -- SecHello is what CREATES the session.
      SecHello: { c2s: null, priority: "Critical", rate: [2, 4], cooldown: 1 },
      SecChallenge: { s2c: "(string, string)", priority: "Critical" },
      SecReport: { c2s: "SecReportData", priority: "Critical", rate: [5, 10], maxBytes: 512 },
      SecControl: { s2c: "(string, f64)", priority: "Critical" },

      //> Honeypots. Nothing in the game calls these and nothing ever should.
      //> Cheeto puts no event names on the wire -- traffic is multiplexed by
      //> WireId -- so the only way to find them is to read the generated client
      //> module, which is exactly what writing an exploit involves. A call here is
      //> proof of a fabricated packet: dropped before the payload is read, and
      //> reported as a violation.
      AdminSetPower: { c2s: "f64", honeypot: true, rate: [2, 4], raw: { Risk: "Critical" } },
      AdminGrantCurrency: {
        c2s: "(Instance(Player), f64)",
        honeypot: true,
        rate: [2, 4],
        raw: { Risk: "Critical" },
      },
    },
    functions: {},
    channels: {},
  },
};

// ---------------------------------------------------------------------------
// Emission. Nothing below here needs editing to add an endpoint.
// ---------------------------------------------------------------------------

// CooldownSeconds is the one constraint the runtime enforces by itself, and it
// rejects BEFORE deserialising, where the game's own Throttle() runs after. Only
// set it on genuinely one-shot actions, and always looser than the client's own
// retry cadence so a legitimate retry is never eaten.
//
// Policy names must be REGISTERED on the server or every packet on that event is
// dropped -- see CheetoPolicies. That is fail-closed by design; a typo here
// silently kills an endpoint, so grep CheetoPolicies before inventing a name.
// `extra` is emitted verbatim, so any schema attribute Cheeto supports can be set
// from here without touching this function: strings are quoted, numbers and
// booleans are not, and identifier-typed attributes (Risk) go through `raw`.
//
//     extra: { MaxDistance: 60, RequireCharacterState: "Alive", Idempotency: true }
//     raw:   { Risk: "High" }
function emitExtra(spec) {
  let s = "";
  for (const [key, value] of Object.entries(spec.extra || {})) {
    const literal = typeof value === "string" ? `"${value}"` : String(value);
    s += `,\n    ${key}: ${literal}`;
  }
  for (const [key, value] of Object.entries(spec.raw || {})) {
    s += `,\n    ${key}: ${value}`;
  }
  return s;
}

function inboundAttributes(spec) {
  const [perSecond, burst] = spec.rate || INBOUND_DEFAULTS.rate;
  let s = `,\n    RateLimitPerSecond: ${perSecond},\n    RateLimitBurst: ${burst}`;
  s += `,\n    MaxPacketBytes: ${spec.maxBytes || INBOUND_DEFAULTS.maxBytes}`;
  if (spec.cooldown) s += `,\n    CooldownSeconds: ${spec.cooldown}`;
  if (spec.policy) s += `,\n    Policy: "${spec.policy}"`;
  if (spec.auth) s += `,\n    Auth: "${spec.auth}"`;
  if (spec.honeypot) s += `,\n    Honeypot: true`;
  return s;
}

function emitEvent(name, dir, from, spec, data) {
  const type = spec.unreliable ? "Unreliable" : "Reliable";
  let s = `event ${name}${dir} {\n    From: ${from},\n    Type: ${type},\n    Call: ManyAsync`;
  if (spec.priority) s += `,\n    Priority: ${spec.priority}`;
  if (from === "Client") s += inboundAttributes(spec);
  //> extra/raw carry direction-agnostic attributes (Risk, Priority, WireId), so they
  //> are emitted for BOTH directions. They used to sit inside inboundAttributes,
  //> which meant a server-to-client event silently lost every one of them.
  s += emitExtra(spec);
  if (data != null) s += `,\n    Data: ${data}`;
  s += `\n}\n\n`;
  return s;
}

function emitFunction(name, spec) {
  let s = `function ${name}Fn {\n    Yield: Coroutine`;
  s += inboundAttributes(spec);
  s += emitExtra(spec);
  if (spec.data != null) s += `,\n    Data: ${spec.data}`;
  s += `,\n    Return: ${spec.ret}\n}\n\n`;
  return s;
}

function emitChannel(name, spec) {
  return (
    `channel ${name} {\n    Scope: ${spec.scope},\n    TickRate: ${spec.tickRate},` +
    `\n    Delta: ${spec.delta},\n    Data: ${spec.data}\n}\n\n`
  );
}

for (const [idx, spec] of Object.entries(GROUPS)) {
  let out = HEADER("ABRNet" + idx) + TYPES[idx] + "\n";

  for (const [name, e] of Object.entries(spec.events)) {
    if ("c2s" in e) out += emitEvent(name, "C2S", "Client", e, e.c2s);
    if ("s2c" in e) out += emitEvent(name, "S2C", "Server", e, e.s2c);
  }
  for (const [name, f] of Object.entries(spec.functions)) out += emitFunction(name, f);
  for (const [name, c] of Object.entries(spec.channels)) out += emitChannel(name, c);

  const dir = path.join(__dirname, "split", "g" + idx);
  fs.mkdirSync(path.join(dir, "generated"), { recursive: true });
  fs.writeFileSync(path.join(dir, "schema.blink"), out);
  console.log("wrote", path.relative(__dirname, path.join(dir, "schema.blink")));
}

// ---------------------------------------------------------------------------
// The Network.luau manifest, emitted from the same GROUPS above.
//
// This used to be a hand-maintained copy that "MUST stay in sync" with this
// file. It is now generated between sentinels, so adding an endpoint is one
// edit in one place and a missed sync is impossible.
// ---------------------------------------------------------------------------

const BEGIN = "--<< GENERATED MANIFEST -- do not edit, run `node gen.js` >>";
const END = "--<< END GENERATED MANIFEST >>";

function manifest() {
  const lines = [BEGIN];

  lines.push("local EVENTS = {");
  for (const [idx, spec] of Object.entries(GROUPS)) {
    const names = Object.keys(spec.events);
    if (names.length === 0) continue;
    lines.push(`\t--> group ${idx}`);
    for (const name of names) {
      const e = spec.events[name];
      const dirs = [`Group = ${idx}`];
      if ("c2s" in e) dirs.push("C2S = true");
      if ("s2c" in e) dirs.push("S2C = true");
      lines.push(`\t${name} = { ${dirs.join(", ")} },`);
    }
  }
  lines.push("}", "");

  lines.push("local FUNCTIONS = {");
  for (const [idx, spec] of Object.entries(GROUPS)) {
    for (const name of Object.keys(spec.functions)) lines.push(`\t${name} = ${idx},`);
  }
  lines.push("}", "");

  lines.push("local CHANNELS = {");
  for (const [idx, spec] of Object.entries(GROUPS)) {
    for (const name of Object.keys(spec.channels)) lines.push(`\t${name} = ${idx},`);
  }
  lines.push("}");

  lines.push(END);
  return lines.join("\n");
}

const networkPath = path.join(__dirname, "split", "Network.luau");
const source = fs.readFileSync(networkPath, "utf8");
const begin = source.indexOf(BEGIN);
const end = source.indexOf(END);
if (begin === -1 || end === -1) {
  console.error(
    `\nFAILED: could not find the manifest sentinels in split/Network.luau.\n` +
      `Expected a block delimited by:\n  ${BEGIN}\n  ${END}\n` +
      `Nothing was written to Network.luau; the schemas above are still correct.`
  );
  process.exit(1);
}

fs.writeFileSync(
  networkPath,
  source.slice(0, begin) + manifest() + source.slice(end + END.length)
);
console.log("wrote", path.relative(__dirname, networkPath), "(manifest block)");
