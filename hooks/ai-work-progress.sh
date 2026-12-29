#!/bin/bash
set -u

_zensu_progress_skip() {
  cat >/dev/null 2>&1
  exit 0
}

_zensu_progress_captured() {
  local dir entry pointer blank=$' \t'
  [ -n "${1-}" ] && cd -P -- "$1" >/dev/null 2>&1 || return 1
  dir="$PWD"
  while :; do
    entry="${dir%/}/.git"
    if [ -f "$entry" ]; then
      pointer=""
      IFS= read -r -n 4096 pointer 2>/dev/null < "$entry"
      pointer="${pointer%$'\r'}"
      case "$pointer" in
        gitdir:*)
          pointer="${pointer#gitdir:}"
          pointer="${pointer#"${pointer%%[!$blank]*}"}"
          pointer="${pointer%"${pointer##*[!$blank]}"}"
          ;;
        *) pointer="" ;;
      esac
      case "$pointer" in
        '') entry="" ;;
        /*|[A-Za-z]:*) entry="$pointer" ;;
        *) entry="${dir%/}/$pointer" ;;
      esac
    fi
    if [ -n "$entry" ] && [ -f "$entry/HEAD" ]; then
      [ -d "$entry/zensu-ai-work-v1" ]
      return
    fi
    case "$dir" in
      /?*) dir="${dir%/*}"; dir="${dir:-/}" ;;
      *) return 1 ;;
    esac
  done
}

_ZENSU_EXECUTED_PLUGIN_ROOT="$(cd "${0%/*}/.." 2>/dev/null && pwd -P)" || _zensu_progress_skip
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
  _ZENSU_DECLARED_PLUGIN_ROOT="$(cd -P -- "$CLAUDE_PLUGIN_ROOT" 2>/dev/null && pwd -P)" || _zensu_progress_skip
  [ "$_ZENSU_DECLARED_PLUGIN_ROOT" = "$_ZENSU_EXECUTED_PLUGIN_ROOT" ] || _zensu_progress_skip
fi
_zensu_progress_captured "$PWD" || _zensu_progress_captured "${CLAUDE_PROJECT_DIR:-}" || _zensu_progress_skip
command -v node >/dev/null 2>&1 || _zensu_progress_skip

(
  cd -P -- "$_ZENSU_EXECUTED_PLUGIN_ROOT/hooks/lib" 2>/dev/null || exit 0
  node ./ai-work-progress-v1.js hook
) >/dev/null 2>&1
exit 0
