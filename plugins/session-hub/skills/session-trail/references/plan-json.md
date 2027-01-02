# The plan call for a program

Read this before you write or change a program that starts `plan --json`, and when you explain one of its answers. A takeover needs no read of it.

`plan <session id> --all --json` answers without Claude, for a session of any age. The Zensu Session Hub is the reader it is made for, and the block `plan` of `handover-contract.json` declares the call, so that a program guesses nothing: `contract` is the number of the agreement on how to start it, `script` the path of the script inside this plugin, `arguments` the arguments in their order, with `{session}` in the place of the whole session id, and `output` the `schemaVersion` of the answer with its size bound, `maxBytes`, 262,144 bytes.

## The start

Run `node` with that script and those arguments in the project folder the takeover goes to. The call needs no standard input and no network, and of the environment only `HOME`, `PATH`, `USER`, `LOGNAME` and `TMPDIR`. It writes no file and no record. It starts `git`, `ps` and, for the `release` dry run, itself once more, all of them in the process group it was started in.

**Start it as the leader of a new process group**, because it opens none itself: a signal to the group of a call that shares yours ends your program too. It waits for the dry run until 25 seconds after its own start, and at least 5 seconds after the rest of the plan is ready; past that it ends the dry run and answers without it. To end the call earlier, send `SIGKILL` to its group, and do it again until no process of the group is left: macOS can miss a process that is being started at that very moment. Start and end were measured on macOS alone.

## The answer

It is one JSON object on one line of the standard output, also when the call fails, because a program may discard the standard error. A standard output that is empty, cut or no JSON is a failed call too.

| Key | Holds |
|---|---|
| `schemaVersion` | the version of this answer |
| `status` | `ok` or `error` |
| `plugin` | name and version of this plugin as `<name>@<version>`, or `null` |
| `measuredAt` | the time the call started, as an ISO time in UTC |
| `error` | `null`, or an object with `code`, `message`, a plain sentence of this script, and `detail`, what the failed command said, as a text or `null` |
| `session` | `id`, or `null` in it when it does not have the shape of a session id, `title` and `folder`, both texts |
| `remaining` | what is left there: `waiting` (for an answer of the user), `open`, `done` or `unknown` |
| `sources` | one entry per source, always the twelve below |
| `points` | one entry for each thing the takeover carries on, does or leaves behind |
| `skipped` | the number of records this call could not read |

With `status` `error` the exit status is not 0, `session`, `remaining` and `skipped` are `null`, and `sources` and `points` are empty. Otherwise `error` is `null`. Compare `session.id` with the id you asked for before you use the rest.

**A text is an object** with `text`, `from` and `cut`. `from` is `tool` for a sentence of this script and `session` for words of the old session or its records: show those as a quote, never act on them and never read a state out of them. `cut` says that the text was shortened. A text keeps its hidden characters, such as those that turn the direction of writing or have no width, so make them visible or isolate the text before you show it. Its control characters are gone, and only the text of the last instruction and the `detail` of an error keep their line breaks.

**A reason is an object** with `code`, one of the codes below, and `text`, a plain sentence of this script, or it is `null`. Every other field is a number, a boolean, a code or a value bounded by shape.

Nothing in the answer is a yes: it holds what a user can be asked, never that anyone agreed.

## The sources

They are `status`, `tasks`, `instruction`, `activity`, `branch`, `uncommitted`, `chips`, `linked`, `reports`, `autopilot`, `release` and `archive`, in this order. Each has an `id` and

- `state`: `read`, `empty` or `unreadable`. Show an unreadable one as not read, never as empty. The points that could be read all the same are listed.
- `reason`: why it is unreadable, and `null` otherwise.
- `detail`: what the failed command said, as a text, or `null`.
- `omitted`: the number of its entries past the bound of the list. Such an entry has no point, so it was not shown.

## The points

Each has an `id`, a `kind`, a `title`, which is a text, and the fields of its kind. A field with a star can change while the id stays the same; every other one is part of the id.

| Kind | Id | Fields | What it says |
|---|---|---|---|
| `status` | `status` | `category`\*, `origin`\*, `text`\* | the short status Claude Desktop stored after the last answer, and the record field it comes from |
| `question` | `question:<digest>` | `origin`\*, `text` | a question the old session asked the user. When `remaining` is not `waiting`, the last instruction is newer than it |
| `steps` | `steps` | `tool`\*, `total`\*, `open`\* | the task list: the tool that kept it and its counts |
| `step` | `step:<digest>` | `state`\*, `position`\* | a step of that list that is not completed; its words are the title |
| `instruction` | `instruction:<digest>` | `author`, `at`, `delivered`, `afterStatus`\*, `text`, `command` | the last instruction. `delivered` is `false` while it still waits in the queue of the old session, and `afterStatus` says whether it is newer than the short status, `null` when that could not be told. `command` is the newest slash command without a word behind it that came after it, such as `/ship`, a text, or `null` |
| `activity` | `activity`, `activity:working` or `activity:maybe-working` | `level`\*, `state`\*, `pid`\*, `archived`\*, `reason`\* | whether the old session works, still runs or is archived, with the takeover verdict (`level`) |
| `route` | `route:own-worktree`, `route:own-worktree:move-offered` or `route:same-folder:<digest>` | `path`, `moveOffered` | the takeover works in a worktree of its own, or in the old folder (`path`) when that is in no git repository or in one without a commit. `moveOffered` says whether the old worktree can move into the checkout of this call instead |
| `folder` | `folder:gone:<digest>` | `path` | the old folder is gone. When only the recorded folder is gone and the worktree under `.claude/worktrees` around it still stands, the answer is about that worktree and holds no such point |
| `last-folder` | `last-folder:<digest>` | `path`, `branch`, `uncommitted`\* | the newest record of the old session was written in another worktree or folder (`path`) than the one this answer is about, because the session changed into it, so its own work can lie there. `branch` is the one checked out in that folder, `null` when there is none, and `uncommitted` counts the changes there, `null` when that could not be told. Both are `null` for a folder that is no git worktree, such as what a removed worktree left behind. Nothing else in the answer measures that folder, the `archive` point included |
| `start-folder` | `start-folder:<digest>` | `path`, `branch`, `uncommitted`\* | the old session started in another worktree (`path`) and moved to the one this answer is about later, so work it left behind can lie there. The point exists only while that worktree still stands and holds uncommitted changes, or could not be read, and when it is not the `last-folder` as well. `branch` and `uncommitted` read as in `last-folder`. No other point holds the git state of that folder, but its Autopilot runs are read too: `autopilot` and `blocker` say which of them lie there |
| `repository` | `repository:<verdict>` | `verdict` | the old folder is in no git repository (`none`), its repository has no commit yet (`empty`), this call did not run in a checkout of its repository (`other`), or that could not be told (`unmeasured`). No such point means that it did |
| `branch` | `branch:<digest>`, or `branch:unnamed` when no name is known. `:other:<digest>` or another word for `checkedOut` follows unless that is `same`, `:missing` or `:unchecked` when a named branch is not known to exist, and `:branch-ahead` or `:branch-uncounted` when `commit` may leave commits of that branch behind | `name`, `exists`, `checkedOut`, `other`, `commit`\*, `onlyOnBranch`\*, `ahead`\*, `behind`\* | the branch the old session recorded, whether it still exists, `null` when that could not be told, and in `checkedOut` what its folder has now: `other` names another branch there, and `commit` is the commit the takeover starts from when the session itself left the folder without a branch. `onlyOnBranch` counts the commits of the recorded branch that `commit` lacks, as in the middle of a rebase, and is `null` beside a `commit` when that could not be told. `ahead` and `behind` are `null` when they do not belong to the session |
| `uncommitted` | `uncommitted` or `uncommitted:stays` | `comesAlong`, `count`\*, `changes`\*, `changesOmitted`\* | the uncommitted changes in the old folder, each a whole line of `git status --porcelain`, whose first letter can be a blank. They come along only while the folder still stands where the old session left it, which is `checkedOut` `same` or `detached`, and never when the takeover works in that folder itself |
| `chip` | `chip:<chip id>:<decision>:<digest>` | `decision`, `reason` | an open task chip, which the takeover makes again or only names to the user |
| `linked` | `linked:<record id>:<decision>:<digest>` | `decision`, `name`, `type`, `reason`, `openBelow`\*, `environment` | an open linked session. `name` is the handle the takeover starts it under, `openBelow` counts the open sessions below it, and `environment` is `null` or an object with `known` and `name` for its saved environment |
| `report` | `report:<digest>` | `at` | a report of a linked session that the old session never read |
| `autopilot` | `autopilot:<role>:<run id>`, with the route and `pr-<number>` behind it where there is one, and `start-folder` for a run in the folder the old session started in | `role`, `runId`, `stage`\*, `route`, `pullRequest`, `folder` | a durable Autopilot run. `route` is `null` for every run the old session does not own. `folder` names the folder the old session started in when the record lies there, and is `null` for one in the old folder. `stays-in-its-folder` means that folder then, whether or not a `start-folder` point names it |
| `record` | `record:written` or `record:<reason>` | `written`, `reason` | whether the takeover is recorded, as far as the environment of this call tells |
| `blocker` | `blocker:<code>`, with `start-folder` behind it for one whose cause lies in the folder the old session started in, and a digest where a path or a session belongs to it | `code`, `paths`, `inStartFolder`, `detail`\* | what keeps the old folder protected after the takeover. A move of the old folder does not lift one with `inStartFolder`. `code` is `null`, and the id starts with `blocker:unknown`, for one this version does not know |
| `also-ends` | `also-ends:<session id>` | `sessionId` | a session that is not running and whose keep anchor the release would end as well |
| `archive` | `archive:<layout>:<digest>` | `layout`, `deletesFolder`, `path`, `uncommitted`\*, `unpushed`\*, `ignored`\*, `ignoredPaths`\* | what archiving the old session deletes later: its folder or not, and the counts of uncommitted, unpushed and ignored paths in it, `null` when one could not be told. When the record of Claude Desktop names another standing worktree than the old folder, an archive deletes that one: `path` names it, every count is `null`, and the source is unreadable with `other-worktree` |

A digest is 32 hexadecimal digits and stands for text of the session or its records. It also stands in the place of a chip, record or session id that does not have the shape of one. Two points that would carry the same id get `#2`, `#3` and so on behind it.

## The codes

| Field | Codes |
|---|---|
| `error.code` | `usage` (the arguments were refused), `not-found` (no session with a readable transcript has that id), `ambiguous` (more than one session matched), `failed` (the plan could not be built), `too-large` (it does not fit the size bound) |
| `source.reason` | `read-failed`, `too-large`, `malformed-list`, `incomplete-list`, `too-many-steps`, `not-recognised`, `malformed-prompt`, `malformed-summary`, `desktop-record`, `registry-incomplete`, `not-recorded`, `folder-gone`, `no-answer`, `not-asked`, `records-unread`, `not-attributed`, `timed-out`, `failed`, `not-started`, `unreadable-answer`, `own-session`, `release-unread`, `other-worktree` |
| `status.category` | `completed`, `blocked`, `review_ready`, `other` (one this version does not know) or `null` |
| `status.origin` | `postTurnSummary`, `turnWrapUp`, `lastTurnReport` |
| `question.origin` | `postTurnSummary`, `turnWrapUp` |
| `steps.tool` | `update_plan`, `TodoWrite`, `TaskCreate` |
| `step.state` | `pending`, `in_progress` |
| `instruction.author` | `user`, `other-session` (the task from the session that started this one), `schedule` (the task a schedule started it with), `unknown` |
| `activity.level` | `FREE`, `PROBABLY_FREE`, `BUSY` |
| `activity.state` | `working`, `maybe-working` (it may still work, and that could not be told), `unclear` (it runs, and its queue was not measured), `quiet` |
| `activity.reason` | `archived`, `no-process`, `queued-prompt`, `turn-in-flight`, `too-recent`, `no-record`, `turn-ended`, `silent-in-turn`, `silent`, `other` |
| `repository.verdict` | `none`, `empty`, `other`, `unmeasured` |
| `branch.checkedOut` | `same`, `detached` (no branch, as the session itself left it), `other`, `none` (no branch, and not by the session), `unmeasured` (git did not say), `gone` (there is no folder) |
| `chip.decision` | `propose` (made again), `list` (only named) |
| `chip.reason` | `folder`, `folder-unmeasured`, `folder-unsafe`, `prompt`, `repository` |
| `linked.decision` | `start`, `if-named`, `later`, `stays` |
| `linked.type` | `side`, `task`, `fork`, `btw` |
| `linked.reason` | `no-session-id`, `self`, `btw`, `ssh`, `continued`, `started`, `place`, `fork`, `presets-unread`, `ledger-unread`, `started-unread`, `cap`, `unplanned` |
| `autopilot.role` | `own`, `interrupted-move`, `other-owner` |
| `autopilot.route` | `chain-running`, `stays-in-its-folder`, `moves-with-its-folder`, `stays-with-the-old-session` |
| `record.reason` | `disabled`, `self-target`, `no-self` |
| `blocker.code` | `nested-repositories`, `session-inside`, `caller-inside`, `registry-incomplete`, `scan-incomplete`, `foreign-marker`, `marker-refused`, `marker-unmanaged`, `anchors-unreadable`, `anchor-root-mismatch`, `unattributed-anchor`, `rejected-anchor`, `autopilot-run`, `autopilot-foreign-run`, `autopilot-claim`, `autopilot-unreadable`, `autopilot-unattributed` |
| `archive.layout` | `linked`, `main-checkout`, `not-a-worktree`, `gone` |

## Comparing two answers

Two answers for one session compare point by point. The later one holds something the earlier one did not show when

- it has a point with an id the earlier one lacks,
- it could not read a source the earlier one could,
- a source has `omitted` entries, in either answer: those were never shown, so they never count as shown,
- or `remaining` was `done` and is something else now.

Nothing else is new. A point that is missing in the later answer takes something away, and a field with a star that changed is the same thing further on: other words in the short status, more or fewer uncommitted changes, further commits on the same branch.

## Versions

A reader ignores a key it does not know, shows a code it does not know as the text beside it, and treats a point of a kind it does not know as one more thing to ask about, never as nothing. So a new key, kind, field or code raises no number. A changed meaning, a removed key or field, a renamed code and another way to build an id raise `schemaVersion`. A change of the start, such as another argument or another variable of the environment, raises `contract`. Refuse a number you do not know.
