# Work-order protocol

This file describes what the helper `hooks/lib/zensu-work-order.sh` and its runtime
`hooks/lib/work-order-v1.js` do. The skill body is the procedure; this file is the account behind
it.

## Work-order mode

A session is in work-order mode when all three hold:

1. `ZENSU_SESSION_TOKEN` is set. The runtime tests its presence only and never reads its value.
2. `.zensu/state/work-order/marker-<session-key-hex>.json` exists and binds this session's Session
   Control key.
3. The order's `client_session_id` maps to the same Session Control key. `--start` checks this
   before it writes the marker.

Outside work-order mode every work-order hook prints nothing and exits 0, and Autopilot behaves as it
did before.

## State files

All files live in `<project>/.zensu/state/work-order/` and end in the 64 hex digits of the session
key. Each is written to a temporary file and renamed into place.

| File | Written by | Holds |
|---|---|---|
| `marker-` | `--start` | order id, attempt, kind, repository, spec hash, plan-approval policy |
| `order-` | `--start`, `--bind-spec` | the last `zensu work get` answer |
| `lease-` | every successful renewal or event | lease seconds, last success time, recorded head, order status |
| `outbox-` | `--autopilot-begin`, `--drain`, a block, `ready_for_merge` or question send, and a refused lease whose replay got no answer | the bound Autopilot run id, the highest stage rank Zensu accepted, up to four block, `ready_for_merge` or question sends Zensu has not answered yet, and the code of a refused lease while their replay waits |
| `answers-` | renewals, `--start`, `--bind-spec`, the post-tool hook | answers to this order's non-blocking questions and the plan-wide decisions of `decision_log` not yet shown to the model, and the ids already shown |
| `answer-keys-` | renewals, `--start`, `--bind-spec` | the key of the last answer queued for each question, or found already shown by a runtime from before this file, which never rewrites it |
| `lost-` | the first lease loss | the code that proved it; created once, never replaced |
| `ended-` | the first outcome Zensu accepted, or the lease loss that ended the session | outcome, kind, whether Zensu accepted it; created once |
| `stop-` | the Stop hook | stops in a row without progress, and the progress key: the run id and ledger length, plus `#` and the summed revisions of the session's review evidence leases when the hook could read them |

## Stages

The Autopilot ledger is the outbox. Each ledger event maps to at most one stage, and only a stage of
a higher rank than the last accepted one is sent:

| Ledger | Stage |
|---|---|
| `START` | `planning` |
| `ORDER_SPEC_BOUND`, and any move to `AWAIT_TDD`, `TDD_RUNNING`, `GATES`, `CONVERGE`, `OPEN_PR` | `implementing` |
| `PR_OPENED` | `pr_open`, with the pull request URL, number, branch and full head |
| any move to `TEAM_REVIEW`, `FIX_FINDINGS`, `TEAM_REVIEW_IMPORTED` included | `reviewing` |
| any move to `VALIDATE`, `COVER` | `validating` |
| `DELIVERY_COMPLETE` | `ready_for_merge`, sent only by `--finish`, with the full head |

`PR_OPEN_REQUESTED` maps to no stage, so `pr_open` never precedes the pull request. Every stage
event carries `--client-name zensu-claude-code`, the plugin version, `--autopilot-stage`,
`--autopilot-run-id` and a `client_event_id` of `zcc-` plus 40 hex digits of a SHA-256 over the run
id and the ledger event id, so a repeated send replays instead of moving the order twice. Questions
and follow-ups name the CLI as their client, because `zensu work ask` and `zensu work followup` take
no `--client-name`.

## Binding the spec

`--autopilot-begin --work-order <id>` stores the binding `{orderId, attempt, specHash}` in the run
record. `--bind-spec --run <id>` then refuses a working branch without the order's prefix, refuses
a run that validates while `.zensu/plans/<order-id>.md` carries no active `AC-###` row
(`plan-criteria-unusable`, exit 8, before any stage is reported), reports `planning`, reads the
order again, refuses a spec that changed since `--start`, reports
`implementing`, and only after Zensu accepted `implementing` records `ORDER_SPEC_BOUND`, which moves the run from `PLANNING` to `AWAIT_TDD`. Zensu claims only
queued orders and starts every attempt at `claimed`, keeping the branch, the pull request and the
head of the earlier attempt, so a new attempt reports `planning` and `implementing` again. An order
already past `implementing` would be bound without sending a stage behind it.
The model cannot record `ORDER_SPEC_BOUND` through `--autopilot-event`, and a work-order run refuses
`PLAN_APPROVED`. Zensu marks a running order `spec_stale` when its feature changes and keeps the
spec hash, so `--bind-spec` blocks a stale order with `worker_error` just like a changed hash. An
edit after the bind is not caught; Zensu itself still accepts `ready_for_merge` then.

With `plan_approval = required`, Zensu refuses `implementing` until a person approved the
implementation plan for the current spec hash. An approved attempt reads the order timeline,
takes the last approval of that spec hash and the last `plan` artifact of the attempt it approved,
and compares the plan file at that commit with the plan file in the working tree. It pairs them by
attempt, not by list position, because Zensu sorts the timeline by event time and the session's
events carry the worker's clock while the approval carries the server's. A difference blocks the order with
`worker_error`. The run's `approvedPlanSha256` is the SHA-256 of the approved plan file; with
`plan_approval = auto` it is the order's spec hash. The VALIDATE stage reads its acceptance
criteria from `.zensu/plans/<order-id>.md`: `zensu-log.sh --autopilot-validate` checks that file
against `approvedPlanSha256` when a person approved it, and with `auto` its
`ACCEPTANCE PLAN UNAPPROVED` line says that no person did.

## Pushing

`--push` renews the lease, refuses an order that has not reached `planning`, and pushes
`HEAD` to the current branch with `--force-with-lease=refs/heads/<branch>:<recorded head>`, where
the recorded head is the head Zensu last stored for the order (none for the first push). A remote
branch that already holds the local head is not pushed again. After the push it sends a stage event
with the current stage and `--head`, so Zensu records the new head. Its `client_event_id` is derived
from the order, the attempt, the stage and the head, so the same head reported again at a later stage
is a new event, and a repeat at the same stage replays.

Zensu accepts an order branch only when it starts with the spec's `branch_prefix` (`wo-` today) and
refuses any other with `422 invalid_branch`. The runtime names a fresh order's branch from that
prefix and the first eight characters of the order id. `--bind-spec` and `--push` refuse a working
branch without the prefix before they send any stage or block event, and stage events leave such a
branch out.

`--open-pr --title <title> --body-file <path>` renews the lease, requires that Zensu recorded the
current head, and opens the pull request against the plan's integration branch, else its base
branch, through `zensu-vcs.sh`. It prints a JSON line with the URL and number. When the order names
a pull request, or the forge has an open one for the branch, it imports that one instead and adds
`imported: true`. An order whose pull request was closed or merged, or belongs to another branch, is
refused with exit 8, and nothing is opened.

## Taking over an order

A new attempt of an order that an earlier attempt worked on starts a fresh Autopilot run and takes
the rest from the order and the forge:

- `--start` releases every nonterminal Autopilot run in this project that is bound to the same order
  with a lower attempt. The release is a `CANCEL` with the event id `work-order-release-<attempt>`,
  recorded without the owner-activity check of `--autopilot-release`: Zensu claimed the order again,
  so the earlier attempt's lease is gone.
- The session continues on the order's branch, and `--push` pushes against the head Zensu recorded.
- `--open-pr` imports the order's open pull request.
- A work-order run keys its team review by the order, not by the run:
  `team-review:v1:<sha256(canonical({headSha,orderId}))>`, generated by
  `autopilot_work_order_review_operation_key` in `hooks/lib/zensu-autopilot-state.sh`. Every attempt
  can therefore recognize a review an earlier attempt published.
- `--review-import --run <id>` runs at `TEAM_REVIEW` before `TEAM_REVIEW_REQUESTED`. It reads the
  first-part review markers on the pull request through `zensu-vcs.sh --review-markers`, keeps the
  markers whose operation digest matches the order key for the marker's head, and of those the one
  whose head is the nearest ancestor of the pull request head. It records `TEAM_REVIEW_IMPORTED`
  with that marker, which moves the run to `FIX_FINDINGS` without a second publication. Without a
  match it records nothing and prints the order-bound `operationKey` the request must carry. The
  model cannot record `TEAM_REVIEW_IMPORTED` through `--autopilot-event`.

## Questions, follow-ups and the plan approval

`--ask` sends `zensu work ask` with a `client_event_id` derived from the order, the attempt, the
category, the question, whether it blocks and its default, so a repeat replays and the same question
asked again as blocking is a new question. It refuses with exit 2, before the CLI runs, a category
outside the six, more than 10 options, an empty, repeated or over-300-byte option, a default that is
not one of the options, and more than 20 requirement ids or one that is not `AC-`, `FR-` or `IF-`
with three to six digits. When Zensu answers with the order `blocked` — a blocking question
(`question`, or `spec_change` for category `scope`) or any question past the order's limit
(`escalated`) — the helper writes `ended-` with a successful outcome, cancels the local run and
exits 6. A person's answer requeues a `question` or `spec_change` block; an `escalated` order waits
until a person requeues it. A non-blocking question, `scope` included, only records the default.

`--followup` sends `zensu work followup` with a `client_event_id` derived from the order, the
attempt and the title, so a repeat replays; Zensu takes at most 20 per attempt. It refuses with
exit 2, before the CLI runs, a severity other than `low`, `medium`, `high` or `critical`, a title
over 200 bytes, a rationale over 2048 bytes, more than 20 paths, and a path that is not a clean
relative file path: no `./`, no trailing slash, no `..`, no wildcard. A refusal of a question or a
follow-up quotes Zensu's message, and for a text that is too long names the field to shorten.

`--start` and `--bind-spec` queue the answered entries of the order's `decision_log` — questions a
person decided for the whole plan — beside the answers, and the post-tool hook hands them to the
model as decisions that bind this order. A plan-wide decision made after `--bind-spec` reaches the
next session, not this one: the heartbeat carries only this order's answers. The hook hands each
answer over once per id and `answered_at` (the SHA-256 of its text when `answered_at` is missing),
so when a heartbeat carries a person's replacement of an automatic answer, the replacement reaches
the model, in place of a still-pending automatic answer, and tells it that the automatic answer no
longer holds.

`--plan-approval` needs the order at `planning` with `plan_approval = required`. It commits the plan
file when it is new or changed, with the message in the file whose absolute path `--message-file`
names, else with a fixed `docs(plan):` subject. It pushes through the push verb and sends an
artifact event of kind `plan` with the path, the commit, a one-line summary behind a fixed
`Implementation plan.` prefix with no markup, tags, brackets or quotes and, for a GitHub or GitLab
repository, the blob link built from the `host/owner/name` Zensu stores. When Zensu refuses the
summary as prose, the artifact goes once more with the summary
`Implementation plan for this work order.` instead; when it refuses the link with `invalid_url`,
for example because the repository name reads like a secret, the artifact goes once more without
the link. Both resends keep the `client_event_id`, because a refused event stores nothing. The
helper then sends `--blocked plan_approval`; Zensu ends the session on that block, and the helper
records a successful outcome. When Zensu answers the block with `plan_approval_not_required`, the
order's policy approves plans itself: the helper exits 8, and the session continues with
`--bind-spec`.

## Work-order hooks

Outside work-order mode all three print nothing and exit 0.

- `pre-work-order-gate.sh` (every tool) denies the prompt tools, every Claude Desktop session tool
  except `dismiss_task`, `mark_chapter`, `list_start_targets` and `read_widget_context` (so
  `spawn_task`, `start_session`, `hand_off_to_session`, `move_to_cloud` and any session tool a
  later Claude Desktop adds), `mcp__ccd_session_mgmt__send_message`, a raw `git push`,
  `gh pr create`, `glab mr create`, `gh pr merge`, `glab mr merge`, `zensu auth`, `zensu work event` and
  `zensu work heartbeat`, every other `zensu work` verb except `get`, `events`, `ask` and
  `followup`, every `zensu plan` verb that records a person's decision (`push`, `approve`,
  `finalize`, `abandon`, `confirm-merge` and `followup accept|dismiss`), and a command that prints, reads, unsets or overrides
  `ZENSU_SESSION_TOKEN` or sets, changes or removes `ZENSU_API_URL` in the spellings it knows: an
  assignment prefix, `export`, `declare` and their kin, `unset`, `env -u`, `env -i`, any long `env`
  option, `exec -c`, `printf -v`, `read`, `let` and a loop variable. It also denies `--api-url` on
  `zensu`. Zensu refuses `zensu work list`, `questions`, `policy get` and `repositories list` (alias
  `repos list`) for a session token, so their denial points at the order file. It finds the noun and
  the verb of a `zensu` call as the CLI does: a flag without `=` takes the next word, an empty word
  is skipped and `--` ends the search. It reads those words through the plugin's `hooks/lib/zensu-cli-words-v1.js`;
  when that module cannot load, it denies every `zensu` call that holds a word that could name a
  subcommand, because it can no longer tell which verb a call runs, and the denial says that the plugin installation is incomplete. It reads commands inside `bash -c`,
  `eval`, `env -S`, command substitutions and wrappers such as `env` or `sudo`. It reads every
  command three ways, with plain single quotes and with the ANSI-C quoting (`$'work'`) of bash and
  of zsh, and denies when any reading finds a forbidden command. When none does and the command
  holds `<`, `>` or `$`, through which an ANSI-C string can spell either, it reads it again with
  each redirection removed as bash, zsh or a POSIX shell
  removes it, so `2>/dev/null`, `>&2` or `&>file` in front of a program, a noun or a verb hides
  none of them, and it reads the command substitutions of a heredoc body whose delimiter is
  unquoted. It denies an option between `-c`
  and the command string, which it cannot judge. It renews the lease when due, and once the lease is
  lost or the session ended it denies every `gh`, `glab` and `zensu-vcs.sh` call, as it does while
  Zensu refused the lease and a send without an answer still waits for its replay; that denial
  sends the model to `--renew --force` before it tries again. It never allows anything.
- `post-work-order.sh` (every tool) renews the lease when due, drains the outbox, hands pending
  answers to the model, and ends the session when a direct `zensu work ask` blocked the order. It
  tells the model to stop when the lease is lost, naming the code, and when Zensu refused a stage.
- `stop-work-order.sh` blocks a Stop until the order reported an outcome.

The gate reads command text; a command assembled at run time, such as a script file the model wrote,
an interpreter one-liner such as `python3 -c`, or a spelling it does not know, is not judged. The
slot sandbox of the worker, not this gate, is the boundary.

The Zensu CLI write-gate of every session, `pre-bash-zensu-gate.sh`, leaves `zensu work ask` and
`zensu work followup` to `pre-work-order-gate.sh` in a bound work-order session. Every other
`zensu` mutation follows its ordinary rules there: a person's decision, a work-order protocol verb
and a CI upload are denied even inside a skill window, `zensu auth token` is denied before any of
those rules applies, and the deny of a person's decision points to a work-order question. This
skill opens no workflow window.

The worker starts the session through `harness/launcher.js` (`<absolute-plugin-root>/docs/work-order-mode.md`). The
launcher renews the lease when no renewal succeeded for a third of the lease time, terminates the
session once the lease is lost, and releases the session's nonterminal Autopilot run after the
session exited.

## Errors the helpers handle

The CLI prints a backend error as `error: <message> (status <n>, code <code>)`, possibly followed by
more context on the same line or on further lines, and under `--json` adds a last stderr line
`{"error":{"status":…,"code":…,"message":…}}`. Every helper call passes `--json`. The runtime reads
the JSON line first and the first `(status …)` group of the error text second; without a code it
decides by status and, for a `409`, by one more `zensu work get`. A failure without a status counts
as no answer, and is retried inside the retry budget, only when it shows that no answer came: the
CLI timed out, was killed or printed no `error:` line, or its line is a transport error
(`Post "<url>": …`), a body it could not read (`reading response body`, `invalid … response`) or a
network failure such as `connection refused`. Any other error the CLI printed itself — a flag,
argument, validation or setup error — is final: the helper sends it once, never retries it, and
names the zensu CLI as the refuser with the CLI's own line. Every message about either quotes that
line.

| Answer | Handling |
|---|---|
| any `401`; the codes `stale_attempt`, `runtime_cap`, `invalid_session_token`, `session_order_mismatch`, `session_token_required`, `work_orders_disabled` at any status; `403` or `404` without a code | lease lost: write `lost-`, deny every forge write, end |
| the codes `claim_not_confirmed`, `event_in_flight`, `draining` | retry with backoff inside the retry budget |
| `429`, `5xx`, no answer | retry with backoff inside the retry budget, then exit 7 |
| `plan_approval_required` | the plan-approval path; never retried |
| `invalid_transition` on a stage | the stage is already behind the order; counted as delivered |
| `409` without a code | probe the order: an unconfirmed claim retries, a missing plan approval reads as `plan_approval_required`, anything else as `invalid_transition` |
| any other code or `4xx` | final; the helper exits 8 and names the code |
| at `--start`, a CLI error without a status that says `ZENSU_SESSION_TOKEN needs the host` or `ZENSU_SESSION_TOKEN must hold` | setup error: the session has no host for the token, or the token is not a session token; exit 3 with the CLI's line and what the worker must change |
| any other CLI error without a status: a flag, argument, validation or setup error the CLI printed itself | final and never retried: exit 3 at `--start`, exit 8 elsewhere, each naming the zensu CLI and quoting its line |

A heartbeat that fails with a final answer, or that the CLI refuses, is treated as a lost lease
(code `cli_refused` for the CLI), because a lease Zensu does not renew cannot be relied on.

A final answer to a stage stops the outbox at that stage. `--bind-spec` and `--plan-approval` exit 8
and name the stage, and the post-tool hook tells the model to run `--finish --reason`. `--finish` on
a DONE run whose earlier stage or whose `ready_for_merge` Zensu refused blocks the order with
`worker_error` and a reason that names the stage and the code, so the order never waits for a report
that cannot come; the Stop hook's own sentence never replaces that reason. A `worker_error` block
whose reason Zensu refuses with `content_not_allowed` or `missing_field` is sent once more under the
same `client_event_id`, because a refused event stores nothing. The resend carries the generated
sentence that names the refused stage, or else a fixed sentence for the run's state, and the exit-6
message says that the stated reason was replaced. Any other final answer to a block writes no
`ended-`, so a later `--finish` reports the block again, and the Stop hook still lets the session
stop after its budget.

A block, `ready_for_merge` or question send enters `outbox-` before its first attempt and stays there
until Zensu answered it. Before any helper or the launcher records a lost lease, whether a renewal, a
stage or block event, a question, a follow-up or the order read met it, it replays those sends under
their `client_event_id`: Zensu answers a replay even after it ended the session, so a block it stored
ends the session as delivered instead of as a lost lease, also while the helper that sent it still
retries. A replay without an answer keeps the send and records no loss while the local lease lasts,
so the next call tries again; meanwhile the gate denies every `gh`, `glab` and `zensu-vcs.sh` call,
and only a renewal that succeeds lifts that again; an answer Zensu marks as a replay renews nothing.
Once the lease time has run out, the loss is recorded.
A replay Zensu refuses leaves the lease lost. A helper whose call ends the session this way reports
the ended kind, with exit 0 for a successful ending of `--finish` or `--plan-approval` and exit 6
otherwise.

## Ending

`--finish` reports the outcome and writes `ended-` once Zensu accepted it or the lease is lost. Zensu ends the session itself on
`ready_for_merge` and on every block, so a later call of any session route answers `401`; the
ended marker keeps the helpers from treating that as a new failure. Every ending also cancels the
local Autopilot run, so the Autopilot Stop guard releases the session.
