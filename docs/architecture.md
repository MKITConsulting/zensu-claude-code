# Architecture

How the three layers fit together, what the review chain does, and the one
rule underneath all of it. Start at the [README](../README.md) if you just
want to install and run it.

## The Three Layers

```
Planning              →  Implementation  →  Tracking
main-thread skills       /zensu:build         Zensu Dashboard
/zensu:bootstrap         code-reviewer      (Web UI)
/zensu:ghost-scan        auto-fix loop
/zensu:implement         (main thread)
```

**Layer 1 — Planning (WHAT is being built?):** Bootstrap a greenfield product from a vision document (`/zensu:bootstrap`), or scan an existing codebase to discover and import undocumented features (`/zensu:ghost-scan`) — or, for a brownfield repo that *also* ships a forward plan doc, run the **hybrid**: ghost-scan what is built, then add the plan's not-yet-built items as `planned` features. One later change to a tracked product, such as a new feature or a roadmap entry, runs through `/zensu:change`. All end with features tracked in Zensu with security profiles, user journeys, and pricing tiers. Each discovered feature is seated at a **v1 build-out baseline** (a revision); features grow from there through deeper revisions (stages) and subfeatures (parts).

**Layer 2 — Implementation (HOW is it built securely?):** `/zensu:build` runs in the main thread in vanilla implementation mode by default. Opt-in strict TDD (Test-Driven Development — write a failing test first, then the minimum implementation to make it pass, then refactor) is available via `hooks.tddImplementation:true` and enforced by the PreToolUse RED→IMPL→GREEN FSM gate (`pre-edit-tdd-reminder.sh`); `/zensu:tdd-mode` switches the same discipline for one session without touching config, and a specification can request it per run with a single `TDD-MODE: strict` line. Both modes keep the evidence audits and the Stop-enforced read-only review chain: parallel specialist aspects (three by default, five with `hooks.reviewPanel: full`) → optional judge (default on; on the lean panel for the first review only, and on any review the Stop hook resumes) → consume-mode code-reviewer → auto-fix loop → self-review.

**Layer 3 — Tracking (HOW is progress tracked?):** Web dashboard for POs and stakeholders — security scores, tier matrix, journey health, coverage trends. No terminal required.

**A second plugin, outside the three layers.** The `zensu` marketplace also lists `session-hub@zensu`, the Zensu Session Hub companion in `plugins/session-hub/`: `/session-hub:session-trail`, one Node receipt hook and the usage-feed module, with no Session Control, no gate and no review chain. It loads nothing from this plugin. Its vendored libraries, the usage-feed module with its contract, and the lineage ledger module are byte-identical copies of this plugin's files, and `tests/structure/test-session-hub-plugin.sh` fails on any byte that differs. This plugin answers the companion's takeover command only with the advisory notice of `user-prompt-session-hub-takeover-notice.sh`, and only while `hooks.bashWriteGate` is on. Each plugin has its own version, tags and release workflow; see the [companion's README](../plugins/session-hub/README.md).

## Agent & Workflow Overview

The Implementation layer shows both modes: **vanilla** skips the RED→GREEN
ceremony and lets the edit gate pass through; **strict** enforces it. The mode is
resolved once at `--tdd-begin` from the ladder in the decision node below —
`hooks.tddImplementation` (default `false`) is rank 3 of it, and both a
`/zensu:tdd-mode` session choice and a caller's own `--tdd-mode strict`
default outrank the flag. The review chain and evidence audits run in both.

```mermaid
flowchart TD
    subgraph Planning["Layer 1: Planning"]
        A1["/zensu:bootstrap<br/>(greenfield)"] --> B["Main-thread skill workflow"]
        A2["/zensu:ghost-scan<br/>(brownfield)"] --> B
        B --> C["Features in Zensu"]
    end

    subgraph Implementation["Layer 2: Implementation"]
        C -->|"/zensu:implement"| D["Load Feature Context"]
        PLAIN["Plan approval (ExitPlanMode)<br/>plain Claude Code, no Zensu"] -->|"ask which delivery route;<br/>only the /zensu:build route is drawn<br/>(a /zensu:delivery-route marker, an inherited build route or hooks.defaultDeliveryRoute answers first)"| E
        D --> E["/zensu:build skill<br/>(main thread)"]
        E --> MODE{"mode at --tdd-begin:<br/>/zensu:tdd-mode session choice ><br/>--tdd-mode caller default ><br/>hooks.tddImplementation"}
        MODE -->|"resolved: vanilla (default)<br/>no RED→GREEN, gate passes through"| VAN["IMPL — write code directly<br/>(tests at discretion)"]
        MODE -->|"resolved: strict"| RED["RED — write failing test"]
        VAN --> K
        RED --> IMPL["IMPL — minimum code"]
        IMPL --> GREEN{"GREEN — test passes?"}
        GREEN -->|"No (≤ 3 retries)"| IMPL
        GREEN -->|"Yes"| NEXT{"More steps?"}
        NEXT -->|"Yes"| RED
        NEXT -->|"No"| K["code-reviewer Agent"]
        K --> L["Review Report"]
        L -->|"auto-fix (≤ autoFixMaxRounds)"| E
        L -->|"review loop closed (PASS / max rounds)"| SR["/zensu:self-review<br/>(terminal · ≤ 1 fix round)"]
        SR --> FR(["Final Report"])
        GATE["PreToolUse FSM gate"] -.guards.-> RED
        GATE -.-> IMPL
        GATE -.-> GREEN
    end

    subgraph Tracking["Layer 3: Tracking"]
        FR -->|"link artifacts"| M["Zensu Dashboard"]
        M --> Q["Release Gate"]
        M --> P["Journey Health"]
        M --> O["Tier Matrix"]
        M --> N["Security Scores"]
    end

    style A1 fill:#4a9eff,color:#fff
    style A2 fill:#4a9eff,color:#fff
    style PLAIN fill:#4a9eff,color:#fff
    style E fill:#ff6b6b,color:#fff
    style MODE fill:#fff3bf,color:#1e293b
    style VAN fill:#b197fc,color:#fff
    style GATE fill:#888,color:#fff
    style K fill:#ffa94d,color:#fff
    style SR fill:#dcfce7,stroke:#166534,color:#1e293b
    style M fill:#51cf66,color:#fff
```

## Evidence Discipline

One rule runs underneath every other mechanism in this plugin: **an agent may state only what it has actually observed.** A plausible sentence nobody checked is the most expensive defect the plugin can produce, because every later stage — the review chain, the Phase 6 audits, the PR body, the user's decision — treats it as established fact and builds on it.

[`docs/evidence-discipline.md`](evidence-discipline.md) is the single source of truth: no unobserved assertion; cite the observation behind every claim; mark what could not be verified as unverified instead of smoothing it over; settle assumptions with a check before acting and surface the ones you cannot; never invent a path, symbol, identifier, command, flag, API shape, version, or citation; never restate a build/test/coverage result this session did not produce. It lives under `docs/` on purpose — that directory is inside the Session Control runtime digest, so the declared source of truth is tamper-evident within a session exactly like the carriers that quote it. That holds only while the executing plugin root *is* the recorded one: the digest measures the recorded root, the hook reads from the executing one, and `servesRecordedRuntime` deliberately lets a compatible sibling install serve a record it did not mint (see [Runtime Lineage](../CLAUDE.md)), so a mid-session upgrade injects bytes no in-session digest measured. The build-time pins in `tests/structure/test-evidence-discipline.sh` are what bind the text across that case.

It reaches every process through three deliberately redundant carriers, because each one alone has a hole:

| Carrier | Reaches | Hole it covers |
|---------|---------|----------------|
| `hooks/session-start-evidence-discipline.sh` | the main thread on every `SessionStart` (including `resume`/`compact`) and every subagent on `SubagentStart` | free-form work that never invokes a skill, and context lost to a compaction |
| `agents/*.md` | every spawned agent | a child whose hook context is advisory or absent |
| `skills/*/SKILL.md` | every invoked workflow | a session that started before the plugin was installed or updated |

The hook reads the block out of the canonical file at run time rather than carrying its own copy, so it cannot drift from the `agents/*.md` and `skills/*/SKILL.md` prompt carriers when the rule is reworded. (The carrier population is pinned as `EXPECTED_AGENTS` + `EXPECTED_SKILLS` in `tests/structure/test-evidence-discipline.sh`; it is deliberately not restated as a literal here, because a numeral goes stale on every new skill and nothing fails closed on it.)

It is the only **advisory, context-injecting** hook without a config flag — `hooks.sessionBanner:false`, or disabling every other hook, does not silence it. Other hooks carry no flag either (`session-start-session-control.sh`, `pre-reviewer-capability-gate.sh`, whose `subagentShell` key only withdraws the subagent shell grant and never disables the gate, `pre-write-plugin-data-guard.sh`, `pre-verify-auth-guard.sh`, the browser consent pair `pre-browser-navigation-consent.sh` / `post-browser-navigation-consent.sh`, `session-start-autopilot-resume.sh`, `post-artifact-redact.sh`, the two `review-evidence-subagent-*` hooks, and `session-start-prompt-ledger.sh`, which injects nothing and only resets the ledger three flagged hooks read), but those are enforcement or plumbing hooks that must not be disableable at all; what makes this one unusual is that every other *advisory, context-injecting* hook is flagged. It is also fail-silent: an unknown event, a malformed payload, a missing `node`, or a rule file that is absent, symlinked, swapped between the pre-check and the open, oversized in FILE or in BLOCK, short-read, or malformed exits `0` with no output. The one branch that is not silent is a mismatched inherited `CLAUDE_PLUGIN_ROOT`, which refuses with exit `2` on stderr; every other path lets an always-on hook through rather than blocking a prompt or a spawn. The two size bounds are separate: a file far under the file ceiling can still carry one over-long block, and that is refused too.

**The block names no file, on purpose.** A `reviewer-readonly-v1` subagent resolves tool paths against the *project* root, not the plugin root, so a `docs/evidence-discipline.md` pointer inside the block could only ever resolve into the repository under review — letting a hostile repo plant that path and have its own text ingested as the authoritative rule. The two leased `evidence-worker-v1` agents would additionally burn a bounded turn on a read their lease denies. So the block declares itself complete and forbids any workspace file claiming to be the rule from overriding it; agents act on the block, humans and the hook read the file.

`tests/structure/test-evidence-discipline.sh` keeps the three carriers honest: the condensed block is extracted from between the canonical file's markers and must appear **verbatim** in every agent and every skill, so a newly added surface that omits it fails the suite instead of shipping without the rule. Anti-vacuity is pinned too — extraction hard-aborts rather than degrading to an empty pattern, the carrier predicate is exercised against missing, paraphrased and unterminated fixtures, and the content assertions run against the hook's *emitted* context rather than its source text.

One reviewer is not a plugin file and so cannot be a carrier: a **repo-custom review persona** (`.claude/agents/zensu-review-*.md`) is authored by the repository under review. `/zensu:pr-team-review` and `/zensu:plan-review` are covered by construction — they spawn a custom seat *as* one of the confined plugin workers, which carries the block like any agent. `/zensu:build` is the one path that spawns a custom persona under its own `subagent_type`, so its fan-out prepends the canonical block to that spawn prompt, read from the canonical file at run time rather than duplicated. The suite pins all of it, including the premise: if either other skill ever starts spawning custom seats under their own type, that path loses its carrier the same silent way, and the check fails.

The prose is the floor, not the ceiling. Where the discipline can be enforced by machinery it already is — the [full-suite gate](gates.md#full-suite-gate) closes a reviewed chain only on a suite run the plugin executed and recorded itself, the [acceptance verification gate](gates.md#acceptance-verification-gate) closes it only when every active acceptance criterion was verified live on the tree that ships, with exit-code checks run by the plugin itself, REVIEW PACKET v1 makes reviewers reject an evidence-less spawn rather than review from imagination, `/zensu:verify-feature` reports `PARTIAL` instead of inferring an outcome, and `/zensu:wargame` marks an unsettled assumption `RECON NEEDED` with the check that settles it. When extending the plugin, prefer a check that fails closed over a sentence asking the model to be careful.

That gate replaced a witness that logged every Bash call and a cross-check that compared hand-written claim lines with it. The claims were copied by hand, the host never reported an exit code, a re-cited run looked exactly like a fresh one, and nothing gated on the verdict. Measured on 2026-09-26 over local run logs and session transcripts since 2026-08-01, a third of the chains reported an `EVIDENCE GAP` — most of them copying errors in the claimed command — against one genuinely false claim in about 1,274 chains, while the two witness hooks were the slowest Bash hooks in every session. The runner removes the claim instead of checking it: the plugin executes the suite, keeps the real exit code in a private record bound to the working tree, and the terminus reads that record. The lesson generalizes: a check that compares a model's transcription with a log is weaker than a mechanism that never asks the model to transcribe.

## Best Solution First

A second normative rule ships the same way, and the pair is now a **pattern worth naming**: a rule block lives under `docs/` between HTML markers, and a hook reads it out of that file *at run time* and injects it as `additionalContext`. The canonical file is the only copy; the carrier cannot drift from it; and `docs/` sits inside the Session Control runtime digest, so the declared source of truth is tamper-evident within a session — while the executing plugin root is the recorded one. `servesRecordedRuntime` lets a compatible sibling install serve a record it did not mint, and both carriers read from the *executing* root, so across a mid-session upgrade the injected bytes come from a tree no in-session digest measured; each rule's own build-time pins are what bind the text there. A third such rule belongs here too — and one already exists without following it:
`hooks/user-prompt-zen-mode.sh` injects a ~4.3 to 5.7 KB always-on contract on the same
`UserPromptSubmit` channel, hardcoded as a shell heredoc rather than read from a marker
block. It is named here so the next reader does not conclude it was overlooked.

The two instances used to diverge in three ways, and no longer do. On **file hardening**,
`session-start-evidence-discipline.sh` read its file with a plain `readFileSync` behind the
shell pre-check alone; it now carries the same lstat → platform-gated `O_NOFOLLOW` open →
fstat dev/ino re-check → size-bounded looped read → guarded close as the best-solution-first
reader, and is enrolled beside it in the per-file secure-open inventory in
`tests/structure/test-windows-portability-guards.sh` — together with a cross-carrier pin on the
two readers, since every other pin in that inventory is per-file and would let a one-sided edit
fork the pattern with the suite green. That pin has grown
since, and its exact coverage — which range the comparison extracts, what it deliberately stops
before, and which constants it binds — is recorded once, in the `CLAUDE.md` section
"Marker-Block Carriers". Do not restate it here; two records of one mechanism is the failure
this paragraph exists to name. On
the **injected-block bound**, the evidence carrier bounded the FILE but not the single line it
actually injects, so a file far under the file ceiling could still carry an arbitrarily long
directive into every session and every subagent; it now carries the sibling's `MAX_BLOCK`, and `test-evidence-discipline.sh` gained the structural and behavioural pins the sibling
already had. On the **tamper-evidence sentence**,
which was never confined to one file, the imprecision for a lineage-served session is narrowed
in both hook headers and in every prose site that repeated it. The first and the third were recorded here as outstanding
work rather than filed as issues; the injected-block bound was found in review. This paragraph
was their only record and is now the record that all three closed. A divergence with no owner is how a pattern permanently
forks.

[`docs/best-solution-first.md`](best-solution-first.md) is the second instance: **when you put choices in front of the user, the option set must contain the solution you would defend as best for them over the long run, and that option must come first.** Its carrier is `hooks/user-prompt-best-solution-first.sh`, on `SessionStart` — every source, so it returns after `/compact` and `/clear` — and on `SubagentStart`, so every spawned child gets it too, with a one-line reminder of it on `UserPromptSubmit`, every prompt, for the whole session.

Three things differ from evidence discipline, each deliberate:

| Axis | Evidence discipline | Best solution first |
|------|---------------------|---------------------|
| Carriers | three (hook, `agents/*.md`, `skills/*/SKILL.md`) | one on the subagent leg (the hook); zen-mode carries a partial second copy on the main thread |
| Config flag | none by design | `hooks.bestSolutionFirst`, default on |
| Main-thread event | `SessionStart` | `SessionStart` for the block, `UserPromptSubmit` for a one-line reminder on every prompt |

The **flag** exists because this rule governs how a decision is *presented*, not whether a claim is *true*; a project may reasonably turn it off, and one that does still receives evidence discipline. The consequence to keep in view is that the project-local config wins per key, so a repository can silence the main-thread injection for whoever opens it — acceptable for a presentation rule. It cannot silence the subagents reviewing it, because the `SubagentStart` leg ignores the flag; evidence discipline goes further and reads no configuration at all.

The **per-prompt** reminder, on top of `SessionStart`, is the whole point: a rule delivered once fades as the context fills, and it fades exactly when an agent starts optimizing for the smallest disturbance to what already exists. The full block arrives once per context generation; the reminder keeps the rule's two halves and its precedence on every prompt at about a quarter of the block's length. There is no de-bounce band — unlike `user-prompt-context-nudge.sh`, which is right to fire once per threshold band — because the moment an agent is about to frame a question is not observable in advance.

**What it costs, measured rather than asserted — and exactly one of these figures is
enforced.** `C6` in `tests/structure/test-evidence-discipline.sh` derives an emitted length
from a hook and greps this paragraph for it. Name the figure, because the referent is easy to
get backwards: what `C6` pins is the **939-character** figure stated below for
`session-start-evidence-discipline.sh`, not the 1938/1946 headline for this hook — no check in
`tests/` reads either of those two numbers, and the per-turn total derived from
the 1938-character half is unpinned with them. Every OTHER number here — the sibling's emitted length, the
KB estimates and the per-turn totals — is hand-computed and illustrative: they were correct
when written, nothing re-derives them, and a change to any input silently ages them. Read them
as an order of magnitude, not as a measurement, and do not add a new figure here expecting the
suite to keep it honest. Driving the hook directly, the block
injection is **1938 characters / 1946 bytes** of `additionalContext`, identical on the
`SessionStart` and `SubagentStart` legs, and the prompt leg's reminder is 474 characters. For scale,
`session-start-evidence-discipline.sh` emits 939 characters, and `hooks/user-prompt-zen-mode.sh`
injects about 4.5 K characters on the same prompt channel while no chain is armed and about 5.8 K
while one is, because its rule 6 shrinks to one sentence when the anchor reads `none`. `Z30` and
`Z30b` in `tests/structure/test-zen-mode.sh` hold the two variants under declared ceilings, but
they read the hook and never open this document, so the numbers written here are hand-derived
like every other one below, and age the same way. `C6` above stays the only figure a check reads
out of this paragraph. A full-panel `/zensu:build` review round
(`hooks.reviewPanel: full`) spawns five `review-aspect` agents plus a judge (two on the first review by default) and a code-reviewer, so
the `SubagentStart` leg adds about **at least** 13 KB across one fan-out; the default lean panel
spawns three aspects and runs the judge on the first review only (twice side by side while `hooks.reviewJudgeSecondRun` is on) and on any review the Stop hook resumes — more with repo-custom personas, and again per auto-fix
round, though `hooks.aspectActivation` can drop up to three of those five aspects on a change set
with no production code, and `hooks.incrementalReviewRounds` narrows every round after the first
to that round's own delta, while `hooks.reviewConvergence` cuts how many rounds a chain needs at
all. The injected prompt is the small term here in any case: measured on
this repository's own subagent transcripts, one `review-aspect` agent ingests ~513k context
tokens over ~40 internal turns, so what a round actually costs is the agents' own reading, not
the packet handed to them. The dominant term, though, is the other leg: `UserPromptSubmit` fires
on every prompt with no de-bounce, and eleven hooks are registered on it. Three of them send their
full text only once per context generation and a short line after that, through the prompt
ledger `hooks/session-start-prompt-ledger.sh` clears at every `SessionStart`.
`tests/structure/test-user-prompt-budget.sh` drives every one of them on five prompt kinds — a
typed request, a background-task notification, a subagent hand-back, a shell input behind a
system reminder, and a CI-monitor event, for the first prompt of a session and for a repeat — and holds each hook and
each sum under declared ceilings, so treat that suite, not this paragraph, as the measurement. Five hooks emit text on an ordinary turn:
`user-prompt-tdd-reminder.sh` (about 6.0 K characters strict and 6.3 K vanilla plus the paths of
the helper command it renders, on the first typed request or slash command with arguments of a
generation while no chain is armed, about 3.3 K on later ones, a decided line of about 1.5 to 1.6 K on
every prompt while the route is decided, and a note under 400 characters on a CI-monitor event), `user-prompt-intent-router.sh` (2,332 characters, then 1,303 later in the generation, only when such
a prompt carries a planning keyword outside paths, `zensu:` skill names and `--repo` operands),
`user-prompt-context-auto-load.sh` (on a typed task prompt that names no feature key, the
candidates of one context search behind 1,773 characters of instructions, about 9.7 K with five
candidates whose titles and excerpts fill their 200- and 1,200-character limits, or a
320-character notice when the search is unavailable; on a prompt that names exactly one key,
that feature's context package, up to 24,000 bytes of JSON behind about 1.8 K; it keeps no
ledger, so every such prompt pays again),
`user-prompt-zen-mode.sh` (the 4.5 K or 5.8 K above once per generation and about 2.7 K after
that with no chain armed or 3.0 K with one, on every prompt kind because the reply is user-visible) and this hook's reminder (474
characters, on every prompt kind for the same reason). Three emit
only on a condition: `user-prompt-context-nudge.sh` once per 10% band past its threshold,
`user-prompt-worktree-keep.sh` only in an app-managed worktree with something to disclose, and
`user-prompt-review-handback.sh` only for the hand-back or completion notification of a pending
background reviewer, or for a later prompt of a session whose claim was cut off, where it carries
the review's routing directive, and, with the review packet gate on, for the gate's advice on a
background panel reviewer's report; it exits before any `node` child on a prompt that carries neither
marker while no arrival note is pending, and on one that does while no background review is
pending in the plugin's store.
`user-prompt-session-hub-receipt.sh` never emits text; it only writes a receipt for the Session Hub's
takeover command. `ai-work-progress.sh` never emits text either; it reports a started turn of an
active work goal in the background ([automatic progress facts](ai-work-capture.md#automatic-progress-facts)). `user-prompt-session-hub-takeover-notice.sh` emits text only for the takeover
command of the `session-hub@zensu` companion, and only while `hooks.bashWriteGate` is on. With
zen-mode active — the shipped default — a typed code request with a planning keyword therefore
costs about **14.2 K characters on the first prompt of a generation and 8.4 K on every later
one** (12.5 K on every turn before the ledger), and a task notification, subagent hand-back or
shell input about 4.9 K, then 3.1 K (5.3 K, then 3.5 K for a CI-monitor event). The typed figures
carry the 320-character context notice that the suite's failing CLI stub produces; a search that
returns five full candidates raises them to about 23.2 K and 17.4 K. The generation also receives this
hook's 1,938-character block once at `SessionStart`, so its first turn costs about 16.2 K in all,
3.7 K more than one turn did before the ledger, 0.3 K of it for the context notice, which that turn
did not carry; `hooks/lib/zensu-prompt-origin.sh` is what tells them apart, and
before it every harness prompt paid the typed figure. All operands are character counts. That is
the real price of "resident rather than periodic", and it should be argued on those numbers rather
than on the fan-out figure.
The subagent leg deliberately has no per-`agent_type` filter — the requirement
was that the rule reach subagents, and the block's own precedence clause tells a confined reviewer
it never reorders output whose shape a contract fixes. `tests/structure/test-best-solution-first.sh`
B4d pins the absence of a PRINCIPAL filter — it greps the three helpers that would narrow the
hook to `main-v1` — so the `SubagentStart` leg cannot be silenced wholesale by a later edit. It
does NOT see a per-`agent_type` filter. B4/B4a do drive one type — they send
`agent_type: "zensu:review-aspect"` and assert the emission — so a filter excluding THAT type
turns them red. A filter that still admits it is invisible to every check in the tree, and
that narrower axis is held by this prose alone.

Worth stating for anyone re-measuring: a session running an *installed* plugin does not load a
hook that exists only in a development worktree, so the leg cannot be observed from such a session
at all. The figures above come from driving the hook directly, not from watching it fire.

**Carrier count, stated precisely.** On `SubagentStart` this hook is the only carrier. On the main thread `hooks/user-prompt-zen-mode.sh` carries a partial second copy — the ranking obligation and its anti-inflation counterweight, not the whole block — because its brevity contract would otherwise license the very omission the rule forbids. That copy is hand-written rather than read from the marker block, which is a drift seam: `tests/structure/test-best-solution-first.sh` B14/B14a/B14b pin the full contract from this side, and Z101/Z103 in `tests/structure/test-zen-mode.sh` pin the short body zen-mode sends on every later prompt of a context generation. Note also what the fallback cannot do: zen-mode exits for any non-main principal and is not registered on `SubagentStart`, and the subagent leg does not need it: that leg ignores `hooks.bestSolutionFirst`, so every spawned child keeps the block whatever the flag says.

The **single carrier on the subagent leg** is the honest weak spot. Its failure modes are silent absence with one exception — a mismatched inherited `CLAUDE_PLUGIN_ROOT` exits `2` on stderr, as below; among them an unknown event, a malformed payload, a missing `node`, a config library that is absent, symlinked, or fails to load, and a rule file that is absent, symlinked, swapped between the pre-check and the open, oversized in FILE or in BLOCK, short-read, or malformed — every one exits `0` with no output, and no downstream check notices a reminder that never arrived. In particular a block re-wrapped across two markdown lines is not truncated — it is dropped entirely. The only place that shape becomes a hard failure is build time, which is why `tests/structure/test-best-solution-first.sh` drives all five malformed-block refusals against the hook's own parser and pins each clause of the block separately.

Pinning the clauses separately matters because the block's two halves pull against each other. It forbids letting a shortcut take the first slot by default, and it forbids treating that as licence to inflate scope: when the durable answer genuinely is to do less, that option goes first, on the merits. A block carrying only the prohibition would push every agent toward over-engineering, so the carve-out is pinned as its own check rather than trusted to survive an edit.

**The gap this paragraph used to record is closed, and the shape of the fix is worth keeping.**
Build-time pins govern only this repository's copy of the file, and at run time every refusal but
one is silent by design — the exception is a mismatched inherited `CLAUDE_PLUGIN_ROOT`, which
exits `2` on stderr. So on an installed tree nothing reported a rule that had stopped injecting:
`/zensu:doctor` verified that `hooks.json` points at files on disk, which catches a missing hook
but not a block that is present yet unreadable-as-a-block — nor a project that simply set the flag
to `false`, since the config row reports JSON validity and quoted-boolean traps but never resolved
flag state.

`ruleCarrierRows` in [`hooks/lib/zensu-doctor-report.js`](../hooks/lib/zensu-doctor-report.js) now
emits one row per carrier and distinguishes the four states that have four different remedies:
intact, intact-but-suppressed-by-its-own-flag, refused (absent, symlinked, malformed, short-read or
**oversized** — an over-long block is well-formed and refused on length alone, which is its own
branch), and not-checked-at-all when the reader module cannot be loaded. That last state is a row
rather than silence for the same reason the feature exists: a clean report must never mean "nobody
looked".

Two properties hold it up. It calls the same `hooks/lib/rule-block-v1.js` the hooks call instead of
re-implementing the marker parse, so the diagnostic cannot report on bytes the hook would have
refused. And every state is proven to DISCRIMINATE — `P5a`-`P5h` in
[`tests/structure/test-doctor.sh`](../tests/structure/test-doctor.sh) drive an intact fixture, a
re-wrapped block, an absent file, a disabled flag and a missing module, and assert that each
renders differently from the others. A row that rendered unconditionally would have reinstated the
silence it was added to remove.

Still open, and narrower: the row reports the carrier this plugin root ships, so a lineage-served
sibling install — which `servesRecordedRuntime` permits — is diagnosed through the executing tree
rather than the recorded one. That is the same limit the tamper-evidence sentence above states.

Finally, the rule yields where another contract already fixes an order or the option set. A skill that prescribes its offer sequence — `/zensu:pilot` derives its offers from a decision table — keeps that sequence, and this rule then governs only which options are in the set. A skill whose contract fixes the set as well and reserves an option for the user to name keeps that set too — the plan confirmation of a `/zensu:session-trail` takeover offers no answer option that leaves a linked session marked start out, and the user leaves one out by naming it — and the rule then governs one line beside the choice: the recommendation, marked as such, with its cost. Output whose shape an agent contract fixes, such as a reviewer's `CRITICAL` before `IMPORTANT`, is never reordered by it. The precedence is stated inside the injected block, so it travels with the directive instead of living only here.

## Context Added to Every Session

Zensu's hooks add text to every session that loads the plugin, whether or not a Zensu skill
runs. Measured on 2026-10-24 over the transcripts of 65 Zensu 0.29.0 sessions on one machine:
the census summed each transcript's `hook_additional_context` attachments, the text Claude
Code hands the model from a hook, and left out other plugins' text. All figures are
characters.

| When | Zensu text the model receives | Where it comes from |
|------|-------------------------------|---------------------|
| Fresh session start | 7,487 to 7,834 in most sessions, up to 11,234 | evidence discipline (939), the `[zensu-session-context]` line (about 430, it carries paths), the best-solution-first block (1,756), the orientation primer (about 2,500) and the model's copy of the banner (about 1,900 to 2,400; the same lines reach you as a system message) |
| First prompt of a context generation: the first prompt of a session and the first after `/compact` or `/clear` | 9,088, or 11,219 when the prompt names a planning keyword | the best-solution-first reminder (354), the full zen-mode contract (3,117), the full delivery-route reminder (5,617) and, for a planning keyword, the intent router (2,131) |
| Every later prompt | 1,751 to 5,253 | the reminder (354), the short zen-mode line (1,397), the short delivery-route line (2,532) when the reminder answers that prompt, and the hooks that speak only on a condition |

Automatic work capture landed after 0.29.0, so the census does not contain it: driving
`hooks/session-start-ai-work.sh` directly, its primer adds about 4,100 characters, depending on
the plugin path, to every main-thread `SessionStart`. The skill listing carries Zensu's skill
descriptions on top: between about 4,100 and 15,000 characters in the same sessions. These are field figures from one machine and nothing
re-derives them; `tests/structure/test-user-prompt-budget.sh` is what holds each prompt hook
under a declared ceiling, and the cost paragraph under [Best Solution First](#best-solution-first)
names every hook on the prompt channel. The switches are in
[Configuration](configuration.md#hook-opt-out): zen-mode, the delivery-route reminder, the
intent router and the best-solution-first reminder each have a key; evidence discipline and the
session-context line have none.

## Hook Output Size Limit

The host delivers a hook's `additionalContext` to the model inline only up to **10,000
characters**. Above that it saves the text to
`<session dir>/tool-results/hook-<id>-additionalContext.txt` and hands the model a
`<persisted-output>` wrapper instead: `Output too large (…KB)`, the file path, and a preview of
the first **2,000 characters**. When the last newline inside that window falls after character
1,000, the preview stops at that newline instead.

Measured on 2026-10-06 against Claude Code 2.1.288, the build the desktop app bundles: one
headless session ran three `UserPromptSubmit` hooks emitting 6,144, 8,192 and 10,240
characters. The first two arrived inline. The third arrived as the wrapper with a
2,000-character preview, and the saved file held all 10,240. The binary agrees: its threshold
constant is `1e4`, compared as `length <= 10000` on the JavaScript string, so the unit is
UTF-16 code units, not bytes. The same function receives the `additionalContext` of every
hook event; the binary also routes `systemMessage` and plain stdout through it, which was
read from the code and not measured.

Two rules follow for hook authors:

- **Stay well below the limit.** Text rendered into a directive at run time, such as a
  `printf %q` command carrying the plugin data root, changes length from machine to
  machine. `hooks/plan-approved-delegate.sh` keeps a ceiling of 9,000 characters for that
  reason. `D44` in `tests/structure/test-plan-approved-delegate.sh` drives both heredocs
  with the longest route field, counts the rendered record command at a fixed 300
  characters so that the checkout path cannot move the result, and fails above the ceiling. Until that check landed, the directive
  carried 12,453 (strict) and 12,966 (vanilla) characters before rendering and reached the
  model only as its preview.
- **Put what the model acts on first.** If a directive does cross the limit, its preview is
  all the model sees, and a directive that forbids tool calls before a question leaves an
  obedient model no way to read the saved file. `D44` therefore also requires the route
  field and the four option labels inside the preview.

The figure belongs to one host build, and an upgrade can move it. Re-measure before relying
on it. What the suite enforces is the 9,000-character ceiling, never the host's number.

## Typical Workflows

### New Product (Planning → Implementation → Release)

```
1. /zensu:bootstrap          → Create product, features, journeys, tiers
2. /zensu:implement ZEN-1    → Load context, plan implementation
3. /zensu:build                → The Zensu workflow, run by /zensu:implement in the main thread (vanilla; opt-in strict RED→GREEN)
4. review chain              → 3 or 5 parallel review-aspect agents → optional review-judge → consume-mode code-reviewer (Phase 6, Stop-enforced)
5. auto-fix loop             → Critical findings fixed in-thread (Important ones too under hooks.autoFixSeverity important or all, otherwise parked for the self-review), then re-reviewed, capped at autoFixMaxRounds; with hooks.reviewConvergence a re-review routes only CRITICAL findings and the IMPORTANT findings the judge raised, tagged [NOT FIXED] or cited on code the previous fix pass edited (every IMPORTANT finding when hooks.selfReview is off); with hooks.criticalReproduction a re-review CRITICAL routes only when a failing test reproduces it
6. /zensu:implement (steps 4-8) → Link tests, sources and docs, create a revision, validate
7. /zensu:security-review    → OWASP, threat model, release gate check
```

### Existing Codebase

```
1. /zensu:ghost-scan         → Discover features + journeys + docs (multi-agent fan-out); seat each at a v1 build-out baseline
2. /zensu:security-review    → Assess security posture per feature
3. /zensu:cover ZEN-7        → Backfill durable tests for a feature that has too few (a path glob, a PR or a behavior works as the target too)
```

### Hybrid (Existing Codebase + Forward Plan)

For a brownfield repo whose plan/vision doc also describes not-yet-built features:

```
1. /zensu:ghost-scan         → Import what is built (each feature seated at a v1 baseline); its Phase 6 creates the plan doc's not-yet-built items as planned features
2. /zensu:change             → A plan item added later: one planned feature per request, duplicate-checked first
3. /zensu:implement KEY-N    → Build the planned items; v1 revision at implement-time
```

No separate skill for the hybrid itself — ghost-scan creates the remainder inside its own window, and `/zensu:change` adds what comes later.

### One Change to a Tracked Product

```
1. /zensu:change             → One requested change: a new feature, a roadmap entry, a tier, a link, a deprecation or a merge
```

`/zensu:change` checks for a duplicate before every create, asks before a command that removes
or replaces data, and gives a new feature its priority, a Markdown description and a security
classification. The CLI write-gate names it in the deny of every command it routes.

### One Change, No Tracked Feature

```
1. Plan mode, approve the plan → Zensu asks which delivery route to take
2. Zensu workflow (/zensu:build) → Implement, verify every acceptance criterion, then the Stop-enforced review chain
```

`zensu:code-reviewer` is not a standalone reviewer: spawned without the REVIEW PACKET v1
that the workflow builds, it returns `REVIEW PACKET INVALID` and stops. To review a change
outside the workflow, use Claude Code's `/code-review`, or `/zensu:pr-team-review` once the
change is an open pull request.

## Graceful Degradation

The Zensu workflow and its review chain work **without a Zensu account**. No `zensu` CLI needed for:
- `/zensu:build` orchestration (vanilla by default; strict RED→GREEN when configured or switched per session)
- Code review (3 or 5 parallel specialist aspects → optional judge → consume-mode reviewer)
- Progress logging (`.zensu/logs/`) and planning (`.zensu/plans/`) — the log is path-redacted at write time and the plan by a best-effort main-thread PostToolUse pass, so a consuming repo can commit them as an audit trail; see [build-workflow.md](build-workflow.md#publication-safety-of-the-plan-and-log)

`/zensu:build` itself makes no `zensu` call, so a chain it closes leaves nothing in Zensu. The
tracking happens only in the skills that call the CLI, once it is installed and authenticated:
- `/zensu:implement` runs `/zensu:build` and then, in its own later steps, links tests and sources (`zensu link test`, `zensu link source`), publishes and links docs, creates a revision (`zensu features revision`) and validates the release gate (`zensu security validate`)
- `/zensu:pilot` updates feature status (`zensu features status`) as it moves a tracked feature along
- `/zensu:change` makes the one change a user asks for, such as `zensu features create`, `zensu roadmap add-feature` or `zensu features deprecate`
- `/zensu:security-review` records the review and its findings (`zensu security review`)
- `/zensu:docs` publishes code-grounded documentation and updates the docs score (`zensu link docs`)

The README's skill tables list what every skill needs, and its Data & privacy section what
each of these sends.
