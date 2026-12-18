---
paths:
  - "plugins/session-hub/hooks/interaction-contract.json"
  - "plugins/session-hub/hooks/lib/session-hub-courier-v1.mjs"
  - "plugins/session-hub/hooks/lib/session-hub-decision-v1.mjs"
  - "plugins/session-hub/hooks/hooks.json"
  - "plugins/session-hub/.claude-plugin/plugin.json"
  - "tests/structure/session-hub-courier-v1.test.js"
  - "tests/structure/session-hub-decision-v1.test.js"
  - "tests/structure/test-session-hub-interaction.sh"
---

# Session Hub Interaction Channel (`hooks/lib/session-hub-courier-v1.mjs` + `session-hub-decision-v1.mjs` + `hooks/interaction-contract.json`)

The Zensu Session Hub opens a channel that a session's hook or hooks module can reach: the plugin
starts the courier, a small signed program inside the Session Hub app, which connects to the Hub
over a Unix socket, checks that the Hub is at the other end and relays one line each way. Steps 2
and 3 of the Hub's plan for answering a waiting session from the Hub built it; the Hub side is
described in `docs/session-interaction.md` of `MKITConsulting/zensu-session-hub`. Step 2 shipped the
contract file and the launcher, step 3 the `PermissionRequest` hook that uses the launcher to tell the
Hub what a session waits for; a later step adds answering and the module side.

**`hooks/interaction-contract.json` is the Hub's contract with this plugin.** The Hub byte-copies it
to its own `tests/fixtures/interaction-contract.json`, and its `plugin.rs` reads this file of every
installed copy of the plugin: it shows the channel in its move dialogs while every copy that
applies declares contract 1 or 2 with protocol 1, the pointer path, the 262144-byte line bound and
the courier's identifier and team, and it counts on open decisions only from contract 2, the
contract of a plugin whose hook reports them. `test-session-hub-interaction.sh` I1 pins it here byte for byte.
Changing any field is a contract change: raise `interaction.contract` and change the Hub in step.
The unit file holds the launcher's constants to the file.

**Who trusts whom.** The launcher trusts the courier only after
`/usr/bin/codesign --verify --strict -R=<requirement> <courier>` exits 0, where the requirement is
`anchor apple generic and certificate leaf[subject.OU] = "3P6C5C4S5B" and identifier
"dev.zensu.session-hub.courier"`, the one the Hub's packaging signs the courier for. The `-R=` and
the requirement text travel as one argument: codesign reads an argument that starts with `=` as
requirement text, so `-R==…` is a syntax error. Measured on 2026-11-28 with an empty environment,
as the launcher runs it: `/bin/ls` against `anchor apple` exited 0 and against the courier's
requirement exited 3. The courier trusts the Hub only through the audit token of the socket's peer,
and the Hub trusts the courier through the same check and through the courier's process chain,
which must lead to the engine of a live session the Hub samples. The pointer the Hub writes is only
a hint: a courier that fails the check is never started, whatever the pointer names.

**The development courier.** A development build of the Hub runs with a courier that Cargo built
without the release signature. `"sessionHub": { "allowDevelopmentCourier": true }` in the user's own
`~/.zensu/config.json` admits a courier that fails the codesign check, but only under its own file
name, `zensu-session-hub-courier`, which is the rule the Hub's debug builds apply to their peers; it
belongs only on development Macs. The plugin declares no `userConfig` for it, so no user who
installs the plugin meets a development switch, and the launcher never reads a project's
`.zensu/config.json`, so a cloned repository cannot switch it on. `developmentCourierAllowed(home)`
opens the file with `O_NOFOLLOW` and `O_NONBLOCK`, reads it only when it is a regular file of at
most 1 MiB owned by the user, and answers true only for the boolean `true`. The caller hands that
answer to `relay` as `allowUnsigned`, and `unsignedAllowed` accepts only the boolean `true`.

**The pointer.** `<config root>/zensu/session-hub/v1/hub.json`, with the config root of the usage
feed: `CLAUDE_CONFIG_DIR`, trimmed, when it names an absolute path, nothing for a relative one, and
`$HOME/.claude` otherwise. The launcher opens it with `O_NOFOLLOW` and `O_NONBLOCK`, reads it only
when it is a regular file of at most 64 KiB owned by the user, and takes `socket` (absolute, at most
103 bytes, the limit of a Unix socket address) and `courier` (absolute) only while `schemaVersion`
and `protocol` are 1. Unknown fields are ignored.

**The relay.** `relay(request, settings)` turns the request into one line, `{"v":1,…}` with a
newline, at most 262144 bytes, and refuses another `v`; reads the pointer; checks the courier; and
only then starts it as `<courier> --socket <socket> --wait <seconds>` (1 to 3600, default 10) with
an empty environment, the line on standard input and standard error discarded. It reads at most
262144 bytes of standard output and stops the courier when the reply is longer or when the wait
and a 5-second start allowance have passed. It answers `{ ok: true, reply, trust }`, with `trust`
`signed` or `unsigned`, or `{ ok: false, reason }`: `request`, `no-pointer`, `untrusted`, `spawn`,
`usage` (exit 64), `no-hub` (69), `transport` (74), `unverified` (77), `exit` (any other exit),
`reply` (not exactly one protocol-1 object on one line) or `timeout`. A reply is accepted only as one
line that ends in a newline and holds an object with `"v": 1`. The launcher writes nothing.

**The decision hook.** `hooks.json` runs `node ${CLAUDE_PLUGIN_ROOT}/hooks/lib/session-hub-decision-v1.mjs`
on `PermissionRequest` for every tool (`"matcher": "*"`) with a `timeout` of 3600 seconds; the Hub's
spike held one for 50 minutes in Desktop, and Desktop keeps its own prompt open beside it, so a
waiting hook never blocks the user. The hook reads at most 8 MiB of the event from standard input,
takes only `hook_event_name: "PermissionRequest"` with a non-empty `session_id` of at most 128
bytes and a non-empty `tool_name`, and relays `{ kind: "decision", session, tool, input, mode,
folder, cut }`: `tool_input` (null when absent), `permission_mode` and `cwd` (null when absent or
not a non-empty string). Every text, keys included, is cut to 64 KiB on a UTF-8 character
boundary, then to 16 KiB, 4 KiB, 1 KiB and 256 bytes until the line fits 262144 bytes; when none
fits it relays the request without input, mode and folder. Any cut sets `cut`. It hands the relay
`allowUnsigned: developmentCourierAllowed()` and a wait of 3590 seconds, ten below the hook's
timeout, so the courier gives up before Claude Code ends the hook. It never decides and never
prints: it ignores every reply, `withdrawn` included, and always exits 0. It tracks the courier it
starts and kills it on `SIGTERM`, `SIGINT` and `SIGHUP`, so the Hub sees the connection close and
lets the decision go as soon as Claude Code ends the hook, which it does when the user denies in
Claude's own prompt. An answer the user gives there does not end the hook; the Hub then lets the
decision go when the session's registry entry changes. Without a Hub, with its setting off (the Hub
then removes its pointer and socket) or with a socket that does not answer, the hook ends at once.

## Tests

- `tests/structure/session-hub-courier-v1.test.js` (22 cases): the constants against the contract,
  the development-courier switch and every refusal of its file, the manifest without `userConfig`,
  the config root ladder, the pointer path and every refusal of the
  pointer, the request and reply line rules, the codesign arguments, bound and empty environment,
  a real refusal of `/bin/ls`, which also holds on Linux, where no `codesign` exists, the trust
  rule, and the relay against a stand-in courier that a test runs through `process.execPath`:
  its arguments and environment, every exit, every malformed reply, a courier that never answers
  and one that cannot start, and that nothing starts before the request, the pointer and the
  courier passed.
- `tests/structure/session-hub-decision-v1.test.js` (15 cases, 4 of them skipped on Windows): the
  hook's `hooks.json` entry and its wait inside the hook timeout, the cut on a character boundary,
  keys included and without touching a prototype, the request it builds and every event it
  ignores, the smaller bounds until the line fits and the request without content, what it hands
  the relay, a relay that fails, a missing pointer, and against a stand-in courier the exact line
  and the `withdrawn` reply, a courier that ends when the report stops, and the hook run as a
  process: no output and exit 0 with and without a Hub, and a `SIGTERM` that takes its courier
  with it.
- `tests/structure/test-session-hub-interaction.sh`, in `ciStructureTests` and in
  `.github/scripts/session-hub-release-gate.sh`: I1 the contract bytes, I2 and I5 the two unit files,
  I3 a manifest without `userConfig`, I4 the launcher's static `node:` imports, I6 the decision
  hook's static imports (`node:` builtins and the launcher) and that it writes no output.
  `test-session-hub-plugin.sh` H1 lists the files and H3 the hook entries.

## Coupled sites

The contract here, the Hub's `tests/fixtures/interaction-contract.json` and `interaction_of` in its
`src-tauri/src/plugin.rs`; the requirement, which the Hub spells in `src-tauri/src/courier/peer.rs`
and signs for in `scripts/release-policy.mjs`; the courier's exit codes, `courier::Failure` in the
Hub; the socket bound, `wire::MAX_SOCKET_PATH`; the line bound, `wire::MAX_LINE`; the pointer's
fields, which the Hub's `src-tauri/src/plugin_channel.rs` writes; the decision request's fields,
`wire::Request::Decision`, and the 64 KiB field bound, `decisions::MAX_FIELD`, which the Hub applies
again on its side.

## Version

Step 2 was a minor release of the companion: a new contract file, a new library module and a new
key it reads from `~/.zensu/config.json`. Step 3 is a minor release too: a new hook and contract 2.
Nothing in PLM's tree changes, so PLM's runtime lineage is untouched.

## Known gaps

- The hook starts `node` for every permission request of every session, with or without a Hub, and
  `/usr/bin/codesign` as well while the Hub's pointer exists, that is while its setting is on.

- Between the codesign check and the start lies a short window in which the file can be replaced.
  The Hub's plan accepts it: whoever can do that can already change Claude's own configuration.
- The check has not yet met a courier from a signed Session Hub release. Session Hub 0.4.0 is the
  first release that bundles one, and the Hub's packaging verifies it against the same requirement.
- With the switch on, any file named `zensu-session-hub-courier` passes the launcher's check, which
  is why the switch is for development Macs only; a signed Hub still sends such a courier no byte,
  because it checks the courier's code itself.
- A `CLAUDE_CONFIG_DIR` other than the root the Hub writes under finds no pointer, as it finds no
  receipt; the Hub also samples sessions only below `$HOME/.claude`.
