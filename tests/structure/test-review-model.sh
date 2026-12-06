#!/bin/bash
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CONFIG_LIB="$ROOT/hooks/lib/zensu-config.sh"
HELPER="$ROOT/hooks/lib/zensu-review-model.sh"
LIB="$ROOT/hooks/lib/review-packet-v1.js"
GATE_LIB="$ROOT/hooks/lib/review-gate-v1.js"
LOG="$ROOT/hooks/lib/zensu-log.sh"
AUDIT="$ROOT/hooks/lib/zensu-edit-landing.sh"
TDD_LIB="$ROOT/hooks/lib/zensu-tdd-phase.sh"
STATE_LIB="$ROOT/hooks/lib/zensu-autopilot-state.sh"
POSTREV="$ROOT/hooks/post-review-tdd-delegate.sh"
STOP="$ROOT/hooks/stop-chain-enforcer.sh"
TEMPLATE="$ROOT/templates/workflows/zensu-review-v1.js"
SELF_REVIEW="$ROOT/skills/self-review/SKILL.md"
BUDGET_SUITE="$ROOT/tests/structure/test-skill-text-budget.sh"
BASELINE="$ROOT/tests/session-control/initialize-baseline.sh"

ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ac)
      [ $# -ge 2 ] || { echo "test-review-model: --ac needs a criterion id" >&2; exit 2; }
      ONLY="$2"
      shift 2
      ;;
    *) echo "usage: test-review-model.sh [--ac AC-NNN]" >&2; exit 2 ;;
  esac
done
case "$ONLY" in
  ""|AC-001|AC-002|AC-003|AC-004|AC-005|AC-006|AC-007|AC-008|AC-009|AC-011) ;;
  *) echo "test-review-model: no check group for '$ONLY' (groups: AC-001 to AC-009 and AC-011)" >&2; exit 2 ;;
esac

PASS=0; FAIL=0; SKIP=0
check() {
  case "$2" in
    (PASS) echo "  PASS  $1"; PASS=$((PASS+1)) ;;
    (SKIP) echo "  SKIP  $1"; SKIP=$((SKIP+1)) ;;
    (*) echo "  FAIL  $1"; FAIL=$((FAIL+1)) ;;
  esac
}
verdict() { if [ "$1" -eq 0 ]; then echo PASS; else echo FAIL; fi; }
wants() {
  [ -z "$ONLY" ] && return 0
  local id
  for id in "$@"; do
    [ "$id" = "$ONLY" ] && return 0
  done
  return 1
}
ac_check() {
  wants "$1" || return 0
  check "$2" "$3"
}
finish() {
  echo "----"
  echo "test-review-model: $PASS PASS / $FAIL FAIL / $SKIP SKIP"
  [ "$FAIL" -eq 0 ] && [ "$((PASS + SKIP))" -gt 0 ]
}
flat() { printf '%s' "$1" | tr '\t\n' '| '; }

if ! command -v node >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
  check "RVM0 node and git are available" FAIL
  finish; exit
fi
if [ "$(node -p process.platform 2>/dev/null)" = win32 ]; then
  check "RVM0 the PATH shims, links and hook fixtures of this suite are POSIX-only, so native Windows stays unverified" SKIP
  finish; exit
fi

for f in "$CONFIG_LIB" "$HELPER" "$LIB" "$GATE_LIB" "$LOG" "$AUDIT" "$TDD_LIB" "$STATE_LIB" "$POSTREV" "$STOP" "$TEMPLATE" "$SELF_REVIEW" "$BUDGET_SUITE" "$BASELINE"; do
  [ -f "$f" ]
  check "RVM0 required file exists: ${f#"$ROOT"/}" "$(verdict $?)"
done
{ bash -n "$CONFIG_LIB" && bash -n "$HELPER" && node --check "$LIB" && node --check "$GATE_LIB"; } >/dev/null 2>&1
check "RVM0 the resolver library, its helper and the packet and gate modules parse" "$(verdict $?)"

WORK="$(mktemp -d 2>/dev/null)" || { check "RVM0 scratch directory" FAIL; finish; exit; }
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd -P "$WORK" && pwd -P)"
export CLAUDE_PLUGIN_ROOT="$ROOT"
export ZENSU_TEST_PLUGIN_DATA="$WORK/plugin-data"
export ZENSU_CONFIG="$WORK/config.json"
unset CLAUDE_AGENT_TYPE ZENSU_CHAIN ZENSU_EDIT_LANDING_GATE 2>/dev/null || true
printf '{"evidence":{"fullSuiteGate":"advisory","acceptanceGate":"advisory"}}\n' > "$ZENSU_CONFIG"
source "$TDD_LIB"
source "$CONFIG_LIB"

NODE_REAL="$(command -v node)"
BASH_REAL="$(command -v bash)"
mkdir -p "$WORK/bin" "$WORK/shimbin" "$WORK/faultbin" "$WORK/junkbin" "$WORK/emptybin" "$WORK/nodefailbin"
cat > "$WORK/bin/node" <<SHIM
#!/bin/bash
echo x >> "$WORK/node-calls"
exec "$NODE_REAL" "\$@"
SHIM
cat > "$WORK/shimbin/bash" <<SHIM
#!/bin/sh
: > "$WORK/bash-ran"
exec "$BASH_REAL" "\$@"
SHIM
cat > "$WORK/faultbin/bash" <<SHIM
#!/bin/sh
case "\$1" in
  (*/zensu-review-model.sh) exit 3 ;;
esac
exec "$BASH_REAL" "\$@"
SHIM
cat > "$WORK/junkbin/bash" <<SHIM
#!/bin/sh
case "\$1" in
  (*/zensu-review-model.sh) printf 'panel=sonnet\tconfig\n'; exit 0 ;;
esac
exec "$BASH_REAL" "\$@"
SHIM
cat > "$WORK/nodefailbin/node" <<'SHIM'
#!/bin/sh
exit 1
SHIM
chmod +x "$WORK/bin/node" "$WORK/shimbin/bash" "$WORK/faultbin/bash" "$WORK/junkbin/bash" "$WORK/nodefailbin/node"

DEFAULT_ROLES="panel=inherit judge=inherit judge-second=inherit consume=inherit"
DEFAULT_LINE="$(printf '%s\tdefault\t' "$DEFAULT_ROLES")"
MODELS_TAIL="Set each reviewer's Agent-tool model parameter to its role's value and leave it out for inherit. If the Agent tool refuses a role's model, spawn that role's reviewers without the parameter for the rest of the round and name the refusal in your report. Roles: panel is every zensu:review-aspect spawn, judge the zensu:review-judge run, judge-second its judge_run: second run, consume the zensu:code-reviewer spawn."
SENT_PLAIN="(with run_in_background: false where the Agent tool offers that parameter; a background run is routed when its report arrives)"
CLAUSE=", and with model: 'opus' where it offers that one"
SENT_OPUS="(with run_in_background: false where the Agent tool offers that parameter${CLAUSE}; a background run is routed when its report arrives)"

resolve_in() {
  local home="$1" override="$2"
  shift 2
  (
    export HOME="$home"
    if [ -n "$override" ]; then export ZENSU_CONFIG="$override"; else unset ZENSU_CONFIG; fi
    unset CLAUDE_PROJECT_DIR
    PATH="$WORK/bin:$PATH"
    zensu_review_model_resolve "$@"
  )
}
node_calls() { wc -l < "$WORK/node-calls" 2>/dev/null | tr -d ' '; }
occurrences() { printf '%s' "$1" | grep -oF -- "$2" | wc -l | tr -d ' '; }
digits_folded() { printf '%s' "$1" | sed 's/rt_[0-9a-f][0-9a-f]*/rt_T/g; s/[0-9][0-9]*/N/g'; }
first_difference() {
  LEFT="$1" RIGHT="$2" node -e '
    const a = process.env.LEFT, b = process.env.RIGHT;
    let at = 0;
    while (at < a.length && at < b.length && a[at] === b[at]) at += 1;
    process.stdout.write(`first difference at ${at}: [${a.slice(Math.max(0, at - 80), at + 160)}] against [${b.slice(Math.max(0, at - 80), at + 160)}]\n`);'
}
context_of() {
  FILE="$1" node -e '
    try {
      const j = JSON.parse(require("fs").readFileSync(process.env.FILE, "utf8"));
      process.stdout.write(String(j.hookSpecificOutput.additionalContext));
    } catch (_) {}
  ' 2>/dev/null
}
set_config() {
  printf '{"evidence":{"fullSuiteGate":"advisory","acceptanceGate":"advisory"},"hooks":{%s}}\n' "$1" > "$ZENSU_CONFIG"
}
new_project() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" config user.email t@example.invalid
  git -C "$1" config user.name tester
  printf '.zensu/\n.session-control-test/\n' > "$1/.gitignore"
  printf 'v1\n' > "$1/tracked.txt"
  git -C "$1" add .gitignore tracked.txt
  git -C "$1" -c commit.gpgsign=false commit -qm baseline
}
arm_review() {
  SID="$1"; PROJECT="$2"
  export CLAUDE_PROJECT_DIR="$PROJECT"
  export ZENSU_TEST_PLUGIN_DATA="$WORK/plugin-data"
  cd "$PROJECT" || return 1
  source "$BASELINE" "$SID" || return 1
  SF="$(tdd_state_file "$SID")" || return 1
  mkdir -p "$PROJECT/.zensu/logs" "$PROJECT/.zensu/reviews"
  RUN_LOG="$PROJECT/.zensu/logs/2026-11-26-0000_build-$SID.log"
  bash "$LOG" --tdd-begin >/dev/null 2>&1 || return 1
  bash "$LOG" --tdd-complete >/dev/null 2>&1 || return 1
  printf 'v2\n' > "$PROJECT/tracked.txt"
  printf 'S1 IMPL completed — files: tracked.txt\n' >> "$RUN_LOG"
  bash "$AUDIT" --log "$RUN_LOG" --project "$PROJECT" --session "$SID" >/dev/null 2>&1 || return 1
  INPUT_JSON="$PROJECT/.zensu/reviews/packet-input-round-1.json"
}
create_packet() {
  node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify({
    implementation_summary: "Changes tracked.txt to v2.", requirements_baseline: "none",
    diff_summary: "tracked.txt: v1 -> v2", test_evidence: process.argv[2], build_evidence: "not run — fixture",
    coverage_evidence: "not run — fixture", edit_landing_evidence: "EDIT LANDING AUDIT — claims=1 landed=1" }))' "$INPUT_JSON" "${2:-not run — fixture}"
  node "$LIB" create --root "$PROJECT" --session "$SID" --input "$INPUT_JSON" >"$1" 2>"$1.err"
}
packet_block() { awk '$0=="REVIEW PACKET v1"{on=1} on{print} $0=="END REVIEW PACKET v1"{exit}' "$1"; }
models_lines() { grep -c '^Reviewer models this round: ' "$1"; }
agent_payload() {
  TYPE="$1" PROMPT="$2" REPORT="$3" MODEL="${4:-}" RESOLVED="${5:-}" SID_VALUE="$SID" node -e '
    const input = { subagent_type: process.env.TYPE, prompt: process.env.PROMPT, run_in_background: false };
    if (process.env.MODEL) input.model = process.env.MODEL;
    const response = { status: "completed", content: [{ type: "text", text: process.env.REPORT }] };
    if (process.env.RESOLVED) response.resolvedModel = process.env.RESOLVED;
    process.stdout.write(JSON.stringify({ hook_event_name: "PostToolUse", tool_name: "Agent", session_id: process.env.SID_VALUE,
      tool_input: input, tool_response: response }));'
}
state_field() {
  FIELD="$1" node -e 'const s = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); process.stdout.write(String(s[process.env.FIELD]))' "$SF"
}
store_of() { find "$1/.zensu/state" -maxdepth 1 -type d -name 'review-gate-*' 2>/dev/null | head -n 1; }
store_records() { find "$PROJECT/.zensu/state" -path '*review-gate-*' -name 'record-r*.json' 2>/dev/null | wc -l | tr -d ' '; }
observations() { find "$PROJECT/.zensu/state" -path '*review-gate-*' -name 'model-r*.json' 2>/dev/null | wc -l | tr -d ' '; }
observation_rows() {
  node -e '
    const fs = require("fs"), path = require("path");
    const dir = process.argv[1];
    const rows = fs.readdirSync(dir).filter((name) => /^model-r/.test(name))
      .map((name) => JSON.parse(fs.readFileSync(path.join(dir, name), "utf8")));
    rows.sort((left, right) => left.at - right.at);
    for (const o of rows) console.log([o.schema, o.round, o.role, o.type, o.requested, o.resolved, o.announced].map(String).join("|"));
  ' "$1" 2>/dev/null
}

if wants AC-001; then
  echo "== AC-001: the unset key answers the default and starts no node =="
  H1="$WORK/h1"; P1="$WORK/p1"
  mkdir -p "$H1/.zensu" "$P1/.zensu"
  BAD=""
  probe_default() {
    local label="$1" override="$2" line calls
    shift 2
    : > "$WORK/node-calls"
    line="$(resolve_in "$H1" "$override" "$@")"
    calls="$(node_calls)"
    [ "$line" = "$DEFAULT_LINE" ] && [ "$calls" = "0" ] || BAD="$BAD [$label: node=$calls line=$(flat "$line")]"
  }
  probe_default "no config file" "" "$P1"
  printf '{"hooks":{"reviewPanel":"full"}}\n' > "$H1/.zensu/config.json"
  printf '{"hooks":{"autoFix":true}}\n' > "$P1/.zensu/config.json"
  probe_default "both layers without the key" "" "$P1"
  : > "$P1/.zensu/config.json"
  probe_default "an empty project layer" "" "$P1"
  [ -z "$BAD" ] && check "RVM1a without the key in any config layer the resolver answers the default line and starts no node" PASS \
    || check "RVM1a default without a process:$BAD" FAIL

  printf '{"hooks":{"reviewModel":"haiku"}}\n' > "$H1/.zensu/config.json"
  printf '{"hooks":{"reviewModel":"opus"}}\n' > "$P1/.zensu/config.json"
  printf '{"hooks":{"reviewPanel":"full"}}\n' > "$WORK/other.json"
  : > "$WORK/empty.json"
  BAD=""
  probe_default "ZENSU_CONFIG names a missing file" "$WORK/absent.json" "$P1"
  probe_default "ZENSU_CONFIG names a file without the key" "$WORK/other.json" "$P1"
  probe_default "ZENSU_CONFIG names an empty file" "$WORK/empty.json" "$P1"
  [ -z "$BAD" ] && check "RVM1b a ZENSU_CONFIG file without the key answers the default with no node, although both layers carry the key" PASS \
    || check "RVM1b default under a ZENSU_CONFIG override:$BAD" FAIL

  BAD=""
  probe_default "an empty root argument" "" ""
  [ -z "$BAD" ] && check "RVM1c an empty root argument answers the default with no node, so the global layer alone never picks a model" PASS \
    || check "RVM1c empty root:$BAD" FAIL

  : > "$WORK/node-calls"
  LINE="$(resolve_in "$H1" "" "$P1")"
  CALLS="$(node_calls)"
  if [ "$LINE" = "$(printf 'panel=opus judge=opus judge-second=opus consume=opus\tconfig\t')" ] && [ "$CALLS" = "1" ]; then
    check "RVM1d the same probe counts one node start once a layer carries the key, so the zero above is measured" PASS
  else
    check "RVM1d the counting probe (node=$CALLS line=$(flat "$LINE"))" FAIL
  fi

  OUT_SET="$(HOME="$H1" env -u ZENSU_CONFIG -u CLAUDE_PROJECT_DIR bash "$HELPER" --resolve --project "$P1" 2>/dev/null)"; RC_SET=$?
  OUT_UNSET="$(HOME="$H1" ZENSU_CONFIG="$WORK/other.json" bash "$HELPER" --resolve --project "$P1" 2>/dev/null)"; RC_UNSET=$?
  bash "$HELPER" >/dev/null 2>&1; RC_BARE=$?
  bash "$HELPER" --resolve >/dev/null 2>&1; RC_NO_PROJECT=$?
  bash "$HELPER" --resolve --project "$P1" --bogus >/dev/null 2>&1; RC_BOGUS=$?
  if [ "$RC_SET" -eq 0 ] && [ "$OUT_SET" = "$(printf 'panel=opus judge=opus judge-second=opus consume=opus\tconfig\t')" ] \
    && [ "$RC_UNSET" -eq 0 ] && [ "$OUT_UNSET" = "$DEFAULT_LINE" ] \
    && [ "$RC_BARE" -eq 2 ] && [ "$RC_NO_PROJECT" -eq 2 ] && [ "$RC_BOGUS" -eq 2 ]; then
    check "RVM1e zensu-review-model.sh --resolve prints the resolver line for its project and refuses any other call with exit 2" PASS
  else
    check "RVM1e helper (set rc=$RC_SET '$(flat "$OUT_SET")' unset rc=$RC_UNSET '$(flat "$OUT_UNSET")' bare=$RC_BARE no-project=$RC_NO_PROJECT bogus=$RC_BOGUS)" FAIL
  fi

  H2="$WORK/h2"; P2="$WORK/p2"
  mkdir -p "$H2/.zensu" "$P2/.zensu"
  JS_ABSENT='const p = require(process.argv[1]); process.stdout.write(p.reviewModelKeyAbsent(process.argv[2], process.env) ? "absent" : "defer");'
  js_absent() {
    if [ -n "$1" ]; then HOME="$H2" ZENSU_CONFIG="$1" node -e "$JS_ABSENT" "$LIB" "$P2" 2>/dev/null
    else HOME="$H2" env -u ZENSU_CONFIG node -e "$JS_ABSENT" "$LIB" "$P2" 2>/dev/null; fi
  }
  sh_absent() {
    (
      export HOME="$H2"
      if [ -n "$1" ]; then export ZENSU_CONFIG="$1"; else unset ZENSU_CONFIG; fi
      unset CLAUDE_PROJECT_DIR
      if _zensu_review_model_key_unset "$P2"; then printf absent; else printf defer; fi
    )
  }
  PARITY_BAD=""; PARITY_ROWS=0
  parity() {
    local sh js
    sh="$(sh_absent "$4")"
    js="$(js_absent "$4")"
    PARITY_ROWS=$((PARITY_ROWS+1))
    [ "$sh" = "$2" ] && [ "$js" = "$3" ] || PARITY_BAD="$PARITY_BAD [$1: shell=$sh js=$js]"
    if [ "$js" = absent ] && [ "$sh" != absent ]; then PARITY_BAD="$PARITY_BAD [$1: the JavaScript check proves absence where the shell defers]"; fi
  }
  layer() { rm -rf "$P2/.zensu/config.json"; }
  parity "no config file" absent absent ""
  printf '{"hooks":{"reviewPanel":"full"}}\n' > "$H2/.zensu/config.json"
  layer; printf '{"hooks":{"autoFix":true}}\n' > "$P2/.zensu/config.json"
  parity "two layers without the key" absent absent ""
  layer; : > "$P2/.zensu/config.json"
  parity "an empty project layer" absent absent ""
  layer; printf '{"hooks":{"reviewModel":"sonnet"}}\n' > "$P2/.zensu/config.json"
  parity "the key in the project layer" defer defer ""
  layer; printf '%s\n' '{"hooks":{"reviewModel":"sonnet"}}' > "$P2/.zensu/config.json"
  parity "a unicode-escaped key" defer defer ""
  layer; mkdir "$P2/.zensu/config.json"
  parity "a directory in place of the project layer" defer defer ""
  layer; head -c 16384 /dev/zero | tr '\0' ' ' > "$P2/.zensu/config.json"
  parity "a project layer of the bound's length" defer defer ""
  layer; head -c 16383 /dev/zero | tr '\0' ' ' > "$P2/.zensu/config.json"
  parity "a project layer one byte under the bound" absent absent ""
  layer; printf '\000{"hooks":{}}\n' > "$P2/.zensu/config.json"
  parity "a project layer that opens with a NUL byte" defer defer ""
  layer; printf '{"hooks":{}}\000"reviewModel"\n' > "$P2/.zensu/config.json"
  parity "the key behind a NUL byte" absent defer ""
  layer; printf '{"hooks":{"autoFix":true}}\n' > "$WORK/keyless-target.json"
  if ln -s "$WORK/keyless-target.json" "$P2/.zensu/config.json" 2>/dev/null && [ -L "$P2/.zensu/config.json" ]; then
    parity "a linked project layer without the key" absent defer ""
  fi
  layer; printf '{"hooks":{"reviewModel":"sonnet"}}\n' > "$P2/.zensu/config.json"
  printf '{"hooks":{"reviewModel":"sonnet"}}\n' > "$H2/.zensu/config.json"
  parity "a ZENSU_CONFIG that names a missing file" absent absent "$WORK/absent.json"
  parity "a ZENSU_CONFIG without the key" absent absent "$WORK/other.json"
  printf '{"hooks":{"reviewModel":"panel=sonnet"}}\n' > "$WORK/set.json"
  parity "a ZENSU_CONFIG with the key" defer defer "$WORK/set.json"
  mkdir -p "$WORK/override-dir.json"
  parity "a ZENSU_CONFIG that names a directory" defer defer "$WORK/override-dir.json"
  if [ -z "$PARITY_BAD" ] && [ "$PARITY_ROWS" -ge 14 ]; then
    check "RVM1f the JavaScript pre-check of review-packet-v1.js answers absent only where the shell pre-check does ($PARITY_ROWS config states)" PASS
  else
    check "RVM1f pre-check parity over $PARITY_ROWS states:$PARITY_BAD" FAIL
  fi

  SPAWN_JS='const p = require(process.argv[1]); process.stdout.write(JSON.stringify(p.resolveReviewModels(process.argv[2], process.env)));'
  rm -f "$WORK/bash-ran"
  OUT_ABSENT="$(HOME="$H2" ZENSU_CONFIG="$WORK/other.json" PATH="$WORK/shimbin:$PATH" node -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  RAN_ABSENT=no; [ -e "$WORK/bash-ran" ] && RAN_ABSENT=yes
  rm -f "$WORK/bash-ran"
  OUT_SET="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/shimbin:$PATH" node -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  RAN_SET=no; [ -e "$WORK/bash-ran" ] && RAN_SET=yes
  if [ "$OUT_ABSENT" = '{"models":null}' ] && [ "$RAN_ABSENT" = no ] && [ "$RAN_SET" = yes ] \
    && printf '%s' "$OUT_SET" | grep -qF '"panel":"sonnet"' && printf '%s' "$OUT_SET" | grep -qF '"source":"config"'; then
    check "RVM1g the packet step starts no shell while the key is provably absent and resolves through the helper once it is present" PASS
  else
    check "RVM1g packet-step resolution (absent='$OUT_ABSENT' shell-ran=$RAN_ABSENT; set='$OUT_SET' shell-ran=$RAN_SET)" FAIL
  fi

  FAULT_EXIT="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/faultbin:$PATH" node -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  FAULT_JUNK="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/junkbin:$PATH" node -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  FAULT_NONE="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/emptybin" "$NODE_REAL" -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  FAULT_NODE="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/nodefailbin:$PATH" "$NODE_REAL" -e "$SPAWN_JS" "$LIB" "$P2" 2>/dev/null)"
  NODE_FAIL_LINE="$(HOME="$H2" ZENSU_CONFIG="$WORK/set.json" PATH="$WORK/nodefailbin:$PATH" zensu_review_model_resolve "$P2")"; NODE_FAIL_RC=$?
  if [ "$FAULT_EXIT" = '{"fault":true}' ] && [ "$FAULT_JUNK" = '{"fault":true}' ] && [ "$FAULT_NONE" = '{"fault":true}' ] \
    && [ "$FAULT_NODE" = '{"fault":true}' ] && [ "$NODE_FAIL_RC" = 3 ] && [ "$NODE_FAIL_LINE" = "$DEFAULT_LINE" ]; then
    check "RVM1h a helper that exits non-zero, answers a malformed line or cannot start, and a resolver whose config read fails, are a fault for the packet step, never a model and never an exception; that resolver still prints the default line" PASS
  else
    check "RVM1h resolver faults (exit='$FAULT_EXIT' malformed='$FAULT_JUNK' no-shell='$FAULT_NONE' node-read='$FAULT_NODE' resolver rc=$NODE_FAIL_RC line='$NODE_FAIL_LINE')" FAIL
  fi

  H5="$WORK/h5"; P5="$WORK/p5"
  mkdir -p "$H5" "$P5"
  CFG_FILES_JS='
    const vm = require("vm");
    const read = [];
    const fs = new Proxy({}, { get: () => (file) => {
      if (typeof file === "string") read.push(file);
      const error = new Error("ENOENT");
      error.code = "ENOENT";
      throw error;
    } });
    vm.runInNewContext(process.argv[1] + ";cfg();", {
      require: (name) => (name === "fs" || name === "node:fs" ? fs : require(name)),
      process: { env: Object.assign({}, process.env) },
    });
    process.stdout.write(read.join("\n"));'
  in_layout() {
    local override="$1"
    shift
    if [ -n "$override" ]; then HOME="$H5" ZENSU_CONFIG="$override" CLAUDE_PROJECT_DIR="$P5" "$@"
    else HOME="$H5" CLAUDE_PROJECT_DIR="$P5" env -u ZENSU_CONFIG "$@"; fi
  }
  DERIVED_BAD=""; DERIVED_FILES=0
  for OVERRIDE in "" "$WORK/derived-override.json"; do
    CANDIDATES="$(in_layout "$OVERRIDE" node -e "$CFG_FILES_JS" "$_ZENSU_CFG_JS" 2>/dev/null)"
    [ -n "$CANDIDATES" ] || DERIVED_BAD="$DERIVED_BAD [override='$OVERRIDE': cfg() read no file]"
    [ "$(in_layout "$OVERRIDE" node -e "$JS_ABSENT" "$LIB" "$P5" 2>/dev/null)" = absent ] \
      || DERIVED_BAD="$DERIVED_BAD [override='$OVERRIDE': not absent while no file exists]"
    while IFS= read -r CANDIDATE; do
      [ -n "$CANDIDATE" ] || continue
      case "$CANDIDATE" in
        ("$WORK"/*) ;;
        (*) DERIVED_BAD="$DERIVED_BAD [cfg() reads $CANDIDATE outside the fixture]"; continue ;;
      esac
      mkdir -p "${CANDIDATE%/*}"
      printf '{"hooks":{"reviewModel":"sonnet"}}\n' > "$CANDIDATE"
      DERIVED_FILES=$((DERIVED_FILES+1))
      [ "$(in_layout "$OVERRIDE" node -e "$JS_ABSENT" "$LIB" "$P5" 2>/dev/null)" = defer ] \
        || DERIVED_BAD="$DERIVED_BAD [the JavaScript pre-check misses $CANDIDATE]"
      rm -f "$CANDIDATE"
    done <<EOF
$CANDIDATES
EOF
  done
  if [ -z "$DERIVED_BAD" ] && [ "$DERIVED_FILES" -ge 3 ]; then
    check "RVM1i a key in any of the $DERIVED_FILES files cfg() reads, with and without a ZENSU_CONFIG override, sends the JavaScript pre-check to the helper" PASS
  else
    check "RVM1i the JavaScript pre-check against the files cfg() reads ($DERIVED_FILES files):$DERIVED_BAD" FAIL
  fi
fi

if wants AC-002; then
  echo "== AC-002: the hooks.reviewModel grammar =="
  H3="$WORK/h3"; P3="$WORK/p3"; P4="$WORK/p4"
  mkdir -p "$H3/.zensu" "$P3/.zensu" "$P4/.zensu"
  grammar_rows() {
    local label="$1" raw roles source ignored line want bad="" rows=0
    while IFS='@' read -r raw roles source ignored; do
      [ -n "$raw" ] || continue
      rows=$((rows+1))
      printf '{"hooks":{"reviewModel":%s}}\n' "$raw" > "$P3/.zensu/config.json"
      line="$(resolve_in "$H3" "" "$P3")"
      want="$(printf '%s\t%s\t%s' "$roles" "$source" "$ignored")"
      [ "$line" = "$want" ] || bad="$bad [$raw -> $(flat "$line")]"
    done
    if [ -z "$bad" ] && [ "$rows" -gt 0 ]; then check "$label ($rows rows)" PASS; else check "$label ($rows rows):$bad" FAIL; fi
  }
  grammar_rows "RVM2a a bare alias sets all four roles and a role token sets one" <<'ROWS'
"sonnet"@panel=sonnet judge=sonnet judge-second=sonnet consume=sonnet@config@
"fable"@panel=fable judge=fable judge-second=fable consume=fable@config@
"inherit"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@
"panel=haiku"@panel=haiku judge=inherit judge-second=inherit consume=inherit@config@
"consume=opus"@panel=inherit judge=inherit judge-second=inherit consume=opus@config@
"panel=haiku, judge=opus, consume=opus"@panel=haiku judge=opus judge-second=opus consume=opus@config@
"panel=haiku judge=opus,consume=sonnet"@panel=haiku judge=opus judge-second=opus consume=sonnet@config@
"opus, consume=inherit"@panel=opus judge=opus judge-second=opus consume=inherit@config@
" , ,"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@
ROWS
  grammar_rows "RVM2b judge= covers the second judge run unless judge-second= is given, in either order" <<'ROWS'
"judge=opus"@panel=inherit judge=opus judge-second=opus consume=inherit@config@
"judge=opus, judge-second=haiku"@panel=inherit judge=opus judge-second=haiku consume=inherit@config@
"judge-second=haiku, judge=opus"@panel=inherit judge=opus judge-second=haiku consume=inherit@config@
"judge-second=haiku"@panel=inherit judge=inherit judge-second=haiku consume=inherit@config@
"judge=opus, judge-second=inherit"@panel=inherit judge=opus judge-second=inherit consume=inherit@config@
ROWS
  grammar_rows "RVM2c a later token wins, and a bare alias after role tokens resets every role" <<'ROWS'
"panel=haiku, panel=opus"@panel=opus judge=inherit judge-second=inherit consume=inherit@config@
"judge-second=haiku, judge=opus, judge=sonnet"@panel=inherit judge=sonnet judge-second=haiku consume=inherit@config@
"panel=haiku sonnet"@panel=sonnet judge=sonnet judge-second=sonnet consume=sonnet@config@
"judge-second=haiku opus"@panel=opus judge=opus judge-second=opus consume=opus@config@
"sonnet inherit"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@
"sonnet, panel=inherit"@panel=inherit judge=sonnet judge-second=sonnet consume=sonnet@config@
ROWS
  grammar_rows "RVM2d an unknown token lands in the ignored field and changes nothing else" <<'ROWS'
"turbo"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@turbo
"panel=gpt, consume=opus"@panel=inherit judge=inherit judge-second=inherit consume=opus@config@panel=gpt
"reviewer=opus,panel=sonnet,x=y=z"@panel=sonnet judge=inherit judge-second=inherit consume=inherit@config@reviewer=opus,x=y=z
"panel="@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@panel=
"=opus"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@=opus
"sonnet, judge=codex"@panel=sonnet judge=sonnet judge-second=sonnet consume=sonnet@config@judge=codex
"all=opus"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@all=opus
"judge=opus, all=inherit"@panel=inherit judge=opus judge-second=opus consume=inherit@config@all=inherit
"all=opus, panel=haiku"@panel=haiku judge=inherit judge-second=inherit consume=inherit@config@all=opus
ROWS
  grammar_rows "RVM2e a value that is no string, or is empty, reads as unset" <<'ROWS'
true@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
5@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
null@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
["sonnet"]@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
{"panel":"sonnet"}@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
""@panel=inherit judge=inherit judge-second=inherit consume=inherit@default@
ROWS
  grammar_rows "RVM2i a string that holds any character outside a to z, =, comma, - and space, a glob, a shell metacharacter, a newline and a non-ASCII letter included, is ignored whole as value-rejected" <<'ROWS'
"Sonnet"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=Sonnet"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=sonnet;"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"claude-opus-5-5"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=claude-sonnet-5-5"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=sonnet; judge=opus"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"*"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=*"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=?"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=[a]"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=$(id)"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=`id`"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=sonnet\njudge=opus"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
"panel=ü"@panel=inherit judge=inherit judge-second=inherit consume=inherit@config@value-rejected
ROWS
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(printf 'sonnet%154s' '')" > "$P3/.zensu/config.json"
  LINE_FITS="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(printf 'sonnet%155s' '')" > "$P3/.zensu/config.json"
  LINE_OVER="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(printf 'Sonnet%154s' '')" > "$P3/.zensu/config.json"
  LINE_FITS_REJECTED="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(printf 'Sonnet%155s' '')" > "$P3/.zensu/config.json"
  LINE_OVER_REJECTED="$(resolve_in "$H3" "" "$P3")"
  emoji_value() {
    local left="$1" out=""
    while [ "$left" -gt 0 ]; do out="$out\\ud83d\\ude00"; left=$((left-1)); done
    printf '%s' "$out"
  }
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(emoji_value 81)" > "$P3/.zensu/config.json"
  LINE_EMOJI_FITS="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"%s"}}\n' "$(emoji_value 161)" > "$P3/.zensu/config.json"
  LINE_EMOJI_OVER="$(resolve_in "$H3" "" "$P3")"
  if [ "$LINE_FITS" = "$(printf 'panel=sonnet judge=sonnet judge-second=sonnet consume=sonnet\tconfig\t')" ] && [ "$LINE_OVER" = "$DEFAULT_LINE" ] \
    && [ "$LINE_FITS_REJECTED" = "$(printf '%s\tconfig\tvalue-rejected' "$DEFAULT_ROLES")" ] && [ "$LINE_OVER_REJECTED" = "$DEFAULT_LINE" ] \
    && [ "$LINE_EMOJI_FITS" = "$(printf '%s\tconfig\tvalue-rejected' "$DEFAULT_ROLES")" ] && [ "$LINE_EMOJI_OVER" = "$DEFAULT_LINE" ]; then
    check "RVM2f a value of 160 characters is read, a rejected one of 160 is announced as value-rejected, either of 161 reads as unset, and the bound counts characters (81 emoji are rejected, 161 read as unset)" PASS
  else
    check "RVM2f length bound (160='$(flat "$LINE_FITS")' 161='$(flat "$LINE_OVER")' rejected 160='$(flat "$LINE_FITS_REJECTED")' rejected 161='$(flat "$LINE_OVER_REJECTED")' emoji 81='$(flat "$LINE_EMOJI_FITS")' emoji 161='$(flat "$LINE_EMOJI_OVER")')" FAIL
  fi

  printf '{"hooks":{"reviewModel":"opus"}}\n' > "$H3/.zensu/config.json"
  printf '{"hooks":{"autoFix":true}}\n' > "$P3/.zensu/config.json"
  LINE_GLOBAL="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"haiku"}}\n' > "$P3/.zensu/config.json"
  LINE_PROJECT="$(resolve_in "$H3" "" "$P3")"
  printf '{"hooks":{"reviewModel":"panel=sonnet"}}\n' > "$P4/.zensu/config.json"
  LINE_ARGUMENT="$(export HOME="$H3"; unset ZENSU_CONFIG; export CLAUDE_PROJECT_DIR="$P3"; zensu_review_model_resolve "$P4")"
  LINE_AMBIENT="$(export HOME="$H3"; unset ZENSU_CONFIG; export CLAUDE_PROJECT_DIR="$P4"; zensu_review_model_resolve)"
  rm -f "$H3/.zensu/config.json"
  if [ "$LINE_GLOBAL" = "$(printf 'panel=opus judge=opus judge-second=opus consume=opus\tconfig\t')" ] \
    && [ "$LINE_PROJECT" = "$(printf 'panel=haiku judge=haiku judge-second=haiku consume=haiku\tconfig\t')" ] \
    && [ "$LINE_ARGUMENT" = "$(printf 'panel=sonnet judge=inherit judge-second=inherit consume=inherit\tconfig\t')" ] \
    && [ "$LINE_AMBIENT" = "$LINE_ARGUMENT" ]; then
    check "RVM2g the project layer's value replaces the global one whole, and the root argument decides which project layer is read" PASS
  else
    check "RVM2g layers (global='$(flat "$LINE_GLOBAL")' project='$(flat "$LINE_PROJECT")' argument='$(flat "$LINE_ARGUMENT")' ambient='$(flat "$LINE_AMBIENT")')" FAIL
  fi

  ROLE_LINE="$(printf 'panel=haiku judge=opus judge-second=sonnet consume=fable\tconfig\tx=y')"
  ROLES_READ="$(zensu_review_model_role "$ROLE_LINE" panel) $(zensu_review_model_role "$ROLE_LINE" judge) $(zensu_review_model_role "$ROLE_LINE" judge-second) $(zensu_review_model_role "$ROLE_LINE" consume) $(zensu_review_model_role "$ROLE_LINE" reviewer) $(zensu_review_model_role "" panel)"
  ALIAS_BAD=""
  for name in sonnet opus haiku fable; do
    zensu_review_model_alias "$name" || ALIAS_BAD="$ALIAS_BAD [$name refused]"
  done
  for name in inherit "" Sonnet gpt "sonnet " codex; do
    zensu_review_model_alias "$name" && ALIAS_BAD="$ALIAS_BAD ['$name' accepted]"
  done
  if [ "$ROLES_READ" = "haiku opus sonnet fable inherit inherit" ] && [ -z "$ALIAS_BAD" ]; then
    check "RVM2h zensu_review_model_role reads each role of a resolver line, and the alias predicate accepts the four aliases only" PASS
  else
    check "RVM2h role reader and alias predicate (roles='$ROLES_READ'$ALIAS_BAD)" FAIL
  fi
fi

if wants AC-003; then
  echo "== AC-003: the step 2c copy of the refused-model sentence =="
  REFUSAL_SENTENCE="${MODELS_TAIL#*If }"
  REFUSAL_SENTENCE="${REFUSAL_SENTENCE%%. Roles:*}"
  if [ "$REFUSAL_SENTENCE" != "$MODELS_TAIL" ] && [ "${#REFUSAL_SENTENCE}" -gt 60 ] \
    && grep -qF -- "$REFUSAL_SENTENCE" "$ROOT/skills/build/references/review-chain.md"; then
    check "RVM3j step 2c of the build skill's review chain carries the refused-model sentence the packet line prints" PASS
  else
    check "RVM3j step 2c refused-model sentence ('$REFUSAL_SENTENCE')" FAIL
  fi
fi

if wants AC-003 AC-004 AC-005 AC-006 AC-007; then
  echo "== AC-003, AC-005, AC-006, AC-007: one review round from the packet step to the terminus =="
  set_config ''
  new_project "$WORK/p-flow"
  if arm_review "rvm-flow" "$WORK/p-flow"; then
    create_packet "$WORK/c1"; RC1=$?
    PACKET_FILE="$(find "$PROJECT/.zensu/state" -path '*review-gate-*' -name 'packet-r0.json' 2>/dev/null | head -n 1)"
    cp "$PACKET_FILE" "$WORK/packet-unset.json" 2>/dev/null
    BLOCK1="$(packet_block "$WORK/c1")"
    node -e '
      const fs = require("fs");
      const r = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      const keys = Object.keys(r).sort().join(",");
      const expected = `REVIEW PACKET CREATED — round=${r.round} sha256=${r.sha256} files=${r.scope.changedFiles.length} bytes=${Buffer.byteLength(r.text)}\n`
        + "Copy every line from \"REVIEW PACKET v1\" to \"END REVIEW PACKET v1\" below, unchanged and unindented, into every reviewer prompt of this round.\n\n"
        + `${r.text}\n`;
      process.exit(keys === "createdAt,receiptMode,receiptSha256,round,schema,scope,sha256,text" && fs.readFileSync(process.argv[2], "utf8") === expected ? 0 : 1);
    ' "$WORK/packet-unset.json" "$WORK/c1" 2>/dev/null; RC_SHAPE=$?
    if [ "$RC1" -eq 0 ] && [ "$RC_SHAPE" -eq 0 ] && [ ! -s "$WORK/c1.err" ] && [ "$(models_lines "$WORK/c1")" = "0" ] && [ -n "$BLOCK1" ]; then
      ac_check AC-003 "RVM3a with the key unset create prints the report of before, byte for byte, and the record keeps its eight keys" PASS
    else
      ac_check AC-003 "RVM3a unset report and record (rc=$RC1 shape=$RC_SHAPE lines=$(models_lines "$WORK/c1"))" FAIL
      wants AC-003 && cat "$WORK/c1" "$WORK/c1.err"
    fi

    set_config '"reviewModel":"panel=sonnet, consume=opus"'
    create_packet "$WORK/c2"; RC2=$?
    WANT_LINE="Reviewer models this round: panel=sonnet judge=inherit judge-second=inherit consume=opus (from hooks.reviewModel). $MODELS_TAIL"
    if [ "$RC2" -eq 0 ] && head -n 1 "$WORK/c2" | grep -q '^REVIEW PACKET UNCHANGED — round=0 sha256=[0-9a-f]\{64\} files=1 ' \
      && [ "$(models_lines "$WORK/c2")" = "1" ] && [ "$(sed -n '3p' "$WORK/c2")" = "$WANT_LINE" ] \
      && [ -z "$(sed -n '4p' "$WORK/c2")" ] && [ "$(sed -n '5p' "$WORK/c2")" = "REVIEW PACKET v1" ] \
      && [ "$(packet_block "$WORK/c2")" = "$BLOCK1" ] && ! printf '%s\n' "$BLOCK1" | grep -qF 'Reviewer models'; then
      ac_check AC-003 "RVM3b a configured model adds one Reviewer models line above the hashed block, which stays byte-identical" PASS
    else
      ac_check AC-003 "RVM3b announced report (rc=$RC2 lines=$(models_lines "$WORK/c2") line3='$(sed -n '3p' "$WORK/c2")')" FAIL
      wants AC-003 && cat "$WORK/c2" "$WORK/c2.err"
    fi
    node -e '
      const fs = require("fs");
      const before = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      const after = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
      const models = after.reviewModels || {};
      delete after.reviewModels;
      const want = { panel: "sonnet", judge: "inherit", "judge-second": "inherit", consume: "opus", source: "config", ignored: "" };
      const same = Object.keys(models).length === 6 && Object.keys(want).every((key) => models[key] === want[key]);
      process.exit(same && JSON.stringify(before) === JSON.stringify(after) ? 0 : 1);
    ' "$WORK/packet-unset.json" "$PACKET_FILE" 2>/dev/null
    ac_check AC-003 "RVM3c the unchanged packet's record gains only reviewModels and keeps createdAt, sha256 and every other field" "$(verdict $?)"

    node "$LIB" show --root "$PROJECT" --session "$SID" >"$WORK/s2" 2>"$WORK/s2.err"; RC_SHOW=$?
    if [ "$RC_SHOW" -eq 0 ] && head -n 1 "$WORK/s2" | grep -q '^REVIEW PACKET — round=0 ' \
      && [ "$(models_lines "$WORK/s2")" = "1" ] && [ "$(tail -n +2 "$WORK/s2")" = "$(tail -n +2 "$WORK/c2")" ]; then
      ac_check AC-003 "RVM3d show prints the same Reviewer models line in the same place" PASS
    else
      ac_check AC-003 "RVM3d show (rc=$RC_SHOW lines=$(models_lines "$WORK/s2"))" FAIL
      wants AC-003 && cat "$WORK/s2" "$WORK/s2.err"
    fi

    set_config '"reviewModel":"gpt"'
    create_packet "$WORK/c3"; RC3=$?
    if [ "$RC3" -eq 0 ] && [ "$(models_lines "$WORK/c3")" = "1" ] \
      && [ "$(sed -n '3p' "$WORK/c3")" = "Reviewer models this round: $DEFAULT_ROLES (from hooks.reviewModel; ignored: gpt). $MODELS_TAIL" ]; then
      ac_check AC-003 "RVM3e an ignored token alone is announced too, with every role on inherit" PASS
    else
      ac_check AC-003 "RVM3e ignored token (rc=$RC3 line3='$(sed -n '3p' "$WORK/c3")')" FAIL
    fi

    set_config '"reviewModel":"panel=Sonnet"'
    create_packet "$WORK/c3b"; RC3B=$?
    if [ "$RC3B" -eq 0 ] && [ "$(models_lines "$WORK/c3b")" = "1" ] \
      && [ "$(sed -n '3p' "$WORK/c3b")" = "Reviewer models this round: $DEFAULT_ROLES (from hooks.reviewModel; ignored: value-rejected). $MODELS_TAIL" ]; then
      ac_check AC-003 "RVM3e2 a rejected value is announced as the ignored token value-rejected, with every role on inherit" PASS
    else
      ac_check AC-003 "RVM3e2 rejected value (rc=$RC3B line3='$(sed -n '3p' "$WORK/c3b")')" FAIL
    fi

    set_config '"reviewModel":"inherit"'
    create_packet "$WORK/c4"; RC4=$?
    if [ "$RC4" -eq 0 ] && head -n 1 "$WORK/c4" | grep -q '^REVIEW PACKET UNCHANGED — ' && [ "$(models_lines "$WORK/c4")" = "0" ] \
      && cmp -s "$WORK/packet-unset.json" "$PACKET_FILE"; then
      ac_check AC-003 "RVM3f an explicit inherit announces nothing and returns the record to its bytes of before" PASS
    else
      ac_check AC-003 "RVM3f explicit inherit (rc=$RC4 lines=$(models_lines "$WORK/c4"))" FAIL
    fi

    set_config '"reviewModel":"panel=sonnet, consume=opus"'
    create_packet "$WORK/c5" "evidence-run scoped: 3 passed, 0 failed"; RC5=$?
    PACKET="$(packet_block "$WORK/c5")"
    node -e '
      const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      process.exit(r.reviewModels && r.reviewModels.panel === "sonnet" && r.reviewModels.consume === "opus" ? 0 : 1);
    ' "$PACKET_FILE" 2>/dev/null; RC_STORED=$?
    if [ "$RC5" -eq 0 ] && head -n 1 "$WORK/c5" | grep -q '^REVIEW PACKET CREATED — ' && [ "$(sed -n '3p' "$WORK/c5")" = "$WANT_LINE" ] \
      && [ "$RC_STORED" -eq 0 ] && [ -n "$PACKET" ] && [ "$PACKET" != "$BLOCK1" ]; then
      ac_check AC-003 "RVM3g a packet created while models are configured stores and announces them at once" PASS
    else
      ac_check AC-003 "RVM3g announced at creation (rc=$RC5 stored=$RC_STORED)" FAIL
      wants AC-003 && cat "$WORK/c5" "$WORK/c5.err"
    fi

    PATH="$WORK/faultbin:$PATH" create_packet "$WORK/c6" "evidence-run scoped: 3 passed, 0 failed"; RC6=$?
    if [ "$RC6" -eq 0 ] && head -n 1 "$WORK/c6" | grep -q '^REVIEW PACKET UNCHANGED — ' && [ "$(sed -n '3p' "$WORK/c6")" = "$WANT_LINE" ] \
      && [ "$(cat "$WORK/c6.err")" = 'REVIEW MODEL UNRESOLVED — hooks.reviewModel could not be read, so this round keeps the reviewer models it announced before; the "Reviewer models this round:" line of the report names them.' ]; then
      ac_check AC-003 "RVM3h a resolver that fails on an unchanged packet leaves create at exit 0, keeps the announced line and says on stderr that the round keeps its models" PASS
    else
      ac_check AC-003 "RVM3h resolver fault on an unchanged packet (rc=$RC6 line3='$(sed -n '3p' "$WORK/c6")' err='$(cat "$WORK/c6.err")')" FAIL
    fi
    PATH="$WORK/junkbin:$PATH" create_packet "$WORK/c7" "evidence-run scoped: 4 passed, 0 failed"; RC7=$?
    node -e '
      const r = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
      process.exit(r.reviewModels === undefined ? 0 : 1);
    ' "$PACKET_FILE" 2>/dev/null; RC_BARE_RECORD=$?
    if [ "$RC7" -eq 0 ] && head -n 1 "$WORK/c7" | grep -q '^REVIEW PACKET CREATED — ' && [ "$(models_lines "$WORK/c7")" = "0" ] && [ "$RC_BARE_RECORD" -eq 0 ] \
      && [ "$(cat "$WORK/c7.err")" = 'REVIEW MODEL UNRESOLVED — hooks.reviewModel could not be read, so this round announces no reviewer models.' ]; then
      ac_check AC-003 "RVM3i a malformed resolver answer on a new packet leaves create at exit 0, stores and announces no model and says so on stderr" PASS
    else
      ac_check AC-003 "RVM3i resolver fault on a new packet (rc=$RC7 lines=$(models_lines "$WORK/c7") record=$RC_BARE_RECORD err='$(cat "$WORK/c7.err")')" FAIL
    fi
    create_packet "$WORK/c5" "evidence-run scoped: 3 passed, 0 failed"
    PACKET="$(packet_block "$WORK/c5")"

    agent_payload zensu:review-aspect "perspective: correctness
$PACKET" "## Aspect: correctness
- (no findings)" sonnet claude-sonnet-5-5 | bash "$POSTREV" >"$WORK/hook-a" 2>&1; RC_A=$?
    ROWS_A="$(observation_rows "$(store_of "$PROJECT")")"
    if [ "$RC_A" -eq 0 ] && [ "$(observations)" = "1" ] && [ "$(store_records)" = "1" ] \
      && [ "$ROWS_A" = "zensu-review-model-observation-v1|0|panel|zensu:review-aspect|sonnet|claude-sonnet-5-5|sonnet" ]; then
      ac_check AC-005 "RVM5a an aspect spawn with a model leaves one observation with its role, requested, resolved and announced model beside its one reviewer record" PASS
    else
      ac_check AC-005 "RVM5a aspect observation (rc=$RC_A observations=$(observations) records=$(store_records) rows='$ROWS_A')" FAIL
      wants AC-005 && cat "$WORK/hook-a"
    fi
    if [ "$RC_A" -eq 0 ] && [ ! -s "$WORK/hook-a" ]; then
      ac_check AC-006 "RVM6a a spawn on the announced model gets no note" PASS
    else
      ac_check AC-006 "RVM6a spawn on the announced model (rc=$RC_A)" FAIL
      wants AC-006 && cat "$WORK/hook-a"
    fi

    agent_payload zensu:review-aspect "perspective: design
$PACKET" "## Aspect: design
- (no findings)" "" claude-fable-5-2 | bash "$POSTREV" >"$WORK/hook-b" 2>&1; RC_B=$?
    NOTE_B="$(context_of "$WORK/hook-b")"
    if [ "$RC_B" -eq 0 ] && printf '%s' "$NOTE_B" | grep -qF 'REVIEW MODEL NOTE — the zensu:review-aspect reviewer "design" spawn carried no model parameter, but review round 0 announces the model parameter sonnet for the panel role. Its result still counts; set this round'"'"'s remaining reviewer spawns as the "Reviewer models this round:" line of ' \
      && printf '%s' "$NOTE_B" | grep -qF 'review-packet-v1.js show --root '; then
      ac_check AC-006 "RVM6b an aspect spawn without the announced model gets a REVIEW MODEL NOTE that names the role, the announced model and the show command" PASS
    else
      ac_check AC-006 "RVM6b note for a spawn off the announcement (rc=$RC_B)" FAIL
      wants AC-006 && cat "$WORK/hook-b"
    fi

    agent_payload zensu-review-fixture "perspective: fixture
$PACKET" "## Aspect: fixture
- (no findings)" haiku claude-haiku-5-5 | bash "$POSTREV" >"$WORK/hook-p" 2>&1
    if [ "$(observations)" = "2" ] && [ "$(store_records)" = "3" ] && [ ! -s "$WORK/hook-p" ]; then
      ac_check AC-005 "RVM5b a persona spawn writes its reviewer record and no observation" PASS
    else
      ac_check AC-005 "RVM5b persona spawn (observations=$(observations) records=$(store_records))" FAIL
      wants AC-005 && cat "$WORK/hook-p"
    fi

    agent_payload zensu:review-judge "$PACKET
merged_panel_findings: none" "## Aspect: judge
- (no findings)" "" claude-fable-5-2 | bash "$POSTREV" >"$WORK/hook-j" 2>&1
    TICKET="$(bash "$LOG" --review-ticket 2>/dev/null)"
    agent_payload zensu:code-reviewer "PRE-MERGED FINDINGS (fan-out)
REVIEW-TICKET: $TICKET
$PACKET
merged findings: none" "- Verdict: PASS" opus claude-opus-5-5 | bash "$POSTREV" >"$WORK/hook-c" 2>&1; RC_C=$?
    ROWS_ALL="$(observation_rows "$(store_of "$PROJECT")")"
    WANT_ROWS="zensu-review-model-observation-v1|0|panel|zensu:review-aspect|sonnet|claude-sonnet-5-5|sonnet
zensu-review-model-observation-v1|0|panel|zensu:review-aspect|null|claude-fable-5-2|sonnet
zensu-review-model-observation-v1|0|judge|zensu:review-judge|null|claude-fable-5-2|inherit
zensu-review-model-observation-v1|0|consume|zensu:code-reviewer|opus|claude-opus-5-5|opus"
    if [ "$ROWS_ALL" = "$WANT_ROWS" ] && [ "$(store_records)" = "4" ] && [ ! -s "$WORK/hook-j" ]; then
      ac_check AC-005 "RVM5c the judge run and the passing consume check each add one observation, and the reviewer records stay at one per reviewer run" PASS
    else
      ac_check AC-005 "RVM5c observations of the round (records=$(store_records) rows='$(flat "$ROWS_ALL")')" FAIL
      wants AC-005 && cat "$WORK/hook-j" "$WORK/hook-c"
    fi
    DIRECTIVE_C="$(context_of "$WORK/hook-c")"
    if [ "$RC_C" -eq 0 ] && ! grep -qF "REVIEW INCOMPLETE" "$WORK/hook-c" \
      && [ "$(state_field reviewTicketConsumed)" = "true" ] && [ "$(state_field reviewRound)" = "1" ]; then
      ac_check AC-006 "RVM6c the consume completion claims its ticket although one panel spawn ran off the announcement" PASS
    else
      ac_check AC-006 "RVM6c consume verdict beside a note (rc=$RC_C consumed=$(state_field reviewTicketConsumed) round=$(state_field reviewRound))" FAIL
      wants AC-006 && cat "$WORK/hook-c"
    fi
    if [ "$(occurrences "$DIRECTIVE_C" "$SENT_OPUS")" = "1" ] && [ "$(occurrences "$DIRECTIVE_C" "$SENT_PLAIN")" = "0" ]; then
      ac_check AC-004 "RVM4a with the review gate on, the fix-round directive of a claimed consume review carries the model clause once" PASS
    else
      ac_check AC-004 "RVM4a directive of the gated round (with clause=$(occurrences "$DIRECTIVE_C" "$SENT_OPUS") plain=$(occurrences "$DIRECTIVE_C" "$SENT_PLAIN"))" FAIL
    fi

    bash "$LOG" --code-review-done --claimed-review-ticket "$TICKET" >/dev/null 2>&1
    bash "$LOG" --chain-done --claimed-review-ticket "$TICKET" >"$WORK/done.out" 2>"$WORK/done.err"; RC_DONE=$?
    WANT_SUMMARY="REVIEW MODELS — panel: claude-sonnet-5-5 ×1, session model (claude-fable-5-2) ×1 · judge: session model (claude-fable-5-2) ×1 · consume: claude-opus-5-5 ×1 · off announcement: 1"
    if [ "$RC_DONE" -eq 0 ] && [ "$(grep -c '^REVIEW MODELS — ' "$WORK/done.err")" = "1" ] && grep -qxF "$WANT_SUMMARY" "$WORK/done.err" \
      && ! grep -qF "REVIEW MODELS" "$WORK/done.out"; then
      ac_check AC-007 "RVM7a the standalone terminus prints one REVIEW MODELS line on stderr that counts every observed spawn and the one off the announcement" PASS
    else
      ac_check AC-007 "RVM7a standalone terminus (rc=$RC_DONE)" FAIL
      wants AC-007 && cat "$WORK/done.out" "$WORK/done.err"
    fi
  else
    check "RVM3 arm a review chain" FAIL
  fi
  cd "$ROOT" || true
fi

if wants AC-005; then
  echo "== AC-005: a background round through the launch hook and the hand-back hook =="
  HANDBACK_HOOK="$ROOT/hooks/user-prompt-review-handback.sh"
  launch_payload() {
    TYPE="$1" PROMPT="$2" AGENT="$3" MODEL="${4:-}" SID_VALUE="$SID" node -e '
      const input = { subagent_type: process.env.TYPE, prompt: process.env.PROMPT };
      if (process.env.MODEL) input.model = process.env.MODEL;
      process.stdout.write(JSON.stringify({ hook_event_name: "PostToolUse", tool_name: "Agent", session_id: process.env.SID_VALUE,
        tool_input: input, tool_response: { status: "async_launched", isAsync: true, agentId: process.env.AGENT } }));'
  }
  handback_payload() {
    AGENT="$1" REPORT="$2" SID_VALUE="$SID" node -e '
      const body = process.env.REPORT.split("\n").map((line) => `  ${line}`);
      const prompt = [`<agent-message from="${process.env.AGENT}">`,
        "[Subagent hand-back] The text below is the final report of a subagent this session delegated to. The report follows:",
        ...body, "</agent-message>"].join("\n");
      process.stdout.write(JSON.stringify({ hook_event_name: "UserPromptSubmit", session_id: process.env.SID_VALUE, prompt }));'
  }
  set_config '"reviewModel":"panel=sonnet, consume=opus"'
  new_project "$WORK/p-background"
  if [ -f "$HANDBACK_HOOK" ] && arm_review "rvm-background" "$WORK/p-background"; then
    create_packet "$WORK/b1"
    PACKET="$(packet_block "$WORK/b1")"
    launch_payload zensu:review-aspect "perspective: correctness
$PACKET" rvmaspect1 sonnet | bash "$POSTREV" >"$WORK/bg-a" 2>&1
    launch_payload zensu:review-judge "$PACKET
merged_panel_findings: none" rvmjudge1 | bash "$POSTREV" >"$WORK/bg-j" 2>&1
    AT_LAUNCH="$(observations)/$(store_records)"
    handback_payload rvmaspect1 "## Aspect: correctness
- (no findings)" | bash "$HANDBACK_HOOK" >"$WORK/bg-ah" 2>&1
    handback_payload rvmjudge1 "## Aspect: judge
- (no findings)" | bash "$HANDBACK_HOOK" >"$WORK/bg-jh" 2>&1
    AT_HANDBACK="$(observations)/$(store_records)"
    TICKET="$(bash "$LOG" --review-ticket 2>/dev/null)"
    launch_payload zensu:code-reviewer "PRE-MERGED FINDINGS (fan-out)
REVIEW-TICKET: $TICKET
$PACKET
merged findings: none" rvmconsume1 opus | bash "$POSTREV" >"$WORK/bg-c" 2>&1
    AT_CONSUME_LAUNCH="$(observations)"
    handback_payload rvmconsume1 "- Verdict: PASS" | bash "$HANDBACK_HOOK" >"$WORK/bg-ch" 2>&1
    ROWS_BG="$(observation_rows "$(store_of "$PROJECT")")"
    WANT_BG="zensu-review-model-observation-v1|0|panel|zensu:review-aspect|sonnet|null|sonnet
zensu-review-model-observation-v1|0|judge|zensu:review-judge|null|null|inherit
zensu-review-model-observation-v1|0|consume|zensu:code-reviewer|opus|null|opus"
    if [ "$AT_LAUNCH" = "2/2" ] && [ "$AT_HANDBACK" = "2/4" ] && [ "$AT_CONSUME_LAUNCH" = "3" ] && [ "$ROWS_BG" = "$WANT_BG" ] \
      && [ "$(state_field reviewTicketConsumed)" = "true" ]; then
      ac_check AC-005 "RVM5d a background round leaves one observation per launch, and neither a reviewer's hand-back nor the consume arrival that claims the ticket adds one" PASS
    else
      ac_check AC-005 "RVM5d background round (launch=$AT_LAUNCH hand-back=$AT_HANDBACK consume-launch=$AT_CONSUME_LAUNCH consumed=$(state_field reviewTicketConsumed) rows='$(flat "$ROWS_BG")')" FAIL
      cat "$WORK/bg-a" "$WORK/bg-j" "$WORK/bg-ah" "$WORK/bg-jh" "$WORK/bg-c" "$WORK/bg-ch"
    fi
  else
    check "RVM5d arm a background review chain" FAIL
  fi
  cd "$ROOT" || true
fi

if wants AC-004 AC-007; then
  echo "== AC-004: the consume directive of the post-review hook and of the Stop hook =="
  GATE_OFF='"reviewPacketGate":false,"autoFixMaxRounds":9'
  set_config "$GATE_OFF"
  new_project "$WORK/p-arms"
  if arm_review "rvm-arms" "$WORK/p-arms"; then
    stop_reason() {
      printf '{"hook_event_name":"Stop","session_id":"%s","cwd":"%s"}' "$SID" "$PROJECT" | bash "$STOP" 2>/dev/null \
        | node -e 'let s = ""; process.stdin.on("data", (c) => s += c); process.stdin.on("end", () => {
            try { const j = JSON.parse(s); process.stdout.write(j.decision === "block" ? String(j.reason) : ""); } catch (_) {} });'
    }
    set_config "$GATE_OFF,\"reviewModel\":\"consume=opus\""
    STOP_WITH="$(stop_reason)"
    set_config "$GATE_OFF,\"reviewModel\":\"panel=sonnet, consume=inherit\""
    STOP_OTHER="$(stop_reason)"
    set_config "$GATE_OFF"
    STOP_WITHOUT="$(stop_reason)"
    STOP_STRIPPED=${STOP_WITH/$CLAUSE/}
    if [ "$(occurrences "$STOP_WITH" "$SENT_OPUS")" = "1" ] && [ "$(occurrences "$STOP_WITHOUT" "$SENT_PLAIN")" = "1" ] \
      && [ "$(occurrences "$STOP_OTHER" "$SENT_PLAIN")" = "1" ] && [ "$(occurrences "$STOP_WITHOUT$STOP_OTHER" "with model:")" = "0" ] \
      && [ "$(digits_folded "$STOP_STRIPPED")" = "$(digits_folded "$STOP_WITHOUT")" ]; then
      ac_check AC-004 "RVM4b the Stop hook's resume directive carries the model clause exactly when consume resolves to an alias, and is otherwise the text of before" PASS
    else
      ac_check AC-004 "RVM4b Stop directive (with=$(occurrences "$STOP_WITH" "$SENT_OPUS") without=$(occurrences "$STOP_WITHOUT" "$SENT_PLAIN") other=$(occurrences "$STOP_OTHER" "$SENT_PLAIN"))" FAIL
      wants AC-004 && first_difference "$(digits_folded "$STOP_STRIPPED")" "$(digits_folded "$STOP_WITHOUT")"
    fi

    consume_round() {
      TICKET="$(bash "$LOG" --review-ticket 2>/dev/null)" || return 1
      agent_payload zensu:code-reviewer "PRE-MERGED FINDINGS (fan-out)
REVIEW-TICKET: $TICKET
fixture" "- Verdict: PASS" | bash "$POSTREV" >"$1" 2>/dev/null
      context_of "$1"
    }
    set_config "$GATE_OFF,\"selfReview\":true,\"reviewConvergence\":true,\"autoFixSeverity\":\"critical\",\"reviewModel\":\"consume=opus\""
    ARM_CRITICAL="$(consume_round "$WORK/arm-critical")"
    set_config "$GATE_OFF,\"reviewConvergence\":false,\"autoFixSeverity\":\"all\",\"reviewModel\":\"consume=opus\""
    ARM_ALL="$(consume_round "$WORK/arm-all")"
    set_config "$GATE_OFF,\"reviewConvergence\":false,\"autoFixSeverity\":\"important\",\"reviewModel\":\"consume=opus\""
    ARM_IMPORTANT="$(consume_round "$WORK/arm-important")"
    set_config "$GATE_OFF,\"reviewConvergence\":false,\"autoFixSeverity\":\"important\""
    ARM_UNSET="$(consume_round "$WORK/arm-unset")"
    set_config "$GATE_OFF,\"reviewConvergence\":false,\"autoFixSeverity\":\"important\",\"reviewModel\":\"panel=sonnet, consume=inherit\""
    ARM_OTHER="$(consume_round "$WORK/arm-other")"
    ARMS_BAD=""
    [ "$(occurrences "$ARM_CRITICAL" "$SENT_OPUS")" = "1" ] && printf '%s' "$ARM_CRITICAL" | grep -qF "hooks.autoFixSeverity is critical: this loop fixes only Critical findings" \
      || ARMS_BAD="$ARMS_BAD [critical arm]"
    [ "$(occurrences "$ARM_ALL" "$SENT_OPUS")" = "1" ] && printf '%s' "$ARM_ALL" | grep -qF "Fixing all findings in-thread, then re-reviewing (round " \
      || ARMS_BAD="$ARMS_BAD [all arm]"
    [ "$(occurrences "$ARM_IMPORTANT" "$SENT_OPUS")" = "1" ] && printf '%s' "$ARM_IMPORTANT" | grep -qF "Fixing critical+important findings in-thread, then re-reviewing (round " \
      || ARMS_BAD="$ARMS_BAD [important arm]"
    [ "$(occurrences "$ARM_CRITICAL$ARM_ALL$ARM_IMPORTANT" "$SENT_PLAIN")" = "0" ] || ARMS_BAD="$ARMS_BAD [an arm kept the sentence without the clause]"
    [ -z "$ARMS_BAD" ] && ac_check AC-004 "RVM4c each severity arm of the post-review directive carries the model clause once, after the run_in_background guard phrase" PASS \
      || ac_check AC-004 "RVM4c severity arms:$ARMS_BAD" FAIL
    ARM_STRIPPED=${ARM_IMPORTANT/$CLAUSE/}
    if [ "$(occurrences "$ARM_UNSET" "$SENT_PLAIN")" = "1" ] && [ "$(occurrences "$ARM_OTHER" "$SENT_PLAIN")" = "1" ] \
      && [ "$(occurrences "$ARM_UNSET$ARM_OTHER" "with model:")" = "0" ] \
      && [ "$(digits_folded "$ARM_STRIPPED")" = "$(digits_folded "$ARM_UNSET")" ]; then
      ac_check AC-004 "RVM4d with the key unset, or consume on inherit, the post-review directive is the text of before" PASS
    else
      ac_check AC-004 "RVM4d directive without the clause (unset=$(occurrences "$ARM_UNSET" "$SENT_PLAIN") other=$(occurrences "$ARM_OTHER" "$SENT_PLAIN"))" FAIL
      wants AC-004 && first_difference "$(digits_folded "$ARM_STRIPPED")" "$(digits_folded "$ARM_UNSET")"
    fi
    if [ "$(grep -c 'that parameter${CONSUME_MODEL_CLAUSE}; a background run' "$POSTREV")" = "3" ] \
      && [ "$(grep -c 'that parameter${REVIEW_CONSUME_CLAUSE}; a background run' "$STOP")" = "1" ]; then
      ac_check AC-004 "RVM4e the three severity arms and the Stop directive hold the clause variable directly behind the guard phrase" PASS
    else
      ac_check AC-004 "RVM4e clause placement in the hook sources" FAIL
    fi

    TICKET="$(state_field reviewTicket)"
    bash "$LOG" --code-review-done --claimed-review-ticket "$TICKET" >/dev/null 2>&1
    bash "$LOG" --chain-done --claimed-review-ticket "$TICKET" >"$WORK/arms-done.out" 2>"$WORK/arms-done.err"; RC_DONE=$?
    if [ "$RC_DONE" -eq 0 ] && [ "$(observations)" = "0" ] && ! grep -qF "REVIEW MODELS" "$WORK/arms-done.out" "$WORK/arms-done.err"; then
      ac_check AC-007 "RVM7b a chain without an observation closes without a REVIEW MODELS line" PASS
    else
      ac_check AC-007 "RVM7b terminus without observations (rc=$RC_DONE observations=$(observations))" FAIL
      wants AC-007 && cat "$WORK/arms-done.out" "$WORK/arms-done.err"
    fi
  else
    check "RVM4 arm a review chain" FAIL
  fi
  cd "$ROOT" || true
fi

if wants AC-007 AC-008; then
  echo "== AC-007, AC-008: the bound terminus and the max-rounds close =="
  source "$STATE_LIB"
  start_bound() {
    mkdir -p "$1"
    export CLAUDE_PROJECT_DIR="$1"
    export ZENSU_TEST_PLUGIN_DATA="$WORK/bound-data/$3"
    source "$BASELINE" "$2"
  }
  approve_run() {
    autopilot_begin_run "$2" "$3" "$1" >/dev/null \
      && autopilot_apply_event "$2" "plan-$2" PLAN_APPROVED \
        '{"approvedPlanSha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}' "$1" "$3" >/dev/null
  }
  bound_chain() {
    CLAUDE_PROJECT_DIR="$1" ZENSU_CONFIG="$5" bash "$LOG" --tdd-begin --session "$2" \
      --autopilot-run "$3" --autopilot-attempt 1 --autopilot-return-stage GATES --chain-id "$4" >/dev/null 2>&1 || return 1
    CLAUDE_PROJECT_DIR="$1" ZENSU_CONFIG="$5" bash "$LOG" --tdd-complete --session "$2" \
      --autopilot-run "$3" --autopilot-attempt 1 --autopilot-return-stage GATES --chain-id "$4" >/dev/null 2>&1
  }
  plant_observation() {
    node -e '
      const fs = require("fs"), path = require("path");
      const packets = require(process.argv[1]);
      const store = packets.ensureStore(packets.canonicalRoot(process.argv[2]), process.argv[3]);
      fs.writeFileSync(path.join(store, "model-r0-1000-1-0123456789ab.json"), JSON.stringify({
        schema: "zensu-review-model-observation-v1", round: 0, at: 1000, role: "panel", type: "zensu:review-aspect",
        requested: "sonnet", resolved: "claude-sonnet-5-5", announced: "sonnet" }));
    ' "$LIB" "$1" "$2" 2>/dev/null
  }
  max_round_hook() {
    local project="$1" session="$2" raw="$3" cfg="$4" out="$5" state ticket payload context
    state="$(tdd_state_file "$session")" || return 1
    tdd_increment_counter "$session" reviewRound >/dev/null || return 1
    ticket="$(CLAUDE_PROJECT_DIR="$project" ZENSU_CONFIG="$cfg" bash "$LOG" --review-ticket --session "$session")" || return 1
    context="$(tdd_autopilot_context "$state" "$session")" || return 1
    payload="$(SID_VALUE="$raw" TICKET_VALUE="$ticket" CONTEXT="$context" node -e '
      const c = JSON.parse(process.env.CONTEXT);
      process.stdout.write(JSON.stringify({ hook_event_name: "PostToolUse", tool_name: "Agent", session_id: process.env.SID_VALUE,
        tool_input: { subagent_type: "zensu:code-reviewer",
          prompt: `PRE-MERGED FINDINGS (fan-out)\nREVIEW-TICKET: ${process.env.TICKET_VALUE}\nZENSU-DELEGATED-CALLER: autopilot\nAUTOPILOT-BINDING: run=${c.runId} attempt=${c.attempt} chain=${c.chainId}\nAUTOPILOT-STAGE: ${c.returnStage}\nfixture` } }));
    ')" || return 1
    printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$project" ZENSU_CONFIG="$cfg" bash "$POSTREV" >"$out" 2>/dev/null
  }
  SUMMARY_LINE="REVIEW MODELS — panel: claude-sonnet-5-5 ×1"

  CFG_ON="$WORK/bound-on.json"
  printf '%s\n' '{"hooks":{"autoFixMaxRounds":1,"selfReview":true}}' > "$CFG_ON"
  PB1="$WORK/p-bound-on"; RB1=rvm_bound_on; CB1=rvm-bound-chain-on
  if start_bound "$PB1" rvm_bound_session_on on && SB1="$ZENSU_SESSION_KEY" && approve_run "$PB1" "$RB1" "$SB1" \
    && bound_chain "$PB1" "$SB1" "$RB1" "$CB1" "$CFG_ON" && plant_observation "$PB1" "$SB1" \
    && max_round_hook "$PB1" "$SB1" rvm_bound_session_on "$CFG_ON" /dev/null; then
    TB1="$(FILE="$(tdd_state_file "$SB1")" node -e 'process.stdout.write(require(process.env.FILE).reviewTicket)' 2>/dev/null)"
    CLAUDE_PROJECT_DIR="$PB1" ZENSU_CONFIG="$CFG_ON" bash "$LOG" --chain-done --session "$SB1" \
      --autopilot-run "$RB1" --autopilot-attempt 1 --autopilot-return-stage GATES \
      --chain-id "$CB1" --claimed-review-ticket "$TB1" >"$WORK/bound-on.out" 2>"$WORK/bound-on.err"; RC_BOUND=$?
    if [ "$RC_BOUND" -eq 0 ] && [ "$(grep -c '^REVIEW MODELS — ' "$WORK/bound-on.err")" = "1" ] && grep -qxF "$SUMMARY_LINE" "$WORK/bound-on.err"; then
      ac_check AC-007 "RVM7c the Autopilot-bound terminus prints the REVIEW MODELS line on stderr" PASS
    else
      ac_check AC-007 "RVM7c bound terminus (rc=$RC_BOUND)" FAIL
      wants AC-007 && cat "$WORK/bound-on.out" "$WORK/bound-on.err"
    fi
  else
    ac_check AC-007 "RVM7c arm a bound chain that reaches its max-rounds handoff" FAIL
  fi

  CFG_OFF="$WORK/bound-off.json"
  printf '%s\n' '{"hooks":{"autoFixMaxRounds":1,"selfReview":false}}' > "$CFG_OFF"
  PB2="$WORK/p-bound-off"; RB2=rvm_bound_off; CB2=rvm-bound-chain-off
  CLOSE_DIRECTIVE=""
  if start_bound "$PB2" rvm_bound_session_off off && SB2="$ZENSU_SESSION_KEY" && approve_run "$PB2" "$RB2" "$SB2" \
    && bound_chain "$PB2" "$SB2" "$RB2" "$CB2" "$CFG_OFF" && plant_observation "$PB2" "$SB2" \
    && max_round_hook "$PB2" "$SB2" rvm_bound_session_off "$CFG_OFF" "$WORK/bound-off.json.out"; then
    CLOSE_DIRECTIVE="$(context_of "$WORK/bound-off.json.out")"
    if printf '%s' "$CLOSE_DIRECTIVE" | grep -qF " The reviewers of this chain ran on these models: ${SUMMARY_LINE}." \
      && printf '%s' "$CLOSE_DIRECTIVE" | grep -qF "Auto-fix convergence: max 1 rounds reached."; then
      ac_check AC-007 "RVM7d the max-rounds close directive carries the same summary" PASS
    else
      ac_check AC-007 "RVM7d max-rounds close directive" FAIL
      wants AC-007 && { printf '%s\n' "$CLOSE_DIRECTIVE" | head -c 1500; echo; }
    fi
  else
    ac_check AC-007 "RVM7d arm a bound chain that closes at max rounds without self-review" FAIL
  fi

  SUMMARY_RULE="when a REVIEW MODELS — line reached you, name its reviewer models here too."
  if printf '%s' "$CLOSE_DIRECTIVE" | grep -qF "## How I built it" && printf '%s' "$CLOSE_DIRECTIVE" | grep -qF "$SUMMARY_RULE"; then
    ac_check AC-008 "RVM8a the chain-end summary directive the hook renders tells the model to name the reviewer models of a REVIEW MODELS line" PASS
  else
    ac_check AC-008 "RVM8a rendered chain-end summary directive" FAIL
  fi
  cd "$ROOT" || true
fi

if wants AC-008; then
  echo "== AC-008: the self-review summary carrier and its text budget =="
  if grep -A 4 -F '## How I built it' "$SELF_REVIEW" | grep -qF 'when `--chain-done` printed a `REVIEW MODELS — …` line, its reviewer models.'; then
    check "RVM8b the How I built it line of skills/self-review/SKILL.md names the reviewer models of a REVIEW MODELS line" PASS
  else
    check "RVM8b self-review summary carrier" FAIL
  fi
  BODY="$(node -e '
    const src = require("fs").readFileSync(process.argv[1], "utf8").replace(/\r\n/g, "\n");
    const m = /^---\n([\s\S]*?)\n---(?:\n|$)/.exec(src);
    process.stdout.write(m ? String([...src.slice(m[0].length)].length) : "");
  ' "$SELF_REVIEW" 2>/dev/null)"
  ENTRY="$(sed -n 's/^self-review \([0-9][0-9]*\)$/\1/p' "$BUDGET_SUITE" | head -n 1)"
  if [ -n "$BODY" ] && [ -n "$ENTRY" ] && [ "$BODY" -le "$ENTRY" ]; then
    check "RVM8c the self-review body ($BODY characters) does not exceed its allowlist figure ($ENTRY)" PASS
  else
    check "RVM8c self-review body budget (body='$BODY' entry='$ENTRY')" FAIL
  fi
fi

if wants AC-009; then
  echo "== AC-009: the review template's model argument =="
  TEMPLATE_MODELS="$(node -e '
    const src = require("fs").readFileSync(process.argv[1], "utf8");
    const m = /^const MODELS = \[([^\]]*)\]$/m.exec(src);
    process.stdout.write(m ? m[1].replace(/[\x27\s]/g, "") : "");
  ' "$TEMPLATE" 2>/dev/null)"
  SHELL_MODELS="$(grep -A 3 '^zensu_review_model_alias()' "$CONFIG_LIB" | sed -n 's/^ *(\([a-z|]*\)) return 0 ;;$/\1/p' | tr '|' ',')"
  ALIAS_BAD=""
  for name in $(printf '%s' "$TEMPLATE_MODELS" | tr ',' ' '); do
    zensu_review_model_alias "$name" || ALIAS_BAD="$ALIAS_BAD [$name]"
  done
  if [ -n "$TEMPLATE_MODELS" ] && [ "$TEMPLATE_MODELS" = "$SHELL_MODELS" ] && [ -z "$ALIAS_BAD" ]; then
    check "RVM9a the template accepts exactly the aliases the resolver accepts ($TEMPLATE_MODELS)" PASS
  else
    check "RVM9a alias vocabulary (template='$TEMPLATE_MODELS' resolver='$SHELL_MODELS'$ALIAS_BAD)" FAIL
  fi
  if [ "$(grep -c '^ *\.\.\.reviewerModel,$' "$TEMPLATE")" = "2" ] \
    && grep -qF "const reviewerModel = input.model === '' ? {} : { model: input.model }" "$TEMPLATE"; then
    check "RVM9b the finder and the refuter options both spread the one reviewer model, which is empty without a valid argument" PASS
  else
    check "RVM9b reviewer model spread in the template" FAIL
  fi
fi

if wants AC-011; then
  echo "== AC-011: the example config and the docs =="
  node -e 'const j = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); process.exit(j.hooks && j.hooks.reviewModel === "inherit" ? 0 : 1)' "$ROOT/config.example.json" 2>/dev/null
  check "RVM11a config.example.json carries hooks.reviewModel inherit" "$(verdict $?)"
  grep -q '^| `reviewModel` | ' "$ROOT/docs/configuration.md"
  check "RVM11b docs/configuration.md has a reviewModel row" "$(verdict $?)"
  grep -qxF '#### Reviewer models' "$ROOT/docs/review-chain.md" && grep -qF '](#reviewer-models)' "$ROOT/docs/review-chain.md"
  check "RVM11c docs/review-chain.md has a Reviewer models section that its own text links to" "$(verdict $?)"
fi

finish
