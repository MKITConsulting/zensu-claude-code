---
paths:
  - "skills/session-trail/scripts/trail.mjs"
  - "plugins/session-hub/skills/session-trail/scripts/trail.mjs"
  - "skills/session-trail/references/gotchas.md"
  - "plugins/session-hub/skills/session-trail/references/gotchas.md"
  - "tests/structure/test-session-trail-verdict.sh"
---

# Session-Trail Fork Anchor (`ownFolder`, `sessionAnchor`, `forkOwnCwd` and `startTreeOf` in `skills/session-trail/scripts/trail.mjs`)

**Two copies.** `/zensu:session-trail` is PLM's frozen copy of this skill; the
`session-hub@zensu` companion carries the maintained one as `/session-hub:session-trail`.
`.claude/rules/session-hub-companion.md` says which copy each check grades.

**A session's folder is the recorded one its transcript lies under** (`ownFolder`, the owner's decision of
2026-12-29). Claude Code keeps a transcript in `projects/<name>` of its config directory. The name is the directory the
session runs in with every character outside A-Z, a-z and 0-9 written as a dash; one longer than 200 characters is cut
there and gets a dash and a hash behind it (`projectNameFits`, `PROJECT_NAME_MAX`). The file comes along when the
session really moves: Claude Desktop starts it in another worktree, or it enters one with `EnterWorktree`. A `cd`
moves nothing. The name cannot be turned back into a path, so it only tells which recorded folder is meant. The
candidates, in this order:

1. the `cwd` of the first own record, then the one of the newest record `summarize` saw (`cwdLast`),
2. the `cwd` of the live registry,
3. `cwd` and `worktreePath` of the desktop record, which `ccdAppEntry` keeps for this,
4. the whole transcript, read from its end in chunks of 1 MiB (`cwdNamed`), for a folder that only a record in the
   unread middle names.

Each counts only when it is an absolute path that has the name of the transcript's directory. When none has it, the first
own record decides, and without one the live registry, as before. A record that a fork copied from its parent never names
the fork's folder, in the last step either (`inheritedRecord`). A read that fails there counts the transcript as skipped,
never as one without a move.

**Behind the first record only the `cwd` of a whole record of the session's own names a folder.** `cwdLast` is the last
`"cwd"` in the text `summarize` read, at any depth, and a tool call can carry one in its input. So a `cwdLast` that has the
name only starts the scan of the last step, which parses each record that seems to name the folder and takes its own
`cwd` or goes on. The scan starts at the end, so for a session whose newest record names its folder it reads one chunk.

**The first own record** is the first one that carries the session's own id (the transcript's file stem,
`transcriptSessionId`) and a `cwd`. For a session that is not a fork this is the transcript's first record, and
`sessionAnchor` resolves it with `firstMatch` over the read text. Up to 2026-12-29 it decided alone, so every verb
measured the folder a session had left, also when Claude Desktop had moved it days before.

**Why the directory name, and neither the newest record nor the desktop record.** Measured on 2026-12-29 on one Mac over
3,263 transcripts of 21 days:

- 3,080 lay under the folder of their first own record, and 182 belonged to a session that had moved to another tree. The
  newest record names the new folder of 156 of those, a record in the middle the one of 4, the live registry the one of 1
  and the desktop record alone the one of 21. One transcript recorded no folder at all, and no other was left without a
  candidate that has the name of its directory.
- 78 had their newest record in another standing tree than their own. Taking the newest record would give each of them a
  wrong folder: 71 had never moved and only changed into another folder by `cd`.
- The desktop record names the same folder for 153 of the 182 and another one for 28. It holds the directory the app
  launches the session in, also when a worktree hook moves the session after that, and a session started in a terminal
  has none. So it stands behind the session's own records and never decides alone.

**A session that works by `cd` in a worktree it made itself keeps the folder it was started in.** The same day 48 of 172
sessions whose newest record named another folder had made at least half of their file changes there. Taking that one
would be a guess from a count, and `release` would free a folder Claude Desktop does not manage, while the one it does
manage stayed protected.
The companion's plan call names the visited folder as `last-folder` instead (`.claude/rules/session-trail-plan-card.md`).

**The folder a moved session left is named, not lost** (`startTreeOf`). A row keeps the `cwd` of its first own record as
`cwdStart`. When that one lies in another tree than the own folder, `show` prints it as `STARTED`, marked when it is
gone, and the handoff brief and PLM's takeover brief name it while it stands as a git worktree (`startTreeLines`). The
companion's plan call and takeover brief measure it and name it only while there is something to look for. Autopilot runs
are looked up there too (`.claude/rules/session-trail-autopilot-runs.md`). A session that never moved has no start
folder, also when its own folder is gone inside a managed worktree that still stands. The main checkout above a worktree
is another tree in both directions, and a folder below the own worktree is not. A start folder on a Windows network path
is left out, because nothing measures such a folder.

**An archive deletes the worktree Claude Desktop's own record names, and that can be another one**
(`archivedElsewhere`). Of the 181 moved sessions with such a record 3 had a `worktreePath` that named another standing
worktree than their own, and none of the 145 that never moved and had one. `release` measures the own folder alone, so
for those it does not call the session ready to be archived: its `ARCHIVE` line names the other worktree and says to
look into it first, a `RELEASABLE` dry run says that the next run will, and `desktopWorktree` under `--json` carries it.
What it measured in the own folder still follows, because the release has just lifted the protection of that one, and
the line says so when the own folder lies inside the other one. The companion's plan calls the archive unread
(`other-worktree`), names that worktree in the question and promises no later archive.

**What a removed worktree left of its folder is no worktree** (`worktreeRoot(tree) === tree`). Of the start folders behind
those 182 transcripts 130 are gone, 37 are such a remainder, 13 are git worktrees and 2 stand in no repository. A
remainder has no `.git` of its own, so git answers there for the checkout above it, and a brief that asked it would give
the left folder the branch and the changes of the main checkout. Each of the 34 different ones held up to five files
below `.zensu` and nothing else.

**A record written in the own folder names the branch that folder had** (`recordedBranch`). Claude Code keeps the branch
it knew when a session changes its tree by `cd` (`.claude/rules/session-trail-plan-card.md`), so a move could have left
the old one in the records too. It does not. Measured on 2026-12-30 over the 143 moved sessions of 45 days, against the
git log of each own folder that still stands with one: of 41,216 records written in the time those logs cover, 40,117
name the branch the log names for that moment. 1,084 of the others belong to one session that had gone back to its start
folder and came into the worktree again by `cd`, and 15 lie next to a switch. The newest record was right in every
session. In 128 of 137 sessions the first branch named in the own folder is the one the session had before, because
Claude Desktop takes the branch along. So a newest record that names the branch of the start folder while the own folder
has another one checked out is not stale: 8 sessions had one, and each of those folders was given the other branch after
the session's last record. The plan answers `other` there and leaves the changes in that folder where they are.

**One session has one row, also with two transcripts** (`sessionRow`, `newestFirst`). Entering a worktree leaves the
older file behind under the same id. The file with the newer activity is the session, and at equal activity the one
written last. Before, each file was a row of its own, and which one a selector took hung on the order of the directories.

**What the rule changed, compared over the 712 sessions `list --all` showed for 21 days** on 2026-12-29, the old script
against this one: 693 keep their worktree and 19 get another one, 10 of them running at that moment. The desktop record
names the new folder for 16 of the 19. 5 sessions had two rows and none has now, no session was lost or added, and both
copies name the same folder for every one.

**A fork opens its transcript with its parent's records.** Claude Desktop's fork and
`--fork-session` copy the parent's records into the new transcript, and the copies keep the
parent's `sessionId`, `cwd` and `gitBranch`. Observed with session 2b1e0da2 on 2026-10-13: its
first 5,696 records carried the parent's id, its own `custom-title` record followed, and its
first own record with a `cwd` named its own worktree. Reading the transcript's first record alone
therefore resolves a fork to its parent's worktree and branch in `show`, both briefs, `release` and
the lineage edge.

**Detection is one predicate, `inheritedRecord`, on the line that holds the first `"cwd":"`**:
the line parses, has a non-empty top-level `cwd`, a string `sessionId` that is not the
transcript's own, and `isSidechain` is not `true`. Measured on 2026-10-13 over 2,565 transcripts:
that record was the session's own in 2,253, a main-chain record of another session in 164 (the
forks), a sidechain record of another session in 146 (subagent transcripts, which hold no record
of their own and keep the first-record rule), and 2 had no cwd in the first 256 KiB. In all
2,563 that had one there, the first `"cwd":"` was a top-level key of a parseable line.

**Which signal wins, and why.**

- **The fork's own records, first and newest.** They are what the session wrote, they follow the same
  rule as a session that is not a fork, and they survive the process. The branch is the last valid
  `gitBranch` from the line of the first own-id occurrence on; `cwdLast` is read from the same
  range.
- **The live registry's `cwd`, only when no own record names the folder of the transcript.** It counts when it has that
  folder's name, and without an own record that carries a `cwd` it decides alone, because `summarize` returns a null
  `cwd` for such a fork. It never outranks the transcript, because it is gone with the process, and for 5 of 8 live
  forks it named another directory than the first own record. It follows a real move: on 2026-12-30 it named the folder
  of the transcript for all 74 live sessions. 11 of them had moved, and one had entered a worktree with `EnterWorktree`
  since its process started. So `release` places the other live sessions by the registry alone and opens no transcript
  for it.
- **The desktop record, only when its path has that name.** Its `cwd` is the directory the app launches the session in:
  the main checkout when a worktree hook moves the session, and a later directory once the session
  has moved. Of 137 desktop forks with an own cwd, it disagreed with the first own record in 66,
  and `worktreePath`, often null, in 109. `forkedFromSessionId` adds nothing: of the 156
  desktop forks with a transcript, the 143 that carry their parent's records are found by the
  predicate above, and the 13 that do not hold no record to skip.
- **A fork with none of them has no recorded directory** and gets no row, like any session whose
  transcript names no `cwd`. Ten forks had no own record with a `cwd`, and none of them was live.

**`forkOwnCwd` locates the fork point by bisection, because a linear scan is too expensive.** 119
of the 164 forks exceed the 8 MiB full-read limit, and in 103 of them the first own record lies
past the 256 KiB head. A forward scan to the fork point read 2,008 MiB for those 119; the
bisection read 156 MiB, and it returned the same cwd as an exhaustive scan for all 164 forks.
It rests on two facts:

- **Construction:** the fork's id did not exist when its parent's records were written, so the
  key `"sessionId":"<own id>"` never occurs before the fork point. `forkSide` classifies the first
  complete line after a probe offset as own when it contains that key and as another session's
  when it contains a `"sessionId":"` key without it.
- **Layout, measured rather than guaranteed:** all records after the first own record are the
  fork's own. No fork had a main-chain record of another session after it. The lower bound
  moves only past a complete line classified as another session's, so the final forward scan
  from it is exact while this holds.

A window with no classifiable complete line, up to `FORK_PROBE_MAX`, only lowers the probe's
upper bound and costs reads; it never moves the lower bound. Every loop advances by at least one
byte, and an unreadable file throws into the callers' existing `SKIPPED` accounting.

**Coupled sites.**

- `sessionAnchor` feeds `summarize`'s `cwd`, `cwdLast` and `branch`. `buildIndexRow` hands them to `ownFolder` and
  writes its answer as the row's `cwd`, and `hydrate` keeps that one although its deep read returns the first own
  record again. So every selector verb and `endpointFromRow` see the own folder of a moved session and of a fork without
  handling of their own.
- `projectNameFits` is the one comparison of a path with a directory name, for `ownFolder`, `cwdNamed` and the sibling
  probe `mayWorkIn`, and `PROJECT_NAME_MAX` also cuts the prefix of a repo-scoped run (`indexScope`).
- Code beside the row reads `r.cwd` and `r.wt` for the own folder and `startTreeOf(r)` for the one it left. `cwdStart`
  and a `cwd` read out of the records again bring the left folder back.
- `firstCwdOf`, the sibling probe, classifies the same line with `inheritedRecord` and answers a
  fork with `forkOwnCwd`, so the probe and the row agree.
  `.claude/rules/session-trail-targeted-lookup.md` records the probe.
- The folder bullet and the fork bullet in `references/gotchas.md` of both copies state the rule and the
  precedence for the model.

**Pins.** `FK0` to `FK9` in `tests/structure/test-session-trail-verdict.sh` build a git repository
with parent, fork and taker worktrees, a fork transcript that opens with the parent's records, a
live registry entry and a desktop fork record that names the parent's worktree. They cover `show
--json` (worktree, cwd, branch, git branch, `writes`, `continuation`), the `show` text lines, a
`release` dry run, the lineage edge a `takeover` records, the registry fallback, a fork with no
directory, the SIBLINGS line in both directions, and the first-record rule for a session that is
not a fork and for a subagent transcript. `FK9` drives the bisection: a transcript past the 8 MiB
limit whose fork point lies between the head and the tail, whose first own record is longer than
one read chunk, and whose tail shows only a nested worktree. `FK0` and `FK7` are the controls.

`MV1` to `MV9` there build sessions that moved, visited, stayed and lost a folder, in a repository with eight worktrees.
`MV1` compares the folder and the first own folder of every session with a table: each candidate of the rule alone, a
name longer than 200 characters, a record in the unread middle behind each edge of a read chunk, a fork whose parent's
records name the folder, two transcripts of one session, a record that names another path, and a tool call and a desktop
record that forge one. `MV2` and `MV3` run `show`, both briefs and `release` for a moved and a visiting session, `MV3b`
the trees above and below the own one and a start folder on a network path, `MV4` the sibling line, `MV5` the Autopilot
runs, `MV6` the companion's plan call, `MV6b` a branch that came along into a folder which has another one now, `MV7`
the archive of another worktree, `MV8` a keep anchor in the start folder and `MV9` the dry run and the release beside
another recorded worktree, with what the session left in its own one. All but `MV5b`, `MV6`, `MV6b` and `MV7b`, which
need the plan call, run against both copies, and every point of the rule has a planted copy without it that must fail.
`L12n` in the lineage suite holds the edge a `takeover` and an `adopt` record for both kinds of session, and `PV35b` a
session that never moved and has no start folder.

**Bounds, accepted and named.**

- **A session resumed by hand from another folder keeps its folder.** Measured with Claude Code 2.1.333: `--resume` with a
  whole session id finds the session from any folder and leaves the transcript where it is.
- **Two paths with one name cannot be told apart.** They differ only in characters that become a dash, or behind the
  first 200 characters of the name. The first candidate wins then, so a session that moved from one to the other keeps
  the first. Of the 1,486 different folders those transcripts name first or last, 6 share their name with another one.
- **A keep anchor in the start folder outlives the release** (`startAnchorOf`). PLM's hooks write the anchor of a
  session below the project root of its session record, and a move leaves that record where it was while the folder
  stands (`.claude/rules/worktree-keep.md`). `release` measures and frees the own worktree alone. So it names the other
  anchor with the hours it has left, or that it could not read it, and ends it in no run: nothing measured what an
  archive of that folder would delete. The anchor of another session there is not named. 13 of the 182 start folders
  above were still git worktrees.
- **The rule rests on how Claude Code names its directories.** Read from its behavior on one Mac, not from a
  documented contract. If the naming changes, no candidate fits any more and every session keeps its first own record,
  the answer of before.
- **A repo-scoped run sees the files inside its scope only.** A second transcript that lies outside is not compared.
- **The last step reads a whole transcript.** It runs only when no other candidate has the name, for 4 of the 3,263
  transcripts above.
- **An own folder that is only the remainder of a removed worktree reads as the checkout above it**, because
  `worktreeOfCwd` walks up to the next `.git`. None of 715 sessions of 21 days had such a folder.
- **Some desktop forks open with records under their own id.** Thirteen do; of four inspected,
  two carried copies of their parent's records under the fork's id, and in both the fork's first
  own turn ran in the directory the copied first record names, so the first-record rule names the
  right tree there. Such a fork is not detectable from its transcript, and the other nine were not
  inspected.
- **Only the directory and the branch come from the own records.** The prompt timeline, the
  touched-file list, the pull-request line and the activity read the whole transcript, inherited
  records included.
- **The layout fact above is a measurement on one machine.** A fork that wrote another session's
  main-chain record after its own could resolve to a later own record.

**Version: `patch`.** No context-record or workflow-state field, strict key set, hook, matcher,
config key or attestation changes; `--json` keeps its keys and their types; and
`skills/session-trail/scripts/session-lineage-v1.mjs` is untouched, so the ledger's endpoint shape
is byte-identical.
