#!/bin/bash
# Pin the prompt-level half of the durable outer/inner orchestration contract.
set -u
unset CLAUDE_CODE_HOST_SESSION_ID CLAUDE_CODE_ACCOUNT_UUID CLAUDE_CODE_ORGANIZATION_UUID ZENSU_CCD_STORE ZENSU_CCD_EXTRA_STORES 2>/dev/null || true
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CEILING_DIRECTORIES GIT_OBJECT_DIRECTORY GIT_INDEX_FILE
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
AUTO="$ROOT/skills/autopilot/SKILL.md"
source "$ROOT/tests/structure/lib-skill-text.sh"
TDD="$(skill_text_file "$ROOT/skills/build")"
PASS=0; FAIL=0
check() { if [ "$2" = PASS ]; then echo "  PASS  $1"; PASS=$((PASS+1)); else echo "  FAIL  $1"; FAIL=$((FAIL+1)); fi; }
has() { grep -qF -- "$2" "$1"; }

has "$AUTO" '--autopilot-begin --run "$RUN_ID"' && check "D1 Autopilot begins durable state before approval" PASS || check "D1 durable begin" FAIL
has "$AUTO" '<!-- zensu-autopilot:<RUN_ID> -->' && check "D2 approved plan carries an exact run marker" PASS || check "D2 plan marker" FAIL
# D2a the marker is bound to the plan CONTENT, not to a tool argument. The gate
# matches it in the bytes the harness hands back, so a marker written anywhere
# else — a side file, an ExitPlanMode argument the schema strips — never reaches
# it and every run dies at its single planning gate. This is the operator-facing
# half of the source table in CLAUDE.md; it must move with it.
# Every literal below is line-local on purpose: the surrounding sentence wraps,
# and a phrase that crosses the break can never match a line-oriented grep.
has "$AUTO" 'plan CONTENT you pass to `ExitPlanMode`' \
  && has "$AUTO" 'file it was not given' \
  && has "$AUTO" 'the marker has to travel inside the plan itself' \
  && has "$AUTO" 'the plan content you pass to `ExitPlanMode`' \
  && check "D2a the marker is bound to the plan content, not to a tool argument" PASS \
  || check "D2a marker placement guidance" FAIL
has "$AUTO" 'AUTOPILOT-RUN: <RUN_ID>' && check "D3 delegated TDD carries explicit run context" PASS || check "D3 delegated context" FAIL
has "$AUTO" '--autopilot-event --run "$RUN_ID"' && has "$AUTO" '--autopilot-status' \
  && check "D4 lifecycle uses the closed state API" PASS || check "D4 closed state API" FAIL
has "$AUTO" 'PR_OPEN_REQUESTED' && has "$AUTO" 'TEAM_REVIEW_REQUESTED' \
  && check "D5 remote effects have write-ahead request events" PASS || check "D5 write-ahead events" FAIL
grep -qiF -- 'Only `DONE`, `BLOCKED`, and' "$AUTO" && grep -qF -- '`CANCELLED` permit the top-level task to stop' "$AUTO" \
  && check "D6 only outer terminals permit Stop" PASS || check "D6 terminal rule" FAIL
has "$TDD" 'AUTOPILOT-RUN: <runId>' && has "$TDD" '--autopilot-return-stage <returnStage>' \
  && has "$TDD" 'Never follow a delegated begin with the standalone form' \
  && check "D7 TDD preserves exact outer linkage" PASS || check "D7 bound TDD begin" FAIL
if grep -qF 'auto-merge' "$AUTO" && grep -qF 'auto-deploy' "$AUTO"; then check "D8 durable protocol retains no-merge/deploy boundary" PASS; else check "D8 no merge/deploy" FAIL; fi
has "$TDD" '--tdd-complete --plan {plan_file} --autopilot-run "$RUN_ID" --autopilot-attempt "$ATTEMPT" --chain-id "$CHAIN_ID"' \
  && has "$TDD" '--chain-done --autopilot-run "$RUN_ID" --autopilot-attempt "$ATTEMPT" --chain-id "$CHAIN_ID"' \
  && check "D9 bound TDD completion and terminus preserve exact generation" PASS \
  || check "D9 exact bound completion/terminus" FAIL
has "$TDD" 'zensu-log.sh" --tdd-complete --plan {plan_file}`' \
  && check "D9b the standalone completion spelling carries --plan too" PASS \
  || check "D9b standalone --plan spelling" FAIL
# D9/D9b are whole-file `grep -qF` presence pins, and `--tdd-complete` is spelled on
# several lines of this skill — the mandatory command protocol AND Phase 6 step 10.1
# both carry both variants. So EITHER site could lose `--plan` while both checks stay
# green, and step 10.1 is the one the model actually executes at completion time; a
# regression there routes every chain through the weaker derived channel silently.
# Assert the PROPERTY instead of a count: no invocation anywhere may omit the flag.
# A count would be its own trap — the literal legitimately appears more than twice.
if grep -oE 'zensu-log\.sh" --tdd-complete[^`]*' "$TDD" | grep -qv -- '--plan {plan_file}'; then
  check "D9c every --tdd-complete invocation in the skill carries --plan" FAIL
else
  # An empty haystack would satisfy the absence above for the wrong reason, so the
  # anchor's own presence is established first — the vacuity this repo has hit before.
  if [ "$(grep -cE 'zensu-log\.sh" --tdd-complete' "$TDD")" -ge 2 ]; then
    check "D9c every --tdd-complete invocation in the skill carries --plan" PASS
  else
    check "D9c the --tdd-complete anchor this check greps still exists" FAIL
  fi
fi
has "$TDD" 'Standalone chains keep the unqualified commands' \
  && check "D10 standalone TDD completion protocol remains unchanged" PASS \
  || check "D10 standalone completion unchanged" FAIL
has "$TDD" '--chain-id "$CHAIN_ID" --outcome no-changes' \
  && has "$TDD" "never let the helper's normal \`pass\` default mislabel that receipt" \
  && check "D11 bound zero-change path records no-changes explicitly" PASS \
  || check "D11 exact bound zero-change outcome" FAIL

# D12 the marker-strip rule has exactly ONE authoritative statement. It used to be
# a hand-copied pair — the durable-begin site restated the action while pointing at
# Phase 0.D only for the CONSEQUENCE, so a model reaching the earlier site had been
# told what to do and had no reason to read on. The earlier copy dropped the
# load-bearing half ("Strip the comment, never the whole line"), which is what keeps
# an unanchored matcher from eating real requirement text out of the plan the user
# is then asked to approve.
D12_RESTATE="$(grep -c 'Strip any pre-existing' "$AUTO" || true)"
D12_RULE="$(grep -c 'Strip the comment, never the whole line' "$AUTO" || true)"
if [ "$D12_RESTATE" -eq 0 ] && [ "$D12_RULE" -eq 1 ]; then
  check "D12 the strip rule is stated once, with its never-the-whole-line bound" PASS
else
  check "D12 strip rule copies (restatements=$D12_RESTATE authoritative=$D12_RULE, want 0/1)" FAIL
fi

# D13 the strip targets the bytes the GATE reads. hooks/plan-approved-delegate.sh
# counts markers in `resolved.plan` — the ExitPlanMode plan CONTENT — while the
# rule used to name the incoming feature description. Those are different
# documents: Phase 0.C turns the description into the spec and the acceptance
# criteria, so a marker carried across while writing them survives a strip of the
# description and the gate still counts two.
if has "$AUTO" 'COMMENT from the plan CONTENT you are about to pass to' \
  && has "$AUTO" 'stripping the incoming feature description is not enough' \
  && ! has "$AUTO" 'COMMENT from the incoming'; then
  check "D13 the strip targets the plan content the gate actually reads" PASS
else
  check "D13 strip target document" FAIL
fi

# D14 the single-marker check is ordered BEFORE the durable begin. --autopilot-begin
# mints the run and takes the working tree; when the strip misses, the gate refuses
# an already-minted run and the recovery is a separate guided command. Presence is
# not enough here — the precondition has to be readable before the command it
# guards, so the line numbers are compared.
D14_PRE="$(grep -n 'Verify FIRST that the plan content you are about to present carries exactly one' "$AUTO" | head -1 | cut -d: -f1)"
D14_BEGIN="$(grep -n -- '--autopilot-begin --run "\$RUN_ID"' "$AUTO" | head -1 | cut -d: -f1)"
if [ -n "$D14_PRE" ] && [ -n "$D14_BEGIN" ] && [ "$D14_PRE" -lt "$D14_BEGIN" ]; then
  check "D14 the single-marker precondition precedes --autopilot-begin" PASS
else
  check "D14 marker precondition ordering (precondition=${D14_PRE:-absent} begin=${D14_BEGIN:-absent})" FAIL
fi

# D15 the wedge the ordering exists to prevent is named with its recovery, so a run
# that mints before the refusal is not left without an exit.
# Both needles occur at more than one site in this file (the release path names the
# command three times), so a whole-file pair would be satisfied by a sibling and
# could not see the deletion it exists to catch. Each site is sliced and graded on
# its own: the durable-begin block, where the precondition is stated, and Phase 0.D,
# where the rule it guards lives.
d15_slice() { # $1 start regex, $2 end regex (exclusive)
  awk -v s="$1" -v e="$2" 'BEGIN{on=0} $0 ~ s {on=1} on && $0 ~ e && !($0 ~ s) {exit} on {print}' "$AUTO"
}
D15_BEGIN="$(d15_slice '^Before presenting the Phase-0 plan' '^A refusal naming a nonterminal run')"
D15_CONFIRM="$(d15_slice '^\*\*0\.D — Confirm\.\*\*' '^## ')"
d15_pair() { printf '%s' "$1" | grep -qF '/zensu:autopilot-release' && printf '%s' "$1" | grep -qF 'already holds the working tree'; }
if [ -z "$D15_BEGIN" ] || [ -z "$D15_CONFIRM" ]; then
  check "D15 slices not extracted (begin=${#D15_BEGIN} confirm=${#D15_CONFIRM} chars)" FAIL
elif d15_pair "$D15_BEGIN" && d15_pair "$D15_CONFIRM"; then
  check "D15 both the durable-begin block and Phase 0.D name the minted-then-refused recovery" PASS
else
  check "D15 minted-then-refused recovery missing from a site" FAIL
fi

D16_BEGIN="$(d15_slice '^Before presenting the Phase-0 plan' '^### ')"
D16_CONFIRM="$(d15_slice '^\*\*0\.D — Confirm\.\*\*' '^#')"
if [ -z "$D16_BEGIN" ] || [ -z "$D16_CONFIRM" ]; then
  check "D16 slices not extracted (begin=${#D16_BEGIN} confirm=${#D16_CONFIRM} chars)" FAIL
elif printf '%s' "$D16_BEGIN" | grep -qF 'This must succeed before `ExitPlanMode`.' \
  && printf '%s' "$D16_CONFIRM" | grep -qF 'Immediately before `ExitPlanMode`, create the durable run' \
  && printf '%s' "$D16_CONFIRM" | grep -qF 'Keep that order: an `ExitPlanMode` approval that finds no durable run at `PLANNING`' \
  && printf '%s' "$D16_CONFIRM" | grep -qF 'falls through to the standalone plan-approval directive, which asks the four-route question' \
  && printf '%s' "$D16_CONFIRM" | grep -qF 'while no delivery route is decided, and once one is recorded or configured' \
  && printf '%s' "$D16_CONFIRM" | grep -qF 'sends this spec to `/zensu:build` or implements it directly without asking.'; then
  check "D16 the durable-begin block and Phase 0.D both put --autopilot-begin before ExitPlanMode, and Phase 0.D names the whole standalone fall-through a reversal causes" PASS
else
  check "D16 an ExitPlanMode ordering statement or part of its standalone fall-through consequence is missing" FAIL
fi

D17_RULES="$ROOT/skills/autopilot/rules/pr-open.md"
D17_WO="$ROOT/skills/autopilot/rules/work-order.md"
D17_STEP3="$(grep -n '^3\. \*\*Open the PR\*\*' "$AUTO" | head -1)"
D17_WO_OPEN="$(grep -n '^- \*\*Opening the pull request\*\*' "$D17_WO" | head -1)"
if has "$AUTO" '2. **Gates green** — commit (`rules/conventions.md`), then run the resolved `gates:` recipe;' \
  && has "$AUTO" 'tested back here, without `GATES_FAILED` (`rules/pr-open.md`).' \
  && has "$AUTO" 'after each fix re-run step 2 and this report' \
  && has "$AUTO" '3. **Open the PR** — push, then open the PR/MR' \
  && has "$AUTO" 'returns the PR/MR URL). Follow `rules/pr-open.md`:' \
  && has "$AUTO" 're-apply the body on every push to an' \
  && [ -n "$D17_STEP3" ] && ! printf '%s' "$D17_STEP3" | grep -qi 'commit' \
  && has "$D17_RULES" 'Every head SHA the run persists is the full `git rev-parse HEAD` value, never an abbreviation' \
  && has "$D17_RULES" "status --porcelain -- . ':(exclude,glob)**/.zensu/**'" \
  && has "$D17_RULES" 'line that status prints, is work the gates never tested, so nothing reaches the forge: return to' \
  && has "$ROOT/hooks/session-start-autopilot-resume.sh" 'Commit and re-run the gates when the working tree holds changes outside .zensu/ or HEAD differs from the gate evidence' \
  && has "$D17_RULES" 'Persist no new `PR_OPEN_REQUESTED`, which the state machine refuses, and never call `--open-pr`' \
  && has "$D17_RULES" '1. Before any push, find the PR/MR with `bash "$VCS" --locate-pr --provider "$PROVIDER"`, run' \
  && has "$D17_RULES" 'Act on the answer, and push only in the first and the third case:' \
  && has "$D17_RULES" '`PR_NOT_OPEN` and halt.' \
  && has "$D17_RULES" 'the lookup failed. Persist `BLOCK` with code `PR_LOOKUP_FAILED` and halt.' \
  && has "$D17_RULES" '`bash "$VCS" --diff-refs --provider "$PROVIDER" <id>`' \
  && has "$D17_RULES" 'Never send this mismatch back to step 2, which would' \
  && has "$D17_RULES" 'returns to step 2 once per open request.' \
  && has "$D17_RULES" 'These three cases never go back to step 2:' \
  && has "$D17_RULES" '- a gate event the state machine refuses with `gates already recorded for this head`;' \
  && has "$D17_RULES" 'stop-the-world blocker: persist `BLOCK` with code `PR_HEAD_GATE_MISMATCH` and halt.' \
  && [ -n "$D17_WO_OPEN" ] && ! printf '%s' "$D17_WO_OPEN" | grep -qi 'commit' \
  && has "$D17_WO" 'persist `PR_OPEN_REQUESTED` unless the run already records it'; then
  check "D17 the gates run on a committed head, step 3 only pushes and re-gates a head the gates never tested once per open request, and a requested PR/MR is taken over instead of opened twice" PASS
else
  check "D17 the commit-before-gates order, the step-3 head check, the requested-PR/MR takeover or the re-gate bound is missing from the skill, rules/pr-open.md or rules/work-order.md" FAIL
fi

D18_SEC6="$(awk '/^## 6\. A PR\/MR merged or closed under the run/{f=1} f' "$D17_RULES")"
D18_CATFILE="$(grep -nF 'cat-file -e "<head_sha>^{commit}"' "$D17_RULES" | head -1 | cut -d: -f1)"
D18_LOG="$(grep -nF 'log --oneline <head_sha>..HEAD' "$D17_RULES" | head -1 | cut -d: -f1)"
D18_LOG2="$(grep -nF 'log --oneline HEAD..<head_sha>' "$D17_RULES" | head -1 | cut -d: -f1)"
D18_SEC6_CATFILE="$(printf '%s\n' "$D18_SEC6" | grep -nF 'cat-file -e "<PR head>^{commit}"' | head -1 | cut -d: -f1)"
D18_SEC6_LOG="$(printf '%s\n' "$D18_SEC6" | grep -nF 'log --oneline <PR head>..HEAD' | head -1 | cut -d: -f1)"
D18_SEC6_RECORDED="$(printf '%s\n' "$D18_SEC6" | grep -nF 'log --oneline <recorded head>..HEAD' | head -1 | cut -d: -f1)"
D18_REMOTES="$(grep -nF 'log --oneline HEAD --not --remotes' "$D17_RULES" | head -1 | cut -d: -f1)"
if has "$AUTO" '(`rules/pr-open.md` §6): `MERGED` settles the' \
  && has "$AUTO" '  run, `CLOSED` blocks it.' \
  && has "$D17_RULES" 'below without step 3, then settle the run as section 6 says. When step 2 still finds its' \
  && has "$D17_RULES" '`head_sha` apart from `git rev-parse HEAD`, the run can record no PR/MR, so no settle can end' \
  && has "$D17_RULES" 'it: persist `BLOCK` with code `PR_NOT_OPEN` instead of `PR_HEAD_GATE_MISMATCH`, report what' \
  && has "$D17_RULES" '`git -C "$REPO" cat-file -e "<head_sha>^{commit}"`. When it succeeds, `head_sha` is a local' \
  && has "$D17_RULES" '(`git -C "$REPO" log --oneline <head_sha>..HEAD`) and every commit it carries that HEAD does' \
  && has "$D17_RULES" 'not reach (`git -C "$REPO" log --oneline HEAD..<head_sha>`). When it fails, this checkout never' \
  && has "$D17_RULES" 'that commit: report that the PR/MR carries commits this checkout lacks and name `head_sha`,' \
  && has "$D17_RULES" 'with no `git log` over it, and list every local commit no remote-tracking branch reaches' \
  && has "$D17_RULES" '(`git -C "$REPO" log --oneline HEAD --not --remotes`), naming that base. The gated head is no' \
  && has "$D17_RULES" 'base here: it is HEAD itself, so a log from it lists nothing.' \
  && ! has "$D17_RULES" 'log --oneline <gated head>..HEAD' \
  && has "$D17_RULES" 'Only a cancel ends the run: this session persists `CANCEL`, with' \
  && [ -n "$D18_REMOTES" ] && [ "$D18_CATFILE" -lt "$D18_REMOTES" ] \
  && has "$D17_RULES" 'the empty payload, only once the user explicitly asks for it, because' \
  && has "$D17_RULES" '`/zensu:autopilot-release` refuses the session that owns the run; another session can run' \
  && has "$D17_RULES" 'that verb once this one has been quiet for the release window. For every other answer of' \
  && [ -n "$D18_CATFILE" ] && [ -n "$D18_LOG" ] && [ "$D18_CATFILE" -lt "$D18_LOG" ] \
  && [ -n "$D18_LOG2" ] && [ "$D18_CATFILE" -lt "$D18_LOG2" ] \
  && ! has "$D17_RULES" '`/zensu:autopilot-release` and halt.' \
  && has "$D17_RULES" 'code `PR_HEAD_GATE_MISMATCH` and halt, or for a merged PR/MR do what step 1 says.' \
  && [ -n "$D18_SEC6" ] \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'the skill resumes the run at a stage after `OPEN_PR`' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '- `MERGED`: the run' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '`CLAUDE_PLUGIN_DATA="…" bash "$LOG" --autopilot-settle --run "$RUN_ID"`. The verb asks the forge' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '`bash "$VCS" --diff-refs --provider "$PROVIDER" <n>` prints for the' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'merged PR/MR (GitLab also takes `--repo-id` with the `repo=` value of `$DETECT`), or the' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '`headSha` of `evidence.pr` when that lookup fails, and the report names which of the two it' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'used. First prove it a local commit with `git -C "$REPO" cat-file -e "<PR head>^{commit}"`.' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '(`git -C "$REPO" log --oneline <PR head>..HEAD`). When it fails, report that the PR/MR carries' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'commits this checkout lacks and name `<PR head>`, with no `git log` over it, and list the local' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'commits from a base this checkout holds instead: the `headSha` of `evidence.pr`, the run' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'recorded push, once the same `cat-file -e` proves it a local commit' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '(`git -C "$REPO" log --oneline <recorded head>..HEAD`), else every local commit no' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'remote-tracking branch reaches (`git -C "$REPO" log --oneline HEAD --not --remotes`); the report' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'names the base it used. The local commits it lists need a new PR/MR, which a new run or the user' \
  && ! printf '%s\n' "$D18_SEC6" | grep -qF -- 'Those commits need a new PR/MR' \
  && [ -n "$D18_SEC6_CATFILE" ] && [ -n "$D18_SEC6_LOG" ] && [ "$D18_SEC6_CATFILE" -lt "$D18_SEC6_LOG" ] \
  && [ -n "$D18_SEC6_RECORDED" ] && [ "$D18_SEC6_LOG" -lt "$D18_SEC6_RECORDED" ] \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- 'A settle that does not print `SETTLED <run id>` is a blocker:' \
  && printf '%s\n' "$D18_SEC6" | grep -qF -- '- `CLOSED`: persist `BLOCK` with code `PR_NOT_OPEN` and halt.' \
  && ! printf '%s\n' "$D18_SEC6" | grep -qF -- '`MERGED`: persist'; then
  check "D18 a PR/MR merged under the run settles it through --autopilot-settle before a push and on resume after OPEN_PR, a merged one whose forge head differs blocks with PR_NOT_OPEN and ends only through the owner's CANCEL on the user's word or another session's release after the release window, its local commits are listed against the forge head only after git cat-file proves it local and otherwise against a base the checkout holds, and a closed one still blocks with PR_NOT_OPEN" PASS
else
  check "D18 the merged-PR settle, its resume check or the closed-PR block is missing from the skill or rules/pr-open.md" FAIL
fi

D18B_ARM="$(tr '\n' ' ' < "$D17_RULES")"
D18B_ARM="${D18B_ARM#*When it fails, this checkout never}"
D18B_ARM="${D18B_ARM%%Only a cancel ends the run*}"
D18B_CMDS="$(printf '%s\n' "$D18B_ARM" | grep -o 'git -C "[$]REPO" log --oneline [^`]*')"
D18B_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zensu-d18b-XXXXXX")"
d18b_git() { git -c user.email=d18b@example.invalid -c user.name=d18b -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
D18B_OK=false
if [ -n "$D18B_DIR" ] && [ -n "$D18B_CMDS" ] \
  && d18b_git init -q --bare "$D18B_DIR/remote.git" \
  && d18b_git init -q "$D18B_DIR/work" \
  && d18b_git -C "$D18B_DIR/work" checkout -q -b feature \
  && d18b_git -C "$D18B_DIR/work" commit -q --allow-empty -m d18b-pushed \
  && d18b_git -C "$D18B_DIR/work" remote add origin "$D18B_DIR/remote.git" \
  && d18b_git -C "$D18B_DIR/work" push -q origin feature 2>/dev/null \
  && d18b_git -C "$D18B_DIR/work" commit -q --allow-empty -m d18b-unpushed-1 \
  && d18b_git -C "$D18B_DIR/work" commit -q --allow-empty -m d18b-unpushed-2; then
  D18B_GATED="$(git -C "$D18B_DIR/work" rev-parse HEAD)"
  D18B_OK=true
  while IFS= read -r d18b_cmd; do
    d18b_args="${d18b_cmd#git -C \"\$REPO\" log --oneline }"
    d18b_args="${d18b_args//<gated head>/$D18B_GATED}"
    case "$d18b_args" in (*'<'*|*'$'*) D18B_OK=false; break ;; esac
    set -f
    d18b_out="$(git -C "$D18B_DIR/work" log --oneline $d18b_args 2>/dev/null)"
    set +f
    if ! printf '%s\n' "$d18b_out" | grep -q ' d18b-unpushed-1$' \
      || ! printf '%s\n' "$d18b_out" | grep -q ' d18b-unpushed-2$' \
      || printf '%s\n' "$d18b_out" | grep -q ' d18b-pushed$'; then
      D18B_OK=false
      break
    fi
  done <<< "$D18B_CMDS"
fi
[ -n "$D18B_DIR" ] && rm -rf "$D18B_DIR"
if [ "$D18B_OK" = true ]; then
  check "D18b on a checkout whose HEAD is the gated head, every listing of the section 3 failure arm names both commits made after the last push and not the pushed one" PASS
else
  check "D18b a listing of the section 3 failure arm misses a commit made after the last push, names the pushed one, has a base a checkout cannot fill, or the git fixture failed" FAIL
fi

rm -f "$TDD"
echo "----"; echo "test-autopilot-durable-skill: $PASS PASS / $FAIL FAIL"; [ "$FAIL" -eq 0 ]
