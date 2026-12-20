#!/bin/bash
set -u

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
LIB="$PLUGIN_DIR/hooks/lib/zensu-autopilot-state.sh"
SETTLE_LIB="$PLUGIN_DIR/hooks/lib/zensu-autopilot-settle.sh"
LOG="$PLUGIN_DIR/hooks/lib/zensu-log.sh"
CORE="$PLUGIN_DIR/hooks/lib/session-control-core-v1.js"
BASELINE="$PLUGIN_DIR/tests/session-control/initialize-baseline.sh"

PASS=0; FAIL=0
check() {
  if [ "$2" = PASS ]; then echo "  PASS  $1"; PASS=$((PASS+1));
  else echo "  FAIL  $1"; FAIL=$((FAIL+1)); fi
}
finish() {
  printf '%s\n' "----" "test-autopilot-settle-cli: $PASS PASS / $FAIL FAIL"
  [ "$FAIL" -eq 0 ]
}

for required in "$LIB" "$SETTLE_LIB" "$LOG" "$CORE" "$BASELINE"; do
  if [ ! -r "$required" ]; then
    check "T0 required artifact missing: $required" FAIL
    finish; exit 1
  fi
done
for tool in git node; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    check "T0 $tool is required" FAIL
    finish; exit 1
  fi
done

# shellcheck disable=SC1090
source "$LIB"

TMP="$(mktemp -d -t zensu-settle-cli-XXXXXX)"; trap 'rm -rf "$TMP"' EXIT
TMP="$(cd "$TMP" && pwd -P)"
export CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR"
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_CEILING_DIRECTORIES GIT_OBJECT_DIRECTORY GIT_INDEX_FILE
unset ZENSU_VCS_REMOTE ZENSU_VCS_PROVIDER ZENSU_VCS_API_BASE GH_HOST GH_REPO
if git -C "$TMP" rev-parse --show-toplevel >/dev/null 2>&1; then
  check "T0 the fixture root must not sit inside a git work tree" FAIL
  finish; exit 1
fi
mkdir -p "$TMP/plugin-data" "$TMP/gh-bin"
ZENSU_TEST_PLUGIN_DATA="$(cd "$TMP/plugin-data" && pwd -P)"
export ZENSU_TEST_PLUGIN_DATA

cat > "$TMP/gh-bin/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_GH_LOG"
[ -z "${FAKE_GH_PWD_LOG:-}" ] || pwd -P >> "$FAKE_GH_PWD_LOG"
case "${1:-} ${2:-}" in
  "pr view")
    if [ "${FAKE_GH_FAIL:-0}" = 1 ]; then
      printf 'gh stub: could not reach the forge\n' >&2
      exit 1
    fi
    number="" repo="" previous=""
    for argument in "$@"; do
      [ "$previous" = -R ] && repo="$argument"
      number="$argument"
      previous="$argument"
    done
    if [ -n "$repo" ]; then
      if [ "${FAKE_GH_REPO_FAIL:-0}" = 1 ]; then
        printf 'gh stub: could not reach the forge for %s\n' "$repo" >&2
        exit 1
      fi
      url="${FAKE_GH_REPO_ANSWER:-https://$repo/pull/$number}"
      number="${FAKE_GH_REPO_NUMBER:-$number}"
      state="${FAKE_GH_REPO_STATE:-${FAKE_GH_STATE:-MERGED}}"
    else
      url="${FAKE_GH_URL:-https://github.com/acme/repo/pull/$number}"
      state="${FAKE_GH_STATE:-MERGED}"
    fi
    printf '{"number":%s,"url":"%s","state":"%s","headRefName":"feature","baseRefName":"main"}\n' \
      "$number" "$url" "$state"
    exit 0
    ;;
esac
printf 'gh stub: unexpected call %s\n' "$*" >&2
exit 1
STUB
chmod +x "$TMP/gh-bin/gh"
cat > "$TMP/gh-bin/glab" <<'STUB'
#!/bin/bash
printf 'glab %s\n' "$*" >> "$FAKE_GH_LOG"
case "${1:-} ${2:-}" in
  "mr view")
    number=""
    for argument in "$@"; do number="$argument"; done
    url="${FAKE_GLAB_URL:-https://gitlab.com/acme/repo/-/merge_requests/$number}"
    printf '{"iid":%s,"web_url":"%s","state":"%s","target_branch":"main","source_branch":"feature"}\n' \
      "$number" "$url" "${FAKE_GLAB_STATE:-merged}"
    exit 0
    ;;
  "api projects/"*)
    if [ "${FAKE_GLAB_PROJECT_FAIL:-0}" = 1 ]; then
      printf 'glab stub: could not reach the forge\n' >&2
      exit 1
    fi
    target="${2#projects/}"
    number="${target##*/}"
    project="$(printf '%s' "${target%%/merge_requests/*}" | sed 's|%2F|/|g')"
    url="${FAKE_GLAB_PROJECT_ANSWER:-https://gitlab.com/$project/-/merge_requests/$number}"
    printf '{"iid":%s,"web_url":"%s","state":"%s","target_branch":"main","source_branch":"feature"}\n' \
      "$number" "$url" "${FAKE_GLAB_STATE:-merged}"
    exit 0
    ;;
esac
printf 'glab stub: unexpected call %s\n' "$*" >&2
exit 1
STUB
chmod +x "$TMP/gh-bin/glab"
export PATH="$TMP/gh-bin:$PATH"
export FAKE_GH_LOG="$TMP/gh.log"
: > "$FAKE_GH_LOG"

gh_calls() { wc -l < "$FAKE_GH_LOG" | tr -d ' '; }

activate_session() {
  local project="$1" raw_session="$2"
  mkdir -p "$project" || return 1
  export CLAUDE_PROJECT_DIR="$project"
  # shellcheck disable=SC1090
  source "$BASELINE" "$raw_session" || return 1
}

run_verb() {
  local project="$1" raw_session="$2"; shift 2
  activate_session "$project" "$raw_session" || return 90
  ( cd "$project" && CLAUDE_PROJECT_DIR="$project" ZENSU_CONFIG="$TMP/missing-config.json" \
      bash "$LOG" "$@" )
}

json_ok() {
  FILE="$1" EXPR="$2" node -e '
    const value = JSON.parse(require("fs").readFileSync(process.env.FILE, "utf8"));
    process.exit(Function("value", `return Boolean(${process.env.EXPR})`)(value) ? 0 : 1);
  ' 2>/dev/null
}

digest() {
  node -e 'const fs=require("fs"),c=require("crypto");process.stdout.write(c.createHash("sha256").update(fs.readFileSync(process.argv[1])).digest("hex"));' "$1"
}

settle_event_id() {
  RUN_ID="$1" node -e 'process.stdout.write(`pr-merged-${require("crypto").createHash("sha256").update(process.env.RUN_ID).digest("hex")}`)'
}

make_repo() {
  local dir="$1" remote="$2"
  mkdir -p "$dir" \
    && git -C "$dir" init -q \
    && git -C "$dir" -c user.email=settle@example.invalid -c user.name=settle \
      commit -q --allow-empty -m init \
    && git -C "$dir" remote add origin "$remote"
}

session_key() { node "$CORE" session-key "$1"; }

HEAD_SHA=0123456789abcdef0123456789abcdef01234567
PLAN_SHA="$(printf 'settle plan' | node -e 'let s="";process.stdin.on("data",c=>s+=c).on("end",()=>process.stdout.write(require("crypto").createHash("sha256").update(s).digest("hex")))')"
RUN=settle_run
OWNER_RAW=settle_owner
OWNER_KEY="$(session_key "$OWNER_RAW")"
T11_OWNER_RAW=settle_owner_t11
T11_OWNER_KEY="$(session_key "$T11_OWNER_RAW")"
T12_OWNER_RAW=settle_owner_t12
T12_OWNER_KEY="$(session_key "$T12_OWNER_RAW")"
TEMPLATE="$TMP/template"
TEMPLATES="$TMP/templates"
mkdir -p "$TEMPLATES"

template_run_to_pr() {
  local project="$1" pr_url="$2" nopr_copy="${3:-}" key="${4:-$OWNER_KEY}"
  autopilot_begin_run "$RUN" "$key" "$project" >/dev/null || return 1
  autopilot_apply_event "$RUN" settle.plan PLAN_APPROVED "{\"approvedPlanSha256\":\"$PLAN_SHA\"}" "$project" >/dev/null \
    || return 1
  if [ -n "$nopr_copy" ]; then
    cp "$project/.zensu/state/autopilot-run-$RUN.json" "$nopr_copy" || return 1
  fi
  autopilot_apply_event "$RUN" settle.tdd1 TDD_STARTED \
    "{\"attempt\":1,\"chainId\":\"settle-chain-1\",\"sessionId\":\"$key\"}" "$project" >/dev/null || return 1
  autopilot_apply_event "$RUN" settle.done1 TDD_CHAIN_DONE \
    "{\"attempt\":1,\"chainId\":\"settle-chain-1\",\"sessionId\":\"$key\",\"outcome\":\"pass\"}" "$project" >/dev/null \
    || return 1
  autopilot_apply_event "$RUN" settle.gates GATES_PASSED "{\"headSha\":\"$HEAD_SHA\"}" "$project" >/dev/null || return 1
  autopilot_apply_event "$RUN" settle.converge CONVERGENCE_PASSED '{}' "$project" >/dev/null || return 1
  autopilot_apply_event "$RUN" settle.prreq PR_OPEN_REQUESTED "{\"operationKey\":\"pr:$RUN\"}" "$project" >/dev/null \
    || return 1
  autopilot_apply_event "$RUN" settle.propen PR_OPENED \
    "{\"operationKey\":\"pr:$RUN\",\"pr\":{\"number\":712,\"url\":\"$pr_url\",\"headSha\":\"$HEAD_SHA\"}}" "$project" >/dev/null
}

build_templates() {
  local key="$OWNER_KEY" review_key source snapshot payload_digest marker state_dir
  unset ZENSU_PROJECT_ROOT ZENSU_SESSION_KEY ZENSU_SESSION_CONTEXT
  make_repo "$TEMPLATE" https://github.com/acme/repo.git || return 1
  TEMPLATE="$(cd "$TEMPLATE" && pwd -P)"
  export CLAUDE_PROJECT_DIR="$TEMPLATE"
  state_dir="$TEMPLATE/.zensu/state"
  ap() { autopilot_apply_event "$RUN" "$1" "$2" "$3" "$TEMPLATE" >/dev/null; }
  template_run_to_pr "$TEMPLATE" https://github.com/acme/repo/pull/712 "$TEMPLATES/nopr.json" || return 1
  cp "$state_dir/autopilot-run-$RUN.json" "$TEMPLATES/review.json" || return 1
  review_key="$(autopilot_team_review_operation_key "$RUN" "$HEAD_SHA")" || return 1
  ap settle.review TEAM_REVIEW_REQUESTED "{\"operationKey\":\"$review_key\",\"provider\":\"github\"}" || return 1
  source="$TMP/review-payload.json"
  printf '{"comments":[{"path":"src/a.sh","line":3,"side":"RIGHT","body":"finding"}],"body":"review","event":"COMMENT","commit_id":"%s"}\n' \
    "$HEAD_SHA" > "$source"
  snapshot="$(autopilot_store_team_review_payload "$RUN" "$review_key" "$HEAD_SHA" "$source" github "$TEMPLATE" 2>/dev/null)" \
    || return 1
  payload_digest="$(_autopilot_team_review_payload_inspect "$snapshot" "$HEAD_SHA" true canonical 2>/dev/null)" \
    || return 1
  marker="$(OPERATION_KEY="$review_key" HEAD_SHA="$HEAD_SHA" PAYLOAD_DIGEST="$payload_digest" node -e '
    const op = require("crypto").createHash("sha256").update(process.env.OPERATION_KEY).digest("hex");
    process.stdout.write(`<!-- zensu-review:v1:${op}:${process.env.PAYLOAD_DIGEST}:${process.env.HEAD_SHA}:1:part=1/1 -->`);
  ')" || return 1
  ap settle.published TEAM_REVIEW_PUBLISHED \
    "{\"operationKey\":\"$review_key\",\"marker\":\"$marker\",\"headSha\":\"$HEAD_SHA\",\"provider\":\"github\"}" || return 1
  ap settle.fix FIX_REQUIRED "{\"headSha\":\"$HEAD_SHA\",\"unresolvedCount\":1}" || return 1
  ap settle.tdd2 TDD_STARTED "{\"attempt\":2,\"chainId\":\"settle-chain-2\",\"sessionId\":\"$key\"}" || return 1
  cp "$state_dir/autopilot-run-$RUN.json" "$TEMPLATES/fixing.json"
}

build_gitlab_template() {
  local project="$TMP/template-gitlab"
  unset ZENSU_PROJECT_ROOT ZENSU_SESSION_KEY ZENSU_SESSION_CONTEXT
  make_repo "$project" https://gitlab.com/acme/repo.git || return 1
  project="$(cd "$project" && pwd -P)"
  export CLAUDE_PROJECT_DIR="$project"
  template_run_to_pr "$project" https://gitlab.com/acme/repo/-/merge_requests/712 || return 1
  cp "$project/.zensu/state/autopilot-run-$RUN.json" "$TEMPLATES/review-gitlab.json"
}

build_owned_template() {
  local name="$1" remote="$2" pr_url="$3" owner_key="$4" project="$TMP/template-$1"
  unset ZENSU_PROJECT_ROOT ZENSU_SESSION_KEY ZENSU_SESSION_CONTEXT
  make_repo "$project" "$remote" || return 1
  project="$(cd "$project" && pwd -P)"
  export CLAUDE_PROJECT_DIR="$project"
  template_run_to_pr "$project" "$pr_url" "" "$owner_key" || return 1
  cp "$project/.zensu/state/autopilot-run-$RUN.json" "$TEMPLATES/$name.json"
}

stamp_run() {
  local kind="$1" project="$2"
  mkdir -p "$project/.zensu/state" && chmod 700 "$project/.zensu" "$project/.zensu/state" || return 1
  TEMPLATE_FILE="$TEMPLATES/$kind.json" PROJECT="$project" RUN_ID="$RUN" node -e '
    const fs = require("fs");
    const path = require("path");
    const state = JSON.parse(fs.readFileSync(process.env.TEMPLATE_FILE, "utf8"));
    const root = fs.realpathSync.native(process.env.PROJECT);
    state.projectRoot = root;
    if (Object.prototype.hasOwnProperty.call(state, "workspaceRoot")) state.workspaceRoot = root;
    fs.writeFileSync(path.join(root, ".zensu", "state", `autopilot-run-${process.env.RUN_ID}.json`),
      `${JSON.stringify(state, null, 2)}\n`, { mode: 0o600 });
  '
}

owner_pointer_name() {
  OWNER="$1" node -e 'process.stdout.write(`autopilot-active-${require("crypto").createHash("sha256").update(process.env.OWNER).digest("hex")}.json`)'
}

plant_pointer() {
  local project="$1" owner_key="$2" content="${3:-}" name
  name="$(owner_pointer_name "$owner_key")" || return 1
  [ -n "$content" ] || content="{\"schemaVersion\":1,\"runId\":\"$RUN\"}"
  rm -f "$project/.zensu/state/$name" || return 1
  printf '%s\n' "$content" > "$project/.zensu/state/$name" && chmod 600 "$project/.zensu/state/$name"
}

remove_pointer() {
  local project="$1" owner_key="$2" name
  name="$(owner_pointer_name "$owner_key")" || return 1
  rm -f "$project/.zensu/state/$name"
}

plant_legacy_pointer() {
  local project="$1" content="$2" file="$1/.zensu/state/autopilot-active.json"
  rm -f "$file" || return 1
  printf '%s\n' "$content" > "$file" && chmod 600 "$file"
}

new_project() {
  local dir="$1" remote="${2:-https://github.com/acme/repo.git}"
  make_repo "$dir" "$remote" || return 1
  cd "$dir" && pwd -P
}

if ! { ( build_templates ) && ( build_gitlab_template ) \
  && ( build_owned_template review-t11 https://github.com/acme/repo.git https://github.com/acme/repo/pull/712 "$T11_OWNER_KEY" ) \
  && ( build_owned_template review-unchecked https://bitbucket.org/acme/repo.git https://bitbucket.org/acme/repo/pull-requests/712 "$T12_OWNER_KEY" ) \
  && ( build_owned_template review-ghe https://ghe.example.com/acme/repo.git https://ghe.example.com/acme/repo/pull/712 "$OWNER_KEY" ) \
  && ( build_owned_template review-deep https://github.com/acme/team/repo.git https://github.com/acme/team/repo/pull/712 "$OWNER_KEY" ); } \
  >/dev/null 2>"$TMP/template.err"; then
  check "T0 the template runs could not be built through the state library ($(tail -n 3 "$TMP/template.err" | tr '\n' ' '))" FAIL
  finish; exit 1
fi
for kind in nopr review fixing review-gitlab review-t11 review-unchecked review-ghe review-deep; do
  if [ ! -s "$TEMPLATES/$kind.json" ]; then
    check "T0 template $kind is missing" FAIL
    finish; exit 1
  fi
done
if json_ok "$TEMPLATES/nopr.json" "value.stage === 'AWAIT_TDD' && value.evidence.pr === null" \
  && json_ok "$TEMPLATES/review.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712" \
  && json_ok "$TEMPLATES/fixing.json" "value.stage === 'TDD_RUNNING' && value.evidence.pr.number === 712 && value.tdd.sessionId === '$OWNER_KEY'" \
  && json_ok "$TEMPLATES/review-gitlab.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712 && value.evidence.pr.url === 'https://gitlab.com/acme/repo/-/merge_requests/712'" \
  && json_ok "$TEMPLATES/review-t11.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712 && value.ownerSessionId === '$T11_OWNER_KEY'" \
  && json_ok "$TEMPLATES/review-unchecked.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712 && value.evidence.pr.url === 'https://bitbucket.org/acme/repo/pull-requests/712' && value.ownerSessionId === '$T12_OWNER_KEY'" \
  && json_ok "$TEMPLATES/review-ghe.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712 && value.evidence.pr.url === 'https://ghe.example.com/acme/repo/pull/712'" \
  && json_ok "$TEMPLATES/review-deep.json" "value.stage === 'TEAM_REVIEW' && value.evidence.pr.number === 712 && value.evidence.pr.url === 'https://github.com/acme/team/repo/pull/712'"; then
  check "T0 the template runs reach AWAIT_TDD without a pull request, TEAM_REVIEW on GitHub, on a GitHub Enterprise host, at a deep GitHub path, on GitLab and at an address no forge check reads, and TDD_RUNNING through the state library" PASS
else
  check "T0 template run stages" FAIL
  finish; exit 1
fi
RUN_EVENT="$(settle_event_id "$RUN")"
RUN_FILE_NAME="autopilot-run-$RUN.json"

P1="$(new_project "$TMP/merged")" && stamp_run review "$P1" \
  || { check "T1 fixture could not be stamped" FAIL; finish; exit 1; }
RUN1_FILE="$P1/.zensu/state/$RUN_FILE_NAME"
T1_OUT="$(FAKE_GH_STATE=MERGED run_verb "$P1" settle_actor_t1 --autopilot-settle 2>"$TMP/t1.err")"
T1_RC=$?
if [ "$T1_RC" -eq 0 ] \
  && printf '%s\n' "$T1_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && json_ok "$RUN1_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT' && value.events[value.events.length - 1].eventType === 'CANCEL' && Object.keys(value.events[value.events.length - 1].payload).length === 0 && value.events[value.events.length - 1].fromStage === 'TEAM_REVIEW'" \
  && grep -q 'pr view' "$FAKE_GH_LOG"; then
  check "T1 a run whose pull request the forge reports merged is CANCELLED under the pr-merged- event id" PASS
else
  check "T1 merged settle (rc=$T1_RC out=$T1_OUT err=$(cat "$TMP/t1.err"))" FAIL
fi

BEFORE_T1B="$(digest "$RUN1_FILE")"
T1B_OUT="$(run_verb "$P1" settle_actor_t1 --autopilot-settle --run "$RUN" 2>/dev/null)"
T1B_RC=$?
T1C_OUT="$(run_verb "$P1" settle_actor_t1 --autopilot-settle 2>/dev/null)"
T1C_RC=$?
if [ "$T1B_RC" -eq 0 ] && [ "$T1C_RC" -eq 0 ] \
  && printf '%s\n' "$T1B_OUT" | grep -qF "SETTLED $RUN — already settled" \
  && printf '%s\n' "$T1C_OUT" | grep -qF 'NOTHING TO SETTLE' \
  && [ "$(digest "$RUN1_FILE")" = "$BEFORE_T1B" ]; then
  check "T1b a repeat reports the earlier settle and writes nothing" PASS
else
  check "T1b repeat settle (rc=$T1B_RC/$T1C_RC out=$T1B_OUT / $T1C_OUT)" FAIL
fi

P2="$(new_project "$TMP/unmerged")" && stamp_run review "$P2" \
  || { check "T2 fixture could not be stamped" FAIL; finish; exit 1; }
RUN2_FILE="$P2/.zensu/state/$RUN_FILE_NAME"
BEFORE_T2="$(digest "$RUN2_FILE")"
T2_OPEN="$(FAKE_GH_STATE=OPEN run_verb "$P2" settle_actor_t2 --autopilot-settle 2>/dev/null)"
T2_OPEN_RC=$?
T2_CLOSED="$(FAKE_GH_STATE=CLOSED run_verb "$P2" settle_actor_t2 --autopilot-settle --run "$RUN" 2>/dev/null)"
T2_CLOSED_RC=$?
T2_FAIL="$(FAKE_GH_FAIL=1 run_verb "$P2" settle_actor_t2 --autopilot-settle 2>/dev/null)"
T2_FAIL_RC=$?
CALLS_T2_OTHER="$(gh_calls)"
T2_OTHER="$(FAKE_GH_URL=https://github.com/acme/fork/pull/712 run_verb "$P2" settle_actor_t2 --autopilot-settle 2>/dev/null)"
T2_OTHER_RC=$?
T2_OTHER_CALLS="$(tail -n "+$((CALLS_T2_OTHER + 1))" "$FAKE_GH_LOG")"
T2_OTHER_EXPECTED_CALLS="pr view --json number,url,state,headRefName,baseRefName -- 712
pr view -R github.com/acme/repo --json number,url,state,headRefName,baseRefName -- 712"
T2_OTHER_LINE="NOT SETTLED $RUN — the forge answers for https://github.com/acme/fork/pull/712 as pull request #712 of this working tree, not for the run's https://github.com/acme/repo/pull/712; settle it from a checkout of that repository."
if [ "$T2_OPEN_RC" -eq 1 ] && [ "$T2_CLOSED_RC" -eq 1 ] && [ "$T2_FAIL_RC" -eq 8 ] && [ "$T2_OTHER_RC" -eq 8 ] \
  && printf '%s\n' "$T2_OPEN" | grep -qF "NOT SETTLED $RUN — pull request #712 is still open" \
  && printf '%s\n' "$T2_CLOSED" | grep -qF 'was closed without a merge; /zensu:autopilot-release cancels the run' \
  && printf '%s\n' "$T2_FAIL" | grep -qF 'the forge could not be asked about pull request #712' \
  && [ "$T2_OTHER" = "$T2_OTHER_LINE" ] \
  && [ "$T2_OTHER_CALLS" = "$T2_OTHER_EXPECTED_CALLS" ] \
  && [ "$(digest "$RUN2_FILE")" = "$BEFORE_T2" ]; then
  check "T2 an open or closed pull request, a failed lookup and a foreign answer leave the record byte-identical, and the foreign answer is asked about the run's own repository once before it is refused" PASS
else
  check "T2 unmerged outcomes (rc=$T2_OPEN_RC/$T2_CLOSED_RC/$T2_FAIL_RC/$T2_OTHER_RC other=$T2_OTHER calls=$T2_OTHER_CALLS)" FAIL
fi

P2B="$(new_project "$TMP/no-pr")" && stamp_run nopr "$P2B" \
  || { check "T2b fixture could not be stamped" FAIL; finish; exit 1; }
RUN2B_FILE="$P2B/.zensu/state/$RUN_FILE_NAME"
BEFORE_T2B="$(digest "$RUN2B_FILE")"
CALLS_T2B="$(gh_calls)"
T2B_OUT="$(run_verb "$P2B" settle_actor_t2b --autopilot-settle 2>/dev/null)"
T2B_RC=$?
if [ "$T2B_RC" -eq 1 ] \
  && printf '%s\n' "$T2B_OUT" | grep -qF "NOT SETTLED $RUN — it records no pull request yet" \
  && [ "$(digest "$RUN2B_FILE")" = "$BEFORE_T2B" ] && [ "$(gh_calls)" = "$CALLS_T2B" ]; then
  check "T2b a run without a pull request is reported and left as it is, with no forge call" PASS
else
  check "T2b run without a pull request (rc=$T2B_RC out=$T2B_OUT)" FAIL
fi

MAIN="$(new_project "$TMP/main")" && stamp_run review "$MAIN" \
  || { check "T3 fixture could not be stamped" FAIL; finish; exit 1; }
git -C "$MAIN" worktree add -q "$TMP/sibling" -b sibling >/dev/null 2>&1 \
  || { check "T3 fixture sibling worktree could not be created" FAIL; finish; exit 1; }
SIBLING="$(cd "$TMP/sibling" && pwd -P)"
RUN3_FILE="$MAIN/.zensu/state/$RUN_FILE_NAME"
OTHER="$(new_project "$TMP/other" https://github.com/acme/other.git)" && stamp_run review "$OTHER" \
  || { check "T3 fixture in the other repository could not be stamped" FAIL; finish; exit 1; }
RUN3O_FILE="$OTHER/.zensu/state/$RUN_FILE_NAME"
BEFORE_T3O="$(digest "$RUN3O_FILE")"
BEFORE_T3="$(digest "$RUN3_FILE")"
ln -s "$MAIN" "$TMP/main-link"
: > "$TMP/plain-file"
CALLS_T3="$(gh_calls)"
run_verb "$SIBLING" settle_actor_t3 --autopilot-settle --root "$OTHER" >/dev/null 2>"$TMP/t3-other.err"
T3_OTHER_RC=$?
run_verb "$SIBLING" settle_actor_t3 --autopilot-settle --root "$TMP/main-link" >/dev/null 2>"$TMP/t3-link.err"
T3_LINK_RC=$?
run_verb "$SIBLING" settle_actor_t3 --autopilot-settle --root "$TMP/plain-file" >/dev/null 2>"$TMP/t3-file.err"
T3_FILE_RC=$?
if [ "$T3_OTHER_RC" -eq 6 ] && [ "$T3_LINK_RC" -eq 6 ] && [ "$T3_FILE_RC" -eq 6 ] \
  && grep -qF 'is not a worktree of the repository this session works in' "$TMP/t3-other.err" \
  && grep -qF 'symbolic link' "$TMP/t3-link.err" \
  && grep -qF 'is not a directory' "$TMP/t3-file.err" \
  && [ "$(gh_calls)" = "$CALLS_T3" ] \
  && [ "$(digest "$RUN3O_FILE")" = "$BEFORE_T3O" ] && [ "$(digest "$RUN3_FILE")" = "$BEFORE_T3" ]; then
  check "T3 another repository, a symbolic link and a plain file are refused before any forge call" PASS
else
  check "T3 refused roots (rc=$T3_OTHER_RC/$T3_LINK_RC/$T3_FILE_RC)" FAIL
fi

T3_OUT="$(run_verb "$SIBLING" settle_actor_t3 --autopilot-settle --root "$MAIN/" 2>"$TMP/t3.err")"
T3_RC=$?
if [ "$T3_RC" -eq 0 ] \
  && printf '%s\n' "$T3_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && json_ok "$RUN3_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'" \
  && [ ! -e "$SIBLING/.zensu/state/$RUN_FILE_NAME" ]; then
  check "T3b a session in a sibling worktree settles the run of the other folder in place" PASS
else
  check "T3b cross-root settle (rc=$T3_RC out=$T3_OUT err=$(cat "$TMP/t3.err"))" FAIL
fi

P3U="$(new_project "$TMP/unsafe")" && stamp_run review "$P3U" \
  || { check "T3c fixture could not be stamped" FAIL; finish; exit 1; }
RUN3U_FILE="$P3U/.zensu/state/$RUN_FILE_NAME"
rm -f "$P3U/.zensu/state/autopilot"
mkdir "$P3U/.zensu/state/autopilot"
BEFORE_T3U="$(digest "$RUN3U_FILE")"
CALLS_T3U="$(gh_calls)"
run_verb "$P3U" settle_actor_t3u --autopilot-settle >/dev/null 2>"$TMP/t3u.err"
T3U_RC=$?
if [ "$T3U_RC" -eq 2 ] && [ "$(gh_calls)" = "$CALLS_T3U" ] && [ "$(digest "$RUN3U_FILE")" = "$BEFORE_T3U" ] \
  && grep -qF "the Autopilot run state in $P3U could not be read safely (exit " "$TMP/t3u.err" \
  && grep -qF '); /zensu:doctor names the cause' "$TMP/t3u.err" \
  && ! grep -qF 'run from a session in that folder' "$TMP/t3u.err"; then
  check "T3c unsafe run storage is refused before any forge call and names /zensu:doctor for the session's own root" PASS
else
  check "T3c unsafe storage (rc=$T3U_RC err=$(cat "$TMP/t3u.err"))" FAIL
fi

git -C "$P3U" worktree add -q "$TMP/unsafe-sibling" -b unsafe-sibling >/dev/null 2>&1 \
  || { check "T3d fixture sibling worktree could not be created" FAIL; finish; exit 1; }
S3U="$(cd "$TMP/unsafe-sibling" && pwd -P)"
CALLS_T3D="$(gh_calls)"
run_verb "$S3U" settle_actor_t3d --autopilot-settle --root "$P3U" >/dev/null 2>"$TMP/t3d.err"
T3D_RC=$?
if [ "$T3D_RC" -eq 2 ] && [ "$(gh_calls)" = "$CALLS_T3D" ] && [ "$(digest "$RUN3U_FILE")" = "$BEFORE_T3U" ] \
  && grep -qF "the Autopilot run state in $P3U could not be read safely (exit " "$TMP/t3d.err" \
  && grep -qF '); /zensu:doctor, run from a session in that folder, names the cause' "$TMP/t3d.err"; then
  check "T3d unsafe run storage of a --root folder is refused before any forge call and names /zensu:doctor as run from a session in that folder" PASS
else
  check "T3d unsafe storage under --root (rc=$T3D_RC err=$(cat "$TMP/t3d.err"))" FAIL
fi

P4="$(new_project "$TMP/fixing")" && stamp_run fixing "$P4" \
  || { check "T4 fixture could not be stamped" FAIL; finish; exit 1; }
RUN4_FILE="$P4/.zensu/state/$RUN_FILE_NAME"
OWNER4_DOC="$P4/.zensu/state/tdd-phase-$OWNER_KEY.json"
BEFORE_T4="$(digest "$RUN4_FILE")"
T4_OWN="$(run_verb "$P4" "$OWNER_RAW" --autopilot-settle 2>/dev/null)"
T4_OWN_RC=$?
T4_FRESH="$(run_verb "$P4" settle_actor_t4 --autopilot-settle 2>/dev/null)"
T4_FRESH_RC=$?
if [ -f "$OWNER4_DOC" ] && [ "$T4_OWN_RC" -eq 7 ] && [ "$T4_FRESH_RC" -eq 7 ] \
  && printf '%s\n' "$T4_OWN" | grep -qF 'still has an open build chain in this session' \
  && printf '%s\n' "$T4_FRESH" | grep -qF 'whose session looks active' \
  && [ "$(digest "$RUN4_FILE")" = "$BEFORE_T4" ]; then
  check "T4 a run with an open build chain is refused for its own session and while that session looks active" PASS
else
  check "T4 open chain refusals (rc=$T4_OWN_RC/$T4_FRESH_RC out=$T4_OWN / $T4_FRESH)" FAIL
fi

touch -t 202001010000 "$OWNER4_DOC"
T4_STALE="$(run_verb "$P4" settle_actor_t4 --autopilot-settle 2>/dev/null)"
T4_STALE_RC=$?
if [ "$T4_STALE_RC" -eq 0 ] \
  && printf '%s\n' "$T4_STALE" | grep -qF "SETTLED $RUN" \
  && json_ok "$RUN4_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].fromStage === 'TDD_RUNNING'"; then
  check "T4b a run whose chain session has been quiet past the release window settles" PASS
else
  check "T4b quiet chain settle (rc=$T4_STALE_RC out=$T4_STALE)" FAIL
fi

P5="$(new_project "$TMP/reserved")" && stamp_run nopr "$P5" \
  || { check "T5 fixture could not be stamped" FAIL; finish; exit 1; }
RUN5_FILE="$P5/.zensu/state/$RUN_FILE_NAME"
BEFORE_T5="$(digest "$RUN5_FILE")"
run_verb "$P5" settle_actor_t5 --autopilot-event --run "$RUN" --event CANCEL \
  --event-id "$RUN_EVENT" --payload '{}' >/dev/null 2>"$TMP/t5.err"
T5_CLI_RC=$?
autopilot_apply_event "$RUN" pr-merged-forged CANCEL '{}' "$P5" >/dev/null 2>&1
T5_LIB_RC=$?
if [ "$T5_CLI_RC" -eq 2 ] && [ "$T5_LIB_RC" -eq 3 ] \
  && grep -qF "the 'pr-merged-' event-id namespace is reserved for --autopilot-settle" "$TMP/t5.err" \
  && [ "$(digest "$RUN5_FILE")" = "$BEFORE_T5" ]; then
  check "T5 --autopilot-event and the library writer refuse a pr-merged- event id" PASS
else
  check "T5 reserved namespace (rc=$T5_CLI_RC/$T5_LIB_RC)" FAIL
fi

T6_OK=true
run_verb "$P5" settle_actor_t5 --autopilot-settle --run >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
run_verb "$P5" settle_actor_t5 --autopilot-settle --run a_run --run b_run >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
run_verb "$P5" settle_actor_t5 --autopilot-settle --root "$P5" --root "$P5" >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
run_verb "$P5" settle_actor_t5 --autopilot-settle --bogus >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
run_verb "$P5" settle_actor_t5 --autopilot-settle --root relative/folder >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
run_verb "$P5" settle_actor_t5 --autopilot-settle --run 'bad id' >/dev/null 2>&1; [ "$?" -eq 2 ] || T6_OK=false
[ "$(digest "$RUN5_FILE")" = "$BEFORE_T5" ] || T6_OK=false
if [ "$T6_OK" = true ]; then
  check "T6 malformed arguments exit 2 without a write" PASS
else
  check "T6 argument parsing" FAIL
fi

T6B_OUT="$(run_verb "$P5" settle_actor_t5 --autopilot-settle --run settle_missing_run 2>/dev/null)"
T6B_RC=$?
P6="$(new_project "$TMP/empty")" || { check "T6b empty project could not be created" FAIL; finish; exit 1; }
T6C_OUT="$(run_verb "$P6" settle_actor_t6 --autopilot-settle 2>/dev/null)"
T6C_RC=$?
if [ "$T6B_RC" -eq 3 ] && printf '%s\n' "$T6B_OUT" | grep -qF 'holds no Autopilot run of that id' \
  && [ "$T6C_RC" -eq 0 ] && printf '%s\n' "$T6C_OUT" | grep -qF 'NOTHING TO SETTLE'; then
  check "T6b an unknown run exits 3 and a project without runs has nothing to settle" PASS
else
  check "T6b unknown run and empty project (rc=$T6B_RC/$T6C_RC out=$T6B_OUT / $T6C_OUT)" FAIL
fi

set_workspace() {
  FILE="$1" WORKSPACE="$2" node -e '
    const fs = require("fs");
    const state = JSON.parse(fs.readFileSync(process.env.FILE, "utf8"));
    state.workspaceRoot = process.env.WORKSPACE;
    fs.writeFileSync(process.env.FILE, `${JSON.stringify(state, null, 2)}\n`);
  '
}

P8="$(new_project "$TMP/gone")" && stamp_run review "$P8" \
  && set_workspace "$P8/.zensu/state/$RUN_FILE_NAME" "$P8/removed-tree" \
  || { check "T8 fixture could not be stamped" FAIL; finish; exit 1; }
RUN8_FILE="$P8/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8="$(digest "$RUN8_FILE")"
: > "$TMP/gh-pwd.log"
T8_FAIL="$(FAKE_GH_FAIL=1 FAKE_GH_PWD_LOG="$TMP/gh-pwd.log" run_verb "$P8" settle_actor_t8 --autopilot-settle 2>/dev/null)"
T8_FAIL_RC=$?
T8_FAIL_PWD="$(tail -n 1 "$TMP/gh-pwd.log")"
T8_AFTER_FAIL="$(digest "$RUN8_FILE")"
T8_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_PWD_LOG="$TMP/gh-pwd.log" run_verb "$P8" settle_actor_t8 --autopilot-settle 2>"$TMP/t8.err")"
T8_RC=$?
if [ "$T8_FAIL_RC" -eq 8 ] && [ "$T8_FAIL_PWD" = "$P8" ] && [ "$T8_AFTER_FAIL" = "$BEFORE_T8" ] \
  && printf '%s\n' "$T8_FAIL" | grep -qF "from $P8, because the run's own working tree is gone" \
  && [ "$T8_RC" -eq 0 ] && [ "$(tail -n 1 "$TMP/gh-pwd.log")" = "$P8" ] \
  && printf '%s\n' "$T8_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && json_ok "$RUN8_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'"; then
  check "T8 a run whose own working tree is gone is asked about from the settle root, says so when the lookup fails, and settles when the forge names its pull request merged" PASS
else
  check "T8 gone working tree (rc=$T8_FAIL_RC/$T8_RC pwd=$T8_FAIL_PWD out=$T8_FAIL / $T8_OUT err=$(cat "$TMP/t8.err"))" FAIL
fi

P8B="$(new_project "$TMP/unrendered")" && stamp_run review "$P8B" \
  || { check "T8b fixture could not be stamped" FAIL; finish; exit 1; }
T8B_SEPARATOR="$(printf '\342\200\250')"
T8B_TREE="$P8B/tree${T8B_SEPARATOR}SETTLED forged\`run"
mkdir -p "$T8B_TREE" && set_workspace "$P8B/.zensu/state/$RUN_FILE_NAME" "$T8B_TREE" \
  || { check "T8b fixture tree could not be planted" FAIL; finish; exit 1; }
RUN8B_FILE="$P8B/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8B="$(digest "$RUN8B_FILE")"
T8B_OUT="$(FAKE_GH_FAIL=1 run_verb "$P8B" settle_actor_t8b --autopilot-settle 2>/dev/null)"
T8B_RC=$?
if [ "$T8B_RC" -eq 8 ] \
  && printf '%s\n' "$T8B_OUT" | grep -qF 'from its recorded working tree, whose path carries a character this line does not echo' \
  && ! printf '%s' "$T8B_OUT" | LC_ALL=C grep -qF "$T8B_SEPARATOR" \
  && ! printf '%s' "$T8B_OUT" | grep -qF '`' \
  && ! printf '%s' "$T8B_OUT" | grep -qF 'forged' \
  && [ "$(digest "$RUN8B_FILE")" = "$BEFORE_T8B" ]; then
  check "T8b a recorded working tree whose path carries a line separator or a backtick is never echoed into the outcome line" PASS
else
  check "T8b unrendered working tree (rc=$T8B_RC out=$T8B_OUT)" FAIL
fi

CALLS_T8C="$(gh_calls)"
T8C_OK=true
for t8c_root in "$MAIN/." "$TMP/main-link/." "$SIBLING/../main"; do
  run_verb "$SIBLING" settle_actor_t8c --autopilot-settle --root "$t8c_root" >/dev/null 2>"$TMP/t8c.err"
  t8c_rc=$?
  [ "$t8c_rc" -eq 2 ] && grep -qF 'without . or .. segments' "$TMP/t8c.err" || T8C_OK=false
done
[ "$(gh_calls)" = "$CALLS_T8C" ] || T8C_OK=false
if [ "$T8C_OK" = true ]; then
  check "T8c a --root spelled with a . or .. segment is refused before any forge call, so no link hides behind one" PASS
else
  check "T8c dot segments in --root" FAIL
fi

source "$PLUGIN_DIR/tests/structure/lib-autopilot-lease.sh"
P8D="$(new_project "$TMP/leased")" && stamp_run review "$P8D" \
  || { check "T8d fixture could not be stamped" FAIL; finish; exit 1; }
RUN8D_FILE="$P8D/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8D="$(digest "$RUN8D_FILE")"
activate_session "$P8D" settle_actor_t8d || { check "T8d session could not be activated" FAIL; finish; exit 1; }
T8D_OUT="$(cd "$P8D" && FAKE_GH_STATE=MERGED CLAUDE_PROJECT_DIR="$P8D" ZENSU_CONFIG="$TMP/missing-config.json" \
  with_autopilot_lease "$P8D" bash "$LOG" --autopilot-settle 2>"$TMP/t8d.err")"
T8D_RC=$?
if [ "$T8D_RC" -eq 5 ] \
  && printf '%s\n' "$T8D_OUT" | grep -qF "NOT SETTLED $RUN — lock acquisition failed for" \
  && printf '%s\n' "$T8D_OUT" | grep -qF 'run the settle again.' \
  && [ "$(digest "$RUN8D_FILE")" = "$BEFORE_T8D" ]; then
  check "T8d a project lease another process holds leaves the run as it is and exits 5 with the lease's own cause" PASS
else
  check "T8d held lease (rc=$T8D_RC out=$T8D_OUT err=$(tail -n 3 "$TMP/t8d.err" | tr '\n' ' '))" FAIL
fi

P8E="$(new_project "$TMP/landed")" && stamp_run review "$P8E" \
  || { check "T8e fixture could not be stamped" FAIL; finish; exit 1; }
P8F="$(new_project "$TMP/unlanded")" && stamp_run review "$P8F" \
  || { check "T8e second fixture could not be stamped" FAIL; finish; exit 1; }
RUN8E_FILE="$P8E/.zensu/state/$RUN_FILE_NAME"
RUN8F_FILE="$P8F/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8F="$(digest "$RUN8F_FILE")"
T8E_KEY="$(session_key settle_actor_t8e)"
settle_with_fault() {
  local project="$1" mode="$2"
  (
    unset ZENSU_PROJECT_ROOT ZENSU_SESSION_KEY ZENSU_SESSION_CONTEXT
    export CLAUDE_PROJECT_DIR="$project"
    source "$SETTLE_LIB"
    eval "$(declare -f autopilot_settle_run | sed '1s/^autopilot_settle_run/t8e_real_settle_run/')"
    case "$mode" in
      landed)
        autopilot_settle_run() { t8e_real_settle_run "$@"; return 1; }
        ;;
      landed-double)
        autopilot_settle_run() {
          t8e_real_settle_run "$@"
          printf '[zensu-autopilot-state] chain liveness unchecked: t8h disclosure\n' >&2
          printf '[zensu-tdd-phase] t8h lease cause\n' >&2
          return 1
        }
        ;;
      unlanded-double)
        autopilot_settle_run() {
          printf '[zensu-autopilot-state] t8h worker line\n' >&2
          printf '[zensu-tdd-phase] t8h lease cause\n' >&2
          return 1
        }
        ;;
      unlanded-disclosure)
        autopilot_settle_run() {
          printf '[zensu-autopilot-state] chain liveness unchecked: t8j disclosure\n' >&2
          return 5
        }
        ;;
      *)
        autopilot_settle_run() { return 1; }
        ;;
    esac
    cd "$project" && FAKE_GH_STATE=MERGED autopilot_settle_cli "$project" "$T8E_KEY" "" ""
  )
}
T8E_OUT="$(settle_with_fault "$P8E" landed 2>"$TMP/t8e.err")"
T8E_RC=$?
T8F_OUT="$(settle_with_fault "$P8F" unlanded 2>/dev/null)"
T8F_RC=$?
if [ "$T8E_RC" -eq 0 ] \
  && printf '%s\n' "$T8E_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && grep -qF "the settle of $RUN landed, then the project lease reported a fault (exit 1)" "$TMP/t8e.err" \
  && json_ok "$RUN8E_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'" \
  && [ "$T8F_RC" -eq 5 ] \
  && printf '%s\n' "$T8F_OUT" | grep -qF "NOT SETTLED $RUN — the project lease could not be taken; run the settle again." \
  && [ "$(digest "$RUN8F_FILE")" = "$BEFORE_T8F" ]; then
  check "T8e a lease fault after the settle landed still reports SETTLED, and one before it lands exits 5 with the record unchanged" PASS
else
  check "T8e lease fault around the write (rc=$T8E_RC/$T8F_RC out=$T8E_OUT / $T8F_OUT err=$(cat "$TMP/t8e.err"))" FAIL
fi

P8H="$(new_project "$TMP/double-landed")" && stamp_run review "$P8H" \
  || { check "T8h fixture could not be stamped" FAIL; finish; exit 1; }
P8I="$(new_project "$TMP/double-unlanded")" && stamp_run review "$P8I" \
  || { check "T8h second fixture could not be stamped" FAIL; finish; exit 1; }
RUN8I_FILE="$P8I/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8I="$(digest "$RUN8I_FILE")"
T8H_OUT="$(settle_with_fault "$P8H" landed-double 2>"$TMP/t8h.err")"
T8H_RC=$?
T8I_OUT="$(settle_with_fault "$P8I" unlanded-double 2>"$TMP/t8i.err")"
T8I_RC=$?
T8H_NOTE="$(grep -F "the settle of $RUN landed, then the project lease reported a fault" "$TMP/t8h.err")"
if [ "$T8H_RC" -eq 0 ] \
  && printf '%s\n' "$T8H_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && printf '%s\n' "$T8H_NOTE" | grep -qF "reported a fault (exit 1): t8h lease cause" \
  && ! printf '%s\n' "$T8H_NOTE" | grep -qF 't8h disclosure' \
  && grep -qxF '[zensu-autopilot-state] chain liveness unchecked: t8h disclosure' "$TMP/t8h.err" \
  && [ "$T8I_RC" -eq 5 ] \
  && printf '%s\n' "$T8I_OUT" | grep -qF "NOT SETTLED $RUN — t8h lease cause; run the settle again." \
  && ! printf '%s\n' "$T8I_OUT" | grep -qF 't8h worker line' \
  && grep -qxF '[zensu-autopilot-state] t8h worker line' "$TMP/t8i.err" \
  && ! grep -qF '[zensu-tdd-phase] t8h lease cause' "$TMP/t8i.err" \
  && [ "$(digest "$RUN8I_FILE")" = "$BEFORE_T8I" ]; then
  check "T8h after a lease status 1 the lease's own cause wins over a worker line, in the landed note and in the NOT SETTLED line, and the worker's lines still reach stderr" PASS
else
  check "T8h lease cause after a double fault (rc=$T8H_RC/$T8I_RC out=$T8H_OUT / $T8I_OUT err=$(cat "$TMP/t8h.err" "$TMP/t8i.err"))" FAIL
fi

P8J="$(new_project "$TMP/disclosure-unlanded")" && stamp_run review "$P8J" \
  || { check "T8j fixture could not be stamped" FAIL; finish; exit 1; }
RUN8J_FILE="$P8J/.zensu/state/$RUN_FILE_NAME"
BEFORE_T8J="$(digest "$RUN8J_FILE")"
T8J_OUT="$(settle_with_fault "$P8J" unlanded-disclosure 2>"$TMP/t8j.err")"
T8J_RC=$?
if [ "$T8J_RC" -eq 5 ] \
  && printf '%s\n' "$T8J_OUT" | grep -qF "NOT SETTLED $RUN — the run record could not be updated (exit 5)." \
  && ! printf '%s\n' "$T8J_OUT" | grep -qF 't8j disclosure' \
  && grep -qxF '[zensu-autopilot-state] chain liveness unchecked: t8j disclosure' "$TMP/t8j.err" \
  && [ "$(digest "$RUN8J_FILE")" = "$BEFORE_T8J" ]; then
  check "T8j a liveness disclosure is never the stated cause of a failed write: the line names the record update and the disclosure stays on stderr" PASS
else
  check "T8j disclosure before a failed write (rc=$T8J_RC out=$T8J_OUT err=$(cat "$TMP/t8j.err"))" FAIL
fi

T8G_REAL_CYGPATH="$(command -v cygpath 2>/dev/null || true)"
mkdir -p "$TMP/cygpath-bin"
cat > "$TMP/cygpath-bin/cygpath" <<'STUB'
#!/bin/bash
last=""
for argument in "$@"; do last="$argument"; done
if [ "${1:-}" = -u ] && [ "$last" = "${FAKE_CYGPATH_FROM:-}" ]; then
  printf '%s\n' "$FAKE_CYGPATH_TO"
  exit 0
fi
[ -z "${FAKE_CYGPATH_REAL:-}" ] || exec "$FAKE_CYGPATH_REAL" "$@"
printf '%s\n' "$last"
STUB
chmod +x "$TMP/cygpath-bin/cygpath"
CALLS_T8G="$(gh_calls)"
T8G_OUT="$(PATH="$TMP/cygpath-bin:$PATH" FAKE_CYGPATH_REAL="$T8G_REAL_CYGPATH" FAKE_CYGPATH_FROM='C:\settle\main' \
  FAKE_CYGPATH_TO="$MAIN" run_verb "$SIBLING" settle_actor_t8g --autopilot-settle --root 'C:\settle\main' --run "$RUN" \
  2>"$TMP/t8g.err")"
T8G_RC=$?
run_verb "$SIBLING" settle_actor_t8g --autopilot-settle --root '\\server\share\main' >/dev/null 2>"$TMP/t8g-unc.err"
T8G_UNC_RC=$?
run_verb "$SIBLING" settle_actor_t8g --autopilot-settle --root '//server/share/main' >/dev/null 2>"$TMP/t8g-net.err"
T8G_NET_RC=$?
T8G_OK=true
[ "$T8G_RC" -eq 0 ] && printf '%s\n' "$T8G_OUT" | grep -qF "SETTLED $RUN — already settled" || T8G_OK=false
[ "$T8G_UNC_RC" -eq 2 ] && grep -qF 'not the network path' "$TMP/t8g-unc.err" || T8G_OK=false
[ "$T8G_NET_RC" -eq 2 ] && grep -qF 'not the network path' "$TMP/t8g-net.err" || T8G_OK=false
T8G_NOCYG_RC=skipped
if [ -z "$T8G_REAL_CYGPATH" ]; then
  run_verb "$SIBLING" settle_actor_t8g --autopilot-settle --root 'C:\settle\main' >/dev/null 2>"$TMP/t8g-nocyg.err"
  T8G_NOCYG_RC=$?
  [ "$T8G_NOCYG_RC" -eq 2 ] && grep -qF 'cygpath could not convert' "$TMP/t8g-nocyg.err" || T8G_OK=false
fi
[ "$(gh_calls)" = "$CALLS_T8G" ] || T8G_OK=false
if [ "$T8G_OK" = true ]; then
  check "T8g a Windows drive-letter --root is converted through cygpath and settles that worktree, and a network path is refused before any forge call" PASS
else
  check "T8g Windows --root (rc=$T8G_RC/$T8G_UNC_RC/$T8G_NET_RC/$T8G_NOCYG_RC out=$T8G_OUT err=$(cat "$TMP/t8g.err"))" FAIL
fi

T9_DEFAULT="$(sed -n 's/^zensu_autopilot_release_owner_activity_ttl_hours().*_zensu_config_bounded_int [A-Za-z]* \([0-9][0-9]*\) .*/\1/p' \
  "$PLUGIN_DIR/hooks/lib/zensu-config.sh")"
case "$T9_DEFAULT" in
  1) T9_WORD=one ;; 2) T9_WORD=two ;; 3) T9_WORD=three ;; 4) T9_WORD=four ;; 5) T9_WORD=five ;; 6) T9_WORD=six ;;
  7) T9_WORD=seven ;; 8) T9_WORD=eight ;; 9) T9_WORD=nine ;; 10) T9_WORD=ten ;; 11) T9_WORD=eleven ;; 12) T9_WORD=twelve ;;
  *) T9_WORD="" ;;
esac
T9_OK=true
[ -n "$T9_WORD" ] || T9_OK=false
for t9_file in skills/session-trail/scripts/autopilot-runs-v1.mjs \
  plugins/session-hub/skills/session-trail/scripts/autopilot-runs-v1.mjs \
  plugins/session-hub/skills/session-trail/scripts/trail.mjs; do
  grep -qF "quiet for the release window, $T9_WORD hours by default" "$PLUGIN_DIR/$t9_file" || T9_OK=false
done
if [ "$T9_OK" = true ]; then
  check "T9 the session-trail prose that quotes the release window names the default its config getter falls back to" PASS
else
  check "T9 release-window prose (default=${T9_DEFAULT:-none} word=${T9_WORD:-none})" FAIL
fi

P10="$(new_project "$TMP/gitlab" https://gitlab.com/acme/repo.git)" && stamp_run review-gitlab "$P10" \
  || { check "T10 fixture could not be stamped" FAIL; finish; exit 1; }
RUN10_FILE="$P10/.zensu/state/$RUN_FILE_NAME"
BEFORE_T10="$(digest "$RUN10_FILE")"
CALLS_T10="$(gh_calls)"
T10_OPEN="$(FAKE_GLAB_STATE=opened run_verb "$P10" settle_actor_t10 --autopilot-settle 2>"$TMP/t10-open.err")"
T10_OPEN_RC=$?
AFTER_T10_OPEN="$(digest "$RUN10_FILE")"
T10_OUT="$(FAKE_GLAB_STATE=merged run_verb "$P10" settle_actor_t10 --autopilot-settle 2>"$TMP/t10.err")"
T10_RC=$?
T10_CALLS="$(tail -n "+$((CALLS_T10 + 1))" "$FAKE_GH_LOG")"
if [ "$T10_OPEN_RC" -eq 1 ] \
  && printf '%s\n' "$T10_OPEN" | grep -qF "NOT SETTLED $RUN — pull request #712 is still open" \
  && [ "$AFTER_T10_OPEN" = "$BEFORE_T10" ] \
  && [ "$T10_RC" -eq 0 ] \
  && printf '%s\n' "$T10_OUT" | grep -qF "SETTLED $RUN — pull request #712 is merged" \
  && json_ok "$RUN10_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT' && value.events[value.events.length - 1].eventType === 'CANCEL' && Object.keys(value.events[value.events.length - 1].payload).length === 0" \
  && [ "$(printf '%s\n' "$T10_CALLS" | grep -cxF 'glab mr view --output json -- 712')" = 2 ] \
  && [ "$(printf '%s\n' "$T10_CALLS" | grep -c .)" = 2 ]; then
  check "T10 a run whose GitLab merge request is merged settles through glab, and one still opened is left byte-identical with exit 1" PASS
else
  check "T10 GitLab settle (rc=$T10_OPEN_RC/$T10_RC out=$T10_OPEN / $T10_OUT calls=$(printf '%s' "$T10_CALLS" | tr '\n' '|') err=$(cat "$TMP/t10-open.err" "$TMP/t10.err"))" FAIL
fi

P11="$(new_project "$TMP/t11-main")" && stamp_run review-t11 "$P11" \
  || { check "T11 fixture could not be stamped" FAIL; finish; exit 1; }
git -C "$P11" worktree add -q "$TMP/t11-sibling" -b t11-sibling >/dev/null 2>&1 \
  || { check "T11 fixture sibling worktree could not be created" FAIL; finish; exit 1; }
S11="$(cd "$TMP/t11-sibling" && pwd -P)"
RUN11_FILE="$P11/.zensu/state/$RUN_FILE_NAME"
BEFORE_T11="$(digest "$RUN11_FILE")"
T11_CLOSED="NOT SETTLED $RUN — pull request #712 was closed without a merge;"
T11_UNPOINTED_HINT="its run record names this session as its owner, but no owner pointer designates it, so --autopilot-event refuses it: /zensu:autopilot-adopt repairs that pointer, and then, once the user asks for it, this session cancels it through --autopilot-event --event CANCEL."
T11_OWN_HINT="its run record names this session as its owner: once the user asks for it, this session cancels it through --autopilot-event --event CANCEL."
T11_FOREIGN_HINT="/zensu:autopilot-release, run from a session in $P11, cancels the run."
T11_UNKNOWN_HINT="its run record names this session as its owner, but its owner pointer cannot be read safely, so no cancel acts on it yet: /zensu:doctor reports that pointer as unreadable."
T11_UNPOINTED="$(FAKE_GH_STATE=CLOSED run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null)"
T11_UNPOINTED_RC=$?
plant_pointer "$P11" "$T11_OWNER_KEY" || { check "T11 owner pointer could not be planted" FAIL; finish; exit 1; }
T11_OWN="$(FAKE_GH_STATE=CLOSED run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null)"
T11_OWN_RC=$?
T11_FOREIGN="$(FAKE_GH_STATE=CLOSED run_verb "$S11" settle_actor_t11 --autopilot-settle --root "$P11" 2>/dev/null)"
T11_FOREIGN_RC=$?
plant_pointer "$P11" "$T11_OWNER_KEY" 'not json' || { check "T11 broken owner pointer could not be planted" FAIL; finish; exit 1; }
T11_UNKNOWN="$(FAKE_GH_STATE=CLOSED run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null)"
T11_UNKNOWN_RC=$?
if [ "$T11_UNPOINTED_RC" -eq 1 ] && [ "$T11_OWN_RC" -eq 1 ] && [ "$T11_FOREIGN_RC" -eq 1 ] && [ "$T11_UNKNOWN_RC" -eq 1 ] \
  && printf '%s\n' "$T11_UNPOINTED" | grep -qF "$T11_CLOSED $T11_UNPOINTED_HINT" \
  && ! printf '%s\n' "$T11_UNPOINTED" | grep -qF 'autopilot-release' \
  && printf '%s\n' "$T11_OWN" | grep -qF "$T11_CLOSED $T11_OWN_HINT" \
  && ! printf '%s\n' "$T11_OWN" | grep -qF 'autopilot-release' \
  && ! printf '%s\n' "$T11_OWN" | grep -qF 'autopilot-adopt' \
  && printf '%s\n' "$T11_FOREIGN" | grep -qF "$T11_CLOSED $T11_FOREIGN_HINT" \
  && printf '%s\n' "$T11_UNKNOWN" | grep -qF "$T11_CLOSED $T11_UNKNOWN_HINT" \
  && ! printf '%s\n' "$T11_UNKNOWN" | grep -qF -e 'autopilot-release' -e 'autopilot-adopt' -e '--event CANCEL' \
  && [ "$(digest "$RUN11_FILE")" = "$BEFORE_T11" ]; then
  check "T11 a closed pull request names /zensu:autopilot-adopt then the run's own CANCEL for an owner without a pointer, the own CANCEL alone once its pointer designates the run, /zensu:doctor and no cancel for a pointer that cannot be read, and /zensu:autopilot-release, with the folder, for another session through --root" PASS
else
  check "T11 closed pull request hints (rc=$T11_UNPOINTED_RC/$T11_OWN_RC/$T11_FOREIGN_RC/$T11_UNKNOWN_RC out=$T11_UNPOINTED / $T11_OWN / $T11_FOREIGN / $T11_UNKNOWN)" FAIL
fi

T11B_DESIGNATES="{\"schemaVersion\":1,\"runId\":\"$RUN\"}"
T11B_OTHER='{"schemaVersion":1,"runId":"settle_other"}'
t11b_closed() { FAKE_GH_STATE=CLOSED run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null; }
plant_pointer "$P11" "$T11_OWNER_KEY" "$T11B_OTHER" \
  || { check "T11b owner pointer naming another run could not be planted" FAIL; finish; exit 1; }
T11B_KEYED_OTHER="$(t11b_closed)"
T11B_KEYED_OTHER_RC=$?
{ remove_pointer "$P11" "$T11_OWNER_KEY" && plant_legacy_pointer "$P11" "$T11B_DESIGNATES"; } \
  || { check "T11b designating legacy pointer could not be planted" FAIL; finish; exit 1; }
T11B_LEGACY_OWN="$(t11b_closed)"
T11B_LEGACY_OWN_RC=$?
plant_legacy_pointer "$P11" "$T11B_OTHER" \
  || { check "T11b legacy pointer naming another run could not be planted" FAIL; finish; exit 1; }
T11B_LEGACY_OTHER="$(t11b_closed)"
T11B_LEGACY_OTHER_RC=$?
plant_legacy_pointer "$P11" 'not json' \
  || { check "T11b broken legacy pointer could not be planted" FAIL; finish; exit 1; }
T11B_LEGACY_UNKNOWN="$(t11b_closed)"
T11B_LEGACY_UNKNOWN_RC=$?
{ plant_legacy_pointer "$P11" "$T11B_DESIGNATES" && plant_pointer "$P11" "$T11_OWNER_KEY" "$T11B_OTHER"; } \
  || { check "T11b shadowing owner pointer could not be planted" FAIL; finish; exit 1; }
T11B_SHADOW="$(t11b_closed)"
T11B_SHADOW_RC=$?
rm -f "$P11/.zensu/state/autopilot-active.json"
if [ "$T11B_KEYED_OTHER_RC" -eq 1 ] && [ "$T11B_LEGACY_OWN_RC" -eq 1 ] && [ "$T11B_LEGACY_OTHER_RC" -eq 1 ] \
  && [ "$T11B_LEGACY_UNKNOWN_RC" -eq 1 ] && [ "$T11B_SHADOW_RC" -eq 1 ] \
  && printf '%s\n' "$T11B_KEYED_OTHER" | grep -qF "$T11_CLOSED $T11_UNPOINTED_HINT" \
  && printf '%s\n' "$T11B_LEGACY_OWN" | grep -qF "$T11_CLOSED $T11_OWN_HINT" \
  && ! printf '%s\n' "$T11B_LEGACY_OWN" | grep -qF 'autopilot-adopt' \
  && printf '%s\n' "$T11B_LEGACY_OTHER" | grep -qF "$T11_CLOSED $T11_UNPOINTED_HINT" \
  && printf '%s\n' "$T11B_LEGACY_UNKNOWN" | grep -qF "$T11_CLOSED $T11_UNKNOWN_HINT" \
  && ! printf '%s\n' "$T11B_LEGACY_UNKNOWN" | grep -qF -e 'autopilot-adopt' -e '--event CANCEL' \
  && printf '%s\n' "$T11B_SHADOW" | grep -qF "$T11_CLOSED $T11_UNPOINTED_HINT" \
  && ! printf '%s\n' "$T11B_KEYED_OTHER$T11B_LEGACY_OWN$T11B_LEGACY_OTHER$T11B_LEGACY_UNKNOWN$T11B_SHADOW" | grep -qF 'autopilot-release' \
  && [ "$(digest "$RUN11_FILE")" = "$BEFORE_T11" ]; then
  check "T11b the closed line follows the owner-pointer ladder: an owner-keyed pointer naming another run names the adoption first and shadows a designating legacy pointer, and without an owner-keyed pointer a designating legacy pointer names the own CANCEL, one naming another run the adoption and one that cannot be parsed /zensu:doctor" PASS
else
  check "T11b owner-pointer ladder (rc=$T11B_KEYED_OTHER_RC/$T11B_LEGACY_OWN_RC/$T11B_LEGACY_OTHER_RC/$T11B_LEGACY_UNKNOWN_RC/$T11B_SHADOW_RC out=$T11B_KEYED_OTHER / $T11B_LEGACY_OWN / $T11B_LEGACY_OTHER / $T11B_LEGACY_UNKNOWN / $T11B_SHADOW)" FAIL
fi

P12="$(new_project "$TMP/unchecked" https://bitbucket.org/acme/repo.git)" && stamp_run review-unchecked "$P12" \
  || { check "T12 fixture could not be stamped" FAIL; finish; exit 1; }
git -C "$P12" worktree add -q "$TMP/unchecked-sibling" -b unchecked-sibling >/dev/null 2>&1 \
  || { check "T12 fixture sibling worktree could not be created" FAIL; finish; exit 1; }
S12="$(cd "$TMP/unchecked-sibling" && pwd -P)"
RUN12_FILE="$P12/.zensu/state/$RUN_FILE_NAME"
BEFORE_T12="$(digest "$RUN12_FILE")"
CALLS_T12="$(gh_calls)"
T12_UNCHECKED="NOT SETTLED $RUN — the pull request it records is not a GitHub or GitLab pull request URL this verb can check, so no settle ends it;"
T12_OWNED="its run record names this session as its owner and lies in $P12"
T12_UNPOINTED_HINT="$T12_OWNED, but no owner pointer designates it, so --autopilot-event refuses it: /zensu:autopilot-adopt repairs that pointer while this session is anchored in that folder, and then, once the user asks for it, this session cancels it through --autopilot-event --event CANCEL."
T12_OWN_ROOT_HINT="$T12_OWNED: once the user asks for it, this session cancels it through --autopilot-event --event CANCEL while this session is anchored in that folder."
T12_UNKNOWN_HINT="$T12_OWNED, but its owner pointer cannot be read safely, so no cancel acts on it yet: /zensu:doctor reports that pointer as unreadable while this session is anchored in that folder."
T12_FOREIGN="$(FAKE_GH_STATE=MERGED run_verb "$P12" settle_actor_t12 --autopilot-settle 2>/dev/null)"
T12_FOREIGN_RC=$?
T12_UNPOINTED="$(FAKE_GH_STATE=MERGED run_verb "$S12" "$T12_OWNER_RAW" --autopilot-settle --root "$P12" --run "$RUN" 2>/dev/null)"
T12_UNPOINTED_RC=$?
plant_pointer "$P12" "$T12_OWNER_KEY" || { check "T12 owner pointer could not be planted" FAIL; finish; exit 1; }
T12_OWN_ROOT="$(FAKE_GH_STATE=MERGED run_verb "$S12" "$T12_OWNER_RAW" --autopilot-settle --root "$P12" --run "$RUN" 2>/dev/null)"
T12_OWN_ROOT_RC=$?
plant_pointer "$P12" "$T12_OWNER_KEY" 'not json' || { check "T12 broken owner pointer could not be planted" FAIL; finish; exit 1; }
T12_UNKNOWN="$(FAKE_GH_STATE=MERGED run_verb "$S12" "$T12_OWNER_RAW" --autopilot-settle --root "$P12" --run "$RUN" 2>/dev/null)"
T12_UNKNOWN_RC=$?
if [ "$T12_FOREIGN_RC" -eq 8 ] && [ "$T12_UNPOINTED_RC" -eq 8 ] && [ "$T12_OWN_ROOT_RC" -eq 8 ] && [ "$T12_UNKNOWN_RC" -eq 8 ] \
  && printf '%s\n' "$T12_FOREIGN" | grep -qF "$T12_UNCHECKED /zensu:autopilot-release cancels the run." \
  && printf '%s\n' "$T12_UNPOINTED" | grep -qF "$T12_UNCHECKED $T12_UNPOINTED_HINT" \
  && printf '%s\n' "$T12_OWN_ROOT" | grep -qF "$T12_UNCHECKED $T12_OWN_ROOT_HINT" \
  && printf '%s\n' "$T12_UNKNOWN" | grep -qF "$T12_UNCHECKED $T12_UNKNOWN_HINT" \
  && ! printf '%s\n' "$T12_UNPOINTED$T12_OWN_ROOT$T12_UNKNOWN" | grep -qF 'autopilot-release' \
  && [ "$(gh_calls)" = "$CALLS_T12" ] \
  && [ "$(digest "$RUN12_FILE")" = "$BEFORE_T12" ]; then
  check "T12 a recorded address no forge check reads exits 8 without a forge call and names the cancel that ends the run: the release for another session, and for the owner through --root the adoption first without a pointer, its own CANCEL with one and /zensu:doctor for one that cannot be read" PASS
else
  check "T12 unchecked address (rc=$T12_FOREIGN_RC/$T12_UNPOINTED_RC/$T12_OWN_ROOT_RC/$T12_UNKNOWN_RC out=$T12_FOREIGN / $T12_UNPOINTED / $T12_OWN_ROOT / $T12_UNKNOWN)" FAIL
fi

calls_since() { tail -n "+$(($1 + 1))" "$FAKE_GH_LOG"; }
T13_RECORDED_URL=https://github.com/acme/repo/pull/712
T13_MOVED_URL=https://github.com/acme-moved/repo/pull/712
T13_NUMBER_CALL='pr view --json number,url,state,headRefName,baseRefName -- 712'
T13_REPO_CALL='pr view -R github.com/acme/repo --json number,url,state,headRefName,baseRefName -- 712'
T13_BOTH_CALLS="$T13_NUMBER_CALL
$T13_REPO_CALL"
T13_MOVED_LINE="SETTLED $RUN — pull request #712 is merged; the forge now names it $T13_MOVED_URL instead of the recorded $T13_RECORDED_URL; the run is now CANCELLED and holds no working tree."
T13_UNCONFIRMED_LINE="NOT SETTLED $RUN — the forge answers for $T13_MOVED_URL as pull request #712 of this working tree, but the run's $T13_RECORDED_URL could not be looked up to confirm it is the same pull request; check the login of the forge CLI and run the settle again, and if that address keeps failing, /zensu:autopilot-release cancels the run."
T13_UNMOVED_LINE="SETTLED $RUN — pull request #712 is merged; the run is now CANCELLED and holds no working tree."
t13_foreign_line() {
  printf '%s' "NOT SETTLED $RUN — the forge answers for $1 as pull request #712 of this working tree, not for the run's ${2:-$T13_RECORDED_URL}; settle it from a checkout of that repository."
}
t13_unfollowed_line() {
  printf '%s' "NOT SETTLED $RUN — the forge answers for $1 as pull request #712 of this working tree, not for the run's ${2:-$T13_RECORDED_URL}, and a move between these two addresses is never followed; settle it from a checkout of that repository, or, if the repository moved, ${3:-/zensu:autopilot-release cancels the run.}"
}
t13_unconfirmed_line() {
  printf '%s' "NOT SETTLED $RUN — the forge answers for ${2:-$T13_MOVED_URL} as pull request #712 of this working tree, but the run's ${3:-$T13_RECORDED_URL} could not be looked up to confirm it is the same pull request; check the login of the forge CLI and run the settle again, and if that address keeps failing, $1"
}

P13="$(new_project "$TMP/t13-moved")" && stamp_run review "$P13" \
  || { check "T13 fixture could not be stamped" FAIL; finish; exit 1; }
RUN13_FILE="$P13/.zensu/state/$RUN_FILE_NAME"
CALLS_T13="$(gh_calls)"
T13_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  run_verb "$P13" settle_actor_t13 --autopilot-settle 2>"$TMP/t13.err")"
T13_RC=$?
T13_CALLS="$(calls_since "$CALLS_T13")"
P13P="$(new_project "$TMP/t13-second-case")" && stamp_run review "$P13P" \
  || { check "T13 letter-case fixture could not be stamped" FAIL; finish; exit 1; }
CALLS_T13P="$(gh_calls)"
T13P_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER=https://GitHub.com/ACME-Moved/Repo/pull/712 \
  run_verb "$P13P" settle_actor_t13p --autopilot-settle 2>>"$TMP/t13.err")"
T13P_RC=$?
T13P_CALLS="$(calls_since "$CALLS_T13P")"
if [ "$T13_RC" -eq 0 ] && [ "$T13_OUT" = "$T13_MOVED_LINE" ] && [ "$T13_CALLS" = "$T13_BOTH_CALLS" ] \
  && json_ok "$RUN13_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT' && value.events[value.events.length - 1].eventType === 'CANCEL' && Object.keys(value.events[value.events.length - 1].payload).length === 0 && value.events[value.events.length - 1].fromStage === 'TEAM_REVIEW' && value.evidence.pr.url === '$T13_RECORDED_URL'" \
  && [ "$T13P_RC" -eq 0 ] && [ "$T13P_OUT" = "$T13_MOVED_LINE" ] && [ "$T13P_CALLS" = "$T13_BOTH_CALLS" ] \
  && json_ok "$P13P/.zensu/state/$RUN_FILE_NAME" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'"; then
  check "T13 a run recorded at an old owner of the working tree's repository settles when the forge names the recorded repository's pull request at the working tree's address: the number lookup, then one lookup of the recorded repository on the pinned host, the moved line, and the recorded address kept, also when the second answer differs from the first only in letter case" PASS
else
  check "T13 moved repository (rc=$T13_RC/$T13P_RC out=$T13_OUT / $T13P_OUT calls=$(printf '%s' "$T13_CALLS / $T13P_CALLS" | tr '\n' '|') err=$(cat "$TMP/t13.err"))" FAIL
fi

P13N="$(new_project "$TMP/t13-refused")" && stamp_run review "$P13N" \
  || { check "T13b fixture could not be stamped" FAIL; finish; exit 1; }
RUN13N_FILE="$P13N/.zensu/state/$RUN_FILE_NAME"
BEFORE_T13N="$(digest "$RUN13N_FILE")"
T13B_LINE="$(t13_foreign_line "$T13_MOVED_URL")"
CALLS_T13B="$(gh_calls)"
T13B_OTHER="$(FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER=https://github.com/acme-other/repo/pull/712 \
  run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13B_OTHER_RC=$?
T13B_OTHER_CALLS="$(calls_since "$CALLS_T13B")"
CALLS_T13B="$(gh_calls)"
T13B_SELF="$(FAKE_GH_URL="$T13_MOVED_URL" run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13B_SELF_RC=$?
T13B_SELF_CALLS="$(calls_since "$CALLS_T13B")"
if [ "$T13B_OTHER_RC" -eq 8 ] && [ "$T13B_SELF_RC" -eq 8 ] \
  && [ "$T13B_OTHER" = "$T13B_LINE" ] && [ "$T13B_SELF" = "$T13B_LINE" ] \
  && [ "$T13B_OTHER_CALLS" = "$T13_BOTH_CALLS" ] && [ "$T13B_SELF_CALLS" = "$T13_BOTH_CALLS" ] \
  && [ "$(digest "$RUN13N_FILE")" = "$BEFORE_T13N" ]; then
  check "T13b a second answer that names another repository, or the recorded address itself, leaves the run as it is with the foreign line after the two lookups" PASS
else
  check "T13b second answer at another address (rc=$T13B_OTHER_RC/$T13B_SELF_RC out=$T13B_OTHER / $T13B_SELF calls=$(printf '%s' "$T13B_OTHER_CALLS / $T13B_SELF_CALLS" | tr '\n' '|'))" FAIL
fi

CALLS_T13C="$(gh_calls)"
T13C_FAIL="$(FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_FAIL=1 run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13C_FAIL_RC=$?
T13C_FAIL_CALLS="$(calls_since "$CALLS_T13C")"
CALLS_T13C="$(gh_calls)"
T13C_NUMBER="$(FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" FAKE_GH_REPO_NUMBER=713 \
  run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13C_NUMBER_RC=$?
T13C_NUMBER_CALLS="$(calls_since "$CALLS_T13C")"
if [ "$T13C_FAIL_RC" -eq 8 ] && [ "$T13C_NUMBER_RC" -eq 8 ] \
  && [ "$T13C_FAIL" = "$T13_UNCONFIRMED_LINE" ] && [ "$T13C_NUMBER" = "$T13_UNCONFIRMED_LINE" ] \
  && [ "$T13C_FAIL_CALLS" = "$T13_BOTH_CALLS" ] && [ "$T13C_NUMBER_CALLS" = "$T13_BOTH_CALLS" ] \
  && [ "$(digest "$RUN13N_FILE")" = "$BEFORE_T13N" ]; then
  check "T13c a lookup of the recorded repository that fails or answers another number leaves the run as it is with its own line, which names the forge login and the cancel" PASS
else
  check "T13c unconfirmed second lookup (rc=$T13C_FAIL_RC/$T13C_NUMBER_RC out=$T13C_FAIL / $T13C_NUMBER calls=$(printf '%s' "$T13C_FAIL_CALLS / $T13C_NUMBER_CALLS" | tr '\n' '|'))" FAIL
fi

T13Q_ELSEWHERE=https://ghe.example.com/acme-moved/repo/pull/712
t13q_unconfirmed() { FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_FAIL=1 run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null; }
t13q_unfollowed() { FAKE_GH_URL="$T13Q_ELSEWHERE" run_verb "$P11" "$T11_OWNER_RAW" --autopilot-settle 2>/dev/null; }
remove_pointer "$P11" "$T11_OWNER_KEY" && rm -f "$P11/.zensu/state/autopilot-active.json" \
  || { check "T13q owner pointers could not be removed" FAIL; finish; exit 1; }
T13Q_UNPOINTED="$(t13q_unconfirmed)"
T13Q_UNPOINTED_RC=$?
CALLS_T13Q="$(gh_calls)"
T13Q_UNPOINTED_UNFOLLOWED="$(t13q_unfollowed)"
T13Q_UNPOINTED_UNFOLLOWED_RC=$?
T13Q_UNPOINTED_UNFOLLOWED_CALLS="$(calls_since "$CALLS_T13Q")"
plant_pointer "$P11" "$T11_OWNER_KEY" || { check "T13q owner pointer could not be planted" FAIL; finish; exit 1; }
T13Q_OWN="$(t13q_unconfirmed)"
T13Q_OWN_RC=$?
CALLS_T13Q="$(gh_calls)"
T13Q_OWN_UNFOLLOWED="$(t13q_unfollowed)"
T13Q_OWN_UNFOLLOWED_RC=$?
T13Q_OWN_UNFOLLOWED_CALLS="$(calls_since "$CALLS_T13Q")"
plant_pointer "$P11" "$T11_OWNER_KEY" 'not json' \
  || { check "T13q broken owner pointer could not be planted" FAIL; finish; exit 1; }
T13Q_UNKNOWN="$(t13q_unconfirmed)"
T13Q_UNKNOWN_RC=$?
CALLS_T13Q="$(gh_calls)"
T13Q_UNKNOWN_UNFOLLOWED="$(t13q_unfollowed)"
T13Q_UNKNOWN_UNFOLLOWED_RC=$?
T13Q_UNKNOWN_UNFOLLOWED_CALLS="$(calls_since "$CALLS_T13Q")"
T13Q_ROOT_UNCONFIRMED="$(FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_FAIL=1 \
  run_verb "$S11" settle_actor_t11 --autopilot-settle --root "$P11" 2>/dev/null)"
T13Q_ROOT_UNCONFIRMED_RC=$?
CALLS_T13Q="$(gh_calls)"
T13Q_ROOT_UNFOLLOWED="$(FAKE_GH_URL="$T13Q_ELSEWHERE" run_verb "$S11" settle_actor_t11 --autopilot-settle --root "$P11" 2>/dev/null)"
T13Q_ROOT_UNFOLLOWED_RC=$?
T13Q_ROOT_UNFOLLOWED_CALLS="$(calls_since "$CALLS_T13Q")"
if [ "$T13Q_UNPOINTED_RC" -eq 8 ] && [ "$T13Q_OWN_RC" -eq 8 ] && [ "$T13Q_UNKNOWN_RC" -eq 8 ] \
  && [ "$T13Q_UNPOINTED" = "$(t13_unconfirmed_line "$T11_UNPOINTED_HINT")" ] \
  && [ "$T13Q_OWN" = "$(t13_unconfirmed_line "$T11_OWN_HINT")" ] \
  && [ "$T13Q_UNKNOWN" = "$(t13_unconfirmed_line "$T11_UNKNOWN_HINT")" ] \
  && [ "$T13Q_UNPOINTED_UNFOLLOWED_RC" -eq 8 ] && [ "$T13Q_OWN_UNFOLLOWED_RC" -eq 8 ] && [ "$T13Q_UNKNOWN_UNFOLLOWED_RC" -eq 8 ] \
  && [ "$T13Q_UNPOINTED_UNFOLLOWED" = "$(t13_unfollowed_line "$T13Q_ELSEWHERE" "" "$T11_UNPOINTED_HINT")" ] \
  && [ "$T13Q_OWN_UNFOLLOWED" = "$(t13_unfollowed_line "$T13Q_ELSEWHERE" "" "$T11_OWN_HINT")" ] \
  && [ "$T13Q_UNKNOWN_UNFOLLOWED" = "$(t13_unfollowed_line "$T13Q_ELSEWHERE" "" "$T11_UNKNOWN_HINT")" ] \
  && [ "$T13Q_UNPOINTED_UNFOLLOWED_CALLS" = "$T13_NUMBER_CALL" ] && [ "$T13Q_OWN_UNFOLLOWED_CALLS" = "$T13_NUMBER_CALL" ] \
  && [ "$T13Q_UNKNOWN_UNFOLLOWED_CALLS" = "$T13_NUMBER_CALL" ] \
  && [ "$T13Q_ROOT_UNCONFIRMED_RC" -eq 8 ] && [ "$T13Q_ROOT_UNCONFIRMED" = "$(t13_unconfirmed_line "$T11_FOREIGN_HINT")" ] \
  && [ "$T13Q_ROOT_UNFOLLOWED_RC" -eq 8 ] \
  && [ "$T13Q_ROOT_UNFOLLOWED" = "$(t13_unfollowed_line "$T13Q_ELSEWHERE" "" "$T11_FOREIGN_HINT")" ] \
  && [ "$T13Q_ROOT_UNFOLLOWED_CALLS" = "$T13_NUMBER_CALL" ] \
  && [ "$(digest "$RUN11_FILE")" = "$BEFORE_T11" ]; then
  check "T13q for the run's own session the unconfirmed line and the line of a move the verb does not follow name the cancel its owner pointer allows: the adoption first without a pointer, its own CANCEL once the pointer designates the run, and only /zensu:doctor for a pointer that cannot be read, each not-followed line after one forge call; another session under --root gets the release with the folder on both lines" PASS
else
  check "T13q owner and --root arms of the unconfirmed and the not-followed line (rc=$T13Q_UNPOINTED_RC/$T13Q_OWN_RC/$T13Q_UNKNOWN_RC/$T13Q_UNPOINTED_UNFOLLOWED_RC/$T13Q_OWN_UNFOLLOWED_RC/$T13Q_UNKNOWN_UNFOLLOWED_RC/$T13Q_ROOT_UNCONFIRMED_RC/$T13Q_ROOT_UNFOLLOWED_RC out=$T13Q_UNPOINTED / $T13Q_OWN / $T13Q_UNKNOWN / $T13Q_UNPOINTED_UNFOLLOWED / $T13Q_OWN_UNFOLLOWED / $T13Q_UNKNOWN_UNFOLLOWED / $T13Q_ROOT_UNCONFIRMED / $T13Q_ROOT_UNFOLLOWED)" FAIL
fi

P13E="$(new_project "$TMP/t13-ghe-recorded")" && stamp_run review-ghe "$P13E" \
  || { check "T13d fixture with a GitHub Enterprise address could not be stamped" FAIL; finish; exit 1; }
P13D="$(new_project "$TMP/t13-deep")" && stamp_run review-deep "$P13D" \
  || { check "T13d fixture with a deep address could not be stamped" FAIL; finish; exit 1; }
BEFORE_T13E="$(digest "$P13E/.zensu/state/$RUN_FILE_NAME")"
BEFORE_T13D="$(digest "$P13D/.zensu/state/$RUN_FILE_NAME")"
T13D_OK=true
T13D_REPORT=""
while IFS='|' read -r t13d_project t13d_actor t13d_answer t13d_recorded; do
  [ -n "$t13d_project" ] || continue
  t13d_calls="$(gh_calls)"
  t13d_out="$(FAKE_GH_URL="$t13d_answer" FAKE_GH_REPO_ANSWER="$t13d_answer" \
    run_verb "$t13d_project" "$t13d_actor" --autopilot-settle 2>/dev/null </dev/null)"
  t13d_rc=$?
  t13d_seen="$(calls_since "$t13d_calls")"
  if [ "$t13d_rc" -ne 8 ] || [ "$t13d_out" != "$(t13_unfollowed_line "$t13d_answer" "$t13d_recorded")" ] \
    || [ "$t13d_seen" != "$T13_NUMBER_CALL" ]; then
    T13D_OK=false
    T13D_REPORT="$T13D_REPORT [$t13d_answer for $t13d_recorded: rc=$t13d_rc out=$t13d_out calls=$(printf '%s' "$t13d_seen" | tr '\n' '|')]"
  fi
done <<T13D
$P13N|settle_actor_t13n|https://ghe.example.com/acme-moved/repo/pull/712|$T13_RECORDED_URL
$P13N|settle_actor_t13n|https://github.com:8443/acme-moved/repo/pull/712|$T13_RECORDED_URL
$P13N|settle_actor_t13n|http://github.com/acme-moved/repo/pull/712|$T13_RECORDED_URL
$P13N|settle_actor_t13n|https://github.com/acme-moved/repo/pull/713|$T13_RECORDED_URL
$P13N|settle_actor_t13n|https://github.com/acme-moved/re%70o/pull/712|$T13_RECORDED_URL
$P13E|settle_actor_t13e|$T13_RECORDED_URL|https://ghe.example.com/acme/repo/pull/712
$P13D|settle_actor_t13d|$T13_RECORDED_URL|https://github.com/acme/team/repo/pull/712
T13D
if [ "$T13D_OK" = true ] && [ "$(digest "$RUN13N_FILE")" = "$BEFORE_T13N" ] \
  && [ "$(digest "$P13E/.zensu/state/$RUN_FILE_NAME")" = "$BEFORE_T13E" ] \
  && [ "$(digest "$P13D/.zensu/state/$RUN_FILE_NAME")" = "$BEFORE_T13D" ]; then
  check "T13d an answer on another host or port, over http, outside the address shape or at another number, and a recorded address on another host or at a path that names no repository, make no second lookup and print the line that a move between the two addresses is never followed, which names the checkout and the cancel" PASS
else
  check "T13d no second lookup ($T13D_REPORT)" FAIL
fi

CALLS_T13F="$(gh_calls)"
T13F_OUT="$(FAKE_GH_STATE=OPEN FAKE_GH_REPO_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13F_RC=$?
T13F_CALLS="$(calls_since "$CALLS_T13F")"
CALLS_T13G="$(gh_calls)"
T13G_OUT="$(FAKE_GH_STATE=CLOSED FAKE_GH_REPO_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  run_verb "$P13N" settle_actor_t13n --autopilot-settle 2>/dev/null)"
T13G_RC=$?
T13G_CALLS="$(calls_since "$CALLS_T13G")"
P13T="$(new_project "$TMP/t13-states")" && stamp_run review "$P13T" \
  || { check "T13f fixture for a second answer in another state could not be stamped" FAIL; finish; exit 1; }
CALLS_T13T="$(gh_calls)"
T13T_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_REPO_STATE=OPEN FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  run_verb "$P13T" settle_actor_t13t --autopilot-settle 2>/dev/null)"
T13T_RC=$?
T13T_CALLS="$(calls_since "$CALLS_T13T")"
if [ "$T13F_RC" -eq 1 ] && [ "$T13F_OUT" = "NOT SETTLED $RUN — pull request #712 is still open; the run is left as it is." ] \
  && [ "$T13G_RC" -eq 1 ] \
  && [ "$T13G_OUT" = "NOT SETTLED $RUN — pull request #712 was closed without a merge; /zensu:autopilot-release cancels the run." ] \
  && [ "$T13F_CALLS" = "$T13_BOTH_CALLS" ] && [ "$T13G_CALLS" = "$T13_BOTH_CALLS" ] \
  && [ "$(digest "$RUN13N_FILE")" = "$BEFORE_T13N" ] \
  && [ "$T13T_RC" -eq 0 ] && [ "$T13T_OUT" = "$T13_MOVED_LINE" ] && [ "$T13T_CALLS" = "$T13_BOTH_CALLS" ] \
  && json_ok "$P13T/.zensu/state/$RUN_FILE_NAME" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'"; then
  check "T13f after a confirmed move the working tree's answer decides, whatever state the second answer reports: an open pull request prints the open line and a closed one the closed line with its cancel, each exit 1 with the record left as it is while the second answer says merged, and a merged one settles while the second answer says open" PASS
else
  check "T13f state after a confirmed move (rc=$T13F_RC/$T13G_RC/$T13T_RC out=$T13F_OUT / $T13G_OUT / $T13T_OUT)" FAIL
fi

P13H="$(new_project "$TMP/t13-gone")" && stamp_run review "$P13H" \
  && set_workspace "$P13H/.zensu/state/$RUN_FILE_NAME" "$P13H/removed-tree" \
  || { check "T13h fixture could not be stamped" FAIL; finish; exit 1; }
: > "$TMP/t13h-pwd.log"
CALLS_T13H="$(gh_calls)"
T13H_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  FAKE_GH_PWD_LOG="$TMP/t13h-pwd.log" run_verb "$P13H" settle_actor_t13h --autopilot-settle 2>"$TMP/t13h.err")"
T13H_RC=$?
T13H_CALLS="$(calls_since "$CALLS_T13H")"
P13U="$(new_project "$TMP/t13-nested")" && stamp_run review "$P13U" \
  && git -C "$P13U" worktree add -q "$P13U/nested-tree" -b t13-nested >/dev/null 2>&1 \
  || { check "T13h fixture with a nested worktree could not be built" FAIL; finish; exit 1; }
N13U="$(cd "$P13U/nested-tree" && pwd -P)" && set_workspace "$P13U/.zensu/state/$RUN_FILE_NAME" "$N13U" \
  || { check "T13h nested worktree could not be recorded" FAIL; finish; exit 1; }
: > "$TMP/t13u-pwd.log"
CALLS_T13U="$(gh_calls)"
T13U_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL" \
  FAKE_GH_PWD_LOG="$TMP/t13u-pwd.log" run_verb "$P13U" settle_actor_t13u --autopilot-settle 2>>"$TMP/t13h.err")"
T13U_RC=$?
T13U_CALLS="$(calls_since "$CALLS_T13U")"
if [ "$T13H_RC" -eq 0 ] && [ "$T13H_OUT" = "$T13_MOVED_LINE" ] && [ "$T13H_CALLS" = "$T13_BOTH_CALLS" ] \
  && [ "$(cat "$TMP/t13h-pwd.log")" = "$P13H
$P13H" ] \
  && json_ok "$P13H/.zensu/state/$RUN_FILE_NAME" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'" \
  && [ "$T13U_RC" -eq 0 ] && [ "$T13U_OUT" = "$T13_MOVED_LINE" ] && [ "$T13U_CALLS" = "$T13_BOTH_CALLS" ] \
  && [ "$(cat "$TMP/t13u-pwd.log")" = "$N13U
$N13U" ] \
  && json_ok "$P13U/.zensu/state/$RUN_FILE_NAME" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'"; then
  check "T13h a moved run asks both lookups from its own working tree while that tree exists, here a worktree nested in the project, and from the settle root once it is gone, and settles either way" PASS
else
  check "T13h lookup directory of a moved run (rc=$T13H_RC/$T13U_RC out=$T13H_OUT / $T13U_OUT pwd=$(cat "$TMP/t13h-pwd.log" "$TMP/t13u-pwd.log" | tr '\n' '|') err=$(cat "$TMP/t13h.err"))" FAIL
fi

P13R="$(new_project "$TMP/t13-lease-fault")" && stamp_run review "$P13R" \
  || { check "T13r fixture could not be stamped" FAIL; finish; exit 1; }
T13R_OUT="$(export FAKE_GH_URL="$T13_MOVED_URL" FAKE_GH_REPO_ANSWER="$T13_MOVED_URL"; \
  settle_with_fault "$P13R" landed 2>"$TMP/t13r.err")"
T13R_RC=$?
if [ "$T13R_RC" -eq 0 ] && [ "$T13R_OUT" = "$T13_MOVED_LINE" ] \
  && grep -qF "the settle of $RUN landed, then the project lease reported a fault (exit 1)" "$TMP/t13r.err" \
  && json_ok "$P13R/.zensu/state/$RUN_FILE_NAME" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT'"; then
  check "T13r a moved run whose settle landed before the project lease reported a fault still prints the moved line, with the fault on stderr" PASS
else
  check "T13r moved line after a lease fault (rc=$T13R_RC out=$T13R_OUT err=$(cat "$TMP/t13r.err"))" FAIL
fi

P13J="$(new_project "$TMP/t13-unmoved")" && stamp_run review "$P13J" \
  || { check "T13j fixture could not be stamped" FAIL; finish; exit 1; }
P13L="$(new_project "$TMP/t13-letter-case")" && stamp_run review "$P13L" \
  || { check "T13j letter-case fixture could not be stamped" FAIL; finish; exit 1; }
CALLS_T13J="$(gh_calls)"
T13J_OUT="$(FAKE_GH_STATE=MERGED run_verb "$P13J" settle_actor_t13j --autopilot-settle 2>/dev/null)"
T13J_RC=$?
T13J_CALLS="$(calls_since "$CALLS_T13J")"
CALLS_T13L="$(gh_calls)"
T13L_OUT="$(FAKE_GH_STATE=MERGED FAKE_GH_URL=https://GitHub.com/ACME/Repo/pull/712 \
  run_verb "$P13L" settle_actor_t13l --autopilot-settle 2>/dev/null)"
T13L_RC=$?
T13L_CALLS="$(calls_since "$CALLS_T13L")"
if [ "$T13J_RC" -eq 0 ] && [ "$T13J_OUT" = "$T13_UNMOVED_LINE" ] && [ "$T13J_CALLS" = "$T13_NUMBER_CALL" ] \
  && [ "$T13L_RC" -eq 0 ] && [ "$T13L_OUT" = "$T13_UNMOVED_LINE" ] && [ "$T13L_CALLS" = "$T13_NUMBER_CALL" ]; then
  check "T13j a run the forge names at its recorded address, in any letter case, settles with the unchanged line after one lookup" PASS
else
  check "T13j unmoved settle (rc=$T13J_RC/$T13L_RC out=$T13J_OUT / $T13L_OUT calls=$(printf '%s' "$T13J_CALLS / $T13L_CALLS" | tr '\n' '|'))" FAIL
fi

P13K="$(new_project "$TMP/t13-gitlab" https://gitlab.com/acme/repo.git)" && stamp_run review-gitlab "$P13K" \
  || { check "T13k fixture could not be stamped" FAIL; finish; exit 1; }
RUN13K_FILE="$P13K/.zensu/state/$RUN_FILE_NAME"
BEFORE_T13K="$(digest "$RUN13K_FILE")"
T13K_RECORDED=https://gitlab.com/acme/repo/-/merge_requests/712
T13K_MOVED=https://gitlab.com/acme-moved/repo/-/merge_requests/712
T13K_OTHER_HOST=https://gitlab.example.com/acme-moved/repo/-/merge_requests/712
T13K_NUMBER_CALL='glab mr view --output json -- 712'
CALLS_T13K="$(gh_calls)"
T13K_HOST_OUT="$(FAKE_GLAB_URL="$T13K_OTHER_HOST" FAKE_GLAB_PROJECT_ANSWER="$T13K_OTHER_HOST" \
  run_verb "$P13K" settle_actor_t13k --autopilot-settle 2>/dev/null)"
T13K_HOST_RC=$?
T13K_HOST_CALLS="$(calls_since "$CALLS_T13K")"
AFTER_T13K_HOST="$(digest "$RUN13K_FILE")"
T13K_BOTH_CALLS="$T13K_NUMBER_CALL
glab api projects/acme%2Frepo/merge_requests/712"
CALLS_T13K="$(gh_calls)"
T13K_FAIL_OUT="$(FAKE_GLAB_URL="$T13K_MOVED" FAKE_GLAB_PROJECT_FAIL=1 \
  run_verb "$P13K" settle_actor_t13k --autopilot-settle 2>/dev/null)"
T13K_FAIL_RC=$?
T13K_FAIL_CALLS="$(calls_since "$CALLS_T13K")"
CALLS_T13K="$(gh_calls)"
T13K_FOREIGN_OUT="$(FAKE_GLAB_URL="$T13K_MOVED" FAKE_GLAB_PROJECT_ANSWER=https://gitlab.com/acme-other/repo/-/merge_requests/712 \
  run_verb "$P13K" settle_actor_t13k --autopilot-settle 2>/dev/null)"
T13K_FOREIGN_RC=$?
T13K_FOREIGN_CALLS="$(calls_since "$CALLS_T13K")"
AFTER_T13K_REFUSALS="$(digest "$RUN13K_FILE")"
CALLS_T13K="$(gh_calls)"
T13K_OUT="$(FAKE_GLAB_URL="$T13K_MOVED" FAKE_GLAB_PROJECT_ANSWER="$T13K_MOVED" \
  run_verb "$P13K" settle_actor_t13k --autopilot-settle 2>"$TMP/t13k.err")"
T13K_RC=$?
T13K_CALLS="$(calls_since "$CALLS_T13K")"
if [ "$T13K_HOST_RC" -eq 8 ] && [ "$T13K_HOST_OUT" = "$(t13_unfollowed_line "$T13K_OTHER_HOST" "$T13K_RECORDED")" ] \
  && [ "$T13K_HOST_CALLS" = "$T13K_NUMBER_CALL" ] && [ "$AFTER_T13K_HOST" = "$BEFORE_T13K" ] \
  && [ "$T13K_FAIL_RC" -eq 8 ] \
  && [ "$T13K_FAIL_OUT" = "$(t13_unconfirmed_line '/zensu:autopilot-release cancels the run.' "$T13K_MOVED" "$T13K_RECORDED")" ] \
  && [ "$T13K_FAIL_CALLS" = "$T13K_BOTH_CALLS" ] \
  && [ "$T13K_FOREIGN_RC" -eq 8 ] && [ "$T13K_FOREIGN_OUT" = "$(t13_foreign_line "$T13K_MOVED" "$T13K_RECORDED")" ] \
  && [ "$T13K_FOREIGN_CALLS" = "$T13K_BOTH_CALLS" ] && [ "$AFTER_T13K_REFUSALS" = "$BEFORE_T13K" ] \
  && [ "$T13K_RC" -eq 0 ] \
  && [ "$T13K_OUT" = "SETTLED $RUN — pull request #712 is merged; the forge now names it $T13K_MOVED instead of the recorded $T13K_RECORDED; the run is now CANCELLED and holds no working tree." ] \
  && [ "$T13K_CALLS" = "$T13K_NUMBER_CALL
glab api projects/acme%2Frepo/merge_requests/712" ] \
  && json_ok "$RUN13K_FILE" "value.stage === 'CANCELLED' && value.events[value.events.length - 1].eventId === '$RUN_EVENT' && value.evidence.pr.url === '$T13K_RECORDED'"; then
  check "T13k a GitLab merge request recorded at an old project path settles through the project API of the encoded old path, an answer on another host makes no second lookup, and a project lookup that fails or names another address leaves the run as it is with the unconfirmed or the foreign line" PASS
else
  check "T13k GitLab moved project (rc=$T13K_HOST_RC/$T13K_FAIL_RC/$T13K_FOREIGN_RC/$T13K_RC out=$T13K_HOST_OUT / $T13K_FAIL_OUT / $T13K_FOREIGN_OUT / $T13K_OUT calls=$(printf '%s' "$T13K_HOST_CALLS / $T13K_FAIL_CALLS / $T13K_FOREIGN_CALLS / $T13K_CALLS" | tr '\n' '|') err=$(cat "$TMP/t13k.err"))" FAIL
fi

T13M_OK=true
T13M_REPORT=""
while IFS='|' read -r t13m_provider t13m_recorded t13m_answer t13m_expected; do
  [ -n "$t13m_provider" ] || continue
  t13m_out="$(source "$SETTLE_LIB" && _zensu_settle_alias_repo "$t13m_provider" 712 "$t13m_recorded" "$t13m_answer" 2>/dev/null </dev/null)"
  t13m_rc=$?
  t13m_valid=-
  case "$t13m_provider" in (github) t13m_validator=_zensu_vcs_is_gh_repoid ;; (*) t13m_validator=_zensu_vcs_is_gl_repoid ;; esac
  if [ "$t13m_expected" = - ]; then
    { [ "$t13m_rc" -ne 0 ] && [ -z "$t13m_out" ]; } && continue
  elif [ "$t13m_rc" -eq 0 ] && [ "$t13m_out" = "$t13m_expected" ]; then
    ( source "$PLUGIN_DIR/hooks/lib/zensu-vcs.sh" && "$t13m_validator" "$t13m_out" ) </dev/null >/dev/null 2>&1 && continue
    t13m_valid="refused by $t13m_validator"
  fi
  T13M_OK=false
  T13M_REPORT="$T13M_REPORT [$t13m_recorded -> $t13m_answer: rc=$t13m_rc out=$t13m_out validator=$t13m_valid]"
done <<'T13M'
github|https://github.com/acme.io/my-repo_1/pull/712|https://github.com/acme-moved/repo/pull/712|acme.io/my-repo_1
gitlab|https://gitlab.com/grp.x/sub-y/repo_z/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|grp.x%2Fsub-y%2Frepo_z
gitlab|https://gitlab.com/repo/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|-
gitlab|https://gitlab.com/42/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|-
github|https://github.com/acme/repo/pull/712|https://github.com/acme-moved/repo/pull/712|acme/repo
github|https://GitHub.com/acme/repo/pull/712|https://github.com/acme-moved/repo/pull/712|acme/repo
github|https://github.com/acme/team/repo/pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com/acme/repo/pull/712|https://ghe.example.com/acme-moved/repo/pull/712|-
github|https://github.com/acme/repo/pull/712|https://github.com:8443/acme-moved/repo/pull/712|-
github|https://github.com/acme/repo/pull/712|http://github.com/acme-moved/repo/pull/712|-
github|http://github.com/acme/repo/pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com/acme/repo/pull/712|https://github.com/acme-moved/repo/pull/713|-
github|https://github.com/acme/repo/pull/712|https://github.com/acme-moved/re%70o/pull/712|-
github|https://github.com/acme/re%70o/pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com/acme/../pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com//repo/pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com/pull/712|https://github.com/acme-moved/repo/pull/712|-
github|https://github.com/acme/repo/pull/712|https://github.com/acme-moved/repo/merge_requests/712|-
gitlab|https://gitlab.com/acme/repo/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|acme%2Frepo
gitlab|https://gitlab.com/grp/sub/repo/-/merge_requests/712|https://gitlab.com/grp/sub/repo-moved/-/merge_requests/712|grp%2Fsub%2Frepo
gitlab|https://gitlab.com/acme/repo/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|acme%2Frepo
gitlab|https://gitlab.com/acme/-/repo/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|-
gitlab|https://gitlab.com/acme/re..po/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|-
gitlab|https://gitlab.com/acme/./repo/-/merge_requests/712|https://gitlab.com/acme-moved/repo/-/merge_requests/712|-
gitlab|https://gitlab.com/acme/repo/-/merge_requests/712|https://gitlab.example.com/acme-moved/repo/-/merge_requests/712|-
gitlab|https://gitlab.com/acme/repo/-/merge_requests/712|https://gitlab.com/acme-moved/repo/pull/712|-
T13M
if [ "$T13M_OK" = true ]; then
  check "T13m the repo id of the second lookup comes only from an https address on the answer's host and port whose project path has no empty, dot, dot-dot or dash segment: exactly owner/name on GitHub, the %2F-encoded path of at least two segments on GitLab, and every derived id passes the driver's own repo-id validator" PASS
else
  check "T13m repo id screen ($T13M_REPORT)" FAIL
fi

SETTLE_SKILL="$PLUGIN_DIR/skills/autopilot-settle/SKILL.md"
T7_OK=true
[ -f "$SETTLE_SKILL" ] || T7_OK=false
grep -qF 'AskUserQuestion' "$SETTLE_SKILL" && T7_OK=false
grep -qF '$ARGUMENTS' "$SETTLE_SKILL" && T7_OK=false
for t7_needle in \
  'It asks the user nothing.' \
  'CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" bash "$LOG" --autopilot-settle' \
  '- an absolute folder → `--root "<folder>"`.' \
  '`--run <run-id>`' \
  '- `SETTLED <run> — …`' \
  '- `NOT SETTLED <run> — …`' \
  '- `NOTHING TO SETTLE — …`' \
  '- `4` or `5` ' \
  'with `/zensu:autopilot-adopt` (continue it) or the cancel its line names (end it, on the user' \
  '`--autopilot-event --event CANCEL` while its owner pointer designates it, because' \
  'refuses it, so the line names `/zensu:autopilot-adopt` first, which repairs the pointer; and' \
  'when that pointer cannot be read safely, both cancels refuse, so the line names no cancel, only' \
  '`/zensu:doctor`, which reports the pointer as unreadable from a session anchored in the run' \
  'the cause, for a `--root` folder only when it runs in a session in that folder, because it scans' \
  'the run records an address that is no GitHub or GitLab pull request URL the verb can check.' \
  'records. When the forge names that number at another address on the same host, as after a' \
  'answers name the same address. It writes only when the forge reports that pull request merged:' \
  'project lock, and the `SETTLED` line of a moved run names the new and the recorded address. A' \
  'closed pull request under exit `1`, `/zensu:doctor` included: settle again after the login, and' \
  'two addresses is never followed names a checkout and that way out: settle from a checkout of' \
  'it moved, as to another host or port, because no checkout settles such a run. An address the' \
  'verb cannot check never settles, whatever the login: only a cancel ends that run, and its line' \
  'names the same way out as for a closed pull request under exit `1`, `/zensu:doctor` included.' \
  'Say a run ended only when its line reads `SETTLED`.'; do
  grep -qF -- "$t7_needle" "$SETTLE_SKILL" || T7_OK=false
done
for t7_code in 0 1 2 3 6 7 8; do
  grep -qE "^- \`$t7_code\` " "$SETTLE_SKILL" || T7_OK=false
done
grep -qF '"./skills/autopilot-settle"' "$PLUGIN_DIR/.claude-plugin/plugin.json" || T7_OK=false
if [ "$T7_OK" = true ]; then
  check "T7 /zensu:autopilot-settle asks no question, runs the verb for the project root, a named folder or a run id, follows a repository move only on the remote's host, names every outcome line and exit code, names both cancels for a closed or unchecked pull request, an unconfirmed lookup and a move it does not follow, and the doctor for an owner pointer that cannot be read, and says where the doctor runs for a --root folder" PASS
else
  check "T7 the settle skill text, its exit codes or its plugin registration is missing a pinned part" FAIL
fi

T7B_OK=true
T7B_RELEASE="$PLUGIN_DIR/skills/autopilot-release/SKILL.md"
T7B_ADOPT="$PLUGIN_DIR/skills/autopilot-adopt/SKILL.md"
T7B_REL_SETTLE="$(grep -nF 'pull request, first run `/zensu:autopilot-settle` with the run id, and with the run' "$T7B_RELEASE" | head -1 | cut -d: -f1)"
T7B_REL_CMD="$(grep -nF -- '--autopilot-release --run' "$T7B_RELEASE" | head -1 | cut -d: -f1)"
T7B_ADO_SETTLE="$(grep -nF 'run `/zensu:autopilot-settle` with the run id' "$T7B_ADOPT" | head -1 | cut -d: -f1)"
T7B_ADO_CMD="$(grep -nF -- '--autopilot-adopt --run' "$T7B_ADOPT" | head -1 | cut -d: -f1)"
{ [ -n "$T7B_REL_SETTLE" ] && [ -n "$T7B_REL_CMD" ] && [ "$T7B_REL_SETTLE" -lt "$T7B_REL_CMD" ]; } || T7B_OK=false
{ [ -n "$T7B_ADO_SETTLE" ] && [ -n "$T7B_ADO_CMD" ] && [ "$T7B_ADO_SETTLE" -lt "$T7B_ADO_CMD" ]; } || T7B_OK=false
grep -qF 'release. Only a run it leaves (`NOT SETTLED`) comes back to this step.' "$T7B_RELEASE" || T7B_OK=false
grep -qF 'run whose pull request is merged; when it prints `SETTLED`, there is nothing left to adopt.' "$T7B_ADOPT" || T7B_OK=false
if [ "$T7B_OK" = true ]; then
  check "T7b /zensu:autopilot-release and /zensu:autopilot-adopt run the settle first for a run that records a pull request, ahead of their own command" PASS
else
  check "T7b settle step in the release or adopt skill (release=$T7B_REL_SETTLE<$T7B_REL_CMD adopt=$T7B_ADO_SETTLE<$T7B_ADO_CMD)" FAIL
fi

finish
