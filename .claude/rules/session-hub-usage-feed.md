---
paths:
  - "plugins/session-hub/hooks/usage-feed.ts"
  - "plugins/session-hub/hooks/usage-feed-contract.json"
  - "tests/mods/usage-feed.test.ts"
  - "tests/mods/run-usage-feed-test.sh"
  - "tests/structure/test-session-hub-usage-feed.sh"
---

# Session Hub Usage Feed (`plugins/session-hub/hooks/usage-feed.ts` + `usage-feed-contract.json`)

The Zensu Session Hub reads each Claude account's five-hour and weekly limits by pressing
Claude's usage popover, one foreground change per account. The `session-hub@zensu` companion's
one hooks module writes each running engine's latest rate-limit reading into a directory the Hub owns, so an
account that works in Claude Code keeps current limits without that press. The popover read
stays the Hub's default, and the Hub works without the companion.

**One writer, the companion.** The `session-hub@zensu` companion, which carries
`/session-hub:session-trail`, ships the module and its contract as
`plugins/session-hub/hooks/usage-feed.ts` and `usage-feed-contract.json`. Zensu PLM ships no feed
of its own (`test-session-hub-usage-feed.sh` U11), so nothing writes `<session id>.json` by a
second rule. `tests/mods/usage-feed.test.ts` stays in PLM's tree and runs against a staged copy of
the companion through `tests/mods/run-usage-feed-test.sh`, because `claude plugin test` runs the
tests of the plugin directory it is given (U9b). `.github/scripts/session-hub-release-order.sh`
compares the feed only with a newest `vX.Y.Z` tag that still ships both feed files, so a
companion release after PLM's removal is not held to PLM's last copy
(`.claude/rules/session-hub-companion.md`). An installed PLM that predates the removal still
writes by its own rule until it is updated, and the last write wins.

**`usage-feed-contract.json` is the Hub's contract with this module.** The Hub keeps a byte copy
of it and pins it there; `test-session-hub-usage-feed.sh` U1 pins it here.
Changing the directory, the schema version, `record` or `rateLimit` is a contract change: raise
`usage.schemaVersion`, and the `v1` path segment with it when the layout changes, and change the Hub
in step. A key added to `usage.optionalRecord` is not: every Session Hub release that reads the feed
requires the keys `record` names, ignores every key it does not read, and judges a contract by its
schema versions, `directory`, `record` and `rateLimit` alone, so it keeps reading the records. A Hub
that reads an optional key treats its absence as a module that predates it and refuses a record
whose value of that key has another form than the one it reads, so once a released Hub reads an
optional key, the form of its value is part of the contract: `accountUuid` is `null` or one
lowercase hyphenated UUID, and changing that form raises `usage.schemaVersion`, because the Hub's
plugin check reads no optional key and would keep judging the contract supported. U3 and U5 hold the
module's constants and its two object literals to the file; the record literal lists the `record`
keys and then the `optionalRecord` keys, in their order.

**Opt-in is the Hub's directory.** The module writes only while
`<config root>/zensu/session-hub/v1/usage` exists as a real directory and not as a link.
`$.fs.write` creates missing directories, so the module checks with `$.fs.exists` and
`$.fs.stat` first and never creates one. The config root is `CLAUDE_CONFIG_DIR`, trimmed, when it
names an absolute path; a relative one writes nothing and never falls back to `HOME`; otherwise it
is `$HOME/.claude`. The receipt hook resolves the same root through `path.resolve` and
`os.homedir()`, which the module does not have; the two agree for every absolute root on macOS
and Linux. The `exists` call is not needed for correctness, because `stat` rejects a missing
path and the rejection is caught; it keeps the common case, a machine without the Hub, free of
rejected calls.

**What a record holds.** `schemaVersion`, `sessionId` (`$.session.id()`, a lowercase hyphenated UUID
or nothing is written), `observedAt` (integer milliseconds of `$.clock.now()` at the moment the
module last proved the reading new, see When it writes) and `rateLimits`: at most eight unique
`{kind, percentUsed, resetsAt}` entries, `kind` matching `^[a-z][a-z0-9_]{0,31}$`, `percentUsed`
finite and not negative (an exceeded spend limit passes 100), `resetsAt` an ISO 8601 timestamp or
`null`. A reading left with no valid window writes nothing, so every record carries at least one.
The optional `accountUuid` comes last: the Claude account `CLAUDE_CODE_ACCOUNT_UUID` names, trimmed
and lowercased, when it is one lowercase hyphenated UUID, and `null` otherwise, a read of the
variable that the engine refuses included, so the field never costs the reading. Claude Desktop set
that variable for the engines it started on the release checked: on 2026-12-03, 54 of 54 live
Desktop engines on one Mac carried it, each equal to the Claude account directory of its session's
Claude Desktop record; older releases were not checked. The one terminal session there had none. A
process started from an engine's shell inherits the variable, so it names the account whose Claude
Desktop the writing engine descends from, not the login that wrote the reading. The module never
reads `oauthAccount` of `~/.claude.json`, the fallback of a terminal engine, because that file can
name another account than the credentials the engine uses, and it reads no credential. The Hub lets
the field only confirm the Claude account of the session's Claude Desktop record: it joins a record
that names an account through that Desktop record only while the Desktop record names the same
account. A record that names none, or another Claude account than its Desktop record, joins only
through an engine of that session the Hub has seen since it started, whatever the record names, for
as long as the session's file exists, after the engine ended too. U6 holds the module to the six
engine calls the feed needs and to the three environment names, so any new `$` call fails CI until
it is reviewed.

**When it writes.** The module writes a reading only once it has proven it new, because a measure
says nothing about the age of its windows. Two events prove it. The `turn.complete` hook, after
`next(e)`, reads the clock when a turn of the main loop or of a subagent ended with
`reason: 'answer'` and `usage`: that turn's last response has just arrived, and its headers
carried the windows. The `session.measure` hook, after `next(e)`, reads the clock when a window
differs from the reading of the measure before it: another percentage or reset, or a kind that was
not there. Only a response changes the windows, and the engine raises a measure as it applies a
move of a whole point, which is every move, because subscriptions report whole percentages (755
windows in the Hub's folder on 2026-11-02, none with a fraction). A window that only left, because
its reset passed, proves nothing. A measure writes when the newest proof is later than the one its
last record carried, and stamps the record with that proof's time; a measure that follows no newer
proof writes nothing, whatever `e.changed` names. The first measure after a load proves nothing,
because it has no reading to compare with. The state lives in the closure of `register`, one per
loaded module in each engine process, as the windows are one per process: a reload starts it over,
so an idle engine writes nothing after a reload, and `/clear` keeps it, so the new session id gets
a record only after a new proof, because the module asks `$.session.id()` at every write. A write
that fails or finds no directory leaves the proof unwritten, and the next measure writes it.
Nothing is written on `session.start` either: `$.session.usage()` there holds the engine's last
response, which the live check below found to be minutes or hours old. An idle engine writes
nothing, so its record ages and the Hub judges it by `observedAt` and `resetsAt`.

**Never `turn.step`.** A `turn.step` hook could date a reading by the send time of its request, but
whenever any plugin hooks `turn.step`, Claude Code 2.1.316 routes every model request of the
session through its function-hook stream layer. This plugin would do that on every machine it is
installed on, with or without the Hub, for a feature only the Hub reads. U7 holds the module to
`turn.complete` and `session.measure`.

**Why `e.changed` proves nothing.** Read from the Claude Code 2.1.316 binary on 2026-11-02: the
engine raises `session.measure` at the end of a turn when a unit moved and on every change of the
account's limit status, a change of the status alone counts as `rateLimits` changed, and the
input's `rateLimits` are always the windows of the last response the engine applied. The engine
also changes the status without a response, for example when it takes over limits a remote
session reports or when a usage-limit wall ends, so such a measure carries windows of any age,
and a record stamped at the time of the write would give them a fresh time.

**Live check, 2026-10-18.** Run with the owner's approval:
the module installed as a throwaway plugin from a local directory marketplace into the real
`~/.claude`, the usage directory created by hand at 0700. Within two minutes 31 Claude Desktop
engines (2.1.299) that were already running loaded it live, with no prompt and no restart, so a
running engine needs no `/reload-plugins` to load a newly installed module.
Each wrote a record from `session.start`, and those records carried
each engine's last API response: in one account, records written within 80 seconds ranged from
13 % / 63 % (an engine idle since 16:38) to 37 % / 70 % (the only busy engine), and only the busy
engine matched `get_usage` (37 % / 70 %, same resets). That is why `session.start` writes nothing.
Every record joined `~/.claude/sessions/<pid>.json` by `sessionId`, and six distinct weekly
reset times showed engines of at least six accounts.

**Live re-check, 2026-10-18 19:54–20:05.** Probe version 0.1.1 of the module, which wrote nothing
on `session.start`, was reloaded in every running Desktop engine through `claude plugin disable` and
`enable`. No idle engine wrote anything after the reload, so no burst of start records appeared;
only the about eleven busy engines wrote, at their turns. Three of them each wrote two consecutive
records with identical percentages (48 % / 73 % at 19:55:49 and again at 19:57:13, for one), so
`cost` moves on subscription turns and `observedAt` advances without a whole-point move. All
engines of one account showed the same values at each moment, and that account's newest record
(51 % / 73 % at 20:04:50) matched `get_usage` (51 % / 74 %, same resets) within one point.

**It never disturbs the session.** Both hooks await `next(e)` first and catch everything they do
after, so each event keeps the engine's answer, no hook sits on the model's stream, and nothing is
printed. A module whose `register` throws leaves the classic hooks and skills running, measured on
2.1.299.

## Tests

- `tests/mods/usage-feed.test.ts` runs through `tests/mods/run-usage-feed-test.sh`, which copies
  the companion and the test file into a temporary directory and runs `claude plugin test` there: the record's exact fields and
  its stamp, the end of the answered turn rather than the write; the account a trimmed, upper-case
  `CLAUDE_CODE_ACCOUNT_UUID` names, lowercased, and `null` without the variable and for each of
  seven values that are not one UUID, one test each, because `mock.env` copies the map it is
  given, and for a read of the variable that the engine denies; nothing written without a newer
  proof, a status change with no response and the first measure after a load included; a moved,
  appeared or reset window proving a reading and a window that only left proving nothing; every
  answered turn, a subagent's too, writing again at steady windows; an interrupted, failed or
  refused turn and one without `usage` proving nothing; `/clear`; a directory that appears later
  keeping the reading's time; nothing written on `session.start` or while the directory is missing
  or is a file or link; malformed session ids; the config-root ladder; malformed windows; and a
  failed write that the next measure repeats. An op answered by a test hook returns `{ value }` or
  `{ deny }`. The file passed on 2.1.301, 2.1.305 and 2.1.316 on 2026-11-02. `claude plugin test`
  does not descend into
  `node_modules` (measured on 2.1.301 with a planted failing test). CI has no Claude Code, so CI
  never runs this file.
- `tests/structure/test-session-hub-usage-feed.sh`, in `ciStructureTests`, reads the module as
  text: U1 contract bytes, U2 the companion's `modules` entry, U3 constants, U4 the sibling receipt directory,
  U5 the literals, the record's `record` keys followed by its `optionalRecord` keys, U6 the calls
  and environment names, U7 the two events, U8 type-only imports, U9
  the module test's presence, U9b the runner, U10 one documented Claude Code minimum, U11 that
  PLM ships no feed.
- `claude plugin validate plugins/session-hub` reports the hooks, calls and environment reads the
  engine sees.

## Coupled sites

The `modules` entry in `plugins/session-hub/hooks/hooks.json`; the contract and the Hub's copy;
the runner in `tests/mods/run-usage-feed-test.sh`; the
constants and literals U3 and U5 extract (`SCHEMA_VERSION`, `USAGE_DIRECTORY`, `const record`,
`readings.push`); and the documented minimum, `MIN_CLAUDE_CODE` in the suite against every minimum `README.md`, the
companion README and `docs/` state, which U10 reads.

## Version

`patch`, walked against `.claude/rules/runtime-lineage.md`: the module writes no Zensu session
state, joins no strict key set, returns no `permissionDecision`, renames no hook and changes no
matcher, and adds no config key; its `turn.complete` hook registers no classic hook and changes no
answer. `hooks/hooks.json` gains a top-level key, and every reader of
that file in this tree reads `.hooks` alone. The raised Claude Code minimum is a host
requirement, stated in the docs and the upgrade notes, and no lineage change. PLM's copy left
in a `minor` release, which also removed PLM's receipt hook (`.claude/rules/session-hub-receipt.md`).

## Known gaps

- The module API is early access and can change in any Claude Code release, and Anthropic's
  remote flag `tengu_plugin_hooks_modules` can switch modules of installed plugins off. The feed
  then writes nothing and the Hub keeps its popover read.
- Nothing enforces the 2.1.296 minimum, and an older engine skips the module. With the plugin
  installed from a marketplace, which is how users get it, 2.1.280 printed nothing into
  `claude -p` output and named the reason only in its `--debug-file` log: the
  `tengu_plugin_hooks_modules` rollout flag was off by default, its GrowthBook cache still cold.
  Loaded through `--plugin-dir`, as in local development, the same engine printed a
  `hooks module not loaded` notice into the `-p` output instead.
- The module ran under `claude plugin test` on 2.1.301, 2.1.305 and 2.1.316, and those engines set
  a turn's `reason` alike. 2.1.296 to 2.1.300 were no longer installed to check; an engine that
  cannot load the module writes nothing.
- A stamp can be later than the measurement. The end of an answered turn comes after its last
  response and after the Stop hooks that follow it. A move of less than a whole point raises no
  measure, so a later measure stamps it when it comes, which needs a reading with a fraction.
- A step a plugin answers itself, with `usage` and without `next`, makes its turn count as
  answered although no request reached the API.
- A session's first reading waits for the end of its first answered turn, because the first
  measure after a load only sets the reading to compare with.
- `$.fs.write` is not atomic; the Hub treats an unparsable file as not yet written.
- The directory can vanish between the check and the write, and the write then re-creates it
  with default modes. `$.fs.stat` reports no mode or owner, so the module cannot check the Hub's
  0700, and only the last path component is checked for a link.
- A `CLAUDE_CONFIG_DIR` other than the root the Hub reads moves the records where the Hub does not
  look, as it does for receipts.
- A config root that is not a POSIX absolute path writes nothing, which covers native Windows;
  the Hub is a macOS app.
