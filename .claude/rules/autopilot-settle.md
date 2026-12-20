---
paths:
  - "hooks/lib/zensu-autopilot-settle.sh"
  - "hooks/lib/zensu-autopilot-state.sh"
  - "hooks/lib/zensu-log.sh"
  - "skills/autopilot-settle/**"
  - "skills/autopilot/rules/pr-open.md"
  - "tests/structure/test-autopilot-settle-cli.sh"
  - ".github/scripts/session-hub-release-order.sh"
---

# Autopilot Settle (`zensu-log.sh --autopilot-settle` + `hooks/lib/zensu-autopilot-settle.sh`)

**A durable run never learned that its pull request was merged.** Measured on 2026-12-14 over the
49 run records of one machine: each of the 14 runs that recorded a pull request and did not end
`DONE` recorded one that was merged. Nine had been cancelled by hand, each through a question to
the user, and five still held their working tree. A takeover of a moved session then stopped on
such a run: `release` refused while the run sat in the old tree, the cancel needed a session
rooted in that tree, and the re-anchor was refused. Carrying a run along on a move does not help,
because a carried run does not learn of the merge either.

**Settle is a `CANCEL` with reserved provenance, never a new event.** `EVENT_TYPES` and the state
key sets are strict, and `readRunInventory` fails a whole project closed on one record an older
installation cannot read (`.claude/rules/autopilot-run-scope.md`). So the `settle` worker mode
applies `transition(state, "CANCEL", {})` with the derived event id `pr-merged-<sha256(runId)>`
(`SETTLE_EVENT_PREFIX`), the shape the release verb already writes under `release-`. A repeat
finds its own event and exits 10, which the shell maps to success; another event under that id is
a conflict. A new `PR_MERGED` event ending at `DONE` was rejected: it is a `minor`, it fails every
project with a settled run closed for older sessions, and `DONE` would claim a delivery the run
never made. `autopilot_apply_event` and `--autopilot-event` refuse every id in the `pr-merged-`
namespace, beside `release-`.

**The forge decides, never the caller.** For each unfinished run the CLI derives the provider from
the recorded address (`/pull/N` GitHub, `/merge_requests/N` GitLab, `settleTarget`), runs
`zensu-vcs.sh --locate-pr --provider <p> <n>` outside the project lock, and accepts the answer only
when the URL it reports equals the recorded one, compared without letter case, or a lookup of the
recorded repository confirms a move (next paragraph), and only when it carries no whitespace,
control character or backtick. The lookup runs from the run's working tree, or from the
settle root when that tree is gone: a run's recorded tree lies at, below or around its project root,
so the root is mostly a checkout of the same repository, and the URL comparison refuses an answer
about any other one. Under the lock the worker re-reads the record and refuses unless the run is still
nonterminal and records the same number and URL. Only `MERGED` settles. `OPEN` changes nothing;
a run that records no pull request and a lookup that fails or answers another URL change nothing,
each with its own line. `CLOSED` changes nothing and names the cancel that ends the run, and so
do a recorded address no forge check reads, a move the verb does not follow and a second lookup
that fails (next paragraph). For a run whose record names the caller as its owner
that is its own `CANCEL` through `--autopilot-event --event CANCEL` once the user asks for it,
while its owner pointer designates the run, because the release verb refuses the owner with exit 4
exactly then; without such a pointer the event path refuses with exit 4 and the release verb would
accept the owner, so the line names `/zensu:autopilot-adopt` first, which repairs the pointer, as
the workspace refusal's own-run arm does; a pointer that cannot be read safely refuses both, so the
line names no cancel, only `/zensu:doctor`, which reports that pointer as unreadable without a cause,
and only for a session anchored in the run's folder, the clause the line adds under `--root`,
because the doctor scans the caller's own project root. For another session's run it is `/zensu:autopilot-release`, with the
folder when `--root` names another worktree. The `settle-candidates` listing carries the owner as
its tenth field and the owner pointer's state as its eleventh, `designated`, `unknown` or `-`, read
with `guardedRead` so one damaged pointer never fails the listing; the ladder copies
`activePointerFileFor`, the owner-keyed pointer first and the legacy one only when it is absent.

**A repository that moved on its forge is followed once, on the host of the working tree's remote
(`_zensu_settle_alias_repo`).** After a transfer or a rename the forge answers the working tree's
lookup with the new canonical address, which never equals the recorded one, so such a run used to
answer exit 8 from every checkout, for good. Measured on 2026-12-19 on three real runs. When the
two addresses differ, the CLI asks once more, from the same directory, through
`zensu-vcs.sh --locate-pr --provider <p> --repo-id <recorded repo id> <n>`. It asks only when both
addresses start with `https://`, their authorities (host and port) are equal without letter case,
the first answer's path uses `[A-Za-z0-9._/-]` alone and ends in `/pull/<n>` or
`/merge_requests/<n>`, and the recorded address yields a repo id: on GitHub its path is exactly
`<owner>/<name>/pull/<n>`, on GitLab the project path before `/-/merge_requests/<n>` or
`/merge_requests/<n>` has at least two segments, no empty, `.`, `..` or `-` segment and no `..`
anywhere, and every `/` is encoded as `%2F`; a one-segment path names no project, and a numeric
one would reach the API as a project id. Otherwise no second call is made, and the exit-8 line says
that a move between the two addresses is never followed and names both ways out: a checkout of the
run's repository, for a pull request whose repository still lives at its recorded address, and
the run's cancel, for a repository that moved where the verb does not follow it. The recorded
address never chooses the host of the second lookup: on GitHub the driver pins it from the working
tree's remote, as for every GitHub op, and on GitLab it passes no host flag, as the number lookup
passes none, so glab resolves the host in the same directory. The address lives in a
session-writable directory, so it must never choose the host the forge CLI contacts or the
credentials it sends there; the record does choose that directory, through its `workspaceRoot`
(known gaps). The move is accepted only when the second
answer passes the lookup's own screen (the recorded number, a URL without whitespace, C0, DEL, C1
or backtick, a state of `OPEN`, `MERGED` or `CLOSED`) and its URL equals the first answer's,
compared without letter case. The first answer's state then decides exactly as for a run that did
not move, and a moved run's `SETTLED` line names both addresses. A second answer at another URL, a
fork or the recorded address itself, prints the foreign exit-8 line, which names a checkout of the
run's repository alone, because that repository answers at an address of its own. A second lookup
that fails or answers another number prints its own exit-8 line, which names the forge login and
the run's cancel, because a logged-out CLI and a deleted old repository look the same from here. The
worker's re-check under the lock still compares the recorded number and the recorded URL, which a
move leaves as they are. Measured on 2026-12-19 with gh 2.101.0:
`gh pr view -R github.com/<old owner>/<repo> --json number,url,state,headRefName,baseRefName -- <n>`
answered the new address, the same number, `MERGED` and both refs, also from a directory outside
every checkout. For GitLab, `GL75` to `GL77` of the live tier rename a project and assert that its
old path answers with the merge request's new address, through `--repo-id` and through a checkout
whose remote still names the old path.

**No confirmation, one wait.** Closing a run whose pull request is merged loses nothing, so the
verb takes no `--confirm` and no owner-activity window. The one exception is a run whose pending
stage is `TDD_RUNNING`, the stage or `blocked.from`: it settles only for a caller that is neither
its owner nor the session of its inner chain (`tdd.sessionId`, else the owner), and only once
that session's workflow document is older than `hooks.autopilotReleaseOwnerActivityTtlHours`,
through `ownerLiveness`, because ending the run would strand a live chain. A fresh or future-dated
document refuses with exit 7; an absent document or a window of `0` proceeds with a
`chain liveness unchecked` line on stderr.

**`--root` crosses worktrees of one repository and nothing else.** A takeover session settles the
old folder's run in place: `--root` may name another worktree of the caller's repository, judged by
`worktreeIdentity` of `hooks/lib/session-reanchor-v1.js` (the same git common directory). A folder
whose last component is a symbolic link, a path that is no directory and another repository are
refused with exit 6 before any forge call; a relative path, a network path (two leading slashes or
backslashes), a spelling with a `.` or `..` segment and an unsafe state directory with exit 2. The
segment refusal is what makes the last-component test sufficient: without `.` and `..` the last
component is the folder named, and a link above it resolves like any path, as `/var` does on macOS.
A Windows drive-letter folder, the spelling a takeover brief renders on Windows, is converted
through `autopilot_shell_path`, the public form of the library's `cygpath -u` conversion, and
refused with exit 2 when no `cygpath` converts it. Library calls for a foreign root run in a
subshell with `ZENSU_PROJECT_ROOT`, `ZENSU_SESSION_KEY` and `ZENSU_SESSION_CONTEXT` unset and
`CLAUDE_PROJECT_DIR` set to that root, because the bound Session Control root refuses every other
root.

**Output.** One line per run: `SETTLED`, `NOT SETTLED` with the reason, or `NOTHING TO SETTLE`.
The `SETTLED` line of a run that did not move is byte for byte the line it was before moves were
followed; a moved run's line adds the forge's address and the recorded one.
The exit status is the most severe outcome, ranked 2, 5, 4, 8, 7, 3, 1, 0 (`_zensu_settle_rank`);
`skills/autopilot-settle/SKILL.md` names each code. A listing that fails, an unsafe state
directory or a record the inventory refuses, exits 2 with one stderr line that names
`/zensu:doctor`; under `--root` the line names it as run from a session in that folder, because
the doctor scans the project root of the session it runs in. A recorded working tree reaches a line only in
the display form the `settle-candidates` worker computes: the path when it carries no C0, DEL, C1,
U+2028, U+2029 or backtick, cut at 200 characters, and otherwise a fixed phrase, because the record
lives in a session-writable directory and the model reads the line. That class and bound are a hand
copy of the release worker's; the roster grep of `.claude/rules/autopilot-run-scope.md`
(`renderable|bound\(`) finds both.

**A lease fault is told apart from a refusal.** `_tdd_locked_run` returns 1 for a failed
acquisition and also for a release that failed after the worker wrote. After any non-zero status the
CLI reads the record again, unlocked, through `settle-candidates`: a record that already carries the
`pr-merged-` `CANCEL` is `SETTLED`, with the fault on stderr, and every other status 1 is
`NOT SETTLED` with the lease's own `[zensu-tdd-phase]` cause and exit 5, the code of a write that did
not land. A worker refusal keeps its own `[zensu-autopilot-state]` line. After status 1 the lease's
cause wins over a worker line, in the `NOT SETTLED` line and in the landed note on stderr, because
that status is the lease's; after every other status the worker's line wins. A
`chain liveness unchecked:` line is a disclosure of a settle the worker approved, never a refusal,
so it is never the stated cause: a record replace that fails after it reads as `the run record
could not be updated (exit 5)`. Every stderr line of the call that is not the stated cause reaches
stderr on every outcome, so the disclosure survives a lease fault after the write and a worker
refusal survives a lease fault around it. The disclosure filter keys on that text, a hand copy of
the two `process.stderr.write` calls of the `settle` mode.

**The CLI calls the library through public verbs alone.** Its helpers are `_zensu_settle_*`, and it
reaches the state library through `autopilot_settle_candidates`, `autopilot_settle_run`,
`autopilot_run_id_ok` and `autopilot_shell_path`, so `hooks/` outside the library still makes no
module-private `_autopilot_*` call (`.claude/rules/autopilot-run-scope.md`).

**Who names it, and in which spelling.** Model channels name `/zensu:autopilot-settle`, the
operator stderr line of `_autopilot_workspace_refusal` names `zensu-log.sh --autopilot-settle
--run <id>`, which is safe on that channel because the verb has no consent step to route around.
For a foreign run that records a pull request, `_autopilot_workspace_refusal` and its `begin`
worker twin (`holderSettleLead`, byte-compared by S7m) put the settle ahead of adoption and
release; the doctor's `autopilot:` row does the same from `prNumber` of `autopilotRun`;
`/zensu:autopilot-adopt` and `/zensu:autopilot-release` run it first; session-trail names it first
in the brief's route, the release blocker and the companion's plan card; and the Autopilot itself
settles its own run on `MERGED` (`skills/autopilot/rules/pr-open.md` §3 and §6), where it used to
block with `PR_NOT_OPEN`. A merged pull request whose forge head is not the run's gated head still
blocks with `PR_NOT_OPEN`, because the run can record no pull request for it and so no settle can
end it. Only after `git cat-file -e` proves the forge head a local commit does it list the local
commits that pull request does not carry and the commits it carries that HEAD does not reach, both
directions, because the proof shows the object exists, not that HEAD reaches it; otherwise it
reports that the pull request carries commits this checkout lacks and names that head, because a
`git log` over a commit the checkout never received fails. §6 applies the same proof to the head
`--diff-refs` reports for the merged pull request, and to the recorded `evidence.pr` head only
when that lookup fails, because the recorded head lags the forge between a push and its
`PR_HEAD_UPDATED`. In both sections the proof comes before the `git log` it gates, so a model
reading in order never lists first. When the forge head is not a local commit, which happens
whenever the branch took a commit outside this checkout, the local commits are listed from a base
the checkout holds instead, so the commits made after the last push are still reported: §3 lists
every local commit no remote-tracking branch reaches, because the run records no pull request
there and its gated head is HEAD itself, from which a log lists nothing; §6 takes the recorded
`evidence.pr` head once the same proof holds, and failing that, the same remote-tracking base; the
report names the base.
Only a cancel ends that run, and the rules file names both: the run's own session persists
`CANCEL` once the user explicitly asks for it, because the release verb refuses the session that
owns the run with exit 4, and another session runs `/zensu:autopilot-release` once the owner has
been quiet for the release window, which the verb otherwise refuses with exit 7. An own run's arms
of the refusal and of the doctor row stay unchanged.
For a holder whose pending stage is `TDD_RUNNING` every carrier adds the wait the worker applies:
the refusal and its twin (`settleWhen`, `holderSettleWhen`) say `once the session of that chain has
been quiet for the release window`, because the renderer's `node -e` program admits no apostrophe,
the doctor row says `once that chain's session has been quiet for the release window`, and
session-trail says `until the session of that chain has been quiet for the release window`.

**Three tests decide whether a run records a pull request, and they are not one predicate.** The
verb settles only a run whose address matches `SETTLE_PR_URL` with the recorded number
(`settleTarget`). Session-trail offers the settle for a run its `prOf` accepts, a number and an
address of `PR_URL_SHAPE` that ends in it; the workspace refusal, its `begin` twin and the doctor row
offer it for any positive number below 10^9. A record with a number and an address outside the
verb's shape is therefore offered the settle and answers `NOT SETTLED` with exit 8 and its own line,
and nothing is written. That line names the same way out as a closed pull request, the cancel or,
for an owner pointer that cannot be read, `/zensu:doctor`, because neither a
settle nor a forge login ends such a run, and the skill's exit-8 row keeps it apart from the login
remedy. The Autopilot records the address its forge driver returned, so the
divergence needs an address outside the shapes of both forges. Aligning every offer on
`settleTarget` would put that expression into the renderer's program, the doctor and the companion;
it is the standing fix if such records appear.

**Coupled sites.** `SETTLE_EVENT_PREFIX`, `SETTLE_PR_URL`, `settleTarget`, the `settle-candidates`
mode with its display and owner fields and the `settle` mode, their `path_indexes` and `projectRootIndex`
entries, `autopilot_settle_run`, `_autopilot_settle_critical`, `autopilot_settle_candidates`,
`autopilot_run_id_ok`, `autopilot_shell_path`, the reservation in `autopilot_apply_event`,
`holderSettleWhen`, `holderSettleLead` and the `settleWhen`, `settleLead` and `operatorSettle` texts
in `hooks/lib/zensu-autopilot-state.sh`; the CLI in `hooks/lib/zensu-autopilot-settle.sh`, whose
`_zensu_settle_alias_repo` derives the repo id through a hand copy, stricter in every arm, of the
driver's `_zensu_vcs_is_gh_repoid` and `_zensu_vcs_is_gl_repoid`, which `T13m` runs every derived
id through; `--locate-pr --repo-id` in
`hooks/lib/zensu-vcs.sh`, with its row and its bullet in `docs/vcs-driver-spec.md`; the
`--autopilot-settle` arm and the reservation of `--autopilot-event` in `hooks/lib/zensu-log.sh`,
whose added lines move the line citations of `docs/multi-repo-chains-spec.md` and
`docs/multi-repo-chains-overview.html` (`test-multi-repo-doc-citations.sh`); the skill, its
`.claude-plugin/plugin.json` entry and the README row and counts; the push bullet of
`skills/autopilot/SKILL.md` and `rules/pr-open.md`; the takeover sentence of
`.claude/rules/autopilot-gate-reentry.md`; the settle paragraphs of the adopt and release skills;
`prNumber` and the foreign remedy in `hooks/lib/zensu-doctor-report.js` and the autopilot bullet of
`skills/doctor/SKILL.md`; the session-trail module `autopilot-runs-v1.mjs` (both byte-identical
copies), `planCardRunRoute` in the companion's `trail.mjs` and the takeover, handoff and commands
references of both copies; `.github/scripts/session-hub-release-order.sh`, which refuses a companion
release while the newest PLM tag ships no `skills/autopilot-settle/SKILL.md`, and the order paragraph
of `.claude/rules/session-hub-companion.md`; the settle paragraph of `docs/build-workflow.md` and the
release-window row of `docs/configuration.md`. Pins, in `tests/structure/test-autopilot-settle-cli.sh`
against `gh` and `glab` stubs and real worktrees: `T0` to `T6b`, where `T3c` and `T3d` hold the
listing-failure line of the own root and of a `--root` folder; `T8` for a run whose tree is gone,
`T8b` for a tree path that is not echoed, `T8c` for the segment refusal, `T8d` for a held project
lease, `T8e` for a lease fault before and after the write, `T8h` for the lease's cause winning over
a worker line after status 1, landed and not, with the worker's lines still on stderr, `T8j` for a
liveness disclosure that is never the stated cause of a failed record replace, `T8g` for a drive-letter folder against a
`cygpath` stub and for network paths, `T9` for the session-trail prose that quotes the release
window's default, `T10` for a GitLab merge request, merged and still opened, whose run the
template builder records through the state library like the GitHub ones, `T11` for the closed line
of an owner without a pointer, of an owner whose planted pointer designates the run, of an owner
whose pointer cannot be parsed and of another session through `--root`, `T11b` for the ladder
behind that line in the same project: an owner-keyed pointer naming another run, a designating
legacy pointer, a legacy pointer naming another run, one that cannot be parsed, and an owner-keyed
pointer naming another run that shadows a designating legacy one, and `T12` for a recorded
address no forge check reads, exit 8 with no
forge call, for another session and for the owner through `--root` without a pointer, with a
designating one and with one that cannot be parsed;
each of the two builds its run for an owner session of its own, because a test session binds one
project root and the shared owner is bound by `T4`; `T7` and `T7b` for the
settle skill, its two cancels, the doctor for an owner pointer that cannot be read, the doctor's
folder for exit 2 under `--root` and its exit-8 row, and the settle step of the adopt and release
skills. `T2` also requires a foreign answer to be asked about the recorded repository once and
still refused, and the `T13` family pins the move: `T13` a move on GitHub, also with a second
answer in another letter case, `T13b` a second answer at another address or at the recorded one,
`T13c` a second lookup that fails or answers another number, `T13d` each screen that makes no
second call and the line it prints, `T13q` the owner arms of both lines and both lines for another
session through `--root`, `T13f` an open and a closed
pull request after a move and a second answer in another state, `T13h` the directory of both
lookups, the run's own tree and, once it is gone, the settle root, `T13r` the moved line after a
lease fault that followed the write, `T13j` the unchanged line of a run that did not move, in any
letter case, `T13k` a renamed GitLab project against the `glab` stub, with a project lookup that
fails or names another address, and `T13m` the repo-id derivation on its own, each derived id
checked by the driver's validator.
Elsewhere: `A3c` to `A5e`, `G9` to `G16b`, `HP2b`, `HP13c` and `HP13d` in `test-vcs-pr-ops.sh` for
`--locate-pr --repo-id`; `GL53b` and `GL75` to `GL77` in
`tests/integration/gitlab/test-vcs-gitlab-live.sh`; `D18` in `test-autopilot-durable-skill.sh` for the Autopilot's own settle on `MERGED`,
its head-mismatch block, the `git cat-file` proof before both commit directions of §3 and before
the commit list of §6, the fallback bases of both sections (the remote-tracking base of §3 and the
recorded head of §6, each after the proof's line), the `--diff-refs` head of §6 and the two cancels
that end it; `D18b` there for a git fixture whose HEAD is the gated head, on which every listing of
the §3 failure arm names both commits made after the last push and not the pushed one; `S7m` and
`S7v` in `test-autopilot-stop-enforcer.sh`, the second for the
release-window wait; `W19` in `test-autopilot-state-machine.sh`, which counts the settle's
`ownerLiveness` call as the third; `B20` in `test-autopilot-adopt-cli.sh` for the settle's fallback
to the release window's default; `P1nps` in `test-doctor.sh`; `H14` in `test-session-hub-plugin.sh`;
the settle case of `autopilot-runs-v1.test.js` and the route needles of `PC17` and `PC18` in
`test-session-trail-verdict.sh`.

**Known gaps, accepted and named.**

- The record lives in a session-writable directory, so a planted record that names another merged
  pull request of the same repository gets its run cancelled. The worst outcome is a `CANCEL`, the
  outcome the release verb already gives any caller.
- A run whose working tree is gone is asked about from the settle root. Under a folder anchor that
  holds several repositories that root is no checkout and answers no lookup, exit 8, and the release
  verb stays the way out.
- A fault between the write and the lease release is recognized by an unlocked re-read; a record
  that changes in between can be reported either way, and a repeat reports it right.
- Commits made on the branch after the merge are not in the pull request. The Autopilot reports
  them when it settles its own run, from the forge head or, when that head is not local, from the
  base §6 names; a settle from another session leaves the tree as it is and says nothing about
  them. The remote-tracking base, the only base of the §3 failure arm and the last one of §6, also
  lists a pushed commit whose remote-tracking branch this checkout lacks, such as one pruned after
  a squash merge.
- A forge CLI that is logged out, rate-limited or offline answers exit 8 and changes nothing.
- A repository moved to another host or another port is not followed, because the authorities must
  match: its run answers exit 8 from every checkout, with the line that names the run's cancel, and
  only that cancel ends it.
- After a transfer another repository may take the old owner and name. The second lookup then asks
  that repository, whose pull request of that number, if it has one, sits at the recorded address
  and never at the first answer's, so this working tree refuses the run with the foreign line,
  which names a checkout of the recorded repository. A checkout of the repository that took the
  name answers the recorded address itself and settles the run on that repository's pull request
  of the same number, as such a checkout did before moves were followed; the worst outcome is the
  `CANCEL` the first gap names.
- The lookups run from the record's `workspaceRoot` while that directory exists, and its remote
  picks the host both lookups contact, as it picked the host of the one lookup before moves were
  followed. The record lives in a session-writable directory, so a planted record can point both
  lookups at another checkout on this machine. A GitHub host other than `github.com` and `GH_HOST`
  then gets no environment token, because the driver clears them for it, only what a `gh` login
  for that host holds; what glab sends to such a host is unmeasured.
- A GitLab instance served under a relative URL root (`https://<host>/<root>/…`) records that root
  as part of the project path, so the derived repo id names no project and the second lookup fails:
  exit 8, and a cancel ends the run.
- A moved run costs one more authenticated forge read per settle, and only when the two addresses
  differ.
- No local run reaches a real `glab`: the GitLab move is pinned against the stub in `T13k`, and the
  live tier, which only CI runs, asserts it against a real GitLab in `GL75` to `GL77`. That tier
  renames a project inside its namespace; a transfer to another namespace is not measured.
- `T9` pins the session-trail prose of the release window's default to its config getter; the
  `docs/` prose that names the same default is not pinned.
- Windows is unmeasured: `T8g` drives the drive-letter conversion against a `cygpath` stub that
  hands every other call to a real `cygpath` where one exists. The suite runs on no blocking
  Windows shard: `tests/profiles/windows-native-structure.v1.json` excludes it, because a shard
  would have to be paid for by moving another suite off, and the weekly Windows Safety structure
  shard runs it through `ciStructureTests`. `zensu-codex`, `zensu-kiro` and
  `zensu-antigravity` were not included.

**Version: `patch`** for Zensu PLM, walked against `.claude/rules/runtime-lineage.md`: no event
type, stage, run-record field, strict key set, hook, matcher, config key or attestation moves. A
settled record is a `CANCEL` with the empty payload under an id the `identifier` rule already
admits, so every installation of the lineage reads it. The verb, the skill and the two public
library verbs are new and ship with their only caller, and the refusal of `pr-merged-` ids in
`--autopilot-event` reaches no released caller, because none sends such an id. The companion's
change is `patch` as well (module and skill text), and it ships after Zensu PLM, because it names
the new PLM skill; the release-order check now enforces that order. Following a moved repository
is `patch` on the same walk: no event type, record field, strict key set, hook, matcher, config key
or attestation moves; `--locate-pr` gains an optional `--repo-id` whose absence leaves every argv
byte for byte, and the CLI adds one lookup and three lines of output.
