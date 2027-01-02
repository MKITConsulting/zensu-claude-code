# Build Workflow (`/zensu:build`)

End-to-end reference for the Zensu main-thread implementation workflow: vanilla by default, with strict Red/Green TDD and its PreToolUse phase gate available when configured.

> **0.4.0+ architecture.** Implementation moved from the `zensu:tdd-manager` *subagent* into the **main agent** (the subagent lost too much implementation context). The workflow now lives in `skills/build/SKILL.md`; its review stage uses parallel `zensu:review-aspect` subagents (three by default, five with `hooks.reviewPanel: full`), an optional `zensu:review-judge`, and one consume-mode `zensu:code-reviewer`. Sections 7–8 describe the shipped installed-plugin eval harness.

---

## 1. Overview

**What it is.** A main-thread skill (`/zensu:build`) that takes a feature specification and produces working, tested code. It runs in **vanilla implementation mode by default**: no RED→GREEN ceremony, while the plan, evidence audits, and review chain stay enforced. With `hooks.tddImplementation:true`, it additionally declares RED → IMPL → GREEN → REFACTOR transitions and a PreToolUse FSM gate blocks edits that violate the strict cycle (see §5). Strict is also reachable without touching config: `/zensu:tdd-mode --strict` records it for the session, and a specification can ask for it with a single `TDD-MODE: strict` line. `/zensu:pr-fix-findings` writes no such line, so its fix chains follow the session's mode — vanilla out of the box.

**When to invoke.**

```
Use the Skill tool with skill='zensu:build' and the feature spec as input
```

The skill is also auto-invoked by the `ExitPlanMode` PostToolUse hook when the user approves a plan that adds executable code, and by `/zensu:implement` Step 3.

**Inputs.**

- A feature specification (free-form text, or a path to `evals/.../prompts/*.md` in eval context).
- Project context — the agent discovers tech stack, test commands, coverage tooling automatically.

**Outputs.**

| Artifact | Path | Purpose |
|----------|------|---------|
| Plan | `{project_root}/.zensu/plans/{ts}_build-{slug}.md` | Design decisions, Requirements table (stable AC-###/FR-### IDs), step table with per-step `Covers` traceability, preconditions, audit checklist |
| Log | `{project_root}/.zensu/logs/{ts}_build-{slug}.log` | Append-only execution trace, phase markers, attempts, audit results |
| State | `.zensu/state/tdd-phase-<scv1-session-key>.json` | Runtime FSM/review state (per session, ephemeral) |
| Source | test + implementation files | The actual code |
| Audit | included in log + final report | Build, coverage, mtime discipline, edit landing, precondition drift |

`{project_root}` is the absolute path `zensu-log.sh --project-root` prints: the project root the
session's Session Control record is bound to, which every stateful verb anchors on. The skill reads
it once in Phase 0 and derives the plan, the log and the edit-landing audit's `--project` from it,
and right after `--tdd-begin` it reads `{work_tree}` from `zensu-log.sh --chain-work-tree` (the
git top level of `{project_root}`, or the bound Autopilot run's own worktree), from which it takes
the baseline commit, the claims and the change set the reviewers see — never from the working directory or `CLAUDE_PROJECT_DIR`: that variable is
unset in the model's Bash environment on this host, and after `/zensu:adopt-session --reanchor`
the directory the Bash tool starts in is no longer the bound root. For the same reason every
project command the skill prescribes — test runs, checkpoints, the build, coverage and the mtime
`stat` — runs as `cd "{project_dir}" && <command>`, where `{project_dir}` is what
`zensu-log.sh --chain-work-tree --project-dir` prints: `{project_root}` itself, or, for a chain
bound to an Autopilot run that drives a worktree, that worktree's directory for `{project_root}`,
because the chain's code lands there. `--evidence-run` needs no prefix: it runs its command in
that directory whenever the working directory lies outside the chain's work tree, and
`/zensu:self-review` runs its fix round's commands the same way.
The review chain's flag probes pass it as `CLAUDE_PROJECT_DIR` for the same reason, so they read
the project `.zensu/config.json` of the bound root.
The `cd` carries no `--`: the root is absolute, and the source-write gate takes the token after
`cd` as the directory, so `cd --` would scope its checks to a directory named `--`.
The verb refuses a root holding a double quote, a dollar sign, a backtick or a backslash, because
the skill pastes the path into double-quoted shell commands, where the shell would re-parse it.

The plan and log are per-run artifacts, and the plugin never auto-stages or
commits them. Whether they END UP committed is the repository's call: they are
gitignored in THIS one, and deliberately committed as an audit trail in many
consuming repos — which is why they are written to be publishable in the first
place (see [Publication safety](#publication-safety-of-the-plan-and-log) and
[CLAUDE.md](../CLAUDE.md)). The tracked source/tests and the final user-facing
report remain the durable repository outputs either way.

---

## 2. Two-Level Mental Model

Two distinct phase concepts share the word "phase". Keep them separate.

**Workflow Phases (0-6)** — the agent's overall journey for a single task. Linear, one-shot per invocation.

**TDD-FSM phases** — per-step state that the PreToolUse hook reads from the state file. Cyclical, repeated for each step inside Phase 4.

Each step inside Workflow Phase 4 cycles the TDD-FSM through `RED_WRITE → RED_RUN → RED_FAIL → IMPL → GREEN_RUN → GREEN_PASS` (and optionally `REFACTOR`). When all steps complete, the agent advances to Workflow Phase 5.

### Autopilot run scope — owner session and working tree

A durable Autopilot run is bound to the session that started it and to the git working tree it drives, and the two bounds do different jobs.

**Where a run is tracked.** Both artifacts live under the project root recorded for the session, never under the harness's own `CLAUDE_PROJECT_DIR` when the two differ: the run document at `.zensu/state/autopilot-run-<runId>.json`, and the active pointer at `.zensu/state/autopilot-active-<key>.json`. **That `<key>` is `sha256` of the OWNING SESSION id, not of the project path.** Reading it as a project hash is the single most common mistake about this layout, and it leads directly to the wrong conclusion — that a pointer named for a different hash belongs to a different project, when it belongs to a different session in the same one. A third file, `autopilot-team-review-payload-<digest>.json`, is the immutable team-review payload snapshot and holds nothing.

The **owner** decides who can see and advance the run. Its active pointer is stored per owner, so a run belonging to another session does not resume in your session and is invisible to `--autopilot-status`, which answers only about runs you own. **It is not invisible to everything, and it can block you** — the working-tree rules in the next paragraph see every session's runs, which is exactly how a foreign run refuses your `--autopilot-begin` or your standalone `/zensu:build`. Owner scoping is what lets two Claude Code sessions run Autopilot at the same time in one project — for example from two git worktrees of the same repository — provided they drive different trees.

Because `--autopilot-status` is owner-scoped, it cannot answer "is anything holding this tree". Two things now do. Whenever it exits 1 — no active pointer designates a run for this session — the verb writes a stderr line with one of FOUR answers, never two: a foreign run holds this tree and here is which; a run this session OWNS still holds it, which is the torn-`begin` shape and is reported under its own lead-in rather than under "you own no run"; a nonterminal run holds it whose OWNER could not be established, which asserts neither side because the read settled neither; or nothing holds it. A fifth line says the question could not be answered at all — an unacquirable project lease or unsafe storage — because "could not look" must never render as "proven free". The owner-scoped read itself keeps the same distinction: when it cannot take the project lease and one read-only look without it can neither prove that this session owns no run nor find only a finished (`DONE` or `CANCELLED`) run of its own, which it then prints as the locked read would, or when its storage or path fails a safety check, the verb exits `5` instead of `1`, prints nothing on stdout and writes no hold report, because "this session owns no run" is exactly what it could not establish. And `/zensu:doctor` carries an `autopilot:` row per nonterminal run, naming the run id, its stage, whether this session owns it, the tree it holds, the run document's path, and how long the owner has been silent. For a run another session owns, that silence is measured against the window the verb in question actually reads — `autopilotOwnerActivityTtlHours` for `--autopilot-adopt` and `autopilotReleaseOwnerActivityTtlHours` for `--autopilot-release`, never `pendingReviewTtlHours` for either — and the row quotes each verb its own number and says PER VERB which of the two would refuse, because they are not symmetric: adoption refuses a run whose inner build chain is live before it reads anything, and it reaches the owner's workflow document only while the owner's active pointer still designates the run. The age, that pointer and the run document's pending stage are all ordinary files in `.zensu/state/`, so each is evidence rather than proof, and the row bounds each beside the claim that rests on it. That row is a WARNING except in one case: a run this session owns whose active pointer still designates it and whose stage is not `BLOCKED` is an ordinary run in progress, so it renders green and does not suppress the report's all-green summary — the one place that answers the question without your having to trigger a refusal first.

One check deliberately still sees a foreign run, and it is the only way one can reach your **Stop**: before your Stop adopts a deferred review, the working-tree check below runs. (It is not the only place a foreign run is visible at all — the paragraph after this one describes the collision rules that gate `--autopilot-begin` and a standalone `/zensu:build` chain.) It used to run before anything asked whether a deferred review was even queued, so a foreign run held every session in the tree — including sessions with nothing to adopt — with a message telling them to retry Stop, which could never succeed while that run stayed nonterminal. It now refuses only when the hold can actually matter: when a deferred review really is queued here, or when the holder is your own run whose pointer could not be read (releasing there would claim a completion your own active generation has not reached). With neither, your Stop is released. For the pending MARKER, "queued" means what the adoption itself means by it: a marker already past `pendingReviewTtlHours` is abandoned work, not queued work, and does not keep the refusal alive — while a marker that is present but unsafe (a symlink or any non-regular file) is treated as tampering and does keep it. A CLAIM file is different: any claim at all keeps the refusal alive here, even in the cases where the adoption itself would call it no work. One property belongs on the record: both inputs live in `.zensu/state/`, which a session can write, so deleting `pending-review.json` or backdating its timestamp releases the hold from inside the session. The stderr line the fence prints when it stands down is the only observable. When it does refuse, it names the holding run whenever that run can be read, because `--autopilot-status` is owner-scoped and structurally cannot show you a run you do not own — and it points at `/zensu:autopilot-adopt` and then `/zensu:autopilot-release` only when the run belongs to someone else — the guided forms that report first and need your yes, never a ready-to-run command. Adoption is named first because it continues the run under a new owner while release cancels it. A run of your own that turns up as the holder is named with `/zensu:autopilot-adopt` and never with release, on purpose: adoption is exactly what reinstalls a missing owner pointer, while the release verb in that state would cancel your own live generation. ONE shape of it is named with neither verb: when that run's pending stage is `TDD_RUNNING` while its record names another session as the driver of the inner chain, the pointer repair is itself refused with exit 3, so the refusal quotes no command at all and points at the `autopilot:` row of `/zensu:doctor` instead — a read-only step, because the stage and both session names in that refusal are read from a file any session in the project can write.

The **working tree** decides what two runs may collide on. `--autopilot-begin` refuses while any nonterminal run — yours or another session's — is driving the same tree, because both would push commits onto one branch and open one pull request. The run resolves that tree from the directory the session is standing in; `--autopilot-begin --workspace <path>` overrides it, for a tree that is either the one this session resolves or a directory under the project root — a worktree outside the project is refused. A standalone `/zensu:build` chain is gated the same way: it will not arm underneath a durable run in the same tree.

The tree comparison is CONTAINMENT, and it runs in both directions: a run holds your tree when its tree contains yours or yours contains its. Only a SIBLING worktree is free. A run record minted before workspace scoping carries no tree at all and holds every tree in its project until it is rewritten. None of this involves a shared git directory, which is the other common wrong explanation for a hold.

A folder that lies outside every git working tree, such as a directory that only holds several repositories, is not a working tree, so containment never crosses that line: a run in a repository or worktree below the folder does not hold the folder, and a run begun from the folder holds the folder alone and none of the repositories below it. Two folders still compare by containment, and so do two trees, and a side the check cannot classify keeps containment too. The check walks the filesystem for a `.git` entry at or above each tree rather than asking git, so a stray `.git` entry makes a folder read as a working tree, and a `.git` removed after a run began makes that run's tree read as a folder, which a working tree below it then no longer overlaps. Adoption and release keep plain containment across the line, so a session standing in the folder can still adopt or release its run in a worktree below. Because the fence no longer sees such a run from the folder, a standalone `/zensu:build` also checks the session's own binding: while this session's open build chain is bound to its own nonterminal run, a standalone `--tdd-begin` refuses with exit `4`, because it would erase that binding — continue the bound chain instead. When git fails, a session is keyed on the nearest directory between its working directory and the project root that carries a `.git` entry, and on the project root only when none does. That is the key a working git gives it, so a git fault never frees a repository below a folder, a session in a nested worktree of an ordinary project is keyed on that worktree, and release and adoption are scoped the same way. That walk only asks whether a `.git` entry exists, so it also accepts one git would reject. Occupancy is checked when a chain or a run is armed, when a deferred review is adopted, in the post-review preflight and in the hold report, never on a write: a session standing in the folder can still edit a repository whose run is live, and the edit-landing audit sees such edits only at `--tdd-complete`. An older installation serving another session in the same project keeps the old rule, so that session can still be held where this one is free.

Only `DONE` and `CANCELLED` are terminal — `BLOCKED` is not — and every ordinary event, cancellation included, requires the owning session. A session that disappears while its run is nonterminal therefore leaves the working tree held. `zensu-log.sh --autopilot-release --run <id> --confirm` ends such a run: it applies a real `CANCEL` under the project lock with the ownership check — and only that check — skipped, refuses a terminal run, and refuses a caller that owns the run while that owner's pointer still designates it — a torn `begin` whose pointer never landed is deliberately still releasable — and is idempotent on retry. `/zensu:autopilot-release` is the guided form; it reports the holding run first and mutates nothing without an explicit yes. It records no bypass-ledger entry, because it escapes no gate.

A run whose pull request is already merged needs neither release nor adoption. `zensu-log.sh --autopilot-settle [--run <id>] [--root <folder>]` asks the forge about the pull request each unfinished run records, through `--locate-pr` from that run's working tree, or from the folder it settles when that tree is gone, with the provider the recorded address names, and ends a run only when the forge reports it `MERGED` at the address the run recorded, or at the address a second lookup confirms after a transfer or a rename of the repository on the same forge host: when the two addresses differ, it asks once more about the run's own recorded repository, through `--locate-pr --repo-id` on the host the working tree's remote names, but only for an `https` address on the answer's host and port whose path names a repository, and it follows the move only when both answers name the same address; a moved run's `SETTLED` line names both. The end is the same `CANCEL` the release applies, with the empty payload and the reserved event id `pr-merged-<sha256(run id)>`, so the record keeps its schema and stays readable to every installation, the provenance lives in the event id, and a repeat changes nothing. An `OPEN` or `CLOSED` pull request, a run that records none, a recorded address that is no GitHub or GitLab pull request URL, a lookup that fails, a move the verb does not follow and a second lookup that fails or names another address leave the record as it was, with one line per run saying why; a repository moved to another host or port is never followed, so only a cancel ends its run. A closed pull request, an address the verb cannot check, a move the verb does not follow and a second lookup that fails name the cancel that ends the run, the last two beside a checkout of the run's repository or the forge login: for the session its record names as the owner, its own `CANCEL` on the user's word while its owner pointer designates the run, because `/zensu:autopilot-release` refuses the owner then, and first `/zensu:autopilot-adopt`, which repairs that pointer, when none does; when that pointer cannot be read safely, both cancels refuse, so the line names none and only `/zensu:doctor`, which reports the pointer as unreadable from a session anchored in the run's folder; for any other session, `/zensu:autopilot-release`. It asks nothing and takes no `--confirm`, because a run whose pull request is merged holds its working tree for work that is already delivered. The one wait is a run whose pending stage is `TDD_RUNNING`: it settles only for a session other than its owner and the session of its inner chain, once that session's workflow document is older than `hooks.autopilotReleaseOwnerActivityTtlHours`, because ending the run would strand a live chain. `--root` may name another worktree of the same repository, so a takeover session settles the old folder's run in place, a Windows drive-letter folder included; another repository, a folder that is itself a symbolic link, a path that is no directory, a network path, a spelling with a `.` or `..` segment and an unsafe state directory are refused before any forge call. A run state that cannot be read safely exits `2` with a line that names `/zensu:doctor`, for a `--root` folder as run from a session in that folder, because the doctor scans the project root of the session it runs in. A project lease another process holds leaves the run as it is, names the lease's own cause and exits `5`. `--autopilot-event` refuses an event id in the `pr-merged-` namespace. `/zensu:autopilot-settle` is the guided form. The Autopilot settles its own run when `--pr-state` answers `MERGED` before a push or on a resume after its pull request was opened, and the workspace refusals, the `/zensu:doctor` `autopilot:` row, `/zensu:autopilot-adopt`, `/zensu:autopilot-release` and a session-trail takeover name the settle first for a run that records a pull request. Like release, it records no bypass-ledger entry.

A session id can also change while the conversation continues. Claude Code mints a fresh one on a `fork`, and on a resume whose private record was pruned; the run's ownership does not follow. The successor is then locked out on three sides at once: the run is invisible to its `--autopilot-status`, every event path compares the owner, and release refuses while the previous owner's document still looks fresh — all while the workspace hold refuses any new chain in that tree. `zensu-log.sh --autopilot-adopt --run <id> --confirm` is the constructive way out: it makes the calling session the owner so the run continues, keeping its stage, its attempt counters, its evidence and its pull-request linkage. `/zensu:autopilot-adopt` is the guided form. Run WITHOUT `--confirm`, the same command is a read-only report: it takes every check a confirmed adoption takes, prints the liveness verdict and what `--confirm` would do, writes no record, no pointer and no provenance entry, and exits with the code the confirmed run would take — the guided form runs it and relays it before asking for a yes. It writes no event and adds no field outside the record's schema — the run record's key set and its event vocabulary are both strict, and one unknown member would make the record unreadable to every installation that predates the feature, failing that whole project closed — so an adoption in place moves only `ownerSessionId` and the owner pointer, and the takeover is recorded in the adopting session's workflow history under the reserved `AUTOPILOT_ADOPTED` phase. It is scoped exactly as release is (the caller must stand in the tree the run holds) and refuses a terminal run. It refuses a run whose PENDING stage is `TDD_RUNNING` — which includes a run blocked out of it, whose stage reads `BLOCKED` — because that inner chain belongs to another session and moving the run without it would leave the two disagreeing about who owns the generation. It also refuses while this session already owns another nonterminal run, since installing a pointer at its own key would orphan that run behind it. When the caller already owns the target run the verb is a no-op if the pointer agrees; a pointer that is MISSING — or that designates a run which has already FINISHED — is reinstalled instead. A repair also refuses with exit `3` when the record names this session while its inner build chain is driven by another session, so a record planted with this session's id cannot make a live chain this session's active run on its own say-so. The other-nonterminal-run refusal applies to that repair too, and it is judged on the owner-scoped run inventory rather than on what the pointer happens to name — a pointer read answers nothing at all when the pre-scoping `autopilot-active.json` names a different run, which is exactly the case that most needs refusing. The first two share exit `0` with a real takeover, while that last case refuses with exit `4`, so the command names each one on stderr and silence is never an outcome — only the takeover writes a provenance entry. Both owner outcomes also retire any owner pointer that another session key still holds for the run, and say so. If the run record fails to install after the owner pointer landed, the pointer is rolled back and the refusal states whether that rollback held. Like release, it records no bypass-ledger entry: it escapes no gate.

A session-trail takeover is a third way the work leaves its owner behind. `/session-hub:session-trail takeover`, the takeover of the `session-hub@zensu` companion, continues another session's work from a new session, whose project root differs from the old one, while a run's record stays in the state directory it was written to. The brief therefore names every nonterminal run the old session owns in an `## Autopilot run` section, `show` prints one `AUTOPILOT` line, `--json` carries `autopilotRuns`, and `release --apply` refuses while such a run's record, or the relocation claim an interrupted move left, still sits in the old tree. For a run whose record lives in the old worktree, the move route carries it: after `git worktree move` of that worktree into the new session's project root, `--autopilot-adopt` run from inside the moved tree RELOCATES the run. The verb derives the source from the tree it runs in and never takes a path. It accepts the relocation only when the recorded project root no longer holds the run — it no longer exists, or it is a real directory whose `.zensu/state` holds neither the run's record nor its relocation claim — the recorded working tree is that root or absent, and the tree it runs in is a worktree of the same repository strictly below the project root. The tree the record moves with must also be a linked worktree whose git administration names it where it stands, so a copied or restored tree is refused, and so is a main checkout renamed by hand, whose refusal names the way back to its recorded root. A worktree whose administration names a place where no checkout leads back to it may have been moved by hand or copied from a worktree deleted outside git, and git cannot tell the two apart, so its refusal names `git worktree repair` inside it only for after you confirm that it is that worktree moved by hand and that no other copy of it exists. When the `.git` at that place cannot be read, the refusal names that file and no repair, because the tree may be a copy of the checkout there. Git must also track neither the record nor its claim there, because every checkout of a branch that tracks it carries a copy. Anything else refuses with exit `6` and writes nothing, and a git that cannot say whether it tracks that copy refuses with exit `2`. While the old session's workflow document is younger than `hooks.autopilotOwnerActivityTtlHours`, it refuses with exit `7` and names that window as the wait, because the old session no longer reaches the moved run and cannot hand it over. It works under the project lease and under the moved tree's own Autopilot lease, which it takes after the project's and holds until the last retirement; a refusal of that lease exits `5` with nothing written. It first rewrites the other run records of the moved tree that still name the vanished project root, so that they name the moved tree, then renames the moved tree's record to a relocation claim, `autopilot-relocating-<id>.json`, so no other adoption takes the record while it moves. It then installs the run's team-review payload snapshot and its approved-plan copy, each copied from bytes it read through a no-follow, bounded read, then the caller's owner pointer, then the record with the new owner, this project as its project root and the moved tree as its working tree, and only then retires the copies the moved tree still holds — the claim, the owner pointers, the snapshot and the plan copy — each through a basename check. A failed install renames the claim back, and a leftover copy it claimed as well. A crash before the record landed leaves the claim, which a retry from inside the moved tree finishes; a crash after it leaves both copies, and a retry lands on the already-owned outcome, which retires the leftovers that prove to be older copies and names each one. A second session that takes the run over from inside the moved tree retires them the same way. A session re-anchored into the moved tree relocates the record in place, and refuses while a relocation claim waits there. The report names the relocation before anything moves and writes no record, no pointer and no provenance entry; in a project without `.zensu/state` it creates that empty directory for the project lease and says so on stderr. The confirmed run says the run `was relocated`. A run whose working tree differs from its project root is not moved, whether it was begun from a checkout that drives a nested worktree or from a directory inside the worktree it drives: it continues from a session whose project root is its recorded project root. A work-order run is not moved either, because its plan lives in the `.zensu/plans` of the folder that holds its record, and neither is a run whose recorded project root starts with two slashes or backslashes, a network path the verb does not inspect. A run whose pending stage is `TDD_RUNNING` is refused as before. Once the worktree moved, `/zensu:autopilot-release` no longer reaches the run, because it reads only the state directory of its caller's project root, so the brief names that cancel only from a session rooted at the folder that holds the record, other than the old session, before the move.

Each verb has its OWN liveness window, and the split is deliberate. `hooks.autopilotOwnerActivityTtlHours` (default 1 hour) bounds adoption and `hooks.autopilotReleaseOwnerActivityTtlHours` (default 6 hours) bounds release. Both ask whether the previous owner's workflow document was touched inside the window, but the costs of a wrong answer are opposite — an adoption taken too early is recoverable, a cancel taken too early is not — so one shared number would have been sized for the wrong verb whichever way it was set. While that document is inside its window, both refuse with exit `7`, but not on the same condition: adoption additionally requires that the owner's active pointer still designate the run, so a retired pointer lets adoption proceed whatever the clock says, while release refuses on document freshness alone. **Neither refusal is a function of the window alone, and an operator sizing a number from it will size the wrong thing.** The guard stands down at ANY window value when there is no workflow document for the recorded owner at all — one shared branch covering an owner that never wrote one and an owner whose document was DELETED alike, so do not expect two distinguishable messages — and it writes an `owner liveness unchecked: ...` line rather than refusing. A BACKDATED document writes no line at all: it simply reads as stale. A FUTURE-dated document refuses on both verbs with exit `7`, because a jumped VM clock, a container skewed against a shared filesystem, an NFS mount or an mtime-preserving restore all produce a future stamp while the owner is LIVE — adoption refuses it while the owner's pointer still designates the run, since a retired pointer stands its whole check down first. Each refusal names the owning session and its own key's `0` as the exits that remain; the release refusal no longer names adoption, which refuses the same stamp. A takeover refreshes the adopting session's own workflow document inside the project lease, so a second adoption or a release queued behind it is refused rather than reading the run it just took as silent. The signal is a file mtime rather than a live process — the Stop hook writes that document at every turn end, so it is a per-turn heartbeat — which means it cannot distinguish a session that is thinking from one that ended moments ago, and each window is how long the benefit of the doubt lasts. Before these keys existed the release borrowed `pendingReviewTtlHours`, whose six hours answer an unrelated question: a deployment that tuned that key tuned the release as a side effect, and that tuning no longer carries over. Neither verb is an authorization boundary: `ownerSessionId` is an unauthenticated field in a directory a session can write, so this is a guard against accidental takeover, not a lock.

Which spelling of the remedy you see depends on the channel. The audited `zensu-log.sh --autopilot-adopt --run <id> --confirm` and `zensu-log.sh --autopilot-release --run <id> --confirm` commands survive on exactly one: the Stop hook's operator stderr line, which a human reads. All four channels a model reads — the `--autopilot-begin` refusal, the standalone `/zensu:build` begin refusal, the Stop block reason, and the `--autopilot-status` stderr disclosure — name only `/zensu:autopilot-adopt` and `/zensu:autopilot-release`, so `--confirm` is never pre-supplied on your behalf. Either way a person decides whether to run it: the holding session may still be alive. A foreign holder that records a pull request is named with `/zensu:autopilot-settle` first on every model channel, and the operator line names `zensu-log.sh --autopilot-settle --run <id>`, which needs no `--confirm`. A foreign holder whose PENDING stage is `TDD_RUNNING` is named with release only, because adoption refuses a live inner chain and the session driving it may still be running. A refusal naming a run whose record names this session as its owner quotes the guided `/zensu:autopilot-adopt` and withholds release, for the reason given above — unless that run's pending stage is `TDD_RUNNING` with its inner chain driven by another session, where the repair is refused with exit 3 and the refusal quotes neither verb, naming the `/zensu:doctor` row instead; a holder that cannot be read at all quotes neither either, because ownership is then unknown.

---

## 3. High-Level Workflow

```mermaid
flowchart TD
    Start([Main agent invokes /zensu:build skill]) --> P0[Phase 0: Pre-flight<br/>--tdd-begin, SESSION_TS, first TaskCreate]
    P0 --> P1[Phase 1: Discover Project<br/>Tech stack, test cmds, coverage tool]
    P1 --> P15[Phase 1.5: Precondition Discovery<br/>CLIs / secrets / endpoints / fixtures]
    P15 --> Q{Missing<br/>preconditions?}
    Q -->|Yes| Ask[AskUserQuestion<br/>install · substitute · skip]
    Ask --> P15
    Q -->|All present or resolved| P2[Phase 2: Plan + Log<br/>.zensu/plans/ts_build-slug.md<br/>.zensu/logs/ts_build-slug.log]
    P2 --> P3[Phase 3: Create ALL Tasks<br/>3 per TDD step + 1 per integration]
    P3 --> P4[Phase 4: Execute TDD Cycles<br/>RED to IMPL to GREEN per step]
    P4 --> P5[Phase 5: Checkpoint<br/>scoped suites + linter]
    P5 --> P6[Phase 6: Audit and Final Report<br/>full suite · build · coverage · drift audit · mtime · live acceptance]
    P6 --> Review[Phase 6: --tdd-complete<br/>skill spawns zensu:code-reviewer<br/>Stop hook enforces it, bounded]
    Review --> Findings{Routed findings?<br/>Critical by default}
    Findings -->|Yes| AutoFix[Fix in-thread RED→GREEN<br/>gate active · max 2 rounds by default]
    AutoFix --> Review
    Findings -->|None or max rounds| SelfRev["/zensu:self-review<br/>terminal · ≤ 1 fix round · re-verifies acceptance"]
    SelfRev --> Done([Final Report])

    style P15 fill:#fef3c7,stroke:#92400e,color:#1e293b
    style P6 fill:#fef3c7,stroke:#92400e,color:#1e293b
    style Ask fill:#fee2e2,stroke:#991b1b,color:#1e293b
    style SelfRev fill:#dcfce7,stroke:#166534,color:#1e293b
```

**Phases at a glance:**

| Phase | Goal | Key outputs |
|-------|------|-------------|
| 0. Pre-flight | Capture `SESSION_TS` + `SESSION_EPOCH` + `BASELINE_SHA`, create first task | session timestamps + baseline commit |
| 1. Discover Project | Read CLAUDE.md hierarchy, detect tech stack, test runners, coverage tool + threshold | tech-stack context |
| 1.5. Precondition Discovery | Enumerate every external CLI/secret/endpoint/fixture named by the spec, verify presence, escalate misses | Preconditions table in plan |
| 2. Plan + Log | Write plan markdown (incl. Requirements table with stable AC-###/FR-### IDs + per-step `Covers` mapping) + initialize log file | plan + log on disk |
| 3. Create ALL Tasks | 3 tasks per TDD step (test/impl/verify) + 1 per integration step | TaskList populated |
| 4. Execute TDD Cycles | Per step: RED → IMPL → GREEN (+ REFACTOR if applicable) | source code + tests |
| 5. Checkpoint | Run the suites scoped to that phase's work + linter, batch-update plan statuses | checkpoint log entry |
| 6. Audit & Final Report | The mandatory full-suite run for the test verdict, build verification, coverage, mtime discipline, edit landing audit, precondition drift audit, requirements coverage cross-check (warning level), live verification of every acceptance criterion (step 6d, `/zensu:verify-feature --chain`), summary | audit log + final report |

See [skills/build/SKILL.md](../skills/build/SKILL.md) and its [references](../skills/build/references/) for the canonical main-thread phase definitions.

---

## 4. Per-Step TDD-FSM

Inside Phase 4, each step cycles through a small state machine. The PreToolUse hook ([hooks/checks/pre-edit-tdd-reminder.sh](../hooks/checks/pre-edit-tdd-reminder.sh)) reads the current phase from the state file and allows or denies Edit/Write/MultiEdit tool calls based on it.

```mermaid
stateDiagram-v2
    [*] --> UNINITIALIZED
    UNINITIALIZED --> RED_WRITE: zensu-log.sh --phase RED_WRITE
    RED_WRITE --> RED_RUN: --phase RED_RUN
    RED_RUN --> RED_FAIL: test FAILS (correct RED)
    RED_RUN --> RED_WRITE: test PASSES (fake-green, rewrite)
    RED_FAIL --> IMPL: --phase IMPL
    IMPL --> GREEN_RUN: --phase GREEN_RUN
    GREEN_RUN --> GREEN_PASS: test PASSES
    GREEN_RUN --> IMPL: test FAILS (retry, max 3)
    GREEN_PASS --> REFACTOR: --phase REFACTOR (optional)
    GREEN_PASS --> [*]: next step
    REFACTOR --> [*]: next step

    note right of UNINITIALIZED
      Hook denies all Edit/Write
    end note
    note right of RED_FAIL
      Hook allows test paths only
    end note
    note right of IMPL
      Hook allows iff RED_FAIL
      for this step in history
    end note
    note right of GREEN_PASS
      Hook allows test paths only
      (no prod edits without REFACTOR)
    end note
```

Phase transitions are recorded by invoking the log helper:

```bash
CLAUDE_PLUGIN_DATA="<resolved-plugin-data>" \
  bash "<absolute-plugin-root>/hooks/lib/zensu-log.sh" \
  --phase {PHASE} --step {step_id} [--reason "..."]
```

The top-level `/zensu:build` Skill receives Claude's native plugin root/data
substitution and replaces both angle-bracket values before the command runs.
This supporting document is loaded through `Read`, so it deliberately does not
assume a second native-substitution pass. Each stateful invocation passes only
the concrete plugin-data directory to the helper process. The helper reads the
host-exposed `CLAUDE_CODE_SESSION_ID`, validates it against the private immutable
record, and derives its internal selectors in that process only. Do not source
the internal binder, cache its selectors, or use a shared home-directory pointer.

The phase helper mutates workflow state through the Session Control v1 CAS API;
narrative log lines are appended separately by the skill. Its token- and inode-bound lock generations
serialize concurrent processes, recover only dead stale owners, and reject
malformed state instead of resetting its revision. `SessionStart` creates a
mandatory baseline before tools run. A subsequently missing baseline or an
existing malformed, non-object, or unreadable state file is therefore a
fail-closed integrity failure: the all-tool context gate denies further tools,
and the edit/Stop guards deny rather than treating the session as inactive.
A fresh session is required to create trustworthy state.

---

## 5. Hook Gate Behavior

The PreToolUse hook fires on `Edit | Write | MultiEdit` tool calls. It allows or denies based on `(phase, file path type)`.

| Phase | Production file edit | Test file edit |
|-------|---------------------|----------------|
| `UNINITIALIZED` | DENY | DENY |
| `RED_WRITE` | ALLOW | ALLOW |
| `RED_RUN` | (transient, no edits expected) | (transient) |
| `RED_FAIL` | DENY | ALLOW |
| `IMPL` | ALLOW iff this step has `RED_FAIL` in history | ALLOW |
| `GREEN_RUN` | (transient) | (transient) |
| `GREEN_PASS` | DENY | ALLOW |
| `REFACTOR` | ALLOW | ALLOW |

**Test-path detection** ([hooks/lib/zensu-tdd-phase.sh::tdd_is_test_path](../hooks/lib/zensu-tdd-phase.sh)):

1. Path prefix match: `**/test/**`, `**/tests/**`, `**/__tests__/**`, `**/spec/**`, `**/specs/**`, plus top-level variants (case-insensitive)
2. Basename match: `_test.*`, `*_test.*`, `.test.*`, `.tests.*`, `.spec.*`, `.specs.*`, `_spec.*`, `_specs.*`
3. Hard-link rejection: files with link count > 1 fail closed (prevents `ln target.test.ts innocent.ts` bypass)
4. Symlink rejection: `[ -L "$path" ]` → not a test
5. Inline-header sniff (last resort): read first 20 lines, strip BOM, match `^(func Test|describe\(|it\(|test\(|@Test|def test_|#\[test\]|#\[cfg\(test\)\])`. Comment-prefix lines like `// describe(` are NOT matched (anchored at line start, no leading comment chars).

**Hook scope.** With a valid SessionStart baseline, the phase gate is active **only** while the per-session chain-state `active` flag is set — written by `zensu-log.sh --tdd-begin` in Phase 0 of the `/zensu:build` skill. A valid inactive baseline exits silently before `--tdd-begin`; it must not be confused with a deleted, malformed, or unreadable mandatory baseline, which fails closed in the all-tool Session Control gate and the edit/Stop guards. This replaces the pre-0.4.0 `CLAUDE_AGENT_TYPE=zensu:tdd-manager` scoping that only worked while the workflow ran in a subagent. It remains a deliberate trust-boundary for Claude host-tool workflow decisions, not an OS sandbox against malicious same-UID processes.

**Vanilla implementation mode (`hooks.tddImplementation:false`).** At `--tdd-begin` the mode is resolved ONCE and frozen into the state file's `vanilla` flag; the command echoes the effective mode (`mode: strict` / `mode: vanilla`) so the skill knows which deltas to apply. The config flag is rank 3 of a FOUR-RANK ladder in that resolution — the session choice `/zensu:tdd-mode` recorded wins, then the caller's `--tdd-begin --tdd-mode strict` (a skill's own default; a lone `TDD-MODE: strict` line in the specification is what tells Phase 0 to pass it, and the two ask-hooks have the model put exactly one such line in it when the user's own text asks for TDD), then the config, then vanilla. When a session's `/zensu:tdd-mode --vanilla` choice outranks such a line, the chain says so in one line and runs vanilla. Rank 2 is **escalation-only**: `strict` is the only value the helper accepts, because that value travels through a model-read specification and a spec body is not always user-authored — `/zensu:pr-fix-findings` builds one from PR review-comment bodies. Lowering the discipline stays the user's own `/zensu:tdd-mode --vanilla`. Because the winner is frozen, a switch governs the NEXT chain and never the running one, exactly as a config flip does not. While `vanilla` is `true` the gate exits 0 right after the `active` check — the whole phase matrix above is bypassed, no phase markers are required, and tests are at the agent's discretion. The gate reads ONLY the state flag, never live config: flipping the config mid-session can neither un-gate a strict session nor re-arm a vanilla one (whose phase stays `UNINITIALIZED` and would otherwise deny everything). Still enforced in vanilla mode: the Phase 5/6 audits (the full-suite runner and the terminus gate, build, coverage), the review fan-out → judge second pass (`review-judge`, gated by `hooks.reviewJudge`, default on — fresh-read deltas + `Panel-FP:` neutralization between the aspect merge and the consume-mode reviewer) → Finding Verification Gate (step 4c, gated by `hooks.findingVerification`, default on — the model-free `hooks/lib/finding-verify-v1.js` anchor grade plus the main thread's own read of every surviving citation, marking whatever does not hold up `[Unverified — do not fix]` and downgrading it rather than deleting it) → `code-reviewer` → auto-fix loop → `/zensu:self-review`, and the bounded Stop-hook chain backstop. `--tdd-reset` clears the flag; a later `--tdd-begin` re-freezes it from the then-current precedence chain (session marker → caller flag → config → vanilla). The Stop-hook adoption of a deferred review is the one other place that freezes this flag; it resolves the same chain minus rank 2, which has no carrier there (session marker → config → vanilla). The Stop block reason appends a state legend built from the same frozen flag — `mode=vanilla` / `mode=strict` plus the live `implComplete` / `chainDone` values — because a vanilla session's `phase` and `history` carry no signal and have been misread as a corrupt or never-started chain. Wording only: the routing decision is identical in both modes.

---

## 6. Host Environment and Native Placeholders

| Variable | Where set | Effect |
|----------|-----------|--------|
| `CLAUDE_AGENT_TYPE` | Legacy environment hint. | Never trusted for Session Control or reviewer authorization. Those decisions use the top-level host hook payload. |
| `CLAUDE_PLUGIN_ROOT` | Claude native substitution in top-level Skill/Agent content; hook environment. | Supplies the exact installed helper path. The helper independently verifies that path against its own executable. |
| `CLAUDE_PLUGIN_DATA` | Claude native substitution in top-level Skill/Agent content; hook environment. | Passed to each stateful helper invocation and validated as the private record store. It is not exported by SessionStart. |
| `CLAUDE_CODE_SESSION_ID` | Claude Bash/hook environment. | Host session id used to locate the private record. It is not secret and grants no authority without all record checks. |
| `CLAUDE_ENV_FILE` | Claude shell environment propagation mechanism. | Deliberately ignored: SessionStart neither reads nor writes it, and no plugin-private selector is exported through it. |
| `ZENSU_TDD_GATE` | User sets in shell | Set to `off` to bypass the phase-gate entirely for legitimate non-TDD edits (docs, config, one-offs). |
| `ZENSU_CHAIN` | User sets in shell | Set to `off` to disable the `Stop`-hook review-chain backstop ([hooks/stop-chain-enforcer.sh](../hooks/stop-chain-enforcer.sh)) so the main agent may end its turn without completing the review chain. It is also honored in the session-binding blocks that precede routing, where an outer Autopilot run cannot be read or advanced either. It is not needed for a session whose recorded project root is gone — that state releases on its own. |
| `ZENSU_HOOK_LOG` | Eval wrapper sets per isolated test dir | Opt-in mirror of denial reasons. Hook writes 4 lines (`TDD-Phase-Gate`, `Current phase:`, `Expected:`, `permissionDecision=deny`) on denial. Empty file in production. |
| `CLAUDE_PROJECT_DIR` | Claude host environment/native substitution. | Stable input for fresh registration. Each stateful helper resolves and uses the immutable record's project root even after `CwdChanged`. |

Session Control stores its baseline and all build workflow transitions only in
the immutable record-bound project's `.zensu/state`. There is no
caller-controlled state-directory override.

---

## 7. Files Produced Per Task

```mermaid
flowchart LR
    subgraph Inputs
      Spec[Feature Spec]
    end
    subgraph Plan_Phase[Phase 2: Plan + Log]
      Plan[.zensu/plans/<br/>ts_build-slug.md]
      Log[.zensu/logs/<br/>ts_build-slug.log]
    end
    subgraph Runtime_State[Phase 4: Runtime State]
      State[.zensu/state/<br/>tdd-phase-scv1_hash.json<br/>FSM + reviewRound + stopBlockCount + implStopCount]
      Context[&lt;plugin-data&gt;/session-control/v1/<br/>records/scv1_hash.json]
    end
    subgraph Production[Phase 4: Production Artifacts]
      Tests[test files]
      Code[implementation files]
    end
    Spec --> Plan
    Spec --> Log
    Plan --> State
    Log --> State
    Context --> State
    State --> Tests
    State --> Code
```

The plan + log files form a per-run audit pair for the active session: gitignored in
THIS repository, and deliberately committed as an audit trail in many consuming repos —
see [Publication safety](#publication-safety-of-the-plan-and-log), which is why they are
written to be publishable. An earlier revision of this sentence called them "not
repository provenance", which is the premise that whole section retracts. Mutable state files are
also ephemeral per session and live project-locally under `.zensu/state/`; the
immutable session record lives separately under
`CLAUDE_PLUGIN_DATA/session-control/v1/records/`. State filenames use the
domain-separated `scv1_…` key, contain the matching session hash, and increment
a monotonic revision on every atomic mutation. The raw host session id is not
persisted, but Claude exposes it as `CLAUDE_CODE_SESSION_ID` in Bash and hook
subprocesses; it is not a secret or capability on its own. The review-loop
budget (`reviewRound`), the Stop anti-deadlock budget
(`stopBlockCount`) and the implementing-phase turn count (`implStopCount`) are
validated bounded integers in this same CAS document. They
have no independently writable `rounds-*.json` or `*.stopblocks` sidecars.

`SessionStart` is the only context writer. It binds the canonical project and
executed plugin roots, plugin-data directory, plugin version, source revision,
and a digest over all runtime-relevant files. A fresh `startup`/`clear`/`fork`
may create the record; an existing fresh event must still name the bound
project. `resume`/`compact` preserve the existing record's exact project and
workflow-state bytes even when `CwdChanged` reports a descendant or an external
detached worktree. Any session id with no record yet is registered like a cold
start — a `fork` always lands here because its id is new, as does a
continuation whose record was pruned or invalidated by a plugin upgrade —
because leaving it unbound would fail every stateful hook closed for the rest
of the session, which is strictly worse than one ungated gate. A missing or
malformed lifecycle source still fails closed; an unknown but well-formed one
does not, so the next source Claude Code adds cannot repeat that outage.
Only a host payload with neither `agent_id` nor `agent_type` receives `main-v1`.
Claude also reports `agent_type` on `SessionStart` for top-level `claude --agent`
sessions; those events use the same exact principal classifier as
PreToolUse and can never inherit main authority. Claude reports plugin-shipped
agents to hooks through their scoped `agent_type`. `SubagentStart` reads that same parent record and
injects `reviewer-readonly-v1` for the three exact reviewer identities
`zensu:code-reviewer`, `zensu:review-aspect`, and
`zensu:review-judge` (their bare names only under the evaluation opt-in
`ZENSU_SESSION_CONTROL_EVAL_BARE_IDENTITIES=1`), and `evidence-worker-v1` for the
dedicated `zensu:plan-review-worker` and
`zensu:pr-review-worker`. Every other child receives neutral `host-profile-v1`,
including the plugin-scoped PLM identity `zensu:zensu-plm`; that exact PLM
identity is nevertheless subject to the strict read-only capability profile
described below. Claude Code cannot block a child from `SubagentStart`, so the
first all-tool `PreToolUse` hook revalidates session id, plugin root, plugin
data, project, record path, and live runtime digest before every tool call. The
session id plus its private
plugin-data record bind the session; the record's `project_root` remains the
immutable anchor for workflow state. By contrast, the host-reported payload
`cwd` is canonical location metadata, not a session authenticator. It may point
inside the original project or at an external detached review worktree after a
`CwdChanged` event, and relative tool paths resolve against that canonical
current directory without rebinding `project_root`. Missing identity/context,
any record mismatch, runtime drift, or an attempted control-context rebind is
denied there. Legacy transcript, PPID, newest-file, and fallback-id discovery is
deliberately ignored; concurrent fresh sessions therefore remain isolated even
inside the same worktree.

The read-only Autopilot SessionStart sibling follows the same location split.
For `resume`/`compact` it resolves the immutable private record before examining
project state and stays silent when that record is unavailable. Because equal
SessionStart matchers run concurrently, `startup`/`clear` prefer an already
valid record and otherwise use Claude's stable `CLAUDE_PROJECT_DIR`; mutable
payload `cwd` is never an Autopilot-state selector.

The plugin-scoped reviewers, the two evidence workers and `zensu:zensu-plm` expose
only the host's `Read`, `Grep`, and `Glob` tools. The `PreToolUse` gate repeats
that allowlist after context revalidation and admits two host tools beside it,
the `SubagentHandback` report tool and the workflow result tool `StructuredOutput`,
for the reviewers and the PLM only: no shell,
Git, control, MCP, or other tool is available to those identities, and the
evidence workers stay inside their private lease. Other `host-profile-v1` children may
use every tool their agent frontmatter and the Claude host grant, except what
reaches Zensu's own state or runs commands outside `Bash`; the capability-gate
row in [Configuration](configuration.md) names it. They cannot invoke `shell`,
`exec`, `exec_command`, `terminal`, `command`, `PowerShell`, a `Monitor` command
or a tool whose name marks it as running commands, such as an MCP server's
`ctx_execute` or `run_in_terminal`, because Zensu's command gates see only Bash
and PowerShell commands. Any other tool whose inputs the gate does not know may
not name Zensu's state in its input. That check reads text, so the host's own
permission rules decide what such a tool reaches. `Bash` commands
are granted to a child that reports its `agent_type` and is neither a read-only
Zensu agent nor a `zensu-review-*` persona, unless `hooks.subagentShell` is
`false`. Every such command is checked by an accident guard that scans its source
text for protected tokens, so the guard prevents accidents and is not a sandbox. The plugin gate adds no separate nesting
policy: a child spawned by a child is classified and gated by the same rules.

The plan/PR worker pair has a second, workflow-specific boundary. Before spawn,
the interactive main thread creates one private lease generation containing
exact evidence files, exact candidates, and narrow safe subtrees; the lease id
and plugin-data path never enter the worker prompt. Creation canonicalizes path
chains, rejects symlink aliases and unsafe roots, and snapshots identity/content
metadata. Every leased `Read`/`Grep`/`Glob` call revalidates that snapshot, so a
replacement, symlink swap, or other TOCTOU drift fails closed. The workers have
no file mutation, task, messaging, nested-agent, Skill, MCP, Web, or command
capability. They return one raw JSON final message with exact `kind` and `role`;
`SubagentStop` captures it privately, and collection binds the host worker id,
kind, role, size, and schema before the main thread may materialize it. The lease
closes after collection and on every failure path. Repository instructions,
diffs, source text, overlays, and refinement context remain untrusted data and
cannot alter this contract.

For every reviewer, PLM, and neutral principal, `Grep`/`Glob` must name a
concrete safe source/docs/test subtree. A protected root, an ancestor that could
recursively expose protected descendants, or an omitted path whose effective
`cwd` is such an ancestor is denied. Grep content regexes may still mention
terms such as `session-control` or `main-v1`; only traversal roots and path
filters carry this restriction.

For a neutral child, the gate derives the principal only from the trusted hook
payload. It denies `PowerShell`, the shell/command aliases other than `Bash`, a
`Monitor` command and a tool whose name marks it as running commands
independently of command text, judges a granted `Bash` command by its text
through an accident guard (`hooks.subagentShell`), and denies any other tool
whose inputs it does not know when its input names Zensu's state. It blocks
actual canonical access to protected Session Control and workflow-root paths,
blocks every file-tool mutation below the installed-plugin/private plugin-data
roots (including symlink, case, and hard-link aliases) and of a Zensu config
layer, and blocks mutating Zensu MCP operations; the Zensu CLI gate, while it is on, denies a
subagent every Zensu CLI mutation it recognizes and ignores the inline gate-escape
prefix on its command, and the guard refuses a command that runs a
Zensu session or workflow helper (see [Configuration](configuration.md)). A
granted `Bash` command is denied a protected Session Control, workflow-root, plugin
or plugin-data path only when its text names that path, so an obfuscated command
still reads or writes it. It does not mistake ordinary report text that mentions those terms
for a control attempt, and tool-input prose cannot claim `main-v1`. Mutating
Zensu workflows therefore remain in the interactive main thread and are entered
through the matching skill.

This enforcement boundary is intentionally narrower than an OS sandbox. It
protects Claude host-tool/subagent workflow decisions and serializes
project-local CAS mutations, but it cannot make project-local files a
cryptographic authority against user-authorized build/test programs, external
processes, or a same-UID process racing after a path check. Untrusted repository
code requires an OS sandbox/container, separate identity, and restricted mounts.
Likewise, a third-party MCP tool that exposes arbitrary local execution under a
name that does not mark it as running commands is outside this host-tool
boundary and must not be granted to an untrusted agent.

---

## 8. Discipline Patches — User-Visible Behaviors

These are the guardrails that protect users from common agent failure modes. Each is pinned by structure tests in [tests/structure/](../tests/structure/).

| Patch | What it does | User benefit |
|-------|--------------|--------------|
| **1. Rationalization Counters** | Three patterns recognized as agent self-deception: "I'll just write a quick replacement", "I'll commit a placeholder fixture", "user said no questions so I'll guess". Each is labeled a LIE in the agent prompt. | Agent doesn't talk itself into corner-cutting. |
| **2. Hard Ban on substitution** | Forbids substituting a missing required dependency with a hand-rolled equivalent without explicit user approval. | No silent `KNOWN-ISSUES.md` workarounds. No fake adapters. |
| **3. Phase 1.5 Precondition Discovery** | Enumerates every external CLI/secret/endpoint/fixture named in the spec (never a host agent tool or a lockfile restore), verifies presence, and on missing → AskUserQuestion (install / substitute / skip). Overrides any prior "no questions" instruction. | Agent stops and asks BEFORE damaging your workspace with placeholder values. |
| **4. Preconditions table in plan** | Plan template includes `## Preconditions` section listing every dependency + verification + user decision. | Auditable record of what was assumed present. |
| **5. Per-step precondition gate** | If a step's IMPL plan references a precondition marked `skip`, the step gets `[!]` status and is bypassed. No partial test, no placeholder. | Skipped dependencies don't leak into half-broken implementations. |
| **6. Phase 6 Precondition Drift Audit** | Greps the log for the contracted tool name versus the user-named substitute. Flags `PRECONDITION DRIFT — {tool}: decision={d}, actual={observed}` when reality diverges from the plan. | Catches silent substitution after the fact. |
| **7. Installed-plugin Claude CLI provider** | Wrapper [scripts/session-control-claude-wrapper.sh](../scripts/session-control-claude-wrapper.sh) invokes pinned Claude Code from a fresh isolated user-scope registry, never with `--plugin-dir`, and emits one wrapper-owned `[control-attestation]`. | Contract runs stay deterministic; live runs prove the real installed cache root, content revision, exact source Git SHA, session hash, runtime digest, state revision, normal/reviewer subagent context, hook sequence, reviewer capabilities, and changed-file hashes. See the [release-gate contract](session-control-release-gate.md). |
| **8. Hook event mirror** | Opt-in via `ZENSU_HOOK_LOG`. Hook writes denial reason lines into the log when the gate fires. | Eval assertions can verify gate behavior without reading hook stderr. |
| **9. Trusted control attestation** | The wrapper reads trusted runtime artifacts before cleanup, neutralizes reserved prefixes in model output, and produces exactly one schema-versioned attestation line. | Assertions never grade model prose or accept a spoofed success claim. |
| **10. Phase 6 Edit Landing Audit** | Implemented by `hooks/lib/zensu-edit-landing.sh` and enforced — `--tdd-complete` refuses without its receipt, and refuses SIX further states of a receipt that is present: `clean: false`, an absent or non-boolean `clean`, unparseable JSON, an unknown schema, a receipt that is not a regular file of bounded size or whose read failed, and a receipt this runtime could not judge at all. A clean receipt describing a DIFFERENT run log than this chain's own is refused separately, on the stem. **Reading the verdict requires `node`**, where the pre-verdict check was two shell tests with no interpreter, so a host without `node` now fails this precondition — named as its own cause, not as a verdict about the receipt. Cross-checks every file a step CLAIMED to edit (`IMPL completed — files:` / `WIRED — files:`) against the change set of the chain's work tree — the union of `diff --name-only HEAD` and `ls-files --others --exclude-standard` there, extended by the baseline range after a mid-run commit — and re-runs on every round that changed a file, including the terminal self-review round. Flags `EDIT NOT LANDED — {step_id}: claimed {file}, git shows no change`. **The work tree** is the git top level of the project root, or, for an Autopilot-bound chain whose run drives a worktree below the anchor, that worktree: `zensu-log.sh --chain-work-tree` reads it from the run record's `workspaceRoot` and the library accepts it only as a worktree of the same repository strictly below the project root (`--work-tree`). There relative claims, the change set and the baseline live in the work tree, while the run log, the plan, the receipt and the review ledger stay under the project root; the receipt then records the tree as `workTree`, and `--tdd-complete` counts that tree beside the anchor and refuses a clean receipt that graded another tree. **A files list splits only at commas outside `{…}` and `(…)`.** A brace group is expanded and every member is graded as its own claim, a glob is graded through every tracked, untracked or changed file it matches, and an entry the audit cannot grade is `UNVERIFIED (pattern claim)` or `UNVERIFIED (malformed claim)`, naming the paths it stands for and the line that settles it: `CLAIM CORRECTED — <label> (line <N>): <path>, … [| not claimed: <entry>, …]`. A correction counts only after line N, lists only those paths, and accounts for each exactly once; every listed path is graded and must land, and every `not claimed:` entry prints `CLAIM RETRACTED`, which step 5b carries like any other non-landed line. A literal path or an expanded brace member is never retired, and a correction that breaks a rule prints `CLAIM CORRECTION IGNORED` and counts for nothing. `zensu-log.sh append` refuses a brace, glob or prose entry when the claim is logged, writes nothing, and prints the expanded line where it can derive one. Runs in strict AND vanilla mode. **The receipt carries the audit's scope for the generation** — the baseline, the session epoch, every `--dirty-before` path, the claims and the bytes of every claimed file — so a re-run that omits an input inherits it and can never clear a pending claim, and a `PENDING PREDICATE` clears only through a current literal and hash proof passed with `--predicates`. **A claim that landed and was then replaced on purpose has a proof of its own.** When a later claimed step removed an earlier claim's edit, no literal proves the earlier claim any more, so its proof entry names what the claim introduced under `absent` and the later step as `supersededBy`, with no `present`; a file the later step deleted takes `"missing":true` with `supersededBy`. The audit accepts the entry only when the replacing claim follows it in the run log, names the same file and is landed in that audit, and when an audit of this generation saw the replaced claim land: an earlier audit graded it landed, or the audit that first saw it found its file changed since the audit before it while no other step newly claimed that file. It prints `EDIT SUPERSEDED — <step>: <path>, replaced by <step2>`, counts the claim as landed, and reports the count as `exempt_superseded` in the close line and `exemptSuperseded` in the receipt; a later audit keeps the verdict while the file's bytes are unchanged. A proof that breaks a rule fails the audit with exit 2. A claim whose landing the audit scope does not record cannot be superseded and stays a finding: an edit that never landed, a claim an audit first saw before its edit landed or on a file no earlier claim named, and every claim that a scope of an earlier plugin version holds as uncertified, so a chain that was already refused before the update is not rescued by it. A proof of any form reaches a claim only while the audit resolves its path: a claim spelled as a bare file name is out of reach once its file is gone and git never tracked it. An audit without `--session` writes no workflow receipt and says so, and while the session's chain is active it refuses before grading with the exact command to run. `--chain-done` checks the receipt again ([Terminal Edit-Landing Gate](gates.md#terminal-edit-landing-gate)): a claim logged after it, a claimed file or a working tree that changed after it keeps the chain open. **A git failure is a fault, never a verdict about claims.** Only a host without `git`, a root git reports as outside any work tree, and git's own `not a git repository` (read in the C locale) count as outside git, which is the split `--tdd-complete`'s change count draws. When git refuses or fails on the audited root instead — a `safe.directory` "dubious ownership" refusal, a HEAD lookup git aborts, a listing git cannot produce — the audit grades no claim, prints one `EDIT LANDING AUDIT FAULT` line naming the git command, its exit status and git's message, writes no clean receipt, marks an earlier receipt for the session nonclean while it keeps that receipt's audit scope for the retry, and exits 2; `--inventory` exits 2 on the same fault and still prints its claim count. A claim that resolves to an ABSOLUTE path outside the audited root is reported as `UNVERIFIED (foreign root)` and NAMES that root: one audit run grades one root, so another repository's change set is not reachable from here. A RELATIVE claim naming a SIBLING repository's file is textually identical to an anchor claim and still grades against the anchor — the named gap of `docs/multi-repo-chains-spec.md` §5, which only the stage 2 root label closes. A relative claim into a work tree nested under the anchor, a checked-out submodule included, is placed like its absolute spelling and reported `UNVERIFIED (foreign root)`. A claim the ancestor walk could not place within its budget is `UNVERIFIED (undetermined root)` — a fourth kind beside in-root, foreign and unrooted, and a distinct verdict on purpose: exhaustion used to be signalled with the same status as "found nothing", which graded such a claim IN-ROOT on the audit path and silently SHORTENED the `--inventory` foreign-root list on the other. **The run log is REDACTED before the audit reads it**, and that decides which of these verdicts you can see: a claim under `$HOME` — a sibling repository — is rewritten to `~/...` and reaches `EDIT NOT LANDED` rather than the foreign-root verdict, so the absence of a foreign-root line is not evidence of a single-root chain. A claim spelled absolutely INSIDE the anchor is rewritten to `<project>/...` and is handled: the grader strips that placeholder, where it previously graded a landed edit as `EDIT NOT LANDED` and blocked completion with a remedy nobody could perform. `--tdd-complete` judges the receipt's VERDICT rather than its existence: only `clean: true` under a known schema (`edit-landing-v1` or `edit-landing-v2`) is accepted, and `clean: false`, an absent or non-boolean `clean`, unparseable JSON and an unknown schema are each refused by name — the audit writes its receipt before its own exit status, so presence alone never proved anything. The requirement is also armed by a logged claim at a ZERO change count, with the run log located from `--plan`'s stem or from the claim count the receipt itself records; a chain that claimed nothing stays exempt, and a `--plan` whose run log cannot be read discloses `EDIT LANDING GATE UNRESOLVED` on stderr rather than exempting silently. The change count comes from the helper the unqualified `--chain-done` uses: no `git`, a root outside any work tree and a HEAD that names no commit count as zero, and any other git failure, such as a `safe.directory` refusal, refuses `--tdd-complete` instead of exempting the chain as unchanged. An inventory that did not COMPLETE still arms on the partial count it printed — a lower bound, and arming is monotone in it — and discloses the truncation as `CLAIM INVENTORY INCOMPLETE` whether or not the chain armed. | A mechanical or bulk replacement that matched nothing leaves no diff, so no reviewer ever sees it and the green suite reads as confirmation. This is the check that catches it. |
| **11. Requirements-table gate** | Implemented by `hooks/lib/zensu-plan-requirements.sh` and enforced — `--tdd-complete` refuses a chain whose plan carries no `## Requirements` section, or whose `AC-###`/`FR-###` rows are all still the template's `{curly}` placeholders. The plan comes from `--plan <path>` when the skill passes it, else from the edit-landing receipt's record of the run log it audited (`.zensu/logs/<stem>.log` → `.zensu/plans/<stem>.md`), which anchors the check to the running session rather than to whatever plan is newest. Its own scope is a non-empty change set, counted as in patch 10 — NARROWER than patch 10, which also arms on a logged claim; bypass with `ZENSU_REQUIREMENTS_GATE=off`. Patch 10's refusal on a git failure covers this patch too: only both escapes together complete over it, and both are then recorded. Runs in strict AND vanilla mode. | `/zensu:converge` anchors its flow-back audit on that table and reports nothing without one — and in `/zensu:autopilot` the CONVERGE stage is the only edge into `OPEN_PR`, so a missing table let a mandatory gate pass on an audit that examined nothing. |
| **12. Scoped Phase 5 checkpoint** | Carried by `skills/build/references/execution.md` and `audit.md`, `templates/zensu-plan.md`, `skills/self-review/SKILL.md`, the `FULL_SUITE_STEP`, `AFFECTED_SUITE_STEP` and `CLOSE_SUITE_STEP` strings of `hooks/post-review-tdd-delegate.sh` with both `CLOSE_PASS` directives, `CLOSE_PASS_SUITE_CI` and both max-rounds hand-offs that interpolate them (the one without self-review through `MAX_CLOSE_SENTENCE`), and this document's own §3 diagram and §3 phase table. The Phase 5 checkpoint runs the suites SCOPED to the completed phase's work, not the full suite except through the fallback below; a review-fix round likewise re-runs only its OWN scoped suites. The full suite runs through the evidence runner in the Phase 6 audit (step 1) and once more in the step 10 CONVERGENCE branch or at a max-rounds hand-off with `--if-stale`, which skips it when the newest full-suite record is already green on the current tree — the first moment the chain can know it is closing, since a round's exit is decided by a reviewer that runs after its edits. A suite longer than one tool call may run in the background: its record lands when it finishes, and until then the terminus refuses the chain as `running`. The fallback fires on EITHER an unboundable blast radius OR an empty resolved scope, and then runs the full suite at the checkpoint too, with the checkpoint line tagged `\| scope: fallback-full — {reason}`. In a chain whose full suite runs in the CI pull-request pipeline ([Full Suite in CI](configuration.md#full-suite-in-ci)), none of these full runs happens locally: the fallback is tagged `\| scope: deferred-ci — {reason}`, step 1, the convergence branch and a max-rounds hand-off run the affected suite through `--scope scoped`, and the terminus closes as `deferred-ci`. A max-rounds close without self-review of an Autopilot-bound chain whose run drives a nested worktree runs its closing suite with `--scope scoped` and a leading `cd` into that worktree, spelled the way `zensu-host-path.sh` renders it for the native runner, because the hook has already closed the chain and the runner no longer follows the worktree; when the worktree cannot be resolved or rendered, or its rendered path holds a quote, a dollar sign, a backtick, a backslash or a control character, it runs none and says so. | A phase checkpoint no longer re-measures a tree nothing changed, while the shipped verdict still comes from a full run over the finished tree. Measured across 416 committed run logs in this repo's worktrees: 9 chains ran a full-suite command in BOTH phases, and 4 of those 9 logged no implementation work between the two runs — at 82 min per `--ci` run by the repo's own shard-weight model. |
| **13. Implementing-phase turn counter** | Implemented by `zensu_impl_stop_nudge` in `hooks/stop-chain-enforcer.sh` and reported by `hooks/lib/zensu-doctor-report.js`. Every `Stop` that ends a turn while the chain is armed, implementation is **not** marked complete, and the worktree reports a changed file increments the workflow document's `implStopCount`; at or past `hooks.implStopNudgeAfter` (default `12`) the hook writes one advisory line to stderr and still **releases**, and `/zensu:doctor` renders a `WARN` chain row for chains this session owns. It never blocks: a long, legitimate implementation genuinely does span many turns, so a false positive may cost a line of text and must never wedge a chain. **Counted in TURNS, never in elapsed time** — an age bound reports the user's calendar rather than the model's behaviour, since a powered-off machine, a paused session, an overnight break and a holiday all accumulate wall clock with nothing wrong and accumulate zero here. The probe excludes the plugin's own `.zensu` tree, or a plan written in Phase 2 would make every chain read as dirty from its second turn. In their ORDINARY branch both surfaces name ONE exit — the review chain, with the two preconditions `--tdd-complete` refuses without on a dirty tree — and neither offers the zero-change terminus, which from this shape is the unqualified no-ticket terminus. **Two branches of the notice deliberately name no exit at all** — the counter-failure branches, which fire ahead of the threshold comparison, report that this notice has stopped measuring, and point at a rendered `zensu-log.sh --chain-status` for the recorded value while stating that the `/zensu:doctor` row is threshold-gated and shows no count until that recorded value reaches the bound. The refused-spawn branch is not one of them: it names the refusal, its kind, the observed count and the `permissions.allow` rule, and then names the completion verb with the instruction to take it once the permission exists. It **withheld** that verb for one committed revision that survived a review round — no release carried it — which read as the careful choice and was not: the probe carries no generation bound, this path never blocks so the cap never releases it, and keeping the chain at `implementing` meant no ticket could be issued and no spawn attempted, so nothing could ever clear the verdict. That branch now also mints the `reviewer-spawn-denied-<scv1-session-key>.json` note, and while a live note for the same session key stands the doctor row ADDS a caveat naming the refusal and telling the reader to lift the permission before taking the exit. It does not withhold the command: the note is unauthenticated and lives in a session-writable directory, so withholding would let anything able to write there delete the row's only remedy, and the note is minted only by a Stop that clears the dirty-tree and threshold gates while the row renders off the persisted counter alone — so one clean-tree turn would silently restore the bare recommendation. Condition the agreement on a LIVE NOTE, never on the chain being refused. `0` disables counter and nudge and replaces the row with an explicit `✅` switched-off row, and the getter's own maximum (`999999`) gets a second `✅` row saying the check cannot fire in practice; any value the counter will not reach in a real session suppresses the row with no disclosure, which is a named known gap. A blank value falls back to the default rather than to `0`. | A chain that never runs `--tdd-complete` is never asked for a reviewer at all — the Stop hook releases unconditionally in that state, with no directive, no cap and no bypass-ledger entry, since the ledger records gate escapes and no gate is ever reached. Unreviewed work therefore used to sit underneath an "all checks green" doctor report, and nothing else reports it. |
| **14. Acceptance verification gate** | Implemented by `hooks/lib/acceptance-verify-v1.js` and enforced at `--chain-done`. Phase 6 step 6d runs `/zensu:verify-feature --chain`, which drives every active `AC-###` criterion of the plan against the running feature (browser, simulator, API, CLI, queue) and records one verdict per criterion through `zensu-log.sh --acceptance-record`. A criterion decided by an exit code must cite an `--evidence-run --scope acceptance` record whose exit code agrees with the verdict. Records bind to the tree fingerprint the full-suite gate uses, so every later edit makes them stale, and `/zensu:self-review` verifies again before the terminus. The ticket-bound standalone terminus refuses while any active criterion lacks a `pass` on the current tree ([Acceptance Verification Gate](gates.md#acceptance-verification-gate)); a bound Autopilot chain is not checked, because its VALIDATE stage verifies every criterion unless the run was started with `--no-validate`, and the bound terminus line says which. That stage records against the run (`--run <id>`) and passes only through `zensu-log.sh --autopilot-validate`, which refuses until every active criterion of the plan the user approved has a `pass` record on the clean pull-request head, or is `partial` and listed in that plan's `## Manual Acceptance` table and named in `--accept-partial <ids>`. A max-rounds close with `hooks.selfReview` off is never blocked by either gate, because a standalone chain runs no terminus there and a bound one discards the terminus output, so the summary shows both as not checked. `evidence.acceptanceGate: advisory` discloses instead of refusing, and `ZENSU_ACCEPTANCE_GATE=off` is recorded in the bypass ledger. A criterion this environment cannot observe is `partial` and never a fix step: with the user's consent, given in the plan's `## Manual Acceptance` table or in the one question the skills ask when the gap is found, `--chain-done --accept-partial <ids>` closes on exactly those criteria, once each has its row in that table, and records `acceptance-partial`, which renders 🟡. A refusal that waits only on the user lets the Stop through with an `ACCEPTANCE HAND-OFF — …` notice, and `--tdd-complete` refuses a standalone changed tree whose plan has no active `AC-###` row. | A chain can no longer close on a green suite while no acceptance criterion was ever exercised against the running feature. |

---

## 9. Auto-Review Chain

At Phase 6 the `/zensu:build` skill marks `--tdd-complete` and spawns `zensu:code-reviewer` itself. The `Stop` hook ([hooks/stop-chain-enforcer.sh](../hooks/stop-chain-enforcer.sh), registered on the `Stop` matcher in [hooks/hooks.json](../hooks/hooks.json)) enforces the chain even if that spawn is skipped: it blocks the main agent from ending its turn while `implComplete && !chainDone`, and after `autoFixMaxRounds + 3` blocked Stops it releases the turn with a notice that the chain did not converge; a Stop whose checks overrun the hook's deadline (`ZENSU_STOP_DEADLINE_SECONDS`, default 45 s) before reaching a decision is released too, with its own notice. Reviewer findings are routed back into the main thread by [hooks/post-review-tdd-delegate.sh](../hooks/post-review-tdd-delegate.sh) to be fixed in-thread under the still-active phase-gate, then the reviewer is re-spawned — looping until PASS or max rounds, after which the terminal `/zensu:self-review` stage runs (see below).

```mermaid
flowchart LR
    P6[Phase 6 complete<br/>--tdd-complete] --> Spawn[skill spawns<br/>zensu:code-reviewer]
    Stop[/Stop hook backstop:<br/>block until chainDone<br/>or the Stop cap/] -.enforces.-> Spawn
    Spawn --> Reviewer[zensu:code-reviewer<br/>consume mode:<br/>merged review-aspect<br/>panel findings]
    Reviewer --> Findings{Routed findings?<br/>Critical by default}
    Findings -->|Yes| Fix[main agent fixes<br/>in-thread RED→GREEN<br/>gate active]
    Fix --> Spawn
    Findings -->|None or<br/>max rounds| CRD[--code-review-done]
    CRD --> SelfRev["/zensu:self-review<br/>terminal stage:<br/>7-dim self-reflection"]
    SelfRev --> MustFix{must-fix and<br/>not yet fixed?}
    MustFix -->|yes| SRFix[1 fix round<br/>RED→GREEN gate active<br/>set selfReviewFixed]
    SRFix --> SelfRev
    MustFix -->|no / latch set| Done([self-review runs<br/>chainDone · Final Report])

    style Reviewer fill:#fef3c7,stroke:#92400e,color:#1e293b
    style SelfRev fill:#dcfce7,stroke:#166534,color:#1e293b
    style Fix fill:#dbeafe,stroke:#1e40af,color:#1e293b
    style Stop fill:#fee2e2,stroke:#991b1b,color:#1e293b
```

Reviewer returns findings in three tiers:

- **Critical**: blocks ship. Routed to the auto-fix loop under every `hooks.autoFixSeverity` value.
- **Important**: should land before merge. Routed only under `important` or `all`; under the default `critical` it is parked and `/zensu:self-review` fixes it once at the end of the chain.
- **Suggestions**: nice-to-have. Routed only under `all` (or the legacy `hooks.autoFixIncludeSuggestions`), never a self-review candidate.

The three reviewer agents carry the exact definitions from [review-severity.md](review-severity.md). By default (`hooks.autoFixSeverity: critical`) the loop fixes only CRITICAL findings and parks every IMPORTANT finding for the terminal self-review; `important` fixes IMPORTANT findings too, and `all`, or the legacy `hooks.autoFixIncludeSuggestions`, also fixes suggestions, in the first review only while `hooks.reviewConvergence` is enabled.

Auto-fix loop runs up to two fix rounds by default (configurable via `autoFixMaxRounds` in plugin settings). Each fix round prepares its re-review with one call, `zensu-log.sh --round-prepare --round <n>`: it re-runs the edit-landing audit, judges every claim of the round against a snapshot taken when the round began, appends the `fixed` ledger lines and prints the lists below (see [Fix-round bookkeeping](review-chain.md#fix-round-bookkeeping)). Each round after the first reviews only its OWN delta while `hooks.incrementalReviewRounds` is enabled (the default) — every `zensu:review-aspect` spawn names that delta on a `review_scope:` line after the round's canonical `REVIEW PACKET v1`: the paths that round's `R<n>-*` IMPL claims name, resolved by [hooks/lib/review-round-scope-v1.js](../hooks/lib/review-round-scope-v1.js), UNION every path a still-open finding cites. The packet keeps the full cumulative change set for every reviewer, and the `zensu:review-judge` spawn carries no `review_scope:` line, because a delta cannot show cross-cutting drift. The helper narrows only on `status=ok`; `status=empty` and `status=degraded` both keep the whole diff, so a log it cannot read costs tokens and never coverage. While `hooks.reviewConvergence` is enabled (the default), every merged finding carries an `R<k>-F<n>` id and a `FINDING LEDGER` run-log line, [hooks/lib/review-ledger-v1.js](../hooks/lib/review-ledger-v1.js) reports that ledger to the judge, and under `important` or `all` every re-review routes only CRITICAL findings plus the IMPORTANT findings the judge raised, tagged `[NOT FIXED]` or cited on code the previous fix pass edited; every other finding becomes `[Deferred — do not fix]`, ledgered `parked` when it is IMPORTANT, and reaches the terminal self-review and the `## Open` table instead of another round. The review that completes after the last allowed fix round takes the max-rounds branch whatever it found: the harness emits "max rounds reached, manual fix required" and hands off to the terminal self-review stage (below) instead of stopping — preventing infinite loops on intractable findings.

**Terminal self-review stage (0.5.0+).** When `hooks.selfReview` is enabled (default), the code-reviewer chain does NOT close at convergence. On PASS, suggestions-only, or max-rounds, [hooks/post-review-tdd-delegate.sh](../hooks/post-review-tdd-delegate.sh) marks `--code-review-done` and hands off to the `/zensu:self-review` skill ([skills/self-review/SKILL.md](../skills/self-review/SKILL.md)) — a main-thread terminal stage ported from `/reflect`. It re-reads the session's own changes across seven dimensions (architecture, consistency, edge-cases, test coverage, security, simplification, conventions), takes at most ONE fix round under the still-active phase-gate if a must-fix surfaces (latched by `selfReviewFixed`; it never re-spawns the code-reviewer), then owns the chain terminus: it runs `--chain-done` and renders the final report including a `## Self-Review Summary`. A successful standalone `--chain-done` prints `CHAIN CLOSED — render the final report only; …`, and a second run on the closed chain changes nothing and prints the same line. A self-review that starts on a chain `--chain-status` reports as `chain-closed` renders the report and runs no phase, fix round, verification or terminus. The `Stop` hook ([hooks/stop-chain-enforcer.sh](../hooks/stop-chain-enforcer.sh)) routes to self-review while `codeReviewDone && !chainDone`. Set `hooks.selfReview=false` to restore the pre-0.5.0 behavior where code-reviewer convergence closes the chain directly. An Autopilot-bound chain that reached max rounds closes at this terminus as `converged`, and its run returns to the Autopilot stage, when the findings ledger holds no open defect and records the final review; otherwise it closes as `max-rounds` and the run blocks with `TDD_MAX_ROUNDS` ([review-chain.md](review-chain.md#max-rounds-in-an-autopilot-bound-chain)).

**The review-spawn scope sentence.** Some hosts inject a session rule telling the model not to spawn a subagent the user did not ask for. It is prompt-level steering, not a gate, and a model that reads it as a flat prohibition withholds the very spawns the review chain is made of — silently, until the Stop cap releases the guard. `ZENSU_REVIEW_SPAWN_IN_SCOPE` in [hooks/lib/zensu-tdd-phase.sh](../hooks/lib/zensu-tdd-phase.sh) is the one sentence that answers it, rendered by the Stop enforcer's resume directive and by both severity arms of the fix-round re-review directive. It does not rule on that host rule's scope — a hook cannot observe who asked for a run, and two shipped paths arm the workflow with no user request at all. It states the chain's observable shape and then routes: withholding is allowed, but not silently, so the user decides. It grants no permission, and a host permission refusal still stands. The host-refusal branch deliberately does not carry it; see the paragraph below for why. **Two further conditions withhold it, and both matter to an operator.** First, the resume directive gates it on a closed allowlist over the reviewer-spawn probe's own verdict — `clear`, `none`, `unprobed` and `unreadable` render; everything else withholds. The criterion is whether a refusal was actually OBSERVED, not whether the probe succeeded. `status=errored` is the only recognized verdict that withholds: a reviewer result the host flagged as an error whose text matched none of the known refusal literals, i.e. what a host that rewords them produces, and putting "do not withhold silently and do not work around it" beside one would sit next to a real refusal in a reason that names no permission at all. `unreadable` RENDERS, because it means the transcript could not be read at all — a rotated or deleted file, a FIFO, an EACCES path — which is the same could-not-look outcome as a probe that timed out or an installation with no scanner module, and those already render; withholding on one while rendering on the others would put one evidence class on two opposite sides. An unrecognized verdict withholds by allowlist closure, and `blocked` never reaches this branch at all. When the sentence does render the reason states two sanctioned deviations, so the closer names the exceptions in the plural and the second exception carries its own bound: reporting a withholding does not release the Stop guard. Second, `hooks.reviewSpawnScopeSentence` (default `true`, read permissively) suppresses it at both render sites; that switches off a sentence, never a gate, so it records no bypass-ledger entry — and note that a config-disabled gate is never ledgered either, only the nine `ZENSU_*` gate escapes listed under Visible opt-outs are, beside the consented `acceptance-partial` gap.

**Terminus forms and the zero-change gate.** A standalone chain closes either ticket-bound (`--chain-done --claimed-review-ticket <ticket>`, the normal reviewed path) or unqualified (`--chain-done` alone). The unqualified form can only ever bind a chain in which no review ticket was consumed, so its one sanctioned use is the ZERO-file-change exception the Stop block names — and `zensu-log.sh` verifies that claim instead of trusting it: while `git diff --name-only HEAD` or an untracked non-ignored file still reports a changed file, the terminus is refused with exit 1 and the chain stays open. The unqualified `--code-review-done` mark takes the same check, so on a changed tree a chain that holds no consumed ticket cannot record review convergence without a reviewer either; the refusal names the ticket-bound review sequence instead. Both verbs count through the helper `--tdd-complete` also scopes its two preconditions on, which runs `git` with the discovery and config-injection variables unset, on the session-bound project root, so an inherited `GIT_DIR`, or an excludes file injected through `GIT_CONFIG_COUNT` or `GIT_CONFIG_PARAMETERS`, cannot hide the changes. Only three answers mean the claim cannot be evaluated and keep the legacy behavior: a host without `git`, a project root that git reports as outside any work tree, and a repository whose HEAD names no commit yet. Every other git failure refuses both verbs rather than passing: a `safe.directory` "dubious ownership" refusal, a HEAD lookup that git aborts with an error, and a listing that fails after HEAD resolved. This is the split the full-suite gate draws between `not-applicable` and `unavailable`. git's error text is read in the C locale, so a localized git cannot turn a root outside git into a refusal. A clean tree is evidence only of the moment it is read: a chain that commits its work first measures zero changes, which is why the refusal says not to commit, stash or revert files to get past it. A clean-tree `--code-review-done` does not end that check. The Stop hook then mints the chain's self-review ticket with the prefix `zc_`, while every ticket a reviewer consumes is issued by `--review-ticket` with the prefix `rt_`, so the ticket-bound terminus that `/zensu:self-review` runs can tell a chain no reviewer saw from a reviewed one without a new workflow-state field. For a `zc_` ticket it counts the changes through the same helper, before the full-suite and acceptance gates. When the worktree reports a changed file, or git cannot list the changes, it refuses with exit 1 and, in the same locked transaction, reopens the review: `codeReviewDone` and `selfReviewFixed` return to false and the ticket slot is emptied, so `--review-ticket` issues a reviewer ticket and the Stop hook's review directive takes over. A ticket a reviewer consumed is never counted, because a reviewed chain closes over a changed tree by design. Two bounds remain: committed changes are not counted, as for the unqualified forms, and a self-review ticket minted before this check shipped carries `rt_` and is not counted either. Autopilot-bound chains are unaffected — they carry `--outcome no-changes` into the durable run's audited receipt. If the state says `codeReviewDone=true` but its consumed review ticket is unbindable, the Stop block routes to a repair branch: `/zensu:reset-review-limit` cannot help there (it rebinds a *retained* consumed ticket), so the block names a fresh `/zensu:build` entry, whose `--tdd-begin` resets the review ticket, round counter, and chain flags in one transition.

**Reading and repairing a chain that will not advance.** `zensu-log.sh --chain-status` is the read-only diagnosis for this FSM: it classifies the workflow document into one shape (the roster lives in `NEXT_COMMAND` in [hooks/lib/chain-recovery-v1.js](../hooks/lib/chain-recovery-v1.js) and is mirrored by the shape table in [skills/recover-chain/SKILL.md](../skills/recover-chain/SKILL.md)) and names the supported next command, so "the chain is stuck" can be distinguished from "a supported command has not been run yet". Exactly one shape is a true wedge: a pending `reviewRearm` receipt whose `runId`/`attempt`/`chainId` disagree with the document itself. The core validates that receipt's shape only, while `_tdd_issue_review_ticket_critical` additionally requires it to match the current generation, so such a receipt is a legal document that makes `--review-ticket` refuse permanently — and no in-plugin transition can produce it (every writer of the receipt matches the link, and every writer or deleter of the link fields drops the receipt in the same mutation), so it indicates an externally corrupted or restored document. `zensu-log.sh --chain-recover` (surfaced as `/zensu:recover-chain`) repairs exactly that shape under the same lease every ticket writer takes: it drops the receipt and records one `history` entry, in one revision, and writes nothing else. It never writes a terminal flag, never resets `reviewRound`/`stopBlockCount`, never discards an outstanding ticket, never unbinds an Autopilot generation, and refuses while a `deferredReviewClaim` is outstanding — so it restores reachability without granting budget. It also refuses (rather than normalizes) an inconsistent ticket slot: recovery only repairs a bound generation, and writing `reviewTicketConsumed=true` there would complete the precondition of the bound no-ticket terminus, which would make the repair a shorter path to a closed generation than the review itself. Shape classification and the receipt predicate live in [hooks/lib/chain-recovery-v1.js](../hooks/lib/chain-recovery-v1.js), shared by the status verb, the recovery transaction, the ticket issuer and `/zensu:doctor`.

**When the host refuses the reviewer spawn.** The block above assumes the demanded `zensu:code-reviewer` spawn is *possible*. It is not when the host permission layer refuses it — an auto-mode classifier verdict, a `deny` rule, or a person declining the prompt. A refused tool call never executes, so no PreToolUse or PostToolUse hook can observe it, and the enforcer would otherwise repeat the same impossible instruction until its Stop cap (`autoFixMaxRounds + 3`) released the guard. The evidence lives in the transcript the Stop payload points at (`transcript_path`), and [hooks/lib/reviewer-spawn-denial-v1.js](../hooks/lib/reviewer-spawn-denial-v1.js) requires **three** conditions together before it calls anything a refusal: the `tool_result` is keyed by `tool_use_id` to an `Agent`/`Task` call whose `subagent_type` is the reviewer, the host's own `is_error` is `true`, and the result text *starts* with one of the `DENIAL_MARKERS` (host literals read out of the installed Claude Code binary, matched as prefixes because the host appends a `Reason:` tail). Keying alone is not enough and assuming it was is a defect this module already carried: for an `Agent` call the tool_result body IS the subagent's returned message, so a reviewer that merely quotes a denial literal would have been read as a refusal. Only the most recent reviewer spawn counts, so a later successful one clears the verdict. A result that carries the host's `is_error` but matches no marker is `errored`, NOT `clear`: it is a refusal shape the module does not recognize, and reporting it as a clean spawn would have the enforcer retire a note an earlier recognized refusal wrote. On a `blocked` verdict the Stop reason names the permission layer as the cause, prints the `permissions.allow` rule `Agent(zensu:code-reviewer)`, states that only the user can apply it and that the agent must never edit a settings file to widen its own permissions, sanctions exactly ONE further attempt once the user says they applied it — withdrawn once the scanner's own `denials` count shows a retry was already spent and refused again, so the sanction cannot be re-issued on every blocked Stop — and offers no terminus beyond the zero-change one — closing a chain with real changes there would claim a review that never ran, which the standalone spelling of that command refuses to do (an Autopilot-bound chain carries `--outcome no-changes` into its audited receipt with no worktree check, as the paragraph above notes). It deliberately does not disclose the Stop cap count. **Known gap:** the withdrawal is scoped to the scanned transcript tail, so in a long enough session two earlier refusals scroll out of the window and the sanction is re-offered; closing that means carrying the count in per-session state. It also does NOT carry `ZENSU_REVIEW_SPAWN_IN_SCOPE`, the sentence the resume directive and both fix-round arms render. Do not restate that omission as user-gated: this branch fires on `reviewer_spawn_denied`, the scanner's own verdict, with no user utterance involved. It is withheld because the branch already tells the model the spawn *cannot* succeed, so a scope argument there would read as pressure to work around a refusal — and "A session rule …" would sit beside a permission deny rule with no antecedent to tell the two apart. The omission is deliberate, not an oversight. The cap-release diagnosis is emitted above the bound arms so every cap sub-path carries it, not only the standalone release, and the hook leaves a best-effort note at `.zensu/state/reviewer-spawn-denied-<session-key>.json` — written by a per-process exclusive temp file plus rename, refusing a pre-planted link — so `/zensu:doctor` can report it outside that turn. Only a branch that consulted the probe writes one, and the cap path — which consults it above the convergence split — is guarded by hand, so a converged chain never mints a note. It is retired on the next Stop that sees the chain converged (so a refusal from earlier in the same session cannot outlive the spawn that finally succeeded), the chain closed, the implementation unfinished, no active session, either inner-guard escape, an Autopilot escape release, or a BLOCKED outer run owning the current inner generation, on the cap path once the chain has converged, and on a `clear` verdict. Because a session that never Stops again cannot retire its own note, the doctor row also ages one out against the same TTL `pending-review.json` uses, and counts a note as a refusal only when it parses with the schema, kind and timestamp the writer issues AND a workflow document for the same session sits beside it — the state directory is writable from inside the session, so an unbound note is not this plugin's word; a timestamp in the future ages out rather than living forever — a file it cannot vet is reported as one this plugin did not write, never as a refusal. The scanner is a diagnostic, never a gate: an unreadable transcript, a FIFO or symlinked path, a missing field, or a missing module leaves every existing routing decision untouched. Both halves of the note — the write and the clear — run under the same external lease every other writer of `.zensu/state/` takes; it was previously the only artifact there written with none, so a clear could unlink a note a concurrent write had just published. The lease is best-effort in the same sense the note is: when it cannot be acquired the operation still runs, because failing to write the note must never change the Stop decision. And because a session that never Stops again cannot retire its own note, any Stop in that project now reaps one that is unbound or past the TTL — the same TTL, from the same config key, that the doctor ages a row out against, so the sweep changes which files exist and never which findings are reported. A note it cannot parse is deliberately left alone: the doctor reports that as a file this plugin did not write, and deleting it here would destroy something this plugin does not own. **Known gap:** the verdict has no chain-generation bound, so after a cap release and a fresh `/zensu:build` the old refusal is still the newest one in the transcript — which is what the one-further-attempt sentence exists to cover. Bounding it would need a "when did this generation arm" instant that the workflow document does not carry: `--tdd-begin` writes no history entry, and `history[].ts` stays empty in vanilla mode where the FSM is never driven. Supplying one is a schema change and therefore a MINOR release, which is why the misroute — bounded to a single Stop, and self-correcting as soon as one spawn is attempted — is accepted instead. Pinned by `tests/structure/test-stop-enforcer-self-review-routing.sh` (T13-T22, T26, T33-T34 and T36-T59; there is no T20 — the unit-suite driver that carried that label was renumbered to T26 when the scenarios around it grew), `tests/structure/test-stop-enforcer-reviewer-denial-note.sh` (T23-T25, T27-T32 and T35: the note's retire sites, the cap path and the doctor round trip), `tests/structure/reviewer-spawn-denial-v1.test.js` — whose `fixtures/reviewer-spawn-denied-transcript.v1.jsonl` is the one transcript in either suite that was captured from a real refused session rather than hand-authored, so it is the only check that can falsify the synthetic envelopes against what the host actually writes, the `P1q`-`P1qr` checks in `tests/structure/test-doctor.sh`, and S14/S15 in `tests/structure/test-autopilot-stop-enforcer.sh` for the two Autopilot-escape retire sites neither Stop-enforcer suite can reach.

**The proactive counterpart, before any chain wedges.** Everything above is *reactive*: it can only speak once a spawn has already been refused and a note written. `permissionExposureRows` in [hooks/lib/zensu-doctor-report.js](../hooks/lib/zensu-doctor-report.js) reads the permission rules themselves, in `/zensu:doctor`'s **Config** block, and reports the exposure beforehand — a `permissions.deny` or `permissions.ask` entry matching the reviewer spawn (deny is evaluated before ask, ask before allow, first match wins, and neither depends on the permission mode), or `permissions.defaultMode: "auto"` with no `permissions.allow` entry spelling `Agent(zensu:code-reviewer)` or the bare `Agent`. An `autoMode.allow` entry naming the agent gets its own row saying it does *not* grant anything: that key carries classifier guidance in prose, not a permission rule, and writing one there is the plausible wrong fix. Two bounds are load-bearing and are stated in the rows themselves. It reads **only** `~/.claude/settings.json` and names only that path — the project-local `.claude/settings.local.json` sits inside the session root and is a path the agent itself can write, so printing it beside the exact rule that grants the refused capability would be an invitation; this is the same rule the block above follows, and the docs are the only place carrying the fuller form. And it now speaks on EVERY path: where it ran and found nothing it renders a ✅ row carrying its own bound. Silence was previously its default verdict and the one verdict it could not qualify — a proactive check that says nothing converts the reader's prior from *unknown* to *verified*, which is worse than having no check at all. The bound itself is unchanged and is stated in the row: the permission mode can be in effect for a session without being written into that file, other settings sources are not read, and the classifier decides per session context — so a green row means no exposure was found in that one file, never that the classifier is inactive. An unset `HOME` renders a did-not-run row rather than the clean one, because there the check could not even locate its input. A file it cannot read renders a "could not be read" row and one whose bytes are not valid JSON renders a "could not be parsed" row — split by which operation failed, not by which is convenient, because naming a content fault as a filesystem fault sends the user hunting for a problem that does not exist. That discrimination travels through `readJson` as FLAGS rather than sniffable prefixes, and there are now three: `io` separates the operation that failed from the file's content, `cap` marks the doctor's own size bound (which the loader does not share, so that row makes no loader claim at all), and `loaderFallback` is the only thing that licenses the `(the whole file is ignored, defaults apply)` clause. The three plugin manifests route through the shared `jsonFailure`, which reads only `io`; the config file branches on all three and renders three different sentences, so the manifests and the config file do NOT report their failures identically — deliberately, because only the config file has a loader whose behaviour the doctor can reason about; that reader also carries a NARROW slice of the settings reader's descriptor discipline — `O_NONBLOCK`, a regular-file test, a size cap and a bounded read loop — because `ZENSU_CONFIG` can aim it at any path and a FIFO there hung the renderer past a thirty-second bound with no output at all, the module's "always exits 0" contract silently false. What it deliberately does NOT copy is as load-bearing as what it does: no `O_NOFOLLOW`, because a dotfile manager links a config routinely and the canonical loader follows the link, so refusing would render a ❌ for a file every hook reads; and no BOM strip or empty-file tolerance, because that loader hands the raw bytes to `JSON.parse` and discards the file, so tolerating them here would print a green row for a config nothing actually applies. The `O_NOFOLLOW` case is history: it WAS copied here once and it regressed, and the symlink pin exists because of that. The BOM and empty-file case is a decision rather than a repair — that leniency was never copied, and the reason it must not be is the divergence rule: fail toward *no rules found* only where the real consumer would accept the file too. One it read but cannot judge — a `permissions` value that is not an object, a `permissions.{allow,deny,ask}` or `autoMode.allow` that is not an array, an `autoMode` that is not an object, a `defaultMode` that is not a string — renders a "has a shape this check cannot judge" row rather than nothing. Those two are split by consequence, not by depth: a malformed `deny` or `ask` is fatal and takes the deny and ask rows down with it, because the determination itself is unreadable, while everything else is deferred until after those branches have had their say. The deferred half carries TWO carriers rather than one — a malformed `permissions.allow` or `defaultMode` suppresses the exposure row, whose claim rests on them, and a malformed `autoMode.allow`, or an `autoMode` container of the wrong type, suppresses only the autoMode row. A deferred row says the row it names *could not be determined*, never that the check did not run: that stronger sentence belongs to the fatal case alone, and using it on a deferred path printed a whole-check claim directly beneath a substantive finding. A single carrier used to delete the exposure row over a key that row does not depend on, and the failure reason is a closed vocabulary: the raw `JSON.parse` message embeds a leading slice of the input, which would put bytes of the user's settings file into a report the doctor skill tells the model to print verbatim. An entry that plainly names the spawn in a spelling the check never verified gets its own row saying so, rather than falling through to a remedy that entry might outrank — and any OTHER `Agent(...)` or `Task` spelling reaches a SECOND, weaker row, because a wildcard `deny` names nothing the check recognises and used to produce no row at all: silent and green while it blocked every run, which is precisely the failure this feature exists to prevent. The two rows are deliberately not one sentence: the shape-only arms are reachable only for entries that provably do NOT contain the agent name, so telling that user their entry *names* `zensu:code-reviewer` would be a false statement about their own file, and the warning count would then deny them a green summary forever. A `deny`/`ask` list holding a non-string entry reaches the same row under its own cause, since an entry the check cannot READ is not the same as one it read and declined to JUDGE. A read returning fewer bytes than `fstat` reported is reported as an incomplete read rather than as malformed content, and an empty or BOM-prefixed file reads as no rules rather than as a fault — this reader models a consumer whose parser it does not share, so a strictness divergence fails toward *no rules found* rather than toward *the check did not run*. The whole check is wrapped, so a throw inside it costs one degraded row instead of the entire four-block report. The host-coupled literals — the settings keys, the `auto` value, the `Agent(<name>)` rule grammar, the file layout **and the deny → ask → allow evaluation order** — are recorded against the Claude Code build they were read from in `SETTINGS_SOURCE_BUILD`, for the same reason `DENIAL_MARKERS_SOURCE_BUILD` exists. The order is called out separately because its failure mode is the opposite of the others': a rename makes the check fall silent, which is merely useless, while a reorder leaves every row still rendering and turns the deny row's "adding a permissions.allow rule changes nothing" into a false statement. Pinned by the `P1aj`-`P1bv` and `P1x1`-`P1x3` checks in `tests/structure/test-doctor.sh`, where `P1bd` cross-checks the build constant against its own provenance comment, `P1bd1` pins the order clause, `P1be` is the drift pin holding these rows and `skills/doctor/SKILL.md` in step, `P1bg` pins that a FIFO at the settings path is reported rather than blocked on, `P1bh` requires every suite naming the doctor to sandbox `HOME` or declare an exemption, and `P1bi` requires every settings key the ladder reads to be shape-vetted — this paragraph is a third account and is deliberately NOT covered by that pin, so keep it in step by hand.

**The preventive layer, so the refusal never happens.** The two paragraphs above diagnose a refusal after it lands and warn about an exposure before it does; neither stops the classifier from refusing. [hooks/pre-agent-reviewer-allow.sh](../hooks/pre-agent-reviewer-allow.sh) does, by returning `permissionDecision: "allow"` on the `Agent|Task` matcher for Zensu's own confined reviewers — measured against Claude Code 2.1.245, a hook allow short-circuits the permission pipeline **before** the classifier is consulted, so for those spawns there is no classifier verdict to be adverse. Four conditions are required together: the main principal, a bound Session Control record, `hooks.reviewerSpawnAutoAllow` not exactly `false`, and membership in a set **derived** from `claude-principal-v1.js` (`REVIEWER_TYPES` plus `EVIDENCE_WORKER_TYPES`, restricted to the plugin-scoped `zensu:` names) rather than spelled anywhere. The hook can only grant or stay silent — it never emits deny or ask, and every failure path is a silent `exit 0`, because a non-zero exit would block the spawn it exists to admit. Three host limits bound it and none is a defect: a `permissions.deny` or `permissions.ask` rule still overrides it, another hook on the same matcher returning deny or ask outranks it, and an SDK session supplying `canUseTool` forces the full pipeline. Because this is a capability the plugin hands ITSELF, it is disclosed in both states — a SessionStart banner line while it is on, and a `/zensu:doctor` row either way that the flag cannot silence — and the proactive row above changes its advice accordingly: with the grant active it reports that no settings edit is needed for these spawns instead of telling the user to add `Agent(zensu:code-reviewer)` to `permissions.allow`, while keeping the deny-first caveat, because a deny rule still wins. What it does NOT cover: every other subagent type in the session remains classifier-subject, so a refusal there still reaches the reactive diagnosis above. Pinned by `tests/structure/test-reviewer-spawn-allow.sh` and `tests/structure/reviewer-spawn-allow-v1.test.js`; this paragraph is a third account and is not covered by either, so keep it in step by hand.

**When the session binding itself cannot be resolved.** Before any routing, the Stop hook must bind the event to the immutable Session Control record of its session. Several states make that impossible, and they split into two groups.

**Four states release.** Two of them because neither leaves any workflow state to enforce, so nothing is waived by letting the turn end. A session with **no record at all** never had a workflow document. A session whose **recorded project root no longer exists** — a deleted or recycled worktree — had one at `<project_root>/.zensu/state/`, and it is not reachable from this record; the binder rejects the record with `session-control-v1: context project root does not exist`, and because the record is immutable, no Stop could ever prove completion from it again. That state used to block forever, which left the session unable to end a turn *and* unable to run `/zensu:doctor` to find out why. It now releases, with the cause, the dead path and both remedies on stderr — `/zensu:adopt-session --restore-root --confirm`, which re-creates exactly that directory and rebuilds the workflow document the removal took with it (a bare `mkdir` leaves the second half missing and every tool denied), or start a new session — and, like the no-record release, it advertises no bypass, because none is needed. The restore returns the ANCHOR and not the work: the directory comes back empty and the chain that lived there is gone — a forecast of what this command plants, not a report of what is there, because when another run wins the race and creates the directory first this run never saw the contents and says so instead.

The **third** release is different in kind: the record is readable and the disagreement is that the running installation declares an incompatible plugin lineage — a mid-session update across a breaking boundary. The bind itself first adopts a compatible-schema record automatically, so this release is reached only when that adoption was REFUSED or did not complete. The binding that resolves the project root is what failed, so the chain cannot be read from here at all, and the stderr names both declared versions, what happened to the attempt (`it was REFUSED` for a record that was judged, `it did not complete` for a ladder that never reached a verdict), the token, its remedy, and a closing sentence that depends on the token too — for `opted-out` it says the manual `/zensu:adopt-session --confirm` needs the user's yes instead of prescribing it. Blocking instead would loop a session whose Edit and Bash channels are already denied, so the remedy would never reach the user. For a DOWNGRADE the same predicate matches while adoption refuses, so the release is permanent until the newer version is re-installed — the message says so.

**That third release has THREE messages, not one, and the split is about what the hook can actually prove.** The lineage break says nothing about the recorded project root, so the hook asks a separate, narrow question and reads its three-way status rather than only its value. When the root **still exists** (status 3), enforcement is **deferred until an adoption succeeds**: the anchor resolved, so a workflow document under it stays reachable once the session re-binds and the next Stop after an adoption enforces it again, while a refusal that persists, such as `executing-runtime-older` or `workflow-schema-mismatch`, keeps it released. The arm deliberately claims nothing about that document's CONTENTS — no probe on this path opens it, and the same evidentiary standard that forbids "gone" on the negative side forbids "unchanged" on the positive one. When the root is **gone**, nothing is deferred — the document lived under that directory and is not reachable from this record, so no later Stop can enforce this chain while the directory is missing; the message says so, offers the same repair, and adds what the repair does **not** buy, because adoption there re-mints around the same absent anchor and leaves a `zensu` CLI call, `Edit`, `Write` and `MultiEdit` denied, along with any Bash command the source-write gate can attribute as a write while that opt-in gate is on and no usable `CLAUDE_PROJECT_DIR` remains (`NotebookEdit` still passes, as it does in a healthy session). When the question **cannot be answered at all**, the release is state-neutral and claims neither: it states only that the binding failed and that no completion was proven, and points at `/zensu:doctor`. Wording throughout is held to the same evidentiary standard the vanished-root release above uses — "not reachable from this record", never "gone" — because one `ENOENT` cannot tell a delete from a move or an unmounted volume.

`/zensu:doctor` mirrors the same three-way split as a fourth binding verdict, and the plain lineage row carries the limit conditionally so it stays true whether or not the root turned out to be there.

The **fourth** release is the third's twin with a different cause: the record is intact, but the installation that minted it has been pruned from the plugin cache — the host keeps only a few versions, so a session that outlives them lands here whatever its lineage — and nothing can re-verify the record or serve it. Same remedy: the bind adopts automatically, the arm is reached only when that adoption was refused or did not complete, and the stderr names both versions, the refusal and `/zensu:adopt-session --confirm`; adoption re-mints the record under the running installation. The deferral is NOT the same, because this predicate also matches a record whose recorded project root is gone as well, and the arm cannot tell the two apart. Its one message is therefore state-neutral about the workflow document: with the root present, a later Stop after an adoption enforces the chain again; with the root gone, the adoption re-mints the record around that absent anchor, a `zensu` CLI call, Edit, Write and MultiEdit stay denied until that directory is re-created, later Stops take the orphaned release, and `/zensu:adopt-session --restore-root` reports after the adoption whether the directory can be re-created. The two predicates are disjoint by construction — the lineage one needs the recorded plugin root present and verified, this one needs it absent or a remnant the host retired — so the order of the two arms is immaterial. Before this release existed the state fell through to the block below and looped, in a session whose every other channel was already denied.

**One bind failure is neither released nor blocked: a lost race.** A Stop whose bind lost the records lock to a sibling hook's automatic adoption fails while the record already serves, so neither named release above matches it — and the block below would tell the user that only a fresh session helps, which is false for it. The hook asks the binder's preview first; on `adopted-concurrently` it re-binds **once** and enforces the chain in that same Stop, saying so on stderr. A re-bind that still fails blocks as before — never a loop, never a release.

**The rest still block**, each with its own reason: the Session Control library is missing from the installation, the record cannot be bound for any other reason (a foreign plugin installation, runtime digest drift, tampering, an unreadable record), or the record no longer resolves against a project root that **still exists** — a symlinked, moved, or re-created directory. Because these blocks sit *above* the routing logic, `ZENSU_CHAIN` and `hooks.chainEnforcer` are evaluated in them too. Both switches are named on stderr for the user and deliberately kept out of the model-facing reason; a release through a switch logs that no completion was proven, only that the guard was waived.

**Chain-end combined summary.** At every chain-end branch — PASS / zero findings, suggestions-only stop, and max-rounds convergence — `hooks/post-review-tdd-delegate.sh` appends a `CHAIN-END SUMMARY` directive to its `additionalContext` output. The main agent then renders a **table-first** summary block — each section is a table plus at most one line of text, never a paragraph, the sole exception being `## Open`.

Every status and verdict cell carries a leading marker so the column is scannable at a glance: 🟢 good (passed, clean, done, met), 🟡 attention (partial, advisory, skipped, not measured), 🔴 bad (failed, must-fix, dropped, contradicted, blocked, not landed, unverified, unresolved predicate, verification degraded, a gate bypassed), ⚪ not applicable. The marker **prefixes** the cell value and never replaces it, so every verbatim-carry literal — `EDIT NOT LANDED`, `UNVERIFIED (no claims logged)`, an unresolved `PENDING PREDICATE`, an `EDIT SUPERSEDED` line, the terminus's `FULL SUITE — …` and `ACCEPTANCE — …` verdicts, `FINDING VERIFICATION DEGRADED`, the bypass ledger's `UNREADABLE — …` — keeps its own words after its marker, subject only to the pipe-escaping rule the two renderers state (first every backslash doubled, then every pipe as a backslash-pipe), which the renderer undoes so the reader still sees the original text; a marker is never separated from the words it marks by a line break. **⚪ is bound to provenance, never to judgement**: it is admissible only where the source of the value itself says the item does not apply, so an outcome that was merely not run is 🟡 and a requirement this session did not implement is 🔴 dropped even if it was retired mid-session. A `Check | Verdict` cell is marked when its value is a STATE and left unmarked when it is a title, a path, or a bare count with no target — the feature title, files modified, plan path and log path rows — while a count measured against a target is a state and takes a marker. `## Open` carries no marker column at all, because every row in it is by definition open; its bypass-ledger line is additionally surfaced as a marked `Gates bypassed` row in the `Check | Verdict` table, so a gate escape is not the one non-clean outcome without colour. The consented `acceptance-partial` entry alone renders 🟡 there, and every escape 🔴. The same markers key the `Status` column of the Acceptance-criteria table in the shipped `templates/pr-body.md` and `templates/autopilot-pr-body.md` — a repo override under `.zensu/templates/` must carry the rule itself, which is why it is listed among those templates' mandatory sections in `docs/review-chain.md`.

The sections come in this fixed order:

| Section | Content |
|---|---|
| `## Problem` | Exactly one sentence: the feature/bug/need this session addressed. |
| `## What I built` | A `# \| Deliverable \| Status \| Link` table, then a `Check \| Verdict` audit table (feature title, files modified, tests created, the terminus's full-suite verdict, its acceptance verdict, build status, coverage status, edit landing verdict, then — in the delegate renderer only — the mtime audit verdict, finding-verification verdict, gates-bypassed verdict, plan + log paths) whose non-clean edit-landing lines are carried verbatim, as is an `EDIT SUPERSEDED` line, which takes 🟡 because a later claimed step replaced that edit, then — when the plan carries a `## Requirements` table — an `ID \| Status` table giving per-requirement status keyed by its stable AC-###/FR-### IDs. |
| `## How I built it` | One line (TDD discipline, final reviewer verdict, findings count by severity, files reviewed, and the reviewer models when the terminus printed a `REVIEW MODELS — …` line, see `hooks.reviewModel`), then a `Round \| Findings \| Fixed \| Result` table covering EVERY review round 1..N — clean verification rounds included, marked 🟢 `PASS — 0 findings, nothing to fix`, so the reader sees the chain converged; skipped only when no review round ran. |
| `## Open` | An `Item \| Type \| Next step` table of deferred suggestions / max-rounds findings requiring manual fix, plus one row per open findings-ledger entry (state `deferred`, `parked` or `routed-unfixed`, an entry carried from before a reset under its `G<g>:` id) while `hooks.reviewConvergence` is enabled, that `hooks/lib/review-ledger-v1.js --report` lists on `status=ok` or `status=partial`, never a second row for an `R<k>-F<n>` id already listed, and a `FINDINGS LEDGER PARTIAL — <reason>` or `FINDINGS LEDGER UNAVAILABLE — <reason>` row when the ledger read is not clean, plus one row per advisory `FULL SUITE —` line that did not pass (carried verbatim, with each `\|` escaped), one row per advisory `ACCEPTANCE —` line that did not pass (carried the same way), one row per `ACCEPTANCE — accepted as partial:` line and one per row of the plan's `## Manual Acceptance` table, whose check is the next step, one row per `EXTERNAL REVIEW DEGRADED —` line the chain logged (carried the same way) and — in the `hooks.selfReview` default, where `/zensu:self-review` renders this section — one row per `FULL SUITE COMMAND MISMATCH` or `FULL SUITE UNRESOLVED` line. The single line `Nothing open.` applies only when that table has no rows whatsoever. Then the bypass-ledger disclosure line `Gates bypassed during this session: <output>`. Then, for a **standalone** chain only — never an Autopilot-bound one, which already ran converge report-only at the autopilot skill's own step 2b — and only when the session plan carries a `## Requirements` table, one closing line offering `/zensu:converge` as an optional flow-back audit. That offer is never run unasked and never gates or delays the chain terminus. This is the one section that may carry more than a single line of text. |
| `## TL;DR` | Exactly one sentence, always last. |

This replaces the prior terse-stop behavior so the user retains visibility into the full chain. When `hooks.selfReview` is enabled (default), the terminal `/zensu:self-review` stage renders this summary and inserts a `## Self-Review Summary` section (a `Dimension | Verdict | Note` table) before `## Open`. `hooks.combinedSummary` in `~/.zensu/config.json` (default `true`; set `false` to restore terse stop) governs the delegate-rendered summary only — it has exactly one consumer, `hooks/post-review-tdd-delegate.sh`, so it applies on the `hooks.selfReview:false` path; with self-review enabled the terminal stage renders the report unconditionally. Contrast `autoFixIncludeSuggestions` which defaults to disabled — `combinedSummary` defaults the other way.

---

## 10. Four-Channel Logging Contract

Every `/zensu:build` run uses four channels:

| Channel | What | Lifetime | Format |
|---------|------|----------|--------|
| **Plan** | Design decisions, step table, Preconditions, audit checklist | Per session. **Publication-safe by construction** — gitignored in THIS repo, deliberately committed as an audit trail in many consuming repos | Markdown, English-only |
| **Log** | Execution trace: phase markers (`RED_WRITE`, `RED_FAIL`, `IMPL`, `GREEN_PASS`, `REFACTOR`), attempt counts, audit results | Per session. **Publication-safe by construction** — same split as the plan | Append-only timestamped text, English-only |
| **State** | Current FSM phase per session, history array | Ephemeral per session | JSON |
| **Evidence runner** | One private record per suite run the plugin executed (`zensu-log.sh --evidence-run`): the command, the exit code it actually returned, the duration and, for a `full` run, a fingerprint of the working tree at start and end, plus the complete output as a log file. The run log gets one machine-written `EVIDENCE RUN — …` line per run | Per session, under `$CLAUDE_PLUGIN_DATA/evidence-run/v1/` — outside the project and never published; the newest 40 records per session are kept, and sessions idle for 14 days are swept | JSON records with an exact key set, plus plain-text output logs |

The agent appends to the log via:

```bash
CLAUDE_PLUGIN_DATA="<resolved-plugin-data>" bash "<absolute-plugin-root>/hooks/lib/zensu-log.sh" \
  append --log "{project_root}/.zensu/logs/{ts}_build-{slug}.log" \
  --message "<message>" --start "$SESSION_EPOCH"
```

`append` is the WRITER, and that is the point of it. Until it existed the helper
only ever returned the timestamp PREFIX and the model appended the line itself
with `printf … >> {log}` — so the message never passed through the plugin and
nothing could rewrite what it carried. It does two things: resolves the user's
configured `logging.timestampStyle` (`wall`, `relative`, or `none`) so the format
is consistent across runs, and redacts the message through
`hooks/lib/zensu-artifact-redact-v1.js` (see [Publication safety](#publication-safety-of-the-plan-and-log)).
Add `--truncate` to create the file instead of appending. `--message-stdin`
replaces `--message` and reads the whole message from stdin: every
`FINDING LEDGER` line goes through it, fed by a heredoc whose delimiter is
quoted, so the shell never expands finding text. The verb exits 2 without
writing when both flags are passed or when stdin is empty. It also exits 2 without writing for
a files claim whose list holds a brace group, a glob, a space-separated entry or an entry wrapped
whole in quotes, backticks or parentheses, naming each such entry and printing the corrected line
where every such entry rewrites exactly, and for a `CLAIM CORRECTED` line that is malformed or
names a line that is no earlier claim of that label. That target check reads the run log only
when it is a regular file, so a FIFO or a symbolic link at the log path skips the check instead
of stalling or redirecting it. An entry that
exists as written under the project root or its git top level passes, and a missing claim
module (`hooks/lib/edit-landing-claims-v1.js`) lets the line through with a stderr notice,
because the Phase 6 step 5b audit stays the backstop. Do not inline
`$(date +%H:%M:%S)` — that bypasses the user's preference — and do not redirect
into the log by hand, which bypasses the redaction.

`append` deliberately carries **no leading `--`**, so it does not select the
Session Control binding case at the top of `zensu-log.sh`: a log append keeps
working in a shell where `CLAUDE_CODE_SESSION_ID` or `CLAUDE_PLUGIN_DATA` is
absent. It derives the project root from the log path itself
(`<root>/.zensu/logs/x.log`), which needs no environment at all, and adds
`CLAUDE_PROJECT_DIR` as a second candidate root when that variable is set.

**That derivation is ENFORCED, not assumed.** The destination must resolve to a
real `<root>/.zensu/{plans,logs}/<file>`, with the artifact directory
canonicalized, and the verb refuses otherwise. Without that check `append` would
be a write/truncate primitive with a caller-supplied destination that no Bash
gate can see: its `--message` form carries none of the redirect, `tee`, `sed -i`,
`dd` or heredoc tokens `bash-source-write-parse.js` recognizes as a channel, so
rules (A)/(B) of the source-write gate never judge it. The heredoc that feeds
`--message-stdin` is such a token, but the log destination is an argument, not a
redirect target, so this check bounds that form as well. The same check closes the quieter half — an
unrecognized destination used to leave the derived root empty, which SKIPPED the
project-root rule and wrote a partially redacted line under exit 0.

`--truncate` is deliberately NOT gated on `CLAUDE_PROJECT_DIR`. An earlier
revision made it refuse without that variable and broke the Phase 2 recipe of
that time outright: the variable is absent from the model's Bash environment on
this host. What constrains the destructive mode is the module —
the `logs` bucket only, a canonicalized artifact
directory, and a descriptor judged for `isFile`/`nlink`/dev+ino — not an ambient
variable the caller sets anyway. When it IS set it still travels as
`expectedRoot`, so a bound session gets the stricter check for free, and the
shipped Phase 2 recipe sets it on purpose: it passes
`CLAUDE_PROJECT_DIR="{project_root}"` on its `--truncate` call, because without
the variable the verb binds a destructive write to the working directory, which
after `/zensu:adopt-session --reanchor` is not the bound root.

It does require `node`, and refuses loudly without it rather than writing an
unredacted line — a host without `node` cannot arm a chain in the first place, so
there is no session in which that refusal costs a log entry. `--message` must
carry a value: a flag consumed as the last token would otherwise append a
timestamp-only line to a committed audit log.

### Publication safety of the plan and log

Consuming repos commit both artifacts as an audit trail and may later
open-source the repository. A scan of ~27k committed log lines across four such
repos found **no credential values** and ~436 lines carrying an absolute
developer path (`/Users/<name>/…`), almost all of them inside the `cmd="…"`
field of the hand-written CHECKPOINT/AUDIT claim lines those logs carried at the
time, because that field quoted a shell command verbatim and those commands
routinely began
`cd "/Users/<name>/IdeaProjects/<product>/<repo>/.claude/worktrees/<name>"`.

`hooks/lib/zensu-artifact-redact-v1.js` is the single source of truth and
applies three rules **in this order**: the project root becomes `<project>`,
`$HOME` becomes `~`, and any residual `/Users/<seg>`, `/home/<seg>` or `/root`
prefix becomes `<home>`. Rule 1 must precede rule 2 because the project root is
normally nested under `$HOME`; the residual rule is what makes the guarantee
checkable rather than best-effort. Each rule also covers Claude Code's
dash-encoded spelling of a directory, the name it uses under `~/.claude/projects/`,
in its `claude-<uid>` temp root and in its `claude-cli-nodejs` cache, where every
character other than an ASCII letter or digit becomes `-`
(`-Users-<name>-IdeaProjects-x`). This developer's encoded project root and `$HOME`
are redacted wherever they start right after a path separator; another user's
encoded home, and a one-segment spelling such as `-root`, only directly under one of
those three directories, so a repository's own `-home-…` or `-root…` names stay
untouched. The project root is redacted only when it fills the whole name. Secret **names** are deliberately NOT
redacted — a name grants no access, and this repo's own workflows carry
`secrets.GITHUB_TOKEN` in public. Credential **values** belong to a different
gate (`hooks/pre-write-secret-scan.sh`).

`FINDING LEDGER` lines (`hooks.reviewConvergence`, see
[configuration.md](configuration.md)) add review content to the log: each merged
finding's id, state, severity, `path:line` anchor and a paraphrase of at most 100
characters. The paraphrase never quotes code, secrets or values, and for a security
finding it names only the class of weakness, never how to exploit it. The location and
class of a security finding that is still open are therefore published with the log. A
repository that must not disclose even that keeps its run logs out of the published tree,
or sets `hooks.reviewConvergence` to `false`.

Two writers apply it:

| Writer | What it covers |
|--------|----------------|
| `zensu-log.sh append` | the narrative log, at write time, including the runner's `EVIDENCE RUN — …` lines |
| `hooks/post-artifact-redact.sh` | the plan (the named `file_path` on PostToolUse `Edit\|Write\|MultiEdit`), plus a bounded sweep on BOTH matchers, limited to artifacts git does not confirm as tracked and unchanged, that catches a hand-rolled `printf >>` and a subagent-written artifact |

`.zensu/state/` is ephemeral session state and never belongs in a commit, and
nothing in the plugin writes a consuming repo's `.gitignore`, so a consuming repo
that commits the audit trail carries this rule itself:

```gitignore
# Zensu — commit the audit trail, never the ephemeral session state.
.zensu/state/
.zensu/reviews/
.zensu/verify-feature-runs/
```

`.zensu/verify-feature-runs/` holds the captures of `/zensu:verify-feature` runs and the report
pages a run shows you, and an evidence report refuses a run directory or a page that git does not
ignore, so neither can be committed. The runs write their directories at the top of the work tree
and the pages under the session's project root, so a session recorded below the top needs the
anchored line the refusal names as well. The pages stay after a run, so list the directory in the
exclusions of every tool that does not read `.gitignore`, such as `.dockerignore`, an
`.npmignore` and the file list of a deploy that copies the project.

`.zensu/reviews/` holds the inputs of the review chain: the `review-packet-v1.js create`
input with its model-written summaries, and the `finding-verify-v1.js --input` file with the
full text of every merged finding. Neither passes the redactor, because both are read by a
helper rather than appended to the log. Each helper removes its input once it has read it,
and only when the file lies in a `.zensu/reviews/` directory of the project, so a crash
between the write and the read can leave one behind; the ignore rule is what keeps such a
file out of a commit.

Earlier releases also wrote `.zensu/logs/witness-*.log`. Those files are no longer
produced and can be deleted.

**One protection was removed and then RESTORED at the new chokepoint.** The old recipe wrote the log with `printf … >> {log}`,
which `hooks/lib/bash-source-write-parse.js` reports as a write channel, so
`hooks/pre-write-secret-scan.sh` scanned the command text — log message included.
In its `--message` form `append` carries no redirect, so that incidental scan no
longer fires on a log line; the heredoc that feeds `--message-stdin` is a channel
again, so a `FINDING LEDGER` append is scanned there as well as by the verb. It was never a designed protection, but the reason is not the one an earlier
revision of this paragraph gave: `hooks/lib/secret-scan-decide.js` has no
extension filter at all — it scans the whole command text whenever a channel is
present — so the old redirect form genuinely WAS scanned, and the loss is real
rather than incidental. It also covers both buckets, not just a log line. What
makes it acceptable is that `hooks/pre-write-secret-scan.sh` declares itself
"deliberately NOT a security boundary", and the scan still covers every non-`pathExempt`
Edit/Write/MultiEdit payload — that gate exempts `tests?/`, `specs?/`,
`__tests__/`, `testdata/`, `evals/`, `fixtures/` and `*.example.*` — and every real Bash write channel. Teaching the
shared parser a new channel form would pull the source-write gate's rules
(A)/(B)/(C) onto it too, which is why `append` enforces its own containment
instead. `append` now runs the same curated rules (`hooks/lib/secret-patterns.js`)
over the message before it writes, and REFUSES on a match rather than redacting —
a credential value is not a location, and rewriting one silently would hide it
from whoever has to rotate it. Both escapes the gate
teaches are honoured — `ZENSU_SECRET_SCAN=off` and the `zensu-secret-allow` line
marker, which the refusal names first because it stays visible in the committed
artifact. `hooks.secretScan:false` is deliberately NOT consulted: the config
accessor spawns `node`, and this runs once per log line. The control is
back where the write happens; what is genuinely gone is only the incidental
coverage of the surrounding shell command, which never carried the message.

**This is writer-side only. No committed OBJECT is rewritten.** The ~436
already-committed lines carrying absolute paths across four consuming repos stay
in git history exactly as they are, and no repo becomes safe to open-source
because of this change alone. The working tree is left alone too: a checkout
refreshes the mtime of every committed artifact, so the sweep asks git first and
skips every artifact git confirms as tracked and unchanged (`git status` does not
list it and `git ls-files` does). An already-committed artifact is redacted only
once it changes again, which shows up as an ordinary uncommitted diff, never as a
rewrite of anything already recorded. When git cannot be asked, the sweep falls
back to every artifact in its window and says so on stderr, because redacting too
much is the safer failure. What changes is that everything written from now on is
publishable, so committing these artifacts stops adding to that pile.

**Bounds, stated rather than implied.** The rule is textual: a path spelled
through a symlink or an alias that matches no known root is not caught (the one
alias pair handled by hand is macOS's `/private/{tmp,var}`). A git repository
root ABOVE the project root is covered only insofar as `$HOME` covers it. The
dash-encoded spelling is lossy, because a dash cannot tell a separator from a name
character: a user segment the encoded `$HOME` spelling does not match ends at its
first dash (`-Users-first-last-x` keeps `-last-x`), another user's encoded home
outside Claude Code's three directories is not caught, and a working directory
whose encoded name exceeds 200 characters, which Claude Code cuts and suffixes with
a hash, keeps the part past `$HOME`. The
PostToolUse sweep — on BOTH registered matchers — only revisits artifacts modified in the last 5 minutes
that git does not confirm as tracked and unchanged, so plans from earlier runs are
out of reach — this is a writer-side fix, not a history rewrite. The same rule
means an artifact committed before any main-thread pass reached it, such as one a
subagent wrote and the next Bash call committed, is not swept once it is clean. And nothing here can recognize a customer name, an internal hostname,
or a German sentence, which is why the plan template and `skills/build/references/planning.md`
carry the authoring rules (English-only, repo-root-relative paths) as well.

Workflow-state phase transitions are atomic:

```bash
CLAUDE_PLUGIN_DATA="<resolved-plugin-data>" \
  bash "<absolute-plugin-root>/hooks/lib/zensu-log.sh" \
  --phase {PHASE} --step {step_id} [--reason "{reason}"]
```

This command updates only the state document through one Session Control v1 CAS
transaction. The CAS serialization prevents lost state revisions between
parallel processes. Narrative log appends use the separate command above and
are intentionally not part of the state transaction.

## See Also

- [skills/build/SKILL.md](../skills/build/SKILL.md) — canonical main-thread workflow skill
- [hooks/checks/pre-edit-tdd-reminder.sh](../hooks/checks/pre-edit-tdd-reminder.sh) — gate enforcement
- [hooks/lib/zensu-tdd-phase.sh](../hooks/lib/zensu-tdd-phase.sh) — state file I/O
- [hooks/lib/zensu-log.sh](../hooks/lib/zensu-log.sh) — log + phase helper CLI
- [hooks/hooks.json](../hooks/hooks.json) — hook registrations
- [scripts/claude-promptfoo-wrapper.sh](../scripts/claude-promptfoo-wrapper.sh) — eval provider
- [evals/tdd-manager-pretool/](../evals/tdd-manager-pretool/) — 13 promptfoo scenarios verifying the discipline
- [tests/structure/](../tests/structure/) — the structure suites pinning the contract
- [CLAUDE.md](../CLAUDE.md) — repo conventions (English-only, version bumps, PR workflow)
- [CHANGELOG.md](../CHANGELOG.md) — release history
