# Server Admin / OLD GAME native Cheeto integration

This package is the source of truth for the native Cheeto v2 networking layer installed in OLD GAME. It replaces the deleted legacy Server Admin bridge. There is no shared `remoteName + payload` dispatcher, no raw-remote fallback, and no client-origin request that reaches game authority without an explicit route, size bound, rate limit, authentication rule, and policy.

## Installed surface

The integration declares 95 explicit surfaces across five Studio-safe scopes:

| Scope | Responsibility |
| --- | --- |
| `g1` | bootstrap, server-delivered UI/catalog data, identity, admin, teleport, probes, and secure reporting |
| `g2` | battle pass, daily/timed rewards, codes, inventory, cosmetics, purchases, and marketplace honeypots |
| `g3` | full community maps, onboarding, building, sign text, build slots, rules, piano, and weather |
| `g4` | admin presentation/control, camera effects, AFK, and votekick |
| `g5` | server-issued Tool capabilities and action-specific Tool traffic |

Current manifest totals are 70 events, 19 functions, and 6 state channels. Of those routes, 35 accept client traffic, 40 send server traffic, and 5 are hidden honeypots.

`gen.js` is the only endpoint-spec source of truth. It emits the five schemas, the Luau compatibility manifest, and `endpoint-manifest.json`. Generated files must not be hand-edited.

## Security posture

Every scope uses protocol v2, `SecurityPreset = Maximum`, strict production checks, required policies, protocol/schema handshakes, replay protection, decode and payload budgets, fragmentation, backpressure, packet capture with production redaction, inspector/metrics, middleware, prediction, state channels, replication adapters, microprofiler labels, rotating transport names, and decoys. Scope `g1` also owns the client shield and signed security-report channel.

Tool traffic has additional controls:

- The server is the only authority that issues a Tool handle, capability, and expiry.
- Only Tools in the sending player's server-owned Backpack or Character can resolve.
- Current Instance attributes invalidate older capabilities immediately after rotation.
- One server authority loop rotates capabilities; separate Luau VMs resolve against the same authoritative Tool state.
- Routes are action-specific (`Input`, `Action`, `Aim`, `Click`, mouse position, sound, icon, client/server control, text, and building sync). A client never supplies a remote or handler name.
- Server-to-client `RemoteFunction` behavior is implemented as bounded request/reply events with an eight-second timeout, not an unbounded yielding call.

Roblox clients must receive some client code and transport Instances to communicate. At runtime, each scope exposes one opaque reliable transport, one opaque unreliable transport, and two decoys under a generated root. A client can inspect or fire anything it receives; security comes from server authority and validation, not from pretending replicated objects are secret.

## Runtime layout

The installed place uses this layout:

```text
ReplicatedStorage
  CheetoNetwork                 compatibility facade ModuleScript
    Manifest
    RuntimeClient
    ClientBootstrap
    SecureReport
    Client1 .. Client5

ServerScriptService
  CheetoServer
    Runtime
    Policies
    ServerBootstrap
    Server1 .. Server5
  Configs
    RemoteSecurityRegistry
```

The five `ServerAdminN_CHEETO_REMOTE_ROOT` folders are created at runtime. They are not authored content.

The server retains UI and client-script templates in `ServerStorage.ClientTemplates`. The server sends only an approved template when the player is entitled to that screen or runtime. To edit UI, edit those normal Studio Instances in `ServerStorage`; do not rebuild visual trees inside `CheetoNetwork` or place a full UI copy in `StarterGui`.

## Compatibility facade

Existing game code uses familiar APIs while each call maps directly to one manifest route:

```luau
local Network = require(game:GetService("ReplicatedStorage"):WaitForChild("CheetoNetwork"))

Network.RemoteEvents.AFKUpdate:FireServer(true)
Network.RemoteFunctions.GetServerList:InvokeServer()
Network.CommunityMaps.Open.OnClientEvent:Connect(function(map)
    -- existing behavior
end)
```

The facade never creates a missing Roblox remote. Missing declarations fail closed with a descriptive error.

Tool templates use the Tool-specific API:

```luau
local Network = require(game:GetService("ReplicatedStorage"):WaitForChild("CheetoNetwork"))
local Tool = script.Parent

local Action = Network:GetToolEvent(Tool, "Action")
Action:FireServer("Activate")

local ClientControl = Network:GetToolFunction(Tool, "ClientControl")
ClientControl.OnClientInvoke = function(mode)
    return mode == "Enabled"
end
```

## Files

- `gen.js`: endpoint declarations, wire IDs, policies, risk, limits, and schema settings.
- `generated/Manifest.luau`: compatibility-tree and security-route metadata.
- `generated/endpoint-manifest.json`: machine-readable endpoint inventory.
- `runtime/CheetoNetwork.luau`: fail-closed compatibility facade, probes, Tool capabilities, and lifecycle.
- `runtime/Policies.luau`: authentication, policy, character, ownership, and post-decode Tool validation.
- `runtime/ServerBootstrap.server.luau`: server startup, audit hooks, replication membership, sign filtering, and authoritative handlers.
- `runtime/ClientBootstrap.luau`: client handshake, probes, shield startup, and secure reporting.
- `runtime/SecureReport.luau`: signed report helper.
- `runtime/RemoteSecurityRegistry.server.luau`: read-only replicated-remote and function-binding audit.
- `split/g1..g5`: generated schemas, lockfiles, and Studio-safe modules.
- `verify-manifest.js`: route/security/invariant checks.
- `verify-sizes.js`: Studio source-size ceiling check.

## Regenerate and verify

From the repository root in PowerShell:

```powershell
node integrations/server-admin/gen.js
foreach ($group in 1..5) {
    lune run src/CLI/init.luau "integrations/server-admin/split/g$group/schema.blink" -- --yes
    lune run src/CLI/init.luau "integrations/server-admin/split/g$group/schema.blink" -- --check-lock --yes
}
node integrations/server-admin/verify-manifest.js
node integrations/server-admin/verify-sizes.js
```

Run `lune run Test -- --ci` from `test/` for the engine suite. Run `stylua --check` and `selene` before committing.

When syncing Studio, copy `RuntimeClient.luau` to the replicated runtime and `Runtime.luau` to the server runtime. They are intentionally different. Copy every regenerated `ClientN`/`ServerN` pair together. A generated server module paired with the client runtime will fail loudly by design.

## Live validation checklist

Before publishing the place:

1. Start a fresh Studio server/client session and wait for `[COMPLETE] Production startup`.
2. Confirm the audit reports 95 routes and zero legacy replicated remotes.
3. Confirm each transport root contains exactly four remote objects.
4. Grant all 28 migrated Tool templates; every Tool must have a numeric handle/capability, a future expiry, and no raw remote descendant.
5. Exercise a real server-to-client Tool request/reply and require a result before the timeout.
6. Check both `ReplicatedStorage` and `Workspace` from the client for non-Cheeto remotes.
7. Review the console for policy, canonicalization, timeout, infinite-yield, and profiler-balance errors.
8. Stop play and leave Studio in Edit mode. Publishing is a separate explicit action.

The current OLD GAME edit has recoverable backups at `ServerStorage.CodexCheetoBackups.BeforeCheetoReintegration_20260822_225431` and `ServerStorage.CodexCheetoBackups.RemovedLegacyRemotes_20260822_CheetoNative`.
