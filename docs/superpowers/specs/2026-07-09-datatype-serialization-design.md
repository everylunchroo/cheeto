# Datatype Serialization Coverage — Design

**Date:** 2026-07-09
**Status:** Implemented (Group A + B core shipped and roundtrip-verified; exotic tail deferred — see below)
**Subsystem:** 1 of 5 in the Cheeto roadmap (this spec is self-contained)

## Delivery note (what actually shipped)

18 value types added, each with a prefab, keyword, and a byte-exact write→read
roundtrip test that runs inside the CI `Test` suite (`test/Datatypes.luau`,
driven off blink's `export type` Read/Write pair with real `@lune/roblox`
datatypes; `TweenInfo` is mocked because Lune has no constructor for it):

`Vector2` (with `<enc>`), `Vector2int16`, `Vector3int16`, `Region3`, `UDim`,
`UDim2`, `Rect`, `Ray`, `NumberRange`, `PhysicalProperties`, `Axes`, `Faces`,
`EnumItem`, `TweenInfo`, `Font`, `NumberSequence`, `ColorSequence`, plus the
optional/array wrappers over them.

The generic enum type is named **`EnumItem`** (not `Enum`) — `Enum` collides
with user schemas that use it as an identifier (e.g. `enum Enum` in Test.blink).

**Deferred (honest gap):** the four Group B exotic types below
(`Path2DControlPoint`, `FloatCurveKey`, `RotationCurveKey`,
`CatalogSearchParams`) are **not** shipped. Lune has no constructors for them,
so they cannot be roundtrip-verified; shipping untested serialization codegen
would violate the "every non-trivial path leaves a runnable check" rule. They
are rarely networked in practice. They can be added later, compile-only, if a
concrete need appears.

> Note: the rename blink → Cheeto is a **separate** subsystem/spec. This document uses
> the current module/file names (`blink`, `Prefabs.luau`) because the rename hasn't run
> yet. Nothing here depends on the rename; the two are orthogonal.

## Goal

Extend blink's `.blink` IDL so it can (de)serialize **every Roblox value type that
meaningfully roundtrips over the network**, packing each into the existing opaque
buffer. This is the concrete core of the "auto-serialize everything" request.

## Why this is the real win (and what it is NOT)

Blink already packs all event data into a single `buffer` fired over one RemoteEvent.
That is *already* why a remote spy sees only opaque bytes — it is inherent, not a
feature to add. This spec does **not** add "hiding," a "private channel," or per-call
renaming (all discussed as theater/impossible). It adds **breadth of types** so a game
can send a `TweenInfo` or `NumberSequence` directly instead of hand-rolling it or
falling back to `unknown` (which defeats blink's buffer benefit).

## Current state

`src/Generator/Prefabs.luau` holds a `Types` table. Each entry is a `{ Read, Write }`
pair whose functions emit Luau that reads/writes buffer bytes. `vector`, `CFrame`, and
`Color3` are the reference templates: composite types reuse the primitive prefabs
(`Types.f32`, `Types.u8`, …) rather than hand-packing floats.

**Value types shipping today (11):** boolean, buffer, string, number (`u8`–`f64`,
`f16`), `vector` (Vector3), CFrame, Instance, Color3, BrickColor, DateTime,
DateTimeMillis, plus `unknown` and all structural types (struct/map/array/enum/set/
optional).

## Gap — types to add

Grouped by confidence. Each is one prefab following the `vector`/`CFrame`/`Color3`
template: components written through existing primitives, so **no hand-rolled float
packing**.

### Group A — user's explicit list + Zap parity (core, high value)

| Type | Encoding |
|------|----------|
| `Vector2` | 2 × f32 (accepts `<enc>` angle-param like `vector`) |
| `Vector2int16` | 2 × i16 |
| `Vector3int16` | 3 × i16 |
| `Region3` | 2 × vector (min corner, max corner) — axis-aligned, roundtrips exactly |
| `UDim` | f32 scale + i32 offset |
| `UDim2` | 2 × UDim |
| `Rect` | 2 × Vector2 (Min, Max) |
| `TweenInfo` | f32 Time + EnumItem EasingStyle + EnumItem EasingDirection + i32 RepeatCount + bool Reverses + f32 DelayTime |
| `NumberRange` | 2 × f32 (Min, Max) |
| `NumberSequence` | u32 count + N × (f32 Time, f32 Value, f32 Envelope) |
| `ColorSequence` | u32 count + N × (f32 Time, Color3 Value) |
| `Font` | string Family + EnumItem Weight + EnumItem Style |
| `PhysicalProperties` | 5 × f32 (Density, Friction, Elasticity, FrictionWeight, ElasticityWeight) |
| `Ray` | 2 × vector (Origin, Direction) |
| `Axes` | 1 byte bitmask (X, Y, Z) |
| `Faces` | 1 byte bitmask (Top, Bottom, Left, Right, Back, Front) |
| `Enum` | generic EnumItem: string EnumType name + u16 Value; read via `Enum[name]:FromValue(value)` |

### Group B — exotic, rarely networked (included per "everything serializable")

| Type | Encoding |
|------|----------|
| `Path2DControlPoint` | UDim2 Position + 2 × Vector2 tangents |
| `FloatCurveKey` | f32 Time + f32 Value + EnumItem Interpolation |
| `RotationCurveKey` | f32 Time + CFrame Value |
| `CatalogSearchParams` | struct of its string/number/EnumItem fields (heaviest; included but flagged) |

### Excluded — NOT serializable as data (with reason)

`RaycastParams`, `OverlapParams` (config objects, not data); `RBXScriptSignal`,
functions, threads, metatables, userdata handles (runtime handles — cannot cross the
network); `Instance` is already supported and is the only reference type that
replicates. "Everything serializable" honestly means "every **value** type," not these.

## Design decisions

1. **`Enum` generic type.** blink's existing `enum` keyword is a *schema* construct
   (tagged/unit unions). A runtime `EnumItem` of arbitrary type is different: we store
   the EnumType name as a string + the numeric value as u16, and reconstruct with
   `Enum[name]:FromValue(value)`. `ponytail:` u16 value covers every real Roblox enum;
   bump to u32 only if a future enum exceeds 65535 members.
2. **Variable-length composites** (`NumberSequence`, `ColorSequence`,
   `CatalogSearchParams` list fields) use a `u32` length prefix then per-element writes —
   identical to blink's existing array codegen. This is the one genuine design call and
   it follows the established pattern.
3. **Angle-param encoding** (`<i16>` etc.) is offered only where it's meaningful and
   already precedented: `Vector2`, `Region3`, `Ray` (they contain vectors). Fixed-layout
   types (`UDim`, `TweenInfo`, `Font`, …) take no angle param.
4. **Bitmask packing** for `Axes`/`Faces` — 6 bools in 1 byte, not 6 bytes.
5. **Reuse primitives everywhere.** No prefab writes raw `buffer.writef32` directly;
   they call `Types.f32.Write` etc., matching CFrame/vector.

## Touch points per type (mechanical, 3 files)

1. `src/Generator/Prefabs.luau` — add `Types.X = { Read, Write }` and `Primitives.X`.
2. `src/Lexer.luau` / `src/Parser.luau` — register the keyword so `type Foo = X` parses;
   wire `<enc>` angle-params for the three vector-bearing types.
3. `test/` + `docs/pages/language/4-types.mdx` — one write→read→equal roundtrip per type
   in the existing harness, one doc entry per type.

## Testing

Per type: a roundtrip assertion (`Write(value)` → `Read` → deep-equal to original) added
to the existing test harness (`test/Shared.luau` + `test/Test.luau`). Float types assert
within epsilon. Sequences test empty, single, and multi-keypoint cases. Enum tests cover
at least two distinct EnumTypes. This is the `ponytail` runnable check — if a prefab's
byte layout breaks, its roundtrip fails.

## Out of scope (separate specs)

- Rename blink → Cheeto + logo.
- Jolt/Netray/Zap **behavioral** gaps (reliability channels, typed-API ergonomics).
- IY / exploit detection.
- The movement anticheat (ships as a sibling module).

## Success criteria

- Every Group A + B type has a working prefab, keyword, roundtrip test, and doc entry.
- `blink` compiles a definition using each new type without error.
- All existing tests still pass (no regression to the 12 shipping types).
