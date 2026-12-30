---
paths:
  - "plugins/session-hub/skills/session-trail/scripts/trail.mjs"
  - "plugins/session-hub/skills/session-trail/scripts/takeover-plan-v1.mjs"
  - "plugins/session-hub/skills/session-trail/scripts/remaining-work-v1.mjs"
  - "plugins/session-hub/skills/session-trail/handover-contract.json"
  - "plugins/session-hub/skills/session-trail/SKILL.md"
  - "plugins/session-hub/skills/session-trail/references/plan-json.md"
  - "plugins/session-hub/skills/session-trail/references/takeover.md"
  - "plugins/session-hub/skills/session-trail/references/commands.md"
  - "plugins/session-hub/skills/session-trail/references/disclosure.md"
  - "plugins/session-hub/skills/session-trail/references/handoff.md"
  - "plugins/session-hub/skills/session-trail/references/gotchas.md"
  - "plugins/session-hub/skills/session-trail/scripts/autopilot-runs-v1.mjs"
  - "tests/structure/takeover-plan-v1.test.js"
  - "tests/structure/remaining-work-v1.test.js"
  - "tests/structure/test-session-trail-verdict.sh"
  - "tests/structure/test-session-trail-skill.sh"
  - "tests/structure/test-session-trail-lineage.sh"
  - "tests/structure/test-session-hub-plugin.sh"
  - "tests/structure/test-session-hub-receipt.sh"
---

# Session-Trail Plan Card (`cmdPlan` and `planCard` in `plugins/session-hub/skills/session-trail/scripts/trail.mjs`)

**One copy.** Only the companion's `/session-hub:session-trail` carries the plan call, `plan <selector>`, and its
two modules, `takeover-plan-v1.mjs` and `remaining-work-v1.mjs`. PLM's frozen `/zensu:session-trail` takes fixes
only (`.claude/rules/session-hub-companion.md`), so it has no `plan` and no `--plan`, and its
`references/takeover.md` keeps the flow of before.

**Why it exists: the wait before the plan confirmation was model time, not script time.** Measured on
2026-11-25 on one Mac over the 127 takeover runs of the 30 days before that reached an `AskUserQuestion`:

- Prompt to question: median 388 s (p25 317 s, p75 494 s). 87 % of it was model time, which followed the
  output tokens almost linearly (r = 0.975, about 100 tokens per second).
- 79 % of the wait lay after the script had printed the brief: median 284 s, 10 model round trips, 25k output
  tokens. `show` took 3 to 4 s and `takeover --no-record` 1 to 3 s.
- After the brief a run made a median of 10 Bash calls: git in 90 % of runs, process or registry checks in
  83 %, `gh` in 79 %, transcript greps in 72 %, a second `trail.mjs` call in 60 %.
- The brief was 45 to 55 kB against a largest inline tool result of 27,820 characters, so 83 % of runs piped
  or redirected the plan pass and read it back in a further round trip.
- 79 kB of references were read first: `takeover.md` in 78 % of runs, `commands.md` in 75 %,
  `disclosure.md` in 74 %.

**What the first plan card changed, and what it left.** Measured on the same Mac over the 177 real moves
since 2026-12-01, which ran with the plan card and without a ready question: the question came a median of
3.4 minutes after the plan. That rest is the model wording the question. In ten test takeovers whose card
carried a ready question it came after a median of 45 s on Opus 5.6 (eight sessions) and after about two
minutes on Fable 5.2 (two sessions); the old sessions there were invented and mostly small. In 97 of 100
real answers the user took the first option, 93 times the takeover in a worktree of its own. So the card
now carries the question, and its first option is that worktree.

**The decision.** One read-only call, `plan <selector>`, answers the takeover plan and the `release` dry run
together. As text it is the **plan card** Claude reads, with `--json` it is the same points for a program. The
flow up to the question is two messages at most:

1. The plan call, alone. No reference is read before it, because the card carries its own instructions.
2. At most one further message holds the checks the card lists, and nothing else.

Then the model asks the card's question once, translated and otherwise unchanged. Bounding the checks is
sound because the card is the session's own measurement, the run after the yes (`takeover --force`) measures
everything again, and step 4 of `references/takeover.md` verifies each remaining fact before the step that
relies on it. `takeover <selector> --plan` stays as the older spelling of the same card.

**The release dry run is part of the call, and that reverses an earlier decision.** Up to companion 1.5.0 it
stayed a command of its own, because `git status` with ignored paths once took 22 s on one worktree
with a large ignored build directory, and beside the plan pass it cost no extra round trip. Two things
changed the balance. A program that shows the plan before a move, the Zensu Session Hub, has no model that
runs a second command and joins two answers. And a card with a ready question has to know what the release
would name, or its question is not complete. Measured on 42 current sessions of one Mac: the plan part took
a median of 2.9 s and the dry run 3.0 s, at most 22.9 s and 26.3 s; above a load average of 700, eight
parallel runs took 48 to 56 s each. So both parts run side by side, and the slow one is bounded instead of
left out. The finished call was measured on 2026-12-29 over eight real sessions with transcripts of up to
474 MB, twice each and from a bare environment: a median of 1.2 s and at most 2.0 s at a load average near 9. Earlier
builds took 1.9 s and 2.7 s at one near 40, and 4.0 s and 10.9 s at one near 120. No source was unreadable, both
answers of each pair carried the same ids, no process was left and no record was added. One pass over 80 real
sessions answered `ok` for each, with a median of 1.6 s and at most 11.0 s at a load average near 13.

- `startReleasePart` starts this script once more as `release <id> --force --json`, before `resolve` when the
  selector is a whole session id that names a transcript, because that id needs no lookup. The child gets the
  flags of `PLAN_PASSED_FLAGS`, no standard input and **no process group of its own**, so a program that ends
  the call's group ends it too.
- A whole id that names no transcript fails from the transcript inventory, before either part
  starts, and one whose transcript the row filters drop fails from `idCandidateRows`
  (`.claude/rules/session-trail-targeted-lookup.md`), so an unknown id builds no index. A transcript whose file
  name opens with `-` starts no release part, because that name would be read as an option of the script,
  `--apply` included.
- **A whole id finds its session at any age.** The window of 21 days is a filter for lists, and a program that names
  one session cannot try again with `--days 0` as a model does: of 3,246 transcripts of one Mac the last record of
  2,495 was older. When the id is not in the window and the call took no `--days`, `cmdPlan` looks without one, ends
  the release part it had started and starts it again, and the card spells `--days 0` on every run that follows
  (`planCardScan`). A session inside the window keeps it, because `release` tells the owners of keep anchors from the
  same window (`keepOwners`), and the release of step 4 has to see what the plan saw.
- `releasePartOf` waits for it until `RELEASE_PART_WAIT_MS` (25 s) after the start, and at least
  `RELEASE_PART_GRACE_MS` (5 s) after the rest is ready. Past that, or when it fails, gives another answer
  or cannot be started, `releaseUnread` stands in with the reason, and the plan returns without it. The
  25 s leave the Hub's 30 s bound after a click room, and its 90 s bound before it all the more.
- `endReleasePart` stops the child first, so it can start nothing more, lists its descendants through `ps`, twice
  at most and two seconds each, ends them and then the child. It also runs when the process exits for another
  reason.
- The dry run takes `--force`, because the hazard of a busy old session is the plan's own first point and the
  yes answers it; without it a busy session would hide the sessions whose keep anchor the release ends.
- `releaseFindings` accepts an answer only in the shape this version knows, for the session asked for.
  Anything else is `unreadable-answer`, never "nothing blocks".

**The call stays off the network.** `cmdPlan` sets `GIT_NO_LAZY_FETCH=1` for its git runs and for the release
part, because `gitState` runs a `git diff --stat` whose blobs a partial clone would fetch from its remote.

**What cannot be read is unreadable, never empty.** The call reports twelve sources (`PLAN_SOURCES`), each
`read`, `empty` or `unreadable` with a reason from `SOURCE_REASONS`. The card and the question name every
unreadable one. A list read in part keeps its points and still counts as unreadable.

**The remaining work comes from three places** (`remaining-work-v1.mjs`), because a takeover that reads only
`TaskCreate` and `TaskUpdate` found no task in 42 of 42 sampled sessions:

- The short status Claude Desktop stores after an answer: `postTurnSummary`, then `turnWrapUp`, then
  `lastTurnReport` of the desktop record, the fields the Hub reads as `TurnSummary` in
  `src-tauri/src/claude_runs.rs`. An open question comes from there as well. A category this version does not know
  is `other`, never no category.
- The newest task list in the transcript, whichever tool kept it: `update_plan` with the `wrap_up` that
  checks it off, `TodoWrite`, or `TaskCreate` with `TaskUpdate`. The scan reads the transcript from its end,
  at most `SCAN_LIMIT_BYTES` (1 GiB) and no line past `LINE_LIMIT_BYTES` (64 MiB), past which the source is
  `too-large`; a list of more than `STEP_LIMIT` (1,000) steps is `too-many-steps`, changes without the list they
  belong to are `incomplete-list`, and a list in a form it does not know is `malformed-list`, as is one whose newest
  call, of whichever tool, was never parsed; a `wrap_up` that was never parsed checks nothing off. A list handed over
  as a text that was shortened (`LEFT_OUT`) is `malformed-list` as well, because its steps are cut.
  **A call counts once.** Claude Code stores the messages of a request a second time, as `api-request-blob` records
  with the same `tool_use` ids and without a `uuid` or a time, and after a compaction it stores old calls there again in
  a shortened form. So the reader takes list calls from `assistant` and `user` records alone (`MESSAGE_RECORDS`), and
  each id once. Measured on 2026-12-29 on one Mac: of the 420 newest transcripts 380 held list calls, 369 of them in
  such records as well, and one held a call in two `assistant` records; all 384 shortened calls of the 3,300 newest
  transcripts stood in such records. A reader without both rules applied every `advance` twice and gave another answer
  for 61 of the 420, among them 42 that reported no open step where one was open.
- The last instruction, with its author: `user`, `other-session` for the brief of a session that started
  this one, whatever origin its record names, `schedule` for the task a schedule started it with, read without the
  host's wrapper around it, or `unknown`, and whether it is newer than the short status and
  than the last change of the task list. Of 444 recent transcripts of one Mac 34 held a scheduled task, and 33
  of those no typed prompt at all. A text whose record says that the user typed it stands in its own words
  (`instructionText`): it is a command only when it opens with the command tag, and only a tag of the host drops it,
  while a text without an origin passes the filters of the prompt listing as well.
  Two states of the instruction come from the queue and the slash commands. A text
  typed while the session worked that still waits in its queue is the last instruction, marked as not delivered,
  while the queue depth is reliable; `APP_TEXT` keeps the texts the app itself queues out of it. A slash command
  typed without a word behind it, such as `/compact`, stands in only where there is no other instruction. The newest
  one that came after the instruction, delivered or waiting, is named beside it (`command`, part of the id), and while
  there is one `remaining` is never `done`: a `/ship` after the last answer is work nobody has seen finished.
  Measured on 2026-12-29 over 920 transcripts of one Mac: of 21,429 queued texts 1,402 were neither from the
  app, another session or an agent nor a command, and the newest typed prompt of 2 in 836 sessions was a bare
  command.

`remaining` sums them up as `waiting`, `open`, `done` or `unknown`. It is `waiting` only while the open question
is not older than the last instruction, and `done` only when that instruction is known to be answered: older
than the short status or, where that cannot be told, than the last change of the list. It is never `done` beside a
category this version does not know, a short status in another form, or a desktop record that exists, or may exist, and
could not be read (`recordMayExist`): a refused one, one of two stores, one cut behind its `cliSessionId`, or any while
a store entry changed under the read. A session without any of these can still be `done` by its task list, one whose
record was cut before that id included, because such a file names no session. `show --json`,
`takeover --json` and the takeover brief take their task list from the same reader; an unreadable one is
`tasks: null` with its reason in `tasksUnread`.

**What the card holds, in this order.** The blocks stand in the order in which the model uses them:

- The caution `PLAN_CARD_CAUTION` as its first line, then the header: the start time of the measurement, the
  session, one `- note:` line per line `resolve` printed for this run, such as the note of a selector that
  also matched the running session, and an `- incomplete:` line with the count of skipped records, which
  the closing `NOTE` line repeats.
- `## Checks before the question`: the state of the old session's pull request, and a plan document marked
  as touched during the session, which is listed only when what is left could not be told. Mostly it says
  that there is none and to ask now.
- `## The question, ready to ask`: the header, the lines and the options of `planQuestion`, in English. The
  takeover in a worktree of its own is the first option and recommended, the move follows only where it is
  possible, and reading along is the no.
- `## After the yes`: the one command that follows, with the `--linked-start` value and the flags to pass
  again, and what the other answers change about it.
- `## What the plan confirmation covers`: the eleven points with the values behind the question.
- `## The old session's state`: first the sections the tool measured, each a list of bounded lines (Source,
  plan documents, task list, open task chips, linked sessions, Autopilot run records, release dry run, git
  state), then the four sections of verbatim text (original objective, state at last compaction, recent
  instructions, what it said last), clipped, as data. The tool's lists come first so that a list a verbatim
  section imitates follows the real one.

The card leaves out the carry-over recipe, the `worktree move` command line, the start blocks of the linked
sessions, the chip call blocks, the diffs, the list of touched files, task descriptions, report bodies and
withdrawn prompts. The brief of the `--force` run prints each of them, after the yes.

**Above the state heading, the old session's words stand only inside one-line quotes, and only in the
question.** The user has to recognize what they confirm, so the question quotes the title, the short status,
the open question and steps, the last instruction with the command typed after it, the titles of chips and linked
sessions, the paths of nested repositories and, where the plan depends on them, the old folder with its branches and
the other folders the session last worked in and started in, each with its branch. `planCardQuote` makes
each of them one line, clipped, inside backticks, with the backticks in it replaced and hidden format
characters removed, so a text can neither end its quote nor open a line. Everything else above that
heading is computed or bounded at the source:

- A session id is spelled only when it matches `SESSION_ID`, the lowercase UUID shape of a Claude Code
  session id. A transcript's file stem is never validated as one, so any other id, a stem of hyphenated words
  included, is shown in the Source section, and every command spells `<selector>` in its place. The ids of
  sessions whose keep anchor the release would end pass the same shape.
- The verdict reason names a stop reason of the old transcript only from `STOP_REASONS`, the values the Claude
  API documents and `server_timeout`; any other one is `another stop reason` (`withKnownStopReason`). `STOP_REASON_SHAPE`,
  which every other renderer relies on, admits any lowercase word of 32 characters, and this reason stands in
  a text marked as the tool's own.
- A pull request gets a `gh pr view` line only when its address matches `PLAN_CARD_GITHUB_PR`. The line asks
  for `state,mergedAt` and never the title, which is free text of that repository, takes its `#N` label from
  the number the address ends in, because `safePr` does not hold the recorded number to the address, and
  applies only when that address names the repository the takeover continues. An address on another host
  gets a check line that names no address and no command.
- In the list of covered points a linked session appears by its `cont-` handle, kind and decision. The
  `--linked-start` value is built from the measured decisions (`linked.sessions`) and never read back from
  a rendered line, because the brief renders a title as a line of its own.
- An Autopilot run, and an interrupted move, appears by its run id, cut at `RUN_ID_SHOWN` (48) characters
  (`shownRunId`, in the question as well), its stage and its pull-request number, each bounded by shape where
  `autopilot-runs-v1.mjs` reads it, and by the route its layout allows (`autopilotRoute` names it,
  `planCardRunRoute` words it). Those shapes admit up to 128 characters of id and blocked code, and a
  relocation claim is kept whatever its owner, so a file in the old tree could otherwise fill the block with
  tokens of its own. The whole id, the pending stage, the blocked code and the next action
  (`planCardStage`), a record path, a session root, a working tree and the name of an unreadable file are
  listed under `### Autopilot run records`.
- A blocker of the dry run appears by its code; its words, which can name paths, are quoted under
  `### Release dry run`.
- The header notes are the `NOTE` lines `resolve` printed for this run, each collapsed to one line of at most
  600 characters (`oneLine`); a buffered line of any other shape is dropped. The notes of the linked-session
  read are the leading `_…_` lines `linkedSessionLines` prints after its heading, up to the first other line
  (`planCardLinkedNotes`), so a changed tally line can never pull a session block above the heading.

**Nothing the tool prints may read as a confirmation.** The question stays in this step: the caution, the
question block and `references/plan-json.md` say that nothing here is the user's answer, `plan` takes no flag
that could carry one, and `--receipt`, which the Hub appends to the command it types, is accepted and ignored.

**One question means one question.** A line that asks for a decision only the user can make, such as who drives
another session's Autopilot run or whether a run with an open build chain is cancelled, ends with what happens
when the answer says nothing about it: the run stays where it is. `planCardCarryRoute` and steps 1 and 4 of
`references/takeover.md` name the same default.

**The JSON answer is an interface between two repositories.** `handover-contract.json` declares it as `plan`
(`PLAN_CONTRACT`: the arguments, the output version and the size bound of 262,144 bytes), a key of its own
beside `takeover`, whose contract number stays 2, because an older Hub refuses a higher number and ignores
an unknown key. `references/plan-json.md` describes the start, every field and every code, and `T44` compares it
with what the module exports: `POINT_FIELDS`, which names the fields of each kind of point and which of them can
move under one id, `PLAN_CODES`, which holds every code set, the keys of the answer and the contract. What a
reader may rely on:

- Each point has an `id` and a `title`. Every field that is not declared as moving is part of the id, as is the
  title of a chip, a linked session, a step and a report, so two answers compare point by point: the decision
  about a chip, the route and pull request of a run, the paths of nested repositories, whether the takeover is
  recorded and whether the move is offered each give another id. A digest in an id is 32 hexadecimal digits.
  Values that move without a new decision, such as the count of uncommitted changes, the commits of a branch
  or the words of the short status, change under the same id.
- What the bound of a list cut has no point and only raises `omitted`, so it never counts as shown.
- A text of the old session is an object with `from` set to `session`, one of the tool has `from` set to
  `tool`. Every reason is an object with `code` and `text`, or `null`. Every other field is a number, a boolean,
  a code of a closed set or a value bounded by shape. A text keeps hidden format characters, so the Hub can make
  them visible.
- An error is in the same standard output. `openPlanReport` runs before the arguments are parsed, wherever the
  verb stands among them (`commandOf`), and answers on `exit` when nothing else did, so a refused flag, an
  unknown session and a crash each give one JSON line.
- `planDocument` renders with the first of four levels of caps that fits the bound, and answers `too-large`
  when none does.
- A selector in the shape of a session id names that session alone. `resolve` would also match it against
  titles and prompts and against a longer id that opens with it, and a program must not get the plan of another
  session, so a row counts only when its id is that one.
- The recorded state (`record`) says what the takeover will do in a session: a bare call has no
  `CLAUDE_CODE_SESSION_ID`, so `--json` reads `no-self` as `default`, while the card says that it is missing.
  `ZENSU_SESSION_LINEAGE` is read first and from the environment of the call, so a bare call misses one that is
  set only in the settings of Claude Code.

A new kind, field or code raises no number, so a reader treats a point of a kind it does not know as one more
thing to ask about, never as nothing. A changed meaning, a removed key, a renamed code or another way to build
an id raises `PLAN_OUTPUT_VERSION`; a change of how the call is started raises `contract`.

**States are reported as measured.**

- `planCardStatusPaths` asks `git status` once more when the first answer listed nothing, and the card
  prints `not measured` when that call does not answer. `gitState` folds a failed or timed-out status into
  zero paths, and `H16` holds `gitState` equal in both copies, so the card measures beside it.
- A folder in no git repository is a state of its own (`outsideEveryRepository`), never an unanswered
  `git status`: the `branch` and `uncommitted` sources read `empty`, the route point is `route:same-folder`,
  and the question's first option names that folder itself, because no worktree can exist there. The state is
  claimed only when git gave no answer, neither a `.git` nor a `HEAD` stands in the folder or above it, and
  every look at one was answered, so a broken repository, a bare one and a refused look stay `no-answer`. It
  is not rare: of 751 sessions of 21 days on one Mac, 295 worked in a repository, 136 in none, and the folder
  of 320 was gone.
- **A repository without a commit is the other state that keeps the work in its folder** (`sameFolderCause`, `empty`).
  `git status` answers there, but a worktree has nothing to start from and a patch nothing to be made against. So the
  changes are counted and stay (`uncommitted:stays`), its branch has no ref yet (`exists` is `false`), and the route,
  the question and the card name the folder itself. A linked worktree never counts as this state, because an archive
  deletes its folder. `cmdTakeover` measures both states too, so the brief of the run after the yes advises that folder
  (`SAME_FOLDER_STATES`, `SAME_FOLDER_ADVICE`) and no worktree.
- `withWholeStatusLines` gives the first line of `git status --porcelain` the leading blank back that `git()` trims,
  because without it an unstaged change reads as a staged one. The JSON answer keeps every such line whole
  (`rawText`), and the card collapses its blanks.
- **The branch is the one the session recorded, not the one its folder has now** (`sessionBranch`), because a
  worktree is reused. Measured on 2026-12-29 on one Mac: of 243 linked worktrees whose newest session is known, 138
  had the recorded branch checked out, 15 another one and 90 none; for older sessions of the same folders it was 13,
  84 and 48. The folder holds the session's own work (`holdsOwnWork`) in two states: `same`, and `detached`, a folder
  without a branch that the session itself left so. With another branch (`other`), with none the session knows of
  (`none`) and when git did not say (`unmeasured`) the plan claims neither the commits nor the uncommitted changes
  there, carries nothing over, offers no move and says so in the question, the card and the brief. A session's own
  switch is not lost: later records name the new branch, in 8 of 9 measured cases within five records.
- **`detached` is claimed from the session's own newest record alone** (`leftItsBranch`): one of its main chain that says
  `HEAD` from inside that folder. `lastValidBranch` skips every `HEAD`, so without that read a session stopped in the
  middle of its own rebase would lose its work to the rule above. The takeover then starts from that commit. It is
  rare: none of 1,100 sessions of one Mac ended so, while each of 149 detached folders belonged to a session that had
  last recorded a branch. A session that recorded nothing but `HEAD` has no branch of its own, so one its folder got
  later is `other` without a name of its own, never `same`. One that recorded no branch at all began in a folder that
  was no repository then, so the branch of today counts as its own; of 1,487 sessions 420 did, and none of their start
  folders is a repository now. `unmeasured` means that neither `symbolic-ref HEAD` nor
  `rev-parse --abbrev-ref HEAD` answered; a branch without a commit is told by the first.
- **A commit without a branch can leave commits behind** (`onlyOnBranch`, `rev-list --count HEAD..<ref>`). In the middle
  of a rebase the recorded branch still names the originals, those the rebase has not reached included, and a takeover
  from the commit of the folder alone would drop them unsaid. The id then carries `branch-ahead`, or
  `branch-uncounted` when git did not count them, and the question, the card and the brief say to look at them before
  the create line. The move option says that the worktree stays on its commit.
- **A branch is compared by its full ref** (`liveBranch`, `isBranchName`). `rev-parse --abbrev-ref` and `symbolic-ref
  --short` print `heads/v2` for a branch beside a tag `v2`, and a folder that never left its branch would read as one
  with another. A recorded `heads/<name>` counts as `<name>` as well; no session of one Mac had recorded one.
- **A branch is promised as the start only where it exists** (`branchRefOf`), looked up in the repository of the old
  folder or, once that is gone, in the one its desktop record names. `for-each-ref` succeeds without a match, so a
  missing branch and an unanswered call stay apart. Measured on 2026-12-29: of 781 desktop records of 21 days that name
  a branch, 22 name one that no longer exists, 13 of them for a gone folder. The question, the card and the brief then
  say to look first for where its work went, and the id of the point carries `missing`, or `unchecked` when nobody
  could look. A branch its folder has checked out and that has no ref is no missing one (`hasNoCommit`): it has no commit
  yet, as in a worktree made with `--orphan`, and the takeover starts from the base branch and copies the files by hand,
  because no patch can be made against it.
- **A session can have worked in another folder last** (`lastFolderOf`), and the plan names that folder with its branch
  and the number of changes there, as a point of its own (`last-folder`), a line of the question, the Source section and
  the brief. Measured on 2026-12-29 on one Mac: 78 of 3,263 transcripts of 21 days had their newest record in another standing
  tree than their own, 73 of these trees are git worktrees, and 24 of those held changes. The plan does not switch to that
  folder, because the session still belongs to the one its transcript lies under
  (`.claude/rules/session-trail-fork-anchor.md`). It says to look there before the remaining work, and the question
  promises no later archive then: an archive deletes the folder the desktop record names (gone for 952 of 995 archived
  records with a `worktreePath`), and the record does not always name the folder of the transcript.
  `treeOf` compares whole trees, so a `cd` below the own worktree is no other folder. What a removed worktree left of its
  folder below `.claude/worktrees` has no `.git` of its own, and git answers there for the checkout above it, so such a
  folder is named without a branch and without a count (`worktreeRoot(tree) === tree`, `PV37b`). The recorded branch is then the
  newest one written inside the old folder (`recordedBranch`), but only where the newest one is the branch of the other
  tree: Claude Code mostly keeps the branch it knew when a session changes its tree by `cd`, in 10,141 of 10,301 cases.
- **A moved session can have left work behind** (`startFolderOf`). When the folder a session started in lies in another
  tree than its own, still stands as a git worktree and holds uncommitted changes, or `git status` did not answer there,
  the plan names it like the one above, as a point of its own (`start-folder`), a line of the question, the Source section
  and the brief, and promises no later archive. Every other start folder is left out, because there is nothing to look
  for: of the 182 moved sessions among those transcripts only 5 had left one with changes, 8 a clean one, and 169 none that
  is still a worktree (`.claude/rules/session-trail-fork-anchor.md`). `show` names each one as `STARTED`. A folder that is
  the last one as well is named once, as `last-folder`.
- **A gone recorded folder is no gone worktree** (`withStandingWorktree`). When the recorded folder is gone, the plan call
  and the takeover brief ask `releaseSubject`, as the dry run does, for the managed worktree around it and measure
  that one. Without it one answer called the folder gone and said that its uncommitted work is lost, beside an archive
  that deletes that work. The archive point takes its folder from the dry run (`source.worktree`).
- **The move is offered only where git can make it and nothing in that tree has to stay** (`planMoveBar`):
  never for a gone folder, from outside the old session's repository (`repositoryVerdicts`), for a checkout that is
  no linked worktree, a locked one, one that holds submodules, one the command runs inside, one whose folder does not
  hold the session's own work, or while an Autopilot run, a relocation claim, another session's run or an unreadable
  run record there cannot travel along. A run recorded under the start folder of a moved session stays there
  (`inStartFolder`, `stays-in-its-folder`), so it bars the move only while it drives the worktree that would move. An
  interrupted move and a record that could not be read bar it there as well, because either can be a run that does. The
  question names that folder and calls no move a way to lift the block of such a run.
  `moveOffered`, the option, card item 3 and `autopilotRoute` read this one answer.
  Measured with git 2.51: `worktree move` refuses a main checkout, a locked worktree and one with a filled
  submodule, and it moves one in the middle of a rebase, which goes on there. `holdsSubmodules` asks what git asks: a
  `modules` folder in the git folder of the worktree, or an entry of the index with mode 160000 whose folder holds a
  `.git`. `.gitmodules` alone tells neither: a worktree whose submodule was never filled moves, and one whose index
  names a repository without that file does not.
- A busy verdict is called work only where a turn or a queued prompt was measured (`activityCode` reads the code
  out of the sentence, `ACTIVITY_SENTENCES`); one that is too recent to judge or holds no readable record is
  `maybe-working`, with an id and a line of its own.
- `planCardRecord` names the state in which the forced run writes no record: `ZENSU_SESSION_LINEAGE=off`, no
  `CLAUDE_CODE_SESSION_ID`, or the running session selected.
- The Autopilot source reads `folder-gone` when the old worktree is gone and no run was found in the start folder
  either, because a run record lives in the tree that minted it and moves with it; `none found in its tree` is said only
  for a tree that was read.
- `PLAN_PASSED_FLAGS` names `--all`, `--repo`, `--days`, `--no-git` and `--config-dir`, hands each one the call took
  to the release part, and the card says to pass them again. A new scan flag needs an entry there, and `T42`
  compares it with `SCAN_FLAGS`.

**Cuts and selections keep what the confirmation needs.**

- `planCardListed` lists linked sessions marked start first, then if named, later and stays, once the list
  exceeds its cap, and the cut line tallies the unlisted ones by decision.
- A cut chip list keeps every chip marked list, up to `PLAN_CARD_LIST_CHIPS` (20), the most the Claude
  Desktop queue holds, cuts proposals only and tallies the unlisted ones by mark (`planCardChips`).
- The question names at most 12 titles, steps, runs or sessions of a kind and says how many more there are,
  counted from the whole list and not from what the answer lists; titles with the same reason share it. The
  card's lists and the JSON answer carry the rest.
- A cut list of unreadable Autopilot records names `the Autopilot run records` on the shortened line, because
  the brief lists every one; a cut list of foreign runs does not, because the brief only counts them.
- Tasks that were not completed are listed first once the list exceeds its cap, and the unlisted ones among
  them are named by id, at most `PLAN_CARD_OPEN_IDS` (40).
- `planDocSelection` is the one selection of plan documents for the brief and the card: the documents
  modified inside the session window, marked `touched during this session`, or else the three newest with
  the caveat.
- The count of further commits comes from `g.ahead`, because `gitState` keeps 30 commits.

**The size bound of the card is `PLAN_CARD_MAX` = 24,000 characters**, below the largest inline result
measured, so it arrives in one tool result. `planCard` renders with the first level of `PLAN_CARD_CAPS`, four
levels of per-section caps, that fits the bound less the closing `NOTE` line (`skippedNote()`). When the last
level still exceeds it, the card is cut after the last whole line that fits and ends with `PLAN_CARD_CUT`, so
card and closing note together stay within the bound. A section the caps shortened is named on the
`_Shortened in this card: …_` line. The data note under the state heading is built after the sections, and it
points at that line and promises the fuller text of a shortened section only when the line is there.

**Coupled sites that move together.**

- The value line of the card and the one `linkedSessionLines` renders for the plan brief are two renders of
  one sentence, and `PC2` requires them equal.
- The create line and the first test of `planMoveBar` read `worktreeAdvice` through `WORKTREE_ADVICE_COMMAND`,
  the way `whereAdviceLines` finds the move command.
- `autopilotRoute` classes the routes of `.claude/rules/session-trail-autopilot-runs.md` once, for the JSON
  answer, the question and the card. `planCardStage` renders the text of `stageText`, which
  `autopilot-runs-v1.mjs` keeps private and H4 holds byte for byte to PLM's module, so a change to that
  wording moves both.
- `ACTIVITY_SENTENCES` in `takeover-plan-v1.mjs` reads the sentences `measuredVerdict` builds, which H16 holds equal
  in both copies. The unit file runs that function out of the script, requires a code for each sentence and
  counts them, so a new sentence needs a code and a case.
- `BLOCKERS` in `takeover-plan-v1.mjs` words every blocker code `cmdRelease` and `autopilotReleaseBlockers`
  push, except the two `--force` answers. A code without an entry reads as a reason this version does not know,
  and the unit file reads the codes out of both scripts and requires an entry for each.
- `LINKED_REASONS` and `CHIP_REASONS` word the `why` codes of `linked-sessions-v1.mjs` for the user, beside
  `LINKED_WHY` and `CHIP_WHY`, which speak to the model. The unit file requires a word for each code.
- `planCardRecord` mirrors the reasons for which `recordTakeoverEdge` writes nothing.
- `OPERAND_FLAGS` names the flags that take an operand, so that `commandOf` finds the verb behind them; `T42`
  compares it with `parseArgs`.
- The `--force` refusal for a missing `--linked-start` names item 6 of the plan card beside the Linked
  sessions section of the plan brief.
- The skill texts: workflow 3, the brief bullet under Safety, the receipt bullet and the
  `Read references/…` sentences of `SKILL.md`; the opening line, step 0 with its flags paragraph, step 1
  with its paragraphs ahead of the verdict paragraph and its sentence on what a yes to a card-built plan
  covers, and the paragraphs of step 4 on a folder in no repository or in one without a commit, a folder with another
  branch, the states that change where the create line starts, the second folder a session can have work in and the move in
  `references/takeover.md`; the `plan` and `takeover` rows, the flag list, the pointer to the program's reference and the
  `--no-record` paragraph of `references/commands.md`; `references/plan-json.md` as a whole; the plan-card bullet,
  the `plan --json` paragraph, the stop-reason bullet, the Autopilot sentence of the `show --json` paragraph and the
  ledger-write bullet of `references/disclosure.md`; the reuse, listing and 8 MB bullets of `references/gotchas.md`.
  The number 24,000 in them is `PLAN_CARD_MAX`, the number 48 `RUN_ID_SHOWN` and the number 25
  `RELEASE_PART_WAIT_MS`; `T42` and `T44` read them from the scripts.
- Flow 5 of `references/handoff.md` keeps `takeover <selector> --all --no-record` and its own dry run as its
  plan pass, which `T23` pins, and its step 3 says that the card's bound on checks before the question does
  not apply to it. Step 0 of `references/takeover.md` therefore keeps the rules for a dry run the model starts
  itself, which `T41` pins in both copies.
- The `H16` allowlist reasons in `tests/structure/test-session-hub-plugin.sh` name the plan call, and `H1`
  lists the two modules and `references/plan-json.md`.
- The Hub keeps a byte copy of the contract in its own `tests/fixtures/handover-contract-session-hub.json`,
  which follows once the companion that declares `plan` is released.

**Constraints on the renderer, each held by an existing check.**

- Every session-derived value on an `L.push(` line goes through `briefPath(` inside its own interpolation
  (`T29`), and a line that names `r.wt`, `r.cwd`, `r.branch` or `r.title` carries one of the spellings `L61`
  admits. `planCardStatusPaths\(` is the entry of `L61_OK` in
  `tests/structure/test-session-trail-lineage.sh` for the one call that hands `r.wt` to the second status
  read. Keep that call on a line of its own, so the entry admits nothing beside it.
- `planCardLines` owns its own `const L = [];`, and nothing new names `BRIEF_DATA_CAUTION` (`T29c`).
- `T22` counts every JSON answer of the script and requires the skipped count beside each, the plan call's
  `planDocument(measured, …)` included, so a further one moves its number. `T25` requires
  `activityVerdict(r, opts.force)` in every caller, the plan call included, although `plan` takes no `--force`; the
  plan call therefore bounds the stop reason on the row before that line. No further
  `plmGateCaution(` (`T40`), and no `briefShellArg(` or `adviceLeg(` in the new functions
  (`worktree-advice-v1.test.js`).
- `T41` reads the release step out of `RELEASE_AFTER` by its sentences, so `SAME_FOLDER_ADVICE` words the same facts
  in its own.
- The plan call is the fourth caller of `isUnmeasuredProbablyFree(` and the card the fourth text renderer of
  `QUEUE_WITHDRAWALS_UNFILTERED`. `T24e` and `T24k` count the companion's four, and the withdrawal bullet of
  `references/gotchas.md` names the card among the readers of the prompt listing.
- No new `export` statement in `trail.mjs` (`T24h`). Every test that stages `trail.mjs` in a sandbox copies the
  two modules beside it: `mutant_path` and the `OM` sandbox in `test-session-trail-verdict.sh` and the `TDZ`
  tree in `test-session-trail-lineage.sh`.
- The new top-level names of `trail.mjs` exist in the companion's copy alone, so `H16` compares none of them.

**Pins.**

- `tests/structure/remaining-work-v1.test.js` and `tests/structure/takeover-plan-v1.test.js` drive the two
  modules, through `RW-unit` and `PV-unit`. One case changes every value of a rich measurement in turn and
  requires that two points with one id differ only in the fields `POINT_FIELDS` declares as moving, and that each
  of those does move.
- `PV1` to `PV38` in `tests/structure/test-session-trail-verdict.sh` drive the call against a home of its own:
  the JSON answer (`PV1`), the card with its question, the older spelling and the ignored receipt (`PV2`), a
  snapshot of the whole home that no run changes (`PV3`), forged texts that reach only quotes (`PV4`),
  unreadable sources beside a folder in no repository (`PV5`), an error for every failure and argument order
  (`PV6`), a release part that fails (`PV7`), the bare start as the contract declares it, side by side in one
  process group, with the recording switched off as well (`PV8`), a slow release part that is ended with
  everything it started (`PV9`), a caller that ends the group (`PV10`), the task list of the other carriers
  (`PV11`), no sentence that reads as a yes (`PV12`), no import that reaches the network (`PV13`), an unknown id
  that opens no transcript (`PV14`), a partial clone that fetches nothing (`PV15`), a planted stop reason
  (`PV16`), the move compared with what `git worktree move` does (`PV17`), a folder with another branch (`PV18`), a
  waiting prompt (`PV19`), the brief for a folder in no repository (`PV20`), a file name that is an option
  (`PV21`), a folder without a branch (`PV22`), another session whose id has no such shape (`PV23`), a session that left
  its branch itself (`PV24`), a branch that no longer exists (`PV25`), a worktree whose recorded folder is gone (`PV26`),
  a git that does not name the branch (`PV27`), the flags of every start of git (`PV28`), a finished list beside a refused
  record and a half-written one (`PV29`), looks at the branches and the index that git does not answer (`PV30`), typed
  prompts that quote a command tag or open like a line of the host, beside a scheduled task and a command typed last
  (`PV31`), a repository without a commit (`PV32`), commits that stay behind on the branch (`PV33`), a branch beside a
  tag of its name (`PV34`), a run record in a worktree whose recorded folder is gone (`PV35`), which gives no start folder
  (`PV35b`), a linked worktree on a
  branch without a commit (`PV36`), a session that last worked in another folder (`PV37`), and one older than the scan
  window (`PV38`). `MV5b` and `MV6` in the same suite drive it for a session that moved: the run it left in its start folder,
  and that folder in the plan, the card, the question and the brief. `MV7b` drives it for one whose Claude Desktop record
  names another worktree, which makes the archive unread. Each has a planted control.
- `PC1` to `PC16` in the PC family of the same suite and `PC17` and `PC18` in its AP family drive the card on
  the linked-session, chip and Autopilot fixtures: the caution and the unchanged ledger (`PC1`), every value
  above the state heading and the question's lines (`PC2`), what the card leaves out (`PC3`), the bound and the
  shortened line (`PC4`), the refusals and `--plan --json` (`PC5`, `PC6`), families without a start, the verdict
  line per level, a gone directory and unread records (`PC7`, `PC8`), hostile titles (`PC9`), the header notes
  (`PC10`), odd ids and pull requests on another host (`PC11`), an unanswered `git status`, a folder in no
  repository, another repository and the states without a record (`PC12`), the order, the cuts and the counts of
  the question (`PC13`, `PC16`), the hard cut (`PC14`), no diff in a plan pass (`PC15`), and the Autopilot routes
  with the move they bar (`PC17`, `PC18`).
- `OM10` renders the card of a session whose ledger read refused a record and requires the ledger note above
  the state heading.
- `T42` in `tests/structure/test-session-trail-skill.sh` pins the skill sentences, the step order, the source
  shape and the two flag lists, `T44` the description of the call for a program, both with planted controls.
- `R12` and `R17` in `tests/structure/test-session-hub-receipt.sh` pin the contract line and the ignored
  receipt.

**Known gaps, accepted and named.**

- **The wait after this change is measured only in the ten test takeovers.** Real moves have not run through
  the ready question. Measure them after the companion release with the transcript recipe of the baseline, as
  an observation and not a gate.
- **The bound is text.** No hook counts the calls a session makes before its question, and none compares the
  question it asks with the card's.
- **The brief still prints the move line for every present folder of a repository,** because `worktreeAdvice` is
  shared with PLM's frozen copy and `H16` holds it equal. Step 4 of `references/takeover.md` says to leave the line out
  where the question offered no move, and git refuses the cases it refuses.
- **`show`, `handoff` and `adopt` keep the branch their folder has now and the advice of a worktree** for a folder
  that has another branch or lies in no repository, and call a worktree gone whose recorded folder is. Only the plan call
  and the takeover brief measure these states.
- **The changes in a second folder are counted, never carried.** The plan names the folder a session last worked in and the
  one it left with the number of changes there, and step 4 of `references/takeover.md` says to look there. No list of
  those files and no patch of them is part of the answer.
- **A linked worktree in a repository without any commit** is told to start from the base branch, which does not exist
  there. It takes `git worktree add --orphan` or deleted refs to get into that state, and the files are copied by hand
  either way.
- **A recorded folder that is gone inside a worktree outside `.claude/worktrees` still reads as a gone folder,** in the plan
  as in the dry run, because only there the root above it is known to be the session's. The brief says to look for a
  root above it.
- **A linked session's start prompt still sends its reader through steps 0 to 4 of `references/takeover.md`**
  before its question. `startPrompt` lives in `linked-sessions-v1.mjs`, which `H13` holds to PLM's copy, so that
  text follows when PLM's copy is removed. The session reads `SKILL.md` first, whose workflow 3 starts with the
  plan call.
- **Ending the process group once can miss a process.** Measured on macOS at a load average near 300: a
  `SIGKILL` to the group at the moment one of its processes was starting another left that new process
  running in 14 of 60 rounds, and in none of 20 when it came 50 ms later. What survives is a `git` or `ps`
  run that reads and ends by itself. A caller that needs the group empty repeats the signal until it is, as
  `references/plan-json.md` says; `PV10` waits a quarter of a second after the start it reacts to.
- **The dry run repeats reads of the plan part.** Both processes resolve the session and read its records. It
  costs no wait, because they run side by side, and it keeps the release logic in `cmdRelease`.
- **The dry run judges the moment of the plan.** The release of step 4 runs it again before it applies
  anything, so a blocker that appears in between is named there.
- **A git older than `GIT_NO_LAZY_FETCH` still fetches** in a partial clone that lacks an object of the comparison.
- **The card shows the head of each text.** `extractCompaction` keeps the first 8,000 characters of the last
  compaction summary, so neither the card nor the brief carries that summary's closing sections.
- **A text of the old session can imitate a card heading below the state heading.** The caution names that
  heading as the boundary, and the free text below it is unfenced, as in a brief. The tool's lists come ahead
  of the verbatim sections; a verbatim section can still imitate a list that follows it.
- **A plan call still runs one `git diff`,** the `--stat` of `gitState`, whose output the card does not
  print. `gitState` is shared with PLM's frozen copy.
- **A clean old worktree costs a second `git status`,** because `gitState` cannot say whether its own call
  answered.
- **`briefPath` clips a path at 200 characters,** so the card cuts a longer record path of an Autopilot run.
- **The hard cut keeps whole lines, not whole sections.** The question and the covered points come first, and
  on the oversized fixture the state heading stands at about 10,500 characters, so a cut falls into the
  other session's text.
- **On Windows the call is unmeasured.** The release part is ended there through `taskkill`, and `PV8` to
  `PV10` and `PV15` skip, because a shell wrapper does not stand in for `git.exe`.
- **The flow of PLM's frozen copy and of handoff flow 5 is unchanged.** Moving flow 5 onto `plan`, so the
  skill has one plan pass, is open: it re-points `T23` and handoff steps 2 to 4.
- **Every measured request ran at effort `max`**, an environment setting of the measuring machine. The
  effect of a lower effort on the wait was not measured.

**Version: `minor` for the companion** (a new command of its skill script and a new key of its contract),
released through `.github/workflows/release-session-hub.yml`. PLM's tree does not change.
