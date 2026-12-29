#!/bin/bash
# pre-bash-zensu-gate.sh — PreToolUse(Bash) write-gate for the typed `zensu` CLI.
#
# Re-home of pre-mcp-zensu-gate.sh: same decision order, new trigger surface.
# Instead of intercepting `mcp__plugin_zensu_zensu__*` tool calls, it parses the
# Bash command for `zensu <noun> <verb>`
# invocations, maps each to its canonical tool name (hooks/lib/zensu-cli-map.sh),
# and classifies it through the same SoT (hooks/lib/zensu-mcp-tools.sh). Reads
# and unknown subcommands pass; a mutation run freelance on the main thread is
# DENIED unless a Zensu skill workflow declared it active.
#
# Scoped to its actual threat model — a low-context agent writing to the real
# tracked product — so it deliberately does NOT fire on: reads and `--help`/`-h`
# (how an agent *gains* the context the gate wants), the explicit per-command
# `ZENSU_MCP_GATE=off` prefix of a main-thread command, or a write whose target backend
# (`--api-url` flag / `ZENSU_API_URL` env) is localhost — a throwaway dev/test DB
# where the dedup/journey/classification conventions are meaningless. A call read
# as --help/-h, or as a localhost call to a verb that sends a request, leaves
# before the bind unless it carries the inline prefix; a read or a prefixed call
# passes only once the session binds, and a PowerShell call it cannot judge is denied.
#
# This is a convention-nudge, not an airtight boundary: once the CLI's OAuth
# token is cached on disk an agent can curl the API directly. The gate enforces
# the Zensu workflow conventions (dedup, journeys, baseline revisions, security
# classification, release-readiness), not a security control — same role, and
# same `ZENSU_MCP_GATE=off` / `hooks.mcpGate:false` escape, as the MCP gate it
# replaces (the env/config knob name is kept for backward compatibility).
set -u

_ZENSU_EXECUTED_PLUGIN_ROOT="$(case "$0" in (*/*) cd "${0%/*}/../.." ;; (*) cd ../.. ;; esac && pwd -P)" || exit 2
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
  _ZENSU_DECLARED_PLUGIN_ROOT="$(cd -P -- "$CLAUDE_PLUGIN_ROOT" 2>/dev/null && pwd -P)" || {
    echo "zensu: inherited CLAUDE_PLUGIN_ROOT does not match the executing plugin" >&2
    exit 2
  }
  if [ "$_ZENSU_DECLARED_PLUGIN_ROOT" != "$_ZENSU_EXECUTED_PLUGIN_ROOT" ]; then
    echo "zensu: inherited CLAUDE_PLUGIN_ROOT does not match the executing plugin" >&2
    exit 2
  fi
fi
CLAUDE_PLUGIN_ROOT="$_ZENSU_EXECUTED_PLUGIN_ROOT"
unset _ZENSU_EXECUTED_PLUGIN_ROOT _ZENSU_DECLARED_PLUGIN_ROOT

command -v node >/dev/null 2>&1 || exit 0

{ INPUT="$(cat 2>/dev/null || true)"; } 2>/dev/null

# Parse the Bash command into zensu invocations. Emits one line per invocation,
# tab-separated "<noun>\t<verb>\t<third word>". Emits nothing — so the
# gate is a no-op — when the command runs no `zensu` CLI binary. Anchoring on the
# known noun set makes flag values (e.g. an --api-url argument) immune to being
# misread as a subcommand, and basename=="zensu" keeps `bash .../zensu-log.sh`
# and `.zensu/...` paths from ever matching.
INVOCATIONS="$(if cd -P -- "${CLAUDE_PLUGIN_ROOT}/hooks/lib" 2>/dev/null; then ZPS=./powershell-command-v1.js; ZBACKEND=./zensu-cli-backend-v1.js; ZCW=./zensu-cli-words-v1.js; else ZPS=; ZBACKEND=; ZCW=; fi; printf '%s' "$INPUT" | ZPS="$ZPS" ZBACKEND="$ZBACKEND" ZCW="$ZCW" ZAPI="${ZENSU_API_URL:-}" ZGUARD="${CLAUDE_PLUGIN_ROOT}/hooks/lib/subagent-shell-guard-v1.js" ZBIND="${CLAUDE_PLUGIN_ROOT}/hooks/lib/claude-hook-session-v1.js" node -e '
  let cmd = "", sub = false, ps = false, size = 0;
  try {
    const raw = require("fs").readFileSync(0);
    size = raw.length;
    const j = JSON.parse(raw.toString("utf8") || "{}");
    if (j.tool_input && typeof j.tool_input.command === "string") cmd = j.tool_input.command;
    sub = [j.agent_id, j.agent_type].some((v) => typeof v === "string" && v !== "");
    ps = j.tool_name === "PowerShell";
  } catch (_) { process.exit(0); }
  const joinLines = (text) => text.replace(/\\([\s\S])/g, (pair, next) => (next === "\n" ? "" : pair));
  const strip = (text) => text.replace(/\x24(?=[\x22\x27])/g, "").replace(/[\\\x22\x27]/g, "");
  const joined = joinLines(cmd);
  const plain = strip(joined);
  const NAMED = /(?:^|[^A-Za-z0-9_.-])zensu(?![A-Za-z0-9_-])/iu;
  const candidates = [cmd, plain, strip(cmd), strip(joinLines(cmd.replace(/(^|[\s;&|\x28])#[^\n]*/g, (comment, lead) => lead)))];
  if (!cmd || (!ps && !candidates.some((text) => NAMED.test(text)))) process.exit(0);
  let cap = 0;
  try { cap = require(process.env.ZBIND).MAX_PAYLOAD_BYTES; } catch (_) {}
  if (!ps && Number.isSafeInteger(cap) && cap > 0 && size > cap) {
    process.stdout.write("__oversized__\t" + size + "\t" + cap);
    process.exit(0);
  }
  const WRAP = new Set(["command","builtin","exec","env","sudo","nohup","nice","time"]);
  const out = new Set();
  const OPQ = String.fromCharCode(0);
  const UNJ = "__unjudged__\t";
  const UNR = "__unreadable__\t";
  let reader = null;
  try {
    const loaded = require(process.env.ZCW || "");
    if ([loaded.commandWords, loaded.commandNoun, loaded.commandVerb, loaded.isGroup, loaded.isLeaf, loaded.leafVerb, loaded.readFlag, loaded.helpRequested].every((f) => typeof f === "function")) reader = loaded;
  } catch (_) {}
  let backend = null;
  function lib() {
    if (backend === null) {
      try { backend = require(process.env.ZBACKEND || ""); } catch (_) { process.stdout.write("__nobackend__"); process.exit(3); }
    }
    return backend;
  }
  function couldNameSubcommand(word) {
    const w = lib().unquoted(word);
    if (w.indexOf(OPQ) !== -1) return true;
    return w !== "" && w[0] !== "-" && !/^[0-9]*[<>]/.test(w) && /[^0-9]/.test(w) && w.indexOf("/") === -1;
  }
  const NO_REQUEST = new Set(["ai-work\trecover", "auth\ttoken", "codex\ttrust", "update"]);
  const NO_REQUEST_VERBS = new Set(Array.from(NO_REQUEST, (form) => form.split("\t").pop()));
  function sendsNoRequest(rest) {
    if (!reader) return rest.some((word) => NO_REQUEST_VERBS.has(lib().unquoted(word)));
    const words = reader.commandWords(rest), noun = reader.commandNoun(words[0] || "");
    if (noun === "") return false;
    return NO_REQUEST.has(reader.isLeaf(noun) ? noun : noun + "\t" + reader.commandVerb(noun, (words[1] || "").split(/[\t\r\n]/)[0]));
  }
  function dynamicReadings(c) {
    if (!c.rest.some(lib().isDynamic)) return [];
    const skipped = c.rest.filter((t) => !lib().isDynamic(t)), consumed = [];
    for (let i = 0; i < c.rest.length; i++) {
      if (lib().isDynamic(c.rest[i])) { i++; continue; }
      consumed.push(c.rest[i]);
    }
    return [{ envp: c.envp, rest: skipped, derived: true, exact: c.exact === true }, { envp: c.envp, rest: consumed, derived: true, exact: c.exact === true }];
  }
  function tokenInvocations() {
    const found = [];
    const norm = joined.replace(/\x24\x28|[\x60\x28\x29]/g, ";");                      // $( backtick ( ) start a fresh command — treat as boundaries. Hex escapes keep literal ()/$ out of the bash $(...)-embedded node script so its paren counter stays balanced.
    for (const seg of norm.split(/\|\||&&|[;|\n&]/)) {
      const toks = seg.trim().split(/\s+/).filter(Boolean);
      let i = 0, base = "";
      const envp = {};
      for (;;) {
        while (i < toks.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(toks[i])) {       // capture env prefixes (VAR=val)
          const a = toks[i], eq = a.indexOf("=");
          envp[a.slice(0, eq)] = a.slice(eq + 1);
          i++;
        }
        if (i >= toks.length) break;
        const t = strip(toks[i]).toUpperCase().toLowerCase();
        if (WRAP.has(t)) { i++; continue; }                                        // skip transparent wrappers (command/env/sudo/…)
        base = t.split("/").pop().replace(/\.exe(?![\s\S])/, ""); break;          // resolved command basename
      }
      if (base !== "zensu") continue;                                              // command basename must be zensu
      for (const k of Object.keys(envp)) envp[k] = lib().unquoted(envp[k]);
      found.push({ envp, rest: toks.slice(i + 1) });
    }
    return found;
  }
  function psInvocations() {
    let found = null;
    try { found = require(process.env.ZPS || "").zensuInvocations(cmd); } catch (_) {}
    if (!found) found = { unjudged: /zensu/i.test(cmd.replace(/\x60/g, "")) ? "the PowerShell analyzer could not be loaded" : "", invocations: [] };
    if (found.unjudged) out.add(UNJ + String(found.unjudged).split(/[\t\r\n]/)[0]);
    return found.invocations;
  }
  let invocations = ps ? psInvocations() : tokenInvocations();
  let modeled = -1;
  if (!ps) try {
    const guard = require(process.env.ZGUARD);
    const walk = (platform) => guard.commandInvocations(cmd, { platform, foldNames: true })
      .filter((c) => (process.platform === "win32" ? c.name.slice(c.name.lastIndexOf("\\") + 1) : c.name) === "zensu")
      .map((c) => ({ envp: c.environment, rest: c.words, exact: true }));
    const walked = walk(process.platform), posix = process.platform === "win32" ? walk("linux") : [];
    modeled = walked.length;
    invocations = walked.concat(posix, invocations);
  } catch (_) {}
  const backendLocal = invocations.length === 0 ? null : lib().backendReading({ command: cmd, plain, tool: ps ? "PowerShell" : "Bash", invocations, apiUrl: process.env.ZAPI, modeled, zensuName: NAMED, platform: process.platform });
  invocations = invocations.concat(invocations.flatMap(dynamicReadings));
  let trusted;
  const plainCall = (rest) => !rest.some((word) => lib().isDynamic(word) || word.indexOf(OPQ) !== -1)
    && (trusted === undefined ? (trusted = lib().commandTrusted({ command: cmd, plain, tool: ps ? "PowerShell" : "Bash", modeled, zensuName: NAMED, platform: process.platform })) : trusted);
  for (const invocation of invocations) {
    const envp = invocation.envp, raw = ps ? invocation.rest.map((w) => w.toLowerCase()) : invocation.rest;
    const rest = ps || invocation.exact === true ? raw : lib().shellWords(raw).map(lib().unquoted);
    if (envp.ZENSU_MCP_GATE === "off" && !sub) {                                   // explicit per-command bypass (deliberate one-off) — reported as a ledger marker
      out.add("__bypass__\tZENSU_MCP_GATE");
      continue;
    }
    if ((rest.indexOf("--help") !== -1 || rest.indexOf("-h") !== -1) && (!sendsNoRequest(rest) || (reader && plainCall(rest) && reader.helpRequested(rest)))) continue;      // --help/-h is a read, never a mutation
    if (backendLocal(invocation) && !sendsNoRequest(rest)) continue;   // localhost/dev backend → conventions moot, not the tracked product
    if (!reader) { if (rest.some(couldNameSubcommand)) out.add(UNR + "the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded"); continue; }
    const found = reader.commandWords(rest), first = found[0] || "";
    if (ps && first.indexOf(OPQ) !== -1) { out.add(UNJ + "the noun of a zensu call is built at run time"); continue; }
    const noun = reader.commandNoun(first);
    if (!noun) continue;
    if (reader.isLeaf(noun)) {
      out.add(noun + "\t" + (plainCall(rest) ? reader.leafVerb(noun, rest) : "") + "\t");
      continue;
    }
    const verb = (found[1] || "").split(/[\t\r\n]/)[0], third = (found[2] || "").split(/[\t\r\n]/)[0];
    if (ps && verb.indexOf(OPQ) !== -1) { out.add(UNJ + "the verb of a zensu call is built at run time"); continue; }
    if (ps && third.indexOf(OPQ) !== -1 && reader.isGroup(noun, verb)) { out.add(UNJ + "the subcommand of a zensu call is built at run time"); continue; }
    const named = reader.commandVerb(noun, verb), flag = reader.readFlag(noun, named, rest);
    out.add(noun + "\t" + named + (flag !== "" && plainCall(rest) ? " " + flag : "") + "\t" + third.split(OPQ).join(""));
  }
  if (!reader && [...out].some((line) => line.startsWith(UNJ))) out.add(UNR + "the word reader hooks/lib/zensu-cli-words-v1.js could not be loaded");
  if (modeled === 0 && invocations.every((c) => !c.exact) && [...out].some((line) => line.indexOf("__") !== 0)) out.add("__textonly__");
  process.stdout.write([...out].join("\n"));
' 2>/dev/null)"
PARSE_STATUS=$?

field() {
  printf '%s' "$INPUT" | F="$1" node -e '
    try {
      const j = JSON.parse(require("fs").readFileSync(0, "utf8") || "{}");
      const v = j[process.env.F];
      process.stdout.write(typeof v === "string" ? v : "");
    } catch (_) { process.stdout.write(""); }
  ' 2>/dev/null
}

# No zensu CLI invocation at all (or unparseable) → not our concern, allow
# (fail-open, mirroring the MCP gate's empty/non-JSON behaviour). Inline
# bypasses still parse as __bypass__ marker lines, so a bypassed zensu segment
# never lands in this hot-path exit.
[ -z "$INVOCATIONS" ] && [ "$PARSE_STATUS" -eq 0 ] && exit 0

# Config-disabled gate has no decision point — nothing to bypass, nothing to
# ledger (kept ahead of the marker/escape handling so all Bash gates share the
# order).
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-config.sh"
zensu_hook_enabled mcpGate || exit 0

source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-session.sh"
case "$INVOCATIONS" in
  (__oversized__*)
    IFS="$(printf '\t')" read -r OVERSIZED_MARK OVERSIZED_BYTES OVERSIZED_CAP <<EOF
$INVOCATIONS
EOF
    zensu_emit_oversized_payload_deny "$OVERSIZED_BYTES" "$OVERSIZED_CAP" || zensu_emit_hook_session_deny
    exit 0
    ;;
esac
if ! zensu_bind_hook_session "$INPUT"; then
  # The two recognized commands are reachable in EVERY bind failure, not only the
  # two relaxable ones — including a record that exists and disagrees, which is
  # what a mid-session plugin upgrade produces. Denying them there put
  # /zensu:doctor behind the very defect it reports and left the repair
  # unreachable with it. Everything else in this branch denies as before.
  if zensu_doctor_allowed "$INPUT"; then
    exit 0
  fi
  # A deny still has to say WHY. The named-state ladder and its rationale live in
  # zensu_emit_named_bind_deny (hooks/lib/zensu-session.sh). This gate names no
  # fallback scope, so an unnamed state gets the generic deny.
  zensu_emit_named_bind_deny "$INPUT"
  exit 0
fi

# Bypass ledger: escapes stay free, but while a build session is active the
# opt-out is recorded to chain state (fail-open, gate name only). Inline
# escapes are reported by the embedded parser itself (__bypass__ marker lines
# in INVOCATIONS) — the one code path that decides the bypass — so quoted
# spellings, mixed commands, and mere textual mentions all behave correctly.
# Recording is DEFERRED to the allow outcomes below: a command that ends up
# denied never executes, so it must not mint a ledger entry (deny wins over
# markers, same rule the source-write parser enforces).
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-tdd-phase.sh"

BYPASS_GATES="$(printf '%s\n' "$INVOCATIONS" | awk -F'\t' '$1=="__bypass__"{print $2}')"
INVOCATIONS="$(printf '%s\n' "$INVOCATIONS" | grep -v '^__bypass__')"
record_bypass_markers() {
  for gate in $BYPASS_GATES; do
    case "$gate" in
      ZENSU_MCP_GATE) tdd_record_bypass_payload "$INPUT" "$gate" 2>/dev/null || true ;;
    esac
  done
}

# Only markers, no real invocation left → allow.
[ -z "$INVOCATIONS" ] && [ "$PARSE_STATUS" -eq 0 ] && { record_bypass_markers; exit 0; }

source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-mcp-tools.sh"
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-cli-map.sh"

# Global env escape (applies regardless of which tool) — an allow outcome, so
# record env + any markers here.
[ "${ZENSU_MCP_GATE:-}" = "off" ] && { tdd_record_bypass_payload "$INPUT" ZENSU_MCP_GATE 2>/dev/null || true; record_bypass_markers; exit 0; }

SID_CURRENT="$(zensu_resolve_session_id "$(field session_id)" 2>/dev/null || true)"
AGENT_ID="$(field agent_id)"
AGENT_TYPE="$(field agent_type)"
TOOL_NAME="$(field tool_name)"
IS_SUBAGENT=false
if [ -n "$AGENT_ID" ] || [ -n "$AGENT_TYPE" ]; then
  IS_SUBAGENT=true
fi
UNJUDGED="$(printf '%s\n' "$INVOCATIONS" | awk -F'\t' '$1=="__unjudged__"{print $2; exit}')"
UNREADABLE="$(printf '%s\n' "$INVOCATIONS" | awk -F'\t' '$1=="__unreadable__"{print $2; exit}')"

# Returns 0 (allowed) only when the current hook payload session (or, when the
# payload omitted it, the exact exported Session Control key) owns a workflow
# declaring $1. Ambient CLAUDE_SESSION_ID is legacy introspection data and must
# never donate another session's authorization.
WORKFLOW_TOOLS=""
WORKFLOW_TOOLS_READ=false
tool_allowed_by_workflow() {
  local tool="$1" allowed
  [ -n "$SID_CURRENT" ] || return 1
  if [ "$WORKFLOW_TOOLS_READ" != true ]; then
    WORKFLOW_TOOLS="$(zensu_workflow_tools "$(tdd_state_file "$SID_CURRENT")")" || WORKFLOW_TOOLS=""
    WORKFLOW_TOOLS_READ=true
  fi
  while IFS= read -r allowed; do
    [ -n "$allowed" ] && [ "$allowed" = "$tool" ] && return 0
  done <<EOF
$WORKFLOW_TOOLS
EOF
  return 1
}

work_order_session_bound() {
  local hook_lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-work-order-hook.sh"
  [ -n "${ZENSU_SESSION_TOKEN:-}" ] || return 1
  [ -f "$hook_lib" ] && [ ! -L "$hook_lib" ] || return 1
  source "$hook_lib" 2>/dev/null || return 1
  [ "$(zensu_work_order_hook bound "$INPUT")" = bound ]
}

work_order_session_owns() {
  zensu_is_work_order_session_tool "$1" && work_order_session_bound
}

DENY_TOOL=""
while IFS="$(printf '\t')" read -r noun verb third; do
  [ -z "$noun" ] && continue
  TOOL="$(zensu_cli_to_tool "$noun" "$verb" "$third")"
  [ -z "$TOOL" ] && continue                          # unknown/neutral (auth login|logout|status, version) → allow
  if zensu_is_credential_tool "$TOOL"; then
    DENY_TOOL="$TOOL"; break
  fi
  zensu_is_read_tool "$TOOL" && continue              # read → allow
  zensu_is_mutation_tool "$TOOL" || continue          # not a known mutation → allow (safety)
  if [ "$IS_SUBAGENT" != true ]; then
    zensu_tool_in_list "$TOOL" "$ZENSU_AI_WORK_CAPTURE_TOOL_NAMES" && continue
    work_order_session_owns "$TOOL" && continue
    if ! zensu_is_human_decision_tool "$TOOL" && ! zensu_is_work_order_tool "$TOOL" && ! zensu_is_ci_upload_tool "$TOOL"; then
      tool_allowed_by_workflow "$TOOL" && continue    # workflow-driven → allow
    fi
  fi
  if zensu_is_human_decision_tool "$TOOL"; then
    zensu_is_human_decision_tool "$DENY_TOOL" || DENY_TOOL="$TOOL"
    continue
  fi
  zensu_is_human_decision_tool "$DENY_TOOL" && continue
  if [ -z "$DENY_TOOL" ] || { zensu_is_work_order_tool "$TOOL" && ! zensu_is_work_order_tool "$DENY_TOOL"; }; then
    DENY_TOOL="$TOOL"
  fi
done <<EOF
$INVOCATIONS
EOF

[ -z "$DENY_TOOL" ] && [ -z "$UNJUDGED" ] && [ -z "$UNREADABLE" ] && [ "$PARSE_STATUS" -eq 0 ] && { record_bypass_markers; exit 0; }

ALL_ROUTES="/zensu:change (one requested change), /zensu:bootstrap or /zensu:ghost-scan (onboarding), /zensu:implement (feature work), /zensu:security-review (classification/review)"
ROUTE_TEXT="/zensu:bootstrap or /zensu:ghost-scan (onboarding), /zensu:implement (feature work), /zensu:security-review (classification/review)"
route_text() {
  local routes skill label last="" group="" text=""
  routes="$(zensu_tool_routes "$1")" || return 0
  for skill in ${routes//,/ }; do
    case "$skill" in
      (change) label="one requested change" ;;
      (bootstrap|ghost-scan) label="onboarding" ;;
      (implement) label="feature work" ;;
      (security-review) label="classification/review" ;;
      (docs) label="documentation" ;;
      (pilot) label="the next step of a tracked feature" ;;
      (*) label="its own workflow" ;;
    esac
    if [ -n "$group" ] && [ "$label" = "$last" ]; then
      group="$group or /zensu:$skill"
    else
      [ -n "$group" ] && text="${text:+$text, }$group ($last)"
      group="/zensu:$skill"
      last="$label"
    fi
  done
  [ -n "$group" ] && ROUTE_TEXT="${text:+$text, }$group ($last)"
  return 0
}
[ -n "$DENY_TOOL" ] && route_text "$DENY_TOOL"

if [ "$PARSE_STATUS" -ne 0 ] && [ "$INVOCATIONS" = "__nobackend__" ] && [ "$IS_SUBAGENT" = true ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate could not read it: hooks/lib/zensu-cli-backend-v1.js could not be loaded, so the plugin installation is damaged. Do not retry this command. Report the damaged installation to the main thread."
elif [ "$PARSE_STATUS" -ne 0 ] && [ "$INVOCATIONS" = "__nobackend__" ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate could not read it: hooks/lib/zensu-cli-backend-v1.js could not be loaded, so the plugin installation is damaged. Until it loads, every command with a zensu call is denied, reads and --help included. Reinstall the plugin."
elif [ "$PARSE_STATUS" -ne 0 ] && [ "$IS_SUBAGENT" = true ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate could not read it. Zensu CLI mutations are reserved for the interactive main thread. Do not retry this command. Report the operation you need to the main thread."
elif [ "$PARSE_STATUS" -ne 0 ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate could not read it. Run each zensu call as a command of its own. Reads and --help pass; a mutation still needs the matching skill — ${ALL_ROUTES}."
elif [ -n "$UNREADABLE" ] && [ "$IS_SUBAGENT" = true ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate cannot judge it: ${UNREADABLE}, so the gate cannot tell a read from a mutation. Do not retry this command. Report the operation you need to the main thread."
elif [ -n "$UNREADABLE" ]; then
  REASON="A command that names zensu was blocked because the Zensu CLI write-gate cannot judge it: ${UNREADABLE}, so the gate cannot tell a read from a mutation. The plugin installation is incomplete; reinstall the plugin and start a new session. --help is never gated, and neither is a write the gate can read as going to a localhost backend."
elif [ -n "$UNJUDGED" ] && [ "$IS_SUBAGENT" = true ]; then
  REASON="A PowerShell command that names zensu was blocked because the Zensu CLI write-gate cannot judge it: ${UNJUDGED}. Zensu CLI mutations are reserved for the interactive main thread. Do not retry this command. Report the operation you need to the main thread."
elif [ -n "$UNJUDGED" ]; then
  REASON="A PowerShell command that names zensu was blocked because the Zensu CLI write-gate cannot judge it: ${UNJUDGED}. Run the zensu call through the Bash tool, or as a plain PowerShell command with a literal noun and verb (zensu <noun> <verb> ...) that no other command starts and no text built at run time names. Reads and --help pass; a mutation still needs the matching skill — ${ALL_ROUTES}."
elif [ "$IS_SUBAGENT" = true ] && zensu_tool_in_list "$DENY_TOOL" "$ZENSU_AI_WORK_CAPTURE_TOOL_NAMES"; then
  REASON="Zensu AI-work capture command (maps to '${DENY_TOOL}') was blocked. Capture commands are reserved for the interactive main thread, which runs them directly, without a skill window. Do not retry this command, with or without a prefix. Report the operation you need to the main thread."
elif [ "$IS_SUBAGENT" = true ]; then
  REASON="Zensu state-mutating command (maps to '${DENY_TOOL}') was blocked. Zensu CLI mutations are reserved for the interactive main thread: a subagent never borrows the main thread's skill window. Do not retry this command, with or without a prefix. Report the operation you need to the main thread, which runs it through the matching skill — ${ROUTE_TEXT}."
elif [ "$TOOL_NAME" = PowerShell ]; then
  REASON="Zensu state-mutating command (maps to '${DENY_TOOL}') was blocked. A direct command without an active main-thread skill window bypasses the Zensu workflow conventions (dedup, user journeys, baseline revisions, security classification, release-readiness gates). Run the matching skill — ${ROUTE_TEXT} — in the interactive main thread. --help is never gated, and neither is a write the gate can read as going to a localhost backend: put a literal two-word --api-url http://localhost:<port> right after zensu, or give no --api-url and set ZENSU_API_URL to a literal localhost URL in the session environment."
else
  REASON="Zensu state-mutating command (maps to '${DENY_TOOL}') was blocked. A direct command without an active main-thread skill window bypasses the Zensu workflow conventions (dedup, user journeys, baseline revisions, security classification, release-readiness gates). Run the matching skill — ${ROUTE_TEXT} — in the interactive main thread. --help is never gated, and neither is a write the gate can read as going to a localhost backend: put a literal two-word --api-url http://localhost:<port> right after zensu, or give no --api-url and set ZENSU_API_URL to a literal localhost URL, as an inline prefix of the call or in the session environment."
fi

if zensu_is_credential_tool "$DENY_TOOL"; then
  REASON="Zensu command zensu auth token (maps to '${DENY_TOOL}') was blocked. It prints the stored Zensu credential, so its output would put the credential into the transcript and into whatever reads that output. Do not run it, with or without a prefix, and do not read the credential another way. Every zensu command sends the stored login by itself, and a CI pipeline step hands zensu ci its own API key through --api-key-stdin, so no call needs the token."
  if [ "$IS_SUBAGENT" = true ]; then
    REASON="$REASON Report the operation you need to the main thread."
  else
    REASON="$REASON Run the zensu command for the operation you need; if none covers it, tell the user."
  fi
elif zensu_is_human_decision_tool "$DENY_TOOL"; then
  if [ "$DENY_TOOL" = update_cli ]; then
    REASON="Zensu command zensu update (maps to '${DENY_TOOL}') was blocked. It replaces the installed zensu CLI, through Homebrew or by swapping its binary, which changes the toolchain of every session on this machine, so the person decides when it runs and runs it, not an agent and not a skill. Do not run it, with or without a prefix. zensu update --check only reports whether a newer release exists, and it is not blocked when it runs as a command of its own, with --check right after update and no word the shell builds at run time."
  elif [ "$DENY_TOOL" = trust_codex_hooks ]; then
    REASON="Zensu command zensu codex trust (maps to '${DENY_TOOL}') was blocked. It approves the pending Zensu hooks of the Codex plugin, which can then run outside the Codex sandbox in every project of that Codex home, so the person reviews the release and approves it at a terminal, not an agent and not a skill. Do not run it, with or without a prefix. zensu codex trust --preview only shows the changes and the pending hooks, and zensu codex trust --json prints the same as JSON; neither writes an approval, and neither is blocked when it runs as a command of its own, with the flag right after trust and no word the shell builds at run time."
  else
    REASON="Zensu command (maps to '${DENY_TOOL}') was blocked. It records a decision that the person makes, so the person runs it, not an agent and not a skill. Do not run it, with or without a prefix."
  fi
  if [ "$IS_SUBAGENT" = true ]; then
    REASON="$REASON Report the command and what it decides to the main thread, which puts the decision to the user."
  elif work_order_session_bound; then
    REASON="$REASON This session runs a Zensu work order without a person, so put the decision to the people behind the plan as a work-order question (zensu-work-order.sh --ask)."
  else
    REASON="$REASON Tell the user the exact command, what it decides and what you recommend, and let them run it."
  fi
elif zensu_is_work_order_tool "$DENY_TOOL"; then
  REASON="Zensu command (maps to '${DENY_TOOL}') was blocked. It belongs to the Zensu work-order protocol: the worker sends claim, confirm, release and usage, and only a bound work-order session sends heartbeat, event, ask and followup, the first two through the /zensu:work helper alone. Do not run it here, with or without a prefix."
  if [ "$IS_SUBAGENT" = true ]; then
    REASON="$REASON A subagent never sends it: report what you need to the main thread instead."
  fi
elif zensu_is_ci_upload_tool "$DENY_TOOL"; then
  REASON="Zensu CI upload command (maps to '${DENY_TOOL}') was blocked. zensu ci commits, zensu ci coverage and zensu ci pull-request upload what a CI run knows to Zensu and link it to features, and zensu ci coverage replaces each feature's previous coverage, so they belong in a CI pipeline step that authenticates with its own API key through --api-key-stdin, not in an agent session that would send them with the person's login. Do not run it here, with or without a prefix."
  if [ "$IS_SUBAGENT" = true ]; then
    REASON="$REASON A subagent never runs it: report what you need to the main thread instead."
  else
    REASON="$REASON To upload from CI, add the step to the repository's CI pipeline and let the pipeline run it."
  fi
fi

case "$INVOCATIONS" in
  (*__textonly__*) REASON="$REASON The shell model finds no zensu call in this command, so the call was read from text after a separator, such as a quoted message, an ssh string or a heredoc line; if no call is meant, pass that text through a file instead (git commit -F <file>, gh pr create --body-file <file>)." ;;
esac

REASON="$REASON" node -e '
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: process.env.REASON
    }
  }));
'
echo
exit 0
