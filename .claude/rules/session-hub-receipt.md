---
paths:
  - "hooks/user-prompt-session-hub-receipt.sh"
  - "hooks/lib/session-hub-receipt-v1.mjs"
  - "plugins/session-hub/hooks/lib/session-hub-receipt-v1.mjs"
  - "skills/session-trail/handover-contract.json"
  - "plugins/session-hub/skills/session-trail/handover-contract.json"
  - "tests/structure/test-session-hub-receipt.sh"
  - "tests/structure/session-hub-receipt-v1.test.js"
  - "plugins/session-hub/hooks/hooks.json"
---

# Session Hub Receipt (`hooks/user-prompt-session-hub-receipt.sh` + `session-hub-receipt-v1.mjs`)

The Zensu Session Hub (a separate macOS app in `MKITConsulting/zensu-session-hub`) hands a
session to another account by typing `/zensu:session-trail takeover <session id> --all
--receipt <token>` into a new Code session of that account. The hook writes
`<config root>/zensu/session-hub/v1/receipts/<token>.json` when exactly that prompt arrives, and
the Hub reads that one file to tell a command the plugin received from one that reached a session
where the plugin did not load. The Hub renames both sessions only after it read the receipt.

**Two receipts, one per plugin.** The `session-hub@zensu` companion carries its own receipt as
one Node entry, `plugins/session-hub/hooks/lib/session-hub-receipt-v1.mjs`, registered in exec
form in `plugins/session-hub/hooks/hooks.json`. It answers only
`/session-hub:session-trail takeover …` and declares `takeover.contract` 2 with that prefix in
`plugins/session-hub/skills/session-trail/handover-contract.json`, the same receipt directory and
schema. Instead of the shell libraries it keeps the hook's guards itself: the declared plugin root
must equal the executed one, a payload with `agent_id` or `agent_type` is refused, and
`hooks.sessionHubReceipt: false` is read from `~/.zensu/config.json` alone, permissively. PLM's
hook and module below stay frozen at contract 1; each plugin writes nothing for the other's
command (R8, R15). Everything below describes PLM's copy; the companion's twin is pinned by
R12-R17 and `session-hub-receipt-v1.test.js`, and `.claude/rules/session-hub-companion.md`
covers the split.

**`handover-contract.json` is the Hub's contract with this skill.** The Hub refuses to type
anything unless every applicable install of this plugin declares `takeover.contract` 1 with
exactly these `prefix`, `suffix` and `receipt` strings and this receipt directory. The Hub never
takes text to type from the file; it only compares. Changing any value, or the grammar the module
accepts, is a contract change: give it a new `contract` number and change the Hub in step.
`test-session-hub-receipt.sh` R3 pins the file byte for byte, and the unit suite requires the
module's constants to equal it.

**A capability the Hub reads goes into a key of its own, never into a larger `takeover.contract`.**
`contract_of` in the Hub's `src-tauri/src/plugin.rs` checks only `schemaVersion`, `takeover` and
`receipts`, so an added top-level key leaves every current Hub supported, while a `takeover.contract`
above 1 makes it refuse the plugin as newer. `linkedSessions` is the first such key: it tells the
Hub that the takeover offers the moved session's linked sessions and which lineage ledger proves a
continuation, and its `ownDataFolders` field that the takeover also finds a source session whose
Claude Desktop runs on a data folder of its own (`.claude/rules/session-trail-linked-sessions.md`). The unit suite checks its
directory and schema against `ledgerPaths` and `LEDGER_SCHEMA_VERSION`. The companion's file adds two more:
`release`, the release records (`.claude/rules/session-lineage-ledger.md`), and `plan`, the read-only call the
Hub can start itself (`.claude/rules/session-trail-plan-card.md`), whose values the takeover-plan unit file
holds to the constants of `takeover-plan-v1.mjs`.

**The grammar is exact.** The raw prompt, or the command-tag spelling with `command-name`
`/zensu:session-trail` and `command-args` `takeover <session id> --all --receipt <token>`, after
leading `<system-reminder>` blocks. The session id is a lowercase hyphenated UUID and the token 32
lowercase hexadecimal characters. Everything else writes nothing.

**What the receipt holds.** `schemaVersion`, `kind`, `token`, `event`, `plugin` and `recordedAt`.
It deliberately names no session, path or account, so `lineage --forget` has nothing to remove
from it and it is no handover record: the lineage edge is still written only after the plan
confirmation (`references/takeover.md` step 0 states the exception). Retention is seven days,
pruned on each write while examining at most 512 entries. `hooks.sessionHubReceipt: false` turns
it off; the Hub then reports every handover as not confirmed.

**The hook never blocks.** It exits 0 on every path, including a `CLAUDE_PLUGIN_ROOT` that names
another installation, which its siblings answer with exit 2: exit 2 on `UserPromptSubmit` would
erase the prompt the Hub typed. It prints nothing, because plain stdout becomes model context.
It writes only while `SKILL.md` and `scripts/trail.mjs` exist, because a receipt claims the skill
can run.

**Store safety reuses the ledger's guard.** `ensureLedgerDir` refuses a symlinked or non-directory
component below the config root and leaves the directories at 0700; the file lands 0600 through a
temp file and `link`, so an existing receipt is never replaced. Pruning checks the directory with
`ledgerPathUnlinked` first and unlinks only regular files whose names match the receipt or temp
shape.

**`trail.mjs` accepts `--receipt <token>` on `show`, `handoff` and `takeover` and ignores it**, so
the model may pass the Hub's arguments on unchanged. The companion's accepts it on `plan` as well, for the same
reason: a takeover the Hub typed starts with that call. `L66d` in `test-session-trail-lineage.sh`
counts the flag in both `parseArgs` and `refuseForeignFlags`.

## Version

`patch`, walked against `.claude/rules/runtime-lineage.md`: an advisory `UserPromptSubmit` hook
with no output at all, a permissively read config key, an accepted flag and a new data file. No
schema field, strict key set, matcher or `permissionDecision` changes.

## Known gaps

- Whether Claude Desktop's bundled Claude Code fires `UserPromptSubmit` for a typed plugin slash
  command, and in which spelling, was not measured; both spellings are accepted.
- A `CLAUDE_CONFIG_DIR` set for the receiving session moves the receipt where the Hub, which reads
  only `~/.claude`, does not look; the Hub then reports the handover as not confirmed.
