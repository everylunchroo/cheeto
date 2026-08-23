const fs = require("fs");
const path = require("path");

const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, "generated", "endpoint-manifest.json"), "utf8"));
const seenNames = new Set();
const seenScopes = new Set();
const seenWires = new Set();
const errors = [];
const EXPECTED_COUNTS = { endpoints: 95, event: 70, function: 19, channel: 6, c2s: 35, s2c: 40, honeypot: 5 };

for (const endpoint of manifest.endpoints) {
  if (seenNames.has(endpoint.name)) errors.push(`duplicate endpoint name ${endpoint.name}`);
  seenNames.add(endpoint.name);
  const scope = `g${endpoint.group}`;
  const wire = `${scope}:${endpoint.wireId}`;
  if (seenWires.has(wire)) errors.push(`duplicate wire id ${wire}`);
  seenWires.add(wire);
  seenScopes.add(scope);

  if (endpoint.kind !== "channel" && endpoint.c2s && !endpoint.policy) {
    errors.push(`${endpoint.name} accepts client traffic without a policy`);
  }
  if (endpoint.c2s && (!endpoint.rate || !endpoint.maxBytes)) {
    errors.push(`${endpoint.name} accepts client traffic without rate/size bounds`);
  }
  if (endpoint.kind === "function" && !endpoint.policy) {
    errors.push(`${endpoint.name} function has no policy`);
  }
  if (endpoint.honeypot && endpoint.tree) {
    errors.push(`${endpoint.name} honeypot is exposed through the legitimate compatibility tree`);
  }
}

if (seenScopes.size !== manifest.groups) errors.push(`expected ${manifest.groups} scopes, found ${seenScopes.size}`);
if (manifest.endpoints.length !== EXPECTED_COUNTS.endpoints) {
  errors.push(`expected ${EXPECTED_COUNTS.endpoints} declared surfaces, found ${manifest.endpoints.length}`);
}

const counts = manifest.endpoints.reduce((out, endpoint) => {
  out[endpoint.kind] = (out[endpoint.kind] || 0) + 1;
  if (endpoint.c2s) out.c2s += 1;
  if (endpoint.s2c) out.s2c += 1;
  if (endpoint.honeypot) out.honeypot += 1;
  return out;
}, { event: 0, function: 0, channel: 0, c2s: 0, s2c: 0, honeypot: 0 });

for (const [name, expected] of Object.entries(EXPECTED_COUNTS)) {
  const actual = name === "endpoints" ? manifest.endpoints.length : counts[name];
  if (actual !== expected) errors.push(`expected ${expected} ${name}, found ${actual}`);
}

for (const name of [
  "Community_Open",
  "Community_Request",
  "Community_State",
  "Build_ChangeSignText",
  "Tool_Input",
  "Tool_Action",
  "Tool_Aim",
  "Tool_Click",
  "Tool_MousePosition",
  "Tool_CharacterSound",
  "Tool_SetIcon",
  "Tool_ClientControlRequest",
  "Tool_ClientControlReply",
  "Tool_ServerControl",
  "Tool_MouseLocationRequest",
  "Tool_MouseLocationReply",
  "Tool_ChangeText",
  "Tool_SyncAPI",
]) {
  const endpoint = manifest.endpoints.find((entry) => entry.name === name);
  if (!endpoint) errors.push(`required endpoint ${name} is missing`);
  if (name.startsWith("Tool_") && endpoint && endpoint.group !== 5) errors.push(`${name} must remain in tool scope g5`);
  if (name.startsWith("Tool_") && endpoint && endpoint.tree !== null) errors.push(`${name} must remain hidden from the compatibility tree`);
  if (name.startsWith("Tool_") && endpoint && endpoint.c2s && endpoint.policy !== "ToolCapability") {
    errors.push(`${name} client traffic must use ToolCapability`);
  }
}

for (let group = 1; group <= manifest.groups; group += 1) {
  const schema = fs.readFileSync(path.join(__dirname, "split", `g${group}`, "schema.blink"), "utf8");
  for (const setting of [
    "option ProtocolVersion = 2",
    "option SecurityPreset = Maximum",
    "option StrictProduction = true",
    "option RequirePolicies = true",
    "option EnableRemoteNameRotation = true",
    "option EnableRemoteDecoys = true",
  ]) {
    if (!schema.includes(setting)) errors.push(`g${group} is missing ${setting}`);
  }
}

const generatedClient = fs.readFileSync(path.join(__dirname, "split", "g5", "generated", "Client.luau"), "utf8");
const generatedClientRuntime = fs.readFileSync(path.join(__dirname, "split", "g5", "generated", "RuntimeClient.luau"), "utf8");
const generatedServerRuntime = fs.readFileSync(path.join(__dirname, "split", "g5", "generated", "Runtime.luau"), "utf8");
const facade = fs.readFileSync(path.join(__dirname, "runtime", "CheetoNetwork.luau"), "utf8");
if (!generatedClient.includes("BindClientRemotes(ProcessReliablePacket, ProcessUnreliablePacket)")) {
  errors.push("generated client does not follow authoritative rotating transport bindings");
}
if (!generatedClientRuntime.includes('Source == nil or Source == "Server"')) {
  errors.push("client runtime does not normalize its server peer key");
}
if (!generatedServerRuntime.includes('GetAttribute("RotationLoopActive")')) {
  errors.push("server runtime does not enforce one rotation loop per scope");
}
if (!facade.includes("CheetoCapabilityExpiresAt") || !facade.includes("CheetoToolAuthorityActive")) {
  errors.push("tool facade is missing expiring, single-owner server capability authority");
}
if (/Instance\.new\(["'](?:RemoteEvent|RemoteFunction|UnreliableRemoteEvent)["']\)/.test(facade)) {
  errors.push("compatibility facade must never create raw Roblox remotes");
}

if (errors.length) {
  for (const error of errors) console.error(`ERROR: ${error}`);
  process.exit(1);
}

console.log(JSON.stringify({ endpoints: manifest.endpoints.length, scopes: manifest.groups, ...counts }, null, 2));
