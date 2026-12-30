---
paths:
  - "skills/session-trail/scripts/trail.mjs"
  - "plugins/session-hub/skills/session-trail/scripts/trail.mjs"
  - "hooks/lib/git-environment-v1.js"
  - "plugins/session-hub/hooks/lib/git-environment-v1.js"
  - "tests/structure/test-session-trail-verdict.sh"
---

# Session-Trail Read-Only Git (`git()` and `READ_ONLY_GIT` in `skills/session-trail/scripts/trail.mjs`)

**Every git call in `trail.mjs` goes through `git()`, and `git()` prepends `READ_ONLY_GIT`.**
`gitState` and `gitDiffText` run in the SOURCE session's worktree on every `takeover`, `show`
and `handoff`, and `gitState` with the reads of `release` on every `plan` of the companion, and that
session may still be live. The prefix is `--no-optional-locks`,
`-c core.fsmonitor=false` and `-c diff.autoRefreshIndex=false`. It also applies to calls in the
caller's own tree, because every call in the file is a read. A git call that bypasses `git()`
loses all three, so add new calls through the helper. The companion has one sibling, `gitListing`, for a list
that can outgrow the 1 MiB `execFileSync` keeps by default, the index `holdsSubmodules` reads and the changes in the
other folders a session last worked in and started in (`measuredFolder`): it takes the same prefix, the same environment and the same
8 s, and up to 256 MiB. `PV28` in the verdict suite holds every direct
start of git in that copy to the prefix and the environment.

**`git()` also runs every call in `scrubGitEnvironment(process.env)` from
`hooks/lib/git-environment-v1.js`**, which deletes `GIT_DIR`, `GIT_COMMON_DIR`, `GIT_WORK_TREE`
and the other discovery and config variables of its `GIT_ENV_SCRUB` and sets
`GIT_TERMINAL_PROMPT=0`. Measured against git 2.51.0: with `GIT_DIR` exported,
`rev-parse --git-common-dir` answers that repository from any folder, one in no repository
included, so every repository verdict of `takeover` would read the same repository. That library
owns the list for `trail.mjs` and `worktree-keep-v1.js` and requires no other file, so the Session
Hub companion, `session-hub@zensu` with `/session-hub:session-trail`, vendors it byte for byte (`plugins/session-hub/hooks/lib/`, held by
`test-session-hub-plugin.sh`). It is not the only spelling. Apart from `_tc_git`'s
unset list in `hooks/lib/zensu-log.sh`, which the worktree-keep unit suite pins against it, no
check holds these copies to it: `GIT_SCRUBBED_ENV` in `evidence-run-v1.js` and `GIT_ENV_SCRUB` in
`zensu-artifact-redact-v1.js` carry the same fifteen names, `repo-conventions-v1.js` and
`work-order-v1.js` carry nine-name lists, and `zensu-edit-landing.sh` and
`zensu-autopilot-state.sh` clear their own sets inline. `evidence-run-v1.js` also exports a
`gitEnvironment` of its own whose argument is an overlay applied after the scrub, and the
`git-read-only-v1` leaf that `docs/multi-repo-chains-spec.md` §6.2 plans carries that overlay form.
This library's function takes the base environment instead, so it is named `scrubGitEnvironment`:
the two contracts carry distinct names, and the overlay leaf can land without renaming a file the
companion vendors. `hooks/lib/worktree-keep-v1.js` takes `GIT_ENV_SCRUB` and
`scrubGitEnvironment` from `git-environment-v1.js` and re-exports them as `GIT_ENV_SCRUB` and
`gitEnvironment`, so its own git children use the shared scrub and its exported API keeps the name
`gitEnvironment`. `gitChildEnvironment` fails with the
plugin-tree-incomplete diagnostic, naming the library, when it cannot be loaded, so every sandbox
that stages `trail.mjs` (`mutant_path`, `cont_mutant` and the `OM` sandbox in
`test-session-trail-verdict.sh`) copies it beside `claude-path-v1.js`, and `$SBOX/plug` in
`test-doctor.sh` copies it beside `worktree-keep-v1.js`. `CH13` there pins the scrub:
`CH7`'s takeover run from another repository with `GIT_DIR` and with `GIT_COMMON_DIR` exported
gives the verdicts of the run without them. The case `gitEnvironment and its scrub list come
from git-environment-v1.js, …` in `tests/structure/worktree-keep-v1.test.js` pins the
re-exported identity, the built-ins-only requires and `gitChildEnvironment`'s wiring.

**The companion's plan call keeps git off the network as well.** `cmdPlan` sets `GIT_NO_LAZY_FETCH=1` for its
own git runs and for the `release` dry run it starts, because the `diff --stat` of `gitState` reads file
contents, and a partial clone fetches a missing one from its remote. `PV15` in the verdict suite runs the call
in a clone that lacks an object of that comparison and requires that nothing reaches the remote, with a control
that drops the variable. `takeover`, `show` and `handoff` do not set it.

**MEASURED against git 2.51.0**, with a stat-dirty tracked file, the index mtime set to a fixed
past time and a `core.fsmonitor` hook that logs each run:

- A plain `status --porcelain` rewrites the index and runs the hook. `--no-optional-locks`
  alone stops the rewrite but not the hook, and `-c core.fsmonitor=false` alone stops the hook
  but not the rewrite.
- `diff`, `diff --cached` and `ls-files --others` run the hook on every index read.
- A porcelain `git diff` rewrites the index through its own refresh EVEN UNDER
  `--no-optional-locks`. Only `diff.autoRefreshIndex=false` stops it, and a stat-only change
  still prints nothing. The first two flags alone therefore leave `takeover` rewriting the
  index. Do not drop the third flag.
- `rev-parse`, `rev-list`, `log`, `symbolic-ref`, `for-each-ref`, `ls-files --stage`, `worktree list` and a
  `base...HEAD` diff touch neither the index nor the hook.

**Pins.** `RO1` in `tests/structure/test-session-trail-verdict.sh` runs `takeover --json`,
`show` and `handoff` against such a fixture. It fails when the index mtime moved, when the hook
ran, and when the output does not list the edited file; the last condition stops a broken
helper from passing by running no git at all. `RO1-control` proves that a plain `git status` in
the same fixture rewrites the index and runs the hook. Both run git with `GIT_OPTIONAL_LOCKS`
unset, so an exported `0` cannot mask the defect. Removing any one of the three flags turns
`RO1` red.

`RO2` runs `takeover --json` against a repository whose one file has a textconv driver and
whose config sets a `diff.external` driver, both logging each run, with a committed, a staged
and an unstaged edit of that file. It fails when either driver ran, and when the uncommitted,
staged or branch diff lacks that edit's raw line. `RO2-control` proves that a plain `git diff`
in the same fixture runs the `diff.external` driver, and that `git diff --no-ext-diff` runs the
textconv driver. No single command can show both: measured, a plain `diff` hands every file to
`diff.external` and runs the textconv driver for none. Both unset `GIT_EXTERNAL_DIFF`, so an
exported driver cannot stand in for the fixture's. Measured, removing either diff flag turns
`RO2` red, with the raw line missing from all three diffs.

**Bounds, accepted and named:**

- Without its fsmonitor, a large source worktree is scanned in full and can hit the helper's
  8 s timeout. That collapses to an empty result like every other git failure, as
  `skills/session-trail/references/archive.md` states.
- `gitDiffText` passes `--no-ext-diff --no-textconv` to its three diffs. Measured with both
  flags, git runs no textconv driver, no `diff.external` driver, no `diff.<driver>.command` and
  no exported `GIT_EXTERNAL_DIFF`, and either flag alone leaves the other kind running. The
  cost, also measured: a file with a textconv driver shows its raw content in the brief and in
  `--json`, and binary content shows only as `Binary files … differ`. Text content then reads
  as it does in the carry-over patch, which passes the same two flags. `gitState`'s
  `diff --stat` runs neither driver, so it takes no flag.
- A clean filter still runs, and no diff flag can stop it. Measured under all five flags,
  `diff` runs a `filter.<driver>.clean` for a changed or stat-dirty file and starts a
  `filter.<driver>.process` filter for a changed one. Under the helper's three flags, `status`
  runs the clean filter when the stat data cannot settle the comparison: a same-size edit or a
  stat-dirty file. `references/disclosure.md` names that hazard in general terms.
- `release` runs its `git status` through the helper, so the sentence in
  `references/commands.md` that it runs with `--no-optional-locks` holds.
- Native Windows is unmeasured. The verdict suite runs there only in the weekly Windows Safety
  run.

**Version: `patch`.** No schema field, strict key set, hook, matcher, config key or attestation
moves, and `session-lineage-v1.mjs` is untouched.
