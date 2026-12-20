#!/bin/bash

_ZENSU_SETTLE_ROOT=""
_ZENSU_SETTLE_FOREIGN=false
_ZENSU_SETTLE_WORST=0

_zensu_settle_rank() {
  case "${1:-0}" in
    2) printf '8' ;;
    5) printf '7' ;;
    4) printf '6' ;;
    8) printf '5' ;;
    7) printf '4' ;;
    3) printf '3' ;;
    1) printf '2' ;;
    *) printf '0' ;;
  esac
}

_zensu_settle_note() {
  local rc="$1"
  if [ "$(_zensu_settle_rank "$rc")" -gt "$(_zensu_settle_rank "$_ZENSU_SETTLE_WORST")" ]; then
    _ZENSU_SETTLE_WORST="$rc"
  fi
}

_zensu_settle_in_root() {
  if [ "$_ZENSU_SETTLE_FOREIGN" = true ]; then
    (
      unset ZENSU_PROJECT_ROOT ZENSU_SESSION_KEY ZENSU_SESSION_CONTEXT
      CLAUDE_PROJECT_DIR="$_ZENSU_SETTLE_ROOT"
      export CLAUDE_PROJECT_DIR
      "$@"
    )
  else
    "$@"
  fi
}

_zensu_settle_same_repository() {
  local first="$1" second="$2" lib first_native second_native
  lib="$(_tdd_native_path "${CLAUDE_PLUGIN_ROOT}/hooks/lib/session-reanchor-v1.js")" || return 2
  first_native="$(_tdd_native_path "$first")" || return 2
  second_native="$(_tdd_native_path "$second")" || return 2
  MSYS2_ARG_CONV_EXCL='*' node -e '
    const reanchor = require(process.argv[1]);
    const first = reanchor.worktreeIdentity(process.argv[2]);
    const second = reanchor.worktreeIdentity(process.argv[3]);
    process.exit(first && second && first.commonDir === second.commonDir ? 0 : 1);
  ' "$lib" "$first_native" "$second_native" </dev/null 2>/dev/null
}

_zensu_settle_target() {
  local caller="$1" requested="$2" caller_physical target trimmed converted
  caller_physical="$(cd -P -- "$caller" 2>/dev/null && pwd -P)" || {
    printf 'zensu-log.sh --autopilot-settle: the project root of this session is unavailable\n' >&2
    return 2
  }
  _ZENSU_SETTLE_ROOT="$caller_physical"
  _ZENSU_SETTLE_FOREIGN=false
  [ -n "$requested" ] || return 0
  case "$requested" in
    [A-Za-z]:[\\/]*)
      converted="$(autopilot_shell_path "$requested" 2>/dev/null)" || converted=""
      if [ -z "$converted" ]; then
        printf 'zensu-log.sh --autopilot-settle: --root %s is a Windows folder that cygpath could not convert for this shell\n' "$requested" >&2
        return 2
      fi
      requested="$converted"
      ;;
  esac
  case "$requested" in
    //*|\\\\*)
      printf 'zensu-log.sh --autopilot-settle: --root needs a local folder, not the network path %s\n' "$requested" >&2
      return 2
      ;;
    /*) ;;
    *)
      printf 'zensu-log.sh --autopilot-settle: --root needs an absolute path, not %s\n' "$requested" >&2
      return 2
      ;;
  esac
  case "$requested/" in
    */./*|*/../*)
      printf 'zensu-log.sh --autopilot-settle: --root needs a path without . or .. segments, not %s\n' "$requested" >&2
      return 2
      ;;
  esac
  trimmed="$requested"
  while [ "${#trimmed}" -gt 1 ] && [ "${trimmed%/}" != "$trimmed" ]; do
    trimmed="${trimmed%/}"
  done
  if [ -L "$trimmed" ]; then
    printf 'zensu-log.sh --autopilot-settle: refused %s: it is a symbolic link; name the folder it points to\n' "$requested" >&2
    return 6
  fi
  if [ ! -d "$trimmed" ]; then
    printf 'zensu-log.sh --autopilot-settle: refused %s: it is not a directory\n' "$requested" >&2
    return 6
  fi
  target="$(cd -P -- "$trimmed" 2>/dev/null && pwd -P)" || {
    printf 'zensu-log.sh --autopilot-settle: refused %s: it cannot be entered\n' "$requested" >&2
    return 6
  }
  [ "$target" != "$caller_physical" ] || return 0
  if ! _zensu_settle_same_repository "$caller_physical" "$target"; then
    printf 'zensu-log.sh --autopilot-settle: refused %s: it is not a worktree of the repository this session works in; settle its runs from a session in that repository\n' "$requested" >&2
    return 6
  fi
  _ZENSU_SETTLE_ROOT="$target"
  _ZENSU_SETTLE_FOREIGN=true
}

_zensu_settle_event_id() {
  local run_id="$1" event digest
  event="$(RUN_ID="$run_id" node -e '
    const crypto = require("crypto");
    process.stdout.write(`pr-merged-${crypto.createHash("sha256")
      .update(String(process.env.RUN_ID)).digest("hex")}`);
  ' 2>/dev/null </dev/null)" || return 1
  digest="${event#pr-merged-}"
  [ "$event" != "$digest" ] && [ "${#digest}" -eq 64 ] || return 1
  case "$digest" in *[!0-9a-f]*) return 1 ;; esac
  printf '%s' "$event"
}

_zensu_settle_lookup() {
  local provider="$1" number="$2" dir="$3" repo_id="${4:-}" answer
  local -a selector=("$number")
  [ -z "$repo_id" ] || selector=(--repo-id "$repo_id" "$number")
  answer="$(cd -- "$dir" 2>/dev/null \
    && bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-vcs.sh" --locate-pr --provider "$provider" "${selector[@]}" </dev/null)" \
    || return 1
  printf '%s' "$answer" | NUMBER="$number" node -e '
    let text = "";
    process.stdin.on("data", chunk => { text += chunk; });
    process.stdin.on("end", () => {
      let value;
      try { value = JSON.parse(text); } catch (_) { process.exit(1); }
      if (!value || typeof value.url !== "string" || typeof value.state !== "string"
        || String(value.id) !== process.env.NUMBER || /[\s\u0000-\u001f\u007f-\u009f`]/.test(value.url)
        || !/^(OPEN|MERGED|CLOSED)$/.test(value.state)) process.exit(1);
      process.stdout.write(`${value.url}\t${value.state}`);
    });
  ' 2>/dev/null
}

_zensu_settle_lower() {
  printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]'
}

_zensu_settle_alias_repo() {
  local provider="$1" number="$2" recorded="$3" answer="$4" recorded_rest answer_rest recorded_path answer_path project
  case "$recorded" in (https://*/*) ;; (*) return 1 ;; esac
  case "$answer" in (https://*/*) ;; (*) return 1 ;; esac
  recorded_rest="${recorded#https://}"
  answer_rest="${answer#https://}"
  [ "$(_zensu_settle_lower "${recorded_rest%%/*}")" = "$(_zensu_settle_lower "${answer_rest%%/*}")" ] || return 1
  recorded_path="${recorded_rest#*/}"
  answer_path="${answer_rest#*/}"
  case "$answer_path" in (''|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  case "$provider" in
    (github)
      case "$answer_path" in (*/pull/"$number") ;; (*) return 1 ;; esac
      project="${recorded_path%/pull/"$number"}"
      ;;
    (gitlab)
      case "$answer_path" in (*/merge_requests/"$number") ;; (*) return 1 ;; esac
      case "$recorded_path" in
        (*/-/merge_requests/"$number") project="${recorded_path%/-/merge_requests/"$number"}" ;;
        (*) project="${recorded_path%/merge_requests/"$number"}" ;;
      esac
      ;;
    (*) return 1 ;;
  esac
  [ -n "$project" ] && [ "$project" != "$recorded_path" ] || return 1
  case "$project" in (*[!A-Za-z0-9._/-]*) return 1 ;; esac
  case "/$project/" in (*//*|*/./*|*/../*) return 1 ;; esac
  case "$provider" in
    (github)
      case "$project" in (*/*/*) return 1 ;; (*/*) ;; (*) return 1 ;; esac
      printf '%s' "$project"
      ;;
    (gitlab)
      case "$project" in (*/*) ;; (*) return 1 ;; esac
      case "/$project/" in (*/-/*) return 1 ;; esac
      case "$project" in (*..*) return 1 ;; esac
      printf '%s' "${project//\//%2F}"
      ;;
  esac
}

_zensu_settle_landed() {
  local run_id="$1" listing
  listing="$(_zensu_settle_in_root autopilot_settle_candidates "$_ZENSU_SETTLE_ROOT" 2>/dev/null)" || return 1
  printf '%s\n' "$listing" | awk -F '\t' -v id="$run_id" \
    '$1 == id && $2 == "CANCELLED" && $7 == "settled" { found = 1 } END { exit found ? 0 : 1 }'
}

_zensu_settle_one() {
  local session="$1" run_id="$2" stage="$3" number="$4" provider="$5" url="$6" shown="$7" workspace="$8"
  local owner="$9" pointer="${10}"
  local probe probe_text answer forge_url state event err_file message worker_line lease_line rc release_hint tab
  local owned anchored moved repo_id second
  tab="$(printf '\t')"
  if [ "$owner" = "$session" ]; then
    owned="its run record names this session as its owner"
    anchored=""
    if [ "$_ZENSU_SETTLE_FOREIGN" = true ]; then
      owned="$owned and lies in $_ZENSU_SETTLE_ROOT"
      anchored=" while this session is anchored in that folder"
    fi
    case "$pointer" in
      (designated)
        release_hint="$owned: once the user asks for it, this session cancels it through --autopilot-event --event CANCEL$anchored"
        ;;
      (unknown)
        release_hint="$owned, but its owner pointer cannot be read safely, so no cancel acts on it yet: /zensu:doctor reports that pointer as unreadable$anchored"
        ;;
      (*)
        release_hint="$owned, but no owner pointer designates it, so --autopilot-event refuses it: /zensu:autopilot-adopt repairs that pointer$anchored, and then, once the user asks for it, this session cancels it through --autopilot-event --event CANCEL"
        ;;
    esac
  else
    release_hint="/zensu:autopilot-release cancels the run"
    if [ "$_ZENSU_SETTLE_FOREIGN" = true ]; then
      release_hint="/zensu:autopilot-release, run from a session in $_ZENSU_SETTLE_ROOT, cancels the run"
    fi
  fi
  if [ "$number" = "-" ]; then
    printf 'NOT SETTLED %s — it records no pull request yet, so no merge can end it; the run is left as it is.\n' "$run_id"
    _zensu_settle_note 1
    return 0
  fi
  if [ "$provider" != github ] && [ "$provider" != gitlab ]; then
    printf 'NOT SETTLED %s — the pull request it records is not a GitHub or GitLab pull request URL this verb can check, so no settle ends it; %s.\n' "$run_id" "$release_hint"
    _zensu_settle_note 8
    return 0
  fi
  probe="$workspace"
  probe_text="$shown"
  [ "$shown" != "-" ] || probe_text="its recorded working tree, whose path carries a character this line does not echo"
  if [ ! -d "$probe" ]; then
    probe="$_ZENSU_SETTLE_ROOT"
    probe_text="$_ZENSU_SETTLE_ROOT, because the run's own working tree is gone"
  fi
  if ! answer="$(_zensu_settle_lookup "$provider" "$number" "$probe")" || [ -z "$answer" ]; then
    printf 'NOT SETTLED %s — the forge could not be asked about pull request #%s from %s; check the login of the forge CLI and run the settle again.\n' "$run_id" "$number" "$probe_text"
    _zensu_settle_note 8
    return 0
  fi
  forge_url="${answer%%"$tab"*}"
  state="${answer#*"$tab"}"
  moved=false
  if [ "$(_zensu_settle_lower "$forge_url")" != "$(_zensu_settle_lower "$url")" ]; then
    moved=unfollowed
    if repo_id="$(_zensu_settle_alias_repo "$provider" "$number" "$url" "$forge_url")"; then
      moved=foreign
      if second="$(_zensu_settle_lookup "$provider" "$number" "$probe" "$repo_id")" && [ -n "$second" ]; then
        [ "$(_zensu_settle_lower "${second%%"$tab"*}")" != "$(_zensu_settle_lower "$forge_url")" ] || moved=true
      else
        moved=unconfirmed
      fi
    fi
    case "$moved" in
      (unconfirmed)
        printf 'NOT SETTLED %s — the forge answers for %s as pull request #%s of this working tree, but the run'"'"'s %s could not be looked up to confirm it is the same pull request; check the login of the forge CLI and run the settle again, and if that address keeps failing, %s.\n' "$run_id" "$forge_url" "$number" "$url" "$release_hint"
        _zensu_settle_note 8
        return 0
        ;;
      (unfollowed)
        printf 'NOT SETTLED %s — the forge answers for %s as pull request #%s of this working tree, not for the run'"'"'s %s, and a move between these two addresses is never followed; settle it from a checkout of that repository, or, if the repository moved, %s.\n' "$run_id" "$forge_url" "$number" "$url" "$release_hint"
        _zensu_settle_note 8
        return 0
        ;;
      (foreign)
        printf 'NOT SETTLED %s — the forge answers for %s as pull request #%s of this working tree, not for the run'"'"'s %s; settle it from a checkout of that repository.\n' "$run_id" "$forge_url" "$number" "$url"
        _zensu_settle_note 8
        return 0
        ;;
    esac
  fi
  case "$state" in
    OPEN)
      printf 'NOT SETTLED %s — pull request #%s is still open; the run is left as it is.\n' "$run_id" "$number"
      _zensu_settle_note 1
      return 0
      ;;
    CLOSED)
      printf 'NOT SETTLED %s — pull request #%s was closed without a merge; %s.\n' "$run_id" "$number" "$release_hint"
      _zensu_settle_note 1
      return 0
      ;;
  esac
  event="$(_zensu_settle_event_id "$run_id")" || {
    printf 'NOT SETTLED %s — the settle event id could not be derived; the run is left as it is.\n' "$run_id"
    _zensu_settle_note 2
    return 0
  }
  err_file="$(mktemp "${TMPDIR:-/tmp}/zensu-settle-err.XXXXXXXX" 2>/dev/null)" || err_file=""
  if [ -n "$err_file" ]; then
    _zensu_settle_in_root autopilot_settle_run "$run_id" "$event" "$_ZENSU_SETTLE_ROOT" "$session" \
      "$number" "$url" 2>"$err_file"
    rc=$?
    worker_line="$(sed -n 's/^\[zensu-autopilot-state\] //p' "$err_file" 2>/dev/null \
      | grep -v '^chain liveness unchecked:' | tail -n 1)"
    lease_line="$(sed -n 's/^\[zensu-tdd-phase\] //p' "$err_file" 2>/dev/null | tail -n 1)"
    if [ "$rc" -eq 1 ]; then
      message="${lease_line:-$worker_line}"
    else
      message="${worker_line:-$lease_line}"
    fi
    if [ "$rc" -eq 0 ] || [ -z "$message" ]; then
      cat "$err_file" >&2 2>/dev/null
    else
      grep -vxF -e "[zensu-autopilot-state] $message" -e "[zensu-tdd-phase] $message" "$err_file" >&2 2>/dev/null
    fi
    rm -f -- "$err_file"
  else
    _zensu_settle_in_root autopilot_settle_run "$run_id" "$event" "$_ZENSU_SETTLE_ROOT" "$session" \
      "$number" "$url"
    rc=$?
    message=""
  fi
  if [ "$rc" -ne 0 ] && _zensu_settle_landed "$run_id"; then
    printf 'zensu-log.sh --autopilot-settle: the settle of %s landed, then the project lease reported a fault (exit %s)%s\n' \
      "$run_id" "$rc" "${message:+: $message}" >&2
    rc=0
  fi
  if [ "$rc" -eq 0 ]; then
    if [ "$moved" = true ]; then
      printf 'SETTLED %s — pull request #%s is merged; the forge now names it %s instead of the recorded %s; the run is now CANCELLED and holds no working tree.\n' "$run_id" "$number" "$forge_url" "$url"
    else
      printf 'SETTLED %s — pull request #%s is merged; the run is now CANCELLED and holds no working tree.\n' "$run_id" "$number"
    fi
    return 0
  fi
  if [ "$rc" -eq 1 ]; then
    [ -n "$message" ] || message="the project lease could not be taken"
    printf 'NOT SETTLED %s — %s; run the settle again.\n' "$run_id" "${message%.}"
    _zensu_settle_note 5
    return 0
  fi
  [ -n "$message" ] || message="the run record could not be updated (exit $rc)"
  printf 'NOT SETTLED %s — %s.\n' "$run_id" "${message%.}"
  case "$rc" in
    3|4|5|7) _zensu_settle_note "$rc" ;;
    *) _zensu_settle_note 2 ;;
  esac
  return 0
}

autopilot_settle_cli() {
  local caller="$1" session="$2" run_filter="$3" requested_root="$4"
  local listing rc=0 found=false pending_count=0 doctor_hint
  local -a ids=() stages=() numbers=() providers=() urls=() settled=() shown_paths=() workspaces=() owners=() pointers=()
  local id stage pending number provider url mark shown workspace owner pointer index
  _ZENSU_SETTLE_WORST=0
  if [ -n "$run_filter" ] && ! autopilot_run_id_ok "$run_filter"; then
    printf 'zensu-log.sh --autopilot-settle: --run needs a run id, not %s\n' "$run_filter" >&2
    return 2
  fi
  _zensu_settle_target "$caller" "$requested_root" || return $?
  listing="$(_zensu_settle_in_root autopilot_settle_candidates "$_ZENSU_SETTLE_ROOT")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    doctor_hint="/zensu:doctor names the cause"
    if [ "$_ZENSU_SETTLE_FOREIGN" = true ]; then
      doctor_hint="/zensu:doctor, run from a session in that folder, names the cause"
    fi
    printf 'zensu-log.sh --autopilot-settle: the Autopilot run state in %s could not be read safely (exit %s); %s\n' "$_ZENSU_SETTLE_ROOT" "$rc" "$doctor_hint" >&2
    return 2
  fi
  while IFS="$(printf '\t')" read -r id stage pending number provider url mark shown workspace owner pointer; do
    [ -n "$id" ] || continue
    ids+=("$id"); stages+=("$stage"); numbers+=("$number"); providers+=("$provider")
    urls+=("$url"); settled+=("$mark"); shown_paths+=("$shown"); workspaces+=("$workspace"); owners+=("$owner")
    pointers+=("$pointer")
  done <<EOF
$listing
EOF
  index=0
  while [ "$index" -lt "${#ids[@]}" ]; do
    id="${ids[$index]}"
    stage="${stages[$index]}"
    if [ -n "$run_filter" ] && [ "$id" != "$run_filter" ]; then
      index=$((index + 1))
      continue
    fi
    found=true
    case "$stage" in
      DONE|CANCELLED)
        if [ -n "$run_filter" ]; then
          if [ "${settled[$index]}" = settled ]; then
            printf 'SETTLED %s — already settled; pull request #%s was merged and the run is CANCELLED.\n' "$id" "${numbers[$index]}"
          else
            printf 'NOT SETTLED %s — it already ended as %s, so there is nothing to settle.\n' "$id" "$stage"
            _zensu_settle_note 3
          fi
        fi
        ;;
      *)
        pending_count=$((pending_count + 1))
        _zensu_settle_one "$session" "$id" "$stage" "${numbers[$index]}" "${providers[$index]}" \
          "${urls[$index]}" "${shown_paths[$index]}" "${workspaces[$index]}" "${owners[$index]}" "${pointers[$index]}"
        ;;
    esac
    index=$((index + 1))
  done
  if [ -n "$run_filter" ] && [ "$found" = false ]; then
    printf 'NOT SETTLED %s — %s holds no Autopilot run of that id.\n' "$run_filter" "$_ZENSU_SETTLE_ROOT"
    return 3
  fi
  if [ -z "$run_filter" ] && [ "$pending_count" -eq 0 ]; then
    printf 'NOTHING TO SETTLE — %s holds no unfinished Autopilot run.\n' "$_ZENSU_SETTLE_ROOT"
  fi
  return "$_ZENSU_SETTLE_WORST"
}
