# Session Hub open decisions: the companion's side (step 3)

## Goal

Step 3 of the Zensu Session Hub's plan for answering a waiting session from the Hub
(`docs/plans/2026-11-19-session-interaktion-plan-1.md` in `MKITConsulting/zensu-session-hub`)
shows at a session's row in the Hub what the session waits for: the kind of decision and the tool,
and its content only when the user expands it. The Hub side (the decision store, the setting that
binds the channel and the row's notice) lands in the Hub's own pull request. This plan covers the
companion's side: the `PermissionRequest` hook that reports every open decision through the courier
launcher of step 2 and waits without deciding, and contract 2, which tells the Hub that this plugin
reports decisions.

## Decisions

| Decision | Choice | Reason |
|---|---|---|
| Event | `PermissionRequest`, matcher `*`, `timeout` 3600 | One hook sees every permission prompt, every `AskUserQuestion` and every `ExitPlanMode`; the Hub sorts them into `permission`, `question` and `plan`. An hour matches the Hub's own `HOLD`. |
| Process shape | The exec form `node <file>` without a shell | The hook is then a direct child of the session's engine, and its courier the engine's grandchild, which is what the Hub's peer rule admits. |
| Waiting | `WAIT_SECONDS` = 3590, ten seconds under the timeout | The courier ends, and the Hub lets the decision go, before Claude Code kills the hook. |
| Never decides | No output, exit 0 on every path | Claude Desktop keeps its own prompt open beside the hook; any output could be read as an answer. |
| End of the hook | `SIGTERM`, `SIGINT` and `SIGHUP` kill the courier and exit 0 | Claude Code ends the hook after a denial; the closed connection lets the Hub drop the row's notice at once. |
| Size | Every text, keys included, cut to 64 KiB on a character boundary, then to 16 KiB, 4 KiB, 1 KiB and 256 bytes until the line fits the channel's 256 KiB; as a last resort the tool alone with no input; any cut sets `cut` | The Hub cuts again to 64 KiB and marks the decision cut; a request must never fail on its size. |
| Input bound | At most 8 MiB on standard input and a session id of at most 128 bytes, else no request | A hook must not read without a bound. |
| Contract | `hooks/interaction-contract.json` declares contract 2, byte-identical to the Hub's `tests/fixtures/interaction-contract.json` | The Hub counts on open decisions only from installs that declare contract 2 (`PluginStatus.decisions`); contract 1 stays a channel without decisions. |
| Development courier | Unchanged from step 2: `sessionHub.allowDevelopmentCourier` in the user's own `~/.zensu/config.json` | No plugin option, so enabling the plugin asks nothing. |

## Requirements

| ID | Requirement | Evidence |
|---|---|---|
| AC-D1 | `hooks.json` runs `hooks/lib/session-hub-decision-v1.mjs` on `PermissionRequest` for every tool with a 3600-second timeout, and the plugin suite pins that entry. | `test-session-hub-plugin.sh`; R13 of `test-session-hub-receipt.sh` narrowed to the `UserPromptSubmit` entry. |
| AC-D2 | The hook relays one `decision` request with the session, the tool, the input, the permission mode, the folder and the cut flag, waits up to 3590 seconds, prints nothing and exits 0 on every path. | Unit cases of `session-hub-decision-v1.test.js`; live run below. |
| AC-D3 | Without a pointer, or with a socket that does not answer, the hook ends at once. | Live run: 58 to 60 ms with the Hub's setting off. |
| AC-D4 | Texts are cut as decided above and a cut request says so. | Unit cases of the cut rules. |
| AC-D5 | Ending the hook ends its courier, and the Hub drops the decision. | Unit case of `stopAll`; live run: the notice left the row 115 ms after `SIGTERM`. |
| AC-D6 | The contract file declares contract 2 and is byte-identical to the Hub's fixture. | `cmp` against `tests/fixtures/interaction-contract.json` of the Hub branch `claude/interaction-open-decision-a3027f`; I-checks of `test-session-hub-interaction.sh`. |
| AC-D7 | The new unit file runs in CI, and the registry, the classification and the overview agree. | `unit-files.v1.json`, `SUITE-OVERVIEW.md`; `lib-unit-registry.js` census, drivers and render checks. |

## Steps

| Step | Status | What |
|---|---|---|
| D1 | done | `hooks/lib/session-hub-decision-v1.mjs`. |
| D2 | done | `hooks.json` entry and contract 2. |
| D3 | done | Unit file, suite checks, registry, overview. |
| D4 | done | README section, `.claude/rules/session-hub-interaction.md` and `session-hub-companion.md`, the CLAUDE.md index line. |
| D5 | done | Live run against a Session Hub built from the Hub branch. |

## Evidence

- `node --test tests/structure/session-hub-decision-v1.test.js`: 15/15.
- `bash tests/structure/test-session-hub-interaction.sh`: 7/7.
- `bash tests/structure/test-session-hub-plugin.sh`: 93/93.
- `bash tests/structure/test-session-hub-receipt.sh`: 18/18.
- Live run on 2026-12-06 against a verification Hub built from the Hub branch (internal mode, an
  isolated home whose Claude Code registry held a stand-in entry of a real session): the hook,
  started from the session's own shell with `exec` so that the engine was its parent, was held while
  the entry read `waiting`; the row read "Waits for permission" with the tool `Bash`, folded, and its
  details showed the folder, the mode, the command and the description. A question and then a plan
  for the same session replaced each other; the replaced hook ended. A registry change ended the
  hook 840 ms later, `SIGTERM` removed the notice in 115 ms, and turning the setting off answered
  `withdrawn` and removed the pointer and the socket. With the setting off the hook ended in 58 to
  60 ms. The Hub's `VALIDATION.md` records the run in full.

## Not verified

- No real Claude Code session ran the hook: the installed companion is the released one, and a
  release of this change is the user's decision. The fields the hook reads (`session_id`,
  `tool_name`, `tool_input`, `permission_mode`, `cwd`) were not observed from Claude Code itself.
- Whether Claude Code writes `waiting` into its registry before or after it runs the hook; the Hub
  waits up to two seconds for either order.
- The full `tests/run-all.sh --ci` and the release gate with its install probe were left to CI.
- This repository keeps no `VALIDATION.md`; this plan and the pull request hold the evidence.
