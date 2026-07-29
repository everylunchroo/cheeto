// Spec of record for the "aura battles recode" Cheeto wire surface.
// Edit this file, then `node gen.js` to rewrite every split/gN/schema.blink.
//
// Split into groups because Studio rejects a Script.Source over 200,000 chars
// and each generated module inlines the whole ~135KB Cheeto runtime, leaving
// only ~60KB per module for endpoints. Keep the group manifest in
// split/Network.luau in sync with GROUPS below.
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
`;

// Player-instance array ELEMENTS are optional on purpose. A non-optional
// Instance(Player) raises a deserialize error and drops the whole packet if a
// listed player leaves mid-send; raw remotes used to deliver a nil hole.
const TYPES = {
  1: `
enum CellMode = { animate, damage, heal }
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
  2: `
struct Aura { AuraId: string, AuraName: string, FirstOwnerUserId: f64, ObtainedDate: f64, AmountOfTrades: u32 }
struct CrateSlots { Slot1: string, Slot2: string, Slot3: string, Slot4: string, Slot5: string }
struct CrateStock { RareCrate: CrateSlots, LegendaryCrate: CrateSlots, MythicalCrate: CrateSlots }
struct CrateState { Stock: CrateStock, RefreshAt: f64 }
`,
  3: `
struct ClanPacket { ClanName: string, PlayerList: Instance(Player)?[] }
map ClanListMap = { [string]: Instance(Player)?[] }
`,
  4: `
struct SecReportData { Seq: u32, Kind: string(0..24), Payload: string(0..160), Sig: string(0..96) }
`,
};

// c2s / s2c: null => no Data line (empty payload), undefined => direction absent.
const GROUPS = {
  1: {
    events: {
      TerritoryCells: { c2s: null, s2c: "(f64, buffer?, CellMode?)" },
      PaintTerritory: { c2s: "boolean" },
      RevengeStrikeFX: { s2c: "RevengeData" },
      RollAura: { s2c: "string[]" },
      RegisterKill: { s2c: null },
      PowerGain: { s2c: "f64" },
      EquipClass: { c2s: "string", s2c: "string?" },
      DeathOptions: { s2c: "Instance(Player)?" },
    },
    functions: {},
    channels: {},
  },
  2: {
    events: {
      UpdateBalance: { s2c: "(f64, f64?)" },
      UpdateInventory: { s2c: "(Aura[], string)" },
      EquipAura: { c2s: "string" },
      UpdateUI: { s2c: "(f64, f64, f64, f64)" },
      //> "I am listening, send me the snapshot" -- mirrors the TerritoryCells
      //> ready-ping. Without it a client that misses the join republish would
      //> wait on the Crates channel forever, since a channel is push-only.
      CratesReady: { c2s: null },
    },
    functions: {
      GetBalance: { data: null, ret: "f64" },
      GetInventory: { data: null, ret: "(Aura[]?, string?)" },
    },
    // Replaces the UpdateCrates broadcast AND the GetCrateInfo round-trip:
    // late joiners read the snapshot locally instead of invoking the server.
    channels: {
      Crates: { scope: "Global", tickRate: 5, delta: true, data: "CrateState" },
    },
  },
  3: {
    events: {
      ClanDataPacket: { s2c: "ClanPacket" },
      ClanAction: { c2s: "(string, Instance(Player)?)" },
      CreateClan: { c2s: "string", s2c: "string" },
      RequestClanJoin: { c2s: "string" },
      UpdateClanUI: { s2c: "string" },
      GetConfirmation: { c2s: "Instance(Player)", s2c: "Instance(Player)" },
      Jail: { c2s: null },
    },
    functions: {
      RequestClanData: { data: "string", ret: "ClanPacket" },
      GetClanList: { data: null, ret: "ClanListMap" },
    },
    channels: {},
  },
  // Admin/session traffic plus the anti-cheat channel. The Sec* events are
  // marked Priority: Critical so a burst of gameplay traffic can never delay a
  // heartbeat into the guard's timeout window -- that separation used to come
  // from giving them their own module, which no longer fits in four.
  4: {
    events: {
      ServerMessage: { s2c: "string" },
      GlobalMessage: { s2c: "string" },
      Spectate: { s2c: "(Instance(Player)?, string?)" },
      Track: { s2c: "Instance(Player)?[]" },
      Untrack: { s2c: null },
      SwapRemote: { c2s: "Instance(Player)" },
      TickSync: { c2s: null, s2c: "f64", unreliable: true },
      SecHello: { c2s: null, priority: "Critical" },
      SecChallenge: { s2c: "(string, string)", priority: "Critical" },
      SecReport: { c2s: "SecReportData", priority: "Critical" },
      SecControl: { s2c: "(string, f64)", priority: "Critical" },
    },
    functions: {},
    channels: {},
  },
};

// Client-to-server events get a rate limit. Server-to-client ones do not need
// one -- the server is the trusted sender. Limits are generous enough that real
// play never touches them; they exist so a spammed endpoint cannot be used to
// burn server CPU or reset anti-cheat sessions.
const C2S_RATE = { perSecond: 20, burst: 40 };
const RATE_OVERRIDES = {
  //> UI-driven or one-shot: a human cannot legitimately exceed these.
  Jail: { perSecond: 2, burst: 4 },
  EquipAura: { perSecond: 5, burst: 10 },
  EquipClass: { perSecond: 5, burst: 10 },
  CreateClan: { perSecond: 2, burst: 4 },
  ClanAction: { perSecond: 5, burst: 10 },
  RequestClanJoin: { perSecond: 2, burst: 4 },
  GetConfirmation: { perSecond: 5, burst: 10 },
  RequestClanData: { perSecond: 5, burst: 10 },
  GetBalance: { perSecond: 5, burst: 10 },
  GetInventory: { perSecond: 5, burst: 10 },
  GetClanList: { perSecond: 5, burst: 10 },
  CratesReady: { perSecond: 2, burst: 4 },
  //> Held-input and per-frame paths need real headroom.
  PaintTerritory: { perSecond: 30, burst: 60 },
  TerritoryCells: { perSecond: 5, burst: 10 },
  TickSync: { perSecond: 5, burst: 10 },
  SwapRemote: { perSecond: 5, burst: 10 },
  //> Handshake must not be spammable: each one mints a new session.
  SecHello: { perSecond: 2, burst: 4 },
  //> Heartbeat is every 3s; detections are rare.
  SecReport: { perSecond: 5, burst: 10 },
};

function rateFor(name) {
  return RATE_OVERRIDES[name] || C2S_RATE;
}

// Server-enforced cap on an inbound packet. Everything the client legitimately
// sends here is tiny (a bool, a name, a player ref); SecReport is the largest at
// ~300 bytes of signed fields. The cap costs nothing in normal play and bounds
// what a crafted packet can make the server allocate.
const MAX_PACKET_BYTES = { SecReport: 512 };
const DEFAULT_MAX_PACKET_BYTES = 256;

function maxBytesFor(name) {
  return MAX_PACKET_BYTES[name] || DEFAULT_MAX_PACKET_BYTES;
}

// CooldownSeconds is the one constraint the runtime enforces by itself, and it
// rejects BEFORE deserialising, where the game's own Throttle() runs after. Only
// set on genuinely one-shot actions, and always looser than the client's own
// retry cadence so a legitimate retry is never eaten:
//   SecHello retries every 2s, CratesReady re-asks every 2s.
const COOLDOWNS = {
  Jail: 1,
  CreateClan: 5,
  RequestClanJoin: 5,
  CratesReady: 1,
  SecHello: 1,
};

// Policy names must be REGISTERED on the server or every packet on that event is
// dropped -- see CheetoPolicies. "HasCharacter" only goes on events that cannot
// legitimately fire before the character exists; TerritoryCells and CratesReady
// are deliberately excluded because both are boot-time ready-pings.
const POLICIES = {
  Jail: "HasCharacter",
  SwapRemote: "HasCharacter",
  PaintTerritory: "HasCharacter",
};

function emitEvent(name, dir, from, type, data, priority) {
  let s = `event ${name}${dir} {\n    From: ${from},\n    Type: ${type},\n    Call: ManyAsync`;
  if (priority) s += `,\n    Priority: ${priority}`;
  if (from === "Client") {
    const r = rateFor(name);
    s += `,\n    RateLimitPerSecond: ${r.perSecond},\n    RateLimitBurst: ${r.burst}`;
    s += `,\n    MaxPacketBytes: ${maxBytesFor(name)}`;
    if (COOLDOWNS[name]) s += `,\n    CooldownSeconds: ${COOLDOWNS[name]}`;
    if (POLICIES[name]) s += `,\n    Policy: "${POLICIES[name]}"`;
  }
  if (data != null) s += `,\n    Data: ${data}`;
  s += `\n}\n\n`;
  return s;
}

for (const [idx, spec] of Object.entries(GROUPS)) {
  let out = HEADER("ABRNet" + idx) + TYPES[idx] + "\n";

  for (const [name, e] of Object.entries(spec.events)) {
    const type = e.unreliable ? "Unreliable" : "Reliable";
    if ("c2s" in e) out += emitEvent(name, "C2S", "Client", type, e.c2s, e.priority);
    if ("s2c" in e) out += emitEvent(name, "S2C", "Server", type, e.s2c, e.priority);
  }

  for (const [name, f] of Object.entries(spec.functions)) {
    const r = rateFor(name);
    out += `function ${name}Fn {\n    Yield: Coroutine`;
    out += `,\n    RateLimitPerSecond: ${r.perSecond},\n    RateLimitBurst: ${r.burst}`;
    out += `,\n    MaxPacketBytes: ${maxBytesFor(name)}`;
    if (COOLDOWNS[name]) out += `,\n    CooldownSeconds: ${COOLDOWNS[name]}`;
    if (POLICIES[name]) out += `,\n    Policy: "${POLICIES[name]}"`;
    if (f.data != null) out += `,\n    Data: ${f.data}`;
    out += `,\n    Return: ${f.ret}\n}\n\n`;
  }

  for (const [name, c] of Object.entries(spec.channels)) {
    out += `channel ${name} {\n    Scope: ${c.scope},\n    TickRate: ${c.tickRate},\n    Delta: ${c.delta},\n    Data: ${c.data}\n}\n\n`;
  }

  const dir = path.join(__dirname, "split", "g" + idx);
  fs.mkdirSync(path.join(dir, "generated"), { recursive: true });
  fs.writeFileSync(path.join(dir, "schema.blink"), out);
  console.log("wrote", path.relative(__dirname, path.join(dir, "schema.blink")));
}
