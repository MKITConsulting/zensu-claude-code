# zensu-claude-code Repo Conventions

This file holds only the rules that apply to every change in this repository. Subsystem notes live in `.claude/rules/`,
one file per subsystem. Each rule file declares `paths:` frontmatter, so Claude Code loads it only when a matching file
is read. When a task touches a subsystem without opening its files, open the rule file from the index at the end of this file.

A pointer elsewhere in the tree that reads `CLAUDE.md §"<title>"` refers to the rule file listed under that title in the index.

## Keeping This File Small

- Keep this file under 200 lines. Put subsystem knowledge into the matching rule
  file under `.claude/rules/`, or add a new rule file with `paths:` frontmatter.
  A rule file without `paths:` loads into every session, so never omit it.
- Record decisions, bounds and coupled sites. Do not record review-round history or
  corrections of earlier wordings: `git log` holds that.
- Never add a test that reads `CLAUDE.md` or a file under `.claude/rules/`. They are
  guidance for agents, not a contract. Pin behavior in code and in `docs/`.

## Language

**English only.** All code, comments, docs, commit messages, plan files, prompts, fixture
content and pattern alternations must be in English, and so must every artifact the plugin
emits. Consuming repositories commit `.zensu/plans/` and `.zensu/logs/` and may publish them.

Two narrow carve-outs admit non-English text, and only as match literals: verbatim user-utterance
literals in hook directives (for example `'kein tdd'`), and eval grader alternations matched against
model prose whose language the product does not control. Details: `.claude/rules/language.md`.

A third clarification draws the line for consuming repositories. The commit messages, pull request text and
review replies Zensu writes into a consuming repository follow that repository's language
(`skills/autopilot/rules/conventions.md`). Zensu's own artifacts stay English there: `.zensu/plans/`, `.zensu/logs/`,
run logs, and the section headings it appends to a pull request body.

## Version Bumps

**Every plugin version bump MUST update `.claude-plugin/plugin.json`, the
marketplace version, AND the marketplace source `ref` in the same commit.** The files serve different consumers:

- `.claude-plugin/plugin.json` — manifest read by claude-code when loading the installed plugin. Its `agents` and `skills` keys register the runtime agents and skills; the hooks load from `hooks/hooks.json`.
- `.claude-plugin/marketplace.json` — catalog read by `claude plugin marketplace update <name>`. Its Zensu entry uses the official GitHub source object for `MKITConsulting/zensu-claude-code` and an immutable `v<plugin version>` ref. The `version` and `source.ref` of the entry named `zensu` must both match `plugin.json`. `release.yml`, `test-version-sync.sh`, `test-immutable-marketplace-release.sh` and the runtime install fixture select that entry by name, and the release bump (`.github/scripts/bump-marketplace-entry.js`) rewrites that entry alone, so another plugin's entry keeps its own version and ref. Every other reader of the real catalog selects the `zensu` entry by name too, so the order of the entries carries no meaning. A mutable branch source is forbidden.
- `plugins/session-hub/.claude-plugin/plugin.json` — the manifest of the second plugin, `session-hub@zensu`. Its `version` and the `version` and `source.ref` (`session-hub--v<version>`) of the `git-subdir` entry named `session-hub` move together, and only `.github/workflows/release-session-hub.yml` moves them: `.claude/rules/session-hub-companion.md`.

A marketplace entry that lags `plugin.json` keeps the new release from users: `claude plugin marketplace update zensu` does not deliver it. When a field lags, fix it in the release PR before any tag is created or any user-side `claude plugin install <name>@<name>` attempt.

**Releasing — automated via the `Release` workflow** (`.github/workflows/release.yml`):

1. Actions → **Release** → run with a `version_type` (`patch`/`minor`/`major`). The `prepare-commit` job computes the next version from the latest `vX.Y.Z` tag, bumps `plugin.json` + marketplace version + marketplace `ref` + the README badge **together**, and generates a `## [X.Y.Z]` CHANGELOG section from the conventional commits since the last tag (git-cliff, `cliff.toml`). For a real run `prepare-commit` creates the `release/vX.Y.Z` commit locally and hands it on as a git bundle, `prepare-suite` runs `bash tests/run-all.sh --ci` **against that exact commit** as five parallel `--shard=I/N` legs — the suite gates the tree that actually ships, never a pre-bump tree nobody releases — `prepare-gitlab-live` runs the pinned live GitLab matrix against the same commit (`.claude/rules/gitlab-live-check.md`), and `prepare` verifies the exact clean commit SHA plus the Session Control runtime digest, uploads deterministic SHA-bound evidence, and **only then pushes the branch** and prints a "Compare & PR" link. The suite runs sharded, like the PR pipeline, because a serial run exceeds the jobs' 120-minute limit. Promptfoo and live-model suites never run in a pull-request or release pipeline; the one workflow that runs any of them is the scheduled, advisory `live-evals.yml` (`tests/README.md` §"Scheduled live evals"). `dry_run: true` remains an offline version/notes preview: it creates no commit, uploads no release evidence, and pushes nothing.

   **`skip_test_gate: true` ships WITHOUT the suite and the live GitLab gate, and is the one input that removes a guarantee rather than adding one.** It refuses a `skip_reason` that is empty, spans more than one line, or starts or ends with whitespace, in `prepare-commit` and in a `publish`-mode retry's `publish-plan` alike, because the reason travels as one `Release-Test-Gate-Reason:` line that `publish-plan` reads back verbatim; a push-triggered `publish-plan` in turn refuses a release commit that carries the skip trailer without a reason, while a `publish`-mode retry ignores such a trailer with a notice and lets its own `skip_test_gate` decide; when a retry dispatches a reason other than the commit's, the commit's reviewed one is recorded. The evidence artifact then records `gate: "skipped"` plus that reason — it can never say `passed`, so a release that skipped is distinguishable forever after from one that did not. Everything else still binds: the exact-SHA pin, the clean-tree check, the runtime digest, the version/ref invariant, and the evidence upload. The decision is written into the release commit as a `Release-Test-Gate: skipped` trailer, because the publish stage is push-triggered and `inputs.*` is empty there; the trailer is also what a reviewer reads in the release PR. **Consequence, stated rather than glossed:** any commit whose subject starts with `chore(release): bump version to` AND carries that trailer skips the publish gate, so the protected-PR review — not a machine check — is what stands between a hand-written trailer and an unverified tag. Use it for a release whose diff you have already verified another way (a counter bump, a docs-only fix), never as the default path.

   **Dispatcher-controlled values never reach a shell through `${{ }}`.** Every `inputs.*` value enters a `run:` script only through a step `env:` mapping and a quoted variable (`"$SKIP_REASON"`), and the dispatched ref only through the runner's `"$GITHUB_REF"`. GitHub pastes an expanded expression into the script text before bash parses it, so a quote, a backtick or `$(...)` in that text becomes code. A job output is no exception: `publish-plan` hands the skip reason on as `gate_reason`, so every `needs.*` value also enters a script only through `env:`. `tests/structure/test-workflow-dispatch-inputs.sh` fails on any `inputs`, `env` or `needs` reference inside a `run:` block of any workflow, and on any `github` reference there other than a dotted `sha`, `event_name`, `repository` or `server_url` — index syntax, whole-context dumps such as `toJSON(github)` and any letter case included. That allowlist is `TRUSTED_GITHUB_MEMBERS` in `tests/structure/workflow-dispatch-inputs.test.js`; a member joins it only when neither a dispatcher nor a pull-request author can choose its value.
2. Open the PR from that link, then review + **squash-merge** it. (CI pushes the branch but does not open the PR — the org caps the workflow token for PR creation; release/tag creation only needs the per-job `contents: write`, which works.)
3. The release commit landing on `main` is **not** plugin go-live: the updated catalog points to an as-yet unavailable tag. `publish-plan` verifies the GitHub repo/ref/version invariant and rejects a pre-existing tag at any other commit before it decides the gate, so a doomed publication fails before any shard starts. `publish-suite` re-runs the sharded suite and `publish-gitlab-live` the pinned live GitLab matrix against the exact clean `${{ github.sha }}`, and `publish` repeats both checks, revalidates the runtime digest, and uploads a second deterministic SHA-bound evidence artifact. Only then does it create `vX.Y.Z` at that SHA and a **published** GitHub Release (notes = the new CHANGELOG section, source zip attached), with the token of the organization's release App in the `main`-only `release` environment: the tag rulesets `release-tag-creation` and `release-tags` let no other identity create a release tag and nobody move or delete one (`docs/session-control-release-gate.md`). Successful tag creation makes the source resolvable and is go-live. An exact existing tag with a missing release can be repaired idempotently after repeating the deterministic gate. Users pull it via `claude plugin marketplace update zensu`. The release notes were already reviewed in the bump PR body, so there is no separate draft-publish step.

The version/ref invariant above is machine-enforced: the gate runs `tests/run-all.sh --ci` in shards (including the version-sync and immutable-marketplace tests) before the branch is pushed. Only the Release workflow bumps the version, a hotfix included: dispatch it, with `skip_test_gate` only when the diff is already verified another way, and never bump a version field by hand.

## Runtime Lineage and `version_type`

A running session may be served by a newer installation of the same lineage: same
major, and while the major is `0` also the same minor, never backwards, and a sibling
install root. So **while the plugin is at major `0`, MINOR is the breaking axis**: a
breaking change costs a `minor` release, and a non-breaking feature is a `patch`.

Breaking, and therefore `minor`:

- a change to the context record or workflow-state schema (a field added, removed or retyped);
- a change to a strict key set (a validator that rejects an unknown or missing key);
- removing or renaming a registered hook, or changing a hook's matcher;
- adding a hook that can return a `permissionDecision` of any kind;
- tightening an always-on check, one that reaches every session, so that it refuses input it admitted;
- a change to the attestation shape.

Not breaking, and therefore `patch`: adding an advisory hook whose only output is
`additionalContext`, adding a config key that is read permissively, and tightening a gate
that only an armed chain or an opt-in reaches.

Never edit `hooks/`, `agents/`, `skills/`, `docs/`, `templates/` or `scripts/` while a
suite is running. The Session Control runtime digest covers those directories, so a mid-run
edit makes later binds in that suite fail far from the cause. Run suites from a
detached worktree when you need to keep working.

Full policy, exemptions and known gaps: `.claude/rules/runtime-lineage.md`.

## Shell Portability

macOS ships bash 3.2 as `/bin/bash`. Inside a command substitution `$( ... )`, write every `case` pattern with the optional leading paren, `(pattern)`. The bare `pattern)` form closes the substitution early on bash 3.2, and `bash -n` does not catch it. Details: `.claude/rules/bash32-command-substitution.md`.

## Pull Request Workflow

**Never commit or push to a closed or merged PR's branch.** Once a PR is merged or closed, its branch is dead — additional commits there belong on a new branch with a new PR.

**Re-check immediately before EVERY push, not once per session.** A PR can flip from OPEN to MERGED between two of your commands (the user, a teammate, or an auto-merge can land it). Treat each push as a fresh interaction:

```bash
gh pr view <num> --json state,mergedAt
```

If `state` is `MERGED` or `CLOSED`, **abort the push**: `git fetch origin main`, create a new branch off `origin/main`, cherry-pick or re-author the change onto it, then push that branch and open a new PR. A `gh pr list --head <branch>` check is not sufficient, because it does not distinguish OPEN from MERGED/CLOSED, and the `/create-pr` slash command's "PR already exists for this branch" guard does not cover the merged-branch case either: read the `state` field explicitly.

**Every plugin-opened PR body carries an Acceptance Criteria table.** The shared, repo-overridable template is `templates/pr-body.md` (resolution, `skills/autopilot/rules/conventions.md` §4: `.zensu/templates/pr-body.md` at the working-tree toplevel replaces everything; else the target repository's own PR template is the skeleton and Zensu appends its `## Acceptance criteria` section; else `${CLAUDE_PLUGIN_ROOT}/templates/pr-body.md`). Its `## Acceptance criteria` table takes one row per stable `AC-###`/`FR-###` id read from the feature's Zensu plan `## Requirements` table via `hooks/lib/zensu-plan-requirements.sh` (exit 0 = usable); when no usable table exists the template's single stub row stays in place — never ship an empty table. Both PR openers honor this: `/zensu:pilot` renders `pr-body.md`, and `/zensu:autopilot` uses its richer `autopilot-pr-body.md` variant (the same table plus the build-time bypass-ledger audit line).

## Subsystem Rules

Each entry names the section title, what it covers, and its rule file.

- **Language** — the English-only rule in full, its two carve-outs for non-English match literals, and the line between Zensu's artifacts and a consuming repository's prose: `.claude/rules/language.md`
- **Artifact Path Redaction (`hooks/lib/zensu-artifact-redact-v1.js`)** — what makes committed `.zensu` plans and logs publishable: `.claude/rules/artifact-path-redaction.md`
- **TDD Mode Precedence (`hooks/lib/zensu-config.sh` + `zensu-log.sh --tdd-begin`)** — the four-rank strict/vanilla ladder: `.claude/rules/tdd-mode-precedence.md`
- **Requirements-Table Gate (`hooks/lib/zensu-plan-requirements.sh`)** — why `--tdd-complete` refuses a plan without a usable `## Requirements` table: `.claude/rules/requirements-table-gate.md`
- **Evidence Runner and Full-Suite Gate (`hooks/lib/evidence-run-v1.js` + `zensu-log.sh --evidence-run` / `--chain-done`)** — the plugin-run full suite, its tree-bound record and the terminus gate: `.claude/rules/evidence-runner.md`
- **Full Suite in CI (`ci-contract-v1.js` + `full-suite-policy-v1.js` + `/zensu:full-suite`)** — leaving a chain's full suite to the verified CI pull-request pipeline, the asymmetric ladder and the chain snapshot: `.claude/rules/full-suite-ci-deferral.md`
- **Acceptance Verification Gate (`hooks/lib/acceptance-verify-v1.js` + `zensu-log.sh --acceptance-record` / `--acceptance-status` / `--chain-done` / `--autopilot-validate`)** — per-criterion live verification records, the receipt-anchored plan, the terminus refusal, the standalone close on the user's consent with its Stop hand-off, and the Autopilot run mode that reads the approved plan copy and is the only way past VALIDATE: `.claude/rules/acceptance-verification-gate.md`
- **Evidence Report Core (`hooks/lib/evidence-report-v1.js` + `zensu-log.sh --report-*`)** — the host-agnostic report owner, its verbs and transport, the store and its placement, containment, the text screen, the fault codes, the corpus, retention and the project page a run hands to the host's file viewer: `.claude/rules/evidence-report.md`
- **Windows Shard Budgets (`tests/profiles/windows-ci.v1.json`)** — the ledger of every Windows CI shard: why the shard's remaining budget, not a suite's cap, binds, and each suite's home, cap and measured runtime: `.claude/rules/windows-budget-best-solution-first.md`
- **Runtime Lineage (`version_type` is load-bearing)** — the full `version_type` policy and its breaking-change list: `.claude/rules/runtime-lineage.md`
- **Adopting a Record Across a Lineage Break (`adoptableRecord` / `adoptContext`)** — `/zensu:adopt-session` and the pruned-installation state: `.claude/rules/session-adoption.md`
- **Automatic Adoption (`hooks/lib/session-auto-adopt-v1.js`)** — the hook-side adoption of a compatible-schema record across a lineage break, its opt-out and the refusal tokens its denies name: `.claude/rules/automatic-adoption.md`
- **Workflow-Baseline Repair (`workflowBaselineVerdict` / `repairWorkflowBaseline`)** — rebuilding a missing workflow document without relaxing the deny: `.claude/rules/workflow-baseline-repair.md`
- **Autopilot Run Scope (`hooks/lib/zensu-autopilot-state.sh`)** — owner versus workspace scoping, release and adoption of durable runs: `.claude/rules/autopilot-run-scope.md`
- **Autopilot Gate Re-entry (`transition` in `hooks/lib/zensu-autopilot-state.sh`)** — why stage edges are only ever added, the gate re-entry after a convergence fix and the bound on re-opening a pull request: `.claude/rules/autopilot-gate-reentry.md`
- **Autopilot Settle (`hooks/lib/zensu-autopilot-settle.sh` + `zensu-log.sh --autopilot-settle`)** — ending a durable run whose pull request the forge reports merged: the reserved `pr-merged-` `CANCEL`, the forge check, the one wait for an open inner chain, `--root` across worktrees and the surfaces that name it first: `.claude/rules/autopilot-settle.md`
- **Converged Max-Rounds Attempts (`_zensu_bound_convergence` + `convergence` in `review-ledger-v1.js`)** — when an Autopilot-bound attempt at the round cap returns to its stage as `converged` instead of blocking with `TDD_MAX_ROUNDS`, the one owner of that decision and the additive outcome value: `.claude/rules/converged-max-rounds.md`
- **Owner-Scoped Active-Run Read (`autopilot_read_active_strict`)** — which callers read the owner-scoped question strictly, the read-only look on a held lease, the same separation in the Stop reconcile and the public workspace read, and the lease checks: `.claude/rules/autopilot-active-read.md`
- **CLI Command Classification (`hooks/lib/zensu-mcp-tools.sh` + `hooks/lib/zensu-cli-map.sh`)** — which `zensu` CLI verbs the write-gate treats as mutations: `.claude/rules/cli-command-classification.md`
- **zensu-cli Version Floor (`hooks/lib/zensu-cli-version-v1.js`)** — the oldest supported zensu-cli, its install commands, a probe that never runs a working-directory binary, and the prose copies pinned to it: `.claude/rules/zensu-cli-floor.md`
- **Typed AI Work Capture Messages (`hooks/lib/ai-work-outcome-v1.js`)** — the one owner of every capture message, what the helper reads from a failed CLI call, the facts that vary a message, the Stop channel and the byte-identical port copies: `.claude/rules/ai-work-typed-capture.md`
- **Foreign-Chain Row (`zensu-doctor.sh` + `zensu-doctor-report.js`)** — the `/zensu:doctor` rows about chains and their record anchor: `.claude/rules/foreign-chain-row.md`
- **Autopilot Lease Row (`leaseRow` in `hooks/lib/zensu-doctor-report.js`)** — the read-only `/zensu:doctor` rows for the Autopilot project lease and its recovery sentinel, rendered from the core's `inspectExternalProcessLock`: `.claude/rules/autopilot-lease-row.md`
- **Implementing-Phase Turn Counter (`hooks/stop-chain-enforcer.sh` + `zensu-tdd-phase.sh`)** — the `implStopCount` nudge and the shared watchdog ladder: `.claude/rules/implementing-phase-turn-counter.md`
- **Stop Hook Latency (`hooks/lib/zensu-stop-deadline.sh` + `hooks/lib/stop-idle-probe-v1.js`)** — the early exit for a Stop with nothing to enforce, the whole-hook deadline and why it releases, the one process-group supervisor (`hooks/lib/zensu-supervise.sh`) it shares with the two prompt hooks and the lineage read, and the once-per-run project-root memo and canonical-key shortcut in `hooks/lib/zensu-session.sh`: `.claude/rules/stop-latency.md`
- **Hook Process Budget (`hooks/lib/hook-dispatch-v1.js` + `tests/structure/test-hook-process-budget.sh`)** — the one dispatcher process per tool event, its check registry, exec-form registration and aggregation, the per-call process budgets, the sourced host-path function, the config pre-check and the secret-scan copies of the `detectChannels` tokens: `.claude/rules/hook-process-budget.md`
- **Relaxable Bind Failures (`hooks/lib/claude-hook-session-v1.js`)** — the two bind failures that relax, and the vanished-cwd case that must not: `.claude/rules/relaxable-bind-failures.md`
- **Reviewer Capability Gate: Host Report Tool (`hooks/lib/reviewer-capability-v1.js`)** — why reviewers and the PLM may call `SubagentHandback`, and why the evidence workers may not: `.claude/rules/reviewer-capability-gate.md`
- **Git Mutation Tables (`hooks/lib/bash-source-write-parse.js`)** — why the Bash source-write gate is opt-in, rule (C) and its Windows namespace: `.claude/rules/git-mutation-tables.md`
- **Plugin-Data Guard (`hooks/pre-write-plugin-data-guard.sh` + `plugin-data-guard-v1.js`)** — the Edit/Write deny into `CLAUDE_PLUGIN_DATA` and its residuals: `.claude/rules/plugin-data-guard.md`
- **Bypass Ledger Read Contract (`tdd_bypasses`)** — how the "Gates bypassed" line reads the ledger: `.claude/rules/bypass-ledger-read-contract.md`
- **Status-Marker Legend (CHAIN-END SUMMARY + PR bodies)** — the four status markers in the chain-end summary and PR bodies: `.claude/rules/status-marker-legend.md`
- **Chain Shape & Rearm Receipt (`hooks/lib/chain-recovery-v1.js`)** — chain classification, the rearm receipt and `--chain-recover`: `.claude/rules/chain-shape-rearm-receipt.md`
- **Plan-Gate Payload Sources (`hooks/lib/plan-payload-v1.js`)** — where the approved plan is read from on `ExitPlanMode`: `.claude/rules/plan-gate-payload-sources.md`
- **Plan-Approval Delivery Route (`hooks/plan-approved-delegate.sh`, standalone branch)** — the four-route question after a plan is approved: `.claude/rules/plan-approval-delivery-route.md`
- **Session Delivery Route (`/zensu:delivery-route` + `hooks.defaultDeliveryRoute`)** — the session marker and config key that remember a Zensu-workflow answer or an explicit `--direct` for the session, or answer the route question without asking, and the `build` route a linked session inherits from the session that started it: `.claude/rules/session-delivery-route.md`
- **Host-Refused Reviewer Spawn (`hooks/lib/reviewer-spawn-denial-v1.js`)** — diagnosing a reviewer spawn the host refused: `.claude/rules/host-refused-reviewer-spawn.md`
- **Subagent Shell Guard (`hooks/lib/subagent-shell-guard-v1.js`)** — the guarded `Bash` grant for named neutral subagents, its accident guard and its documented gaps: `.claude/rules/subagent-shell-guard.md`
- **Reviewer-Spawn Grant (`hooks/pre-agent-reviewer-allow.sh` + `reviewer-spawn-allow-v1.js`)** — the PreToolUse allow for the plugin's own read-only reviewers: `.claude/rules/reviewer-spawn-grant.md`
- **Review-Spawn Scope Sentence (`ZENSU_REVIEW_SPAWN_IN_SCOPE`)** — the sentence that answers a host rule against unrequested spawns: `.claude/rules/review-spawn-scope-sentence.md`
- **Marker-Block Carriers (`session-start-evidence-discipline.sh` + `user-prompt-best-solution-first.sh`)** — the two hooks that inject a rule from a docs marker block: `.claude/rules/marker-block-carriers.md`
- **Prompt Origin and the UserPromptSubmit Budget (`hooks/lib/zensu-prompt-origin.sh` + `test-user-prompt-budget.sh`)** — which prompt kinds each `UserPromptSubmit` hook answers, what the host sends, and the budget row a new hook owes: `.claude/rules/prompt-origin.md`
- **Full Text Once Per Context Generation (`hooks/lib/zensu-prompt-ledger.sh` + `session-start-prompt-ledger.sh`)** — which contracts go out in full once per generation and as a short line after that, the ledger's fault direction and its known gaps: `.claude/rules/prompt-ledger.md`
- **Gate-Disable Prefixes (`ZENSU_*=off`), `test-gauntlet-loop-skill.sh` G12 and `test-escape-wording.sh`** — adding a `ZENSU_*=off` escape means editing `ESCAPE_STEMS`, and no model-facing runtime text names an escape: `.claude/rules/gate-disable-prefixes.md`
- **Fixture Mutation Events (`scripts/fixture-mutation-watch.js`)** — the promptfoo wrapper's transient-mutation detection and the rules that widen its macOS sandbox profile for signals, `ps` and Google Chrome: `.claude/rules/fixture-mutation-events.md`
- **Session Lineage Ledger (the companion's `session-lineage-v1.mjs`)** — the machine-wide takeover ledger of `/session-hub:session-trail`: `.claude/rules/session-lineage-ledger.md`
- **Takeover Destination (`worktreeAdvice` in the companion's `trail.mjs`)** — where a taken-over session continues, the carry-over recipe, and the release that closes a takeover before the remaining work: `.claude/rules/takeover-destination.md`
- **Session-Trail Prompt Listing (`extractPrompts` in the companion's `trail.mjs`)** — the prompt timeline and the separate list of withdrawn prompts: `.claude/rules/session-trail-prompt-listing.md`
- **Session-Trail Open Task Chips (`openTaskChips` in the companion's `trail.mjs`)** — why every takeover carries the old session's open task chips, and from which record: `.claude/rules/session-trail-open-chips.md`
- **Session-Trail Autopilot Runs (`autopilot-runs-v1.mjs` + `autopilotRunsOf` in the companion's `trail.mjs`)** — why a takeover names the old session's durable Autopilot runs, the route that carries each, the adoption question after the move and the release refusal: `.claude/rules/session-trail-autopilot-runs.md`
- **Session-Trail Linked Sessions (`linkedSessions` in `trail.mjs` + `linked-sessions-v1.mjs`)** — why a takeover starts the old session's open linked sessions again, which of them qualify, the rendered `start_session` call and the contract capability the Session Hub reads: `.claude/rules/session-trail-linked-sessions.md`
- **Session-Trail Plan Card (`cmdPlan` and `planCard` in `plugins/session-hub/skills/session-trail/scripts/trail.mjs`)** — why the companion builds its takeover plan with one read-only call, `plan`, that runs the takeover plan and the release dry run side by side, as a bounded card with a ready question for Claude or as JSON for the Session Hub, what may stand above the card's state heading, the sources of the remaining work and the measured wait: `.claude/rules/session-trail-plan-card.md`
- **Session-Trail Read-Only Git (`READ_ONLY_GIT` in the companion's `trail.mjs`)** — why every git call into another session's worktree takes no index lock, runs no fsmonitor hook, needs `diff.autoRefreshIndex=false` and runs with the `scrubGitEnvironment` scrub that `hooks/lib/git-environment-v1.js` owns: `.claude/rules/session-trail-read-only-git.md`
- **Session-Trail Targeted Lookup (`idCandidateRows` / `ccdApp` in the companion's `trail.mjs`)** — why a selector verb summarizes only the transcripts its answer needs and parses only the matching desktop records, the one row builder every path shares, and where the desktop stores are found and named, all of them read and one session id in two of them read from neither: `.claude/rules/session-trail-targeted-lookup.md`
- **Session-Trail Fork Anchor (`ownFolder` / `sessionAnchor` / `forkOwnCwd` in the companion's `trail.mjs`)** — why a session's folder is the recorded one its transcript lies under, also after Claude Desktop moved it, what becomes of the folder it left, and why a forked session's worktree and branch come from its own records rather than the parent's copied ones: `.claude/rules/session-trail-fork-anchor.md`
- **Session Hub Receipt (`plugins/session-hub/hooks/lib/session-hub-receipt-v1.mjs`)** — the companion's receipt the Zensu Session Hub waits for after it types a takeover, the handover contract it checks first and the tombstone PLM's contract became: `.claude/rules/session-hub-receipt.md`
- **Session Hub Companion (`plugins/session-hub/` + `release-session-hub.yml`)** — the second plugin, `session-hub@zensu` with `/session-hub:session-trail`: its tree and byte-identical copies, PLM's stub and tombstone and which checks grade which, the takeover notice, the changelog split, the release path split at the credential and its supersede recovery, and the Claude Code lockfiles: `.claude/rules/session-hub-companion.md`
- **Session Hub Usage Feed (`plugins/session-hub/hooks/usage-feed.ts` + `usage-feed-contract.json`)** — the companion's optional hooks module that writes rate-limit readings for the Session Hub, its contract and its opt-in directory: `.claude/rules/session-hub-usage-feed.md`
- **Session Hub Interaction Channel (`plugins/session-hub/hooks/lib/session-hub-courier-v1.mjs` + `session-hub-decision-v1.mjs` + `hooks/interaction-contract.json`)** — the companion's launcher for the Session Hub's signed courier, the `PermissionRequest` hook that reports what a session waits for without deciding, its contract with the Hub, the codesign check before every start and the `~/.zensu/config.json` switch that admits an unsigned development courier: `.claude/rules/session-hub-interaction.md`
- **zen-mode Chain-Progress Anchor (`user-prompt-zen-mode.sh` rule 6)** — the hook-supplied progress anchor of zen-mode: `.claude/rules/zen-mode-chain-anchor.md`
- **bash 3.2 Command-Substitution Truncation (`test-bash32-portability.sh`)** — why `case` patterns inside `$( )` need the leading paren: `.claude/rules/bash32-command-substitution.md`
- **Skill Argument Placeholders (`test-skill-workflow-markers.sh` AP checks)** — why a skill body never carries `$1` or `$ARGUMENTS` in a shell snippet, the allowlist for a skill that consumes its arguments, and the bound project root every config probe passes as `CLAUDE_PROJECT_DIR`: `.claude/rules/skill-argument-placeholders.md`
- **Ghost Scan Dependencies (`skills/ghost-scan/scripts/ghost-scan-lists.js`)** — why an apply takes only the ids of the list the user confirmed, the script that shows and stores it, the check of a dependency list before the scan and the apply without the server's comparison: `.claude/rules/ghost-scan-dependencies.md`
- **Skill Text Budget (`tests/structure/test-skill-text-budget.sh`)** — the body and description caps for every skill, the shrink-only allowlist, and how the host builds its skill listing: `.claude/rules/skill-text-budget.md`
- **Unit-File Registry (`tests/profiles/unit-files.v1.json` + `tests/structure/lib-unit-registry.js`)** — the one owner of every unit file's count, skip ceilings, guards and drivers, the preflight census and the generated overview regions: `.claude/rules/unit-file-registry.md`
- **Incremental Review Rounds (`review-round-scope-v1.js` + `aspect-activation-v1.js`)** — delta-scoped fix rounds and aspect activation: `.claude/rules/incremental-review-rounds.md`
- **Fix-Round Bookkeeping (`round-prepare-v1.js` + `zensu-log.sh --round-prepare`)** — the one call that audits a fix round, attributes its claims against a round-start snapshot, writes the `fixed` ledger lines and prints the re-review lists: `.claude/rules/round-prepare.md`
- **Review Convergence (`review-ledger-v1.js` + `hooks.reviewConvergence`)** — the findings ledger, the shared severity rubric and round-aware routing of the auto-fix loop: `.claude/rules/review-convergence.md`
- **Review Packet Gate (`review-packet-v1.js create` + `review-gate-v1.js`)** — one canonical packet per review round, the reviewer records and the consume-time refusal that needs a substantive primary judge: `.claude/rules/review-packet-gate.md`
- **Reviewer Models (`hooks.reviewModel` + `zensu_review_model_resolve`)** — the model each reviewer role runs on: the grammar, the announced line, the model clause of the consume directives, the per-spawn observations, the terminus line and the measured host facts: `.claude/rules/review-model.md`
- **External Review Import (`external-review-v1.js` + `post-workflow-launch.sh`)** — importing a finished workflow review on the first review, the judge's gap list and the Stop guard's workflow wait: `.claude/rules/external-review-import.md`
- **Background Review Completion (`hooks/lib/background-review-v1.js` + `user-prompt-review-handback.sh`)** — recording the review agents the host runs in the background, claiming the consume reviewer's ticket from its hand-back or completion notification, and the Stop wait and hold: `.claude/rules/background-review-completion.md`
- **Stop Background Wait (`hooks/lib/stop-background-wait-v1.js`)** — the explicit `ZENSU-AWAIT:` release of an armed chain's Stop while a background task runs, its measured host vocabulary, the one-time hint and the per-task bound: `.claude/rules/stop-background-wait.md`
- **Cross-Cutting Review (`hooks.reviewJudgeSecondRun` + the inherited-guarantee check)** — the first review's independent second judge run, the connection-mode check for inherited guarantees and the rule for deployment-dependent defects: `.claude/rules/cross-cutting-review.md`
- **Multi-Repo Stage 1 (`zensu-log.sh` terminus + `zensu-edit-landing.sh` + the doctor row)** — refusing a chain whose work landed in another repository: `.claude/rules/multi-repo-stage1.md`
- **Multi-Repo Code Roots (`hooks/lib/code-roots-v1.js`, dark launch)** — declared code roots behind `CODE_ROOTS_ENABLED`, the one reader, arming, the union count, `@<label>/` grading and the per-root protections: `.claude/rules/multi-repo-code-roots.md`
- **Claim Syntax and the Chain's Work Tree (`edit-landing-claims-v1.js` + `--work-tree`)** — brace, glob and prose claims, audited corrections, grading an Autopilot run's own worktree below the anchor, and the supersede proof for a claim whose edit a later claimed step replaced: `.claude/rules/claim-syntax-and-work-tree.md`
- **Browser Consent Gate (`hooks/lib/verify-consent-v1.js` + the two consent hooks)** — consent prompts for `/zensu:verify-feature` browser navigation: `.claude/rules/browser-consent-gate.md`
- **Signed-In Verify Runs (`verify-auth-state-v1.js` + `verify-auth-guard-v1.js` + `--login-recipe`)** — the recipe login inside the run-config helper, the one state setter, the consume-once recorder, the signed-in session rules and the textual read guard: `.claude/rules/verify-auth-guard.md`
- **Verification Drivers (`skills/verify-feature/rules/drivers.md` + `verify-run-resources.js`)** — the nine drivers, why only the browser is gated, and the run-resource helper's identity rules: `.claude/rules/verify-feature-drivers.md`
- **PowerShell Tool Coverage (`hooks/lib/powershell-command-v1.js` + `shell-tool-coverage-v1.js`)** — how each shell hook judges or refuses a command from Claude Code's PowerShell tool, the shared analyzer and its residuals, when the host runs that tool, and the banner line and doctor row: `.claude/rules/powershell-tool-coverage.md`
- **Worktree Keep (`hooks/lib/worktree-keep-v1.js` + three advisory hooks)** — keeping a live session's worktree out of the Claude Desktop pool, and the drift notice when it is taken anyway: `.claude/rules/worktree-keep.md`
- **Restoring a Vanished Recorded Project Root (`restoreRootVerdict` / `restoreWorkflowProjectRoot`)** — re-creating a recorded project root a removed worktree took with it: `.claude/rules/restore-vanished-project-root.md`
- **Session Re-anchor (`reanchorVerdict` / `performReanchor`)** — the verified move of a session's anchor to a sibling worktree of the same repository, and the deny texts that point at it: `.claude/rules/session-reanchor.md`
- **Deferred-Review Claim Ownership (`deferredReviewClaimHeld`)** — why the lease, not the recorded owner PID, decides who holds an adopted review: `.claude/rules/deferred-review-claim-ownership.md`
- **Lock Holder Liveness (`holderMarkerState` and the start-time rule)** — how lock staleness rejects a reused PID: the win32 holder marker, the start-time fallback, the `created_at` clamp and their residuals: `.claude/rules/lock-holder-liveness.md`
- **Work-Order Mode (`hooks/lib/work-order-v1.js` + `harness/launcher.js`)** — the inert-unless-bound work-order hooks, the order-keyed team review, the takeover release and the launcher's command line: `.claude/rules/work-order-mode.md`
- **GitLab Live Check (`tests/integration/gitlab/` + `.github/workflows/gitlab-live.yml`)** — the disposable-GitLab tier of the VCS driver, its triggers and aggregate required check, the pins and the strict XFAIL convention for known driver bugs: `.claude/rules/gitlab-live-check.md`
- **Live Evals (`.github/workflows/live-evals.yml` + `.github/scripts/live-evals.sh`)** — the advisory nightly on the newest Claude Code release: its canary installer, the split usage ledger, run classification, the credential scrub before upload, the environment and the sites that change together: `.claude/rules/live-evals.md`
