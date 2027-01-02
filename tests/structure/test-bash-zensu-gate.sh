#!/bin/bash
set -u

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
HOOK="$PLUGIN_DIR/hooks/pre-bash-zensu-gate.sh"
HOOK_BODY="$PLUGIN_DIR/hooks/checks/pre-bash-zensu-gate.sh"
HOOKS_JSON="$PLUGIN_DIR/hooks/hooks.json"
unset ZENSU_API_URL ZENSU_MCP_GATE
LONG_S="$(printf '\305\277')"

PASS=0; FAIL=0
check() {
  local label="$1" cond="$2"
  if [ "$cond" = "PASS" ]; then echo "  PASS  $label"; PASS=$((PASS+1));
  else echo "  FAIL  $label"; FAIL=$((FAIL+1)); fi
}

if [ ! -f "$HOOK" ]; then
  check "hooks/pre-bash-zensu-gate.sh exists" FAIL
  echo "----"
  echo "test-bash-zensu-gate: $PASS PASS / $FAIL FAIL"
  exit 1
fi

[ -x "$HOOK" ] && check "B1 hook exists + executable" PASS || check "B1 hook exists + executable" FAIL
bash -n "$HOOK" 2>/dev/null && bash -n "$HOOK_BODY" 2>/dev/null && check "B2 bash -n syntax check passes for the wrapper and the body" PASS || check "B2 bash -n syntax check of the wrapper or the body" FAIL

# Registered in hooks.json PreToolUse with a Bash matcher -> the new gate, and the
# old mcp matcher is gone (CLI-only cutover).
if node -e '
  const h=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));
  const reg=require(process.argv[2]);
  const pres=(h.hooks&&h.hooks.PreToolUse)||[];
  const hooks=reg.registeredHooks(h,"PreToolUse")||[];
  const covers=(e,tool)=>reg.hostMatcherCovers(e.matcher,tool)===reg.REGISTRATION.REGISTERED;
  const ok=hooks.some(e=>covers(e,"Bash") && covers(e,"PowerShell") && !covers(e,"Read") && /pre-bash-zensu-gate\.sh/.test(e.command));
  const noMcp=!pres.some(e=>/mcp__plugin_zensu_zensu/.test(e.matcher||""));
  process.exit(ok && noMcp ? 0 : 1);
' "$HOOKS_JSON" "$PLUGIN_DIR/hooks/lib/hook-registration-v1.js" 2>/dev/null; then
  check "B3 registered on a PreToolUse matcher covering Bash and PowerShell; mcp matcher removed" PASS
else
  check "B3 registered on a PreToolUse matcher covering Bash and PowerShell; mcp matcher removed" FAIL
fi

if node -e '
  const h=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));
  const regs=(require(process.argv[2]).registeredHooks(h,"PreToolUse")||[]).filter(z=>/pre-bash-zensu-gate\.sh/.test(z.command));
  process.exit(regs.length===1 && regs[0].timeout===60 ? 0 : 1);
' "$HOOKS_JSON" "$PLUGIN_DIR/hooks/lib/hook-registration-v1.js" 2>/dev/null; then
  check "B3b registration carries the 60 s gate timeout" PASS
else
  check "B3b registration carries the 60 s gate timeout" FAIL
fi

grep -qF 'zensu_hook_enabled mcpGate' "$HOOK_BODY" \
  && check "B4 hook config-gated via zensu_hook_enabled mcpGate (default-on)" PASS \
  || check "B4 hook config-gated via zensu_hook_enabled mcpGate (default-on)" FAIL

# Reuses the classification SoT + the CLI->tool map rather than re-listing tools.
grep -qF 'zensu-mcp-tools.sh' "$HOOK_BODY" && grep -qF 'zensu-cli-map.sh' "$HOOK_BODY" \
  && check "B4b reuses zensu-mcp-tools.sh + zensu-cli-map.sh" PASS \
  || check "B4b reuses zensu-mcp-tools.sh + zensu-cli-map.sh" FAIL

if grep -qF 'then ZPS=./powershell-command-v1.js; ZBACKEND=./zensu-cli-backend-v1.js; ZCW=./zensu-cli-words-v1.js; else ZPS=; ZBACKEND=; ZCW=; fi;' "$HOOK_BODY" \
   && [ "$(grep -o 'ZBACKEND=' "$HOOK_BODY" | wc -l | tr -d ' ')" = 3 ] \
   && [ "$(grep -o 'ZPS=' "$HOOK_BODY" | wc -l | tr -d ' ')" = 3 ] \
   && [ "$(grep -o 'ZCW=' "$HOOK_BODY" | wc -l | tr -d ' ')" = 3 ] \
   && grep -qF 'require(process.env.ZBACKEND || "")' "$HOOK_BODY" \
   && grep -qF 'require(process.env.ZPS || "")' "$HOOK_BODY" \
   && grep -qF 'require(process.env.ZCW || "")' "$HOOK_BODY"; then
  check "B4c the body names its sibling modules relative to its own hooks/lib, set only after cd -P succeeds" PASS
else
  check "B4c the body names its sibling modules relative to its own hooks/lib, set only after cd -P succeeds" FAIL
fi

WORDS_LIB="$PLUGIN_DIR/hooks/lib/zensu-cli-words-v1.js"
WORK_ORDER_LIB="$PLUGIN_DIR/hooks/lib/work-order-v1.js"
. "$(dirname "$0")/lib-unit-registry.sh"
unit_check "B58 the backend reading unit file passes" "$PLUGIN_DIR/tests/structure/zensu-cli-backend-v1.test.js"
unit_check "B64a the zensu-cli word reader unit file passes" "$PLUGIN_DIR/tests/structure/zensu-cli-words-v1.test.js"
DISPATCH_LIB="$PLUGIN_DIR/hooks/lib/hook-dispatch-v1.js"
if [ -f "$WORDS_LIB" ] && [ -f "$DISPATCH_LIB" ] \
   && grep -qF 'ZCW=./zensu-cli-words-v1.js' "$HOOK_BODY" && grep -qF 'require(process.env.ZCW || "")' "$HOOK_BODY" \
   && ! grep -qE 'takesNextWord|const (NOUNS|ALIAS|GROUPS) ' "$HOOK_BODY" \
   && ! grep -qE 'takesNextWord|NOUNS|ALIAS|GROUPS|zensu-cli-words' "$HOOK" \
   && ! grep -qE 'takesNextWord|const (NOUNS|ALIAS|GROUPS) |commandWords|zensuCommandWords' "$DISPATCH_LIB" \
   && grep -qF "require('./zensu-cli-words-v1.js')" "$WORK_ORDER_LIB" \
   && ! grep -qE 'zensuCommandWords|WORK_VERB_ALIASES' "$WORK_ORDER_LIB"; then
  check "B64c both gates read a zensu call's words through hooks/lib/zensu-cli-words-v1.js, each from its own hooks/lib, and neither the gate body, its wrapper nor the dispatcher keeps a copy of the search" PASS
else
  check "B64c the word search has one owner, hooks/lib/zensu-cli-words-v1.js, which both gates load from their own hooks/lib" FAIL
fi

# Build a PreToolUse Bash payload carrying tool_input.command.
payload() {
  CMD="$1" AT="${2:-}" SID="${3:-gate-test}" TOOL="${4:-Bash}" node -e '
    const o={hook_event_name:"PreToolUse",tool_name:process.env.TOOL,tool_input:{command:process.env.CMD},session_id:process.env.SID,cwd:"/tmp"};
    if(process.env.AT) { o.agent_id="gate-subagent-1"; o.agent_type=process.env.AT; }
    process.stdout.write(JSON.stringify(o));
  '
}
classify() {
  node -e '
    let s=""; process.stdin.on("data",c=>s+=c);
    process.stdin.on("end",()=>{
      s=s.trim();
      if(!s){process.stdout.write("ALLOW");return;}
      try{
        const j=JSON.parse(s); const d=j.hookSpecificOutput&&j.hookSpecificOutput.permissionDecision;
        process.stdout.write(d==="deny"?"DENY":(d||"OTHER"));
      }catch(_){process.stdout.write("BADJSON");}
    });
  '
}
# run <label> <command> <agent_type> <expected> [state_dir]
run() {
  local label="$1" cmd="$2" at="$3" exp="$4" sd="${5:-}"
  local out
  out="$(payload "$cmd" "$at" gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ${sd:+STATE_DIR=$sd} bash "$HOOK" 2>/dev/null | classify)"
  [ "$out" = "$exp" ] && check "$label -> $exp" PASS || check "$label (got '$out' want '$exp')" FAIL
}
large_payload() {
  node -e '
    const o={hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"zensu security classify f1 --reason \x27"+"a".repeat(700000)+"\x27"},session_id:"gate-test",cwd:"/tmp"};
    if(process.argv[2]) { o.agent_id="gate-subagent-1"; o.agent_type=process.argv[2]; }
    require("fs").writeFileSync(process.argv[1], JSON.stringify(o));
  ' "$1" "${2:-}"
}
run_large() {
  env LARGE_PAD_A="$LARGE_PAD" LARGE_PAD_B="$LARGE_PAD" LARGE_PAD_C="$LARGE_PAD" \
    CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$1" 2>/dev/null
}

CFG_ON="$(mktemp -t bashgate-on-XXXXXX)";   printf '%s' '{"hooks":{"mcpGate":true}}'  > "$CFG_ON"
CFG_OFF="$(mktemp -t bashgate-def-XXXXXX)";  printf '%s' '{"hooks":{}}'                 > "$CFG_OFF"
CFG_FALSE="$(mktemp -t bashgate-no-XXXXXX)"; printf '%s' '{"hooks":{"mcpGate":false}}' > "$CFG_FALSE"
PROJECT="$(mktemp -d -t bashgate-project-XXXXXX)"
export CLAUDE_PROJECT_DIR="$PROJECT"
# shellcheck disable=SC1091
source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" gate-test
LARGE_PAD=
if [ "$(uname -s)" = Darwin ]; then
  LARGE_PAD="$(node -e 'process.stdout.write("p".repeat(125000))')"
fi
LARGE_MAIN="$PROJECT/large-main.json"
LARGE_SUB="$PROJECT/large-subagent.json"
large_payload "$LARGE_MAIN"
large_payload "$LARGE_SUB" general-purpose

run "B48 capture start in direct mode" "zensu ai-work start --id goal --title agreed" '' ALLOW
run "B48b capture submit in direct mode" "zensu ai-work submit goal --event-id event" '' ALLOW
run "B48c capture start denied to child" "zensu ai-work start --id goal --title agreed" general-purpose DENY
run "B48d capture submit denied to child" "zensu ai-work submit goal --event-id event" general-purpose DENY
run "B48e capture does not allow chained mutation" "zensu ai-work start --id goal --title agreed && zensu security classify f1" '' DENY
run "B48f capture reads remain reads" "zensu ai-work context && zensu ai-work get goal" '' ALLOW
run "B65 capture recover inspection in direct mode" "zensu ai-work recover --session scv1_key" '' ALLOW
run "B65b capture recover archive in direct mode" "zensu ai-work recover --session scv1_key --archive digest --confirm" '' ALLOW
run "B65c capture recover archive denied to child" "zensu ai-work recover --session scv1_key --archive digest --confirm" general-purpose DENY
run "B65d capture recover inspection denied to child" "zensu ai-work recover --session scv1_key" general-purpose DENY
run "B65e capture recover behind a localhost --api-url stays denied to child" "zensu --api-url http://localhost:8090 ai-work recover --session scv1_key --archive digest --confirm" general-purpose DENY
run "B65f capture recover behind an inline localhost ZENSU_API_URL stays denied to child" "ZENSU_API_URL=http://localhost:8090 zensu ai-work recover --session scv1_key" general-purpose DENY
RECOVER_ENV_OUT="$(payload "zensu ai-work recover --session scv1_key --restore digest --confirm" general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL=http://localhost:8090 bash "$HOOK" 2>/dev/null | classify)"
[ "$RECOVER_ENV_OUT" = DENY ] && check "B65g capture recover under the hook's localhost ZENSU_API_URL stays denied to child -> DENY" PASS || check "B65g capture recover under the hook's localhost ZENSU_API_URL (got '$RECOVER_ENV_OUT' want 'DENY')" FAIL
run "B65h capture recover behind a localhost --api-url in direct mode" "zensu --api-url http://localhost:8090 ai-work recover --session scv1_key --archive digest --confirm" '' ALLOW
run "B65i a capture verb that sends a request keeps the localhost reading for a child" "zensu --api-url http://localhost:8090 ai-work start --id goal --title agreed" general-purpose ALLOW
RECOVER_DENY_OUT="$(payload "zensu ai-work recover --session scv1_key --archive digest --confirm" general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if [ "$(printf '%s' "$RECOVER_DENY_OUT" | classify)" = DENY ] \
   && printf '%s' "$RECOVER_DENY_OUT" | grep -qF "maps to 'recover_ai_work_capture'" \
   && printf '%s' "$RECOVER_DENY_OUT" | grep -qF 'Capture commands are reserved for the interactive main thread, which runs them directly, without a skill window. Do not retry this command' \
   && ! printf '%s' "$RECOVER_DENY_OUT" | grep -qF 'capture key' \
   && ! printf '%s' "$RECOVER_DENY_OUT" | grep -qF '/zensu:'; then
  check "B65j a child's capture deny says the main thread runs the command directly and names no skill route" PASS
else
  check "B65j capture deny reason for a child (got '$(printf '%s' "$RECOVER_DENY_OUT" | cut -c1-240)')" FAIL
fi
run "B70a capture report in direct mode" "zensu ai-work report --session scv1_key --kind signal --activity testing" '' ALLOW
run "B70b capture report with its facts on stdin denied to child" "cat facts.jsonl | zensu ai-work report --session scv1_key --batch" general-purpose DENY
run "B70c capture report sends a request, so a localhost --api-url keeps the localhost reading for a child" "zensu --api-url http://localhost:8090 ai-work report --session scv1_key --kind signal --activity testing" general-purpose ALLOW
run "B70d status read by work id in direct mode" "zensu ai-work status 0b7f0e52-6d8e-4d3a-9a51-2f0c6e1b9a10" '' ALLOW
run "B70e status read by capture key passes for a child" "zensu ai-work status --session scv1_key" general-purpose ALLOW
REPORT_DENY_OUT="$(payload "zensu ai-work report --session scv1_key --kind signal --activity testing" general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if [ "$(printf '%s' "$REPORT_DENY_OUT" | classify)" = DENY ] \
   && printf '%s' "$REPORT_DENY_OUT" | grep -qF "maps to 'report_ai_work_progress'" \
   && printf '%s' "$REPORT_DENY_OUT" | grep -qF 'Capture commands are reserved for the interactive main thread, which runs them directly, without a skill window. Do not retry this command' \
   && ! printf '%s' "$REPORT_DENY_OUT" | grep -qF 'capture key' \
   && ! printf '%s' "$REPORT_DENY_OUT" | grep -qF '/zensu:'; then
  check "B70f a child's capture report is denied with the capture reason, which names report_ai_work_progress, leaves the command to the main thread and names no skill route" PASS
else
  check "B70f capture report deny reason for a child (got '$(printf '%s' "$REPORT_DENY_OUT" | cut -c1-240)')" FAIL
fi

run "B5 read (features get)"                "zensu features get f1"                                      '' ALLOW
run "B6 freelance mutation (classify)"      "zensu security classify f1 --classification confidential"   '' DENY
run "B7 neutral zensu-plm has no mutation exemption" "zensu security classify f1"                    zensu-plm DENY
run "B12 alias mutation (sec classify)"     "zensu sec classify f1"                                      '' DENY
run "B12b alias read (feature get)"         "zensu feature get f1"                                       '' ALLOW
run "B13 api passthrough removed (ungated)" "zensu api POST /features -f title=x"                        '' ALLOW
run "B14 zensu-log.sh is not the CLI"       "bash /p/hooks/lib/zensu-log.sh --workflow-begin --tools x"  '' ALLOW
run "B15 echo merely mentions zensu"        "echo use zensu security classify please"                    '' ALLOW
run "B16 env-prefix mutation (link test)"   "FOO=bar zensu link test f1 --test-type unit --file a.go"    '' DENY
run "B17 auth login (neutral)"              "zensu auth login"                                           '' ALLOW
run "B17b version flag"                     "zensu --version"                                            '' ALLOW
run "B18 knowledge search (POST-but-read)"  "zensu knowledge search --query x"                           '' ALLOW
run "B25 compound: read && mutation"        "zensu features get f1 && zensu security classify f2"        '' DENY
LARGE_OUT="$(run_large "$LARGE_MAIN")"
if [ "$(printf '%s' "$LARGE_OUT" | classify)" = "DENY" ] \
   && printf '%s' "$LARGE_OUT" | grep -qF "maps to 'set_security_classification'"; then
  check "B40 a mutation in a payload over the exec size limit is still parsed and denied" PASS
else
  check "B40 oversized-payload mutation (got '$(printf '%s' "$LARGE_OUT" | cut -c1-160)')" FAIL
fi

PAYLOAD_LIMIT="$(node -e 'const cap = require(process.argv[1]).MAX_PAYLOAD_BYTES; process.stdout.write(Number.isSafeInteger(cap) ? String(cap) : "")' "$PLUGIN_DIR/hooks/lib/claude-hook-session-v1.js" 2>/dev/null)"
[ -n "$PAYLOAD_LIMIT" ] && check "B48 the binder exports the payload limit it enforces" PASS \
  || check "B48 the binder exports the payload limit it enforces" FAIL
LIMIT="${PAYLOAD_LIMIT:-1048576}"
sized_payload() {
  node -e '
    const [file, total, prefix, agent, tool] = process.argv.slice(1);
    const shell = tool || "Bash";
    const base = { hook_event_name: "PreToolUse", tool_name: shell, tool_input: { command: prefix + (shell === "Bash" ? " && : " : "; # ") }, session_id: "gate-test", cwd: "/tmp" };
    if (agent) { base.agent_id = "gate-subagent-1"; base.agent_type = agent; }
    base.tool_input.command += "a".repeat(Number(total) - Buffer.byteLength(JSON.stringify(base)));
    require("fs").writeFileSync(file, JSON.stringify(base));
  ' "$1" "$2" "$3" "${4:-}" "${5:-}"
}
size_denied() {
  printf '%s' "$1" | grep -qF '"permissionDecision":"deny"' \
    && printf '%s' "$1" | grep -qF "payload is $2 bytes, over the ${LIMIT}-byte limit" \
    && ! printf '%s' "$1" | grep -qF 'binding is unavailable or invalid'
}
SIZED_AT="$PROJECT/sized-at-limit.json"
SIZED_OVER="$PROJECT/sized-over-limit.json"
SIZED_MUTATION="$PROJECT/sized-mutation.json"
SIZED_SUBAGENT="$PROJECT/sized-subagent.json"
SIZED_PLAIN="$PROJECT/sized-plain.json"
sized_payload "$SIZED_AT" "$LIMIT" "zensu features get f1"
sized_payload "$SIZED_OVER" "$((LIMIT + 1))" "zensu features get f1"
sized_payload "$SIZED_MUTATION" "$((LIMIT + 150000))" "zensu security classify f1"
sized_payload "$SIZED_SUBAGENT" "$((LIMIT + 150000))" "zensu security classify f1" general-purpose
sized_payload "$SIZED_PLAIN" "$((LIMIT + 150000))" "echo hello"
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_AT" 2>/dev/null | classify)"
[ "$OUT" = ALLOW ] && check "B48a a read in a payload of exactly the limit is bound and allowed" PASS \
  || check "B48a read at the payload limit (got '$OUT')" FAIL
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_OVER" 2>/dev/null)"
size_denied "$OUT" "$((LIMIT + 1))" \
  && check "B48b a read one byte over the limit is denied with a reason that names its size and the limit, not a broken binding" PASS \
  || check "B48b read one byte over the limit (got '$(printf '%s' "$OUT" | cut -c1-200)')" FAIL
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_MUTATION" 2>/dev/null)"
OUT_SUB="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_SUBAGENT" 2>/dev/null)"
if size_denied "$OUT" "$((LIMIT + 150000))" && size_denied "$OUT_SUB" "$((LIMIT + 150000))"; then
  check "B48c an oversized mutation gets the same size deny on the main thread and in a subagent" PASS
else
  check "B48c oversized mutation (main '$(printf '%s' "$OUT" | cut -c1-120)' subagent '$(printf '%s' "$OUT_SUB" | cut -c1-120)')" FAIL
fi
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_PLAIN" 2>/dev/null | classify)"
[ "$OUT" = ALLOW ] && check "B48e an oversized command that names no zensu invocation stays outside this gate" PASS \
  || check "B48e oversized non-zensu command (got '$OUT')" FAIL
SIZED_UPPER="$PROJECT/sized-upper.json"
sized_payload "$SIZED_UPPER" "$((LIMIT + 150000))" "ZENSU features get f1"
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_UPPER" 2>/dev/null)"
size_denied "$OUT" "$((LIMIT + 150000))" \
  && check "B48h an oversized command that names the CLI in another letter case gets the same size deny" PASS \
  || check "B48h oversized uppercase CLI command (got '$(printf '%s' "$OUT" | cut -c1-200)')" FAIL
LONG_COMMAND="$PROJECT/long-command.json"
node -e '
  const name = "zen" + "su";
  const command = name + " security classify f1 --classification public; exit 0; " + (name + ";").repeat(100000);
  require("fs").writeFileSync(process.argv[1], JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command }, session_id: "gate-test", cwd: "/tmp" }));
' "$LONG_COMMAND"
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$LONG_COMMAND" 2>/dev/null)"
if [ "$(printf '%s' "$OUT" | classify)" = "DENY" ] && printf '%s' "$OUT" | grep -qF "maps to 'set_security_classification'"; then
  check "B48i a command under the payload limit that names the CLI 100000 times is still read, and its mutation denied" PASS
else
  check "B48i long command (got '$(printf '%s' "$OUT" | cut -c1-200)')" FAIL
fi
LONG_LEAVES="$PROJECT/long-leaves.json"
node -e '
  const name = "zen" + "su";
  const command = name + " auth token; exit 0; " + (name + " update;" + name + " auth token --help;").repeat(24000);
  require("fs").writeFileSync(process.argv[1], JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command }, session_id: "gate-test", cwd: "/tmp" }));
' "$LONG_LEAVES"
LONG_START="$(node -e 'process.stdout.write(String(Date.now()))')"
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$LONG_LEAVES" 2>/dev/null)"
LONG_MS="$(( $(node -e 'process.stdout.write(String(Date.now()))') - LONG_START ))"
if [ "$(printf '%s' "$OUT" | classify)" = "DENY" ] && printf '%s' "$OUT" | grep -qF "maps to 'print_auth_token'" && [ "$LONG_MS" -lt 20000 ]; then
  check "B48j a command under the payload limit with 24000 update calls and 24000 auth token --help calls is read in linear time, and its credential print is denied within 20 s" PASS
else
  check "B48j long leaf and help command (ms=$LONG_MS got '$(printf '%s' "$OUT" | cut -c1-200)')" FAIL
fi
SIZED_PS_MUTATION="$PROJECT/sized-ps-mutation.json"
SIZED_PS_PLAIN="$PROJECT/sized-ps-plain.json"
sized_payload "$SIZED_PS_MUTATION" "$((LIMIT + 150000))" "zensu security classify f1" "" PowerShell
sized_payload "$SIZED_PS_PLAIN" "$((LIMIT + 150000))" "Get-ChildItem" "" PowerShell
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_PS_MUTATION" 2>/dev/null)"
size_denied "$OUT" "$((LIMIT + 150000))" \
  && check "B48f an oversized PowerShell command that names zensu gets the same size deny through the bind" PASS \
  || check "B48f oversized PowerShell zensu command (got '$(printf '%s' "$OUT" | cut -c1-200)')" FAIL
OUT="$(CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" < "$SIZED_PS_PLAIN" 2>/dev/null | classify)"
[ "$OUT" = ALLOW ] && check "B48g an oversized PowerShell command that names no zensu stays outside this gate" PASS \
  || check "B48g oversized PowerShell command without zensu (got '$OUT')" FAIL

# B8 workflow-active (skill running) -> mutation in declared set ALLOW
source "$PLUGIN_DIR/hooks/lib/zensu-tdd-phase.sh"
tdd_workflow_begin gate-test "set_security_classification" "$(( $(date +%s) + 3600 ))" 2>/dev/null
run "B8 mutation + workflowActive (in set)" "zensu security classify f1"                                '' ALLOW
run "B8a arbitrary subagent cannot borrow the active main workflow window" "zensu security classify f1" general-purpose DENY
run "B8b arbitrary subagent keeps Zensu CLI reads" "zensu features get f1" general-purpose ALLOW
LARGE_OUT="$(run_large "$LARGE_SUB")"
if [ "$(printf '%s' "$LARGE_OUT" | classify)" = "DENY" ] \
   && printf '%s' "$LARGE_OUT" | grep -qF 'reserved for the interactive main thread'; then
  check "B40b a subagent mutation in a payload over the exec size limit cannot borrow the active main workflow window" PASS
else
  check "B40b oversized subagent payload (got '$(printf '%s' "$LARGE_OUT" | cut -c1-160)')" FAIL
fi
run "B27b out-of-scope mutation -> DENY"    "zensu link test f1 --test-type unit --file a.go"            '' DENY
tdd_workflow_begin gate-test "approve_work_plan,send_work_order_heartbeat,create_mock" "$(( $(date +%s) + 3600 ))" 2>/dev/null
run "B47a a window that declares a human decision does not let it through" "zensu plan approve p1"        '' DENY
run "B47b a window that declares a work-order verb does not let it through" "zensu work heartbeat o1"     '' DENY
run "B47c the same window still lets a declared ordinary mutation through"  "zensu mocks create f1 m.png" '' ALLOW
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1

tdd_workflow_begin gate-test "set_security_classification,link_test" "$(( $(date +%s) + 3600 ))" 2>/dev/null
SHIM_DIR="$PROJECT/node-shim"
mkdir -p "$SHIM_DIR"
printf '#!/bin/bash\nprintf x >> "$NODE_SPAWN_LOG"\nexec %s "$@"\n' "$(printf '%q' "$(command -v node)")" > "$SHIM_DIR/node"
chmod +x "$SHIM_DIR/node"
node_spawns() {
  local log="$PROJECT/node-spawns.log" decision
  : > "$log"
  decision="$(payload "$1" '' gate-test | env PATH="$SHIM_DIR:$PATH" NODE_SPAWN_LOG="$log" CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
  printf '%s:%s' "$decision" "$(wc -c < "$log" | tr -d ' ')"
}
SPAWNS_ONE="$(node_spawns 'zensu security classify f1')"
SPAWNS_THREE="$(node_spawns 'zensu security classify f1 && zensu link test f1 --test-type unit --file a && zensu security classify f2')"
if [ "${SPAWNS_ONE%%:*}" = ALLOW ] && [ "${SPAWNS_THREE%%:*}" = ALLOW ] \
   && [ "${SPAWNS_ONE#*:}" -gt 0 ] && [ "${SPAWNS_ONE#*:}" = "${SPAWNS_THREE#*:}" ]; then
  check "B50 three workflow-allowed mutations of two tools spawn as many node children as one, so the workflow is read once per run" PASS
else
  check "B50 workflow read once per run (decision:node-spawns one=$SPAWNS_ONE three=$SPAWNS_THREE)" FAIL
fi
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1

B52_CMD="$(printf '%s\n' 'f="$(mktemp)" || exit 1' "trap 'rm -f \"\$f\"' EXIT" "cat >| \"\$f\" <<'ZENSU_TEXT_3f9a1c7e'" \
  '# Guide' 'Run `whoami` and read $HOME.' 'ZENSU_TEXT_END' 'ZENSU_TEXT_3f9a1c7e' \
  'zensu link docs f1 \' '  --doc-type user_facing --title "Guide" --audience end_user \' '  --content-file "$f"')"
tdd_workflow_begin gate-test "link_docs" "$(( $(date +%s) + 3600 ))" 2>/dev/null
run "B52 the skills' file-flag form (>| into a temporary file through a quoted heredoc with a random delimiter, then --content-file \"\$f\") passes in a window that declares its tool" "$B52_CMD" '' ALLOW
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1
run "B52b the same file-flag form stays a mutation the gate denies outside that window" "$B52_CMD" '' DENY
B52C_CMD="$(printf '%s\n' 'f="$(mktemp)" || exit 1' "trap 'rm -f \"\$f\"' EXIT" "cat >| \"\$f\" <<'ZENSU_TEXT_9c2e4b10'" \
  'Shipped `whoami` for $USER.' 'ZENSU_TEXT_END' 'ZENSU_TEXT_9c2e4b10' "grep -qI '[^[:space:]]' -- \"\$f\" || exit 1" \
  'zensu features revision f1 --scope-summary "$(cat "$f")"')"
tdd_workflow_begin gate-test "create_revision" "$(( $(date +%s) + 3600 ))" 2>/dev/null
run "B52c the inline form of a flag without a file flag (a content check, then \"\$(cat \"\$f\")\") passes in a window that declares its tool" "$B52C_CMD" '' ALLOW
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1
run "B52d the same inline form stays a mutation the gate denies outside that window" "$B52C_CMD" '' DENY

tdd_workflow_begin gate-test "upload_wiki_image" "$(( $(date +%s) + 3600 ))" 2>/dev/null
run "B60f wiki images upload passes in a window that declares upload_wiki_image" "zensu wiki images upload --product p1 --file shot.png" '' ALLOW
OUT="$(payload 'zensu wiki images upload --product p1 --file shot.png' '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = ALLOW ] && check "B60j PowerShell wiki images upload passes in a window that declares upload_wiki_image -> ALLOW" PASS \
  || check "B60j PowerShell wiki images upload in a window (got '$OUT' want 'ALLOW')" FAIL
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1

CHANGE_WINDOW="$(grep -oE -- '--workflow-begin --tools "[^"]*"' "$PLUGIN_DIR/skills/change/SKILL.md" | sed -E 's/.*"([^"]*)"/\1/')"
UNROUTED="zensu roadmap create --product p1 --title R
zensu roadmap update r1 --title R
zensu roadmap delete r1
zensu roadmap add-feature r1 --feature f1
zensu roadmap remove-feature r1 f1
zensu roadmap milestone-create r1 --title GA
zensu roadmap milestone-delete r1 m1
zensu features deprecate f1
zensu features merge f1 --title T --slug t
zensu subfeatures promote f1 s1
zensu ghost approve s1 c1 --product p1
zensu ghost reject s1 c1 --product p1
zensu journeys step-update j1 s1 --product p1 --title T
zensu journeys step-delete j1 s1 --product p1
zensu mocks create f1 mock.png
zensu products import p1 --repo-url https://github.com/o/r"
gate_out() { payload "$1" "${2:-}" gate-test "${3:-Bash}" | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null; }
CREATE_ROUTE='Run the matching skill — /zensu:change (one requested change), /zensu:bootstrap or /zensu:ghost-scan (onboarding) — in the interactive main thread.'
CREATE_OUT="$(gate_out 'zensu features create --product p1 --component c1 --title T')"
if [ "$(printf '%s' "$CREATE_OUT" | classify)" = DENY ] \
   && printf '%s' "$CREATE_OUT" | grep -qF "maps to 'create_feature'" \
   && printf '%s' "$CREATE_OUT" | grep -qF "$CREATE_ROUTE --help is never gated, and neither is a write the gate can read as going to a localhost backend" \
   && ! printf '%s' "$CREATE_OUT" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$CREATE_OUT" | grep -qF 'gate escape' \
   && ! printf '%s' "$CREATE_OUT" | grep -qF 'one-off'; then
  check "B61a a freelance features create is denied with a reason that names /zensu:change for one change and /zensu:bootstrap or /zensu:ghost-scan for onboarding, keeps the --help and localhost routes and names no gate escape" PASS
else
  check "B61a features create deny reason (got '$(printf '%s' "$CREATE_OUT" | cut -c1-240)')" FAIL
fi
PS_CREATE_OUT="$(gate_out 'zensu features create --product p1 --component c1 --title T' '' PowerShell)"
if [ "$(printf '%s' "$PS_CREATE_OUT" | classify)" = DENY ] \
   && printf '%s' "$PS_CREATE_OUT" | grep -qF "$CREATE_ROUTE --help is never gated" \
   && ! printf '%s' "$PS_CREATE_OUT" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$PS_CREATE_OUT" | grep -qF 'gate escape'; then
  check "B61b the PowerShell deny of features create names the same routes and no gate escape" PASS
else
  check "B61b PowerShell features create deny reason (got '$(printf '%s' "$PS_CREATE_OUT" | cut -c1-240)')" FAIL
fi
U_BAD=""
while IFS= read -r u_cmd; do
  [ -n "$u_cmd" ] || continue
  u_out="$(gate_out "$u_cmd")"
  { [ "$(printf '%s' "$u_out" | classify)" = DENY ] && printf '%s' "$u_out" | grep -qF 'Run the matching skill — /zensu:change (one requested change)'; } || U_BAD="$U_BAD [$u_cmd]"
done <<EOF
$UNROUTED
EOF
[ -z "$U_BAD" ] && check "B61c each of the 16 commands that no skill window declared before is denied outside a window with a reason that names /zensu:change" PASS \
  || check "B61c previously unrouted commands without a /zensu:change deny:$U_BAD" FAIL
tdd_workflow_begin gate-test "$CHANGE_WINDOW" "$(( $(date +%s) + 3600 ))" 2>/dev/null
W_BAD=""
while IFS= read -r u_cmd; do
  [ -n "$u_cmd" ] || continue
  [ "$(gate_out "$u_cmd" | classify)" = ALLOW ] || W_BAD="$W_BAD [$u_cmd]"
done <<EOF
zensu features create --product p1 --component c1 --title T
$UNROUTED
zensu wiki images upload --product p1 --file shot.png
EOF
[ -n "$CHANGE_WINDOW" ] && [ -z "$W_BAD" ] \
  && check "B61d features create, the 16 commands and wiki images upload pass inside the window that skills/change/SKILL.md declares" PASS \
  || check "B61d commands denied inside the /zensu:change window:$W_BAD" FAIL
SUB_IN_WINDOW="$(gate_out 'zensu roadmap delete r1' general-purpose)"
if [ "$(printf '%s' "$SUB_IN_WINDOW" | classify)" = DENY ] \
   && printf '%s' "$SUB_IN_WINDOW" | grep -qF 'reserved for the interactive main thread' \
   && printf '%s' "$SUB_IN_WINDOW" | grep -qF 'which runs it through the matching skill — /zensu:change (one requested change).' \
   && ! printf '%s' "$SUB_IN_WINDOW" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B61e a subagent's mutation stays denied while the main thread holds the /zensu:change window, and its reason names the route and no escape" PASS
else
  check "B61e subagent inside the /zensu:change window (got '$(printf '%s' "$SUB_IN_WINDOW" | cut -c1-200)')" FAIL
fi
HUMAN_IN_WINDOW="$(gate_out 'zensu plan approve p1')"
if [ "$(printf '%s' "$HUMAN_IN_WINDOW" | classify)" = DENY ] \
   && printf '%s' "$HUMAN_IN_WINDOW" | grep -qF 'It records a decision that the person makes, so the person runs it' \
   && ! printf '%s' "$HUMAN_IN_WINDOW" | grep -qF '/zensu:'; then
  check "B61f a person's decision stays denied inside the /zensu:change window with the unchanged person-only reason" PASS
else
  check "B61f person-only decision inside the /zensu:change window (got '$(printf '%s' "$HUMAN_IN_WINDOW" | cut -c1-200)')" FAIL
fi
tdd_set_flag gate-test workflowActive false >/dev/null 2>&1

# B9 env escape; B10 default-on; B11 explicit false
OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_MCP_GATE=off bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B9 mutation + ZENSU_MCP_GATE=off -> ALLOW" PASS || check "B9 env escape (got '$OUT')" FAIL
OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_OFF" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "DENY" ] && check "B10 mutation, gate default-on (mcpGate absent) -> DENY" PASS || check "B10 default-on (got '$OUT')" FAIL
OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_FALSE" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B11 mutation, mcpGate:false -> ALLOW" PASS || check "B11 explicit false (got '$OUT')" FAIL

# B19 deny-reason content (state-mutating wording + skill routing + mapped tool name; not "currently enabled")
REASON_OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$REASON_OUT" | grep -qiF 'state-mutating' \
   && printf '%s' "$REASON_OUT" | grep -qF 'Run the matching skill — /zensu:security-review (classification/review), /zensu:change (one requested change) — in the interactive main thread.' \
   && ! printf '%s' "$REASON_OUT" | grep -qF '/zensu:bootstrap' \
   && ! printf '%s' "$REASON_OUT" | grep -qF '/zensu:implement' \
   && printf '%s' "$REASON_OUT" | grep -qF 'set_security_classification' \
   && ! printf '%s' "$REASON_OUT" | grep -qiF 'currently enabled'; then
  check "B19 deny reason: state-mutating wording + the routes of the blocked tool and no other skill + mapped tool" PASS
else
  check "B19 deny reason content" FAIL
fi
SUB_REASON_OUT="$(payload 'zensu security classify f1' general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$SUB_REASON_OUT" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$SUB_REASON_OUT" | grep -qF 'set_security_classification' \
   && printf '%s' "$SUB_REASON_OUT" | grep -qF 'reserved for the interactive main thread' \
   && printf '%s' "$SUB_REASON_OUT" | grep -qF 'Report the operation you need to the main thread' \
   && printf '%s' "$SUB_REASON_OUT" | grep -qF 'which runs it through the matching skill — /zensu:security-review (classification/review), /zensu:change (one requested change).' \
   && ! printf '%s' "$SUB_REASON_OUT" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$SUB_REASON_OUT" | grep -qF 'prefix the command with' \
   && ! printf '%s' "$SUB_REASON_OUT" | grep -qF 'gate escape' \
   && ! printf '%s' "$SUB_REASON_OUT" | grep -qF 'one-off'; then
  check "B19b subagent deny reason: reports the operation to the main thread and names no escape" PASS
else
  check "B19b subagent deny reason content" FAIL
fi

# B20 fail-open: empty + non-JSON + non-zensu command -> ALLOW
OUT="$(printf '' | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
OUT2="$(printf '%s' 'not json at all' | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
OUT3="$(payload 'git status' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
if [ "$OUT" = "ALLOW" ] && [ "$OUT2" = "ALLOW" ] && [ "$OUT3" = "ALLOW" ]; then
  check "B20 fail-open: empty + non-JSON + non-zensu -> ALLOW" PASS
else
  check "B20 fail-open (empty='$OUT' nonjson='$OUT2' nonzensu='$OUT3')" FAIL
fi

# B22 Session Control authorization is single-session. An ambient legacy
# CLAUDE_SESSION_ID must never donate another session's workflow grant to the
# current hook payload; the exact current payload session remains authorized.
# A missing payload session is denied: hook subprocesses do not inherit the
# SessionStart export block, so ambient ZENSU_SESSION_KEY is never authority.
source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" skill-sess
tdd_workflow_begin skill-sess "set_security_classification" "$(( $(date +%s) + 3600 ))" 2>/dev/null
OUT="$(payload 'zensu security classify f1' '' other-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" CLAUDE_SESSION_ID="skill-sess" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "DENY" ] && check "B22a foreign CLAUDE_SESSION_ID workflow cannot authorize current payload -> DENY" PASS || check "B22a cross-session isolation (got '$OUT')" FAIL
OUT="$(payload 'zensu security classify f1' '' skill-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" CLAUDE_SESSION_ID="foreign-ambient" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B22b exact current payload workflow remains authorized -> ALLOW" PASS || check "B22b exact-current authorization (got '$OUT')" FAIL
SKILL_SESSION_KEY="$(node "$PLUGIN_DIR/hooks/lib/session-control-core-v1.js" session-key skill-sess)"
PAYLOAD_NO_SESSION="$(node -e 'process.stdout.write(JSON.stringify({hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"zensu security classify f1"},cwd:"/tmp"}))')"
OUT="$(printf '%s' "$PAYLOAD_NO_SESSION" | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" CLAUDE_SESSION_ID="foreign-ambient" ZENSU_SESSION_KEY="$SKILL_SESSION_KEY" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "DENY" ] && check "B22c omitted payload session cannot use ambient exported key -> DENY" PASS || check "B22c missing-payload authorization (got '$OUT')" FAIL

# B23 representative mutations across nouns -> DENY (freelance)
M_FAIL=0
for c in \
  "zensu features create --product p --component c --title T" \
  "zensu roadmap create --product p --title R" \
  "zensu link test f1 --test-type unit --file a" \
  "zensu ghost apply s1" \
  "zensu wiki create --product p --title T --content X" \
  "zensu tiers set-feature f1 --tiers []"; do
  O="$(payload "$c" '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
  [ "$O" = "DENY" ] || { M_FAIL=$((M_FAIL+1)); echo "      '$c' -> $O (expected DENY)"; }
done
[ "$M_FAIL" -eq 0 ] && check "B23 representative mutations freelance -> DENY" PASS || check "B23 mutation coverage ($M_FAIL)" FAIL

# B24 representative reads + telemetry -> ALLOW (freelance)
R_FAIL=0
for c in \
  "zensu features list --product p" \
  "zensu roadmap get r1" \
  "zensu security posture p" \
  "zensu journeys health --product p j1" \
  "zensu ghost candidates s1" \
  "zensu pulse summary s1" \
  "zensu knowledge search --query x"; do
  O="$(payload "$c" '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
  [ "$O" = "ALLOW" ] || { R_FAIL=$((R_FAIL+1)); echo "      '$c' -> $O (expected ALLOW)"; }
done
[ "$R_FAIL" -eq 0 ] && check "B24 representative reads + telemetry -> ALLOW" PASS || check "B24 read coverage ($R_FAIL)" FAIL

# B28 parser hardening — disguised invocations must still gate (false-negative direction)
run "B28a wrapper command + mutation"        "command zensu security classify f1"                         '' DENY
run "B28b wrapper env + mutation"            "env zensu security classify f1"                             '' DENY
run "B28c wrapper sudo + mutation"           "sudo zensu security classify f1"                            '' DENY
run "B28d double-quoted zensu + mutation"    "\"zensu\" security classify f1"                             '' DENY
run "B28e backslash zensu + mutation"        "\\zensu security classify f1"                               '' DENY
run "B28f cmd-substitution mutation"         "zensu features get \$(zensu security classify f1)"          '' DENY
run "B28g assignment-substitution mutation"  "x=\$(zensu security classify f1 --foo bar)"                 '' DENY

run "B38a timeout wrapper + mutation"                 "timeout 60 zensu security classify f1"                  '' DENY
run "B38b subagent timeout wrapper + mutation"        "timeout 60 zensu security classify f1"                  general-purpose DENY
run "B38c subagent nice -n + mutation"                "nice -n 5 zensu security classify f1"                   general-purpose DENY
run "B38d subagent env -i + mutation"                 "env -i zensu security classify f1"                      general-purpose DENY
run "B38e subagent xargs + mutation"                  "printf 'f1\\n' | xargs -n1 zensu security classify"     general-purpose DENY
run "B38f subagent loop body + mutation"              "for id in f1; do zensu security classify \"\$id\"; done" general-purpose DENY
run "B38g subagent bash -c body + mutation"           "bash -c \"zensu security classify f1\""                 general-purpose DENY
run "B38h subagent eval body + mutation"              "eval \"zensu security classify f1\""                    general-purpose DENY
run "B38i subagent wrapped read"                      "timeout 60 zensu features get f1"                       general-purpose ALLOW
run "B38j search text that names a mutation"          "grep -rn \"zensu security classify\" skills"            general-purpose ALLOW
run "B38l inline off reaches a wrapped main-thread mutation" "ZENSU_MCP_GATE=off timeout 60 zensu security classify f1" '' ALLOW
run "B38m substitution inside a parameter expansion"   "FEATURE_ID=\${FEATURE_ID:-\$(zensu features create --product p --title T)}" '' DENY
run "B38n subagent substitution inside a parameter expansion" "FEATURE_ID=\${FEATURE_ID:-\$(zensu features create --product p --title T)}" general-purpose DENY
run "B38o subagent remote command string"              "ssh deploy@host \"cd /srv/app && zensu security classify f1\"" general-purpose DENY
run "B38p subagent container shell string"             "docker compose exec api sh -c \"cd /app && zensu security classify f1\"" general-purpose DENY

FALLBACK_BASE="$(mktemp -d -t bashgate-fallback-XXXXXX)"
FALLBACK_ROOT="$FALLBACK_BASE/plugin"
mkdir -p "$FALLBACK_ROOT" "$FALLBACK_BASE/project"
for part in hooks agents skills docs templates scripts .claude-plugin; do
  [ -e "$PLUGIN_DIR/$part" ] && cp -R "$PLUGIN_DIR/$part" "$FALLBACK_ROOT/$part"
done
rm -f "$FALLBACK_ROOT/hooks/lib/subagent-shell-guard-v1.js"
FALLBACK_OUT="$(
  export CLAUDE_PROJECT_DIR="$FALLBACK_BASE/project"
  ZENSU_TEST_PLUGIN_DATA="$FALLBACK_BASE/plugin-data" source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" fallback-gate "$FALLBACK_ROOT" || exit 1
  printf 'BOUND\n'
  for cmd in 'zensu security classify f1' 'zensu features get f1' 'timeout 60 zensu security classify f1' 'zensu --api-url=http://localhost:8090 security classify f1' 'ZENSU.EXE security classify f1' 'zen""su security classify f1' 'ENV ZENSU security classify f1' 'z\ensu security classify f1' "zen\\
su security classify f1" "zen${LONG_S}u security classify f1"; do
    payload "$cmd" '' fallback-gate | env CLAUDE_PLUGIN_ROOT="$FALLBACK_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$FALLBACK_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null | tr -d '\n'
    printf '\n<<%s>>\n' "$(printf '%s' "$cmd" | tr '\n' ' ')"
  done
)"
FALLBACK_BOUND="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '1p')"
FALLBACK_DENY="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '2p')"
FALLBACK_READ="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '4p')"
FALLBACK_WRAPPED="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '6p')"
FALLBACK_ONE_WORD="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '8p')"
FALLBACK_EXE="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '10p')"
FALLBACK_QUOTED="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '12p')"
FALLBACK_ENV="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '14p')"
FALLBACK_BACKSLASH="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '16p')"
FALLBACK_CONTINUED="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '18p')"
FALLBACK_LONG_S="$(printf '%s\n' "$FALLBACK_OUT" | sed -n '20p')"
if [ "$FALLBACK_BOUND" = "BOUND" ] && [ ! -e "$FALLBACK_ROOT/hooks/lib/subagent-shell-guard-v1.js" ] \
   && printf '%s' "$FALLBACK_DENY" | grep -qF "maps to 'set_security_classification'"; then
  check "B39a without the shell-model module the token scan still gates a mutation" PASS
else
  check "B39a module-less fallback mutation (bound='$FALLBACK_BOUND' got '$FALLBACK_DENY')" FAIL
fi
[ "$FALLBACK_BOUND" = "BOUND" ] && [ -z "$FALLBACK_READ" ] && check "B39b the module-less copy is bound, so a read passes" PASS \
  || check "B39b module-less read (bound='$FALLBACK_BOUND' got '$FALLBACK_READ')" FAIL
[ "$FALLBACK_BOUND" = "BOUND" ] && [ -z "$FALLBACK_WRAPPED" ] && check "B39c the token scan alone does not see a wrapped mutation, so the module was absent" PASS \
  || check "B39c module-less wrapped mutation (bound='$FALLBACK_BOUND' got '$FALLBACK_WRAPPED')" FAIL
if [ "$FALLBACK_BOUND" = "BOUND" ] && printf '%s' "$FALLBACK_ONE_WORD" | grep -qF "maps to 'set_security_classification'"; then
  check "B39d without the shell-model module a one-word localhost --api-url= is not relaxed" PASS
else
  check "B39d module-less one-word localhost (bound='$FALLBACK_BOUND' got '$FALLBACK_ONE_WORD')" FAIL
fi
if [ "$FALLBACK_BOUND" = "BOUND" ] && printf '%s' "$FALLBACK_EXE" | grep -qF "maps to 'set_security_classification'" \
   && printf '%s' "$FALLBACK_QUOTED" | grep -qF "maps to 'set_security_classification'"; then
  check "B39e without the shell-model module the token scan still reads an uppercase .EXE name and quotes inside the name" PASS
else
  check "B39e module-less name spellings (bound='$FALLBACK_BOUND' exe='$FALLBACK_EXE' quoted='$FALLBACK_QUOTED')" FAIL
fi
if [ "$FALLBACK_BOUND" = "BOUND" ] && printf '%s' "$FALLBACK_ENV" | grep -qF "maps to 'set_security_classification'" \
   && printf '%s' "$FALLBACK_BACKSLASH" | grep -qF "maps to 'set_security_classification'" \
   && printf '%s' "$FALLBACK_CONTINUED" | grep -qF "maps to 'set_security_classification'" \
   && printf '%s' "$FALLBACK_LONG_S" | grep -qF "maps to 'set_security_classification'"; then
  check "B39f without the shell-model module the token scan reads an uppercase env, a backslash, a line continuation and a long s inside the name" PASS
else
  check "B39f module-less name reading (bound='$FALLBACK_BOUND' env='$FALLBACK_ENV' backslash='$FALLBACK_BACKSLASH' continued='$FALLBACK_CONTINUED' long_s='$FALLBACK_LONG_S')" FAIL
fi
PARSER_SENTINEL="$FALLBACK_BASE/parser-loaded"
node -e 'require("fs").writeFileSync(process.argv[1], "require(\"fs\").writeFileSync(" + JSON.stringify(process.argv[2]) + ", \"loaded\");\nmodule.exports = { commandInvocations: () => [] };\n")' \
  "$FALLBACK_ROOT/hooks/lib/subagent-shell-guard-v1.js" "$PARSER_SENTINEL"
FALLBACK_OVERSIZED="$(CLAUDE_PLUGIN_ROOT="$FALLBACK_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$FALLBACK_ROOT/hooks/pre-bash-zensu-gate.sh" < "$SIZED_OVER" 2>/dev/null)"
PARSER_LOADED_OVERSIZED=no
[ -e "$PARSER_SENTINEL" ] && PARSER_LOADED_OVERSIZED=yes
payload 'zensu features get f1' '' parser-probe | env CLAUDE_PLUGIN_ROOT="$FALLBACK_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$FALLBACK_ROOT/hooks/pre-bash-zensu-gate.sh" >/dev/null 2>&1
PARSER_LOADED_SMALL=no
[ -e "$PARSER_SENTINEL" ] && PARSER_LOADED_SMALL=yes
if size_denied "$FALLBACK_OVERSIZED" "$((LIMIT + 1))" && [ "$PARSER_LOADED_OVERSIZED" = no ] && [ "$PARSER_LOADED_SMALL" = yes ]; then
  check "B48d the size is compared before the parser runs: an oversized payload never loads the shell-model module, an ordinary one does" PASS
else
  check "B48d size check before the parser (oversized loaded=$PARSER_LOADED_OVERSIZED small loaded=$PARSER_LOADED_SMALL got '$(printf '%s' "$FALLBACK_OVERSIZED" | cut -c1-120)')" FAIL
fi
node -e 'require("fs").writeFileSync(process.argv[1], "module.exports = { commandInvocations: () => [{ name: \"zensu\", environment: new Proxy({}, { get() { throw new Error(\"unreadable\"); } }), words: [\"security\", \"classify\", \"f1\"] }] };\n")' \
  "$FALLBACK_ROOT/hooks/lib/subagent-shell-guard-v1.js"
CRASH_OUT="$(
  export CLAUDE_PROJECT_DIR="$FALLBACK_BASE/project"
  ZENSU_TEST_PLUGIN_DATA="$FALLBACK_BASE/plugin-data" source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" crash-gate "$FALLBACK_ROOT" || exit 1
  payload 'zensu security classify f1' '' crash-gate | env CLAUDE_PLUGIN_ROOT="$FALLBACK_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$FALLBACK_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null
)"
if [ "$(printf '%s' "$CRASH_OUT" | classify)" = "DENY" ] && printf '%s' "$CRASH_OUT" | grep -qF 'could not read it'; then
  check "B39g a parser that fails denies the command that names zensu instead of letting it through" PASS
else
  check "B39g failing parser (got '$(printf '%s' "$CRASH_OUT" | cut -c1-160)')" FAIL
fi
rm -rf "$FALLBACK_BASE"

# B30 --api-url <value> must not be misread as the subcommand
run "B30 --api-url value + mutation"          "zensu --api-url https://h security classify f1"             '' DENY

# B31 compound where the mutation is not the first invocation
run "B31 reads then mutation (3rd invoc.)"    "zensu features get f1 && zensu features list --product p && zensu link test f1 --test-type unit --file a" '' DENY

# B32 stale-flag guard — after workflow-end / --tdd-reset, the same in-scope mutation DENIES again (ports the deleted MCP test's C19/C20)
SDR="$(mktemp -d -t bashgate-end-XXXXXX)"
CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" STATE_DIR="$SDR" bash -c '
  source "$CLAUDE_PLUGIN_ROOT/hooks/lib/zensu-session.sh"
  source "$CLAUDE_PLUGIN_ROOT/hooks/lib/zensu-tdd-phase.sh"
  sid="$(zensu_resolve_session_id gate-test)"
  tdd_workflow_begin "$sid" "set_security_classification" "$(( $(date +%s) + 3600 ))"
  tdd_set_flag "$sid" workflowActive false
' 2>/dev/null
run "B32 mutation after workflow-end -> DENY" "zensu security classify f1"                                '' DENY "$SDR"
rm -rf "$SDR"

SDX="$(mktemp -d -t bashgate-rst-XXXXXX)"
CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" STATE_DIR="$SDX" bash -c '
  source "$CLAUDE_PLUGIN_ROOT/hooks/lib/zensu-session.sh"
  source "$CLAUDE_PLUGIN_ROOT/hooks/lib/zensu-tdd-phase.sh"
  sid="$(zensu_resolve_session_id gate-test)"
  tdd_workflow_begin "$sid" "set_security_classification" "$(( $(date +%s) + 3600 ))"
  tdd_clear_session "$sid"
' 2>/dev/null
run "B32b mutation after --tdd-reset -> DENY" "zensu security classify f1"                                '' DENY "$SDX"
rm -rf "$SDX"

# B33–B36 gate-narrowing: reads/--help, inline ZENSU_MCP_GATE=off, localhost-skip
run "B33 mutation + --help (a read) -> ALLOW"      "zensu security classify f1 --help"                          '' ALLOW
run "B33b mutation + -h (a read) -> ALLOW"         "zensu features create -h"                                   '' ALLOW
run "B34 inline ZENSU_MCP_GATE=off -> ALLOW"       "ZENSU_MCP_GATE=off zensu security classify f1"              '' ALLOW
run "B34b inline gate value not 'off' -> DENY"     "ZENSU_MCP_GATE=on zensu security classify f1"               '' DENY
run "B34c subagent inline ZENSU_MCP_GATE=off -> DENY" "ZENSU_MCP_GATE=off zensu security classify f1"           general-purpose DENY
run "B34d subagent inline off keeps reads"         "ZENSU_MCP_GATE=off zensu features get f1"                   general-purpose ALLOW
run "B35 --api-url localhost -> ALLOW"             "zensu --api-url http://localhost:8090 security classify f1" '' ALLOW
run "B35b inline ZENSU_API_URL 127.0.0.1 -> ALLOW" "ZENSU_API_URL=http://127.0.0.1:8090 zensu security classify f1" '' ALLOW
run "B35c --api-url prod still -> DENY"            "zensu --api-url https://api.zensu.dev security classify f1" '' DENY
run "B35d --api-url=localhost one word -> ALLOW"   "zensu --api-url=http://localhost:8090 security classify f1" '' ALLOW
run "B35e --api-url=\"localhost\" quoted value -> ALLOW" "zensu --api-url=\"http://localhost:8090\" security classify f1" '' ALLOW
run "B35e2 quoted one-word flag localhost -> ALLOW" "zensu '--api-url=http://localhost:8090' security classify f1" '' ALLOW
run "B35f --api-url=prod one word -> DENY"         "zensu --api-url=https://api.zensu.dev security classify f1" '' DENY
run "B35g --api-url= localhost, then prod -> DENY" "zensu --api-url=http://localhost:8090 --api-url=https://api.zensu.dev security classify f1" '' DENY
run "B35g2 --api-url= prod, then localhost -> DENY" "zensu --api-url=https://api.zensu.dev --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35h two-word prod beside one-word localhost -> DENY" "zensu --api-url https://api.zensu.dev --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35i --api-url=localhost after -- -> DENY"    "zensu security classify f1 -- --api-url=http://localhost:8090" '' DENY
run "B35j --api-url=localhost after an expansion -> DENY" 'zensu security classify f1 $FLAGS --api-url=http://localhost:8090' '' DENY
run "B35k --api-url localhost after an expansion -> DENY" 'zensu security classify f1 $FLAGS --api-url http://localhost:8090' '' DENY
run "B35e3 quoted one-word flag after the noun -> ALLOW" "zensu security classify f1 '--api-url=http://localhost:8090'" '' ALLOW
run "B35e4 quoted one-word value without a port -> ALLOW" "zensu --api-url=\"http://localhost\" security classify f1" '' ALLOW
run "B35e5 quoted schemeless one-word value -> ALLOW" "zensu security classify f1 --api-url=\"localhost:8090\"" '' ALLOW
run "B35g3 two local one-word values -> ALLOW" "zensu --api-url=http://localhost:8090 --api-url=http://127.0.0.1:8090 security classify f1" '' ALLOW
run "B35u one-word localhost over an inline remote ZENSU_API_URL -> ALLOW" "ZENSU_API_URL=https://api.zensu.dev zensu --api-url=http://localhost:8090 security classify f1" '' ALLOW
run "B35v one-word localhost beside a quoted title -> ALLOW" "zensu --api-url=http://localhost:8090 features create --product p1 --title \"My Feature\"" '' ALLOW
run "B35l --api-url=localhost, a -- taken as a flag value, then prod -> DENY" "zensu --api-url=http://localhost:8090 features create --title -- --api-url=https://api.zensu.dev" '' DENY
run "B35m --api-url=localhost as the value of --title -> DENY" "zensu features create --product p1 --title --api-url=http://localhost:8090" '' DENY
run "B35n --api-url=localhost, then an expansion -> DENY" 'zensu --api-url=http://localhost:8090 security classify f1 $EXTRA' '' DENY
run "B35o --api-url= with userinfo before a remote host -> DENY" "zensu --api-url=http://localhost:8090@api.zensu.dev security classify f1" '' DENY
run "B35p --api-url= brace word past the expansion cap -> DENY" "zensu security classify f1 --api-url={,}{,}{,}{,}{,}{,}{,}{,}{,}{http://localhost:8090,https://api.zensu.dev}" '' DENY
run "B35q --api-url=localhost under xargs with prod on stdin -> DENY" "echo --api-url=https://api.zensu.dev | xargs zensu --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35r --api-url=localhost in a quoted title of an ssh string -> DENY" "ssh deploy@host \"cd /srv/app && zensu features create --product p --title 'retry --api-url=http://localhost:8090'\"" '' DENY
run "B35s --api-url=localhost, then a quoted two-word prod flag in an ssh string -> DENY" "ssh deploy@host \"cd /srv/app && zensu --api-url=http://localhost:8090 security classify f1 '--api-url' https://api.zensu.dev\"" '' DENY
run "B35t --api-url=localhost beside a glob -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 *" '' DENY
run "B35i2 --api-url=localhost after -- and a positional word -> DENY" "zensu security classify f1 -- extra --api-url=http://localhost:8090" '' DENY
run "B35d2 --api-url=0.0.0.0 one word -> ALLOW" "zensu --api-url=http://0.0.0.0:8090 security classify f1" '' ALLOW
run "B35d3 --api-url=localhost with a path -> ALLOW" "zensu --api-url=http://localhost:8090/api/v1 security classify f1" '' ALLOW
run "B35f2 --api-url= remote host with a localhost path -> DENY" "zensu --api-url=https://api.zensu.dev/localhost security classify f1" '' DENY
run "B35w --api-url=localhost in a call whose noun is built at run time -> DENY" 'zensu $A security classify f1 --api-url=http://localhost:8090 $B' '' DENY
run "B35w2 --api-url=localhost after a run-time word that can take it as a value -> DENY" 'zensu $A security classify f1 $B --api-url=http://localhost:8090' '' DENY
run "B35w3 --api-url=localhost through a function that forwards to a remote flag -> DENY" 'zensu() ( command zensu "$@" --api-url=https://api.zensu.dev ); zensu --api-url=http://localhost:8090 security classify f1' '' DENY
SSH_TITLE="ssh deploy@host \"cd /srv/app && zensu features create --product p --title 'retry --api-url=http://localhost:8090'\""
run "B35x ssh title fragment beside a shell-read heredoc call -> DENY" "bash <<EOF
echo \"\$(zensu features get f1)\"
EOF
$SSH_TITLE" '' DENY
run "B35x2 ssh title fragment beside a backslash-escaped call name -> DENY" "$SSH_TITLE; z\\ensu features get f1" '' DENY
run "B35x3 ssh title fragment beside a quoted call name -> DENY" "$SSH_TITLE; zen''su features list --product p" '' DENY
run "B35x4 ssh title fragment beside an uppercase call name -> DENY" "$SSH_TITLE; ZENSU features list --product p" '' DENY
run "B35x5 ssh title fragment beside a call name split by a line continuation -> DENY" "$SSH_TITLE; zen\\
su features list --product p" '' DENY
CR="$(printf '\r')"
run "B35x5b ssh title fragment beside a call name split by a CRLF line continuation -> DENY" "$SSH_TITLE; zen\\$CR
su features list --product p" '' DENY
run "B35x8 ssh title fragment beside a backtick call in a shell-read heredoc -> DENY" "bash <<EOF
echo \`zensu features get f1\`
EOF
$SSH_TITLE" '' DENY
run "B35t2 --api-url=localhost beside a ? glob -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 ?" '' DENY
run "B35t3 --api-url=localhost beside a bracket glob -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 [a]" '' DENY
run "B35q2 --api-url=localhost under an uppercase XARGS with prod on stdin -> DENY" "echo --api-url=https://api.zensu.dev | XARGS zensu --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35x9 --api-url=localhost under an uppercase WATCH with an escaped prod flag -> DENY" "WATCH -n 60 zensu --api-url=http://localhost:8090 security classify f1 \"\\\\--api-url=https://api.zensu.dev\"" '' DENY
run "B35x10 an uppercase call the walker finds cannot offset a local call only the token scan sees inside an ssh string -> DENY" "ZENSU --api-url=http://localhost:8090 security classify f1; ssh h \"cd /x && zensu --api-url=http://localhost:8090 security classify f1\"" '' DENY
run "B35x11 a line that ends in an escaped backslash cannot offset a local call only the token scan sees inside an ssh string -> DENY" "x\\\\
zensu features get f1; ssh h \"cd /x && zensu --api-url=http://localhost:8090 security classify f1\"" '' DENY
run "B35q3 --api-url=localhost under an xargs spelled with a long s with prod on stdin -> DENY" "echo --api-url=https://api.zensu.dev | xarg${LONG_S} zensu --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35x6 --api-url=localhost under a quoted xargs with prod on stdin -> DENY" "echo --api-url=https://api.zensu.dev | xa''rgs zensu --api-url=http://localhost:8090 security classify f1" '' DENY
run "B35x7 --api-url=localhost under watch, which re-parses an escaped prod flag -> DENY" "watch -n 60 zensu --api-url=http://localhost:8090 security classify f1 \"\\\\--api-url=https://api.zensu.dev\"" '' DENY
run "B35y --api-url=localhost, then a prod flag behind a brace sequence -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 --api-ur{l..l}=https://api.zensu.dev" '' DENY
run "B35y2 --api-url=localhost, then a prod flag behind a capped brace word -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 {-,-}{,}{,}{,}{,}{,}{,}{,}{,}{,}-api-url=https://api.zensu.dev" '' DENY
run "B35y3 --api-url=localhost, then a backslash-escaped prod flag -> DENY" "zensu --api-url=http://localhost:8090 security classify f1 \\--api-url=https://api.zensu.dev" '' DENY
run "B35z --api-url=localhost inside quotes the CLI receives -> DENY" "zensu features create --product p --title t \"'--api-url=http://localhost:8090'\"" '' DENY
run "B35v2 two chained one-word localhost calls -> ALLOW" "zensu --api-url=http://localhost:8090 security classify f1 && zensu --api-url=http://localhost:8090 features create --product p1 --title 'My Feature'" '' ALLOW
run "B35v3 one-word localhost inside bash -c -> ALLOW" "bash -c 'zensu --api-url=http://localhost:8090 security classify f1'" '' ALLOW
envrun() {
  local label="$1" cmd="$2" url="$3" exp="$4" tool="${5:-Bash}"
  local out
  out="$(payload "$cmd" '' gate-test "$tool" | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL="$url" bash "$HOOK" 2>/dev/null | classify)"
  [ "$out" = "$exp" ] && check "$label -> $exp" PASS || check "$label (got '$out' want '$exp')" FAIL
}
run "B53a --api-url localhost, then --api-url prod -> DENY" "zensu --api-url http://localhost:8090 --api-url https://api.zensu.dev security classify f1" '' DENY
run "B53e two local two-word values -> ALLOW" "zensu --api-url http://localhost:8090 --api-url http://127.0.0.1:8090 security classify f1" '' ALLOW
run "B54a --api-url localhost beside a quoted title naming --api-url -> ALLOW" 'zensu --api-url http://localhost:8090 features create --product p1 --title "Fix --api-url parsing"' '' ALLOW
run "B54i --api-url localhost with a run-time path part -> ALLOW" 'zensu --api-url "http://localhost:8090/$PREFIX" features create --product p1 --title t' '' ALLOW
envrun "B54k a remote ZENSU_API_URL assigned in an earlier command over the hook's localhost one" "ZENSU_API_URL=https://api.zensu.dev; zensu security classify f1" http://localhost:8090 DENY
envrun "B54k2 a remote ZENSU_API_URL assigned across a line continuation over the hook's localhost one" "ZENSU_API\\
_URL=https://api.zensu.dev; zensu security classify f1" http://localhost:8090 DENY
envrun "B54p the hook's localhost ZENSU_API_URL in a command that never names it" "zensu features create --product p1 --title t" http://localhost:8090 ALLOW
run "B55a uppercase CLI name" "ZENSU security classify f1" '' DENY
run "B55b capitalized CLI name" "Zensu features create --product p1 --title t" '' DENY
run "B55c mixed-case CLI name behind an absolute path" "/opt/homebrew/bin/zEnSu security classify f1" '' DENY
run "B55d uppercase CLI name with an uppercase .EXE suffix" "ZENSU.EXE security classify f1" '' DENY
run "B55e backslash inside the CLI name" 'z\ensu security classify f1' '' DENY
run "B55f empty quotes inside the CLI name" 'zen""su security classify f1' '' DENY
run "B55g line continuation inside the CLI name" "zen\\
su security classify f1" '' DENY
run "B55h uppercase CLI name behind a leading backslash and inner quotes" "\\ZEN''SU security classify f1" '' DENY
run "B55i uppercase CLI name behind timeout" "timeout 5 ZENSU security classify f1" '' DENY
run "B55j uppercase CLI name behind an uppercase env" "ENV ZENSU security classify f1" '' DENY
run "B55k uppercase CLI name inside bash -c" "bash -c 'ZENSU security classify f1'" '' DENY
run "B55l uppercase CLI name after && inside an ssh string" "ssh deploy@host \"cd /srv && ZENSU security classify f1\"" '' DENY
run "B55m uppercase CLI name from a subagent" "ZENSU security classify f1" general-purpose DENY
run "B55n uppercase CLI read" "ZENSU features get f1" '' ALLOW
run "B55o uppercase CLI name with a localhost two-word --api-url" "ZENSU --api-url http://localhost:8090 security classify f1" '' ALLOW
run "B55p uppercase CLI name with a localhost one-word --api-url" "ZENSU --api-url=http://localhost:8090 security classify f1" '' ALLOW
run "B55q uppercase CLI name with --help" "ZENSU security classify f1 --help" '' ALLOW
run "B55r uppercase noun and verb, which the CLI rejects" "ZENSU SECURITY CLASSIFY f1" '' ALLOW
run "B55s uppercase words that are no CLI call" "echo ZENSU security classify f1 && git commit -m \"Zensu security classify\" && cat ./ZENSU" '' ALLOW
run "B55t inline gate escape in front of an uppercase CLI name" "ZENSU_MCP_GATE=off ZENSU security classify f1" '' ALLOW
run "B55u a capitalized product name after a separator inside a quoted message is read like the lowercase name" "git commit -m \"x; Zensu features create y\"" '' DENY
run "B55v a line that ends in an escaped backslash does not join the quoted CLI name on the next line" "x\\\\
zen\"\"su security classify f1" '' DENY
run "B55v2 a comment that ends in a backslash does not hide the quoted CLI name on the next line" "true # step 1\\
zen''su security classify f1" '' DENY
run "B55v3 a comment that ends in a backslash does not hide a CLI name split by a line continuation" "grep -rn TODO . # review\\
zen\\
su security classify f1" '' DENY
run "B55w an empty ANSI-C string inside the CLI name" "zen\$''su security classify f1" '' DENY
run "B55w2 an ANSI-C string that spells part of an uppercase CLI name" "ZEN\$'S'U features create --product p --title t" '' DENY
run "B55w3 an empty locale string inside the CLI name" 'zen$""su security classify f1' '' DENY
run "B55w4 an empty ANSI-C string inside the CLI name after && inside an ssh string" "ssh h \"cd /x && zen\$''su security classify f1\"" '' DENY
run "B55x a line continuation inside the CLI name after && inside an ssh string" "ssh deploy@host \"cd /srv && zen\\
su security classify f1\"" '' DENY
run "B55y an uppercase env wrapper after && inside an ssh string" "ssh h \"cd /x && ENV ZENSU security classify f1\"" '' DENY
run "B55y2 a backslash inside the CLI name after && inside an ssh string" "ssh h \"cd /x && z\\ensu security classify f1\"" '' DENY
run "B55z a long s inside the CLI name, which a case-insensitive file system folds to s" "zen${LONG_S}u security classify f1" '' DENY

# B36 localhost / prod via the hook's own ZENSU_API_URL process env
OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL=http://localhost:8090 bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B36 process-env ZENSU_API_URL=localhost -> ALLOW" PASS || check "B36 process-env localhost (got '$OUT')" FAIL
OUT="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL=https://api.zensu.dev bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "DENY" ] && check "B36b process-env ZENSU_API_URL=prod -> DENY" PASS || check "B36b process-env prod (got '$OUT')" FAIL

# B37 deny reason names the localhost route and no gate escape
REASON_N="$(payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$REASON_N" | grep -qiF 'localhost' \
   && printf '%s' "$REASON_N" | grep -qF 'ZENSU_API_URL to a literal localhost URL' \
   && ! printf '%s' "$REASON_N" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$REASON_N" | grep -qF 'one-off'; then
  check "B37 the main-thread deny reason names the localhost route and no gate escape" PASS
else
  check "B37 main-thread deny reason wording (got '$(printf '%s' "$REASON_N" | cut -c1-400)')" FAIL
fi
REASON_S="$(payload 'ZENSU_MCP_GATE=off zensu security classify f1' general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$REASON_S" | grep -qF "a subagent never borrows the main thread's skill window. Do not retry this command, with or without a prefix." \
   && ! printf '%s' "$REASON_S" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$REASON_S" | grep -qF 'gate escape' \
   && ! printf '%s' "$REASON_S" | grep -qF 'ZENSU_API_URL' \
   && ! printf '%s' "$REASON_N" | grep -qF 'a subagent never borrows'; then
  check "B37b a subagent's prefixed call is denied with a reason that forbids the retry and names neither an escape nor the localhost route, and the main-thread reason is not the subagent's" PASS
else
  check "B37b subagent deny reason (got '$(printf '%s' "$REASON_S" | cut -c1-400)')" FAIL
fi
REASON_TEXT_ONLY="$(payload 'git commit -m "x; Zensu features create y"' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$REASON_TEXT_ONLY" | grep -qF 'pass that text through a file instead (git commit -F <file>, gh pr create --body-file <file>)' \
   && ! printf '%s' "$REASON_N" | grep -qF 'git commit -F'; then
  check "B55u2 a call only the token scan reads from text gets the file remedy in its deny reason, and a call the shell model finds does not" PASS
else
  check "B55u2 text-only deny reason (got '$(printf '%s' "$REASON_TEXT_ONLY" | cut -c1-200)')" FAIL
fi

parser_lines() {
  node -e '
    const fs = require("fs");
    const { spawnSync } = require("child_process");
    const [hook, binder, guard, preload, backend, words] = process.argv.slice(1);
    const source = fs.readFileSync(hook, "utf8");
    const begin = source.indexOf("INVOCATIONS=");
    const open = begin < 0 ? -1 : source.indexOf("node -e \x27", begin);
    const close = open < 0 ? -1 : source.indexOf("\n\x27 2>/dev/null)", open);
    if (close < 0) { process.stdout.write("UNEXTRACTABLE"); process.exit(0); }
    const command = fs.readFileSync(0, "utf8");
    const run = spawnSync(process.execPath, (preload ? ["-r", preload] : []).concat(["-e", source.slice(open + "node -e \x27".length, close)]), {
      input: JSON.stringify({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command }, session_id: "gate-test", cwd: "/tmp" }),
      encoding: "utf8",
      timeout: 15000,
      maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, ZAPI: "", ZGUARD: guard, ZBIND: binder, ZBACKEND: backend, ZCW: words },
    });
    if (run.error || run.status !== 0) { process.stdout.write("NO-ANSWER " + (run.error ? run.error.code : run.status)); process.exit(0); }
    process.stdout.write(run.stdout);
  ' "$HOOK_BODY" "$PLUGIN_DIR/hooks/lib/claude-hook-session-v1.js" "${1:-$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js}" "${2:-}" "$PLUGIN_DIR/hooks/lib/zensu-cli-backend-v1.js" "${3:-$WORDS_LIB}"
}
TAB="$(printf '\t')"
LINES_ONE="$(printf '%s' 'zensu features get f1' | parser_lines)"
LINES_MIXED="$(printf '%s' 'zensu features get f1 && zensu features get f1 && zensu security classify f2' | parser_lines)"
if [ "$LINES_ONE" = "features${TAB}get${TAB}f1" ] && [ "$LINES_MIXED" = "features${TAB}get${TAB}f1
security${TAB}classify${TAB}f2" ]; then
  check "B49 the parser emits each distinct invocation once, although the walker and the token scan both find it" PASS
else
  check "B49 deduplicated invocation lines (one='$LINES_ONE' mixed='$LINES_MIXED')" FAIL
fi
NO_GUARD="$PROJECT/no-shell-model.js"
LINES_TOKEN="$(node -e 'process.stdout.write("zensu features get f1; x" + "\x27".repeat(600000) + "y")' | parser_lines "$NO_GUARD")"
LINES_PREFIX="$(node -e 'process.stdout.write("A=x" + "\x27".repeat(600000) + "y zensu features get f1")' | parser_lines "$NO_GUARD")"
LINES_URL="$(node -e 'process.stdout.write("zensu --api-url x" + "\x27".repeat(600000) + "y features get f1")' | parser_lines "$NO_GUARD")"
if [ "$LINES_TOKEN" = "features${TAB}get${TAB}f1" ] && [ "$LINES_PREFIX" = "features${TAB}get${TAB}f1" ] && [ "$LINES_URL" = "features${TAB}get${TAB}f1" ]; then
  check "B51 the token scan trims quotes in linear time: a 600000-quote command word, assignment value and --api-url value each finish within 15 s" PASS
else
  check "B51 linear quote trim (word='$LINES_TOKEN' prefix='$LINES_PREFIX' url='$LINES_URL')" FAIL
fi
VERB_WORDS="$PROJECT/verb-alias-words.js"
printf 'const real = require(%s);\nmodule.exports = { ...real, commandVerb: (noun, verb) => (noun === "work" && verb === "pol" ? "policy" : real.commandVerb(noun, verb)) };\n' "$(node -e 'process.stdout.write(JSON.stringify(process.argv[1]))' "$WORDS_LIB")" > "$VERB_WORDS"
LINES_POL="$(printf '%s' 'zensu work pol set p1' | parser_lines "" "" "$VERB_WORDS")"
LINES_POL_REAL="$(printf '%s' 'zensu work pol set p1' | parser_lines)"
LINES_REPOS="$(printf '%s' 'zensu work repos add r1' | parser_lines)"
if [ "$LINES_POL" = "work${TAB}policy${TAB}set" ] && [ "$LINES_POL_REAL" = "work${TAB}pol${TAB}set" ] && [ "$LINES_REPOS" = "work${TAB}repositories${TAB}add" ]; then
  check "B64j the gate hands the map a verb through the module's commandVerb, so a verb alias needs only VERB_ALIASES" PASS
else
  check "B64j verb alias normalization (planted='$LINES_POL' real='$LINES_POL_REAL' repos='$LINES_REPOS')" FAIL
fi
PARTIAL_GOT=""
for missing in commandWords commandNoun commandVerb isGroup isLeaf leafVerb readFlag helpRequested; do
  PARTIAL_WORDS="$PROJECT/partial-words-$missing.js"
  printf 'const real = { ...require(%s) };\ndelete real.%s;\nmodule.exports = real;\n' "$(node -e 'process.stdout.write(JSON.stringify(process.argv[1]))' "$WORDS_LIB")" "$missing" > "$PARTIAL_WORDS"
  LINES_PARTIAL="$(printf '%s' 'zensu work policy set p1' | parser_lines "" "" "$PARTIAL_WORDS")"
  [ "$LINES_PARTIAL" = "__unreadable__${TAB}the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded" ] || PARTIAL_GOT="$PARTIAL_GOT $missing='$LINES_PARTIAL'"
done
if [ -z "$PARTIAL_GOT" ]; then
  check "B64k a word reader without commandWords, commandNoun, commandVerb, isGroup, isLeaf, leafVerb, readFlag or helpRequested counts as not loaded, so its call is unreadable" PASS
else
  check "B64k partial word reader ($PARTIAL_GOT)" FAIL
fi
NO_WORDS="$PROJECT/no-words-module.js"
NOUN_LIST="$(node -e 'const m = require(process.argv[1]); process.stdout.write([...m.NOUNS, ...Object.keys(m.NOUN_ALIASES), ...Object.keys(m.LEAVES)].join(" "))' "$WORDS_LIB")"
NOUN_GOT=""
for noun in $NOUN_LIST; do
  LINES_NOUN="$(printf 'zensu %s x' "$noun" | parser_lines "" "" "$NO_WORDS")"
  [ "$LINES_NOUN" = "__unreadable__${TAB}the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded" ] || NOUN_GOT="$NOUN_GOT $noun='$LINES_NOUN'"
done
if [ -n "$NOUN_LIST" ] && [ -z "$NOUN_GOT" ]; then
  check "B64m without the word reader a call that names any noun, alias or top-level leaf of the module is unreadable, so the gate denies at least what it denies with the module" PASS
else
  check "B64m reader-less noun coverage (nouns='$NOUN_LIST'$NOUN_GOT)" FAIL
fi
LEAF_CHECK="$(printf '%s' 'zensu update --check' | parser_lines)"
LEAF_BARE="$(printf '%s' 'zensu update' | parser_lines)"
LEAF_FALSE="$(printf '%s' 'zensu update --check=false' | parser_lines)"
LEAF_DYNAMIC="$(printf '%s' 'zensu update --check $FLAGS' | parser_lines)"
LEAF_QUOTED="$(printf '%s' 'zensu update "--check"' | parser_lines)"
LEAF_TOKEN="$(printf '%s' 'zensu auth token' | parser_lines)"
if [ "$LEAF_CHECK" = "update${TAB}--check${TAB}" ] && [ "$LEAF_BARE" = "update${TAB}${TAB}" ] && [ "$LEAF_FALSE" = "update${TAB}${TAB}" ] \
   && printf '%s\n' "$LEAF_DYNAMIC" | grep -qxF "update${TAB}${TAB}" \
   && [ "$LEAF_QUOTED" = "update${TAB}--check${TAB}" ] && [ "$LEAF_TOKEN" = "auth${TAB}token${TAB}" ]; then
  check "B69 the gate hands the map the update leaf as its certain --check form or as the bare leaf, a word built at run time adds the bare reading, a quoted --check reads as the flag in both readings, and auth token as its noun and verb" PASS
else
  check "B69 leaf forms (check='$LEAF_CHECK' bare='$LEAF_BARE' false='$LEAF_FALSE' dynamic='$LEAF_DYNAMIC' quoted='$LEAF_QUOTED' token='$LEAF_TOKEN')" FAIL
fi
LEAF_NESTED="$(printf '%s' "zensu update '\"--check\"'" | parser_lines)"
LEAF_COMMENT="$(printf '%s' 'zensu update # --check' | parser_lines)"
LEAF_XARGS="$(printf '%s' 'printf x | xargs zensu update --check' | parser_lines)"
LEAF_WATCH="$(printf '%s' 'watch zensu update --check' | parser_lines)"
LEAF_FUNCTION="$(printf '%s' 'zensu() { command zensu "$@" --check=false; }; zensu update --check' | parser_lines)"
LEAF_DASH_VALUE="$(printf '%s' 'zensu update --check --api-url -- --check=false' | parser_lines)"
LEAF_PIPE="$(printf '%s' 'zensu update --check --json | jq .' | parser_lines)"
SSH_TOKEN="$(printf '%s' 'ssh deploy@host "cd /srv && zensu auth token"' | parser_lines)"
SSH_UPDATE="$(printf '%s' "ssh h 'cd /srv && zensu update'" | parser_lines)"
LEAF_BAD=""
[ "$LEAF_COMMENT" = "update${TAB}${TAB}" ] || LEAF_BAD="$LEAF_BAD comment='$LEAF_COMMENT'"
for leaf_pair in "nested=$LEAF_NESTED" "xargs=$LEAF_XARGS" "watch=$LEAF_WATCH" "function=$LEAF_FUNCTION" "dash-value=$LEAF_DASH_VALUE" "ssh-update=$SSH_UPDATE"; do
  printf '%s\n' "${leaf_pair#*=}" | grep -qxF "update${TAB}${TAB}" || LEAF_BAD="$LEAF_BAD ${leaf_pair%%=*}='${leaf_pair#*=}'"
done
printf '%s\n' "$SSH_TOKEN" | grep -qxF "auth${TAB}token${TAB}" || LEAF_BAD="$LEAF_BAD ssh-token='$SSH_TOKEN'"
[ "$LEAF_PIPE" = "update${TAB}--check${TAB}" ] || LEAF_BAD="$LEAF_BAD pipe='$LEAF_PIPE'"
if [ -z "$LEAF_BAD" ]; then
  check "B69b the update leaf keeps the bare reading when the words the CLI gets can differ from the literal ones (a nested quote, a comment the token scan reads, xargs, watch, a function that forwards its arguments, a -- that a flag takes), a quoted remote string reads the closing word without its quote, and a plain pipe still reads --check" PASS
else
  check "B69b leaf forms the CLI may read differently ($LEAF_BAD)" FAIL
fi
TRUST_BAD=""
while IFS='|' read -r trust_want trust_command; do
  [ -n "$trust_command" ] || continue
  TRUST_LINES="$(printf '%s' "$trust_command" | parser_lines)"
  [ "$TRUST_LINES" = "codex${TAB}${trust_want}${TAB}" ] || TRUST_BAD="$TRUST_BAD [$trust_command]='$TRUST_LINES'"
done <<'TRUST'
trust|zensu codex trust
trust --preview|zensu codex trust --preview
trust --json|zensu codex trust --json
trust --preview|zensu codex trust "--preview"
trust|zensu codex trust --preview=false
trust|zensu codex trust --preview $FLAGS
trust|printf x | xargs zensu codex trust --preview
trust --preview|zensu codex trust --preview | head -20
TRUST
LINES_READLIKE="$(printf '%s' 'zensu features create --preview' | parser_lines)"
if [ -z "$TRUST_BAD" ] && [ "$LINES_READLIKE" = "features${TAB}create${TAB}" ]; then
  check "B69c the gate hands the map codex trust with its certain read flag behind the verb, as the bare verb when the words the CLI gets can differ from the literal ones, and no other verb with a flag" PASS
else
  check "B69c codex trust forms ($TRUST_BAD other='$LINES_READLIKE')" FAIL
fi
WIN32_PRELOAD="$PROJECT/win32-platform.js"
printf '%s\n' 'Object.defineProperty(process, "platform", { value: "win32" });' > "$WIN32_PRELOAD"
LINES_W32_ESCAPED="$(printf '%s' 'zensu --api-url=http://localhost:8090 security classify f1 \--api-url=https://api.zensu.dev' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_PLAIN="$(printf '%s' 'zensu --api-url=http://localhost:8090 security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
if [ "$LINES_W32_ESCAPED" = "security${TAB}classify${TAB}f1" ] && [ -z "$LINES_W32_PLAIN" ]; then
  check "B57 on win32 a backslash keeps a one-word localhost --api-url= from relaxing, and a call without one still relaxes" PASS
else
  check "B57 win32 backslash rule (escaped='$LINES_W32_ESCAPED' plain='$LINES_W32_PLAIN')" FAIL
fi
LINES_W32_LATER="$(printf '%s' 'zensu --api-url http://localhost:8090 security classify f1 \--api-url https://api.zensu.dev' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_DASHES="$(printf '%s' 'zensu security classify f1 \-- --api-url http://localhost:8090' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_PATH="$(printf '%s' 'zensu --api-url http://localhost:8090 features create --product p1 --title "C:\tmp\x"' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
if [ "$LINES_W32_LATER" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_DASHES" = "security${TAB}classify${TAB}f1" ] && [ -z "$LINES_W32_PATH" ]; then
  check "B57b on win32 the POSIX reading sees an escaped later --api-url and an escaped --, and a quoted Windows path still relaxes" PASS
else
  check "B57b win32 POSIX reading (later='$LINES_W32_LATER' dashes='$LINES_W32_DASHES' path='$LINES_W32_PATH')" FAIL
fi
LINUX_PRELOAD="$PROJECT/linux-platform.js"
printf '%s\n' 'Object.defineProperty(process, "platform", { value: "linux" });' > "$LINUX_PRELOAD"
LINES_LINUX_UPPER="$(printf '%s' 'ZENSU security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_LOCAL="$(printf '%s' 'Zensu --api-url http://localhost:8090 security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_NOUN="$(printf '%s' 'ZENSU SECURITY CLASSIFY f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_W32_UPPER="$(printf '%s' 'ZENSU.EXE security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
if [ "$LINES_LINUX_UPPER" = "security${TAB}classify${TAB}f1" ] && [ -z "$LINES_LINUX_LOCAL" ] && [ -z "$LINES_LINUX_NOUN" ] && [ "$LINES_W32_UPPER" = "security${TAB}classify${TAB}f1" ]; then
  check "B56 the CLI name counts in any letter case on linux and with an uppercase .EXE on win32" PASS
else
  check "B56 CLI name case (linux='$LINES_LINUX_UPPER' local='$LINES_LINUX_LOCAL' noun='$LINES_LINUX_NOUN' win32='$LINES_W32_UPPER')" FAIL
fi
LINES_W32_PROGRAM="$(printf '%s' '"C:\Program Files\Zensu\zensu.exe" security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_RELATIVE="$(printf '%s' '".\zensu.exe" security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_UPPER_PATH="$(printf '%s' '"C:\tools\ZENSU.EXE" security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_SINGLE="$(printf '%s' "'C:\\Program Files\\Zensu\\zensu.exe' security classify f1" | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_DOUBLED="$(printf '%s' '"C:\\tools\\ZENSU.EXE" security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_UNQUOTED="$(printf '%s' 'C:\\tools\\zensu.exe security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_MIXED="$(printf '%s' 'C:\\Zensu\\z\ensu.exe security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
if [ "$LINES_W32_PROGRAM" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_RELATIVE" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_UPPER_PATH" = "security${TAB}classify${TAB}f1" ] \
   && [ "$LINES_W32_SINGLE" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_DOUBLED" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_UNQUOTED" = "security${TAB}classify${TAB}f1" ] \
   && [ "$LINES_W32_MIXED" = "security${TAB}classify${TAB}f1" ]; then
  check "B56b on win32 a Windows path to the CLI is read in any letter case, double-quoted, single-quoted, with doubled backslashes or with an escaped letter" PASS
else
  check "B56b win32 CLI path (program='$LINES_W32_PROGRAM' relative='$LINES_W32_RELATIVE' upper='$LINES_W32_UPPER_PATH' single='$LINES_W32_SINGLE' doubled='$LINES_W32_DOUBLED' unquoted='$LINES_W32_UNQUOTED' mixed='$LINES_W32_MIXED')" FAIL
fi
LINES_LINUX_ENV="$(printf '%s' 'ENV ZENSU security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_SHELL="$(printf '%s' "BASH -c 'ZENSU security classify f1'" | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_XARGS="$(printf '%s' 'echo --api-url=https://api.zensu.dev | XARGS zensu --api-url=http://localhost:8090 security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_ENV_LOCAL="$(printf '%s' 'ENV ZENSU --api-url=http://localhost:8090 security classify f1' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
LINES_LINUX_EVAL="$(printf '%s' 'EVAL "zensu security classify f1"' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
if [ "$LINES_LINUX_ENV" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_LINUX_SHELL" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_LINUX_XARGS" = "security${TAB}classify${TAB}f1" ] && [ -z "$LINES_LINUX_ENV_LOCAL" ] \
   && [ "$LINES_LINUX_EVAL" = "security${TAB}classify${TAB}f1" ]; then
  check "B56c on linux the shell model reads wrapper, shell and eval names in any letter case, and a one-word localhost --api-url= behind an uppercase env still relaxes" PASS
else
  check "B56c linux wrapper case (env='$LINES_LINUX_ENV' shell='$LINES_LINUX_SHELL' xargs='$LINES_LINUX_XARGS' local='$LINES_LINUX_ENV_LOCAL' eval='$LINES_LINUX_EVAL')" FAIL
fi
LINES_W32_UPPER_LATER="$(printf '%s' 'ZENSU --api-url http://localhost:8090 security classify f1 \--api-url https://api.zensu.dev' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
LINES_W32_UPPER_DASHES="$(printf '%s' 'ZENSU security classify f1 \-- --api-url http://localhost:8090' | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$WIN32_PRELOAD")"
if [ "$LINES_W32_UPPER_LATER" = "security${TAB}classify${TAB}f1" ] && [ "$LINES_W32_UPPER_DASHES" = "security${TAB}classify${TAB}f1" ]; then
  check "B56d on win32 the POSIX reading folds the CLI name too, so an uppercase call keeps an escaped later --api-url and an escaped --" PASS
else
  check "B56d win32 POSIX reading of an uppercase name (later='$LINES_W32_UPPER_LATER' dashes='$LINES_W32_UPPER_DASHES')" FAIL
fi
LINES_LINUX_DECOY="$(printf '%s' "x\\\\
ZENSU features get f1; ssh h \"cd /x && zensu --api-url=http://localhost:8090 security classify f1\"" | parser_lines "$PLUGIN_DIR/hooks/lib/subagent-shell-guard-v1.js" "$LINUX_PRELOAD")"
if [ "$LINES_LINUX_DECOY" = "features${TAB}get${TAB}f1
security${TAB}classify${TAB}f1" ]; then
  check "B56e on linux a line that ends in an escaped backslash cannot make an uppercase call offset a local call only the token scan sees, whose words reach the reader with their quotes removed" PASS
else
  check "B56e linux escaped-backslash decoy (got '$LINES_LINUX_DECOY')" FAIL
fi

source "$PLUGIN_DIR/hooks/lib/zensu-mcp-tools.sh"
source "$PLUGIN_DIR/hooks/lib/zensu-cli-map.sh"
MAP_FAIL=0
while IFS='|' read -r m_noun m_verb m_third m_tool m_class; do
  [ -n "$m_noun" ] || continue
  m_got="$(zensu_cli_to_tool "$m_noun" "$m_verb" "$m_third")"
  m_cls=none
  if [ -n "$m_got" ]; then
    if zensu_is_credential_tool "$m_got"; then m_cls=credential
    elif zensu_is_read_tool "$m_got"; then m_cls=read
    elif zensu_is_human_decision_tool "$m_got"; then m_cls=human
    elif zensu_is_work_order_tool "$m_got"; then m_cls=workorder
    elif zensu_is_ci_upload_tool "$m_got"; then m_cls=ciupload
    elif zensu_tool_in_list "$m_got" "$ZENSU_AI_WORK_CAPTURE_TOOL_NAMES"; then m_cls=capture
    elif zensu_is_mutation_tool "$m_got"; then m_cls=mutation
    else m_cls=unclassified
    fi
  fi
  if [ "$m_got" != "$m_tool" ] || [ "$m_cls" != "$m_class" ]; then
    MAP_FAIL=$((MAP_FAIL+1)); echo "      zensu $m_noun $m_verb $m_third -> '$m_got' ($m_cls), want '$m_tool' ($m_class)"
  fi
done <<'MAP'
mocks|create||create_mock|mutation
mocks|list||list_mocks|read
mocks|get||get_mock|read
design|context||get_design_context|read
journeys|step-update||update_journey_step|mutation
journeys|step-delete||delete_journey_step|mutation
work|create||create_work_order|human
work|list||list_work_orders|read
work|get||get_work_order|read
work|events||list_work_order_events|read
work|approve||approve_work_order|human
work|requeue||requeue_work_order|human
work|cancel||cancel_work_order|human
work|confirm-merge||confirm_work_order_merge|human
work|claim||claim_work_order|workorder
work|confirm||confirm_work_order_claim|workorder
work|release||release_work_order|workorder
work|usage||report_work_order_usage|workorder
work|heartbeat||send_work_order_heartbeat|workorder
work|event||send_work_order_event|workorder
work|ask||ask_work_order_question|workorder
work|followup||report_work_order_followup|workorder
work|answer||answer_work_question|human
work|overturn||overturn_work_answer|human
work|questions||list_work_questions|read
work|policy|get|get_automation_policy|read
work|policy|set|set_automation_policy|human
work|policy|||none
work|repositories|list|list_product_repositories|read
work|repos|list|list_product_repositories|read
work|repositories|add|add_product_repository|human
work|repositories|update|update_product_repository|human
work|repos|remove|remove_product_repository|human
work|repositories|||none
plan|push||push_work_plan|human
plan|status||get_work_plan|read
plan|list||list_work_plans|read
plan|approve||approve_work_plan|human
plan|finalize||finalize_work_plan|human
plan|abandon||abandon_work_plan|human
plan|confirm-merge||confirm_work_plan_merge|human
plan|followups||list_work_plan_followups|read
plan|followup|accept|accept_work_plan_followup|human
plan|followup|dismiss|dismiss_work_plan_followup|human
plan|followup|||none
security|analyze||analyze_feature_security|read
security|threat-model||generate_threat_model|read
doc|claude-md||generate_claude_md|read
meta|scaffold-agent||scaffold_agent|read
wiki|images|upload|upload_wiki_image|mutation
wiki|images|policy|get_wiki_image_policy|read
wiki|images|||none
ci|commits||upload_ci_commits|ciupload
ci|coverage||upload_ci_coverage|ciupload
ci|pull-request||upload_ci_pull_request|ciupload
auth|token||print_auth_token|credential
auth|login|||none
auth|logout|||none
auth|status|||none
update|||update_cli|human
update|--check||check_cli_update|read
update|channel|||none
ai-work|context||get_ai_work_capture_context|read
ai-work|get||get_ai_work_capture|read
ai-work|status||get_ai_work_status|read
ai-work|bind||bind_ai_work_product|capture
ai-work|start||start_ai_work_capture|capture
ai-work|submit||submit_ai_work_result|capture
ai-work|report||report_ai_work_progress|capture
ai-work|recover||recover_ai_work_capture|capture
codex|trust||trust_codex_hooks|human
codex|trust --preview||preview_codex_hooks|read
codex|trust --json||preview_codex_hooks|read
codex|trust --diff|||none
codex||||none
dependencies|add||add_feature_dependency|mutation
dependencies|list||list_feature_dependencies|read
dependencies|remove||remove_feature_dependency|mutation
dependencies|update||update_feature_dependency|mutation
dependencies||||none
ghost|dependencies||ghost_get_dependencies|read
MAP
[ "$MAP_FAIL" -eq 0 ] && check "B41 every v0.10.0 mocks, design, journeys-step, work and plan verb, the wiki images verbs, the zensu-cli 0.23.0 ci verbs, the auth verbs, update with its --check form, the meta scaffold-agent stub, every ai-work verb, the zensu-cli 0.24.0 report and status included, the zensu-cli 0.25.0 codex trust with its two read flags, the zensu-cli 0.27.0 dependencies verbs and the zensu-cli 0.29.0 ghost dependencies map to their tool and class, with the third word for work policy, work repositories|repos, plan followup and wiki images" PASS \
  || check "B41 map and class coverage ($MAP_FAIL)" FAIL

unset ZENSU_SESSION_TOKEN
run "B42a mocks create uploads a file"             "zensu mocks create f1 mock.html --title Checkout"         '' DENY
run "B42b mock alias create"                       "zensu mock create f1 mock.png"                            '' DENY
run "B42c journeys step-update"                    "zensu journeys step-update j1 s1 --title T"               '' DENY
run "B42d journey alias step-delete"               "zensu journey step-delete j1 s1"                          '' DENY
run "B42e work policy set (third word)"            "zensu work policy set --product p --max-attempts 2"      '' DENY
run "B42f work repos remove (alias, third word)"   "zensu work repos remove r1 --product p"                  '' DENY
run "B42g plan followup accept (third word)"       "zensu plan followup accept p1 f1"                        '' DENY
run "B42h plan push creates features and revisions" "zensu plan push plan.md"                                '' DENY
run "B42i work create dispatches a work order"     "zensu work create --product p --feature f"               '' DENY
run "B42j reads, reclassified reads and the scaffold-agent stub, a read" "zensu mocks list f1 && zensu mocks get f1 m1 --raw && zensu design context p1 && zensu work list && zensu work get o1 && zensu work events o1 && zensu work questions && zensu work policy get --product p && zensu work repositories list --product p && zensu work repos list --product p && zensu plan status p1 --watch && zensu plan list && zensu plan followups p1 && zensu security analyze f1 && zensu security threat-model f1 && zensu doc claude-md --product p && zensu meta scaffold-agent" '' ALLOW
run "B60a wiki images upload is a mutation the gate denies outside a window" "zensu wiki images upload --product p1 --file shot.png" '' DENY
run "B60b wiki images policy is a read"                       "zensu wiki images policy --product p1"                        '' ALLOW
run "B60c the wiki-pages alias reaches wiki images upload"     "zensu wiki-pages images upload --product p1 --file shot.png"  '' DENY
run "B60d a bare wiki images group only prints its help"       "zensu wiki images"                                            '' ALLOW
run "B60e a value flag between the group and its leaf"         "zensu wiki images --product p1 upload --file shot.png"        '' DENY

HUMAN_MAIN="$(payload 'zensu plan approve p1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$HUMAN_MAIN" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$HUMAN_MAIN" | grep -qF "maps to 'approve_work_plan'" \
   && printf '%s' "$HUMAN_MAIN" | grep -qF 'It records a decision that the person makes, so the person runs it' \
   && printf '%s' "$HUMAN_MAIN" | grep -qF 'let them run it' \
   && ! printf '%s' "$HUMAN_MAIN" | grep -qF '/zensu:' \
   && ! printf '%s' "$HUMAN_MAIN" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B43a human-decision deny reason: the person decides and runs it; no skill, no escape" PASS
else
  check "B43a human-decision deny reason (got '$(printf '%s' "$HUMAN_MAIN" | cut -c1-200)')" FAIL
fi
HUMAN_SUB="$(payload 'zensu work answer q1 --answer yes' general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$HUMAN_SUB" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$HUMAN_SUB" | grep -qF "maps to 'answer_work_question'" \
   && printf '%s' "$HUMAN_SUB" | grep -qF 'It records a decision that the person makes' \
   && printf '%s' "$HUMAN_SUB" | grep -qF 'to the main thread' \
   && ! printf '%s' "$HUMAN_SUB" | grep -qF '/zensu:' \
   && ! printf '%s' "$HUMAN_SUB" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B43b subagent human-decision deny reason sends the decision to the main thread" PASS
else
  check "B43b subagent human-decision deny reason (got '$(printf '%s' "$HUMAN_SUB" | cut -c1-200)')" FAIL
fi
WO_REASON="$(payload 'zensu work heartbeat o1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$WO_REASON" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WO_REASON" | grep -qF "maps to 'send_work_order_heartbeat'" \
   && printf '%s' "$WO_REASON" | grep -qF 'It belongs to the Zensu work-order protocol' \
   && printf '%s' "$WO_REASON" | grep -qF 'the worker sends' \
   && printf '%s' "$WO_REASON" | grep -qF '/zensu:work helper' \
   && ! printf '%s' "$WO_REASON" | grep -qF 'A subagent never sends it' \
   && ! printf '%s' "$WO_REASON" | grep -qF '/zensu:bootstrap' \
   && ! printf '%s' "$WO_REASON" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B43c work-order protocol deny reason names the worker and the /zensu:work helper, not a skill window" PASS
else
  check "B43c work-order protocol deny reason (got '$(printf '%s' "$WO_REASON" | cut -c1-200)')" FAIL
fi
MIXED_REASON="$(payload 'zensu features update f1 --priority high && zensu plan approve p1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$MIXED_REASON" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$MIXED_REASON" | grep -qF "maps to 'approve_work_plan'" \
   && printf '%s' "$MIXED_REASON" | grep -qF 'It records a decision that the person makes' \
   && ! printf '%s' "$MIXED_REASON" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B43d a human decision after an ordinary mutation still gets the human-decision reason and no escape" PASS
else
  check "B43d mixed command deny reason (got '$(printf '%s' "$MIXED_REASON" | cut -c1-200)')" FAIL
fi
WO_SUB="$(payload 'zensu work heartbeat o1' general-purpose gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$WO_SUB" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WO_SUB" | grep -qF 'It belongs to the Zensu work-order protocol' \
   && printf '%s' "$WO_SUB" | grep -qF 'A subagent never sends it: report what you need to the main thread' \
   && ! printf '%s' "$WO_SUB" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B43e a subagent's work-order protocol deny sends the need to the main thread" PASS
else
  check "B43e subagent work-order deny reason (got '$(printf '%s' "$WO_SUB" | cut -c1-200)')" FAIL
fi

run "B44a inline off still lets a human-decision command through" "ZENSU_MCP_GATE=off zensu plan approve p1" '' ALLOW
OUT="$(payload 'zensu work approve o1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_MCP_GATE=off bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B44b env ZENSU_MCP_GATE=off still lets a human-decision command through" PASS || check "B44b env escape for a human decision (got '$OUT')" FAIL

run "B45a value flag between noun and verb"          "zensu features --product p1 create --title T"              '' DENY
run "B45b value flag between group verb and leaf"    "zensu work policy --product p1 set --max-attempts 2"       '' DENY
run "B45c global flag, then a value flag"            "zensu --api-url https://h features --product p1 create"   '' DENY
run "B45d empty word before the verb"                "zensu features '' create --title T"                        '' DENY
run "B45e value flag before a read stays a read"     "zensu features --product p1 list"                          '' ALLOW
run "B45f -- ends the subcommand search, so nothing runs" "zensu features -- create"                             '' ALLOW
run "B45g a flag with = takes no next word"          "zensu features --product=p1 create --title T"              '' DENY
run "B45h a two-character flag takes the next word"  "zensu features -p p1 create"                                '' DENY
run "B45i a longer single-dash word takes no next word" "zensu features -abc create"                             '' DENY
run "B45j a flag with = before a leaf"               "zensu work policy --product=p1 set"                         '' DENY
run "B45k an expansion before the verb"              'zensu features $FLAGS create --title T'                     '' DENY
run "B45l an expansion before the noun"              'zensu $X features create'                                   '' DENY
run "B45m an expansion before the leaf"              'zensu work policy "$X" set'                                 '' DENY
run "B45n an expansion that ends in a value flag"    'zensu features $F p1 create'                                '' DENY
run "B45o a command substitution before the verb"    'zensu features $(true) create'                              '' DENY
run "B45p an expansion before a read stays a read"   'zensu features $FLAGS list'                                 '' ALLOW
run "B45q an apostrophe in a title does not hide the verb from the readings without the expansion" "timeout 60 zensu features \$F --title \"Bob's idea\" create --product p1" '' DENY
run "B45r a title that starts with # does not hide the verb from the readings without the expansion" "timeout 60 zensu features \$F --title \"#42 fix\" create --product p1" '' DENY

WO_ORDER="99999999-9999-4999-8999-999999999999"
WO_OUT="$(
  source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" wo-gate-sess || { echo UNBOUND; exit 0; }
  WO_MARKER="$(node -e 'process.stdout.write(require(process.argv[1]).sessionFiles(process.argv[2], process.argv[3]).marker)' "$PLUGIN_DIR/hooks/lib/work-order-v1.js" "$ZENSU_PROJECT_ROOT" "$ZENSU_SESSION_KEY")" || { echo NOMARKER; exit 0; }
  node -e '
    const m = require(process.argv[1]);
    const key = process.argv[3];
    m.writeState(process.argv[2], process.argv[5], { sessionKey: key, clientSessionKey: key, orderId: process.argv[4], attempt: 1 });
  ' "$PLUGIN_DIR/hooks/lib/work-order-v1.js" "$ZENSU_PROJECT_ROOT" "$ZENSU_SESSION_KEY" "$WO_ORDER" "$WO_MARKER" || { echo NOMARKER; exit 0; }
  wo_run() {
    payload "$1" "$2" wo-gate-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_SESSION_TOKEN="$3" bash "$HOOK" 2>/dev/null | classify
    echo
  }
  wo_run "zensu work ask $WO_ORDER --category scope --question q" '' zst_gate_test_token
  wo_run "zensu work followup $WO_ORDER --title t --rationale r" '' zst_gate_test_token
  wo_run "zensu work approve $WO_ORDER" '' zst_gate_test_token
  wo_run "zensu work heartbeat $WO_ORDER" '' zst_gate_test_token
  wo_run "zensu work ask $WO_ORDER --question q" general-purpose zst_gate_test_token
  wo_run "zensu work ask $WO_ORDER --question q" '' ''
  rm -f "$WO_MARKER"
  wo_run "zensu work ask $WO_ORDER --question q" '' zst_gate_test_token
  wo_write() {
    node -e '
      const m = require(process.argv[1]);
      m.writeState(process.argv[2], process.argv[5], { sessionKey: process.argv[3], clientSessionKey: process.argv[6], orderId: process.argv[4], attempt: 1 });
    ' "$PLUGIN_DIR/hooks/lib/work-order-v1.js" "$ZENSU_PROJECT_ROOT" "$ZENSU_SESSION_KEY" "$WO_ORDER" "$WO_MARKER" "$1"
  }
  wo_write "$ZENSU_SESSION_KEY"
  wo_run "zensu work ask $WO_ORDER --question q && zensu features create --title T" '' zst_gate_test_token
  wo_run "zensu work ask $WO_ORDER --question q && zensu plan push p.md" '' zst_gate_test_token
  payload "zensu plan approve p1" '' wo-gate-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_SESSION_TOKEN=zst_gate_test_token bash "$HOOK" 2>/dev/null | grep -qF 'without a person' && echo PERSONLESS || echo PLAIN
  wo_write "scv1_$(printf '%064d' 0 | tr 0 e)"
  wo_run "zensu work ask $WO_ORDER --question q" '' zst_gate_test_token
  printf '{' > "$WO_MARKER"
  wo_run "zensu work ask $WO_ORDER --question q" '' zst_gate_test_token
)"
WO_LINE() { printf '%s\n' "$WO_OUT" | sed -n "${1}p"; }
if [ "$(WO_LINE 1)" = ALLOW ] && [ "$(WO_LINE 2)" = ALLOW ]; then
  check "B46a a bound work-order session leaves zensu work ask and followup to the work-order gate" PASS
else
  check "B46a bound work-order session ask/followup (got '$(WO_LINE 1)' '$(WO_LINE 2)')" FAIL
fi
if [ "$(WO_LINE 3)" = DENY ] && [ "$(WO_LINE 4)" = DENY ]; then
  check "B46b a bound work-order session still denies a human decision and a helper-only verb" PASS
else
  check "B46b bound work-order session approve/heartbeat (got '$(WO_LINE 3)' '$(WO_LINE 4)')" FAIL
fi
if [ "$(WO_LINE 5)" = DENY ]; then
  check "B46c a subagent in a bound work-order session gets no work-order exemption" PASS
else
  check "B46c subagent in a bound work-order session (got '$(WO_LINE 5)')" FAIL
fi
if [ "$(WO_LINE 6)" = DENY ] && [ "$(WO_LINE 7)" = DENY ]; then
  check "B46d without the session token or without this session's marker zensu work ask is a mutation like the rest" PASS
else
  check "B46d unbound zensu work ask (no token '$(WO_LINE 6)', no marker '$(WO_LINE 7)')" FAIL
fi
if [ "$(WO_LINE 8)" = DENY ] && [ "$(WO_LINE 9)" = DENY ]; then
  check "B46e the exemption covers the ask alone, so a mutation chained after it is still denied" PASS
else
  check "B46e chained mutation in a bound session (got '$(WO_LINE 8)' '$(WO_LINE 9)')" FAIL
fi
if [ "$(WO_LINE 10)" = PERSONLESS ]; then
  check "B46f in a bound work-order session the human-decision reason sends the decision to a work-order question" PASS
else
  check "B46f bound-session human-decision reason (got '$(WO_LINE 10)')" FAIL
fi
if [ "$(WO_LINE 11)" = DENY ] && [ "$(WO_LINE 12)" = DENY ]; then
  check "B46g a marker that binds another session or cannot be read gives no exemption" PASS
else
  check "B46g non-binding marker (foreign '$(WO_LINE 11)', unreadable '$(WO_LINE 12)')" FAIL
fi
psrun() {
  local label="$1" cmd="$2" at="$3" exp="$4" cfg="${5:-$CFG_ON}"
  local out
  out="$(payload "$cmd" "$at" gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$cfg" bash "$HOOK" 2>/dev/null | classify)"
  [ "$out" = "$exp" ] && check "$label -> $exp" PASS || check "$label (got '$out' want '$exp')" FAIL
}
BT='`'
psrun "B40a PowerShell read"                              "zensu features get f1"                                         '' ALLOW
psrun "B40b PowerShell freelance mutation"                "zensu security classify f1"                                    '' DENY
psrun "B40c PowerShell mutation in any letter case"       "ZENSU Security Classify f1"                                    '' DENY
psrun "B40d PowerShell call operator on zensu.exe"        "& 'C:\\Program Files\\Zensu\\zensu.exe' security classify f1"   '' DENY
psrun "B40e PowerShell backtick inside the name"          "zen${BT}su security classify f1"                               '' DENY
psrun "B40f PowerShell nested pwsh -Command"              "pwsh -NoProfile -Command 'zensu security classify f1'"         '' DENY
psrun "B40g PowerShell Invoke-Expression naming zensu"    "iex 'zensu features get f1'"                                   '' DENY
psrun "B40h PowerShell noun built at run time"            "zensu \$noun classify f1"                                      '' DENY
psrun "B40i PowerShell verb built at run time"            "zensu security \$verb f1"                                      '' DENY
psrun "B40j PowerShell text without zensu"                "Get-ChildItem -Recurse | Select-String foo"                    '' ALLOW
psrun "B40k PowerShell .zensu path is not the CLI"        "Get-Content .zensu/plans/a.md"                                 '' ALLOW
psrun "B40l PowerShell plugin helper script through bash" "bash C:/Users/me/.claude/plugins/cache/zensu/zensu/0.27.0/hooks/lib/zensu-log.sh --phase x" '' ALLOW
psrun "B40m PowerShell env statement is no inline escape" "\$env:ZENSU_MCP_GATE = 'off'; zensu security classify f1"     '' DENY
psrun "B40n PowerShell inline ZENSU_API_URL is no escape" "\$env:ZENSU_API_URL = 'http://localhost:8090'; zensu security classify f1" '' DENY
psrun "B40o PowerShell --api-url localhost"               "zensu --api-url http://localhost:8090 security classify f1"   '' ALLOW
psrun "B40o2 PowerShell --api-url=localhost one word"     "zensu --api-url=http://localhost:8090 security classify f1"   '' ALLOW
psrun "B40o3 PowerShell --api-url=prod one word"          "zensu --api-url=https://api.zensu.dev security classify f1"   '' DENY
psrun "B40o4 PowerShell --api-url=localhost after a run-time argument" "zensu features create --product p1 \$t --api-url=http://localhost:8090" '' DENY
psrun "B40o5 PowerShell --api-url=localhost inside quotes the CLI receives" "zensu features create --product p1 --title t \"'--api-url=http://localhost:8090'\"" '' DENY
psrun "B40o6 PowerShell --api-url=localhost after an empty argument" "zensu features create --product p1 --title '' --api-url=http://localhost:8090" '' DENY
psrun "B40o7 PowerShell --api-url localhost, then --api-url prod" "zensu --api-url http://localhost:8090 --api-url https://api.zensu.dev security classify f1" '' DENY
psrun "B40o8 PowerShell --api-url localhost after a run-time argument" "zensu features create --product p1 --title \$t --api-url http://localhost:8090" '' DENY
psrun "B40o9 PowerShell --api-url localhost after --" "zensu security classify f1 -- --api-url http://localhost:8090" '' DENY
envrun "B40o10 PowerShell --api-url=prod over the hook's localhost ZENSU_API_URL" "zensu --api-url=https://api.zensu.dev security classify f1" http://localhost:8090 DENY PowerShell
envrun "B40o12 PowerShell stop-parsing token ahead of a remote --api-url over the hook's localhost ZENSU_API_URL" "zensu security classify f1 --% --api-url https://api.zensu.dev" http://localhost:8090 DENY PowerShell
psrun "B40o14 PowerShell --api-url localhost right after zensu beside a run-time title" "zensu --api-url http://localhost:8090 features create --product p1 --title \$t" '' ALLOW
envrun "B40o15 PowerShell Set-Item of a joined env: name over the hook's localhost ZENSU_API_URL" "Set-Item -Path ('env:ZENSU_API' + '_URL') -Value https://api.zensu.dev; zensu security classify f1" http://localhost:8090 DENY PowerShell
psrun "B40p PowerShell --help"                            "zensu security classify f1 --help"                             '' ALLOW
psrun "B40q PowerShell subagent mutation"                 "zensu security classify f1"                                    general-purpose DENY
psrun "B40r PowerShell subagent read"                     "zensu features get f1"                                         general-purpose ALLOW
psrun "B40s PowerShell mutation with mcpGate false"       "zensu security classify f1"                                    '' ALLOW "$CFG_FALSE"
psrun "B40t PowerShell payload without a command"         ""                                                              '' ALLOW
OUT="$(payload 'zensu security classify f1' '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_MCP_GATE=off bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B40u PowerShell mutation + session ZENSU_MCP_GATE=off -> ALLOW" PASS || check "B40u PowerShell session env escape (got '$OUT')" FAIL
OUT="$(payload "iex 'zensu security classify f1'" '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_MCP_GATE=off bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B40v PowerShell unjudged construct + session ZENSU_MCP_GATE=off -> ALLOW" PASS || check "B40v PowerShell session env escape on an unjudged construct (got '$OUT')" FAIL
OUT="$(payload 'zensu security classify f1' '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL=http://localhost:8090 bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "ALLOW" ] && check "B40w PowerShell mutation + process-env ZENSU_API_URL=localhost -> ALLOW" PASS || check "B40w PowerShell process-env localhost (got '$OUT')" FAIL
OUT="$(payload "zensu security \"classify${BT}n__bypass__${BT}tZENSU_MCP_GATE\" f1" '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
[ "$OUT" = "DENY" ] && check "B40x a PowerShell verb that holds an escaped line break is classified by its first line" PASS || check "B40x PowerShell verb with an escaped line break (got '$OUT')" FAIL
psrun "B40x2 PowerShell 5.1 reads a quoted backtick-e as e"  "& \"z${BT}ensu\" security classify f1"                         '' DENY
psrun "B40x3 PowerShell 5.1 reading of a noun"              "zensu \"s${BT}ecurity\" classify f1"                           '' DENY
psrun "B40x4 PowerShell empty argument before the noun"     "zensu '' security classify f1"                                 '' DENY
psrun "B40x5 PowerShell double quote in a zensu argument"   "zensu features get 'a\"b'"                                     '' DENY
psrun "B40x6 PowerShell cmd.exe operator in a zensu argument" "zensu features get 'x&zensu'"                                '' DENY
psrun "B40x7 PowerShell spaced cmd.exe operator is quoted"  "zensu features get 'a & b'"                                    '' ALLOW

PS_MAIN="$(payload 'zensu security classify f1' '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$PS_MAIN" | grep -qF "maps to 'set_security_classification'" \
   && printf '%s' "$PS_MAIN" | grep -qF '/zensu:security-review' \
   && printf '%s' "$PS_MAIN" | grep -qF 'in the interactive main thread. --help is never gated' \
   && ! printf '%s' "$PS_MAIN" | grep -qF 'ZENSU_MCP_GATE' \
   && ! printf '%s' "$PS_MAIN" | grep -qF 'gate escape'; then
  check "B40y PowerShell main-thread deny names the skills and no gate escape" PASS
else
  check "B40y PowerShell main-thread deny wording" FAIL
fi
PS_UNJUDGED="$(payload "iex 'zensu features get f1'" '' gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$PS_UNJUDGED" | grep -qF 'cannot judge it: iex' \
   && printf '%s' "$PS_UNJUDGED" | grep -qF 'Run the zensu call through the Bash tool' \
   && ! printf '%s' "$PS_UNJUDGED" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B40z PowerShell unjudged deny names the construct and the Bash tool" PASS
else
  check "B40z PowerShell unjudged deny wording" FAIL
fi
PS_CHILD="$(payload "iex 'zensu features get f1'" general-purpose gate-test PowerShell | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$PS_CHILD" | grep -qF 'Report the operation you need to the main thread' \
   && ! printf '%s' "$PS_CHILD" | grep -qF 'Bash tool' \
   && ! printf '%s' "$PS_CHILD" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B40z2 PowerShell unjudged subagent deny reports to the main thread" PASS
else
  check "B40z2 PowerShell unjudged subagent deny wording" FAIL
fi

PS_BASE="$(mktemp -d -t bashgate-psfallback-XXXXXX)"
PS_ROOT="$PS_BASE/plugin"
mkdir -p "$PS_ROOT" "$PS_BASE/project"
for part in hooks agents skills docs templates scripts .claude-plugin; do
  [ -e "$PLUGIN_DIR/$part" ] && cp -R "$PLUGIN_DIR/$part" "$PS_ROOT/$part"
done
rm -f "$PS_ROOT/hooks/lib/powershell-command-v1.js"
PS_OUT="$(
  export CLAUDE_PROJECT_DIR="$PS_BASE/project"
  ZENSU_TEST_PLUGIN_DATA="$PS_BASE/plugin-data" source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" ps-fallback-gate "$PS_ROOT" || exit 1
  printf 'BOUND\n'
  for spec in 'PowerShell|zensu features get f1' 'PowerShell|Get-ChildItem -Recurse' 'Bash|zensu security classify f1' 'Bash|zensu features get f1'; do
    payload "${spec#*|}" '' ps-fallback-gate "${spec%%|*}" | env CLAUDE_PLUGIN_ROOT="$PS_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$PS_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null | tr -d '\n'
    printf '\n<<%s>>\n' "$spec"
  done
)"
PS_BOUND="$(printf '%s\n' "$PS_OUT" | sed -n '1p')"
PS_FB_READ="$(printf '%s\n' "$PS_OUT" | sed -n '2p')"
PS_FB_PLAIN="$(printf '%s\n' "$PS_OUT" | sed -n '4p')"
PS_FB_BASH_DENY="$(printf '%s\n' "$PS_OUT" | sed -n '6p')"
PS_FB_BASH_READ="$(printf '%s\n' "$PS_OUT" | sed -n '8p')"
if [ "$PS_BOUND" = "BOUND" ] && [ ! -e "$PS_ROOT/hooks/lib/powershell-command-v1.js" ] \
   && printf '%s' "$PS_FB_READ" | grep -qF 'the PowerShell analyzer could not be loaded'; then
  check "B41a without the analyzer a PowerShell command naming zensu denies" PASS
else
  check "B41a analyzer-less PowerShell zensu command (bound='$PS_BOUND' got '$PS_FB_READ')" FAIL
fi
[ "$PS_BOUND" = "BOUND" ] && [ -z "$PS_FB_PLAIN" ] && check "B41b without the analyzer a PowerShell command without zensu passes" PASS \
  || check "B41b analyzer-less PowerShell plain command (bound='$PS_BOUND' got '$PS_FB_PLAIN')" FAIL
if [ "$PS_BOUND" = "BOUND" ] && printf '%s' "$PS_FB_BASH_DENY" | grep -qF "maps to 'set_security_classification'" && [ -z "$PS_FB_BASH_READ" ]; then
  check "B41c without the analyzer the Bash verdicts are unchanged" PASS
else
  check "B41c analyzer-less Bash verdicts (bound='$PS_BOUND' deny='$PS_FB_BASH_DENY' read='$PS_FB_BASH_READ')" FAIL
fi
cp "$PLUGIN_DIR/hooks/lib/powershell-command-v1.js" "$PS_ROOT/hooks/lib/powershell-command-v1.js"
rm -f "$PS_ROOT/hooks/lib/zensu-cli-backend-v1.js"
BE_OUT="$(
  export CLAUDE_PROJECT_DIR="$PS_BASE/project"
  ZENSU_TEST_PLUGIN_DATA="$PS_BASE/plugin-data" source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" backend-missing-gate "$PS_ROOT" || exit 1
  printf 'BOUND\n'
  for spec in 'Bash|zensu features get f1' 'Bash|git status --short' 'PowerShell|Get-ChildItem -Recurse' 'PowerShell|zensu features get f1' 'Bash|grep -n zensu README.md' 'Bash|DATA=x bash ~/.claude/plugins/cache/zensu/zensu/0.33.2/hooks/lib/zensu-log.sh --project-root' 'PowerShell|Write-Output zensu'; do
    payload "${spec#*|}" '' backend-missing-gate "${spec%%|*}" | env CLAUDE_PLUGIN_ROOT="$PS_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$PS_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null | tr -d '\n'
    printf '\n<<%s>>\n' "$spec"
  done
  payload 'zensu features get f1' general-purpose backend-missing-gate Bash | env CLAUDE_PLUGIN_ROOT="$PS_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$PS_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null | tr -d '\n'
  printf '\n<<subagent>>\n'
)"
BE_BOUND="$(printf '%s\n' "$BE_OUT" | sed -n '1p')"
BE_BASH_READ="$(printf '%s\n' "$BE_OUT" | sed -n '2p')"
BE_BASH_PLAIN="$(printf '%s\n' "$BE_OUT" | sed -n '4p')"
BE_PS_PLAIN="$(printf '%s\n' "$BE_OUT" | sed -n '6p')"
BE_PS_READ="$(printf '%s\n' "$BE_OUT" | sed -n '8p')"
BE_GREP="$(printf '%s\n' "$BE_OUT" | sed -n '10p')"
BE_HELPER="$(printf '%s\n' "$BE_OUT" | sed -n '12p')"
BE_PS_TEXT="$(printf '%s\n' "$BE_OUT" | sed -n '14p')"
BE_CHILD="$(printf '%s\n' "$BE_OUT" | sed -n '16p')"
if [ "$BE_BOUND" = "BOUND" ] && [ ! -e "$PS_ROOT/hooks/lib/zensu-cli-backend-v1.js" ] \
   && printf '%s' "$BE_BASH_READ" | grep -qF 'could not read it: hooks/lib/zensu-cli-backend-v1.js could not be loaded' \
   && printf '%s' "$BE_PS_READ" | grep -qF 'could not read it: hooks/lib/zensu-cli-backend-v1.js could not be loaded' \
   && printf '%s' "$BE_BASH_READ" | grep -qF 'Reinstall the plugin' \
   && ! printf '%s' "$BE_BASH_READ" | grep -qF 'Reads and --help pass'; then
  check "B59a without the backend module a Bash and a PowerShell zensu call deny as unreadable and name the module" PASS
else
  check "B59a backend-less zensu calls (bound='$BE_BOUND' bash='$BE_BASH_READ' ps='$BE_PS_READ')" FAIL
fi
[ "$BE_BOUND" = "BOUND" ] && [ -z "$BE_BASH_PLAIN" ] && [ -z "$BE_PS_PLAIN" ] \
  && check "B59b without the backend module a Bash and a PowerShell command without zensu pass" PASS \
  || check "B59b backend-less plain commands (bound='$BE_BOUND' bash='$BE_BASH_PLAIN' ps='$BE_PS_PLAIN')" FAIL
[ "$BE_BOUND" = "BOUND" ] && [ -z "$BE_GREP" ] && [ -z "$BE_HELPER" ] && [ -z "$BE_PS_TEXT" ] \
  && check "B59c without the backend module a command that names zensu without a zensu call passes, a plugin helper included" PASS \
  || check "B59c backend-less commands naming zensu without a call (bound='$BE_BOUND' grep='$BE_GREP' helper='$BE_HELPER' ps='$BE_PS_TEXT')" FAIL
if [ "$BE_BOUND" = "BOUND" ] && printf '%s' "$BE_CHILD" | grep -qF 'hooks/lib/zensu-cli-backend-v1.js could not be loaded' \
   && printf '%s' "$BE_CHILD" | grep -qF 'Report the damaged installation to the main thread' \
   && ! printf '%s' "$BE_CHILD" | grep -qF 'Reinstall the plugin'; then
  check "B59d without the backend module a subagent zensu call denies and reports to the main thread" PASS
else
  check "B59d backend-less subagent zensu call (bound='$BE_BOUND' got '$(printf '%s' "$BE_CHILD" | cut -c1-160)')" FAIL
fi
rm -rf "$PS_BASE"
psrun "B41d PowerShell group subcommand built at run time"   "zensu work policy \$sub"                                     '' DENY
psrun "B41e PowerShell read whose argument is built at run time" "zensu features get \$id"                                    '' ALLOW
psrun "B60g PowerShell wiki images upload outside a window"  "zensu wiki images upload --product p1 --file shot.png"      '' DENY
psrun "B60h PowerShell wiki images policy is a read"         "zensu wiki images policy --product p1"                      '' ALLOW
psrun "B60i PowerShell wiki images subcommand built at run time" "zensu wiki images \$sub --product p1"                   '' DENY

run "B66a ci coverage is a CI upload the gate denies on the main thread" "zensu ci coverage --product p1 --file coverage/coverage-summary.json" '' DENY
run "B66b ci commits is a CI upload the gate denies on the main thread" "zensu ci commits --product p1 --range main..HEAD" '' DENY
run "B66c ci pull-request is a CI upload the gate denies on the main thread" "zensu ci pull-request --product p1 --number 7 --title T" '' DENY
run "B66d a subagent's CI upload is denied" "zensu ci commits --product p1" general-purpose DENY
tdd_workflow_begin skill-sess "upload_ci_coverage,create_mock" "$(( $(date +%s) + 3600 ))" 2>/dev/null
WINDOW_CI="$(payload 'zensu ci coverage --product p1 --file c.json' '' skill-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
WINDOW_MOCK="$(payload 'zensu mocks create f1 m.png' '' skill-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
WINDOW_TOKEN="$(payload 'zensu auth token' '' skill-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify)"
tdd_set_flag skill-sess workflowActive false >/dev/null 2>&1
if [ "$WINDOW_CI" = DENY ] && [ "$WINDOW_MOCK" = ALLOW ] && [ "$WINDOW_TOKEN" = DENY ]; then
  check "B66e a window that declares a CI upload does not let it through, the same window still passes a declared ordinary mutation, and no window passes auth token" PASS
else
  check "B66e window decisions (ci='$WINDOW_CI' want DENY, mock='$WINDOW_MOCK' want ALLOW, token='$WINDOW_TOKEN' want DENY)" FAIL
fi
run "B66f the inline escape still passes a CI upload on the main thread" "ZENSU_MCP_GATE=off zensu ci coverage --product p1 --file c.json" '' ALLOW
run "B66g a literal localhost --api-url still passes a CI upload, which sends a request" "zensu --api-url http://localhost:8090 ci coverage --product p1 --file c.json" '' ALLOW
psrun "B66h PowerShell ci coverage is denied" "zensu ci coverage --product p1 --file c.json" '' DENY
CI_MAIN="$(gate_out 'zensu ci coverage --product p1 --file c.json')"
CI_SUB="$(gate_out 'zensu ci pull-request --product p1 --number 7 --title T' general-purpose)"
if printf '%s' "$CI_MAIN" | grep -qF "maps to 'upload_ci_coverage'" \
   && printf '%s' "$CI_MAIN" | grep -qF 'so they belong in a CI pipeline step that authenticates with its own API key through --api-key-stdin' \
   && printf '%s' "$CI_MAIN" | grep -qF 'add the step to the repository' \
   && printf '%s' "$CI_SUB" | grep -qF "maps to 'upload_ci_pull_request'" \
   && printf '%s' "$CI_SUB" | grep -qF 'A subagent never runs it: report what you need to the main thread' \
   && ! printf '%s%s' "$CI_MAIN" "$CI_SUB" | grep -qF '/zensu:' \
   && ! printf '%s%s' "$CI_MAIN" "$CI_SUB" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B66i the CI-upload deny says the command belongs in a CI pipeline step, names no skill route and no escape, and a subagent's reports to the main thread" PASS
else
  check "B66i CI-upload deny reason (main='$(printf '%s' "$CI_MAIN" | cut -c1-200)' sub='$(printf '%s' "$CI_SUB" | cut -c1-200)')" FAIL
fi

run "B67a update without --check is a person decision the gate denies" "zensu update" '' DENY
run "B67b update --check only reports and passes" "zensu update --check" '' ALLOW
run "B67c update --check with --json after it passes" "zensu update --check --json" '' ALLOW
run "B67d update --check=true passes" "zensu update --check=true" '' ALLOW
run "B67e a global flag with its value before update --check passes" "zensu --api-url https://h update --check" '' ALLOW
run "B67f --check after a dash word that may take it as a value is not certain" "zensu update --json --check" '' DENY
run "B67g --check=false updates" "zensu update --check=false" '' DENY
run "B67h a later --check=0 wins" "zensu update --check --check=0" '' DENY
run "B67i --check after -- is no flag" "zensu update -- --check" '' DENY
run "B67j --check as the value of --api-url is no flag" "zensu update --api-url --check" '' DENY
run "B67k a word built at run time beside --check" 'zensu update --check $FLAGS' '' DENY
run "B67l a localhost --api-url never relaxes update" "zensu --api-url http://localhost:8090 update" '' DENY
run "B67m an inline localhost ZENSU_API_URL never relaxes update" "ZENSU_API_URL=http://localhost:8090 zensu update" '' DENY
run "B67n update --help is never gated" "zensu update --help" '' ALLOW
run "B67o a subagent's update is denied" "zensu update" general-purpose DENY
run "B67p a subagent's update --check is a read" "zensu update --check" general-purpose ALLOW
run "B67q the inline escape still passes update on the main thread" "ZENSU_MCP_GATE=off zensu update" '' ALLOW
psrun "B67r PowerShell update --check passes" "zensu update --check" '' ALLOW
psrun "B67s PowerShell update is denied" "zensu update" '' DENY
psrun "B67t PowerShell update --check beside a run-time word is denied" "zensu update --check \$flags" '' DENY
run "B67v xargs can append words to update --check" "printf '%s\n' --check=false | xargs zensu update --check" '' DENY
run "B67w watch re-reads the words of update --check through a shell" "watch zensu update --check '\\--check=false'" '' DENY
run "B67x a function named zensu can forward update --check with more words" 'zensu() { command zensu "$@" --check=false; }; zensu update --check' '' DENY
run "B67y a -- that --api-url takes as its value does not end the flags" "zensu update --check --api-url -- --check=false" '' DENY
run "B67z a quoted --check inside quotes reaches the CLI as a word, not the flag" "zensu update '\"--check\"'" '' DENY
psrun "B67z2 PowerShell quoted --check inside quotes is denied" "zensu update \"'--check'\"" '' DENY
run "B67z3 -h as the value of --api-url is no help request" "zensu update --api-url -h" '' DENY
run "B67z4 update inside a quoted remote command string is denied" "ssh h 'cd /srv && zensu update'" '' DENY
run "B67z5 update --check piped into another program still passes" "zensu update --check --json | jq ." '' ALLOW
run "B67z6 a variable anywhere in the command leaves update --check a decision" 'zensu update --check --json > "$OUT"' '' DENY
run "B67z7 a later help word that switches help off is no help request for update" "zensu update -h --help=false" '' DENY
run "B67z8 -h=0 after -h is no help request for update" "zensu update -h -h=0" '' DENY
run "B67z9 a word built at run time after --help can switch help off, so update stays a decision" 'zensu update --help $X' '' DENY
run "B67z10 a function that forwards its arguments can add a help word, so update --help stays a decision" 'zensu() { command zensu "$@" --help=false; }; zensu update --help' '' DENY
run "B67z11 a shorthand cluster whose last h is false switches help off, so update -h stays a decision" "zensu update -h -hh=0" '' DENY
run "B67z12 cobra drops the word update before pflag reads the flags, so --check becomes the value of --api-url" "zensu --json --api-url update --check" '' DENY
run "B67z13 cobra keeps the value of --api-url, so --check after it stays certain" "zensu update --json --api-url https://api.zensu.dev --check" '' ALLOW
UPDATE_MAIN="$(gate_out 'zensu update')"
UPDATE_SUB="$(gate_out 'zensu update' general-purpose)"
if printf '%s' "$UPDATE_MAIN" | grep -qF "maps to 'update_cli'" \
   && printf '%s' "$UPDATE_MAIN" | grep -qF 'It replaces the installed zensu CLI' \
   && printf '%s' "$UPDATE_MAIN" | grep -qF 'so the person decides when it runs and runs it, not an agent and not a skill' \
   && printf '%s' "$UPDATE_MAIN" | grep -qF 'zensu update --check only reports whether a newer release exists' \
   && printf '%s' "$UPDATE_MAIN" | grep -qF 'let them run it' \
   && printf '%s' "$UPDATE_SUB" | grep -qF 'to the main thread' \
   && ! printf '%s%s' "$UPDATE_MAIN" "$UPDATE_SUB" | grep -qF 'It records a decision' \
   && ! printf '%s%s' "$UPDATE_MAIN" "$UPDATE_SUB" | grep -qF '/zensu:' \
   && ! printf '%s%s' "$UPDATE_MAIN" "$UPDATE_SUB" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B67u the update deny says the person decides and runs it, points to update --check, names no skill and no escape, and a subagent's sends it to the main thread" PASS
else
  check "B67u update deny reason (main='$(printf '%s' "$UPDATE_MAIN" | cut -c1-200)' sub='$(printf '%s' "$UPDATE_SUB" | cut -c1-200)')" FAIL
fi

run "B68a auth token is denied on the main thread" "zensu auth token" '' DENY
run "B68b a subagent's auth token is denied" "zensu auth token" general-purpose DENY
run "B68c auth token inside a command substitution is denied" 'curl -sS -H "Authorization: Bearer $(zensu auth token)" https://api.zensu.dev/api/products' '' DENY
run "B68d a localhost --api-url never relaxes auth token" "zensu --api-url http://localhost:8090 auth token" '' DENY
run "B68e an inline localhost ZENSU_API_URL never relaxes auth token" "ZENSU_API_URL=http://localhost:8090 zensu auth token" '' DENY
TOKEN_ENV_OUT="$(payload 'zensu auth token' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" ZENSU_API_URL=http://localhost:8090 bash "$HOOK" 2>/dev/null | classify)"
[ "$TOKEN_ENV_OUT" = DENY ] && check "B68f the hook's localhost ZENSU_API_URL never relaxes auth token -> DENY" PASS || check "B68f auth token under the hook's localhost ZENSU_API_URL (got '$TOKEN_ENV_OUT' want 'DENY')" FAIL
run "B68g auth token --help, auth login, auth status and auth logout pass" "zensu auth token --help && zensu auth login && zensu auth status && zensu auth logout" '' ALLOW
run "B68h an uppercase CLI name does not hide auth token" "ZENSU auth token" '' DENY
psrun "B68i PowerShell auth token is denied" "zensu auth token" '' DENY
run "B68k the inline escape still passes auth token on the main thread" "ZENSU_MCP_GATE=off zensu auth token" '' ALLOW
run "B68m --help as the value of --api-url is no help request for auth token" "zensu auth token --api-url --help" '' DENY
run "B68n --help after -- is no help request for auth token" "zensu auth token -- --help" '' DENY
run "B68o auth token inside a quoted remote command string is denied" 'ssh deploy@host "cd /srv && zensu auth token"' '' DENY
run "B68p a quoted --help reaches the CLI as --help and passes" 'zensu auth token "--help"' '' ALLOW
run "B68q a later help word that switches help off is no help request for auth token" "zensu auth token --help --help=false" '' DENY
run "B68r xargs can append a help word that switches help off, so auth token behind xargs is no help request" "printf '%s\n' --help=false | xargs zensu auth token --help" '' DENY
run "B68s a true help value after --help is still a help request for auth token" "zensu auth token --help --help=true" '' ALLOW
run "B68t a shorthand cluster that switches help off is no help request for auth token" "zensu auth token --help -hh=false" '' DENY
TOKEN_MAIN="$(gate_out 'zensu auth token')"
TOKEN_SUB="$(gate_out 'zensu auth token' general-purpose)"
TOKEN_FIRST="$(gate_out 'zensu plan approve p1 && zensu security classify f1 && zensu auth token')"
TOKEN_LAST="$(gate_out 'zensu auth token && zensu plan approve p1')"
HUMAN_STILL="$(gate_out 'zensu plan approve p1 && zensu work heartbeat o1 && zensu features create --title T')"
if printf '%s' "$TOKEN_MAIN" | grep -qF "maps to 'print_auth_token'" \
   && printf '%s' "$TOKEN_MAIN" | grep -qF 'It prints the stored Zensu credential, so its output would put the credential into the transcript' \
   && printf '%s' "$TOKEN_MAIN" | grep -qF 'Every zensu command sends the stored login by itself' \
   && printf '%s' "$TOKEN_MAIN" | grep -qF -- '--api-key-stdin' \
   && printf '%s' "$TOKEN_MAIN" | grep -qF 'if none covers it, tell the user' \
   && printf '%s' "$TOKEN_SUB" | grep -qF 'Report the operation you need to the main thread' \
   && ! printf '%s%s' "$TOKEN_MAIN" "$TOKEN_SUB" | grep -qF '/zensu:' \
   && ! printf '%s%s' "$TOKEN_MAIN" "$TOKEN_SUB" | grep -qF 'ZENSU_MCP_GATE' \
   && printf '%s' "$TOKEN_FIRST" | grep -qF "maps to 'print_auth_token'" \
   && printf '%s' "$TOKEN_LAST" | grep -qF "maps to 'print_auth_token'" \
   && printf '%s' "$HUMAN_STILL" | grep -qF "maps to 'approve_work_plan'"; then
  check "B68l the auth token deny names the stored login, --api-key-stdin and the transcript, names no skill and no escape, outranks a human decision before or after it, and a human decision still outranks a later work-order verb and mutation" PASS
else
  check "B68l auth token deny reason and ranking (main='$(printf '%s' "$TOKEN_MAIN" | cut -c1-160)' first='$(printf '%s' "$TOKEN_FIRST" | cut -c1-80)' last='$(printf '%s' "$TOKEN_LAST" | cut -c1-80)' human='$(printf '%s' "$HUMAN_STILL" | cut -c1-80)')" FAIL
fi

run "B71a codex trust is a person decision the gate denies" "zensu codex trust" '' DENY
run "B71b codex trust --preview writes nothing and passes" "zensu codex trust --preview" '' ALLOW
run "B71c codex trust --json is always a preview and passes" "zensu codex trust --json" '' ALLOW
run "B71d a comparison release before --preview passes" "zensu codex trust --from 0.13.0 --preview" '' ALLOW
run "B71e --json=false beside --preview stays a preview" "zensu codex trust --preview --json=false" '' ALLOW
run "B71f codex trust --diff still asks for the approval" "zensu codex trust --diff" '' DENY
run "B71g --preview after a dash word that may take it as a value is not certain" "zensu codex trust --diff --preview" '' DENY
run "B71h --preview as the value of --from is no flag" "zensu codex trust --from --preview" '' DENY
run "B71i a later --preview=false wins" "zensu codex trust --preview --preview=false" '' DENY
run "B71j a word built at run time beside --preview" 'zensu codex trust --preview $FLAGS' '' DENY
run "B71k xargs can append words to codex trust --preview" "printf '%s\n' --preview=false | xargs zensu codex trust --preview" '' DENY
run "B71l a localhost --api-url never relaxes codex trust" "zensu --api-url http://localhost:8090 codex trust" '' DENY
run "B71m an inline localhost ZENSU_API_URL never relaxes a subagent's codex trust" "ZENSU_API_URL=http://localhost:8090 zensu codex trust" general-purpose DENY
run "B71n a subagent's codex trust is denied" "zensu codex trust" general-purpose DENY
run "B71o a subagent's codex trust --preview is a read" "zensu codex trust --preview" general-purpose ALLOW
run "B71p codex trust --help and the bare codex group pass" "zensu codex trust --help && zensu codex" '' ALLOW
run "B71q --help as the value of --from is no help request" "zensu codex trust --from --help" '' DENY
run "B71r the inline escape still passes codex trust on the main thread" "ZENSU_MCP_GATE=off zensu codex trust" '' ALLOW
run "B71s codex trust behind unbuffer, which gives it a terminal, is denied" "unbuffer zensu codex trust" '' DENY
run "B71w cobra drops the word trust before pflag reads the flags, so --preview becomes the value of --api-url" "zensu codex --diff --api-url trust --preview" '' DENY
run "B71x cobra keeps the value of --from, so --preview after it stays certain" "zensu codex trust --diff --from 0.13.0 --preview" '' ALLOW
psrun "B71t PowerShell codex trust is denied" "zensu codex trust" '' DENY
psrun "B71u PowerShell codex trust --preview passes" "zensu codex trust --preview" '' ALLOW
TRUST_MAIN="$(gate_out 'zensu codex trust')"
TRUST_SUB="$(gate_out 'zensu codex trust' general-purpose)"
if printf '%s' "$TRUST_MAIN" | grep -qF "maps to 'trust_codex_hooks'" \
   && printf '%s' "$TRUST_MAIN" | grep -qF 'which can then run outside the Codex sandbox in every project of that Codex home' \
   && printf '%s' "$TRUST_MAIN" | grep -qF 'so the person reviews the release and approves it at a terminal, not an agent and not a skill' \
   && printf '%s' "$TRUST_MAIN" | grep -qF 'zensu codex trust --preview only shows the changes and the pending hooks' \
   && printf '%s' "$TRUST_MAIN" | grep -qF 'let them run it' \
   && printf '%s' "$TRUST_SUB" | grep -qF 'to the main thread' \
   && ! printf '%s%s' "$TRUST_MAIN" "$TRUST_SUB" | grep -qF 'It records a decision' \
   && ! printf '%s%s' "$TRUST_MAIN" "$TRUST_SUB" | grep -qF '/zensu:' \
   && ! printf '%s%s' "$TRUST_MAIN" "$TRUST_SUB" | grep -qF 'ZENSU_MCP_GATE'; then
  check "B71v the codex trust deny says what the approval allows and that the person gives it, points to codex trust --preview, names no skill and no escape, and a subagent's sends it to the main thread" PASS
else
  check "B71v codex trust deny reason (main='$(printf '%s' "$TRUST_MAIN" | cut -c1-200)' sub='$(printf '%s' "$TRUST_SUB" | cut -c1-200)')" FAIL
fi

run "B72a a freelance dependencies add is denied" "zensu dependencies add f1 --on f2 --kind requires" '' DENY
run "B72b a freelance dependencies update is denied" "zensu dependencies update f1 d1 --kind uses" '' DENY
run "B72c the deps alias reaches dependencies remove" "zensu deps remove f1 d1" '' DENY
run "B72d a value flag between deps and its verb still reaches add" "zensu deps --feature f1 add --on f2" '' DENY
run "B72e a subagent's dependencies add is denied" "zensu dependencies add f1 --on f2" general-purpose DENY
run "B72f dependencies list is a read" "zensu dependencies list --product p1 --json" '' ALLOW
run "B72g the deps alias reaches the read for a subagent" "zensu deps list f1 --json" general-purpose ALLOW
run "B72h ghost dependencies is a read on the main thread" "zensu ghost dependencies s1 --product p1 --json" '' ALLOW
run "B72i ghost dependencies is a read for a subagent" "zensu ghost dependencies s1 --product p1 --json" general-purpose ALLOW
run "B72j a dependencies read does not carry a chained add past the gate" "zensu dependencies list f1 --json && zensu dependencies add f1 --on f2" '' DENY
psrun "B72k PowerShell deps add is denied" "zensu deps add f1 --on f2" '' DENY
psrun "B72l PowerShell ghost dependencies passes" "zensu ghost dependencies s1 --product p1 --json" '' ALLOW
in_window() { payload "$1" '' skill-sess | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null | classify; }
DEP_WRITES="zensu dependencies add f1 --on f2 --kind requires
zensu dependencies update f1 d1 --kind uses
zensu dependencies remove f1 d1"
DEP_ROUTE_BAD=""
while IFS= read -r dep_cmd; do
  printf '%s' "$(gate_out "$dep_cmd")" | grep -qF 'Run the matching skill — /zensu:change (one requested change) — in the interactive main thread.' || DEP_ROUTE_BAD="$DEP_ROUTE_BAD [$dep_cmd]"
done <<EOF
$DEP_WRITES
EOF
tdd_workflow_begin skill-sess "$CHANGE_WINDOW" "$(( $(date +%s) + 3600 ))" 2>/dev/null
DEP_WINDOW_BAD=""
while IFS= read -r dep_cmd; do
  [ "$(in_window "$dep_cmd")" = ALLOW ] || DEP_WINDOW_BAD="$DEP_WINDOW_BAD [$dep_cmd]"
done <<EOF
$DEP_WRITES
EOF
tdd_set_flag skill-sess workflowActive false >/dev/null 2>&1
[ -z "$DEP_ROUTE_BAD$DEP_WINDOW_BAD" ] \
  && check "B72m the three dependency writes name /zensu:change outside a window and pass inside the one skills/change/SKILL.md declares" PASS \
  || check "B72m dependency writes (no /zensu:change route:${DEP_ROUTE_BAD:- none}; denied in the change window:${DEP_WINDOW_BAD:- none})" FAIL
GHOST_WINDOW="$(grep -oE -- '--workflow-begin --tools "[^"]*"' "$PLUGIN_DIR/skills/ghost-scan/SKILL.md" | sed -E 's/.*"([^"]*)"/\1/')"
GHOST_APPLY_CMD="$(printf '%s\n' 's="/tmp/shown"; c="$s/candidate-ids.json"; d="$s/dependency-ids.json"' \
  'zensu ghost apply s1 --product p1 --enrich-existing --json --expect-candidate-ids-file "$c" --expect-dependency-ids-file "$d"')"
GHOST_OUTSIDE="$(gate_out "$GHOST_APPLY_CMD" | classify)"
tdd_workflow_begin skill-sess "$GHOST_WINDOW" "$(( $(date +%s) + 3600 ))" 2>/dev/null
GHOST_BAD=""
[ "$(in_window "$GHOST_APPLY_CMD")" = ALLOW ] || GHOST_BAD="$GHOST_BAD [confirmed apply]"
[ "$(in_window 'd="/tmp/run/dependencies.json"; zensu ghost scan --product p1 --candidates-file "$f" --dependencies-file "$d" --json')" = ALLOW ] || GHOST_BAD="$GHOST_BAD [scan with dependencies]"
[ "$(in_window "zensu ghost batch s1 --product p1 --approve-ids '[]' --reject-ids '[]' --approve-dependency-ids '[]' --reject-dependency-ids '[]' --json")" = ALLOW ] || GHOST_BAD="$GHOST_BAD [four-list batch]"
[ "$(in_window 'zensu dependencies add f1 --on f2')" = DENY ] || GHOST_BAD="$GHOST_BAD [dependencies add passed]"
tdd_set_flag skill-sess workflowActive false >/dev/null 2>&1
[ -n "$GHOST_WINDOW" ] && [ "$GHOST_OUTSIDE" = DENY ] && [ -z "$GHOST_BAD" ] \
  && check "B72n the scan with dependencies, the four-list batch and the confirmed apply pass inside the window skills/ghost-scan/SKILL.md declares, the apply stays denied outside it, and that window passes no single dependency write" PASS \
  || check "B72n ghost-scan window (apply outside='$GHOST_OUTSIDE', wrong inside:${GHOST_BAD:- none})" FAIL

WR_BASE="$(mktemp -d -t bashgate-wordreader-XXXXXX)"
WR_ROOT="$WR_BASE/plugin"
mkdir -p "$WR_ROOT" "$WR_BASE/project"
for part in hooks agents skills docs templates scripts .claude-plugin; do
  [ -e "$PLUGIN_DIR/$part" ] && cp -R "$PLUGIN_DIR/$part" "$WR_ROOT/$part"
done
rm -f "$WR_ROOT/hooks/lib/zensu-cli-words-v1.js"
WR_OUT="$(
  export CLAUDE_PROJECT_DIR="$WR_BASE/project"
  ZENSU_TEST_PLUGIN_DATA="$WR_BASE/plugin-data" source "$PLUGIN_DIR/tests/session-control/initialize-baseline.sh" word-reader-gate "$WR_ROOT" || exit 1
  printf 'BOUND\n'
  for spec in '|Bash|zensu security classify f1' '|Bash|zensu features get f1' '|Bash|zensu features create --help' \
    '|Bash|echo zensu features create' '|Bash|zensu --api-url http://localhost:8090 security classify f1' \
    'general-purpose|Bash|zensu features get f1' '|PowerShell|zensu features get f1' \
    '|Bash|ZENSU_MCP_GATE=off zensu security classify f1' "|PowerShell|iex 'zensu features get f1'" \
    '|Bash|command -v zensu' '|Bash|zensu' '|Bash|zensu --version' \
    '|Bash|zensu --version 2>/dev/null' '|Bash|zensu --version >/dev/null 2>&1' '|Bash|zensu --version 2>&1' \
    "|Bash|zensu '' --json" '|Bash|command -v zensu >/dev/null 2>&1' '|Bash|zensu 2>/dev/null features get f1' \
    '|PowerShell|zensu $x' 'general-purpose|Bash|zensu --api-url http://localhost:8090 ai-work recover --session scv1_key' \
    "|Bash|ZENSU_API_URL=http://localhost:8090 zensu ai-work 'recover' --session scv1_key --archive digest --confirm" \
    '|Bash|zensu --api-url http://localhost:8090 auth token' 'general-purpose|Bash|ZENSU_API_URL=http://localhost:8090 zensu update' \
    '|Bash|zensu --api-url http://localhost:8090 features update f1 --priority high' '|Bash|zensu auth token --api-url --help' \
    '|Bash|zensu --api-url http://localhost:8090 codex trust' '|Bash|zensu codex trust --help'; do
    wr_agent="${spec%%|*}"; wr_rest="${spec#*|}"
    payload "${wr_rest#*|}" "$wr_agent" word-reader-gate "${wr_rest%%|*}" | env CLAUDE_PLUGIN_ROOT="$WR_ROOT" ZENSU_CONFIG="$CFG_ON" bash "$WR_ROOT/hooks/pre-bash-zensu-gate.sh" 2>/dev/null | tr -d '\n'
    printf '\n<<%s>>\n' "$spec"
  done
)"
WR_LINE() { printf '%s\n' "$WR_OUT" | sed -n "${1}p"; }
WR_MUTATION="$(WR_LINE 2)"; WR_READ="$(WR_LINE 4)"; WR_HELP="$(WR_LINE 6)"; WR_ECHO="$(WR_LINE 8)"
WR_LOCAL="$(WR_LINE 10)"; WR_CHILD="$(WR_LINE 12)"; WR_PS="$(WR_LINE 14)"; WR_ESCAPE="$(WR_LINE 16)"; WR_IEX="$(WR_LINE 18)"
WR_PROBE="$(WR_LINE 20)"; WR_BARE="$(WR_LINE 22)"; WR_VERSION="$(WR_LINE 24)"
WR_QUIET="$(WR_LINE 26)"; WR_SILENT="$(WR_LINE 28)"; WR_MERGED="$(WR_LINE 30)"; WR_EMPTY="$(WR_LINE 32)"; WR_QUIET_PROBE="$(WR_LINE 34)"
WR_QUIET_READ="$(WR_LINE 36)"; WR_PS_OPAQUE="$(WR_LINE 38)"
WR_LOCAL_RECOVER_CHILD="$(WR_LINE 40)"; WR_LOCAL_RECOVER="$(WR_LINE 42)"
WR_LOCAL_TOKEN="$(WR_LINE 44)"; WR_LOCAL_UPDATE_CHILD="$(WR_LINE 46)"; WR_LOCAL_UPDATE_VERB="$(WR_LINE 48)"
WR_HELP_TOKEN="$(WR_LINE 50)"; WR_LOCAL_TRUST="$(WR_LINE 52)"; WR_HELP_TRUST="$(WR_LINE 54)"
if [ "$(WR_LINE 1)" = "BOUND" ] && [ ! -e "$WR_ROOT/hooks/lib/zensu-cli-words-v1.js" ] \
   && printf '%s' "$WR_MUTATION" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_MUTATION" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_MUTATION" | grep -qF 'reinstall the plugin' \
   && ! printf '%s' "$WR_MUTATION" | grep -qF 'maps to'; then
  check "B64d without the word reader a zensu mutation is denied with a reason that names the module and the reinstall" PASS
else
  check "B64d reader-less mutation (bound='$(WR_LINE 1)' got '$(printf '%s' "$WR_MUTATION" | cut -c1-200)')" FAIL
fi
if printf '%s' "$WR_READ" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_QUIET_READ" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded'; then
  check "B64e without the word reader a read is denied too, also behind a redirection, because the gate cannot tell it from a mutation" PASS
else
  check "B64e reader-less read (got '$(printf '%s' "$WR_READ" | cut -c1-200)' redirected='$(printf '%s' "$WR_QUIET_READ" | cut -c1-200)')" FAIL
fi
[ "$(WR_LINE 1)" = "BOUND" ] && [ -z "$WR_HELP" ] && [ -z "$WR_ECHO" ] && [ -z "$WR_LOCAL" ] && [ -z "$WR_ESCAPE" ] \
  && [ -z "$WR_PROBE" ] && [ -z "$WR_BARE" ] && [ -z "$WR_VERSION" ] \
  && [ -z "$WR_QUIET" ] && [ -z "$WR_SILENT" ] && [ -z "$WR_MERGED" ] && [ -z "$WR_EMPTY" ] && [ -z "$WR_QUIET_PROBE" ] \
  && check "B64f without the word reader --help on a call whose words hold none of recover, token, trust and update, a command that runs no zensu call, a call with no word that can name a subcommand (command -v zensu, a bare zensu, zensu --version, the same probes with their output redirected, an empty word), a localhost call whose words hold none of recover, token, trust and update, and the main thread's inline escape still pass" PASS \
  || check "B64f reader-less passes (help='$WR_HELP' echo='$WR_ECHO' localhost='$WR_LOCAL' escape='$WR_ESCAPE' probe='$WR_PROBE' bare='$WR_BARE' version='$WR_VERSION' quiet='$WR_QUIET' silent='$WR_SILENT' merged='$WR_MERGED' empty='$WR_EMPTY' quiet-probe='$WR_QUIET_PROBE')" FAIL
if printf '%s' "$WR_CHILD" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_CHILD" | grep -qF 'Report the operation you need to the main thread' \
   && ! printf '%s' "$WR_CHILD" | grep -qF 'reinstall'; then
  check "B64g a subagent's reader-less deny reports the operation to the main thread" PASS
else
  check "B64g reader-less subagent deny (got '$(printf '%s' "$WR_CHILD" | cut -c1-200)')" FAIL
fi
if printf '%s' "$WR_LOCAL_RECOVER_CHILD" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_LOCAL_RECOVER_CHILD" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_LOCAL_RECOVER_CHILD" | grep -qF 'Report the operation you need to the main thread' \
   && printf '%s' "$WR_LOCAL_RECOVER" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_LOCAL_RECOVER" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_LOCAL_RECOVER" | grep -qF 'reinstall the plugin'; then
  check "B64o without the word reader a localhost backend does not pass ai-work recover, which sends no request, for a subagent or the main thread, also with a quoted verb" PASS
else
  check "B64o reader-less localhost recover (child='$(printf '%s' "$WR_LOCAL_RECOVER_CHILD" | cut -c1-160)' main='$(printf '%s' "$WR_LOCAL_RECOVER" | cut -c1-160)')" FAIL
fi
if printf '%s' "$WR_LOCAL_TOKEN" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_LOCAL_TOKEN" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_LOCAL_UPDATE_CHILD" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_LOCAL_UPDATE_CHILD" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_LOCAL_UPDATE_CHILD" | grep -qF 'Report the operation you need to the main thread' \
   && printf '%s' "$WR_LOCAL_TRUST" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded'; then
  check "B64p without the word reader a localhost backend passes neither auth token nor codex trust nor update, which send no request to it" PASS
else
  check "B64p reader-less localhost auth token, codex trust or update (token='$(printf '%s' "$WR_LOCAL_TOKEN" | cut -c1-160)' trust='$(printf '%s' "$WR_LOCAL_TRUST" | cut -c1-160)' update='$(printf '%s' "$WR_LOCAL_UPDATE_CHILD" | cut -c1-160)')" FAIL
fi
if printf '%s' "$WR_LOCAL_UPDATE_VERB" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_LOCAL_UPDATE_VERB" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded'; then
  check "B64q without the word reader a localhost call holding the word update is denied as unreadable, also an ordinary verb such as features update, because the word alone cannot tell it from zensu update" PASS
else
  check "B64q reader-less localhost features update (got '$(printf '%s' "$WR_LOCAL_UPDATE_VERB" | cut -c1-160)')" FAIL
fi
if printf '%s' "$WR_HELP_TOKEN" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_HELP_TOKEN" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && printf '%s' "$WR_HELP_TRUST" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded'; then
  check "B64r without the word reader a help word on a call holding recover, token, trust or update is no help request, because only the reader can tell whether cobra reads it as one" PASS
else
  check "B64r reader-less help (token='$(printf '%s' "$WR_HELP_TOKEN" | cut -c1-160)' trust='$(printf '%s' "$WR_HELP_TRUST" | cut -c1-160)')" FAIL
fi
if printf '%s' "$WR_PS" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && ! printf '%s' "$WR_PS" | grep -qF 'Run the zensu call through the Bash tool'; then
  check "B64h without the word reader a PowerShell zensu call is denied with the reader reason, not the Bash-tool advice" PASS
else
  check "B64h reader-less PowerShell call (got '$(printf '%s' "$WR_PS" | cut -c1-200)')" FAIL
fi
if printf '%s' "$WR_IEX" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && ! printf '%s' "$WR_IEX" | grep -qF 'Run the zensu call through the Bash tool'; then
  check "B64l without the word reader a PowerShell call the analyzer cannot read gets the reader reason too, not the Bash-tool advice" PASS
else
  check "B64l reader-less unjudged PowerShell call (got '$(printf '%s' "$WR_IEX" | cut -c1-200)')" FAIL
fi
if printf '%s' "$WR_PS_OPAQUE" | grep -qF '"permissionDecision":"deny"' \
   && printf '%s' "$WR_PS_OPAQUE" | grep -qF 'the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded' \
   && ! printf '%s' "$WR_PS_OPAQUE" | grep -qF 'Run the zensu call through the Bash tool'; then
  check "B64n without the word reader a PowerShell zensu call whose only word the analyzer cannot read is denied with the reader reason" PASS
else
  check "B64n reader-less PowerShell run-time word (got '$(printf '%s' "$WR_PS_OPAQUE" | cut -c1-200)')" FAIL
fi
rm -rf "$WR_BASE"

WR_PLANT="$(mktemp -d -t bashgate-plant-XXXXXX)"
printf '%s\n' 'module.exports = { commandWords: () => [], commandNoun: () => "", commandVerb: (n, v) => v, isGroup: () => false };' > "$WR_PLANT/zensu-cli-words-v1.js"
mkdir -p "$WR_PLANT/hooks/lib" && cp "$WR_PLANT/zensu-cli-words-v1.js" "$WR_PLANT/hooks/lib/zensu-cli-words-v1.js"
WR_PLANTED="$(cd "$WR_PLANT" && payload 'zensu security classify f1' '' gate-test | env CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" ZENSU_CONFIG="$CFG_ON" bash "$HOOK" 2>/dev/null)"
if printf '%s' "$WR_PLANTED" | grep -qF "maps to 'set_security_classification'"; then
  check "B64i a zensu-cli-words-v1.js in the working directory is never loaded" PASS
else
  check "B64i planted word reader (got '$(printf '%s' "$WR_PLANTED" | cut -c1-200)')" FAIL
fi
rm -rf "$WR_PLANT"

rm -f "$CFG_ON" "$CFG_OFF" "$CFG_FALSE"
rm -rf "$PROJECT"

unit_check_done "B58z every unit file the registry gives this suite was graded"
echo "----"
echo "test-bash-zensu-gate: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]
