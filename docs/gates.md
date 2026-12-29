# Gates

Seven PreToolUse gates keep an agent inside the workflow conventions, plus TWO
completion-time `--tdd-complete` refusals of the same class: the edit-landing
receipt — whose VERDICT is what is judged, not its existence, which a logged
claim arms even when the anchor's tree is clean, and which must have graded the
chain's own work tree: the anchor's git top level, or the worktree below it that a
bound Autopilot run drives, recorded in the receipt as `workTree` and counted beside
the anchor's change set (discipline patch 10 in
[build-workflow.md](build-workflow.md); a claim the audit cannot grade as written is
settled by the `CLAIM CORRECTED` line its verdict names, and a claim that landed and
that a later claimed step then replaced by the supersede proof described there, never
by an escape)
and §Requirements-Table Gate below, which has its own section here — THREE
terminus refusals at `--chain-done`, §Terminal Edit-Landing Gate, §Full-Suite Gate and
§Acceptance Verification Gate, and ONE consume-time refusal in the review chain,
§Review Packet Gate. Ten of the thirteen are
convention-nudges with a documented escape hatch, not security boundaries — see [Session Control](session-control.md) for the part that is. The
three exceptions, §Plugin-Data Guard, §Browser Consent Gate and §Verify-Auth Read Guard,
deliberately have no escape hatch, and none is a security boundary on its own: the first
closes one channel to one directory and names the ones it leaves open; the second puts a
human prompt in front of a browser origin and states in its own section what a session can
still do around it; the third keeps every tool the model calls away from a signed-in
browser state and names what a textual guard cannot see.

**Two commands stay reachable when the Session Control bind fails**, in every
bind failure including a record that exists and disagrees, and they are
recognized by `hooks/lib/zensu-doctor-invocation.js` rather than by any
individual gate: `/zensu:doctor`, which writes nothing, and
`/zensu:adopt-session`, whose writes are confined to the calling session's own
record, one workflow history entry, a move of that session's stale
review-evidence leases — on an `already-served` refusal with `--confirm`
only — that session's own missing workflow document plus its `.zensu` ancestors
under the recorded project root, and — under `--restore-root --confirm` only —
the recorded project root itself when that directory is what is gone; it carries
its own justification, and the authoritative five-class enumeration, in the header of
`hooks/lib/zensu-session-adopt.sh`. Both are matched as exact whitelisted shapes
— a closed set of assignments, one `bash <script in the executing installation>`,
and for the adoption at most the literals `--restore-root` and `--confirm`, each
at most once. Neither literal takes a VALUE, which is what keeps a destination out
of every invocation this gate admits. Every hook on the `Bash|PowerShell`
matcher plus the all-tool capability gate must allow, because a deny from any one
of them wins. The recognizer reads the Bash spelling only, so run both commands through the
Bash tool; a PowerShell call in a bind failure gets the named deny. The Skill tool
is not a way in either: the all-tool capability gate denies it like every other
non-Bash tool, so a command reaches the session when the user types it or as the
Bash command its skill renders. On Windows the recognizer admits neither command,
so a fresh Claude Code session is the way out there. The adoption itself no longer needs the command: every hook adopts a
compatible-schema record automatically on its first failed bind
(`hooks/lib/session-auto-adopt-v1.js`, opt-out `hooks.sessionAutoAdopt`), and the
command is the report and the manual retry for a refusal. The full account is in
[Session Control](session-control.md#unbindable-sessions).

## Shell Tools

Claude Code has two shell tools, `Bash` and `PowerShell`. The PowerShell tool is on by default on
Windows for claude.ai and Console accounts, and opt-in elsewhere through
`CLAUDE_CODE_USE_POWERSHELL_TOOL=1`. Every Zensu check that reads a shell command runs on the
`Bash|PowerShell` matcher as a check of the hook dispatcher (see
[Configuration](configuration.md)), and each one judges a PowerShell command or refuses what it
cannot judge; none lets a PowerShell command it cannot read pass in silence. The judging gates share one
analyzer, `hooks/lib/powershell-command-v1.js`. Claude Code falls back to Windows PowerShell 5.1
when PowerShell 7 is not installed, and the two decode the string escapes `` `e `` and `` `u{…} ``
differently, so the analyzer reads such a string both ways and a verdict holds only when it holds
for both readings.

| Gate | A PowerShell command |
|---|---|
| CLI write-gate | Judged like a Bash command. A `zensu` call that another command starts, that builds its noun or verb at run time, or that the analyzer cannot read is denied, and so is one whose argument holds a double quote, which Windows PowerShell 5.1 can split, or a cmd.exe operator or `%name%` reference, which cmd.exe reads as code when `zensu` is a batch file. An empty argument counts as built at run time, because Windows PowerShell 5.1 drops it. There is no inline escape. |
| Session Control check | Denied when it names a protected input such as `ZENSU_SESSION_KEY` in any spelling, writes the Environment provider under a name built at run time, turns text built at run time into code, or cannot be read. |
| Source-write rules (A), (B), (C) | While `hooks.bashWriteGate` is on, only a provably read-only command passes. Outside Windows, a name that PowerShell 7 leaves to a native program, such as `sort` or `ls`, counts as that program. |
| Secret scan | The whole command text is scanned. |
| Browser consent gate | A `zensu-verify` `playwright-cli` call, and one that names a `verify-feature-runs` directory or a config file, is refused, in every spelling the analyzer decodes: backtick escapes, Unicode escapes and joined string literals. |
| Artifact redaction | Runs as after a Bash command. |
| Work-order gate | Refused in a work-order session; the launcher turns the PowerShell tool off. |

Every refusal of a command a gate cannot judge tells the main thread to use the Bash tool, or Edit
and Write, and a subagent to report to the main thread; a judged `zensu` mutation is refused as
in Bash, with the skill to run instead. The one exception is the CLI write-gate while
`hooks/lib/zensu-cli-words-v1.js` or `hooks/lib/zensu-cli-backend-v1.js` cannot load: the Bash tool
fails the same way, so that refusal tells the main thread to reinstall the plugin. The session banner names the commands to run through the
Bash tool while the PowerShell tool may be active. While that tool may be active, the
`shell tools:` row of `/zensu:doctor` warns when a hook fires for `Bash` but not for
`PowerShell`; once every such hook covers `PowerShell`, it warns when the analyzer does not load.
Names built at run time from variables, character codes or subexpressions, script files,
interpreter code, a command registered to run later, such as a scheduled task, and a `zensu` call
that cmd.exe finds in an argument of another batch file stay unread, as names built at run time do
in Bash.
To keep Claude on the Bash tool anyway, set `CLAUDE_CODE_USE_POWERSHELL_TOOL=0`; see
[Platform Support](operations.md#platform-support).

## CLI Write-Gate

The main thread may run the AI-work capture commands without a workflow window,
also during direct implementation: `ai-work bind` records the product the person
confirmed, `ai-work start` and `ai-work submit` report an agreed goal and result,
`ai-work report` sends the progress facts a session states about a piece of work,
and `ai-work recover` inspects, archives or restores the local capture receipts of
the capture key its `--session` names. They remain classified as mutations and are
denied to subagents; this narrow exception does not admit other commands chained
after them. `ai-work context`, `ai-work get` and `ai-work status`, which reads the
status the server derives for a piece of work, are reads and pass for every principal.
`report` sends its request to the backend the call names, so a localhost backend
reading lifts a subagent's deny, as it does for `start` and `submit`. Its queue of unsent
facts is bound to the API host, so such a call never hands a fact to the real backend, but
with an explicit work id it discards the facts that work still has queued for another
host. `recover` sends
no request, but its `--archive` form moves the active receipt that capture reports
from into the archive and its `--restore` form copies an archived receipt back into an
empty active slot, and the gate classifies the verb, not its flags, so its inspection
is denied to a subagent as well. It reaches no backend, so a localhost backend reading
never lifts that deny. The gate does not compare the `--session` key of `report` or
`recover` with the session's own capture key, and the CLI checks only the key's shape:
the plugin supplies that key, and only the rules in `docs/ai-work-capture.md` keep a
`recover` or `report` call to it. Personal OAuth and the separate capture API enforce
the reporting account of every capture command that reaches the backend. There is no
CLI acceptance/revocation command.

The `zensu` CLI is **read-free, write-gated**. Any state-mutating command (creating or
updating features, security classifications, tiers, journeys and their steps, revisions, mocks,
work orders, work plans, …) run directly on the main thread is **denied by default** — it must
run inside a skill that declared its work, so "freelance" writes cannot bypass the dedup,
user-journey, baseline-revision and security-review conventions the skills enforce. Every mutation
an agent may run has at least one such skill, and the deny names the skills that route the blocked
command (`ZENSU_TOOL_ROUTES` in `hooks/lib/zensu-mcp-tools.sh`): `/zensu:change` for one change a
user asks for, such as a new feature, a roadmap entry, a tier or a deprecation, beside the
onboarding, implementation, documentation or security-review skill the command also belongs to, so
a denied `zensu features create` names `/zensu:change`, `/zensu:bootstrap` and `/zensu:ghost-scan`
and a denied `zensu roadmap delete` names `/zensu:change` alone. Reads and
telemetry are allowed in a session that binds, except a PowerShell call the analyzer cannot judge
(see [Shell Tools](#shell-tools)) and, while the gate cannot load the module that reads a call's
words or the one that reads its backend, the calls the paragraphs on those modules below name; the gate binds before it classifies, so when the Session Control
binding fails it denies every call it parses, reads included. A command that records a decision the person makes — creating,
approving, requeuing, cancelling or confirming the merge of a work order, pushing, approving,
finalizing, abandoning or confirming the merge of a work plan, accepting or dismissing its
follow-ups, answering or overturning a question, setting the automation policy and adding,
updating or removing a repository — is denied with a reason that leaves the command to the
person instead of naming a skill, even inside a skill window that declares it, and so is a verb of
the work-order protocol. `zensu update` counts as such a decision, because it replaces the
installed CLI through Homebrew or a binary swap and so changes the toolchain of every session on the
machine. `zensu update --check` only reports whether a newer release exists and is a read, but only
when the CLI is certain to set `--check`: every `--check` word, before or after `--`, must be bare
or name a true value, at least one of them must stand before `--` and not right after a flag word
that may take it as its value (`zensu update --json --check`), also when only a word of the command
itself stands between the two, because the CLI drops that word before it reads the flags
(`zensu --json --api-url update --check`), and the command must pass the
plain-spelling test of the one-word `--api-url=` reading: no `$`, backtick, brace, glob character or
carriage return, no `xargs` or `watch`, no backslash on Windows, and every `zensu` word of the
command a call the shell model finds, so a `zensu` in a title, an `echo` argument or a path such as
`~/src/zensu` keeps the call a decision. Anything else, a `--check=false` anywhere or a word the
shell builds at run time included, leaves the call a decision. `zensu codex trust` is such a decision
too: at a terminal it approves the pending Zensu hooks of the Codex plugin, which can then run
outside the Codex sandbox in every project of that Codex home. `zensu codex trust --preview` and
`zensu codex trust --json` only show the changed files and the pending hooks and write no approval, so
they are reads by the same rule, with each of the two flags judged on its own: `--from 0.13.0 --preview`
passes, while `--from --preview` and `--diff --preview` leave the call a decision. The CI uploads `zensu ci commits`,
`zensu ci coverage` and `zensu ci pull-request` link commits, per-file coverage and pull requests
to features, and `ci coverage` replaces each feature's previous coverage; they are mutations no
skill window passes, denied with a reason that sends them to a CI pipeline step that hands its own
API key to `--api-key-stdin`. `zensu auth token` prints the stored credential, so a Bash or
PowerShell call the gate reads as `zensu auth token` is denied, on the main thread and in a
subagent, inside a skill window and behind a localhost backend, because its output would put the
credential into the transcript; every `zensu` command sends the stored login by itself. The deny
prevents an accident and confines nothing: the CLI keeps the credential in its own files, and a call
inside an `env -S` string, an `xargs` that appends `token`, a command substitution that supplies it
and a main-thread `Monitor` command are not read. For `zensu update`, `zensu codex trust`,
`zensu auth token` and `zensu ai-work recover`, which send no request to the Zensu backend, a
localhost backend relaxes nothing, and a `--help` or `-h` word passes the call only where the
CLI is certain to read it as help: before `--`, not right after a flag word that may take it as
its value, the command's own words left out as for `--check`, with no other help word that
switches help off (`--help=false`), no shorthand cluster that holds `h` (`-hh=false` switches
help off), and in a command that passes the plain-spelling test of the `update --check` read
above, so `zensu auth token --api-url --help`, `zensu auth token --help --help=false` and `zensu
auth token --help -hh=false` are denied.
`auth login`, `auth logout` and `auth status` stay
ungated, and `meta scaffold-agent`, a stub that sends no request, is a read like the other two
`meta` stubs. When one command holds several denied invocations, the reason follows a credential
print first, then a person's decision, then a work-order verb.

The gate is a PreToolUse(Bash) hook (`pre-bash-zensu-gate.sh`): it parses `zensu <noun> <verb>`
out of the Bash command, resolves each to its canonical tool
name via `hooks/lib/zensu-cli-map.sh`, and classifies it with the same `hooks/lib/zensu-mcp-tools.sh`
source of truth. It finds the subcommand the way cobra, the CLI's command library, does: a flag
without `=` takes the next word, an empty word is skipped and `--` ends the search, so
`zensu features --product p1 create` counts as a create. Where the verb is itself a command group
(`work policy`, `work repositories` or `repos`, `plan followup`, `wiki images`), the third word
picks the command, so `zensu wiki images upload` is a mutation and `zensu wiki images policy` a
read. This gate and the work-order gate read those words through one module,
`hooks/lib/zensu-cli-words-v1.js`. When this gate cannot load it, it denies every `zensu` call
that holds a word that could name a subcommand and that `--help`, a localhost backend or an escape
does not already pass, reads included, because it can no longer tell a read from a mutation.
Without it neither `--help` nor a localhost backend passes a call whose words hold `recover`,
`token`, `trust` or `update`, because only the module tells `zensu auth token`, `zensu codex trust` or
`zensu update` from an ordinary verb, so such an installation also denies `zensu features update` behind a localhost
backend. A word counts unless it is empty, a flag, a redirection, a bare number or a path, so a call such as
`command -v zensu`, `zensu --version` or `zensu --version >/dev/null 2>&1` still passes, while a
flag's value, such as the `t` of `--title t`, and a redirection target written as a word of its
own, such as the `out.log` of `> out.log`, count. A word the shell expands at run time, such as `$FLAGS` or `$(…)`, is read twice more,
once as if it were empty and once as if it were a value flag that takes the next word, so
`zensu features $FLAGS create` counts as a create too. It reads the command twice and gates every invocation either reading finds. The
shell model of the subagent accident guard (`hooks/lib/subagent-shell-guard-v1.js`) finds an
invocation behind a wrapper such as `timeout`, `nice -n`, `env -i` or `xargs`, in a loop or `if`
body, in a `bash -c` body or a heredoc a shell reads, in `eval`, and in a command substitution,
also one inside a parameter or arithmetic expansion. The gate's own token scan splits the text at
separators such as `;`, `&&`, `|` and a line break, whatever the quoting, and keeps every
invocation it found before. So a call that follows `&&` inside an `ssh` or `su -c` command string
is gated, and a line inside a heredoc fed to `cat` that names a mutation is still denied. A search
pattern that names a mutation passes unless a separator precedes the name inside it. Both
readings take the command name the way a case-insensitive file system resolves it, on every
platform: its basename in any letter case, folded the way Unicode folds case, with quotes,
backslashes and the `$` in front of an ANSI-C or locale string (`$'…'`, `$"…"`) removed and an
optional `.exe`, so `ZENSU`, `Zensu.exe`, `/opt/homebrew/bin/ZENSU`, `z\ensu`, `zen$''su` and
`zenſu`, whose long s the file system folds to `s`, count as `zensu`. Both join a line
continuation inside the name the way the shell does, and the shell model reads a wrapper or a
shell such as `ENV`, `XARGS` or `BASH` the same way and, on Windows, a path to the CLI written
with backslashes, quoted or not. The token scan reads prose after a separator the same way too,
so a commit message that reads `x; Zensu features create y` and a heredoc line that starts with
`Zensu features create` are denied like their lowercase spelling; when only the token scan finds
a call, the deny says so and names the file remedy (`git commit -F <file>`,
`gh pr create --body-file <file>`). Neither reading counts a noun or verb in another letter case,
because zensu-cli rejects it. The readings err toward a call: the text readings drop a backslash or
a line continuation inside single quotes that the shell keeps (`'z\ensu'`), and the fold reads a
dotless `ı` as `i`, as NTFS does and APFS does not, so such a command can be denied although it
runs no CLI. When the module cannot load, the token scan runs alone and also
misses a Windows path to the CLI written with backslashes. A command name assembled from
variables or from an empty command substitution, a parameter default, a brace sequence, zsh's `=`
expansion or a glob (`${X:-zensu}`, `zen$()su`, `{z..z}ensu`, `=zensu`, `/opt/homebrew/bin/zens?`),
spelled with ANSI-C numeric escapes (`$'\x7a'ensu`) or as an ANSI-C string around a Windows path
(`$'C:\…\zensu.exe'`), a `zensu.cmd` or `zensu.bat` shim named with its extension, a call that `trap` runs or that `hash -p` binds to another name, a call made from
interpreter code and a `find -exec` command are not seen, and a call that `ssh`, `su`,
`docker exec` or `kubectl exec` runs is seen only when a separator precedes it in the command
text. It is a **convention-nudge, not a hard boundary** — once the CLI's OAuth token
is cached on disk an agent could `curl` the backend directly; the gate enforces the workflow
conventions, not a security control (the same role, and the same `ZENSU_MCP_GATE=off` escape, as
the MCP write-gate it replaced).

The gate classifies each distinct invocation once, however many of the two readings find it, and
reads the session's declared workflow tools at most once per call. Both readings take time linear in
the length of the command. A Bash call that names `zensu`, in any letter case or with quotes or backslashes inside the name, and whose hook payload exceeds the session
binder's limit (`MAX_PAYLOAD_BYTES` in `hooks/lib/claude-hook-session-v1.js`, 1 MiB) is denied before
either reading runs, with a reason that names the payload's size and the limit. A Bash call that
names `zensu` and that the gate's parser fails to read is denied too, with a reason that asks to
run each `zensu` call as a command of its own, rather than let through unread. A PowerShell call
goes through the PowerShell analyzer instead; when the analyzer reports a `zensu` call or a construct
it cannot judge, the failed bind names the size through the shared bind-deny ladder. The all-tool
capability gate already denies every payload over that limit, so the decision does not change; the
reason no longer blames the session binding. The Edit gate and the secret scan name the size the same
way, through the same ladder.

```mermaid
flowchart TD
    A["zensu CLI command the gate can judge<br/>(Bash or PowerShell, main thread, bound session)"] --> B{"Read / telemetry / --help?<br/>list / get / search / suggest verbs<br/>+ pulse, journeys health, --help …"}
    B -->|"yes"| ALLOW(["ALLOW"])
    B -->|"no"| C{"ZENSU_MCP_GATE=off (env or inline)<br/>or hooks.mcpGate=false<br/>or localhost backend for a verb that sends a request?"}
    C -->|"yes (escape hatch)"| ALLOW
    C -->|"no"| T{"zensu auth token?"}
    T -->|"yes (every principal, every window)"| DENY
    T -->|"no — state mutation"| K{"AI-work capture command?<br/>ai-work bind / start / submit / report / recover"}
    K -->|"yes (main thread only)"| ALLOW
    K -->|"no"| E{"Inside an active main-thread skill workflow?<br/>workflowActive = true<br/>AND tool in workflowTools (per-skill scope),<br/>never a decision, a work-order verb or a CI upload"}
    E -->|"yes"| ALLOW
    E -->|"no"| W{"zensu work ask / followup<br/>in a bound work-order session?"}
    W -->|"yes (the work-order gate decides)"| ALLOW
    W -->|"no"| DENY(["DENY<br/>run the matching skill<br/>in the interactive main thread,<br/>leave a decision to the person<br/>or a CI upload to the pipeline"])

    style A fill:#4a9eff,color:#fff
    style ALLOW fill:#51cf66,color:#fff
    style DENY fill:#ff6b6b,color:#fff
```

A skill opens a **scoped** window with
`zensu-log.sh --workflow-begin --tools "<exact tool set>"`: the bypass then allows **only**
that skill's declared tools — so `/zensu:implement` cannot forge a `set_security_classification`
it never declared — and `--workflow-end` closes it again. The `--tools` list stays tool-name-keyed;
the gate maps each CLI command back to its canonical tool name to check membership. `ZENSU_MCP_GATE=off`
disables the gate for a deliberate one-off — honored both as a session env and as an **inline prefix**
(`ZENSU_MCP_GATE=off zensu …`). The inline prefix works on the main thread only: the gate
ignores it on a subagent's command, and a PowerShell command has none. A PowerShell command is
read by the shared analyzer, which finds a literal `zensu` call in every spelling PowerShell runs
it (`zensu.exe`, `& 'C:\…\zensu.cmd'`, a call inside a block or a nested `pwsh -Command`), reads
its noun and verb in any letter case, and denies one it cannot read: a call another command starts, a noun or verb built at run time, an
argument that Windows PowerShell 5.1 or a batch-file `zensu` would read differently, or text it
cannot parse. The gate is scoped to its threat model (a low-context agent writing to the
*real tracked product*), so for a call it can judge it never fires on `--help`/`-h` (on `update`, `codex trust`, `auth token` and `ai-work recover` only where the CLI reads it as help), on a read in a session that binds, or on a write whose target backend
is **localhost** — a throwaway dev/test DB where the conventions are meaningless. It reads that backend the way
the CLI does: from every `--api-url` flag, given as two words (`--api-url <url>`) or as one (`--api-url=<url>`),
and from `ZENSU_API_URL` as an inline prefix or in the hook's own environment. The call is local only when every
`--api-url` word names a local backend, since the CLI takes the last one, and when none of them is certain to reach
the CLI as the flag, `ZENSU_API_URL` must name a local backend too. A word after a `--` or after a word built at
run time, or right after a word that starts with `-` and holds no `=`, is not certain, because it may be that
word's value or a positional argument, and a word built at run time may itself be a `--`. With no `--api-url` word
at all `ZENSU_API_URL` decides alone: its inline assignment, even when it is empty, because it replaces the variable
for that call, but never an inline `ZENSU_API_URL+=`, which appends to it; else the hook's own environment, but only
while the command does not name `ZENSU_API_URL` anywhere, quoted or escaped included, since an earlier assignment,
an `export`, an `unset` or a PowerShell `$env:` write changes what the CLI receives. A value is local when a URL
parser reads `localhost`, `127.0.0.1`, `0.0.0.0` or `[::1]` as its host, the value spells that host right after an
optional `http://` or `https://`, and it carries no user name or password and only printable ASCII without a
backslash. A part the shell expands at run time may follow only where the literal text before it already ends the
host with `/`, `?` or `#` (`"http://localhost:8090/$PREFIX"`), because a run-time port or host part such as
`localhost:$PORT` can expand to `8090@api.zensu.dev`. A two-word flag with no word after it is never local. The
one-word spelling is local only in a call the gate reads in full: as the CLI receives the word, and in a command
that holds no `$`, backtick, brace, carriage return, glob character (`*`, `?`, `[`), `xargs` or `watch`, on Windows
no backslash, no word the shell or PowerShell builds at run time (a process substitution, an empty PowerShell
argument or a splat), and no more words that name `zensu`, in any letter case, than the shell model finds calls:
a call inside an `ssh` string, any call while that model cannot load, and also a title, an `echo` argument or a
path segment such as `~/src/Zensu` count, so such a local call needs the two-word spelling. On Windows the gate also reads a Bash command as a POSIX shell does, so an escaped
`\--api-url` or `\--` counts there. A PowerShell call that holds a word built at run time is not local while the
command also holds the stop-parsing token `--%` or a `--api-url` the analyzer cannot read as a word, such as
`--api-url=$u`. The gate cannot tell where a call runs: one only the token scan finds, such as a call inside an `ssh`
string, still counts as local when it names `localhost`, although there `localhost` is the host the string reaches.
This backend reading lives in `hooks/lib/zensu-cli-backend-v1.js`, which the gate loads from its own plugin directory and a unit file pins rule by rule. The gate loads it only once it has found a `zensu` call, so a command that merely names `zensu`, such as a search for the word or a plugin helper under the plugin's own directory, never loads it. When that module cannot load, the gate denies every command in which it finds a `zensu` call, reads and `--help` included, as unreadable, with a reason that names the module and the damaged installation. `/zensu:doctor` shows the same damage in its `CLI write-gate:` row, which warns, with a reinstall remedy, when that module cannot be loaded or does not export a function the gate calls to read a `zensu` call, and renders green otherwise.
In a Bash command a `--help` or `-h` word right after a word the shell expands at run time is read as that word's
value, so such a call is gated like the command it belongs to. An inline `ZENSU_MCP_GATE=off` prefix still
brings any such call to the binding, which denies it when it fails. A subagent's mutation is denied even while a window is open, because a child never
borrows the main thread's window; its deny names neither the escape nor a retry and tells it to
report the operation to the main thread, which runs it through the matching skill, or, for an
AI-work capture command, directly without a skill window. In a bound
work-order session the gate leaves `zensu work ask` and `zensu work followup` to the work-order
gate, which allows them there ([Work-order mode](work-order-mode.md)). That gate reads the CLI
name only as `zensu`, in lowercase and without `.exe`, so in such a session on macOS and Windows a
`work ask` or `work followup` spelled another way is checked by neither gate. Every other mutation
follows the ordinary rules in that session, where `/zensu:work` opens no window, and the deny of a
person's decision points to a work-order question instead of a user. A work-order protocol command
denied anywhere else gets a reason that names the worker and the `/zensu:work` helper, and a
subagent's deny adds that it reports the need to the main thread. A structure
test (`tests/structure/test-skill-workflow-markers.sh`)
fails the build if any skill runs a mutation command without the `--workflow-begin` /
`--workflow-end` markers, or runs one its window does not declare, so a new skill cannot silently
regress the contract. It also fails when a mutation an agent may run has no skill window, or no
route whose skills all declare it, and `tests/structure/test-zensu-cli-map-drift.sh` fails when the
recorded command tree of the newest supported zensu-cli (`tests/structure/fixtures/zensu-cli-tree.txt`)
holds a command, a group alias or a verb alias the gate does not read. Only the command paths on its
explicit allowlist are exempt (`auth login`, `auth logout`, `auth status`, the `completion` shells
and `help`), and an allowlist entry that leaves the tree or starts to map fails it too. The test
reads that recorded tree, not the CLI a user runs: on a machine whose installed zensu-cli is newer
than the recorded one it also records the installed tree and fails on every command of it the gate
does not classify, but CI has no CLI, so a verb a newer zensu-cli adds passes ungated until the map
learns it and the tree is re-recorded with that release.

## Source-Write Gate

A second PreToolUse(Bash) hook (`pre-bash-source-write-gate.sh`) protects **source files** from
raw shell writes that bypass the Edit/Write tools. The Edit/Write gate (`pre-edit-tdd-reminder.sh`)
only ever sees `Edit|Write|MultiEdit`; an agent can route around it with `printf >> file.rs`,
`cat > file.rs <<EOF`, `sed -i`, `tee`, or `dd of=` — and, worse, `cd` into a sibling/main checkout
and clobber **another session's working tree**.

**The gate is opt-in.** Its three rules run only when `hooks.bashWriteGate` is `true` in the Zensu
config; absent, `false` or a quoted `"true"` leaves them off. The Session Control rebind check that
shares the hook runs whatever the key says, because it is part of the trust boundary rather than a
convention (see [Session Control](session-control.md)). The default flipped on measured evidence: a
seeded sample of 156 transcripts from September 2026 held 27 denies in 11 sessions, and none of them
stopped a real mistake. 14 blocked intended work — takeover moves out of a session the user had
handed over, commits in a session's own worktree after the host moved it, multi-repository layouts —
and 1,085 commands carried a gate-off prefix, about 40 per deny, which the host's auto-mode classifier
refused 19 times. In a desktop session observed on 2026-09-29, Claude Code itself reset the shell to
the session's worktree after every command that `cd`ed out of it, which by itself stops the
cross-command drift that motivated rule (C) below wherever the host behaves that way.

When enabled, the gate denies a write through one of those channels to a source-extension file when either:

- **(A) Clobber** — the target already **exists and is git-tracked** inside the project (a raw
  shell overwrite of real tracked source), or
- **(B) Escape** — the resolved path lands **outside the session root** (the recorded Session
  Control project root, or the host's `CLAUDE_PROJECT_DIR` in a relaxed unbound session) — a sibling or main checkout. Relative targets resolve against a cwd that
  **tracks `cd` across the command**, so `cd ../main && printf … >> src/x.rs` is caught. (B) fires
  even for a new file, since writing fresh source into another checkout is the breach.

git reaches that same breach without naming a write target at all — `git add -A` in a shell whose
cwd drifted back to the main checkout stages *that* repo's files — so a third rule covers it:

- **(C) Git repo escape** — a **working-tree-mutating** git subcommand whose **target repository**
  lands outside the session root. The repository is read from `git -C <path>` (relative and
  cumulative, as git resolves them), `--work-tree`/`--git-dir`, an inline, `env`-wrapper or
  `export`/`declare -x` `GIT_DIR=`/`GIT_WORK_TREE=` assignment, or the same `cd`-tracking cwd as (B). The gated verbs are the `GIT_MUTATIONS` set in
  `hooks/lib/bash-source-write-parse.js`; **reads and unknown subcommands pass**, as does every
  mutation inside your own worktree, and the read-only spellings listed in `GIT_READONLY_FORMS` are exempt.
  `git worktree` is gated for `remove`/`move` only — and judged on the tree it destroys, not on
  the repository it is addressed to, so removing a scratch worktree under `/tmp` stays ungated.
  Rule (A) is never applied to the git subcommand itself.

Never denied under (A)/(B): creating a **new** file inside the project, gitignored/untracked files,
non-source extensions. **Rule (C) applies neither filter** — it judges which repository is addressed,
so `git -C ../sibling add notes.md` is denied even though `.md` is not a source extension. Never
denied under any rule: temp roots (`$TMPDIR`, `/tmp`, `/private/tmp`, `/var/folders`; override the
set with `ZENSU_BSWGATE_TEMP_DIRS`). The standalone `mv`/`cp` commands are out of scope — `git mv`
is covered by (C) when it escapes the session root. Like the CLI gate this is a
**convention-nudge, not a hard boundary**: while it is enabled, an inline
`ZENSU_BASH_WRITE_GATE=off` (or `ZENSU_MCP_GATE=off`) prefix still bypasses a deliberate one-off, but
the deny texts no longer name that prefix — they name `hooks.bashWriteGate` and leave an intended
command to the user, because the host's auto-mode classifier refuses a command that carries it.
`tests/structure/test-bash-source-write-gate.sh` pins the behavior.

**A program name counts the way a case-insensitive file system resolves it.** macOS and Windows
resolve a program name in any letter case by default, Windows also with `.exe`, so the gate reads
`GIT`, `git.exe`, `/usr/bin/GIT`, `SED -i`, `TEE`, `DD of=` and a wrapper such as `ENV` or `Sudo`
like their lowercase spelling, on every platform, and on Windows also behind a path written with
backslashes. A path to `tee` in command position counts like `tee`, while elsewhere in a command
only the word `tee` itself does, so `grep -n TEE src/app.rs` stays a read; BSD sed's `-I`,
`--in-place` and an option cluster that holds `i`, such as `-ni` or `-Ei`, count as in place like
`-i`. Shell builtins keep their case: the shell runs any other spelling of `cd`,
`export`, `unset`, `read` or `printf` as an external program, which cannot change the shell's
directory or variables. For the same reason the gate moves its tracked directory only for a `cd`
the shell itself runs: the bare word, alone, behind `command` or `builtin`, or behind the `time`
keyword at the start of the command. `env cd`, `ENV cd`, `sudo cd`, `/usr/bin/cd` and a quoted
`\time cd` run a separate program and leave the directory where it was.
The Session Control check reads wrappers and the `tee`, `sed -i` and `dd of=` channels the same
way, also right after a quote, `(` or a backtick, so `ENV CLAUDE_CODE_SESSION_ID=…`,
`TEE "$CLAUDE_ENV_FILE"` or `(tee "$CLAUDE_ENV_FILE")` is refused whatever `hooks.bashWriteGate`
says, and the secret scan reads a Bash command spelled that way as a write.

**Words are read after the shell's quote removal, and each wrapper with its own options.** Before
a word is matched, the gate removes quotes the way bash does: a backslash and single or double
quotes anywhere inside the word, `$'…'` with bash's escapes decoded, and `$"…"` as double quotes.
So `\git`, `g'i't`, `\env`, `e'n'v`, `$'\x65nv'`, `\export`, `\unset`, `t'e'e` and `s\ed -i` count
like their plain spelling, and `\cd ../sibling` moves the tracked directory. A backslash-newline
continues the line and a newline inside quotes stays in the word, except after a `#` that starts a
comment outside quotes. A heredoc is found on the joined line with its whole quote-removed
delimiter word, outside quotes, comments and arithmetic, several per line, and its body ends on
the exact delimiter line (tabs stripped for `<<-`), so `echo '<<X'`, `$((1<<2))` or `cat <<EOF-1`
no longer hide the lines after them. A redirection splits off the word it is glued to, as in
`printf x>src/app.rs` or `unset X&>/dev/null`; `>|` and `>&file` write their file after any quoted
word, zsh's `>>|`, `>>&`, `&>|`, `&>>|`, `>&|` and `>!` write theirs, and so does `n<>file` on a
descriptor other than 0, while an escaped `\<` or `\>` stays part of its word. `$'…'` ends where
bash ends it, `\c` included, a `${…}` expansion ends at its matching brace even when it holds quotes
or a nested `${…}`, and `$$` is one unit, also inside a string within `${…}`, so a quote inside one
of them does not shift the words after it. bash reads a single quote inside a double-quoted `${…}`
as quoting and zsh as a character, so each command is judged under both readings. Each wrapper's
own options are read the way that
wrapper reads them (`env -i`, `-u`, `-C`, `-S` and `--`, `sudo -u` and `-D`, `nice -n`, `time -p`,
`command -p`, `exec -c` and `-a`), so they no longer end the scan: `env -i CLAUDE_CODE_SESSION_ID=… …`
is a rebind, `env -u ZENSU_SESSION_KEY …` is refused as removal like `unset`, and `env -C <dir> git …`
runs git in that directory; a relative operand under an `env -C` directory named at run time is
reported as a write target where the session has no project root. `env -S` strings are split as
env splits them (`\_` separates, `\c` stops, `#` starts a comment), and more than eight nested
`-S` strings are refused. A quoted assignment after `env` or `sudo`, as in
`env "GIT_WORK_TREE=…" git add -A`, is read as one, while a quoted leading assignment stays a
command word, as it is to bash. The assignment forms `NAME+=…` and `NAME[i]=…`, `printf -vNAME`,
`export -n`, `declare +x`, `declare -a`, a `for`, `select` or `foreach` loop name, a `{NAME}`
redirection and a subscript such as `unset 'NAME[0]'` count too, and neither the reserved words
`!`, `{`, `}`, `if`, `then`,
`else`, `elif`, `fi`, `do`, `done`, `while` and `until` nor a redirection before the command word
hide it any more. `env -i` on its own is not refused: it names no protected input, and the
model-side binder (`model-bind` in `hooks/lib/claude-hook-session-v1.js`) refuses a missing
`CLAUDE_CODE_SESSION_ID`. A literal path to `CLAUDE_ENV_FILE` is
compared with letter case and Unicode normalization folded on every platform, as macOS and Windows
resolve it by default. The Session Control check also reads every command a second time the way it
did before this reader, split on whitespace with the quotes stripped, and refuses when either
reading finds a rebind or a removal, so a spelling the word reader gets wrong is still refused
wherever the earlier reading refused it. `tests/structure/test-bash-source-write-gate.sh` pins each
spelling (W265, W74 and W267 to W381).

**Assignments by other means.** A third reading walks each command the way the shell reads it: it
keeps quotes, `$'…'` and `$"…"` whole, starts a comment only where a word starts, also inside
`[[ … ]]` and an array literal, follows heredocs, `case` patterns, `[[ … ]]` with its regex and
extended-pattern operands, and `(( … ))`, also when a reserved word such as `if`, `while` or `in` is
written directly before the parenthesis, and enters every command substitution, also one inside
double quotes, in the body of a heredoc whose delimiter is unquoted or in bash 5.3's `${ …; }`. It
takes a reserved word only where the shell does: `time` with one `-p` and one `--` only at the
start of a pipeline, a compound command after `coproc NAME`, `then`, `do` or `}` right after
`[[ … ]]`, neither `[[` nor `case` inside a `case` pattern, and `[[`, `case` and `{` after a
leading redirection both as bash reads them there, as plain words, and as zsh reads them, as
reserved words. It
reads the command a second time with its line continuations joined, the way the shell's input
reader joins them before it reads a word or a heredoc delimiter: outside single quotes and comments,
not in a quoted-delimiter heredoc body, and in an unquoted body before it compares a line with the
delimiter. It judges each command it
finds there and refuses a protected input that a builtin, an arithmetic context or an expansion
assigns: the name operand of `getopts`, `mapfile`/`readarray`, `wait -p`, `coproc NAME`, `printf -v`
and zsh's `print -v` in any option cluster, a name attached to its option as in `wait -pNAME`,
`read -raNAME` or zsh's `set -ANAME`, zsh's `set -A`/`set +A`, `integer`, `float`, `vared`, `getln`
and `read 'NAME?prompt'`, zsh's `typeset -T` tie, a `typeset -i`, `-E`, `-F` or case and width
option that converts a protected value, an assignment word or wrapper in the simple command after
`coproc`, bash 5.3's `compgen -V` and zsh's `unset -m` pattern that matches a protected input; an
arithmetic assignment (`=`, a compound `op=`, `++`, `--`) in `let`, `(( … ))`, `for (( … ))`,
`$(( … ))`, `$[ … ]`, any operand of `-eq` and its siblings in `[[ … ]]`, also after `&&` or `||`
and inside a group, zsh's `repeat`, `shift`, `return`, `break` and `continue` operands, and a
subscript, nested or holding blanks, of an assignment word, a declaration operand, an array-literal
element such as `a=([i]=v)`, a name operand, the `-v` operand of `[[`, `[` and `test`, zsh's
brace-less `$NAME[…]` or a `${…}` expansion; the offset of a `${…}`
expansion, `$0` and `$@` included; and the expansions `${NAME=…}`, `${NAME:=…}` and zsh's
`${NAME::=…}`, also behind zsh's flags and its `=`, `~`, `^` and `+` modifiers. Every nameref
(`declare -n`, `typeset -n`, `local -n`) is refused, because the check cannot follow it to the
variable it names, and so is a name built at run time where that spelling has no common use: an
`env -S` string whose `${VAR}` reaches `env` (single-quoted or escaped) in an option, assignment
or command position, an arithmetic lvalue such as `$N = 1`, zsh's `${(P)…}` assignment, an option
the shell builds at run time in front of a protected name (`declare $o r=NAME`) and an `unset -m`
pattern this check cannot translate. A heredoc body is read as the shell expands
it, with its line continuations removed, and a `$((` that does not close with `))` is read as the
command substitution the shell makes of it. Text inside single quotes, a comment or a
quoted-delimiter heredoc stays unread, and these refusals apply only to commands this reading
finds, so quoted text that merely names `declare -n` or `mapfile`, a commit message for example,
stays allowed; the word reader and the whitespace reading above keep only the refusals they had
before. A `<<` inside `${…}` or `$[…]` no longer starts a heredoc and a `$"…"` delimiter ends where
the shell ends it, so no reading drops the lines after them. A command nested more than 64 levels
deep, or one whose reading would exceed a work bound proportional to its length, is refused with
its own reason. W382 to W554 pin each spelling and the commands that stay allowed.

**Code handed to a shell.** The rebind check also reads the literal code a command hands to a
shell in its own arguments, and judges it as a command of its own with every refusal of that
check, the write to the file behind `CLAUDE_ENV_FILE` included. Rules (A), (B) and (C) do not
read it, so `bash -c 'git -C ../sibling add -A'` is judged by none of them. For `sh`, `bash`,
`rbash`, `zsh`, `dash`, `ksh`, `mksh`, `ash`, `hush`, `yash`, `posh`, `lksh`, `oksh`, `pdksh`,
`loksh`, `fish`, `csh` and `tcsh`, also under a versioned name such as `bash5.2` or `zsh-5.9`,
behind a wrapper the check reads, behind a path, in another letter case or as a `busybox` applet,
and for zsh's `emulate`, it reads every word after the first option word that holds a `c` (`-c`,
`+c`, a cluster such as `-lc`, `--rcfile`, and for `fish` also `-C`) as code, each word on its own
and the positional words joined into one command line, and it reads the code attached to that option
word and to every later one that holds the letter as well (`fish -c'…'`, `fish --command=…`,
`fish -C x -c'…'`). So no option grammar the check does not
model can hide the code, and code that runs its positional words
(`bash -c '"$@"' _ env NAME=… cmd`) is read with them. A positional word that names a protected
input is refused with a reason of its own, because the code can run or assign its positional
words in any slice or order (`shift; "$@"`, `"${@:2}"`, `printf -v "$1"`); a `$NAME` or `${NAME…}`
there is the outer shell's value, not the name, and passes, as does a longer name that only
contains a protected one. It also reads the operands of `eval` and the
action of `trap`. So `bash -c 'CLAUDE_CODE_SESSION_ID=… …'`, `sh -c "export ZENSU_SESSION_KEY=…"`,
`bash -c + '…'`, `zsh -O -c '…'`, `eval '…'` and `trap '…' EXIT` are refused like the command they
carry, and so is a protected name inside a shell inside a shell, up to eight shells deep; a ninth
is refused as nested too deep. The price is that a positional word that spells a protected
assignment, or names a protected input at all, is refused even where the code only reads it
(`bash -c 'echo $1' _ NAME=…`, `bash -c 'printenv "$1"' _ NAME`), and, because the first word
after the option that is no option counts as the code, after an option that takes a value
(`bash --rcfile <file> -c 'echo NAME'`) the code counts as a positional word; a script file and
`bash -s` stay data. Code of `csh`, `tcsh` and `fish` is read with the POSIX
grammar, so their own export forms (`setenv`, `set -x`) are not read. Code handed to `powershell`,
`pwsh` or `cmd` goes to the PowerShell control verdict, which refuses any spelling of a protected
input, an encoded command and a host left to read its command from standard input; a help request
and a `pwsh` version request run no code and pass, and `command -v` or `-V` only looks a program
up, so its operand is not read as code. The adoption report's `ZADOPT_*` inputs, which
`zensu-session-adopt.sh` sets inside its own process, and the re-anchor module's `ZREANCHOR_*`
inputs, which `zensu-session-reanchor.sh` sets the same way, are protected inputs as well: the
refusal names `/zensu:adopt-session` or `/zensu:adopt-session --reanchor`, and the shipped commands
of that skill set none of them and stay allowed. The unit case
`the Session Control check protects the entry-point inputs and reads the code a command hands to a shell, eval or trap`
in `tests/structure/git-repo-escape.test.js`, which derives each entry point's inputs from its
module and its wrapper, and `R11f` to `R11g8` in `tests/structure/test-restore-project-root.sh` pin
both.

**What the reader still leaves alone.** zsh reads an unknown escape inside `$'…'` and a `$"…"`
differently, expands `=git` to a path and runs the precommand modifiers `noglob`, `nocorrect` and
`-`; where the Bash tool runs zsh, the gate still reads those spellings the bash way, so they pass.
A variable name the shell builds at run time in a builtin or wrapper operand (`export "$N=…"`,
`export $(cat .env | xargs)`, `unset "$v"`) stays allowed, because loading an environment file that
way is common and `source` reaches the same assignments. A program word the shell builds at run
time (`$GIT`, `$(…)`), an alias or a function, code the shell builds at run time
(`bash -c "$CODE"`, `eval "$(…)"`) or reads from outside the command text (`source`, a script file,
a here-document, here-string or pipe into a shell, a `mapfile -C` callback), arithmetic that
reaches a name through another variable's value (`x='NAME=1'; (( x ))`) or an integer attribute
(`declare -i`), zsh's numeric `printf` arguments and module builtins (`zparseopts`, `strftime -s`,
`zstat -A`), interpreter code (`node -e`, `python -c`) and a wrapper outside the list (`timeout`,
`xargs`, `stdbuf`, `su -c`, `find -exec`) are not followed either. The check reads the Bash and
PowerShell tools only, so a command run through a tool it is not registered on, such as a
main-thread `Monitor` command, is not read at all.
The third reading is a hand-written approximation of the shell grammar, and a construct it misreads
can hide the commands after it, so a spelling outside the pinned rows may still pass. The word
reader and the whitespace reading still split
a command at a `;`, `&` or `|` inside quotes, so quoted text that spells a protected assignment can
be refused there.

**While the gate is enabled, the expected *legitimate* hit of rule (C) is a cross-worktree takeover.**
At its default (off) nothing on this page refuses the commit or a `git worktree move` out of a
session that was handed over; what still keys on the anchor is the review chain, whose reviewer
subagents read only inside the recorded project root. A session that continues
work started in a worktree its own anchor does **not contain** (see `/zensu:session-trail`) can edit
files and run tests there — on the main thread no Edit-matcher hook compares a path against the
project root, and the all-tool capability gate that does compare exempts the main principal — but with
the gate enabled its first `git add`/`git commit` denies, because the session root is minted at SessionStart and only
the verified move below re-anchors it. Containment is the test, so this does **not** cover a nested worktree: with
`git worktree add .claude/worktrees/<name>` every worktree sits inside the main checkout and a session
anchored there commits in all of them. The blocked shapes are a sibling worktree, another repository,
and the main checkout addressed from inside a worktree. The route is a session whose own anchor
contains that worktree — `cd -- <cwd> && claude --resume <id>` as `show` prints it, or the handoff
brief opened by an instance already running there — not the escape prefix above: the host's
permission layer commonly refuses an inline `ZENSU_BASH_WRITE_GATE=off` as well. Switching the gate
off is the other route, and it is the user's call. A takeover through the `session-hub@zensu`
companion's `/session-hub:session-trail` meets the same rule. The companion has no gate of its own,
so its takeover briefs and `show` state the rule themselves. While this gate is on,
`user-prompt-session-hub-takeover-notice.sh` adds one notice to a takeover command typed as
`/session-hub:session-trail takeover …`, raw or in the command-tag form, that names the refusal and
the fourth route below; in a session without a usable Session Control record it names
`/zensu:doctor` instead. A linked session started from a takeover brief and a takeover started
through the Skill tool get no notice, so a missing notice is no evidence that the gate is off.

**A third route needs no other session, and it works BECAUSE containment is the test.** It belongs
to PLM's `/zensu:session-trail` alone: the companion's `/session-hub:session-trail` has no `--anchor`
flag and renders no `CONTINUE` head, so a companion takeover takes the first, second or fourth
route. Since a worktree nested inside the anchor is writable, the taking session can create its continuation there
instead of writing into the escaping one: `show --anchor <your project root>` (and `takeover --json`)
renders the whole block under a `CONTINUE` head — `git -C <anchor> worktree add -b claude/<slug>-cont
-- <anchor>/.claude/worktrees/<slug>-cont refs/heads/<source branch>`, plus the transfer of the
uncommitted work the branch alone leaves behind. It serves the two SAME-REPOSITORY shapes above; a
source in **another repository** is refused as `status: blocked` with `reasonCode: cross-repository` (the rendered head is prose, not the code), because the base
ref is measured there and would resolve against your history instead. The plan is rendered and never
executed so a human sees and approves it before anything runs — not because these rules cover it. Be
precise about that, since the block invites the reader to substitute their own target: of its four
writing commands only `git apply` and the patch redirect are judged here, and only while the gate
is on. `git worktree add` is
**not** — `worktree` is gated for `remove`/`move` only, as the table above says — and the `tar`
extraction carries none of the channels rule (A)/(B) recognize. The renderer's own guards (same
repository, existing anchor, resolved branch) are what stand in for that. A worktree the script
created inside its own node process would not be seen either, which is why it renders instead.
`/zensu:session-trail` flow 3 owns the routing rule and the `CONTINUE` states; this section
names only the one refusal that bounds the offer above.

**A fourth route moves the anchor instead of the work.** When the worktree belongs to the SAME
repository, `/zensu:adopt-session --reanchor`, run from inside it, re-mints this session's Session
Control record with that worktree's top-level as its project root — after verifying that the recorded
root still exists, that the target is a registered, non-prunable worktree with the same git common
directory that contains neither the recorded root nor another registered worktree, that no open review
chain, workflow or Autopilot run of this session is bound to the old root, and that no other live
session is found in the target — started there, anchored there, or keeping a worktree-keep anchor
there. It refuses rather than guesses when that last question cannot be answered. A session that only
edits files in the target by absolute path is not found, which is why the report lists the target's
uncommitted paths. Without `--confirm` it is read-only; `--confirm` is an argument the model can supply
as easily as the user, so the consent is the skill's step that relays the report and waits for the
user's agreement. From the next tool call the reviewer confinement and, whenever the gate is opted
in, rules (B) and (C) compare against the new root, so the old worktree is outside this session
from then on. It is the bounded form of a design that stays refused:
nothing moves the anchor to a directory an argument names, into another repository, over another
worktree, or into a worktree in which another live session is found, which is the contamination this
gate exists to prevent. `docs/session-control.md` §"Unbindable sessions" carries its conditions and
gaps. The deny texts point at it: in a session with a usable record, the rule (B) deny and the
repository and designation arms of rule (C) name `/zensu:adopt-session --reanchor`; the worktree-operand
arm does not, because moving the anchor does not change which tree that command destroys. No deny
names a worktree other than the one the command addressed. An earlier rule (C) text recommended
`git -C '<recorded root>' <verb> …`, which would have staged into the wrong worktree.

A plain `--resume` **re-anchors nothing**, and that is why the route works rather than a caveat
against it: `FRESH_SESSION_SOURCES` in `hooks/lib/claude-session-control-v1.js` is
`{startup, clear, fork}`, so a `resume` reuses the immutable record the target session was minted
with and inherits **that session's** anchor whatever directory you `cd` to first. The `cd` operand
decides the anchor only for a **fresh** source — `--fork-session`, or a session whose record was
pruned — and there it matters: compare the `WORKTREE` and `CWD` rows and start in `WORKTREE` if they
differ, or the forked session anchors *inside* the worktree and, while the gate is enabled, still
cannot commit at its root.
Flow 3 of the session-trail skill, in `skills/session-trail/references/takeover.md`, carries the routing rule and is the authority.

## Secret Scan

A third PreToolUse gate (`pre-write-secret-scan.sh`) inspects **what** is about to be written,
complementing the source-write gate's **which files**: Write `content`, Edit `new_string`,
MultiEdit `edits[].new_string`, NotebookEdit `new_source`, and — whenever the shared parser
(`detectChannels`) reports a write channel (redirect, `tee`, `sed -i`, `dd of=`, heredoc) —
the Bash command text. A PowerShell command is scanned as a whole, because the gate does not
trace where PowerShell writes. Payloads are matched against the curated rule set in
`hooks/lib/secret-patterns.js` (AWS, GitHub `gh[pousr]_`/`github_pat_`, Slack, Stripe
`sk_live_`/`rk_live_`, private-key PEM headers incl. PKCS#8, plus a Shannon-entropy assignment
heuristic — deliberately no naive key/password catch-all); decision logic lives in
`hooks/lib/secret-scan-decide.js`. Never denied: **file-tool** targets under a `test(s)/`, `__tests__/`,
`spec(s)/`, `testdata/`, `evals/` or `fixtures/` segment and `*.example.*` files (the path exemption does not apply to
the Bash channel — its targets are not resolved; use the marker or escape hatch there), lines
carrying the `zensu-secret-allow` marker, obvious placeholders (`EXAMPLE`, `YOUR_...`,
`{{...}}`, `${...}`), the plugin's own Autopilot team-review operation key (exactly
`team-review:v1:` plus 64 lowercase hex digits, the value `autopilot_team_review_operation_key`
and `autopilot_work_order_review_operation_key` produce, so persisting `TEAM_REVIEW_PUBLISHED`
does not trip the entropy rule), and Bash commands with an inline `ZENSU_SECRET_SCAN=off`
prefix. The entropy rule still judges every other value, a near miss of that shape included.
`detectChannels` keeps reading a quoted `>` as a redirect: the Session Control check of the
source-write gate denies on the same answer, and a quote-aware reading would let
`bash -c '... > file'` escape the scan. Parser errors **fail open** with a stderr note. Bypass
with `ZENSU_SECRET_SCAN=off` (env, or inline for Bash); disable via `hooks.secretScan:false`.
`tests/structure/test-secret-scan-gate.sh` pins the behavior.

## Reviewer-Spawn Grant

The one entry in this file that **opens** rather than closes. `pre-agent-reviewer-allow.sh` is a
PreToolUse check of the hook dispatcher on the `Agent|Task` matcher that returns `permissionDecision: "allow"` for Zensu's
own capability-confined reviewer subagents, which short-circuits the host permission pipeline
**before** the auto-mode classifier is consulted.

It exists because a classifier refusal is invisible to every other mechanism here. The spawn never
executes, so no PreToolUse or PostToolUse hook observes it, and the Stop chain-enforcer repeats an
instruction that cannot succeed until its cap releases the guard.
`hooks/lib/reviewer-spawn-denial-v1.js` diagnoses that state after the fact; this hook prevents it.

- **It can only grant or stay silent.** It never emits deny or ask, and every failure path of the
  check stays silent — the opposite of the fail-closed direction the gates above take. A non-zero exit
  from a PreToolUse hook blocks the tool call, so a fail-closed grant hook would break every Agent
  spawn in the session, including the reviewer it exists to admit. A fault of the dispatcher process
  itself still blocks, as it does for every tool.
- **Four conditions, all required.** The main principal; a bound Session Control record;
  `hooks.reviewerSpawnAutoAllow` not set to exactly `false`; and membership in the confined set.
- **The set is derived, never spelled.** It is `claude-principal-v1.js`'s `REVIEWER_TYPES` plus
  `EVIDENCE_WORKER_TYPES` — the same classifier `SubagentStart` uses to inject
  `reviewer-readonly-v1` and `evidence-worker-v1` — restricted to the plugin-scoped `zensu:`
  names, and then filtered
  again at decision time: `confinedByFrontmatter` reads each candidate's `agents/<stem>.md`
  and keeps only those whose `tools:` line is exactly `Read`/`Grep`/`Glob`, so a member added
  to those sets for principal reasons cannot acquire a classifier-free spawn by name alone.
  Bare names (`code-reviewer`, …) are **excluded**: they join those sets only when the
  evaluation harness sets `ZENSU_SESSION_CONTROL_EVAL_BARE_IDENTITIES=1`, and a project may
  define a same-named agent with `tools: Bash`.
- **What bounds the CHILD is in this tree, not an assumption about the host.**
  `hooks/pre-reviewer-capability-gate.sh` runs on the `.*` PreToolUse matcher and denies any
  tool outside the read trio for a `REVIEWER` principal — save the host's `SubagentHandback`
  report tool, admitted only with one string `message` field, and the workflow result tool
  `StructuredOutput` (see
  [Session Control](session-control.md)) — and confines its reads to the project
  root. For an `EVIDENCE_WORKER` principal it applies the worker's private evidence lease
  instead: the read trio on leased paths only, and no report tool.
  It is fail-closed and carries no config off-switch, so it holds whether or not the host
  re-checks the child's own calls — a claim about the host would be unverified, and this one is
  checkable. Weakening `readOnlyViolation`, or giving that gate an off-switch, removes the only
  backstop this grant has; for the two evidence workers that backstop is the lease's
  `toolViolation`.
- **The grant covers the CALL, not only the identity.** Only `tool_name` and
  `tool_input.subagent_type` are examined; every other input field travels unexamined,
  including `prompt` and `isolation: "worktree"` — and that last one is a host-performed
  filesystem action caused by the spawn itself, so it sits outside the `Read`/`Grep`/`Glob`
  confinement the frontmatter provides. Read that confinement as bounding what the CHILD may
  do, never as bounding the call.
- **Three host limits bound it**, and none is a defect to be fixed by widening the grant: a
  `permissions.deny` or `permissions.ask` rule still overrides it; another hook on the same matcher,
  or another check of the dispatcher,
  returning deny or ask outranks it (the host and the dispatcher both rank deny > ask > allow); and an SDK session
  supplying `canUseTool` forces the full pipeline.
- **It is disclosed in both states.** The SessionStart banner names the grant while it is on, and a
  `/zensu:doctor` row reports it either way — that row is not silenceable by the flag. A capability
  the plugin hands itself is exactly the thing that must not be quiet.

## Plugin-Data Guard

A further PreToolUse gate (`pre-write-plugin-data-guard.sh`, on `Edit|Write|MultiEdit` and
`NotebookEdit`) — the ordinals in this file stop here; the count lives in the intro — denies a file-mutating tool call whose resolved target lies inside
`CLAUDE_PLUGIN_DATA`. That store holds this session's immutable Session Control record
(`<plugin data>/session-control/v1/`) and the review-evidence leases, so without this a gate can
end up reading its own boundary from a file the gated party rewrote. It does **not** cover
`<project>/.zensu/state/`, so do not read it as protecting "the anchors every gate binds to" —
see the residuals below.

**It closes a measured hole, not a hypothetical one — on the main thread.** Measured 2026-08-28
and recorded in [multi-repo-chains-spec.md](multi-repo-chains-spec.md) §6.1.2: all three
PreToolUse hooks that match a `Write` — `pre-reviewer-capability-gate.sh` on the `.*` matcher,
plus `pre-edit-tdd-reminder.sh` and `pre-write-secret-scan.sh` — answered *allow* for a target
inside the store, in every chain state (no chain armed, a vanilla chain armed, and a strict chain
at `RED_WRITE`). None of them performs a containment check. The main-thread qualifier is
load-bearing: `hooks/lib/reviewer-capability-v1.js` already denies every NON-main principal a
file-tool write into this store and returns early for `main-v1`, so the net delta of this gate is exactly
main-thread `Edit`/`Write`/`MultiEdit`/`NotebookEdit` — which is the channel the measurement found
open. It is a hook of its own rather than a
branch inside the phase gate because that hook returns early while no chain is armed, which is
exactly the state in which the store is read.

**Scope is deliberately narrow, and the asymmetry is accepted.** Only the store is protected. A
write anywhere else outside the project root stays allowed here, so this gate is narrower than
rule (B) of the opt-in source-write gate, which, when enabled, denies a redirect to a source file
outside the project root (temp roots excepted). The wider rule would need a temp carve-out of its own and would refuse ordinary
work on files outside the project; closing the measured hole does not. It applies to **every
principal** — a subagent must not be able to write the store either.

**Eleven residuals, named because "the store is protected" is false without them.** First, the
**Bash channel is not covered at all**: `bash-source-write-parse.js` filters candidate targets
through its `SRC` extension set, which carries no `json`, and `mv`/`cp` are documented as out of
scope — so a shell redirect, copy, move or link into the store passes every Bash gate. Anything
holding `Bash` still reaches the store, and closing that means an extension-independent rule in
the Bash parser, which this change does not add. Second, **`<project>/.zensu/state/` is not in
the store and is not covered**: the workflow document, the frozen `vanilla` flag and the bypass
ledger live there, and `pre-edit-tdd-reminder.sh` returns early while no chain is armed. Third, a
**hard link** outside the store to a file inside it is judged by its own path and allowed;
creating one needs `ln`, so it sits behind the first residual. Residuals two and three are
main-thread-only — `reviewer-capability-v1.js` covers both for a non-main principal. Fourth, only
the four tool names in the module's `WRITE_TOOLS` are judged: `apply_patch` is in that sibling's
`MUTATING_FILE_TOOLS` and is **not** here, and no MCP write tool is matched, so an unknown tool
allows. Fifth, the store's **location** comes from the ambient `CLAUDE_PLUGIN_DATA` rather than
from the bound Session Control record's authoritative `plugin_data`; a wrong or absent value
disarms the gate, disclosed on stderr. Binding the record here would add a deny path to a control
whose entire fault direction is *allow*, so the ambient read is deliberate — and stated, because
"no escape exists" would otherwise read as stronger than it is. Sixth, the plugin **root** is not
covered — only the data store is; `reviewer-capability-v1.js` protects both trees for a non-main
principal — a superset of the protected ROOT SET, though resolved by a weaker walk, so on a
`<symlink>/../x` spelling this gate denies where that one allows. Seventh, the decision is taken at
PreToolUse while the tool opens the file afterwards, so a component swapped in between is
followed — a property of the hook shape, not of the walk, and the reason this gate is described
as a control rather than a guarantee. Eighth, composing the first and the sixth, the decision module lives inside that unprotected plugin root, so one ungated main-thread `Edit` — or anything holding `Bash`, by the first — removes or replaces it and the wrapper then declines for the rest of the session, disclosed on stderr rather than silently; and ninth, the mirror of the third: a symlink **inside** the store whose target is outside is judged by its resolved location and allowed, so one `ln -s` in the store converts into ongoing Edit-channel control over what a reader gets back from that record path. Tenth, nothing bounds where the project root may point, so one naming a directory *inside* the store carves that subtree out of the over-arm valve; the total disarm this replaced allowed the whole store in the same configuration, so it is a residual of the valve rather than a regression. **At `store === projectRoot` the carve-out is the whole store and the gate denies nothing at all** — the two are the same directory, so every in-store target is also in-project. The scoped form is never *more permissive* than the total disarm it replaced, but it is not strictly stricter either: at equality the two are identical. Eleventh, the valve's project root is the ambient `CLAUDE_PROJECT_DIR`, which this repository records as **not** the authoritative project anchor — every writer resolves the bound record's `project_root` instead. Where the two diverge, which is the ordinary case for a session whose cwd is a worktree, the valve carves out the harness root while the session writes somewhere else: a worktree inside the store but outside that root is denied, and `overArmUnchecked` stays false because the root *did* resolve. Binding the record here would put a session lookup on every `Edit`, so the divergence is stated rather than closed.

**Resolution imitates the kernel, component by component.** Two bypasses of the same class were
measured here before the walk existed, and both came from resolving the spelling before resolving
the links: a **dangling** leaf symlink into the store (`realpath` cannot resolve a destination that
does not exist yet, while the tool's own `open(O_CREAT)` follows the link in), and
`<symlink-into-store>/../x` (`path.resolve` collapses `..` **lexically**, so the link was never
read). `resolveTargetPath` therefore follows a symlink at every component and applies `..` to the
already-resolved prefix, bounded on both the component count and the link hops.

**There is no escape**, by design: no `ZENSU_*=off` variable and no config flag. A switch would
hand back exactly the capability the guard removes, so nothing here lands a bypass-ledger entry
either — there is no gate escape to record. `session-start-evidence-discipline.sh` is the
precedent for a control with no switch.

**Every fault allows, with two exceptions.** The shared plugin-root identity guard refuses with
exit 2, and a resolution that hits an internal bound refuses with its own reason
(`target-resolution-truncated`): the walk gave up before it finished, so "outside" is a claim it
did not earn, and answering it once allowed a spelling that lands in the store. No legitimate input
reaches a bound, so that refusal costs an adversarial spelling and nothing else. An
absent, empty or unresolvable `CLAUDE_PLUGIN_DATA`, an unparseable payload, or a module that will
not load returns *allow*. The first of those two exceptions is the plugin-root check every sibling gate
carries: a mismatched inherited `CLAUDE_PLUGIN_ROOT` still refuses with exit 2, and on this matcher that
refusal blocks the call. **Four** of the allowing faults carry a stderr note: the
containment module failing to load, a payload the module cannot read (a **payload** fault, not a
load fault), an unusable `CLAUDE_PLUGIN_DATA` — the one that turns the control off completely
and would otherwise render byte-identical to a clean allow — and a payload with **no path field**,
which is what a renamed or restructured host field looks like from here. A fifth note is not a
fault at all: when the caller supplies no project root the over-arm valve cannot be evaluated, and
an armed decision says so rather than skipping the check in silence. Two further faults are outside the
module's reach. A `plugin-data-guard-v1.js` that is absent or is a symlink is **not silent**: the hook
dispatcher writes a stderr note naming the cause and the consequence, and allows, as it refuses with a
note at both exit-2 plugin-root branches (self-resolution failure and inherited-root mismatch). A missing
`node` is a failed start of the dispatcher, so `"onFailure": "block"` refuses the call. The entry point
`hooks/pre-write-plugin-data-guard.sh` is no longer what the host runs; run directly, it writes its own note
and allows when `node` is missing or it cannot reach `hooks/lib`. What cannot reach these faults is the
module's *typed* reason, which is a limit on the channel and never on whether the operator is told. Denying
on an absent module would block ordinary in-project
writes, which is strictly worse than the hole this closes. Containment is not re-implemented:
`within` and `msysToDrive` come from `hooks/lib/bash-source-write-parse.js`, and the decision
lives in `hooks/lib/plugin-data-guard-v1.js`.

**The over-arm valve, because a misconfigured store has no in-session escape.** A
`CLAUDE_PLUGIN_DATA` that *contains or equals* the project root would otherwise arm the gate over
the whole workspace and deny every write — and this gate ships with no config flag and no env
bypass, so the session could not edit the file that would fix it. The valve carves out **in-project
targets only**: a write inside the project goes through with its own reason
(`target-in-project-under-containing-store`, deliberately NOT the no-store reason,
so a working gate never announces that it did not run), while every other target inside the store
still denies — except at equality, where there is no "other target": see residual 10. The project root comes from `CLAUDE_PROJECT_DIR`, read in the hook's host half and
passed in; when it cannot be resolved — unset, relative, or a directory that is gone, which is what
a removed worktree looks like — the valve cannot be evaluated and an armed decision says so on
stderr instead of skipping the check in silence. Nothing bounds where the project root may point,
so one naming a directory *inside* the store carves that subtree out; that is residual 10, and it
is not a regression, because the total disarm this replaced allowed the whole store in the same
configuration.
`tests/structure/test-plugin-data-guard.sh` pins the behavior, both directions, in all three
chain states.

## Browser Consent Gate

A PreToolUse gate (`pre-browser-navigation-consent.sh`) and its PostToolUse companion
(`post-browser-navigation-consent.sh`), both run by the hook dispatcher on the `Bash|PowerShell` matcher. A
PowerShell call that names `playwright-cli` and a `zensu-verify-*` session, a `verify-feature-runs`
directory or a config file is refused, so run those calls through the Bash tool. It is refused in
every spelling the shared PowerShell analyzer decodes, a backtick or Unicode escape and joined
string literals included, on one line or across lines and with typographic quotes, so the
prefilter starts `node` for a PowerShell call whose text, with quotes, `+`, parentheses, `$`,
blanks and line breaks dropped, names `verify` or `config`, or holds a Unicode escape, and for
every PowerShell call while the hook environment's `PLAYWRIGHT_CLI_SESSION` names a
`zensu-verify-` session. The gate is
textual: they judge a `playwright-cli` call on a `zensu-verify-*` session — the session
`scripts/verify-browser-config.js` prints for a `/zensu:verify-feature` run — when its command
text names the CLI and that session, or names the CLI while the hook environment's
`PLAYWRIGHT_CLI_SESSION` names one, and while their prefilter library loads they stay out of
every other Bash call: both hooks exit before starting `node` unless the payload, with quotes and
backslashes removed and in any letter case, names `playwright-cli` (or `@playwright/cli`) and a
`zensu-verify-` session, a `verify-feature-runs` directory, `--config` or
`PLAYWRIGHT_MCP_CONFIG`, or the hook environment's `PLAYWRIGHT_CLI_SESSION` names one. A
`playwright-cli` call on any other session reaches no decision unless its command text also names
a `zensu-verify-` session, which denies it, or a run directory or a config, which the
**Other sessions** rules below judge. While the hook environment's `PLAYWRIGHT_CLI_SESSION`
names one, such a call reaches no decision only when all of these hold: the command parses and
stays within the 256 KiB size bound; it holds no operator (`;`, `&`, `&&`, `|`, `||`, `|&`,
parentheses), no command on a further line, and no `$(…)`, `${…}`, `$((…))`, backtick or
process-substitution body, heredoc, here-string or non-literal redirection target anywhere; its
one `playwright-cli` stands in command position, directly or behind a package launcher or a
wrapper the gate knows (`env`, `sudo`, `doas`, `timeout`, `gtimeout`, `nohup`, `time`, `nice`,
`exec`, `command`, `builtin`); the call gives at most one session argument and the command at
most one `PLAYWRIGHT_CLI_SESSION` assignment; the session and every argument are literal and
parse; and the command defines no `playwright-cli` function, uses no environment builtin and
names no `PLAYWRIGHT_MCP_*` or `PWTEST_*` variable. Every other command that names the CLI, a
mere mention included, is denied. A known wrapper, a package launcher, a CLI path or an
environment assignment is refused only on a `zensu-verify` session.
The pair exists so that `/zensu:verify-feature` can run without
`ZENSU_VERIFY_NAVIGATION_POLICY_V1` in the environment that launched Claude Code: that variable
costs every user a shell prefix, a port fixed before launch, and a restart per change — and the
desktop app has no shell prefix at all, so there it can come only from the `env` block of
`~/.claude/settings.json`, which applies it to every session.

**Why a Bash gate.** `/zensu:verify-feature` used to drive a bundled Playwright MCP server
behind a capability broker. Claude Code started that server once per session, and each start
materialized a private npm runtime of several hundred megabytes whether or not a browser was ever
opened. The skill now drives `playwright-cli`, which the user installs once
(`npm install -g @playwright/cli@0.1.25`, the measured version; `brew install playwright-cli` is
unpinned), and the controls the broker
held moved into this gate and into the run config the browser is opened with.

**Scope.** `zensu-verify-*` sessions are judged in full. A `playwright-cli` call on the default
session or on a session a user or another skill named is not a verification run: a user's own
skill may legitimately use `eval`, cookies or state files there, and denying it would be
overreach, so on such a session the gate applies only the **Other sessions** rules below, to a
call that names a run directory or passes a config. Those rules bind a user's own skill too: its
own config that restores a browser state, an INI config, a config the gate cannot read, and a
config path it cannot pin down are refused there. The cost is stated rather than implied: a model that opens a browser under a session
name it chose itself sits outside the gate, and the skill's instruction to use only the printed
session is prose, not a boundary.

**What it judges, per call.**

- **The principal.** Main thread only; a subagent's `zensu-verify` call is denied.
- **The shape: exactly one plain call.** A command whose text names `playwright-cli` and a
  `zensu-verify` session — after quote removal and in any letter case — or that names
  `playwright-cli` while the hook environment's `PLAYWRIGHT_CLI_SESSION` names such a session, is
  admitted only as ONE top-level `playwright-cli` call: no second command, no `;`, `&&`, `||`,
  pipe or background `&`, no subshell, command substitution, heredoc or here-string, no
  nested shell or `eval` body, and a redirection only to a literal path: a redirection whose
  target is not a literal — a variable, a substitution, an unquoted glob or brace, a leading `~`
  or `=` — is denied, and a redirection on a line of its own is a second command. The per-call rules
  below run first, so a call the gate can judge
  keeps its specific reason, and any other shape is denied as not one plain call. A gated call
  reached through `xargs` or another program, a command string handed to a shell or another
  program, a heredoc, here-string, nested shell or `eval` body the gate cannot judge — one
  beyond the nesting bound included — a function named `playwright-cli`, in any letter case, that
  the command defines, an
  `export` or other environment builtin, an environment assignment or `env`/`sudo`/`doas`
  wrapper on the call (a nested shell body inherits the ones on the shell that runs it), any
  other wrapper (`timeout`, `gtimeout`, `nohup`, `time`, `nice`, `exec`, `command`, `builtin`, or
  one the gate does not know), a package launcher (`npx`, `bunx`, `pnpx`, `npm`/`pnpm`/`yarn`
  `dlx`/`exec`/`x`), a CLI named other than by its bare name — a path, another letter case or the
  package name `@playwright/cli`, where only `playwright-cli` (on Windows also its `.cmd`, `.exe`
  and `.ps1` names) lets `PATH` resolve the binary `/zensu:doctor` measured, unless the shell
  already has a function or alias of that name, which neither hook can see — and any
  `PLAYWRIGHT_MCP_*` or `PWTEST_*` name in the command text, quoted apart or not, are denied.
  The session name and every argument must be literal: a shell variable, substitution, glob,
  brace expansion, or a leading `~` or `=` beside a `zensu-verify` session denies, so quote such
  an argument. Outside single quotes a `$` counts as an expansion unless whitespace, the end of
  the command or a closing double quote follows it, so the zsh spellings `$=X`, `$~X`, `$^X` and
  `$+X` deny as well.
  `-s=<session>`, `--session <session>` and a literal
  `PLAYWRIGHT_CLI_SESSION=<session>` prefix are all read; a session given twice, appended with
  `+=`, or spelled in another letter case or behind a path is refused. The arguments are parsed
  with a port of the CLI's own parser, pinned by a golden recording of `playwright-cli` 0.1.25's
  parser; an argument shape it does not recognize is denied rather than admitted — an option
  outside the allowlist on a `zensu-verify` call, and a plain call whose text names a
  `zensu-verify` session that the parser does not resolve as the call's session. **Accepted
  cost:** a command that merely mentions both markers — a search, a commit message — is denied
  too; search with the Grep tool and commit with a message file.
- **The command set.** An allowlist, each command with its own flags: session (`open`, `close`,
  `list`), navigation, observation (`snapshot`, `find`, `screenshot`, `console`, `requests`),
  interaction, and display emulation. Everything else is denied — `eval`, `run-code`, every
  cookie, local/session-storage and state command, `delete-data`, `route`, the request-detail
  commands, `upload`, `drop`, `pdf`, recording, tracing and video, `attach`, `install`,
  `install-browser`, `close-all` and `kill-all` — as are `--filename`, `--persistent`,
  `--profile`, and a flag given twice. The denial names `/zensu:verify-feature` and says not to
  retry the call under another session name or through another program.
  `skills/verify-feature/rules/browser-verification.md` carries the list the model works from;
  `ALLOWED_COMMANDS` in `hooks/lib/verify-consent-v1.js` is the one that decides.
- **`open`.** It must carry `--config=<absolute path>`, and the gate reads that file itself and
  requires exactly the shape the helper writes: an isolated browser; exactly three launch
  arguments, which the helper and the gate derive from the origin list with one function
  (`fenceArgs`); service workers allowed; one to eight canonical origins as
  `network.allowedOrigins`; and `outputDir` set to the run directory's own `browser/` folder.
  The three arguments are `--proxy-server=http://zensu-fence.invalid:9`, a proxy that does not
  exist; `--proxy-bypass-list=<-loopback>;…`, which keeps loopback behind that proxy and then
  re-admits one `host:port` entry per origin, the port always written; and
  `--host-resolver-rules=…`, with one pin per remote hostname to a public address, the catch-all
  `MAP * ^NOTFOUND` and one `EXCLUDE` per `localhost` or address-literal host. The gate compares
  each argument byte for byte with what the function returns, so a second proxy, a fallback, an
  entry without a port and a rule for a host no origin names are all refused. A run config of
  any other shape, the one an earlier release wrote included, is refused with a reason that says
  to write it again with the run-config helper of this installation. It also denies when the
  launch environment sets a `PLAYWRIGHT_MCP_*` variable, which the CLI would merge over the run
  config, or `PLAYWRIGHT_DISABLE_SERVICE_WORKER_NETWORK`, which takes a service worker's
  requests out of request interception, when the
  global `~/.playwright/cli.config.json` sets anything beyond a short list of presentation keys
  or selects a browser other than Chromium, and when `--browser` names anything but a Chromium
  channel, because the fence is made of Chromium switches. The run-config helper refuses the same
  launch variables in the shell it runs in and then writes no run config, so a variable that a
  shell profile sets for that shell alone stops the run as well.
- **Navigation targets.** Every origin in the run config, and the URL of `open`, `goto` and
  `tab-new`, pass through the floor below.

**The floor holds regardless of consent.** A hostname other than `localhost` in local mode —
`app.localhost`, `localhost.` and `/etc/hosts` aliases included — a non-loopback `http` origin, a
private, link-local, loopback-mapped or documentation address, credentials in the URL, and a
query or fragment in a navigation to a non-loopback origin are all refused. The one exception in local mode is a
network-only origin a local policy declares (below), which may be a public `https://` origin, its
hostname resolved and pinned like a remote target's. A navigation to a loopback origin may
carry a query or a fragment, such as a fixture switch (`http://localhost:4200/?scenario=empty`),
and is judged like the same URL without them: consent and policy decide on the origin alone, and
the recorder stores the path only. A local run admits **loopback origins
only**: a loopback IP or the exact name `localhost`. The browser answers `localhost` itself, with
`[::1]` and `127.0.0.1`, before any HOSTS-file or DNS lookup, so no resolver pin travels with it,
and the gate refuses a run config that pins `localhost` to an address. A remote origin, whether a
policy target or one the human approves at the prompt, is HTTPS with its host named exactly: the
run-config helper resolves each hostname once, refuses a non-public or mixed answer, and writes
the pin the gate then requires at `open` for every `https` or `wss` origin whose host is neither
an IP literal nor local, so a run config without that pin, or with a pattern host or a host that
starts with a dot, never opens. The browser
itself is fenced in two layers. The three launch arguments of the run config are the first: a
connection whose host and port are not those of an origin in the run config goes to a proxy
that does not exist, and a name the run does not list is answered as not found, so a request, a
WebSocket, a shared worker's request and a server redirect to any other target fail with
`net::ERR_PROXY_CONNECTION_FAILED`. This layer fences by host and port, so any scheme on an
approved host and port passes it. Request interception over `network.allowedOrigins` is the
second: it fails an HTTP(S) request of a page, a dedicated worker or a service worker to an
origin outside the list with `net::ERR_BLOCKED_BY_CLIENT`, and it sees neither a WebSocket nor
a shared worker's request. Measured on 2026-11-18 with playwright-cli 0.1.24: Google Chrome 157
on macOS, and the bundled Chrome for Testing 158 with its headless shell on macOS and on Linux
aarch64 in a container; Windows, Linux on x86-64 and the Edge and prerelease Chrome channels
were not measured, and there only the second layer is known to hold what it held before. WebRTC
over UDP is outside both layers, an open gap. The browser still follows a server redirect
between two origins of the run config, a
network-only one included, so the skill reads the `Page URL`
line after every navigating call and stops a scenario that landed on a network-only origin. Nothing
enforces routes: the evidence boundary is the origin, which the launch policy names or the human
approves at the prompt, and an approved origin covers every page on it, at any path.

**Consent and memory.** For an origin no policy names, the PreToolUse hook returns
`permissionDecision: "ask"` — the host's own prompt, which the model cannot answer — once per
`open` for all of its new origins, and for a `goto` or `tab-new` to an origin not yet approved.
Consent is per ORIGIN; the prompt names no route, and no recipe input reaches it. A loopback
origin, once approved, passes silently for the rest of the session. A remote origin is asked at
every `open`: `judgeCall` stamps its run-config entry `asked`, so the consent memory is never
consulted for it there and a record written into the memory cannot skip that prompt, while a
`goto` or `tab-new` to a remote origin already recorded passes, bounded by the run config the
browser was opened with. The prompt says which of the two applies. The hook reads
`permission_mode` from the hook payload, and only `default`, `acceptEdits`, `auto` and `plan`
count as able to show the prompt. Under `bypassPermissions`, `dontAsk`, or a mode that is missing
or unknown, it denies a remote origin outside a policy with
`remote-target-needs-parent-environment-policy` and a remedy that names both the desktop and the
CLI spelling; a loopback origin asks as before. Measured on Claude Code 2.1.293 in the desktop
app's Auto mode: the gate's `ask` reached the user, and the transcript recorded the answer with
`permissionDecision.source: user_temporary`, while the classifier's approvals in the same session
read `reasonType: classifier`. The PostToolUse hook
records an executed call as `(origin, route, decidedBy, at)`, the route being the path without any
query or fragment, in `<project>/.zensu/state/verify-consent-<session-key>.json`,
written by `O_EXCL` temp plus rename, contained to that directory, and never through a symlink.
The decision, the prompt text and the memory rules live in `hooks/lib/verify-consent-v1.js`; the
address, URL and policy predicates live in `hooks/lib/verify-navigation-floor-v1.js`, which the
run-config helper uses too, so there is one floor, not two.

**With a parent policy present** its target origins pass without a prompt in every permission
mode, every route on them; the policy's network-only origins (below) are admitted in the run
config at `open` while every navigation command that names one is denied, and a remote hostname
is accepted only when the run config pins it; a
`routes` list a policy written for the earlier contract still carries is accepted when well
formed and then ignored. The PostToolUse hook records `decidedBy: policy-mode`. Any other origin
is asked as above where the session can show the prompt. Where it cannot, an origin of the
policy's own kind is denied with `origin is not a target of the navigation policy`, and one of the
other kind — a loopback origin under a remote policy, a remote one under a local policy — with
`origin is not of the kind the navigation policy names`, whose remedy does not tell the user to add
an origin the policy could not hold; so there the policy stays the whole allowlist. The
`--check-policy` preflight cannot see the permission mode: it prints `consent` for such an origin
and notes on stderr that a session which cannot show the prompt is denied it at `open`. A policy
that fails its contract denies every `zensu-verify` navigation in every
mode, with the broken rule named. Every origin in the policy, and every remote origin of a run
config or a navigation, names its host exactly — an IP literal, or a hostname of `a-z`, `0-9`,
`.`, `-` and `_` — because the browser turns an allowed origin into a URL glob and would read `*`
or `{a,b}` as a pattern, so one Yes can never approve a wildcard. Such a hostname never starts
with a dot either, which the proxy bypass list would read as every subdomain. In a run config
the rule binds every hostname but `localhost`, whatever the scheme, because `;` and `,`
separate the entries of the bypass list and the resolver rules.

**Network-only origins.** A policy may also list, in `networkOnlyOrigins`, up to 8 origins the
pages request but no navigation command may open: a REST API, an OIDC issuer, a token endpoint,
a WebSocket endpoint, the target of a redirected request.
The run config allows them beside the targets, so the gate derives from the policy which entries
are navigable. At `open` it admits a network-only run-config origin, with its pin for a remote
host, and plans no consent record for it; `open <url>`, `goto` and `tab-new` aimed at one deny
with `NETWORK_ONLY_NAVIGATION`, a final reason. A remote policy accepts only non-loopback HTTPS
there; a local policy accepts a loopback origin or a pinned public HTTPS one. Consent mode has no
such class, so the run-config helper refuses `--network-only-origin` without a policy. A page can
still navigate itself onto a network-only origin, by a link, a form, a script or a server
redirect, because the browser knows one class of allowed origin: the `Page URL` check ends that
scenario. The residuals below name what else reaches such an origin unjudged.

**Signed-in sessions.** A run config may restore a signed-in browser state in one way only:
`browser.contextOptions.storageState` equal to `auth/storage-state.json` beside the run config,
inside a `.zensu/verify-feature-runs/<run>` directory. The run-config helper writes it from a
recipe's login script (`--login-recipe`, [verify-feature.md §6](verify-feature.md#6-signing-in-with-a-test-account)),
which signs in only on an origin the checked-in recipe binds, because the login runs before any
consent prompt: in remote mode on the recipe's `auth.baseUrl`, which must be one of the run's
origins, or on its `auth.appOrigin` without one; in local mode on the run's own loopback app
origin, its first `--origin`. The caller names no login origin. In local mode that loopback
origin is still the caller's choice, so a local recipe signs in only a throwaway account the
local app alone knows; a local recipe that names any other origin as `appOrigin` or `baseUrl`, or
declares an `environment`, is refused, which also refuses a split local frontend/API recipe.
An inline state object, a relative path and every other location are refused. Such a config
opens only on a `zensu-verify-auth-…` session, which the helper names. A call on any other
session that names a run directory, or whose config restores a browser state, is denied by this
gate (see **Other sessions** below), and the read guard refuses a `playwright-cli` call that
names a run directory without naming a `zensu-verify` session. Before it admits that `open` the gate validates the state file itself — a regular
file, no symlink, one link, owner-only on POSIX, at most 1 MiB, valid storage state with at most
256 cookies and 64 origins, every cookie domain the host of a run-config origin or, written with
a leading dot, a parent domain of one, and every origin entry one of those origins — because
the browser's JSON parser echoes the start of a malformed file into its error and
`playwright-cli` prints that error. Cookies are scoped by host, not by port, so every approved
port of that host receives them, and a parent-domain cookie also reaches an approved sibling
host a redirect lands on. Every deny names a fixed reason and never a byte of the file
(`hooks/lib/verify-auth-state-v1.js` holds the shape, scope and file checks for the helper and
the gate alike). The prompt says the browser opens signed in. A signed-in `open` of a loopback
origin is asked once per session even when the origin was approved without state, because its
record carries `restoredState: true` and the memory deduplicates on origin, route and that flag;
a remote origin is asked at every `open`, and a policy target passes, as before. The recorder
deletes the state file after every `open` of such a config that reached it, interrupted or not,
and also when it cannot bind the session and so records nothing, so a second `open` is denied
with a consumed-state reason. A state file no `open` consumed, after a refused prompt or a
failed `open`, waits for the skill's cleanup, which removes the run's `auth/` directory with the
helper's `--discard-state` before teardown, also when it keeps the run directory. On a
`zensu-verify-auth-…` session `console` and `requests` are denied with a final reason, and every
cookie, storage and state command stays denied on every `zensu-verify` session:
`tests/structure/verify-consent-v1.test.js` drives every
command of `playwright-cli` 0.1.25, recorded in
`tests/structure/fixtures/playwright-cli-commands.v1.json` and compared with the installed
`help.json` where that version is installed, on a plain and on a signed-in session.

**Other sessions.** A `playwright-cli` call is judged whatever its session — named by `-s`, by
an inline `PLAYWRIGHT_CLI_SESSION` assignment, by the hook environment or by the CLI's default —
when its command text names a `verify-feature-runs` directory or passes a config through
`--config` or a `PLAYWRIGHT_MCP_CONFIG` assignment. A call on a `zensu-verify-…` session keeps
every rule above, so a signed-in config still opens only as one plain gated call on the
`zensu-verify-auth-…` session with its canonical run config, and `state-load` stays denied. A
call on any other session is denied with a final reason when the command names a run
directory, in any position and behind any program the text shows, or when its config file
carries `browser.contextOptions.storageState`. A CLI that another program receives as an
argument counts as such a call — `xargs`, `stdbuf`, `caffeinate`, `env -S`, `bash -c --`, a
heredoc fed to a shell, a path into the `@playwright/cli` package — and so does any word the
shell expands first whose text names the CLI. Where no command substitution, backtick or `${`
has opened earlier in the word, the name counts where a binary name can still end, with nothing
after it but the start of a `.cmd`, `.exe` or `.ps1` suffix, such as `~/.local/bin/playwright-cli`,
`$'playwright-cli'` or `playwright-cli.{cmd,json}`. After such an opener it counts however it
continues, because that construct can trim what follows, such as
`"$(command -v playwright-cli)"` or `$(basename playwright-cli.json .json)`; the name rule does
not look for where the construct ends, so a word that opens one and then names a run's own
`playwright-cli.json` is refused too. The gate's own shell reading does end a substitution, at
the first unmatched closing parenthesis that no quote, escape or backtick hides, so the closing
parenthesis of a `case` pattern inside one ends it early and a name behind that pattern goes
unseen. Only the characters after the name are read: a word that
holds the CLI's name only inside a longer one, such as the run config `playwright-cli.json`
behind a glob or a project folder `playwright-cli-demo`, does not count, while a folder that
ends in the name, such as `~/my-playwright-cli`, does. The directory a `cd` or `pushd` enters
never counts. The gate reads
that config as the CLI does: the path as given when it is absolute, else against the payload's
working directory when the call is one plain call without a wrapper, with a byte-order mark
skipped and the text parsed as JSON. It reads every config value the command text sets —
`--config <path>`, `--config=<path>` and a `PLAYWRIGHT_MCP_CONFIG` assignment, behind `export`,
`declare`, `sudo` or `doas`, on a line of its own, or inside a command string or heredoc — and
refuses one it cannot pin down: a value assembled at run time or appended with `+=`, a
`--config` with no word after it, which another program such as `xargs` completes, the variable
set any other way than by a literal assignment (`read`, `printf -v`, `mapfile`, a reference or a
bare `export`), an assignment value whose `~`, or zsh's `=`, the shell expands, and a relative
path unless the command is one plain unwrapped call. A search of the CLI's own output is the one
command that is not read that way: in a command made only of plain calls of `playwright-cli`,
`grep`, `egrep`, `fgrep`, `rg`, `cd` and `pushd`, with no word the shell expands, substitution,
heredoc or here-string, only the config of the CLI calls themselves is read, so
`playwright-cli --help | grep -- --config` passes. None of those programs hands the CLI a flag
together with its value; `rg --pre` runs a program on each path it searches, which receives the
path and nothing else. It confirms that the path names a
regular file before it opens it, so it never opens a FIFO or a device, and it refuses a path that
starts with two slashes or backslashes, a network path, unread. The CLI reads an `.ini` path, and
a file that is no JSON and does not start with `{`, as INI, so the gate refuses a config it cannot
read as JSON — missing, not a regular file, over 1 MiB, invalid JSON, a network path or an `.ini`
path. A config that restores no state passes, and so does a call that names neither a run
directory nor a config. A PowerShell call that names the CLI with a run directory or a
config is refused, because the gate judges Bash text only. Measured in the specification
session: a session outside the gate that opened a `storageState` config came up signed in.
A `PLAYWRIGHT_MCP_CONFIG` assignment counts in any letter case, because Windows reads environment
names that way. Text that only mentions the CLI beside a config, such as a commit message, is
judged like a call, so every config refusal names the Grep tool and a message file for it.

**The recorded `decidedBy` names an OBSERVATION, never a human decision.** PostToolUse carries
no evidence of how the permission was resolved, so the vocabulary is `asked` (a prompt was
raised for this origin), `remembered` (the memory already held the origin) and `policy-mode`.
`asked` does not assert that a person said yes — it asserts that the pre hook would have asked
and the call then succeeded.

**Fault direction.** While its prefilter library loads, the PreToolUse hook fails closed on a
marked call and never touches any other: a Bash call whose payload does not name both markers —
and whose hook environment names no `zensu-verify` session — exits before `node` starts. Both
hooks read the markers through one sourced library, `hooks/lib/zensu-browser-consent-prefilter.sh`.
When it cannot be sourced, each hook falls back to a test of its own: a payload that names either
marker alone — `playwright` or `zensu-verify`, in any letter case — is treated as marked, so the
PreToolUse hook denies it with `prefilter library unavailable` once the plugin-root check and the
`/zensu:doctor` exemption have run, and the recorder skips it with a stderr note naming the same
cause. That test reads the whole hook payload, not only the command, so in a project whose
working directory names either word every Bash call is denied until the library is restored, the
recognized `/zensu:doctor` and adoption commands excepted; a call whose payload names neither
word still passes silently. Unlike the library, that test drops the JSON escapes `\n`, `\r` and
`\t` without first pairing escaped backslashes, so a gated call can name neither word to it:
`playw\right-cli -s=ze\nsu-verify-x eval 1`, which bash runs as
`playwright-cli -s=zensu-verify-x eval 1`, passes unjudged until the library is restored, and so
does a call that splits only `playwright-cli` that way while the hook environment's
`PLAYWRIGHT_CLI_SESSION` names a `zensu-verify-` session. On a POSIX host with `node`, the recognized `/zensu:doctor` and adoption commands exit 0 before the decision
module runs, even when a path in them names both markers; the recognizer refuses on win32, so
there such a command is judged like any other. For a marked payload, a missing `node`,
an absent or symlinked module, or a module failure denies with a stderr note, and the recorder
skips with one. The markers are read after one `LC_ALL=C sed` pass — which first pairs every
JSON-escaped backslash, so an escaped backslash before `n` is never read as a line break — joins
a backslash-newline or backslash-CR-LF line continuation and one `LC_ALL=C tr -d` pass removes
quotes, backslashes and backticks, with the raw payload as the fallback when either pass fails: stripping them in pure bash
was measured quadratic under bash 3.2, where a 480 KB payload did not finish in 100 s, while the
`tr` pass took 61 ms. A session that cannot bind its Session Control record still gets the floor and a
prompt, but nothing is remembered, so every call that reaches a loopback origin asks again. The
PostToolUse hook never blocks: every fault, its plugin-root identity guard included, is a stderr
note and exit `0`; only the PreToolUse hook's identity guard exits 2, and only for a marked call. The host fires no PostToolUse event for a Bash call that failed, so a failed
navigation is not recorded.

**No escape and no config flag**, deliberately — the same rule as §Plugin-Data Guard. The parent
policy is the supported alternative, so nothing here lands a bypass-ledger entry.

**Update your permission rules.** The plugin no longer ships an MCP server, so every rule
written for its browser tools — `mcp__plugin_zensu_playwright__…` in release 0.21.1 and earlier,
`mcp__plugin_zensu_zensu-browser__…` on builds after it — now matches nothing. Delete an `allow`
rule written for them: it grants nothing now. Re-spell a `deny` or `ask` rule as a Bash rule, for
example `Bash(playwright-cli:*)`: until then it restricts nothing, because the browser now runs
through Bash.

**Residuals, named rather than implied.**

- **A config the gate never sees opens a signed-in browser outside it** while a run's state file
  exists, that is, until the first gated `open` consumes it: the working directory's default
  `.playwright/cli.config.json`, which a call without `--config` reads; the global
  `~/.playwright/cli.config.json`, which the CLI merges under every config, an explicit one
  included; a `PLAYWRIGHT_MCP_CONFIG` the shell inherited from the launch environment or a
  profile; a flag or variable name assembled at run time, such as `--con$'f'ig=` or a variable
  that holds `--config`; a config file written or swapped after the gate read it; and a program
  that spawns `playwright-cli` without naming it in the command text, a tool that runs shell
  commands outside the Bash tool included. The **Other sessions** rules judge only what the
  command text shows.
- **The launch-variable refusals read two environments, each once.** The gate reads the
  environment Claude Code started with when it judges a call, and the run-config helper reads
  its own shell's when it writes the run config. A shell environment that changes between the
  two, and the environment a program gives a `playwright-cli` it starts itself, reach the browser
  unread. On Windows both fold the letter case of a variable name, as Windows reads names.
- **Hooks switched off host-side leave `playwright-cli` unconstrained.** The retired broker
  refused to self-approve an origin without a per-session marker the gate wrote, so a disabled
  hook ended in a refusal. Nothing stands in that position now: with the hooks off, the run
  config and the skill's own instructions are all that remain, and neither is a boundary.
  `/zensu:doctor` reports REGISTRATION from files on disk and cannot see whether the hooks run.
  Before it judges a policy, its `verify-feature` row checks that both hooks, the prefilter
  library, the decision module and the run-config helper exist, that the module is no symlink and
  loads, that the helper loads, and that both hooks are registered on a matcher that covers
  `Bash`; any failure reads `cannot start`, with the cause named. Its registration probe and the
  run-config helper's follow the host's own matcher rule as read out of the Claude Code 2.1.280
  binary, and report a matcher the host may read two ways as undetermined, never as missing.
- **The consent memory is a file in a directory the session can write** through a Bash
  redirect, so a forged record skips the prompt for a loopback origin, and the floor bounds the
  damage to other loopback services. A forged record never skips the prompt of a remote origin at
  `open`; it does skip the one of a `goto` or `tab-new`, which the run config the browser was
  launched with bounds. Where a prompt can be shown, a forged loopback record now skips it under
  a policy too.
- **A signed-in state lives on disk between the login and `open`**, normally seconds, owner-only
  in an ignored directory. A refused prompt or a failed `open` leaves it until the skill's
  cleanup discards it with the helper's `--discard-state`, because the host fires no PostToolUse
  event for a failed call, and a crash before cleanup leaves it behind. The gate validates the file at `open` and the
  browser reads it again at launch, so a file swapped in between is followed, the same class as
  the run-config swap named below. The model's shell runs as the same operating-system user, so
  §Verify-Auth Read Guard keeps accidents and injected instructions away from the file and is no
  isolation.
- **`localhost` rests on a browser property no suite exercises.** Admitting it relies on the
  browser answering `localhost` itself before any HOSTS-file or DNS lookup. That was read in
  Chromium's source and measured on two Chrome builds (154.0.8037.57 with playwright-cli 0.1.21,
  156.0.8078.81 with 0.1.23 and 0.1.24), and no suite drives a real browser, so a
  Chromium that stopped serving `localhost` itself would let `/etc/hosts` steer it with every
  check green. `*.localhost` stays refused although the same Chromium code resolves it to
  loopback too.
- **The run config is read three times.** The gate reads it when it judges `open`, the CLI
  reads it again when it starts the browser, and the recorder reads it a third time, so a file
  swapped in between is followed, can admit an origin the human never approved, and can make the
  report's `Consent` block wrong. With a forged consent record beside it, a remote origin such a
  swapped config admits is reached by a `goto` or `tab-new` that is never asked. The run directory
  sits under the project, where the session can write.
- **The gate judges a URL only where a command names one.** It reads the URL of `open`, `goto`
  and `tab-new`; `go-back`, `go-forward`, `reload` and `tab-select` name none, so where they land
  is never judged. The browser also follows a server redirect to another origin of the run
  config, a network-only one included, though to no target outside it, and a page-initiated
  navigation onto a network-only origin, and a click can open a
  popup tab on such an origin. The skill's `Page URL` check, its `tab-list` before every
  `tab-select` and its rule to close such a tab with `tab-close` answer these, and they are prose,
  not a boundary. A frame a target page embeds from a network-only origin renders inside that
  page, so its content reaches that page's snapshot and screenshot, where the skill reads it as
  that page's content, like data the page fetched.
- **WebRTC over UDP leaves the run-config fence, and where the launch arguments do not hold, more
  does.** UDP passes no proxy, so a page's WebRTC traffic over UDP reaches a target outside the
  run config, and no check answers it. Request interception alone holds neither a WebSocket nor a
  shared worker's request: measured with the routes alone, a page's WebSocket reached an origin
  outside `allowedOrigins` with playwright-cli 0.1.21, 0.1.23 and 0.1.24, and so did a shared
  worker's fetch with playwright-cli 0.1.24 driving Google Chrome 157 on loopback `http` origins,
  where a dedicated worker's fetch was blocked. So wherever the three switches do not hold, both
  reach any target, as they did before the network fence: nobody measured them on Windows, on
  Linux on x86-64 or with the Edge and prerelease Chrome channels, and a later Chrome can change
  any of them.
- **The recorder cannot tell whether the prompt was shown**, only that the call then succeeded.
- **The gate is textual.** A CLI or session name assembled at run time — a variable that holds
  `playwright-cli`, an expansion inside `playwright-cli` or inside the `zensu-verify-` prefix,
  even one set or left empty in the same command, an ANSI-C escape inside a name, such as
  `$'playwright\x2dcli'`, a script file that makes the call, an alias under another name, or a
  copy or link of the binary under another name — never puts both markers in the command text, so
  neither hook sees the call. `$'playwright-cli'`, which holds the plain name, still names the
  CLI, so a call on a `zensu-verify` session spelled that way is judged and denied as not one
  plain call. While the
  hook environment's `PLAYWRIGHT_CLI_SESSION` names a `zensu-verify-` session, a call that spells
  `playwright-cli` literally is marked whatever its session, so a session assembled at run time —
  a variable, a substitution, an ANSI-C escape or an expansion inside the prefix — is denied as
  not literal; only a CLI name assembled at run time stays unseen. A longer name that a variable's
  parameter modifier trims in the same command, such as `${X%.json}` after `X=playwright-cli.json`,
  is assembled at run time too and goes unseen, although the text names the CLI: only a trim
  inside the word that runs is read, up to where the gate's own shell reading ends the
  substitution, such as `$(basename playwright-cli.json .json)`. A quoted or escaped closer does
  not end it; the closing parenthesis of a `case` pattern does, so a name behind such a pattern
  goes unseen. The single-call and literal-argument rules bind only a call the
  gate judges, so they do not narrow this and do not make the gate a boundary. A function or
  alias named `playwright-cli` that the shell already has, such as one from a startup file, is
  judged as the plain call its text shows, and neither hook can see what it runs.
- **Version drift is only partly fenced.** The driver is user-supplied: the plugin ships no pin
  and no integrity check for `playwright-cli`. The one guard is the run-config helper's readiness
  check, which its `--check-policy` preflight and its write run both perform: it refuses unless
  both consent hooks are demonstrably registered on a matcher that covers `Bash` and the
  `@playwright/cli` manifest of the `playwright-cli` on `PATH` names exactly the measured version
  — a version the package declares, not a verified binary. The check runs only when the helper
  runs: the gate judges `open` by the shape of the run config it names and never reads the
  installed version, so a run config of that shape written another way, or a `playwright-cli`
  installed or put ahead on `PATH` after the helper ran, runs unmeasured. The check never runs the binary, so a
  version the binary would print about itself counts for nothing. It reads the
  `node_modules/@playwright/cli/package.json` beside the `playwright-cli` found on `PATH` first,
  on every platform, so a wrapper script in a directory that holds that manifest at the measured
  version passes: the check vouches for the manifest beside the wrapper, not for what the wrapper
  runs, nor for a function or alias named `playwright-cli` that the shell already has. Any other
  wrapper script outside the package fails it: with no `package.json` in the
  directory of its resolved path or the three above it, it resolves to no manifest, and the refusal adds the remedy of putting the
  directory npm installs `playwright-cli` into first on `PATH`; when a `package.json` sits there,
  that manifest answers instead — as another package, or as one the check cannot judge — and the
  refusal names only the install command, though the `PATH` order still has to change. A `PATH`
  whose empty or relative entry comes before or holds `playwright-cli` is refused too, because the
  shell reads that entry against the working directory of each call. A later CLI can change the
  meaning of an existing flag, or rename or ignore a fence the run config relies on —
  `network.allowedOrigins`, `browser.isolated`, the three launch arguments
  (`--proxy-server`, `--proxy-bypass-list` with `<-loopback>`, `--host-resolver-rules` with
  `^NOTFOUND`) — and every gate check still passes while that
  browser-side fence is gone. A later Chrome can do the same to the three switches the network
  fence is made of, and request interception is then what is left for the requests it sees.
  The configuration channels are judged only as far as the gate
  knows them — the `PLAYWRIGHT_MCP_*` launch variables,
  `PLAYWRIGHT_DISABLE_SERVICE_WORKER_NETWORK`, `PLAYWRIGHT_MCP_` and `PWTEST_` text in
  a command, and the global `cli.config.json` — so a new environment or config channel of a
  later CLI is unjudged.
- **The permission mode is the host's report, and the gate cannot tell a person from a
  program.** Auto mode was measured once, on Claude Code 2.1.293 in the desktop app: the gate's
  `ask` reached the user. How the host resolves a hook `ask` in a headless `-p` run, with or
  without `--permission-prompt-tool`, in an SDK host with a `canUseTool` callback, and under
  bypass permissions or `dontAsk` was not measured. Under the last two the gate itself denies a
  remote origin outside a policy and, while a policy is present, every origin it does not name;
  without a policy it still asks for a loopback origin there. A run in the default, Accept edits,
  Plan or Auto mode whose prompts a program answers counts as able to answer, and that program
  decides every origin the policy does not name, so an unattended run that relies on the policy
  as its whole allowlist belongs in `dontAsk` or bypass permissions. The live eval runs in policy
  mode precisely so it never depends on a prompt.
- **"Asked again at every browser start" assumes that no stored choice answers a later hook
  `ask`.** Claude Code's hook documentation says an `ask` forces a permission prompt; whether a
  persistent choice in the host dialog or a `Bash(playwright-cli:*)` allow rule satisfies a later
  hook `ask` was not measured.
- **The model can still grant itself a policy.** Under bypass permissions a session can write
  the `env` block of `~/.claude/settings.json`, and in Auto mode only the classifier judges that
  write. The next session starts with it; whether the host also applies an edited block to the
  running session was not measured. Pinning the launch-time policy in the Session Control record
  would be a schema change and is left to a separate change.
- **A session that cannot show the prompt may boot a whole runtime before it is refused.** The preflight
  cannot see the permission mode, so under bypass permissions or
  `dontAsk` a policy that does not name the run's origin is answered `consent` with a stderr
  note, the runtime starts, and `open` is denied. The skill stops before booting when it sees
  that note in such a session; nothing enforces it.
- **A deployed app's API or identity origin has no network-only role without a policy.** It is
  passed as one more `--origin`, asked in the same prompt and never navigated to by the skill,
  but the gate would admit a navigation to it.
- **Only the `browser` driver is gated.** The other drivers of `/zensu:verify-feature` (`api`,
  `cli`, `library`, `async`, `iac`, `mobile`, `desktop`, `custom`) run the worktree's own build on
  run-owned local resources, bounded by the skill's rules, the host's own permission prompts and
  the per-app or per-device grants of the host's computer-use and simulator tools. No hook judges
  them, and how the host resolves those prompts in auto mode or a headless run is unverified.
  Teardown is the mechanical part: `skills/verify-feature/scripts/verify-run-resources.js`
  records every device, supervised process, emulator serial, cluster, container and `tmux`
  socket a driver starts, and acts only on recorded entries. A simulator must still carry the
  run's name, a process is stopped through the supervisor's lease or after a command-line check,
  and an emulator is only stopped through its supervised process, never killed by its serial.
  A container, a `tmux` socket and a `kind` cluster are removed by the run-prefixed name that was
  checked when it was recorded, with no second check. A resource started outside the helper is
  outside its reach.

`tests/structure/test-verify-consent.sh` drives the pair against a real Session Control session
and pins the matcher, the memory, the floor, the command set and the skill wording.

## Verify-Auth Read Guard

`hooks/pre-verify-auth-guard.sh`, dispatched in-process as `verify-auth-guard` on every tool
(matcher `.*`) (`hooks/lib/verify-auth-guard-v1.js`). A signed-in `/zensu:verify-feature` run
keeps its browser state in `.zensu/verify-feature-runs/<run>/auth/` from the login until the
consent recorder consumes it at `open` or the cleanup discards it; this guard keeps the model's
file, search and shell tools, and every other tool, out of that directory. It reads text, not
the file system's real layout.
Its deny starts `Zensu verify-auth guard:`, names the path it reached with control bytes masked,
and tells the model not to retry through another tool, path spelling or command.

**What it denies.**

- A `Read`, `Edit`, `Write`, `MultiEdit` or `NotebookEdit` whose path — as written, joined to
  the payload's working directory, normalized, or resolved through symlinks — lies inside a
  run's `auth/` directory. Letter case and backslashes are folded and `..` segments resolved. A
  path that starts with two slashes or backslashes, a network or device path, is read as written
  and never resolved, so the guard does not reach a network host.
- A `Grep` or `Glob` whose root lies inside one, or whose root plus pattern can reach one: a
  pattern without a `/` matches at any depth, and `**` at or above a run directory reaches every
  directory below it. A `Grep` without a `glob` searches its whole root.
- A `Bash` or `PowerShell` command whose text names such a path in a spelling the shell joins —
  quotes and backslashes removed, line continuations joined, PowerShell backticks and string
  concatenation undone — or that names a runs directory and `storage-state` together. The text is
  split into words as a POSIX shell splits it, so a quoted space or `;` stays inside its path.
- For every tool above, the segment after a run's own directory is the `auth` position, and it
  counts as `auth` whenever it is not plainly something else. A plain name counts when it is
  `auth` once trailing dots and spaces are dropped, as Windows drops them. A glob of `*`, `?` and
  brackets counts unless its literal head or tail rules `auth` out, so `*.png` passes while `*h`
  and `[a]uth` do not. Everything else counts without being expanded: a class such as
  `[[:alpha:]]`, a brace, a group, a negation, a `$` or a backtick. A segment that can stand for
  `..` or for no directory at all — a brace, a group, an expansion, a dot glob such as `.?` —
  makes every later segment a candidate, and so does `**` when a `..` follows it.
- A `playwright-cli` call whose command names a run directory but no `zensu-verify` session, so
  a signed-in run config never opens on a session the consent gate does not judge. A token that
  holds `$`, `*`, `?`, `[`, `{`, `}` or `~` counts as the CLI by the consent gate's name test, so
  a glob path to a run's `playwright-cli.json` passes and a name after a `${` opener counts
  however it continues; a path into the `@playwright/cli` package counts too. The spellings this
  line cannot read are left to the consent gate and named under the residuals below. The deny
  names the Grep tool and a commit message file for text that only mentions the CLI beside a run
  directory.
- Any other tool — an MCP server's tool, `WebFetch`, `LSP`, `Artifact`, an agent or task
  prompt — whose payload names `verify-feature-runs` and whose input holds a string, a key
  included, that spells a path inside a run's `auth/` directory, read word by word as shell text
  and as one literal path joined to the payload's working directory. That reading is literal: a
  segment at the `auth` position counts only when it is `auth` once trailing dots and spaces and
  an NTFS stream suffix are dropped, or when it carries a glob, `%`, `$`, a backtick or a brace,
  so prose with punctuation after a run path passes; it resolves no link and touches no file. A
  runs directory and `storage-state` named together deny only in a command-shaped field
  (`command`, `cmd`, `script`, `code`, `shell` and their spellings), never in a prompt, a plan or
  a message. An input nested deeper than 32 levels or holding more than 4096 strings is refused
  unread.
- A payload the dispatcher could not parse, when it names `verify-feature-runs`.

**What passes.** The run directory itself, its run config and its `browser/` output, the
run-config helper call, `--discard-state` included, every browser call on a `zensu-verify`
session, and the cleanup's `rm -rf` of the run directory, because none of them names the
`auth/` directory.

**Fault direction.** The check fails open like the other dispatched checks, but a payload that
names `verify-feature-runs` is refused when its decision module is absent, a symlink or broken,
and the entry point's fallback without `node` refuses such a payload too. The run-config helper
refuses `--login-recipe` unless `hooks/hooks.json` registers the guard on a matcher that covers
every tool, which the helper probes with the nine tools above, an MCP tool name, `Agent`,
`WebFetch`, `TodoWrite`, `LSP` and a name no host defines, so a registration that lists tools
reads as unregistered while a pattern that excludes one single tool is not detected, and the
`verify-feature` row of `/zensu:doctor` names an unregistered guard, a missing guard file and a
symlinked or unloadable guard module.

**No escape and no config flag**, deliberately, as for §Plugin-Data Guard.

**Residuals, named rather than implied.**

- **It is textual.** A path assembled at run time — a variable, a substitution, a file list — a
  command run from inside the run directory that names `auth/` relatively, and a recursive
  command started at or above the run directory, such as a `grep -r`, `cp -r` or `tar` of the
  run directory itself, are not judged. A recursive search from the project root relies on the
  auth directory's `.gitignore` of `*`, which ripgrep honours inside a git work tree. A copy of a
  signed-in run config placed outside a run directory is not judged either, and neither is a
  runs directory whose own name is a glob or an expansion, such as `.zensu/verify-*-runs`,
  because the guard reads only a payload that names `verify-feature-runs`. For the same reason
  shell text that reaches `auth/` through a symlink the model created to a runs directory or a run
  directory, and, on Windows, through an 8.3 short name such as `VERIFY~1`, is not judged; the file
  tools resolve a symlink, the 8.3 case is unverified.
- **The session rule reads fewer spellings than the consent gate.** Four words name the CLI to
  the consent gate, which refuses the call with `RUN_DIR_OFF_SESSION`, and not to this rule: a
  backtick substitution right after the bare name and zsh's leading `=` (`=playwright-cli`),
  because its expansion test acts only on `$`, `*`, `?`, `[`, `{`, `}` and `~`; a `$(…)`
  substitution that trims a longer name back to the CLI's, because it splits the command at
  parentheses; and a `${…}` expansion that does the same inside double quotes, because it hides
  the braces there.
- **Prose is judged as text.** A tool input outside the nine field-precise tools is read string
  by string, so a plan, a prompt or a message that spells a path inside a run's `auth/` directory
  is refused like a file read, a template such as `<run>/auth/` included; name that directory
  without its full path. One that only names both words, or a run path outside `auth/`, passes.
  Such an input resolves no link, so a symlink alias of a run directory in it is not judged.
- **Hooks switched off host-side judge nothing.** The run-config helper refuses `--login-recipe`
  while `hooks/hooks.json` does not register the guard, but no check observes that the host runs
  it.
- **Conservative false positives.** `**` at or above a run directory is denied even where the
  rest of the pattern could not reach `auth/`, and so is a segment at the `auth` position that is
  neither a plain name nor a glob whose head or tail rules `auth` out, such as `{a,b}.png` or
  `$NAME`. PowerShell text is also read with its whitespace removed, so an argument such as
  `$dest` written right after a file directly below a run directory joins that file's name and
  is denied.
- **Same user, no isolation.** Every process the model's shell starts runs as the user the
  browser runs as and can read the file. The guard closes the accidental and the injected "read
  the state file" routes, not a determined actor; isolation at the operating-system level is out
  of scope.
- **Windows is unverified** end to end; PowerShell text is read through the same `spellings()`
  the browser consent gate reads.

## Missing Workflow Baseline

The `.*` capability gate (`hooks/pre-reviewer-capability-gate.sh`) revalidates the session's
workflow document before any capability decision, and denies when it is gone. That is
deliberate and unchanged: a deleted document must never be read as *no chain was ever
active*, or deleting one file would release an armed review chain. Because the hook matches
every tool, the deny costs the session everything — Edit, Write, Bash, subagents.

What changed is that the state is **named and repairable** instead of a permanent wedge. The
cause is ordinary: a git worktree deleted and re-created loses the document, because
`.zensu/state/` is never committed (it belongs in `.gitignore`; Zensu writes no ignore rule
for it), and a compaction continues the SAME session rather than
minting a new one.

- **The deny names the cause and, for the main thread, the command** — `/zensu:adopt-session`
  for the diagnosis and `/zensu:adopt-session --confirm` to rebuild — instead of the generic
  `immutable context revalidation failed`, which is accurate and names no way out. Both
  commands stay reachable on macOS and Linux through the Bash tool, because the Bash recognizer
  admits them in every bind failure, but for the main thread only — so a reviewer, an evidence worker or a neutral
  child gets the cause and is told to report it to the main thread rather than retry.
- **Only a clean `ENOENT` is named that way.** A document that is present but unsafe or
  unreadable keeps the generic wording: something is at that path, and offering a rebuild
  there would tell the user to build over the evidence.
- **The Stop hook still BLOCKS** and names the same command. It does not release: nothing
  proves completion, and the release would be a claim the plugin cannot make.
- **`/zensu:doctor` reports it.** Before this, `stateBlock` only judged the documents that
  exist and never asked whether the bound session's own was among them, so a report came back
  fully green over a session in which every tool was being denied.
- **`SessionStart` heals it on its own** at the next resume or compaction, on `ENOENT` only,
  writing the same `BASELINE_REBUILT` provenance entry the confirmed repair writes — and it
  SAYS so, on the `additionalContext` it already emits, so the first reply after an automatic
  heal can tell the user what was lost instead of waiting to be asked. That notice is
  model-facing, so it supplements the doctor row below and never replaces it.
- **`/zensu:doctor` renders that provenance entry afterwards.** Once the document is present
  again, nothing else in the report distinguishes a rebuilt one from a healthy one, so the
  own-document verdict carries a `⚠️ state: this session's workflow document was REBUILT` row
  naming the entry count, its timestamp and the state that was repaired. Before that row the
  entry was reserved and read by guards, but no runtime surface ever showed it to a user.

Rebuilding is a **loss, not a restore**: a review chain that was live when the document
vanished is gone, and the rebuilt baseline reads *never active*. That is why the report lists
the session-state files that survived, and why it records **no** bypass-ledger entry — it
escaped no gate, because the document a gate would have read was already gone. See
[Session Control](session-control.md#unbindable-sessions) for the full account.

**Neither writer path is user-consented, and this document said otherwise for one release.**
The adopt path requires the literal `--confirm` in argv, which is a token the model supplies
to itself — prose-backed, not consent-backed, exactly as `--autopilot-release`'s flag is — and
since every hook adopts a compatible-schema record automatically on a failed bind, the
ordinary adoption path carries no consent step at all: provenance (the `RUNTIME_ADOPTED`
history entry and the superseded record) and schema equality are the controls. The
`SessionStart` self-heal above requires no token at all. What IS prose-backed on the manual
path: `skills/adopt-session/SKILL.md` tells the model to ask the user and wait before
`--confirm` on the two uses that lose or override something — the workflow-baseline
rebuild on an `already-served` record whose baseline is missing, and an `opted-out`
refusal, where the operator switched the automatic path off — and to run it directly for
every other refusal. That is an instruction, not a gate. Do not restate the writer as
gated on `--confirm`: that sentence contradicted the `SessionStart` bullet four lines above it.

## Vanished Recorded Project Root

The ordinary shape after `git worktree remove`: the Session Control record is readable, this
installation may serve it, and the directory it records as `project_root` is gone.
`readOrphanedProjectRootContext` waives exactly that one existence check, so reads other than a
`zensu` CLI call, whose gate binds before it classifies, and the read-only diagnostics keep
working — while `Edit`, `Write` and `MultiEdit` deny, and so does a
Bash write the source-write gate can attribute while that opt-in gate is on and no usable `CLAUDE_PROJECT_DIR` remains, because the workflow document lived under
that root and no write can be attributed to a project that is not there. It IS a relaxable bind failure, and the table in
[Session Control](session-control.md#unbindable-sessions) carries the per-gate roster.

Re-creating the directory by hand does not repair it, and that is the trap this remedy exists
for. `adoptionWorkflowStatePath` joins `.zensu/state/tdd-phase-<session key>.json` onto the
recorded root, so an empty re-created directory moves the session into a SECOND wedge:
`revalidateWorkflowState` then throws on the `.*` matcher and every tool denies with
`activated workflow CAS state is missing` (§Missing Workflow Baseline).

```bash
# read-only report
CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-session-adopt.sh" --restore-root
# re-creates the root AND rebuilds the baseline
CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-session-adopt.sh" --restore-root --confirm
```

Rendered in full because the recognizer admits only `bash <script in the executing
installation>`: a bare script name is refused, so the short form would be a spelling
nobody can run. `/zensu:adopt-session --restore-root` is the slash equivalent.

`/zensu:adopt-session --restore-root` reports the verdict and writes nothing; adding
`--confirm` performs both halves in one run. **The path comes only from the record.**
No argument names a directory anywhere in this mode, and neither literal it accepts takes a
value, so the anchor never moves and the source-write gate, whenever it is opted in, compares
against exactly the root it compared against before. Creating a directory at a path the record already names restores the
authority the session already had and adds none.

**The session it repairs comes from the environment, and the Bash gate is what keeps a foreign one
out.** `zensu-session-adopt.sh` hands `CLAUDE_CODE_SESSION_ID` to the report module, and nothing in
the core compares it with the session the calling process belongs to. The rebind check of the
source-write gate, which runs whatever `hooks.bashWriteGate` says, refuses a command that sets
that name or one of the report module's own `ZADOPT_*` inputs, on the command line or inside
literal code handed to a shell, `eval` or `trap` (§Source-Write Gate). It reads the command text
of the Bash and PowerShell tools, so code built at run time, a script file, a pipe into a shell,
interpreter code and a command run through a tool the gate is not registered on, such as a
main-thread `Monitor` command, still pass: the check prevents accidents and is not a sandbox.

**Carried from the record is not the same as bounded, and only the first is true.** This is the
one write class whose destination is an arbitrary absolute path: it is **not bounded by location**
— not to `$HOME`, not to a git repository, not away from a child of the filesystem root — and
the private records directory bounds *which record is read*, never where the directory lands.
What is bounded is the DEPTH: at most `RESTORE_MAX_MISSING_COMPONENTS` components below a
nearest-existing ancestor the ladder proved to be a real, canonical, link-free directory, with
each created component re-verified by realpath. The bound is named by its constant rather than
spelled as a number, because a numeral in prose beside the symbol that owns it is a second copy
nothing recomputes. A location allowlist was weighed and refused: it would admit
the ordinary case and reject legitimate roots under `/opt`, `/srv` or `/Volumes`, and it would
be a policy invented at the boundary instead of derived from the record. The barrier is the one
every other write class rests on — write access to the private records directory. What authoring
a record already confers is the CHOICE of destination: the path comes from the record and from
nowhere else, so this write adds no target a record author could not already name. What it adds
is the ACT of creating a directory outside the store, which write access to the store does not
itself perform — narrowed by the depth bound and the ancestor-permission rule, never removed.

Seven refusals, each naming which condition failed: `record-unreadable`,
`plugin-data-mismatch`, `not-served-by-executing-runtime`, `root-present`,
`unsafe-ancestor`, `unsafe-ancestor-ownership`, `too-many-missing-components`. The nearest
existing ancestor must be a real directory that is its own realpath and not a symlink, it
must not be writable by users other than its owner unless it is sticky, and at most
`RESTORE_MAX_MISSING_COMPONENTS` components may be missing below it — a record pointing
into a tree that is mostly gone is not a recycled worktree. The permission rule is its own
refusal because its remedy is its own: the tree is intact, so a `chmod` fixes it when you own it,
and a move when you do not — where `unsafe-ancestor` means the tree changed under the record. The
refusal carries one reason for two causes, so every carrier of it names both arms: the directory
is owned by another user, or you own it and it is group- or other-writable without the sticky bit.

**It restores the ANCHOR, not the work.** The directory comes back empty, it is not a git
worktree, and the chain that lived there is gone rather than restored; the rebuilt baseline
reads "never active", because that is all a fresh baseline can say. Both reports state this
before and after `--confirm`.
That is what this command PLANTS,
and it is a forecast rather than a report: when another run wins the race and creates the directory first, this run never saw the contents and says so instead. `/zensu:doctor` probes the recorded root afterwards and states what is there now. If the directory was moved rather than deleted, moving it back
is the better repair. Provenance is a `PROJECT_ROOT_RESTORED` workflow history entry, which
`zensu-log.sh --phase` and both phase writers reserve; it records no bypass-ledger entry,
because no gate was escaped.

**Order matters when the lineage is also broken.** `restoreRootVerdict` requires this
installation to SERVE the record, so a session that is ALSO an incompatible runtime must run
`/zensu:adopt-session --confirm` first and only then `--restore-root --confirm`.
`tests/structure/test-restore-project-root.sh` pins every refusal, the read-only contract and
the end-to-end repair.

## Vanished Working Directory

A session can outlive the directory it was working in; a git worktree removed after its pull
request merged is the ordinary way. The Session Control record still binds, its recorded
project root still exists, and the host keeps reporting the deleted directory as the
PreToolUse `cwd`. The `.*` capability gate (`hooks/pre-reviewer-capability-gate.sh`) used to
canonicalize that `cwd` while revalidating the binding, so it denied every tool call except the
two recognized commands above (which Windows does not admit either) with `immutable context revalidation failed: PreToolUse cwd does
not exist` — a message that names no cause and no remedy, over a value the main thread never
uses.

It is **not a bind failure** and not a third relaxable state (see
[Session Control](session-control.md#unbindable-sessions)). The `cwd` is a per-call input, and
only a path rule consumes it — to resolve a relative tool input, or as the traversal root of a
`Grep`/`Glob` that names no path:

- **The main thread** returns before any path rule runs, so a vanished `cwd` does not deny it.
- **An evidence worker** resolves its leased paths against the recorded project root, so its
  verdict is decided by its lease and is the same with or without the directory.
- **A reviewer, a PLM subagent and a neutral child** resolve paths against it, so they are still
  denied — with a reason that names their profile and the unusable working directory, and tells
  them to report to the main thread rather than retry. A reviewer and a PLM subagent can do
  that: their `SubagentHandback` report and their `StructuredOutput` result resolve no path
  and are decided before the `cwd` is examined. A neutral child's handback still passes that resolution and is denied with the
  rest.

Nothing else is relaxed. The binding, the recorded project root, the runtime digest and the
workflow document are revalidated for every principal BEFORE the `cwd` is looked at, so a
vanished `cwd` never masks one of those denies — a deleted workflow document still gets the
named deny of §Missing Workflow Baseline. Re-creating the directory, or changing to one that
exists, is needed only before a subagent is spawned again.
`tests/structure/test-vanished-session-cwd.sh` pins these verdicts and, for every `PreToolUse`
registration in `hooks/hooks.json`, that a vanished `cwd` never makes a verdict stricter than
the same call with an existing one.

## TDD Phase Gate

Unlike prompt-based TDD ("please write tests first"), the `/zensu:build` workflow **structurally prevents** violations via a PreToolUse FSM gate on Edit/Write/MultiEdit:

- **Phase declaration.** Before any edit, the main agent declares the current TDD phase through the top-level Skill command template `CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" bash "${CLAUDE_PLUGIN_ROOT}/hooks/lib/zensu-log.sh" --phase <PHASE> --step <step_id>`. Claude renders both native plugin placeholders in top-level Skill/Agent content. The helper then uses the host-exposed `CLAUDE_CODE_SESSION_ID` only inside that Bash process to validate the exact immutable record and derive its internal selectors; it never trusts an ambient plugin-private selector. Valid phases: `RED_WRITE`, `RED_RUN`, `RED_FAIL`, `IMPL`, `GREEN_RUN`, `GREEN_PASS`, `REFACTOR`.
- **Gate enforcement.** The PreToolUse hook (`pre-edit-tdd-reminder.sh`) blocks edits whose declared phase violates FSM transitions. In particular, `IMPL` requires a prior `RED_FAIL` marker for the **same step** — there is no path to production code without a failing test on record.
- **State.** Phase markers persist at `.zensu/state/tdd-phase-<scv1-session-key>.json`. Every atomic mutation increments the record revision, and each step's history remains auditable from the file.
- **Activation.** Phase 0 of the skill calls `zensu-log.sh --tdd-begin`, which sets a per-session chain-state `active` flag. Given a valid SessionStart baseline, the TDD gate enforces **only** while that flag is set; a valid inactive baseline passes through. A missing, malformed, or unreadable mandatory baseline is an integrity failure and fails closed in Session Control plus the edit/Stop guards. (Pre-0.4.0 this keyed on `CLAUDE_AGENT_TYPE=zensu:tdd-manager`.) Bypass via `ZENSU_TDD_GATE=off` for legitimate non-TDD edits explicitly authorized by the user. The strict gate described above is **opt-in**: `hooks.tddImplementation` defaults to `false`, so out of the box the workflow runs in **vanilla mode** — the gate passes through and the RED→GREEN ceremony is dropped while the evidence audits and review chain stay enforced. Set `hooks.tddImplementation:true` to enforce the strict RED→GREEN gate (see the Hook Opt-Out table). Two ranks sit above that flag at `--tdd-begin`: the session choice recorded by `/zensu:tdd-mode` and, below it, a caller's own `--tdd-mode strict` default (a specification carrying a single `TDD-MODE: strict` line) — full precedence in [Configuration](configuration.md#hook-opt-out). The second of those is **escalation-only** — `strict` is the only value it accepts, so lowering the discipline stays the session choice. Choosing vanilla through that session choice is a MODE choice, not a gate escape, so it records no bypass-ledger entry; `ZENSU_TDD_GATE=off` remains the only escape and still does.

Additional features: dependency graph for independent-step sequencing, 3-retry IMPL escalation on GREEN-fail with progressive context, completeness audit (mtime discipline + edit landing + build verification), real-time progress log at `.zensu/logs/`.

## Requirements-Table Gate

`--tdd-complete` carries two preconditions, and both are refusals rather than reminders. The
first is the Phase 6 step 5b edit-landing receipt. The second is this one: the session's Zensu
plan must carry a usable `## Requirements` table.

- **Why it is a gate.** [`/zensu:converge`](../skills/converge/SKILL.md) anchors its flow-back
  audit on that table; without one it takes its documented legacy stop and reports nothing. In
  [`/zensu:autopilot`](../skills/autopilot/SKILL.md) the CONVERGE stage is the only edge into
  `OPEN_PR`, so a missing table turns a mandatory gate into a clean-looking no-op. Prose asked
  for the table and the only check was the warning-level Phase 6 step 6c, which skips silently
  when it is absent.
- **The rule**, implemented once in `hooks/lib/zensu-plan-requirements.sh`: a `## Requirements`
  heading, plus at least one `AC-###`/`FR-###` row whose Requirement cell survives removing
  every `{...}` placeholder group. A row that merely quotes braces counts; a row that is still
  the template's `{curly}` placeholder does not. Deprecated rows count — the never-recycle rule
  keeps them. The Requirement column is located from the table's header row, so a repo override
  that re-orders the columns is judged correctly. This is **stricter than converge**, not
  identical to it: converge's own check is its Phase 0 step 2 legacy stop, which keys on the
  table being *absent*, and its coverage audit EXCLUDES deprecated rows that count here. A plan
  this gate passes is not automatically one converge can audit in full.
- **Which plan.** `--plan <path>` when the skill passes it (it does), else derived from the
  edit-landing receipt's record of the run log it audited: `.zensu/logs/<stem>.log` names
  `.zensu/plans/<stem>.md`. Both channels are bounded to this session: the derived `log` must
  resolve inside the project's own `.zensu/logs/`, and an explicit `--plan` must resolve inside
  `.zensu/plans/` and carry the same stem the derivation would — so neither can be pointed at a file outside
  the project. The stale-plan half is weaker and worth stating exactly: the derived channel binds
  THIS session's receipt, and that receipt is an ordinary file the session can rewrite through a
  Bash redirect, which no gate covers — so the anchoring is only as strong as the receipt. It
  buys nothing an attacker wants anyway: a model that wanted to defeat this gate would simply
  fill the table. With no derivable stem the flag is refused rather than
  accepted on the directory bound alone — except when `ZENSU_EDIT_LANDING_GATE=off` is what
  removed the receipt, where the bound is dropped and disclosed instead (see the scope-gap
  bullet below). A `.zensu/plans` or `.zensu/logs` that is itself a symlink is refused
  rather than resolved through, and every root in the verb comes from
  `zensu_resolve_project_dir` — which is also what `CLAUDE_PROJECT_DIR` is normalized to for
  every `--*` verb before any verb body runs, so the two cannot diverge. An explicit `--plan` that
  names nothing refuses; a derived path that is not there does not, because nothing was asserted
  — but the gate then prints `REQUIREMENTS GATE UNRESOLVED` rather than passing silently, so
  "the table passed" and "no table was checked" never read the same.
- **Refusal wording is typed.** A missing or placeholder-only table refuses as a verdict about
  the plan (the lister's exits 3 and 4). A plan whose code fence never closes does not parse
  (exit 5), so no table in it can be read: it refuses with "does not parse" and asks for the open
  fence to be closed. An unreadable path, a usage error, or a missing library refuses with "could
  not judge the plan" instead — a load fault must never be reported as a judged table.
- **An active acceptance criterion, for a standalone chain.** Once the table is usable, a
  standalone chain's plan must also carry at least one active `AC-###` row, read through the
  acceptance gate's own criterion reader, or `--tdd-complete` refuses and names the remedy: add
  one `AC-###` row per acceptance criterion, preferring criteria this environment can observe; a
  criterion only a person can check keeps its active `AC-###` row and, with the user's consent,
  also gets a row in the plan's `## Manual Acceptance` table. Without it the acceptance gate would
  refuse the chain as `no-criteria` at the terminus, after the review, when adding a criterion is
  no longer the agent's job. An Autopilot-bound chain is exempt, because its plan approval already
  refuses such a plan (`PLAN_CRITERIA_UNUSABLE`). The check shares this gate's scope and its
  switch, and it follows the acceptance gate's own mode as the terminus does:
  `evidence.acceptanceGate: advisory` turns the refusal into an
  `ACCEPTANCE CRITERIA — advisory, not blocking` notice, and `ZENSU_ACCEPTANCE_GATE=off` skips it.
  A plan that lists one `AC-###` id on two active rows is refused the same way, because one record
  would answer for two criteria; the terminus reads such a plan as `unresolved`.
- **Scope.** A non-empty change set. That is NARROWER than the receipt gate above it, which
  multi-repo stage 1 also arms on a logged claim, so a zero-change chain whose work landed in
  another repository is gated there and not here. A chain that changed nothing has no plan
  claim to check. Both preconditions take the change count from the
  helper the unqualified `--chain-done` uses, so they share its reading of git. A host without
  `git`, a project root git reports as outside any work tree, and a repository whose HEAD names
  no commit yet cannot be evaluated and count as no change. Any other git failure — a
  `safe.directory` "dubious ownership" refusal, a HEAD lookup git aborts, a listing that fails —
  refuses `--tdd-complete` with exit 1 before either precondition runs, because a count git
  could not produce is not zero changes; the refusal names `git diff --name-only HEAD` as the
  way to see git's error. Only with both `ZENSU_EDIT_LANDING_GATE=off` and
  `ZENSU_REQUIREMENTS_GATE=off` does the verb complete over such a failure, and it then records
  both escapes in the bypass ledger. **Known gap, stated rather than
  implied:** a bound Autopilot chain that produced zero file changes therefore passes this gate
  untested, still travels its return stage into CONVERGE — the only edge into `OPEN_PR` — and
  converge then mtime-resolves the plan Phase 2 wrote anyway and takes its legacy stop. "The
  CONVERGE stage is the only edge into OPEN_PR" must not be read as "that edge is now covered".
- **Two further scope gaps, named rather than implied.** The change set is the WORKTREE against
  `HEAD` — there is no baseline range — so a chain that COMMITTED its work mid-run measures zero
  changes and THIS gate skips, silently and without even the `REQUIREMENTS GATE UNRESOLVED`
  line. Say this gate rather than both: since multi-repo stage 1 the receipt gate also arms on a
  logged claim, and the shipped invocation always passes `--plan`, so the committed generation's
  run log still arms it. The sibling edit-landing library does carry a `--baseline` range for exactly that case;
  this verb does not. And `ZENSU_EDIT_LANDING_GATE=off` leaves no receipt, so no run-log stem can
  be derived: the explicit `--plan` then keeps only its plans-directory bound and says so on
  stderr (`REQUIREMENTS GATE STEM UNCHECKED`) rather than refusing, because refusing would make
  that documented exemption unusable for the shipped invocation, which always passes `--plan`.
- **Bypass** with `ZENSU_REQUIREMENTS_GATE=off`, which is deliberately a separate switch from
  `ZENSU_EDIT_LANDING_GATE=off` — exempting a session from one must not disarm the other, and
  the two gates share one change-set computation precisely so neither inherits the other's
  switch. Both escapes are recorded in the per-session bypass ledger.

## Review Packet Gate

Every reviewer of one `/zensu:build` review round reads one canonical evidence packet, and the
consume-mode review does not advance the chain without a substantive primary judge report when
step 4b requires one. Two helpers and the post-review hook carry it.

- **The packet.** `hooks/lib/review-packet-v1.js create --root <project root> --session <key>
  --input <json> [--baseline <sha>] [--work-tree <dir>]` refuses unless the session's chain is active,
  implementation-complete and not yet closed. It runs `zensu-edit-landing.sh --check-receipt
  --allow-unclean`, so a receipt the tree has outgrown is refused with the audit command to run,
  while a receipt that records unlanded, pending or unverified claims is carried rather than
  cleared: a bare `<step> WIRED` entry the audit graded counts as an unverified claim, and a
  receipt whose latest audit did not complete is carried with `audit=incomplete` on its receipt
  line. Two generations need no receipt. A chain whose bypass ledger records
  `ZENSU_EDIT_LANDING_GATE`, or a `create` call made with that switch set to `off`, gets the
  receipt line `escaped (…)`. A deferred review the Stop hook adopted and that holds no receipt
  gets `none (not run — …)`; one that holds a receipt is checked like any other chain. It takes
  `changed_files` from the canonical change set (a project outside git lists them in the input
  and gets a content snapshot instead), binds the tree with the evidence runner's fingerprint, and
  renders the seven model-written fields as indented blocks, so no field line can forge the
  `REVIEW PACKET v1` or `END REVIEW PACKET v1` boundary. The change set lists untracked files
  without the user's global excludes file, as the edit-landing audit does, so a file only that
  file ignores is still reviewed. It leaves out the plugin's own workflow artifacts under any
  `.zensu` directory (state, logs, plans, review inputs, verification runs and the hook-event
  log) and nothing else there, so an edit to the project's Zensu configuration is reviewed too.
  With a receipt, the change set is taken
  against the baseline the edit-landing audit recorded, and a `--baseline` that differs from it is
  refused; the `change_set:` line names where the baseline came from (`baseline_source=receipt`,
  `argument` or `none`). A chain that works in an Autopilot worktree below the anchor is reviewed
  in that tree: with a receipt the packet takes the work tree the audit graded and refuses a
  `--work-tree` naming another one, without one it takes a `--work-tree` the audit's topology
  check accepts, and every listed path carries the work tree's location below the anchor as a
  prefix, with a `work_tree:` line naming the measured tree. A tree the fingerprint cannot measure, such as one with more than 20000
  untracked files, is bound by its reason and shown as `tree=unverified (<reason>)`. The
  model-written fields may take 192 KiB together (`shorten its summaries` otherwise) and the
  changed-file list 1 MiB (`review a change this large in smaller chains`), so a large change set
  never reads as long summaries. The block carries a receipt line derived from the receipt bytes
  and is stored under the round's review number in `.zensu/state/review-gate-<key>/`; `show`
  prints it again. An unchanged block keeps its creation time, and a changed one replaces it.
  After a successful `create` the command removes its `--input` file when that file lies in a
  `.zensu/reviews/` directory of the project, because the input carries model-written summaries
  and `.zensu/` is often committed; `finding-verify-v1.js --input` does the same with the findings
  file it graded. An input elsewhere, or one that failed to parse, is left in place.
- **The records.** On every `zensu:review-aspect`, `zensu:review-judge` and `zensu-review-*`
  completion of an implementation-complete chain, `post-review-tdd-delegate.sh` records the
  round, the role (a primary or a second judge run, by the `judge_run: second` last line), the
  report heading, the digest of the one packet block in the prompt and, for a primary judge, whether
  its report is substantive: status `completed`, a `## Aspect: judge` heading with a `JUDGE-<n>`
  finding or `- (no findings)`, and no line starting with `REVIEW PACKET INVALID`. The report is
  read from `handbackReport.text` when the reviewer delivered it through `SubagentHandback`,
  otherwise from the text content. A run whose block differs from the canonical one gets advice
  at once, naming the first differing line. A reviewer the host launches in the background, as
  the Claude desktop app does with every subagent, answers with status `async_launched` and no
  report: that launch is recorded with its agent id and its packet digest, counts as no run and
  never as a failed judge, and the reviewer's hand-back, or outside auto mode its completion
  notification, which `user-prompt-review-handback.sh` passes to the hook, completes it with the
  report the frame or the notification's `<result>` carries. A notification completes a launch
  only with status `completed` and a result that is not one of the host's two hand-back stubs,
  and the gate decodes the `&lt;`, `&gt;` and `&amp;` the host writes there. A second completion
  for the same agent is ignored.
- **The consume refusal.** Before the hook claims a review ticket it refuses, with the ticket
  left unconsumed and the cause and remedy in `additionalContext`, when the round has no
  canonical packet, when the consume prompt's block is missing, duplicated or differs, when the
  tree, the change set or the receipt changed after `create` (for a packet that recorded no
  receipt, when an audit wrote one after `create`), when the latest run of a recorded
  reviewer saw another block or completed before the block was created, when no recorded reviewer
  reported on the block at all, or when `hooks.reviewJudge` is on, the review is the first one or
  the panel is `full`, and no primary judge run returned a substantive report on the block after
  it was created. A second judge run never stands in. Two failed primary runs on one block turn
  the remedy into a stop: keep both results and report the chain as pending. A consume report
  that starts a line with `REVIEW PACKET INVALID` is refused whatever the packet state. Every
  remedy names the full `node <plugin root>/hooks/lib/review-packet-v1.js show` or `create`
  command with the project root and the session key, and the seven fields a `create` input holds.
  A workflow document the gate cannot read or validate holds the claim without a word, the way the
  hook already treats a malformed or foreign document. A consume-mode reviewer the host launches
  in the background is checked at its launch, and a refused launch is not recorded for its
  arrival, so nothing it reports can claim. A passing launch records the block's digest, and the
  arrival is checked again against that digest and with the report its hand-back or its
  notification's result carries; a
  refused arrival answers in the arrival's own `UserPromptSubmit` event, ends the wait for that
  reviewer and leaves the ticket unconsumed. While background launches of the round have
  delivered no report, as a hand-back or in a completion notification, the refusals for a missing
  reviewer and a missing primary judge say to wait for them, and, where the host delivers neither,
  to ask the user whether to set `hooks.reviewPacketGate` to `false`. A claim the Stop guard completes
  from an arrival note, after the hook that received the hand-back was cut off, is checked as an
  arrival on the round's records alone, because the note carries no report.
- **Only the live ticket is judged.** The hook hands the gate the consume prompt's review ticket.
  A completion whose ticket is not the chain's live, unconsumed ticket, or that arrives after the
  code review was marked done, passes the gate as `not-current-ticket`; the ticket claim after it
  then refuses that completion without a word, as it did before the gate existed, so a duplicate
  or late completion never reads as a refusal of the current round.
- **What engages it.** A chain generation engages the gate once it has a canonical packet or a
  recorded reviewer run, or when a consume prompt carries a packet block. `--tdd-begin` removes
  the previous generation's store, and so does the Stop hook when it seeds an adopted deferred
  review. A `--review-rearm` and a `--chain-done` that reopens the review of a minted zero-change
  ticket remove it too, because both restart the round count at 0 and the store is keyed by
  round. A reset that fails prints `REVIEW GATE RESET UNAVAILABLE` and leaves the transition in
  place. A consume review with no packet block and no reviewer run
  recorded in the generation claims its ticket as before.
- **Reviewer models.** While `hooks.reviewModel` names a model, `create` and `show` print the
  round's `Reviewer models this round:` line outside the block, and the gate writes one model
  observation per observed reviewer spawn beside its records. An observation is never a
  reviewer record, and a spawn off the announced model is never refused: it is counted, and an
  aspect or judge spawn is also noted ([Reviewer models](review-chain.md#reviewer-models)).
- **Escape.** `hooks.reviewPacketGate: false` records nothing and checks nothing. It is a
  config key, not a ledgered environment escape.

Known bounds: a reviewer whose latest run completed before the round's packet was created blocks
the consume review until it runs again on the block, so a hand-built block spawned before `create`
is refused rather than counted; a report
without an `## Aspect:` heading has no reviewer identity and cannot be superseded or block; the
store sits in the session-writable `.zensu/state/`, so a Bash write can forge a record, as for
every plugin store; a deferred review in a session that still holds an earlier generation's
receipt is judged by that receipt, because only `--tdd-begin` retires one; and the judge's report
is read from the PostToolUse `tool_response`, whose `handbackReport` shape was measured on Claude
Code 2.1.299, or for a background reviewer from its hand-back frame, whose shape was measured in
the desktop app in auto mode, or, outside auto mode, from the `<result>` of its completion
notification, whose shape was measured on Claude Code 2.1.309 and 2.1.317 in `default` mode and in
desktop transcripts in `plan` mode; the result rests on the host escaping `<`, `>` and `&` there,
and no live desktop run of a background panel through the gate exists yet.

## Terminal Edit-Landing Gate

`--tdd-complete` accepts a clean edit-landing receipt. This gate checks at `--chain-done` that the
receipt still describes the chain that closes. It runs `zensu-edit-landing.sh --check-receipt
--project <root> --session <key>`, which grades nothing and writes nothing.

- **What fresh means.** The receipt is clean and carries the audit scope of this session and
  project root. It names this session's run log, and that log still starts with the bytes the
  audit read. Every claim the log now holds is one the receipt graded, and so is every bare
  `WIRED` entry. The audited repository root is unchanged, every claimed file still hashes to what the
  audit saw, and the working tree has the fingerprint the audit measured. Ordinary lines appended
  to the run log after the audit, such as acceptance records, ledger lines and review notes, keep
  the receipt fresh. A claim the audit graded `EDIT SUPERSEDED` counts as landed in a clean
  receipt, which then carries `exemptSuperseded`: a later claimed step replaced that edit, and
  the audit accepted a supersede proof for it (discipline patch 10 in
  [build-workflow.md](build-workflow.md)).
- **What it prints.** `EDIT LANDING RECEIPT STALE — <cause>.`, then `Run: <audit command>` with
  the bound project root, run log and session key, then the recovery guidance: keep the
  original inputs or omit them, and add `--predicates` with current proofs where a claim is
  pending, where a claim whose edit a later claimed step replaced takes a proof with `absent`
  literals and `supersededBy`. For a chain whose receipt records a work tree below the project
  root, the command also carries `--work-tree <that tree>`: an audit of another tree starts a
  new scope, which would drop the landing evidence a supersede proof needs. A value the command
  cannot carry safely is printed as a placeholder. A refusal exits `1` and leaves the chain open.
- **Where it applies.** The ticket-bound standalone terminus, evaluated together with the
  full-suite and acceptance gates so one call names every refusal; the unqualified terminus when
  the change count is zero or cannot be evaluated; and a bound Autopilot chain that closes with
  outcome `pass` or `converged`. Outcomes `max-rounds` and `no-changes` are not gated. A chain without a receipt
  is exempt only while its change count is zero or cannot be evaluated (no `git`, a root outside a
  work tree, a HEAD that names no commit). On such a count a receipt exempts the chain too when it
  records `claims: 0` and the claim inventory of its run log completes with `claimed-files=0` and
  `bare-wired=0`, so a step 5b audit of a chain that claimed nothing never wedges the zero-change
  terminus; a claim or a bare `WIRED` entry logged after that audit arms the gate again, and the
  refusal names the entry the receipt has not graded. An
  inventory that does not complete arms the gate when its partial count is above zero, and
  otherwise refuses with its own cause, `EDIT LANDING — … the claim inventory over its run log did
  not complete …`, naming the `--inventory` command that shows why. That is stricter than
  `--tdd-complete`, where an inventory that answered nothing leaves the requirement on the change
  set alone, because this gate is the last point at which a claim logged after the audit can be
  caught. With changes it refuses with `no edit-landing receipt exists for this session`, and when
  git cannot list the changes the refusal names git, not the audit.
- **A deferred review the Stop hook adopted.** Its generation is seeded already implemented, so
  no step 5b audit runs in it. Without a receipt it closes on any change count and prints
  `EDIT LANDING — not checked: this chain is a deferred review the Stop hook adopted, and no
  edit-landing audit ran in it, so there is no receipt to judge.`, which is the review packet's
  `none` mode at the terminus; the exemption records no bypass-ledger entry, because no gate was
  escaped. Once an audit in that generation writes the session's receipt, for example after a fix
  round, the receipt is checked like any other. The seed retires a receipt the session still holds
  from an earlier generation exactly as `--tdd-begin` does, by renaming it to a unique
  `.superseded-*` name, and discloses `RECEIPT RETIREMENT UNRESOLVED` on stderr when it cannot, so
  an earlier generation's clean verdict never closes the deferred review.
- **A tree the fingerprint cannot measure.** More than 20000 untracked files, or more than 512 MiB
  of them, leave the evidence runner's fingerprint without a tree id. The audit then seals the
  receipt with no tree id and the reason, and the audit and every freshness check print
  `TREE UNVERIFIED — <reason>; the receipt binds the run log and the claimed files, not the rest of
  the working tree.` The receipt stays fresh while the reason stays the same, so a change outside
  the claimed files is not detected there; the terminus prints the line beside its verdict. A git
  failure is still a fault, never an unverified tree.
- **Audit bounds.** Each bound refuses the audit with its remedy in the message:

  | Bound | Limit | Remedy |
  |---|---|---|
  | Claimed files in one run log | 2000 | name each file once per step, or arm a new generation with `--tdd-begin`, which starts an empty audit scope |
  | Literals in one predicate list | 100, each at most 4096 bytes | prove the claim with fewer, shorter literals |
  | File a literal predicate reads | 8 MiB | withdraw that claim with `CLAIM WITHDRAWN` |
  | Claimed files hashed by one audit | 64 MiB in total | claim source files rather than generated artifacts, or arm a new generation |
  | Receipt with its audit scope | 4 MiB | claim fewer files in this generation, or arm a new generation |
  | Working audit scope | 16 MiB | the same |
  | Run log | none | read in 1 MiB chunks, so a long log never refuses |

  The predicate document and the `--dirty-before` list are read up to 4 MiB each, and the
  `absent` list of a supersede proof falls under the literal bound above. A sealed receipt
  over the receipt bound is refused with `RECEIPT REFUSED` before it replaces anything, so the
  nonclean checkpoint the audit wrote at its start stays in place.
- **Bypass** with `ZENSU_EDIT_LANDING_GATE=off`, the switch that also exempts `--tdd-complete`.
  The escape is recorded in the bypass ledger only where the gate applies, and a chain whose
  ledger already records it is not gated again.
- **What it does not prove.** The receipt and the run log are ordinary files in the project tree,
  so the gate stops a chain from closing on a stale receipt by accident, not a model that writes
  one on purpose. A file no claim names is covered only by the tree fingerprint, and without a
  receipt nothing locates the run log of a chain whose change count is zero.

## Full-Suite Gate

A reviewed chain closes only on a green full-suite run of the current tree. The plugin runs the
suite itself (`zensu-log.sh --evidence-run --scope full`, see
[Full-Suite Evidence](configuration.md#full-suite-evidence)), records the exit code the suite
actually returned, and binds the record to a fingerprint of the working tree. `--chain-done`
reads the newest record, never a claim in the run log.

- **Which tree.** A `full` or `scoped` run measures the directory the suite runs in: the run's
  cwd, which the runner keeps only inside the project root's own work tree and otherwise replaces
  with the project root, or the target of a leading literal `cd <dir>` followed by `&&`, `;` or a
  newline in the command. When that directory lies in a git work tree nested inside the project
  root's own work tree (a worktree under `.claude/worktrees/`, a submodule, a nested clone), the
  fingerprint combines the project tree and that work tree, so an edit on either side makes the
  record stale, and a changed path in the nested tree is listed with its location, for example
  `.claude/worktrees/wt/a.txt`. Any other directory keeps the project root's fingerprint, and so
  does an `acceptance` run of a standalone chain. The terminus derives the directory from the
  newest full-suite record's command and cwd, and `--if-stale` from its own run. In CI mode every
  run is compared with the current tree of its own directory, and the verdict reads `stale` while
  the directory of the newest finished run has no run on its current tree.
- **A chain bound to an Autopilot run that drives a worktree.** When the run's workspace is a
  worktree nested below the anchor (`<anchor>/.claude/worktrees/<name>`), the chain's code lands
  there, so the gate follows it. `--evidence-run` keeps a cwd inside that worktree and otherwise
  runs the command in the worktree's directory for the project root and says so; `zensu-log.sh
  --chain-work-tree --project-dir` prints that directory. The terminus, `--if-stale` and the CI
  verdict compare every record with the combined fingerprint of the project and that worktree,
  whatever directory a record names, so a run that measured only the anchor reads `stale` and a
  changed path is listed as `.claude/worktrees/<name>/…`. When the worktree cannot be resolved,
  `--evidence-run` exits `2` without running the command, and the terminus reads `unavailable`
  with the resolver's cause and keeps the chain open. With `hooks.selfReview` off, a bound
  chain whose review stops at max rounds is closed by the post-review hook itself, and the
  runner then treats it like a standalone chain. So the hook reads the worktree's directory
  before it closes the chain and directs the closing run as `--evidence-run --scope scoped
  --if-stale --cmd 'cd "<dir>" && …'`: the leading `cd` runs the suite there and makes the
  record measure the worktree, and the scope is `scoped` because `--scope full` refuses every
  command other than `evidence.fullSuiteCommand`. `<dir>` is that directory in the native
  spelling `zensu-host-path.sh` renders, which the runner resolves on Git Bash too (`C:/…`, not
  `/c/…`). When that directory cannot be resolved or rendered, or its rendered path holds a
  quote, a dollar sign, a backtick, a backslash or a control character, the directive asks for
  no closing run and for a reply that says so.
- **Where it applies.** The ticket-bound standalone terminus (`--chain-done
  --claimed-review-ticket`) and a bound Autopilot chain that closes with outcome `pass` or
  `converged`. The
  unqualified zero-change terminus and outcome `no-changes` are exempt and print nothing. A
  self-review ticket the Stop hook minted for a chain no reviewer saw (prefix `zc_`) does not
  reach the gate while the worktree reports a changed file: the terminus refuses it and reopens
  the review first. Outcome
  `max-rounds` prints `FULL SUITE — not checked` and never blocks, because the post-review hook
  drives that call with its output discarded. `--tdd-complete` is not gated: review rounds
  change the tree anyway.
- **What it prints.** One line, `FULL SUITE — <state> | <cause> | cmd: <command> | gate: <mode>`,
  plus `| run: <command>` when running the suite again is the remedy. Passing states: `pass`
  (the newest completed full run on the current tree exited 0; earlier red runs on the same tree
  add a `flaky` line), `pass-tree-unverified` (exit 0, but the tree could not be fingerprinted,
  and the cause says why), `deferred-ci` (see CI mode below), `not-applicable` (the project is
  not a git repository or work tree, or git is not installed) and `escaped`. Refusing states:
  `missing`, `running`, `failed`, `interrupted`, `stale` (lists up to ten changed paths),
  `mutated-during-run` (the suite changed files while it ran), `command-mismatch` (the run used
  another command than `evidence.fullSuiteCommand`), `invalid` (the newest record does not
  validate) and `unavailable` (the store or git could not be read). A refusal exits `1` and
  leaves the chain open.
- **CI mode.** In a chain whose full suite runs in the CI pull-request pipeline
  ([Full Suite in CI](configuration.md#full-suite-in-ci)), the verdict reads the newest run of
  each command on the current tree, `full` and `scoped` alike. A red, interrupted or mutating run
  refuses. A green `full` run reads `pass`. Otherwise green `scoped` runs read `deferred-ci`, a
  passing state whose cause says the full suite has not run anywhere for this change yet: CI runs
  it when a pull request is opened or updated. A second line, `FULL SUITE — CI contract | …`,
  names the workflow, the job, the last pull-request run and who decided. Runs only on an older
  tree read `stale`, no test run reads `missing`, and every remedy renders `--scope scoped`.
  `--evidence-run --scope full` is refused in such a chain unless `--local` is passed. A chain
  keeps the runner it began with, and `--tdd-begin` prints it, so a switch to CI in the middle of
  a chain never relaxes its terminus; a chain that chose CI but closes locally prints
  `FULL SUITE — local runner | …` with the reason. The same `required` and `advisory` modes apply.
- **Order.** A closed chain short-circuits first. A claimed ticket is then compared, read-only,
  with the session's consumed ticket; a wrong ticket is refused by the transition and never
  reaches the verdict. The verdict runs before the transition, and the pass line and the
  bypass line print after it.
- **Modes.** `evidence.fullSuiteGate` is `required` (default) or `advisory`, which prints the
  same verdict marked `(advisory, not blocking)` and closes the chain. An unknown value acts as
  `required`, and the first line says so. This repository commits `advisory`, because CI is its
  full-suite gate.
- **Bypass** with `ZENSU_FULL_SUITE_GATE=off`. The escape is recorded in the bypass ledger only
  where the gate applies: never for a wrong ticket and never outside a work tree.
- **When its temporary files cannot be written.** The verdict reads its inputs from files the
  plugin writes into a temporary directory. When that directory or one of the files cannot be
  written, no run is read, and the terminus answers in the order the verdict decides: outside a
  work tree it prints `not-applicable` with the reason the module gives, an escaped gate prints
  `escaped` and is ledgered, and an advisory gate prints `unavailable (advisory, not blocking)`;
  each of these lines names the failure. A required gate refuses with a line naming what could not
  be written and a line saying that the chain stays open. An unknown `evidence.fullSuiteGate`
  value acts as `required` there without the line that says so. `--evidence-run` stops with exit
  `2` and the same kind of line before the command runs.
- **What it does not prove.** Records live in the plugin's private data directory, which the
  file tools of the reviewer and of a neutral subagent cannot read, the subagent shell guard
  denies by name, and Edit/Write cannot reach. A Bash redirect from
  the main thread can still write one, which is the documented residual of every plugin store,
  and so can a deliberately obfuscated subagent command, because the shell guard prevents
  accidents and is not a sandbox.
  The gate stops a chain from closing on a missing, red or stale run by accident; it does not
  stop a model that forges a record on purpose. It measures only the tree the suite ran in: a
  suite reached through anything but the cwd or a leading literal `cd` (a manifest path,
  `git -C`, a script that changes directory) keeps the project root's fingerprint, and so does
  a work tree outside the project root's own work tree. A bound chain's terminus measures its
  run's worktree instead, so such a run reads `stale` there. When git cannot resolve the work
  tree of the run directory, the verdict reads `pass-tree-unverified` rather than falling back to
  the project root.

## Acceptance Verification Gate

A standalone reviewed chain closes only when every active acceptance criterion of its plan was
verified live on the tree that ships. The one exception is a max-rounds close with
`hooks.selfReview` off, described under **Where it applies**. A criterion is an `AC-###` row of
the plan's `## Requirements` table whose Requirement cell does not start with `(deprecated)`,
`[deprecated]` or the word `deprecated` followed by a separator. `FR-###` rows are not verified
live. `/zensu:build` Phase 6 step 6d runs `/zensu:verify-feature --chain` before the review, and
`/zensu:self-review` runs it again when review rounds made the records stale.

- **How a verdict is recorded.** `zensu-log.sh --acceptance-record --ac <id> --verdict
  <pass|fail|partial> --driver <driver> --log <run log> [--evidence-run <id>]`, with the
  evidence text on stdin. The driver names are the nine ids of
  `skills/verify-feature/rules/drivers.md`. `desktop-native` and `artifact`, the spellings of
  earlier releases, stay accepted, so a running session whose skill text still names them can
  record; `desktop-native` counts as attested and `artifact` as observed.
  - **Observed:** `api`, `cli`, `async`, `iac`, `custom` and `library` are decided
    by an exit code. So the check must run through
    `zensu-log.sh --evidence-run --scope acceptance`, and the record must cite that run. A pass
    needs exit 0, a fail needs a non-zero exit, and a run that changed the tree while it ran is
    refused.
  - **Attested:** `browser`, `mobile` and `desktop` are driven by the model and recorded
    with the evidence text alone. A `desktop` record is stored as `desktop-native`: after an
    update, the earlier installation can still read the same session's records, and it accepts
    only that spelling.

  The verb refuses an unknown or deprecated id, empty or secret-matching evidence, and a run
  log whose stem differs from the one this session's edit-landing receipt records. It appends
  one `ACCEPTANCE — AC-001 pass | driver=… | tree=… | record=…` line to the run log.
- **What it reads.** Records live in `$CLAUDE_PLUGIN_DATA/acceptance-verify/v1/records/<session
  key>/`. Each one carries the tree fingerprint the full-suite gate uses (`.zensu` excluded) and a
  digest of the criterion text. For a chain bound to an Autopilot run that drives a worktree
  nested below the anchor, that fingerprint, and the one an `--evidence-run --scope acceptance`
  run records, is the combined fingerprint of the project and that worktree, so an edit in the
  worktree makes every record `stale`; when the worktree cannot be resolved, both verbs and the
  acceptance run exit `2` and name the cause, and `--acceptance-status` prints it as an
  `ACCEPTANCE STATUS — unavailable` summary line. The plan is the one named by this session's
  edit-landing receipt.
  `zensu-log.sh --acceptance-status --log <run log>` prints every criterion's state on the
  current tree and exits 0 only when all active criteria pass. Its summary line carries the same
  remedy segments as a refusal.
- **Criterion states.** `pass`, `fail`, `partial`, `missing`, `stale` (a later edit, or the
  criterion text changed since it was verified) and `deprecated`. A criterion that is
  deprecated, or whose row was removed from the table, while its newest record is not `pass` is
  `dropped` and blocks: deprecating or deleting a failing criterion never closes a chain.
- **What it prints.** One line, `ACCEPTANCE — <state> | <cause> | plan: <plan> | gate: <mode>`.
  Passing states: `pass` (the cause gives the observed and attested split, and an earlier
  non-pass verdict on the same tree adds a `flaky` line), `pass-tree-unverified`,
  `not-applicable` (no edit-landing receipt and no changed file, or no git repository),
  `partial-accepted` (every criterion that does not pass is `partial` and has a row in the plan's
  `## Manual Acceptance` table; a standalone chain reaches
  it only through `--chain-done --accept-partial <ids>` with the user's consent for exactly those
  ids, and Autopilot's VALIDATE stage through `--autopilot-validate --accept-partial <ids>` with
  the ids its approved plan's table lists, a consent the user gave by approving that plan) and `escaped`. Refusing states: `incomplete` (names every criterion that does not pass, with a cause
  for the first twelve), `no-criteria` (the plan declares no active `AC-###` criterion),
  `unresolved` (no receipt names the chain's plan while the tree has changes), `invalid` (the
  newest record does not validate) and `unavailable`. A refusal exits `1` and leaves the chain
  open. A refusal line ends with one segment per remedy that applies:
  - `run:` when verifying again can change the verdict: a `missing` or `stale` criterion, or an
    `invalid` record, in both modes. A standalone chain's segment names
    `/zensu:verify-feature --chain --log <run log>`, and an Autopilot run's names
    `zensu-log.sh --acceptance-record --run <id>`. A `partial` criterion never gets it, because
    this environment observes it the same way again.
  - `fix:` when a criterion fails on the current tree. Only a code change can turn it, so
    verifying the same tree again is never the remedy. An Autopilot run's segment sends
    `VALIDATION_FAILED`, so the run returns to its fix loop.
  - `add:` for `no-criteria`, and `restore:` for a `dropped` criterion.
  - `accept:` when every criterion that does not pass is `partial`. It names the ids, says that
    they close only with the user's consent for exactly those criteria, names the file that owns
    the two sources of that consent, and asks for each criterion's `## Manual Acceptance` row
    before `--accept-partial <ids>` on the same `--chain-done` call. In its place a standalone
    chain gets `review:` on a minted zero-change self-review ticket and `tree:` on a tree the gate
    cannot fingerprint, because consent binds to neither. An Autopilot run's `accept:` names
    `--autopilot-validate --run <id> --accept-partial <ids>` when the approved plan's table lists
    every id, and holds only for rows whose reason names the same cause category as the
    criterion's `partial` record. A `consent:` segment stands in its place when the table lacks an
    id or cannot be read, or when a work-order plan no person approved supplies the criteria, and
    tells the run to persist `BLOCK` with the code `validation-unresolved`.

  An `unresolved` cause names its own remedy, and `unavailable` names none. No remedy names a
  way to switch the gate off.
- **Consent to a partial criterion.** `partial` means this environment cannot observe a
  criterion: it needs credentials, an account, a non-loopback host or a signed build, or its
  driver cannot run here, so no code change turns it. A driver fence is one more such cause: a
  state the driver can never show, whoever drives it. No driver has one today: the `browser`
  driver's run config allows service workers. A criterion the run could observe but did not
  prove is verified again, or recorded `fail` when what was observed contradicts it. `zensu-log.sh --chain-done
  --claimed-review-ticket <ticket> --accept-partial AC-004,AC-005` closes a chain whose open
  criteria (active and not `pass`) are exactly the listed ids, are all `partial` on the
  current tree and each have a row in the plan's `## Manual Acceptance` table. The verdict prints `ACCEPTANCE — partial-accepted` and one
  `ACCEPTANCE — accepted as partial:` line per criterion with its reason, and the terminus
  records `acceptance-partial` in the session bypass ledger, which the chain-end summary renders
  🟡. A `fail`, `missing`, `stale` or `dropped` row, a listed id that is not open and an open id
  that is not listed keep the verdict `incomplete`, and the refusal names the difference. The
  flag exits `1` on the zero-change terminus, with Autopilot binding arguments and with
  `--outcome`; a malformed id list exits `2`, and so does a bare `--accept-partial`, on every
  verb that takes the flag. The consent comes from a row of the plan's
  `## Manual Acceptance` table whose reason names the same cause category as the `partial` record, which records
  an answer the user gave at planning or when the gap was found, or from the one question `/zensu:build` step 6d, `/zensu:verify-feature --chain` and
  `/zensu:self-review` ask when a gap is found (provide access now, accept as partial, leave the
  chain open; a driver fence takes only the last two, because no access lifts it);
  `skills/verify-feature/rules/acceptance-consent.md` owns both sources. The table is
  read by the program that reads the `## Requirements` table, so a decorated, linked or
  comma-listed id counts, and a row whose id is struck out, or whose check is still a `{…}`
  placeholder, covers nothing. The gate
  reads the table's ids, never a row's reason: a listed id without a row keeps the verdict
  `incomplete`, and the refusal asks for the row, so an answer to the one question counts once
  its row is written. Nothing makes the user approve the table itself, and the gate cannot tell a
  relayed consent from an invented one, the same bound as every attested verdict.
- **Leaving the chain open is a clean stop.** A standalone refusal whose every remedy is the
  user's (`accept:`, `add:`, `restore:`, or `fix:` once the single self-review fix round is
  spent, or at once while `hooks.selfReview` is off) writes a hand-off record, `$CLAUDE_PLUGIN_DATA/acceptance-handoff/v1/<session key>.json`,
  bound to the review ticket, the tree fingerprint, the plan's bytes and the chain's acceptance
  records, when the edit-landing and full-suite gates passed and, while `hooks.selfReview` is on,
  the code review has converged (`--code-review-done`): a refusal before that is a stage of the
  chain, so it writes no record and the Stop guard honours none. While all four match, the Stop guard
  lets the turn end with one notice that carries `ACCEPTANCE HAND-OFF — the chain stays open,
  waiting on the user's acceptance decision | …`, without charging the Stop budget, and
  `--chain-status` prints the same line on stderr, so its stdout stays one JSON document. A `run:`
  remedy, a first-round `fix:`, an edit, a changed plan, a new acceptance record, a new review
  generation, an Autopilot-bound chain, a session that owns an Autopilot run and an adopted or
  claimed deferred review all keep the Stop blocked as before. A tree the gate cannot fingerprint
  and a minted `zc_` self-review ticket get no `accept:` segment and no record: their refusal
  ends with a `tree:` or `review:` segment that leaves the decision to the user. Every
  review-generation restart (`--tdd-begin`, `--review-rearm`, a reopened review and the
  deferred-review seed) and a successful terminus remove the record.
- **Where it applies.** The ticket-bound standalone terminus only. Both terminus gates are
  evaluated before either refuses, so one run of `--chain-done` names every problem. A bound
  Autopilot chain that closes with outcome `pass` or `converged` prints `ACCEPTANCE — not-checked`, and the
  cause says whether the run's VALIDATE stage validates every criterion, whether the run was
  started with `--no-validate` so nothing was validated, or whether the option could not be read.
  Its other outcomes print nothing. The unqualified zero-change terminus is exempt and prints
  nothing, and a wrong ticket never reaches the verdict. Neither does a minted `zc_`
  self-review ticket on a changed tree, which the terminus refuses before either gate runs. A max-rounds close with
  `hooks.selfReview` off is never blocked by this gate or the full-suite gate: a standalone chain
  runs no terminus there, and a bound one discards the terminus output. The chain-end summary
  then shows both as not checked.
- **Autopilot runs.** A run's VALIDATE stage applies the same records to the run itself. The
  acceptance verbs take `--run <id>` instead of `--log`, `zensu-log.sh --evidence-run --scope
  acceptance --run <id>` runs a check in the run's work tree, and
  `zensu-log.sh --autopilot-validate --run <id> [--accept-partial <ids>]` is the only way past VALIDATE:
  `--autopilot-event` refuses `VALIDATION_PASSED`, and also `PLAN_APPROVED` and every event id in
  the `plan-approved-` namespace, which only the plan-approval hook records when the user approves
  a plan. The criteria are the `AC-###` rows of the plan the user approved, which the plan-approval
  hook stores byte for byte as `.zensu/state/autopilot-approved-plan-<sha256>.md` on a run that
  validates, lists from a private copy of those bytes, and refuses as `PLAN_CRITERIA_UNUSABLE` when
  it carries no active `AC-###` row, lists one id on two active rows or does not parse, or as
  `PLAN_CRITERIA_UNREADABLE` when the
  requirements lister fails for another reason; a work-order run reads `.zensu/plans/<order-id>.md`.
  Every verb reads the criteria from the plan bytes whose digest it has just checked, never from a
  second read of the file, except for a work-order plan no person approved, which has no digest to
  check: the verb reads that file, says so with `ACCEPTANCE PLAN UNAPPROVED`, and records
  `acceptance-plan-unapproved` in the run's `bypasses` list when it validates. The verb refuses
  unless `HEAD` of the work tree is the pull-request head and the tree is clean, and it checks
  that before it reads a record or the gate mode, so neither `ZENSU_ACCEPTANCE_GATE=off` nor the
  advisory setting lifts it; `--acceptance-record --run` and `--acceptance-status --run` refuse
  the same work tree with exit `1` and the same cause, the record before it writes anything. An abbreviated head is looked up among the repository's commits only, so a branch or
  tag of the same name never stands in for it, and an abbreviation that several commits begin with
  refuses; a dirty tree refuses with its first five changed paths and the count of the rest. A
  stored plan copy that is missing, as for a run approved before this release, or that no longer
  matches its digest is `unresolved`, and `--acceptance-status --run` then exits `2`; a session
  that resumes such a run is told so by the `ZENSU_AUTOPILOT_RESUME APPROVED_PLAN_COPY_UNAVAILABLE`
  line, before VALIDATE refuses it. A tree that cannot be fingerprinted is `unresolved` too, and
  `--acceptance-status --run` then exits `1`. When the session's project root lies below the repository top, the records and
  the clean-tree check cover the whole repository, so an edit outside the project root makes the
  records stale too. `--accept-partial <ids>` validates a verdict whose open criteria are exactly
  the listed ids, all `partial` and each listed in the approved plan's `## Manual Acceptance`
  table, as `partial-accepted` and records `acceptance-partial` in the run's `bypasses` list; a
  work-order plan no person approved carries no consent, so the ids are refused there. While
  every open criterion is `partial`, the refusal ends with an `accept:` segment that names the
  command when the table lists each one, and otherwise with a `consent:` segment, which tells the
  run to block, because no person is present to give the consent. `ZENSU_ACCEPTANCE_GATE=off`
  records `ZENSU_ACCEPTANCE_GATE` in the same list. A passing verdict in any other state validates
  the run only under the advisory gate, recorded as `acceptance-advisory`; under a required gate
  the verb refuses it with exit `2`. Exit 0 means the run moved
  on, 1 that it stays at VALIDATE, 2 a misuse or a fault. A run that came back to VALIDATE from a
  fix attempt is refused with exit 2, the switched-off gate included, until its pushed head is
  recorded with `PR_HEAD_UPDATED`. A work-order run that validates is refused at `--bind-spec`
  with `plan-criteria-unusable` while its plan carries no active `AC-###` row, lists one id on two
  active rows or does not parse, the last with its own remedy to close the open code fence, and with
  `plan-criteria-unreadable` while the requirements lister cannot judge that plan.
- **Modes.** `evidence.acceptanceGate` is `required` (default) or `advisory`, which prints the same
  verdict marked `(advisory, not blocking)` and closes the chain. Under `advisory`,
  `--autopilot-validate` validates a run whose verdict did not pass and records
  `acceptance-advisory` in its `bypasses` list, except when the cause names the pull-request head
  or a dirty work tree. An unknown value acts as `required`, and the first line says so.
- **Bypass** with `ZENSU_ACCEPTANCE_GATE=off`, recorded in the bypass ledger only where the gate
  applies. A chain the gate finds `not-applicable` prints that state and records no escape.
- **When its temporary files cannot be written.** As for the full-suite gate, the terminus then
  answers in the order the verdict decides and names the failure. It asks the acceptance module,
  which builds the two answers that need its judgment from the verdict's own lines: a bound
  Autopilot chain prints the module's `not-checked` line for the run's validate option, and a
  chain the gate would find `not-applicable` prints that line with the module's reason and
  records no escape. An unknown `evidence.acceptanceGate` value is disclosed first, as on the
  usual path. Then an escape prints `escaped` and is ledgered, an advisory gate prints
  `unavailable (advisory, not blocking)`, and a required gate refuses with a line saying that the
  chain stays open. A bound chain prints no line only when the module cannot be asked, because
  its path cannot be resolved or it does not load; a standalone chain then gets neither the
  `not-applicable` answer nor the disclosure. A standalone chain whose preparation stopped before
  it had resolved the receipt and the edit-landing escape, for example at an unusable plugin data
  directory, gets no `not-applicable` answer either. In both cases an escape is ledgered and a
  required gate refuses, which discloses more than needed and never passes in silence.
  `--acceptance-status` and `--acceptance-record` stop with exit `2` and a line naming what could
  not be written, and write no record.
- **What it does not prove.** An attested verdict is written by the model, so the gate proves
  that every criterion was verified and recorded on the current tree, not that the model looked
  honestly. An observed verdict proves only that a command the model chose exited as recorded on
  this tree: the command is not bound to the criterion, and one run may back several criteria.
  Records live in the same kind of private store as the full-suite records, so a Bash redirect
  from the main thread can forge one, and so can a deliberately obfuscated subagent command,
  because the shell guard prevents accidents and is not a sandbox. The gate stops a chain from closing on a criterion that
  nobody verified, or one verified before a later edit; it does not stop a model that forges a
  record on purpose.

**Full workflow reference:** [docs/build-workflow.md](build-workflow.md) — Mermaid flow chart, per-step FSM state diagram, hook gate behavior table, environment variables contract, discipline patches 1-14, four-channel logging.
