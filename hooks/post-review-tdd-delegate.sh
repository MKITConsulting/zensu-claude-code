#!/bin/bash
# PostToolUse hook for Agent completions and, with --background-arrival, the
# UserPromptSubmit handler of a background reviewer's report. Routes only the
# consume-mode `zensu:code-reviewer` of a live, implementation-complete review
# chain; no other Agent completion can read or mutate the auto-fix counter or chain state.
#
# Behavior is configurable via ~/.zensu/config.json (resolution order: env,
# project-local, global):
#   hooks.autoFixSeverity=critical|important|all -> route Critical only (default), Critical+Important, or ALL severities
#   hooks.autoFixIncludeSuggestions=true          -> legacy spelling of autoFixSeverity=all
#   hooks.autoFixMaxRounds=<int 1..99>            -> loop guard (default 2)
#
# Review-round state is a validated field in the same per-session CAS workflow
# document as the TDD FSM; there is no independently writable counter file.

set -u

_ZENSU_EXECUTED_PLUGIN_ROOT="$(case "$0" in (*/*) cd "${0%/*}/.." ;; (*) cd .. ;; esac && pwd -P)" || exit 2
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
{ INPUT="$(cat)"; } 2>/dev/null
HOOK_EVENT=PostToolUse
BACKGROUND_ARRIVAL=false
BACKGROUND_RECOVERY=0
case "${1:-}" in
  --background-arrival) HOOK_EVENT=UserPromptSubmit; BACKGROUND_ARRIVAL=true ;;
  --background-recovery) HOOK_EVENT=Stop; BACKGROUND_ARRIVAL=true; BACKGROUND_RECOVERY=1 ;;
esac
background_review_in_time() {
  local by="${ZENSU_BR_CLAIM_BY:-}" now
  [ -n "$by" ] || return 0
  case "$by" in *[!0-9]*) return 1 ;; esac
  now="$(date +%s 2>/dev/null)" || return 1
  case "$now" in ''|*[!0-9]*) return 1 ;; esac
  [ "$now" -le "$by" ]
}
[ "$BACKGROUND_RECOVERY" = 0 ] || background_review_in_time || exit 0
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-agent-context.sh"
zensu_hook_is_main_principal "$INPUT" "$HOOK_EVENT" || exit 0
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-session.sh"
zensu_bind_hook_session "$INPUT" || exit 0
zensu_memoize_project_dir || exit 0
PROJECT_ROOT="$(zensu_resolve_project_dir)" || exit 0
export CLAUDE_PROJECT_DIR="$PROJECT_ROOT"
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-config.sh"
AUTO_FIX_ON=1
zensu_hook_enabled autoFix || AUTO_FIX_ON=0

ARRIVAL_LEAD=""
ARRIVAL_AGENT=""
emit_post_context() {
  if [ "$HOOK_EVENT" = Stop ]; then
    printf '%s' "$ARRIVAL_LEAD"
    cat
    return 0
  fi
  LEAD="$ARRIVAL_LEAD" EVENT="$HOOK_EVENT" node -e '
    const msg = (process.env.LEAD || "") + require("node:fs").readFileSync(0, "utf8");
    process.stdout.write(JSON.stringify({hookSpecificOutput:{
      hookEventName:process.env.EVENT, additionalContext:msg
    }}));
  '
  echo
}

background_review_env() {
  local data exclusions
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_BR_PLUGIN_DATA ZENSU_BR_STATE_FILE 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  BACKGROUND_REVIEW_DATA="$data"
  BACKGROUND_REVIEW_EXCLUSIONS="$exclusions"
}

background_review_retire() {
  MSYS2_ENV_CONV_EXCL="$BACKGROUND_REVIEW_EXCLUSIONS" ZENSU_BR_PLUGIN_DATA="$BACKGROUND_REVIEW_DATA" \
    ZENSU_BR_SESSION_KEY="$ARRIVAL_SESSION" ZENSU_BR_AGENT="$ARRIVAL_AGENT" \
    node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" retire </dev/null >/dev/null 2>&1
  return 0
}

background_review_unbind() {
  local key entry
  case "$INPUT" in *'"name"'*) ;; *) return 0 ;; esac
  key="$(zensu_resolve_session_id "")" || return 0
  for entry in "${CLAUDE_PLUGIN_DATA:-}/background-review/v1/names/$key"/*.json; do
    if [ -f "$entry" ] && [ ! -L "$entry" ]; then
      background_review_env || return 0
      printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$BACKGROUND_REVIEW_EXCLUSIONS" \
        ZENSU_BR_PLUGIN_DATA="$BACKGROUND_REVIEW_DATA" ZENSU_BR_SESSION_KEY="$key" \
        node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" unbind >/dev/null 2>&1
      return 0
    fi
  done
  return 0
}

REVIEW_INPUT="$INPUT"
if [ "$BACKGROUND_ARRIVAL" = true ]; then
  ARRIVAL_SESSION="$(node -e '
    let s = "";
    process.stdin.on("data", c => s += c);
    process.stdin.on("end", () => {
      try {
        const id = JSON.parse(s).session_id;
        process.stdout.write(typeof id === "string" ? id : "");
      } catch (_) { process.stdout.write(""); }
    });
  ' <<<"$INPUT" 2>/dev/null)"
  ARRIVAL_SESSION="$(zensu_resolve_session_id "$ARRIVAL_SESSION")" || exit 0
  source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-tdd-phase.sh"
  ARRIVAL_STATE_FILE="$(tdd_state_file "$ARRIVAL_SESSION")"
  _tdd_state_storage_safe "$ARRIVAL_STATE_FILE" || exit 0
  _tdd_path_safe "$ARRIVAL_STATE_FILE" regular "$(dirname "$ARRIVAL_STATE_FILE")" || exit 0
  ARRIVAL_NATIVE_STATE="$(_tdd_native_project_path "$ARRIVAL_STATE_FILE")" || exit 0
  background_review_env || exit 0
  ARRIVAL_MATCH="$(printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$BACKGROUND_REVIEW_EXCLUSIONS" \
    ZENSU_BR_PLUGIN_DATA="$BACKGROUND_REVIEW_DATA" ZENSU_BR_SESSION_KEY="$ARRIVAL_SESSION" \
    ZENSU_BR_STATE_FILE="$ARRIVAL_NATIVE_STATE" ZENSU_BR_RECOVERY="$BACKGROUND_RECOVERY" \
    node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" match 2>/dev/null)" || ARRIVAL_MATCH=""
  if zensu_hook_enabled reviewPacketGate; then
    GATE_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib"
    GATE_LIB="$(bash "$GATE_LIB/zensu-host-path.sh" "$GATE_LIB" 2>/dev/null || printf '%s' "$GATE_LIB")"
    GATE_ADVICE="$(node "$GATE_LIB/review-gate-v1.js" record --event UserPromptSubmit \
      --root "${ZENSU_PROJECT_ROOT:-$PROJECT_ROOT}" --session "$ARRIVAL_SESSION" \
      --plugin-data "$BACKGROUND_REVIEW_DATA" <<<"$INPUT" 2>/dev/null)"
    if [ -n "$GATE_ADVICE" ]; then
      printf '%s\n' "$GATE_ADVICE"
      exit 0
    fi
  fi
  [ -n "$ARRIVAL_MATCH" ] || exit 0
  ARRIVAL_VERDICT="$(MATCH="$ARRIVAL_MATCH" node -e '
    try {
      const m = JSON.parse(process.env.MATCH);
      const agent = /^[A-Za-z0-9][A-Za-z0-9_-]{2,63}$/;
      if (m.verdict === "claim" && ["handback", "notification"].includes(m.arrival)
          && ["prompt", "note"].includes(m.source) && agent.test(m.agentId)) {
        process.stdout.write(["claim", m.arrival, m.agentId, m.source].join("\t"));
      } else if (m.verdict === "ended" && /^[a-z][a-z_-]{0,31}$/.test(m.status) && agent.test(m.agentId)) {
        process.stdout.write(["ended", m.status, m.agentId, "prompt"].join("\t"));
      } else {
        process.exit(3);
      }
    } catch (_) { process.exit(3); }
  ' 2>/dev/null)" || exit 0
  IFS=$'\t' read -r ARRIVAL_KIND ARRIVAL_DETAIL ARRIVAL_AGENT ARRIVAL_SOURCE <<<"$ARRIVAL_VERDICT"
  if [ "$ARRIVAL_KIND" = ended ]; then
    printf '%s' "The background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) ended with status ${ARRIVAL_DETAIL} before it completed its review, so its review ticket was NOT consumed and the review chain did not advance. Spawn zensu:code-reviewer again with the same prompt and the same header lines: that ticket stays valid until a completed review claims it. Do NOT fix anything before a review report arrives, and if the reviewer cannot complete again, report it to the user." | emit_post_context
    exit 0
  fi
  [ "$ARRIVAL_KIND" = claim ] || exit 0
  trap 'trap - EXIT; exit 0' HUP INT TERM
  trap background_review_retire EXIT
  REVIEW_INPUT="$(MATCH="$ARRIVAL_MATCH" node -e '
    let s = "";
    process.stdin.on("data", c => s += c);
    process.stdin.on("end", () => {
      try {
        const m = JSON.parse(process.env.MATCH);
        const input = JSON.parse(s);
        if (typeof m.prompt !== "string" || typeof input.session_id !== "string") process.exit(3);
        process.stdout.write(JSON.stringify({
          session_id: input.session_id,
          tool_input: {subagent_type: "zensu:code-reviewer", prompt: m.prompt}
        }));
      } catch (_) { process.exit(3); }
    });
  ' <<<"$INPUT" 2>/dev/null)" || exit 0
  if [ "$ARRIVAL_SOURCE" = note ] && [ "$ARRIVAL_DETAIL" = handback ]; then
    ARRIVAL_LEAD="BACKGROUND REVIEW REPORT. The background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) delivered its report earlier in this conversation as its hand-back, and the hook that received it did not complete the claim of its review ticket, so the ticket was claimed now. Wherever the directive below refers to the zensu:code-reviewer, its report or its findings, it means that hand-back."$'\n\n'
  elif [ "$ARRIVAL_SOURCE" = note ]; then
    ARRIVAL_LEAD="BACKGROUND REVIEW REPORT. The background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) completed earlier in this conversation, and the hook that received its completion notification did not complete the claim of its review ticket, so the ticket was claimed now. Its report is the hand-back message that reached you before that notification, or that notification's own result; wherever the directive below refers to the zensu:code-reviewer, its report or its findings, it means that report. If neither carries a report, first ask the reviewer for its full report with SendMessage to '${ARRIVAL_AGENT}', and classify only the report it sends."$'\n\n'
  elif [ "$ARRIVAL_DETAIL" = handback ]; then
    ARRIVAL_LEAD="BACKGROUND REVIEW REPORT. The background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) delivered its report in this message as its hand-back, and its review ticket was claimed. Wherever the directive below refers to the zensu:code-reviewer, its report or its findings, it means that hand-back."$'\n\n'
  else
    ARRIVAL_LEAD="BACKGROUND REVIEW REPORT. The background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) completed, and its review ticket was claimed. Its report is the hand-back message that reached you just before this notification, or this notification's own result; wherever the directive below refers to the zensu:code-reviewer, its report or its findings, it means that report. If neither carries a report, first ask the reviewer for its full report with SendMessage to '${ARRIVAL_AGENT}', and classify only the report it sends."$'\n\n'
  fi
fi

SUBAGENT_TYPE="$(node -e '
  let s = "";
  process.stdin.on("data", c => s += c);
  process.stdin.on("end", () => {
    try {
      const j = JSON.parse(s);
      console.log((j.tool_input && j.tool_input.subagent_type) || "");
    } catch (_) { console.log(""); }
  });
' <<<"$REVIEW_INPUT" 2>/dev/null)"

if [ "$HOOK_EVENT" = PostToolUse ]; then
  background_review_unbind
  case "$SUBAGENT_TYPE" in
    zensu:review-aspect|zensu:review-judge|zensu-review-*)
      if zensu_hook_enabled reviewPacketGate; then
        GATE_SESSION="$(node -e '
          let s = "";
          process.stdin.on("data", c => s += c);
          process.stdin.on("end", () => {
            try {
              const id = JSON.parse(s).session_id;
              console.log((typeof id === "string" && id) ? id : "");
            } catch (_) { console.log(""); }
          });
        ' <<<"$INPUT" 2>/dev/null)"
        if GATE_SESSION="$(zensu_resolve_session_id "$GATE_SESSION")"; then
          GATE_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib"
          GATE_LIB="$(bash "$GATE_LIB/zensu-host-path.sh" "$GATE_LIB" 2>/dev/null || printf '%s' "$GATE_LIB")"
          node "$GATE_LIB/review-gate-v1.js" record \
            --root "${ZENSU_PROJECT_ROOT:-$PROJECT_ROOT}" --session "$GATE_SESSION" <<<"$INPUT" 2>/dev/null
        fi
      fi
      case "$INPUT" in *'"async_launched"'*) ;; *) exit 0 ;; esac
      FANOUT_SESSION="$(zensu_resolve_session_id "")" || exit 0
      background_review_env || exit 0
      printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$BACKGROUND_REVIEW_EXCLUSIONS" \
        ZENSU_BR_PLUGIN_DATA="$BACKGROUND_REVIEW_DATA" ZENSU_BR_SESSION_KEY="$FANOUT_SESSION" \
        node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" fanout >/dev/null 2>&1
      exit 0
      ;;
  esac
fi

if [ "$SUBAGENT_TYPE" != "zensu:code-reviewer" ]; then
  exit 0
fi

PROMPT_HEADER="$(node -e '
  let s = "";
  process.stdin.on("data", c => s += c);
  process.stdin.on("end", () => {
    try {
      const j = JSON.parse(s);
      const prompt = j.tool_input && j.tool_input.prompt;
      const lines = typeof prompt === "string" ? prompt.split(/\r?\n/) : [];
      process.stdout.write((lines[0] || "") + "\n" + (lines[1] || ""));
    } catch (_) { process.stdout.write("\n"); }
  });
' <<<"$REVIEW_INPUT" 2>/dev/null)"
PROMPT_FIRST_LINE="${PROMPT_HEADER%%$'\n'*}"
if [ "$PROMPT_FIRST_LINE" = "$PROMPT_HEADER" ]; then
  PROMPT_SECOND_LINE=""
else
  PROMPT_SECOND_LINE="${PROMPT_HEADER#*$'\n'}"
fi

# This marker is emitted only by /zensu:build after the read-only review fan-out.
# Requiring it on the first line prevents an unrelated standalone reviewer from
# consuming stale state that happens to share the same Claude session.
[ "$PROMPT_FIRST_LINE" = "PRE-MERGED FINDINGS (fan-out)" ] || exit 0
case "$PROMPT_SECOND_LINE" in
  "REVIEW-TICKET: "*) REVIEW_TICKET="${PROMPT_SECOND_LINE#REVIEW-TICKET: }" ;;
  *) exit 0 ;;
esac

# The consume-mode reviewer prompt is either truly standalone (no durable
# envelope at all) or carries one complete official Autopilot envelope. Parse
# and reject partial, duplicate, malformed, conflicting, or team-review-only
# headers before reading or claiming any chain/counter state.
PROMPT_ENVELOPE_FIELDS="$(node -e '
  let s = "";
  process.stdin.on("data", c => s += c);
  process.stdin.on("end", () => {
    try {
      const input = JSON.parse(s);
      const prompt = input.tool_input && input.tool_input.prompt;
      if (typeof prompt !== "string") process.exit(3);
      const lines = prompt.split(/\r?\n/);
      const collect = prefix => lines.filter(line => line.startsWith(prefix));
      const callers = collect("ZENSU-DELEGATED-CALLER:");
      const bindings = collect("AUTOPILOT-BINDING:");
      const stages = collect("AUTOPILOT-STAGE:");
      const reviewOps = collect("AUTOPILOT-REVIEW-OP:");
      const total = callers.length + bindings.length + stages.length + reviewOps.length;
      if (total === 0) {
        process.stdout.write(["standalone", "-", "0", "-", "-"].join("\t"));
        return;
      }
      if (callers.length !== 1 || bindings.length !== 1 || stages.length !== 1
          || reviewOps.length !== 0 || callers[0] !== "ZENSU-DELEGATED-CALLER: autopilot"
          || lines[2] !== callers[0] || lines[3] !== bindings[0] || lines[4] !== stages[0]) {
        process.exit(3);
      }
      const binding = /^AUTOPILOT-BINDING: run=([A-Za-z0-9][A-Za-z0-9_.:-]{2,127}) attempt=([1-9][0-9]{0,2}) chain=([A-Za-z0-9][A-Za-z0-9_.:-]{2,127})$/.exec(bindings[0]);
      const stage = /^AUTOPILOT-STAGE: (GATES|CONVERGE|FIX_FINDINGS|VALIDATE|COVER)$/.exec(stages[0]);
      if (!binding || !stage || Number(binding[2]) > 999) process.exit(3);
      process.stdout.write(["bound", binding[1], binding[2], binding[3], stage[1]].join("\t"));
    } catch (_) { process.exit(3); }
  });
' <<<"$REVIEW_INPUT" 2>/dev/null)" || exit 0
IFS=$'\t' read -r PROMPT_AUTOPILOT_KIND PROMPT_AUTOPILOT_RUN \
  PROMPT_AUTOPILOT_ATTEMPT PROMPT_AUTOPILOT_CHAIN PROMPT_AUTOPILOT_STAGE \
  <<<"$PROMPT_ENVELOPE_FIELDS"

SESSION_ID="$(node -e '
  let s = "";
  process.stdin.on("data", c => s += c);
  process.stdin.on("end", () => {
    try {
      const j = JSON.parse(s);
      const id = j.session_id;
      console.log((typeof id === "string" && id) ? id : "");
    } catch (_) { console.log(""); }
  });
' <<<"$INPUT" 2>/dev/null)"
SESSION_ID="$(zensu_resolve_session_id "$SESSION_ID")" || exit 0

# Mode-aware fix discipline: the per-session `vanilla` flag was frozen into the
# state file by `--tdd-begin`. Read the STATE flag (never live config) so the
# fix-round directive matches the discipline the session actually runs under.
source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-tdd-phase.sh"
TDD_STATE_FILE="$(tdd_state_file "$SESSION_ID")"

# Preflight the prompt envelope against both durable planes before consuming
# the one-shot ticket. A fully well-shaped but stale/conflicting envelope must
# be as byte-stable as a malformed one, so validation cannot happen after the
# claim transaction.
_tdd_state_storage_safe "$TDD_STATE_FILE" || exit 0
_tdd_path_safe "$TDD_STATE_FILE" regular "$(dirname "$TDD_STATE_FILE")" || exit 0
NATIVE_TDD_STATE_FILE="$(_tdd_native_project_path "$TDD_STATE_FILE")" || exit 0
PREFLIGHT_CONTEXT="$(STATE_FILE="$NATIVE_TDD_STATE_FILE" SID="$SESSION_ID" node -e '
  try {
    const fs=require("fs"),s=JSON.parse(fs.readFileSync(process.env.STATE_FILE,"utf8"));
    const keys=["autopilotRunId","autopilotAttempt","autopilotReturnStage","chainId","chainOutcome"];
    const count=keys.filter(key => Object.prototype.hasOwnProperty.call(s,key)).length;
    if(count===0){process.stdout.write("{}");process.exit(0);}
    const id=value => typeof value==="string" && value.length>=3 && value.length<=128
      && /^[A-Za-z0-9][A-Za-z0-9_.:-]*$/.test(value);
    const valid=count===keys.length
      && s.session_id_hash===`sha256:${process.env.SID.slice("scv1_".length)}`
      && id(s.autopilotRunId) && Number.isInteger(s.autopilotAttempt)
      && s.autopilotAttempt>=1 && s.autopilotAttempt<=999
      && ["GATES","CONVERGE","FIX_FINDINGS","VALIDATE","COVER"].includes(s.autopilotReturnStage)
      && id(s.chainId) && s.chainOutcome===""
      && s.active===true && s.implComplete===true && s.chainDone===false;
    if(!valid)process.exit(3);
    process.stdout.write(JSON.stringify({
      active:s.active,implComplete:s.implComplete,chainDone:s.chainDone,
      runId:s.autopilotRunId,attempt:s.autopilotAttempt,
      returnStage:s.autopilotReturnStage,chainId:s.chainId,outcome:s.chainOutcome
    }));
  } catch (_) { process.exit(3); }
' 2>/dev/null)" || exit 0
if [ "$PROMPT_AUTOPILOT_KIND" = standalone ]; then
  [ "$PREFLIGHT_CONTEXT" = '{}' ] || exit 0
  # Two separate questions, and only the first is about ownership. WHOSE outer
  # generation is this chain bound to? Only an absent or terminal one OF THIS
  # SESSION permits an unbound claim, so that read stays owner-scoped: a foreign
  # run is not this session's outer generation and legitimately leaves the chain
  # unbound. A corrupt read is authoritative and must fail closed before ticket
  # mutation.
  source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-autopilot-state.sh"
  if PREFLIGHT_OUTER="$(autopilot_read_active_strict "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
    PREFLIGHT_OUTER_RC=0
  else
    PREFLIGHT_OUTER_RC=$?
  fi
  case "$PREFLIGHT_OUTER_RC" in
    0)
      OUTER="$PREFLIGHT_OUTER" node -e '
      try {
        const s=JSON.parse(process.env.OUTER);
        process.exit(["DONE", "CANCELLED"].includes(s.stage) ? 0 : 1);
      } catch (_) { process.exit(2); }
      ' 2>/dev/null || exit 0
      ;;
    1) ;;
    5) trap - EXIT; exit 0 ;;
    *) exit 0 ;;
  esac
  # And: is anyone ELSE holding the working tree right now? Arming happens once,
  # at `tdd_begin_session`; this hook runs on every qualifying PostToolUse. A
  # durable run begun in this tree AFTER the chain armed is therefore refused by
  # the arm-time gate no longer, and by the owner-scoped read above never — a
  # window this preflight covered project-wide before it was narrowed. The
  # question is owner-independent, so it needs the owner-independent read.
  # rc 0 is a refusal exactly as the arm-time gate treats it, and anything that
  # is not a clean "free" fails closed.
  if autopilot_read_workspace "$PROJECT_ROOT" >/dev/null 2>&1; then
    exit 0
  else
    PREFLIGHT_WORKSPACE_RC=$?
    case "$PREFLIGHT_WORKSPACE_RC" in
      1) ;;
      5) trap - EXIT; exit 0 ;;
      *) exit 0 ;;
    esac
  fi
elif [ "$PROMPT_AUTOPILOT_KIND" = bound ]; then
  [ "$PREFLIGHT_CONTEXT" != '{}' ] || exit 0
  AUTOPILOT_CTX="$PREFLIGHT_CONTEXT" RUN_ID="$PROMPT_AUTOPILOT_RUN" \
    ATTEMPT="$PROMPT_AUTOPILOT_ATTEMPT" CHAIN_ID="$PROMPT_AUTOPILOT_CHAIN" \
    RETURN_STAGE="$PROMPT_AUTOPILOT_STAGE" node -e '
      try {
        const c=JSON.parse(process.env.AUTOPILOT_CTX);
        const exact=c.active===true && c.implComplete===true && c.chainDone===false
          && c.runId===process.env.RUN_ID && String(c.attempt)===process.env.ATTEMPT
          && c.chainId===process.env.CHAIN_ID && c.returnStage===process.env.RETURN_STAGE
          && c.outcome==="";
        process.exit(exact?0:3);
      } catch (_) { process.exit(3); }
    ' 2>/dev/null || exit 0
  source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-autopilot-state.sh"
  if PREFLIGHT_OUTER="$(autopilot_read_active_strict "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
    PREFLIGHT_OUTER_RC=0
  else
    PREFLIGHT_OUTER_RC=$?
  fi
  case "$PREFLIGHT_OUTER_RC" in
    0) ;;
    5) trap - EXIT; exit 0 ;;
    *) exit 0 ;;
  esac
  OUTER="$PREFLIGHT_OUTER" SID="$SESSION_ID" RUN_ID="$PROMPT_AUTOPILOT_RUN" \
    ATTEMPT="$PROMPT_AUTOPILOT_ATTEMPT" CHAIN_ID="$PROMPT_AUTOPILOT_CHAIN" \
    RETURN_STAGE="$PROMPT_AUTOPILOT_STAGE" node -e '
      try {
        const s=JSON.parse(process.env.OUTER),t=s.tdd;
        const exact=s.runId===process.env.RUN_ID && s.ownerSessionId===process.env.SID
          && s.stage==="TDD_RUNNING" && s.nextActionCode==="AWAIT_TDD_CHAIN" && t
          && t.sessionId===process.env.SID && String(t.attempt)===process.env.ATTEMPT
          && t.chainId===process.env.CHAIN_ID && t.returnStage===process.env.RETURN_STAGE
          && t.outcome===null;
        process.exit(exact?0:3);
      } catch (_) { process.exit(3); }
    ' 2>/dev/null || exit 0
else
  exit 0
fi

REVIEW_LAUNCH_STATUS="$(node -e '
  let s = "";
  process.stdin.on("data", c => s += c);
  process.stdin.on("end", () => {
    try {
      const r = JSON.parse(s).tool_response;
      if (r && typeof r === "object" && !Array.isArray(r) && typeof r.status === "string") {
        process.stdout.write(r.status);
      }
    } catch (_) {}
  });
' <<<"$REVIEW_INPUT" 2>/dev/null)"
review_gate_check() {
  zensu_hook_enabled reviewPacketGate || return 0
  local judge=off panel rc=0 lib verdict show event="$HOOK_EVENT"
  [ "$event" = Stop ] && event=UserPromptSubmit
  zensu_hook_enabled reviewJudge && judge=on
  panel="$(zensu_review_panel)"
  lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib"
  lib="$(bash "$lib/zensu-host-path.sh" "$lib" 2>/dev/null || printf '%s' "$lib")"
  verdict="$(node "$lib/review-gate-v1.js" check --event "$event" ${ARRIVAL_AGENT:+--agent "$ARRIVAL_AGENT"} \
    ${BACKGROUND_REVIEW_DATA:+--plugin-data "$BACKGROUND_REVIEW_DATA"} \
    --root "${ZENSU_PROJECT_ROOT:-$PROJECT_ROOT}" --session "$SESSION_ID" \
    --judge "$judge" --panel "$panel" --ticket "$REVIEW_TICKET" <<<"$INPUT" 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  [ "$rc" -ne 3 ] || exit 0
  if [ "$rc" -ne 1 ]; then
    show="$(printf 'node %q show --root %q --session %q' "$lib/review-packet-v1.js" \
      "${ZENSU_PROJECT_ROOT:-$PROJECT_ROOT}" "$SESSION_ID")"
    verdict="REVIEW INCOMPLETE — the review gate could not check this consume review (${verdict#review-gate-v1: }). The review ticket was NOT consumed and the review chain did not advance. Next: resolve the cause, then spawn zensu:code-reviewer again with the same two header lines and the block ${show} prints."
  fi
  ARRIVAL_LEAD=""
  printf '%s' "$verdict" | emit_post_context
  exit 0
}

if [ "$REVIEW_LAUNCH_STATUS" = "async_launched" ]; then
  review_gate_check
  LAUNCH_RECORD="unrecorded reason=store"
  if background_review_env; then
    LAUNCH_RECORD="$(printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$BACKGROUND_REVIEW_EXCLUSIONS" \
      ZENSU_BR_PLUGIN_DATA="$BACKGROUND_REVIEW_DATA" ZENSU_BR_SESSION_KEY="$SESSION_ID" \
      ZENSU_BR_STATE_FILE="$NATIVE_TDD_STATE_FILE" ZENSU_BR_ENVELOPE="$PROMPT_AUTOPILOT_KIND" \
      node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" record 2>/dev/null)"
  fi
  case "$LAUNCH_RECORD" in
    "recorded agent="*)
      LAUNCH_TTL="${LAUNCH_RECORD##* ttl=}"
      LAUNCH_SPAN="for up to ${LAUNCH_TTL} minutes after the launch"
      case "$LAUNCH_TTL" in ''|*[!0-9]*) LAUNCH_SPAN="for a bounded time after the launch" ;; esac
      LAUNCH_WAIT="End your turn now and wait for the report: the Stop guard lets this chain wait for this reviewer ${LAUNCH_SPAN}."
      if [ "$PROMPT_AUTOPILOT_KIND" = bound ]; then
        LAUNCH_WAIT="Keep this turn open and wait for the report: this chain is Autopilot-bound, so the Stop guard holds every Stop while this reviewer runs, without charging the inner Stop budget, ${LAUNCH_SPAN}."
      fi
      printf '%s' "The zensu:code-reviewer call above returned status async_launched: the host runs it in the background, so no review report exists yet and the review chain did not advance. Its review ticket was NOT consumed yet: the plugin recorded this launch and claims the ticket when the reviewer's report reaches you, as its hand-back message or its completion notification, and the routing directive arrives with that report. Do NOT classify or fix anything, do NOT spawn another zensu:code-reviewer and do NOT re-run the review fan-out. ${LAUNCH_WAIT}" | emit_post_context
      ;;
    "unrecorded reason=ticket-not-issued")
      printf '%s' "The zensu:code-reviewer call above returned status async_launched: the host runs it in the background, and its REVIEW-TICKET is not this chain's issued, unconsumed ticket, so its report cannot advance the review chain and its ticket was NOT consumed. Do NOT act on that report. Issue a fresh ticket with --review-ticket and spawn zensu:code-reviewer again with that ticket in its header." | emit_post_context
      ;;
    *)
      LAUNCH_REASON="${LAUNCH_RECORD#unrecorded reason=}"
      case "$LAUNCH_REASON" in ''|*[!a-z-]*) LAUNCH_REASON=unknown ;; esac
      printf '%s' "The zensu:code-reviewer call above returned status async_launched: the host runs it in the background, and the plugin could not record that launch (${LAUNCH_REASON}), so its report cannot advance the review chain and its review ticket was NOT consumed. Do NOT fix anything on the strength of that report. Report this to the user with the reason above; /zensu:doctor checks the plugin's state." | emit_post_context
      ;;
  esac
  exit 0
fi

review_gate_check

FULL_SUITE_RUNNER="local"
FULL_SUITE_WORK_DIR=""
FULL_SUITE_WORK_FAULT=""
if [ "$PROMPT_AUTOPILOT_KIND" = bound ]; then
  FULL_SUITE_WORK_DIR="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh" --chain-work-tree --project-dir --session "$SESSION_ID" 2>/dev/null)" || FULL_SUITE_WORK_DIR=""
  [ -n "$FULL_SUITE_WORK_DIR" ] || FULL_SUITE_WORK_FAULT="zensu-log.sh --chain-work-tree --project-dir could not resolve the work tree of this Autopilot-bound chain"
fi
if source "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-full-suite-transport.sh" 2>/dev/null \
  && [ "$(zensu_full_suite_policy_node "post-review-tdd-delegate.sh" effective 0 "$FULL_SUITE_WORK_DIR" "$FULL_SUITE_WORK_FAULT" 2>/dev/null)" = "ci" ]; then
  FULL_SUITE_RUNNER="ci"
fi
FULL_SUITE_ROUND_NOTE="the full suite returns only when the review loop closes"
[ "$FULL_SUITE_RUNNER" = "ci" ] && FULL_SUITE_ROUND_NOTE="this chain never runs the full suite locally, because CI runs it"

if [ "$(tdd_vanilla_mode "$TDD_STATE_FILE")" = "true" ]; then
  FIX_DISCIPLINE_ALL="in vanilla mode by re-entering the /zensu:build workflow's vanilla implementation loop (fix each finding directly — no RED→GREEN cycle required, tests at your discretion; keep logging CHECKPOINT lines and re-run this round's OWN scoped suites — ${FULL_SUITE_ROUND_NOTE}; the phase-gate passes through in this session)"
  FIX_DISCIPLINE_CI="$FIX_DISCIPLINE_ALL"
  FIX_DONE_PHRASE="After the fixes are applied and verified"
else
  FIX_DISCIPLINE_ALL="under strict TDD discipline by re-entering the /zensu:build workflow (for each finding: write or adjust a RED test, then IMPL, then GREEN; the PreToolUse phase-gate is still active in this session)"
  FIX_DISCIPLINE_CI="under strict TDD discipline by re-entering the /zensu:build workflow (for each finding: RED test, then IMPL, then GREEN; the PreToolUse phase-gate is still active in this session)"
  FIX_DONE_PHRASE="After the fixes are GREEN"
fi

MAX_ROUNDS="$(zensu_autofix_max_rounds)"
# When the self-review terminal stage is enabled, the code-reviewer chain hands
# off to /zensu:self-review (a main-thread Skill) instead of closing here:
# self-review owns the chain terminus (--chain-done) and renders the report.
SELF_REVIEW_ON=0
if zensu_hook_enabled selfReview; then SELF_REVIEW_ON=1; fi
LEDGER_HELPER_Q="$(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/review-ledger-v1.js")"
SCOPE_HELPER_Q="$(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/review-round-scope-v1.js")"
CONVERGENCE_ON=0
if zensu_hook_enabled reviewConvergence; then CONVERGENCE_ON=1; fi
PANEL="$(zensu_review_panel)"
CONSUME_MODEL_CLAUSE=""
CONSUME_MODEL="$(zensu_review_model_role "$(zensu_review_model_resolve)" consume)"
if zensu_review_model_alias "$CONSUME_MODEL"; then
  CONSUME_MODEL_CLAUSE=", and with model: '${CONSUME_MODEL}' where it offers that one"
fi
ACTIVATION_INPUT="an empty change set, because hooks.aspectActivation is off"
if zensu_hook_enabled aspectActivation; then ACTIVATION_INPUT="this round's changed_files"; fi
ROUND_SCOPE="hooks.incrementalReviewRounds is off, so THIS round's packet keeps the whole diff as changed_files for the zensu:review-aspect agents and the zensu:review-judge alike, and no aspect gets a 'review_scope:' line"
if zensu_hook_enabled incrementalReviewRounds; then
  ROUND_SCOPE="hooks.incrementalReviewRounds is on: name THIS round's delta, the --round-prepare changed_files line, scoped via hooks/lib/review-round-scope-v1.js, on a 'review_scope:' line after each aspect's block and fall back to the whole diff on its status=empty or status=degraded, while the packet, and with it the zensu:review-judge, always keeps the full cumulative diff"
fi
SEVERITY="$(zensu_autofix_severity)"
if [ "$SEVERITY" = "critical" ] && { [ "$SELF_REVIEW_ON" != "1" ] || [ "$CONVERGENCE_ON" != "1" ]; }; then
  SEVERITY="important"
fi
REPRODUCTION_ON=0
if zensu_hook_enabled criticalReproduction && zensu_hook_enabled findingVerification; then REPRODUCTION_ON=1; fi
REPRODUCTION_RULE=""
if [ "$REPRODUCTION_ON" = "1" ]; then
  REPRODUCTION_RULE=" A CRITICAL finding of that re-review routes only after /zensu:build step 4c stage 3 reproduced it with a failing test run through the evidence runner with --scope scoped and logged 'FINDING REPRODUCTION — <ledger-id> REPRODUCED <record>'; a NOT-REPRODUCED or NOT-TESTABLE one is retitled '[Deferred — do not fix]', keeps CRITICAL in its text and in its deferred ledger line, and is listed under ## Open for a human instead of being fixed."
fi
LEDGER_OPEN_ROWS=""
if [ "$CONVERGENCE_ON" = "1" ]; then
  LEDGER_OPEN_ROWS=", plus one row per open entry (state deferred, parked or routed-unfixed, under the id the ledger lists, a G<g>: prefix included) that node ${LEDGER_HELPER_Q} --report --log {log_file} --root \"\$TOP\" lists when it answers status=ok or status=partial, plus the row FINDINGS LEDGER PARTIAL — <reason> on status=partial and the row FINDINGS LEDGER UNAVAILABLE — <reason> on status=degraded; never list one finding twice, so a buffered finding whose R<k>-F<n> id the ledger already lists gets no second row"
fi

BYPASS_RC=0
BYPASSES="$(zensu_bypass_display "$(tdd_state_file "$SESSION_ID")" text)" || BYPASS_RC=$?
[ "$BYPASS_RC" -eq 0 ] && [ -z "$BYPASSES" ] && BYPASSES="none"
BYPASS_DIRECTIVE=$'\n\nBypass ledger (from chain state): as the last line of the ## Open section, include the literal line: Gates bypassed during this session: '"$BYPASSES"
BYPASS_DIRECTIVE_TRAILING=$'\n\nBypass ledger (from chain state): end your reply with the literal line: Gates bypassed during this session: '"$BYPASSES"
COMBINED_SUMMARY_ON=0
if zensu_combined_summary_enabled; then COMBINED_SUMMARY_ON=1; fi
SCOPE_SENTENCE_ON=0
if zensu_hook_enabled reviewSpawnScopeSentence; then SCOPE_SENTENCE_ON=1; fi

# Claim the one-shot ticket, increment its round, and capture the exact
# fully-validated Autopilot binding from the same locked state read. There is no
# post-claim linkage reread: partial linkage fails before state/counter mutation,
# while a concurrent generation reset makes every later bound CAS stale.
if [ "$BACKGROUND_ARRIVAL" = true ]; then
  trap - EXIT
  [ "$BACKGROUND_RECOVERY" = 0 ] || trap '' TERM
  if ! background_review_in_time; then
    if [ "$HOOK_EVENT" = UserPromptSubmit ]; then
      printf '%s' "BACKGROUND REVIEW REPORT PENDING. The report of the background zensu:code-reviewer (agent ${ARRIVAL_AGENT}) reached you, but this hook ran out of time before it could claim the review ticket, so the ticket was NOT consumed and the review chain did not advance. The claim completes at your next Stop or prompt, and the routing directive arrives with it. Do NOT classify or fix anything, do NOT spawn another zensu:code-reviewer and do NOT re-run the review fan-out; end your turn now." | emit_post_context
    fi
    exit 0
  fi
fi
CLAIM_CONTEXT="$(tdd_consume_review_ticket_context \
  "$SESSION_ID" "$REVIEW_TICKET")" || exit 0
if [ "$BACKGROUND_ARRIVAL" = true ]; then
  background_review_retire
fi
CLAIM_FIELDS="$(CLAIM_CONTEXT="$CLAIM_CONTEXT" node -e '
  try {
    const value = JSON.parse(process.env.CLAIM_CONTEXT);
    const topKeys = Object.keys(value).sort().join(",");
    if (topKeys !== "autopilot,next" || !Number.isSafeInteger(value.next) || value.next < 1) {
      process.exit(3);
    }
    if (value.autopilot === null) {
      process.stdout.write([value.next, "standalone", "-", 0, "-", "-"].join("\t"));
      process.exit(0);
    }
    const binding = value.autopilot;
    const bindingKeys = binding && typeof binding === "object" && !Array.isArray(binding)
      ? Object.keys(binding).sort().join(",") : "";
    const linkId = candidate => typeof candidate === "string"
      && candidate.length > 0 && candidate.length <= 128
      && /^[A-Za-z0-9][A-Za-z0-9_.:-]*$/.test(candidate);
    const valid = bindingKeys === "attempt,chainId,outcome,returnStage,runId"
      && linkId(binding.runId)
      && Number.isInteger(binding.attempt) && binding.attempt >= 1 && binding.attempt <= 999
      && ["GATES", "CONVERGE", "FIX_FINDINGS", "VALIDATE", "COVER"]
        .includes(binding.returnStage)
      && linkId(binding.chainId)
      && binding.outcome === "";
    if (!valid) process.exit(3);
    process.stdout.write([
      value.next, "bound", binding.runId, binding.attempt, binding.returnStage, binding.chainId
    ].join("\t"));
  } catch (_) { process.exit(3); }
' 2>/dev/null)" || exit 0
IFS=$'\t' read -r NEXT AUTOPILOT_KIND AUTOPILOT_RUN AUTOPILOT_ATTEMPT \
  AUTOPILOT_RETURN_STAGE AUTOPILOT_CHAIN <<<"$CLAIM_FIELDS"
case "$NEXT" in ''|*[!0-9]*) exit 0 ;; esac

AUTOPILOT_BOUND=false
AUTOPILOT_BOUND_ARGS=""
AUTOPILOT_ENVELOPE_DIRECTIVE=""
AUTOPILOT_CARRY_PHRASE=""
AUTOPILOT_RESPAWN_PHRASE=""
if [ "$AUTOPILOT_KIND" = bound ]; then
  [ "$PROMPT_AUTOPILOT_KIND" = bound ] \
    && [ "$AUTOPILOT_RUN" = "$PROMPT_AUTOPILOT_RUN" ] \
    && [ "$AUTOPILOT_ATTEMPT" = "$PROMPT_AUTOPILOT_ATTEMPT" ] \
    && [ "$AUTOPILOT_RETURN_STAGE" = "$PROMPT_AUTOPILOT_STAGE" ] \
    && [ "$AUTOPILOT_CHAIN" = "$PROMPT_AUTOPILOT_CHAIN" ] || exit 0
  AUTOPILOT_BOUND=true
  AUTOPILOT_RUN_Q="$(printf '%q' "$AUTOPILOT_RUN")"
  AUTOPILOT_ATTEMPT_Q="$(printf '%q' "$AUTOPILOT_ATTEMPT")"
  AUTOPILOT_CHAIN_Q="$(printf '%q' "$AUTOPILOT_CHAIN")"
  # The SECOND shell rendering of the Autopilot flag triple. The first is
  # `zensu_autopilot_link_args` in `hooks/stop-chain-enforcer.sh`, which was parameterized
  # so this site could consume it once it moves into `hooks/lib/`. Named here rather than
  # only there, because the trigger recorded at that function is "the next change that
  # touches the delegate's own bound-args line" — this one — and a trigger nobody reads at
  # the site that fires it is not a trigger. Do not diverge the quoting or the flag order.
  AUTOPILOT_BOUND_ARGS=" --autopilot-run ${AUTOPILOT_RUN_Q} --autopilot-attempt ${AUTOPILOT_ATTEMPT_Q} --chain-id ${AUTOPILOT_CHAIN_Q}"
  AUTOPILOT_ENVELOPE_DIRECTIVE=$'\n\nOfficial Autopilot handoff envelope — append these three lines unchanged and exactly once after the required headers of every reviewer respawn and self-review invocation:\n'"ZENSU-DELEGATED-CALLER: autopilot"$'\n'"AUTOPILOT-BINDING: run=${AUTOPILOT_RUN} attempt=${AUTOPILOT_ATTEMPT} chain=${AUTOPILOT_CHAIN}"$'\n'"AUTOPILOT-STAGE: ${AUTOPILOT_RETURN_STAGE}"
  AUTOPILOT_CARRY_PHRASE=" Preserve the official three-line Autopilot envelope printed below unchanged and exactly once in the self-review invocation."
  AUTOPILOT_RESPAWN_PHRASE=" For every verification respawn, append the official three-line Autopilot envelope printed below unchanged and exactly once after REVIEW-TICKET."
elif [ "$AUTOPILOT_KIND" != standalone ]; then
  exit 0
elif [ "$PROMPT_AUTOPILOT_KIND" != standalone ]; then
  exit 0
fi

CONVERGE_OFFER_DIRECTIVE=""
if [ "$AUTOPILOT_BOUND" != "true" ]; then
  CONVERGE_OFFER_DIRECTIVE=$'\nThen, for a STANDALONE chain only and never for an Autopilot-bound one, when the session plan carries a ## Requirements table, close ## Open with ONE more line, exactly this and nothing else: `Optional next step: /zensu:converge — flow-back audit of the code against the plan\'s Requirements table.` It is an offer only — never run it unasked — and it never gates, delays, or precedes the chain terminus. Render it only in the turn that closes the chain, never in a fix round that will be re-reviewed.'
fi

COMBINED_SUMMARY_DIRECTIVE=""
if [ "$COMBINED_SUMMARY_ON" = "1" ]; then
  COMBINED_SUMMARY_DIRECTIVE=$'\n\nAfter your status line, produce a CHAIN-END SUMMARY. Render it as TABLES, not prose: every section below is a table plus at most one line of text, never a paragraph — the sole exception is ## Open, which ends with the bypass-ledger line and, when it applies, the converge offer. Keep it scannable — no restating, no narration of the process, no filler. Sections IN THIS ORDER, TL;DR LAST. Mark every status and verdict cell with a leading marker: 🟢 good (passed, clean, done, met), 🟡 attention (partial, advisory, skipped, not measured), 🔴 bad (failed, must-fix, dropped, contradicted, blocked, not landed, unverified, unresolved predicate, verification degraded, a gate bypassed), ⚪ not applicable — admissible ONLY where the source of the value itself says the item does not apply, which today means exactly one case: a requirement row the plan already marks deprecated. An outcome that was merely not run is 🟡, never ⚪. The marker PREFIXES the cell value and NEVER replaces it: every verbatim literal keeps its own words unchanged after its marker, subject only to the pipe-escaping rule below, which the renderer undoes so the reader still sees the original text. A marker never stands alone and is never separated from the words it marks by a line break. The ## Open table has no status or verdict column and takes no marker. Pull data from your own main-thread build execution and the prior zensu:code-reviewer Agent results in your context, do NOT re-spawn agents.\n\n## Problem\nExactly ONE sentence: the feature, bug, or need this session addressed.\n\n## What I built\nTable, columns: # | Deliverable | Status | Link. One row per deliverable, max 15 words per cell, Status is 🟢 done / 🟢 merged / 🟢 built-tested / 🔴 blocked, Link is a PR URL or an em dash.\nThen a second table, columns: Check | Verdict, with exactly these rows — Feature, Files modified, Tests created, Full suite, Acceptance, Build, Coverage, Edit landing, Mtime audit, Finding verification, Gates bypassed, Plan, Log. Verdict cells are values, not sentences (passed, skipped, 12 files, a path). Mark a cell when its value is a STATE; leave it unmarked when the value is a title, a path, or a bare count with no target — that is Feature, Files modified, Plan and Log, and every other row above is marked. A count measured AGAINST a target IS a state, so {N}/{M} GREEN and {N}/{M} files >= {threshold} take 🟢 when the target was met, 🔴 when it was not, 🟡 when the run was skipped. Gates bypassed takes 🟢 ONLY for the literal none read from a valid document, 🟡 ONLY for the literal acceptance-partial alone (criteria the user accepted as partial), and 🔴 for anything else, including a named escape, the UNREADABLE — ... form and any wording this renderer does not recognize; it repeats the ## Open bypass-ledger line rather than replacing it. Finding verification carries the FINDING VERIFICATION — {n} verified, ... line and any FINDING VERIFICATION DEGRADED — <reason> line verbatim, 🔴 when a DEGRADED line is present or the unsupported or phantom count is non-zero (an off-changeset finding is not by itself a defect), 🟡 not run (hooks.findingVerification disabled) when the gate was skipped and emitted no line at all, and 🟢 only when the gate RAN and neither condition holds — never ⚪. The Edit landing verdict carries the step 5b close marker plus any EDIT NOT LANDED line, and the UNVERIFIED (no claims logged) or unresolved PENDING PREDICATE close when either applies, VERBATIM in its cell — those are not clean states and must never be dropped, paraphrased, or shortened, and both take 🔴, never 🟡. An EDIT SUPERSEDED line is carried VERBATIM in the same cell and takes 🟡: a later claimed step replaced that edit. The Full suite verdict carries the FULL SUITE — ... lines --chain-done printed, VERBATIM in its cell: 🟢 only for pass; 🟡 for pass-tree-unverified, deferred-ci, not-applicable, not checked and an advisory missing; 🔴 for every other state, advisory or not, including escaped. The Acceptance verdict carries the ACCEPTANCE — ... lines --chain-done printed, VERBATIM in its cell: 🟢 only for pass; 🟡 for pass-tree-unverified, not-applicable, not-checked, partial-accepted and an advisory incomplete that lists only missing criteria; 🔴 for every other state, advisory or not, including escaped. Every verbatim cell follows the pipe-escaping rule, applied in this order: first write every backslash as two backslashes, then every pipe as a backslash-pipe. An unescaped pipe splits the row and the renderer drops the cells past the last column, which is exactly the verdict clause the row exists to surface.\nWhen the session plan carries a ## Requirements table, add a third table, columns: ID | Status, keyed by its stable IDs (AC-###/FR-###: 🟢 met / 🟡 partial / 🔴 contradicted / 🔴 dropped / ⚪ deprecated). ⚪ is bound to PROVENANCE, never to judgement: use it only when that requirement row in the plan already carries that status. A requirement this session did not implement is 🔴 dropped even if it was retired mid-session. One row per requirement, no commentary. When the plan carries NO ## Requirements table, omit the table and write the single line `🟡 Requirements: no ## Requirements table in the session plan — per-requirement status not tracked`, so an untracked chain never reads like a fully met one.\n\n## How I built it\nExactly ONE line: the TDD discipline followed, the final zensu:code-reviewer verdict (PASS / PASS with suggestions / max-rounds reached), the findings count by severity, and the number of files reviewed; when a REVIEW MODELS — line reached you, name its reviewer models here too.\nThen a table, columns: Round | Findings | Fixed | Result. One row per review round 1..N including rounds that fixed nothing; a round with ZERO findings reads 🟢 PASS — 0 findings, nothing to fix, and a round that had findings never claims that literal. Mark each Result 🟢 for a clean round AND for an ordinary round whose findings were all fixed and re-verified, 🟡 for a max-rounds convergence that left findings open AND for a round whose findings were deliberately deferred as suggestions rather than fixed, 🔴 for a round whose fixes did not land. Always include the final clean verification round. At least one review round always ran.\n\n## Open\nTable, columns: Item | Type | Next step. One row per deferred suggestion (the buffered ### Suggestions block) or max-rounds finding requiring a manual fix, and one row per advisory FULL SUITE — line that did not pass, carrying that line verbatim'"${LEDGER_OPEN_ROWS}"$'. Every cell follows the same pipe-escaping rule as the verdict cells above, applied in this order: first write every backslash as two backslashes, then every pipe as a backslash-pipe. Add one row per advisory ACCEPTANCE — line that did not pass, carrying that line verbatim under the same rule. Add one row per ACCEPTANCE — accepted as partial: line and one per row of the ## Manual Acceptance table of the plan, whose check is the Next step. Add one row per EXTERNAL REVIEW DEGRADED — line this chain logged, carrying that line verbatim under the same rule. If nothing is open, write the single line: Nothing open.'"${CONVERGE_OFFER_DIRECTIVE}"$'\n\n## TL;DR\nExactly ONE sentence, and it MUST be the last section: what shipped and the test verdict.'
fi

BYPASS_TAIL_DIRECTIVE="$BYPASS_DIRECTIVE_TRAILING"
[ -n "$COMBINED_SUMMARY_DIRECTIVE" ] && BYPASS_TAIL_DIRECTIVE="$BYPASS_DIRECTIVE"
LOG_HELPER_Q="$(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh")"
PLUGIN_DATA_Q="$(printf '%q' "${CLAUDE_PLUGIN_DATA:-}")"
LOG_COMMAND="CLAUDE_PLUGIN_DATA=${PLUGIN_DATA_Q} bash ${LOG_HELPER_Q}"
FULL_SUITE_STEP="run the FULL test suite through the evidence runner, skipping it only when the newest full-suite record is already green on the current tree: ${LOG_COMMAND} --evidence-run --scope full --if-stale --cmd '<full test command>' --log <run log> (drop --cmd when evidence.fullSuiteCommand is configured)"
AFFECTED_SUITE_STEP="re-run the affected-suite command of Phase 6 step 1 through the evidence runner, skipping it only when the newest run of that command is already green on the current tree: ${LOG_COMMAND} --evidence-run --scope scoped --if-stale --cmd '<the Phase 6 affected-suite command>' --log <run log>"
CONVERGENCE_CLAUSE=""
PARK_CLAUSE=""
if [ "$CONVERGENCE_ON" = "1" ]; then
  NEXT_REVIEW=$((NEXT + 1))
  IMPORTANT_RULE="An IMPORTANT finding stays routable only when the zensu:review-judge raised it, when the judge tagged it [NOT FIXED], directly or through a '[NOT FIXED] <ledger-id> covers <panel-id>' line that names it, or when its cited lines are code this fix pass edited."
  [ "$SELF_REVIEW_ON" = "1" ] || IMPORTANT_RULE="An IMPORTANT finding stays routable, because hooks.selfReview is off and no later stage would pick up a deferred one."
  LEDGER_STATES="routed|deferred|neutralized"
  UNFIXED_STATES="'deferred' for every other finding you leave unfixed"
  UNAVAILABLE_ROUTE="route that review as before"
  if [ "$SEVERITY" = "critical" ]; then
    IMPORTANT_RULE="An IMPORTANT finding never stays routable, because hooks.autoFixSeverity is critical and /zensu:self-review fixes it once at the end of the chain."
    LEDGER_STATES="routed|deferred|neutralized|parked"
    UNFIXED_STATES="'parked' for every IMPORTANT finding you leave unfixed, 'deferred' for every other finding you leave unfixed"
    UNAVAILABLE_ROUTE="route that review as before, fixing its IMPORTANT findings with its CRITICAL ones because no ledger carries a parked finding to /zensu:self-review,"
  fi
  LEDGER_WRITE_RULES="Append every FINDING LEDGER line of this chain, whatever its state, only through bash ${LOG_HELPER_Q} append --log {log_file} --message-stdin fed by a heredoc whose delimiter is quoted, so no finding text is ever shell-expanded, and never through --message. Reuse the R${NEXT}-F<n> id the merge assigned, write a line range as its first line and a finding without an anchor as '-', and keep the paraphrase to at most 100 characters that never quote code, secrets or values and, for a security finding, name only the class of weakness, never how to exploit it; a 'neutralized' line's paraphrase states the Panel-FP reason. The log's secret scan is a backstop, not a guarantee: when it refuses a ledger line, rewrite the paraphrase without the value and never resend the line with the zensu-secret-allow marker or past the scan in any other way."
  CONVERGENCE_CLAUSE=" Review convergence (hooks.reviewConvergence is on). Ledger: BEFORE fixing, append one run-log line per merged finding of this review that has no ledger line yet, in merged order, exactly in the form 'FINDING LEDGER — R${NEXT}-F<n> <${LEDGER_STATES}> <CRITICAL|IMPORTANT|SUGGESTION> <path>:<line> | <paraphrase>'. ${LEDGER_WRITE_RULES} Write 'routed' for every finding you fix now, 'neutralized' for every Panel-FP-neutralized one, ${UNFIXED_STATES}, and no line for an item annotated '[Unverified — do not fix]'; the severity field always carries the finding's original severity, before any annotation lowered it. A finding a '[STILL OPEN] <ledger-id> covers <panel-id>' line names, and that line itself, get no new line and no new id: the defect stays under the earlier id, its fix step is named after that id, and deferring it as IMPORTANT appends 'parked' for that id. Name each fix step after its finding id: the round-prepare call below appends the 'fixed' line for each ledger id a landed claim names, so append one by hand only for an id whose claim it lists under unresolved_claims, or for a landed claim when it prints ROUND LEDGER UNAVAILABLE, and only after you re-read that fix. Number the next review's merged findings R${NEXT_REVIEW}-F1, R${NEXT_REVIEW}-F2, … in merged order, judge findings after the panel findings, and keep each id in its finding text; a finding that quotes an earlier ledger id still gets its own new id. That next review converges: before its judge pass, or before classifying when no judge runs, run the round-scope helper, node ${SCOPE_HELPER_Q} --log {log_file} --root \"\$TOP\", with --round ${NEXT} and node ${LEDGER_HELPER_Q} --log {log_file} --root \"\$TOP\"; ONLY when both answer status=ok, give the judge, when one runs, the ledger entries as findings_ledger and, after the verification gate, classify the merged list before the consume reviewer. A CRITICAL finding stays routable. ${IMPORTANT_RULE}${REPRODUCTION_RULE} Every other finding is retitled '[Deferred — do not fix]', keeps its original severity in its text, is set to SUGGESTION and is exempt from fix routing in every severity mode, including autoFixIncludeSuggestions; Panel-FP and Unverified annotations take precedence. Right after classifying, and before you issue the review ticket, append for every finding you retitled a ledger line with its R${NEXT_REVIEW}-F<n> id and original severity — 'parked' for an IMPORTANT finding, 'deferred' for every other — so a review that closes the loop still ledgers what it deferred. With any other answer from either helper, ${UNAVAILABLE_ROUTE} and log 'CONVERGENCE UNAVAILABLE — <reason>'."
  if [ "$SEVERITY" = "critical" ]; then
    PARK_CLAUSE=" Park every IMPORTANT finding of this review that has no ledger line yet: append one run-log line for it, in merged order, exactly in the form 'FINDING LEDGER — R${NEXT}-F<n> parked IMPORTANT <path>:<line> | <paraphrase>'. ${LEDGER_WRITE_RULES}"
  fi
fi
REVIEW_TICKET_Q="$(printf '%q' "$REVIEW_TICKET")"
ACCEPTANCE_REVERIFY=""
ACCEPTANCE_REFUSAL=""
if [ -z "${AUTOPILOT_BOUND_ARGS:-}" ]; then
  CONSENT_RULE="${CLAUDE_PLUGIN_ROOT}/skills/verify-feature/rules/acceptance-consent.md"
  ACCEPTANCE_REVERIFY=" THEN re-verify acceptance, because every review round changes the tree the acceptance records are bound to: run ${LOG_COMMAND} --acceptance-status --log <run log>. When it exits non-zero, act on the remedy its summary line names, never on the exit code alone: after 'run:' run that /zensu:verify-feature --chain command before you close; after 'accept:', the named criteria could not be observed in this environment, and ${CONSENT_RULE} owns where consent comes from and the ONE question: add --accept-partial with exactly those ids to the --chain-done call only when a ## Manual Acceptance row that file accepts covers each of them, or when the user accepted them as partial in answer to that question and you wrote their ## Manual Acceptance row first; otherwise run the --chain-done call below without it first, because its refusal records the hand-off that lets your turn end, and only then ask that file's ONE question with its options in its order, never offering, setting or mentioning a way to switch the gate off; after 'fix:', 'add:', 'restore:', 'review:' or 'tree:', or when the line names no remedy, verifying again cannot change the verdict, so run the --chain-done call below, carry its refusal into your report and leave the decision to the user."
  ACCEPTANCE_REFUSAL=" An ACCEPTANCE refusal follows the same remedy rule as the acceptance status above."
fi

CLOSE_PASS_SUITE_CI="FIRST, ${AFFECTED_SUITE_STEP}. This chain runs the full suite in CI, never locally, so do NOT run --scope full; the local run proves the tests this change touches on the tree that ships, and the terminus refuses a red, stale or missing local test run."
if [ "$SELF_REVIEW_ON" = "1" ]; then
  CLOSE_PASS="FIRST, ${FULL_SUITE_STEP}. Phase 5 checkpoints are SCOPED, so this convergence branch is where the verdict for the tree that ships is measured, and a verdict taken before the fix rounds describes a tree that no longer exists. THEN run this ticket-bound command: ${LOG_COMMAND} --code-review-done --claimed-review-ticket ${REVIEW_TICKET_Q}. Only if it exits 0, your VERY NEXT action must be the Skill tool with skill='zensu:self-review'. Carry this exact generation line into that skill: 'SELF-REVIEW-TICKET: ${REVIEW_TICKET}'.${AUTOPILOT_CARRY_PHRASE} The terminal self-review owns the chain terminus and renders the final CHAIN-END SUMMARY. If the command fails, this completion is stale: do NOT invoke self-review, do NOT mutate chain state, and resume the current chain instead. Do NOT close the chain yourself, do NOT render the summary here, and do NOT end your turn — self-review finalizes the matching generation."
  TAIL_DIRECTIVE=""
else
  CLOSE_PASS="FIRST, ${FULL_SUITE_STEP}. Phase 5 checkpoints are SCOPED and NO self-review stage follows in this configuration, so this is the last chance to measure the tree that ships.${ACCEPTANCE_REVERIFY} THEN close only this review generation by running: ${LOG_COMMAND} --chain-done${AUTOPILOT_BOUND_ARGS} --claimed-review-ticket ${REVIEW_TICKET_Q}. Stop only if it exits 0. A FULL SUITE refusal names its remedy: run it, then close again. An EDIT LANDING RECEIPT STALE refusal names the audit to run: run it, with a current predicate proof for every pending claim, then close again.${ACCEPTANCE_REFUSAL} On any other failure this completion is stale, so leave the current chain untouched and resume it."
  TAIL_DIRECTIVE="${COMBINED_SUMMARY_DIRECTIVE}${BYPASS_TAIL_DIRECTIVE}"
fi
if [ "$FULL_SUITE_RUNNER" = "ci" ]; then
  CLOSE_PASS="${CLOSE_PASS_SUITE_CI} THEN${CLOSE_PASS#*THEN}"
fi
CLOSE_SUITE_STEP="$FULL_SUITE_STEP"
CLOSE_SUITE_REASON="this run is the only full-suite measurement of the tree that ships"
if [ "$FULL_SUITE_RUNNER" = "ci" ]; then
  CLOSE_SUITE_STEP="$AFFECTED_SUITE_STEP"
  CLOSE_SUITE_REASON="this run is the only local test measurement of the tree that ships, and CI runs the full suite"
fi

if [ "$AUTO_FIX_ON" = "0" ]; then
  DISABLED_MSG="Auto-fix is disabled for this ticket-bound review completion. Do NOT modify findings automatically and do NOT spawn another reviewer loop. Report the reviewer verdict and all findings unchanged, then ${CLOSE_PASS}"
  DISABLED_TAIL=""
  [ "$SELF_REVIEW_ON" = "0" ] && DISABLED_TAIL="${BYPASS_DIRECTIVE_TRAILING}"
  printf '%s' "${DISABLED_MSG}${DISABLED_TAIL}${AUTOPILOT_ENVELOPE_DIRECTIVE}" | emit_post_context
  exit 0
fi

if [ "$NEXT" -gt "$MAX_ROUNDS" ]; then
  # Max rounds reached. With self-review enabled the chain does NOT terminate
  # here: mark the code-reviewer loop closed (codeReviewDone) and hand off to
  # the terminal self-review stage, which owns --chain-done. With self-review
  # disabled, terminate as before (chainDone) so the Stop-hook backstop releases.
  if [ "$SELF_REVIEW_ON" = "1" ]; then
    # Bound chains land the durable outcome and handoff flag in one exact CAS.
    # Standalone chains keep the ticket-bound convergence flag transition.
    if [ "$AUTOPILOT_BOUND" = "true" ]; then
      tdd_mark_autopilot_max_round_handoff "$SESSION_ID" "$AUTOPILOT_RUN" \
        "$AUTOPILOT_ATTEMPT" "$AUTOPILOT_RETURN_STAGE" "$AUTOPILOT_CHAIN" \
        "$REVIEW_TICKET" || exit 0
    else
      tdd_mark_review_converged "$SESSION_ID" "$REVIEW_TICKET" codeReviewDone || exit 0
    fi
    MAX_LEDGER_STEP=""
    if [ "$AUTOPILOT_BOUND" = "true" ] && [ "$CONVERGENCE_ON" = "1" ]; then
      MAX_LEDGER_STEP=" NEXT, ledger this final review: for every finding of it that has no ledger line yet, carries no '[Deferred — do not fix]', '[Panel-FP-neutralized — do not fix]' or '[Unverified — do not fix]' annotation and is not named by a '[STILL OPEN] <ledger-id> covers <panel-id>' line, append one run-log line in merged order, exactly in the form 'FINDING LEDGER — R${NEXT}-F<n> <routed|deferred> <CRITICAL|IMPORTANT|SUGGESTION> <path>:<line> | <paraphrase>': 'routed' for a CRITICAL or IMPORTANT finding, which makes it a routed-unfixed must-fix candidate of /zensu:self-review, and 'deferred' for a SUGGESTION. For every '[STILL OPEN] <ledger-id> covers <panel-id>' line whose panel finding is CRITICAL or IMPORTANT, append 'FINDING LEDGER — <ledger-id> parked <that severity> <path>:<line> | <paraphrase>' instead, so the earlier entry becomes a must-fix candidate. ${LEDGER_WRITE_RULES} Then append the line 'FINAL REVIEW LEDGERED — R${NEXT}', also when this review needed no ledger line: without it the terminus closes this attempt as max-rounds. This attempt returns to its Autopilot stage as converged only when the self-review terminus finds no routed-unfixed or parked entry and no deferred IMPORTANT or CRITICAL entry in that ledger; otherwise it closes as max-rounds and the run blocks with TDD_MAX_ROUNDS. The terminus prints that decision as one 'CONVERGENCE — …' line with its reason; carry it verbatim into the final report's How I built it line. A converged close still has to pass the edit-landing and full-suite gates. A refusal that names a command to run, a record to wait for or an audit to repeat keeps the attempt open: do that, then run the terminus again. When a gate refuses for a cause only an edit can remove, such as a failed full suite, and the attempt has no fix round left, run the terminus again with --outcome max-rounds, which closes it as max-rounds and blocks the run with TDD_MAX_ROUNDS; the How I built it line then marks the converged verdict as refused by a gate."
    fi
    CONV_LOOP_SENTENCE="The code-reviewer chain is marked converged (codeReviewDone)."
    [ "$AUTOPILOT_BOUND" = "true" ] && CONV_LOOP_SENTENCE="The code-reviewer loop is closed for this attempt (codeReviewDone)."
    CONV_MSG="Auto-fix convergence: max ${MAX_ROUNDS} rounds reached. ${CONV_LOOP_SENTENCE} Do NOT spawn zensu:code-reviewer again and do NOT keep fixing its findings. FIRST, ${CLOSE_SUITE_STEP}, because fix rounds re-run only their own scoped suites.${MAX_LEDGER_STEP} THEN your next action MUST be the Skill tool with skill='zensu:self-review' — the terminal self-review stage. Carry this exact generation line into it: 'SELF-REVIEW-TICKET: ${REVIEW_TICKET}'.${AUTOPILOT_CARRY_PHRASE} Carry the remaining reviewer findings forward under '### Findings (max rounds reached, manual fix required)' so they land in the final report. /zensu:self-review owns the ticket-bound chain terminus and renders the final summary — do NOT close the chain yourself. To grant another reviewer budget instead of finalizing, the user can invoke the /zensu:reset-review-limit skill."
    [ "$REPRODUCTION_ON" = "1" ] && CONV_MSG="${CONV_MSG} A CRITICAL finding from a re-review is a self-review must-fix only when its FINDING REPRODUCTION line reads REPRODUCED."
  else
    MAX_CLOSE_SENTENCE="Before you reply, ${CLOSE_SUITE_STEP}. Fix rounds re-run only their own scoped suites and no terminus gate follows here, so ${CLOSE_SUITE_REASON}."
    if [ "$AUTOPILOT_BOUND" = "true" ]; then
      MAX_CLOSE_DIR="$FULL_SUITE_WORK_DIR"
      MAX_CLOSE_CANON=""
      [ -n "$MAX_CLOSE_DIR" ] && MAX_CLOSE_CANON="$(cd "$MAX_CLOSE_DIR" 2>/dev/null && pwd -P)"
      MAX_ANCHOR_CANON=""
      [ -n "$PROJECT_ROOT" ] && MAX_ANCHOR_CANON="$(cd "$PROJECT_ROOT" 2>/dev/null && pwd -P)"
      bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh" --chain-done --session "$SESSION_ID" \
        --autopilot-run "$AUTOPILOT_RUN" --autopilot-attempt "$AUTOPILOT_ATTEMPT" \
        --chain-id "$AUTOPILOT_CHAIN" --claimed-review-ticket "$REVIEW_TICKET" \
        --outcome max-rounds >/dev/null 2>&1 || exit 0
      MAX_CLOSE_SKIP=""
      if [ -z "$MAX_CLOSE_CANON" ] || [ -z "$MAX_ANCHOR_CANON" ]; then
        MAX_CLOSE_SKIP="this chain's work tree could not be resolved before this hook closed the chain"
      elif [ "$MAX_CLOSE_CANON" != "$MAX_ANCHOR_CANON" ]; then
        MAX_CLOSE_NATIVE="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "$MAX_CLOSE_DIR" 2>/dev/null)" || MAX_CLOSE_NATIVE=""
        case "$MAX_CLOSE_NATIVE" in
          "")
            MAX_CLOSE_SKIP="the path of this chain's work tree could not be rendered in the native spelling the evidence runner reads"
            ;;
          *"'"*|*'"'*|*'$'*|*'`'*|*'\'*|*[[:cntrl:]]*)
            MAX_CLOSE_SKIP="the path of this chain's work tree holds a quote, a dollar sign, a backtick, a backslash or a control character, which the runner command cannot carry"
            ;;
          *)
            if [ "$FULL_SUITE_RUNNER" = "ci" ]; then
              MAX_CLOSE_RUN="re-run the affected-suite command of Phase 6 step 1 in this chain's work tree through the evidence runner: ${LOG_COMMAND} --evidence-run --scope scoped --if-stale --cmd 'cd \"${MAX_CLOSE_NATIVE}\" && <the Phase 6 affected-suite command>' --log <run log>"
            else
              MAX_CLOSE_RUN="run the FULL test suite in this chain's work tree through the evidence runner: ${LOG_COMMAND} --evidence-run --scope scoped --if-stale --cmd 'cd \"${MAX_CLOSE_NATIVE}\" && <full test command>' --log <run log>, with evidence.fullSuiteCommand as the full test command when it is configured (the scope is scoped because --scope full refuses every command other than that one)"
            fi
            MAX_CLOSE_SENTENCE="Before you reply, ${MAX_CLOSE_RUN}. Keep the leading cd: this hook has already closed the chain, so the evidence runner no longer follows its work tree by itself, and the cd runs the suite in that directory and makes its record fingerprint that work tree beside the project. Fix rounds re-run only their own scoped suites and no terminus gate follows here, so ${CLOSE_SUITE_REASON}."
            ;;
        esac
      fi
      [ -z "$MAX_CLOSE_SKIP" ] || MAX_CLOSE_SENTENCE="Do NOT run a closing suite: ${MAX_CLOSE_SKIP}, and the evidence runner now treats the closed chain as a standalone one, so a run would measure the anchor instead of the tree that ships. Say in your reply that no closing suite ran, and why."
    else
      tdd_mark_review_converged "$SESSION_ID" "$REVIEW_TICKET" chainDone || exit 0
    fi
    MAX_ROUNDS_MODELS="$(tdd_review_models_line "$SESSION_ID")"
    [ -z "$MAX_ROUNDS_MODELS" ] || MAX_ROUNDS_MODELS=" The reviewers of this chain ran on these models: ${MAX_ROUNDS_MODELS}."
    MAX_ROUNDS_VERDICTS=""
    [ -n "$COMBINED_SUMMARY_DIRECTIVE" ] && MAX_ROUNDS_VERDICTS=" No FULL SUITE or ACCEPTANCE line reaches you for this max-rounds close, so in the summary below write 🟡 not checked (max-rounds) as the Full suite verdict and 🟡 not-checked (max-rounds) as the Acceptance verdict."
    CONV_MSG="Auto-fix convergence: max ${MAX_ROUNDS} rounds reached. The review chain is now marked complete (chainDone) so you MAY end your turn. Do NOT spawn zensu:code-reviewer again and do NOT keep fixing. ${MAX_CLOSE_SENTENCE} Reply with the remaining findings under '### Findings (max rounds reached, manual fix required)' and stop. To grant another budget and resume the review/fix cycle in this same session, the user can invoke the /zensu:reset-review-limit skill — surface this hint at the end of your reply so the user knows the escape hatch exists.${MAX_ROUNDS_VERDICTS}${MAX_ROUNDS_MODELS}${COMBINED_SUMMARY_DIRECTIVE}${BYPASS_TAIL_DIRECTIVE}"
  fi
  printf '%s' "${CONV_MSG}${AUTOPILOT_ENVELOPE_DIRECTIVE}" | emit_post_context
  exit 0
fi

# Resolved ONCE, above the severity split, so the hand-parallel arms cannot
# disagree about whether the sentence renders. Permissive read: for this key
# "enabled" means a sentence renders, so an unreadable config falling back to
# enabled restores the default rather than a capability. The trailing space lives
# inside the value, which keeps the spacing correct in both states.
#
# No probe gate here, unlike the Stop enforcer's resume site, and the asymmetry is
# deliberate rather than an omission: this hook returns above unless the completed
# subagent was the reviewer itself, so it only ever runs AFTER a reviewer call the host
# actually let through. A reviewer-spawn probe here could therefore only ever report a
# refusal from EARLIER in the session — stale by construction — and withholding on it
# would suppress the sentence for the rest of a chain that is demonstrably able to spawn.
# Residual, stated rather than glossed: this hook reads only `tool_response.status`, so it
# cannot distinguish a clean completion from one the host flagged as an error. That is
# the `errored` state the Stop gate withholds on, and whether a host fires PostToolUse
# for such a call is host behaviour this tree does not establish.
#
# The status line and the sentence travel together: emitting the withhold opener while
# the only text sanctioning that route is config-suppressed would leave an enumeration
# whose fourth member no case covers.
IN_SCOPE_CLAUSE=""
IN_SCOPE_EXCEPTION=""
WITHHOLD_STATUS_LINE=""
if [ "$SCOPE_SENTENCE_ON" = "1" ]; then
  # The sentence sanctions "say so and let the user decide", and the next clause in both
  # arms says "do NOT end your turn first". The bound is the SAME one the Stop site
  # discloses, one turn later: taking the route and ending the turn leaves the chain active
  # with implementation complete and neither flag set, which is the state
  # `stop-chain-enforcer.sh` blocks on, so the report meets that hook's cap rather than
  # closing anything. Saying only "this hook does not fire again" would be true of this
  # hook and false about what the model actually meets. Without the reconciliation
  # a model reads a sanctioned route and a flat prohibition side by side, and the two ways
  # out are the two the sentence itself forbids: work around the restraint, or withhold
  # silently.
  IN_SCOPE_CLAUSE="${ZENSU_REVIEW_SPAWN_IN_SCOPE} "
  IN_SCOPE_EXCEPTION=" The one exception to that: if a session rule leads you to withhold the fan-out, say so instead of ending the turn silently — that is a report, not a terminus. State it once: nothing here closes the chain, and ending the turn hands you to the Stop guard, which is bounded but does not release on a report, so repeating it every turn only spends that bound."
  WITHHOLD_STATUS_LINE=" | 'Withholding the review fan-out — reporting to the user for a decision'"
fi

if [ "$SEVERITY" = "all" ]; then
  MSG="STOP. The zensu:code-reviewer subagent above just finished. Its verdict line rates quality only; this directive alone decides what you fix. Classify its findings by severity, then act:\n\n(A) Verdict PASS / zero findings, or every finding carries a do-not-fix annotation ('[Panel-FP-neutralized — do not fix]', '[Unverified — do not fix]' or '[Deferred — do not fix]') — reply 'No fixes needed: review passed' when there are no findings, or 'No critical/important findings — suggestions only' followed by the annotated findings verbatim under the heading '### Suggestions (not auto-fixed)' when every finding is annotated, then ${CLOSE_PASS}\n\n(B) ANY finding without a do-not-fix annotation present (any of Critical, Important, Suggestion, Minor, Nit) — fix them YOURSELF IN THIS MAIN THREAD ${FIX_DISCIPLINE_ALL}. Treat the findings as a feature spec shaped exactly like:\n\nFix the following findings from code review:\n1. <file:line> — <issue description>\n   Fix: <reviewer's fix suggestion>\n2. <file:line> — ...\n   Fix: ...\n\nInclude EVERY finding the reviewer raised — Critical, Important, Suggestion, Minor, Nit — without filtering (three exceptions: items annotated '[Panel-FP-neutralized — do not fix]' are judged false positives, items annotated '[Unverified — do not fix]' failed the Finding Verification Gate, and items annotated '[Deferred — do not fix]' were deferred by review convergence — never fix any of them).${CONVERGENCE_CLAUSE} ${FIX_DONE_PHRASE}, log this round's 'R${NEXT}-{step_id} IMPL completed — files: {list}' claims and run ${LOG_COMMAND} --round-prepare --round ${NEXT} --log {log_file} once, adding --baseline and --session-epoch with your Phase 0 values when you hold them: it re-runs the /zensu:build Phase 6 step 5b Edit Landing Audit over them, appends a fixed ledger line for each finding a landed claim names, and prints this round's changed_files, judge_changed_files and spawn lines; exit 1 means a claim of this round did not land, so land or withdraw it and run it again (a fix round is where a no-op mechanical replacement hides; carry any EDIT NOT LANDED line verbatim into your status line and into whatever end-of-chain summary this session renders), then re-run the /zensu:build review sequence to re-verify: create this round's canonical packet with hooks/lib/review-packet-v1.js create and paste its block unchanged into every reviewer prompt of the round, re-fan-out the zensu:review-aspect agents (the perspectives hooks/lib/aspect-activation-v1.js --panel ${PANEL} --round re answers spawn for ${ACTIVATION_INPUT}) — ${ROUND_SCOPE} — re-merge, re-run the zensu:review-judge second pass only when hooks.reviewJudge is enabled and hooks.reviewPanel is full, re-run the /zensu:build Phase 6 step 4c Finding Verification Gate over THIS round's merged list when hooks.findingVerification is enabled (never carry a prior round's verification verdicts forward), then issue a FRESH one-shot ticket by running: ${LOG_COMMAND} --review-ticket; capture its non-empty stdout as <ticket>. Your NEXT action must be the Agent tool with subagent_type='zensu:code-reviewer' (with run_in_background: false where the Agent tool offers that parameter${CONSUME_MODEL_CLAUSE}; a background run is routed when its report arrives), whose prompt starts with EXACTLY these two lines: 'PRE-MERGED FINDINGS (fan-out)' then 'REVIEW-TICKET: <ticket>'.${AUTOPILOT_RESPAWN_PHRASE} ${IN_SCOPE_CLAUSE}The Stop-hook backstop enforces this, so do NOT end your turn first.${IN_SCOPE_EXCEPTION} Do NOT reuse a prior ticket. Do NOT mark the chain done in case B. Do NOT spawn a build subagent — the build workflow runs in this main thread.\n\nBegin your next message with one of these status lines: 'Fixing all findings in-thread, then re-reviewing (round ${NEXT}/${MAX_ROUNDS})' (case B) | 'No fixes needed: review passed' (case A) | 'No critical/important findings — suggestions only' (case A, every finding annotated)${WITHHOLD_STATUS_LINE}.${TAIL_DIRECTIVE}"
elif [ "$SEVERITY" = "important" ]; then
  MSG="STOP. The zensu:code-reviewer subagent above just finished. Its verdict line rates quality only; this directive alone decides what you fix. Classify its findings by severity, then act:\n\n(A) Verdict PASS / zero findings — reply 'No fixes needed: review passed', then ${CLOSE_PASS}\n\n(B) ONLY Suggestions / Minor / Nits (no Critical AND no Important) — do NOT fix. Reply with a status line 'No critical/important findings — suggestions only' followed by the bullet list of Suggestions verbatim under the heading '### Suggestions (not auto-fixed)' so they land in the final report, then ${CLOSE_PASS}\n\n(C) ANY Critical OR Important findings present — fix them YOURSELF IN THIS MAIN THREAD ${FIX_DISCIPLINE_CI}. Treat the findings as a feature spec shaped exactly like:\n\nFix the following findings from code review:\n1. <file:line> — <issue description>\n   Fix: <reviewer's fix suggestion>\n2. <file:line> — ...\n   Fix: ...\n\nList ONLY Critical and Important findings. EXCLUDE all Suggestions / Minor / Nits — those are NOT auto-fixed; buffer them in your response under '### Suggestions (deferred, not auto-fixed)' below the status line so the user sees them at the end of the chain.${CONVERGENCE_CLAUSE} ${FIX_DONE_PHRASE}, log this round's 'R${NEXT}-{step_id} IMPL completed — files: {list}' claims and run ${LOG_COMMAND} --round-prepare --round ${NEXT} --log {log_file} once, adding --baseline and --session-epoch with your Phase 0 values when you hold them: it re-runs the /zensu:build Phase 6 step 5b Edit Landing Audit over them, appends a fixed ledger line for each finding a landed claim names, and prints this round's changed_files, judge_changed_files and spawn lines; exit 1 means a claim of this round did not land, so land or withdraw it and run it again (a fix round is where a no-op mechanical replacement hides; carry any EDIT NOT LANDED line verbatim into your status line and into whatever end-of-chain summary this session renders), then re-run the /zensu:build review sequence to re-verify: create this round's canonical packet with hooks/lib/review-packet-v1.js create and paste its block unchanged into every reviewer prompt of the round, re-fan-out the zensu:review-aspect agents (the perspectives hooks/lib/aspect-activation-v1.js --panel ${PANEL} --round re answers spawn for ${ACTIVATION_INPUT}) — ${ROUND_SCOPE} — re-merge, re-run the zensu:review-judge second pass only when hooks.reviewJudge is enabled and hooks.reviewPanel is full, re-run the /zensu:build Phase 6 step 4c Finding Verification Gate over THIS round's merged list when hooks.findingVerification is enabled (never carry a prior round's verification verdicts forward), then issue a FRESH one-shot ticket by running: ${LOG_COMMAND} --review-ticket; capture its non-empty stdout as <ticket>. Your NEXT action must be the Agent tool with subagent_type='zensu:code-reviewer' (with run_in_background: false where the Agent tool offers that parameter${CONSUME_MODEL_CLAUSE}; a background run is routed when its report arrives), whose prompt starts with EXACTLY these two lines: 'PRE-MERGED FINDINGS (fan-out)' then 'REVIEW-TICKET: <ticket>'.${AUTOPILOT_RESPAWN_PHRASE} ${IN_SCOPE_CLAUSE}The Stop-hook backstop enforces this, so do NOT end your turn first.${IN_SCOPE_EXCEPTION} Do NOT reuse a prior ticket. Do NOT mark the chain done in case C. Do NOT spawn a build subagent — the build workflow runs in this main thread.\n\nBegin your next message with one of these status lines: 'Fixing critical+important findings in-thread, then re-reviewing (round ${NEXT}/${MAX_ROUNDS})' (case C) | 'No critical/important findings — suggestions only' (case B) | 'No fixes needed: review passed' (case A)${WITHHOLD_STATUS_LINE}.${TAIL_DIRECTIVE}"
else
  MSG="STOP. The zensu:code-reviewer subagent above just finished. Its verdict line rates quality only; this directive alone decides what you fix. Classify its findings by severity, then act. hooks.autoFixSeverity is critical: this loop fixes only Critical findings, and /zensu:self-review fixes every Important finding once at the end of the chain, so park each Important finding instead of fixing it. The one exception is a review you logged 'CONVERGENCE UNAVAILABLE' for: no ledger carries its findings to /zensu:self-review, so treat its Important findings like Critical ones.\n\n(A) Verdict PASS / zero findings — reply 'No fixes needed: review passed', then ${CLOSE_PASS}\n\n(B) No Critical findings (only Important findings, Suggestions, Minor or Nits) — do NOT fix.${PARK_CLAUSE} Reply with the status line 'No critical findings — important findings parked for /zensu:self-review' when you parked any, otherwise 'No critical/important findings — suggestions only', followed by the parked Important findings under the heading '### Important (parked for /zensu:self-review)' and the bullet list of Suggestions verbatim under the heading '### Suggestions (not auto-fixed)' so they land in the final report, then ${CLOSE_PASS}\n\n(C) ANY Critical findings present — fix them YOURSELF IN THIS MAIN THREAD ${FIX_DISCIPLINE_CI}. Treat the findings as a feature spec shaped exactly like:\n\nFix the following findings from code review:\n1. <file:line> — <issue description>\n   Fix: <reviewer's fix suggestion>\n2. <file:line> — ...\n   Fix: ...\n\nList ONLY Critical findings. EXCLUDE all Important findings, which you park through the ledger below, and EXCLUDE all Suggestions / Minor / Nits — those are NOT auto-fixed; buffer them in your response under '### Suggestions (deferred, not auto-fixed)' below the status line so the user sees them at the end of the chain.${CONVERGENCE_CLAUSE} ${FIX_DONE_PHRASE}, log this round's 'R${NEXT}-{step_id} IMPL completed — files: {list}' claims and run ${LOG_COMMAND} --round-prepare --round ${NEXT} --log {log_file} once, adding --baseline and --session-epoch with your Phase 0 values when you hold them: it re-runs the /zensu:build Phase 6 step 5b Edit Landing Audit over them, appends a fixed ledger line for each finding a landed claim names, and prints this round's changed_files, judge_changed_files and spawn lines; exit 1 means a claim of this round did not land, so land or withdraw it and run it again (a fix round is where a no-op mechanical replacement hides; carry any EDIT NOT LANDED line verbatim into your status line and into whatever end-of-chain summary this session renders), then re-run the /zensu:build review sequence to re-verify: create this round's canonical packet with hooks/lib/review-packet-v1.js create and paste its block unchanged into every reviewer prompt of the round, re-fan-out the zensu:review-aspect agents (the perspectives hooks/lib/aspect-activation-v1.js --panel ${PANEL} --round re answers spawn for ${ACTIVATION_INPUT}) — ${ROUND_SCOPE} — re-merge, re-run the zensu:review-judge second pass only when hooks.reviewJudge is enabled and hooks.reviewPanel is full, re-run the /zensu:build Phase 6 step 4c Finding Verification Gate over THIS round's merged list when hooks.findingVerification is enabled (never carry a prior round's verification verdicts forward), then issue a FRESH one-shot ticket by running: ${LOG_COMMAND} --review-ticket; capture its non-empty stdout as <ticket>. Your NEXT action must be the Agent tool with subagent_type='zensu:code-reviewer' (with run_in_background: false where the Agent tool offers that parameter${CONSUME_MODEL_CLAUSE}; a background run is routed when its report arrives), whose prompt starts with EXACTLY these two lines: 'PRE-MERGED FINDINGS (fan-out)' then 'REVIEW-TICKET: <ticket>'.${AUTOPILOT_RESPAWN_PHRASE} ${IN_SCOPE_CLAUSE}The Stop-hook backstop enforces this, so do NOT end your turn first.${IN_SCOPE_EXCEPTION} Do NOT reuse a prior ticket. Do NOT mark the chain done in case C. Do NOT spawn a build subagent — the build workflow runs in this main thread.\n\nBegin your next message with one of these status lines: 'Fixing critical findings in-thread, then re-reviewing (round ${NEXT}/${MAX_ROUNDS})' (case C) | 'No critical findings — important findings parked for /zensu:self-review' (case B) | 'No critical/important findings — suggestions only' (case B, nothing parked) | 'No fixes needed: review passed' (case A)${WITHHOLD_STATUS_LINE}.${TAIL_DIRECTIVE}"
fi

EXPANDED_MSG="${MSG//\$\{NEXT\}/$NEXT}"
EXPANDED_MSG="${EXPANDED_MSG//\$\{MAX_ROUNDS\}/$MAX_ROUNDS}"
EXPANDED_MSG="${EXPANDED_MSG}${AUTOPILOT_ENVELOPE_DIRECTIVE}"

printf '%s' "$EXPANDED_MSG" | emit_post_context
