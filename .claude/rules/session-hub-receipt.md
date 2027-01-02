---
paths:
  - "plugins/session-hub/hooks/lib/session-hub-receipt-v1.mjs"
  - "plugins/session-hub/skills/session-trail/handover-contract.json"
  - "plugins/session-hub/hooks/hooks.json"
  - "skills/session-trail/handover-contract.json"
  - "skills/session-trail/SKILL.md"
  - "tests/structure/test-session-hub-receipt.sh"
  - "tests/structure/session-hub-receipt-v1.test.js"
---

# Session Hub Receipt (`plugins/session-hub/hooks/lib/session-hub-receipt-v1.mjs`)

The Zensu Session Hub, a separate macOS app, hands a session to another account by typing
`/session-hub:session-trail takeover <session id> --all --receipt <token>` into a new Code session
of that account. The companion's receipt entry writes
`<config root>/zensu/session-hub/v1/receipts/<token>.json` when exactly that prompt arrives, and
the Hub reads that one file to tell a command the plugin received from one that reached a session
where the plugin did not load. The Hub renames both sessions only after it read the receipt.

**One receipt, the companion's.** The `session-hub@zensu` companion carries the receipt as one
Node entry, registered in exec form in `plugins/session-hub/hooks/hooks.json`. Instead of the
shell libraries it keeps a hook's guards itself: the declared plugin root must equal the executed
one, a payload with `agent_id` or `agent_type` is refused, and `hooks.sessionHubReceipt: false` is
read from `~/.zensu/config.json` alone, permissively. It writes nothing for `/zensu:session-trail`
or any other prompt (R15). Zensu PLM writes no receipt: its receipt hook and module went with its
other Session Hub parts, and R1 in `test-session-hub-receipt.sh` holds `hooks/hooks.json` to one
top-level key, `hooks`, with no registration that names a receipt and no receipt file on disk.

**PLM's `handover-contract.json` is a tombstone.** It is exactly `{"schemaVersion":2}` and a line
break, an integer schema version and no other key, and R3 pins those bytes and that shape. A Zensu
Session Hub from 0.3.0 on reads it as a plugin that offers no takeover and moves sessions through
the companion; an older Session Hub reads a schema version above 1 as a contract newer than it
knows and asks the user to update the Session Hub. Any other value breaks one of the two. R4 pins
PLM's `skills/session-trail/` to the stub `SKILL.md` and the tombstone, the stub's registration in
`.claude-plugin/plugin.json`, the companion's command and install lines in it, and its refusal to
run anything.

**The companion's `handover-contract.json` is the Hub's contract with the skill.** It declares
`takeover.contract` 2 with the prefix `/session-hub:session-trail takeover `, the suffix ` --all`,
the receipt marker ` --receipt ` and the receipt directory and schema. The Hub never takes text to
type from the file; it only compares. Changing any value, or the grammar the module accepts, is a
contract change: give it a new `contract` number and change the Hub in step. R12 pins the file byte
for byte, and the unit suite requires the module's constants to equal it.

**A capability the Hub reads goes into a key of its own, never into a larger `takeover.contract`.**
The Hub judges support by `schemaVersion`, `takeover` and `receipts`, so an added top-level key
leaves every current Hub supported, while a larger `takeover.contract` makes it refuse the plugin
as newer. `linkedSessions` tells the Hub that the takeover offers the moved session's linked
sessions and which lineage ledger proves a continuation, and its `ownDataFolders` field that the
takeover also finds a source session whose Claude Desktop runs on a data folder of its own
(`.claude/rules/session-trail-linked-sessions.md`). `release` names the directory and schema of
the release records (`.claude/rules/session-lineage-ledger.md`). The unit suite checks both
directories and schemas against the lineage module's exports. `plan` declares the read-only call the
Hub can start itself (`.claude/rules/session-trail-plan-card.md`), and the takeover-plan unit file
holds its values to the constants of `takeover-plan-v1.mjs`.

**The grammar is exact.** The raw prompt, or the command-tag spelling with `command-name`
`/session-hub:session-trail` and `command-args` `takeover <session id> --all --receipt <token>`,
after leading `<system-reminder>` blocks. The session id is a lowercase hyphenated UUID and the
token 32 lowercase hexadecimal characters. Everything else writes nothing.

**What the receipt holds.** `schemaVersion`, `kind`, `token`, `event`, `plugin` and `recordedAt`.
It deliberately names no session, path or account, so `lineage --forget` has nothing to remove
from it and it is no handover record: the lineage edge is still written only after the plan
confirmation (`references/takeover.md` step 0 states the exception). Retention is seven days,
pruned on each write while examining at most 512 entries. `hooks.sessionHubReceipt: false` turns
it off; the Hub then reports every handover as not confirmed. The key stays valid in
`~/.zensu/config.json` because the companion reads it; Zensu itself reads it nowhere.

**The entry never blocks and prints nothing.** A lineage module that fails to load, a throwing
home lookup or clock and any other throw end with exit 0, no output and no receipt, which three
child-process cases in `session-hub-receipt-v1.test.js` prove; exit 2 on `UserPromptSubmit` would
erase the prompt the Hub typed, and plain stdout becomes model context. It writes only while its
`skills/session-trail/SKILL.md` and `scripts/trail.mjs` exist, because a receipt claims the skill
can run.

**Store safety reuses the ledger's guard.** `ensureLedgerDir` refuses a symlinked or non-directory
component below the config root and leaves the directories at 0700; the file lands 0600 through a
temp file and `link`, so an existing receipt is never replaced. Pruning checks the directory with
`ledgerPathUnlinked` first and unlinks only regular files whose names match the receipt or temp
shape.

**`trail.mjs` accepts `--receipt <token>` on `show`, `handoff` and `takeover` and ignores it**, so
the model may pass the Hub's arguments on unchanged. `plan` accepts it as well, for the same reason: a
takeover the Hub typed starts with that call. R17 drives it, and `L66d` in
`test-session-trail-lineage.sh` counts the flag in both `parseArgs` and `refuseForeignFlags`.

## Version

Removing PLM's receipt hook is breaking for PLM and costs a `minor` release (a registered hook
removed, `.claude/rules/runtime-lineage.md`). The companion's receipt is versioned with the
companion through `.github/workflows/release-session-hub.yml`.

## Known gaps

- Whether Claude Desktop's bundled Claude Code fires `UserPromptSubmit` for a typed plugin slash
  command, and in which spelling, was not measured; both spellings are accepted.
- A `CLAUDE_CONFIG_DIR` set for the receiving session moves the receipt where the Hub, which reads
  only `~/.claude`, does not look; the Hub then reports the handover as not confirmed.
- A user with Zensu PLM alone gets no takeover from the Hub until the companion is installed.
