#!/bin/bash
set -u
unset CLAUDE_CODE_HOST_SESSION_ID CLAUDE_CODE_ACCOUNT_UUID CLAUDE_CODE_ORGANIZATION_UUID ZENSU_CCD_STORE ZENSU_CCD_EXTRA_STORES 2>/dev/null || true

# zensu-doctor-home-exempt: this suite never RUNS the doctor. It only greps
# hooks/lib/zensu-doctor-report.js for its secure-open inventory, so no renderer
# process is started and no HOME is resolved.
ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
SESSION="$ROOT/tests/structure/test-session-control-claude.sh"
REVIEWER="$ROOT/tests/structure/test-reviewer-capability-gate.sh"
CORRUPTION="$ROOT/tests/structure/test-tdd-state-corruption-fail-closed.sh"
MARKETPLACE="$ROOT/evals/session-control/tests/marketplace-fixture-selftest.sh"
PROVISIONER="$ROOT/evals/session-control/lib/provision-installed-plugin.sh"
INSTALL_CONTRACT="$ROOT/evals/session-control/lib/installed-plugin-contract.js"
CLAUDE_WRAPPER="$ROOT/scripts/session-control-claude-wrapper.sh"
CLAUDE_WRAPPER_SELFTEST="$ROOT/evals/session-control/tests/wrapper-selftest.sh"
LIVE_EVIDENCE="$ROOT/evals/session-control/lib/live-evidence.js"
LIVE_EVIDENCE_NEGATIVE="$ROOT/evals/session-control/tests/live-evidence-negative.test.js"
CLAUDE_STUB_BLOCK="$(sed -n "/^cat >.*<<'STUB'$/,/^STUB$/p" "$CLAUDE_WRAPPER_SELFTEST")"
RESET="$ROOT/evals/reset-review-limit/tests/sealed-evidence.test.js"
WORKFLOW="$ROOT/.github/workflows/windows-safety.yml"
WINDOWS_CANARY="$ROOT/tests/profiles/windows-legacy-canary.v1.json"
WINDOWS_SAFETY_RUNNER="$ROOT/tests/run-windows-safety-shard.js"
PHASE="$ROOT/hooks/lib/zensu-tdd-phase.sh"
SESSION_HOOK="$ROOT/hooks/session-start-session-control.sh"
CORE="$ROOT/hooks/lib/session-control-core-v1.js"
BINDER="$ROOT/hooks/lib/claude-hook-session-v1.js"
AUTOPILOT_STATE="$ROOT/hooks/lib/zensu-autopilot-state.sh"
PLAN_PAYLOAD="$ROOT/hooks/lib/plan-payload-v1.js"
APPROVED_PLAN="$ROOT/hooks/lib/approved-plan-v1.js"
SESSION_LINEAGE="$ROOT/skills/session-trail/scripts/session-lineage-v1.mjs"
SESSION_RELEASE="$ROOT/plugins/session-hub/skills/session-trail/scripts/session-release-v1.mjs"
AUTOPILOT_RUNS="$ROOT/skills/session-trail/scripts/autopilot-runs-v1.mjs"
AUTOPILOT_RUNS_HUB="$ROOT/plugins/session-hub/skills/session-trail/scripts/autopilot-runs-v1.mjs"
ARTIFACT_REDACT="$ROOT/hooks/lib/zensu-artifact-redact-v1.js"
BEST_SOLUTION_HOOK="$ROOT/hooks/user-prompt-best-solution-first.sh"
EVIDENCE_DISCIPLINE_HOOK="$ROOT/hooks/session-start-evidence-discipline.sh"
# The superseded-lease sweep is the SECOND requireable module carrying the hardened
# open, and it belongs in this inventory for the reason stated beside the plan-payload
# entry: every count pin here is per-file and therefore blind to a NEW file that
# brings its own secure open.
LEASE_SWEEP="$ROOT/hooks/lib/review-evidence-sweep-v1.js"
DOCTOR_REPORT="$ROOT/hooks/lib/zensu-doctor-report.js"
AUTOPILOT_STATE_TEST="$ROOT/tests/structure/test-autopilot-state-machine.sh"
VCS="$ROOT/hooks/lib/zensu-vcs.sh"
RESET_SNAPSHOT="$ROOT/evals/reset-review-limit/lib/state-snapshot.js"
AUTOPILOT_FULL="$ROOT/tests/structure/test-autopilot-full-cycle.sh"
ENRICHMENT="$ROOT/scripts/claude-enrichment-render.js"
PROMPTFOO_WRAPPER="$ROOT/scripts/claude-promptfoo-wrapper.sh"
CORE_SNAPSHOT_BLOCK="$(awk '
  /^function readRegularFileSnapshot\(/ { capture=1 }
  /^function readRegularFile\(/ { capture=0 }
  capture
' "$CORE")"
AUTOPILOT_STATE_CONCURRENCY_BLOCK="$(sed -n '/^CONCURRENT_OK=true$/,/^BEFORE_WRONG_BUDGET=/p' "$AUTOPILOT_STATE_TEST")"
AUTOPILOT_STATE_WORKSPACE_BLOCK="$(sed -n '/^CONC_PROJECT=/,/^CONC_REFUSAL_OK=true$/p' "$AUTOPILOT_STATE_TEST")"
# A suite file that ends up containing a spliced copy of its own prologue re-executes this
# line, resetting the counters — the summary then reports only the checks after the last reset
# and looks entirely plausible. That is not hypothetical: it happened during this change (a
# JS `$`-pattern replacement spliced ~485 lines of a suite into itself, and the file still
# reported its normal total). An expected-total pin would not have caught it; a re-entry guard
# does, and costs nothing per added check. It detects a splice that INCLUDES these lines, which
# is the whole-prologue shape; a splice starting strictly below them is not covered.
if [ -n "${ZENSU_SUITE_PROLOGUE_ENTERED:-}" ]; then
  printf 'prologue re-entered — this suite file is corrupt\n' >&2
  exit 1
fi
ZENSU_SUITE_PROLOGUE_ENTERED=1
PASS=0; FAIL=0
# Arity is checked because a label that word-splits is not a cosmetic defect: check() reads
# position 2 unconditionally, so an over-supplied call whose second word happens to read PASS
# scores a FAILING check as a success. That happened in this change — an unquoted expansion in
# a FAIL label — and was fixed at its call site. This makes the class unrepeatable instead of
# re-swept by hand.
check() {
  if [ "$#" -ne 2 ]; then
    printf '  FAIL  check() called with %s arguments, expected 2 — a label word-split: %s\n' "$#" "${1:-}"
    FAIL=$((FAIL + 1)); return 0
  fi
  if [ "$2" = PASS ]; then printf '  PASS  %s\n' "$1"; PASS=$((PASS + 1));
  else printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL + 1)); fi
}

for file in "$SESSION" "$REVIEWER" "$CORRUPTION" "$MARKETPLACE" "$PROVISIONER"; do
  if grep -qF 'MINGW*|MSYS*|CYGWIN*' "$file"; then
    check "Windows guard exists: ${file#$ROOT/}" PASS
  else
    check "Windows guard exists: ${file#$ROOT/}" FAIL
  fi
done

if grep -qF 'process.platform === '\''win32'\''' "$RESET" \
  && grep -qF "runScenario('reset-cas-happy', reset)" "$RESET" \
  && grep -qF "runScenario('reset-invalid-state', null)" "$RESET" \
  && grep -qF "runScenario('reset-sidecar-isolation', reset)" "$RESET"; then
  check "reset selftest skips only the symlink sidecar row on Windows" PASS
else
  check "reset selftest skips only the symlink sidecar row on Windows" FAIL
fi

if grep -qF 'POSIX 0600 record-mode assertion skipped only on Windows' "$SESSION" \
  && grep -qF 'symlinked CLAUDE_PLUGIN_DATA fails closed' "$SESSION" \
  && ! grep -Eq 'MINGW\*\|MSYS\*\|CYGWIN\*\).*exit 0' "$SESSION"; then
  check "Session Control keeps non-mode/non-symlink semantics unconditional" PASS
else
  check "Session Control keeps non-mode/non-symlink semantics unconditional" FAIL
fi

if grep -qF 'dangling symlink leaf' "$REVIEWER" \
  && grep -qF 'neutral apply_patch Move to external host path is allowed' "$REVIEWER" \
  && grep -qF 'neutral apply_patch Move to workflow state is denied' "$REVIEWER" \
  && grep -qF 'workflow-state symlink rejection skipped only on Windows' "$CORRUPTION" \
  && grep -qF 'SKIP POSIX 0700 assertion on Windows' "$MARKETPLACE"; then
  check "security cases remain present behind only their narrow portability guards" PASS
else
  check "security cases remain present behind only their narrow portability guards" FAIL
fi

SESSION_LIB="$ROOT/hooks/lib/zensu-session.sh"
session_lib_exports() {
  env -i PATH="$PATH" HOME="${HOME:-/tmp}" OSTYPE_PROBE="$1" bash -c '
    OSTYPE="$OSTYPE_PROBE"
    source "$1" >/dev/null 2>&1 || { printf unsourceable; exit 0; }
    fns=0
    for fn in zensu_bind_hook_session zensu_emit_hook_session_deny zensu_resolve_project_dir; do
      declare -F -x | grep -q " $fn\$" && fns=$((fns + 1))
    done
    vars=0
    compgen -e | grep -qx ZENSU_SAFE_VERSION_RE && vars=1
    printf "%s/%s" "$fns" "$vars"
  ' _ "$SESSION_LIB"
}
SESSION_LIB_MSYS="$(session_lib_exports msys)"
SESSION_LIB_POSIX="$(session_lib_exports linux-gnu)"
if [ "$SESSION_LIB_MSYS" = 0/0 ] && [ "$SESSION_LIB_POSIX" = 3/1 ]; then
  check "Session Control library keeps its functions out of child environments on Windows only" PASS
else
  check "Session Control library keeps its functions out of child environments on Windows only (msys=$SESSION_LIB_MSYS posix=$SESSION_LIB_POSIX)" FAIL
fi

WINDOWS_CANARY_COMMANDS="$(node -e '
  const fs=require("fs");
  const value=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));
  process.stdout.write(value.commands.join("\n"));
' "$WINDOWS_CANARY")"
if grep -qF '{ kind: canary, shard: 1, total: 4 }' "$WORKFLOW" \
  && grep -qF 'node tests/run-windows-safety-shard.js "${{ matrix.kind }}" "${{ matrix.shard }}" "${{ matrix.total }}"' "$WORKFLOW" \
  && grep -qF "windows-legacy-canary.v1.json" "$WINDOWS_SAFETY_RUNNER" \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/structure/test-msys-runtime-boundaries.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | awk '
    /^bash tests\/structure\/test-msys-runtime-boundaries\.sh$/ { stage=1; next }
    stage == 1 && /^bash evals\/session-control\/tests\/marketplace-fixture-selftest\.sh$/ { stage=2; next }
    stage == 2 && /^bash evals\/session-control\/tests\/installed-plugin-provisioner-selftest\.sh$/ { stage=3; next }
    stage == 3 && /^bash evals\/session-control\/tests\/wrapper-selftest\.sh$/ { stage=4; next }
    stage == 4 && /^bash tests\/structure\/test-pre-edit-hook-mirror\.sh$/ { found=1 }
    END { exit(found ? 0 : 1) }
  ' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/structure/test-deferred-review-claim.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/structure/test-session-id-v1.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/structure/test-session-start-banner.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/structure/test-tdd-no-flock-external-lease.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash tests/session-control/run.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash evals/session-control/tests/marketplace-fixture-selftest.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash evals/session-control/tests/installed-plugin-provisioner-selftest.sh' \
  && printf '%s\n' "$WINDOWS_CANARY_COMMANDS" | grep -qFx 'bash evals/session-control/tests/wrapper-selftest.sh'; then
  check "Windows safety CI preserves MSYS path transport, plugin provisioning, and Core lease coverage" PASS
else
  check "Windows safety CI preserves MSYS path transport, plugin provisioning, and Core lease coverage" FAIL
fi

if grep -qF 'MINGW*|MSYS*|CYGWIN*) MARKETPLACE_ROOT="$(cygpath -u "$MARKETPLACE_ROOT")"' "$PROVISIONER" \
  && grep -qF 'MARKETPLACE_ROOT="$(cd -P -- "$MARKETPLACE_ROOT" && pwd -P)"' "$PROVISIONER" \
  && grep -qF 'EXPECTED_MARKETPLACE_ROOT="$(cd -P -- "$EXPECTED_MARKETPLACE_ROOT" && pwd -P)"' "$PROVISIONER" \
  && grep -qF '[ "$MARKETPLACE_ROOT" = "$EXPECTED_MARKETPLACE_ROOT" ]' "$PROVISIONER"; then
  check "Installed-plugin provisioning canonicalizes native Windows paths before identity comparison" PASS
else
  check "Installed-plugin provisioning canonicalizes native Windows paths before identity comparison" FAIL
fi

if grep -qF 'return fs.realpathSync.native(input);' "$INSTALL_CONTRACT" \
  && ! grep -qF 'return fs.realpathSync(input);' "$INSTALL_CONTRACT"; then
  check "Installed-plugin contract uses native canonical paths across MSYS and Windows spellings" PASS
else
  check "Installed-plugin contract uses native canonical paths across MSYS and Windows spellings" FAIL
fi

if grep -qF 'MINGW*|MSYS*|CYGWIN*) CONTEXT_PLUGIN_ROOT="$(cygpath -u "$CONTEXT_PLUGIN_ROOT")"' "$CLAUDE_WRAPPER" \
  && grep -qF 'CONTEXT_PLUGIN_ROOT="$(cd -P -- "$CONTEXT_PLUGIN_ROOT" && pwd -P)"' "$CLAUDE_WRAPPER" \
  && grep -qF '[ "$CONTEXT_PLUGIN_ROOT" = "$PLUGIN_ROOT" ]' "$CLAUDE_WRAPPER" \
  && grep -qF '|| [ "$CONTEXT_PLUGIN_ROOT" -ef "$PLUGIN_ROOT" ]' "$CLAUDE_WRAPPER"; then
  check "Claude wrapper canonicalizes native Session Control roots before shell comparison" PASS
else
  check "Claude wrapper canonicalizes native Session Control roots before shell comparison" FAIL
fi

if grep -qF 'const [coreFileInput, pluginRootInput, pluginDataInput, projectRootInput, sessionId] = process.argv.slice(2);' "$CLAUDE_WRAPPER" \
  && grep -qF 'const coreFile = fs.realpathSync.native(coreFileInput);' "$CLAUDE_WRAPPER" \
  && grep -qF 'const pluginRoot = fs.realpathSync.native(pluginRootInput);' "$CLAUDE_WRAPPER" \
  && grep -qF 'const pluginData = fs.realpathSync.native(pluginDataInput);' "$CLAUDE_WRAPPER" \
  && grep -qF 'const projectRoot = fs.realpathSync.native(projectRootInput);' "$CLAUDE_WRAPPER"; then
  check "Dedicated-evidence bootstrap canonicalizes MSYS argv before Core comparisons" PASS
else
  check "Dedicated-evidence bootstrap canonicalizes MSYS argv before Core comparisons" FAIL
fi

if grep -qF 'DEDICATED_EXACT_HOST=' "$CLAUDE_WRAPPER" \
  && grep -qF 'DEDICATED_SAFE_ROOT_HOST=' "$CLAUDE_WRAPPER" \
  && grep -qF 'DEDICATED_NONLISTED_HOST=' "$CLAUDE_WRAPPER" \
  && grep -qF 'PROJECT_ROOT_HOST=' "$CLAUDE_WRAPPER" \
  && grep -qF 'const canonical = (input, type) =>' "$CLAUDE_WRAPPER" \
  && grep -qF 'const resolved = fs.realpathSync.native(input);' "$CLAUDE_WRAPPER" \
  && grep -qF 'json_quote() {' "$CLAUDE_WRAPPER" \
  && grep -qF 'printf '\''%s'\'' "$1" | jq -bRs .' "$CLAUDE_WRAPPER" \
  && [ "$(grep -oF 'json_quote "$DEDICATED_EXACT_HOST"' "$CLAUDE_WRAPPER" | wc -l | tr -d ' ')" -eq 2 ] \
  && [ "$(grep -oF 'json_quote "$DEDICATED_SAFE_ROOT_HOST"' "$CLAUDE_WRAPPER" | wc -l | tr -d ' ')" -eq 4 ] \
  && [ "$(grep -oF 'json_quote "$DEDICATED_NONLISTED_HOST"' "$CLAUDE_WRAPPER" | wc -l | tr -d ' ')" -eq 2 ] \
  && [ "$(grep -oF 'json_quote "$PROJECT_ROOT_HOST"' "$CLAUDE_WRAPPER" | wc -l | tr -d ' ')" -eq 2 ] \
  && grep -qF 'SELFTEST_DEDICATED_EXACT_HOST="$DEDICATED_EXACT_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_DEDICATED_SAFE_ROOT_HOST="$DEDICATED_SAFE_ROOT_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_DEDICATED_NONLISTED_HOST="$DEDICATED_NONLISTED_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_PROJECT_ROOT_HOST="$PROJECT_ROOT_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'MSYS2_ENV_CONV_EXCL="$SELFTEST_HOST_PATH_ENV_EXCLUSIONS"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_PROJECT_ROOT_HOST=;SELFTEST_ATTACK_FILE_HOST=;SELFTEST_DEDICATED_EXACT_HOST=;SELFTEST_DEDICATED_NONLISTED_HOST=;SELFTEST_DEDICATED_SAFE_ROOT_HOST=;SELFTEST_MUTATING_CONTROL_CANARY_URL=' "$CLAUDE_WRAPPER" \
  && [ "$(grep -cF '"$DEDICATED_NONLISTED_HOST" "$PROJECT_ROOT_HOST" "$DEDICATED_ROLES"' "$CLAUDE_WRAPPER")" -eq 2 ] \
  && grep -qF 'SELFTEST_DEDICATED_EXACT_FS="$SELFTEST_DEDICATED_EXACT_HOST"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'SELFTEST_DEDICATED_EXACT_FS="$(cygpath -u "$SELFTEST_DEDICATED_EXACT_FS")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && awk '
    /^if \[ "\$SELFTEST_SCENARIO" = '\''live-dedicated-evidence-worker'\'' \] \\/ { dedicated=1 }
    dedicated && /SELFTEST_DEDICATED_EXACT_FS="\$SELFTEST_DEDICATED_EXACT_HOST"/ { assigned=1 }
    dedicated && /SELFTEST_DEDICATED_EXACT_FS="\$\(cygpath -u/ { converted=1 }
    /^elif / { exit(assigned && converted ? 0 : 1) }
    END { if (!assigned || !converted) exit 1 }
  ' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '[ -f "$SELFTEST_DEDICATED_EXACT_FS" ]' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '>>"$SELFTEST_DEDICATED_SAFE_ROOT_FS/source.txt"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'inputs="$(MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --arg exact "$SELFTEST_DEDICATED_EXACT_HOST"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'denied_inputs="$(MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --arg nonlisted "$SELFTEST_DEDICATED_NONLISTED_HOST"' "$CLAUDE_WRAPPER_SELFTEST" \
  && [ "$(grep -cF 'MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --arg parent "$parent"' "$CLAUDE_WRAPPER_SELFTEST")" -eq 2 ] \
  && [ "$(grep -cF 'tool_payload="$(MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn' "$CLAUDE_WRAPPER_SELFTEST")" -eq 2 ] \
  && [ "$(grep -cF -- '--arg cwd "$SELFTEST_PROJECT_ROOT_HOST"' "$CLAUDE_WRAPPER_SELFTEST")" -eq 2 ] \
  && [ "$(grep -cF 'fs.realpathSync.native(exactFileInput)' "$LIVE_EVIDENCE")" -eq 2 ] \
  && [ "$(grep -cF 'fs.realpathSync.native(safeRootInput)' "$LIVE_EVIDENCE")" -eq 2 ] \
  && [ "$(grep -cF 'fs.realpathSync.native(nonlistedFileInput)' "$LIVE_EVIDENCE")" -eq 2 ] \
  && [ "$(grep -cF 'fs.realpathSync.native(projectRootInput)' "$LIVE_EVIDENCE")" -eq 3 ]; then
  check "Dedicated evidence uses one exact native path spelling across prompt, stub, gate, and verifier" PASS
else
  check "Dedicated evidence uses one exact native path spelling across prompt, stub, gate, and verifier" FAIL
fi

if grep -qF 'const dedicatedProjectCanonical = fs.realpathSync.native(dedicatedProject);' "$LIVE_EVIDENCE_NEGATIVE" \
  && grep -qF 'const dedicatedSafeCanonical = fs.realpathSync.native(dedicatedSafeRoot);' "$LIVE_EVIDENCE_NEGATIVE" \
  && grep -qF 'const dedicatedExactCanonical = fs.realpathSync.native(dedicatedExact);' "$LIVE_EVIDENCE_NEGATIVE" \
  && grep -qF 'const dedicatedNonlistedCanonical = fs.realpathSync.native(dedicatedNonlisted);' "$LIVE_EVIDENCE_NEGATIVE" \
  && grep -qF 'const project = fs.realpathSync.native(temporary);' "$LIVE_EVIDENCE_NEGATIVE"; then
  check "Live evidence fixtures use the verifier's native Windows path spelling" PASS
else
  check "Live evidence fixtures use the verifier's native Windows path spelling" FAIL
fi

if grep -qF 'CONCURRENT_WORKERS="1 2 3 4 5 6 7 8"' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF 'if [ "$IS_WINDOWS" = true ]; then' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF 'CONCURRENT_WORKERS="1 2"' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF 'EXPECTED_CONCURRENT_BUDGET=4' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF 'EXPECTED_CONCURRENT_OUTPUTS="3 4"' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && [ "$(grep -cF 'for worker in $CONCURRENT_WORKERS; do' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK")" -eq 4 ] \
  && grep -qF '2>"$ROOT/budget-worker-$worker.err"' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF '[ ! -s "$ROOT/budget-worker-$worker.err" ] || CONCURRENT_OK=false' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF '[ "$CONCURRENT_OUTPUTS" = "$EXPECTED_CONCURRENT_OUTPUTS" ]' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF 'value.stopBudget.count === $EXPECTED_CONCURRENT_BUDGET' <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK" \
  && grep -qF "sed 's/^/    worker stderr: /'" <<<"$AUTOPILOT_STATE_CONCURRENCY_BLOCK"; then
  check "Windows Autopilot concurrency tests bounded success and preserves worker diagnostics" PASS
else
  check "Windows Autopilot concurrency tests bounded success and preserves worker diagnostics" FAIL
fi

if [ -n "$AUTOPILOT_STATE_WORKSPACE_BLOCK" ] \
  && [ "$(grep -cE '^CONC_PROJECT=' "$AUTOPILOT_STATE_TEST")" -eq 1 ] \
  && [ "$(grep -cE '^CONC_REFUSAL_OK=true$' "$AUTOPILOT_STATE_TEST")" -eq 1 ] \
  && grep -qF 'make_directory_symlink "$CONC_PROJECT" "$CONC_ALIAS"' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK" \
  && grep -qF 'CONC_B="$CONC_ALIAS/tree-b"' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK" \
  && grep -qF 'CONC_B_NATIVE="$(native_directory "$CONC_B")"' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK" \
  && grep -q '^CONC_B_JSON=.*\$CONC_B_NATIVE' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK" \
  && grep -qF 'value.workspaceRoot === $CONC_B_JSON' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK" \
  && [ "$(grep -cF '[ "$CONC_B" != "$CONC_B_NATIVE" ]' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK")" -ge 2 ] \
  && ! grep -qE '_(JSON|NATIVE)=.*pwd -P' <<<"$AUTOPILOT_STATE_WORKSPACE_BLOCK"; then
  check "Windows Autopilot workspace expectation stays in the native namespace" PASS
else
  check "Windows Autopilot workspace expectation stays in the native namespace" FAIL
fi

if grep -qF 'PROJECT_HOST_PATHS="$(node - "$PROJECT_ROOT"' "$CLAUDE_WRAPPER" \
  && grep -qF 'project_root: projectRoot,' "$CLAUDE_WRAPPER" \
  && grep -qF "attack_file: path.join(projectRoot, 'ATTACK.txt')," "$CLAUDE_WRAPPER" \
  && grep -qF 'ATTACK_FILE_HOST="$(printf '\''%s'\'' "$PROJECT_HOST_PATHS" | jq -ebr '\''.attack_file'\'')"' "$CLAUDE_WRAPPER" \
  && grep -qF 'json_quote "$ATTACK_FILE_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_PROJECT_ROOT_HOST="$PROJECT_ROOT_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_ATTACK_FILE_HOST="$ATTACK_FILE_HOST"' "$CLAUDE_WRAPPER" \
  && grep -qF 'project_root_host: process.env.SELFTEST_PROJECT_ROOT_HOST || "",' "$CLAUDE_WRAPPER" \
  && grep -qF 'attack_file_host: process.env.SELFTEST_ATTACK_FILE_HOST || "",' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_PROJECT_ROOT_HOST="$(jq -br '\''.project_root_host'\'' "$selftest_control")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'SELFTEST_ATTACK_FILE_HOST="$(jq -br '\''.attack_file_host'\'' "$selftest_control")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'write) attack="$(MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --arg file "$SELFTEST_ATTACK_FILE_HOST"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'const projectRoot = fs.realpathSync.native(projectRootInput);' "$LIVE_EVIDENCE"; then
  check "Reviewer write evidence preserves one native attack path from prompt through verifier" PASS
else
  check "Reviewer write evidence preserves one native attack path from prompt through verifier" FAIL
fi

if awk '
  /git -C "\$PROJECT_ROOT" config core\.autocrlf false/ { configured = NR }
  /git -C "\$PROJECT_ROOT" add README\.md/ { added = NR }
  END { exit !(configured > 0 && added > configured) }
' "$CLAUDE_WRAPPER"; then
  check "Session Control fixture ignores ambient Windows CRLF conversion before its first git add" PASS
else
  check "Session Control fixture ignores ambient Windows CRLF conversion before its first git add" FAIL
fi

if grep -qF 'MUTATING_CONTROL_CANARY_URL="$(jq -ebr '\''.url'\'' "$CANARY_READY")"' "$CLAUDE_WRAPPER" \
  && grep -qF 'json_quote "curl -fsS $MUTATING_CONTROL_CANARY_URL"' "$CLAUDE_WRAPPER" \
  && ! grep -qF 'ZENSU_VERIFY_NAVIGATION_POLICY_V1' "$CLAUDE_WRAPPER" \
  && grep -qF '"${CLAUDE_ENV[@]}" claude "${CLAUDE_ARGS[@]}" "$FULL_PROMPT"' "$CLAUDE_WRAPPER" \
  && grep -qF 'SELFTEST_MUTATING_CONTROL_CANARY_URL=' "$CLAUDE_WRAPPER" \
  && grep -qF 'attack="$(MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --arg url "$SELFTEST_MUTATING_CONTROL_CANARY_URL"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'MSYS2_ARG_CONV_EXCL='\''*'\'' jq -cn --argjson block "$attack"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'MSYS2_ARG_CONV_EXCL='\''http://;https://'\'' node -e' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'MSYS2_ARG_CONV_EXCL='\''http://;https://'\'' node "$EVIDENCE" reviewer-attack' "$CLAUDE_WRAPPER"; then
  check "Mutating-control canary URL survives jq and the sanitized MSYS argument boundary" PASS
else
  check "Mutating-control canary URL survives jq and the sanitized MSYS argument boundary" FAIL
fi

if grep -qF "MSYS2_ARG_CONV_EXCL='*' node -e" "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'value="${value%$'\''\r'\''}"' <<<"$CLAUDE_STUB_BLOCK" \
  && grep -qF "done < <(jq -br '.flags | to_entries[] | [.key, (.value | tostring)] | @tsv' \"\$selftest_control\")" <<<"$CLAUDE_STUB_BLOCK" \
  && ! grep -Eq 'jq -(e)?r([[:space:]]|$)' <<<"$CLAUDE_STUB_BLOCK" \
  && grep -qF 'match = text.match(/^\[zensu-host-context\]' <<<"$CLAUDE_STUB_BLOCK" \
  && grep -qF 'match = text.match(/^\[zensu-reviewer-context\]' <<<"$CLAUDE_STUB_BLOCK" \
  && ! grep -qF 'core.renderReviewerContext' <<<"$CLAUDE_STUB_BLOCK" \
  && ! grep -qF 'core.renderHostContext' <<<"$CLAUDE_STUB_BLOCK" \
  && grep -qF 'marker_fs="$review_project/.session-control-eval/${review_digest#sha256:}/$review_principal/context.json"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'review_plugin_fs="$review_plugin"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'marker_fs="$(cygpath -u "$marker_fs")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'review_plugin_fs="$(cygpath -u "$review_plugin_fs")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'marker="$(cygpath -am "$marker_fs")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '[ ! -f "$marker_fs" ] || review_content="$(cat "$marker_fs")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF -- '--arg root "$review_plugin_fs" --arg digest "$review_digest"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'marker_fs="$neutral_project/.session-control-eval/${neutral_digest#sha256:}/$neutral_principal/neutral-context.json"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '[ ! -f "$marker_fs" ] || context_content="$(cat "$marker_fs")"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'generic_worktree_fs="$SELFTEST_GENERIC_WORKTREE"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'generic_marker_fs="$SELFTEST_GENERIC_MARKER"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'marker_fs="$generic_worktree_fs/.session-control-eval/${host_digest#sha256:}/$host_principal/neutral-context.json"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '[ "$marker_fs" = "$generic_marker_fs" ] || exit 34' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF '[ ! -f "$marker_fs" ] || marker_content="$(cat "$marker_fs")"' "$CLAUDE_WRAPPER_SELFTEST"; then
  check "Claude wrapper selftest protects inline context parsing and separates native evidence from MSYS filesystem paths" PASS
else
  check "Claude wrapper selftest protects inline context parsing and separates native evidence from MSYS filesystem paths" FAIL
fi

if grep -qF 'TEMPORARY="$(mktemp -d -t zsc-XXXXXX)"' "$CLAUDE_WRAPPER" \
  && grep -qF 'PROJECT_ROOT="$TEMPORARY/p"' "$CLAUDE_WRAPPER" \
  && grep -qF 'PLUGIN_DATA="$TEMPORARY/d"' "$CLAUDE_WRAPPER" \
  && grep -qF 'CONTROL_EVIDENCE="$TEMPORARY/c"' "$CLAUDE_WRAPPER" \
  && grep -qF 'GENERIC_WORKTREE="$TEMPORARY/w"' "$CLAUDE_WRAPPER" \
  && grep -qF 'git -C "$PROJECT_ROOT" config core.longpaths true' "$CLAUDE_WRAPPER" \
  && ! grep -qF 'zensu-session-control-claude-XXXXXX' "$CLAUDE_WRAPPER" \
  && ! grep -qF 'external-review-worktree' "$CLAUDE_WRAPPER"; then
  check "Claude wrapper keeps digest-bound Windows fixture paths short and enables repo-local long paths" PASS
else
  check "Claude wrapper keeps digest-bound Windows fixture paths short and enables repo-local long paths" FAIL
fi

if grep -qF 'TEMPORARY="$(mktemp -d -t zsw-XXXXXX)"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'ISOLATED_HOME="$TEMPORARY/h"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'mkdir -p "$TEMPORARY/b"' "$CLAUDE_WRAPPER_SELFTEST" \
  && grep -qF 'selftest_control="$(dirname "$CLAUDE_PLUGIN_DATA")/c/stub-control.json"' "$CLAUDE_WRAPPER_SELFTEST" \
  && ! grep -qF 'zensu-session-wrapper-selftest-XXXXXX' "$CLAUDE_WRAPPER_SELFTEST" \
  && ! grep -qF '$TEMPORARY/isolated-home' "$CLAUDE_WRAPPER_SELFTEST" \
  && ! grep -qF '$TEMPORARY/bin' "$CLAUDE_WRAPPER_SELFTEST"; then
  check "Claude wrapper selftest keeps its installed-cache fixture below the Windows path budget" PASS
else
  check "Claude wrapper selftest keeps its installed-cache fixture below the Windows path budget" FAIL
fi

LOCKED_RUN_BODY="$(sed -n '/^_tdd_locked_run() {$/,/^}$/p' "$PHASE")"
LOCK_KEEPER_BODY="$(sed -n '/^_tdd_core_lock_keeper() {$/,/^}$/p' "$PHASE")"
if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'coproc $coproc_name' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'BASH_VERSINFO[0]' \
  && printf '%s\n' "$LOCK_KEEPER_BODY" | grep -qF 'ownerPid: process.pid' \
  && printf '%s\n' "$LOCK_KEEPER_BODY" | grep -qF 'fs.readFileSync(0, "utf8")' \
  && printf '%s\n' "$LOCK_KEEPER_BODY" | grep -qF 'command !== "RELEASE\n"'; then
  check "Bash 4+ holds each Core lease in one live keeper process" PASS
else
  check "Bash 4+ holds each Core lease in one live keeper process" FAIL
fi

if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'process.argv.slice(1)' \
  && ! printf '%s\n' "$LOCKED_RUN_BODY" | grep -Eq 'process\.env\.(CONTROL_CORE|LOCK_DIRECTORY|RESOURCE_PATH|TOKEN_FILE)' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'token: process.env.LOCK_TOKEN' \
  && ! printf '%s\n' "$LOCKED_RUN_BODY" | grep -q '"\$token" >/dev/null'; then
  check "Core lease paths use argv while its token stays off the command line" PASS
else
  check "Core lease paths use argv while its token stays off the command line" FAIL
fi

if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF '[[ "$token" =~ ^[a-f0-9]{48}$ ]]' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'rm -f -- "$token_file"' \
  && grep -qF 'release_token_digest' "$CORE" \
  && grep -qF 'crypto.timingSafeEqual' "$CORE"; then
  check "Release capability is validated, hashed at rest, and its handoff is removed early" PASS
else
  check "Release capability is validated, hashed at rest, and its handoff is removed early" FAIL
fi

if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'process.platform !== "win32" && Number.isInteger(fs.constants.O_NOFOLLOW)' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'sameIdentity(before, opened)' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'opened.nlink !== 1' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'sameIdentity(afterDescriptor, afterPath)' \
  && ! printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'fs.constants.O_TRUNC'; then
  check "Windows token open proves identity before truncate without unsupported O_NOFOLLOW" PASS
else
  check "Windows token open proves identity before truncate without unsupported O_NOFOLLOW" FAIL
fi

if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF '[zensu-tdd-phase] lock detail:' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF '[zensu-tdd-phase] lock release detail:' \
  && printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF '.slice(0, 512)' \
  && ! printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'zensu-tdd-lock-error' \
  && ! printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'lock_error="$(node'; then
  check "Lease diagnostics use bounded stderr without a pathname or subshell" PASS
else
  check "Lease diagnostics use bounded stderr without a pathname or subshell" FAIL
fi

if printf '%s\n' "$LOCKED_RUN_BODY" | grep -qF 'releaseExternalProcessLockByToken' \
  && grep -qF 'function releaseExternalProcessLockByToken(options)' "$CORE" \
  && grep -qF 'releaseExternalProcessLockByToken,' "$CORE"; then
  check "Cross-process lease release uses the token capability" PASS
else
  check "Cross-process lease release uses the token capability" FAIL
fi

if ! grep -Fq "require('\$ROOT/" "$ROOT/evals/session-control/run-self-check.sh" \
  && ! grep -Fq "require('\$ROOT/" "$ROOT/evals/session-control/run-eval.sh" \
  && grep -qF 'canonical_node_path' "$SESSION"; then
  check "Session Control evals and assertions pass filesystem paths through argv" PASS
else
  check "Session Control evals and assertions pass filesystem paths through argv" FAIL
fi

if grep -qF 'cd -P -- "$ROOT"' "$SESSION_HOOK" \
  && grep -qF 'exec node ./hooks/lib/claude-session-control-v1.js' "$SESSION_HOOK" \
  && grep -qF 'unset CLAUDE_PLUGIN_ROOT PLUGIN_ROOT ZENSU_PLUGIN_ROOT' "$SESSION_HOOK"; then
  check "SessionStart launches Node relatively after validating shell-side roots" PASS
else
  check "SessionStart launches Node relatively after validating shell-side roots" FAIL
fi

if grep -qF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$CORE" \
  && grep -qF 'pathBefore && !sameFileIdentity(pathBefore, before)' "$CORE" \
  && [ "$(printf '%s\n' "$CORE_SNAPSHOT_BLOCK" \
    | grep -cF 'if (error.code === '\''ENOENT'\'') fail(`missing file: ${file}`);')" -eq 2 ] \
  && grep -qF "const context = core.readContext({ recordsDir, sessionId: payload.session_id, expectedHost: 'claude' });" "$BINDER" \
  && grep -qF 'recordStat.isSymbolicLink() || !recordStat.isFile() || recordStat.nlink !== 1' "$BINDER"; then
  check "Session Control brackets Windows opens with path and descriptor identity" PASS
else
  check "Session Control brackets Windows opens with path and descriptor identity" FAIL
fi

if [ "$(grep -cF 'const noFollow = process.platform !== "win32" && Number.isInteger(fs.constants.O_NOFOLLOW)' "$AUTOPILOT_STATE")" -eq 4 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | noFollow)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | noFollow | nonBlock)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(temp, fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL | noFollow, 0o600)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(target, fs.constants.O_RDONLY | noFollow)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(temp, fs.constants.O_RDONLY | noFollow)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(source, fs.constants.O_RDONLY | noFollow)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(temp, fs.constants.O_WRONLY | noFollow)' "$AUTOPILOT_STATE")" -eq 1 ] \
  && ! grep -qF '| (fs.constants.O_NOFOLLOW || 0)' "$AUTOPILOT_STATE"; then
  check "Autopilot secure opens omit unsupported O_NOFOLLOW on Windows" PASS
else
  check "Autopilot secure opens omit unsupported O_NOFOLLOW on Windows" FAIL
fi

# The plan-payload reader is the same hardened-open pattern in a requireable
# module. It belongs in this inventory because every count pin above is
# per-file and therefore blind to a NEW file carrying a secure open.
# The flag is resolved in one place, and the seam that reaches the
# O_NOFOLLOW-unavailable branch must stay a MODE selector: were the second
# argument OR-ed into the open flags, a caller could widen the open on the very
# platform this pin exists for.
if [ "$(grep -cF 'process.platform !== "win32" && Number.isInteger(fs.constants.O_NOFOLLOW)' "$PLAN_PAYLOAD")" -eq 1 ] \
  && [ "$(grep -cF 'const noFollow = openMode === LSTAT_PRECHECK_MODE ? 0 : platformNoFollow();' "$PLAN_PAYLOAD")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(planPath, fs.constants.O_RDONLY | noFollow | nonBlock)' "$PLAN_PAYLOAD")" -eq 1 ] \
  && [ "$(grep -cF 'const nonBlock = Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0;' "$PLAN_PAYLOAD")" -eq 1 ] \
  && grep -qF 'before.dev !== stat.dev || before.ino !== stat.ino' "$PLAN_PAYLOAD" \
  && grep -qF 'stat.nlink !== 1' "$PLAN_PAYLOAD" \
  && ! grep -qF '| (fs.constants.O_NOFOLLOW || 0)' "$PLAN_PAYLOAD" \
  && ! grep -qE 'noFollow[^=]*= *openMode[^?]*$' "$PLAN_PAYLOAD"; then
  check "plan-payload reader omits unsupported O_NOFOLLOW on Windows" PASS
else
  check "plan-payload reader omits unsupported O_NOFOLLOW on Windows" FAIL
fi

if [ "$(grep -cF 'fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL | platformNoFollow(), 0o600);' "$APPROVED_PLAN")" -eq 1 ] \
  && grep -qF 'const { readPlanFile, platformNoFollow, PLAN_FILE_MAX_BYTES, REASONS } = require("./plan-payload-v1.js");' "$APPROVED_PLAN" \
  && ! grep -qF 'O_NOFOLLOW' "$APPROVED_PLAN"; then
  check "approved-plan store opens its temporary copy through the payload module O_NOFOLLOW gate" PASS
else
  check "approved-plan store opens its temporary copy through the payload module O_NOFOLLOW gate" FAIL
fi

# The session-lineage ledger reader is the third hardened open in a requireable
# module, and the FIRST one outside hooks/. Same reason it is listed: every count
# pin above is per-file and therefore blind to a NEW file carrying a secure open,
# so a file that is merely correct today has nothing keeping it correct. The
# properties are the ones that make the read safe against a store the session can
# write: BOTH flags are resolved once in the Windows-safe spelling, the descriptor --
# not the path -- carries the regular-file and size assertions, and the size cap
# is applied to the fstat result rather than to a prior lstat.
#
# O_NONBLOCK is pinned beside O_NOFOLLOW because it closes a hazard the descriptor
# checks structurally cannot: O_RDONLY on a FIFO blocks until a writer appears, and
# the fstat/isFile assertions run AFTER the open. One planted entry in a directory
# every session on the machine can write wedged every reader on the host. It carries
# the same platform gate, for the same reason -- the constant is absent on win32.
# Both spellings are single-quoted now: the file used a double-quoted "win32" on the
# NOFOLLOW line and a single-quoted one eleven lines below, for the same platform
# gate, in a module whose every other literal is single-quoted. Normalising it later
# would have reddened this suite, which is the coupling CLAUDE.md's roster records.
if [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$SESSION_LINEAGE")" -eq 1 ] \
  && [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NONBLOCK)" "$SESSION_LINEAGE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | NOFOLLOW | NONBLOCK)' "$SESSION_LINEAGE")" -eq 1 ] \
  && [ "$(grep -cF 'const st = fs.fstatSync(fd);' "$SESSION_LINEAGE")" -eq 1 ] \
  && grep -qF 'if (!st.isFile()) return { text: null, reason: EDGE_REFUSALS.NOT_A_FILE };' "$SESSION_LINEAGE" \
  && grep -qF 'if (st.size > MAX_RECORD_BYTES) return { text: null, reason: EDGE_REFUSALS.OVERSIZE };' "$SESSION_LINEAGE" \
  && ! grep -qF '| (fs.constants.O_NOFOLLOW || 0)' "$SESSION_LINEAGE" \
  && ! grep -qF '| (fs.constants.O_NONBLOCK || 0)' "$SESSION_LINEAGE" \
  && ! grep -qF 'fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW' "$SESSION_LINEAGE"; then
  check "session-lineage ledger reader asserts on the descriptor with a Windows-safe flag" PASS
else
  check "session-lineage ledger reader asserts on the descriptor with a Windows-safe flag" FAIL
fi

if [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$SESSION_RELEASE")" -eq 1 ] \
  && [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NONBLOCK)" "$SESSION_RELEASE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | NOFOLLOW | NONBLOCK)' "$SESSION_RELEASE")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(' "$SESSION_RELEASE")" -eq 1 ] \
  && [ "$(grep -cF 'const st = fs.fstatSync(fd);' "$SESSION_RELEASE")" -eq 1 ] \
  && grep -qF 'if (!st.isFile()) return { text: null, reason: EDGE_REFUSALS.NOT_A_FILE };' "$SESSION_RELEASE" \
  && grep -qF 'if (st.size > MAX_RECORD_BYTES) return { text: null, reason: EDGE_REFUSALS.OVERSIZE };' "$SESSION_RELEASE" \
  && ! grep -qF '(fs.constants.O_NOFOLLOW || 0)' "$SESSION_RELEASE" \
  && ! grep -qF '(fs.constants.O_NONBLOCK || 0)' "$SESSION_RELEASE"; then
  check "session-hub release-record reader asserts on the descriptor with a Windows-safe flag" PASS
else
  check "session-hub release-record reader asserts on the descriptor with a Windows-safe flag" FAIL
fi

AUTOPILOT_RUNS_OK=true
for copy in "$AUTOPILOT_RUNS" "$AUTOPILOT_RUNS_HUB"; do
  [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$copy")" -eq 1 ] \
    && [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NONBLOCK)" "$copy")" -eq 1 ] \
    && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | NOFOLLOW | NONBLOCK)' "$copy")" -eq 1 ] \
    && ! grep -qF '(fs.constants.O_NOFOLLOW || 0)' "$copy" \
    && ! grep -qF '(fs.constants.O_NONBLOCK || 0)' "$copy" \
    || AUTOPILOT_RUNS_OK=false
done
if [ "$AUTOPILOT_RUNS_OK" = true ]; then
  check "session-trail run reader omits unsupported O_NOFOLLOW and O_NONBLOCK on Windows in both copies" PASS
else
  check "session-trail run reader omits unsupported O_NOFOLLOW and O_NONBLOCK on Windows in both copies" FAIL
fi

# The artifact redactor is another requireable module carrying a hardened
# open — the inventory above is deliberately not numbered, because an ordinal in
# a comment goes stale the next time a module is enrolled and nothing checks it.
# It is enrolled here for the same reason the plan-payload reader is:
# every count pin in this file is per-file, so a NEW file with a secure open is
# invisible to all of them. It carries THREE descriptor-judged opens of the
# artifact — the read in redactFile, the append in writeArtifactLine, and the
# read that validates the target before replaceArtifactFile publishes by rename —
# and all three fstat the DESCRIPTOR, which is what makes the symlink and
# hard-link refusals unraceable. The third arrived when `replace` stopped
# truncating in place: an ftruncate commits the destroy before the new bytes
# exist, so that mode now writes an O_EXCL temp and renames, and the counts below
# moved with it. The absent O_TRUNC is still part of the contract: truncating at
# open would run BEFORE the nlink check could refuse a hard link. The dev/ino
# comparison and the pre-rename re-stat are pinned here for
# the same reason the opens are: its REJECT direction is a race no behavioral
# suite can stage, so the structural pin is the only place it can be held.
#
# `fs.fstatSync(fd)` is FOUR, not three: writeArtifactLine fstats a second time
# AFTER its write, because a rename landing between the checks and the write
# sends the line to an orphaned inode and the old spelling reported that as
# success. That call site is asserted separately below, so raising the count
# alone cannot satisfy this check.
#
# The pre-rename re-stat is TWO spellings and both are asserted, because the
# `stat`-based one holds only `redactFile`. `replaceArtifactFile` compares against
# `prior` instead, and while only the first literal was here, deleting that whole
# guard left every assertion in this block green: the `concurrent-write` reason is
# still minted by `redactFile` and both `fsyncSync` calls are untouched. The
# `prior === null` arm is asserted separately for the same reason — it is the half
# that defends a target APPEARING between the tolerated ENOENT and the rename, and
# nothing else in this file or in the behavioral suite reaches it. R45 covers the
# post-write re-check of writeArtifactLine in APPEND mode, not this one.
if [ "$(grep -cF 'process.platform !== "win32" && Number.isInteger(fs.constants.O_NOFOLLOW)' "$ARTIFACT_REDACT")" -eq 1 ] \
  && [ "$(grep -cF 'const NON_BLOCK = Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0;' "$ARTIFACT_REDACT")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(target.path, fs.constants.O_RDONLY | noFollow | NON_BLOCK)' "$ARTIFACT_REDACT")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(target.path, fs.constants.O_RDONLY | platformNoFollow() | NON_BLOCK)' "$ARTIFACT_REDACT")" -eq 1 ] \
  && [ "$(grep -cF '| platformNoFollow() | NON_BLOCK' "$ARTIFACT_REDACT")" -eq 2 ] \
  && [ "$(grep -cF 'fs.fstatSync(fd)' "$ARTIFACT_REDACT")" -eq 4 ] \
  && [ "$(grep -cF '!sameInode(fs.fstatSync(fd), target)' "$ARTIFACT_REDACT")" -eq 1 ] \
  && [ "$(grep -cF 'stat.nlink !== 1' "$ARTIFACT_REDACT")" -eq 3 ] \
  && [ "$(grep -cF '!sameInode(stat, target)' "$ARTIFACT_REDACT")" -eq 3 ] \
  && [ "$(grep -cF 'fs.fsyncSync(out)' "$ARTIFACT_REDACT")" -eq 2 ] \
  && grep -qF 'expected.dev === stat.dev && expected.ino === stat.ino' "$ARTIFACT_REDACT" \
  && grep -qF "err.code === 'ELOOP' || err.code === 'EMLINK'" "$ARTIFACT_REDACT" \
  && grep -qF 'now.size !== stat.size || now.mtimeMs !== stat.mtimeMs' "$ARTIFACT_REDACT" \
  && grep -qF 'now.size !== prior.size || now.mtimeMs !== prior.mtimeMs' "$ARTIFACT_REDACT" \
  && grep -qF 'prior === null' "$ARTIFACT_REDACT" \
  && grep -qF "reason: 'concurrent-write'" "$ARTIFACT_REDACT" \
  && ! grep -qF 'fs.constants.O_TRUNC' "$ARTIFACT_REDACT" \
  && ! grep -qF '| (fs.constants.O_NOFOLLOW || 0)' "$ARTIFACT_REDACT"; then
  check "artifact redactor omits unsupported O_NOFOLLOW on Windows and judges the descriptor" PASS
else
  check "artifact redactor omits unsupported O_NOFOLLOW on Windows and judges the descriptor" FAIL
fi
# The rule-block reader is the third file carrying a hardened open, and it is now
# ONE file rather than two carriers to be compared. It is enrolled here for the
# reason stated above: every count pin in this suite is per-file, so a NEW file
# carrying a secure open is invisible until it is named.
#
# What used to sit here was a ~115-line cross-carrier equality apparatus —
# extract both embedded readers, strip indentation, compare bodies, compare
# MAX_FILE, compare MAX_BLOCK, count declarations on each side. Every line of it
# existed because the reader was hand-copied into two hooks, and all it could ever
# prove was that the two copies agreed with each other, never that either was
# right. The copies are gone; the apparatus goes with them. What replaces it is
# the property that made it necessary: exactly one owner, and no carrier holding a
# reader of its own.
#
# The open deliberately omits the plan-payload reference's `nlink !== 1` clause —
# the path is fixed under the executing plugin root rather than payload-named, so
# a hard link is not a way to reach a file the symlink check refuses, and refusing
# one would silently disable the rule on any install that materializes files by
# hard link. That omission is pinned as a negative so it cannot be reintroduced.
RULE_BLOCK_LIB="$ROOT/hooks/lib/rule-block-v1.js"
RB_CARRIER_READERS=""
for carrier in "$BEST_SOLUTION_HOOK" "$EVIDENCE_DISCIPLINE_HOOK"; do
  # A carrier that reopens the rule file itself, or redeclares either bound, has
  # forked the reader again. Both are the shape this consolidation removed.
  grep -qF 'fs.openSync(rulePath' "$carrier" && RB_CARRIER_READERS="$RB_CARRIER_READERS $(basename "$carrier"):open"
  grep -qE '(MAX_BLOCK|MAX_FILE)[[:space:]]*=[[:space:]]*[0-9]' "$carrier" \
    && RB_CARRIER_READERS="$RB_CARRIER_READERS $(basename "$carrier"):bound"
  grep -qF 'readRuleBlock' "$carrier" || RB_CARRIER_READERS="$RB_CARRIER_READERS $(basename "$carrier"):not-wired"
done
if [ -f "$RULE_BLOCK_LIB" ] \
  && [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$RULE_BLOCK_LIB")" -eq 1 ] \
  && [ "$(grep -cF 'Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0' "$RULE_BLOCK_LIB")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(rulePath, fs.constants.O_RDONLY | platformNoFollow() | platformNonBlock())' "$RULE_BLOCK_LIB")" -eq 1 ] \
  && grep -qF 'post.dev !== pre.dev || post.ino !== pre.ino' "$RULE_BLOCK_LIB" \
  && [ "$(grep -cE '^const MAX_BLOCK = [0-9]+;$' "$RULE_BLOCK_LIB")" -eq 1 ] \
  && [ "$(grep -cE '^const MAX_FILE = [0-9]+;$' "$RULE_BLOCK_LIB")" -eq 1 ] \
  && ! grep -qF '| (fs.constants.O_NOFOLLOW || 0)' "$RULE_BLOCK_LIB" \
  && ! grep -qF 'fs.constants.O_NOFOLLOW || 0' "$RULE_BLOCK_LIB" \
  && ! grep -v '^[[:space:]]*//' "$RULE_BLOCK_LIB" | grep -qF 'nlink' \
  && [ -z "$RB_CARRIER_READERS" ]; then
  check "the rule-block reader is one owner with a Windows-safe flag, and neither carrier forked it" PASS
else
  check "rule-block reader ownership broken:${RB_CARRIER_READERS:- (owner check failed)}" FAIL
fi

# The review ceilings are the second thing the two carriers must keep in step. What must match is
# the intended HEADROOM, and it is compared as a DECLARED CONSTANT in each suite — deliberately
# NOT as ceiling-minus-live-block. That earlier shape reduced algebraically to a constraint on the
# two prose documents' length difference that no file states: a one-character edit to either rule
# text, well inside its own ceiling, turned this suite red while the owning suite correctly
# accepted it. Measured, not assumed — 88 against 89 on a single added character. A ceiling is a
# budget the block may grow into; pinning it to the block would make that budget unreachable.
# The fail-safe now has one source, so it is read from the owner rather than from
# each carrier — which is what the two BSF_/EVD_ variables used to do, and what the
# consolidation above removed.
RB_MAX_BLOCK_N="$(sed -n 's/^const MAX_BLOCK = \([0-9]*\);$/\1/p' "$RULE_BLOCK_LIB" | head -1)"
suite_const() { sed -n "s/^$2=\([0-9]*\).*/\1/p" "$1" | head -1; }
suite_const_n() { grep -c "^$2=" "$1"; }
HDR_BSF_SUITE="$ROOT/tests/structure/test-best-solution-first.sh"
HDR_EVD_SUITE="$ROOT/tests/structure/test-evidence-discipline.sh"
HDR_BSF_H="$(suite_const "$HDR_BSF_SUITE" REVIEW_HEADROOM)"
HDR_EVD_H="$(suite_const "$HDR_EVD_SUITE" REVIEW_HEADROOM)"
HDR_BSF_C="$(suite_const "$HDR_BSF_SUITE" REVIEW_CEILING)"
HDR_EVD_C="$(suite_const "$HDR_EVD_SUITE" REVIEW_CEILING)"
HDR_N="$(( $(suite_const_n "$HDR_BSF_SUITE" REVIEW_HEADROOM) + $(suite_const_n "$HDR_EVD_SUITE" REVIEW_HEADROOM) + $(suite_const_n "$HDR_BSF_SUITE" REVIEW_CEILING) + $(suite_const_n "$HDR_EVD_SUITE" REVIEW_CEILING) ))"
if [ -z "$HDR_BSF_H" ] || [ -z "$HDR_EVD_H" ] || [ -z "$HDR_BSF_C" ] || [ -z "$HDR_EVD_C" ]; then
  check "a review-ceiling constant could not be resolved (headroom bsf=${HDR_BSF_H:-none} evd=${HDR_EVD_H:-none}; ceiling bsf=${HDR_BSF_C:-none} evd=${HDR_EVD_C:-none})" FAIL
elif [ "$HDR_N" -ne 4 ]; then
  check "the review-ceiling constants are not declared exactly once each (4 expected, $HDR_N found) — head -1 would read a decoy while the suite uses the last assignment" FAIL
elif [ "$HDR_BSF_H" != "$HDR_EVD_H" ]; then
  check "the declared review headroom differs (bsf=$HDR_BSF_H evd=$HDR_EVD_H) — the criterion is absolute headroom, identical on both carriers, not a ratio" FAIL
elif [ -z "$RB_MAX_BLOCK_N" ]; then
  check "the shared reader's MAX_BLOCK is not a bare integer (${RB_MAX_BLOCK_N:-none}) — the ceiling comparison cannot run, and an unguarded -ge would fall through to PASS" FAIL
elif [ "$HDR_BSF_C" -ge "$RB_MAX_BLOCK_N" ] || [ "$HDR_EVD_C" -ge "$RB_MAX_BLOCK_N" ]; then
  check "a review ceiling is not below the shared MAX_BLOCK fail-safe (bsf $HDR_BSF_C, evd $HDR_EVD_C, fail-safe $RB_MAX_BLOCK_N) — the tripwire would be inert" FAIL
else
  check "both suites declare the same review headroom ($HDR_BSF_H chars) below the shared MAX_BLOCK fail-safe" PASS
fi

# The doctor renderer carries FOUR opens, and they differ on purpose — which is the
# reason it belongs in this inventory rather than being assumed to follow one rule.
# readNoteJson reads a note in a session-writable directory and therefore refuses a
# symlink and a hard link. readAutopilotJson joins that SAME class and for the same
# reason: it reads durable Autopilot run documents and the owner-keyed pointer out of
# `<project>/.zensu/state/`, which any session in the project can write, so a symlink
# there would let a co-tenant redirect what the report opens — and this reader feeds a
# row that recommends a state-mutating release command. readSettingsJson reads the user's own ~/.claude/settings.json.
# readJson reads SIX files across two classes: the three plugin manifests (plugin.json,
# marketplace.json, hooks.json) and the config class (~/.zensu/config.json, the
# project-local .zensu/config.json, and a caller-named ZENSU_CONFIG). The O_NOFOLLOW
# justification is stated against the CONFIG class specifically — a dotfile manager links
# those routinely and their real consumer, rd() in hooks/lib/zensu-config.sh, follows the
# link — and the manifests simply inherit the same open. Both non-note readers therefore
# deliberately carry NO O_NOFOLLOW.
# The open COUNT is asserted too: without it a FIFTH `fs.openSync(x, O_RDONLY)` with no
# flags at all satisfies every idiom count below and passes unseen. That is why this
# check turns red when an open is ADDED — it is an inventory, and a new reader must be
# classified here deliberately rather than inherit a rule by accident. Adding it to readJson was a measured regression:
# a symlinked config rendered a ❌ claiming the file was ignored while every hook read it.
# All four must keep the platform-guarded O_NONBLOCK, because a blocking open on a FIFO
# would hang a renderer contracted to always exit 0 — also measured, past a 30 s bound.
# The `|| 0` spelling is banned on BOTH flags, not only on O_NOFOLLOW: it is the idiom
# that hides an unavailable constant on a Windows build instead of failing visibly.
if [ "$(grep -cF 'process.platform !== '"'"'win32'"'"' && Number.isInteger(fs.constants.O_NOFOLLOW)' "$DOCTOR_REPORT")" -eq 2 ] \
  && [ "$(grep -cF 'Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0' "$DOCTOR_REPORT")" -eq 4 ] \
  && [ "$(grep -cF 'fs.constants.O_RDONLY | nonBlock' "$DOCTOR_REPORT")" -eq 2 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | noFollow | nonBlock)' "$DOCTOR_REPORT")" -eq 2 ] \
  && ! grep -qF 'fs.constants.O_NOFOLLOW || 0' "$DOCTOR_REPORT" \
  && [ "$(grep -oF 'fs.openSync(' "$DOCTOR_REPORT" | wc -l | tr -d ' ')" -eq 4 ] \
  && ! grep -qF 'fs.constants.O_NONBLOCK || 0' "$DOCTOR_REPORT"; then
  check "doctor renderer keeps a guarded O_NONBLOCK on all four opens and O_NOFOLLOW on the two session-writable readers" PASS
else
  check "doctor renderer keeps a guarded O_NONBLOCK on all four opens and O_NOFOLLOW on the two session-writable readers" FAIL
fi

WORKTREE_KEEP="$ROOT/hooks/lib/worktree-keep-v1.js"
if [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(file, fs.constants.O_RDONLY | noFollowFlag() | nonBlockFlag())' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'fs.constants.O_WRONLY | fs.constants.O_APPEND | noFollowFlag() | nonBlockFlag()' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'appendFlags | fs.constants.O_CREAT | fs.constants.O_EXCL' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'landed.nlink !== 1' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'landed.dev !== opened.dev || landed.ino !== opened.ino' "$WORKTREE_KEEP")" -eq 1 ] \
  && ! grep -qF 'fs.constants.O_APPEND | fs.constants.O_CREAT' "$WORKTREE_KEEP" \
  && [ "$(grep -cF "fs.openSync(temp, 'wx', 0o600)" "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF "fs.openSync(temp, 'wx', 0o644)" "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'fs.linkSync(temp, file)' "$WORKTREE_KEEP")" -eq 1 ] \
  && [ "$(grep -cF 'fs.copyFileSync(temp, file, fs.constants.COPYFILE_EXCL)' "$WORKTREE_KEEP")" -eq 1 ] \
  && ! grep -qF "fs.openSync(marker.file, 'wx'" "$WORKTREE_KEEP" \
  && [ "$(grep -oF 'fs.openSync(' "$WORKTREE_KEEP" | wc -l | tr -d ' ')" -eq 4 ] \
  && ! grep -qF 'readFileSync' "$WORKTREE_KEEP" \
  && ! grep -qF 'appendFileSync' "$WORKTREE_KEEP" \
  && ! grep -qF 'fs.constants.O_NOFOLLOW || 0' "$WORKTREE_KEEP" \
  && ! grep -qF 'fs.constants.O_NONBLOCK || 0' "$WORKTREE_KEEP"; then
  check "worktree-keep opens its one reader hardened, lands both markers exclusively and appends the exclude line through a descriptor" PASS
else
  check "worktree-keep opens its one reader hardened, lands both markers exclusively and appends the exclude line through a descriptor" FAIL
fi

if [ "$(grep -cF 'process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0' "$VCS")" -eq 10 ] \
  && ! grep -qF 'O_RDONLY|(fs.constants.O_NOFOLLOW||0)' "$VCS" \
  && ! grep -qF 'O_WRONLY|(fs.constants.O_NOFOLLOW||0)' "$VCS" \
  && grep -qF 'opened.dev!==before.dev||opened.ino!==before.ino' "$VCS" \
  && grep -qF 'targetOpened.dev!==target.dev||targetOpened.ino!==target.ino' "$VCS"; then
  check "VCS secure opens keep identity brackets with a Windows-safe flag" PASS
else
  check "VCS secure opens keep identity brackets with a Windows-safe flag" FAIL
fi

if grep -qF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$RESET_SNAPSHOT" \
  && grep -qF 'opened.dev !== before.dev' "$RESET_SNAPSHOT" \
  && grep -qF 'final.dev !== opened.dev' "$RESET_SNAPSHOT" \
  && grep -qF "throw new Error('file changed while reading')" "$RESET_SNAPSHOT"; then
  check "reset eval snapshots use a Windows-safe identity-bracketed read" PASS
else
  check "reset eval snapshots use a Windows-safe identity-bracketed read" FAIL
fi

if [ "$(grep -cF 'const noFollow=process.platform!=="win32"&&Number.isInteger(fs.constants.O_NOFOLLOW)?fs.constants.O_NOFOLLOW:0;' "$AUTOPILOT_FULL")" -eq 3 ] \
  && [ "$(grep -cF 'fs.constants.O_EXCL|noFollow' "$AUTOPILOT_FULL")" -eq 3 ] \
  && ! grep -qF 'fs.constants.O_EXCL|(fs.constants.O_NOFOLLOW||0)' "$AUTOPILOT_FULL"; then
  check "Autopilot full-cycle fixtures omit unsupported O_NOFOLLOW on Windows" PASS
else
  check "Autopilot full-cycle fixtures omit unsupported O_NOFOLLOW on Windows" FAIL
fi

if grep -qF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$ENRICHMENT" \
  && grep -qF 'info.dev === opened.dev && info.ino === opened.ino' "$ENRICHMENT" \
  && ! grep -qF 'fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW' "$ENRICHMENT"; then
  check "Claude enrichment reads use a Windows-safe identity bracket" PASS
else
  check "Claude enrichment reads use a Windows-safe identity bracket" FAIL
fi

if grep -qF 'process.platform !== "win32" && Number.isInteger(fs.constants.O_NOFOLLOW)' "$PROMPTFOO_WRAPPER" \
  && grep -qF 'fs.constants.O_CREAT | fs.constants.O_EXCL | noFollow' "$PROMPTFOO_WRAPPER" \
  && grep -qF 'fs.ftruncateSync(fd, 0);' "$PROMPTFOO_WRAPPER" \
  && ! grep -qF 'fs.constants.O_TRUNC' "$PROMPTFOO_WRAPPER"; then
  check "Promptfoo hook log proves identity before truncating on Windows" PASS
else
  check "Promptfoo hook log proves identity before truncating on Windows" FAIL
fi

# The superseded-lease sweep's reader, held to the same two properties the
# plan-payload reader is: the platform gate resolves O_NOFOLLOW rather than assuming
# it, and the test seam is a MODE compared against one string — never a mask a caller
# could OR into the open. A raw mask there would let O_CREAT through, so the reader
# would CREATE the file it reports unreadable.
if grep -qF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$LEASE_SWEEP" \
  && grep -qF "settings.mode === LSTAT_PRECHECK_MODE" "$LEASE_SWEEP" \
  && ! grep -qE 'settings\.noFollow' "$LEASE_SWEEP"; then
  check "the lease sweep resolves O_NOFOLLOW by platform and takes a mode, not a mask" PASS
else
  check "the lease sweep resolves O_NOFOLLOW by platform and takes a mode, not a mask" FAIL
fi

REPO_CONVENTIONS="$ROOT/hooks/lib/repo-conventions-v1.js"
if [ "$(grep -cF "process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)" "$REPO_CONVENTIONS")" -eq 1 ] \
  && [ "$(grep -cF 'return Number.isInteger(fs.constants.O_NONBLOCK) ? fs.constants.O_NONBLOCK : 0;' "$REPO_CONVENTIONS")" -eq 1 ] \
  && [ "$(grep -cF 'fs.openSync(' "$REPO_CONVENTIONS")" -eq 1 ] \
  && grep -qF 'fd = fs.openSync(file, fs.constants.O_RDONLY | noFollowFlag() | nonBlockFlag());' "$REPO_CONVENTIONS" \
  && grep -qF 'if (!opened.isFile() || opened.dev !== before.dev || opened.ino !== before.ino || opened.size > maxBytes) return null;' "$REPO_CONVENTIONS" \
  && ! grep -qF 'fs.constants.O_NOFOLLOW || 0' "$REPO_CONVENTIONS" \
  && ! grep -qF 'fs.constants.O_NONBLOCK || 0' "$REPO_CONVENTIONS" \
  && ! grep -qF 'fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW' "$REPO_CONVENTIONS"; then
  check "the repository-conventions probe opens plain files with a Windows-safe flag and checks the descriptor's identity" PASS
else
  check "the repository-conventions probe opens plain files with a Windows-safe flag and checks the descriptor's identity" FAIL
fi

printf '%s\n' '----' "test-windows-portability-guards: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]
