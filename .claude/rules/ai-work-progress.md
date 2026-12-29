---
paths:
  - "hooks/lib/ai-work-progress-v1.js"
  - "hooks/ai-work-progress.sh"
  - "hooks/lib/hook-environment-v1.js"
  - "hooks/lib/ai-work-capture-v1.js"
  - "tests/structure/ai-work-progress-v1.test.js"
  - "tests/structure/test-ai-work-progress.sh"
  - "tests/structure/fixtures/work-status-vocabulary.v1.json"
  - "docs/ai-work-capture.md"
---

# AI Work Progress Facts (`hooks/lib/ai-work-progress-v1.js`)

**One module owns the reporter.** It holds the event map, the gate, the allow-list, the record, the
order and the detached start. It maps host events to the closed-vocabulary facts of the work-status
contract (`docs/analytics/ai-work-status.md` in zensu-monorepo) and hands them to
`zensu ai-work report --session <key> --batch`. The CLI owns the ids, the queue, the retries and the
sending, so the plugin never keeps a queue. The server derives the state; a fact is a statement of
the session and confirms nothing. What each event sends is the table in
`docs/ai-work-capture.md` §"Automatic progress facts".

**Three callers, and none may be changed by a fault.**

- `main()` of `hooks/lib/hook-dispatch-v1.js` reports `PreToolUse` and `PostToolUse` after it wrote
  its answer, only when that answer has status 0, and never for an `--only` run. A denied call is
  handed over as `denied` and opens no wait.
- `hooks/lib/ai-work-capture-v1.js` reports `SessionStart` (`primer`) and `Stop` (`hook`) before its
  own work, so a slow checkpoint cannot delay the end of the turn.
- `hooks/ai-work-progress.sh` serves `UserPromptSubmit`, `PermissionRequest`, `StopFailure`,
  `Interrupt` and `SessionEnd`. Its shell pre-check is a hand copy of `repositoryAbove` and
  `gitDirectoryIn`: it resolves the directory, walks up to a `.git` that leads to a `HEAD` file and
  starts `node` only when `zensu-ai-work-v1` exists there. A narrower copy loses facts silently, so
  one `AC-012` case runs both over the same layouts. It drains stdin before it leaves, because the
  host counts a broken pipe as a hook error.

Every caller swallows every throw and prints nothing of its own. The wrapper is registered with a
20 s timeout, not 10: `Z80` and `Z87` in `tests/structure/test-zen-mode.sh` hold the number of
`"timeout": 10` entries against two prose carriers.

**When it speaks.** `activeGoal` finds the receipt of the session's capture key in the worktree of
`cwd`, then of `CLAUDE_PROJECT_DIR`, without running git. A receipt that is paused, legacy or not
schema 1, a `.paused` marker, also one without a receipt, a capture directory of another user,
`ZENSU_SESSION_TOKEN` and an `--agent` session report nothing. A headless session reports like an
interactive one.

**The switch.** `hooks.aiWorkProgress` is read with `configHookEnabledStrict`: it decides what leaves
the machine, so an unreadable config file stops the reports. That reader finds the user's file through
`HOME` alone and answers "on" when it finds none, and the dispatcher runs without a shell, so on
Windows it can lack `HOME`. `configEnvironment` therefore fills it from `USERPROFILE` or the account's
home directory; without that the user's `false` would not be seen.

**Which goal a batch reaches.** The CLI is called without a work id, because with one it reads no
receipt and would skip the pause and the host check. A batch can wait 30 s for its predecessor, so
`addressee` reads the receipt again right before each call: the active goal is called without an id, a
goal that a newer one of the same server and account replaced is called with its id, and any other
batch is dropped. `begin` marks the old receipt paused while it runs, so a batch that starts then is
dropped as well; the closing facts of the next event cover the wait, the phases and the turn. The
server and the account are compared as one digest, which the record keeps for those closing facts.

**The allow-list is `FACTS`, and `admit` is the only way out.** `batchLines` rebuilds every fact from
that table, so a field nobody listed cannot travel. The unit case `AC-005 the allow-list holds only
kinds, fields and values of the contract` compares it with
`tests/structure/fixtures/work-status-vocabulary.v1.json`, a hand copy of the contract: when the
contract changes, re-copy the fixture first. An unknown end of a wait is `cancelled`, never a guessed
`denied` or `rejected`. `signal` names `editing` and `delegating` only, because any other activity
would need the command text.

**The step label is the one free text.** `isLabel` admits a single line of letters, digits and plain
punctuation, and refuses links, addresses, long mixed tokens, everything `secret-patterns.js` matches
and the names of the computer and the user. A word with a dot inside goes out only as a version number
or as "e.g." or "i.e.", which keeps file names with an extension and host names in; a file name
without one reads like any other word. A refused label is dropped and the counts still go out.
`keptNames` reads `os.hostname()`, `os.homedir()` and the user variables and never calls
`os.userInfo()`, which asks the directory service and took 5 to 27 ms. `namesMachine` keeps the
computer's name out of a branch, a folder name and the host of an address too. The repository name is
not screened: without it a pull request names nothing.

**Order.** The server folds facts in the order it stores them, so two reports must not overtake each
other. The record keeps the process id of the last runner; the next runner waits for it, at most
30 s, then starts the CLI and waits for that. `ended()` looks for a zombie, in `/proc` on Linux and
through `ps` elsewhere, because an exited runner whose hook process still lives answers
`kill(pid, 0)`. `commit` writes a draft through the descriptor it created, starts the runner and
renames the draft only when the runner has a pid, so a failed start leaves the record as it was. The
record's lock is waited for 25 ms. After that a plan that holds only a `signal` is dropped and every
other plan proceeds without the lock.

**Programs.** `childEnvironment` drops every `GIT_*` variable and every PATH entry that is not
absolute, because the runner works inside the repository: a relative entry would run a `ps`, `git`,
`gh` or `zensu` the repository brings along.

**The clock and the workflow are read inside the lock,** and a stamp at most `aheadMs` (30 s) ahead of
that clock counts as now. Parallel hooks write the record in another order than they read their clocks;
read as old, such a stamp would cancel a wait a question just opened and send a second `signal`. A
stamp further ahead comes from a clock that was set back and counts as old, so it cannot hold a wait or
a signal for good. A workflow state read before the lock could be older than the one a parallel call
just reported, and would announce a round again that has ended.

**A hook never waits for the CLI.** At load 534 to 652 one `report` took 163 to 1,863 ms without any
network call. The runner is detached: driven with Claude Code 2.1.296 and 2.1.333 on macOS, the report
of `SessionEnd` reached a loopback server after the host had exited. The reporter's own part must stay
at or below 50 ms, median of five. `AC-003` asserts that for the CPU time always, and for the wall
time only while the load average is at most twice the number of CPUs. It measures a prompt and an
interrupt in fresh processes, and a tool call inside the dispatcher while a review runs, with a run
log of 210 KB and 40 ledger lines.

**Waits.** One wait is open at a time, as on the server, which keeps the latest request only:
`requestWait` closes the one before it. The server holds an open plan approval beside that until it is
resolved or its session ends, so a plan wait nobody closes would show the person's turn for the rest of
the session. `SessionEnd` sends no `wait_resolved`: the server cancels every open wait of a session
that ended. A call within `siblingMs` (30 s) of a wait request counts as a parallel call and leaves the
wait open; without that window the sibling of a question would cancel it. After it, the next tool call,
prompt or turn end closes the wait. A permission is matched to its call by a digest of the tool name and
the input. `SessionStart` closes a wait and a turn the last process left open.

**Workflow facts are read, never stored as a second truth.** `observeChain` reads the session's own
workflow document through `workflowState` of `hooks/lib/edit-landing-receipt-v1.js`, the canonical
packet through `packetFile` and the ledger through `ledgerState` and `openDefect`, takes no lock and
writes nothing. It distinguishes no chain (`null`, which ends open segments as `interrupted`) from an
unreadable one (`undefined`, which says nothing). Finding titles are never read into a fact.

**A round's numbers are read again on every tool event of the review stage,** and sent when they
differ from `numbers` in the record, because no event marks a complete ledger: a re-review writes its
`parked` and `deferred` lines before the ticket and its `routed` lines after the claim. The `fix`
segment starts with the first `routed` finding that is not fixed. `hooks.reviewConvergence` or
`hooks.autoFix` set to `false` writes no ledger, so only segments go out.

**A round that is given up ends as well.** On the server an open round keeps the review station active,
also after its segment has ended and for every later workflow that reports no round of its own. A round
is therefore announced only while the ledger can be read, and the numbers read then stay in the record:
`giveUpRound` sends them when no reviewer will end the round any more (no chain, a new chain, a new
budget, another goal, a chain that closes before that review). The case `AC-009 no order of workflow
states leaves a phase or an announced round open` runs every order of the states; add a new state
there. Only a consumed review whose ledger can no longer be read, or whose switch was turned off
meanwhile, leaves its round open: its numbers are unknown, and older ones would be a made-up result.

**Only a consumed review counts.** `--chain-done` in place of a review leaves `reviewRound` at 0, and a
`--code-review-done` without a ticket gets one with the prefix `zc_` and round 1
(`_tdd_zero_change_ticket` in `hooks/lib/zensu-tdd-phase.sh`). `observeChain` reads both as no review,
so such a chain sends no numbers of its own and ends its review phase as `interrupted`, never as
`completed`: the server takes a completed review phase as a finished review.

**The round limit.** An Autopilot-bound chain states it as its outcome `max-rounds`. A standalone
document has no outcome field, so `limited` compares `reviewRound` with `hooks.autoFixMaxRounds`, as
`hooks/post-review-tdd-delegate.sh` does; `reviewSettings` is a JS port of
`zensu_autofix_max_rounds` and one `AC-009` case holds the two equal. A limited chain sends
`limitReached` instead of `chainClosed` and ends its review as `failed`, so that nothing reads as
reviewed clean on the word of a ledger the last review never reached.

**The pull-request link** runs in its own detached process after a `Stop`, through
`zensu-vcs.sh --locate-pr`, at most once a minute and, for an unchanged head with a known open pull
request, every five minutes. `merged` and `closed` go out only for the number this session reported
as open, so an old pull request of a reused branch name stays silent. The server keeps one pull
request per work, so the reporter follows one too: when the branch answers a newer open one, it asks
for the known number as well and sends its end before the new link, never after it.
`ZENSU_VCS_NO_PROBE=1` keeps the lookup from contacting a host the driver cannot name.

**No probe for `report`.** An older CLI fails in the detached process. `report` must not join
`REQUIRED` in `hooks/lib/ai-work-preflight-v1.js`: that would refuse capture on zensu-cli 0.22 and
0.23 (`.claude/rules/zensu-cli-floor.md`).

**Coupled sites.** The contract fixture; the event table, the never-sent list and the limits in
`docs/ai-work-capture.md`; the README row in "Data & privacy", which the claims register of
zensu-monorepo cites; the hook row and the key row in `docs/configuration.md`, with the three
places there and the one in `.claude/rules/evidence-report.md` that count the strictly read keys;
`config.example.json`; the prompt-hook paragraph of `docs/architecture.md`; the row in
`tests/structure/test-user-prompt-budget.sh`; `inFlightTasks` in
`hooks/lib/stop-background-wait-v1.js`, which decides whether a `Stop` ends the turn;
`<bash-input>` and the leading reminders, a hand copy of what `hooks/lib/zensu-prompt-origin.sh`
classifies.

**Version: `patch`.** It adds registrations that print nothing and decide nothing, and one config
key. No context record, workflow-state field, strict key set, existing matcher or attestation moves.
The record has its own schema and an unusable one reads as absent.

**Known gaps:**

- The host signals no granted permission, so the wait ends when that tool ends. `PostToolUse` does
  not fire for a failed Bash call, so that wait ends as `cancelled` with a later event.
- Of two permission prompts open together only the later one is followed.
- A standalone chain whose last permitted review finds nothing still reads as limited, because its
  document does not record how that review ended. An outcome field there is a workflow-state schema
  change and therefore a `minor` release (`hooks/lib/zen-anchor-v1.js` names the same gap).
- Nothing goes out while one tool call runs, so the server shows no signal after ten minutes of it.
- A `Stop` that another hook blocks shows the person's turn until the next tool call.
- `Interrupt` exists since Claude Code 2.1.335. Claude Code 2.1.296, 2.1.331 and 2.1.333 ignored an
  unknown event with a warning and kept the other hooks, and `claude plugin validate` of 2.1.296, the
  floor that CI pins, passes with that warning and exit 0. A live `Interrupt` payload was not observed.
- Permission prompts of subagents, MCP elicitations, `TaskCreate` and `TaskUpdate`, and the kinds
  `workspace_state`, `evidence_reported`, `blocked`, `resumed` and `work_ended` are not mapped.
- Findings the workflow never wrote into the ledger are not counted.
- When the lock stays held for more than 25 ms, two events that both report can overwrite each
  other's record. Every fact still goes out, but a wait lost that way is never closed as `cancelled`.
- Each event reports to the goal of its working directory. A session that captures goals in two
  repositories leaves the turn of the first one open until its next event there.
- Windows is unmeasured: the cases that start a process skip there, the zombie check does not run,
  and whether a detached runner outlives the hook is unverified.
- The ports carry `ai-work-capture-v1.js` without this module; its `progress` call is guarded, so a
  generated helper stays silent until the port ships the module.
