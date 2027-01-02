#!/bin/bash
set -u

PLUGIN_DIR="$(cd "$(dirname "$0")/../.." && pwd -P)"
SKILL_DIR="$PLUGIN_DIR/skills/ghost-scan"
SKILL_MD="$SKILL_DIR/SKILL.md"
DETECT_MD="$SKILL_DIR/references/dependency-detection.md"
REVIEW_MD="$SKILL_DIR/references/review-and-apply.md"
LENSES_MD="$SKILL_DIR/references/analysis-lenses.md"
SCRIPT="$SKILL_DIR/scripts/ghost-scan-lists.js"
UNIT="$PLUGIN_DIR/tests/structure/ghost-scan-lists.test.js"
PROFILE="$PLUGIN_DIR/tests/profiles/promptfoo-local-only.v1.json"
source "$PLUGIN_DIR/tests/structure/lib-unit-registry.sh"

PASS=0; FAIL=0
check() {
  local label="$1" cond="$2"
  if [ "$cond" = "PASS" ]; then echo "  PASS  $label"; PASS=$((PASS+1));
  else echo "  FAIL  $label"; FAIL=$((FAIL+1)); fi
}
verdict() { if [ "$1" -eq 0 ]; then echo PASS; else echo FAIL; fi; }
finish() {
  echo "----"
  echo "test-ghost-scan-dependencies: $PASS PASS / $FAIL FAIL"
  [ "$FAIL" -eq 0 ]
}

for f in "$SKILL_MD" "$DETECT_MD" "$REVIEW_MD" "$LENSES_MD" "$SCRIPT" "$UNIT" "$PROFILE"; do
  if [ ! -f "$f" ]; then
    check "G0 required file exists: $f" FAIL
    finish
    exit 1
  fi
done
if ! command -v node >/dev/null 2>&1; then
  check "G0 node is available" FAIL
  finish
  exit 1
fi
check "G0 the skill, its references, the script, its unit file and node are present" PASS

node -e 'const m = require(process.argv[1]); process.exit(m.ciStructureTests.includes("test-ghost-scan-dependencies.sh") ? 0 : 1)' "$PROFILE"
check "G0a the suite is classified as a CI structure test" "$(verdict $?)"

unit_check "G0b the ghost-scan-lists unit file passes" "$UNIT"

section() {
  awk -v start="$2" -v stop="$3" 'index($0, start) == 1 { on = 1; print; next } on && index($0, stop) == 1 { exit } on' "$1"
}
has() { printf '%s' "$1" | grep -qF -- "$2"; }
missing() {
  local text="$1" phrase out=""
  shift
  for phrase in "$@"; do has "$text" "$phrase" || out="$out [$phrase]"; done
  printf '%s' "$out"
}
rows_missing() {
  node -e '
    const [text, ...wanted] = process.argv.slice(1);
    const lines = text.split("\n");
    const lost = wanted.filter((row) => !lines.some((line) => row.split(" ~~ ").every((part) => line.includes(part))));
    process.stdout.write(lost.map((row) => ` [${row}]`).join(""));
  ' "$@"
}
in_order() {
  node -e '
    const [text, ...parts] = process.argv.slice(1);
    let at = 0;
    for (const part of parts) {
      const next = text.indexOf(part, at);
      if (next < 0) { console.log(part); process.exit(1); }
      at = next + part.length;
    }
  ' "$@"
}

PHASES="$(grep -nE '^### Phase (2b|2c|3|4|5|5b|6):' "$SKILL_MD" | sed -E 's/^[0-9]+:### (Phase [0-9]+[bc]?):.*/\1/' | tr '\n' ',')"
WHEN="$(section "$SKILL_MD" '## When to Use' '## ')"
PHASE1="$(section "$SKILL_MD" '### Phase 1:' '### ')"
PHASE2B="$(section "$SKILL_MD" '### Phase 2b:' '### ')"
PHASE2C="$(section "$SKILL_MD" '### Phase 2c:' '### ')"
PHASE3="$(section "$SKILL_MD" '### Phase 3:' '### Phase')"
PHASE4="$(section "$SKILL_MD" '### Phase 4:' '### Phase')"
PHASE5B="$(section "$SKILL_MD" '### Phase 5b:' '### ')"
PHASE6="$(section "$SKILL_MD" '### Phase 6:' '## ')"
AGENT="$(cat "$PLUGIN_DIR/agents/zensu-plm.md")"

G1_BAD="$(missing "$PHASE2C" 'Once the candidates are consolidated' '`references/dependency-detection.md`' '`detectedSourceFiles`' '`requires` or `uses`' '`<file>:<line>` evidence' 'without infrastructure hubs and without a `requires` cycle' '`{plugin_root}` in the references of this skill is `${CLAUDE_PLUGIN_ROOT}`')"
if [ "$PHASES" = 'Phase 2b,Phase 2c,Phase 3,Phase 4,Phase 5,Phase 5b,Phase 6,' ] && [ -z "$G1_BAD" ]; then
  check "G1 the dependency pass stands between the consolidation and the scan and names its reference, the kinds, the evidence and what it leaves out" PASS
else
  check "G1 dependency pass (phases: $PHASES missing:${G1_BAD:- none})" FAIL
fi

DETECT="$(cat "$DETECT_MD")"
G2_BAD="$(missing "$DETECT" 'Never run this pass before the consolidation' 'Invert `detectedSourceFiles`' '| Import |' '| API |' '| Data |' '| Event |' \
  '"dependentSlug"' '"prerequisiteSlug"' '"confidenceScore"' 'It starts with `<file>:<line>`' 'In doubt, take `uses`' '**Infrastructure hubs.**' '`requires` dependencies may not form a cycle' \
  'evidence over 2000 characters' 'at most 1000 dependencies, and 1 MiB for the whole request' 'the server then answers `invalid request body`' 'never quote code or a secret, and never write an absolute path' \
  'When `zensu dependencies list` fails with `404 page not found`, the server stores no dependencies: tell the user' 'no later scan replaces it' \
  'for a product that was imported earlier, start with section 5' 'every feature of the product that is not archived or removed' 'the same path in two repositories is two files' \
  'The code `unsupported` means that the server is older than Zensu backend v0.136.0 and stored nothing: say so' '**`WARNING … path of this computer`**' \
  'returns only entries of section 3' 'Go through sections 2 to 4 with `[]`' 'A scan of dependencies alone has nothing to send then, so stop here.')"
[ -z "$G2_BAD" ] \
  && check "G2 the reference maps files through detectedSourceFiles, covers import, API, data and event references, asks for evidence, confidence and kind, and names hubs, cycles, the three limits, a server without dependencies and what a scan of dependencies alone replaces" PASS \
  || check "G2 dependency reference lacks:$G2_BAD" FAIL

G3_BAD="$(missing "$PHASE1" 'Run `zensu ghost scan --help`. When it does not name `--dependencies-file`' 'Tell the user now that this run can neither report dependencies between features nor tie the apply to the list they confirm, and how to upgrade (`${CLAUDE_PLUGIN_ROOT}/docs/cli-install-update.md`)' 'Then skip Phase 2c and step 1 of Phase 5b, and go on with the candidates')$(missing "$PHASE3" '--dependencies-file "$d" --json' 'Exit 0 is not enough: compare `scan.candidates_total` and `dependenciesTotal`' 'Without `dependenciesTotal` the server stored none of the dependencies' 'say so and go on with the candidates' '`invalid request body` for a request over 1 MiB' 'its `componentSlug`, which the apply needs for a new feature' 'Name the scans in `supersededScanIds`, which this one replaced' 'Output: "Scan {id} created')"
[ -f "$PLUGIN_DIR/docs/cli-install-update.md" ] || G3_BAD="$G3_BAD [docs/cli-install-update.md]"
[ -z "$G3_BAD" ] \
  && check "G3 an older CLI is probed and named before the scan, the scan sends --dependencies-file, with the way to upgrade, and a server that stored no dependency is read from dependenciesTotal and named, while the candidates go on" PASS \
  || check "G3 older CLI or server handling lacks:$G3_BAD" FAIL

STEP5="$(printf '%s\n' "$PHASE4" | grep -E '^5\. ')"
G4_ORDER="$(in_order "$STEP5" 'Read both lists again' "show every feature and every dependency the apply will take" "wait for the user's yes" 'Then run `zensu ghost apply` with exactly the IDs of that shown list' '`--expect-candidate-ids-file`' '`--expect-dependency-ids-file`' 'never with IDs from a read after the yes' 'On `scan_changed` nothing was applied: show the new state and ask again')"
G4_BAD="$(missing "$PHASE4" 'Read `references/review-and-apply.md` first' '`zensu ghost dependencies <scan-id> --product <product-id> --json` with its rows in `.data[]`' '`--approve-ids`, `--reject-ids`, `--approve-dependency-ids` and `--reject-dependency-ids`')"
STEP7="$(printf '%s\n' "$PHASE4" | grep -E '^7\. ')"
G4_BAD="$G4_BAD$(missing "$STEP7" '**Backfilling a scan that missed tests.**' 'take it through steps 1 to 5')$(missing "$AGENT" 're-scan reusing the existing slugs, review that scan like any other, and apply with `--enrich-existing` what the user confirmed')"
G4_BARE="$(grep -rhE 'zensu ghost apply' "$SKILL_MD" "$PLUGIN_DIR/agents/zensu-plm.md" | grep -vE '^5\. \*\*Apply only what the user saw\.\*\*|^them — close that gap here, \*\*after `zensu ghost apply`|^\| `zensu ghost apply` \| 4 \| Apply exactly the confirmed list \|$|^- `zensu ghost apply <scan-id> --product <id>` — .*name what the user confirmed|minted server-side by `zensu ghost apply`')"
[ -z "$G4_ORDER$G4_BAD$G4_BARE" ] \
  && check "G4 the review loads both lists and decides with all four id lists, the apply step says: read again, show all, wait for the yes, apply exactly the shown ids, and the backfill and the planner name no apply around it" PASS \
  || check "G4 review and apply step (out of order from: ${G4_ORDER:-none}; missing:${G4_BAD:- none}; another apply: $(printf '%s' "${G4_BARE:-none}" | tr '\n' ' ' | cut -c1-200))" FAIL

REVIEW="$(cat "$REVIEW_MD")"
G5_BAD="$(missing "$REVIEW" '**Never read a list between the yes and the apply, and never take an ID from a later read.**' 'Anything but a clear yes means no apply.' 'no row left out or summed up, and ask in the same message' 'Do not use a question dialog for it' 'then read `shown.md` to its end before you go on' \
  'Count its rows first: they must match the two numbers of the `SHOWN` line' 'Only a list of more than 200 rows may stay in the file' '`scan_not_in_review` also means that a resumed scan is closed' '`bad_request` and `conflict` have several causes, so read their message as well' \
  '`dependency_unresolved`' '`dependency_cycle`' '`dependency_limit_reached`' '`dependency_self`' '`dependency_parent_child`' '`dependency_kind_differs` is no skip' 'Never count the `warnings`' '`testsSkipped` and `docsSkipped` count files')$(rows_missing "$REVIEW" \
  '| exit 0 | ~~ report the counts below' \
  '| `scan_changed` | ~~ nothing was applied ~~ `ghost-scan-lists.js compare --shown <old-directory> --now <new-directory>` names what was added and what is gone; ask again |' \
  '| `unsupported` from the apply | ~~ v0.138.0 ~~ nothing was applied ~~ | section 5 |' \
  '| `unsupported` from `zensu ghost dependencies` | ~~ v0.136.0 ~~ leave that command out as section 5 says' \
  '| `scan_not_in_review`, from older servers `conflict` with `scan status is …` | ~~ do not repeat it' \
  '| `scan_superseded` | ~~ nothing was applied ~~ ask the user for it ~~ Send no new scan instead' \
  '| `scan_retired` | ~~ nothing was applied ~~ start a new scan' \
  '| `interactive_user_required` | ~~ `zensu auth login`' \
  '| `bad_request`, `no approved candidates … to apply` | ~~ nothing to apply; say so' \
  '| `bad_request`, `… no componentSlug …` | ~~ nothing was applied ~~ reject it and repeat section 2, or send a new scan in which every candidate has its `componentSlug`' \
  '| `conflict`, `feature with slug … already exists`, without `--enrich-existing` | ~~ nothing was applied ~~ repeat section 2, and apply with `--enrich-existing`' \
  '| the same with `--enrich-existing` | ~~ an archived or removed feature holds the slug ~~ nothing was applied ~~ Reject that candidate and repeat section 2' \
  '| `conflict`, `… matches sub-feature …, which was removed …` | ~~ nothing was applied ~~ reject that candidate, and repeat section 2' \
  '| `resource_busy` | ~~ repeat the same command' \
  '| no code, `the check before the apply got no answer` | ~~ nothing was applied ~~ repeat the same command' \
  '| no code, `the apply got no answer` | ~~ repeat the same command with the same files' \
  '| no code, `the apply took …` or `ran the apply without comparing` | ~~ what was expected and what was applied' \
  '| anything else | ~~ do not repeat it blindly')"
ROLLBACK="$(grep -rhoiE '[^.|]*roll(ing)?[ -]?back[^.]*' "$SKILL_DIR" | grep -vE '^\*\*Never suggest a rollback:\*\* it reopens the scan, but it permanently deletes the features and dependencies the apply created$|Never suggest a rollback' )"
[ -z "$G5_BAD$ROLLBACK" ] \
  && check "G5 the reference has an action for every answer of the apply and every skip reason, and names a rollback only to forbid suggesting it" PASS \
  || check "G5 answers (missing:${G5_BAD:- none}; rollback text: ${ROLLBACK:-none})" FAIL

G6_BAD="$(missing "$PHASE5B" 'section 5 of `references/dependency-detection.md`' 'scan of dependencies alone' 'as in Phase 4')$(missing "$PHASE1" 'load both lists as in Phase 4 step 1' 'Never resume one with a CLI older than 0.29.0: it cannot show its dependencies.' 'A new scan of the same repository and branch replaces an open one with its decisions.' '`approved` and not applied' 'A `created_feature_id` or `apply_action` means the scan was applied, which usually closed it')$(missing "$WHEN" 'Phase 1, then section 5 of `references/dependency-detection.md`')$(missing "$PHASE2B" 'Only Phases 2c and 5b may ask')$(missing "$PHASE6" 'created/already there/skipped' 'dependencies the CLI or the server could not take' '`/zensu:change`')$(missing "$(cat "$SKILL_MD")" '| `zensu ghost dependencies` | 1 (resume), 4 |' '| `zensu dependencies list` | 2c, 5b |' '| `zensu features list` | 1, 2c, 4–6 |' '| `Agent` (`subagent_type: Explore`) | 2b, 2c, 5b |')"
TOOLS="$(grep -oE -- '--workflow-begin --tools "[^"]*"' "$SKILL_MD" | sed -E 's/.*"([^"]*)"/\1/')"
case ",$TOOLS," in
  (*,ghost_scan,*) ;;
  (*) G6_BAD="$G6_BAD [window lacks ghost_scan]" ;;
esac
for tool in ghost_batch_review ghost_apply; do
  case ",$TOOLS," in
    (*",$tool,"*) ;;
    (*) G6_BAD="$G6_BAD [window lacks $tool]" ;;
  esac
done
[ -z "$G6_BAD" ] \
  && check "G6 the entry for a product imported earlier, the cross-component pass, the resume check, the summary, the command table and the window cover dependencies" PASS \
  || check "G6 dependencies are missing from:$G6_BAD" FAIL

WORK="$(mktemp -d 2>/dev/null)" || { check "G7 scratch dir" FAIL; finish; exit 1; }
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd -P "$WORK" && pwd -P)"
mkdir -p "$WORK/bin" "$WORK/repo/src" "$WORK/state"
printf 'import { session } from "./auth";\n' > "$WORK/repo/src/billing.ts"
cat > "$WORK/bin/zensu" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$STUB_STATE/calls"
case "$1 $2" in
  ("ghost candidates") cat "$STUB_STATE/candidates.json" ;;
  ("ghost dependencies") cat "$STUB_STATE/dependencies.json" ;;
  ("features list") cat "$STUB_STATE/features.json" ;;
  ("dependencies list") printf '{"data":[],"total":0}' ;;
  ("ghost apply")
    while [ "$#" -gt 0 ]; do
      case "$1" in
        (--expect-candidate-ids-file) cp "$2" "$STUB_STATE/sent-candidates" ;;
        (--expect-dependency-ids-file) cp "$2" "$STUB_STATE/sent-dependencies" ;;
      esac
      shift
    done
    printf '{"featuresCreated":1}\n' ;;
esac
STUB
chmod +x "$WORK/bin/zensu"

block() {
  node -e '
    const [file, heading, number] = process.argv.slice(1);
    const text = require("fs").readFileSync(file, "utf8");
    const from = text.indexOf("\n## " + heading);
    if (from < 0) process.exit(1);
    const next = text.indexOf("\n## ", from + 4);
    const blocks = [...text.slice(from, next < 0 ? undefined : next).matchAll(/^```bash\n([\s\S]*?)^```$/gm)].map((m) => m[1]);
    if (!blocks[Number(number)]) process.exit(1);
    process.stdout.write(blocks[Number(number)]);
  ' "$1" "$2" "$3"
}
run_block() {
  local text="$1" from to
  shift
  while [ "$#" -gt 1 ]; do
    from="$1"; to="$2"; shift 2
    text="$(FROM="$from" TO="$to" node -e 'process.stdout.write(require("fs").readFileSync(0, "utf8").split(process.env.FROM).join(process.env.TO))' <<EOF
$text
EOF
)"
  done
  case "$text" in
    (*'<scan-id>'*|*'<product-id>'*|*'{plugin_root}'*|*'<shown-directory>'*) echo "unresolved placeholder"; return 97 ;;
  esac
  (cd "${RUN_DIR:-$WORK/repo}" && PATH="$WORK/bin:$PATH" STUB_STATE="$WORK/state" TMPDIR="$WORK" bash -c "$text") 2>&1
}
SCAN_ID='34988af8-a33d-4d31-b1b8-248f090bc94e'
IDS=('<scan-id>' "$SCAN_ID" '<product-id>' 'c8a21f08-5345-4b1c-bf7c-d0c11f753143' '{plugin_root}' "$PLUGIN_DIR")
lists() {
  node -e '
    const [dir, scan, ...slugs] = process.argv.slice(1);
    const fs = require("fs");
    const id = (kind, n) => `00000000-0000-4000-8${kind}00-${String(n).padStart(12, "0")}`;
    const candidates = slugs.map((slug, n) => ({ id: id(0, n + 1), ghost_scan_id: scan, candidate_slug: slug, candidate_title: slug, review_status: "approved", created_feature_id: null }));
    const dependencies = slugs.slice(1).map((slug, n) => ({ id: id(1, n + 1), ghost_scan_id: scan, dependent_slug: slug, prerequisite_slug: slugs[0], kind: "requires", confidence_score: 0.9, evidence: "src/billing.ts:1", review_status: "approved", apply_action: null }));
    fs.writeFileSync(`${dir}/candidates.json`, JSON.stringify(candidates));
    fs.writeFileSync(`${dir}/dependencies.json`, JSON.stringify({ data: dependencies, total: dependencies.length }));
    fs.writeFileSync(`${dir}/features.json`, JSON.stringify({ data: [{ id: id(2, 1), slug: "auth", title: "Sign-in", lifecycle: "active" }], total: 1 }));
  ' "$WORK/state" "$SCAN_ID" "$@"
}

SHOW_BLOCK="$(block "$REVIEW_MD" '2. ' 0)"
APPLY_BLOCK="$(block "$REVIEW_MD" '3. ' 0)"
FALLBACK_BLOCK="$(block "$REVIEW_MD" '5. ' 0)"
CHECK_BLOCK="$(block "$DETECT_MD" '4. ' 0)"

lists auth billing
: > "$WORK/state/calls"
SHOWN_OUT="$(run_block "$SHOW_BLOCK" "${IDS[@]}")"; SHOWN_RC=$?
SHOWN_DIR="$(printf '%s\n' "$SHOWN_OUT" | sed -n 's/^SHOWN 2 features and 1 dependencies of scan .* in //p')"
SHOW_CALLS="$(cut -d' ' -f1,2 "$WORK/state/calls" | tr '\n' ',')"
if [ "$SHOWN_RC" -eq 0 ] && [ -d "$SHOWN_DIR" ] && [ "$SHOW_CALLS" = 'ghost candidates,ghost dependencies,features list,' ] \
  && has "$SHOWN_OUT" '| 1 | auth | Sign-in | exists |' && has "$SHOWN_OUT" '| 2 | billing | billing | new |' && has "$SHOWN_OUT" '| 1 | billing | requires | auth | 0.9 |'; then
  check "G7 the documented show block reads both lists and the features of the product once, prints every row that waits, tells a new feature from one the product has, and names the directory of the shown list" PASS
else
  check "G7 show block (rc=$SHOWN_RC calls=$SHOW_CALLS out=$(printf '%s' "$SHOWN_OUT" | tr '\n' ' ' | cut -c1-300))" FAIL
fi

lists auth billing unseen
: > "$WORK/state/calls"
rm -f "$WORK/state/sent-candidates" "$WORK/state/sent-dependencies"
APPLY_OUT="$(run_block "$APPLY_BLOCK" "${IDS[@]}" '<shown-directory>' "$SHOWN_DIR")"; APPLY_RC=$?
APPLY_CALLS="$(cat "$WORK/state/calls")"
SENT="$(cat "$WORK/state/sent-candidates" "$WORK/state/sent-dependencies" 2>/dev/null | tr -d '\n')"
if [ "$APPLY_RC" -eq 0 ] && [ "$(printf '%s\n' "$APPLY_CALLS" | grep -c .)" = 1 ] \
  && printf '%s\n' "$APPLY_CALLS" | grep -qE "^ghost apply $SCAN_ID .*--enrich-existing --json --expect-candidate-ids-file .* --expect-dependency-ids-file " \
  && [ "$SENT" = '["00000000-0000-4000-8000-000000000001","00000000-0000-4000-8000-000000000002"]["00000000-0000-4000-8100-000000000001"]' ]; then
  check "G8 the documented apply block runs one command, reads no list after the yes and sends exactly the shown ids, although more was approved meanwhile" PASS
else
  check "G8 apply block (rc=$APPLY_RC calls=$(printf '%s' "$APPLY_CALLS" | tr '\n' ';') sent=$SENT out=$(printf '%s' "$APPLY_OUT" | tr '\n' ' ' | cut -c1-200))" FAIL
fi

: > "$WORK/state/calls"
CHANGED_OUT="$(run_block "$FALLBACK_BLOCK" "${IDS[@]}" '<shown-directory>' "$SHOWN_DIR")"; CHANGED_RC=$?
CHANGED_APPLY="$(grep -c '^ghost apply' "$WORK/state/calls")"
lists auth billing
: > "$WORK/state/calls"
SAME_OUT="$(run_block "$FALLBACK_BLOCK" "${IDS[@]}" '<shown-directory>' "$SHOWN_DIR")"; SAME_RC=$?
SAME_CALLS="$(cut -d' ' -f1,2 "$WORK/state/calls" | tr '\n' ',')"
if [ "$CHANGED_RC" -ne 0 ] && [ "$CHANGED_APPLY" = 0 ] && has "$CHANGED_OUT" 'ADDED feature unseen' && has "$CHANGED_OUT" 'ADDED dependency unseen requires auth' \
  && [ "$SAME_RC" -eq 0 ] && [ "$SAME_CALLS" = 'ghost candidates,ghost dependencies,ghost apply,' ] && has "$SAME_OUT" 'SAME 2 features and 1 dependencies still wait as shown' \
  && ! grep -q -- '--expect-' "$WORK/state/calls"; then
  check "G9 without the comparison the documented block applies only while both lists still equal the shown one, and names what changed otherwise" PASS
else
  check "G9 fallback block (changed rc=$CHANGED_RC applies=$CHANGED_APPLY; same rc=$SAME_RC calls=$SAME_CALLS)" FAIL
fi

G10_TEXT="$(section "$REVIEW_MD" '## 5. ' '## ')"
G10_BAD="$(missing "$G10_TEXT" '`zensu ghost dependencies` answers `unsupported` with a server older than v0.136.0' 'the list says that it names features only' '**But with a CLI older than 0.29.0 never apply a scan that this run did not send itself**' 'It can hold approved dependencies that this CLI cannot show, and the apply would take them too.' 'repeat the whole block, never the apply alone')"
G10_ORDER="$(in_order "$G10_TEXT" 'An older server answers `unsupported`, and a CLI older than 0.29.0 does not have the two flags' 'it also takes whatever somebody approves until it runs' 'ask whether to apply anyway' 'Only after a yes, compare once more and apply in the same call' 'this call applied nothing: go back to section 2, whose list also says what was applied before')"
[ -z "$G10_ORDER$G10_BAD" ] \
  && check "G10 the apply without the comparison needs its own yes after the user heard what it can take, a CLI that cannot show the dependencies of a scan applies none it did not send itself, and a repeat compares again" PASS \
  || check "G10 fallback (order breaks at: ${G10_ORDER:-nothing}; missing:${G10_BAD:- none})" FAIL

GOOD='[{"dependentSlug":"billing","prerequisiteSlug":"authentication","kind":"requires","confidenceScore":0.9,"evidence":"src/billing.ts:1 imports the session"}]'
CYCLE='[{"dependentSlug":"billing","prerequisiteSlug":"authentication","kind":"requires","confidenceScore":0.9,"evidence":"src/billing.ts:1 imports the session"},{"dependentSlug":"authentication","prerequisiteSlug":"billing","kind":"requires","confidenceScore":0.2,"evidence":"src/billing.ts:1 the other way"}]'
GOOD_OUT="$(run_block "$CHECK_BLOCK" "${IDS[@]}" '<dependencies-json>' "$GOOD" '<hex>' 3f9a1c7e)"; GOOD_RC=$?
CYCLE_OUT="$(run_block "$CHECK_BLOCK" "${IDS[@]}" '<dependencies-json>' "$CYCLE" '<hex>' 9c2e4b10)"; CYCLE_RC=$?
git init -q "$WORK/repo"
RUN_DIR="$WORK/repo/src"
INNER_OUT="$(run_block "$CHECK_BLOCK" "${IDS[@]}" '<dependencies-json>' "$GOOD" '<hex>' 5d0b7f26)"; INNER_RC=$?
RUN_DIR=''
if [ "$INNER_RC" -eq 0 ] && has "$INNER_OUT" '| src/billing.ts:1 | import { session } from "./auth"; |' \
  && [ "$GOOD_RC" -eq 0 ] && has "$GOOD_OUT" 'CHECKED 1 dependencies: 1 requires, 0 uses' && has "$GOOD_OUT" '| src/billing.ts:1 | import { session } from "./auth"; |' \
  && [ "$CYCLE_RC" -eq 1 ] && has "$CYCLE_OUT" 'ERROR dependency 1: closes a cycle: authentication requires billing requires authentication'; then
  check "G11 the documented check block passes a sound list with its source line, from a folder below the repository root as well, and stops a requires cycle with its path" PASS
else
  check "G11 check block (good rc=$GOOD_RC, below the root rc=$INNER_RC, cycle rc=$CYCLE_RC, out=$(printf '%s' "$GOOD_OUT$INNER_OUT$CYCLE_OUT" | tr '\n' ' ' | cut -c1-400))" FAIL
fi

README_ROW="$(grep -E '^\| `/zensu:ghost-scan` \| \*\*The repository URL' "$PLUGIN_DIR/README.md")"
G12_BAD="$(missing "$README_ROW" 'dependency' 'line')"
G12_BAD="$G12_BAD$(missing "$AGENT" '`zensu ghost dependencies <scan-id> --product <id>`' '`zensu dependencies add <feature-id> --on <feature-id>`' 'Find the dependencies between the candidates')"
[ -z "$G12_BAD" ] \
  && check "G12 the README says what a dependency sends to Zensu, and the planner's catalog and scan workflow know dependencies" PASS \
  || check "G12 README or planner lacks:$G12_BAD" FAIL

unit_check_done "G13 the unit file the registry gives this driver ran"

finish
