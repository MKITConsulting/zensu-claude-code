#!/bin/bash
set -u

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd -P)"
HUB_DIR="$PLUGIN_DIR/plugins/session-hub"
CONTRACT="$HUB_DIR/hooks/interaction-contract.json"
MANIFEST="$HUB_DIR/.claude-plugin/plugin.json"
LAUNCHER="$HUB_DIR/hooks/lib/session-hub-courier-v1.mjs"
DECISION_HOOK="$HUB_DIR/hooks/lib/session-hub-decision-v1.mjs"
UNIT="$PLUGIN_DIR/tests/structure/session-hub-courier-v1.test.js"
DECISION_UNIT="$PLUGIN_DIR/tests/structure/session-hub-decision-v1.test.js"

PASS=0; FAIL=0
check() {
  local label="$1" cond="$2"
  if [ "$cond" = "PASS" ]; then echo "  PASS  $label"; PASS=$((PASS+1));
  else echo "  FAIL  $label"; FAIL=$((FAIL+1)); fi
}
report() {
  echo "----"
  echo "test-session-hub-interaction: $PASS PASS / $FAIL FAIL"
}

if ! command -v node >/dev/null 2>&1; then
  check "I0 node is on PATH" FAIL
  report; exit 1
fi

WANT_CONTRACT='{"schemaVersion":1,"interaction":{"contract":2,"protocol":1,"pointer":"zensu/session-hub/v1/hub.json","maxLineBytes":262144,"courier":{"identifier":"dev.zensu.session-hub.courier","team":"3P6C5C4S5B"}}}'
GOT_CONTRACT="$(cat "$CONTRACT" 2>/dev/null)"
GOT_BYTES="$(wc -c < "$CONTRACT" 2>/dev/null | tr -d ' ')"
if [ "$GOT_CONTRACT" = "$WANT_CONTRACT" ] && [ "$GOT_BYTES" = "$(( ${#WANT_CONTRACT} + 1 ))" ]; then
  check "I1 the interaction contract is exactly the published one line" PASS
else
  check "I1 the interaction contract changed (got ${GOT_BYTES:-0} bytes)" FAIL
fi

. "$PLUGIN_DIR/tests/structure/lib-unit-registry.sh"
unit_check "I2 the session-hub-courier unit file passes" "$UNIT"
unit_check "I5 the session-hub-decision unit file passes" "$DECISION_UNIT"

OPTION_BAD="$(node -e '
  const m = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
  process.stdout.write(Object.hasOwn(m, "userConfig") ? JSON.stringify(m.userConfig) : "");
' "$MANIFEST" 2>&1)"
[ -z "$OPTION_BAD" ] \
  && check "I3 the manifest declares no userConfig; the development courier switch lives in ~/.zensu/config.json" PASS \
  || check "I3 the manifest declares userConfig ${OPTION_BAD:-<unreadable>}" FAIL

IMPORTS_BAD="$(node -e '
  const text = require("fs").readFileSync(process.argv[1], "utf8");
  const bad = [];
  for (const m of text.matchAll(/^(?:import|export)\s[^;]*?\sfrom\s+([\x27"])([^\x27"\n]+)\1/gm)) if (!m[2].startsWith("node:")) bad.push(m[2]);
  if (/\bimport\(|\brequire\(/.test(text)) bad.push("dynamic-load");
  process.stdout.write(bad.join(" "));
' "$LAUNCHER" 2>&1)"
[ -z "$IMPORTS_BAD" ] \
  && check "I4 the courier launcher loads only node: builtins, and only statically" PASS \
  || check "I4 the courier launcher loads more: $IMPORTS_BAD" FAIL

DECISION_IMPORTS_BAD="$(node -e '
  const text = require("fs").readFileSync(process.argv[1], "utf8");
  const bad = [];
  for (const m of text.matchAll(/^(?:import|export)\s[^;]*?\sfrom\s+([\x27"])([^\x27"\n]+)\1/gm)) if (!m[2].startsWith("node:") && m[2] !== "./session-hub-courier-v1.mjs") bad.push(m[2]);
  if (/\bimport\(|\brequire\(/.test(text)) bad.push("dynamic-load");
  if (/process\.stdout|console\./.test(text)) bad.push("writes-output");
  process.stdout.write(bad.join(" "));
' "$DECISION_HOOK" 2>&1)"
[ -z "$DECISION_IMPORTS_BAD" ] \
  && check "I6 the decision hook loads only node: builtins and the courier launcher, statically, and writes no output" PASS \
  || check "I6 the decision hook loads or writes more: $DECISION_IMPORTS_BAD" FAIL

unit_check_done "I2z every unit file the registry gives this suite was graded"

report
[ "$FAIL" -eq 0 ]
