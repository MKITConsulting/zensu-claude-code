---
paths:
  - "hooks/lib/zensu-review-model.sh"
  - "hooks/lib/zensu-config.sh"
  - "hooks/lib/review-packet-v1.js"
  - "hooks/lib/review-gate-v1.js"
  - "hooks/post-review-tdd-delegate.sh"
  - "hooks/stop-chain-enforcer.sh"
  - "templates/workflows/zensu-review-v1.js"
  - "tests/structure/test-review-model.sh"
---

# Reviewer Models (`hooks.reviewModel` + `zensu_review_model_resolve` + the model observations)

`hooks.reviewModel` chooses the model alias each reviewer role of the review chain runs on:
`panel` (every `zensu:review-aspect` spawn), `judge` (the `zensu:review-judge` run),
`judge-second` (its `judge_run: second` run) and `consume` (the `zensu:code-reviewer` spawn).
Every reviewer agent keeps `model: inherit` in its frontmatter, which is what a spawn without the
parameter falls back to. With the key unset no announcement is printed, the packet record keeps
its bytes and no process starts; a reviewer spawn that passes a `model` parameter anyway is still
observed and named at the terminus, never noted.

**Measured host facts.** Claude Code 2.1.326, 2026-11-20, a mock-driven probe of the real host
that cost no model call:

- The Agent tool's `model` parameter takes `sonnet`, `opus`, `haiku` or `fable`.
- The PostToolUse payload of an `Agent` call carries `tool_input.model` when the call passed it,
  for a foreground call and for a background launch, and `tool_response.resolvedModel` names the
  model the host resolved: `claude-haiku-5-5` with `model: haiku`, the session model without it.
- `zensu:review-aspect`, whose frontmatter says `model: inherit`, runs on Haiku with
  `model: haiku` and on the session model without the parameter.
- A Workflow `agent()` call with `agentType: 'zensu:review-aspect'` and `model: 'haiku'` runs on
  Haiku. Such a run fires no `Agent` PostToolUse.

**One string key, one grammar.** Tokens are separated by commas or blanks: `inherit`, an alias
for all four roles, or `<role>=<alias|inherit>`. `judge=` covers both judge runs unless
`judge-second=` is given, in either order. A later token wins, and a bare alias resets every
role. An unknown token is ignored and disclosed, never fatal. The resolver holds a bare alias
under the role `@all`, which the value pattern cannot spell, so `all=<alias>` is an unknown role
like any other (`RVM2d`). A string of at most 160 characters is the raw value when it matches
`^[a-z=, -]+$`; one that fails that screen is ignored whole and disclosed as the ignored token
`value-rejected`, so every role stays `inherit` and no character outside the screen reaches the
token loop (`RVM2i`, `RVM3e2`). A value that is not a string, is empty or is longer than 160
characters reads as unset (`RVM2e`, `RVM2f`). The bound counts code points: an emoji of one code
point counts once, a flag, a skin-tone emoji or a joined emoji once per code point, and a string
over 320 UTF-16 code units is over it before any count. The project layer's
value replaces the global one whole, as for every key.

**Code resolves, the model only copies.** `zensu_review_model_resolve [<root>]` in
`hooks/lib/zensu-config.sh` is the one resolver and prints
`panel=<v> judge=<v> judge-second=<v> consume=<v><TAB><config|default><TAB><ignored>`;
`zensu_review_model_alias` owns the alias vocabulary and `zensu_review_model_role` reads one role
from the line. The packet step announces the round's models and both consume directives carry
the parameter, so the main thread never chooses a model. The overlay is read under the root the
caller passes, as `zensu_default_delivery_route <root>` reads it: the packet step passes its
`--root`, the Stop hook its resolved project root, and the delegate exports that root as
`CLAUDE_PROJECT_DIR` before its call without an argument. An explicit empty root answers the
default, so the global layer alone never picks a model for a project that did not resolve.

**Advisory, never a refusal.** An aspect or judge spawn off the announcement gets a
`REVIEW MODEL NOTE`, every spawn off it, a consume spawn included, is counted at the terminus,
and the consume verdict is the same with and without the note. The note says
that the result still counts only when it is the context's only note: behind a packet problem or
a failed primary judge that reviewer runs again, so the note keeps the model advice and drops
that clause (`modelNote`'s `counted` argument). A round whose packet record stores no
`reviewModels` and is not unresolved has no announcement to be off from: a spawn that passes a
`model` there is observed and named in the terminus line, and `offAnnouncement` answers false
for it, so it gets no note and no off count. A key whose every token was ignored
(`value-rejected` included) stores an announcement of `inherit` for every role, so a spawn that
passes a `model` there is counted off, and noted when it is an aspect or judge spawn. Rewriting the
call from a hook (`updatedInput`) and denying it at PreToolUse were both rejected:
`.claude/rules/review-packet-gate.md` says why the gate sits at PostToolUse, and either would be
a hook that can return a `permissionDecision`.

**No process while the key is unset.** `_zensu_review_model_key_unset` proves the key absent in
shell: from the `ZENSU_CONFIG` file while that variable is set, the only file `cfg()` then reads,
and otherwise through `_zensu_config_key_unset` over the two layers. Both go through
`_zensu_config_file_lacks_key`, the per-file check of the config pre-check
(`.claude/rules/hook-process-budget.md`). The override arm exists because suites that pin a
hook's process count export `ZENSU_CONFIG`: `L30` in `tests/structure/test-stop-enforcer-latency.sh`,
`BR4b` in `tests/structure/test-background-review.sh` and `C33` in
`tests/structure/test-full-suite-ci.sh` cover hooks that now call the resolver.
`reviewModelKeyAbsent` in `review-packet-v1.js` is a hand copy for the packet step, which would
otherwise start `bash` on every `create`. It is stricter on purpose: a linked file, a NUL byte, a
missing `HOME` and, on win32, a path that is not native all leave the answer to the shell, so it
answers absent only where the shell does. `RVM1f` holds the two against each other over a matrix
of config states, and `RVM1g` holds that `create` starts no shell in the absent case.

**The helper is a script of its own.** `review-packet-v1.js` reaches shell config only by
starting a script, as its receipt check does. `hooks/lib/zensu-review-model.sh` finds
`zensu-config.sh` through `dirname "$0"`, so no hook registered on `PreToolUse` or `PostToolUse`
sources it (`S1` in `tests/structure/test-hook-process-budget.sh`); the delegate and the Stop
hook call the function from the `zensu-config.sh` they already source.

**Announce.** `createPacket` stores `reviewModels` (the four roles, `source`, `ignored`) in the
packet record only when a role leaves `inherit` or a token was ignored, so a record of a round
that announces nothing keeps its eight keys and its bytes. `packetReport` prints the
`Reviewer models this round:` line for `create` and `show` outside the hashed block, so the block
and its sha256 never depend on the config. An unchanged packet whose resolved models changed is
rewritten with that field alone and keeps `createdAt` and `sha256`, because the round's reviewer
records are judged against both. The line also tells the main thread that when the Agent tool
refuses a role's model, that role's reviewers are spawned without the parameter for the rest of
the round and the report names the refusal; step 10.2c says the same. A resolver fault never
fails `create` and prints
`REVIEW MODEL UNRESOLVED` on stderr in one of two wordings: a new packet stores no models and
says that the round announces none, and an unchanged packet keeps what the round announced and
says that instead, because its report still prints the stored line (`RVM3h`, `RVM3i`). `RVM1h`
holds the faults of the real helper call: a non-zero exit, a malformed line, a shell that cannot
start, and a config read that fails inside the resolver. That read is a `node` child, and when it
exits non-zero `zensu_review_model_resolve` still prints the default line but returns 3, so the
helper exits non-zero while both consume directives, which read only its stdout, keep `inherit`;
an empty answer of a child that exited 0 is an unset or invalid value and stays the default. A
fault on a packet that announces nothing also stores
`reviewModelsUnresolved: true` in the record, and the next `create` that reads the key removes
it: both consume directives resolve the key a second time at hook time and can succeed where the
packet step failed, so the gate has to know that the round's announcement was never read.

**Observe.** One `model-r<round>-<at>-<pid>-<hex>.json` file per observed spawn lies in the gate
store under a name `listStore` does not read, so reviewer records, their count pins and `ROLES`
are untouched. `recordObservation` writes it for an aspect or judge spawn and `checkConsume` for
a passing PostToolUse consume check, only when the round has a canonical packet and the spawn
carried a usable `model` or the round announced models. A persona gets none, and so does a spawn
made before the round's packet exists: no announcement is known then, its result cannot count,
and its re-spawn is observed. Both writes resolve the store through `packets.ensureStore` inside
`noteModel`, so a linked `.zensu` or `state` component takes no observation and changes no
verdict. In a round whose record carries `reviewModelsUnresolved` every reviewer spawn is
observed with `unresolved: true`: `offAnnouncement` answers false for it, no note is written, and
`modelSummary` counts it under `announcement unresolved`, so a consume spawn that followed the
hook's directive is never reported as off an announcement the round could not read. A background
spawn is observed once, at its launch: `recordHandback` writes none, and `checkConsume` skips the
arrival's `UserPromptSubmit` check (the unit case on a background launch and `RVM5d`, which
drives the launch hook and the hand-back hook). The file holds the role, the agent type and the
requested, resolved and announced model, and `MODEL_TOKEN_RE` screens every value before it is
stored. The store keeps at most `MAX_MODEL_OBSERVATIONS` files, and every reset of the gate store
removes them with the round's packets. The observation files and the reviewer records share one
file-name builder (`storeFileName`) and one prune helper (`pruneOldest`), keyed by the name
pattern and the cap, and a unit case writes past the cap and holds that the oldest files go.

**Disclose.** `review-gate-v1.js models` prints one summary line over the store, at most three
labels per role. `tdd_review_models_line` in `hooks/lib/zensu-tdd-phase.sh` prefixes it with
`REVIEW MODELS — ` and starts `node` only when an observation file exists. `zensu-log.sh
--chain-done` prints it on stderr at both success sites, directly before the bypass line, and
the delegate carries it in the max-rounds close it renders itself. The `## How I built it` line
of `skills/self-review/SKILL.md` and of the delegate's `COMBINED_SUMMARY_DIRECTIVE` names it.

**Coupled sites.** The alias list in `zensu_review_model_alias` and `MODELS` in
`templates/workflows/zensu-review-v1.js`, which `RVM9a` holds equal; the role list of the
resolver's `printf`, `REVIEW_MODEL_ROLES` in `review-packet-v1.js` and `MODEL_ROLES` in
`review-gate-v1.js`; the candidate list of `reviewModelConfigFiles` and that of `cfg()` in
`_ZENSU_CFG_JS`, which `RVM1i` holds together by planting the key in every file `cfg()` reads;
`REVIEW_MODEL_PRECHECK_BYTES` and `_ZENSU_CONFIG_PRECHECK_BYTES`; the model
clause in the three severity arms of `hooks/post-review-tdd-delegate.sh` and in the resume
`REASON` of `hooks/stop-chain-enforcer.sh`, which stay hand-parallel and directly behind the
`run_in_background` guard phrase (`RVM4c`, `RVM4e`); step 10.2c of
`skills/build/references/review-chain.md`, which applies the announced line to every reviewer
spawn, passes the `panel` value as `model` in a Workflow review's `args` and carries the
refused-model sentence of the packet line, which `RVM3j` holds equal; the two terminus
lines in `hooks/lib/zensu-log.sh`, which lie below every line `docs/multi-repo-chains-spec.md`
cites; the `self-review` entry of `tests/structure/test-skill-text-budget.sh`, which equals that
skill's body size; `config.example.json`, the `reviewModel` row of `docs/configuration.md`,
§"Reviewer models" of `docs/review-chain.md`, the summary row of `docs/build-workflow.md` and the
reviewer-models bullet of `docs/gates.md`. `tests/structure/test-review-model.sh` carries one
check group per acceptance criterion behind `--ac`, and the unit cases live in
`review-packet-v1.test.js`, `review-gate-v1.test.js` and `external-review-v1.test.js`, whose
`chain` helpers inject a resolver so that no unit case starts a shell.

**Version: `patch`.** Walked against `.claude/rules/runtime-lineage.md`: a config key read
permissively, no hook added, removed or re-matched, no `permissionDecision`, no workflow-state
or context-record field, an optional packet-record field behind a validator that tolerates it, a
new file kind that `listStore` ignores, and no directive that names a new verb. An older runtime
of the same lineage ignores the field and the files.

**Known gaps:**

- With `hooks.reviewPacketGate` off the hook records nothing, so no observation and no
  `REVIEW MODELS` line exist; the announcement and both consume directives still work.
- Workflow finders and refuters are not observed: a Workflow run fires no `Agent` PostToolUse.
- `zensu:plan-review-worker`, `zensu:pr-review-worker` and personas keep their own model.
- A re-spawn remedy says to reuse the round's block and does not restate the model; the `show`
  output it points to does.
- A mistyped token is disclosed in the per-round line only, and a value with an upper-case
  letter, a digit or any other character outside the pattern is disclosed there only as
  `value-rejected`, without the value itself. A value that is not a string, or a string over the
  bound, still reads as unset without a word: the grammar keeps it unset, and disclosing it would
  change that contract.
- A panel or judge spawn that falls back after the Agent tool refused its role's model gets a
  `REVIEW MODEL NOTE`, and every such spawn, a consume spawn included, is counted under
  `off announcement`; only the main thread's report names the refusal, and no run-log line
  records it.
- A consume spawn off the announcement is counted at the terminus but gets no note of its own.
- The summary counts every observed spawn, so a reviewer that ran again after a packet problem
  or a failed judge run is counted once per run.
- `hooks/lib/zensu-tdd-phase.sh` and `hooks/lib/zensu-log.sh` are not in `paths:`, although each
  carries one coupled site: nearly every session reads them, and `RVM7a` to `RVM7c` fail when
  the terminus line moves.
- An explicit `"inherit"` costs one config read per resolver call, because the file then names
  the key.
- Observations of an earlier generation are gone after a store reset (`--tdd-begin`, a rearm,
  the deferred seed, the reopen of a minted zero-change ticket).
- The summary shows the model the host reported, or the requested alias when it reported none;
  nothing checks that a reviewer really ran on it.
- Whether a real main-thread model copies the announced line into its spawns has no automated
  check; the observations and the terminus line are what show it after the fact.
- Windows is unmeasured: `tests/structure/test-review-model.sh` skips on native Windows.
- `zensu-codex`, `zensu-kiro`, `zensu-antigravity` and the Copilot port were NOT included.
