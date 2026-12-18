#!/bin/bash

_ZENSU_LINKED_SESSION_LIB_DIR="$(case "${BASH_SOURCE[0]}" in (*/*) cd "${BASH_SOURCE[0]%/*}/" ;; esac && pwd -P)"
declare -F zensu_linked_session_state >/dev/null 2>&1 \
  || source "$_ZENSU_LINKED_SESSION_LIB_DIR/zensu-config.sh"
declare -F zensu_write_session_marker >/dev/null 2>&1 \
  || source "$_ZENSU_LINKED_SESSION_LIB_DIR/zensu-marker-write.sh"
declare -F zensu_supervise >/dev/null 2>&1 \
  || { [ -f "$_ZENSU_LINKED_SESSION_LIB_DIR/zensu-supervise.sh" ] && [ ! -L "$_ZENSU_LINKED_SESSION_LIB_DIR/zensu-supervise.sh" ] \
    && source "$_ZENSU_LINKED_SESSION_LIB_DIR/zensu-supervise.sh" 2>/dev/null; }

_zensu_linked_session_write() {
  local project_dir="$1" marker="$2" line="$3"
  ( zensu_write_session_marker zensu-linked-session.sh "$project_dir" "$marker" "$line" ) >/dev/null 2>&1
}

_zensu_linked_session_cache_writable() {
  local project_dir="$1" marker="$2" state_dir
  state_dir="$(dirname "$marker")"
  zensu_tdd_mode_state_linked "$project_dir" "$marker" && return 1
  mkdir -p -m 700 "$state_dir" 2>/dev/null || { [ -d "$state_dir" ] && [ ! -L "$state_dir" ]; } || return 1
  [ -w "$state_dir" ] && [ -x "$state_dir" ]
}

_zensu_linked_session_previous_key() {
  local session_key="$1" previous_key="$2"
  [ -n "$previous_key" ] && [ "$previous_key" != "$session_key" ] \
    && declare -F zensu_session_key_canonical >/dev/null 2>&1 \
    && zensu_session_key_canonical "$previous_key"
}

_zensu_linked_session_absent() {
  [ -n "$1" ] && [ ! -e "$1" ] && [ ! -L "$1" ]
}

_zensu_linked_session_carry_value() {
  local project_dir="$1" target="$2" field="$3" state="$4" value
  case "$state" in
    (released) value=auto ;;
    (''|none|*[!abcdefghijklmnopqrstuvwxyz]*) return 0 ;;
    (*) value="$state" ;;
  esac
  _zensu_linked_session_write "$project_dir" "$target" "{\"$field\":\"$value\"}"
}

_zensu_linked_session_carry() {
  local project_dir="$1" session_key="$2" previous_key="$3" target
  target="$(zensu_delivery_route_marker_path "$project_dir" "$session_key")" \
    && _zensu_linked_session_absent "$target" \
    && _zensu_linked_session_carry_value "$project_dir" "$target" route \
      "$(zensu_delivery_route_marker_state "$project_dir" "$previous_key")"
  target="$(zensu_tdd_mode_marker_path "$project_dir" "$session_key")" \
    && _zensu_linked_session_absent "$target" \
    && _zensu_linked_session_carry_value "$project_dir" "$target" mode \
      "$(zensu_tdd_mode_marker_state "$project_dir" "$previous_key")"
  target="$(zensu_full_suite_marker_path "$project_dir" "$session_key")" \
    && _zensu_linked_session_absent "$target" \
    && _zensu_linked_session_carry_value "$project_dir" "$target" runner \
      "$(zensu_full_suite_marker_state "$project_dir" "$previous_key")"
  return 0
}

_zensu_linked_session_carry_lineage() {
  local project_dir="$1" session_key="$2" previous_key="$3" marker="$4" inherited
  [ "$(zensu_linked_session_state "$project_dir" "$previous_key")" = linked ] || return 1
  if [ "$(zensu_inherited_route_state "$project_dir" "$previous_key")" = build ]; then
    inherited="$(zensu_inherited_route_marker_path "$project_dir" "$session_key")" || return 1
    _zensu_linked_session_absent "$inherited" \
      && _zensu_linked_session_write "$project_dir" "$inherited" '{"route":"build"}'
    [ "$(zensu_inherited_route_state "$project_dir" "$session_key")" = build ] || return 1
  fi
  _zensu_linked_session_write "$project_dir" "$marker" '{"state":"linked"}'
  [ "$(zensu_linked_session_state "$project_dir" "$session_key")" = linked ]
}

_zensu_linked_session_carry_all() {
  local project_dir="$1" session_key="$2" rest="$3," marker="$4" previous_key lineage=""
  [ -n "$marker" ] || lineage=-
  while [ -n "$rest" ]; do
    previous_key="${rest%%,*}"
    rest="${rest#*,}"
    _zensu_linked_session_previous_key "$session_key" "$previous_key" || continue
    _zensu_linked_session_carry "$project_dir" "$session_key" "$previous_key"
    [ -z "$lineage" ] || continue
    case "$(zensu_linked_session_state "$project_dir" "$previous_key")" in
      (linked) lineage="$previous_key" ;;
      (none) lineage=- ;;
    esac
  done
  [ -n "$lineage" ] && [ "$lineage" != - ] \
    && _zensu_linked_session_carry_lineage "$project_dir" "$session_key" "$lineage" "$marker"
}

_zensu_linked_parent_route_is_build() {
  local parent_root="$1" parent_key="$2" key="$2" rest="${3:-},"
  while :; do
    case "$(zensu_delivery_route_marker_state "$parent_root" "$key")" in
      (build) return 0 ;;
      (none) [ "$(zensu_inherited_route_state "$parent_root" "$key")" = build ] && return 0 ;;
      (*) return 1 ;;
    esac
    key=""
    while [ -z "$key" ]; do
      [ -n "$rest" ] || return 1
      key="${rest%%,*}"
      rest="${rest#*,}"
      _zensu_linked_session_previous_key "$parent_key" "$key" || key=""
    done
  done
}

zensu_linked_session_pending() {
  local project_dir="${1:-}" session_key="${2:-}"
  [ -n "$project_dir" ] && [ -n "$session_key" ] && [ -n "${CLAUDE_CODE_HOST_SESSION_ID:-}" ] || return 1
  case "$(zensu_linked_session_state "$project_dir" "$session_key")" in
    (linked|none) return 1 ;;
  esac
  command -v node >/dev/null 2>&1
}

zensu_linked_session_carry_markers() {
  local project_dir="${1:-}" session_key="${2:-}" session_id="${3:-}" budget="${4:-}" marker answer previous_keys
  case "$budget" in
    (''|*[!0-9]*) return 0 ;;
  esac
  [ "${#budget}" -le 6 ] && [ -n "$session_id" ] && zensu_linked_session_pending "$project_dir" "$session_key" || return 0
  marker="$(zensu_linked_session_marker_path "$project_dir" "$session_key")" \
    && _zensu_linked_session_cache_writable "$project_dir" "$marker" || return 0
  answer="$(_zensu_linked_session_answer "$project_dir" "$session_id" "$budget")" || return 0
  IFS=$'\t' read -r _ _ _ _ _ _ previous_keys _ <<<"$answer"
  _zensu_linked_session_carry_all "$project_dir" "$session_key" "${previous_keys:-}" ""
  return 0
}

_zensu_linked_session_deadline_action() {
  return 124
}

_zensu_linked_session_answer() {
  local project_dir="$1" session_id="$2" budget="${3:-}"
  if [ -z "$budget" ]; then
    ZENSU_LINKED_SESSION_ID="$session_id" ZENSU_LINKED_PROJECT_ROOT="$project_dir" \
      node "$_ZENSU_LINKED_SESSION_LIB_DIR/linked-session-v1.js" 2>/dev/null
    return $?
  fi
  [ "$budget" -gt 0 ] && declare -F zensu_supervise >/dev/null 2>&1 || return 124
  ZENSU_LINKED_SESSION_ID="$session_id" ZENSU_LINKED_PROJECT_ROOT="$project_dir" \
    zensu_supervise _zensu_linked_session_deadline_action "$budget" "" \
    node "$_ZENSU_LINKED_SESSION_LIB_DIR/linked-session-v1.js" </dev/null 2>/dev/null
}

zensu_linked_session_resolve() {
  local project_dir="${1:-}" session_key="${2:-}" session_id="${3:-}" budget="${4:-}"
  local state marker inherited answer rc kind parent_root parent_key repository turn previous_keys parent_previous_keys
  [ -n "$project_dir" ] && [ -n "$session_key" ] || { echo "none"; return 0; }
  state="$(zensu_linked_session_state "$project_dir" "$session_key")"
  case "$state" in
    (linked|none) echo "$state"; return 0 ;;
  esac
  marker="$(zensu_linked_session_marker_path "$project_dir" "$session_key")" || { echo "none"; return 0; }
  if [ -z "${CLAUDE_CODE_HOST_SESSION_ID:-}" ] || [ -z "$session_id" ] || ! command -v node >/dev/null 2>&1 \
    || ! _zensu_linked_session_cache_writable "$project_dir" "$marker"; then
    echo "none"
    return 0
  fi
  case "$budget" in
    (*[!0-9]*) budget=0 ;;
  esac
  [ "${#budget}" -le 6 ] || budget=0
  answer="$(_zensu_linked_session_answer "$project_dir" "$session_id" "$budget")"
  rc=$?
  if [ "$rc" -eq 124 ]; then
    echo "deferred"
    return 0
  fi
  [ "$rc" -eq 0 ] || answer=""
  IFS=$'\t' read -r kind _ parent_root parent_key repository turn previous_keys parent_previous_keys <<<"$answer"
  if _zensu_linked_session_carry_all "$project_dir" "$session_key" "$previous_keys" "$marker"; then
    echo "linked"
    return 0
  fi
  case "$kind" in
    (linked)
      if [ "$repository" = same ] && [ "$parent_root" != - ] && [ "$parent_key" != - ] \
        && _zensu_linked_parent_route_is_build "$parent_root" "$parent_key" "$parent_previous_keys"; then
        inherited="$(zensu_inherited_route_marker_path "$project_dir" "$session_key")" \
          && _zensu_linked_session_write "$project_dir" "$inherited" '{"route":"build"}'
      fi
      _zensu_linked_session_write "$project_dir" "$marker" '{"state":"linked"}'
      if [ "$(zensu_linked_session_state "$project_dir" "$session_key")" != linked ]; then
        echo "none"
      elif [ "$state" = absent ] && [ "$turn" = first ]; then
        echo "fresh-linked"
      else
        echo "linked"
      fi
      ;;
    (unresolved)
      if [ "$state" = absent ]; then
        _zensu_linked_session_write "$project_dir" "$marker" '{"state":"unresolved"}'
      else
        _zensu_linked_session_write "$project_dir" "$marker" '{"state":"none"}'
      fi
      echo "unresolved"
      ;;
    (*)
      _zensu_linked_session_write "$project_dir" "$marker" '{"state":"none"}'
      echo "none"
      ;;
  esac
}
