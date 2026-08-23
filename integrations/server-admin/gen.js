// Server Admin / OLD GAME Cheeto integration source of truth.
//
// This replaces the deleted legacy string-dispatch bridge. Every legitimate
// surface owns an explicit Cheeto declaration, wire id, policy, risk, rate, and
// kill-switch name. Compatibility packing is per endpoint only: an endpoint may
// carry table.pack(...) while OLD GAME is migrated without sharing a generic
// "remote name + payload" tunnel with another feature.

const fs = require("fs");
const path = require("path");

const ROOT = __dirname;
const GROUP_COUNT = 5;

const common = {
  event: {
    rate: [12, 24],
    maxBytes: 8192,
    policy: "AuthenticatedPlayer",
    auth: "Session",
    risk: "ServerState",
    priority: "Gameplay",
  },
  fn: {
    rate: [6, 12],
    maxBytes: 16384,
    policy: "AuthenticatedPlayer",
    auth: "Session",
    risk: "ServerState",
    priority: "Gameplay",
  },
};

function e(tree, directions, overrides = {}) {
  return { kind: "event", tree, ...common.event, ...directions, ...overrides };
}

function f(tree, overrides = {}) {
  return { kind: "function", tree, ...common.fn, ...overrides };
}

function c(tree, scope = "Player", overrides = {}) {
  return { kind: "channel", tree, scope, tickRate: 20, delta: true, ...overrides };
}

function hiddenEvent(directions, overrides = {}) {
  return e(null, directions, overrides);
}

const G = {
  // Bootstrap, delivery, identity and command control.
  1: {
    Core_BuildSlotOwnership: c(["BuildSlotOwnershipChanged"]),
    Delivery_CommandCatalog: f(["ClientDelivery", "CommandCatalog"], {
      policy: "UIRequest",
      maxBytes: 131072,
      returnData: "string(0..131072)",
      directReturn: true,
    }),
    Delivery_RequestUI: f(["ClientDelivery", "RequestUI"], { policy: "UIRequest", maxBytes: 512 }),
    Identity_GetChatTag: f(["GetChatTag"], { policy: "ReadOnlyQuery", maxBytes: 256 }),
    Identity_GetGlobalLeaderboard: f(["GetGlobalLeaderboard"], { policy: "ReadOnlyQuery", maxBytes: 256 }),
    Identity_GetPlayerInfo: f(["GetPlayerInfo"], { policy: "ReadOnlyQuery", maxBytes: 256, reverse: "Identity_PlayerInfoPush" }),
    Identity_PlayerInfoPush: hiddenEvent({ s2c: true }, { risk: "ServerState" }),
    Admin_GlobalBanAnnounce: e(["GlobalBanAnnounce"], { c2s: true }, { policy: "AdminCommand", risk: "Admin", priority: "Critical", rate: [2, 4], maxBytes: 1024, idempotency: true, predict: true }),
    Admin_SendBackMessages: e(["RemoteEvents", "SendBackMessages"], { s2c: true }, { risk: "Moderation", priority: "Critical" }),
    Admin_GlobalAnnouncement: e(["RemoteEvents", "GlobalAnnouncement"], { s2c: true }, { risk: "Moderation", priority: "Critical" }),
    Admin_NewAdminNotification: e(["RemoteEvents", "NewAdminNotification"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Admin_OpenCommandsGui: e(["RemoteEvents", "OpenCommandsGui"], { s2c: true }, { risk: "Admin" }),
    Admin_JoinServer: e(["RemoteEvents", "JoinServer"], { c2s: true, s2c: true }, { policy: "TeleportRequest", risk: "Teleport", priority: "Critical", rate: [2, 4], maxBytes: 512, idempotency: true, predict: true }),
    Admin_GetCommands: f(["RemoteFunctions", "GetCommands"], { policy: "ReadOnlyQuery", maxBytes: 128 }),
    Admin_GetServerList: f(["RemoteFunctions", "GetServerList"], { policy: "ReadOnlyQuery", maxBytes: 256 }),
    Admin_JoinEventServer: f(["RemoteFunctions", "JoinEventServer"], { policy: "TeleportRequest", risk: "Teleport", priority: "Critical", rate: [2, 4], maxBytes: 512, idempotency: true, reverse: "Admin_JoinEventPrompt" }),
    Admin_JoinEventPrompt: hiddenEvent({ s2c: true }, { risk: "Teleport", priority: "Critical" }),
    System_PingProbe: hiddenEvent({ s2c: true }, { risk: "ServerState", priority: "Critical" }),
    System_PingReply: hiddenEvent({ c2s: true }, { policy: "ProbeReply", auth: null, rate: [4, 8], maxBytes: 128, risk: "ServerState", priority: "Critical" }),
    System_FpsProbe: hiddenEvent({ s2c: true }, { risk: "ServerState", priority: "Critical" }),
    System_FpsReply: hiddenEvent({ c2s: true }, { policy: "ProbeReply", auth: null, rate: [4, 8], maxBytes: 128, risk: "ServerState", priority: "Critical" }),
    SecHello: hiddenEvent({ c2s: true }, { packed: false, data: null, policy: "SecurityHandshake", auth: null, rate: [2, 4], maxBytes: 64, risk: "Admin", priority: "Critical", cooldown: 0.5 }),
    SecChallenge: hiddenEvent({ s2c: true }, { packed: false, data: "(string(1..96), string(1..96))", risk: "Admin", priority: "Critical" }),
    SecReport: hiddenEvent({ c2s: true }, { packed: false, data: "SecReportData", policy: "SecurityReport", auth: null, rate: [8, 16], maxBytes: 512, risk: "Admin", priority: "Critical" }),
    SecControl: hiddenEvent({ s2c: true }, { packed: false, data: "(string(1..32), f64)", risk: "Admin", priority: "Critical" }),
  },

  // Rewards, purchases, cosmetics and player economy.
  2: {
    Progress_BattlePassClaim: e(["RemoteEvents", "BattlePassClaim"], { c2s: true }, { policy: "RewardClaim", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Progress_BattlePassUpdate: c(["RemoteEvents", "BattlePassUpdate"]),
    Progress_DailyLoginClaim: e(["RemoteEvents", "DailyLoginClaim"], { c2s: true }, { policy: "RewardClaim", risk: "Marketplace", priority: "Critical", rate: [2, 4], maxBytes: 256, cooldown: 0.5, idempotency: true, predict: true }),
    Progress_DailyLoginUpdate: c(["RemoteEvents", "DailyLoginUpdate"]),
    Progress_RewardClaim: e(["RemoteEvents", "RewardClaim"], { c2s: true }, { policy: "RewardClaim", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Progress_RewardUpdate: c(["RemoteEvents", "RewardUpdate"]),
    Progress_RewardedAd: e(["RemoteEvents", "RewardedAdEvent"], { c2s: true, s2c: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [2, 4], maxBytes: 512, idempotency: true, predict: true }),
    Progress_DealsOffer: e(["RemoteEvents", "DealsOffer"], { s2c: true }, { risk: "Marketplace" }),
    Progress_TimedReward: f(["RemoteFunctions", "TimedReward"], { policy: "RewardClaim", risk: "Marketplace", priority: "Critical", rate: [4, 8], maxBytes: 512, idempotency: true }),
    Progress_RedeemCode: f(["RemoteFunctions", "RedeemCode"], { policy: "RewardClaim", risk: "Marketplace", priority: "Critical", rate: [2, 4], maxBytes: 512, cooldown: 0.5, idempotency: true }),
    Inventory_SkinsAction: f(["RemoteFunctions", "SkinsAction"], { policy: "InventoryMutation", risk: "Inventory", priority: "Critical", rate: [6, 12], maxBytes: 2048, idempotency: true }),
    Cosmetic_PaintCustomColors: f(["RemoteFunctions", "PaintCustomColors"], { policy: "CosmeticMutation", risk: "Cosmetic", rate: [8, 16], maxBytes: 2048, idempotency: true }),
    Purchase_GiftPlayerSelect: e(["RemoteEvents", "GiftPlayerSelect"], { c2s: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Purchase_Duplicate: e(["RemoteEvents", "PurchaseDuplicateEvent"], { c2s: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Purchase_Particle: e(["RemoteEvents", "PurchaseParticleEvent"], { c2s: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Purchase_Rotate: e(["RemoteEvents", "PurchaseRotateEvent"], { c2s: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Purchase_Spray: e(["RemoteEvents", "PurchaseSprayEvent"], { c2s: true }, { policy: "MarketplaceRequest", risk: "Marketplace", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Honeypot_PurchaseEvent: e(null, { c2s: true }, { policy: "Honeypot", auth: null, risk: "Marketplace", priority: "Critical", rate: [2, 4], maxBytes: 256, honeypot: true }),
    Honeypot_TestAnimationReveal: e(null, { c2s: true }, { policy: "Honeypot", auth: null, risk: "Cosmetic", priority: "Critical", rate: [2, 4], maxBytes: 256, honeypot: true }),
    Honeypot_ConvertTimeToOrbs: e(null, { c2s: true }, { policy: "Honeypot", auth: null, risk: "Marketplace", priority: "Critical", rate: [2, 4], maxBytes: 256, honeypot: true }),
  },

  // Building, community maps, onboarding, rules and world interaction.
  3: {
    Community_Open: e(["CommunityMaps", "Open"], { s2c: true }, { risk: "ServerState" }),
    Community_Request: f(["CommunityMaps", "Request"], { policy: "ReadOnlyQuery", maxBytes: 512 }),
    Community_State: c(["CommunityMaps", "State"]),
    Onboarding_Action: e(["OnboardingTutorial", "Action"], { c2s: true }, { policy: "OnboardingAction", risk: "ServerState", rate: [8, 16], maxBytes: 1024, predict: true }),
    Onboarding_Progress: c(["OnboardingTutorial", "Progress"]),
    Build_BuildAndStuff: e(["RemoteEvents", "buildandstuff"], { c2s: true }, { policy: "BuildMutation", risk: "Inventory", rate: [20, 40], maxBytes: 16384, predict: true }),
    Build_Paste: f(["RemoteFunctions", "Paste"], { policy: "BuildMutation", risk: "Inventory", rate: [5, 10], maxBytes: 32768, idempotency: true }),
    Build_Revert: f(["RemoteFunctions", "Revert"], { policy: "BuildMutation", risk: "Inventory", rate: [4, 8], maxBytes: 4096, idempotency: true }),
    Build_RevertVersions: e(["RemoteEvents", "RevertVersions"], { s2c: true }, { risk: "Inventory" }),
    Build_OpenSlots: e(["RemoteEvents", "OpenSlots"], { s2c: true }, { risk: "Inventory" }),
    Build_RequestSlotChange: e(["RequestBuildSlotChange"], { c2s: true }, { policy: "BuildMutation", risk: "Inventory", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
    Build_ChangeSignText: f(null, { policy: "BuildMutation", risk: "Inventory", rate: [2, 4], maxBytes: 1024, idempotency: true }),
    Rules_SettingChange: e(["RulesRemotes", "RequestSettingChange"], { c2s: true }, { policy: "RulesMutation", risk: "ServerState", rate: [6, 12], maxBytes: 1024, idempotency: true, predict: true }),
    Piano_Play: e(["Workspace", "GlobalPianoConnector"], { c2s: true, s2c: true }, { policy: "CharacterInteraction", risk: "Cosmetic", rate: [30, 60], maxBytes: 512 }),
    Weather_Lightning: e(["DynamicWeather", "Events", "Lightning"], { s2c: true }, { risk: "Cosmetic", priority: "Cosmetic" }),
    Honeypot_RequestNewRulesStatus: e(null, { c2s: true }, { policy: "Honeypot", auth: null, risk: "ServerState", priority: "Critical", rate: [2, 4], maxBytes: 256, honeypot: true }),
    Honeypot_SaveNewRulesAgreement: e(null, { c2s: true }, { policy: "Honeypot", auth: null, risk: "ServerState", priority: "Critical", rate: [2, 4], maxBytes: 256, honeypot: true }),
  },

  // Admin presentation, camera, control and voting.
  4: {
    Presentation_Color: e(["Color"], { s2c: true }, { risk: "Cosmetic", priority: "Cosmetic" }),
    Admin_ControlRemote: e(["ControlRemote"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Admin_BecomeControlled: e(["RemoteEvents", "BecomeControlled"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Admin_ControlThings: e(["RemoteEvents", "ControlThings"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Presentation_Blur: e(["RemoteEvents", "Blur"], { s2c: true }, { risk: "Cosmetic", priority: "Cosmetic" }),
    Presentation_ConvertOpen: e(["RemoteEvents", "ConvertOpen"], { s2c: true }, { risk: "Cosmetic" }),
    Presentation_Deaf: e(["RemoteEvents", "DeafEvent"], { s2c: true }, { risk: "Moderation", priority: "Critical" }),
    Presentation_CameraFix: e(["RemoteEvents", "FIX MY CAMERA NOW YOU NOOB!"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Presentation_FreezeFix: e(["RemoteEvents", "FIX MY FREEZE POSITION OMG U CANT GET NUN RIGHT!"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Presentation_FOV: e(["RemoteEvents", "FOV"], { s2c: true }, { risk: "Cosmetic" }),
    Presentation_ForceFirstPerson: e(["RemoteEvents", "ForceFirstPerson"], { s2c: true }, { risk: "Admin" }),
    Presentation_ForceFirstPersonEvent: e(["RemoteEvents", "ForceFirstPersonEvent"], { s2c: true }, { risk: "Admin" }),
    Presentation_Haunt: e(["RemoteEvents", "HauntEvent"], { s2c: true }, { risk: "Cosmetic" }),
    Presentation_POV: e(["RemoteEvents", "POV"], { s2c: true }, { risk: "Admin", priority: "Critical" }),
    Presentation_Timer: e(["RemoteEvents", "Timer"], { s2c: true }, { risk: "ServerState" }),
    Presentation_ChatTip: e(["RemoteEvents", "ChatTipSystem"], { s2c: true }, { risk: "Moderation" }),
    Presentation_AFK: e(["RemoteEvents", "AFKUpdate"], { c2s: true }, { policy: "AFKUpdate", risk: "ServerState", rate: [8, 16], maxBytes: 256 }),
    Vote_UIUpdate: e(["RemoteEvents", "VoteKickUIUpdate"], { s2c: true }, { risk: "Moderation", priority: "Critical" }),
    Vote_Vote: e(["RemoteEvents", "VoteKickVote"], { c2s: true, s2c: true }, { policy: "VoteKick", risk: "Moderation", priority: "Critical", rate: [3, 6], maxBytes: 512, idempotency: true, predict: true }),
  },

  // Server-issued tool capabilities. These are intentionally action-specific;
  // there is no universal tool-name dispatcher.
  5: {
    Tool_Input: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", rate: [30, 60], maxBytes: 2048 }),
    Tool_Action: hiddenEvent({ c2s: true, s2c: true }, { policy: "ToolCapability", risk: "Inventory", rate: [20, 40], maxBytes: 4096, predict: true }),
    Tool_Aim: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", rate: [45, 90], maxBytes: 1024, unreliable: true, reliabilityMode: "Latest", coalesceKey: "tool-aim" }),
    Tool_Click: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", rate: [15, 30], maxBytes: 1024 }),
    Tool_MousePosition: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", rate: [45, 90], maxBytes: 1024, unreliable: true, reliabilityMode: "Latest", coalesceKey: "tool-mouse" }),
    Tool_CharacterSound: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Cosmetic", rate: [20, 40], maxBytes: 512 }),
    Tool_SetIcon: hiddenEvent({ s2c: true }, { risk: "Cosmetic", priority: "Cosmetic" }),
    Tool_ClientControlRequest: hiddenEvent({ s2c: true }, { risk: "Inventory", priority: "Critical", maxBytes: 4096 }),
    Tool_ClientControlReply: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", priority: "Critical", rate: [12, 24], maxBytes: 4096 }),
    Tool_ServerControl: f(null, { policy: "ToolCapability", risk: "Inventory", rate: [12, 24], maxBytes: 4096 }),
    Tool_MouseLocationRequest: hiddenEvent({ s2c: true }, { risk: "Inventory", priority: "Gameplay", maxBytes: 2048 }),
    Tool_MouseLocationReply: hiddenEvent({ c2s: true }, { policy: "ToolCapability", risk: "Inventory", priority: "Gameplay", rate: [30, 60], maxBytes: 2048 }),
    Tool_ChangeText: f(null, { policy: "ToolCapability", risk: "Inventory", rate: [4, 8], maxBytes: 1024, idempotency: true }),
    Tool_SyncAPI: f(null, { policy: "ToolCapability", risk: "Inventory", rate: [20, 40], maxBytes: 32768, idempotency: true }),
  },
};

const TYPES = `
struct SecReportData {
    Seq: u32,
    Kind: string(1..32),
    Payload: string(0..192),
    Sig: string(1..128)
}
`;

function schemaHeader(group) {
  const shield = group === 1;
  return `option Casing = Pascal
option ClientOutput = "generated/Client.luau"
option ServerOutput = "generated/Server.luau"
option TypesOutput = "generated/Types.luau"
option RuntimeOutput = "generated/Runtime.luau"
option RuntimeRequire = "script.Parent.Runtime"
option RemoteScope = "ServerAdmin${group}"
option ProtocolVersion = 2
option EnableProtocolHandshake = true
option Version = 1
option MinimumSchemaVersion = 1
option SecurityProfile = Competitive
option SecurityPreset = Maximum
option StrictProduction = true
option RequirePolicies = true
option MaxPacketBytes = 131072
option MaxReliablePacketBytes = 131072
option MaxUnreliablePacketBytes = 1200
option RateLimitPerSecond = 60
option RateLimitBurst = 120
option MaxQueuedEvents = 256
option MaxPendingInvokes = 64
option InvokeTimeoutSeconds = 10
option ReliableFragmentBytes = 32768
option MaxInFlightFragments = 64
option FragmentTimeoutSeconds = 8
option MaxQueuedBytes = 1048576
option MaxBurstBytes = 262144
option LowPriorityShedding = true
option ReplayWindowSize = 256
option ReplayStaleSeconds = 20
option MaxDecodeOperations = 30000
option MaxPayloadDepth = 10
option MaxPayloadStringBytes = ${group === 1 ? 131072 : 8192}
option MaxTableKeys = 512
option ExposeMetrics = true
option EnableMiddleware = true
option EnablePrediction = true
option EnableStateChannels = true
option UseEmptyInstanceOptimization = true
option UseVarints = true
option UseBitPacking = true
option UseStringDictionaries = true
option UseBufferPooling = true
option BufferPoolLimit = 96
option EnablePacketCapture = true
option NoRawCaptureInProduction = true
option CaptureRedactions = "Token,Secret,Password,Code,Webhook,Key,Capability,Signature"
option CaptureLimit = 512
option EnableInspector = true
option EnableReplicationAdapters = true
option EnableMicroProfiler = true
option EnableHoneypots = true
option EnableClientShield = ${shield}
option ClientShieldStrict = false
option ClientShieldKick = false
option ClientShieldProbeIntervalSeconds = 1.25
option ClientShieldReportCooldownSeconds = 2
option ClientShieldScoreThreshold = 14
option EnableRemoteNameRotation = true
option RemoteNameRotationSeconds = 45
option EnableRemoteDecoys = true
option RemoteDecoyCount = 2
option SyncValidation = false
option WriteValidations = false
`;
}

function inbound(spec) {
  const [perSecond, burst] = spec.rate;
  let out = `,\n    Policy: "${spec.policy}",\n    RateLimitPerSecond: ${perSecond},\n    RateLimitBurst: ${burst},\n    MaxPacketBytes: ${spec.maxBytes}`;
  if (spec.auth) out += `,\n    Auth: "${spec.auth}"`;
  if (spec.cooldown) out += `,\n    CooldownSeconds: ${spec.cooldown}`;
  if (spec.idempotency) out += `,\n    Idempotency: true`;
  if (spec.honeypot) out += `,\n    Honeypot: true`;
  // ToolCapability's Validate middleware resolves the first two values in the
  // packed args as a server handle + expiring capability.
  if (spec.policy === "ToolCapability") out += `,\n    RequireObjectHandle: true`;
  return out;
}

function eventDecl(name, from, spec, wire) {
  const suffix = from === "Client" ? "C2S" : "S2C";
  const type = spec.unreliable ? "Unreliable" : "Reliable";
  let out = `event ${name}${suffix} {\n    WireId: ${wire},\n    From: ${from},\n    Type: ${type},\n    Call: ManyAsync,\n    Risk: ${spec.risk},\n    Priority: ${spec.priority}`;
  if (from === "Client") out += inbound(spec);
  if (spec.unreliable && spec.reliabilityMode) out += `,\n    ReliabilityMode: ${spec.reliabilityMode}`;
  if (spec.unreliable && spec.coalesceKey) out += `,\n    CoalesceKey: "${spec.coalesceKey}"`;
  const data = spec.packed === false ? spec.data : "unknown";
  if (data != null) out += `,\n    Data: ${data}`;
  return out + "\n}\n\n";
}

function functionDecl(name, spec, wire) {
  return `function ${name}Fn {\n    WireId: ${wire},\n    Yield: Coroutine,\n    Risk: ${spec.risk},\n    Priority: ${spec.priority}${inbound(spec)},\n    Data: unknown,\n    Return: ${spec.returnData || "unknown"}\n}\n\n`;
}

function channelDecl(name, spec, wire) {
  return `channel ${name} {\n    WireId: ${wire},\n    Scope: ${spec.scope},\n    TickRate: ${spec.tickRate},\n    Delta: ${spec.delta},\n    Data: unknown,\n    MaxQueuedEvents: 128\n}\n\n`;
}

function lua(value, indent = 0) {
  const pad = "\t".repeat(indent);
  if (value === null) return "nil";
  if (typeof value === "boolean" || typeof value === "number") return String(value);
  if (typeof value === "string") return JSON.stringify(value);
  if (Array.isArray(value)) return `{ ${value.map((v) => lua(v, indent + 1)).join(", ")} }`;
  const rows = Object.entries(value).map(([k, v]) => `${pad}\t[${JSON.stringify(k)}] = ${lua(v, indent + 1)},`);
  return `{\n${rows.join("\n")}\n${pad}}`;
}

const manifest = { GroupCount: GROUP_COUNT, Events: {}, Functions: {}, Channels: {}, SecurityRoutes: {} };
const endpointRows = [];

for (let group = 1; group <= GROUP_COUNT; group += 1) {
  const dir = path.join(ROOT, "split", `g${group}`);
  fs.mkdirSync(dir, { recursive: true });
  let schema = schemaHeader(group) + (group === 1 ? TYPES : "") + "\n";
  let index = 1;

  for (const [name, spec] of Object.entries(G[group])) {
    const baseWire = group * 1000 + index * 10;
    index += 1;
    const packed = spec.packed !== false;
    const commonManifest = {
      Group: group,
      Tree: spec.tree,
      Packed: packed,
      Policy: spec.policy || null,
      Risk: spec.risk || null,
      Predict: spec.predict === true,
      Reverse: spec.reverse || null,
      Honeypot: spec.honeypot === true,
      DirectReturn: spec.directReturn === true,
    };

    if (spec.kind === "event") {
      const entry = { ...commonManifest, C2S: !!spec.c2s, S2C: !!spec.s2c };
      manifest.Events[name] = entry;
      if (spec.c2s) schema += eventDecl(name, "Client", spec, baseWire);
      if (spec.s2c) schema += eventDecl(name, "Server", spec, baseWire + (spec.c2s ? 1 : 0));
      if (!spec.tree) manifest.SecurityRoutes[name] = true;
    } else if (spec.kind === "function") {
      manifest.Functions[name] = commonManifest;
      schema += functionDecl(name, spec, baseWire);
    } else {
      manifest.Channels[name] = { ...commonManifest, Scope: spec.scope };
      schema += channelDecl(name, spec, baseWire);
    }

    endpointRows.push({ name, group, wireId: baseWire, ...spec });
  }

  fs.writeFileSync(path.join(dir, "schema.blink"), schema);
}

const generated = path.join(ROOT, "generated");
fs.mkdirSync(generated, { recursive: true });
fs.writeFileSync(path.join(generated, "Manifest.luau"), `-- Generated by gen.js; do not edit.\nreturn ${lua(manifest)}\n`);
fs.writeFileSync(path.join(generated, "endpoint-manifest.json"), JSON.stringify({ version: 1, groups: GROUP_COUNT, endpoints: endpointRows }, null, 2) + "\n");

console.log(`generated ${endpointRows.length} explicit Server Admin surfaces across ${GROUP_COUNT} Cheeto scopes`);
