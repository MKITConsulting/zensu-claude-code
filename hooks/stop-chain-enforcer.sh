#!/bin/bash
# Hierarchical Stop backstop. The inner review chain gets first routing
# priority; after it permits a stop, a durable outer Autopilot run may still
# block until it reaches DONE, BLOCKED, or CANCELLED.
set -u
DEFERRED_OWNER_PID="${BASHPID:-$$}"
case "$DEFERRED_OWNER_PID" in ''|*[!0-9]*) exit 2 ;; esac
[ "$DEFERRED_OWNER_PID" -gt 0 ] || exit 2

_ZENSU_EXECUTED_PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)" || exit 2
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
INPUT=""
IFS= read -r -d '' INPUT || true

STOP_DEADLINE_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-stop-deadline.sh"
if [ -f "$STOP_DEADLINE_LIB" ] && [ ! -L "$STOP_DEADLINE_LIB" ]; then
  source "$STOP_DEADLINE_LIB"
  [ "${1:-}" = "$ZENSU_STOP_WORKER_FLAG" ] || zensu_stop_supervise "$0" "$INPUT"
fi
STOP_SUPERVISED=false
if [ -n "${ZENSU_STOP_WORKER_FLAG:-}" ] && [ "${1:-}" = "$ZENSU_STOP_WORKER_FLAG" ]; then STOP_SUPERVISED=true; fi

DECISION_EMITTED=false
STOP_NOTICES=""
stop_notice() {
  printf '%s\n' "$1" >&2
  STOP_NOTICES="${STOP_NOTICES:+$STOP_NOTICES
}$1"
}
emit_stop_notices() {
  if [ "$DECISION_EMITTED" = "true" ] || [ -z "$STOP_NOTICES" ]; then return 0; fi
  printf '%s' "$STOP_NOTICES" | node -e '
    const systemMessage = require("node:fs").readFileSync(0, "utf8");
    process.stdout.write(JSON.stringify({systemMessage}));
  ' && echo
}
trap emit_stop_notices EXIT

# These responses deliberately have no dynamic fields. Once a trusted main
# Stop event has been authenticated, durable or inner state plus a missing
# workflow library must never be interpreted as successful completion.
emit_runtime_unavailable_block() {
  DECISION_EMITTED=true
  printf '%s\n' '{"decision":"block","reason":"Zensu Autopilot Stop denied: durable state exists but the durable state runtime is unavailable."}'
}

emit_inner_runtime_unavailable_block() {
  DECISION_EMITTED=true
  printf '%s\n' '{"decision":"block","reason":"Zensu review-chain Stop denied: project-local inner state exists but the required runtime is unavailable."}'
}

emit_session_runtime_missing_block() {
  DECISION_EMITTED=true
  printf '%s\n' '{"decision":"block","reason":"Zensu Stop denied: the Session Control library is missing from this plugin installation, so review-chain and Autopilot completion cannot be proven. Repair the Zensu plugin installation, then retry; /zensu:doctor reports plugin integrity."}'
}

emit_session_bind_failed_block() {
  DECISION_EMITTED=true
  printf '%s\n' '{"decision":"block","reason":"Zensu Stop denied: this Stop event cannot be bound to the immutable Session Control record of its session, so review-chain and Autopilot completion cannot be proven. Four bind failures are released before this point — a session with NO record at all, a record whose recorded project root no longer exists (a deleted or recycled worktree), an intact record served by a declared-incompatible plugin lineage, and an intact record whose minting installation was pruned from the plugin cache (both the shape of a mid-session plugin update; Zensu adopts such a record automatically on the first hook contact, and releases here only when that adoption was REFUSED or did not complete, naming the token) — so this is none of them: most often a record exists here and disagrees about something else, such as a record minted against a different plugin installation, a runtime digest that drifted, or a root that still exists but no longer matches. Any release check can also simply fail to evaluate, in which case no record was consulted at all. The Session Control binder usually printed the exact cause on stderr; when it did, that line is authoritative. Do not guess between these states and do not treat this as completion: report the block and ask the user to read the stderr output. /zensu:doctor names the disagreement, and on macOS and Linux it stays reachable in every bind failure when the user types it or as the Bash command its skill renders, never through the Skill tool; where a record does disagree for any other reason, only a fresh Claude Code session helps."}'
}

emit_session_record_unusable_block() {
  DECISION_EMITTED=true
  printf '%s\n' '{"decision":"block","reason":"Zensu Stop denied: the immutable Session Control record of this session no longer resolves against its recorded project root, which still exists, so review-chain and Autopilot completion cannot be proven. Restore that path to exactly what was recorded (a symlinked, moved, or re-created root does not match), then retry."}'
}

# The bind below already TRIED the adoption: zensu_bind_hook_session adopts a
# compatible-schema record across a lineage break on the spot, so reaching either
# adoptable release arm means that adoption was refused, or did not complete. This
# asks the binder WHICH, as one token, and renders it through the same shape
# screen the deny scopes apply — the value is interpolated into a stderr line the
# transcript renders verbatim. Called from the two arms only: it spawns node, and
# the generic block below needs no token.
#
# THREE sentences come back, and all three depend on the token. ADOPTION_ATTEMPT is
# the verb — "it was REFUSED" for a record that was judged, "it did not complete"
# for a ladder that never reached a verdict — and ADOPTION_TAIL is what follows the
# remedy: for `opted-out` it must not prescribe --confirm unconditionally one
# sentence after the remedy said to ask the user first.
stop_adoption_refusal() {
  ADOPTION_REFUSAL="$(zensu_session_adoption_refusal "$INPUT")" || ADOPTION_REFUSAL=""
  [[ "$ADOPTION_REFUSAL" =~ $ZENSU_SAFE_REFUSAL_RE ]] || ADOPTION_REFUSAL="(unknown)"
  ADOPTION_ATTEMPT="$(zensu_session_adoption_attempt "$ADOPTION_REFUSAL")"
  ADOPTION_REMEDY="$(zensu_session_adoption_remedy "$ADOPTION_REFUSAL")"
  ADOPTION_TAIL="$(zensu_session_adoption_tail "$ADOPTION_REFUSAL")"
}

zensu_stop_guard_opted_out() {
  local config_lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-config.sh"
  if [ "${ZENSU_CHAIN:-}" = "off" ]; then
    stop_notice "zensu chain-enforcer: releasing Stop because ZENSU_CHAIN=off is set explicitly. With no bindable session the durable Autopilot guard could not be evaluated either — no completion was proven, only the guard was waived."
    return 0
  fi
  if [ -r "$config_lib" ]; then
    # shellcheck disable=SC1090
    source "$config_lib"
    if ! zensu_hook_enabled chainEnforcer; then
      stop_notice "zensu chain-enforcer: releasing Stop because hooks.chainEnforcer=false is configured. With no bindable session the durable Autopilot guard could not be evaluated either — no completion was proven, only the guard was waived."
      return 0
    fi
  fi
  return 1
}

AGENT_CONTEXT_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-agent-context.sh"
# Without Node or the principal classifier, this hook cannot authenticate a
# top-level Stop event. Stay silent rather than risk deadlocking a child.
command -v node >/dev/null 2>&1 || exit 0
[ -r "$AGENT_CONTEXT_LIB" ] || exit 0
# shellcheck disable=SC1090
source "$AGENT_CONTEXT_LIB"
PRINCIPAL_OUT="$(zensu_hook_principal "$INPUT" Stop transcript_path 2>/dev/null)"
[ "${PRINCIPAL_OUT%%$'\n'*}" = "main-v1" ] || exit 0
case "$PRINCIPAL_OUT" in
  *$'\n'*) TRANSCRIPT_PATH="${PRINCIPAL_OUT#*$'\n'}" ;;
  *) TRANSCRIPT_PATH="" ;;
esac


SESSION_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-session.sh"
if [ ! -r "$SESSION_LIB" ]; then
  if ! zensu_stop_guard_opted_out; then
    echo "zensu chain-enforcer: ${SESSION_LIB} is missing or unreadable, so this session cannot be bound. Repair the plugin installation; ZENSU_CHAIN=off or hooks.chainEnforcer=false releases this guard explicitly." >&2
    emit_session_runtime_missing_block
  fi
  exit 0
fi
# shellcheck disable=SC1090
source "$SESSION_LIB"
if ! zensu_bind_hook_session "$INPUT"; then
  # A session Session Control never registered has no workflow document, so
  # there is no review chain and no Autopilot run to enforce — nothing is being
  # waived. Blocking it would leave the user with tools (the PreToolUse gates
  # relax the same state) but no way to ever end a turn, which is worse than the
  # deadlock this release fixes. Every other bind failure still blocks: a record
  # that exists and disagrees may well own state whose completion is unproven.
  if zensu_session_unregistered "$INPUT"; then
    stop_notice "zensu chain-enforcer: releasing Stop — Session Control has no record for this session, so no review-chain or Autopilot state exists to enforce and none was waived. A session resumed across a plugin update never mints one. This session is readable but not workable: the TDD phase gate denies every Edit/Write and subagents cannot run. Start a fresh Claude Code session without --continue/--resume, and run /zensu:doctor to confirm the cause."
    exit 0
  fi
  # The second state with nothing left to enforce, reached from the opposite
  # direction: the record is intact and only the directory it recorded is gone
  # (a deleted or harness-recycled worktree). The workflow document lives at
  # <project_root>/.zensu/state/, so it is not reachable from this record — and
  # because the record is immutable, it never will be again. Blocking it
  # protected no invariant; it only left the session unable to end a turn, with
  # every tool including /zensu:doctor denied and no in-session escape.
  #
  # Deliberately says "not reachable", not "gone": a MOVED or renamed root, and
  # an unmounted volume, produce the same ENOENT while the state survives intact
  # and restorable. That is why the message below claims no completion was
  # proven rather than that nothing existed to prove — the honest phrasing the
  # opt-out releases above already use. It does mean the release can be induced
  # — rename the root, end the turn, rename it back — and that IS reachable from
  # inside a session: `mv` carries no write channel, so the source-write gate
  # does not stop it, while ZENSU_CHAIN is read from this hook's INHERITED
  # environment and a per-command prefix cannot reach it. The two are therefore
  # NOT equivalent capabilities, and the release is unledgerable by design: the
  # document a bypass entry would live in is the one that became unreachable.
  # Accepted anyway, because the alternative wedges every legitimately deleted
  # worktree forever with no in-session escape at all. An induced release is
  # consequently silent; giving it a detection surface — a sidecar beside the
  # immutable record, surfaced by /zensu:doctor — is a known open improvement.
  #
  # Bound to THIS cause alone. A root that still EXISTS but no longer matches
  # (symlinked, moved, re-created) is a different state and keeps blocking, as
  # does every other bind failure — the predicate refuses a record that
  # disagrees about anything else, so a second disagreement is never relaxed
  # alongside the first. stdout is captured here, never leaked.
  if ORPHANED_PROJECT_ROOT="$(zensu_session_orphaned_project_root "$INPUT")" \
    && [ -n "$ORPHANED_PROJECT_ROOT" ]; then
    # This is the OPERATOR channel: everything here goes to >&2, where a human reads
    # it, so it keeps the complete `--restore-root --confirm` spelling that the
    # model-read diagnostics deliberately withhold. That asymmetry is the same split
    # CLAUDE.md records for _autopilot_workspace_refusal, and it is stated here so a
    # later reader does not read it as a miss.
    #
    # The value reaches a transcript, so it takes the same bound the deny scope in
    # zensu-session.sh applies to the same value — that file exports the constants
    # beside the function for exactly this. Its only upstream check rejects
    # [\u0000-\u001f\u007f] plus non-absolute and non-normalized, so U+2028, the
    # bidi overrides and a forged `label : value` pair all reach here unfolded.
    #
    # THE BOUND IS `zensu_safe_display_path`, and this file no longer names the
    # constants it reads. An earlier revision of this block claimed the guarantee
    # was a set of presence tests written here WITHOUT `:-`, and cited R8p6 as
    # forbidding a default — both halves described code that has since moved into
    # the shared function, which reads every constant WITH `:-` and fails closed on
    # its own explicit emptiness arms instead. R8p7 through R8p11 in
    # tests/structure/test-restore-project-root.sh EXECUTE those arms through this
    # hook's own slice, which is what holds the property now; R8p6 survives as a
    # negative pin that this file does not re-spell the bound inline, with a
    # control proving its needle still matches.
    #
    # The emptiness arms are the case neither shell regime catches on its own:
    # MEASURED on bash 5.2.15, an empty
    # ZENSU_SAFE_DISPLAY_PATH_RE made the `[[ =~ ]]` match everything and this arm
    # printed a raw injected value; on bash 3.2.57 the same input already degraded,
    # because an empty ERE is a regcomp error there.
    if ! ORPHANED_PROJECT_ROOT="$(zensu_safe_display_path "$ORPHANED_PROJECT_ROOT")"; then
      ORPHANED_PROJECT_ROOT="(unreadable)"
    fi
    stop_notice "zensu chain-enforcer: releasing Stop — the project root recorded for this session (${ORPHANED_PROJECT_ROOT}) no longer exists, so its workflow document is not reachable from this record and no completion could ever be proven from it. No review-chain or Autopilot state was evaluated: no completion was proven, only an unprovable guard released. If that directory was moved rather than deleted, its state still exists there and moving it back is better than re-creating it. Otherwise run /zensu:adopt-session --restore-root first — it reports the verdict and writes nothing — and only then /zensu:adopt-session --restore-root --confirm, which re-creates exactly that directory AND rebuilds the workflow document the removal took with it — a bare mkdir leaves the second half missing and every tool denied. It restores the anchor, not the work: the directory comes back empty and the chain that lived there is gone. Or start a new session for further work."
    exit 0
  fi
  # The THIRD release, and the ONLY one that has two halves. The record reads and
  # the disagreement is a declared-incompatible executing lineage; this hook
  # cannot evaluate the chain either way, because the binding that resolves the
  # project root is what failed. It was blocking purely because it could not
  # prove completion, and blocking a session whose Edit and Bash channels are
  # already denied buys nothing. It only loops: the model cannot act, cannot end
  # its turn, and the remedy never reaches the user.
  #
  # WHICH HALF decides what is true about the state, and the two must never share
  # one message. With the recorded project root still present the workflow
  # document stays REACHABLE once the session re-binds — this arm establishes that
  # the anchor RESOLVES and nothing about the document's contents, which nothing on
  # this path opens — so the guarantee is DEFERRED: an adoption re-binds the
  # session, the same document becomes reachable, and a later Stop enforces it.
  # With that root GONE
  # the document is not reachable from this record, and the adoption re-mints
  # around the same absent anchor — so every later Stop takes the ORPHAN release
  # above rather than this one. Since the bind adopts automatically, an ADOPTABLE
  # record never reaches either half any more: the first Stop after the update
  # binds and enforces. What reaches them is a REFUSED (or incomplete) adoption,
  # and both halves name the refusal token and its remedy. The orphan branch cannot claim the combined state
  # first: resolveOrphanedProjectRoot re-applies servesRecordedRuntime, which an
  # incompatible lineage fails. Asking the third fact here is therefore the only
  # way this hook can tell the user the truth.
  #
  # Inducibility, stated as plainly as the orphan release above states its own:
  # this fires when the EXECUTING plugin version changes, and a command that
  # updates the installed plugin is not gated by any hook on the Bash matcher —
  # pre-bash-zensu-gate.sh exits before its bind for anything that is not a
  # `zensu <noun> <verb>` form, and the source-write parser's channel detector
  # does not recognise it as a write. So an armed chain CAN be released this way
  # from inside a session, unledgered, exactly as renaming the project root
  # releases the orphan branch. Accepted for the same reason: the alternative
  # loops every legitimately upgraded session forever with no in-session escape.
  #
  # The version pair is captured for the message and never leaked to stdout.
  if INCOMPATIBLE_RUNTIME="$(zensu_session_incompatible_runtime "$INPUT")" \
    && [ -n "$INCOMPATIBLE_RUNTIME" ]; then
    RECORDED_VERSION="${INCOMPATIBLE_RUNTIME%%$'\t'*}"
    EXECUTING_VERSION="${INCOMPATIBLE_RUNTIME##*$'\t'}"
    # Same shape guard every sibling consumer applies. A manifest version is only
    # requireText-validated, and this pair is interpolated into a single stderr
    # line the transcript renders verbatim — a newline in it would split one
    # diagnostic into several that look like separate hook messages.
    if ! [[ "$RECORDED_VERSION" =~ $ZENSU_SAFE_VERSION_RE ]] \
      || ! [[ "$EXECUTING_VERSION" =~ $ZENSU_SAFE_VERSION_RE ]]; then
      RECORDED_VERSION="(unreadable)"
      EXECUTING_VERSION="(unreadable)"
    fi
    stop_adoption_refusal
    # The THIRD fact, on its own channel so the version pair stays two fields.
    # stdout is captured, never leaked, and the STATUS is read as well as the
    # value: ZENSU_ROOT_STATE_GONE with a path means the root is gone,
    # ZENSU_ROOT_STATE_PRESENT means it positively is not,
    # and anything else means the probe could not answer. Collapsing the present
    # status and "could
    # not answer" into one empty value is what would make the deferral branch
    # below assert a surviving workflow document on an inferred negative — the
    # exact false claim this channel exists to remove. Every sibling degrade in
    # this file hedges rather than guesses, and so does this one.
    # The same decimal screen the doctor applies, for the same reason and with the same
    # fail-safe direction. `set -u` covers a REMOVED constant — that aborts — but says
    # nothing about a RETYPED one, and a non-numeric value makes both `[ … -eq … ]` and
    # `[ … -ne … ]` below return non-zero with `integer expression expected` on a stderr
    # this hook does not redirect. Both arms would then be skipped and control would
    # reach the deferral release, which asserts "The recorded project root still EXISTS"
    # — a definite claim derived from a constant that could not be resolved. That is the
    # exact direction the doctor's guard was added to prevent, and this consumer was
    # left reading the pair raw.
    ZENSU_ROOT_STATE_UNRESOLVED=""
    case "${ZENSU_ROOT_STATE_GONE:-}" in ''|*[!0-9]*) ZENSU_ROOT_STATE_UNRESOLVED=1 ;; esac
    case "${ZENSU_ROOT_STATE_PRESENT:-}" in ''|*[!0-9]*) ZENSU_ROOT_STATE_UNRESOLVED=1 ;; esac
    if INCOMPATIBLE_DEAD_ROOT="$(zensu_session_incompatible_orphaned_root "$INPUT")"; then
      INCOMPATIBLE_ROOT_STATUS="${ZENSU_ROOT_STATE_GONE:-0}"
    else
      INCOMPATIBLE_ROOT_STATUS=$?
      INCOMPATIBLE_DEAD_ROOT=""
    fi
    # An unresolvable constant is routed to the state-neutral arm through the FLAG, not
    # through a sentinel status: a sentinel would still be compared against the
    # unresolvable value and hit the same `integer expression expected`. The flag short-
    # circuits both comparisons before either operand is read.
    if [ -z "$ZENSU_ROOT_STATE_UNRESOLVED" ] \
      && [ "$INCOMPATIBLE_ROOT_STATUS" -eq "$ZENSU_ROOT_STATE_GONE" ] \
      && [ -n "$INCOMPATIBLE_DEAD_ROOT" ]; then
      # Nothing is REACHABLE in this half, so it must not borrow the deferral
      # wording — but it must not overclaim either. The evidence is one ENOENT,
      # which a MOVED or renamed root and an unmounted volume produce identically,
      # so this arm holds itself to exactly the standard the sibling orphan
      # release 60 lines above sets ("not reachable from this record", never
      # "gone"). An earlier spelling said the document "is GONE with it" and that
      # "no later Stop will enforce this chain", then closed by admitting a move
      # leaves the state intact — a self-contradiction, and both halves were
      # unprovable from the one fact the probe actually established. The
      # enforcement claim is now BOUNDED to while the directory is missing, which
      # is also what makes it true: re-create the root and a later bind takes the
      # ZENSU_ROOT_STATE_PRESENT deferral arm below instead.
      # The path itself is NOT interpolated here. The reason is no longer "the
      # deny scope does not either" — that scope DOES print it now, bounded by
      # ZENSU_SAFE_DISPLAY_PATH_RE — but this release is the COMBINED state, where
      # the remedy is an adoption before any restore, so the path is not the fact
      # the reader needs. Naming /zensu:doctor keeps this message about the order.
      stop_notice "zensu chain-enforcer: releasing Stop — this session's Session Control record is readable, but BOTH the recorded project root no longer exists and the running installation declares an incompatible lineage (record minted by ${RECORDED_VERSION}, executing ${EXECUTING_VERSION}). Zensu tried to adopt the record automatically at this Stop and ${ADOPTION_ATTEMPT}: ${ADOPTION_REFUSAL}. The binding that resolves the project root is what failed, so no review-chain or Autopilot state could be read from here: no completion was proven, only an unprovable guard released. The workflow document lived under that directory and is not reachable from this record — this is not a deferral, and no later Stop can enforce this chain while that directory is missing. If it was moved rather than deleted, its state still exists there, and running /zensu:adopt-session --restore-root AFTER the adoption reports whether it can be re-created — it writes nothing — with /zensu:adopt-session --restore-root --confirm as the remedy (that repair requires the running installation to SERVE the record, which the adoption is what establishes), and it re-creates the directory AND rebuilds the workflow document in one step where a bare mkdir leaves the second half missing. With no readable workflow document the schema-equality check that normally authorises a takeover is NOT performed, and a document rebuilt by the restore is checked only when it is first read, not here. ${ADOPTION_REMEDY}; ${ADOPTION_TAIL}. Once adopted, Bash and the read-only diagnostics work again, except a zensu CLI call, whose gate needs a binding, while Edit, Write and MultiEdit stay denied, and so does any Bash command the source-write gate can attribute as a write while that opt-in gate is on (hooks.bashWriteGate: true) and no usable CLAUDE_PROJECT_DIR remains, until that exact directory is re-created — a write cannot be attributed to a project that is not there. /zensu:doctor names the directory."
      exit 0
    fi
    if [ -n "$ZENSU_ROOT_STATE_UNRESOLVED" ] \
      || [ "$INCOMPATIBLE_ROOT_STATUS" -ne "$ZENSU_ROOT_STATE_PRESENT" ]; then
      # The probe could not answer. Assert NEITHER half: the state-neutral
      # release says only what this hook actually established, which is that the
      # binding failed and no completion was proven.
      stop_notice "zensu chain-enforcer: releasing Stop — this session's Session Control record is readable and the running installation declares an incompatible lineage (record minted by ${RECORDED_VERSION}, executing ${EXECUTING_VERSION}). Zensu tried to adopt the record automatically at this Stop and ${ADOPTION_ATTEMPT}: ${ADOPTION_REFUSAL}. The binding that resolves the project root is what failed, so no review-chain or Autopilot state could be read from here: no completion was proven, only an unprovable guard released. Whether the recorded project root still exists could not be determined here, so nothing is claimed about the workflow document either way — run /zensu:doctor, which names that directory when it is gone. ${ADOPTION_REMEDY}; ${ADOPTION_TAIL}."
      exit 0
    fi
    # The remedy is the refusal's own, never a promise: this predicate also
    # matches a DOWNGRADE, where the token is `executing-runtime-older` and the
    # remedy names re-installing the newer version — a rolled back session has no
    # other path back, so claiming the guarantee is merely deferred would be
    # false there.
    stop_notice "zensu chain-enforcer: releasing Stop — this session's Session Control record is intact, its recorded project root still exists, and the disagreement is that the running installation declares an incompatible lineage (record minted by ${RECORDED_VERSION}, executing ${EXECUTING_VERSION}). Zensu tried to adopt the record automatically at this Stop and ${ADOPTION_ATTEMPT}: ${ADOPTION_REFUSAL}. The binding that resolves the project root is what failed, so no review-chain or Autopilot state could be read from here: no completion was proven, only an unprovable guard released. The recorded project root still EXISTS, so a workflow document under it stays reachable once the session re-binds — this arm establishes that the anchor resolved, and deliberately claims nothing about the document's contents, which no probe on this path opened. ${ADOPTION_REMEDY}; ${ADOPTION_TAIL}. Once the record is adopted, a later Stop enforces the chain again — the guard stays released until then. Blocking instead would loop a session whose Edit and Bash channels are already denied, so the remedy would never reach you."
    exit 0
  fi
  # The FOURTH release, for the other named state with the same in-place remedy:
  # the installation that minted the record has been pruned from the plugin
  # cache, so no installation can serve the record and nothing can re-verify it.
  # FOUR of the lineage release's statements carry over — the binding failed, the
  # chain cannot be read from here, the workflow document stays REACHABLE once the
  # session re-binds while its project root exists (the predicate also matches a
  # record whose project root is gone as well, so the message claims neither half;
  # reachable, never "survives": nothing on this path opens it), and an adoption
  # re-binds (automatically, at the bind above, so this arm too is reached only
  # by a REFUSED or incomplete adoption and names the token) — and it was the
  # state this hook still looped on: it fell
  # through to the block below, unbounded, in a session whose every other
  # channel was already denied. Disjoint from the lineage arm by construction
  # (that predicate needs the recorded plugin root present and verified, this
  # one needs it absent or retired), so the order of the two arms is immaterial. The version pair is
  # captured for the message and never leaked to stdout.
  #
  # INDUCIBILITY — stated here because both sibling arms state their own, and
  # this arm's channel is NEITHER of theirs. The lineage arm fires when the
  # EXECUTING version changes; this one fires when the RECORDED directory
  # disappears. Removing that directory is reachable from inside a healthy,
  # chain-armed session on a COMPATIBLE lineage: the recorded root is not the
  # root the session is running from, so deleting it breaks nothing underneath
  # the session. Nothing gates it either — bash-source-write-parse.js carries
  # `rm` only as a git subcommand, and pre-write-plugin-data-guard.sh is
  # registered on the Edit and Notebook matchers and covers the data store, not
  # the plugin root. So a session can convert its own blocking Stop into a
  # release by deleting a directory it does not execute from, and the release is
  # unledgered for the same reason the other three are.
  #
  # This is NOT parity with the orphan arm's `mv` channel, and saying so was
  # wrong. That one requires renaming the user's OWN project root, which is
  # self-announcing — the work is in that directory and no plausible cover story
  # exists. This one requires deleting a stale plugin-cache version directory the
  # session does not execute from: invisible, breaking nothing the user can see,
  # and "cleaning up old plugin versions" is a sentence a model can write in good
  # faith. The state it converts FROM differs too. Before this arm, deleting that
  # directory produced a fully wedged session — every gate denied AND Stop blocked
  # — so there was no incentive; after it, the same delete converts a healthy,
  # chain-armed, compatible-lineage session into one whose Stop releases. That is
  # a new capability, not a re-labelling, and it lands inside the detection gap
  # CLAUDE.md already records as open for the sibling channel.
  #
  # A THIRD cause reaches this arm with nobody deleting anything: a host update
  # in flight. An installer that unlinks the version directory before extracting
  # the new bytes leaves the recorded root answering ENOENT for that window, and
  # the absence proof is a single lstat. Accepted because the alternative wedges
  # every genuinely pruned session forever with no in-session escape.
  if PRUNED_RUNTIME="$(zensu_session_pruned_plugin_root "$INPUT")" \
    && [ -n "$PRUNED_RUNTIME" ]; then
    RECORDED_VERSION="${PRUNED_RUNTIME%%$'\t'*}"
    EXECUTING_VERSION="${PRUNED_RUNTIME##*$'\t'}"
    if ! [[ "$RECORDED_VERSION" =~ $ZENSU_SAFE_VERSION_RE ]] \
      || ! [[ "$EXECUTING_VERSION" =~ $ZENSU_SAFE_VERSION_RE ]]; then
      RECORDED_VERSION="(unreadable)"
      EXECUTING_VERSION="(unreadable)"
    fi
    stop_adoption_refusal
    stop_notice "zensu chain-enforcer: releasing Stop — this session's Session Control record is intact, but the installation that minted it (version ${RECORDED_VERSION}) has been removed from the plugin cache, so the running installation (${EXECUTING_VERSION}) cannot re-verify the record and no installation can serve it. What failed is the session binding, and this hook declines to read a chain it cannot bind, so no completion was proven, only an unprovable guard released. Zensu tried to adopt the record automatically at this Stop and ${ADOPTION_ATTEMPT}: ${ADOPTION_REFUSAL}. ${ADOPTION_REMEDY}; ${ADOPTION_TAIL}. Whether the recorded project root still exists is not determined here, so this release asserts nothing about the workflow document: while that root exists, a workflow document under it stays reachable once the record is adopted, and a later Stop enforces the chain again; if it is gone as well, the adoption re-mints the record around that absent anchor and later Stops take the orphan release instead, while a zensu CLI call, Edit, Write and MultiEdit stay denied, and so does any Bash command the source-write gate can attribute as a write while that opt-in gate is on (hooks.bashWriteGate: true) and no usable CLAUDE_PROJECT_DIR remains, until that exact directory is re-created; /zensu:adopt-session --restore-root reports AFTER the adoption whether it can be, /zensu:adopt-session prints that path while it reports the record ADOPTABLE, and /zensu:doctor names it once the adoption has landed. Blocking instead would loop a session whose Edit and Bash channels are already denied, so the remedy would never reach you."
    exit 0
  fi
  # The Stop counterpart of the `adoption-incomplete` deny scope. A bind that lost
  # the records lock to a sibling hook — or timed out on it — fails HERE while the
  # sibling's adoption lands a moment later: the record serves by now, so neither
  # named predicate above matches, and this Stop used to fall to the block below,
  # whose text says the state is none of the adoptable ones and that only a fresh
  # session helps. Both are false for it. The binder's preview answers
  # `adopted-concurrently` only after a strict bind of its own succeeded, so ONE
  # re-bind here is expected to succeed, and the chain is then enforced in this very
  # Stop, as it is after any other adoption. A re-bind that still fails blocks as
  # before — never a loop, never a release.
  STOP_REBOUND=false
  if [ "$(zensu_session_adoption_refusal "$INPUT" 2>/dev/null)" = adopted-concurrently ] \
    && zensu_bind_hook_session "$INPUT"; then
    STOP_REBOUND=true
    echo "zensu chain-enforcer: a sibling hook adopted this session's Session Control record while this Stop was binding; the re-bind succeeded and the chain is enforced in this Stop." >&2
  fi
  if [ "$STOP_REBOUND" != true ] && ! zensu_stop_guard_opted_out; then
    echo "zensu chain-enforcer: this Stop cannot be bound to the Session Control record of this session. Four bind failures are released before this point — a session with no record at all, a record whose recorded project root no longer exists, a record that is intact but served by a declared-incompatible lineage, and a record whose minting installation was pruned from the plugin cache (both adopted automatically on the first hook contact, and released here only when that adoption was REFUSED or did not complete, naming the token) — so this is none of them: most often a record exists here and disagrees about something else (a foreign plugin installation, a runtime digest that drifted, a root that still exists but no longer matches, a tampered or unreadable record), though any release check can also fail to evaluate, in which case no record was consulted. Read the session-control-v1 line above when there is one — it states the exact cause, and it is authoritative over any inference. The record is immutable, so no Stop can ever prove completion from a record that disagrees: start a new session for further work. /zensu:doctor names the disagreement, and on macOS and Linux it stays reachable in every bind failure when the user types it or as the Bash command its skill renders, never through the Skill tool. ZENSU_CHAIN=off or hooks.chainEnforcer=false releases this guard explicitly." >&2
    emit_session_bind_failed_block
  fi
  [ "$STOP_REBOUND" = true ] || exit 0
fi

if ! zensu_memoize_project_dir || ! PROJECT_ROOT="$(zensu_resolve_project_dir)"; then
  # Kept deliberately, though it is now only the residual race window: binding
  # validates that the recorded root exists, so the steady-state deleted-root
  # session is released above and never reaches here. What survives is the
  # narrow TOCTOU case — the directory existed while the bind ran and was gone
  # by the time resolution asked again. It releases for exactly the reason the
  # bind-time branch does, and removing it would turn that race into the wedge
  # this hook no longer has.
  if [ -n "${ZENSU_PROJECT_ROOT:-}" ] && [ ! -d "${ZENSU_PROJECT_ROOT}" ]; then
    # Same value class, same channel, therefore the same bound as the bind-time
    # release above. This arm rendered the recorded root RAW until a review caught
    # it, on a line the restore feature had just rewritten — and the justification
    # for excluding `(` and `)` from ZENSU_SAFE_DISPLAY_PATH_RE cites this very
    # file, so an unbounded arm here contradicted the rule the sibling enforces.
    if ! TOCTOU_PROJECT_ROOT="$(zensu_safe_display_path "${ZENSU_PROJECT_ROOT}")"; then
      TOCTOU_PROJECT_ROOT="(unreadable)"
    fi
    stop_notice "zensu chain-enforcer: releasing Stop — the immutable project root of this session (${TOCTOU_PROJECT_ROOT}) no longer exists, so no review-chain or Autopilot state is reachable and no completion can ever be proven from it. Run /zensu:adopt-session --restore-root first — it reports the verdict and writes nothing — and only then /zensu:adopt-session --restore-root --confirm to re-create exactly that directory and rebuild the workflow document in one step — a bare mkdir leaves the second half missing and every tool denied. It restores the anchor, not the work: the directory comes back empty and the chain that lived there is gone. If that directory was moved rather than deleted, its state still exists there and moving it back is better than re-creating it. Otherwise start a new session for further work."
    exit 0
  fi
  if ! zensu_stop_guard_opted_out; then
    # Reached when the root EXISTS but disagrees, so the value is a real directory
    # name rather than a vanished one — but it is the same value class on the same
    # channel, and a bound that skips the cases where the value looks plausible is
    # not a bound. `(unset)` stays the empty-value rendering; the fold decides the
    # rest. DELIMITED like the two sibling arms above, because the fold's own owner
    # states that what bounds sentence forgery is the delimiter and never the
    # placement: a class-clean absolute path can carry a period and a following
    # clause, and bare it reads as a continuation of this hook's own sentence.
    if [ -z "${ZENSU_PROJECT_ROOT:-}" ]; then
      MISMATCHED_PROJECT_ROOT="(unset)"
    elif ! MISMATCHED_PROJECT_ROOT="$(zensu_safe_display_path "${ZENSU_PROJECT_ROOT}")"; then
      MISMATCHED_PROJECT_ROOT="(unreadable)"
    fi
    echo "zensu chain-enforcer: the recorded project root (${MISMATCHED_PROJECT_ROOT}) exists but does not match this immutable Session Control record — a symlinked, moved, or re-created root never matches. Restore the recorded path; ZENSU_CHAIN=off or hooks.chainEnforcer=false releases this guard explicitly." >&2
    emit_session_record_unusable_block
  fi
  exit 0
fi
ACTIVE_POINTER_HINT="$PROJECT_ROOT/.zensu/state/autopilot-active.json"
ACTIVE_POINTER_EXISTS=false
if [ -e "$ACTIVE_POINTER_HINT" ] || [ -L "$ACTIVE_POINTER_HINT" ]; then
  ACTIVE_POINTER_EXISTS=true
fi
# The pointer is owner-keyed now; the name above is only the pre-scoping one,
# which is never written any more. Probe the current spelling too rather than
# leaning on the run-file glob below to compensate.
for _zensu_autopilot_pointer_hint in "$PROJECT_ROOT/.zensu/state"/autopilot-active-*.json; do
  if [ -e "$_zensu_autopilot_pointer_hint" ] || [ -L "$_zensu_autopilot_pointer_hint" ]; then
    ACTIVE_POINTER_EXISTS=true
    break
  fi
done
unset _zensu_autopilot_pointer_hint
AUTOPILOT_RUN_HINT_EXISTS=false
for _zensu_run_hint in "$PROJECT_ROOT/.zensu/state"/autopilot-run-*.json; do
  if [ -e "$_zensu_run_hint" ] || [ -L "$_zensu_run_hint" ]; then
    AUTOPILOT_RUN_HINT_EXISTS=true
    break
  fi
done
unset _zensu_run_hint
DURABLE_STATE_HINT_EXISTS=false
if [ "$ACTIVE_POINTER_EXISTS" = "true" ] || [ "$AUTOPILOT_RUN_HINT_EXISTS" = "true" ]; then
  DURABLE_STATE_HINT_EXISTS=true
fi
INNER_STATE_DIR_HINT="${TDD_STATE_DIR:-$PROJECT_ROOT/.zensu/state}"
INNER_STATE_EXISTS=false
for _zensu_inner_hint in "$INNER_STATE_DIR_HINT"/tdd-phase-*.json; do
  if [ -e "$_zensu_inner_hint" ] || [ -L "$_zensu_inner_hint" ]; then
    INNER_STATE_EXISTS=true
    break
  fi
done
unset _zensu_inner_hint

AUTOPILOT_STATE_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-autopilot-state.sh"
CONFIG_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-config.sh"
TDD_PHASE_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-tdd-phase.sh"
# The watchdog ladder both out-of-process children on this path go through. It lives in
# `hooks/lib/` rather than here because a THIRD site with the same exposure already exists
# — `user-prompt-context-nudge.sh` reads a host-supplied transcript path — and a helper
# defined in a leaf hook cannot serve it. Three review rounds asked for this move.
BOUNDED_RUN_LIB="${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-bounded-run.sh"
if [ ! -r "$SESSION_LIB" ] || [ ! -r "$CONFIG_LIB" ] || [ ! -r "$TDD_PHASE_LIB" ] \
    || [ ! -r "$AUTOPILOT_STATE_LIB" ] || [ ! -r "$BOUNDED_RUN_LIB" ]; then
  if [ "$DURABLE_STATE_HINT_EXISTS" = "true" ]; then emit_runtime_unavailable_block
  elif [ "$INNER_STATE_EXISTS" = "true" ]; then emit_inner_runtime_unavailable_block
  fi
  exit 0
fi

STOP_IDLE_PROBE="${CLAUDE_PLUGIN_ROOT}/hooks/lib/stop-idle-probe-v1.js"
zensu_stop_idle_verdict() {
  local msys_env_exclusions
  [ -f "$STOP_IDLE_PROBE" ] && [ ! -L "$STOP_IDLE_PROBE" ] || return 1
  [ -n "${ZENSU_PROJECT_ROOT:-}" ] && [ -n "${ZENSU_SESSION_KEY:-}" ] || return 1
  msys_env_exclusions="$(zensu_msys_env_exclusions ZENSU_IDLE_PROJECT_ROOT)" || return 1
  (
    cd -P -- "$(dirname "$STOP_IDLE_PROBE")" || exit 1
    MSYS2_ENV_CONV_EXCL="$msys_env_exclusions" ZENSU_IDLE_PROJECT_ROOT="$ZENSU_PROJECT_ROOT" \
      ZENSU_IDLE_SESSION_KEY="$ZENSU_SESSION_KEY" node ./stop-idle-probe-v1.js </dev/null 2>/dev/null
  )
}
if [ "$DURABLE_STATE_HINT_EXISTS" = "false" ] && [ "${ZENSU_CHAIN:-}" != "off" ]; then
  case "$(zensu_stop_idle_verdict)" in
    idle) exit 0 ;;
    idle-bypasses)
      source "$CONFIG_LIB"
      if zensu_hook_enabled chainEnforcer; then exit 0; fi
      ;;
  esac
fi

source "$SESSION_LIB"
PROJECT_ROOT="$(zensu_resolve_project_dir)" || exit 0
SESSION_ID="$(zensu_resolve_session_id "")" || exit 0
source "$CONFIG_LIB"
source "$TDD_PHASE_LIB"
source "$BOUNDED_RUN_LIB"
STATE_FILE="$(tdd_state_file "$SESSION_ID")"

# A reviewer spawn the HOST refused never executes, so no PreToolUse or
# PostToolUse hook can see it and this Stop would otherwise demand the same
# impossible action until the cap releases it. The refusal IS visible in the
# transcript the payload points at, as a tool_result keyed to the Agent call —
# a channel the model cannot author. Diagnostic only: any failure to establish a
# verdict leaves the existing routing exactly as it was.
REVIEWER_DENIAL_STATUS=""
REVIEWER_DENIAL_KIND=""
REVIEWER_DENIALS=0
# The probe's OWN status word, kept beside the routing status rather than folded
# into it. `REVIEWER_DENIAL_STATUS` deliberately collapses `errored`, `unreadable`
# and `none` to `none`, because none of the three is a verdict this hook may ROUTE
# on — but they are not the same fact, and the scope sentence needs the difference:
# `errored` is a reviewer result the host flagged as an error whose text matched no
# marker. The module's own header lists three causes — a reworded host message, a
# subagent crash, a transport failure — so it does NOT establish a refusal; what it
# establishes is that a refusal cannot be ruled out. Folding it into `none` is right
# for routing and wrong for deciding whether to argue about withholding.
# `unprobed` is the state before any probe ran (no transcript path, module absent,
# node failed) — distinct from a probe that ran and found nothing.
REVIEWER_DENIAL_RAW="unprobed"
# Set only by the branch that routes this Stop as a host refusal — see the mint
# guard at the end of the file. Declared here so `set -u` holds on every path.
REVIEWER_DENIAL_ROUTED=false
# NEVER claim ANYTHING about this literal's position or its surroundings inside the notice.
# Two revisions tried. The first said "it is the last thing on the line so the path can be
# copied whole", which is false about its own line — the notice is a single `echo` that
# continues for several sentences after the interpolation. The second replaced it with
# "(nothing is appended to that path)", which is false in the same way and for the same
# reason, and its guarding comment described bytes the code did not emit. The rule is now
# simply stated and nothing is said about where it sits; if a copy-safety property is ever
# wanted, make it true by construction — put the interpolation last in the emitted string —
# rather than by asserting it.
# The one spelling of the remedy, hoisted here because its two consumers sit on
# opposite sides of the file: `DENIAL_RULE` in the blocked-Stop branch far below,
# and `zensu_impl_stop_nudge`, which runs from an early exit ABOVE that branch and
# therefore cannot see an assignment made there — the same ordering constraint the
# `complete_cmd` renderer states about LOG_COMMAND. The nudge shipped one round
# naming no rule and no file at all, which left the reader of the earliest-firing
# refusal surface told that a permission must be lifted and unable to learn which.
# Names ONLY the user-scoped file: the project-local spelling is a path this agent
# could write, and pointing at it beside the exact rule that grants the refused
# capability is an invitation the surrounding prose can only ask it to decline.
REVIEWER_SPAWN_ALLOW_RULE="Add the rule \"Agent(zensu:code-reviewer)\" to permissions.allow in the user settings file ~/.claude/settings.json"
# The allow rule ALONE is not a remedy, and shipping it alone made the earliest-firing
# refusal surface the weakest of the four. Deny is evaluated before ask and allow, so
# behind a standing deny rule the named allow changes nothing — and the sanction arm
# below would then act on a user who reports, in good faith, that they granted it. Every
# sibling surface already carries this clause; `DENIAL_REMEDY` builds a kind-aware
# version, and the doctor renderer has its own `DENY_FIRST_CAVEAT`. Stated
# unconditionally here rather than rebuilt per kind, because this surface is advisory
# and a wrong kind would cost more than a redundant sentence.
REVIEWER_SPAWN_DENY_FIRST="Deny is evaluated before ask and allow, so remove any deny rule naming the Agent tool first — while one stands, adding the allow rule changes nothing."
# The receipt exit BOTH implementing-turn notices prescribe. It was hand-authored
# twice, in two ~290-character strings differing in five characters, in a file that
# already keeps module-scope constants for exactly this and interpolates them into
# those same echoes. Nothing under tests/ grepped for either half, so a reword of
# one copy could drift from the other with every check green. It is a FUNCTION and
# not a bare constant because `complete_cmd` is computed inside the nudge, below
# this point — the same ordering constraint the two constants above already state
# about `LOG_COMMAND`.
zensu_impl_receipt_exit() {
  printf '%s' "run the /zensu:build Phase 6 step 5b edit-landing audit until its receipt records a CLEAN verdict, make sure the plan carries a usable '## Requirements' table with at least one active AC-### row, then mark the implementation complete with ${1} — while the tree is dirty that verb refuses a plan without that table, refuses a standalone chain's plan without an active AC-### row, and it reads the receipt's verdict rather than its existence, so every claimed edit has to have landed."
}

reviewer_spawn_denial_probe() {
  local lib probe
  [ -n "$REVIEWER_DENIAL_STATUS" ] && return 0
  REVIEWER_DENIAL_STATUS="none"
  REVIEWER_DENIAL_KIND=""
  REVIEWER_DENIALS=0
  lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/reviewer-spawn-denial-v1.js"
  [ -n "$TRANSCRIPT_PATH" ] || return 0
  [ -f "$lib" ] && [ ! -L "$lib" ] || return 0
  # The byte and line clamps inside the module bound the WORK, not the wall
  # clock, and O_NONBLOCK is a no-op for a regular file. The transcript path is
  # host-supplied and lives outside the project root, so it can sit on stalled or
  # network-backed storage while this runs on the Stop path with no deadline
  # above it. A kill degrades exactly like every other probe failure: the
  # existing `|| return 0` leaves the verdict `none` and routing untouched.
  # One ladder, shared with the git probe — see `zensu_run_bounded`. This child carries
  # the LARGER exposure of the two (the transcript path is host-supplied and may sit on
  # network-backed storage), so it must never be the one left behind when the ladder
  # gains an arm. The `2>/dev/null` applies to the wrapper and is inherited by the
  # child it execs, which is why no redirection has to be threaded through it.
  probe="$(zensu_run_bounded node "$lib" --transcript "$TRANSCRIPT_PATH" 2>/dev/null)" || return 0
  case "$probe" in
    'status=blocked '*) REVIEWER_DENIAL_STATUS="blocked"; REVIEWER_DENIAL_RAW="blocked" ;;
    'status=clear '*) REVIEWER_DENIAL_STATUS="clear"; REVIEWER_DENIAL_RAW="clear" ;;
    # `status=errored` and `status=unreadable` deliberately fall through here:
    # neither is a verdict this hook may act on, so both leave `none`. Each records
    # its own word in REVIEWER_DENIAL_RAW first and then returns exactly as before —
    # the routing status, the kind and the denials count are untouched, so nothing
    # below this `case` can tell the difference.
    'status=errored '*) REVIEWER_DENIAL_RAW="errored"; return 0 ;;
    'status=unreadable '*) REVIEWER_DENIAL_RAW="unreadable"; return 0 ;;
    'status=none '*) REVIEWER_DENIAL_RAW="none"; return 0 ;;
    # The residual NAMES itself instead of inheriting the `unprobed` initializer. This
    # `case` hand-enumerates a vocabulary `reviewer-spawn-denial-v1.js` owns and does not
    # export, so a status added there lands here — and an implicit residual class is the
    # exact failure this repository already records for the artifact-redaction reason
    # sets. `unknown` is outside the render allowlist below, so an unrecognized verdict
    # withholds the scope sentence rather than rendering it by default.
    'status='*) REVIEWER_DENIAL_RAW="unknown"; return 0 ;;
    # Output that is not a status line at all. Named for the same reason as `unknown`
    # directly above: an arm that inherits the `unprobed` initializer lands in the RENDER
    # allowlist, so the parseable-but-unrecognized case and the unparseable case would take
    # opposite directions for one evidence class. Neither is in the allowlist.
    *) REVIEWER_DENIAL_RAW="unparseable"; return 0 ;;
  esac
  # The kind is read as a FIELD, not matched against a local copy of the marker
  # set. That set lives in the module and is re-encoded exactly once more below,
  # in the `case` arms that render cause and remedy; a third copy here bought
  # nothing. The rule this comment used to state — that the value is only ever a `case`
  # SELECTOR and never reaches operator-visible text — is OVERTAKEN, and saying
  # so here matters because this is the comment a maintainer adding a marker
  # reads. Only its NARROW half survives: neither site reaches the hook's JSON
  # `reason`, which is built from DENIAL_CAUSE/DENIAL_REMEDY below. TWO stderr
  # messages do render the raw value — the cap-release diagnosis further down,
  # which predates the turn counter, and `zensu_impl_stop_nudge`'s refused-spawn
  # notice — so a renamed or added `kind` moves operator-visible bytes in two
  # places with no shell edit. The unknown arm is still the safe one, so an
  # unrecognized value degrades to "unclassified" rather than to a wrong remedy. `reviewerDenialRows` vets it a second
  # time against the same module before rendering a row.
  # Reading it generically also makes a marker ADDED to the module take effect
  # here with no matching shell edit: the closed set silently degraded such a
  # kind to the empty string, and the doctor then rendered `unclassified` for a
  # refusal whose real name both sides already knew.
  # Position-independent, unlike the `denials` strip below, which requires its
  # own field to stay last: the leading-space anchor makes `kind=` exact wherever
  # it sits, and a kind in final position simply has no trailing field to cut.
  case "$probe" in
    *' kind='*)
      REVIEWER_DENIAL_KIND="${probe#* kind=}"
      REVIEWER_DENIAL_KIND="${REVIEWER_DENIAL_KIND%% *}"
      ;;
  esac
  # `denials` is the LAST field of the contract line, so this suffix strip is
  # exact and does not depend on the space-delimited globs above. It is what
  # bounds the one-further-attempt sanction in the block reason: without a count,
  # every blocked Stop re-licenses a retry and the reason becomes the naive loop
  # it forbids two sentences earlier.
  REVIEWER_DENIALS="${probe##* denials=}"
  case "$REVIEWER_DENIALS" in ''|*[!0-9]*) REVIEWER_DENIALS=0 ;; esac
}

reviewer_spawn_denied() {
  reviewer_spawn_denial_probe
  [ "$REVIEWER_DENIAL_STATUS" = "blocked" ]
}

WAIT_NOTE_LEAD='Zensu is waiting for '
WAIT_NOTE_FALLBACK="${WAIT_NOTE_LEAD}the background review; the review chain continues when it reports back."
WAIT_VERDICT_HEAD=""
WAIT_VERDICT_NOTE=""
split_wait_verdict() {
  WAIT_VERDICT_HEAD="${1%%$'\n'*}"
  WAIT_VERDICT_NOTE=""
  case "$1" in
    *$'\n'*) WAIT_VERDICT_NOTE="${1#*$'\n'}" ;;
  esac
  case "$WAIT_VERDICT_NOTE" in
    *$'\n'*|*[[:cntrl:]]*) WAIT_VERDICT_NOTE="" ;;
    "$WAIT_NOTE_LEAD"*) [ "${#WAIT_VERDICT_NOTE}" -le 600 ] || WAIT_VERDICT_NOTE="" ;;
    *) WAIT_VERDICT_NOTE="" ;;
  esac
  [ -n "$WAIT_VERDICT_NOTE" ] || WAIT_VERDICT_NOTE="$WAIT_NOTE_FALLBACK"
}

external_review_workflow_wait() {
  local lib data verdict word count max workflows rest exclusions pending claim
  EXTERNAL_REVIEW_WAIT_NOTE=""
  case "$INPUT" in
    *'"background_tasks"'*'"workflow"'*) ;;
    *) zensu_external_review_wait_reset "$SESSION_ID"; return 1 ;;
  esac
  [ "$OUTER_PRESENT" = false ] || return 1
  [ "$DEFERRED_ADOPTED" = false ] || return 1
  [ -z "$INNER_BOUND_RUN" ] || return 1
  lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/external-review-v1.js"
  [ -f "$lib" ] && [ ! -L "$lib" ] || return 1
  zensu_session_key_canonical "$SESSION_ID" || return 1
  zensu_hook_enabled externalReviewImport || return 1
  if reviewer_spawn_denied; then return 1; fi
  pending="$(zensu_pending_review_file 2>/dev/null)" || return 1
  claim="$(zensu_pending_review_claim_file "$pending" 2>/dev/null)" || return 1
  if [ -e "$claim" ] || [ -L "$claim" ]; then return 1; fi
  [ "$(tdd_get_counter "$STATE_FILE" reviewRound)" = "0" ] || return 1
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_XR_PLUGIN_DATA 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  verdict="$(printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$exclusions" ZENSU_XR_PLUGIN_DATA="$data" \
    ZENSU_XR_SESSION_KEY="$SESSION_ID" zensu_run_bounded node "$lib" stop-wait 2>/dev/null)" || return 1
  split_wait_verdict "$verdict"
  read -r word count max workflows rest <<<"$WAIT_VERDICT_HEAD"
  [ "$word" = "wait" ] || return 1
  count="${count#count=}"
  max="${max#max=}"
  workflows="${workflows#workflows=}"
  case "$count" in ''|*[!0-9]*) return 1 ;; esac
  case "$max" in ''|*[!0-9]*) return 1 ;; esac
  case "$workflows" in ''|*[!0-9]*) return 1 ;; esac
  EXTERNAL_REVIEW_WAIT_NOTE="$WAIT_VERDICT_NOTE"
  return 0
}

BACKGROUND_REVIEW_PENDING=false
BACKGROUND_REVIEW_KIND=""
BACKGROUND_REVIEW_AGENT=""
BACKGROUND_REVIEW_AGE=""
BACKGROUND_REVIEW_COUNT=""
BACKGROUND_REVIEW_TTL=""
BACKGROUND_REVIEW_NOTE=""
background_review_wait() {
  local store record fanout reviewers entry pending data native_state exclusions verdict word kind agent age count ttl
  BACKGROUND_REVIEW_PENDING=false
  BACKGROUND_REVIEW_KIND=""
  BACKGROUND_REVIEW_AGENT=""
  BACKGROUND_REVIEW_AGE=""
  BACKGROUND_REVIEW_COUNT=""
  BACKGROUND_REVIEW_TTL=""
  BACKGROUND_REVIEW_NOTE=""
  zensu_session_key_canonical "$SESSION_ID" || return 1
  [ -n "${CLAUDE_PLUGIN_DATA:-}" ] || return 1
  store="${CLAUDE_PLUGIN_DATA}/background-review/v1"
  record="${store}/records/${SESSION_ID}.json"
  fanout="${store}/fanout/${SESSION_ID}"
  reviewers="${store}/reviewers/${SESSION_ID}"
  pending=false
  if [ -f "$record" ] && [ ! -L "$record" ]; then
    pending=true
  elif [ -d "$fanout" ] && [ ! -L "$fanout" ]; then
    for entry in "$fanout"/*.json; do
      if [ -f "$entry" ] && [ ! -L "$entry" ]; then
        pending=true
        break
      fi
    done
  fi
  if [ "$pending" = false ] && [ -d "$reviewers" ] && [ ! -L "$reviewers" ]; then
    case "$INPUT" in
      *'"background_tasks"'*'"subagent"'*)
        for entry in "$reviewers"/*.json; do
          if [ -f "$entry" ] && [ ! -L "$entry" ]; then
            pending=true
            break
          fi
        done
        ;;
    esac
  fi
  [ "$pending" = true ] || return 1
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  native_state="$(_tdd_native_project_path "$STATE_FILE" 2>/dev/null)" || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_BR_PLUGIN_DATA ZENSU_BR_STATE_FILE 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  verdict="$(printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$exclusions" ZENSU_BR_PLUGIN_DATA="$data" ZENSU_BR_SESSION_KEY="$SESSION_ID" \
    ZENSU_BR_STATE_FILE="$native_state" \
    zensu_run_bounded node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" wait 2>/dev/null)" || return 1
  split_wait_verdict "$verdict"
  read -r word kind agent age count ttl <<<"$WAIT_VERDICT_HEAD"
  [ "$word" = "wait" ] || return 1
  kind="${kind#kind=}"
  agent="${agent#agent=}"
  age="${age#age=}"
  count="${count#count=}"
  ttl="${ttl#ttl=}"
  case "$kind" in consume|fanout) ;; *) return 1 ;; esac
  case "$agent" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  case "$age" in ''|*[!0-9]*) return 1 ;; esac
  case "$count" in ''|*[!0-9]*) return 1 ;; esac
  case "$ttl" in ''|*[!0-9]*) return 1 ;; esac
  BACKGROUND_REVIEW_PENDING=true
  BACKGROUND_REVIEW_KIND="$kind"
  BACKGROUND_REVIEW_AGENT="$agent"
  BACKGROUND_REVIEW_AGE="$age"
  BACKGROUND_REVIEW_COUNT="$count"
  BACKGROUND_REVIEW_TTL="$ttl"
  BACKGROUND_REVIEW_NOTE="$WAIT_VERDICT_NOTE"
  [ "$OUTER_PRESENT" = false ] || return 1
  [ "$DEFERRED_ADOPTED" = false ] || return 1
  [ -z "$INNER_BOUND_RUN" ] || return 1
  return 0
}

background_review_subject() {
  if [ "$BACKGROUND_REVIEW_KIND" = consume ]; then
    printf 'the background zensu:code-reviewer (agent %s, launched %s min ago) for the issued ticket' \
      "$BACKGROUND_REVIEW_AGENT" "$BACKGROUND_REVIEW_AGE"
  else
    printf '%s background review agent(s) of this chain (the newest, agent %s, launched %s min ago)' \
      "$BACKGROUND_REVIEW_COUNT" "$BACKGROUND_REVIEW_AGENT" "$BACKGROUND_REVIEW_AGE"
  fi
}

stop_background_wait() {
  local lib data verdict verdict_head exclusions pending claim blocks
  STOP_WAIT_VERDICT=""
  STOP_WAIT_TEXT=""
  case "$INPUT" in
    *'"background_tasks":[{'*|*'"background_tasks": [{'*) ;;
    *) return 1 ;;
  esac
  [ "$OUTER_PRESENT" = false ] || return 1
  [ "$DEFERRED_ADOPTED" = false ] || return 1
  [ -z "$INNER_BOUND_RUN" ] || return 1
  lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/stop-background-wait-v1.js"
  [ -f "$lib" ] && [ ! -L "$lib" ] || return 1
  zensu_session_key_canonical "$SESSION_ID" || return 1
  ( export CLAUDE_PROJECT_DIR="$PROJECT_ROOT"; zensu_hook_enabled backgroundTaskWait ) || return 1
  if reviewer_spawn_denied; then return 1; fi
  pending="$(zensu_pending_review_file 2>/dev/null)" || return 1
  claim="$(zensu_pending_review_claim_file "$pending" 2>/dev/null)" || return 1
  if [ -e "$claim" ] || [ -L "$claim" ]; then return 1; fi
  case "${CAP:-}" in ''|*[!0-9]*) return 1 ;; esac
  blocks="$(tdd_get_counter "$STATE_FILE" stopBlockCount)"
  case "$blocks" in ''|*[!0-9]*) return 1 ;; esac
  [ "$blocks" -lt "$CAP" ] || return 1
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_SBW_PLUGIN_DATA 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  verdict="$(printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$exclusions" ZENSU_SBW_PLUGIN_DATA="$data" \
    ZENSU_SBW_SESSION_KEY="$SESSION_ID" zensu_run_bounded node "$lib" stop-wait 2>/dev/null)" || return 1
  verdict_head="${verdict%%$'\n'*}"
  case "$verdict" in
    *$'\n'*) STOP_WAIT_TEXT="${verdict#*$'\n'}" ;;
    *) return 1 ;;
  esac
  case "$STOP_WAIT_TEXT" in
    ''|*$'\n'*) STOP_WAIT_TEXT=""; return 1 ;;
  esac
  case "$verdict_head" in
    'wait release='*) STOP_WAIT_VERDICT=wait ;;
    'hint tasks='*) STOP_WAIT_VERDICT=hint ;;
    *) STOP_WAIT_TEXT=""; return 1 ;;
  esac
  return 0
}

ACCEPTANCE_HANDOFF_LINE=""
acceptance_handoff_release() {
  local file lib ticket data root exclusions line pending claim
  ACCEPTANCE_HANDOFF_LINE=""
  [ "$OUTER_PRESENT" = false ] || return 1
  [ "$DEFERRED_ADOPTED" = false ] || return 1
  [ -z "$INNER_BOUND_RUN" ] || return 1
  file="$(zensu_acceptance_handoff_file "$SESSION_ID" 2>/dev/null)" || return 1
  [ -f "$file" ] && [ ! -L "$file" ] || return 1
  if [ "$_SESSION_CODE_REVIEW_DONE" != "true" ] && ( export CLAUDE_PROJECT_DIR="$PROJECT_ROOT"; zensu_hook_enabled selfReview ); then
    return 1
  fi
  pending="$(zensu_pending_review_file 2>/dev/null)" || return 1
  claim="$(zensu_pending_review_claim_file "$pending" 2>/dev/null)" || return 1
  if [ -e "$claim" ] || [ -L "$claim" ]; then return 1; fi
  lib="${CLAUDE_PLUGIN_ROOT}/hooks/lib/acceptance-verify-v1.js"
  [ -f "$lib" ] && [ ! -L "$lib" ] || return 1
  ticket="$(tdd_claimed_review_ticket "$STATE_FILE" 2>/dev/null)" || return 1
  [ -n "$ticket" ] || return 1
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  root="${ZENSU_PROJECT_ROOT:-}"
  [ -n "$root" ] || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_AVR_PLUGIN_DATA ZENSU_AVR_PROJECT_ROOT 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  line="$(MSYS2_ENV_CONV_EXCL="$exclusions" ZENSU_AVR_PLUGIN_DATA="$data" ZENSU_AVR_SESSION_KEY="$SESSION_ID" \
    ZENSU_AVR_PROJECT_ROOT="$root" ZENSU_AVR_HANDOFF_TICKET="$ticket" ZENSU_AVR_LABEL="zensu chain-enforcer" \
    zensu_run_bounded node "$lib" handoff </dev/null 2>/dev/null)" || return 1
  case "$line" in
    *$'\n'*) return 1 ;;
    'ACCEPTANCE HAND-OFF — '*) ;;
    *) return 1 ;;
  esac
  ACCEPTANCE_HANDOFF_LINE="$line"
  return 0
}
BACKGROUND_REVIEW_CLAIM_MARGIN=20
BACKGROUND_REVIEW_HOOK_TIMEOUT=90
BACKGROUND_REVIEW_ARRIVED=false
BACKGROUND_REVIEW_HOLD_COUNTED=false
BACKGROUND_REVIEW_DIRECTIVE=""
BACKGROUND_REVIEW_ARRIVED_PENDING="The report of the background zensu:code-reviewer already reached you, but its review ticket could not be claimed in this Stop, so the claim stays pending: the next Stop or prompt retries it and, once it succeeds, hands you the routing directive."
BACKGROUND_REVIEW_ARRIVED_NOTE="Zensu received the code review's report but could not record it yet; it tries again at the next Stop or prompt, and the review chain continues from there."
BACKGROUND_REVIEW_ARRIVED_LEAD=""
background_review_defer() {
  local held="${1:-}" data exclusions verdict word count of
  BACKGROUND_REVIEW_ARRIVED=false
  BACKGROUND_REVIEW_ARRIVED_LEAD=""
  data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}" 2>/dev/null)" || return 1
  exclusions="$(zensu_msys_env_exclusions ZENSU_BR_PLUGIN_DATA 2>/dev/null)" || exclusions="${MSYS2_ENV_CONV_EXCL:-}"
  verdict="$(MSYS2_ENV_CONV_EXCL="$exclusions" ZENSU_BR_PLUGIN_DATA="$data" ZENSU_BR_SESSION_KEY="$SESSION_ID" \
    ZENSU_BR_HELD="$held" zensu_run_bounded node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/background-review-v1.js" defer </dev/null 2>/dev/null)" || return 1
  read -r word count of <<<"$verdict"
  case "$word" in
    hold)
      count="${count#count=}"
      of="${of#of=}"
      case "$count" in ''|*[!0-9]*) return 1 ;; esac
      case "$of" in ''|*[!0-9]*) return 1 ;; esac
      BACKGROUND_REVIEW_ARRIVED_LEAD="${BACKGROUND_REVIEW_ARRIVED_PENDING} This Stop is claim attempt ${count} of ${of}: once those are spent, the next Stop that still cannot claim it drops the claim, and the review sequence runs again."
      BACKGROUND_REVIEW_HOLD_COUNTED=true
      ;;
    release) BACKGROUND_REVIEW_ARRIVED_LEAD="$BACKGROUND_REVIEW_ARRIVED_PENDING" ;;
    *) return 1 ;;
  esac
  BACKGROUND_REVIEW_ARRIVED=true
  return 0
}
background_review_recover() {
  local store record note limit claim_rel claim_by nap out pid watchdog directive held
  BACKGROUND_REVIEW_ARRIVED=false
  BACKGROUND_REVIEW_HOLD_COUNTED=false
  BACKGROUND_REVIEW_ARRIVED_LEAD=""
  BACKGROUND_REVIEW_DIRECTIVE=""
  zensu_session_key_canonical "$SESSION_ID" || return 1
  [ -n "${CLAUDE_PLUGIN_DATA:-}" ] || return 1
  store="${CLAUDE_PLUGIN_DATA}/background-review/v1"
  record="${store}/records/${SESSION_ID}.json"
  note="${store}/arrivals/${SESSION_ID}.json"
  [ -f "$note" ] && [ ! -L "$note" ] && [ -f "$record" ] && [ ! -L "$record" ] || return 1
  limit="$BACKGROUND_REVIEW_HOOK_TIMEOUT"
  if [ "$STOP_SUPERVISED" = true ]; then
    limit="$(zensu_stop_deadline_seconds 2>/dev/null)" || limit=""
  fi
  case "$limit" in ''|*[!0-9]*) limit=0 ;; esac
  claim_rel=$((limit - BACKGROUND_REVIEW_CLAIM_MARGIN))
  directive=""
  if [ "$SECONDS" -lt "$claim_rel" ] && out="$(mktemp "${TMPDIR:-/tmp}/zensu-br-recovery.XXXXXX" 2>/dev/null)"; then
    claim_by="$(( $(date +%s) - SECONDS + claim_rel ))"
    nap=$((claim_rel - SECONDS + 1))
    ZENSU_BR_CLAIM_BY="$claim_by" bash "${CLAUDE_PLUGIN_ROOT}/hooks/post-review-tdd-delegate.sh" --background-recovery \
      <<<"$INPUT" >"$out" 2>/dev/null &
    pid=$!
    (
      sleeper=""
      trap 'kill "$sleeper" 2>/dev/null; exit 0' TERM
      sleep "$nap" &
      sleeper=$!
      wait "$sleeper"
      kill -TERM "$pid" 2>/dev/null
    ) </dev/null >/dev/null 2>&1 &
    watchdog=$!
    wait "$pid" 2>/dev/null
    kill -TERM "$watchdog" 2>/dev/null
    wait "$watchdog" 2>/dev/null
    directive="$(cat -- "$out" 2>/dev/null)"
    rm -f -- "$out"
  fi
  if [ -n "$directive" ]; then
    BACKGROUND_REVIEW_DIRECTIVE="$directive"
    return 0
  fi
  [ -f "$note" ] && [ ! -L "$note" ] && [ -f "$record" ] && [ ! -L "$record" ] || return 1
  held=""
  if [ "$OUTER_PRESENT" != false ] || [ "$DEFERRED_ADOPTED" != false ] || [ -n "$INNER_BOUND_RUN" ]; then
    held=1
  fi
  background_review_defer "$held" || true
  return 1
}

# Best-effort only: /zensu:doctor has no transcript path of its own, so without
# this note the diagnosis would exist for exactly one Stop and nowhere else.
# A failed write never changes the decision this hook emits.
# Anchored on the project root, NOT on the retired ambient TDD_STATE_DIR: the
# only reader resolves the directory from CLAUDE_PROJECT_DIR, so honoring an
# override here would write the note where /zensu:doctor never looks — and aim
# an unlink outside the session-bound directory.
reviewer_denial_note_path() {
  # Asserts the SAME shape the doctor's filename regex requires, not merely the
  # prefix: a `scv1_` id of any other length would be written to a name the only
  # reader silently never matches, which is the "rename one and doctor goes quiet
  # with everything still green" failure. Defense in depth — no path is known
  # where the resolver emits a non-canonical id.
  zensu_session_key_canonical "$SESSION_ID" || return 1
  printf '%s/.zensu/state/reviewer-spawn-denied-%s.json' "$PROJECT_ROOT" "$SESSION_ID"
}

# Clearing is separate from writing and takes no probe, because it must run on
# the terminal paths this hook exits through early — a note that outlived the
# review it says never happened would have /zensu:doctor reporting a refusal
# forever, which is exactly what the doctor row promises cannot happen.
# The note is the one artifact in `.zensu/state/` written with no lease, and its
# two halves are an unlink and a rename: a clear can remove a note a concurrent
# write has just published, or miss one published an instant later. Both halves
# therefore run inside the same external lease every other writer of this
# directory takes, keyed on this session's own workflow document.
#
# The lease is an IMPROVEMENT, never a precondition. When it cannot be acquired
# the operation still runs unlocked, because failing to write or retire the note
# must never change the Stop decision — the contract this whole diagnostic sits
# under. Both callbacks therefore ALWAYS return 0, which is what makes a non-zero
# result here unambiguously a lease failure rather than a failed operation.
# The one overlap is a lease that acquires and then fails to release: the
# callback already ran and runs a second time. Harmless by construction — the
# clear is `rm -f` and the write republishes identical bytes under a fresh
# timestamp — and preferable to the alternative of silently skipping it.
reviewer_note_locked() {
  # Same `set -u` + bash 3.2 hazard as `zensu_run_bounded`'s guard, and `return 0` IS the right
  # direction here: this function's contract is that it never changes the Stop decision.
  [ "$#" -gt 0 ] || return 0
  _tdd_locked_run "$STATE_FILE" "$@" 2>/dev/null && return 0
  "$@"
  return 0
}

# Reaps every note no session can own any more, not merely this one's. Nothing
# else removes them: a session whose spawn was refused and which then never Stops
# again cannot clear its own note, the doctor is read-only by contract, and there
# is no reaper for `tdd-phase-*.json` either — so without this the file survives
# every process able to explain it.
#
# The set is exactly the one `reviewerDenialRows` already refuses to count: a
# note whose sibling workflow document is gone. So this can never destroy a live
# diagnosis — only files the reader has already stopped believing. The name is
# matched to the same character-exact shape the writer asserts before it, so the
# unlink cannot widen past a note this plugin could have written.
reviewer_denial_notes_reap() {
  local state_dir ttl
  state_dir="$PROJECT_ROOT/.zensu/state"
  [ -d "$state_dir" ] || return 0
  # Cheap pre-check first: this runs on every clear, and the overwhelming
  # majority of Stops have no note to reap. Without it every Stop in every
  # session would pay for a node process to learn there is nothing to do.
  set -- "$state_dir"/reviewer-spawn-denied-scv1_*.json
  [ -f "$1" ] || return 0
  # The SAME TTL the doctor ages a note out against, read from the same config
  # key. A note past it is the one the doctor's own row calls safe to delete.
  # `</dev/null` for the same reason the writer below carries it: this runs inside the
  # lease, and the shared config getter spawns `node` with no redirect of its own whenever
  # its shell pre-check cannot rule the key out, so it cannot be placed in the callee.
  ttl="$(zensu_pending_review_ttl_hours 2>/dev/null </dev/null)" || ttl=0
  case "$ttl" in ''|*[!0-9]*) ttl=0 ;; esac
  # stdin is redirected below alongside the output channels, and that is not
  # cosmetic: this runs INSIDE the lease, whose keeper is a bash coprocess, and a
  # child inheriting those descriptors holds the control channel's write end open
  # after the parent closes it — the keeper then never sees EOF. It does not
  # surface as a hang here; it surfaces as unrelated checks failing later,
  # because the Stop that held the lease finished degraded.
  # The trailing `|| true` keeps this best-effort, which also means a fault
  # inside the script below is SILENT. Everything between the quotes is
  # JavaScript — a stray shell comment in there is a syntax error that reaps
  # nothing and says nothing.
  REAP_DIR="$state_dir" REAP_TTL="$ttl" node -e '
    const fs=require("node:fs"), path=require("node:path");
    const dir=process.env.REAP_DIR, ttl=Number(process.env.REAP_TTL);
    // The same character-exact shape the writer asserts before it writes. This
    // is the one place a Stop unlinks a file belonging to another session, so
    // the name is pinned rather than prefix-matched.
    const NAME=/^reviewer-spawn-denied-(scv1_[a-f0-9]{64})\.json$/;
    let entries;
    try { entries=fs.readdirSync(dir); } catch (e) { process.exit(0); }
    const now=Date.now();
    for (const f of entries) {
      const m=NAME.exec(f); if(!m) continue;
      // Unbound: no workflow document for the session that could have written
      // it. The doctor already refuses to count these, so removing one destroys
      // no diagnosis anybody still reads.
      let dead = entries.indexOf("tdd-phase-"+m[1]+".json") === -1;
      // Past the TTL: its session has not ended a turn in longer than the doctor
      // is willing to believe the note, and cannot clear it itself. `ttl === 0`
      // DISABLES the age-out, exactly as it does on the reading side.
      if (!dead && ttl > 0) {
        try {
          const p=path.join(dir,f);
          const st=fs.lstatSync(p);
          if (!st.isFile() || st.nlink !== 1) continue;
          const parsed=JSON.parse(fs.readFileSync(p,"utf8"));
          const ts=parsed && parsed.detectedAtMs;
          if (Number.isInteger(ts) && ts > 0 && (now-ts)/3600000 > ttl) dead=true;
        } catch (e) {
          // Unreadable or unparseable: the doctor reports it as a note this
          // plugin did not write and tells the user to delete it. Deleting it
          // HERE would silently destroy a file this plugin does not own.
          continue;
        }
      }
      if (!dead) continue;
      try { fs.rmSync(path.join(dir,f),{force:true}); } catch (e) { /* next Stop retries */ }
    }
  ' </dev/null >/dev/null 2>&1 || true
  return 0
}

reviewer_denial_note_clear_unlocked() {
  local note
  reviewer_denial_notes_reap
  note="$(reviewer_denial_note_path)" || return 0
  # The temp carries a per-process suffix (see the writer), so the glob is what
  # reaps a crashed writer's leftover. An unmatched glob is silently ignored
  # under `rm -f`, and the shape guard above has already pinned every character
  # of the name, so this cannot widen past the intended file.
  rm -f "$note" "$note".*.tmp 2>/dev/null || true
  return 0
}

reviewer_denial_note_clear() {
  reviewer_note_locked reviewer_denial_note_clear_unlocked
}

# `</dev/null` on the node child below matches the sibling reaper three functions
# down, which has carried it all along, and the house rule this repository states for
# anything spawned inside the lease. STATE THE MECHANISM HONESTLY, because review
# found the usual account of it questionable and no run in this session settled it:
# the keeper's control channel is the coprocess descriptor pair, NOT fd 0, so a
# redirect of fd 0 cannot by itself detach a child from that pipe. What the redirect
# does guarantee is that the child never BLOCKS reading a shared stdin, which is the
# half that is mechanically certain. Applied because it is free, because the sibling
# has it, and because divergence between two adjacent writers is its own hazard —
# not because the descriptor argument was verified here.
#
# State the CRITERION, never a count: a count of the unredirected children in this
# region has now gone stale twice in two rounds. The rule is that every child which
# could READ stdin carries `</dev/null`; the ones left without it — the `dirname`
# below and the `rm` in `reviewer_denial_note_clear_unlocked` — are argv-only and
# cannot block, which is why they are exempt rather than overlooked. The implementing-turns counter is what made all
# of this hot — this writer was reached only from the blocked-Stop routing site and
# the cap-release site, and now runs on every dirty turn end past the threshold, which
# also makes the reap's own guard pass every time.
reviewer_denial_note_acts() {
  reviewer_spawn_denied || [ "$REVIEWER_DENIAL_STATUS" = "clear" ]
}

reviewer_denial_note_write_unlocked() {
  local note
  reviewer_denial_note_acts || return 0
  note="$(reviewer_denial_note_path)" || return 0
  # Deliberately NOT redirected: `dirname` reads argv and cannot block on stdin, so it
  # is the one child in this lease region the rule above does not apply to.
  [ -d "$(dirname "$note")" ] || return 0
  if reviewer_spawn_denied; then
    # The state directory is writable from inside the session, so the note is
    # written the way every other record in it is: refuse a pre-planted link or
    # hard link outright, then land an exclusive temp file by rename.
    # stdout is redirected too, not just stderr: this hook's stdout IS the Stop
    # decision channel and this runs immediately before emit_block, so a single
    # stray byte here would prefix the decision JSON and lose the block entirely.
    KIND="$REVIEWER_DENIAL_KIND" NOTE="$note" node -e '
      const fs=require("node:fs");
      const note=process.env.NOTE;
      // Per-process temp name. With a deterministic one, every writer unlinked
      // it before creating it, so O_EXCL rejected nobody: two writers could each
      // create their own inode and the losing rename published bytes that
      // process never wrote. A private name means O_EXCL guards the create, and no
      // process removes a path another process owns. It also removes the
      // one-mkdir denial of service: a planted directory at the fixed .tmp made
      // rmSync throw EISDIR and permanently silenced the note.
      const tmp=note+"."+process.pid+".tmp";
      try {
        const st=fs.lstatSync(note);
        if(st.isSymbolicLink()||!st.isFile()||st.nlink!==1) process.exit(0);
      } catch (e) { if(e.code!=="ENOENT") process.exit(0); }
      try {
        const fd=fs.openSync(tmp,
          fs.constants.O_WRONLY|fs.constants.O_CREAT|fs.constants.O_EXCL, 0o600);
        try {
          fs.writeSync(fd, JSON.stringify({
            schemaVersion:1, kind:process.env.KIND||"",
            subagentType:"zensu:code-reviewer", detectedAtMs:Date.now(),
          })+"\n");
        } finally { fs.closeSync(fd); }
        fs.renameSync(tmp, note);
      } catch (e) {
        // A half-written temp file must not outlive the attempt that made it.
        // Safe now that only this pid can name it.
        try { fs.rmSync(tmp,{force:true}); } catch (_) { /* nothing else to do */ }
      }
    ' </dev/null >/dev/null 2>&1 || true
  else
    # The UNLOCKED spelling on purpose: this already runs inside the lease, and
    # the lease is not reentrant — taking it again here would fail to acquire and
    # fall back to an unlocked clear anyway, at the cost of a second keeper
    # process on the Stop path.
    reviewer_denial_note_clear_unlocked
  fi
  return 0
}

reviewer_denial_note() {
  # The probe runs BEFORE the lease is taken. It reads a host-supplied transcript
  # that may sit on slow or network-backed storage, and holding this directory's
  # lease across that read would make every other writer of it wait on a path
  # with no deadline above it. The probe memoizes, so the callback re-reads
  # nothing and the verdict it acts on is the same one.
  reviewer_spawn_denial_probe
  reviewer_denial_note_acts || return 0
  reviewer_note_locked reviewer_denial_note_write_unlocked
}

inner_flags_ok() {
  local flag
  for flag in "$SESSION_ACTIVE" "$SESSION_IMPL_COMPLETE" "$SESSION_CHAIN_DONE" "$_SESSION_CODE_REVIEW_DONE"; do
    case "$flag" in
      true|false) ;;
      *) return 1 ;;
    esac
  done
}

INNER_FIELDS=""
if INNER_FIELDS="$(tdd_chain_snapshot "$STATE_FILE" "$SESSION_ID" stop-fields 2>/dev/null)"; then
  INNER_STATUS=0
else
  INNER_STATUS=$?
fi
case "$INNER_STATUS" in
  0)
    IFS=$'\t' read -r SESSION_ACTIVE SESSION_IMPL_COMPLETE SESSION_CHAIN_DONE \
      _SESSION_CODE_REVIEW_DONE INNER_BOUND_RUN INNER_BOUND_ATTEMPT \
      INNER_BOUND_RETURN_STAGE INNER_BOUND_CHAIN <<<"$INNER_FIELDS"
    inner_flags_ok || {
      DECISION_EMITTED=true
      printf '%s\n' '{"decision":"block","reason":"Zensu review-chain Stop denied: current-session inner state is corrupt or unsafe."}'
      exit 0
    }
    ;;
  1)
    # SessionStart creates this baseline before any model action. Once the
    # immutable session context is bound, a missing baseline is deletion or an
    # incomplete initialization and must never be reinterpreted as inactivity.
    #
    # It keeps BLOCKING — that is the whole point, and nothing here relaxes it.
    # What changed is the remedy: "repair the Session Control state" named no
    # command, in a state where the capability gate denies every tool and only
    # the two commands the Bash recognizer admits are reachable. The same remedy
    # the capability gate now names is the one that exists.
    #
    # The remedy is QUALIFIED, and the qualifier is load-bearing rather than
    # hedging. This arm is selected by tdd_chain_snapshot's `[ -e "$state_file" ]`
    # test, and `test -e` FOLLOWS symlinks — so a DANGLING symlink at the document
    # path lands here too, while every other reader of that path uses lstat and
    # answers "unsafe" instead: classifyWorkflowBaseline, revalidateWorkflowState
    # and the doctor row all refuse to rebuild over something that is sitting
    # there. Promising an unconditional rebuild here would send that user to a
    # repair that refuses by design. Naming the condition is what keeps this arm
    # and the repair from contradicting each other.
    DECISION_EMITTED=true
    printf '%s\n' '{"decision":"block","reason":"Zensu review-chain Stop denied: the mandatory current-session workflow baseline is missing. Do not infer completion. If the record is intact and served AND the document is genuinely absent rather than replaced, run /zensu:adopt-session to see the diagnosis and /zensu:adopt-session --confirm to rebuild it. The diagnosis is what tells the two apart: a symlink, a hard link or a non-file at that path is a tamper signal, the repair refuses it by design, and the remedy there is to inspect it and start a fresh Claude Code session."}'
    exit 0
    ;;
  *)
    DECISION_EMITTED=true
    printf '%s\n' '{"decision":"block","reason":"Zensu review-chain Stop denied: current-session inner state is corrupt or unsafe."}'
    exit 0
    ;;
esac

OUTER_STATUS=1
OUTER_JSON=""
if [ -r "$AUTOPILOT_STATE_LIB" ]; then
  # shellcheck disable=SC1090
  source "$AUTOPILOT_STATE_LIB"
  if OUTER_JSON="$(autopilot_read_active_strict "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
    OUTER_STATUS=0
  else
    OUTER_STATUS=$?
  fi
fi

# Records that a decision has been written to stdout. An advisory that runs AFTER
# a decision-bearing call must be able to tell a release from a block: an outer
# Autopilot run can block on the very release path the implementing-phase nudge
# sits on, and a stderr line asserting "Stop is not blocked" beside a
# decision:"block" on stdout contradicts the authoritative channel.
emit_block() {
  DECISION_EMITTED=true
  printf '%s\0%s' "$1" "$STOP_NOTICES" | node -e '
    const [reason, systemMessage] = require("node:fs").readFileSync(0, "utf8").split("\0");
    process.stdout.write(JSON.stringify(systemMessage ? {decision:"block",reason,systemMessage} : {decision:"block",reason}));
  '
  echo
}

OUTER_UNREADABLE_REASON="the project-local Autopilot state could not be read, because its lock could not be taken or its storage or path failed a safety check, so whether this session owns an active run is unknown. That is not a no-run answer. Retry the Stop once the concurrent Autopilot operation has finished; if it keeps failing, run /zensu:doctor, whose autopilot row reads the same records without taking the project lease. Do not infer completion."

if [ "$OUTER_STATUS" -eq 5 ]; then
  emit_block "Zensu Autopilot Stop denied: ${OUTER_UNREADABLE_REASON}"
  exit 0
fi

# A corrupt/orphaned outer inventory is authoritative and must fail closed
# before deferred-review adoption, inner counters, or any other mutation.
if [ "$OUTER_STATUS" -gt 1 ]; then
  emit_block "Zensu Autopilot Stop denied: project-local durable state is corrupt or unsafe. Repair or explicitly cancel it; do not infer completion."
  exit 0
fi

if [ "$OUTER_STATUS" -eq 1 ] && [ -n "$INNER_BOUND_RUN" ]; then
  emit_block "Zensu Autopilot Stop denied: the current inner generation is bound to run ${INNER_BOUND_RUN}, but its project-local active pointer is missing. Restore or explicitly repair the durable outer state; do not infer completion."
  exit 0
fi

outer_fields() {
  printf '%s' "$OUTER_JSON" | node -e '
    let input="";
    process.stdin.on("data",c=>input+=c);
    process.stdin.on("end",()=>{ try {
      const s=JSON.parse(input||"{}");
      if(!s.tdd || typeof s.tdd.headUpdateRequired!=="boolean")process.exit(3);
      process.stdout.write([s.runId,s.ownerSessionId,s.stage,s.nextActionCode,
        s.tdd.headUpdateRequired].join("\t"));
    } catch (_) { process.exit(3); } });
  ' 2>/dev/null
}

outer_reload() {
  if OUTER_JSON="$(autopilot_read_active "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then OUTER_STATUS=0; else OUTER_STATUS=$?; fi
}

outer_is_stop_terminal() {
  [ "$OUTER_STATUS" -eq 0 ] || return 1
  printf '%s' "$OUTER_JSON" | node -e '
    try {
      const s=JSON.parse(require("fs").readFileSync(0,"utf8")||"{}");
      // BLOCKED is stop-releasing but still resumable and project-owning.  It
      // must never be treated as historical for standalone/deferred adoption.
      process.exit(["DONE","CANCELLED"].includes(s.stage)?0:1);
    } catch (_) { process.exit(2); }
  ' 2>/dev/null
}

outer_apply_block() {
  local run_id="$1" code="$2" suffix="$3" payload state generation event_key event_id verified
  state="$(autopilot_read_run "$run_id" "$PROJECT_ROOT" 2>/dev/null)" || return 1
  generation="$(printf '%s' "$state" | node -e '
    let input="";process.stdin.on("data",c=>input+=c);process.stdin.on("end",()=>{try{
      const s=JSON.parse(input); if(!Array.isArray(s.events)||typeof s.stage!=="string")process.exit(3);
      process.stdout.write(`${s.stage}:${s.events.length}`);
    }catch(_){process.exit(3);}});
  ' 2>/dev/null)" || return 1
  event_key="$(RUN="$run_id" CODE="$code" SUFFIX="$suffix" GENERATION="$generation" node -e '
    const crypto=require("crypto");
    process.stdout.write(crypto.createHash("sha256").update(JSON.stringify([
      process.env.RUN,process.env.CODE,process.env.SUFFIX,process.env.GENERATION
    ])).digest("hex"));
  ')" || return 1
  event_id="outer-block-${event_key}"
  payload="$(CODE="$code" node -e 'process.stdout.write(JSON.stringify({code:process.env.CODE}))')"
  autopilot_apply_event "$run_id" "$event_id" BLOCK "$payload" \
    "$PROJECT_ROOT" "$SESSION_ID" >/dev/null 2>&1 || return 1
  verified="$(autopilot_read_run "$run_id" "$PROJECT_ROOT" 2>/dev/null)" || return 1
  printf '%s' "$verified" | CODE="$code" EVENT_ID="$event_id" node -e '
    let input="";process.stdin.on("data",c=>input+=c);process.stdin.on("end",()=>{try{
      const s=JSON.parse(input),last=Array.isArray(s.events)&&s.events[s.events.length-1];
      const ok=s.stage==="BLOCKED"&&s.blocked&&s.blocked.code===process.env.CODE
        &&last&&last.eventId===process.env.EVENT_ID&&last.eventType==="BLOCK"
        &&last.payload&&last.payload.code===process.env.CODE;
      process.exit(ok?0:3);
    }catch(_){process.exit(3);}});
  ' 2>/dev/null
}

# Explicit Autopilot escapes are audited state transitions. They never forge a
# successful terminus and they take precedence over inner-chain enforcement.
if [ "$OUTER_STATUS" -eq 0 ] && { [ "${ZENSU_AUTOPILOT:-}" = "off" ] || ! zensu_hook_enabled autopilotEnforcer; }; then
  # The escape decision is a current-pointer proof, not a cached-status check.
  # Reconcile/read under the project lock so a historical DONE/CANCELLED
  # snapshot cannot release a concurrently published active run.
  if OUTER_JSON="$(autopilot_reconcile_stop_active "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
    OUTER_STATUS=0
  else
    OUTER_STATUS=$?
    # Every release in this escape branch retires a refusal note for the same
    # reason the inner-guard escapes below do: once it releases, this session's
    # Stop never routes the inner chain again, so nothing else could remove it.
    if [ "$OUTER_STATUS" -eq 1 ]; then reviewer_denial_note_clear; exit 0; fi
    if [ "$OUTER_STATUS" -eq 5 ]; then emit_block "Zensu Autopilot escape denied: ${OUTER_UNREADABLE_REASON}"; exit 0; fi
    emit_block "Zensu Autopilot escape denied: current durable state could not be proven safely."
    exit 0
  fi
  FIELDS="$(outer_fields)" || { emit_block "Zensu Autopilot state is corrupt; the requested escape could not be audited. Repair or cancel the project-local state explicitly."; exit 0; }
  IFS=$'\t' read -r OUTER_RUN OUTER_OWNER OUTER_STAGE _ <<<"$FIELDS"
  case "$OUTER_STAGE" in DONE|BLOCKED|CANCELLED) reviewer_denial_note_clear; exit 0 ;; esac
  if [ "$OUTER_OWNER" != "$SESSION_ID" ]; then
    emit_block "Zensu Autopilot Stop denied: the active durable run belongs to another top-level session and cannot be escaped here. Only its original owner task/session may resume or cancel it; a fresh session cannot take ownership. Reopen the owner task or perform explicit manual state recovery."
    exit 0
  fi
  if [ "${ZENSU_AUTOPILOT:-}" = "off" ]; then ESCAPE_CODE=ZENSU_AUTOPILOT_OFF; else ESCAPE_CODE=AUTOPILOT_ENFORCER_DISABLED; fi
  case "$OUTER_STAGE" in DONE|BLOCKED|CANCELLED) ;;
    *) outer_apply_block "$OUTER_RUN" "$ESCAPE_CODE" "escape-${OUTER_STAGE}" || {
         emit_block "Zensu Autopilot escape failed to persist BLOCKED; Stop remains denied to avoid an unaudited bypass."
         exit 0
       } ;;
  esac
  reviewer_denial_note_clear
  exit 0
fi
outer_finish() {
  local fields run_id owner stage action head_update_required count cap
  local budget_json budget_fields budget_blocked reconcile_rc budget_rc
  local review_wait wait_seats wait_until
  local stale_retry="${1:-false}"

  # Re-read and, when necessary, reconcile the current Outer+Inner generation
  # under the canonical Outer -> Inner lock order. Never decide from the stale
  # snapshots captured when this Stop invocation began: a newer TDD attempt may
  # already own both files by the time inner-first routing reaches this point.
  if OUTER_JSON="$(autopilot_reconcile_stop_active "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
    OUTER_STATUS=0
  else
    reconcile_rc=$?
    OUTER_STATUS=$reconcile_rc
    case "$reconcile_rc" in
      1) return 0 ;;
      5) emit_block "Zensu Autopilot Stop denied: ${OUTER_UNREADABLE_REASON}"; return 0 ;;
      *) emit_block "Zensu Autopilot Stop denied: project-local durable state could not be reconciled safely. Repair or explicitly cancel it; do not infer completion."; return 0 ;;
    esac
  fi

  fields="$(outer_fields)" || { emit_block "Zensu Autopilot Stop denied: validated state fields could not be read."; return 0; }
  IFS=$'\t' read -r run_id owner stage action head_update_required <<<"$fields"
  case "$stage" in
    DONE|BLOCKED|CANCELLED) return 0 ;;
  esac
  if [ "$owner" != "$SESSION_ID" ]; then
    emit_block "Zensu Autopilot Stop denied: active run ${run_id} is owned by another top-level session. Only the original owner task/session may continue, resume, or cancel it; a fresh session cannot take ownership. Reopen the owner task or perform explicit manual state recovery."
    return 0
  fi

  # Reconciliation can move the run to its return stage or to audited BLOCKED.
  case "$stage" in
    DONE|BLOCKED|CANCELLED) return 0 ;;
  esac

  cap=12
  if review_wait="$(outer_review_wait)"; then
    IFS=$'\t' read -r wait_seats wait_until <<<"$review_wait"
    if [ "$wait_seats" = 1 ]; then
      wait_seats="1 review seat of this session is"
    else
      wait_seats="${wait_seats} review seats of this session are"
    fi
    outer_stage_block "$run_id" "$stage" "$action" "$head_update_required" uncounted \
      "${wait_seats} still in flight and their evidence lease takes results until ${wait_until}, so this Stop does not count against the stage budget of ${cap}; their results arrive as task notifications. "
    return 0
  fi
  if budget_json="$(autopilot_increment_stop_budget_capped "$run_id" "$stage" \
      "$PROJECT_ROOT" "$SESSION_ID" "$cap" STOP_BUDGET_EXHAUSTED 2>/dev/null)"; then
    :
  else
    budget_rc=$?
    if [ "$budget_rc" -eq 4 ] && [ "$stale_retry" != "true" ]; then
      # Stage/event generation changed after reconciliation but before the
      # capped mutation. Re-route exactly once from fresh state so the response
      # names the new action and the stale generation remains byte-stable.
      if OUTER_JSON="$(autopilot_read_active_strict "$PROJECT_ROOT" "$SESSION_ID" 2>/dev/null)"; then
        OUTER_STATUS=0
        outer_finish true
      else
        OUTER_STATUS=$?
        if [ "$OUTER_STATUS" -ne 1 ]; then
          emit_block "Zensu Autopilot Stop denied: durable state changed and could not be re-read safely."
        fi
      fi
      return 0
    fi
    emit_block "Zensu Autopilot Stop denied: stage budget could not be persisted safely for run ${run_id}."
    return 0
  fi
  budget_fields="$(printf '%s' "$budget_json" | node -e '
    try {
      const b=JSON.parse(require("fs").readFileSync(0,"utf8"));
      if(!Number.isSafeInteger(b.count)||b.count<0||typeof b.blocked!=="boolean")process.exit(3);
      process.stdout.write(`${b.count}\t${b.blocked}`);
    } catch (_) { process.exit(3); }
  ' 2>/dev/null)" || {
    emit_block "Zensu Autopilot Stop denied: the persisted stage-budget result is invalid."
    return 0
  }
  IFS=$'\t' read -r count budget_blocked <<<"$budget_fields"
  if [ "$budget_blocked" = "true" ]; then
    stop_notice "zensu autopilot: Stop budget exhausted in ${stage}; run moved to audited BLOCKED (never DONE)."
    return 0
  fi

  outer_stage_block "$run_id" "$stage" "$action" "$head_update_required" "${count}/${cap}" ""
  return 0
}

outer_stage_block() {
  local run_id="$1" stage="$2" action="$3" head_update_required="$4" budget="$5" note="$6"
  if [ "$head_update_required" = "true" ]; then
    emit_block "STOP intercepted by durable Zensu Autopilot run ${run_id}. stage=${stage}; prerequisiteActionCode=UPDATE_PR_HEAD; nextActionCode=${action}; stopBlock=${budget}. FIRST execute prerequisite action UPDATE_PR_HEAD: re-run the configured gates, push the fixes, read the resulting PR head, and persist the exact PR_HEAD_UPDATED event. Only after that succeeds continue the static stage action ${action}. ${note}Inner TDD completion never releases the outer run; only DONE, BLOCKED, or CANCELLED may stop."
  else
    emit_block "STOP intercepted by durable Zensu Autopilot run ${run_id}. stage=${stage}; nextActionCode=${action}; stopBlock=${budget}. Continue exactly that closed next action. ${note}Inner TDD completion never releases the outer run; only DONE, BLOCKED, or CANCELLED may stop."
  fi
}

outer_review_wait() {
  local probe="${CLAUDE_PLUGIN_ROOT}/hooks/lib/review-evidence-hook-v1.js"
  local native_plugin_data msys_env_exclusions line seats until
  [ -f "$probe" ] && [ ! -L "$probe" ] || return 1
  native_plugin_data="$(bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-host-path.sh" "${CLAUDE_PLUGIN_DATA:-}")" || return 1
  msys_env_exclusions="$(zensu_msys_env_exclusions CLAUDE_PLUGIN_DATA)" || return 1
  line="$(
    cd -P -- "$(dirname "$probe")" || exit 1
    printf '%s' "$INPUT" | MSYS2_ENV_CONV_EXCL="$msys_env_exclusions" \
      CLAUDE_PLUGIN_DATA="$native_plugin_data" zensu_run_bounded node ./review-evidence-hook-v1.js wait 2>/dev/null
  )" || return 1
  IFS=$'\t' read -r seats until <<<"$line"
  case "$seats" in ''|0|*[!0-9]*) return 1 ;; esac
  case "$until" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]Z) ;;
    *) return 1 ;;
  esac
  printf '%s\t%s\n' "$seats" "$until"
}

# Corrupt outer state must be handled before project-wide deferred review
# adoption. A valid active outer run also never adopts an unrelated pending
# marker: its TDD attempt is explicitly run/attempt/chain bound.
OUTER_PRESENT=false
[ "$OUTER_STATUS" -ne 1 ] && OUTER_PRESENT=true

INNER_ENABLED=true
zensu_hook_enabled chainEnforcer || INNER_ENABLED=false

# Both escapes retire a refusal note for the same reason the terminal exits do:
# this session's Stop will never route the inner chain again, so nothing else
# could ever remove it and /zensu:doctor would warn about it forever.
zensu_render_bypass_release() {
  local rendered
  rendered="$(zensu_bypass_display "$(tdd_state_file "$SESSION_ID")")"
  [ -n "$rendered" ] \
    && stop_notice "Gates bypassed during this session: $rendered"
  return 0
}
if [ "${ZENSU_CHAIN:-}" = "off" ]; then
  tdd_record_bypass "$SESSION_ID" ZENSU_CHAIN 2>/dev/null || true
  zensu_render_bypass_release
  reviewer_denial_note_clear
  outer_finish
  exit 0
fi
if [ "$INNER_ENABLED" != "true" ]; then
  zensu_render_bypass_release
  reviewer_denial_note_clear
  outer_finish
  exit 0
fi

# Evaluate a completed/cancelled historical pointer against the current inner generation before the
# usual inner-first routing. Matching run/attempt/chain means the outer audit
# already owns the terminus. A standalone or stale/mismatched inner generation
# continues through normal review enforcement.
OUTER_RELEASE_STAGE=""
if [ "$OUTER_STATUS" -eq 0 ]; then
  OUTER_RELEASE_STAGE="$(printf '%s' "$OUTER_JSON" | node -e '
    try { process.stdout.write(JSON.parse(require("fs").readFileSync(0,"utf8")).stage || ""); }
    catch (_) { process.exit(3); }
  ' 2>/dev/null)" || OUTER_RELEASE_STAGE=""
fi
if [ "$OUTER_RELEASE_STAGE" = "BLOCKED" ]; then
  # BLOCKED releases Stop but remains resumable and keeps ownership. Prove the
  # current exact binding atomically, and never retire it or adopt queued work.
  if [ "$SESSION_ACTIVE" = "true" ] && [ "$SESSION_IMPL_COMPLETE" = "true" ] \
      && [ "$SESSION_CHAIN_DONE" != "true" ] && [ -n "$INNER_BOUND_RUN" ] \
      && autopilot_terminal_owns_inner_current "$INNER_BOUND_RUN" "$PROJECT_ROOT" \
        "$SESSION_ID" "$INNER_BOUND_ATTEMPT" "$INNER_BOUND_RETURN_STAGE" \
        "$INNER_BOUND_CHAIN"; then
    # The outer audit has abandoned this review, so nothing here will ever route
    # the inner chain again. One of several retire sites — see the roster in the
    # "Host-Refused Reviewer Spawn" section of CLAUDE.md.
    reviewer_denial_note_clear
    exit 0
  fi
  # BLOCKED does not own an unrelated standalone or mismatched Inner. Keep the
  # resumable Outer present, but let that unfinished Inner reach the ordinary
  # review routing (or the bound-generation fail-closed check) below.
fi
if outer_is_stop_terminal; then
  # A terminal pointer owns only its exact still-armed inner generation. It is
  # otherwise historical and must not suppress later standalone/deferred review
  # work merely because the pointer remains project-local for auditability.
  OUTER_PRESENT=false
  if [ "$SESSION_ACTIVE" = "true" ] && [ "$SESSION_IMPL_COMPLETE" = "true" ] \
      && [ "$SESSION_CHAIN_DONE" != "true" ] && [ -n "$INNER_BOUND_RUN" ]; then
    # Retire the exact historical Inner under the canonical Outer -> Inner lock
    # order. Besides closing the stale-terminal race, this prevents a queued
    # deferred review from starving forever behind a terminal run's old Inner.
    if autopilot_reset_inner "$INNER_BOUND_RUN" "$PROJECT_ROOT" "$SESSION_ID" \
        "$INNER_BOUND_ATTEMPT" "$INNER_BOUND_CHAIN"; then
      SESSION_ACTIVE=false; SESSION_IMPL_COMPLETE=false; SESSION_CHAIN_DONE=false
      _SESSION_CODE_REVIEW_DONE=false; INNER_BOUND_RUN=""; INNER_BOUND_ATTEMPT=""
      INNER_BOUND_RETURN_STAGE=""; INNER_BOUND_CHAIN=""
    else
      outer_reload
      if [ "$OUTER_STATUS" -eq 0 ] && ! outer_is_stop_terminal; then
        outer_finish
        exit 0
      elif [ "$OUTER_STATUS" -gt 1 ]; then
        emit_block "Zensu Autopilot Stop denied: terminal release raced with unsafe durable state."
        exit 0
      fi
      # The same terminal pointer does not own this Inner. Continue through
      # ordinary review enforcement instead of releasing it.
    fi
  fi
fi

ADOPT_ELIGIBLE=false
DEFERRED_ADOPTED=false
if [ "$OUTER_PRESENT" = false ]; then
  if [ "$SESSION_ACTIVE" != "true" ]; then
    ADOPT_ELIGIBLE=true
  elif [ "$SESSION_IMPL_COMPLETE" = "true" ] && [ "$SESSION_CHAIN_DONE" = "true" ]; then
    ADOPT_ELIGIBLE=true
  fi
fi

if [ "$ADOPT_ELIGIBLE" = "true" ]; then
  # Behavioral, not wording: this seeds the `vanilla` flag of an adopted deferred
  # review that has no prior state to freeze from. It reads the EFFECTIVE mode so an
  # adopted chain gets the discipline this session actually chose — the adopting
  # session's own marker, then the config.
  if zensu_tdd_strict_effective "$PROJECT_ROOT" "${ZENSU_SESSION_KEY:-}"; then VANILLA_SEED=false; else VANILLA_SEED=true; fi
  if ! declare -F autopilot_adopt_pending_review >/dev/null 2>&1; then
    emit_block "Zensu review-chain Stop denied: the durable Outer-lock adoption helper is unavailable. Repair the plugin runtime before claiming deferred review work."
    exit 0
  fi
  if autopilot_adopt_pending_review "$PROJECT_ROOT" "$SESSION_ID" \
      "$VANILLA_SEED" "$(zensu_pending_review_ttl_hours)" "$DEFERRED_OWNER_PID"; then
    DEFERRED_ADOPTED=true
  else
    ADOPT_RC=$?
    case "$ADOPT_RC" in
      # rc=6 has TWO causes and they are not the same state. Either there is no
      # pending marker or claim at all, or a nonterminal run holds this working
      # tree and the fence weighed the hold as not concerning this Stop. Both are
      # a normal no-work result here, and no new code distinguishes them on
      # purpose: the Stop decision is identical, and a third code would have to be
      # understood by every caller of the adoption verb to buy nothing.
      #
      # The SECOND cause has a consequence worth naming where a reader will meet
      # it: the fence returns before `tdd_adopt_pending_review` runs, and that
      # call owns the `rm -f` for an EXPIRED marker. So a stale marker under a
      # held tree is not reaped by this Stop. It is inert while stale and the
      # first adoption after the hold clears removes it -- a leak, not a wedge.
      6) ;;
      4)
        # A nonterminal durable run holds this working tree. Occupancy is
        # CONTAINMENT in both directions unless exactly one key is a folder
        # outside every git work tree, so the holder may be a run driving a
        # worktree nested below this tree -- or above it. The hold
        # therefore persists for as long as that run stays nonterminal, and the
        # previous wording ("retry Stop") prescribed a retry that could never
        # succeed. Name the holder instead.
        #
        # Take the sentence the fence PUBLISHED and never re-derive one. It was
        # rendered from the record the fence actually judged; any read here would
        # happen after that fence returned, and the worker reports
        # `preferred || holders[0]`, so a second FOREIGN run publishing in the
        # window could be named instead. There is deliberately NO fallback read:
        # the hook and the library always come from one tree (the plugin root is
        # derived from this script and re-checked above), so a non-publishing
        # library cannot pair with a publishing hook — and the only way the value
        # is empty is that the render itself failed, in which case a second read
        # would be a fresh chance to name the WRONG run rather than a recovery.
        # Removing it also removes this file's last module-private call.
        DEFERRED_HOLD_TEXT="${ZENSU_AUTOPILOT_WORKSPACE_HOLD_TEXT:-}"
        if [ -z "$DEFERRED_HOLD_TEXT" ]; then
          # The holder could not be read, so ownership is UNKNOWN here — and the
          # own-run case is the LIKELY one on this branch, because it is reached
          # under the same lease contention that made the read fail. Prescribing
          # a release would therefore aim `--autopilot-release` at this session's
          # own live generation in exactly the state the renderer withholds it.
          # Name the condition and the two possibilities instead of a command.
          DEFERRED_HOLD_TEXT="the holding run could not be identified from here; if it belongs to another session, ask that session to finish or cancel it, and if it is this session's own run, finish or repair it rather than releasing it"
        fi
        # The holder clause goes LAST, so a future reword cannot append prose to
        # a command the way an earlier spelling produced `--confirm.`.
        emit_block "Zensu Autopilot Stop denied: a nonterminal durable Autopilot run holds this working tree, so this Stop can neither adopt deferred review work here nor infer completion. Retrying Stop cannot clear the hold while that run stays nonterminal. ${DEFERRED_HOLD_TEXT}"
        exit 0
        ;;
      *)
        emit_block "Zensu review-chain Stop denied: deferred-review adoption could not prove a safe absent/DONE/CANCELLED Outer generation (rc=${ADOPT_RC}). The pending review remains retryable."
        exit 0
        ;;
    esac
  fi
  if INNER_FIELDS="$(tdd_chain_snapshot "$STATE_FILE" "$SESSION_ID" stop-fields 2>/dev/null)"; then
    IFS=$'\t' read -r SESSION_ACTIVE SESSION_IMPL_COMPLETE SESSION_CHAIN_DONE \
      _SESSION_CODE_REVIEW_DONE INNER_BOUND_RUN INNER_BOUND_ATTEMPT \
      INNER_BOUND_RETURN_STAGE INNER_BOUND_CHAIN <<<"$INNER_FIELDS"
    inner_flags_ok || { emit_block "Zensu review-chain Stop denied: adopted inner state could not be validated."; exit 0; }
  else
    SNAPSHOT_RC=$?
    if [ "$SNAPSHOT_RC" -eq 64 ]; then
      emit_block "Zensu review-chain Stop denied: adopted inner state could not be validated."
      exit 0
    fi
    if [ "$SNAPSHOT_RC" -eq 1 ]; then
      SESSION_ACTIVE=false; SESSION_IMPL_COMPLETE=false; SESSION_CHAIN_DONE=false
      _SESSION_CODE_REVIEW_DONE=false; INNER_BOUND_RUN=""; INNER_BOUND_ATTEMPT=""
      INNER_BOUND_RETURN_STAGE=""; INNER_BOUND_CHAIN=""
    else
    emit_block "Zensu review-chain Stop denied: deferred-review adoption left invalid inner state."
    exit 0
    fi
  fi
fi

# The ONE renderer of the Autopilot link flags. Two hand-authored copies existed —
# same three variables, same `printf '%q'` quoting, same command shape — and their
# guards had already drifted apart cosmetically (`[ -n "$INNER_BOUND_RUN" ]` against
# `[ -n "${INNER_BOUND_RUN:-}" ]`), which is the fingerprint of a second authoring
# rather than of a shared intent. Nothing held them together, so a change to the
# quoting or to the flag names would have landed in one and not the other.
#
# It carries its OWN leading space and answers EMPTY when the run id is empty, so both
# call sites append it unconditionally and neither needs a guard of its own.
#
# It takes the three values as PARAMETERS rather than reading the `INNER_BOUND_*`
# globals. That is what makes it liftable: `hooks/post-review-tdd-delegate.sh` builds
# the byte-identical triple from its own differently-named globals, and a function that
# reads this file's variable names can never serve it. Moving this into `hooks/lib/` to
# collapse that residual is NOT taken here — it is a second hook's change with its own
# review — but the signature no longer stands in the way. THE TRIGGER, restated because the
# first version fired on a formatting edit and bought nothing: a change to the SHAPE of
# the flag sequence — a flag added, removed, renamed or reordered — or a third shell
# renderer of the same triple. Re-indenting the delegate's line is not that.
#
# The two copies are no longer merely "pinned separately": C61 compares the delegate's
# flag sequence against this renderer's, so a divergence in what `zensu-log.sh` parses
# fails loudly. What is still unheld is the OPERAND quoting, which legitimately differs
# between the two (conversions here, pre-quoted variables there). The remaining copy after that
# would be `shapeCommand` in chain-recovery-v1.js, which is JS and structurally out of
# reach of any shell function.
#
# Callers pass `${INNER_BOUND_*:-}`: the four are always written together today, so
# reading an unset one is latent rather than live, but a `set -u` abort in the middle of
# a Stop is not a failure mode worth leaving one edit away.
zensu_autopilot_link_args() {
  local run="${1:-}" attempt="${2:-}" chain="${3:-}"
  [ -n "$run" ] || return 0
  printf ' --autopilot-run %q --autopilot-attempt %q --chain-id %q' "$run" "$attempt" "$chain"
}

# Counts a TURN spent with an armed chain still at `implementing` and real source
# changes in the tree, and past the configured bound says so once on stderr. It
# never blocks: a long legitimate implementation genuinely spans many turns, so a
# false positive may cost a line of text and must never wedge a chain. Every
# failure returns 0 with the release untouched — a diagnostic that changes a
# routing decision is worse than no diagnostic.
#
# The three GIT_* variables are unset for the reason `_tc_git` in zensu-log.sh
# states: a careless or inherited prefix would otherwise point the probe at a
# different tree. That helper unsets thirteen; this one deliberately does not
# widen to match, because it gates an advisory rather than a refusal, and the
# panel finding proposing the wider list was judged a false positive on exactly
# that ground. `</dev/null` keeps a child from holding a lease keeper's pipe open.
#
# The pathspec excludes the plugin's own `.zensu` tree. Phase 2 writes a plan and
# a log there unconditionally, so without it every chain reads as dirty from its
# second turn onward in any repository that tracks those artifacts, and the probe
# would stop discriminating at all.
zensu_impl_code_root_changes() {
  local document="" native_root native_state report
  [ -n "${STATE_FILE:-}" ] && [ -f "$STATE_FILE" ] && [ ! -L "$STATE_FILE" ] || return 0
  IFS= read -r -d '' document < "$STATE_FILE" 2>/dev/null
  case "$document" in
    (*'"codeRoots"'*) ;;
    (*) return 0 ;;
  esac
  command -v node >/dev/null 2>&1 || return 0
  native_root="$(_tdd_native_path "$PROJECT_ROOT")" || return 0
  native_state="$(_tdd_native_path "$STATE_FILE")" || return 0
  report="$(zensu_run_bounded node "${CLAUDE_PLUGIN_ROOT}/hooks/lib/code-roots-v1.js" count --anchor "$native_root" --workflow "$native_state" 2>/dev/null </dev/null)" || return 0
  printf '%s\n' "$report" | awk -F '\t' '$1 == "count" && $3 ~ /^[0-9]+$/ && $3 > 0 { print "code root " $2; exit }'
}

zensu_impl_stop_nudge() {
  local threshold count changed complete_cmd nudge_denial_attempt status_cmd probe_rc
  # This runs AFTER outer_finish, which can emit a decision:"block" for a durable
  # Autopilot run on this very path. In that state the turn did not end, so
  # counting it would be wrong and saying "Stop is not blocked" would contradict
  # the decision already on stdout. Neither happens.
  # An `if`, not `[ … ] && …`: this file states twice that the short-circuit form leaves a
  # non-zero status on the false branch, and new code should not be the exception.
  if [ "${DECISION_EMITTED:-false}" = "true" ]; then return 0; fi
  # The FREE check comes first. `zensu_impl_stop_nudge_after` spawns node whenever its
  # shell pre-check cannot rule the key out, and on a host with no git this function can
  # never fire, so learning a threshold that will never be compared cost a process spawn
  # at every turn end of every armed-but-incomplete chain — on a branch whose contract is
  # to release immediately. Ordering only: no branch changes its verdict, because neither
  # test reads anything the other writes.
  command -v git >/dev/null 2>&1 || return 0
  threshold="$(zensu_impl_stop_nudge_after 2>/dev/null)" || return 0
  case "$threshold" in ''|*[!0-9]*) return 0 ;; esac
  [ "$threshold" -gt 0 ] 2>/dev/null || return 0
  # No pipeline here: a `| head` would replace git's own exit status with head's,
  # so a missing repository would read as a clean tree instead of as a failure.
  # The watchdog ladder lives in `zensu_run_bounded`, shared with the transcript
  # probe. The command is spelled ONCE here: three arms each repeating this line meant
  # the pathspec below existed in triplicate, and since the arms are mutually exclusive
  # per host, a divergence between them could not fail behaviourally on any machine.
  # A hand-rolled background-plus-poll watchdog was rejected as well — it adds latency
  # to every counted Stop and leaves a temp file and a killed child on a path whose
  # whole contract is to release immediately.
  if changed="$(
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
    zensu_run_bounded git --no-optional-locks -C "$PROJECT_ROOT" status --porcelain \
      -- . ':(exclude).zensu' 2>/dev/null </dev/null
  )"; then
    :
  else
    probe_rc=$?
    # An INTERRUPTED probe is not a clean tree, and before this branch the two were the
    # same silence. The watchdog made that reachable: a killed child exits 124, 137 or
    # 143, and on stalled storage the tree may well be dirty. The counter-failure arms
    # below say so for their own class of "measurement did not happen"; this is the same
    # class on the input side.
    #
    # DISCRIMINATE ON THE STATUS, and only on those three. A first version fired on every
    # non-zero exit and asserted the watchdog as the cause — which is wrong twice. `git
    # status` also exits 128 for a directory that is not a repository at all, for
    # `safe.directory` dubious ownership and for a corrupt index; nothing above this line
    # establishes that `$PROJECT_ROOT` is inside a repository, so those are ordinary. And
    # on a host with NEITHER watchdog — base macOS, measured — `zensu_run_bounded` runs
    # the command unbounded, so the stated cause could never be true there for any
    # failure. Every other status stays silent, which is the behaviour that was already
    # there and the one C15's recorded decision covers.
    case "$probe_rc" in
      124|137|143)
        stop_notice "Zensu review chain: the worktree probe for the implementing-phase turn counter was interrupted by its watchdog, so this turn was neither counted nor reported on. That is not the same as a clean tree. Stop is not blocked."
        return 0
        ;;
    esac
    changed=""
  fi
  [ -n "$changed" ] || changed="$(zensu_impl_code_root_changes)"
  [ -n "$changed" ] || return 0
  # Rendered for the same reason `complete_cmd` is, and stated here because the
  # counter-failure arms below shipped a BARE `zensu-log.sh --chain-status`: a flag
  # with no interpreter, no path and no CLAUDE_PLUGIN_DATA is not a command the
  # reader can run, and those arms offer exactly one action. `LOG_COMMAND` is
  # assigned far below this call site, so it cannot be borrowed.
  status_cmd="CLAUDE_PLUGIN_DATA=$(printf '%q' "${CLAUDE_PLUGIN_DATA:-}") bash $(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh") --chain-status"
  # A failed increment used to take the SAME exit as a clean tree, so a stuck
  # counter — a contended or stale lock, an inactive chain, a value at the storage
  # ceiling — disarmed this surface permanently and silently while the doctor kept
  # rendering off the frozen value. Two surfaces disagreeing about whether anything
  # is being measured is exactly the silence this feature exists to remove, so the
  # failure says so once. Still fail-open: the release is untouched either way.
  #
  # Say what is TRUE of the other surface, not what is convenient. An earlier
  # wording claimed the doctor row was "measuring nothing" too, and then sent the
  # reader to /zensu:doctor in the same breath — but a failed increment leaves the
  # persisted counter intact, so that row keeps rendering the last recorded value
  # and the reader arrives at a row full of numbers having just been told it says
  # nothing. The comment three lines above had it right while the message did not.
  #
  # LOCK DOMAIN — a decision, not an oversight, written down so the next reader does
  # not "fix" it. `tdd_increment_counter` reaches `_tdd_increment_counter_critical`
  # directly, so this write holds only the CAS lock. The sibling counter on this same
  # hook, `tdd_increment_stop_budget`, takes the EXTERNAL lease instead, so the
  # workflow document has two writer classes that do not serialise against each
  # other and this one joined the weaker domain. Taking the lease here was weighed and
  # REJECTED, and the ground must be stated precisely because a first version of it was
  # falsified by a line two calls earlier: `reviewer_denial_note_clear`, on this same
  # statement, takes that external lease unconditionally — so this path is NOT lease-free
  # and what is being weighed is a SECOND acquisition, not first contact. That second take
  # would buy atomicity against a writer class nobody has demonstrated running concurrently
  # with this Stop, and cost another contended acquisition on a branch whose contract is to
  # release immediately. The durable answer, NAMED rather than taken here, is to hoist this
  # increment INTO the lease the clear already holds, which removes the two-writer split
  # instead of documenting it. The residual is
  # accepted and named rather than hidden — a lease-only writer restoring its own
  # snapshot would revert this count and move `revision`, the CAS token, backwards.
  # The split predates this counter; what is new is only that a second writer joined
  # the weaker side of it. The sibling can afford the lease because its own path
  # BLOCKS, and this one cannot for exactly the same reason.
  if ! count="$(tdd_increment_counter "$SESSION_ID" implStopCount 2>/dev/null </dev/null)"; then
    stop_notice "Zensu review chain: the implementing-phase turn counter could not be advanced for this session, so this notice has stopped measuring anything. The counter is stuck, not reset — the last recorded value stands and is now older than this turn. Read it with ${status_cmd}, which reports implStopCount whatever its value; the /zensu:doctor chain row is threshold-gated and shows no count until that recorded value reaches the bound. Stop is not blocked."
    return 0
  fi
  case "$count" in
    ''|*[!0-9]*)
      stop_notice "Zensu review chain: the implementing-phase turn counter returned an unreadable value for this session, so this notice has stopped measuring anything. The counter is stuck, not reset — the last recorded value stands and is now older than this turn. Read it with ${status_cmd}, which reports implStopCount whatever its value; the /zensu:doctor chain row is threshold-gated and shows no count until that recorded value reaches the bound. Stop is not blocked."
      return 0
      ;;
  esac
  [ "$count" -ge "$threshold" ] 2>/dev/null || return 0
  # Names ONE exit, and names its preconditions with it. `--tdd-complete` refuses
  # without an edit-landing receipt and without a usable Requirements table, and
  # both gates arm on the same dirty tree this notice requires — so naming the
  # verb alone would hand the reader a command that refuses in the same breath.
  # A BOUND chain refuses for a different reason again: the verb demands the three
  # Autopilot link flags, so the bare spelling is rejected outright there and the
  # bound flags are carried instead.
  # The zero-change terminus is deliberately NOT offered: from this shape it is
  # the unqualified no-ticket terminus, and after a mid-run commit it would close
  # a chain in which nothing was reviewed.
  # Rendered here rather than reusing LOG_COMMAND, which is assigned far below this
  # call site: a bare flag with no program is not a command the reader can run.
  complete_cmd="CLAUDE_PLUGIN_DATA=$(printf '%q' "${CLAUDE_PLUGIN_DATA:-}") bash $(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh") --tdd-complete"
  # One renderer, no guard: `zensu_autopilot_link_args` is empty for a standalone
  # chain and carries its own leading space. `INNER_BOUND_ARGS` cannot be borrowed
  # here — it is assigned far below this call site — but its INPUTS are the same three
  # variables, which is why the renderer takes THEM as parameters rather than the string.
  complete_cmd="${complete_cmd}$(zensu_autopilot_link_args "${INNER_BOUND_RUN:-}" "${INNER_BOUND_ATTEMPT:-}" "${INNER_BOUND_CHAIN:-}")"
  # When the host permission layer refused this session's `zensu:code-reviewer`
  # spawn, the ordinary remedy below is INCOMPLETE — but an earlier revision
  # over-corrected and WITHHELD `--tdd-complete` outright, which was worse. Both
  # halves of that judgment are worth keeping, because the second is what a later
  # reader would otherwise undo:
  #
  # Incomplete, because completing while the refusal still stands moves the chain
  # out of `implementing` into a gate the host will not let it pass, and every
  # later Stop then routes to the branches below this one and BLOCKS until the cap
  # releases. A reader who is told only "complete it" walks into that.
  #
  # Worse, because `reviewer_spawn_denied` carries NO generation or recency bound:
  # it answers `blocked` whenever the last reviewer result anywhere in the module's
  # bounded transcript tail carries a marker. The self-correction that module's own
  # gap note relies on — "as soon as one spawn is attempted" — cannot happen HERE:
  # this path never blocks, so the cap never releases it, and withholding the verb
  # keeps the chain where no ticket can be issued and therefore no spawn attempted.
  # One stale refusal, from a generation that has long since converged, pinned every
  # later turn into the withhold arm for the rest of the session. That is a state
  # with no exit, produced to avoid a state that at least ends at the cap.
  #
  # A real bound needs an arming instant to compare the transcript timestamp
  # against, and the workflow document carries none — `history[].ts` is optional and
  # stays empty in vanilla mode. Supplying one is a workflow-state schema field and
  # therefore a MINOR release under the runtime-lineage rule. So the bound is not
  # paid for here: the notice NAMES the exit and states the refusal beside it, and
  # stale evidence costs a sentence instead of the chain.
  #
  # The probe's INPUT is the transcript, never the note file, which is why the
  # `reviewer_denial_note_clear` that runs earlier on this same statement retires
  # the note without taking the diagnosis away. Memoization is NOT what saves it:
  # that clear never consults the probe, so there is no cached verdict to inherit
  # and this is the first call. Naming memoization as the cause would send a later
  # reader hunting for an ordering guarantee that does not exist — and would make
  # the branch look fragile to a reordering that in fact cannot affect it.
  if reviewer_spawn_denied; then
    # MINT the note. Without this the diagnosis died with the Stop: the clear on
    # the same statement above unlinks any earlier note, this branch minted none,
    # and `reviewerDenialRows` returns early on an empty note set — so /zensu:doctor
    # said nothing about the refusal while its own chain row went on printing
    # `--tdd-complete`. Two surfaces, one chain, opposite advice, and the surface
    # with the evidence was the silent one. The probe is memoized, so the write
    # costs no second transcript read. A converged chain must never mint one, and
    # cannot reach here: this function runs only from the `SESSION_IMPL_COMPLETE !=
    # true` exit, and a chain whose implementation is not complete has no review to
    # have converged.
    reviewer_denial_note
    # Both arms name an action the reader can actually take. The previous ladder
    # sanctioned "ONE further spawn attempt" from a state where a spawn was
    # unreachable — a review ticket requires `implComplete`, which requires the very
    # verb the same message forbade two sentences earlier. With the verb named again
    # the route exists: complete, and the chain spawns the reviewer itself.
    if [ "${REVIEWER_DENIALS:-0}" -ge 2 ] 2>/dev/null; then
      nudge_denial_attempt="Two refusals already stand, so do not complete into that gate on a hope: report the refusal to the user and wait for them to confirm they have lifted it."
    else
      nudge_denial_attempt="Report the refusal and the rule above to the user in your next message rather than acting on it silently; if they say in this conversation that they have just lifted it, completing the implementation is the right next move — the chain issues its own ticket and spawns the reviewer, and a second refusal means stop and say so."
    fi
    stop_notice "Zensu review chain: this session has now ended ${count} turns with its chain still at 'implementing' while the worktree reports a changed file outside '.zensu', so the review chain has not asked for a reviewer and nothing here has been reviewed. Read the next sentence before acting on that, because it is compatible with a spawn that WAS attempted: the host permission layer refused this session's zensu:code-reviewer spawn (kind: ${REVIEWER_DENIAL_KIND:-unclassified}, refusals observed: ${REVIEWER_DENIALS:-0}). That is a harness permission setting outside this conversation, so the user has to lift it, and you must never edit a settings file yourself to widen your own permissions. ${REVIEWER_SPAWN_DENY_FIRST} ${REVIEWER_SPAWN_ALLOW_RULE}. The exit is still the review chain: $(zensu_impl_receipt_exit "${complete_cmd}") Take that exit once the permission exists; while it does not, completing only moves the chain to a gate the host will not let it pass and every later Stop blocks until the cap releases. ${nudge_denial_attempt} Stop is not blocked; this notice repeats at each turn end while the worktree still reports a changed file outside '.zensu' and the chain is still at 'implementing'."
    return 0
  fi
  # Says what the probe MEASURES. `git status --porcelain` reports untracked
  # entries as well as tracked modifications, so "changed source files" was a
  # claim a reader could falsify with one stray build artifact — and a notice
  # whose opening clause the reader disproves is one they stop reading.
  #
  # It also promises no future silence. Nothing latches this notice: the
  # comparison above holds on every later Stop, so it is written at every turn
  # end until implComplete flips. An earlier wording closed with "it is silent
  # again once the chain moves on", which the very next turn broke.
  #
  # The replacement for that wording was itself falsifiable and is now corrected:
  # "until the chain moves past 'implementing'" names ONE of the three conditions
  # this function tests. A clean tree returns above, and a stuck counter diverts to
  # its own message, so the notice can go silent with the chain exactly where it
  # was — and a reader who took silence as progress would be wrong. The clause
  # names the conditions the code actually re-tests.
  stop_notice "Zensu review chain: this session has now ended ${count} turns with its chain still at 'implementing' while the worktree reports a changed file outside '.zensu', so the review chain has not asked for a reviewer and nothing here has been reviewed. The exit is the review chain: $(zensu_impl_receipt_exit "${complete_cmd}") Stop is not blocked; this notice repeats at each turn end while the worktree still reports a changed file outside '.zensu' and the chain is still at 'implementing'."
  return 0
}

# Every path below this point still has a chain to enforce. These three do not —
# no session, implementation not finished, chain already closed — so they retire
# a refusal note here rather than in the routing branches, which they never
# reach. They are not the only retire sites; the escapes and the BLOCKED-outer
# release above clear too, and the cap path clears on a converged chain.
if [ "$SESSION_ACTIVE" != "true" ]; then reviewer_denial_note_clear; outer_finish; exit 0; fi
if [ "$SESSION_IMPL_COMPLETE" != "true" ]; then reviewer_denial_note_clear; outer_finish; zensu_impl_stop_nudge; exit 0; fi
if [ "$SESSION_CHAIN_DONE" = "true" ]; then reviewer_denial_note_clear; outer_finish; exit 0; fi

if [ "$_SESSION_CODE_REVIEW_DONE" != "true" ] && background_review_recover; then
  if [ "$DEFERRED_ADOPTED" = "true" ]; then
    tdd_mark_pending_review_handoff "$SESSION_ID" "$DEFERRED_OWNER_PID" >/dev/null 2>&1 || true
  fi
  emit_block "$BACKGROUND_REVIEW_DIRECTIVE"
  exit 0
fi

if [ "$_SESSION_CODE_REVIEW_DONE" != "true" ] && external_review_workflow_wait; then
  outer_finish
  if [ "${DECISION_EMITTED:-false}" != "true" ]; then
    stop_notice "$EXTERNAL_REVIEW_WAIT_NOTE"
  fi
  exit 0
fi

if [ "$_SESSION_CODE_REVIEW_DONE" != "true" ] && background_review_wait; then
  outer_finish
  if [ "${DECISION_EMITTED:-false}" != "true" ]; then
    if [ "$BACKGROUND_REVIEW_ARRIVED" = "true" ]; then
      stop_notice "$BACKGROUND_REVIEW_ARRIVED_NOTE"
    else
      stop_notice "$BACKGROUND_REVIEW_NOTE"
    fi
  fi
  exit 0
fi

MAX_ROUNDS="$(zensu_autofix_max_rounds)"
case "$MAX_ROUNDS" in ''|*[!0-9]*) MAX_ROUNDS=5 ;; esac
CAP=$((MAX_ROUNDS + 3))

if stop_background_wait; then
  if [ "$STOP_WAIT_VERDICT" = "hint" ]; then
    emit_block "$STOP_WAIT_TEXT"
    exit 0
  fi
  outer_finish
  if [ "${DECISION_EMITTED:-false}" != "true" ]; then
    stop_notice "$STOP_WAIT_TEXT"
  fi
  exit 0
fi

if acceptance_handoff_release; then
  outer_finish
  if [ "${DECISION_EMITTED:-false}" != "true" ]; then
    stop_notice "zensu chain-enforcer: releasing this Stop without charging the Stop budget. ${ACCEPTANCE_HANDOFF_LINE}. The guard re-arms after an edit or a new review generation."
    zensu_render_bypass_release
  fi
  exit 0
fi

INNER_CAP_BLOCKED=false
if [ "$BACKGROUND_REVIEW_PENDING" = "true" ] && [ -n "$INNER_BOUND_RUN" ] && [ "$BACKGROUND_REVIEW_ARRIVED" = "true" ]; then
  emit_block "Zensu review-chain Stop held. ${BACKGROUND_REVIEW_ARRIVED_LEAD} This Autopilot-bound chain keeps its turn while that claim is pending, so this Stop does not count against the inner Stop budget of ${CAP}. Do NOT classify or fix anything, do NOT spawn another reviewer and do NOT re-run the review fan-out: end your turn again, and the next Stop retries the claim."
  exit 0
fi
if [ "$BACKGROUND_REVIEW_PENDING" = "true" ] && [ -n "$INNER_BOUND_RUN" ]; then
  emit_block "Zensu review-chain Stop held, still running: $(background_review_subject). This Autopilot-bound chain keeps its turn while its background review runs, so this Stop does not count against the inner Stop budget of ${CAP}; the hold ends ${BACKGROUND_REVIEW_TTL} minutes after the newest launch. Do NOT spawn another reviewer or re-run the review fan-out: each report reaches you as a hand-back or completion notification, and a consume reviewer's report claims the ticket and routes the review. Wait for those reports, then continue the review sequence from them."
  exit 0
fi
if [ -n "$INNER_BOUND_RUN" ]; then
  # Every bound-Inner increment is one Outer -> Inner transaction. Besides the
  # exact run/attempt/chain binding, stage and event count are a generation CAS,
  # so an old Stop cannot cap a newly advanced outer stage.
  BOUND_OUTER_META="$(printf '%s' "$OUTER_JSON" | RUN_ID="$INNER_BOUND_RUN" SID="$SESSION_ID" \
    EXPECTED_ATTEMPT="$INNER_BOUND_ATTEMPT" EXPECTED_RETURN_STAGE="$INNER_BOUND_RETURN_STAGE" \
    EXPECTED_CHAIN="$INNER_BOUND_CHAIN" node -e '
    try {
      const s=JSON.parse(require("fs").readFileSync(0,"utf8"));
      const exact=s.runId===process.env.RUN_ID&&s.ownerSessionId===process.env.SID
        &&s.stage==="TDD_RUNNING"&&Array.isArray(s.events)&&s.tdd
        &&String(s.tdd.attempt)===process.env.EXPECTED_ATTEMPT
        &&s.tdd.returnStage===process.env.EXPECTED_RETURN_STAGE
        &&s.tdd.chainId===process.env.EXPECTED_CHAIN
        &&s.tdd.sessionId===process.env.SID;
      if(!exact)process.exit(3);
      process.stdout.write(`${s.stage}\t${s.events.length}`);
    } catch (_) { process.exit(3); }
  ' 2>/dev/null)" || BOUND_OUTER_META=""
  if [ -z "$BOUND_OUTER_META" ]; then
    outer_reload
    emit_block "Zensu review-chain Stop denied: the bound inner generation changed before its Stop budget could be claimed; retry Stop from current state."
    exit 0
  fi
  IFS=$'\t' read -r BOUND_OUTER_STAGE BOUND_OUTER_EVENTS <<<"$BOUND_OUTER_META"
  if INNER_CAP_RESULT="$(autopilot_increment_inner_stop_budget_capped \
      "$INNER_BOUND_RUN" "$BOUND_OUTER_STAGE" "$BOUND_OUTER_EVENTS" \
      "$INNER_BOUND_ATTEMPT" "$INNER_BOUND_RETURN_STAGE" "$INNER_BOUND_CHAIN" \
      "$PROJECT_ROOT" "$SESSION_ID" "$CAP" \
      INNER_REVIEW_STOP_BUDGET_EXHAUSTED 2>/dev/null)"; then
    :
  else
    # A stale CAS is expected under concurrency. Route from the new durable
    # outer generation; never emit a review prompt derived from the old inner
    # snapshot and never mutate that newer generation.
    outer_reload
    emit_block "Zensu review-chain Stop denied: the bound inner budget generation changed before it could be persisted safely; retry Stop from current state."
    exit 0
  fi
  INNER_CAP_FIELDS="$(printf '%s' "$INNER_CAP_RESULT" | node -e '
    try {
      const b=JSON.parse(require("fs").readFileSync(0,"utf8"));
      if(!Number.isSafeInteger(b.count)||b.count<0||typeof b.blocked!=="boolean")process.exit(3);
      process.stdout.write(`${b.count}\t${b.blocked}`);
    } catch (_) { process.exit(3); }
  ' 2>/dev/null)" || {
    emit_block "Zensu review-chain Stop denied: the persisted bound-inner budget result is invalid."
    exit 0
  }
  IFS=$'\t' read -r BLOCKS INNER_CAP_BLOCKED <<<"$INNER_CAP_FIELDS"
else
  if BLOCKS="$(tdd_increment_stop_budget "$SESSION_ID" 2>/dev/null)"; then
    case "$BLOCKS" in
      ''|*[!0-9]*) emit_block "Zensu review-chain Stop denied: the persisted standalone-inner budget result is invalid."; exit 0 ;;
    esac
  else
    # The locked increment rejected a stale snapshot (or could not persist).
    # Re-read before routing and fail closed if this is still the same live
    # review generation; never synthesize a counter and continue on old fields.
    if FRESH_INNER="$(tdd_chain_snapshot "$STATE_FILE" "$SESSION_ID" 2>/dev/null)"; then
      if printf '%s' "$FRESH_INNER" | node -e '
        try {
          const s=JSON.parse(require("fs").readFileSync(0,"utf8"));
          process.exit(s.active===true&&s.implComplete===true&&s.chainDone===false?0:1);
        } catch (_) { process.exit(2); }
      ' 2>/dev/null; then
        emit_block "Zensu review-chain Stop denied: the current standalone-inner budget could not be persisted safely."
      else
        outer_finish
      fi
    else
      FRESH_INNER_RC=$?
      if [ "$FRESH_INNER_RC" -eq 1 ]; then outer_finish
      else emit_block "Zensu review-chain Stop denied: current-session inner state became corrupt while updating its Stop budget."
      fi
    fi
    exit 0
  fi
fi

if [ "$BLOCKS" -gt "$CAP" ]; then
  if ! tdd_release_pending_review_claim "$SESSION_ID" 2>/dev/null; then
    emit_block "Zensu review-chain Stop denied: the deferred-review cancellation receipt could not be persisted safely at the Stop cap. Repair storage and retry; the guard remains active."
    exit 0
  fi
  # Before the bound arms, which exit: a bound run capped by a refused spawn
  # needs the diagnosis recorded just as much as a standalone one. Guarded by the
  # same accessor the branch below uses, because a converged chain must never
  # mint a note — the model can re-spawn the reviewer against the self-review
  # directive and have THAT refused, which would otherwise make /zensu:doctor
  # report "no review ran" for a chain that already converged.
  if [ "$(tdd_code_review_done "$STATE_FILE")" != "true" ]; then
    reviewer_denial_note
    # Emitted HERE, above the bound arms, because both of them exit before the
    # standalone release message below. A bound Autopilot run whose spawn the
    # host refused would otherwise be told only that the review "did not
    # converge" — the sentence that sends the reader hunting inside Zensu, which
    # is the outcome this diagnosis exists to prevent. The probe is memoized, so
    # this costs no second transcript read.
    if reviewer_spawn_denied; then
      stop_notice "zensu chain-enforcer: that chain never stalled inside Zensu — the zensu:code-reviewer spawn was refused by the host permission layer${REVIEWER_DENIAL_KIND:+ (${REVIEWER_DENIAL_KIND})}. Nothing was reviewed. The remedy is the user's to apply and no agent may apply it for them, least of all by editing a settings file itself: allow the spawn with the permissions.allow rule \"Agent(zensu:code-reviewer)\", or leave the permission mode that refused it. Then re-enter /zensu:build for the current task."
    fi
  else
    reviewer_denial_note_clear
  fi
  if [ "$INNER_CAP_BLOCKED" = "true" ]; then
    stop_notice "zensu chain-enforcer: inner review did not converge; active Autopilot run moved to audited BLOCKED."
    exit 0
  elif [ -n "$INNER_BOUND_RUN" ]; then
    emit_block "Zensu inner review cap was reached, but the bound Autopilot generation did not persist its required audited BLOCKED transition."
    exit 0
  fi
  if [ "$(tdd_code_review_done "$STATE_FILE")" = "true" ]; then
    stop_notice "zensu chain-enforcer: terminal self-review did not converge after ${CAP} blocked Stops, the Stop cap for this whole chain (autoFixMaxRounds + 3); releasing the standalone Inner guard. Run /zensu:reset-review-limit to re-arm this ticket-bound review generation, or set ZENSU_CHAIN=off explicitly. Any durable Outer run remains enforced."
  else
    stop_notice "zensu chain-enforcer: review chain did not converge after ${CAP} blocked Stops, the Stop cap for this whole chain (autoFixMaxRounds + 3); releasing the standalone Inner guard. This is a stalled pre-terminus chain, so /zensu:reset-review-limit is not applicable. Run /zensu:doctor (or /zensu:recover-chain) to read the chain shape and the command it names; only otherwise re-enter /zensu:build for the current task to start a fresh guarded chain, or set ZENSU_CHAIN=off explicitly. Any durable Outer run remains enforced."
    # The refusal diagnosis itself is emitted above, before the bound arms, so
    # every cap sub-path carries it rather than the standalone one alone.
  fi
  zensu_render_bypass_release
  outer_finish
  exit 0
fi

# Ensure the prompt below still describes the exact generation whose counter
# was incremented. A concurrent begin/complete is routed from fresh state.
if FRESH_PROMPT_INNER="$(tdd_chain_snapshot "$STATE_FILE" "$SESSION_ID" 2>/dev/null)"; then
  FRESH_PROMPT_RC=0
else
  FRESH_PROMPT_RC=$?
  if [ "$FRESH_PROMPT_RC" -eq 1 ]; then outer_finish
  else emit_block "Zensu review-chain Stop denied: current-session inner state became corrupt before routing."
  fi
  exit 0
fi
if FRESH_PROMPT_FIELDS="$(printf '%s' "$FRESH_PROMPT_INNER" | EXPECTED_RUN="$INNER_BOUND_RUN" \
    EXPECTED_ATTEMPT="$INNER_BOUND_ATTEMPT" EXPECTED_RETURN_STAGE="$INNER_BOUND_RETURN_STAGE" \
    EXPECTED_CHAIN="$INNER_BOUND_CHAIN" \
    EXPECTED_COUNT="$BLOCKS" node -e '
  try {
    const s=JSON.parse(require("fs").readFileSync(0,"utf8"));
    const linked=process.env.EXPECTED_RUN
      ? s.autopilot&&s.autopilot.runId===process.env.EXPECTED_RUN
        &&String(s.autopilot.attempt)===process.env.EXPECTED_ATTEMPT
        &&s.autopilot.returnStage===process.env.EXPECTED_RETURN_STAGE
        &&s.autopilot.chainId===process.env.EXPECTED_CHAIN
      : s.autopilot===null;
    const exact=s.active===true&&s.implComplete===true&&s.chainDone===false
      &&typeof s.codeReviewDone==="boolean"&&typeof s.vanilla==="boolean"
      &&s.stopBlockCount===Number(process.env.EXPECTED_COUNT)&&linked;
    if(!exact)process.exit(1);
    process.stdout.write([String(s.vanilla),String(s.implComplete),
      String(s.chainDone),String(s.codeReviewDone)].join("\t"));
  } catch (_) { process.exit(2); }
  ' 2>/dev/null)"; then
  :
else
  if printf '%s' "$FRESH_PROMPT_INNER" | node -e '
    try {
      const s=JSON.parse(require("fs").readFileSync(0,"utf8"));
      process.exit(s.active===true&&s.implComplete===true&&s.chainDone===false?0:1);
    } catch (_) { process.exit(2); }
  ' 2>/dev/null; then
    emit_block "Zensu review-chain Stop denied: the inner generation changed while Stop was being routed; retry Stop from current state."
  else
    outer_finish
  fi
  exit 0
fi

IFS=$'\t' read -r SESSION_VANILLA SESSION_IMPL SESSION_CHAIN CODE_REVIEW_DONE \
  <<<"$FRESH_PROMPT_FIELDS"
STATE_LEGEND="Session state: mode=strict, implComplete=${SESSION_IMPL}, chainDone=${SESSION_CHAIN}."
if [ "$SESSION_VANILLA" = "true" ]; then
  STATE_LEGEND="Session state: mode=vanilla, implComplete=${SESSION_IMPL}, chainDone=${SESSION_CHAIN}. In vanilla mode the RED/GREEN FSM is not driven, so the 'phase' and 'history' fields carry no signal here and are never by themselves evidence of a corrupt or never-started session."
fi
# HAND-COPY CLASS: the three closers below share the frame "That observation does not
# change what must happen next: the instruction above … still governs before this turn may
# end." verbatim and differ only in the middle clause. Reword one and reword all three; no
# check compares the shared frame across them.
LEGEND_CLOSER="That observation does not change what must happen next: the instruction above still governs before this turn may end."
LEGEND_CLOSER_WITH_EXCEPTION="That observation does not change what must happen next: the instruction above — including the single exception it explicitly states — still governs before this turn may end."
# The plural sibling, used only where the reason really does state more than one
# sanctioned deviation. The resume directive states two once the review-spawn scope
# sentence renders — the zero-change terminus and the say-so-out-loud route — and a
# closer insisting on "the single exception" there is a false statement about the very
# instruction it closes, which is exactly the kind of contradiction a model resolves
# in favour of the hard prohibition.
LEGEND_CLOSER_WITH_EXCEPTIONS="That observation does not change what must happen next: the instruction above — including the exceptions it explicitly states — still governs before this turn may end."
LOG_HELPER_Q="$(printf '%q' "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh")"
PLUGIN_DATA_Q="$(printf '%q' "${CLAUDE_PLUGIN_DATA:-}")"
LOG_COMMAND="CLAUDE_PLUGIN_DATA=${PLUGIN_DATA_Q} bash ${LOG_HELPER_Q}"
INNER_BOUND_ARGS=""
INNER_ZERO_CHANGE_ARGS=""
INNER_ZERO_CHANGE_NOTE=" That terminus verifies the claim before it closes anything: it refuses while 'git diff --name-only HEAD' or an untracked non-ignored file still reports a changed file in the anchor or in any code root the chain declared, a commit since a code root's baseline included, so it can never stand in for a review of real changes."
INNER_SELF_REVIEW_ENVELOPE=" "
INNER_REVIEW_HEADERS="whose prompt starts with exactly two header lines — first 'PRE-MERGED FINDINGS (fan-out)', second 'REVIEW-TICKET: <ticket>'"
INNER_REVIEW_SUFFIX=", followed by"
if [ -n "$INNER_BOUND_RUN" ]; then
  INNER_BOUND_ARGS="$(zensu_autopilot_link_args "$INNER_BOUND_RUN" "$INNER_BOUND_ATTEMPT" "$INNER_BOUND_CHAIN")"
  INNER_ZERO_CHANGE_ARGS="${INNER_BOUND_ARGS} --outcome no-changes"
  INNER_ZERO_CHANGE_NOTE=" That terminus records 'no-changes' as this attempt's audited Autopilot outcome, so the durable run keeps a receipt that distinguishes it from a reviewed close."
  INNER_SELF_REVIEW_ENVELOPE=$' Carry this exact official three-line Autopilot envelope into the skill unchanged and exactly once:\n'"ZENSU-DELEGATED-CALLER: autopilot"$'\n'"AUTOPILOT-BINDING: run=${INNER_BOUND_RUN} attempt=${INNER_BOUND_ATTEMPT} chain=${INNER_BOUND_CHAIN}"$'\n'"AUTOPILOT-STAGE: ${INNER_BOUND_RETURN_STAGE}"$'\n'
  INNER_REVIEW_HEADERS=$'whose prompt starts with exactly these five header lines:\nPRE-MERGED FINDINGS (fan-out)\nREVIEW-TICKET: <ticket>\n'"ZENSU-DELEGATED-CALLER: autopilot"$'\n'"AUTOPILOT-BINDING: run=${INNER_BOUND_RUN} attempt=${INNER_BOUND_ATTEMPT} chain=${INNER_BOUND_CHAIN}"$'\n'"AUTOPILOT-STAGE: ${INNER_BOUND_RETURN_STAGE}"$'\n'
  INNER_REVIEW_SUFFIX="followed by"
fi
if [ "$CODE_REVIEW_DONE" = "true" ]; then
  # Convergence means a reviewer ran (or the verified zero-change terminus closed
  # it), so a note minted by an EARLIER refusal in this same session is stale by
  # definition — and this branch never consults the probe, so the `case` below
  # would leave it standing while doctor reports "no review ran". The clear is
  # probe-free, so it costs no transcript read and cannot change the decision.
  reviewer_denial_note_clear
  SELF_REVIEW_TICKET="$(tdd_ensure_self_review_ticket "$SESSION_ID" 2>/dev/null)" || SELF_REVIEW_TICKET=""
  if _tdd_review_ticket_shape_ok "$SELF_REVIEW_TICKET"; then
    SELF_REVIEW_TICKET_Q="$(printf '%q' "$SELF_REVIEW_TICKET")"
    SELF_REVIEW_STATE="The code-reviewer loop is closed (codeReviewDone) but the terminal self-review stage has not run."
    if _tdd_zero_change_ticket "$SELF_REVIEW_TICKET"; then
      SELF_REVIEW_STATE="No reviewer ran in this chain: its review mark (codeReviewDone) is the unqualified one, which stands only while the worktree reports no changed file, and the terminal self-review stage has not run. On a changed tree its terminus refuses and reopens the review instead of closing the chain."
    fi
    REASON="STOP intercepted by zensu chain-enforcer. ${SELF_REVIEW_STATE} Carry this exact generation line into the skill: 'SELF-REVIEW-TICKET: ${SELF_REVIEW_TICKET}'.${INNER_SELF_REVIEW_ENVELOPE}Your VERY NEXT action MUST be the Skill tool with skill='zensu:self-review' — it performs a final critical self-reflection over this session's changes, takes at most one fix round under the still-active TDD phase-gate, and OWNS the generation-bound chain terminus (it runs: ${LOG_COMMAND} --chain-done${INNER_BOUND_ARGS} --claimed-review-ticket ${SELF_REVIEW_TICKET_Q}). Do NOT end your turn, do NOT re-run the reviewer agent, and do NOT run an unqualified --chain-done yourself — let /zensu:self-review finalize only this chain generation."
  else
    REASON="STOP intercepted by zensu chain-enforcer. The state says codeReviewDone=true, but no valid consumed review ticket can bind the terminal self-review generation. Do NOT run self-review or an unqualified terminus. /zensu:reset-review-limit cannot repair this state either — it rebinds a RETAINED consumed ticket, which is exactly what is missing here. FIRST read the chain shape with: ${LOG_COMMAND} --chain-status. Act on it ONLY if it reports shape=wedged-stale-rearm with recoverable=true — then /zensu:recover-chain repairs exactly that and the chain can continue. For this state it will normally report shape=self-review-unbindable, whose own next step is the fresh generation below. Re-enter /zensu:build for the current task, whose fresh --tdd-begin resets this session's review ticket, round counter, and chain flags in one transition, so the reviewer chain can run again and its terminus can bind."
  fi
  REASON="${REASON} ${STATE_LEGEND} ${LEGEND_CLOSER}"
elif reviewer_spawn_denied; then
  # This branch fires on EVERY blocked Stop up to the cap, and the reason carries
  # no memory of its own. Sanctioning "one further attempt" unconditionally
  # therefore re-licenses a retry each time — the naive loop the same reason
  # forbids two sentences earlier. The scanner already counts every refused
  # reviewer result in the scanned tail, so a second refusal is observable:
  # after it, the sanction is withdrawn instead of repeated.
  # KNOWN BOUND: that count is windowed, not durable. The scanner reads only the
  # transcript tail (MAX_TAIL_BYTES / MAX_LINES in reviewer-spawn-denial-v1.js), so
  # in a long enough session two earlier refusals can scroll out and the sanction
  # returns. Closing it means carrying the count in per-session state; stated here
  # rather than left to be rediscovered from a retry loop nobody expected.
  REVIEWER_DENIAL_ROUTED=true
  if [ "${REVIEWER_DENIALS:-0}" -ge 2 ]; then
    DENIAL_RETRY_CLAUSE="A retry has already been spent and was refused again, so there is no attempt left to make: stop and report this to the user."
  else
    DENIAL_RETRY_CLAUSE="The ONE case for trying again: if the user says in this conversation that they have just applied it, make exactly ONE further spawn attempt — a second refusal means stop and say so."
  fi
  # Names only the user-scoped file on purpose. The project-local spelling is a
  # path this very agent could write, and pointing at it — beside the exact rule
  # that grants the refused capability — is an invitation the prose below can
  # only ask it to decline. The user-facing doctor row carries the fuller form.
  # The literal itself lives at the top of the file, because the implementing-turns
  # notice needs the same sentence from an exit ABOVE this branch; this name is
  # kept so the surrounding `case` reads unchanged.
  DENIAL_RULE="$REVIEWER_SPAWN_ALLOW_RULE"
  case "$REVIEWER_DENIAL_KIND" in
    auto-mode-classifier)
      DENIAL_CAUSE="the Claude Code auto mode classifier refused it ('Permission for this action was denied by the Claude Code auto mode classifier')"
      DENIAL_REMEDY="${DENIAL_RULE}, or take this session out of auto mode with Shift+Tab so the spawn prompts for approval instead of being classified."
      ;;
    permission-denied)
      DENIAL_CAUSE="the permission layer refused it ('Permission for this action has been denied'), which is a deny rule, a dontAsk mode, or a person declining the prompt"
      DENIAL_REMEDY="${DENIAL_RULE}, remove any deny rule that names the Agent tool, and approve the spawn when it prompts. A deny rule outranks an allow rule, so the deny has to go first."
      ;;
    # A kind this hook does not know is reported as unclassified rather than
    # described as one specific host sentence it may well not have been.
    *)
      DENIAL_CAUSE="the permission layer refused it in a form this hook does not classify, so read the refusal text in the transcript before acting on it"
      DENIAL_REMEDY="${DENIAL_RULE}, remove any deny rule that names the Agent tool, and check the permission mode this session runs in."
      ;;
  esac
  REASON="STOP intercepted by zensu chain-enforcer. The zensu:code-reviewer spawn this chain needs was refused by the HOST permission layer, not by a Zensu gate: the most recent Agent call with subagent_type='zensu:code-reviewer' in this session's transcript came back refused, because ${DENIAL_CAUSE}. Spawning it again cannot succeed until that permission exists, so do NOT retry it in a loop, and do NOT reach for a terminus instead: an unqualified --chain-done would claim a review that never ran, and it refuses anyway while the worktree still reports a changed file. This is not something you can grant yourself — it is a harness setting outside the conversation, so the user has to lift it, and you must never edit a settings file yourself to widen your own permissions. ${DENIAL_REMEDY} Your next message MUST report this blocker to the user, naming the rule above, instead of retrying the spawn or inventing a review result; /zensu:doctor reports the same diagnosis from outside this turn. ${DENIAL_RETRY_CLAUSE} This guard is bounded and will not wedge the session, but nothing here has been reviewed yet. Only valid exception: if implementation produced ZERO file changes, run: ${LOG_COMMAND} --chain-done${INNER_ZERO_CHANGE_ARGS}; then stop.${INNER_ZERO_CHANGE_NOTE}"
  REASON="${REASON} ${STATE_LEGEND} ${LEGEND_CLOSER_WITH_EXCEPTION}"
else
  # Reached by CONSULTING the probe — the `elif` above evaluated it and it said
  # no — so this Stop is entitled to act on the verdict, and for a `clear` that
  # means retiring a note an earlier refusal in this same session left behind.
  # The self-review branch at the top of this ladder never evaluates the probe
  # and therefore never sets this, which is the whole point of the flag.
  REVIEWER_DENIAL_ROUTED=true
  # The scope sentence is WITHHELD on exactly one RECOGNIZED probe verdict: `errored`, a
  # reviewer result the host flagged as an error whose text matched no DENIAL_MARKERS
  # prefix. `reviewer-spawn-denial-v1.js`'s own header lists three causes for it — a
  # reworded host message, a subagent crash, a transport failure — and tells callers to
  # treat it as no detection. This caller diverges for the RENDER decision only, never for
  # routing, and the reason is what `errored` does establish: a refusal cannot be RULED
  # OUT there. Telling a model that may be holding one not to withhold silently and not to
  # work around it is the adjacency the owner comment forbids, and worse than the case it
  # considers, because this reason carries no permission text at all — nothing tells the
  # model which restraint is meant.
  #
  # `none` and `unprobed` deliberately still render. Measured, not assumed:
  # `reviewer-spawn-denial-v1.js` answers `verdict('none')` when no reviewer result
  # exists at all, which is every chain's FIRST resume Stop — the case this sentence
  # exists for — and `unprobed` is an installation with no scanner module, where the
  # fail-open direction is the whole design. A `clear`-only gate would delete the
  # feature rather than narrow it.
  # `hooks.reviewSpawnScopeSentence` is read PERMISSIVELY (zensu_hook_enabled, not the
  # strict reader): for this key "enabled" means a sentence renders, so an unreadable
  # config falling back to enabled restores the default rather than a capability.
  # The render side is a closed ALLOWLIST, not a deny-list: an unrecognized verdict —
  # including the `unknown` the probe's residual arm names — withholds by default rather
  # than by position in the ladder. `unreadable` RENDERS. Its usual provenance is the
  # module's `readTail` failure path — a rotated or deleted transcript, a FIFO, an EACCES
  # path — which precedes any inspection of a tool result; it can also come from the
  # module's outer catch, which does wrap the scan. Either way the DIRECTION is what
  # decides: it is the same could-not-look outcome as a probe that timed out or an
  # installation with no scanner module, and both of those leave `unprobed`, which renders.
  # An earlier revision withheld on `unreadable` while rendering on those two — one
  # evidence class taking two opposite directions inside one block.
  #
  # `errored` is the only RECOGNIZED verdict that withholds, on the reasoning above — a
  # refusal cannot be ruled out, not that one was established. An UNRECOGNIZED
  # verdict withholds too, by allowlist closure rather than by observation, and `blocked`
  # never reaches this `case` at all — the `elif` above consumes it.
  #
  # The config read is anchored on the RECORD's project root. This hook resolves
  # `PROJECT_ROOT` from `zensu_resolve_project_dir` but never exports
  # `CLAUDE_PROJECT_DIR`, and `cfg()` builds its project overlay from that variable —
  # so an unwrapped read here would resolve the overlay from whatever the harness
  # supplied, while the delegate's read (which does export it) resolves from the
  # record. One key would then govern one render site and not the other, which is
  # exactly what both operator accounts promise it does not. Wrapped in a subshell
  # rather than exported for the whole hook, deliberately: SEVEN pre-existing reads in
  # this file across FIVE keys would otherwise be re-rooted with it — `chainEnforcer`
  # twice, `autopilotEnforcer`, `pendingReviewTtlHours` twice, `tddImplementation` and
  # `autoFixMaxRounds`. That is the right direction, but it is a separate behaviour
  # change needing its own pins, and one of them is deliberately ambient-rooted today:
  # the TTL read stays in step with the doctor's own, which CLAUDE.md records.
  IN_SCOPE_CLAUSE=""
  SCOPE_SENTENCE_RENDERED=false
  if ( export CLAUDE_PROJECT_DIR="$PROJECT_ROOT"; zensu_hook_enabled reviewSpawnScopeSentence ); then
    case "$REVIEWER_DENIAL_RAW" in
      clear|none|unprobed|unreadable)
        IN_SCOPE_CLAUSE="${ZENSU_REVIEW_SPAWN_IN_SCOPE} "
        SCOPE_SENTENCE_RENDERED=true
        ;;
      *) : ;;
    esac
  fi
  # The closer AND the body's exception lead-in must both count what the reason states,
  # and both are selected from an explicit flag rather than from the clause's emptiness:
  # the clause carries a trailing space, so `[ -n ... ]` stays true even for an emptied
  # constant and would pick the plural closer for a reason with one exception. An `if`
  # rather than `[ ... ] && ...`, which is the short-circuit shape this file forbids a
  # few lines below.
  if [ "$SCOPE_SENTENCE_RENDERED" = "true" ]; then
    INNER_RESUME_CLOSER="$LEGEND_CLOSER_WITH_EXCEPTIONS"
    INNER_EXCEPTION_LEAD="Two valid exceptions. First:"
    INNER_EXCEPTION_SECOND=" Second: if a session rule leads you to withhold the fan-out, say so in your next message instead of ending the turn silently — that is the route the sentence above sanctions. It is a report, not a terminus: this Stop guard is bounded, but it does not release on a report, so state the withholding once and let the user decide rather than repeating it every turn."
  else
    INNER_RESUME_CLOSER="$LEGEND_CLOSER_WITH_EXCEPTION"
    INNER_EXCEPTION_LEAD="Only valid exception:"
    INNER_EXCEPTION_SECOND=""
  fi
  REVIEW_PANEL="$(export CLAUDE_PROJECT_DIR="$PROJECT_ROOT"; zensu_review_panel)"
  case "$REVIEW_PANEL" in
    full) REVIEW_PERSPECTIVES="conventions, bugs, architecture, tests, security" ;;
    *) REVIEW_PANEL="lean"; REVIEW_PERSPECTIVES="correctness, design, security" ;;
  esac
  REVIEW_CONSUME_CLAUSE=""
  REVIEW_CONSUME_MODEL="$(zensu_review_model_role "$(zensu_review_model_resolve "$PROJECT_ROOT")" consume)"
  if zensu_review_model_alias "$REVIEW_CONSUME_MODEL"; then
    REVIEW_CONSUME_CLAUSE=", and with model: '${REVIEW_CONSUME_MODEL}' where it offers that one"
  fi
  REASON="STOP intercepted by zensu chain-enforcer. A main-thread build session finished implementation (or a fix round) but the zensu:code-reviewer chain has not completed. Resume the /zensu:build Phase 6 review sequence where it left off: build the step 10.2c REVIEW PACKET v1 over the change set step 10.2 enumerates, which includes untracked files, mid-run commits and the changes of every declared code root that 'git diff --name-only HEAD' in the anchor does not list, fan out one zensu:review-aspect agent per perspective of the ${REVIEW_PANEL} review panel (${REVIEW_PERSPECTIVES}), plus the repo-local personas step 10.2b selects, each given that packet, merge their findings in-thread, run the zensu:review-judge second pass when hooks.reviewJudge is enabled (the default; on the first review together with its independent second run in the same tool message while hooks.reviewJudgeSecondRun is enabled), run the Phase 6 step 4c Finding Verification Gate over the merged list when hooks.findingVerification is enabled (the default) and annotate every finding it does not confirm '[Unverified — do not fix]', issue a fresh review ticket, then your NEXT action MUST be the Agent tool with subagent_type='zensu:code-reviewer' (with run_in_background: false where the Agent tool offers that parameter${REVIEW_CONSUME_CLAUSE}; a background run is routed when its report arrives), ${INNER_REVIEW_HEADERS}${INNER_REVIEW_SUFFIX} the complete REVIEW PACKET v1 and then the merged findings. On the first review, and only while hooks.reviewJudge is enabled, take the Phase 6.10 step 3 import path when a finished Workflow run of the plugin's review template (templates/workflows/zensu-review-v1.js) covered this change: it runs zensu-log.sh --external-review, and only an ok or degraded answer replaces the panel's aspect agents, after which it always runs the zensu:review-judge and spawns one aspect per GAP line the judge names; every other answer leaves the panel fan-out as stated, and the rest of this sequence stays as stated either way. ${IN_SCOPE_CLAUSE}Do NOT end your turn, and do NOT fix anything inline first — the post-review hook routes findings back to you and sets chain completion on PASS or max rounds. ${INNER_EXCEPTION_LEAD} if implementation produced ZERO file changes, run: ${LOG_COMMAND} --chain-done${INNER_ZERO_CHANGE_ARGS}; then stop.${INNER_ZERO_CHANGE_NOTE}${INNER_EXCEPTION_SECOND}"
  REASON="${REASON} ${STATE_LEGEND} ${INNER_RESUME_CLOSER}"
  if [ "$BACKGROUND_REVIEW_ARRIVED" = "true" ] && [ "$BACKGROUND_REVIEW_HOLD_COUNTED" != "true" ]; then
    background_review_defer 1 || true
  fi
  if [ "$BACKGROUND_REVIEW_ARRIVED" = "true" ]; then
    REASON="${BACKGROUND_REVIEW_ARRIVED_LEAD} The resume sequence below does not apply while that claim is pending: do NOT classify or fix anything, do NOT spawn another reviewer and do NOT re-run the review fan-out; end your turn again instead. ${REASON}"
  elif [ "$BACKGROUND_REVIEW_PENDING" = "true" ]; then
    REASON="Still running: $(background_review_subject), so the resume sequence below does not apply while it runs: do NOT spawn another reviewer or re-run the review fan-out, because each report reaches you as a hand-back or completion notification, and a consume reviewer's report claims the ticket and routes the review. ${REASON}"
  fi
fi

if ! tdd_mark_pending_review_handoff "$SESSION_ID" "$DEFERRED_OWNER_PID" 2>/dev/null; then
  emit_block "Zensu review-chain Stop denied: the review handoff lease could not be persisted safely. No actionable review instruction was emitted; repair storage and retry Stop."
  exit 0
fi
# Only the branch that actually ROUTED this Stop as a refusal may touch the note.
# Testing REVIEWER_DENIAL_STATUS instead would test "some branch happened to call
# the memoizing probe" — true today only because one branch can, so adding a
# probe call anywhere above for an unrelated message would silently start minting
# notes on the converged path, with every existing check still green. The flag
# says what the case was only implying.
# An `if` rather than `[ ... ] && ...`: the short-circuit form leaves a non-zero
# status on the false branch, which a later `set -e` would turn into an exit
# right before the block is emitted.
if [ "$REVIEWER_DENIAL_ROUTED" = "true" ]; then
  reviewer_denial_note
fi
emit_block "$REASON"
exit 0
