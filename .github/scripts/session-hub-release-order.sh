#!/bin/bash
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

PLM_TAG="$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1 || true)"
if [ -z "$PLM_TAG" ]; then
  echo "::error::no Zensu release tag vX.Y.Z exists; release Zensu first, then the companion"
  exit 1
fi
FEED_FILES="hooks/usage-feed.ts hooks/usage-feed-contract.json"
FEED_SHIPPED=0
for file in $FEED_FILES; do
  if git cat-file -e "$PLM_TAG:$file" 2>/dev/null; then
    FEED_SHIPPED=$((FEED_SHIPPED + 1))
  fi
done
case "$FEED_SHIPPED" in
  (0)
    FEED_STATE="ships no usage feed of its own"
    ;;
  (2)
    for file in $FEED_FILES; do
      if ! git show "$PLM_TAG:$file" 2>/dev/null | cmp -s - "plugins/session-hub/$file"; then
        echo "::error::plugins/session-hub/$file differs from $file in the newest Zensu release $PLM_TAG, so an installed Zensu would write the usage feed by another rule; release Zensu first, then the companion"
        exit 1
      fi
    done
    FEED_STATE="ships this companion's usage feed byte for byte"
    ;;
  (*)
    echo "::error::the newest Zensu release $PLM_TAG ships only one of $FEED_FILES, so whether an installed Zensu writes the usage feed cannot be judged; release Zensu with both files or with neither, then the companion"
    exit 1
    ;;
esac
if ! git cat-file -e "$PLM_TAG:hooks/user-prompt-session-hub-takeover-notice.sh" 2>/dev/null; then
  echo "::error::the newest Zensu release $PLM_TAG ships no takeover notice for /session-hub:session-trail; release Zensu first, then the companion"
  exit 1
fi
if ! git cat-file -e "$PLM_TAG:skills/autopilot-settle/SKILL.md" 2>/dev/null; then
  echo "::error::the newest Zensu release $PLM_TAG ships no /zensu:autopilot-settle, which /session-hub:session-trail names for an Autopilot run that records a pull request; release Zensu first, then the companion"
  exit 1
fi
echo "Zensu $PLM_TAG $FEED_STATE, its takeover notice and /zensu:autopilot-settle."
