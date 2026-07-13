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
`;

const TYPES = {
  1: `
struct CrateSlots { Slot1: string, Slot2: string, Slot3: string, Slot4: string, Slot5: string }
struct CrateStock { RareCrate: CrateSlots, LegendaryCrate: CrateSlots, MythicalCrate: CrateSlots }
struct MinimapMeta { minX: f64, maxX: f64, minZ: f64, maxZ: f64, w: u16, h: u16, total: u32, chunks: u16 }
enum MinimapPacket = "Kind" {
    Meta { Data: MinimapMeta },
    Chunk { Index: u16, Data: buffer }
}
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
struct CrateSlots { Slot1: string, Slot2: string, Slot3: string, Slot4: string, Slot5: string }
struct CrateStock { RareCrate: CrateSlots, LegendaryCrate: CrateSlots, MythicalCrate: CrateSlots }
struct Aura { AuraId: string, AuraName: string, FirstOwnerUserId: f64, ObtainedDate: f64, AmountOfTrades: u32 }
struct ClanPacket { ClanName: string, PlayerList: Instance(Player)[] }
`,
  3: `
struct Aura { AuraId: string, AuraName: string, FirstOwnerUserId: f64, ObtainedDate: f64, AmountOfTrades: u32 }
map ClanListMap = { [string]: Instance(Player)[] }
`,
  4: `\n`,
};

// value === null => empty (no Data line). unreliable => Type: Unreliable.
const GROUPS = {
  1: {
    events: {
      PaintTerritory: { c2s: "boolean", s2c: null },
      MinimapData: { c2s: null, s2c: "MinimapPacket" },
      RevengeStrikeFX: { c2s: null, s2c: "RevengeData" },
      RollAura: { c2s: null, s2c: "string[]" },
      RegisterKill: { c2s: null, s2c: null },
      PowerGain: { c2s: null, s2c: "f64" },
    },
    functions: {
      GetCrateInfo: { data: null, ret: "(CrateStock, f64)" },
      GetBalance: { data: null, ret: "f64" },
    },
  },
  2: {
    events: {
      UpdateCrates: { c2s: null, s2c: "(CrateStock, f64)" },
      UpdateBalance: { c2s: null, s2c: "(f64, f64?)" },
      ClanDataPacket: { c2s: null, s2c: "ClanPacket" },
      ClanAction: { c2s: "(string, Instance(Player)?)", s2c: null },
      GetConfirmation: { c2s: "Instance(Player)", s2c: "Instance(Player)" },
      DeathOptions: { c2s: null, s2c: "Instance(Player)?" },
    },
    functions: {
      RequestClanData: { data: "string", ret: "ClanPacket" },
      GetInventory: { data: null, ret: "(Aura[]?, string?)" },
    },
  },
  3: {
    events: {
      EquipClass: { c2s: "string", s2c: "string?" },
      UpdateInventory: { c2s: null, s2c: "(Aura[], string)" },
      EquipAura: { c2s: "string", s2c: null },
      UpdateUI: { c2s: null, s2c: "(f64, f64, f64, f64)" },
      CreateClan: { c2s: "string", s2c: "string" },
      RequestClanJoin: { c2s: "string", s2c: null },
      UpdateClanUI: { c2s: null, s2c: "string" },
    },
    functions: {
      GetClanList: { data: null, ret: "ClanListMap" },
    },
  },
  4: {
    events: {
      ServerMessage: { c2s: null, s2c: "string" },
      GlobalMessage: { c2s: null, s2c: "string" },
      Spectate: { c2s: null, s2c: "(Instance(Player)?, string?)" },
      Track: { c2s: null, s2c: "Instance(Player)[]" },
      Untrack: { c2s: null, s2c: null },
      SwapRemote: { c2s: "Instance(Player)", s2c: null },
      TickSync: { c2s: null, s2c: "f64", unreliable: true },
    },
    functions: {},
  },
};

function emitEvent(name, dir, from, type, data) {
  let s = `event ${name}${dir} {\n    From: ${from},\n    Type: ${type},\n    Call: ManyAsync`;
  if (data != null) s += `,\n    Data: ${data}`;
  s += `\n}\n\n`;
  return s;
}

for (const [idx, spec] of Object.entries(GROUPS)) {
  let out = HEADER("ABNet" + idx) + TYPES[idx] + "\n";
  for (const [name, e] of Object.entries(spec.events)) {
    const type = e.unreliable ? "Unreliable" : "Reliable";
    out += emitEvent(name, "C2S", "Client", type, e.c2s);
    out += emitEvent(name, "S2C", "Server", type, e.s2c);
  }
  for (const [name, f] of Object.entries(spec.functions)) {
    out += `function ${name}Fn {\n    Yield: Coroutine`;
    if (f.data != null) out += `,\n    Data: ${f.data}`;
    if (f.ret != null) out += `,\n    Return: ${f.ret}`;
    out += `\n}\n\n`;
  }
  const dir = path.join("integrations/aura-battles/split", "g" + idx);
  fs.mkdirSync(path.join(dir, "generated"), { recursive: true });
  fs.writeFileSync(path.join(dir, "schema.blink"), out);
  console.log("wrote g" + idx + " schema");
}
