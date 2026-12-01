---
paths:
  - "plugins/session-hub/hooks/interaction-contract.json"
  - "plugins/session-hub/hooks/lib/session-hub-courier-v1.mjs"
  - "plugins/session-hub/.claude-plugin/plugin.json"
  - "tests/structure/session-hub-courier-v1.test.js"
  - "tests/structure/test-session-hub-interaction.sh"
---

# Session Hub Interaction Channel (`hooks/lib/session-hub-courier-v1.mjs` + `hooks/interaction-contract.json`)

The Zensu Session Hub opens a channel that a session's hook or hooks module can reach: the plugin
starts the courier, a small signed program inside the Session Hub app, which connects to the Hub
over a Unix socket, checks that the Hub is at the other end and relays one line each way. This is
step 2 of the Hub's plan for answering a waiting session from the Hub; the Hub side is described in
`docs/session-interaction.md` of `MKITConsulting/zensu-session-hub`. The companion ships the
contract file and the launcher in this step and wires neither into a hook or module: step 3 adds a
`PermissionRequest` hook that uses the launcher, and a later step the module side.

**`hooks/interaction-contract.json` is the Hub's contract with this plugin.** The Hub keeps a byte
copy as `tests/fixtures/interaction-contract.json`, and `interaction_of` in its `plugin.rs` reads
this file of every installed copy of the plugin and reports `PluginStatus.interaction` only while
every copy that applies declares schema 1, contract 1, protocol 1, the pointer path and, as
`courierRequirement`, the requirement the Hub's packaging signs the courier for. The Hub shows
nothing for it yet; step 3 names the capability beside its switch in Settings.
`test-session-hub-interaction.sh` I1 pins the file here byte for byte. Changing any field is a
contract change: raise `interaction.contract` and change the Hub in step. The unit file holds the
launcher's constants to the file.

**Who trusts whom.** The launcher trusts the courier only after
`/usr/bin/codesign --verify --strict -R=<requirement> <courier>` exits 0, where the requirement is
`anchor apple generic and certificate leaf[subject.OU] = "3P6C5C4S5B" and identifier
"dev.zensu.session-hub.courier"`, the one the Hub's packaging signs the courier for. The `-R=` and
the requirement text travel as one argument: codesign reads an argument that starts with `=` as
requirement text, so `-R==…` is a syntax error. Measured on 2026-11-28 with an empty environment,
as the launcher runs it: `/bin/ls` against `anchor apple` exited 0 and against the courier's
requirement exited 3. The courier trusts the Hub only through the audit token of the socket's peer,
and the Hub admits the courier through the same check and binds a hello to the Claude Code engine
that runs at most three parents above the courier and whose registry entry names the hello's
`sessionId`. The pointer the Hub writes is only a hint: a courier that fails the check is never
started, whatever the pointer names.

**The development courier.** A development build of the Hub runs with a courier that Cargo built
without the release signature. `"sessionHub": { "allowDevelopmentCourier": true }` in the user's own
`~/.zensu/config.json` admits a courier that fails the codesign check, but only under its own file
name, `zensu-hub-courier`, the name a development Hub checks its peer for in turn; it belongs only
on development Macs. The plugin declares no `userConfig` for it, so no user who installs the plugin
meets a development switch, and the launcher never reads a project's `.zensu/config.json`, so a
cloned repository cannot switch it on. `developmentCourierAllowed(home)` opens the file with
`O_NOFOLLOW` and `O_NONBLOCK`, reads it only when it is a regular file of at most 1 MiB owned by
the user, and answers true only for the boolean `true`. The caller hands that answer to `relay` as
`allowUnsigned`, and `unsignedAllowed` accepts only the boolean `true`.

**The pointer.** `<config root>/zensu/session-hub/v1/hub.json`, with the config root of the usage
feed: `CLAUDE_CONFIG_DIR`, trimmed, when it names an absolute path, nothing for a relative one, and
`$HOME/.claude` otherwise. The launcher opens it with `O_NOFOLLOW` and `O_NONBLOCK`, reads it only
when it is a regular file of at most 64 KiB owned by the user, and takes `socket` (absolute, at most
103 bytes, the limit of a Unix socket address) and `courier` (absolute) only while `schemaVersion`
and `protocol` are 1. Unknown fields are ignored.

**The relay.** `relay(request, settings)` turns the request into one line, `{"v":1,…}` with a
newline, at most 262144 bytes, and refuses another `v`; reads the pointer; checks the courier; and
only then starts it as `<courier> --socket <socket> --wait-ms <milliseconds>`, the wait given in
seconds (1 to 3600, default 10), with an empty environment, the line on standard input and standard
error discarded. It reads at most 262144 bytes of standard output and stops the courier when the
reply is longer or when the wait and a 5-second start allowance have passed. It answers
`{ ok: true, reply, trust }`, with `trust` `signed` or `unsigned`, or `{ ok: false, reason }`:
`request`, `no-pointer`, `untrusted`, `spawn`, `no-hub` (exit 10: no Hub listens), `unverified`
(11: the Hub failed the courier's check), `protocol` (12: a usage error, a protocol error or the
courier's own wait running out), `exit` (any other exit), `reply` (not exactly one protocol-1
object on one line) or `timeout`. A reply is accepted only as one line that ends in a newline and
holds an object with `"v": 1`. The launcher writes nothing.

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
- `tests/structure/test-session-hub-interaction.sh`, in `ciStructureTests` and in
  `.github/scripts/session-hub-release-gate.sh`: I1 the contract bytes, I2 the unit file, I3 a
  manifest without `userConfig`, I4 the launcher's static `node:` imports. `test-session-hub-plugin.sh`
  H1 lists the two new files.

## Coupled sites

All in `MKITConsulting/zensu-session-hub`: the contract here, the Hub's
`tests/fixtures/interaction-contract.json` and `interaction_of` in `src-tauri/src/plugin.rs`; the
requirement, `COURIER_REQUIREMENT` in `src-tauri/courier/src/peer.rs`, against which the Hub's
release gate checks the bundled courier (`SIGNED_IDENTITIES` in `scripts/release-policy.mjs`); the
development courier's name, `COURIER_EXECUTABLE` in the same file; the courier's flags, `parse` in
`src-tauri/courier/src/run.rs`, with its exit codes `NO_HUB`, `UNVERIFIED` and `PROTOCOL_FAILURE`
and its wait bound `MAX_WAIT_MS`; the line bound, `MAX_LINE` in `src-tauri/courier/src/wire.rs`; the
socket bound, `MAX_SOCKET_BYTES` in `src-tauri/courier/src/pointer.rs`; and the pointer's fields,
`Pointer` in the same file, which the Hub's `src-tauri/src/interaction.rs` writes.

## Version

A minor release of the companion: a new contract file, a new library module and a new key it reads
from `~/.zensu/config.json`, and no change to what a hook or the module does. Nothing in PLM's tree
changes, so PLM's runtime lineage is untouched.

## Known gaps

- Between the codesign check and the start lies a short window in which the file can be replaced.
  The Hub's plan accepts it: whoever can do that can already change Claude's own configuration.
- The check met the courier of a signed internal build of the Hub (`npm run desktop:build:internal`
  of the Hub's pull request #464, 2026-11-28), but not yet one from a signed Session Hub release,
  because no release carries one yet; the Hub's packaging verifies the bundled courier against the
  same requirement.
- With the switch on, any file named `zensu-hub-courier` passes the launcher's check, which is why
  the switch is for development Macs only; a signed Hub still sends such a courier no byte, because
  it checks the courier's code itself.
- A `CLAUDE_CONFIG_DIR` other than the root the Hub writes under finds no pointer, as it finds no
  receipt; the Hub also samples sessions only below `$HOME/.claude`.
