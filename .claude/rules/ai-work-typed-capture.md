---
paths:
  - "hooks/lib/ai-work-outcome-v1.js"
  - "hooks/lib/ai-work-capture-v1.js"
  - "hooks/lib/ai-work-preflight-v1.js"
  - "tests/structure/ai-work-capture.test.js"
  - "docs/ai-work-capture.md"
---

# Typed AI Work Capture Messages (`hooks/lib/ai-work-outcome-v1.js`)

**One owner for every capture message.** `hooks/lib/ai-work-outcome-v1.js` maps each failure of the
capture helper to one internal code and renders one fixed message for it. `BODY` is the only text a
user or the model sees. A thrown `CaptureFailure` keeps an internal message for diagnostics and for
the tests that pin a refusal reason, and no output path prints it, except `invalid_request`, whose
message names the plugin's own refusal reason. `CODES` exports the code list, and the unit case
`the capture doc lists every typed code and names the version thresholds the module uses` requires
a table row in `docs/ai-work-capture.md` for each code.

**What the helper reads from a failed CLI call.** zensu-cli from v0.18.0 through at least v0.23.0
(`WriteError` in `internal/cmd/erroroutput.go`) writes `error: <text>` and, with `--json`, one JSON
line `{"error":{"status","code","message"}}` on stderr, leaving out an empty status or code. The
helper reads only that last line: an integer status from 100 to 599 and a code matching
`^[a-z][a-z0-9_]{0,63}$`, the CLI's own `printableCode` rule. A line without a status is tested,
never printed, over the first 500 characters of its message, as the work-order reader cuts it,
against `NO_ANSWER`, a hand copy of `NO_ANSWER_RE` in `hooks/lib/work-order-v1.js`: a match is
`server_unreachable`, anything else `cli_refused`, a local refusal such as a missing personal login.
The unit case `a status-less error line that names no server answer is server_unreachable, as the
work-order reader decides` requires both pattern literals to be equal and sends one stderr sample per
part of the pattern, one that ends exactly at the cut and one that ends one character past it,
through both readers (`cliOutcome` and
`classifyFailure` of the work-order module), so a change to one copy that the other does not follow
turns it red. `SERVER_CODES` maps the backend's
codes; any other status or code is `server_refused`, which names only the HTTP status and a valid
code. A `context` 404 is `feature_unavailable` only when the call carried `--feature`; any other
`context` 404 is `server_outdated`, because a server older than the product-scope backend answers a
missing route that way.

**Version order is the floor module's order.** `compareVersions` is a hand copy of
`compareVersions` in `hooks/lib/zensu-cli-version-v1.js`, where a prerelease sorts below its release.
The unit case `the message version order is the floor module order, prereleases included` compares
both over one version set. It is a copy rather than an import because the four port repositories
ship this module byte-identically and have no floor module. Two thresholds use it:
`UPDATE_COMMAND_SINCE` 0.19.0, the first zensu-cli with `zensu update`, and `ARTIFACT_URL_SINCE`
0.20.0, the first whose review-file decoder accepts `artifactUrl`; that decoder rejects unknown
fields. `reviewSupport` refuses an `artifactUrl` review file on an older CLI before a submission is
frozen or sent. It is the one version comparison that refuses, because that CLI would reject the
file: a capability fact, not the floor, which still only warns. The unit case `the capture doc lists every
typed code and names the version thresholds the module uses` pins both thresholds in the doc; `P10b` pins the doc's floor copies (`.claude/rules/zensu-cli-floor.md`).

**Facts vary a message, never foreign text.** The helper passes `session`, `apiUrl`, `cliVersion`,
`productId`, `phase` (`checkpoint` for a checkpoint and the Stop hook), `pending` (the receipt held a
submission that was still pending when the checkpoint began), `existing` (a non-legacy receipt
whose CLI check now fails), `found` and `tokenSession` (`ZENSU_SESSION_TOKEN` is set; the value is
never read or printed). `found` has three states: `true` when `zensu --version` ran and failed for a
reason other than ENOENT, `false` on ENOENT, also from a capture call, and `null` when it never ran,
for example because the caller's budget was spent; `null` names the retry and the install steps,
because the helper cannot tell a slow CLI from a missing one. `phase` sets the ending of six codes
only, `cli_unavailable`, `cli_incompatible`, `server_outdated`, `reporter_outdated`, `scope_required`
and `feature_unavailable` (`ENDING`): begin and preflight end with "No work was captured", a
checkpoint with "This commit was not submitted; the goal and its earlier reports are unchanged",
because that goal may already hold submitted results, and a checkpoint with `pending` says that the
earlier submission may already be on the server. Every other code keeps its own fixed ending, and
the unit case `the capture doc lists every typed code and names the version thresholds the module
uses` requires every `ENDING` text in the doc. `existing` adds the PATH check before reinstalling,
`found: true` replaces the install commands with the PATH check and an update through the owning
channel, and
`tokenSession` turns `cli_refused`, `login_required` and `account_mismatch` into
`work_order_session`, because capture accepts only a personal CLI OAuth login and the work-order gate
denies `zensu auth`. Installer commands are left out only for a host the helper knows to be self-hosted, which is
sent to its distribution or administrator, in the message and in `guidance`; the SaaS default
`https://api.zensu.dev` gets them, and a host the helper does not know yet gets both. `sessionFacts`
carries no `apiUrl`, and the CLI checks of preflight and of a first `begin` run before a receipt or a
context answer names the host, so their refusals name both.

**The Stop channel.** Claude Code 2.1.330 shows a Stop hook's `{"systemMessage"}` line to the user as
`Stop says: …` and gives the model nothing; plain Stop stdout reaches only the transcript (measured).
The hook prints one such line for a typed failure, a CLI refusal, a paused goal or a new submission,
and nothing for `not_started`, `no_new_commit`, `uncommitted_work`, `already_submitted` and
`capture_disabled`. Only the hook treats a workspace outside Git as `not_started`
(`checkpoint({ hook: true })`); a direct `checkpoint` fails with `git_failed`, so an explicit review
file is never dropped silently. The review link is rebuilt from the parsed URL's origin and path and
the `unit` and `result` ids, so no fragment, extra parameter or control character from the server
reaches the message.

**Bounds that do not move.** The receipt keeps schema 1 and its key set, pinned by the unit case
`a begun receipt keeps schema 1 and its key set`. Every refusal and preflight result states the floor
as `minimumVersion`, and the capability probe, not the version, decides compatibility.

**Ports.** zensu-codex, zensu-copilot, zensu-kiro and zensu-antigravity carry
`ai-work-outcome-v1.js` byte-identically and generate their capture helpers from this one, so a change
here is ported there before any of them releases.

**Version: patch.** No schema, key set, hook registration or matcher changes.
