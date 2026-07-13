#!/bin/bash
# per-remote Data type; unset => unknown; "EMPTY" => no Data line
declare -A TYPE=( [PowerGain]="f64" [RegisterKill]="EMPTY" [UpdateBalance]="(f64, f64?)" )
emit_event() {
  local name="$1" dir="$2" from="$3"   # dir: C2S/S2C
  local t="${TYPE[$name]}"
  printf 'event %s%s {\n    From: %s,\n    Type: Reliable,\n    Call: ManyAsync' "$name" "$dir" "$from"
  if [ "$t" = "EMPTY" ]; then
    printf '\n}\n\n'
  elif [ -n "$t" ]; then
    printf ',\n    Data: %s\n}\n\n' "$t"
  else
    printf ',\n    Data: unknown\n}\n\n'
  fi
}
gen() {
  local idx="$1" events="$2" funcs="$3" extra="$4"
  local dir="split/g$idx"; mkdir -p "$dir/generated"
  {
    echo 'option Casing = Pascal'
    echo 'option ClientOutput = "generated/Client.luau"'
    echo 'option ServerOutput = "generated/Server.luau"'
    echo 'option TypesOutput = "generated/Types.luau"'
    echo 'option ProtocolVersion = 2'
    echo 'option WriteValidations = false'
    echo 'option EnableMicroProfiler = false'
    echo "option RemoteScope = \"ABNet$idx\""
    echo ''
    for e in $events; do emit_event "$e" C2S Client; emit_event "$e" S2C Server; done
    for f in $funcs; do printf 'function %sFn {\n    Yield: Coroutine,\n    Data: unknown,\n    Return: unknown\n}\n\n' "$f"; done
    printf '%s' "$extra"
  } > "$dir/schema.blink"
}
gen 1 "PaintTerritory MinimapData RevengeStrikeFX RollAura RegisterKill PowerGain" "GetCrateInfo GetBalance" ""
gen 2 "UpdateCrates UpdateBalance ClanDataPacket ClanAction GetConfirmation DeathOptions" "RequestClanData GetInventory" ""
gen 3 "EquipClass UpdateInventory EquipAura UpdateUI CreateClan RequestClanJoin UpdateClanUI" "GetClanList" ""
# g4: direct-instance remotes + TickSync (unreliable clock: C2S empty ping, S2C f64 UTC)
TICK=$'event TickSyncC2S {\n    From: Client,\n    Type: Unreliable,\n    Call: ManyAsync\n}\n\nevent TickSyncS2C {\n    From: Server,\n    Type: Unreliable,\n    Call: ManyAsync,\n    Data: f64\n}\n\n'
gen 4 "ServerMessage GlobalMessage Spectate Track Untrack SwapRemote" "" "$TICK"
