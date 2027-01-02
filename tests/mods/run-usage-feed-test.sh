#!/bin/bash
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
STAGE="$(mktemp -d -t usage-feed-test-XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$ROOT/plugins/session-hub" "$STAGE/session-hub"
mkdir -p "$STAGE/session-hub/tests"
cp "$ROOT/tests/mods/usage-feed.test.ts" "$STAGE/session-hub/tests/usage-feed.test.ts"
claude plugin test "$STAGE/session-hub"
