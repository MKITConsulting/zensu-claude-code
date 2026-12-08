#!/bin/bash
set -u
unset CLAUDE_CODE_HOST_SESSION_ID CLAUDE_CODE_ACCOUNT_UUID CLAUDE_CODE_ORGANIZATION_UUID ZENSU_CCD_STORE ZENSU_CCD_EXTRA_STORES 2>/dev/null || true

# zensu-doctor-home-exempt: this suite never RUNS the doctor. It greps
# skills/doctor/SKILL.md for the wrapper invocation line, so no renderer
# process is started and no HOME is resolved.
# Structure test for /zensu:verify-feature.
# Pins the public command, self-contained browser loop,
# credential-blind auth contract, evidence/verdict gates, playwright-cli command set,
# plugin registration, and user-facing documentation. No browser or network is launched.

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
SKILL_DIR="$PLUGIN_DIR/skills/verify-feature"
SKILL_MD="$SKILL_DIR/SKILL.md"
BROWSER_MD="$SKILL_DIR/rules/browser-verification.md"
SETUP_MD="$SKILL_DIR/rules/setup.md"
REPORT_MD="$SKILL_DIR/rules/report.md"
CONSENT_MODULE="$PLUGIN_DIR/hooks/lib/verify-consent-v1.js"
FLOOR_MODULE="$PLUGIN_DIR/hooks/lib/verify-navigation-floor-v1.js"
BROWSER_CONFIG="$PLUGIN_DIR/scripts/verify-browser-config.js"
PLUGIN_JSON="$PLUGIN_DIR/.claude-plugin/plugin.json"
README_MD="$PLUGIN_DIR/README.md"
HELP_MD="$PLUGIN_DIR/skills/zensu-help/SKILL.md"
DOCTOR_SH="$PLUGIN_DIR/hooks/lib/zensu-doctor.sh"
DOCTOR_REPORT="$PLUGIN_DIR/hooks/lib/zensu-doctor-report.js"
DOCTOR_SKILL="$PLUGIN_DIR/skills/doctor/SKILL.md"
AUTOPILOT_SKILL="$PLUGIN_DIR/skills/autopilot/SKILL.md"
AUTOPILOT_AUTH="$PLUGIN_DIR/skills/autopilot/rules/auth.md"
AUTOPILOT_CONFIG="$PLUGIN_DIR/skills/autopilot/rules/config.md"

PASS=0; FAIL=0
check() {
  local label="$1" cond="$2"
  if [ "$cond" = "PASS" ]; then echo "  PASS  $label"; PASS=$((PASS+1));
  else echo "  FAIL  $label"; FAIL=$((FAIL+1)); fi
}

for f in "$SKILL_MD" "$BROWSER_MD" "$SETUP_MD" "$REPORT_MD" "$CONSENT_MODULE" "$FLOOR_MODULE" "$BROWSER_CONFIG" \
  "$PLUGIN_JSON" "$README_MD" "$HELP_MD" "$DOCTOR_SH" "$DOCTOR_REPORT" "$DOCTOR_SKILL" \
  "$AUTOPILOT_SKILL" "$AUTOPILOT_AUTH" "$AUTOPILOT_CONFIG"; do
  if [ ! -f "$f" ]; then
    check "P0 required file exists: $f" FAIL
    echo "----"
    echo "test-verify-feature-skill: $PASS PASS / $FAIL FAIL"
    exit 1
  fi
done
check "P0 all skill, consent-gate, registration, and documentation files exist" PASS

SKILL_FLAT="$(tr '\n' ' ' < "$SKILL_MD" | tr -s ' ')"
BROWSER_FLAT="$(tr '\n' ' ' < "$BROWSER_MD" | tr -s ' ')"
SETUP_FLAT="$(tr '\n' ' ' < "$SETUP_MD" | tr -s ' ')"
README_FLAT="$(tr '\n' ' ' < "$README_MD" | tr -s ' ')"

CONSENT_FACTS="$(node -e '
  const mod = require(process.argv[1]);
  process.stdout.write([mod.PLAYWRIGHT_CLI_SOURCE_VERSION, mod.SESSION_PREFIX, mod.SESSION_ENV].map((value) => String(value || "")).join("|"));
' "$CONSENT_MODULE" 2>/dev/null)"
IFS='|' read -r PW_MEASURED CONSENT_SESSION_PREFIX CONSENT_SESSION_ENV <<<"$CONSENT_FACTS"
if [ -n "${PW_MEASURED:-}" ] && [ -n "${CONSENT_SESSION_PREFIX:-}" ] && [ -n "${CONSENT_SESSION_ENV:-}" ]; then
  check "P0a the consent module yields its measured playwright-cli version ($PW_MEASURED), session prefix and session variable" PASS
else
  check "P0a the consent module yields its measured playwright-cli version, session prefix and session variable (facts=$CONSENT_FACTS)" FAIL
fi
PW_STUB_BIN="$(mktemp -d "${TMPDIR:-/tmp}/zensu-vfs-cli.XXXXXX")" || { echo "FATAL: fixture"; exit 2; }
trap 'rm -rf -- "$PW_STUB_BIN"' EXIT
mkdir -p "$PW_STUB_BIN/node_modules/@playwright/cli"
printf '#!/bin/sh\nexit 0\n' > "$PW_STUB_BIN/playwright-cli"
chmod 755 "$PW_STUB_BIN/playwright-cli"
printf '{"name":"@playwright/cli","version":"%s"}\n' "${PW_MEASURED:-}" > "$PW_STUB_BIN/node_modules/@playwright/cli/package.json"
PW_STUB_READ="$(PATH="$PW_STUB_BIN:$PATH" node -e 'const v = require(process.argv[1]).installedVersion(process.env); process.stdout.write(v.source + " " + v.version)' "$PLUGIN_DIR/hooks/lib/playwright-cli-version-v1.js" 2>/dev/null)"
if [ -n "${PW_MEASURED:-}" ] && [ "$PW_STUB_READ" = "manifest $PW_MEASURED" ]; then
  check "P0b the stub playwright-cli every --check-policy call puts first on PATH reads as the measured version ($PW_MEASURED)" PASS
else
  check "P0b the stub playwright-cli every --check-policy call puts first on PATH reads as the measured version (got: ${PW_STUB_READ:-<none>})" FAIL
fi

# P1 — public identity and auto-trigger language.
grep -qxF '# /zensu:verify-feature' "$SKILL_MD" \
  && check "P1a namespaced H1 is /zensu:verify-feature" PASS \
  || check "P1a namespaced H1 is /zensu:verify-feature" FAIL
grep -qE '^name: *verify-feature *$' "$SKILL_MD" \
  && check "P1b frontmatter name is verify-feature" PASS \
  || check "P1b frontmatter name is verify-feature" FAIL
if grep -qiF 'test a feature live' "$SKILL_MD" && grep -qiF 'worktree' "$SKILL_MD" && grep -qiF 'end-to-end smoke check' "$SKILL_MD"; then
  check "P1c frontmatter recognizes live, worktree, and E2E verification intent" PASS
else
  check "P1c frontmatter recognizes live, worktree, and E2E verification intent" FAIL
fi
if grep -rqF '# /zensu:test-worktree' "$SKILL_DIR" || grep -rqE '^name: *test-worktree *$' "$SKILL_DIR"; then
  check "P1d old test-worktree name is not exposed as a command" FAIL
else
  check "P1d old test-worktree name is not exposed as a command" PASS
fi

# P2 — live verification scope and matrix completeness.
if grep -qF -- '--mode=local' "$SKILL_MD" && grep -qF 'deployed code' "$SKILL_MD" && grep -qF 'current worktree' "$SKILL_MD"; then
  check "P2a local and remote targets are explicit" PASS
else
  check "P2a local and remote targets are explicit" FAIL
fi
if grep -qF 'P0/P1/P2' "$SKILL_MD" && grep -qF 'completeness-critic' "$SKILL_MD" && grep -qF 'diff' "$SKILL_MD"; then
  check "P2b matrix is diff-grounded, prioritized, and completeness-checked" PASS
else
  check "P2b matrix is diff-grounded, prioritized, and completeness-checked" FAIL
fi
if grep -qF 'An autopilot recipe is not automatically safe' "$SKILL_MD" && grep -qF 'explicit scoped `down` command' "$SKILL_MD" && grep -qF 'Record why the candidate was rejected' <<<"$SKILL_FLAT"; then
  check "P2d autopilot config is accepted only with a verification-safe lifecycle" PASS
else
  check "P2d autopilot config is accepted only with a verification-safe lifecycle" FAIL
fi
if grep -qF 'standalone Bash invocation, byte-for-byte' "$SKILL_MD" \
  && grep -qF 'Do not combine it with semicolons, `&&`, pipes' "$SKILL_MD"; then
  check "P2e configured teardown runs as an exact standalone Bash command" PASS
else
  check "P2e configured teardown runs as an exact standalone Bash command" FAIL
fi
if grep -qF 'Report only.' "$SKILL_MD" && grep -qF '/zensu:cover' "$SKILL_MD" && grep -qF '/zensu:autopilot' "$SKILL_MD"; then
  check "P2c live proof is separated from fixes, durable tests, and autopilot" PASS
else
  check "P2c live proof is separated from fixes, durable tests, and autopilot" FAIL
fi

# P3 — browser loop is bundled and requires all evidence planes.
if grep -qF 'rules/browser-verification.md' "$SKILL_MD"; then
  check "P3a skill loads its bundled browser verification rules" PASS
else
  check "P3a skill loads its bundled browser verification rules" FAIL
fi
TABLE_VERDICT="$(node -e '
  const fs = require("node:fs");
  const mod = require(process.argv[2]);
  const allowed = mod.ALLOWED_COMMANDS || {};
  const text = fs.readFileSync(process.argv[1], "utf8");
  const start = text.indexOf("## 0. The command set on a `zensu-verify` session");
  const end = start === -1 ? -1 : text.indexOf("\n## ", start + 1);
  if (start === -1 || end === -1) { process.stdout.write("command-set section not found"); process.exit(1); }
  const section = text.slice(start, end);
  const spans = (cell) => Array.from(cell.matchAll(/`([^`]+)`/g), (match) => match[1]);
  const flagsOf = (part) => spans(part).filter((span) => span.startsWith("--")).map((span) => span.slice(2).split(/[=\s<]/)[0]);
  const documented = new Map();
  const problems = [];
  for (const line of section.split("\n")) {
    if (!line.startsWith("|")) continue;
    const cells = line.split("|").slice(1, -1).map((cell) => cell.trim());
    if (cells.length !== 3 || cells[0] === "Purpose" || /^-+$/.test(cells[0])) continue;
    const rowCommands = [];
    for (const span of spans(cells[1])) {
      const name = span.split(/\s+/)[0];
      if (name === "clear-*") {
        for (const other of rowCommands.slice()) if (other.startsWith("set-")) rowCommands.push("clear-" + other.slice(4));
      } else {
        rowCommands.push(name);
      }
    }
    for (const name of rowCommands) {
      if (documented.has(name)) problems.push(name + " is listed twice");
      documented.set(name, new Set());
    }
    for (const segment of cells[2].split(";")) {
      const colon = segment.indexOf(":");
      if (colon === -1) {
        if (flagsOf(segment).length > 0) problems.push("a flag is documented without its command");
        continue;
      }
      const flags = flagsOf(segment.slice(colon + 1));
      for (const owner of spans(segment.slice(0, colon))) {
        if (!rowCommands.includes(owner)) { problems.push(owner + " has flags documented outside its row"); continue; }
        for (const flag of flags) documented.get(owner).add(flag);
      }
    }
  }
  const keys = Object.keys(allowed);
  if (keys.length === 0) problems.push("the module exports no commands");
  for (const key of keys) {
    if (!documented.has(key)) { problems.push(key + " is missing from the table"); continue; }
    const expected = Array.from(allowed[key]).sort().join(",");
    const got = Array.from(documented.get(key)).sort().join(",");
    if (expected !== got) problems.push(key + " flags differ: table [" + got + "] module [" + expected + "]");
  }
  for (const name of documented.keys()) {
    if (!Object.prototype.hasOwnProperty.call(allowed, name)) problems.push(name + " is not a gate command");
  }
  if (problems.length > 0) { process.stdout.write(problems.join("; ")); process.exit(1); }
  process.stdout.write(String(keys.length));
' "$BROWSER_MD" "$CONSENT_MODULE" 2>&1)"
TABLE_RC=$?
if [ "$TABLE_RC" = "0" ] && [ -n "$TABLE_VERDICT" ]; then
  check "P3f the browser rule command table names exactly the gate's $TABLE_VERDICT commands, each with its own flags" PASS
else
  check "P3f the browser rule command table names exactly the gate's commands, each with its own flags ($TABLE_VERDICT)" FAIL
fi
DENY_VERDICT="$(node -e '
  const fs = require("node:fs");
  const mod = require(process.argv[2]);
  const allowed = mod.ALLOWED_COMMANDS || {};
  const text = fs.readFileSync(process.argv[1], "utf8");
  const start = text.indexOf("Everything else is");
  const end = start === -1 ? -1 : text.indexOf("Never re-issue a denied call", start);
  if (start === -1 || end === -1) { process.stdout.write("deny list not found"); process.exit(1); }
  const listed = new Set(Array.from(text.slice(start, end).matchAll(/`([^`]+)`/g), (match) => match[1]));
  const problems = [];
  const commands = ["eval", "run-code", "delete-data", "route", "request", "network-state-set", "upload", "drop", "pdf",
    "attach", "detach", "install", "install-browser", "close-all", "kill-all"];
  for (const name of commands) {
    if (!listed.has(name)) problems.push(name + " is not in the deny list");
    if (Object.prototype.hasOwnProperty.call(allowed, name)) problems.push(name + " is a gate command");
  }
  const gateFlags = Object.values(allowed).flatMap((list) => Array.from(list));
  for (const flag of ["filename", "persistent", "profile"]) {
    if (!listed.has("--" + flag)) problems.push("--" + flag + " is not in the deny list");
    if (gateFlags.includes(flag)) problems.push("--" + flag + " is a gate flag");
  }
  const family = /cookie|storage|state|route|request-|response-|network-|video|trac|record|pdf|upload|eval|run-code|install|attach|detach|delete|kill|close-all/;
  for (const key of Object.keys(allowed)) {
    if (family.test(key)) problems.push(key + " belongs to a denied family");
  }
  if (problems.length > 0) { process.stdout.write(problems.join("; ")); process.exit(1); }
' "$BROWSER_MD" "$CONSENT_MODULE" 2>&1)"
DENY_RC=$?
if [ "$DENY_RC" = "0" ]; then
  check "P3g the deny list names every denied command and flag, and none of them is a gate command" PASS
else
  check "P3g the deny list names every denied command and flag, and none of them is a gate command ($DENY_VERDICT)" FAIL
fi
if grep -qF '`--json`, `--raw`, `--help` and `--version` are accepted on every command.' "$BROWSER_MD" \
  && grep -qF 'A flag given twice is denied too.' "$BROWSER_MD" \
  && grep -qF 'Run each call as its own plain Bash command on the main thread: exactly one `playwright-cli` call per Bash command, with no other command, operator, pipe, substitution, wrapper or package launcher around it. Quote an argument that carries `?`, `*`, `[` or `{`, or that starts with `~` or `=`.' <<<"$BROWSER_FLAT"; then
  check "P3h harmless flags, repeated flags, and plain main-thread calls are pinned in the browser rule" PASS
else
  check "P3h harmless flags, repeated flags, and plain main-thread calls are pinned in the browser rule" FAIL
fi
DOLLAR_RULE='Single-quote an argument that carries `$`: double quotes do not help'
if grep -qF "$DOLLAR_RULE" <<<"$BROWSER_FLAT" && grep -qF "$DOLLAR_RULE" <<<"$SKILL_FLAT"; then
  check "P3i the browser rule and the skill both state that an argument carrying \$ is single-quoted" PASS
else
  check "P3i the browser rule and the skill both state that an argument carrying \$ is single-quoted" FAIL
fi
DOLLAR_EXCEPTION='the gate reads a `$` outside single quotes as an expansion it cannot judge unless whitespace, the end of the command or a closing double quote follows it'
if grep -qF "$DOLLAR_EXCEPTION" <<<"$BROWSER_FLAT" && grep -qF "$DOLLAR_EXCEPTION" <<<"$SKILL_FLAT" \
  && ! grep -qF 'that whitespace or the end of the command does not follow' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'that whitespace or the end of the command does not follow' <<<"$SKILL_FLAT"; then
  check "P3k the browser rule and the skill both exempt a \$ before a closing double quote from the expansion rule" PASS
else
  check "P3k the browser rule and the skill both exempt a \$ before a closing double quote from the expansion rule" FAIL
fi
AUTOPILOT_CONFIG_FLAT="$(tr '\n' ' ' < "$AUTOPILOT_CONFIG" | tr -s ' ')"
if grep -qF 'It is a textual gate: it judges the calls whose command text names the CLI and that session, which is one more reason every call spells both literally.' <<<"$SKILL_FLAT" \
  && grep -qF 'the Bash-matcher hook pair that judges each `playwright-cli` call whose command text names the CLI and a `zensu-verify` session, or names the CLI while the hook environment'"'"'s `PLAYWRIGHT_CLI_SESSION` names one' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && ! grep -qF 'judges every `playwright-cli` call' <<<"$SKILL_FLAT" \
  && ! grep -qF 'judges every `playwright-cli` call' <<<"$AUTOPILOT_CONFIG_FLAT"; then
  check "P3l the skill and the autopilot config rule say the gate judges the command text, not every call" PASS
else
  check "P3l the skill and the autopilot config rule say the gate judges the command text, not every call" FAIL
fi
SHAPE_VERDICT="$(node -e '
  const fs = require("node:fs");
  const mod = require(process.argv[2]);
  const reasons = mod.REASONS || {};
  const text = fs.readFileSync(process.argv[1], "utf8").replace(/\s+/g, " ");
  const problems = [];
  const finalSentence = "A command or flag that is not available, an origin outside the run config or the navigation policy, a refused or unanswerable consent prompt, and a call from a subagent are final.";
  if (!text.includes(finalSentence)) problems.push("the final-denial sentence is missing");
  const start = text.indexOf("A shape denial objects only to how the call is spelled");
  const end = start === -1 ? -1 : text.indexOf("a second denial of that call is final", start);
  if (start === -1 || end === -1) {
    problems.push("the shape-denial passage is missing");
  } else {
    const passage = text.slice(start, end);
    const named = Array.from(passage.matchAll(/`([A-Z][A-Z_]+)`/g), (match) => match[1]);
    for (const key of named) {
      if (!Object.prototype.hasOwnProperty.call(reasons, key)) problems.push(key + " is not a REASONS key");
    }
    const shapeKeys = Array.isArray(mod.SHAPE_REASONS) ? mod.SHAPE_REASONS : [];
    const finalKeys = Array.isArray(mod.FINAL_REASONS) ? mod.FINAL_REASONS : [];
    if (shapeKeys.length === 0 || finalKeys.length === 0) problems.push("the module exports no SHAPE_REASONS or FINAL_REASONS");
    for (const key of Object.keys(reasons)) {
      if (shapeKeys.includes(key) === finalKeys.includes(key)) problems.push(key + " is not in exactly one class");
    }
    for (const key of shapeKeys) {
      if (!named.includes(key)) problems.push(key + " is not named as a shape denial");
    }
    for (const key of finalKeys) {
      if (named.includes(key)) problems.push(key + " is final but named as a shape denial");
    }
    if (typeof mod.SHAPE_MARKER !== "string" || !passage.includes(mod.SHAPE_MARKER)) {
      problems.push("the passage does not quote the note the gate appends to a shape denial");
    }
    if (!passage.includes("Answer a shape denial once: re-issue the same call as one plain call with single-quoted literal arguments.")) {
      problems.push("the one-retry instruction is missing");
    }
  }
  if (problems.length > 0) { process.stdout.write(problems.join("; ")); process.exit(1); }
' "$BROWSER_MD" "$CONSENT_MODULE" 2>&1)"
SHAPE_RC=$?
if [ "$SHAPE_RC" = "0" ]; then
  check "P3j a shape denial is answered once by a plain single-quoted re-issue, and every other denial stays final" PASS
else
  check "P3j a shape denial is answered once by a plain single-quoted re-issue, and every other denial stays final ($SHAPE_VERDICT)" FAIL
fi
if grep -qF 'DOM and data' "$BROWSER_MD" && grep -qF '### Visual' "$BROWSER_MD" && grep -qF '### Runtime signals' "$BROWSER_MD"; then
  check "P3b DOM/data, visual, and runtime evidence are all mandatory" PASS
else
  check "P3b DOM/data, visual, and runtime evidence are all mandatory" FAIL
fi
if grep -qF 'every P0 was driven and passed' "$SKILL_MD" && grep -qF 'VERIFY-FEATURE-VERDICT: PASS' "$SKILL_MD"; then
  check "P3c PASS gate and machine-readable verdict are pinned" PASS
else
  check "P3c PASS gate and machine-readable verdict are pinned" FAIL
fi
if grep -qF 'bare, unfenced' "$SKILL_MD" \
  && grep -qF 'with no backticks, list marker, block quote, or text after it' "$SKILL_MD"; then
  check "P3d terminal verdict must be an unfenced final plain-text line" PASS
else
  check "P3d terminal verdict must be an unfenced final plain-text line" FAIL
fi
if grep -qF 'Explicit scope stays bounded.' "$SKILL_MD" \
  && grep -qF 'do not invent unrelated responsive, idempotence, error-path' "$SKILL_MD"; then
  check "P3e explicitly complete acceptance criteria prevent unrelated matrix expansion" PASS
else
  check "P3e explicitly complete acceptance criteria prevent unrelated matrix expansion" FAIL
fi

# P4 — credential-blind auth; no token extraction/injection recipe.
if grep -qiF 'credential-blind' "$SKILL_MD" && grep -qF 'use visible manual' "$SKILL_MD" \
  && grep -qF 'browser login or report the authenticated coverage as PARTIAL' "$SKILL_MD" \
  && grep -qF "only the run-config helper runs a recipe's (§Authentication)" <<<"$SKILL_FLAT" \
  && grep -qF 'The browser consent gate denies every cookie, local/session-storage and state command on a `zensu-verify` session because they expose credential material.' <<<"$SKILL_FLAT"; then
  check "P4a auth is a helper-run recipe login or a visible login, and the gate denies every browser storage command" PASS
else
  check "P4a auth is a helper-run recipe login or a visible login, and the gate denies every browser storage command" FAIL
fi
if grep -qF 'Never accept an auth artifact path or run a login script yourself' "$SKILL_MD" \
  && ! grep -qF 'not accept an auth artifact path' "$SKILL_MD" \
  && ! grep -rqF 'browser_set_storage_state' "$SKILL_DIR"; then
  check "P4b verify-feature never accepts an artifact path or runs a login script itself" PASS
else
  check "P4b verify-feature never accepts an artifact path or runs a login script itself" FAIL
fi
if grep -qF 'Never run `auth.loginScript`, read `STORAGE_STATE` or open a run'"'"'s `auth/` directory yourself; the verify-auth read guard denies it.' <<<"$SKILL_FLAT" \
  && grep -qF '## 6. Signed-in runs (recipe login script)' "$BROWSER_MD" \
  && grep -qF 'It refuses unless the verify-auth read guard is registered.' <<<"$BROWSER_FLAT" \
  && grep -qF 'The helper prints `login failed: <class>`' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'Do not invoke `auth.loginScript`' <<<"$SKILL_FLAT"; then
  check "P4e a recipe login runs only inside the run-config helper, behind the verify-auth read guard" PASS
else
  check "P4e a recipe login runs only inside the run-config helper, behind the verify-auth read guard" FAIL
fi
if grep -qF '$GIT_ROOT/.zensu/verify-feature-runs/<random>' "$SKILL_MD" \
  && grep -qF 'Remove only the unique leaf on cleanup.' "$SKILL_MD"; then
  check "P4n run artifacts stay under a collision-safe workspace root" PASS
else
  check "P4n run artifacts stay under a collision-safe workspace root" FAIL
fi
if grep -qF 'pre-model evidence boundary' "$BROWSER_MD" \
  && grep -qF 'Contract v1 has' "$BROWSER_MD" && grep -qF 'no trusted model-visible sanitizer' "$BROWSER_MD" \
  && grep -qF 'report PARTIAL' "$BROWSER_MD"; then
  check "P4o authenticated console/network evidence fails closed before model ingestion" PASS
else
  check "P4o authenticated console/network evidence fails closed before model ingestion" FAIL
fi
if grep -qF 'validate the supplied base URL entirely' "$SKILL_MD" \
  && grep -qF 'before invoking any other tool' "$SKILL_MD" \
  && grep -qF 'Do not inspect Git' "$SKILL_MD"; then
  check "P4p unsafe remote URLs stop before every post-Skill tool" PASS
else
  check "P4p unsafe remote URLs stop before every post-Skill tool" FAIL
fi
if grep -qF 'The evidence boundary is the ORIGIN, never the route.' <<<"$SKILL_FLAT" \
  && grep -qF 'which prints the page title and writes a snapshot of the page' <<<"$SKILL_FLAT" \
  && grep -qF 'A page on an origin that is not approved is never opened' <<<"$SKILL_FLAT" \
  && grep -qF '`validate.evidenceSafety` block' "$SKILL_MD" \
  && ! grep -qE 'exact-route|exact route' "$SKILL_MD" "$BROWSER_MD" \
  && grep -qF 'mode: declared-safe' "$AUTOPILOT_CONFIG" \
  && grep -qF 'the only mode supported by contract v1' "$AUTOPILOT_CONFIG" \
  && ! grep -qF 'redactionDriver' "$AUTOPILOT_CONFIG" \
  && grep -qF 'contractVersion' "$AUTOPILOT_CONFIG" \
  && grep -qF 'literal `false`' "$AUTOPILOT_CONFIG" \
  && ! grep -qF 'Every protected route' "$AUTOPILOT_CONFIG" \
  && ! grep -qE 'routes: \["' "$AUTOPILOT_CONFIG" \
  && grep -qF 'enforce this fail-closed origin boundary before navigation' <<<"$BROWSER_FLAT"; then
  check "P4q protected DOM and visual evidence reaches the model only from an approved origin, at any path" PASS
else
  check "P4q protected DOM and visual evidence reaches the model only from an approved origin, at any path" FAIL
fi
if grep -qF '1. **Recipe login script:** when the selected recipe'"'"'s `auth` block sets `mode: login-script` and `artifact: storageState`, sign in through the helper'"'"'s `--login-recipe` as `rules/browser-verification.md` section 6 says.' <<<"$SKILL_FLAT" \
  && grep -qF '`console` and `requests` are denied, so the runtime-signal plane of a signed-in row is PARTIAL.' <<<"$BROWSER_FLAT" \
  && grep -qF 'Every cookie, storage and state command stays denied, as on every `zensu-verify` session.' <<<"$BROWSER_FLAT" \
  && grep -qF 'The recorder deletes the state file once `open` ran' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'A future gate may re-enable opaque state' <<<"$SKILL_FLAT"; then
  check "P4g browser state restores only through the recipe login, and a signed-in session loses console and requests" PASS
else
  check "P4g browser state restores only through the recipe login, and a signed-in session loses console and requests" FAIL
fi
if grep -qF 'baseUrl:     "http://localhost:5173" # same-origin /api proxy' "$AUTOPILOT_CONFIG" \
  && grep -qF 'appOrigin:   "http://localhost:5173" # exact browser/storage-state origin' "$AUTOPILOT_CONFIG"; then
  check "P4j autopilot example pins distinct auth/app contract to its same-origin proxy" PASS
else
  check "P4j autopilot example pins distinct auth/app contract to its same-origin proxy" FAIL
fi
if grep -qF 'require non-loopback `https://` in remote mode' "$SKILL_MD" \
  && grep -qF 'reject query strings and fragments' "$SKILL_MD" \
  && grep -qF 'no username/password userinfo' "$SKILL_MD"; then
  check "P4k remote targets are HTTPS and credential-free before use/reporting" PASS
else
  check "P4k remote targets are HTTPS and credential-free before use/reporting" FAIL
fi
if grep -qF 'derive `ZENSU_APP_ORIGIN` from the sanitized navigation' "$SKILL_MD" \
  && grep -qF 'URL origin; never trust a recipe value independently' "$SKILL_MD" \
  && grep -qF 'exactly equal that derived origin' "$SKILL_MD"; then
  check "P4l remote auth metadata cannot override the validated application origin" PASS
else
  check "P4l remote auth metadata cannot override the validated application origin" FAIL
fi
if grep -qF 'before echoing, navigating, or authenticating' "$SKILL_MD" \
  && grep -qF 'never copy' "$SKILL_MD" \
  && grep -qF 'a rejected URL into output' "$SKILL_MD" \
  && grep -qF 'configured `auth.baseUrl` independently with the same mode-specific URL rules before use' "$SKILL_MD" \
  && grep -qF 'explicitly associates the auth origin with the same' "$SKILL_MD" \
  && grep -qF 'selected deployment/environment' "$SKILL_MD" \
  && grep -qF 'Never print or report a rejected' "$SKILL_MD" \
  && grep -qF 'authentication or application URL.' "$SKILL_MD"; then
  check "P4m remote URL rejection happens before use and never discloses rejected values" PASS
else
  check "P4m remote URL rejection happens before use and never discloses rejected values" FAIL
fi
if grep -qF 'Retain no component of a rejected URL.' "$SKILL_MD" \
  && grep -qF 'remote target rejected before resolution' "$SKILL_MD" \
  && grep -qF 'scheme, hostname, port, path, query key, query value, fragment, or' "$SKILL_MD"; then
  check "P4r rejected remote reports disclose no URL component" PASS
else
  check "P4r rejected remote reports disclose no URL component" FAIL
fi
if grep -qF 'ZENSU_VERIFY_NAVIGATION_POLICY_V1' "$SKILL_MD" \
  && grep -qF '**The browser reaches only the hosts and ports of the run config.** A request, a WebSocket or a server redirect to any other target fails; WebRTC over UDP is the one exception.' <<<"$SKILL_FLAT" \
  && ! grep -qF 'Redirects are not filtered by the browser.' <<<"$SKILL_FLAT" \
  && grep -qF 'A page can still navigate itself onto a network-only origin: the browser knows one class of allowed origin.' <<<"$SKILL_FLAT" \
  && grep -qF 'read the `Page URL` line `playwright-cli` prints' <<<"$SKILL_FLAT" \
  && grep -qF 'stop driving that page: take no snapshot or screenshot and read no console or network output from it, run `close`, and report the scenario PARTIAL with the redirect as the observation.' <<<"$SKILL_FLAT" \
  && grep -qF 'pins each hostname to an approved public address in Chromium to prevent DNS rebinding.' <<<"$SKILL_FLAT" \
  && grep -qF '2. Read the `Page URL` line of every navigating call.' "$BROWSER_MD" \
  && grep -qF 'Every navigating call prints a `Page URL` line.' <<<"$BROWSER_FLAT"; then
  check "P4s the browser reaches only the hosts and ports of the run config, and the Page URL line is read before any evidence" PASS
else
  check "P4s the browser reaches only the hosts and ports of the run config, and the Page URL line is read before any evidence" FAIL
fi
if grep -qF 'node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --check-policy <local|remote> "<validated-origin>" declared-safe' "$SKILL_MD" \
  && grep -qF 'as a standalone preflight once for every origin the run navigates.' <<<"$SKILL_FLAT" \
  && grep -qF 'It prints `consent` or `policy` and exits `0`, or exits `1` with a named reason.' <<<"$SKILL_FLAT" \
  && ! grep -qF 'once for every origin the run needs.' <<<"$SKILL_FLAT" \
  && ! grep -qF 'exact-page-route' "$SKILL_MD"; then
  check "P4u every origin runs the run-config helper's --check-policy preflight, with no route operand" PASS
else
  check "P4u every origin runs the run-config helper's --check-policy preflight, with no route operand" FAIL
fi
if grep -qF 'but a remote origin is asked again at every `open`.' <<<"$SKILL_FLAT" \
  && grep -qF 'Where the session cannot show the prompt — permission mode `bypassPermissions` or `dontAsk` — the gate denies a remote origin outside a policy and every origin a present policy does not name, with the remedy; report PARTIAL with it, and stop before booting when the preflight adds its stderr note.' <<<"$SKILL_FLAT" \
  && ! grep -qF 'nobody can answer' <<<"$SKILL_FLAT" \
  && grep -qF 'A remote origin outside a policy is approved at the permission prompt at every `open` (Phase 0).' <<<"$SKILL_FLAT" \
  && ! grep -qF 'mandatory for every remote origin' <<<"$SKILL_FLAT" \
  && ! grep -qF 'remote verification keeps the' <<<"$SKILL_FLAT"; then
  check "P4z a remote origin outside a policy is asked at every open, and refused with its remedy where the session cannot show the prompt" PASS
else
  check "P4z a remote origin outside a policy is asked at every open, and refused with its remedy where the session cannot show the prompt" FAIL
fi
if grep -qF 'never copy raw console output' "$REPORT_MD" && grep -qF 'Strip query strings/fragments' "$REPORT_MD"; then
  check "P4f console/network evidence is sanitized before reporting" PASS
else
  check "P4f console/network evidence is sanitized before reporting" FAIL
fi
if grep -rqE 'jq +-r.*(token|localStorage)|TOK=.*jq|(browser_evaluate|playwright-cli.*(eval|run-code)).*localStorage\.setItem' "$SKILL_DIR"; then
  check "P4c no token extraction or localStorage injection recipe" FAIL
else
  check "P4c no token extraction or localStorage injection recipe" PASS
fi
if grep -qF 'Visible manual login' "$SKILL_MD" && grep -qF 'credential into chat' "$SKILL_MD"; then
  check "P4d remote/manual login stays in the visible browser" PASS
else
  check "P4d remote/manual login stays in the visible browser" FAIL
fi

# P6 — playwright-cli driver and plugin manifest wiring.
if node -e '
  const manifest = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"));
  const skills = Array.isArray(manifest.skills) ? manifest.skills : [];
  process.exit(skills.includes("./skills/verify-feature") && !Object.prototype.hasOwnProperty.call(manifest, "mcpServers") ? 0 : 1);
' "$PLUGIN_JSON" 2>/dev/null; then
  check "P6a plugin manifest registers the skill and declares no MCP server" PASS
else
  check "P6a plugin manifest registers the skill and declares no MCP server" FAIL
fi
MCP_LEFTOVERS=""
for gone in scripts/playwright-mcp.sh scripts/playwright-mcp-proxy.js mcp-runtime/package.json mcp-runtime/package-lock.json \
  docs/playwright-mcp-runtime.md tests/structure/playwright-mcp-proxy.test.js; do
  if [ -e "$PLUGIN_DIR/$gone" ] || [ -L "$PLUGIN_DIR/$gone" ]; then MCP_LEFTOVERS="$MCP_LEFTOVERS $gone"; fi
done
if [ -z "$MCP_LEFTOVERS" ]; then
  check "P6b the bundled Playwright MCP launcher, broker, runtime lockfiles, and their doc and unit file are gone" PASS
else
  check "P6b the bundled Playwright MCP launcher, broker, runtime lockfiles, and their doc and unit file are gone (still present:$MCP_LEFTOVERS)" FAIL
fi
if [ ! -e "$PLUGIN_DIR/.mcp.json" ] || ! grep -qE 'playwright|zensu-browser' "$PLUGIN_DIR/.mcp.json"; then
  check "P6c no plugin .mcp.json declares a playwright or zensu-browser server" PASS
else
  check "P6c no plugin .mcp.json declares a playwright or zensu-browser server" FAIL
fi
MCP_TOOL_FILES="$(grep -rlE 'browser_(navigate|navigate_back|snapshot|take_screenshot|console_messages|network_requests|close|tabs|install|evaluate|click|type|fill_form|press_key|hover|drag|select_option|resize|wait_for|handle_dialog|file_upload|run_code|set_storage_state|storage_state)|mcp__[A-Za-z0-9_-]*(browser|playwright)' "$PLUGIN_DIR/skills" 2>/dev/null | tr '\n' ' ')"
if [ -z "$MCP_TOOL_FILES" ]; then
  check "P6d no file under skills/ names an MCP browser tool or an MCP browser namespace" PASS
else
  check "P6d no file under skills/ names an MCP browser tool or an MCP browser namespace (files: $MCP_TOOL_FILES)" FAIL
fi
MCP_NAME_FILES="$(grep -rlF 'playwright-mcp' "$PLUGIN_DIR/skills" 2>/dev/null | tr '\n' ' ')"
if [ -z "$MCP_NAME_FILES" ]; then
  check "P6e no file under skills/ names playwright-mcp" PASS
else
  check "P6e no file under skills/ names playwright-mcp (files: $MCP_NAME_FILES)" FAIL
fi
PREFLIGHT_FLAT="$(awk '/^## playwright-cli preflight/{p=1;next} /^## /{p=0} p' "$SKILL_MD" | tr '\n' ' ' | tr -s ' ')"
if [ -n "${PW_MEASURED:-}" ] \
  && grep -qF 'check with `command -v playwright-cli`' <<<"$PREFLIGHT_FLAT" \
  && grep -qF "name the pinned install route for the user to run — \`npm install -g @playwright/cli@${PW_MEASURED}\`, the version the browser consent gate was measured against; \`brew install playwright-cli\` is unpinned" <<<"$PREFLIGHT_FLAT" \
  && grep -qF 'Never install it on their behalf' <<<"$PREFLIGHT_FLAT" \
  && grep -qF "parses its arguments as measured against version ${PW_MEASURED} and denies an argument shape it does not recognize rather than admitting it — including a \`zensu-verify\` session name it does not resolve as the call's session." <<<"$PREFLIGHT_FLAT"; then
  check "P6f the playwright-cli preflight checks PATH, names the pinned install route, labels brew unpinned, and states the measured version ${PW_MEASURED:-}" PASS
else
  check "P6f the playwright-cli preflight checks PATH, names the pinned install route, labels brew unpinned, and states the measured version ${PW_MEASURED:-}" FAIL
fi
if grep -qF 'obtain explicit approval for the networked download' <<<"$PREFLIGHT_FLAT" \
  && grep -qF '`playwright-cli install-browser` WITHOUT a session flag' <<<"$PREFLIGHT_FLAT" \
  && grep -qF 'Never switch to Firefox or WebKit' <<<"$PREFLIGHT_FLAT"; then
  check "P6g a missing browser is installed only after approval, outside the zensu-verify session, and stays Chromium" PASS
else
  check "P6g a missing browser is installed only after approval, outside the zensu-verify session, and stays Chromium" FAIL
fi
if grep -qF '### Browser session (both modes)' "$SKILL_MD" \
  && grep -qF 'node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --run-dir "$RUN_DIR" --mode <local|remote> --origin "<app-origin>"' "$SKILL_MD" \
  && [ -n "${CONSENT_SESSION_PREFIX:-}" ] && grep -qF "\`session=${CONSENT_SESSION_PREFIX}<id>\`" "$SKILL_MD" \
  && [ -n "${CONSENT_SESSION_ENV:-}" ] \
  && grep -qF "Copy the printed session name and config path LITERALLY into every later call. Never rebuild them, never hold them in a shell variable, and never set \`${CONSENT_SESSION_ENV}\`: the gate denies a session or argument it cannot read as a literal." <<<"$SKILL_FLAT" \
  && grep -qF 'playwright-cli -s=<session> open --config=<config> [--headed] <app-origin><route>' "$SKILL_MD"; then
  check "P6h the browser session copies the helper's session name and config path literally into every call" PASS
else
  check "P6h the browser session copies the helper's session name and config path literally into every call" FAIL
fi
if grep -qF 'Run each `playwright-cli` call as its own plain Bash command on the main thread — exactly one call per Bash command, with nothing before or after it: no `&&`, `;` or pipe, no subshell or command substitution, no wrapper such as `timeout` or `nohup`, no package launcher such as `npx`, never through `xargs`, `bash -c`, a heredoc or a here-string, and never from a subagent. The gate denies every other shape. Name the same session on every call: `playwright-cli -s=<session> <command> ...`, and quote an argument that carries `?`, `*`, `[` or `{`, or that starts with `~` or `=`, because the gate reads an unquoted one as a shell pattern it cannot judge.' <<<"$SKILL_FLAT" \
  && grep -qF 'every call from a subagent' "$SKILL_MD" \
  && grep -qF 'every command that is not exactly one plain `playwright-cli` call' <<<"$SKILL_FLAT"; then
  check "P6i every playwright-cli call is a plain main-thread Bash command on the same session" PASS
else
  check "P6i every playwright-cli call is a plain main-thread Bash command on the same session" FAIL
fi
if grep -qF 'Never run `playwright-cli eval` or `run-code`; the browser consent gate denies both on a `zensu-verify` session' <<<"$SKILL_FLAT" \
  && grep -qF 'never `close-all` or `kill-all`, which end sessions this run does not own' <<<"$SKILL_FLAT" \
  && grep -qF 'never `attach` to a running browser' <<<"$SKILL_FLAT" \
  && grep -qF 'the gate denies an `export` or an environment assignment on a command that carries a `zensu-verify` call.' <<<"$SKILL_FLAT"; then
  check "P6j the skill forbids page evaluation, foreign-session teardown, attaching, and environment changes" PASS
else
  check "P6j the skill forbids page evaluation, foreign-session teardown, attaching, and environment changes" FAIL
fi
PHASE4="$(awk '/^## Phase 4/{p=1;next} /^## /{p=0} p' "$SKILL_MD")"
if grep -qF 'run `playwright-cli -s=<session> close` for every session this run opened' <<<"$PHASE4" \
  && grep -qF 'Run `playwright-cli -s=<session> close` even after a failed assertion or cancelled login.' "$BROWSER_MD"; then
  check "P6k Phase 4 closes every session this run opened, even after a failure" PASS
else
  check "P6k Phase 4 closes every session this run opened, even after a failure" FAIL
fi
if grep -qF '| `--print-policy` | with `--setup` | off |' "$SKILL_MD" \
  && grep -qF '## 5. `--print-policy`' "$SETUP_MD" \
  && grep -qF "ZENSU_VERIFY_NAVIGATION_POLICY_V1='<rendered JSON>' node" "$SETUP_MD" \
  && grep -qF 'node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --check-policy local "<origin>" declared-safe' "$SETUP_MD" \
  && grep -qF '`policy` on stdout with exit `0` means the rendered JSON approves that origin, and with it every route on it.' <<<"$SETUP_FLAT" \
  && grep -qF 'the project-level settings files are not the place, because the session can write them.' <<<"$SETUP_FLAT"; then
  check "P6l --print-policy renders the policy, proves it with --check-policy, and keeps it out of project settings" PASS
else
  check "P6l --print-policy renders the policy, proves it with --check-policy, and keeps it out of project settings" FAIL
fi
TEMPLATE_VERDICT="$(node -e '
  const fs = require("node:fs");
  const floor = require(process.argv[2]);
  const match = fs.readFileSync(process.argv[1], "utf8").match(/`(\{"version":1,[^`]*\})`/);
  if (!match) { process.stdout.write("policy template not found"); process.exit(1); }
  const rendered = match[1].split("<port>").join("5173");
  const parsed = floor.parsePolicyTargets(rendered);
  if (!parsed.ok) { process.stdout.write(String(parsed.fault)); process.exit(1); }
  if (parsed.mode !== "local") { process.stdout.write("mode " + parsed.mode); process.exit(1); }
  if (JSON.parse(rendered).targets.some((target) => Object.prototype.hasOwnProperty.call(target, "routes"))) { process.stdout.write("the template still declares routes"); process.exit(1); }
' "$SETUP_MD" "$FLOOR_MODULE" 2>&1)"
TEMPLATE_RC=$?
if [ "$TEMPLATE_RC" = "0" ]; then
  check "P6m the --print-policy template passes the navigation policy contract once its placeholders are filled" PASS
else
  check "P6m the --print-policy template passes the navigation policy contract once its placeholders are filled ($TEMPLATE_VERDICT)" FAIL
fi
CHECK_CONSENT_OUT="$(env -u ZENSU_VERIFY_NAVIGATION_POLICY_V1 PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:5173" declared-safe 2>/dev/null)"
CHECK_CONSENT_RC=$?
if [ "$CHECK_CONSENT_RC" = "0" ] && [ "$CHECK_CONSENT_OUT" = "consent" ]; then
  check "P6n --check-policy prints consent and exits 0 for a loopback origin without a policy" PASS
else
  check "P6n --check-policy prints consent and exits 0 for a loopback origin without a policy (rc=$CHECK_CONSENT_RC out=$CHECK_CONSENT_OUT)" FAIL
fi
CHECK_POLICY='{"version":1,"mode":"local","targets":[{"origin":"http://127.0.0.1:5173","evidenceMode":"declared-safe"}]}'
CHECK_POLICY_OUT="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:5173" declared-safe 2>/dev/null)"
CHECK_POLICY_RC=$?
if [ "$CHECK_POLICY_RC" = "0" ] && [ "$CHECK_POLICY_OUT" = "policy" ]; then
  check "P6o --check-policy prints policy and exits 0 for an origin the launch policy approves" PASS
else
  check "P6o --check-policy prints policy and exits 0 for an origin the launch policy approves (rc=$CHECK_POLICY_RC out=$CHECK_POLICY_OUT)" FAIL
fi
CHECK_ORIGIN_OUT="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:5174" declared-safe 2>/dev/null)"
CHECK_ORIGIN_RC=$?
CHECK_ORIGIN_ERR="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:5174" declared-safe 2>&1 >/dev/null)"
CHECK_ROUTE_OPERAND_OUT="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:5173" "/admin" declared-safe 2>&1)"
CHECK_ROUTE_OPERAND_RC=$?
case "$CHECK_ROUTE_OPERAND_OUT" in
  *'usage: verify-browser-config.js --check-policy <local|remote> <origin> <declared-safe|network-only>'*) CHECK_ROUTE_OPERAND_NAMED=true ;;
  *) CHECK_ROUTE_OPERAND_NAMED=false ;;
esac
case "$CHECK_ORIGIN_ERR" in
  'zensu verify browser config: note: the navigation policy in the launch environment does not name every origin checked here as a target:'*'bypassPermissions or dontAsk) is denied them at open') CHECK_ORIGIN_NOTED=true ;;
  *) CHECK_ORIGIN_NOTED=false ;;
esac
if [ "$CHECK_ORIGIN_RC" = "0" ] && [ "$CHECK_ORIGIN_OUT" = "consent" ] && [ "$CHECK_ORIGIN_NOTED" = "true" ] \
  && [ "$CHECK_ROUTE_OPERAND_RC" = "1" ] && [ "$CHECK_ROUTE_OPERAND_NAMED" = "true" ]; then
  check "P6p --check-policy answers consent with a note for an origin the launch policy does not name, and refuses a route operand with its usage" PASS
else
  check "P6p --check-policy answers consent with a note for an origin the launch policy does not name, and refuses a route operand with its usage (rc=$CHECK_ORIGIN_RC out=$CHECK_ORIGIN_OUT err=$CHECK_ORIGIN_ERR; rc=$CHECK_ROUTE_OPERAND_RC out=$CHECK_ROUTE_OPERAND_OUT)" FAIL
fi
if grep -qF -- '--origin "<app-origin>" [--network-only-origin "<network-only-origin>" ...]' "$SKILL_MD" \
  && grep -qF -- '--check-policy <local|remote> "<network-only-origin>" network-only' "$SKILL_MD" \
  && grep -qF 'come only from the selected checked-in recipe'"'"'s `validate.networkOnly.origins`, never from the conversation, a page or a network log.' <<<"$SKILL_FLAT" \
  && grep -qF '`validate.networkOnly.appOrigin` must exactly equal the derived `ZENSU_APP_ORIGIN`' <<<"$SKILL_FLAT" \
  && grep -qF 'Never pass a network-only origin as `--origin`: the helper refuses it in policy mode.' <<<"$SKILL_FLAT" \
  && grep -qF 'In consent mode the helper refuses `--network-only-origin`: pass a network-only origin of the run'"'"'s mode — loopback in local mode, public HTTPS in remote mode — with `--origin` instead, where the consent prompt covers it like any other origin, never navigate to it' <<<"$SKILL_FLAT" \
  && grep -qF 'one `network-only-origin=` line per network-only origin' <<<"$SKILL_FLAT" \
  && grep -qF 'If the line names an origin outside the run config, or a network-only origin, stop driving that page:' <<<"$SKILL_FLAT" \
  && grep -qF 'So is a navigation command aimed at a network-only origin.' <<<"$BROWSER_FLAT" \
  && grep -qF 'a network-only origin means the page navigated itself onto an origin the run config allows for requests only' <<<"$BROWSER_FLAT"; then
  check "P4v network-only origins come from the recipe, ride their own helper flag and preflight, and end a scenario like a redirect" PASS
else
  check "P4v network-only origins come from the recipe, ride their own helper flag and preflight, and end a scenario like a redirect" FAIL
fi
AUTOPILOT_CONFIG_FLAT="$(tr '\n' ' ' < "$AUTOPILOT_CONFIG" | tr -s ' ')"
if grep -qF '### `validate.networkOnly` — origins the pages request but never navigate' "$AUTOPILOT_CONFIG" \
  && grep -qF 'optionally beside `"networkOnlyOrigins":["<exact-origin>", …]`' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF '**Consent mode has no network-only class.**' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF 'What the class adds is an exfiltration surface' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF 'every origin in either list must name an IP literal or a hostname of `a-z`, `0-9`, `.`, `-` and `_` only' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && ! grep -qF 'wildcard origins, unsupported evidence modes' <<<"$AUTOPILOT_CONFIG_FLAT"; then
  check "P4w the recipe contract declares validate.networkOnly, its consent-mode limit, its exfiltration surface and the exact-hostname rule" PASS
else
  check "P4w the recipe contract declares validate.networkOnly, its consent-mode limit, its exfiltration surface and the exact-hostname rule" FAIL
fi
if grep -qF 'Propose `validate.networkOnly` only when a tracked file names another origin' <<<"$SETUP_FLAT" \
  && grep -qF 'never propose one from a running application, a browser'"'"'s network log, a guess, or a file `git ls-files` does not report.' <<<"$SETUP_FLAT" \
  && grep -qF '`"networkOnlyOrigins"` list with every declared origin' <<<"$SETUP_FLAT" \
  && grep -qF -- '--check-policy local "<network-only origin>" network-only' "$SETUP_MD"; then
  check "P6r setup proposes network-only origins from tracked files only, and --print-policy renders and proves each one" PASS
else
  check "P6r setup proposes network-only origins from tracked files only, and --print-policy renders and proves each one" FAIL
fi
NETWORK_ONLY_CHECK_POLICY='{"version":1,"mode":"local","targets":[{"origin":"http://127.0.0.1:5173","evidenceMode":"declared-safe"}],"networkOnlyOrigins":["http://127.0.0.1:9090"]}'
NETWORK_ONLY_CHECK_OUT="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$NETWORK_ONLY_CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:9090" network-only 2>/dev/null)"
NETWORK_ONLY_CHECK_RC=$?
NETWORK_ONLY_SWAP_OUT="$(ZENSU_VERIFY_NAVIGATION_POLICY_V1="$NETWORK_ONLY_CHECK_POLICY" PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:9090" declared-safe 2>&1)"
NETWORK_ONLY_SWAP_RC=$?
NETWORK_ONLY_CONSENT_OUT="$(env -u ZENSU_VERIFY_NAVIGATION_POLICY_V1 PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy local "http://127.0.0.1:9090" network-only 2>&1)"
NETWORK_ONLY_CONSENT_RC=$?
case "$NETWORK_ONLY_SWAP_OUT" in
  *'http://127.0.0.1:9090: origin is network-only in the navigation policy'*) NETWORK_ONLY_SWAP_NAMED=true ;;
  *) NETWORK_ONLY_SWAP_NAMED=false ;;
esac
case "$NETWORK_ONLY_CONSENT_OUT" in
  *'a network-only origin needs the parent-environment navigation policy'*) NETWORK_ONLY_CONSENT_NAMED=true ;;
  *) NETWORK_ONLY_CONSENT_NAMED=false ;;
esac
if [ "$NETWORK_ONLY_CHECK_RC" = "0" ] && [ "$NETWORK_ONLY_CHECK_OUT" = "policy" ] \
  && [ "$NETWORK_ONLY_SWAP_RC" = "1" ] && [ "$NETWORK_ONLY_SWAP_NAMED" = "true" ] \
  && [ "$NETWORK_ONLY_CONSENT_RC" = "1" ] && [ "$NETWORK_ONLY_CONSENT_NAMED" = "true" ]; then
  check "P6s --check-policy proves a declared network-only origin, refuses it as a navigation target, and refuses the operand without a policy" PASS
else
  check "P6s --check-policy proves a declared network-only origin, refuses it as a navigation target, and refuses the operand without a policy (rc=$NETWORK_ONLY_CHECK_RC out=$NETWORK_ONLY_CHECK_OUT; rc=$NETWORK_ONLY_SWAP_RC; rc=$NETWORK_ONLY_CONSENT_RC)" FAIL
fi
if grep -qF 'non-loopback HTTPS in remote mode; in local mode loopback, or HTTPS under the remote rules when a local policy declares it.' <<<"$SKILL_FLAT" \
  && grep -qF '`auth.appOrigin` must, and in local mode a present one must equal the run'"'"'s origin; otherwise stop with PARTIAL before `open`.' <<<"$SKILL_FLAT" \
  && grep -qF 'For each network-only origin, run it with the operand `network-only` instead, never both:' <<<"$SKILL_FLAT" \
  && grep -qF '`goto`, `go-back`, `go-forward`, `reload`, `tab-new`, `tab-select`, `tab-close`, and any click or key press that follows a link or submits a form — read the `Page URL` line' <<<"$SKILL_FLAT" \
  && grep -qF '`go-back`, `go-forward`, `reload` and `tab-select` name no URL for the gate to judge, so this check is the only one they get.' <<<"$BROWSER_FLAT" \
  && grep -qF 'read it as that target page'"'"'s content, which is evidence of the target page, and never open the frame'"'"'s origin with a navigation command. Only a page the browser lands on at a network-only origin is never evidence.' <<<"$BROWSER_FLAT" \
  && grep -qF 'never `open`, `goto` or `tab-new` it all the same, and treat a `Page URL` on it like one on a network-only origin.' <<<"$BROWSER_FLAT" \
  && grep -qF '`declared-safe` for each origin the run navigates, and `network-only` for each network-only origin.' <<<"$BROWSER_FLAT" \
  && grep -qF 'read `tab-list` before every `tab-select`, and never select a tab whose URL is outside the run config or on a network-only origin — close it with `tab-close` instead.' <<<"$BROWSER_FLAT" \
  && grep -qF 'Never propose an origin the pages navigate — the application origin, or the origin of a hosted login page even when its token endpoint sits there too: that origin stays a target, and an authentication origin belongs in `auth.baseUrl`.' <<<"$SETUP_FLAT" \
  && ! grep -qF 'Run the same preflight once more with the operand `network-only`' <<<"$SKILL_FLAT"; then
  check "P4x a navigated origin stays a target, each origin takes one preflight form, and tabs, frames and no-URL commands fall to the Page URL rule" PASS
else
  check "P4x a navigated origin stays a target, each origin takes one preflight form, and tabs, frames and no-URL commands fall to the Page URL rule" FAIL
fi
if grep -qF 'and so must every network-only origin except a pinned public HTTPS one' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF 'stays valid byte for byte unless a target host carries a pattern character or starts with a dot, which the exact-hostname rule above refuses' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF 'only that does not start with `.`, because the browser turns each allowed origin into a URL glob and would read `*`, `{` or `,` as a pattern, and its proxy bypass list would read a leading dot as every subdomain.' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && grep -qF 'The browser refuses every connection to a host and port outside the run config, a WebSocket and a server redirect included; WebRTC over UDP is the one exception.' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && ! grep -qF 'is NOT filtered by the browser' <<<"$AUTOPILOT_CONFIG_FLAT"; then
  check "P4y the recipe contract admits a pinned public HTTPS network-only origin in local mode and names the hostname rule as the one compatibility break" PASS
else
  check "P4y the recipe contract admits a pinned public HTTPS network-only origin in local mode and names the hostname rule as the one compatibility break" FAIL
fi
if grep -qF 'For a remote recipe, render `"mode":"remote"` instead, with no port:' <<<"$SETUP_FLAT" \
  && grep -qF '`appOrigin`. Validate every origin with the remote rules of the skill'"'"'s Phase 0 first, and render nothing for an origin those rules reject.' <<<"$SETUP_FLAT" \
  && grep -qF -- '--check-policy remote "<origin>" declared-safe' "$SETUP_MD" \
  && grep -qF 'The remote preflight resolves every hostname and refuses a non-public answer, so it needs network access.' <<<"$SETUP_FLAT"; then
  check "P6t --print-policy renders a remote policy from validated remote origins only and proves each with the remote preflight" PASS
else
  check "P6t --print-policy renders a remote policy from validated remote origins only and proves each with the remote preflight" FAIL
fi
CHECK_REMOTE_OUT="$(env -u ZENSU_VERIFY_NAVIGATION_POLICY_V1 PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy remote "https://93.184.216.34" declared-safe 2>&1)"
CHECK_REMOTE_RC=$?
CHECK_PATTERN_OUT="$(env -u ZENSU_VERIFY_NAVIGATION_POLICY_V1 PATH="$PW_STUB_BIN:$PATH" node "$BROWSER_CONFIG" --check-policy remote "https://*.example.com" declared-safe 2>&1)"
CHECK_PATTERN_RC=$?
case "$CHECK_PATTERN_OUT" in
  *'an origin must name its host exactly'*) CHECK_PATTERN_NAMED=true ;;
  *) CHECK_PATTERN_NAMED=false ;;
esac
if [ "$CHECK_REMOTE_RC" = "0" ] && [ "$CHECK_REMOTE_OUT" = "consent" ] \
  && [ "$CHECK_PATTERN_RC" = "1" ] && [ "$CHECK_PATTERN_NAMED" = "true" ]; then
  check "P6q without a launch policy --check-policy answers consent for a public remote origin and refuses a pattern host before any DNS lookup" PASS
else
  check "P6q without a launch policy --check-policy answers consent for a public remote origin and refuses a pattern host before any DNS lookup (rc=$CHECK_REMOTE_RC out=$CHECK_REMOTE_OUT; rc=$CHECK_PATTERN_RC out=$CHECK_PATTERN_OUT)" FAIL
fi

# P7 — docs/help/doctor are synchronized.
if grep -qF '| `/zensu:verify-feature` |' "$README_MD"; then
  check "P7a README documents the verify-feature command" PASS
else
  check "P7a README documents the verify-feature command" FAIL
fi
if grep -qF 'skills/verify-feature/SKILL.md' "$HELP_MD" && grep -qF '/zensu:cover' "$HELP_MD" \
  && grep -qF 'browser evidence, playwright-cli' "$HELP_MD"; then
  check "P7b help routes live verification and durable test authoring separately" PASS
else
  check "P7b help routes live verification and durable test authoring separately" FAIL
fi
if grep -qF 'command -v playwright-cli' "$DOCTOR_SH" \
  && grep -qF 'playwright-cli-version-v1.js' "$DOCTOR_SH" \
  && ! grep -qF 'playwright_mcp_declared' "$DOCTOR_SH" \
  && grep -qF 'playwright-cli: installed (' "$DOCTOR_REPORT" \
  && grep -qF 'playwright-cli: not found on PATH' "$DOCTOR_REPORT" \
  && grep -qF 'CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR}" bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-doctor.sh"' "$DOCTOR_SKILL" \
  && ! grep -qF 'ZDOC_PLAYWRIGHT_TOOLS' "$DOCTOR_SKILL" \
  && grep -qF 'Session Control: plugin root unavailable or invalid' "$DOCTOR_SKILL"; then
  check "P7c doctor probes playwright-cli and its version without an MCP readiness claim" PASS
else
  check "P7c doctor probes playwright-cli and its version without an MCP readiness claim" FAIL
fi
if grep -qF 'The plugin ships no MCP server, so there is no Zensu API or hosted-MCP endpoint' "$README_MD" \
  && grep -qF "need \`playwright-cli\` on \`PATH\` (\`npm install -g @playwright/cli@${PW_MEASURED}\`, the version the browser consent gate was measured against; \`brew install playwright-cli\` is unpinned)." <<<"$README_FLAT"; then
  check "P7d README states the plugin ships no MCP server and requires playwright-cli for browser verification" PASS
else
  check "P7d README states the plugin ships no MCP server and requires playwright-cli for browser verification" FAIL
fi
INSTALL_DRIFT=""
for carrier in "$SKILL_MD" "$README_MD" "$DOCTOR_SKILL" "$AUTOPILOT_CONFIG" "$PLUGIN_DIR/docs/verify-feature.md" "$PLUGIN_DIR/docs/gates.md" "$PLUGIN_DIR/docs/operations.md"; do
  carrier_flat="$(tr '\n' ' ' < "$carrier" | tr -s ' ')"
  if [ -z "${PW_MEASURED:-}" ] || ! grep -qF "\`npm install -g @playwright/cli@${PW_MEASURED}\`" <<<"$carrier_flat" \
    || ! grep -qF '`brew install playwright-cli` is unpinned' <<<"$carrier_flat" \
    || grep -qF '`npm install -g @playwright/cli`' <<<"$carrier_flat"; then
    INSTALL_DRIFT="$INSTALL_DRIFT ${carrier#"$PLUGIN_DIR"/}"
  fi
done
if ! grep -qF "'\`npm install -g @playwright/cli' + (measured ? '@' + measured : '') + '\`'" "$DOCTOR_REPORT" \
  || ! grep -qF '`brew install playwright-cli` is unpinned' "$DOCTOR_REPORT"; then
  INSTALL_DRIFT="$INSTALL_DRIFT hooks/lib/zensu-doctor-report.js"
fi
if [ -z "$INSTALL_DRIFT" ]; then
  check "P7e every playwright-cli install route names the pinned npm command and labels brew unpinned" PASS
else
  check "P7e every playwright-cli install route names the pinned npm command and labels brew unpinned (drift in:$INSTALL_DRIFT)" FAIL
fi
DOCTOR_FLAT="$(tr '\n' ' ' < "$DOCTOR_SKILL" | tr -s ' ')"
READINESS_MISSING=""
grep -qF 'It refuses unless `hooks/hooks.json` demonstrably registers both consent hooks for Bash and PowerShell, the installed `playwright-cli` manifest names the measured version, and no empty or relative PATH entry comes before or holds `playwright-cli`; then report PARTIAL with its reason, and never open a browser without the run config it writes.' <<<"$SKILL_FLAT" || READINESS_MISSING="$READINESS_MISSING [skill: registration, measured version and PATH-entry refusals]"
grep -qF 'The label is literal: the run-config helper writes no run config unless both hooks demonstrably answer registered' <<<"$DOCTOR_FLAT" || READINESS_MISSING="$READINESS_MISSING [doctor: literal label]"
grep -qF 'tell the user not to start `/zensu:verify-feature` until this row clears' <<<"$DOCTOR_FLAT" || READINESS_MISSING="$READINESS_MISSING [doctor: do not start until the row clears]"
if [ -z "$READINESS_MISSING" ]; then
  check "P7f the skill names the helper's registration, measured-version and PATH-entry refusals, and the doctor says it refuses while a consent hook is unregistered" PASS
else
  check "P7f the skill names the helper's registration, measured-version and PATH-entry refusals, and the doctor says it refuses while a consent hook is unregistered (missing:$READINESS_MISSING)" FAIL
fi
if grep -qF 'the `@playwright/cli` package the binary on `PATH` resolves to — one beside an npm shim, else the nearest manifest within four directories of the resolved binary — without running it.' <<<"$DOCTOR_FLAT" \
  && ! grep -qF 'the nearest manifest within four directories of the resolved binary, else one beside an npm shim' <<<"$DOCTOR_FLAT"; then
  check "P7g the doctor skill reads the npm-shim sibling manifest first, as the version module does" PASS
else
  check "P7g the doctor skill reads the npm-shim sibling manifest first, as the version module does" FAIL
fi
PIN_DRIFT=""
grep -qxF "npm install -g @playwright/cli@${PW_MEASURED:-unset}" "$PLUGIN_DIR/docs/verify-feature.md" || PIN_DRIFT="$PIN_DRIFT docs/verify-feature.md(install block)"
grep -qF "pinned by a golden recording of \`playwright-cli\` ${PW_MEASURED:-unset}'s parser" <<<"$(tr '\n' ' ' < "$PLUGIN_DIR/docs/gates.md" | tr -s ' ')" || PIN_DRIFT="$PIN_DRIFT docs/gates.md(golden recording)"
grep -qF "the run-config helper accepts only the measured version, \`playwright-cli\` ${PW_MEASURED:-unset}, and the grader" <<<"$(tr '\n' ' ' < "$PLUGIN_DIR/evals/verify-feature/README.md" | tr -s ' ')" || PIN_DRIFT="$PIN_DRIFT evals/verify-feature/README.md"
if [ -z "$PIN_DRIFT" ]; then
  check "P7h the fenced install line, the golden-recording sentence and the eval README name the measured version ${PW_MEASURED:-}" PASS
else
  check "P7h the fenced install line, the golden-recording sentence and the eval README name the measured version ${PW_MEASURED:-} (drift in:$PIN_DRIFT)" FAIL
fi
if grep -qF 'A wrapper script outside the package with no `package.json` near it looks exactly like this' <<<"$DOCTOR_FLAT" \
  && grep -qF 'A wrapper script with another package'"'"'s `package.json` within four directories reads like this too, and then the directory npm installs `playwright-cli` into also has to come first on PATH.' <<<"$DOCTOR_FLAT" \
  && grep -qF 'A wrapper script with a `package.json` the doctor cannot judge within four directories, such as a project manifest with no name, reads like this too, and then the directory npm installs `playwright-cli` into also has to come first on PATH.' <<<"$DOCTOR_FLAT"; then
  check "P7i the doctor skill tells a wrapper script with no nearby manifest from one under another package" PASS
else
  check "P7i the doctor skill tells a wrapper script with no nearby manifest from one under another package" FAIL
fi
if grep -qF 'The manifest vouches for the package, not for the binary: a wrapper script in a directory that holds such a manifest reads the same.' <<<"$DOCTOR_FLAT" \
  && grep -qF 'A missing prefilter library also makes it deny every other Bash call whose payload names `playwright` or `zensu-verify`, with `prefilter library unavailable` — in a project whose path names either word, every Bash call except the recognized `/zensu:doctor` and adoption commands — so tell the user those denials share this cause.' <<<"$DOCTOR_FLAT"; then
  check "P7j the doctor skill says the manifest vouches for the package, not the binary, and what a missing prefilter library denies" PASS
else
  check "P7j the doctor skill says the manifest vouches for the package, not the binary, and what a missing prefilter library denies" FAIL
fi
if grep -qF 'a missing, symlinked or unloadable decision module makes the consent hook deny every gated call, so `/zensu:verify-feature` cannot drive a browser;' <<<"$DOCTOR_FLAT" \
  && grep -qF 'A missing prefilter library makes it deny every call the skill issues, although a gated call that splits `playwright` and `zensu-verify` with a backslash before `n`, `r` or `t` then passes unjudged.' <<<"$DOCTOR_FLAT" \
  && ! grep -qF 'a missing prefilter library or a missing, symlinked or unloadable decision module makes the consent hook deny every gated call' <<<"$DOCTOR_FLAT"; then
  check "P7k the doctor skill limits the deny-every-gated-call claim to the decision module and names the backslash spelling a missing prefilter library lets through" PASS
else
  check "P7k the doctor skill limits the deny-every-gated-call claim to the decision module and names the backslash spelling a missing prefilter library lets through" FAIL
fi

# P8 — portable/plugin-bundled text only.
if grep -rqF '~/.claude/skills' "$SKILL_DIR" || grep -rqF '~/.agents/skills' "$SKILL_DIR"; then
  check "P8a no personal skill-home dependency" FAIL
else
  check "P8a no personal skill-home dependency" PASS
fi
GERMAN_RE='revalidier|köpfig|prüf|änder|überarbeit|konsens|konvergenz'
if grep -rqiE "$GERMAN_RE" "$SKILL_DIR"; then
  check "P8b tracked skill content is English-only" FAIL
else
  check "P8b tracked skill content is English-only" PASS
fi
if grep -qF 'node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --check-policy' "$SKILL_MD" \
  && grep -qF 'ROOT="${CLAUDE_PLUGIN_ROOT}"' "$SKILL_MD" \
  && grep -qF 'supporting files loaded through `Read` do not receive' "$SKILL_MD" \
  && grep -qF 'plugin script a bundled rule names from this concrete absolute `ROOT`' "$SKILL_MD" \
  && ! grep -qF '{ACTIVE_PLUGIN_ROOT}' "$SKILL_MD" \
  && ! grep -qF 'ZENSU_CLAUDE_PLUGIN_ROOT' "$SKILL_MD"; then
  check "P8c skill uses native root rendering and runs bundled-rule scripts from the concrete root" PASS
else
  check "P8c skill uses native root rendering and runs bundled-rule scripts from the concrete root" FAIL
fi

CHANGELOG_MD="$PLUGIN_DIR/CHANGELOG.md"
RELEASE_YML="$PLUGIN_DIR/.github/workflows/release.yml"
P9_VERDICTS="$(node -e '
  const fs = require("node:fs");
  const os = require("node:os");
  const path = require("node:path");
  const { spawnSync } = require("node:child_process");
  const [workflow, changelogFile, measured] = process.argv.slice(1);
  const RULE = "mcp__plugin_zensu_playwright__";
  const LAST_MCP_RELEASE = [0, 21, 1];
  const DATED = /^## \[([0-9]+)\.([0-9]+)\.([0-9]+)\] - [0-9]{4}-[0-9]{2}-[0-9]{2}$/;
  const workflowLines = fs.readFileSync(workflow, "utf8").split("\n");
  function program(stepName, openRe, closeRe) {
    const step = workflowLines.findIndex((line) => line.includes("- name: " + stepName));
    const open = step === -1 ? -1 : workflowLines.findIndex((line, index) => index > step && openRe.test(line));
    const close = open === -1 ? -1 : workflowLines.findIndex((line, index) => index > open && closeRe.test(line));
    if (close === -1) throw new Error("the awk program of step \"" + stepName + "\" was not found in release.yml");
    return workflowLines.slice(open + 1, close).join("\n");
  }
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "changelog-release-"));
  function awk(args) {
    const run = spawnSync("awk", args, { encoding: "utf8" });
    if (run.status !== 0) throw new Error("awk failed: " + run.stderr);
    return run.stdout;
  }
  function script(name, text) {
    const file = path.join(dir, name);
    fs.writeFileSync(file, text + "\n");
    return file;
  }
  function blocksOf(text) {
    const lines = text.split("\n");
    const found = [];
    for (let i = 0; i < lines.length; i += 1) {
      if (lines[i] !== "### Upgrade notes") continue;
      let end = i + 1;
      while (end < lines.length && !/^##{1,2} /.test(lines[end])) end += 1;
      const block = lines.slice(i, end).join("\n");
      if (!block.includes(RULE)) continue;
      let heading = i - 1;
      while (heading >= 0 && !/^## /.test(lines[heading])) heading -= 1;
      found.push({ block, heading: heading === -1 ? "" : lines[heading], start: i, end });
    }
    return found;
  }
  function placement(text, measuredVersion) {
    const found = blocksOf(text);
    if (found.length !== 1) throw new Error(found.length + " upgrade-notes blocks name " + RULE);
    const { block, heading } = found[0];
    if (heading === "## [Unreleased]") {
      const install = "npm install -g @playwright/cli@" + measuredVersion;
      if (!block.includes(install)) throw new Error("the unreleased notes do not name " + install);
      return "Unreleased";
    }
    const dated = DATED.exec(heading);
    if (!dated) throw new Error("the notes sit under " + JSON.stringify(heading));
    const version = dated.slice(1, 4).map(Number);
    const order = version[0] - LAST_MCP_RELEASE[0] || version[1] - LAST_MCP_RELEASE[1] || version[2] - LAST_MCP_RELEASE[2];
    if (order <= 0) throw new Error("the notes sit under " + version.join(".") + ", a release that still shipped the MCP server");
    if (!/npm install -g @playwright\/cli@[0-9]+\.[0-9]+\.[0-9]+/.test(block)) throw new Error("the released notes name no pinned install");
    return version.join(".");
  }
  function release(text, measuredVersion, version) {
    const before = placement(text, measuredVersion);
    const section = path.join(dir, "section.md");
    const source = path.join(dir, "source.md");
    fs.writeFileSync(section, "## [" + version + "] - 2099-01-01\n\n### Added\n\n- **release**: Synthetic generated entry\n");
    fs.writeFileSync(source, text);
    const released = awk(["-f", script("prepend.awk", program("Prepend section into CHANGELOG.md", /^\s*awk \x27\s*$/, /^\s*\x27 "\$SECTION" CHANGELOG\.md > /)), section, source]);
    const headings = released.split("\n").filter((line) => /^## /.test(line));
    const at = headings.indexOf("## [Unreleased]");
    if (at === -1 || headings.lastIndexOf("## [Unreleased]") !== at) throw new Error("the released file does not carry exactly one Unreleased heading");
    if (headings[at + 1] !== "## [" + version + "] - 2099-01-01") throw new Error("the generated section does not follow the Unreleased heading");
    const after = placement(released, measuredVersion);
    const expected = before === "Unreleased" ? version : before;
    if (after !== expected) throw new Error("the release left the notes under " + after + ", not " + expected);
    const releasedFile = path.join(dir, "released.md");
    fs.writeFileSync(releasedFile, released);
    const notes = awk(["-v", "ver=" + after, "-f", script("notes.awk", program("Extract release notes from CHANGELOG", /^\s*awk -v ver="\$VER" \x27\s*$/, /^\s*\x27 CHANGELOG\.md > /)), releasedFile]);
    if (!notes.includes(blocksOf(released)[0].block)) throw new Error("the release notes for " + after + " do not carry the upgrade notes");
    return { released, version: after };
  }
  function moveUnder(text, heading) {
    const lines = text.split("\n");
    const [found] = blocksOf(text);
    if (!found) throw new Error("no upgrade notes to move");
    const block = lines.slice(found.start, found.end);
    const rest = lines.slice(0, found.start).concat(lines.slice(found.end));
    const target = rest.findIndex((line) => line.startsWith(heading));
    if (target === -1) throw new Error("no " + heading + " section to move the notes into");
    return rest.slice(0, target + 2).concat(block, rest.slice(target + 2)).join("\n");
  }
  const PIN = /npm install -g @playwright\/cli@([^\s`"(),;]+)/g;
  function unreleasedSection(text) {
    const lines = text.split("\n");
    const at = lines.indexOf("## [Unreleased]");
    if (at === -1 || lines.lastIndexOf("## [Unreleased]") !== at) throw new Error("the changelog does not carry exactly one Unreleased heading");
    let end = at + 1;
    while (end < lines.length && !/^## /.test(lines[end])) end += 1;
    return { lines, at, end };
  }
  function unreleasedPins(text, measuredVersion) {
    const { lines, at, end } = unreleasedSection(text);
    const flat = lines.slice(at + 1, end).join(" ").replace(/\s+/g, " ");
    const pins = Array.from(flat.matchAll(PIN), (match) => match[1].replace(/\.+$/, ""));
    const foreign = pins.filter((pin) => pin !== measuredVersion);
    if (foreign.length) throw new Error("the Unreleased section names " + foreign.map((pin) => "@playwright/cli@" + pin).join(", ") + ", not the measured " + measuredVersion);
    return pins.length + (pins.length === 1 ? " pin" : " pins") + " at " + measuredVersion;
  }
  function withUnreleasedTail(text, injected) {
    const { lines, end } = unreleasedSection(text);
    return lines.slice(0, end).concat(injected, "", lines.slice(end)).join("\n");
  }
  const verdicts = [];
  function scenario(name, run) {
    try { verdicts.push(name + "\tok\t" + run()); }
    catch (error) { verdicts.push(name + "\tfail\t" + String(error.message || error).replace(/\s+/g, " ")); }
  }
  const changelog = fs.readFileSync(changelogFile, "utf8");
  const bumped = measured.replace(/[0-9]+$/, (patch) => String(Number(patch) + 1));
  try {
    scenario("placement", () => placement(changelog, measured));
    scenario("release", () => release(changelog, measured, "99.0.0").version);
    scenario("stale-section", () => placement(moveUnder(changelog, "## [0.21.1] - "), measured));
    scenario("bumped", () => {
      const shipped = release(changelog, measured, "99.0.0").released;
      return release(shipped, bumped, "99.1.0").version + " with measured " + bumped;
    });
    scenario("unreleased-pins", () => unreleasedPins(changelog, measured));
    scenario("foreign-pin", () => unreleasedPins(withUnreleasedTail(changelog, ["- **synthetic**: Upgrade with `npm install -g @playwright/cli@" + bumped + "`."]), measured));
    scenario("wrapped-pin", () => unreleasedPins(withUnreleasedTail(changelog, ["- **synthetic**: Upgrade with `npm install -g", "  @playwright/cli@" + bumped + "`."]), measured));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
  process.stdout.write(verdicts.join("\n") + "\n");
' "$RELEASE_YML" "$CHANGELOG_MD" "$PW_MEASURED" 2>&1)"
p9_verdict() { printf '%s\n' "$P9_VERDICTS" | awk -F '\t' -v name="$1" '$1 == name { print $2 "\t" $3 }'; }
case "$(p9_verdict placement)" in
  ok$'\t'*) check "P9a the upgrade notes are one block, under Unreleased with the measured pin or under a release after 0.21.1 ($(p9_verdict placement | cut -f2))" PASS ;;
  *) check "P9a the upgrade notes are one block, under Unreleased with the measured pin or under a release after 0.21.1 ($(p9_verdict placement | cut -f2))" FAIL ;;
esac
case "$(p9_verdict release)" in
  ok$'\t'*) check "P9b release.yml's own insertion and notes awk carry the upgrade notes into the release section and its notes ($(p9_verdict release | cut -f2))" PASS ;;
  *) check "P9b release.yml's own insertion and notes awk carry the upgrade notes into the release section and its notes ($(p9_verdict release | cut -f2))" FAIL ;;
esac
case "$(p9_verdict stale-section)" in
  fail$'\t'*'a release that still shipped the MCP server'*) check "P9c notes moved under 0.21.1 are refused" PASS ;;
  *) check "P9c notes moved under 0.21.1 are refused (got: $(p9_verdict stale-section))" FAIL ;;
esac
case "$(p9_verdict bumped)" in
  ok$'\t'*) check "P9d the released notes survive the next release and a bump of the measured version ($(p9_verdict bumped | cut -f2))" PASS ;;
  *) check "P9d the released notes survive the next release and a bump of the measured version ($(p9_verdict bumped | cut -f2))" FAIL ;;
esac
case "$(p9_verdict unreleased-pins)" in
  ok$'\t'*) check "P9e every npm install pin of @playwright/cli in the Unreleased section names the measured version ($(p9_verdict unreleased-pins | cut -f2))" PASS ;;
  *) check "P9e every npm install pin of @playwright/cli in the Unreleased section names the measured version ($(p9_verdict unreleased-pins | cut -f2))" FAIL ;;
esac
case "$(p9_verdict foreign-pin)" in
  fail$'\t'*'not the measured'*) check "P9f an install pin of another version at the end of the Unreleased section is refused" PASS ;;
  *) check "P9f an install pin of another version at the end of the Unreleased section is refused (got: $(p9_verdict foreign-pin))" FAIL ;;
esac
case "$(p9_verdict wrapped-pin)" in
  fail$'\t'*'not the measured'*) check "P9g an install pin of another version wrapped after -g at the end of the Unreleased section is refused" PASS ;;
  *) check "P9g an install pin of another version wrapped after -g at the end of the Unreleased section is refused (got: $(p9_verdict wrapped-pin))" FAIL ;;
esac

DRIVERS_MD="$SKILL_DIR/rules/drivers.md"
SERVICE_MD="$SKILL_DIR/rules/service-verification.md"
CLI_MD="$SKILL_DIR/rules/cli-verification.md"
MOBILE_MD="$SKILL_DIR/rules/mobile-verification.md"
DESKTOP_MD="$SKILL_DIR/rules/desktop-verification.md"
ATTACH_MD="$SKILL_DIR/rules/attach.md"
RESOURCES_JS="$SKILL_DIR/scripts/verify-run-resources.js"
RESOURCES_UNIT="$PLUGIN_DIR/tests/structure/verify-run-resources.test.js"
AUTOPILOT_DRIVERS="$PLUGIN_DIR/skills/autopilot/rules/drivers.md"
AUTOPILOT_PROBE="$PLUGIN_DIR/skills/autopilot/rules/probe.md"
COVER_DRIVERS="$PLUGIN_DIR/skills/cover/rules/drivers.md"
VERIFY_DOC="$PLUGIN_DIR/docs/verify-feature.md"
ACCEPTANCE_LIB="$PLUGIN_DIR/hooks/lib/acceptance-verify-v1.js"
P10_MISSING=""
for f in "$DRIVERS_MD" "$SERVICE_MD" "$CLI_MD" "$MOBILE_MD" "$DESKTOP_MD" "$ATTACH_MD" "$RESOURCES_JS" "$RESOURCES_UNIT" \
  "$AUTOPILOT_DRIVERS" "$AUTOPILOT_PROBE" "$COVER_DRIVERS" "$VERIFY_DOC" "$ACCEPTANCE_LIB"; do
  [ -f "$f" ] || P10_MISSING="$P10_MISSING ${f#"$PLUGIN_DIR"/}"
done
if [ -z "$P10_MISSING" ]; then
  check "P10a every driver rule file, the run-resource helper and its unit file exist" PASS
else
  check "P10a every driver rule file, the run-resource helper and its unit file exist (missing:$P10_MISSING)" FAIL
fi
DRIVERS_FLAT="$(tr '\n' ' ' < "$DRIVERS_MD" 2>/dev/null | tr -s ' ')"
MOBILE_FLAT="$(tr '\n' ' ' < "$MOBILE_MD" 2>/dev/null | tr -s ' ')"
DESKTOP_FLAT="$(tr '\n' ' ' < "$DESKTOP_MD" 2>/dev/null | tr -s ' ')"
DOC_FLAT="$(tr '\n' ' ' < "$VERIFY_DOC" 2>/dev/null | tr -s ' ')"
if ! grep -qF '${CLAUDE_PLUGIN_ROOT}' "$DRIVERS_MD" "$SERVICE_MD" "$CLI_MD" "$MOBILE_MD" "$DESKTOP_MD" 2>/dev/null \
  && grep -qF 'node "<absolute-plugin-root>/skills/verify-feature/scripts/verify-run-resources.js" list --run-dir "$RUN_DIR"' "$DRIVERS_MD" \
  && grep -qF '`node "<absolute-plugin-root>/skills/verify-feature/scripts/verify-run-resources.js" teardown --run-dir "<that path>"`' "$DRIVERS_MD" \
  && grep -qF 'Whenever a bundled rule file says `<absolute-plugin-root>`, replace it with this concrete absolute `ROOT`' <<<"$SKILL_FLAT" \
  && ! grep -qF 'verify-run-resources.js' "$SKILL_MD"; then
  check "P10b the driver rule files name the helper behind the plugin-root placeholder, which the skill tells the model to replace" PASS
else
  check "P10b the driver rule files name the helper behind the plugin-root placeholder, which the skill tells the model to replace" FAIL
fi
P10_VOCAB="$(node -e '
  const fs = require("node:fs");
  const args = process.argv.slice(1);
  const [config, drivers, skill, autopilotSkill, probe, cover, autopilotDrivers, doc] = args.slice(0, 8).map((file) => fs.readFileSync(file, "utf8"));
  const recorder = require(args[8]);
  const problems = [];
  const enumLine = config.split("\n").find((line) => /^  driver: /.test(line)) || "";
  const found = /#\s*([a-z| -]+?)\s+\(see drivers\.md\)/.exec(enumLine);
  if (!found) { process.stdout.write("the validate.driver enum line was not found"); process.exit(1); }
  const ids = found[1].split("|").map((id) => id.trim()).filter(Boolean);
  if (ids.length !== 9) problems.push("the enum names " + ids.length + " drivers");
  const section = (text, start, end) => {
    const from = text.indexOf(start);
    const to = from === -1 ? -1 : text.indexOf(end, from + start.length);
    return from === -1 || to === -1 ? "" : text.slice(from, to);
  };
  const tableIds = (text) => Array.from(text.matchAll(/^\| `([a-z-]+)` \|/gm), (match) => match[1]);
  const same = (label, list) => { if (list.join(",") !== ids.join(",")) problems.push(label + " lists [" + list.join(",") + "]"); };
  const sorted = (list) => Array.from(new Set(list)).sort().join(",");
  const sameSet = (label, list) => { if (sorted(list) !== sorted(ids)) problems.push(label + " names [" + sorted(list) + "]"); };
  const catalog = section(drivers, "## 1. Catalog", "## 2.");
  same("the drivers.md catalog", tableIds(catalog));
  const ruleFiles = { browser: "`rules/browser-verification.md`", api: "`rules/service-verification.md`", cli: "`rules/cli-verification.md`", library: "`rules/cli-verification.md`", async: "`rules/service-verification.md`", iac: "`rules/service-verification.md`", mobile: "`rules/mobile-verification.md`", desktop: "`rules/desktop-verification.md`", custom: "this file, section 7" };
  for (const match of catalog.matchAll(/^\| `([a-z-]+)` \| [^|]* \| ([^|]*) \|/gm)) {
    if (!(match[1] in ruleFiles) || !match[2].startsWith(ruleFiles[match[1]])) problems.push("the catalog routes " + match[1] + " to " + match[2].trim());
  }
  sameSet("the autopilot driver catalog", [
    ...tableIds(section(autopilotDrivers, "## Tier 1 ", "### ")),
    ...Array.from(section(autopilotDrivers, "## Tier 1.5", "## Choosing").matchAll(/^- `([a-z-]+)` — /gm), (match) => match[1]),
  ]);
  const coverList = (/unchanged \(([^;]*);/.exec(cover.replace(/\s+/g, " ")) || [null, ""])[1];
  sameSet("the cover driver list", Array.from(coverList.matchAll(/`([a-z-]+)`/g), (match) => match[1]));
  same("the drivers.md evidence-plane table", tableIds(section(drivers, "## 3. Evidence planes", "## 4.")));
  same("the docs driver table", tableIds(section(doc, "## What it can verify", "## How the browser is fenced")));
  sameSet("the acceptance recorder drivers", recorder.DRIVERS);
  const seams = (autopilotSkill.split("\n").find((line) => /^\s+browser \| api \| /.test(line)) || "").replace("(rules/drivers.md)", "");
  same("the autopilot seams line", seams.split("|").map((id) => id.trim()).filter(Boolean));
  const skillRow = skill.split("\n").find((line) => line.startsWith("| `--driver=<id>` |")) || "";
  const autopilotRow = autopilotSkill.split("\n").find((line) => line.startsWith("| `--driver=<name>` |")) || "";
  const flatProbe = probe.replace(/\s+/g, " ");
  for (const id of ids) {
    if (!skillRow.includes("`" + id + "`")) problems.push("the skill --driver row misses " + id);
    if (!autopilotRow.includes("`" + id + "`")) problems.push("the autopilot --driver row misses " + id);
    if (!flatProbe.includes("→ `" + id + "`")) problems.push("the autopilot probe misses " + id);
  }
  for (const [name, text] of [["verify-feature SKILL.md", skill], ["autopilot SKILL.md", autopilotSkill], ["autopilot probe.md", probe], ["autopilot drivers.md", autopilotDrivers], ["cover drivers.md", cover]]) {
    if (text.includes("desktop-native")) problems.push(name + " still names desktop-native");
  }
  if (/web app \(\+ electron/.test(autopilotDrivers)) problems.push("autopilot drivers.md still files Electron under browser");
  if (problems.length > 0) { process.stdout.write(problems.join("; ")); process.exit(1); }
  process.stdout.write(ids.join(","));
' "$AUTOPILOT_CONFIG" "$DRIVERS_MD" "$SKILL_MD" "$AUTOPILOT_SKILL" "$AUTOPILOT_PROBE" "$COVER_DRIVERS" "$AUTOPILOT_DRIVERS" "$VERIFY_DOC" "$ACCEPTANCE_LIB" 2>&1)"
P10_VOCAB_RC=$?
if [ "$P10_VOCAB_RC" = "0" ] \
  && grep -qF 'apply to `browser` rows only; `rules/drivers.md` section 8 holds what every other row does instead.' <<<"$SKILL_FLAT" \
  && grep -qxF '## 8. Every other driver, phase by phase' "$DRIVERS_MD"; then
  check "P10c one driver vocabulary ($P10_VOCAB) across the recipe enum, the catalog, the evidence planes, the docs, the skill, autopilot and cover, the acceptance recorder, and each driver's rule file" PASS
else
  check "P10c one driver vocabulary across the recipe enum, the catalog, the evidence planes, the docs, the skill, autopilot and cover, the acceptance recorder, and each driver's rule file ($P10_VOCAB)" FAIL
fi
if grep -qF '`--mode=remote` together with a `--driver` other than `browser` stops the same way, in memory, with `remote mode supports the browser driver only`.' <<<"$SKILL_FLAT" \
  && grep -qF 'In `remote` mode a row whose driver is not `browser` is PARTIAL, because remote mode supports the browser driver only.' <<<"$SKILL_FLAT" \
  && grep -qF 'Remote mode stays browser-only.' "$DRIVERS_MD" \
  && grep -qF 'Remote mode supports the `browser` driver only.' <<<"$DOC_FLAT"; then
  check "P10d remote mode stays browser-only, refused in memory for another driver" PASS
else
  check "P10d remote mode stays browser-only, refused in memory for another driver" FAIL
fi
if grep -qF 'Proving it only through `api`, `library`, `async` or a log caps that criterion at PARTIAL' <<<"$DRIVERS_FLAT" \
  && grep -qF 'or a criterion the user sees was proven only through a non-UI driver.' <<<"$SKILL_FLAT" \
  && grep -qF 'every acceptance criterion has the evidence planes its driver requires' <<<"$SKILL_FLAT"; then
  check "P10e a criterion the user sees caps at PARTIAL without a UI driver, and PASS needs each driver's planes" PASS
else
  check "P10e a criterion the user sees caps at PARTIAL without a UI driver, and PASS needs each driver's planes" FAIL
fi
P10_MOBILE_MISSING=""
for needle in \
  'Simulators and emulators only: never a physical device, and never a simulator or emulator the user already has.' \
  'node "<absolute-plugin-root>/skills/verify-feature/scripts/verify-run-resources.js" create-simulator --run-dir "$RUN_DIR" --device-type' \
  'which reads the UDID from stdout only' \
  'Never put `name=` in a destination' \
  '-derivedDataPath "$RUN_DIR/DerivedData" -disableAutomaticPackageResolution build' \
  "Pass the run's UDID on EVERY call" \
  'Every `adb` call names `-s <serial>`.' \
  'Never `./gradlew installDebug`'; do
  grep -qF -- "$needle" <<<"$MOBILE_FLAT" || P10_MOBILE_MISSING="$P10_MOBILE_MISSING [$needle]"
done
grep -qF 'Never `xcrun simctl delete all`, `delete unavailable`, `shutdown all` or `erase`' <<<"$DRIVERS_FLAT" || P10_MOBILE_MISSING="$P10_MOBILE_MISSING [bulk simctl verbs]"
if [ -z "$P10_MOBILE_MISSING" ]; then
  check "P10f mobile runs on a run-owned simulator or emulator only, with a stdout-only UDID, an id destination and no bulk verb" PASS
else
  check "P10f mobile runs on a run-owned simulator or emulator only, with a stdout-only UDID, an id destination and no bulk verb (missing:$P10_MOBILE_MISSING)" FAIL
fi
if grep -qF 'Never `open`, Finder, the Dock or another launcher' <<<"$DESKTOP_FLAT" \
  && grep -qF 'App-window screenshots only, never the full screen' <<<"$DESKTOP_FLAT" \
  && grep -qF 'When it already exists and the recipe names no isolation switch, do not launch the app' <<<"$DESKTOP_FLAT" \
  && grep -qF 'addressed by process id, never by name' <<<"$DESKTOP_FLAT"; then
  check "P10g desktop launches the build under the supervisor, captures the app window only and never touches the user's data" PASS
else
  check "P10g desktop launches the build under the supervisor, captures the app window only and never touches the user's data" FAIL
fi
if grep -qF "An in-app browser pane or a browser extension drives the user's own browser profile outside the consent gate." <<<"$SKILL_FLAT" \
  && grep -qF 'Never a host browser tool.' "$DRIVERS_MD" \
  && grep -qF 'Simulators and emulators, never a physical device' <<<"$DRIVERS_FLAT"; then
  check "P10h no host browser tool and no physical device, for any driver" PASS
else
  check "P10h no host browser tool and no physical device, for any driver" FAIL
fi
P10_SETUP_MISSING=""
for row in '| Xcode app |' '| Android app |' '| Cross-platform mobile |' '| Electron or Tauri |' '| CLI |' '| Library |' '| Infrastructure |' '| Worker |' '  driver: mobile' '  driver: cli'; do
  grep -qF -- "$row" "$SETUP_MD" || P10_SETUP_MISSING="$P10_SETUP_MISSING [$row]"
done
if [ -z "$P10_SETUP_MISSING" ]; then
  check "P10i setup detects the non-web stacks and writes a build driver's block" PASS
else
  check "P10i setup detects the non-web stacks and writes a build driver's block (missing:$P10_SETUP_MISSING)" FAIL
fi
P10_HELPER="$(node -e '
  const fs = require("node:fs");
  const helper = require(process.argv[1]);
  const drivers = fs.readFileSync(process.argv[2], "utf8");
  const problems = [];
  const kinds = Array.isArray(helper.RECORD_KINDS) ? helper.RECORD_KINDS : [];
  if (kinds.join(",") !== "android-emulator,tmux-socket,kind-cluster,container") problems.push("RECORD_KINDS is [" + kinds.join(",") + "]");
  if (!drivers.includes("record --kind <" + kinds.join("\\|") + "> --id <id>")) problems.push("the drivers.md verb table does not name every record kind");
  if (helper.NAME_PREFIX !== "zensu-verify-" || !drivers.includes("prefix=zensu-verify-<run>")) problems.push("the name prefix differs between the helper and drivers.md");
  const from = drivers.indexOf("## 5. Run-owned resources");
  const to = from === -1 ? -1 : drivers.indexOf("## 6.", from);
  const table = from === -1 || to === -1 ? "" : drivers.slice(from, to);
  const listed = Array.from(table.matchAll(/^\| `([a-z-]+)[ `]/gm), (match) => match[1]).sort().join(",");
  const verbs = Array.isArray(helper.VERB_NAMES) ? helper.VERB_NAMES.slice().sort().join(",") : "";
  if (verbs === "" || listed !== verbs) problems.push("the drivers.md verb table lists [" + listed + "], the helper has [" + verbs + "]");
  if (problems.length > 0) { process.stdout.write(problems.join("; ")); process.exit(1); }
' "$RESOURCES_JS" "$DRIVERS_MD" 2>&1)"
P10_HELPER_RC=$?
if [ "$P10_HELPER_RC" = "0" ] \
  && grep -qF "run the run-resource helper's \`teardown\` for \`\$RUN_DIR\` before the run directory is deleted" <<<"$PHASE4"; then
  check "P10j the helper's verbs, record kinds and name prefix match the catalog, and Phase 4 tears down through it before the run directory goes" PASS
else
  check "P10j the helper's verbs, record kinds and name prefix match the catalog, and Phase 4 tears down through it before the run directory goes ($P10_HELPER)" FAIL
fi
CONFIG_INPUTS="$(awk '/^### Driver blocks and recipe inputs/{p=1;next} /^### /{p=0} p' "$AUTOPILOT_CONFIG" | tr '\n' ' ' | tr -s ' ')"
DRIVERS_SELECT="$(awk '/^## 2\. Selecting drivers/{p=1;next} /^## /{p=0} p' "$DRIVERS_MD" | tr '\n' ' ' | tr -s ' ')"
P10_INPUTS_MISSING=""
for input in ZENSU_VERIFY_RUN_DIR ZENSU_VERIFY_PORT ZENSU_VERIFY_DEVICE; do
  grep -qF -- "\`$input\`" <<<"$CONFIG_INPUTS" || P10_INPUTS_MISSING="$P10_INPUTS_MISSING [config.md $input]"
  grep -qF -- "\`$input\`" <<<"$DRIVERS_SELECT" || P10_INPUTS_MISSING="$P10_INPUTS_MISSING [drivers.md $input]"
done
grep -qE '^  exercise: ' "$AUTOPILOT_CONFIG" || P10_INPUTS_MISSING="$P10_INPUTS_MISSING [validate.exercise]"
grep -qF 'The project supplies `validate.exercise` and `validate.assert`' "$DRIVERS_MD" || P10_INPUTS_MISSING="$P10_INPUTS_MISSING [custom scripts]"
grep -qF '${ZENSU_VERIFY_RUN_DIR:?}/bin/tool' "$SETUP_MD" || P10_INPUTS_MISSING="$P10_INPUTS_MISSING [guarded setup input]"
if grep -qE '\$ZENSU_VERIFY_(RUN_DIR|DEVICE)' "$SETUP_MD" "$AUTOPILOT_CONFIG"; then
  P10_INPUTS_MISSING="$P10_INPUTS_MISSING [unguarded recipe input]"
fi
if [ -z "$P10_INPUTS_MISSING" ]; then
  check "P10k the recipe schema and the driver catalog name every recipe input, and a shared recipe spells them guarded" PASS
else
  check "P10k the recipe schema and the driver catalog name every recipe input, and a shared recipe spells them guarded (missing:$P10_INPUTS_MISSING)" FAIL
fi
SERVICE_FLAT="$(tr '\n' ' ' < "$SERVICE_MD" 2>/dev/null | tr -s ' ')"
CLI_FLAT="$(tr '\n' ' ' < "$CLI_MD" 2>/dev/null | tr -s ' ')"
P10_SAFETY_MISSING=""
for needle in \
  'A deployed host is never a target: remote API verification is not supported' \
  'carries `--max-redirs 0` and never `-L`' \
  'Never print response headers' \
  'Never a real account and never a credential from the chat.' \
  'Never a shared or deployed broker.' \
  'Never a real account, a remote backend or remote state.' \
  "Never the user's cloud credentials." \
  'EVERY `kubectl` and `helm` call passes `--kubeconfig "$RUN_DIR/kubeconfig"`' \
  'lint them when a linter is installed. Never deploy.'; do
  grep -qF -- "$needle" <<<"$SERVICE_FLAT" || P10_SAFETY_MISSING="$P10_SAFETY_MISSING [$needle]"
done
for needle in \
  'Never install or publish the artifact.' \
  "Run the worktree's build, never an installed copy." \
  'A prompt that waits for input is a failed row, not a hang.' \
  'tmux -f /dev/null -L <prefix>-tui new-session' \
  'Never `tmux kill-server` without `-L`'; do
  grep -qF -- "$needle" <<<"$CLI_FLAT" || P10_SAFETY_MISSING="$P10_SAFETY_MISSING [$needle]"
done
grep -qF '**No bulk verbs.** Never `xcrun simctl delete all`, `delete unavailable`, `shutdown all` or `erase`, never `adb emu kill`, never a `docker rm` by pattern, never `kind delete clusters --all`, never `tmux kill-server` without `-L`, never `pkill` or `killall`.' <<<"$DRIVERS_FLAT" \
  || P10_SAFETY_MISSING="$P10_SAFETY_MISSING [no bulk verbs]"
if [ -z "$P10_SAFETY_MISSING" ]; then
  check "P10l the service and CLI drivers keep off deployed targets, real accounts, installs and bulk verbs" PASS
else
  check "P10l the service and CLI drivers keep off deployed targets, real accounts, installs and bulk verbs (missing:$P10_SAFETY_MISSING)" FAIL
fi
ATTACH_FLAT="$(tr '\n' ' ' < "$ATTACH_MD" 2>/dev/null | tr -s ' ')"
if grep -qF 'skip runtime preparation entirely and follow `rules/attach.md`.' <<<"$SKILL_FLAT" \
  && grep -qF 'never stop, signal, or restart the attached process' <<<"$ATTACH_FLAT" \
  && grep -qF 'report "attached runtime, identity unproven" otherwise, which caps the verdict at PARTIAL' <<<"$ATTACH_FLAT" \
  && grep -qF 'Attach applies to `browser` and `api` rows; a build driver always builds and launches its own copy.' <<<"$ATTACH_FLAT"; then
  check "P10m attach mode loads its own rule file, which boots nothing and caps an unproven identity at PARTIAL" PASS
else
  check "P10m attach mode loads its own rule file, which boots nothing and caps an unproven identity at PARTIAL" FAIL
fi
if grep -qF 'read `rules/browser-verification.md` section 1 before that call.' <<<"$SKILL_FLAT" \
  && grep -qF 'is read for the report and never written, edited or deleted' <<<"$SKILL_FLAT" \
  && grep -qF 'never answer it on their behalf and never work around a refusal' <<<"$BROWSER_FLAT" \
  && grep -qF 'the browser refuses every connection to a host and port outside the run config; WebRTC over UDP is the one exception.' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'is not fenced by the run config' <<<"$BROWSER_FLAT" \
  && grep -qF 'Only the PostToolUse hook writes it.' <<<"$BROWSER_FLAT"; then
  check "P10n consent reads the browser rule before the first browser call and never writes the consent memory" PASS
else
  check "P10n consent reads the browser rule before the first browser call and never writes the consent memory" FAIL
fi
if grep -qF "serviceWorkers: 'allow'" "$BROWSER_CONFIG" \
  && ! grep -qF "serviceWorkers: 'block'" "$BROWSER_CONFIG" \
  && grep -qF '**A driver fence is never worked around.** It is a state the driver can never show, whoever drives it, and no driver has one today (`rules/acceptance-consent.md` names them).' <<<"$DRIVERS_FLAT" \
  && grep -qF 'Report that row PARTIAL with the cause `driver fence`, and in chain mode record the criterion `partial` with that cause.' <<<"$DRIVERS_FLAT" \
  && grep -qF 'Never observe it through another browser session or another program.' <<<"$DRIVERS_FLAT" \
  && grep -qF "name it in the report as the check for the criterion's \`## Manual Acceptance\` row (\`rules/acceptance-consent.md\`)." <<<"$DRIVERS_FLAT" \
  && grep -qF "The run config allows service workers, so a page under a worker's control can be answered from the worker's cache." <<<"$BROWSER_FLAT" \
  && grep -qF 'When a scenario asserts fresh server content, say in the report whether the response came from the network and what showed it; when the run cannot tell, say that.' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'blocks service workers' <<<"$BROWSER_FLAT" \
  && ! grep -qF 'blocks service workers' <<<"$DRIVERS_FLAT"; then
  check "P10o a browser run reads that service workers run and names a cached answer, the driver fence stays a category no driver fills today, and the helper writes the value that text describes" PASS
else
  check "P10o a browser run reads that service workers run and names a cached answer, the driver fence stays a category no driver fills today, and the helper writes the value that text describes" FAIL
fi
if grep -qF "Service workers run in this browser, as they do in a user's." <<<"$DOC_FLAT" \
  && grep -qF "An update prompt, a filled cache and a page under a worker's control can be verified." <<<"$DOC_FLAT" \
  && grep -qF 'Offline behaviour and background sync cannot be driven, because the gate admits no command that takes the browser offline, and a push subscription fails in this browser with a permission error.' <<<"$DOC_FLAT" \
  && grep -qF 'or a driver fence rules the state out: a state the driver can never show, whoever drives it, which no driver has today)' <<<"$DOC_FLAT" \
  && grep -qF 'and for a driver fence only the last two, because no access lifts it' <<<"$DOC_FLAT" \
  && grep -qF 'A request, a WebSocket, a worker'"'"'s request or a server redirect to any other target therefore fails, with `net::ERR_PROXY_CONNECTION_FAILED`.' <<<"$DOC_FLAT" \
  && grep -qF 'WebRTC over UDP is outside both layers.' <<<"$DOC_FLAT" \
  && ! grep -qF 'Blocking service workers' <<<"$DOC_FLAT" \
  && ! grep -qF 'blocks service workers' <<<"$DOC_FLAT" \
  && ! grep -qF 'is not fenced by it, which is an open gap' <<<"$DOC_FLAT"; then
  check "P10p the operator doc states the two fence layers, says service workers run and what still cannot be driven, and keeps the driver fence as a category with its two-option question in the chain paragraph" PASS
else
  check "P10p the operator doc states the two fence layers, says service workers run and what still cannot be driven, and keeps the driver fence as a category with its two-option question in the chain paragraph" FAIL
fi
if grep -qF 'A request, a WebSocket or a server redirect to any other target fails; WebRTC over UDP is the one exception.' <<<"$SKILL_FLAT" \
  && ! grep -qF "a shared worker's fetch" <<<"$SKILL_FLAT" \
  && ! grep -qF 'every HTTP(S) subresource request' <<<"$SKILL_FLAT" \
  && grep -qF "A request, a WebSocket, a worker's request and a server redirect are refused alike" <<<"$BROWSER_FLAT" \
  && ! grep -qF "a shared worker's fetch is not" <<<"$BROWSER_FLAT" \
  && grep -qF 'a WebSocket and a server redirect included; WebRTC over UDP is the one exception' <<<"$AUTOPILOT_CONFIG_FLAT" \
  && ! grep -qF 'which are open gaps' <<<"$AUTOPILOT_CONFIG_FLAT"; then
  check "P10q the skill text and the rule files name WebRTC over UDP as the fence's one exception and a worker's request among the refused ones, and keep no earlier exception wording" PASS
else
  check "P10q the skill text and the rule files name WebRTC over UDP as the fence's one exception and a worker's request among the refused ones, and keep no earlier exception wording" FAIL
fi
ACCEPTANCE_RULE="$SKILL_DIR/rules/acceptance-evidence.md"
ACCEPTANCE_FLAT="$(tr '\n' ' ' < "$ACCEPTANCE_RULE" 2>/dev/null | tr -s ' ')"
if [ -f "$ACCEPTANCE_RULE" ] && grep -qF 'prints only' "$SKILL_MD" \
  && grep -qF 'what `rules/acceptance-evidence.md` allows, because the evidence runner prints the tail of its' "$SKILL_MD" \
  && ! grep -qF 'discards its' "$SKILL_MD" \
  && grep -qF 'Print at most 20 such lines of at most 160 characters each.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'a fixed check name, such as `total-rounding`, never built from input or output;' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'a loopback port alone proves nothing.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'Never redact a log with a pattern and call the rest safe.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'keep the plain discarding form' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'A setup or launch failure does not show that the criterion fails: fix the setup and run the check again.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'only when its cause is one this environment cannot provide (`rules/acceptance-consent.md`).' <<<"$ACCEPTANCE_FLAT" \
  && ! grep -qF 'record `partial` with its category.' <<<"$ACCEPTANCE_FLAT" \
  && ! grep -qF 'and `partial` for one the failure left unproven' <<<"$ACCEPTANCE_FLAT"; then
  check "P12 an exit-code check prints only the bounded synthetic diagnostics of rules/acceptance-evidence.md, never raw output" PASS
else
  check "P12 an exit-code check prints only the bounded synthetic diagnostics of rules/acceptance-evidence.md, never raw output" FAIL
fi
if grep -qF 'that file also says how one run backs several ACs.' <<<"$(tr '\n' ' ' < "$SKILL_MD" | tr -s ' ')" \
  && grep -qF 'Run it once and record each criterion it covers on its own, citing the same `er1_…` id:' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'never run the identical check again per criterion only to get another record id.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'never which criterion the check asserted: keeping that mapping honest is yours.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'After any edit the run backs nothing; run the check again.' <<<"$ACCEPTANCE_FLAT" \
  && grep -qF 'A failed run backs no `pass`.' <<<"$ACCEPTANCE_FLAT"; then
  check "P12a one observed acceptance run backs every criterion it asserts, each recorded on its own, until the tree changes" PASS
else
  check "P12a one observed acceptance run backs every criterion it asserts, each recorded on its own, until the tree changes" FAIL
fi
REPORT_FLAT="$(tr '\n' ' ' < "$REPORT_MD" | tr -s ' ')"
EVIDENCE_REPORT_LIB="$PLUGIN_DIR/hooks/lib/evidence-report-v1.js"
ZENSU_LOG_SH="$PLUGIN_DIR/hooks/lib/zensu-log.sh"
P11_HEAD='CLAUDE_PLUGIN_DATA="<absolute-plugin-data>" bash "<absolute-plugin-root>/hooks/lib/zensu-log.sh"'
if [ "$(grep -cF "$P11_HEAD --report-begin --run-dir " "$REPORT_MD")" = 1 ] \
  && [ "$(grep -cF "$P11_HEAD --report-add --report <id> --kind image " "$REPORT_MD")" = 1 ] \
  && [ "$(grep -cF "$P11_HEAD --report-add --report <id> --kind request " "$REPORT_MD")" = 1 ] \
  && [ "$(grep -cF "$P11_HEAD --report-step --report <id> " "$REPORT_MD")" = 1 ] \
  && [ "$(grep -cF "$P11_HEAD --report-render --report <id> " "$REPORT_MD")" = 1 ] \
  && grep -qF -- '`--report-list [--limit <n>]`' "$REPORT_MD" \
  && grep -qF -- '`--report-export --report <id>`' "$REPORT_MD" \
  && ! grep -qF 'playwright-cli' "$REPORT_MD" \
  && ! grep -qF '${CLAUDE_PLUGIN' "$REPORT_MD" \
  && [ "$(grep -cF '<<' "$REPORT_MD")" = 4 ] \
  && [ "$(grep -cF "<<'REPORT_<hex>'" "$REPORT_MD")" = 4 ] \
  && [ "$(grep -cxF 'REPORT_<hex>' "$REPORT_MD")" = 4 ] \
  && grep -qF 'Replace `<hex>` in the heredoc delimiter with eight random hex digits, new for each call and the same on both lines' <<<"$REPORT_FLAT"; then
  check "P11a rules/report.md spells one command each for begin, add (image and request), step and render behind the plugin placeholders, each heredoc behind a fresh random delimiter, and names list and export" PASS
else
  check "P11a rules/report.md spells one command each for begin, add (image and request), step and render behind the plugin placeholders, each heredoc behind a fresh random delimiter, and names list and export" FAIL
fi
P11_DRIFT="$(node -e '
  const fs = require("fs");
  const [lib, shell, ...files] = process.argv.slice(1);
  const allowed = require(lib).VERB_ARGUMENTS;
  const src = fs.readFileSync(shell, "utf8");
  const bool = /^\s*(--attach(?:\|--[a-z-]+)*)\)\s*$/m.exec(src);
  const valued = /^\s*(--run-dir(?:\|--[a-z-]+)+)\)\s*$/m.exec(src);
  if (!bool || !valued) {
    console.log("the report flag list of zensu-log.sh was not found");
    process.exit(0);
  }
  const shellFlags = new Set([...bool[1].split("|"), ...valued[1].split("|")].map((flag) => flag.slice(2)));
  const verbFlags = new Set(Object.values(allowed).flat());
  const skillFlags = ["config", "setup", "scope", "acceptance-record", "acceptance-status"];
  const known = (flag) => /^report-(begin|add|step|render|list|export)$/.test(flag) || skillFlags.includes(flag)
    || (verbFlags.has(flag) && shellFlags.has(flag));
  const spans = (text) => {
    const pieces = [];
    const rest = text.replace(/^```[^\n]*\n([\s\S]*?)^```$/gm, (all, body) => { pieces.push(...body.split("\n")); return ""; });
    rest.replace(/`([^`]+)`/g, (all, body) => { pieces.push(body.replace(/\s+/g, " ")); return ""; });
    return pieces;
  };
  const strays = (text) => [...new Set(spans(text).flatMap((piece) => [...piece.matchAll(/(?:^|[\s\[(])--([a-z][a-z-]*)/g)].map((m) => m[1])))]
    .filter((flag) => !known(flag));
  const calls = (text) => {
    const pieces = spans(text);
    const found = [];
    for (const piece of pieces) {
      const verb = /--report-(begin|add|step|render|list|export)\b/.exec(piece);
      if (!verb) continue;
      const after = piece.slice(verb.index + verb[0].length);
      found.push({ verb: verb[1], flags: [...after.matchAll(/(?:^|[\s\[])--([a-z][a-z-]*)/g)].map((m) => m[1]) });
    }
    return found;
  };
  const faults = (found) => found.flatMap(({ verb, flags }) => flags.flatMap((flag) => [
    ...(allowed[verb].includes(flag) ? [] : [`--report-${verb} --${flag} is not in VERB_ARGUMENTS`]),
    ...(shellFlags.has(flag) ? [] : [`--report-${verb} --${flag} is not in the shell flag list`]),
  ]));
  const out = [];
  if (faults(calls("`--report-add --report <id> --caption x`")).length === 0
    || faults(calls("```bash\nzensu-log.sh --report-step --report x --title y\n```")).length === 0
    || faults(calls("`--report-list [--limit <n>]`")).length !== 0
    || strays("`--bogus-flag` beside `--scope acceptance`, `--report-step` and `--authenticated`").join(",") !== "bogus-flag") out.push("the drift scan does not tell a known flag from an unknown one");
  const minimum = [7, 5, 3];
  files.forEach((file, index) => {
    const found = calls(fs.readFileSync(file, "utf8"));
    const flagged = found.filter((call) => call.flags.length > 0).length;
    if (flagged < minimum[index]) out.push(`${file}: ${flagged} calls with flags, expected at least ${minimum[index]}`);
    out.push(...faults(found).map((fault) => `${file}: ${fault}`));
    if (index === 0) {
      out.push(...strays(fs.readFileSync(file, "utf8")).map((flag) => `${file}: --${flag} is neither a report flag nor a skill flag the file names`));
      const verbs = new Set(found.map((call) => call.verb));
      for (const verb of ["begin", "add", "step", "render", "list", "export"]) if (!verbs.has(verb)) out.push(`${file}: no --report-${verb} call`);
    }
  });
  console.log(out.length === 0 ? "ok" : out.join("; "));
' "$EVIDENCE_REPORT_LIB" "$ZENSU_LOG_SH" "$REPORT_MD" "$DRIVERS_MD" "$BROWSER_MD" 2>&1)"
if [ "$P11_DRIFT" = ok ] \
  && grep -qF "\`--authenticated\` on a row that ran signed in, through a recipe login or a visible manual login, marks the report's run as authenticated." <<<"$REPORT_FLAT"; then
  check "P11b every --report-<verb> call in the report, driver and browser rules names only flags the module and the shell accept for that verb, every flag rules/report.md names in code is one, and --authenticated marks a signed-in run" PASS
else
  check "P11b every --report-<verb> call in the report, driver and browser rules names only flags the module and the shell accept for that verb, every flag rules/report.md names in code is one, and --authenticated marks a signed-in run ($P11_DRIFT)" FAIL
fi
P11_MOVED_MISSING=""
for line in '| Scenario | Driver | Pri | Expected | Observed | Evidence | Result |' '- **Target:**' '- **Coverage:**' '- **Console:**' \
  '- **Network:**' '- **Visual:**' '- **Reproduction:**' '- **Consent:**' '- **Limitations:**' '- **Other drivers:**'; do
  grep -qF -- "$line" "$REPORT_MD" || P11_MOVED_MISSING="$P11_MOVED_MISSING report.md:$line"
  ! grep -qF -- "$line" "$SKILL_MD" || P11_MOVED_MISSING="$P11_MOVED_MISSING SKILL.md:$line"
done
if [ -z "$P11_MOVED_MISSING" ] \
  && grep -qF "This common \`\$RUN_DIR\` must exist before runtime or authentication preparation. Right after it exists, begin the run's evidence report as \`rules/report.md\` section 1 says; in that file \`<absolute-plugin-root>\` is \`\${CLAUDE_PLUGIN_ROOT}\` and \`<absolute-plugin-data>\` is \`\${CLAUDE_PLUGIN_DATA}\`." <<<"$SKILL_FLAT" \
  && grep -qF "Add each capture to the evidence report right after you inspected it, and write each matrix row when it is finished (\`rules/report.md\` sections 2 and 3)." <<<"$SKILL_FLAT" \
  && grep -qF "Render the evidence report first (\`rules/report.md\` section 4), then write the report to the user in the format of its section 5, its location right above the final verdict line." <<<"$SKILL_FLAT" \
  && grep -qF "Parallel execution is allowed only when no evidence report is begun and each lane has its own run directory, run config and \`zensu-verify\` session" <<<"$SKILL_FLAT" \
  && grep -qF "While a report is begun, \`SKILL.md\` Phase 3 allows no parallel lanes: a report takes only the files of its own run directory" <<<"$REPORT_FLAT" \
  && grep -qF 'Verdict rules:' "$SKILL_MD" && grep -qF 'VERIFY-FEATURE-VERDICT: PASS' "$SKILL_MD" \
  && grep -qF 'Add a capture right after you opened and inspected it, never in a batch at the end' <<<"$REPORT_FLAT" \
  && grep -qF 'stands right above the final verdict line' <<<"$REPORT_FLAT"; then
  check "P11c SKILL.md begins, feeds and renders the report through rules/report.md, whose section 5 now holds the Phase 5 table and its nine bullets, and allows parallel lanes only while no report is begun" PASS
else
  check "P11c SKILL.md begins, feeds and renders the report through rules/report.md, whose section 5 now holds the Phase 5 table and its nine bullets, and allows parallel lanes only while no report is begun (missing:$P11_MOVED_MISSING)" FAIL
fi
if grep -qF '**Exit 0**: begun.' <<<"$REPORT_FLAT" \
  && grep -qF '**Exit 3**: reports are switched off (`evidence.report.enabled` is false). Run no other report verb, and the report to the user carries no location line.' <<<"$REPORT_FLAT" \
  && grep -qF '**Exit 1 or 2**: a refusal or a fault. The run goes on without a report and its verdict does not change: name the printed cause and its remedy under Limitations, and write `Evidence report: none — <cause>` as the location line. Never edit `.gitignore`, `.git/info/exclude` or any other file to satisfy a remedy;' <<<"$REPORT_FLAT" \
  && grep -qF 'Chain mode passes `--log "<run log>"`, double-quoted like `--run-dir`, and no `AC-###:` line' <<<"$REPORT_FLAT" \
  && grep -qF 'In matrix mode every criterion Phase 0 step 4 stated gets one `AC-###:` line of at most 400 characters, in the order Phase 0 stated them: a supplied id stays when it reads `AC-` and digits with at most one lowercase letter after them' <<<"$REPORT_FLAT" \
  && grep -qF 'every other criterion, an `FR-###` one included, gets the next free `AC-###` id and keeps its own label at the start of its text' <<<"$REPORT_FLAT" \
  && grep -qF 'A further line saying that `--report-render` will refuse a PASS means the working tree could not be fingerprinted, so this run cannot end PASS: tell the user so at once, with the printed cause and remedy, then go on' <<<"$REPORT_FLAT" \
  && grep -qF 'In a local run in matrix mode, a file that a runtime, fixture or authentication step writes outside `.zensu/` and git does not ignore changes the working tree after begin, and render refuses a PASS for it (section 4); a recipe written under `.zensu/` does not count.' <<<"$REPORT_FLAT" \
  && ! grep -qF 'A file that setup writes' <<<"$REPORT_FLAT" \
  && ! grep -qF 'begin wrote nothing' <<<"$REPORT_FLAT" \
  && grep -qF 'not begun, because evidence.report.enabled is false' "$EVIDENCE_REPORT_LIB" \
  && grep -qF 'code: 3, lines' "$EVIDENCE_REPORT_LIB"; then
  check "P11d a run whose report cannot begin goes on with its verdict, names the cause and edits no ignore file, a begin that puts PASS out of reach tells the user at once, and the criteria lines follow the mode" PASS
else
  check "P11d a run whose report cannot begin goes on with its verdict, names the cause and edits no ignore file, a begin that puts PASS out of reach tells the user at once, and the criteria lines follow the mode" FAIL
fi
if grep -qF -- '--report-export --report <id> --to-project' <<<"$REPORT_FLAT" \
  && grep -qF "When one of your tools shows a file to the user in the host's own viewer, such as \`SendUserFile\` with display \`render\` and status \`normal\` in the Claude desktop app, send \`<page>\` with it." <<<"$REPORT_FLAT" \
  && grep -qF "Otherwise print one command that opens \`<page>\` on this session's platform, in a \`bash\` block right above the location line: \`open \"<page>\"\` on macOS, \`xdg-open \"<page>\"\` on Linux and \`start \"\" \"<page>\"\` on Windows." <<<"$REPORT_FLAT" \
  && grep -qF "Print that command as well when the viewer tool reports an error or no delivery, or when \`<page>\` lies outside this session's working directory, as it does after \`/zensu:adopt-session\` moved the session to another worktree." <<<"$REPORT_FLAT" \
  && grep -qF 'When the export exits non-zero, name its cause in one line and print that command for the `index.html` of the location line instead.' <<<"$REPORT_FLAT" \
  && grep -qF "Never edit \`.gitignore\`, \`.git/info/exclude\` or any other file to satisfy its remedy; applying it is the user's step, and neither outcome changes the verdict." <<<"$REPORT_FLAT" \
  && grep -qF 'A command that opens the report (section 4) stands right above the location line.' <<<"$REPORT_FLAT" \
  && grep -qF 'To show the user an earlier report, export it with `--to-project` and hand the page on as section 4 says.' <<<"$REPORT_FLAT" \
  && ! grep -qF 'Never edit `.gitignore` to satisfy its remedy' <<<"$REPORT_FLAT"; then
  check "P11j the export after a render hands the page to the host viewer, prints the open command right above the location line when no viewer can show it or the export refuses, edits no ignore file to satisfy its remedy, and shows an earlier report the same way" PASS
else
  check "P11j the export after a render hands the page to the host viewer, prints the open command right above the location line when no viewer can show it or the export refuses, edits no ignore file to satisfy its remedy, and shows an earlier report the same way" FAIL
fi
P11_REMEDIES="$(node -e '
  const src = require("fs").readFileSync(process.argv[1], "utf8");
  const found = [...src.matchAll(/addFault\(faults, \x27(verdict\.[a-z-]+)\x27,[^\n]*, \x27([^\x27]*)\x27\);$/gm)];
  const codes = new Set(found.map((m) => m[1]));
  const ok = found.length >= 6 && ["verdict.contradiction", "verdict.empty", "verdict.tree-changed"].every((code) => codes.has(code))
    && found.every((m) => /^state (FAIL|PARTIAL)\b/.test(m[2]))
    && src.includes("link an image already in the report to a step that names") && src.includes("partial`");
  console.log(ok ? "ok" : `remedies: ${found.map((m) => m[1] + "=" + m[2].slice(0, 13)).join(", ")}`);
' "$EVIDENCE_REPORT_LIB" 2>&1)"
if [ "$P11_REMEDIES" = ok ] \
  && grep -qF '`--verdict` is the verdict the Phase 5 rules give this run, and the report to the user states the same one.' <<<"$REPORT_FLAT" \
  && grep -qF 'When the remedy opens `state FAIL`, a recorded criterion or P0 row failed: render again with FAIL.' <<<"$REPORT_FLAT" \
  && grep -qF 'When the remedy opens `state PARTIAL`, render again with PARTIAL, the verdict that remedy opens with, unless the message lists a criterion as `missing` in matrix mode that the run did pass: no row names it, so write that row with `--report-step` and render again with the verdict the Phase 5 rules give.' <<<"$REPORT_FLAT" \
  && grep -qF "Another row changes no other state: a P0 row the message names stays as written, a criterion with a row that is not \`pass\` stays partial, and in chain mode a criterion's state comes only from its acceptance record" <<<"$REPORT_FLAT" \
  && grep -qF 'When the same refusal returns, render with the verdict its remedy opens with. State the verdict that rendered in the report to the user too' <<<"$REPORT_FLAT" \
  && ! grep -qF 'the message names a criterion or a P0 row that the run did pass' <<<"$REPORT_FLAT" \
  && grep -qF '`criterion.no-image`: a criterion passed through a UI driver, and no row that names it links an image.' <<<"$REPORT_FLAT" \
  && grep -qF 'write a `skip` row for it whose `observed:` says no image was captured, which leaves it partial, and render PARTIAL' <<<"$REPORT_FLAT" \
  && grep -qF "In chain mode, where a row does not change a criterion's state, name the code under Limitations and write \`Evidence report: none — criterion.no-image\` as the location line." <<<"$REPORT_FLAT" \
  && grep -qF 'In chain mode a criterion this run skips because it already passes on this tree through `browser`, `mobile` or `desktop` still takes one row beside the matrix rows' <<<"$REPORT_FLAT" \
  && grep -qF 'open the screen its record names, take and inspect one screenshot, add it, and write a `pass` row that names the criterion and links that image. Record nothing for it, because its acceptance record stands.' <<<"$REPORT_FLAT" \
  && grep -qF 'Without that row render refuses the criterion as `criterion.no-image`, and the run ends without a report.' <<<"$REPORT_FLAT" \
  && grep -qF 'records at render time, so render after the last `--acceptance-record` and `--acceptance-status`.' <<<"$REPORT_FLAT" \
  && grep -qF 'Any other refusal: name each code under Limitations and write `Evidence report: none — <code>` as the location line. The verdict stays as the Phase 5 rules give it.' <<<"$REPORT_FLAT" \
  && grep -qF 'A refusal without a `REPORT REFUSED` line writes nothing either, and the Refusals paragraph applies. When render still refuses after it, name the cause under Limitations and write `Evidence report: none — <cause>` as the location line; the verdict stays as the Phase 5 rules give it.' <<<"$REPORT_FLAT"; then
  check "P11e the rendered verdict is the stated one, a verdict refusal is answered with the verdict the core's remedy opens with unless a matrix criterion only lacked its row, a no-image refusal with an image row or a skip row, a chain-mode pass gives every UI criterion it skips a fresh image row and records nothing for it, and any other refusal keeps the verdict" PASS
else
  check "P11e the rendered verdict is the stated one, a verdict refusal is answered with the verdict the core's remedy opens with unless a matrix criterion only lacked its row, a no-image refusal with an image row or a skip row, a chain-mode pass gives every UI criterion it skips a fresh image row and records nothing for it, and any other refusal keeps the verdict ($P11_REMEDIES)" FAIL
fi
P11_GATE="$(node -e '
  const fs = require("fs");
  const consent = require(process.argv[1]);
  const doc = fs.readFileSync(process.argv[2], "utf8").replace(/\s+/g, " ");
  const session = ["zensu", "verify", "p11f"].join("-");
  const spelled = /`(playwright-cli -s=<session> resize 1440 900)`/.exec(doc);
  if (!spelled) {
    console.log("the resize line of rules/browser-verification.md was not found");
    process.exit(0);
  }
  const cli = spelled[1].split(" ")[0];
  const judge = (command) => consent.evaluate({
    command,
    payload: { tool_name: "Bash", tool_input: { command }, permission_mode: "default" },
    env: {},
    records: [],
    policy: null,
    platform: process.platform,
  });
  const out = [];
  for (const command of [spelled[1].replace("<session>", session), `${cli} -s=${session} screenshot`, `${cli} -s=${session} screenshot --full-page`]) {
    const verdict = judge(command);
    if (verdict.verdict !== "none") out.push(`${command.replace(session, "<session>")}: ${verdict.verdict}`);
  }
  if (judge(`${cli} -s=${session} resize --zzz 1440 900`).verdict !== "deny") out.push("an unknown resize flag was not denied");
  console.log(out.length === 0 ? "ok" : out.join("; "));
' "$CONSENT_MODULE" "$BROWSER_MD" 2>&1)"
P11_CAPTURE_MISSING=""
for pair in \
  "$DRIVERS_MD|xcrun simctl io <UDID> screenshot \"\$RUN_DIR/shots/<row>-<step>.png\"" \
  "$MOBILE_MD|xcrun simctl io <UDID> screenshot \"\$RUN_DIR/shots/<row>-<step>.png\"" \
  "$DRIVERS_MD|adb -s <serial> exec-out screencap -p > \"\$RUN_DIR/shots/<row>-<step>.png\"" \
  "$MOBILE_MD|adb -s <serial> exec-out screencap -p > \"\$RUN_DIR/shots/<row>-<step>.png\"" \
  "$DRIVERS_MD|screencapture -x -o -l<window id> \"\$RUN_DIR/shots/<row>-<step>.png\"" \
  "$DESKTOP_MD|screencapture -x -o -l<window id>" \
  "$DRIVERS_MD|tmux -L <prefix>-tui capture-pane -p -t main > \"\$RUN_DIR/shots/<row>-<step>.txt\"" \
  "$CLI_MD|tmux -L <prefix>-tui capture-pane -p -t main" \
  "$DRIVERS_MD|--kind text --plane visual" \
  "$DRIVERS_MD|--kind request --method <METHOD> --path '<path>' --status <code>" \
  "$DRIVERS_MD|before the first capture with \`mkdir -p \"\$RUN_DIR/shots\"\`" \
  "$MOBILE_MD|\`mkdir -p \"\$RUN_DIR/shots\"\`" \
  "$REPORT_MD|--report-add --report <id> --kind image --file \"<run dir>/browser/<file>\" --viewport 1440x900@1" \
  "$DRIVERS_MD|--kind run --evidence-run er1_" \
  "$DRIVERS_MD|**Phase 5.** The report to the user adds these lines:" \
  "$BROWSER_MD|--report-add --report <id> --kind image --file \"<run dir>/browser/<file>\" --viewport 1440x900@1"; do
  grep -qF -- "${pair#*|}" "${pair%%|*}" || P11_CAPTURE_MISSING="$P11_CAPTURE_MISSING $(basename "${pair%%|*}"):${pair#*|}"
done
if [ "$P11_GATE" = ok ] && [ -z "$P11_CAPTURE_MISSING" ] \
  && grep -qF 'a screenshot that a host tool (the simulator, emulator or computer-use tool) returns only to the conversation cannot enter the report.' <<<"$DRIVERS_FLAT" \
  && grep -qF "Right after every \`open\` without \`--device\` or \`--mobile\`, run \`playwright-cli -s=<session> resize 1440 900\`, so every screenshot is 1440 by 900 at scale 1." <<<"$BROWSER_FLAT" \
  && grep -qF 'A request or a console item enters only for an unauthenticated target' <<<"$BROWSER_FLAT" \
  && grep -qF 'A screenshot that a host tool returns only to the conversation cannot enter' <<<"$REPORT_FLAT"; then
  check "P11f each driver's report capture is a file beneath the run directory, spelled as its driver rule file spells it, and the browser resizes to 1440 by 900 first, in calls the consent gate admits as documented" PASS
else
  check "P11f each driver's report capture is a file beneath the run directory, spelled as its driver rule file spells it, and the browser resizes to 1440 by 900 first, in calls the consent gate admits as documented ($P11_GATE;$P11_CAPTURE_MISSING)" FAIL
fi
P11_PATHS="$(node -e '
  const fs = require("fs");
  const minimum = { path: 3, recipe: 1, origin: 1, class: 2 };
  const flags = Object.keys(minimum).join("|");
  const unquoted = (text) => [...text.matchAll(new RegExp(`--(?:${flags})\\s+(?!\\x27)\\S+`, "g"))].map((m) => m[0]);
  const quoted = (text, flag) => [...text.matchAll(new RegExp(`--${flag}\\s+\\x27[^\\x27\\n]+\\x27`, "g"))].length;
  const strayLog = (text) => [...text.matchAll(/--log\s+(?!")\S+/g)].map((m) => m[0]);
  const doubleLog = (text) => [...text.matchAll(/--log\s+"[^"\n]+"/g)].length;
  const out = [];
  if (unquoted("x --path /a/b y").length !== 1 || unquoted("x --path \x27/a/b\x27 y").length !== 0 || quoted("x --path \x27/a/b\x27 y", "path") !== 1
    || unquoted("x --class <class> y").length !== 1 || quoted("x --class \x27<class>\x27 y", "class") !== 1
    || strayLog("x --log \x27<run log>\x27 y").length !== 1 || strayLog("x --log /a b").length !== 1
    || strayLog("x --log \"<run log>\" y").length !== 0 || doubleLog("x --log \"<run log>\" y") !== 1) {
    out.push("the value scan does not tell a quoted value from an unquoted one");
  }
  const totals = Object.fromEntries(Object.keys(minimum).map((flag) => [flag, 0]));
  let logs = 0;
  for (const file of process.argv.slice(1)) {
    const text = fs.readFileSync(file, "utf8");
    out.push(...unquoted(text).map((hit) => `${file}: ${hit}`));
    out.push(...strayLog(text).map((hit) => `${file}: ${hit}`));
    for (const flag of Object.keys(minimum)) totals[flag] += quoted(text, flag);
    logs += doubleLog(text);
  }
  for (const [flag, least] of Object.entries(minimum)) {
    if (totals[flag] < least) out.push(`${totals[flag]} single-quoted --${flag} values, expected at least ${least}`);
  }
  if (logs < 2) out.push(`${logs} double-quoted --log values, expected at least 2`);
  console.log(out.length === 0 ? "ok" : out.join("; "));
' "$REPORT_MD" "$DRIVERS_MD" "$BROWSER_MD" 2>&1)"
if [ "$P11_PATHS" = ok ] && grep -qF 'Single-quote the path, because a request path can hold' <<<"$REPORT_FLAT" \
  && grep -qF 'and write a single quote in it as `%27`. Replace a token, a code, an e-mail address or an opaque id in a path segment with a placeholder such as `/reset/:token` or `/users/:id`.' <<<"$REPORT_FLAT" \
  && ! grep -qF 'A path that holds a single quote is not added' <<<"$REPORT_FLAT" \
  && grep -qF 'as a single-quoted path relative to the project root; leave it out when none exists, when the file lies outside the project, or when its path holds anything but letters, digits, `.`, `_`, `-` and `/`.' <<<"$REPORT_FLAT"; then
  check "P11g every --path, --recipe, --origin and --class value in the report, driver and browser rules is single-quoted and the chain-mode --log value double-quoted, a quote in a path is %27, an identifying path segment is a placeholder, and --recipe takes only plain path characters" PASS
else
  check "P11g every --path, --recipe, --origin and --class value in the report, driver and browser rules is single-quoted and the chain-mode --log value double-quoted, a quote in a path is %27, an identifying path segment is a placeholder, and --recipe takes only plain path characters ($P11_PATHS)" FAIL
fi
if grep -qF 'let no line of the text start with `REPORT_`, because a line equal to the delimiter ends the heredoc early. Write what a page showed as a one-line paraphrase, never as pasted page text.' <<<"$REPORT_FLAT" \
  && ! grep -qF 'so no line of the text can end the heredoc early' <<<"$REPORT_FLAT" \
  && grep -qF 'Replace a credential, token, cookie or personal identifier in any line, the request and the criteria included, with `[redacted]` before it goes on stdin.' <<<"$REPORT_FLAT" \
  && grep -qF '**Refusals.** A verb that refuses writes nothing, and this holds for every verb, `--report-step` included.' <<<"$REPORT_FLAT" \
  && grep -qF 'When the refusal names a text cap, a missing or malformed stdin line, a local path or a file that does not exist, fix that field and run the same call once more.' <<<"$REPORT_FLAT" \
  && grep -qF 'When it names the secret screen, remove the secret value, name only the kind of value it was and run the call once more; never re-spell a secret to get past the screen.' <<<"$REPORT_FLAT" \
  && grep -qF "A hook that denies a report command saw the browser CLI or a path it guards in the command's text: rewrite that text without it and run the call once more." <<<"$REPORT_FLAT" \
  && grep -qF 'A hook denial that names a secret pattern is answered like the secret screen: remove the value and name only its kind, and never add the allow marker that denial offers, because a report refuses a text that carries it.' <<<"$REPORT_FLAT" \
  && grep -qF 'A `consent:` route admits no brackets, so write such a segment there as a placeholder, as section 2 does for `--path`, such as `/invite/:token`.' <<<"$REPORT_FLAT" \
  && grep -qF 'carries the ${ALLOW_MARKER} marker, which a report does not honor' "$EVIDENCE_REPORT_LIB" \
  && grep -qF 'const ROUTE_RE = /^\/[A-Za-z0-9\-._~!$&'\''()*+,;=:@%/]*$/;' "$EVIDENCE_REPORT_LIB" \
  && grep -qF 'When the call refuses again, or for any other cause, name the cause under Limitations and go on without that capture or row' <<<"$REPORT_FLAT" \
  && grep -qF 'A refused add follows the Refusals paragraph.' <<<"$REPORT_FLAT" \
  && grep -qF 'a row that stays refused after the Refusals paragraph is named under Limitations' <<<"$REPORT_FLAT" \
  && ! grep -qF 'correct the caption or the file path' <<<"$REPORT_FLAT"; then
  check "P11h rules/report.md keeps credentials and personal identifiers out of every line, a consent route included, lets no text line start with the delimiter prefix, and answers every refused verb, a hook denial and a secret-scan denial included, with one retry rule that never re-spells a secret or adds the allow marker" PASS
else
  check "P11h rules/report.md keeps credentials and personal identifiers out of every line, a consent route included, lets no text line start with the delimiter prefix, and answers every refused verb, a hook denial and a secret-scan denial included, with one retry rule that never re-spells a secret or adds the allow marker" FAIL
fi
if grep -qF 'The plugin screens text, never pixels, so add an image only after you inspected it for any of these.' <<<"$REPORT_FLAT" \
  && grep -qF "What the run keeps out of the conversation stays out of the report too: credentials, tokens, cookies, personal data, raw console or log lines, the run's signed-in state, and the console and network output of an authenticated target." <<<"$REPORT_FLAT" \
  && grep -qF 'An image that shows personal data, or a signed-in page of any account other than a dedicated test account with synthetic data, is not added: retake it on a state that shows neither, or leave the criterion without an image, which section 4 answers.' <<<"$REPORT_FLAT"; then
  check "P11i an image enters only once inspected and never when it shows personal data or a signed-in page of a real account, and an authenticated target's console and network output stays out of the report" PASS
else
  check "P11i an image enters only once inspected and never when it shows personal data or a signed-in page of a real account, and an authenticated target's console and network output stays out of the report" FAIL
fi
. "$PLUGIN_DIR/tests/structure/lib-unit-registry.sh"
unit_check "P11 the run-resource helper's unit file passes" "$RESOURCES_UNIT"
unit_check_done "P11z every unit file the registry gives this suite was graded"

echo "----"
echo "test-verify-feature-skill: $PASS PASS / $FAIL FAIL"
[ "$FAIL" -eq 0 ]
