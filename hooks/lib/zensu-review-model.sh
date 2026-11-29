#!/bin/bash
set -u

die() { echo "zensu-review-model.sh: $1" >&2; exit 2; }

MODE=""
PROJECT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --resolve) MODE="resolve"; shift ;;
    --project)
      [ $# -ge 2 ] || die "--project needs a directory"
      PROJECT="$2"
      shift 2
      ;;
    *) die "unknown argument; usage: zensu-review-model.sh --resolve --project <dir>" ;;
  esac
done

[ "$MODE" = "resolve" ] || die "usage: zensu-review-model.sh --resolve --project <dir>"
[ -n "$PROJECT" ] || die "--project needs a directory"

LIB_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)" || die "cannot resolve the directory of this script"
[ -f "$LIB_DIR/zensu-config.sh" ] || die "zensu-config.sh is missing beside this script"
. "$LIB_DIR/zensu-config.sh"

zensu_review_model_resolve "$PROJECT"
