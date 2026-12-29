#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
source "$ROOT/tests/structure/lib-unit-registry.sh"
bash -n "$ROOT/hooks/ai-work-progress.sh"
node --check "$ROOT/hooks/lib/ai-work-progress-v1.js"
unit_run "$ROOT/tests/structure/ai-work-progress-v1.test.js"
unit_registry_done
