---
paths:
  - "hooks/lib/worktree-keep-v1.js"
  - "plugins/session-hub/hooks/lib/worktree-keep-v1.js"
  - "hooks/lib/git-environment-v1.js"
  - "plugins/session-hub/hooks/lib/git-environment-v1.js"
  - "hooks/lib/zensu-worktree-keep.sh"
  - "hooks/session-start-worktree-keep.sh"
  - "hooks/user-prompt-worktree-keep.sh"
  - "hooks/session-end-worktree-keep.sh"
  - "docs/worktree-keep.md"
  - "tests/structure/test-worktree-keep.sh"
  - "tests/structure/worktree-keep-v1.test.js"
---

# Worktree Keep (`hooks/lib/worktree-keep-v1.js` + three advisory hooks)

Claude Desktop runs one `Claude.app` process per signed-in account, and all of them share one
worktree registry (`~/Library/Application Support/Claude/git-worktrees.json`). Each process sees
only its own account's sessions and leases, so its `WorktreePool` treats a worktree that another
account's session is working in as `(was leased by none)`, re-leases it, and checks the taker's
branch out IN PLACE — the displaced session's directory changes branch under it. Measured
2026-09-20 on Claude Desktop **2.2553.1** against `.claude/worktrees/plugin-clarity-refinement-15ca39`,
with the app's own `main.log` and the directory's reflog as the
evidence; every one of the eight rebinds of that directory since 2026-09-09 crossed an account
boundary. The root cause is the app's — per-instance lease visibility plus last-writer-wins
registry writes — and nothing here changes it.

**The module has a second home.** `plugins/session-hub/hooks/lib/worktree-keep-v1.js` and
`git-environment-v1.js` beside it are byte-identical copies, vendored so the companion's
`/session-hub:session-trail release` can end a keep anchor and remove its marker without loading PLM;
`test-session-hub-plugin.sh` H4 fails on any byte that differs, so an edit to either file here
copies it into the companion in the same commit. The keep hooks themselves stay in PLM, and the
companion computes the keep key with core's domain-separated hash instead of requiring core (H7).

**Two signals, and the second is the safety net for the first.** The app skips a worktree whose
root carries a file named `.worktree-keep` (`WORKTREE_KEEP_FILENAME` in `app.asar`, read by
`hasKeepSentinel` in BOTH the acquire walk that picks a reuse donor and the idle reaper's sweep;
its status probes either exclude the file or read it as an untracked file and judge the tree not
clean, so no path turns the marker into a reason to touch the worktree). `git worktree lock` is
deliberately NOT used: `isLockedByGit` gates removal only, never the checkout, so a stale lock
would only add a second thing to clean up. The marker is an APP-INTERNAL constant, and that is
the provenance rule: `KEEP_SOURCE_BUILD` in the module names the build the constant was read
from, the unit suite cross-checks it against `docs/worktree-keep.md` — that document is the
provenance carrier, because the module carries no comment lines and therefore no header of the
`DENIAL_MARKERS_SOURCE_BUILD` kind — and a later build that renames the file silently stops
the protection with every check green — re-verify against the binary, never against memory. The
drift detector is what survives that: it compares the worktree's current branch with the branch
this session recorded, and a mismatch discloses ONCE what happened and how to continue.

**ONE lifecycle rule, in ONE function.** `reconcileKeep` holds the marker present while at least
one LIVE anchor exists in `<worktree>/.zensu/state/`, and, once none does, while `nestedHold`
finds a nested repository other than a submodule inside the worktree or cannot finish looking
(the nested-repository paragraphs below) — an anchor is this session's
`worktree-anchor-<scv1 session key>.json` (schema 1: an ABSOLUTE worktree root without control
bytes, branch, head, liveness stamp, drift, and two optional fields, `idleHours` and `endedAt`),
`live` while its stamp is inside the window its WRITER recorded in `idleHours` (the caller's
`hooks.worktreeKeepIdleHours` applies only to a record without one; default 72, range 1..8760; a
FUTURE stamp is stale, the `classifyDenialNote` rule). Judging a sibling by the SWEEPER's window
would let a session whose worktree overlay sets one hour strip every sibling idle for an hour. A
record with `endedAt` is stale at once: SessionEnd AGES its own anchor rather than deleting it,
because deleting it would throw away the only baseline a later resume can detect a takeover
against. A stale anchor loses the marker but is RETAINED until `REAP_FACTOR` times its window,
because it is the only branch baseline: reaping it at the liveness edge would let a takeover
during the idle window pass undisclosed, since the next prompt would adopt the taker's branch as
a fresh record. Only a reconcile
in the SAME worktree reaps, and it re-reads each anchor right before the unlink;
`sweepSiblings` passes `reap: false`, so no session deletes another worktree's baseline. A
reconcile that unlinked the marker LISTS AGAIN and restores it when a live or a rejected anchor
appeared in between or the second listing cannot be read — the same holds the first pass
honours, so a race never releases what a quiet pass would keep; the writer reads the marker only
after writing its anchor, so the two re-checks together close the interleaving in which a
sibling's stale snapshot stripped a live session. **A REJECTED anchor holds the marker
too**, and that is a correctness rule rather than caution: without it a live session whose
anchor THIS build cannot validate would count as "no live anchor" and a sibling sweep would
unlink its marker — which is the exact damage the feature exists to prevent, and the shape §"Runtime Lineage" calls the ordinary case, since a mid-flight
update is precisely when one installation refuses what another wrote. `listAnchors` is also
BOUNDED at `MAX_ANCHOR_FILES`: the directory is session-writable and this walk sits on the
per-prompt path, so past the bound it answers `ok: false` and the marker is left exactly as it
stands — the same fail-safe an unreadable directory takes. The over-bound answer still carries the
reapable anchors the walk examined, and a reconcile in the same worktree reaps them and lists
again, because aged SessionEnd anchors accumulate for twice their window and a directory that
could only grow past the bound would never drain. Branch names are held to a ref-shape
predicate (`branchNameOk`) at the read boundary and at render, so a planted anchor cannot carry
free text into `additionalContext` or a doctor row. A branch git accepts and this predicate does
not is read as `UNRENDERABLE_BRANCH` — **a value, not a read failure**, which is the distinction
that keeps the feature working: reporting the shape refusal as `ok: false` would make
`detectDrift` return null, so a takeover onto `fix+123` would produce no disclosure at all,
silencing the one automatic channel the feature has. The sentinel fails `branchNameOk` by construction, so it can
never collide with a real name; `branchValueOk` is what admits it into a persisted record, and
`describeBranch` renders it as a branch whose name this plugin does not render. Every git child
runs with the fifteen `GIT_*`
discovery and config-injection variables `_tc_git` lists deleted from its environment, through
`scrubGitEnvironment` from `hooks/lib/git-environment-v1.js`, which the module re-exports as
`gitEnvironment`, so an inherited `GIT_DIR` cannot make the branch read answer a foreign repository or the exclude write
land in one. The marker is created only after `git check-ignore` confirms git ignores it
(`markerIgnored` adds the exclude entry first when it does not, and refuses otherwise), because an
untracked marker is one `git add -A` away from being committed into every checkout of the
repository; `markerIgnoreState` is the read-only verdict over the same probe and over
`excludeTarget`, the pre-checks `ensureExclude` itself runs, and answers `{state, reason}` in the
exported `IGNORE_STATES` vocabulary, so the doctor tells a missing exclude entry from an ignore
rule that re-includes the marker, from an exclude file the append refuses (symlinked,
hard-linked or oversized, one the process cannot write, or an `info` entry that is not a
directory) and from a check-ignore that cannot run — one set of pre-checks, because a doctor copy
of them would promise a restore the append then refuses. The write check is `W_OK` on the
exclude file, else on the `info` directory, else on the common dir, and it is skipped when the
file already lists the marker, because nothing is appended then. On Windows, libuv's access
check treats every directory as writable and reads only a file's read-only attribute (from its
source; not run on Windows here), so there the check can refuse only a read-only exclude file;
the unit case derives its expectation from the same probe instead of skipping. It is
PUBLISHED, not written in place: a temp file in the verified state directory is written and
fsynced, then `linkSync`ed onto the marker path, which never follows or replaces an existing
target, because an in-place write that fails half-way leaves a partial file the plugin reads as
foreign forever. Where the link fails because the volume has no hard links
(`LINK_UNSUPPORTED_CODES`), the complete temp file is copied with `COPYFILE_EXCL`, which never
replaces an existing target either, and a copy that fails part way removes only a truncated copy
of the plugin's own body. `publishMarker` re-reads the marker on `EEXIST` from either path, so a
lost race is not a refusal. It is removed only when it is a regular file the plugin wrote, and
a foreign or non-plain marker is left alone and reported. `ensureExclude` puts the name into the
`info/exclude` of the common dir git reports FROM THE WORKTREE ROOT — whose `.git` file
`managedWorktree` verified — never from the base repository, where discovery past an invalid
`.git` would answer for an enclosing repository. It pre-reads with `singleLink`, appends only through a
descriptor whose `nlink` is 1 and whose dev/ino match the pre-read, creates the file exclusively
when it was absent, and never touches `.gitignore`, so `git status` stays clean in every worktree
of the repository. `sweepSiblings` reconciles every sibling under `<repo>/.claude/worktrees/` at
SessionStart, bounded to 64 directories and with one `try` per sibling, which is what bounds marker
accumulation when SessionEnd never arrives.

**Three hooks, all ADVISORY, all main-principal, all behind the permissive `hooks.worktreeKeep`.**
The SessionStart and SessionEnd halves anchor on ONE root in ONE order — the bound record's native project root first, the
payload `cwd` whenever the record yields no verified root and key: the bind fails (a fresh start
whose record is still being minted, a session Session Control never registered) or the recorded
root fails verification — and
hand node the host-native spelling the bind exports, never the MSYS one `zensu_resolve_project_dir`
renders on Git Bash; each also declines, before any helper is sourced, a payload that names no
`.claude/worktrees` component, so a session in a plain checkout pays no bind on this path — a
pre-filter that judges the raw payload TEXT while the hook itself anchors on the record, which is
a divergence stated in the gap list below rather than an equivalence. The payload reader and that
ladder live in `hooks/lib/zensu-worktree-keep.sh` and are CALLED twice rather than copied,
because the two halves write and remove the SAME anchor, so a one-sided edit orphans it under a
root the other never reads. The
module honours `WK_NOW` and `WK_MAX_DIRS` ONLY in the explicit JSON test mode (`WK_EMIT=json`);
the hook envelope is its default output and the hooks pin `WK_EMIT=claude-hook`. The module, not
each hook, owns that guard, so no caller can forget it: an inherited far-future `WK_NOW` would
make every anchor stale and let one SessionStart strip the marker from every sibling.
`sweepSiblings` additionally CLAMPS a supplied bound to `MAX_SWEEP_DIRS` rather than trusting it.
`session-start-worktree-keep.sh` writes or refreshes the anchor, puts the exclude line in,
reconciles, sweeps. A fresh start records the branch. `resume`/`compact` keep the recorded branch
and run the same `evaluateDrift` the prompt runs, with `repeat` set: a drift still in place is
stated again as SessionStart `additionalContext`, because the compacted context no longer holds
the first notice, and a NEW target is disclosed and recorded there. A drift recorded before a
paused rebase or bisect, or before a branch read that fails now, is stated again in its recorded
form (`recordedDisclosureText`, naming the pause or the failed read), because nothing in that
state can confirm or clear it and the prompt after the pause ends on the recorded target stays
silent — without the restatement the compacted context would never learn of it. A resume or compaction that
finds no usable anchor records the fault, rewrites the anchor and, only once that write landed and
only when the current branch could be read, says once that the current branch was adopted without
verification. `user-prompt-worktree-keep.sh` binds the session, refreshes the stamp at
most every ten minutes, reconciles, and on a NEW drift emits one `additionalContext` naming both
branches and the head, the possible takeover, the CONDITIONAL instruction not to switch the shared
directory back, the uncommitted-work check (`git status` and `git stash list`; commit, stash,
reset and discard nothing there), and the nested-worktree recipe from `remedyLines` —
`git worktree add .claude/worktrees/<slug> <recorded branch>` INSIDE the session's own worktree,
which the desktop write-guard admits (measured on 2.2553.1: only a sibling or temp-dir worktree is
refused as `sibling_worktree`) and the Zensu Bash gates admit as in-anchor git. The same drift is
disclosed once per context and a switch back clears it; `/clear` records a new baseline.
`branchState` is the ONE branch verdict: it builds on `judgeBranch` and answers one of the
frozen `BRANCH_STATES` with the pause, the drift and an explicit `readFailed`; `evaluateDrift`
and the doctor branch on it, the prompt backfill uses the same `backfillDue` rule, no exported
name judges a pause or a drift on its own, and `P1wk18-judge` holds the doctor to it. A detached
HEAD while `rebase-merge`, `rebase-apply` or `BISECT_LOG` exists in the worktree's git dir
(`PAUSED_MARKERS`) is not judged at all — neither disclosed nor cleared — because a paused rebase
or bisect detaches HEAD without any takeover. A baseline recorded during such a pause — a fresh
start, a re-created anchor, or the backfill of an unresolved record — takes the branch the
operation returns to (`pausedState` reads `rebase-merge/head-name`, `rebase-apply/head-name` or
`BISECT_START` and holds the name to `branchNameOk`), or stays unresolved until the operation
ends when that record cannot be read (`baselineFor`), because a detached head recorded as the
baseline would turn the operation's own end into a disclosed takeover. A missing or
root-mismatched own anchor (`anchorMatchesRoot`, the one rule the three verbs and the doctor
share), or a rejected record the next prompt can replace (unparseable, misshapen or oversized),
is rewritten with a one-time notice that the branch was adopted without verification; the
notice is given only once the write succeeded, so a symlink, a hard link or a non-file at the
anchor path, or a broken `.zensu`/`state` component, which `writeAnchor` never replaces, records
nothing and repeats no notice; the notice never renders the worktree root.
`session-end-worktree-keep.sh` ages the anchor (or removes one it cannot validate when it is a
regular file, a hard link included; `removeAnchor` leaves a symlink, a non-file or a broken
state component in place) and reconciles. With `hooks.worktreeKeep` off, SessionStart and SessionEnd run the `release` verb
instead of returning early — this session's anchor is removed and the marker reconciled and swept
with `create: false` — because an early return would strand every marker the plugin wrote. Every
fault exits 0 after a stderr note; nothing here returns a `permissionDecision` in either
direction, and no gate is relaxed.

**SessionEnd binds — decided 2026-11-28: (a), `SessionEnd` joined `ALLOWED_EVENTS`.** The event
allowlist of `hooks/lib/claude-hook-session-v1.js` came with `f13c294f` (#172, 2026-07-21) and
named the five events whose shell hooks bound through the CLI binder then. The first `SessionEnd`
hook came with #318 (2026-09-26), whose ladder binds first and reads the payload only when the
bind fails, and no rule, doc or test gave a reason to refuse the event: the omission was an
accident, and the end half's bind failed on every payload. Three options were weighed: (a) accept
`SessionEnd`, so the end half anchors on the verified recorded root like the other two halves;
(b) skip the bind in the end half and go straight to the payload reader, one `node` child fewer;
(c) take (a) and also age this session key's anchors in the other managed worktrees of the
repository.
(a) is taken because the anchor the end half must age is the one the start and prompt halves
write, under the RECORDED root. On the payload `cwd` the end half aged nothing when the `cwd`
named another directory: measured on `e4b48271` with the payload `cwd` in one linked worktree and
the recorded root in another, it aged the first and left the second live. After
`/zensu:adopt-session --reanchor`, which ages the anchor in the old worktree and writes a live
one in the new (`E5g` in `tests/structure/test-session-reanchor.sh`), a SessionEnd whose payload
`cwd` still named the old worktree therefore left the new one out of the pool until its idle
window. (b) would make the two halves anchor on different roots by design, the one-sided
divergence this shared ladder exists to prevent. (c) would also reach an anchor that a start whose
bind failed wrote on its payload `cwd` in another worktree (the residual in the gap list), but
every session end would then walk the siblings, as the SessionStart sweep does, and write into
their state directories, for an anchor that only a failed start bind leaves away from the recorded
root and that its idle window releases; ageing only the anchor under the end's own payload `cwd`
as well would need no walk, but misses that anchor whenever the `cwd` moved after the start.
Binding at session end is safe: a healthy bind
reads the record and writes nothing; a failing one takes the adoption path every hook-side bind
takes under `hooks.sessionAutoAdopt` (`.claude/rules/automatic-adoption.md`), so a session end
can re-mint a record a lineage break made adoptable, or run the lease sweep of a served record
whose root is gone, which are the writes the next bind of a resumed session would make; the
binder's output stays discarded and the hook still returns no `permissionDecision`.
`docs/session-control.md` already listed this hook among the binds that adopt. The anchor the end
half reaches is unchanged whenever the payload `cwd` lies inside the recorded worktree and inside
no `.claude/worktrees/<name>` directory nested in it. `managedWorktree` judges only the innermost
such directory that holds the path and answers none when it is no linked worktree, so with a
`cwd` inside a nested one the end half used to age this session's anchor under a nested linked
worktree, the layout the drift remedy creates, where no bound half writes one, or nothing at all
under any other nested directory, and left the recorded root's live; it now ages the
recorded root's, as for a `cwd` in a sibling. A session id the binder refuses fails the bind
at `validateSessionId`, and the payload reader then refuses it as well (`K27d`); a session with no
record takes the payload arm as before (`K19`, `K28b`). The cost is time, not children: a bound
end still starts four, the principal check, the bind, the verification and the module, but the
bind and the verification each read the record and measure the runtime digest, where the failing
bind and the payload reader measured nothing. One unloaded run each on the development Mac took
0.68 s before and 0.93 s after; nothing was timed under load. `K28` holds a bound end to one bind
and one verification and no payload reader, `K28b` an end without a record to one bind, no
verification and one payload reader, `K28c` the anchor source, the assertion that separates (a)
from (c), and `K28d` the binder itself: a `SessionEnd` payload binds, and a `Notification` payload
is still refused as an unsupported hook event. Which events the set must name is the binder's
contract, recorded in `.claude/rules/relaxable-bind-failures.md`.

**`/zensu:doctor` renders the state in `worktreeKeepRows`**, called from BOTH branches of
`stateBlock` — the populated path and the `readdirSync` ENOENT branch — because a session whose
worktree has no `.zensu/state` yet is exactly the one with no anchor. The module is required
LAZILY and guarded; a load failure costs one row, and that row is a WARN only when the project
root sits under a `.claude/worktrees` container, so a plugin root that predates this feature (most
doctor fixtures) stays green on a plain checkout; a `managedWorktree` fault under such a container
is the same WARN, never the OK "not an app-managed worktree" row. Disabling renders a switched-off
row rather than silence, the `reviewerSpawnPermissionCheck` rule — but the off branch still reads
the marker and lists the anchors, and a marker the plugin wrote is a WARN naming the file and what
still holds it — live session anchors; anchor files this build cannot validate, which the row says
to remove only after confirming no session on another plugin version is live there, because such a
file is usually a live anchor another installation wrote during an update; or an unreadable anchor
directory, which the row says drains when it is past its bound and holds expired anchors, since the
release pass reaps what it read; or a nested repository or an unfinished scan for one, a variant of
its own in place of the release promise, while the live and unvalidated-anchor variants end their
promise with `once nothing else holds it` when a nested hold applies — because the release pass
removes it only once nothing does. Whenever the marker is the plugin's own, in either flag state,
the renderer reads `nestedHold` once and renders an OK row naming the first nested repository in
name order as a FORECAST (it keeps the marker once no session anchor holds it), or a WARN row
when the scan did not finish. The forecast is OK on purpose: in the multi-repo layout it holds for
a whole session, and a WARN there would withhold the green summary from every such session for a
state the user has nothing to fix in yet. A module that predates the export renders no nested
row. The doctor's scan carries no deadline, only the entry bound, so a report on a huge tree with
no nested repository pays one full walk (up to about 2.4 s cold on the largest tree measured). A drift row, a
MISSING-marker row and a stale own-anchor row are WARN and withhold the green summary for as long
as they hold, deliberately: a taken or unprotected directory is real state the user must act on.
The MISSING row promises a restore only for an `IGNORED` or `NOT_YET_EXCLUDED` verdict and only
while the anchor listing can be read, because `reconcileKeep` publishes nothing otherwise. It
names the refusal when `markerIgnoreState` answers that git does not ignore the marker although
`info/exclude` lists it or that the exclude file refuses the entry, and every other verdict —
`UNKNOWN`, or one a later module adds — renders the git-could-not-say refusal, so the promise is
never the ladder's fall-through. The
no-anchor row promises no marker restore for the same reason. The own-anchor row for a REJECTED
anchor names the remedy `anchorRemedy` reads from `anchorTargetCheck`, the pre-check
`writeAnchor` itself applies, never from the rejection's reason string: the next prompt replaces
an unparseable, misshapen or oversized record; a symlink, a hard link or a non-file must be
removed by hand first; a symlinked `.zensu` or `state` component must be fixed by hand, and that
row promises no rewrite. The row promises a replacement only for `REPLACED`, and any value it does
not name renders a row without a promise (`P1wk47`). The unit suite holds each remedy to what
`writeAnchor` does. An own anchor whose recorded root is not this worktree's renders a WARN row
that the next prompt replaces it, in place of every branch row, and never prints the recorded
root (`P1wk46`). A component that is NOT A DIRECTORY does not reach that
row on macOS: `stateBlock`'s own `readdirSync` fails first with `ENOTDIR` (measured for a
`.zensu` file and for a `state` file) and renders the state-directory WARN row instead; the
errno on Windows was not measured. The listing row leaves this session's own anchor to that row (each rejected
entry carries its session key) and words every other entry as an anchor file this build cannot
validate, usually another installation's live anchor, to be removed only after confirming no such
session is live there. The no-branch row runs after the
branch judge, beside the stale and MISSING rows rather than instead of them, and names a paused
operation when one holds a detached HEAD, because a baseline recorded during a pause whose target
cannot be read is the second way to an unresolved record. Outside a pause it splits on the
current read: while the branch read still fails, it says a takeover could not be ruled out and
that the next prompt records the branch once git can answer, because the backfill needs a
readable branch. A paused rebase or
bisect is an OK row, and the drift check is skipped under it through the same `branchState` the
module uses — unless a drift was recorded before the pause or before the branch read began
failing, which keeps a WARN row naming the recorded move and the pause or the failed read. That
clause comes from the module's `recordedMoveSentence`, the sentence `recordedDisclosureText` also
uses, and both read the cause from the verdict's `paused` and `readFailed` fields, so the
restated disclosure and the row agree on when they fire as well as on the wording. The recorded-baseline OK row names
the baseline through `branchNoun`, so a detached baseline reads "recorded detached HEAD", never
"recorded a detached HEAD". The catch rows print the fault CODE — or the error name
when the error carries none, such as a module that fails to parse — through `worktreeFaultText`,
folded, never the raw message, whose path a co-tenant can name. The drift sentence and the remedy are rendered by the module's own
`driftSentence`, `describeBranch` and `remedyLines`, so the DISCLOSURE and this row cannot
disagree about the recipe — scope that to those two, because a THIRD renderer of the same advice
exists and deliberately differs: `TAKE_YOUR_OWN` / `continuationSlug` in
`plugins/session-hub/skills/session-trail/scripts/trail.mjs` (§"Takeover Destination") strips a `claude/` prefix and
always passes `-b …-cont`, where `branchSlug` here strips nothing and offers `-b` only as the
checked-out-elsewhere fallback, so the two name DIFFERENT directories for one continuation. Each
is graded by its own suite alone; a reader who follows the doctor row and then runs
`/session-hub:session-trail` gets two answers. Extracting one owner is the durable fix and is NOT taken
here. The idle window comes from the module's `idleMsFromHours` over
`ZDOC_WORKTREE_KEEP_IDLE_HOURS`, so the renderer holds no copy of the getter's bounds, and the
marker-state, verdict, ignore, remedy and branch-state WORDS and the marker's own name come from
the module's exported `MARKER_STATES` / `VERDICTS` / `IGNORE_STATES` / `ANCHOR_REMEDIES` /
`BRANCH_STATES` / `KEEP_FILENAME` rather than bare literals
(`P1wk18`) — a crossing between two files, which is the kind this repository records as
expensive to get wrong, and a renamed ignore word would silently turn a refusal back into a
restore promise. **Every path in the family is folded** through `foldPath`
before it is rendered: the doctor skill tells the model to relay these rows, so a directory name
carrying a spaced colon would otherwise forge a `label : value` pair inside a line the user reads
as the report's own verdict. And **every module call sits inside ONE try**: `lstatOrNull`
re-throws any errno but `ENOENT`, and the report is accumulated and written once, so one
`ENOTDIR` from a concurrently-swapped state directory would discard the WHOLE report. `anchors.ok`
is consulted before any count is rendered, because `listAnchors` answers its failure with EMPTY
lists and a green row claiming zero live anchors over a directory it never read is the inversion
the sibling doctor rows exist to prevent.

**A fourth caller ends anchors, and it is not a hook: `release` in
`plugins/session-hub/skills/session-trail/scripts/trail.mjs`, through the companion's copy of this module.** It calls `retireAnchors` on behalf of a session whose
work moved away and which never aged its own anchor. Measured on 2026-09-29, that is the case
behind two archived worktrees Claude Desktop left on disk with `[WorktreePool] <name> has
.worktree-keep; leaving on disk`; the anchors still read `endedAt: null` days later.
`retireAnchors` is the only export whose PURPOSE is to end another session's live anchor —
`writeAnchor` and `removeAnchor` accept any session key, and `reconcileKeep` reaps other sessions'
expired anchors in its own worktree, so do not read "only" as "only writer". Its bounds are its
whole contract: an app-managed worktree only, the named targets only, each an anchor that is live,
whose recorded root is this worktree and whose `lastSeenAt` is still the stamp the caller
measured (a target without one is refused as `expected-stamp-missing`, a refreshed one as
`changed-since-listing`), `endedAt` set and the record kept as the baseline, and the marker
reconciled with `create: false` and `reap: false`. Everything that decides WHETHER to call it
lives in `cmdRelease`, not in the module: the registry-completeness, caller and live-session
checks, the --force gate for a BUSY or an unmeasured source, the owner attribution of each live
anchor, the root-mismatch and nested-repository refusals, and the post-apply re-listing that
reports `released` only when no live anchor and no marker are left. `nestedRepositories` is the
module's scan for that refusal and for the hold below. It walks in name order, never follows a
symlink, recognizes a bare repository by `HEAD`, `objects` and `refs`, stops at each nested root
except a real submodule, which it walks into, exempts nothing itself (the caller exempts
`NESTED_KINDS.SUBMODULE`), stops at the first blocking root when asked (`firstBlocking`), and
answers `ok: false` past `MAX_NESTED_SCAN_ENTRIES`, past a `deadline` on the `performance.now()`
clock, or on an unreadable directory, so a partial walk never reads as a clean tree. `SUBMODULE` means a gitfile whose target lies in the worktree's own `modules`
directory and carries no `commondir` file; every linked worktree's admin directory carries one, so
a worktree of a submodule's repository is a `WORKTREE` and blocks. The refusal exists because the app's archive cleanup, read in the
2.19675.0 bundle and not run, protects only the worktrees the app created, so a gitignored nested
worktree of another repository goes with the outer one. `trail.mjs` requires the module LAZILY
through `worktreeKeepModules`, which checks every export it uses by name and type: a rename here
makes `release` fail with its "could not be loaded" message and leaves every other session-trail
verb working. The `WR*` family in `tests/structure/test-session-trail-verdict.sh` drives the verb
end to end against a real base repository, two linked worktrees and a nested worktree of a second
repository; the module half has its own unit cases.

**Nested repositories hold the marker — decided 2026-10-02: (a), with a doctor row as its
disclosure.** Three options were weighed for
the gap that only `release` refused over a nested repository while SessionEnd, the idle window
and the flag-off release pass dropped the marker regardless: (a) `reconcileKeep` holds the
marker while a nested repository other than a submodule remains; (b) a `/zensu:doctor` WARN row
naming the nested repositories of a worktree whose marker would drop; (c) an
`additionalContext` notice at SessionEnd or SessionStart. The reason for (a): the loss is
IRREVERSIBLE and SILENT — an archive after the drop deletes the nested repository's uncommitted
work and, for one with its own `.git` directory, its unpushed commits — while the cost of a hold
is a directory left on disk, which is visible and recoverable. (b) alone reports a deletion the
user must prevent by hand, and only to a user who runs the doctor in that worktree before
archiving. (c) has no channel: SessionEnd ends the session and `hookEnvelope` emits
`additionalContext` only for `prompt` and `session-start`, and a SessionStart notice would reach
a new session's model about another worktree. The premise was re-read in the installed
2.19675.0 bundle, not run: the cleanup's status call is
`git status --porcelain --untracked-files=all` with `:(exclude).worktree-keep` and no
`--ignored`.

**The hold's tree walk stays off the per-prompt path, and its cost is measured.** The walk sits
only in the branch that would UNLINK the marker, after the live-anchor
return, and a prompt writes its own anchor before it reconciles, so the prompt path reaches the
walk only when the session's own anchor cannot be written. The unit case `an unfinished nested
scan keeps the marker, and a live anchor decides before any scan runs` holds that order.
MEASURED 2026-10-02 on the development Mac (load 7 to 17 on 16 cores) with the module's own
`nestedRepositories`: a stratified sample of 107 app-managed worktrees across 20 repositories
walked whole in a median 4 ms, p90 135 ms, at most 278 ms warm and about 1 s on the first, cold
run (115k entries at most); a census of all 823 worktrees found 58 carrying the plugin's marker,
19 of them with no live anchor, and 8 with a nested repository inside, one of those with no
live anchor, so its marker would have dropped at the next sweep; the largest walk was 323k
entries, 2.2 to 2.4 s cold and 0.4 s warm. A held worktree is scanned again at every later
sweep, so the scan walks in name order and stops at the first blocking repository: the
dot-directory layouts (`.worktrees/<repo>/<branch>`, `.claude/worktrees/<slug>`) were found
after 37 to 132 entries in under 1 ms, 60k-entry trees included, whose full walk takes 0.5 to
0.7 s; SwiftPM checkouts under a DerivedData directory inside the worktree took 13k to 20k
entries, about 40 to 50 ms. A worktree on its way to release pays one full walk, once.

**`nestedHold` is the ONE verdict.** It returns `null`, `{ reason: NESTED_HOLDS.REPOSITORY,
nested }` (the first blocking repository in name order) or `{ reason:
NESTED_HOLDS.SCAN_INCOMPLETE, scan }`; `reconcileKeep` spreads it into its `kept` answer and the
doctor renders from it, and `P1wk18-judge` requires the renderer to call it and forbids it
`nestedRepositories`, so the submodule exemption has one owner on that path. `cmdRelease` keeps
its own `n.kind !== NESTED_KINDS.SUBMODULE` filter over a FULL scan, because its refusal lists
every nested repository; both read the same `NESTED_KINDS`, and `release` therefore refuses
exactly where the hold would keep the marker anyway.

**Bounds.** An unfinished scan HOLDS — past `MAX_NESTED_SCAN_ENTRIES`, at an unreadable
directory, or past the hook deadline — the fail-safe direction, because a hold can be undone
and a deletion cannot. `NESTED_SCAN_DEADLINE_MS` (3000) is read on the `performance.now()`
clock of the hook's `node` process, which starts at process start, because `zensu_run_bounded`
kills that process at 5 s; `inputFromEnv` sets it for every verb, and the sweep shares the one
deadline across its siblings. Library callers — `retireAnchors`, `cmdRelease`, the doctor —
pass none and are bounded by entries alone. `WK_SCAN_DEADLINE_MS` overrides it only in the
JSON test mode, the `WK_NOW` rule, and a blank value falls back.

**The taker's own worktree, and why it needs no special case.** The move route of
`/session-hub:session-trail` (§"Takeover Destination") runs `git worktree move` with `<path>` inside
the taker's anchor, which nests the old worktree in the taker's. Without the hold, the taker's
SessionEnd would drop its marker and the next archive of the TAKING session would delete the moved
tree with it. The moved tree is a nested worktree of the same repository, so the hold covers it;
the unit case `a whole-tree worktree move into the taker keeps the taker's marker at SessionEnd
until the moved tree leaves` performs exactly that move.

**Process budget, measured 2026-11-28.** Under a fan-out burst a `node` start costs 1.6 to 2.9 s
and a `git` start 0.25 to 0.4 s (a load average of 90 to 120 on 16 cores,
`.claude/rules/session-delivery-route.md` §"The reminder's time budget"), and the host cancelled
these hooks at their 10 s registrations: in the attachments of the 1,942 transcripts last written
on 2026-11-20, records from 2026-09-28 on, the prompt half 119 times, recording 10.1 to 17.4 s,
and the SessionStart half 43 times against 452 recorded successes, whose p50 was 0.8 to 1.4 s and
p99 6.2 to 9.6 s per source. The SessionEnd half leaves no transcript record. Counted with a
classifying `node` shim on macOS bash 3.2, `ZENSU_CONFIG` unset and no config file naming a key
the hooks read, before the cut:

| Run | `node` children | Root verifications | `git` children |
|---|---|---|---|
| prompt, steady or drift | 5: principal check, bind, verification, idle-hours getter, module | 1 | 2 (`rev-parse --verify HEAD`, `symbolic-ref`) |
| SessionStart, bound | 6: the same plus a separate `source` read | 1 | 3, or 4 on the first start (`rev-parse --git-common-dir`, `check-ignore`) |
| SessionStart, record not minted yet | 8: principal check, bind, three field reads, `session-key`, getter, module | 0 | 3 to 4 |
| SessionEnd | 7: principal check, bind, two field reads, `session-key`, getter, module | 0 | 0 |

`zensu_hook_enabled worktreeKeep` started no `node` already, through its shell pre-check. Three
cuts bring every run whose root verifies, or whose session record does not exist yet, to at most
four `node` children and change no answer for a session id the binder accepts; the payload
reader's refusals below are the one narrowing: `_zensu_config_bounded_int`
takes the same pre-check, so the idle-hours getter answers 72 in shell while no file names
`worktreeKeepIdleHours` (`.claude/rules/hook-process-budget.md` §"Config pre-check"); the
SessionStart half reads `source` as the optional field of its own principal check,
`zensu_hook_principal "$INPUT" SessionStart source`, where an absent or empty `source` arrives as
the bare principal, because the command substitution strips the trailing newline, and still runs
as the fresh start the module makes of it (`K27c`); and the payload arm of
`zensu_worktree_keep_anchor` runs `zensu_worktree_keep_payload_anchor`, one child that reads the
payload `cwd` and derives the session key through the core's own `sessionKey`, where two field
reads and a `session-key` child ran, and keeps the old ladder's rule that a key derived beside a
bound one must equal it (`K27f`, which stubs the bind and the verification, because the binder
derives its key from the same `session_id`). It refuses a `cwd` that carries a line break or a
NUL, and every `session_id` the binder's own `validateSessionId` refuses, a derived `scv1_` or
`sha256:` identifier among them, so a payload cannot name another session's anchor (`K27d`,
`K27e`). A refused key leaves the answer without its line break, because the command
substitution strips the trailing one, and the ladder refuses such an answer, so the `cwd` never
stands in for the key. A bound run whose root fails verification takes this payload arm too,
five children. The prompt half verifies the root once, so
`zensu_memoize_project_dir` would save nothing, and it already takes the bound key and reads no
payload field. `K26`, `K26b`, `K27`, `K27b`, `K27c`, `K28` and `K28b` in
`tests/structure/test-worktree-keep.sh` hold each run to at most four `node` children by class:
one verification on a bound run, one module child, and no config read, separate field read or
`session-key` child. The new file run against the tree before the cut fails all seven, `K2`,
`K29` and `K30`. `K27d` and `K27e` hold each refusal to three children, the payload reader among
them, and no module child. The suite's shim classifies by literals the code holds, and rewording
one of the five whose children run turns those checks red: `classifyPreToolPayload` of the
principal check, `sessionKey(j.session_id)` of the payload reader, the binder's file name, the
verification's `core.readContext({ recordsDir, sessionId: key })` and the module's file name. The
payload reader's arm comes before the binder's, because the reader requires the binder's module
for `validateSessionId`. Four more arms name children that must not run: the core's
`session-key` argv, `j[process.env.FIELD]` of the reader the cut replaced, `Number.isInteger(n)`
of the bounded getter and the `j.hooks&&j.hooks[process.argv[1]]===false` read of
`zensu_hook_enabled`. Rewording one of those four leaves every check green while no such child
runs, and a child that runs anyway still fails them as `other`, which they hold at zero. The
`git` children are counted here and not pinned,
because a native `node` on Windows starts `git.exe` past any shim.

**No deadline supervisor; the registrations moved from 10 s to 20 s.** At the measured burst
rates four `node` children cost 6.4 to 11.6 s; the prompt half's two `git` children bring a
prompt to 6.9 to 12.4 s and the SessionStart half's three or four bring a start to 7.2 to 13.2 s,
so 10 s falls inside both ranges, and the three registrations moved to `"timeout": 20` (`K2`). A
set `ZENSU_CONFIG`, or a config file the pre-check cannot clear for either key, sends both reads
to `node`, six children:
up to 18.2 s on a prompt, 19.0 s on a start and 17.4 s on a session end. A bound start or session
end whose root also fails verification adds the payload reader, seven children: up to 21.9 s on a
start and 20.3 s on a session end, both past the registration, and a session end the host cancels
ages nothing (the digest-walk gap below). Supervision by
`hooks/lib/zensu-prompt-deadline.sh` was weighed and not taken: these hooks emit a rare notice and
have nothing to fall back to, so a deadline kill would print what a host cancel prints, nothing,
while the supervisor adds a bash worker plus `mktemp`, `sleep`, `cat` and `rm` to every run. 20 s
is the reminder's own deadline and stays below the reminder's 30 s and the review hand-back
hook's 180 s on `UserPromptSubmit`. On `SessionStart` six registrations carry no `timeout` and run
under the host's default, 600 s outside `UserPromptSubmit` as measured on Claude Code 2.1.308
(`.claude/rules/background-review-completion.md` §"Measured"). On `SessionEnd` this hook is the
only registration, so a session end can now wait up to 20 s for it. The figures per start are the
reminder's measurement on the same machine, not a timing of these hooks under load. The same
measurement records the cancel: TERM to the hook's process group and every descendant, KILL
1.5 s later, and the hook's stdout discarded. `zensu_run_bounded` keeps the module child a
descendant, so by that measurement the cancel reaches it; it was not observed on these hooks.
A cancel that lands after the module wrote a drift into
the anchor loses that drift's notice: the anchor records it as disclosed and no prompt received
it.

**Coupled sites that move together:** `KEEP_FILENAME` / `KEEP_SOURCE_BUILD` / `ANCHOR_PREFIX` /
`ANCHOR_NAME_RE` / `DEFAULT_IDLE_HOURS` / `MAX_IDLE_HOURS` / `MAX_SWEEP_DIRS` /
`REFRESH_INTERVAL_MS` / `MAX_ANCHOR_FILES` / `UNRENDERABLE_BRANCH` / `branchValueOk` /
`MARKER_STATES` / `VERDICTS` / `IGNORE_STATES` / `ANCHOR_REMEDIES` / `BRANCH_STATES` / `ACTIONS` /
`EXCLUDE_COMMENT` and the three verbs in the module; `MAX_NESTED_SCAN_ENTRIES` / `NESTED_KINDS`
with `nestedRepositories` and `retireAnchors`, whose consumer outside the module is
`worktreeKeepModules` / `cmdRelease` in `plugins/session-hub/skills/session-trail/scripts/trail.mjs`;
`NESTED_HOLDS` / `NESTED_SCAN_DEADLINE_MS` with `nestedHold`, the verdict `reconcileKeep` holds
on and the doctor's `nestedHoldVerdict` / `nestedHoldRow` render, and the `WK_SCAN_DEADLINE_MS`
test-mode override in `inputFromEnv`; `anchorTargetCheck` and `anchorRemedy` (the
pre-check `writeAnchor` applies, and the remedy the doctor names from it);
`PAUSED_MARKERS`, `pausedState` / `baselineFor` (git's paused-operation file
formats, `head-name` holding `refs/heads/<branch>` and `BISECT_START` holding a short branch name
or a commit id, measured on git 2.51.0), `branchState` over `judgeBranch` and `backfillDue`,
`anchorMatchesRoot`, `branchNoun` and `recordedMoveSentence` (shared with the doctor),
`markerIgnoreState` and `excludeTarget` (the verdict shared with the doctor, over the pre-checks
shared with `ensureExclude`), `LINK_UNSUPPORTED_CODES`, and the `release` member
of `VERBS`, which both lifecycle hooks select when the flag is off;
`hooks/lib/zensu-worktree-keep.sh`, the ONE payload reader and root/session-key ladder both
lifecycle hooks call (pinned by `K21`/`K21a`), whose `zensu_worktree_keep_payload_anchor` derives
the key through `sessionKey` in `session-control-core-v1.js`; `ALLOWED_EVENTS` in
`hooks/lib/claude-hook-session-v1.js`, which must name `SessionEnd` for that ladder's bind to
succeed at a session end (`K28`, `K28c`, `K28d`), and its hand copy `BINDER_EVENTS` in
`hooks/lib/hook-dispatch-v1.js`, both held by `tests/structure/test-session-control-claude.sh`;
the optional payload field of
`zensu_hook_principal` in `hooks/lib/zensu-agent-context.sh`, through which the SessionStart half
reads `source`; the three hooks and
their three registrations in `hooks/hooks.json` (SessionStart, UserPromptSubmit, and a NEW
`SessionEnd` array, the first event of that kind this plugin registers), each with `"timeout": 20`
(`K2`, the process-budget paragraph above); the count of `"timeout": 10` entries those moves
changed, which `Z80` and `Z87` in `tests/structure/test-zen-mode.sh` derive from the manifest and
require as `<count> sibling entries` in `hooks/user-prompt-zen-mode.sh` and the zen-mode row of
`docs/configuration.md`; the worktree-keep row of the table in `.claude/rules/prompt-origin.md`
§"Process budget";
`zensu_worktree_keep_idle_hours` in `hooks/lib/zensu-config.sh`, a one-line
`_zensu_config_bounded_int` call whose four operands must stay positional literals because `C58`
in `tests/structure/test-impl-stop-counter.sh` reads every getter's operands, and `K30` here reads
the default operand of every such getter;
`STATE_SEGMENTS` in the module, a twin of the owner-exported `WORKFLOW_STATE_SEGMENTS` in
`session-control-core-v1.js` (pinned equal by the unit suite), and `SESSION_KEY_RE` /
`ANCHOR_NAME_RE`, two further members of the grep-governed `scv1_` family §"Foreign-Chain Row"
describes; `GIT_ENV_SCRUB` and `scrubGitEnvironment`, owned by `hooks/lib/git-environment-v1.js`
and re-exported by the module (the second as `gitEnvironment`), against `_tc_git`'s unset list in `hooks/lib/zensu-log.sh` (pinned by
the same suite, which also pins that the re-exports are the library's own), plus the
`$SBOX/plug` tree of `tests/structure/test-doctor.sh`, which stages the library beside the
module; the secure-open inventory entry in
`tests/structure/test-windows-portability-guards.sh`, which classifies the module's one hardened
reader, its two exclusive temp creates (the anchor's, renamed, and the marker's, linked or, where
hard links are unsupported, copied with `COPYFILE_EXCL`), and its descriptor-landed append with
the exclusive-create, `nlink` and dev/ino checks; the
`ZDOC_WORKTREE_KEEP` / `ZDOC_WORKTREE_KEEP_IDLE_HOURS` exports in `hooks/lib/zensu-doctor.sh`
(pinned by `P1wk13`); the
`worktreeKeep` and `worktreeKeepIdleHours` entries in `config.example.json`; the `worktree:`
bullets and the `Session state` bullet of §"What it checks" in `skills/doctor/SKILL.md`; the hook count in
`docs/configuration.md` (header, prose and its `#hooks-N` anchor), pinned by
`test-readme-hook-count-sync.sh`; the three
hook rows and two config rows in `docs/configuration.md`, the README docs-index row, and
`docs/worktree-keep.md`; the manifest entry in `tests/profiles/promptfoo-local-only.v1.json` with
the unit file's entry in `tests/profiles/unit-files.v1.json`. `tests/structure/worktree-keep-v1.test.js`
pins the module (driven by `K3` in `tests/structure/test-worktree-keep.sh`, which grades each run
against that entry — its exact registered count is raised in the same commit as any case added,
and its skip ceiling of none fails K3 with the skipped titles instead of reading as a deleted
case — and which also drives the
three hooks end to end against a temp base repo plus a linked worktree), the `P1wk*` family in
`tests/structure/test-doctor.sh` pins the row shapes including the lazy-require degradation,
`P1wk13` pins the wrapper's two exports, `P1wk19` EXTRACTS the wrapper's on/off arm and evaluates
it against a stubbed predicate (presence greps cannot tell the arms apart, and driving the
whole wrapper cannot do it — it re-resolves its root from the bound record and ignores a fixture
`CLAUDE_PROJECT_DIR`), and `P1wk14` DERIVES every `worktree:` phrase the renderer emits and holds
the doctor skill's bullets against it. That derivation reads the source with a JavaScript string
reader rather than a character-class grep, because a character class stops at an escaped
apostrophe and truncates a row to a prefix another row's bullet already satisfies. It derives ONE
phrase per lead literal, so rows that share a lead (the stale, root-mismatch and no-branch
own-anchor rows and the no-branch variants; the four remedy variants of the rejected own-anchor
row, the fourth being the one without a promise; the two drift
rows; the two marker-present rows; the MISSING variants; the flag-off holds; the draining and the
non-draining unreadable listing) keep their distinguishing phrases pinned in both the
renderer and the skill by `P1wk14-shared`, and a new row that shares a lead adds its phrase
there. Name the pins
as a FAMILY (`P1wk*`), never as a range: a range endpoint is a hand-maintained numeral. Every row
has an executed case. The branch-unreadable row and the MISSING row's unknown variant are driven
by a worktree whose `.git` file names a missing directory, where `check-ignore`, `symbolic-ref`
and `rev-parse` exit 128 (measured on git 2.51.0); the same broken gitfile drives the recorded
drift while the branch is unreadable and, with a session started over it, the still-failing
no-branch row. An ignore verdict the ladder does not name is driven by a module wrapper that
overrides `markerIgnoreState` (`P1wk45`), a remedy it does not name by one that overrides
`anchorRemedy` (`P1wk47`), and the read-only exclude by a `0444` file, skipped
when the principal can write it anyway. The catch rows are driven by a missing module
(`P1wk7`), a module that fails to parse (`P1wk38`) and stub modules (`P1wk24`, `P1wk25`,
`P1wk37`). `P1wk18-judge` requires the renderer to call `branchState`, `anchorMatchesRoot`,
`recordedMoveSentence`, `branchNoun`, `anchorRemedy` and `nestedHold`, forbids it `judgeBranch`,
`unresolvedRecord`, `pausedState`, `detectDrift` and `nestedRepositories`, and holds it to
handing `remedyLines` only the recorded branch. The nested-hold rows are driven by a nested
`git init` inside the fixture worktree with the flag on and off and beside a live anchor, and
the unfinished-scan rows by a mode-000 directory, skipped when the principal reads it anyway.

**Version: `patch`.** Walked against §"Runtime Lineage" entry by entry: no context-record or
workflow-state schema field — the anchor is a new session-keyed state file, the same class as the
reviewer denial note; no strict key set; three hooks ADDED and none removed, renamed or
re-matched, every one of them the ADVISORY shape the hook-inventory exemption names (their only
model-facing output is `additionalContext`, and they return no `permissionDecision`); two config
keys read through the PERMISSIVE `zensu_hook_enabled` / `_zensu_config_bounded_int` readers; no
attestation change. The `release` additions keep that verdict: two functions and two constants
exported, no anchor field added (`endedAt` was already optional), and no hook added or re-matched.
So does the nested-repository hold: one function and two constants exported, no anchor or marker
field, no config key, no hook added or re-matched, and still no `permissionDecision`; it keeps a
marker longer, which no runtime reads as a contract, and the older build that drops it is a named
gap below rather than a lineage break. The process-budget cut is `patch` on the same walk: the
three registrations gain a longer `timeout`, which is not a hook added, removed or renamed and
not a matcher change; the bounded getters answer what they answered, only without `node` while the
shell pre-check rules their key out; no schema field, strict key set, config key or attestation
moves; and the hooks still emit only `additionalContext`. The payload reader's refusal of every
`session_id` the binder refuses narrows what an in-tree shell function accepts, and moves no
record, key set or hook, so it is `patch` on the same walk. So is the `SessionEnd` member of
`ALLOWED_EVENTS`. The set judges the VALUE of one payload field and lets a payload without that
field through, so it is no strict key set in the §"Runtime Lineage" sense, a validator that
rejects an unknown or missing key; it judges a host payload that no runtime persists for another
to read, so no installation of the lineage meets a state it cannot read; no hook is added,
removed, renamed or re-matched; the end half still emits nothing and returns no
`permissionDecision`; and no schema field, config key or attestation moves. The adoption a
session end can now perform is the one every hook-side bind performs under the same key.

**Known gaps, accepted and named:**

- **`.worktree-keep` is the app's constant, not a contract.** A later desktop build that renames
  it stops the protection silently; the drift detector is the net, and the source build in
  `KEEP_SOURCE_BUILD` is the thing to re-verify against the bundle after every desktop update.
- **`SessionEnd` delivery by the desktop app is UNVERIFIED.** A session that dies without it keeps
  its worktree out of the pool until its anchor ages past the idle window, and only a later
  SessionStart in the SAME base repository sweeps it. Say "unverified", never "handled". Two
  sessions archived after a takeover on 2026-09-29 kept live anchors for days, so an archive
  inside the window leaves the worktree on disk; `release` lifts it early, from the continuing
  session, and only when that session runs it.
- **A held worktree stays on disk whatever its nested repository holds.** The scan cannot tell a
  nested worktree whose work is committed and pushed, or a dependency checkout a build recreates
  (SwiftPM's `SourcePackages` in a DerivedData directory inside the worktree, a test fixture
  repository), from one holding uncommitted work or unpushed commits, so it keeps the marker for
  all of them, and such a directory stays until its nested repositories are removed by hand.
  Judging each nested repository's own `git status` and unpushed commits is the precise rule and
  is NOT taken: it runs `git` inside arbitrary nested repositories from a sweep of SIBLING
  worktrees, where `core.fsmonitor` and its kin execute that repository's configuration, and it
  costs several `git` spawns per nested repository at every sweep that re-checks a held one.
- **A build without the hold still drops the marker.** Under the lineage rule several builds can
  serve sessions of one repository at once; while any of them predates the hold, its
  SessionEnd and its sibling sweep remove a marker over a nested repository regardless.
- **The sweep shares one deadline in name order.** A sibling whose scan cannot finish inside
  `NESTED_SCAN_DEADLINE_MS` keeps its marker, and so does every sibling after it until a later
  SessionStart has time left; a sibling whose full walk alone exceeds the budget therefore holds
  until an invocation reaches it early enough. Nothing rotates the order.
- **The scan is a decision, not a lock.** A nested repository created between the scan and the
  unlink is not seen. The listing of anchors that follows the unlink restores the marker only
  when a live anchor appeared in that window, which is what a session working there writes.
- **The prompt path can scan in one degenerate state.** When the session's own anchor cannot be
  written (a symlinked `.zensu`/`state` component, a read-only volume) and no other live anchor
  exists, the prompt reaches the unlink branch and scans; a held worktree then pays the early
  stop on every such prompt, and one without a nested repository pays one full walk before its
  marker drops.
- **`release` attributes an anchor only to a session in the config root it reads.** An anchor of
  any other session reads as unattributed and blocks the release until its idle window passes.
- **The marker and the anchor are files in a session-writable directory.** They separate a
  worktree a live session holds from one nobody holds; they authenticate nothing, and a session
  can hold any worktree in its repository by writing a marker there by hand. The anchor's branch
  fields are the one channel a co-tenant could write INTO this session's context, and they are
  bounded by shape rather than by trust: `branchNameOk` refuses anything outside a git ref
  charset, so a planted record is rejected as a whole and the next prompt rewrites it.
- **An armed review chain still measures the taken directory.** The remedy moves the session's
  WORK into a nested worktree, but every record-root-anchored verb — the completion gate's change
  set, the edit-landing audit, the implementing-turn probe, the run log — keeps reading the outer
  directory, which now holds the taker's checkout. The remedy text and `docs/worktree-keep.md`
  say so. The Session Control re-anchor verb (`/zensu:adopt-session --reanchor`,
  `.claude/rules/session-reanchor.md`) does NOT fix this case while the chain is armed: it refuses
  `workflow-in-progress` until the chain reaches its terminus, because that evidence is bound to
  the old root. After that it can move the anchor into the nested worktree, and a new chain can
  start in the same session: `/zensu:build` and the skills it hands off to read the anchor from
  `zensu-log.sh --project-root` and run their commands there, and `--evidence-run` follows it.
- **The feature engages only for a session that STARTED inside `.claude/worktrees/<name>`.** The
  record root and the SessionStart `cwd` are what the three verbs key on, so a session that starts
  in the origin checkout and creates its worktree by hand with `git worktree add`
  is never anchored, marked or drift-checked; whether the pool would touch such a hand-created
  worktree at all is unverified.
- **The per-prompt cost is counted, not timed under load.** Past the payload pre-filter every
  prompt of a managed-worktree session pays four `node` children and two `git` children (the
  process-budget paragraph above). Its burst cost is derived from the reminder's per-start
  figures, not from a timing of this hook in a burst, and a config state the shell pre-check
  cannot clear (`docs/configuration.md` §"Config Resolution Order") adds the `node` child of each
  read it cannot rule out.
- **An unbound SessionEnd anchors on the payload `cwd`.** When the end half's bind fails — a
  session Session Control never registered, or a bind failure no adoption repairs — or its
  recorded root fails verification, it falls back to the payload `cwd` and the key derived from
  its `session_id`, as the start half does. A `cwd` inside the worktree reaches the same anchor
  unless it lies inside a `.claude/worktrees/<name>` directory nested in it, because
  `managedWorktree` judges only the innermost such directory that holds the path and answers none
  when it is no linked worktree; a `cwd` in a nested linked worktree ages this session's anchor
  there, one in any other nested such directory or outside every managed worktree ages nothing,
  and in both cases the session's live anchor holds the marker until its idle window. A bound end
  anchors on the recorded root and covers both (the SessionEnd decision above).
- **A bound SessionEnd leaves an anchor a failed start bind wrote elsewhere.** A start whose bind
  fails anchors on its payload `cwd`; when that `cwd` lies in another managed worktree than the
  root the end half binds to, the end ages the recorded root's anchor only. One way there:
  `/zensu:adopt-session --restore-root` re-created a recycled recorded root as an empty directory,
  which is no managed worktree, so the bound end reaches none and ages nothing, and the anchor the
  start wrote under its payload `cwd` holds that worktree's marker until its idle window. `K28c`
  pins this side of the choice; option (c) of the SessionEnd decision is the fix not taken.
- **A session end pays two runtime-digest walks.** The bound end half's bind and its root
  verification each measure the runtime digest, which the prompt half pays on every prompt
  already; only one unloaded run was timed (0.93 s), and a run the host cancels at the 20 s
  registration ages nothing, which leaves the anchor to its idle window as a missed SessionEnd
  does.
- **A branch switch the session made itself fires the disclosure once per context.** The text is
  conditional and names the re-baseline path; the detector cannot tell a takeover from a
  `git switch` run in the same directory. That path, `/clear`, relies on the host delivering a
  `clear` SessionStart, which records a fresh anchor whether or not the session id changes;
  whether it does change was not measured.
- **A paused operation suspends the check whoever started it.** While `rebase-merge`,
  `rebase-apply` or `BISECT_LOG` exists and HEAD is detached, no drift is recorded or disclosed,
  so a taker that pauses a rebase in the taken directory is reported only once it finishes; a
  drift recorded before the pause is stated again at a compaction or resume, and the doctor keeps
  showing it.
- **The paused baseline reads git's internal files.** `head-name` and `BISECT_START` are git's
  own state, not a documented interface; a git release that changes their format makes
  `pausedState` answer an unreadable target, which leaves the baseline unresolved until the
  operation ends rather than recording a wrong branch.
- **The copy fallback is not atomic.** Where hard links are unsupported, `COPYFILE_EXCL` creates
  the marker and then fills it, so a concurrent reader can see a partial marker as foreign for
  the instant the copy takes; it reports it and leaves it alone, and the next reconcile reads the
  complete marker as the plugin's own. A process killed during the copy leaves a partial marker
  that the plugin reads as foreign and never removes; the doctor reports it.
- **One silent adoption remains.** An anchor re-created at a prompt whose branch read ALSO failed
  is written unresolved and backfilled by a later prompt without the adopted-unverified notice,
  because the backfill cannot tell that record from a fresh start whose branch read failed.
- **Two DIFFERENT unrenderable branches read alike.** Both answer `UNRENDERABLE_BRANCH`, so a
  takeover that moves one to the other produces no drift. The head does move, but the head alone
  changes on every commit and cannot carry the signal.
- **The payload pre-filter and the hook's own anchor judge different objects.** The filter reads
  the raw payload TEXT; the hook anchors on the bound record. A payload that stops naming a
  `.claude/worktrees` component therefore skips the hook silently for the rest of the session even
  though the recorded root is a managed worktree — and the drift detector is this feature's own
  stated net for the day the app renames its marker constant. Keying the filter on the resolved
  root is the uncompromised fix and costs a session bind plus a node child on every prompt of every
  plain-checkout session, which is why it was not taken; the trigger needs the host to stop
  reporting the session's own directory. The SessionEnd half's filter has the same shape, and the
  bind it runs does not change that: a session recorded in the origin checkout and re-anchored
  into a managed worktree, whose SessionEnd payload `cwd` still names the origin checkout, exits
  before the bind and leaves its live anchor holding the marker until its idle window. Keying that
  filter on the resolved root would cost three `node` children, the principal check, the bind and
  the verification, on every SessionEnd of a plain checkout; whether a SessionEnd payload still
  names the old directory after a re-anchor was not measured.
- **The state-directory components are checked and then re-traversed.** `removeAnchor`,
  `ensureStateDir` and `publishMarker` (for its temp file) verify `.zensu` and `state` through
  `stateDirVerdict` and then let `unlinkSync`/`mkdirSync`/`openSync` resolve the path again, so a
  sibling worktree's owner can swap a component between the two and move an unlink, a recursive
  create or the marker's temp write outside the container this process verified. The unlink target name is pinned to `worktree-anchor-scv1_<64 hex>`, so the
  victim must already carry that exact name — narrow enough to be a residual rather than a
  primitive, and named here rather than left to be rediscovered. A descriptor-relative walk is the
  durable fix and Node exposes no `unlinkat`.
- **The RECYCLE case is addressed only by hand.** When the app moves a session to a fresh
  worktree, the Session Control anchor stays on the old directory. `/zensu:adopt-session
  --reanchor`, run from the fresh worktree, moves it there when the old directory still exists,
  the fresh one is a registered worktree of the same repository, and no other live session is
  found in it; nothing runs it automatically, and no hook tells the session to.
- **An UNBOUND session gets no disclosure.** The prompt hook reads the anchor under the RECORDED
  project root, so every relaxable bind failure in §"Relaxable Bind Failures" exits it silently;
  the doctor row is the only surface there.
- **Windows is UNVERIFIED and the CI weight is unmeasured.** `test-worktree-keep.sh` is in
  `ciStructureTests` and NOT in `tests/profiles/windows-ci.v1.json`, so only the weekly Windows
  Safety structure shard reaches it, with no wall clock taken; it has no
  `tests/profiles/ci-shard-weights.v1.json` entry and is costed at `defaultSeconds` until a real
  ubuntu `--ci` figure exists.
- **No ports.** `zensu-codex`, `zensu-kiro` and `zensu-antigravity` were NOT included. The premise
  is host-coupled twice over: whether that host's app reuses worktrees at all, and which file name
  its pool honours.
