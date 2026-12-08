# Verifying a feature live, standalone

`/zensu:verify-feature` proves an already-built feature in the real running application and
reports what it observed: a web UI in a real browser, an API, a CLI, a library, a worker,
infrastructure code, an iOS or Android app in a simulator or emulator, or a desktop app.
[What it can verify](#what-it-can-verify) lists each driver and what it needs. Under
`/zensu:autopilot` its preconditions are prepared for you. Run on its own, it has two ways to
authorize the browser:

- **Consent mode** (the default when nothing is configured): Claude Code's own permission
  prompt asks you, in the CLI and in the desktop app alike, with no environment variable and no
  restart — once per session for each loopback origin of a local run, and at every browser start
  for each HTTPS origin of a remote run. The gate counts Manual, Accept edits, Plan and Auto mode
  as able to show the prompt, and in Auto mode it was measured to reach you. Under bypass
  permissions or `dontAsk` the gate denies a remote origin itself and names the remedy. Section 0
  describes it.
- **Policy mode**: a **navigation policy** exported by the environment that launches Claude
  Code. Its target origins pass without a prompt in every permission mode. In Manual, Accept
  edits, Plan or Auto mode an origin the policy does not name is still asked; under bypass
  permissions or `dontAsk` the policy is the whole allowlist. So run an unattended session — a CI
  job, a headless `-p` run, an SDK host — under `dontAsk`, with allow rules for the calls it
  needs, or under bypass permissions: in the other four modes whatever answers the host's
  permission prompts, a program included, decides every origin the policy does not name.
  Sections 1 to 4 describe it.

The browser is driven by `playwright-cli`, which you install once:

```bash
npm install -g @playwright/cli@0.1.25
```

That is the version the browser consent gate was measured against, and the run-config helper
refuses to write a run config for any other. The gate itself never reads the installed version,
so a `playwright-cli` installed or put ahead on `PATH` after the helper ran goes unmeasured, and
so does a run whose run config of the right shape was written another way. The check reads the
version the package manifest declares, which vouches neither for what a wrapper script runs nor
for a function or alias named `playwright-cli` that the shell already has.
`brew install playwright-cli` is unpinned: it installs
whichever version Homebrew ships. It uses your installed Chrome. When Chrome is missing,
the skill asks before it runs `playwright-cli install-browser`, because that downloads a
browser. `/zensu:doctor` reports whether `playwright-cli` is on `PATH` and which version, read
from the `@playwright/cli` package manifest the binary resolves to, and warns when that version
is not the one the browser consent gate was measured against. A manifest that names another
package or cannot be judged is reported as such, and the binary is not run. Only when no
manifest exists at all does the doctor run `playwright-cli --version`, once, with stdin closed
and a five-second bound that kills it on every host; the version it prints is reported as
self-reported and is never taken as measured, so the run-config helper still refuses to start a
run on it.

In local mode the skill also needs a **runtime recipe** it can accept, or an application you
already run (`--attach`). `/zensu:verify-feature --setup` writes the recipe with you. The authoritative
contracts stay in `skills/verify-feature/SKILL.md`, `skills/verify-feature/rules/setup.md`
and `skills/autopilot/rules/config.md` § `validate.navigationBroker`; this page does not
replace them.

## Inside a `/zensu:build` chain (`--chain`)

A standalone `/zensu:build` chain runs this skill in `--chain` mode: at Phase 6 step 6d, before
the review, and again in `/zensu:self-review` when review rounds changed the tree. In that mode
the skill verifies every active `AC-###` criterion of the chain's plan on this worktree, with the
cheapest driver that can observe it: the browser for a UI criterion, a simulator for a mobile
app, and a shell check for an API, a CLI or a queue. A shell check runs through the plugin's
evidence runner, so the plugin records its real exit code; it reaches only an unauthenticated
loopback target and prints no raw application, network or credential output, because the runner
shows the tail of that output to the model. Against a proven synthetic fixture it may print
bounded diagnostics instead — the criterion id, a fixed check name, the result, a fixed failure
category and a child's exit status, at most 20 lines — so a failure shows which assertion broke
(`skills/verify-feature/rules/acceptance-evidence.md`). One observed run may back every
criterion it asserts, each recorded on its own and only while the tree is unchanged. The skill
records one verdict per criterion, and the chain closes only when every
active criterion has a `pass` on the tree that ships
([Acceptance Verification Gate](gates.md#acceptance-verification-gate)). It verifies a criterion
that is missing, stale or partial, and never re-drives one that fails on this tree: that one needs
a code change first. A criterion this environment cannot observe (it needs
credentials, an account, a non-loopback host or a signed build, or its driver cannot run here,
or a driver fence rules the state out: a state the driver can never show, whoever drives it,
which no driver has today)
is `partial`, never a fix step:
the skill asks the user once whether to provide access now, accept it as partial or leave the
chain open, and for a driver fence only the last two, because no access lifts it
(`skills/verify-feature/rules/acceptance-consent.md`), and an accepted criterion
closes the chain only through `--chain-done --accept-partial` for exactly its id, once the plan's
`## Manual Acceptance` table holds its row. Remote mode is
refused there, because a deployed URL runs other code than the tree the records bind to. The consent and policy rules below apply unchanged. In consent
mode the later pass boots on the same loopback origin, so the prompt is not asked twice. An
Autopilot-bound chain skips this stage: its VALIDATE stage verifies every criterion unless the
run was started with `--no-validate`, and the chain's terminus line says which. That stage
records against the run with `--run <id>` and passes only through `zensu-log.sh
--autopilot-validate`, which checks the records on the pull-request head and accepts a `partial`
criterion only for an id the approved plan's `## Manual Acceptance` table lists.

## What it can verify

Every scenario of a run gets a **driver**. The skill picks it from the diff, from the recipe's
`validate.driver`, or from `--driver=<id>`. A feature that spans surfaces mixes drivers: a
SwiftUI screen and the endpoint it calls are verified as `mobile` rows and `api` rows in one run.
The catalog, the evidence each driver needs for a PASS and the driver rule files live under
`skills/verify-feature/rules/`, starting at `drivers.md`.

| Driver | Verifies | Needs on this machine | Isolation |
|---|---|---|---|
| `browser` | web apps and PWAs | `playwright-cli` (below) and Chrome | an isolated browser restricted to the run's origins, behind the consent gate |
| `api` | REST, GraphQL, gRPC, WebSocket and SSE endpoints | `curl`, or `grpcurl` or a WebSocket client | the service runs from the worktree on a run-specific loopback port |
| `cli` | commands, scripts, batch jobs, terminal UIs | the project's toolchain; `tmux` or `expect` for a terminal UI | a run directory, redirected configuration and data directories, a run-owned `tmux` socket |
| `library` | packages and SDKs | the project's toolchain | a throwaway consumer in the run directory |
| `async` | queue consumers, workers, schedulers, pipelines | the project's toolchain and broker | a uniquely named, run-owned broker |
| `iac` | Terraform, Helm, Kubernetes, CDK and CloudFormation | the infrastructure CLIs; `kind` or localstack for an apply | a copy in the run directory; an apply only to a run-named `kind` cluster or localstack |
| `mobile` | iOS, iPadOS, watchOS, tvOS, visionOS; Android | Xcode (`xcrun`, `xcodebuild`) or the Android SDK (`adb`, `emulator`); optionally Maestro or a simulator accessibility CLI | a simulator created for the run and deleted afterwards; an Android virtual device created in the run directory and an emulator the run starts |
| `desktop` | macOS, Electron, Tauri, Windows and Linux apps | a computer-use tool of the host, or macOS System Events with the Accessibility permission | the build runs under a supervisor; no launch when the app's data location exists without an isolation switch |
| `custom` | anything else | the project's `exercise` and `assert` scripts | what the scripts guarantee |

- Remote mode supports the `browser` driver only. Every other driver verifies a build of your
  current worktree.
- Simulators and emulators only, never a physical device, and never one of your own
  simulators: a run creates `zensu-verify-<run>` and deletes exactly that device at the end.
- Every device, supervised process, cluster, container and `tmux` socket that a driver starts
  goes through `skills/verify-feature/scripts/verify-run-resources.js`, which records it in the
  run directory and removes only what it recorded. The services of a runtime recipe keep the
  recipe's own `down`. When teardown keeps something, the report names it and the run directory
  stays, so the teardown can be retried.
- The skill never installs a tool or lets a build download dependencies without asking you
  first. A missing tool makes the affected scenarios PARTIAL, and the report names it.
- A native or command-line build needs no runtime recipe: the skill reads the scheme, bundle
  identifier and build command from the project. `/zensu:verify-feature --setup` writes the
  driver's block into `.zensu/runtime.yaml` when you want those facts fixed.
- This plugin has measured one iOS simulator run end to end. It has not measured Android
  emulators, Windows and Linux desktop automation, the macOS desktop launch, Maestro, AXe, idb
  or `tmux`; treat those paths as unverified until a run of yours has shown them.

The rest of this page is about the `browser` driver: how the browser is fenced, consent mode,
the navigation policy, local mode with its runtime recipe, and remote mode.

## How the browser is fenced

Every run writes a **run config** into its own run directory with
`scripts/verify-browser-config.js` and opens the browser with it, under a session named
`zensu-verify-<run>`. The run config makes the browser isolated, lets it connect only to the
hosts and ports of the run's origins, WebRTC over UDP excepted, and
keeps screenshots and snapshots inside the run directory. For a remote host it also pins the hostname to the public
address the helper resolved.

The network fence has two layers. The first is three Chromium launch arguments: they send every
connection to a proxy that does not exist, except those to the hosts and ports of the run's
origins, and they answer every name the run does not list as not found. A request, a WebSocket,
a worker's request or a server redirect to any other target therefore fails, with
`net::ERR_PROXY_CONNECTION_FAILED`. This layer fences by host and port, so any scheme on an
approved host and port passes it. The second layer is request interception
(`network.allowedOrigins`), as before: it holds the HTTP(S) requests of pages, dedicated workers
and service workers to the run's exact origins and fails every other one with
`net::ERR_BLOCKED_BY_CLIENT`. It does not see a WebSocket or a shared worker's request, which
the first layer alone refuses. So a run
declares every host and port its pages connect to, not only the origins they request over
HTTP(S): a WebSocket endpoint on another host or port, and the target of a redirect. WebRTC
over UDP is outside both layers.
The first layer was measured with Google Chrome on macOS and with Chrome for Testing on macOS
and on Linux aarch64. On Windows, on Linux x86-64 and with the Edge and prerelease Chrome
channels nobody has measured it, so there only the second layer is known to hold.

Service workers run in this browser, as they do in a user's. Every run starts with an empty
profile, so the first load of a page comes from the network; after that a worker can answer the
page from its cache, and a new worker can take the page over. An update prompt, a filled cache
and a page under a worker's control can be verified. Offline behaviour and background sync
cannot be driven, because the gate admits no command that takes the browser offline, and a push
subscription fails in this browser with a permission error.

The **browser consent gate** — two hooks on the `Bash|PowerShell` matcher — reads Bash only, so
it refuses a PowerShell call that names the CLI together with a `zensu-verify` session, a
verify-feature run directory or a config file: run every browser call through the Bash tool. It is a textual gate: it judges a
`playwright-cli` call on a `zensu-verify` session before it runs only when the command text
names the CLI and that session, or names the CLI while the hook environment's
`PLAYWRIGHT_CLI_SESSION` names one. A CLI name assembled at run time — an expansion inside
`playwright-cli`, even one set or left empty in the same command, an ANSI-C escape inside the
name such as `$'playwright\x2dcli'`, a script file, an alias under another name — never reaches
it, so that call is not judged, and the literal-spelling and one-plain-call rules below never
apply to it; `$'playwright-cli'`, which holds the plain name, still names the CLI to it, so a
call on a `zensu-verify` session spelled that way is judged and denied as not one plain call. A
session name assembled at run time — a variable, a substitution, an ANSI-C escape or an
expansion inside the `zensu-verify-` prefix — hides the call the same way, unless the hook
environment's `PLAYWRIGHT_CLI_SESSION` names a `zensu-verify-` session: then a call that spells
`playwright-cli` literally is judged whatever its session, and a session that is not literal is
denied. A function or alias named
`playwright-cli` that the shell already has, such as one from a startup file, is judged as the
plain call its text shows, and the gate cannot see what it runs, so the denials below bind only
what the command text spells. While its
prefilter library loads, the gate reaches no decision for a call on any other session whose
command text names no `zensu-verify-` session, unless the command names a verify-feature run
directory or passes a config, which section 6 covers, and denies a command that merely mentions
both markers — a search, a commit message.
That is the accepted cost of a textual gate: search with the Grep tool and commit with a message
file. While the hook environment's `PLAYWRIGHT_CLI_SESSION` names a `zensu-verify-` session, a
call on any other session reaches no decision only when the command meets every condition that
[Browser Consent Gate](gates.md#browser-consent-gate) lists for it, and every other command that
names the CLI, a mere mention included, is denied. A known wrapper, a package launcher, a CLI
path or an environment assignment is refused only on a `zensu-verify` session; on any other
session the rules of section 6 still apply to such a call, so a relative config handed to a
wrapper or passed after a `cd` is refused there. For a `zensu-verify` call:

- only the commands a verification needs are admitted: opening and closing the session,
  navigation, snapshots, screenshots, console and request listings, clicks and typing, and
  display emulation. `eval`, `run-code`, every cookie, storage and state command, file upload,
  request details, recording, tracing, `attach` and `close-all` are denied, and on a signed-in
  `zensu-verify-auth-…` session (section 6) `console` and `requests` are denied too;
- `open` must name the run config, and the gate reads it itself before the browser starts;
- calls must come from the main thread, name their session and arguments literally, and run as
  exactly one plain `playwright-cli` command — no second command, pipe, subshell, substitution,
  wrapper, package launcher or nested shell, and a redirection only to a literal path, never to a
  variable, substitution, glob, brace, `~` or `=` target nor on a line of its own — so a denial
  names the rule rather than guessing. Outside single quotes a `$` counts as an expansion unless
  whitespace, the end of the command or a closing double quote follows it;
- every target origin passes the navigation floor of section 2 and, unless a policy names it,
  the consent prompt below.

## 0. Consent mode

When `ZENSU_VERIFY_NAVIGATION_POLICY_V1` is absent from the environment that launched Claude
Code, the gate runs in consent mode (`/zensu:doctor` reports this as
`verify-feature: consent mode ready`). Then:

- The first `playwright-cli` call of the run that reaches a new origin — opening the browser,
  `goto` or `tab-new` — opens a permission prompt naming the origin, the session and the
  consequence: answering Yes lets the model open, read and interact with any page on that
  origin, screenshots included. One browser start asks once for all its new origins. The model
  cannot answer that prompt. The approval covers every page at any path, protected pages
  included once you log in yourself, so a route whose identifiers change on every run needs no
  declaration.
- A loopback origin stays approved for the rest of the session. A remote origin is asked again
  every time the browser is opened; within one browser start, a `goto` or `tab-new` to a remote
  origin you approved passes and one to an origin you did not approve asks.
- Approved origins are recorded for the session in
  `.zensu/state/verify-consent-<session-key>.json`, and the report's `Consent` block lists every
  record. Opening the browser never reads that file for a remote origin, so no record written
  there skips its prompt.
- The floor holds whatever you answer. A local run reaches loopback origins only (`127.0.0.1`,
  `[::1]` or the exact name `localhost`; never `app.localhost` or another hostname). A remote run
  reaches only HTTPS origins whose host is named exactly, never a wildcard, and whose DNS
  answers are all public; the run-config helper pins each hostname to the address it resolved
  before the browser starts. No credentials, no query or fragment in a navigation to a
  non-loopback origin, and the browser connects to no host and port outside the run config: a
  request, a WebSocket and a server redirect to another target fail alike. WebRTC over UDP is the
  one exception. A loopback URL may carry a query or a fragment, such as a
  fixture switch (`http://localhost:4200/?scenario=empty`): it is judged like the same URL without
  them, and the consent record names the path only.
- An API or identity origin of a deployed app that its pages call is passed to the run as one
  more origin: it is asked in the same prompt as the app and never navigated to.
- Under bypass permissions or `dontAsk`, or when the host reports no permission mode, the gate
  denies a remote origin outside a policy, and the reason names the remedy: switch the session to
  Manual or Auto (CLI: `--permission-mode default` or `auto`), or relaunch Claude Code with the
  origin in the policy. Without a policy the gate asks for a loopback origin in every mode; how
  the host resolves that prompt under bypass permissions or `dontAsk` was not measured.
- The port does not have to be known before launch: the run reserves a free loopback port
  through `scripts/verify-free-port.js`, hands it to the recipe as `ZENSU_VERIFY_PORT`, and the
  prompt shows the resulting origin.

What consent mode does not do: it does not survive hooks switched off host-side. With the hooks
off, nothing in the plugin judges `playwright-cli` at all, and `/zensu:doctor` can report only
that the hooks are registered, not that they run. Nor can the gate tell a person from a
program: it reads only the permission mode the host reports. A run in the default, Accept edits,
Plan or Auto mode whose prompts a program answers — `claude -p` with `--permission-prompt-tool`,
or an SDK host whose `canUseTool` callback allows — counts as able to answer, and that program
decides every origin a policy does not name. How a headless run resolves the prompt was not
measured. So run an unattended session under `dontAsk` or bypass permissions, with a policy that
names every origin it needs. The consent memory is a file the session can write, so it is a
control, not a proof: a forged record skips the prompt for a loopback origin, and the floor
bounds what it could reach to other loopback services; for a remote origin it skips only the
prompt of a `goto` or `tab-new`, and the browser admits only the origins of the run config it was
launched with. A server redirect to a target outside the run config fails like any other
connection there. The browser still follows one between two origins of the run config, a
network-only origin included, so the skill checks the page URL after every navigation and
stops a scenario that landed on a network-only origin. With a policy present its targets pass without a
prompt, and every other origin is asked or, where the session cannot show the prompt, denied, as the sections
below describe.

### Guided setup and attach mode

`/zensu:verify-feature --setup` detects the stack from tracked files, proposes `up`,
`ready`, a port variable and, when seed or fixture code proves it, the application's data
classification, with the evidence file for each proposal, asks one confirmation question, and writes `.zensu/runtime.yaml`
(`.zensu/autopilot.yaml` keeps working as an alias and is tried second). It never invents a
value it has no evidence for, never edits other project files, and never commits unasked.
Add `--print-policy` to render the policy JSON for the recipe's origin, for CI or
for a host that keeps the policy in its launch environment.

`--attach=http://127.0.0.1:<port>` verifies an application you already run: nothing is
booted or torn down, and the report says whether the listening process could be proven to
serve this worktree (its working directory equals the worktree root) or not.

## 1. The navigation policy is read when Claude Code starts

The gate's hooks and the run-config helper read `ZENSU_VERIFY_NAVIGATION_POLICY_V1` from the
environment Claude Code was started with. A `Bash` call inside the session cannot change that
environment for the hooks, which is why the skill never tries to set the variable and stops with
PARTIAL instead.

So the variable has to be exported by the shell that launches Claude Code:

```bash
ZENSU_VERIFY_NAVIGATION_POLICY_V1='{"version":1,"mode":"local","targets":[{"origin":"http://127.0.0.1:4173","evidenceMode":"declared-safe"}]}' claude
```

Changing the origin or the mode means exiting Claude Code and launching it again with the new
value.

### Policy shape (contract version 1)

| Key | Rule |
|---|---|
| `version` | the integer `1` |
| `mode` | `local` or `remote`; a `local` policy names loopback targets, a `remote` one public HTTPS targets, and an origin of the other kind is not a target |
| `targets` | 1 to 8 entries; each carries exactly `origin` and `evidenceMode` |
| `origin` | scheme, host, and port only: no path, credentials, query, or fragment; unique across targets; the host is an IP literal or a hostname of `a-z`, `0-9`, `.`, `-` and `_` only that does not start with `.`, so a wildcard such as `https://*.example.com` and a host such as `https://.example.com` are refused |
| `evidenceMode` | the literal `declared-safe`; contract v1 supports no other mode |
| `networkOnlyOrigins` | optional; 1 to 8 origins the application's pages may request and no navigation command may open. Each follows the `origin` rule above, is unique, and is never also a target. A `remote` policy accepts non-loopback `https://` only; a `local` policy accepts a loopback origin or a non-loopback `https://` one with a public address, resolved and pinned like a remote target's |
| `routes` | not part of the contract; a list a policy written for the earlier contract still carries is checked for its shape — 1 to 64 page paths, each starting with `/`, carrying no `?`, `#`, or `*`, already normalized and unique — and then ignored, so it narrows nothing |

No other key is accepted at either level. A target approves its origin, and with it every page
on that origin at any path — `/teams/42/sprints/7` as much as `/` — so a route whose identifiers
change on every run needs no declaration. An approval never carries over to another origin: the
gate judges the origin of every navigation command it sees — opening the browser, `goto` and
`tab-new` — and the API and asset requests a page makes only have to hit an origin in the run
config.

### Network-only origins

A page that calls a REST API, an OIDC discovery document or a token endpoint on another origin,
opens a WebSocket to another host or port, or sends a request that is redirected to another
origin, needs the browser to reach that origin, but declaring it as a target would make it
navigable and evidence-eligible. List it in `networkOnlyOrigins` instead, and in the recipe under
`validate.networkOnly`. A WebSocket endpoint is listed by the `http` or `https` origin of its
host and port: `https://rt.example.com` for `wss://rt.example.com`, `http://127.0.0.1:9090` for
`ws://127.0.0.1:9090`. A plain `ws://` endpoint outside loopback has no such origin, because no
plain-HTTP origin outside loopback is admitted, so the browser does not reach it:

```bash
ZENSU_VERIFY_NAVIGATION_POLICY_V1='{"version":1,"mode":"remote","targets":[{"origin":"https://app.example.com","evidenceMode":"declared-safe"},{"origin":"https://login.example.net","evidenceMode":"declared-safe"}],"networkOnlyOrigins":["https://api.example.com","https://issuer.example.net"]}' claude
```

The skill passes each one to the run-config helper with `--network-only-origin`, and the run
config allows it beside the targets. The gate then lets the pages request it, while `open`,
`goto` and `tab-new` aimed at it are denied with their own reason, and no consent record is
written for it. These limits are stated rather than hidden:

- The browser knows one class of allowed origin, so a page can still navigate itself onto a
  network-only origin, by a link click, a form, a script or a server redirect, and the call that
  triggered it prints that page's URL and title. `go-back`, `go-forward`, `reload` and
  `tab-select` carry no URL, so the gate cannot judge where they land either. The skill reads the
  `Page URL` line after every navigating call and ends the scenario there, reading nothing else
  from that page.
- A click can open a new tab on a network-only origin. The skill reads `tab-list` before every
  `tab-select`, never selects such a tab, and closes it instead.
- A frame that a target page embeds from a network-only origin renders inside that page, so its
  content appears in that page's snapshot and screenshot, like data the page fetched.
- Page code on a target can send data to every network-only origin, including what the skill
  types into a form. The list is yours, declared in the launch environment, bounded at 8 exact
  origins, and in remote mode public `https://` only, pinned to an approved address, so no entry
  reaches a private, metadata or loopback address.
- Page code can open a WebSocket connection to a listed host and port only, under any scheme:
  the network fence admits a host and port, and the scheme-exact check covers HTTP(S) requests.
  WebRTC over UDP is not fenced.

Consent mode has no network-only class: the helper refuses `--network-only-origin` without a
policy. A loopback API origin of a local run, or a public HTTPS one of a remote run, is then
passed as an ordinary origin and covered by the consent prompt; a local application that calls a
non-loopback API needs a launch-time policy.
`policy contains unknown or missing keys` from an older installation means it predates the key:
it refuses such a policy rather than misreading it.

### Checking the policy before the run

The skill runs this preflight once for every origin the run navigates before its first browser
call:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --check-policy <local|remote> "<origin>" declared-safe
```

and, instead of it, this one for every network-only origin, because the `declared-safe` form
refuses a network-only origin as a navigation target:

```bash
node "${CLAUDE_PLUGIN_ROOT}/scripts/verify-browser-config.js" --check-policy <local|remote> "<origin>" network-only
```

Each form judges its target as the gate judges that kind of origin, and starts no browser. Before it judges the target
it runs the readiness check of the run-config helper: both consent hooks must be registered on a
matcher that covers `Bash` and `PowerShell`, the `@playwright/cli` manifest of the `playwright-cli` on the `PATH`
of the caller must name the measured version, and no empty or relative `PATH` entry may come
before or hold that `playwright-cli`, so a run from a terminal judges the `PATH` of that
terminal. Section 5 lists those refusals and their fixes. It prints `policy` when the policy
names the target, and the `declared-safe` form prints `consent` for any other origin the floor
admits, a remote one included; both exit `0`. Only `policy` proves that a policy approves the
origin. The `network-only` form has no consent answer: without a policy it refuses. A refusal prints `zensu verify browser config: <reason>` on stderr
and exits `1`. Run it from a terminal with `${CLAUDE_PLUGIN_ROOT}` replaced by the installed
plugin directory, or let the skill run it, which reports a refusal as PARTIAL with that reason.
The messages you will meet:

| Message | Cause |
|---|---|
| `local navigation policy accepts loopback origins only: 127.0.0.0/8, [::1] or localhost` | a local origin uses a hostname other than `localhost`, for example `app.localhost` or `localhost.` |
| `<origin>: origin is network-only in the navigation policy: …` | a network-only origin was checked with `declared-safe`, or passed to the helper as `--origin`; it is never a page to open |
| `<origin>: origin is not a network-only origin of the navigation policy` | the origin checked with `network-only` is not in `networkOnlyOrigins` |
| `a network-only origin needs the parent-environment navigation policy; …` | a network-only check or `--network-only-origin` without a policy; consent mode has no network-only class |
| `a network-only origin outside loopback requires HTTPS` | a local policy or check names a non-loopback network-only origin over `http://` |
| `an origin must name its host exactly: …` | an origin in either policy list, the checked origin or a run-config origin uses a wildcard or another pattern character in its host, or its host starts with a dot |
| `usage: verify-browser-config.js --check-policy <local\|remote> <origin> <declared-safe\|network-only>` | the call carries an operand the preflight does not take, such as the route the earlier contract checked; drop it |
| `the navigation policy in the launch environment is invalid: <rule>` | the policy breaks its contract; the rule names which part, for example `policy contains unknown or missing keys` |
| `the browser consent gate is not ready (…)`, or a reason that says `so no run config is written` | the readiness check failed before the target was judged; section 5 names each cause and its fix |

`/zensu:doctor` checks the policy's contract too and reports an invalid one as
`verify-feature: ZENSU_VERIFY_NAVIGATION_POLICY_V1 is set but invalid (…)`; the preflight above
is the only check of a particular origin.

## 2. Local mode

Local mode proves the code in the current worktree, so the application has to be started from
that worktree. Under a policy in a session that cannot show the prompt, it must run on an origin the policy
already names; the port rules below are for that case.

- **A loopback origin.** The origin is `http://` or `https://` plus a loopback IP address
  (`127.0.0.1`, any other `127.0.0.0/8` address, or `[::1]`) or the exact name `localhost`, and
  the port. Use `localhost` when the app's CORS allow-list, cookies or auth callback name it;
  `localhost` and `127.0.0.1` are different origins, so pick the one the app expects and use it
  everywhere. Chrome resolves `localhost` itself, to `[::1]` and `127.0.0.1`, without asking DNS
  or `/etc/hosts`, so an app bound to either family is reached. Every other hostname is
  rejected — `app.localhost`, `localhost.` and `/etc/hosts` aliases included — because the gate
  refuses to trust DNS for a boundary decision.
- **An API on another origin goes into the recipe under `validate.networkOnly`.** The browser
  connects to no host and port outside the run config, so a frontend on
  `http://localhost:4200` that calls an API on `http://localhost:9090` needs both origins in the
  run config. A WebSocket endpoint on another port and the target of a redirect are declared the
  same way, the WebSocket endpoint by the `http` or `https` origin of its host and port.
  List the API origin in the recipe's `validate.networkOnly.origins`. In consent mode
  the skill passes it as an ordinary origin, and one prompt covers both; under a policy that
  lists it in `networkOnlyOrigins`, the pages may request it and no navigation command may open
  it. `auth.baseUrl` stays the navigable authentication origin, for a login page you sign in on.
- **The port is fixed before launch.** The policy carries it, so the application must bind
  exactly that port and fail rather than fall back to another one (Vite's `--strictPort`, or
  an explicit bind in your own script). A server that silently moves to a free port produces
  an origin the policy does not name, and the run ends PARTIAL before the browser opens.
- **A dynamically chosen port needs two sessions.** If your stack picks its own port, do one
  discovery run to learn it, then exit and launch Claude Code again with that exact origin in
  the policy. The recipe has to reproduce the same port on the second run; a port that changes
  on every start cannot be verified under this contract.
- **Per-run ports come from the launching shell.** The recipe may not hard-code a shared port,
  so export the port beside the policy and let the recipe's commands read it. They run through
  `Bash` inside the same session and inherit that environment. The plugin never reads that
  variable; only your scripts do.

```bash
export VERIFY_PORT=4173
export ZENSU_VERIFY_NAVIGATION_POLICY_V1="{\"version\":1,\"mode\":\"local\",\"targets\":[{\"origin\":\"http://127.0.0.1:${VERIFY_PORT}\",\"evidenceMode\":\"declared-safe\"}]}"
claude
```

Then, inside the session:

```
/zensu:verify-feature <what to verify> --route=/inventory
```

When a login is needed the skill opens a visible browser window; keep the machine attended,
because the login happens by you typing into that window.

## 3. The runtime recipe

For local mode the skill resolves the runtime in this order and stops with PARTIAL when
nothing fits:

1. `--config=<path>`, else `.zensu/runtime.yaml`, else `.zensu/autopilot.yaml`, inspected as a
   **candidate** against the rules below;
2. in an interactive session, the guided setup: ONE `AskUserQuestion` offering to write
   `.zensu/runtime.yaml` with the user, after which resolution restarts at step 1;
3. otherwise PARTIAL, listing the missing startup, readiness, base-URL, auth, fixture,
   isolation, and teardown facts. The skill never invents commands.

The design decisions behind consent mode, its residuals and the alternatives that were weighed
are recorded in [verify-feature-consent-spec.md](verify-feature-consent-spec.md).

The consent gate reads no recipe: its prompt names no route. `/zensu:doctor` resolves the
recipe in exactly one place, `resolveRecipeFile` in `hooks/lib/verify-consent-v1.js`, which
prefers `.zensu/runtime.yaml` over `.zensu/autopilot.yaml` and skips a symlinked candidate, to
tell `consent mode ready` from `consent mode ready, no runtime recipe`. `--config=<path>` steers
the SKILL and is not consulted there.

A candidate recipe is accepted only when all of this is explicit and consistent:

- every service has a startup command and a readiness command;
- every started resource has a scoped `down` command, or stays a foreground child whose exact
  PID the run owns;
- host ports and resource names are per-run inputs, not fixed shared values;
- application and authentication base URLs, fixture setup, and cleanup all refer to the same
  run-specific runtime;
- the browser base URL is a run-specific literal or the output of a checked-in
  `validate.baseUrlCommand`, run only after readiness, and in a session that cannot show the
  prompt it matches an origin in the policy byte for byte.

Rejected by rule: fixed-port Compose stacks, shared container or resource names, daemonized
services nobody owns, and recipes whose teardown scope is ambiguous. A rejected candidate is
never executed, not even partially; the report says why.

### Minimal recipe for an ordinary project

`skills/autopilot/rules/config.md` defines the file. This is the smallest shape the verifier
accepts for an unauthenticated single-service app. Autopilot-only keys such as `vcs` and
`gates` may be present but are not needed for a verification run:

```yaml
version: 1

services:
  - name: web
    up: "./scripts/verify-runtime.sh up"
    ready: "./scripts/verify-runtime.sh ready"
    down: "./scripts/verify-runtime.sh down"

auth:
  mode: none
  artifact: none

validate:
  driver: browser
  baseUrlCommand: "./scripts/verify-runtime.sh url"
  navigationBroker:
    contractVersion: 1
    policyEnv: ZENSU_VERIFY_NAVIGATION_POLICY_V1
  evidenceSafety:
    contractVersion: 1
    mode: declared-safe
    dataClassification: synthetic
    containsPersonalData: false
    containsSecrets: false
```

`validate.navigationBroker` keeps its name so existing recipes stay valid; it declares the
policy of section 1 and is optional in consent mode.

The script behind it is yours. The contract it has to meet:

- `up` starts the app bound to `127.0.0.1:$VERIFY_PORT`, refuses to start when that port is
  taken, records the PID it started, and returns;
- `ready` exits `0` only when the app answers on that origin; a `sleep` is not readiness
  evidence;
- `url` prints exactly `http://127.0.0.1:$VERIFY_PORT` and nothing else; the skill compares
  it with the policy again before navigating;
- `down` stops only the PID it recorded and removes only its own state. The skill runs it byte
  for byte as a standalone Bash call on success, failure, and cancellation, so it must also
  succeed when nothing is running any more.

`evidenceSafety` is optional and gates nothing: `declared-safe` records the claim that
checked-in fixtures or seed data make the application synthetic or pre-classified
non-sensitive. Which pages may reach the model is decided by the origin alone — every page, at
any path, on an origin the policy names or you approved at the consent prompt. A `routes` list
left in the block by the earlier contract is ignored.

A complete working example is the eval fixture:
`evals/verify-feature/test-projects/live-app/.zensu/autopilot.yaml`, with
`scripts/fixture-runtime.sh` beside it. It starts one owned Node process on `127.0.0.1`, keeps
PID and lease files in a private state directory, and takes its exact port from a variable
the launching shell exported.

## 4. Remote mode

Remote mode proves code that is already deployed. It boots nothing and needs no runtime
recipe; it needs a validated base URL, and you approve its origin at the permission prompt
every time the browser opens:

```
/zensu:verify-feature <what to verify> --mode=remote --base-url=https://preview.example.com --route=/inventory
```

A session that cannot show the prompt — bypass permissions or `dontAsk`, where an unattended run
belongs — needs the remote policy instead, exported by the shell that launches Claude Code:

```bash
ZENSU_VERIFY_NAVIGATION_POLICY_V1='{"version":1,"mode":"remote","targets":[{"origin":"https://preview.example.com","evidenceMode":"declared-safe"}]}' claude
```

- The origin must be non-loopback `https://`. The run-config helper resolves the hostname,
  rejects any answer that is not globally routable (RFC 1918, CGNAT, link-local, ULA, and the
  rest), rejects a mix of public and non-public answers, and pins the browser to the approved
  address so a later DNS change cannot redirect it. The gate refuses to open a run config whose
  remote hostname carries no pin, names a pattern instead of a host or starts with a dot.
- The base URL is validated in memory before anything else happens: absolute, `https://`, no
  userinfo, no query, no fragment. A signed or token-bearing preview link is rejected and
  never echoed; use a credential-free entry URL plus a visible login in the headed browser.
- Authentication is credential-blind: you log in yourself in the browser the skill opens, or a
  recipe's login script signs a dedicated test account in (section 6), and
  every page of the approved origin is then in scope, protected pages included, at any path.
  Without a login, authenticated scenarios are skipped and the run is PARTIAL. A configured
  `auth.appOrigin` must equal the validated base URL's origin exactly.
- An API, OIDC issuer, token endpoint or WebSocket endpoint on another origin, and the target of
  a redirected request, is a network-only origin: list it in
  the recipe's `validate.networkOnly.origins`, whose `appOrigin` must equal the validated base
  URL's origin exactly, as `auth.appOrigin` must, and under a policy also in its
  `networkOnlyOrigins`. Without a policy the skill passes it as one more origin, asked in the
  same prompt and never navigated to. Every such hostname is resolved and pinned like a
  target's. A hosted login page you sign in on is navigated, so it stays a target.
- Remote mode verifies what is deployed at that URL, not the files in your worktree. The skill
  says so before its first browser call, and the verdict stays PARTIAL unless a deployment
  identity ties that URL to the branch under test.

## 5. Where a run stops, and why

| Symptom | Cause | Fix |
|---|---|---|
| PARTIAL; reason starts `remote-target-needs-parent-environment-policy` | a remote origin outside a policy in a session that cannot show the permission prompt: bypass permissions, `dontAsk`, or no permission mode reported | switch the session to Manual or Auto (CLI: `--permission-mode default` or `auto`), or relaunch Claude Code with the remote policy of section 4 |
| PARTIAL; reason names `origin is not a target of the navigation policy` | a policy is present, the origin is of the policy's kind but not one of its targets, and the session cannot show the permission prompt | add the origin to the policy and relaunch Claude Code, or switch the session to Manual or Auto so the origin is asked |
| PARTIAL; reason names `origin is not of the kind the navigation policy names` | a policy is present, the origin is of the other kind — a loopback origin under a remote policy, or a remote one under a local policy — and the session cannot show the permission prompt | switch the session to Manual or Auto so the origin is asked, or relaunch Claude Code with a policy whose mode fits the origin; adding the origin to the present policy makes that policy invalid |
| `--check-policy` prints `consent` and a stderr note that the policy does not name every origin checked | a policy is present but does not name that origin; the preflight cannot see the permission mode | in Manual, Accept edits, Plan or Auto mode nothing: the origin is asked. Under bypass permissions or `dontAsk` the gate denies it at `open`, so stop before booting anything and fix the policy or the mode |
| the permission prompt was answered No | you declined the origin | re-run and answer Yes. Nothing in the recipe replaces that answer: consent is per origin, and there is no route list to declare |
| PARTIAL; `consent mode ready, no runtime recipe` in `/zensu:doctor` | nothing tells the skill how to start the app | run `/zensu:verify-feature --setup`, or pass `--attach=<loopback-origin>` |
| PARTIAL; reason names `loopback origins only` | local origin spelled with a hostname other than `localhost` | use `localhost`, `127.0.0.1` or `[::1]` consistently in the policy, the recipe, and the `baseUrlCommand` output |
| the page loads, but its API calls fail with `net::ERR_BLOCKED_BY_CLIENT` | the API runs on an origin the run config does not name | declare that origin in the recipe's `validate.networkOnly.origins` (and, under a policy, in its `networkOnlyOrigins`), or as the recipe's `auth.baseUrl` when it is a login origin you navigate, so the run config allows it next to the page's origin |
| the page loads, but a WebSocket, a shared worker's request or a redirected request fails with `net::ERR_PROXY_CONNECTION_FAILED` | the endpoint, or the target of the redirect, is on a host and port the run config does not name, and the network fence refused the connection | declare it the same way: a WebSocket endpoint by the `http` or `https` origin of its host and port, a redirect target by its own origin |
| `open` is denied with a reason that ends `write the run config again with the run-config helper of this installation` | the run config has another shape than this installation's gate accepts: another installation of the plugin wrote it, for example before an update, or it was written by hand | start `/zensu:verify-feature` again in a session started, or reloaded with `/reload-plugins`, after the update, so the helper and the gate come from one installation |
| `open` is denied with `the launch environment sets PLAYWRIGHT_DISABLE_SERVICE_WORKER_NETWORK, …` | that variable takes a service worker's requests out of the request interception the run config relies on, and it is set in the environment Claude Code started with | unset it and relaunch Claude Code |
| the run-config helper stops with `the launch environment sets <variable>, …, so no run config is written` | the shell the helper runs in sets `PLAYWRIGHT_DISABLE_SERVICE_WORKER_NETWORK` or a `PLAYWRIGHT_MCP_*` variable, from the environment Claude Code started with or from a shell profile | unset it where it is set and start the run again |
| PARTIAL; the `baseUrlCommand` output differs from the policy origin | the app bound another port, or the printed URL carries a path | bind the port strictly; print the bare origin |
| PARTIAL; the recipe was rejected | one of the acceptance rules above is not met | the report names the missing fact; fix the recipe |
| PARTIAL; `playwright-cli` not found | it is not installed or not on `PATH` | `npm install -g @playwright/cli@0.1.25` (`brew install playwright-cli` is unpinned), then run `/zensu:doctor` |
| PARTIAL before any browser call; reason starts `the browser consent gate is not ready (consent hook: …; consent recorder: …)` | the run-config helper checks readiness in the `--check-policy` preflight and again before it writes a run config: the hook's file is missing or `hooks/hooks.json` does not register it on a matcher that covers both `Bash` and `PowerShell` (`unregistered`), or the helper could not determine its registration (`unknown`) | run `/zensu:doctor`, whose `verify-feature` row names the cause, and reinstall the plugin; do not start `/zensu:verify-feature` until that row clears |
| PARTIAL before any browser call; reason says `so no run config is written; install the measured version with …` | the `@playwright/cli` package manifest of the `playwright-cli` on `PATH` does not declare the measured version: it names another version or another package, the helper could not judge it, or there is no manifest at all. The manifest in the `node_modules/@playwright/cli` directory beside the `playwright-cli` found on `PATH` is read first, so a wrapper script in a directory that holds one naming the measured version is accepted. Any other wrapper script outside the package reads as no manifest, whose reason says the binary resolves to no such manifest — unless a `package.json` sits in the directory of its resolved path or one of the three above it, which then answers as another package or as one the helper cannot judge. A version the binary prints about itself is never accepted | run the install command the reason names; for a wrapper script, also put the directory npm installs `playwright-cli` into first on `PATH`, ahead of the wrapper — the reason says so only when the wrapper resolves to no manifest, and the `PATH` order has to change either way |
| PARTIAL before any browser call; reason names `an empty PATH entry` or `the relative PATH entry` | an empty `PATH` entry (a leading or trailing `:`, or `::`) or a relative one such as `node_modules/.bin` comes before, or holds, the `playwright-cli` found on `PATH`; the shell reads it against each call's working directory, so a gated call could run another binary than the one measured | remove that entry from `PATH`, or move it behind the directory that holds `playwright-cli` |
| the browser does not start because Chrome is missing | the run config uses the system Chrome channel | approve `playwright-cli install-browser` when the skill asks, or install Chrome yourself |
| a `playwright-cli` call is denied with `Zensu browser consent gate denied the playwright-cli call: …` | the call used a command, flag, session or shape the gate does not admit | the reason names the rule; a shape denial — one that objects only to how the call is spelled — is re-issued once as one plain call with single-quoted literal arguments, and any other denial leaves the affected scenario PARTIAL rather than worked around |
| a Bash call is denied with `Zensu browser consent gate denied the playwright-cli call:` and the reason `prefilter library unavailable`, `node unavailable`, `decision module absent or symlinked` or `decision module failed` | the consent hook cannot judge the call, because a part of the plugin is missing or broken or `node` is not on `PATH`. Without its prefilter library the hook denies every Bash call whose payload names `playwright` or `zensu-verify`, not only browser calls; in a project whose path names either word that is every Bash call except the recognized `/zensu:doctor` and adoption commands on a POSIX host with `node` | run `/zensu:doctor` and reinstall the plugin even when its `verify-feature` row reads ready: that row names a missing prefilter library and a missing, symlinked or unloadable decision module, but it tests the library for existence only, cannot see a module that loads and then fails, and looks for `node` on the `PATH` of its own shell, stopping before that row when it finds none; for `node unavailable`, put `node` on the `PATH` of the environment that launches Claude Code |
| PARTIAL; a navigation failed with `net::ERR_PROXY_CONNECTION_FAILED` | the application redirected the browser to a host and port outside the run config, and the browser refused the connection | fix the redirect, or add that origin to the run when it is part of the feature (in a session that cannot show the prompt, to the policy too) |
| after updating the plugin, a `permissions` rule for the browser no longer applies | the plugin no longer ships a Playwright MCP server, so rules for `mcp__plugin_zensu_playwright__…` or `mcp__plugin_zensu_zensu-browser__…` match nothing | delete an `allow` rule written for them, which grants nothing now; re-spell a `deny` or `ask` rule for the Bash command, for example `Bash(playwright-cli:*)`, because until then it restricts nothing; the Browser Consent Gate section of [gates.md](gates.md) explains the change |
| PARTIAL; a scenario names a missing tool such as `xcrun`, `adb`, `maestro` or `tmux` | the driver's toolchain is not on `PATH`, and no lower rung of its ladder can observe the criterion | install the tool yourself and re-run, or accept the lower rung the report names; the skill asks before it downloads anything |
| PARTIAL; reason `remote mode supports the browser driver only` | `--mode=remote` was combined with a driver other than `browser` | verify the worktree's build in local mode |
| the report's Resources line names a `kept` resource | the run-resource helper could not prove that a device, process, emulator serial, cluster, container or `tmux` socket was the run's own, or the tool that removes it failed | the skill keeps the run directory and names it under Limitations; check that the resource carries the run's `zensu-verify-<run>` prefix, then retry with `verify-run-resources.js teardown --run-dir <dir>` or remove it yourself |
| a desktop scenario is PARTIAL because its data location already exists | the app shares its data location or its credential-store items with a copy installed on this machine, and the recipe names no isolation switch | add `validate.desktop.dataIsolation` to the recipe: a launch argument or environment variable that points the app's data and credential storage at `${ZENSU_VERIFY_RUN_DIR:?}` |
| PARTIAL; `login failed: recipe` | the recipe's `auth` block lacks `mode: login-script`, `artifact: storageState` or a `loginScript`, uses a form other than one `key: scalar` line per key, or, in remote mode, its `appOrigin`, `baseUrl` or `environment` does not fit the run (section 6) | fix the block; the reader takes plain, single- or double-quoted scalars only |
| PARTIAL; `login failed: timeout`, `exit <code>` or `contract` | the login script ran longer than 300 s, exited non-zero, or did not print exactly one `STORAGE_STATE=<path>` line | run the login script yourself in a terminal, with `ZENSU_AUTH_ARTIFACT_DIR` set to an empty directory, and fix it there; the skill never shows its output |
| PARTIAL; `login failed: artifact-path`, `artifact-shape` or `artifact-scope` | the printed path is not a regular file beneath `ZENSU_AUTH_ARTIFACT_DIR`, the file is not Playwright storage state within 1 MiB, 256 cookies and 64 origins, or it holds nothing for the run's origins | write the state file beneath the directory the variable names, and sign the account in on the run's own origin |
| PARTIAL before any browser call; reason starts `the verify-auth read guard is not ready` | a signed-in run needs the verify-auth guard hook registered on a matcher that covers every tool, and `hooks/hooks.json` does not register it (`unregistered`) or could not be read (`unknown`) | run `/zensu:doctor`, whose `verify-feature` row names the cause, and reinstall the plugin |
| `open` is denied because the signed-in state of the run config was already consumed or is missing | an earlier `open` consumed the state, or the file was removed | let the skill run the run-config helper again with `--login-recipe`, which logs in again and writes a fresh state |
| a call is denied with `Zensu verify-auth guard: …` | the call reaches the `auth/` directory of a verify-feature run, where the signed-in state lives | nothing to repair; search or commit text that merely names such a path with the Grep tool or a commit message file |
| a browser CLI call is denied with `Zensu verify-auth guard: this browser CLI call names a /zensu:verify-feature run directory but no zensu-verify session` | the call names a run directory, its config for example, without the `zensu-verify` session the run-config helper printed, so a signed-in config could open on a session the consent gate does not judge | name that session with `-s=<session>` exactly as the helper printed it; to search or commit text that only names the browser CLI beside a run directory, use the Grep tool or a commit message file |

## 6. Signing in with a test account

A recipe can sign the browser in for you, so a run reaches the pages behind a login without a
manual login. You keep the password: the model never sees it, the login script's output or the
browser state.

**What you add.** An `auth` block in `.zensu/runtime.yaml` (or `.zensu/autopilot.yaml`), one
`key: scalar` line per key:

```yaml
auth:
  mode: login-script
  loginScript: "./scripts/verify-login.sh"
  artifact: storageState
```

A remote recipe also sets `appOrigin` (the exact origin of the app), optionally `baseUrl` (the
origin the account signs in on, when it differs), and `environment: test` for a hosted test
environment or `environment: production`. No caller argument names the origin the script signs
in on: in local mode it is the run's own app origin, the first `--origin`, and in remote mode the
one the recipe names, `baseUrl`, which must be one of the run's origins, or `appOrigin` without it.
A local recipe may name that first origin as `appOrigin` or `baseUrl` and nothing else, and
declares no `environment`: in local mode the helper refuses a recipe bound to another origin or
to a deployed environment, so an account meant for a deployed app never signs in on a loopback
origin. That also refuses a split local deployment whose API signs in on another loopback origin.

**What the login script does.** It signs a dedicated test account in against
`$ZENSU_APP_ORIGIN` (or `$ZENSU_AUTH_BASE_URL`), saves a Playwright storage-state file beneath
`$ZENSU_AUTH_ARTIFACT_DIR`, and prints exactly one line, `STORAGE_STATE=<path>`. The run-config
helper runs it with `bash -c` in the project root, in its own process group, with stdin closed
and a 300 s timeout, and never shows its output. Resolve the password inside the script — from
the macOS keychain, `pass` or your password manager's CLI rather than a plain environment
variable, because an `env` dump in the model's shell prints every variable it can see.

**What happens during a run.** The helper keeps only the cookies and storage entries of the
run's origins, writes them owner-only to `auth/storage-state.json` in the run directory, behind
a `.gitignore` of `*`, and names the session `zensu-verify-auth-<run>`. The consent gate checks
that file before `open` — a regular owner-only file of at most 1 MiB holding valid storage state
for the run's origins only — and its prompt says that the browser opens signed in. A loopback
origin is asked once per session for a signed-in `open`, even when the same origin was approved
without state; a remote origin is asked at every `open`; a policy target passes as before. The
browser restores the state at `open`, and the consent recorder deletes the file right after. A
second `open` of the same run config is denied, so a fresh browser means a fresh login.

**Limits.**

- Every cookie, local/session-storage and state command stays denied on every `zensu-verify`
  session, and on a signed-in session `console` and `requests` are denied too, because a
  signed-in page's console and network output can carry credentials. The runtime-signal evidence
  of a signed-in scenario is therefore PARTIAL.
- A signed-in run config opens only on the `zensu-verify-auth-…` session the helper printed: the
  consent gate refuses it on any other `zensu-verify` session, and on every other session it
  refuses a `playwright-cli` call that names a run directory, or that passes a config — through
  `--config` or a `PLAYWRIGHT_MCP_CONFIG` assignment anywhere in the command, behind another
  program included — whose file restores a browser state, cannot be read as JSON, or is a path it
  cannot pin down, such as one another program appends, one read into the variable at run time or
  a `~` the shell expands; `state-load` stays denied. Those refusals bind your own browser skills too:
  their own config that restores a state, an INI config and a config behind a variable are
  refused on any session. The read guard also refuses a `playwright-cli` call that names a run
  directory without naming a `zensu-verify` session. A config the gate never sees still opens a
  signed-in browser on another session while the state file exists, until the first gated `open`
  consumes it: the CLI's default `.playwright/cli.config.json` in the working directory, the
  global `~/.playwright/cli.config.json`, which the CLI merges under every config, a
  `PLAYWRIGHT_MCP_CONFIG` the shell inherited, a flag or variable name assembled at run time, and
  a program that starts `playwright-cli` without naming it in the command.
- The **verify-auth read guard** judges every tool call. It denies every `Read`, `Grep`, `Glob`,
  `NotebookEdit`, `Edit`, `Write` and `MultiEdit` call that reaches
  `.zensu/verify-feature-runs/<run>/auth/`, every Bash or PowerShell command whose text names such
  a path, and a call of any other tool, an MCP file reader or `WebFetch` included, whose input
  names such a path. It is textual: a path assembled at run time, a command run from inside the
  run directory that names the auth directory relatively, a recursive command started at or above
  the run directory (a `grep -r`, `cp -r` or `tar` of the run directory itself), and shell text
  that reaches `auth/` through a symlink or, on Windows, an 8.3 short name are not judged; a
  recursive search relies on the auth directory's `.gitignore`, which ripgrep honours inside a git
  work tree. A tool whose input does not spell the path, such as one that picks files on its own,
  is not judged either, and a prompt or message that spells a path inside `auth/` is refused like
  a file read, while one that only names both words, or a run path outside `auth/` followed by
  punctuation, passes; such an input is read literally and resolves no link. Below a run
  directory it reads a path
  conservatively: a glob, brace, group or expansion that could stand for `auth/` counts as
  `auth/`, so `ls <run>/*.png` passes while `ls <run>/*` and `ls <run>/$NAME` are denied.
- The state file exists from the login until `open`, normally seconds. A refused consent prompt
  or a failed `open` leaves it until Phase 4, which removes the run's `auth/` directory with the
  helper's `--discard-state` before teardown, also when it keeps the run directory; a crash
  before cleanup leaves an owner-only file in that ignored directory.
- In local mode the login signs in on the run's own loopback app origin, which the run chooses; a
  local recipe can confirm that origin but never move it, so a loopback listener the model started
  on that origin would receive the credentials. Give a local recipe a throwaway account that only
  the local app knows, seeded or derived by the run itself, never the password of a shared or
  remote account; a recipe that names another origin or an `environment` is refused in local mode.
- The restored cookies are scoped by host, not by port, and a cookie set on a parent domain
  (`.example.com`) stays valid for its sibling hosts: every approved port of the same host, and
  an approved sibling host a redirect reaches, receive the session cookie.
- What the app renders reaches the model by design. Use a dedicated test account with synthetic
  data, never your own account, and keep pages that show credentials, API keys or session lists
  out of the scenarios.
- Production is an explicit opt-in per recipe (`environment: production`): a test account in an
  isolated organization with synthetic data only.
- A login that needs a second factor or a CAPTCHA a script cannot pass keeps the visible manual
  login, as does a recipe without an `auth` block.

## 7. The evidence report

Every run that creates its run directory writes one evidence report, for PASS, FAIL and PARTIAL
alike: a bundle with a versioned `manifest.json`, the captures it names and a static `index.html`
that shows, per criterion and per matrix row, what was exercised, what was observed and which
capture backs it. It is written locally, needs no Zensu account, no network and no forge CLI, and
the run sends it nowhere but to your own screen
([the evidence report spec](verify-feature-evidence-report-spec.md)).

- **Where it is.** The report to you names it on the line right above the final verdict line, as
  `Evidence report: <path>/index.html`. The store is `evidence-report/v1/` in the plugin's data
  directory, unless your user configuration's `evidence.report.dir` names another directory
  ([Evidence Reports](configuration.md#evidence-reports)).
- **Where you see it.** After the render the run writes the whole report as one page, every image
  inlined, to `.zensu/verify-feature-runs/<id>.html` in your project and shows it to you: in the
  Claude desktop app the page opens in the side panel, and elsewhere the report to you carries a
  command that opens it, right above the location line. You get that command in the desktop app
  too when the panel cannot show the page, for example after `/zensu:adopt-session --reanchor`
  moved the session to another worktree. The page is written only where the work tree that holds
  that directory ignores it, so a project below the top of its repository needs an ignore line of
  its own, which the run names. When git does not ignore the page, or the report is above the
  64 MiB export cap, the run names the cause and gives the command for the store's `index.html`
  instead. The newest 5 pages stay, and each export removes older ones. The page is a copy: the
  report in the store stays the original. Tools that do not read `.gitignore`, such as a container
  build, still see it.
- **How long it stays.** The store keeps the newest 30 reports of each repository
  (`evidence.report.keep`) and at most 2 GiB in all (`evidence.report.maxBytes`); each
  `--report-begin` deletes the oldest reports beyond those limits, sparing an unrendered report
  touched in the last 14 days. No verb deletes one report: remove its `<id>` directory and the
  `<id>.binding.json` beside it in the store. Setting `evidence.report.enabled` to `false` deletes
  none of the reports already stored.
- **What it holds.** The screenshots and text captures the run wrote beneath its run directory and
  inspected, the requests and console signals of an unauthenticated target, and every matrix row
  with its expected and observed text. A screenshot that a host tool returns only to the
  conversation cannot enter it, so each driver that has a screen or an output also writes a file
  capture, and a browser screenshot is taken at 1440 by 900. The capture rules keep credentials,
  tokens, cookies, personal data, raw console and log lines and a run's signed-in state out of it.
  As a backstop a text that matches a secret pattern is refused and local paths are replaced
  before anything is stored, but nothing scans a screenshot or finds personal data in free text,
  so a signed-in run uses the dedicated test account with synthetic data of section 6.
- **How a screenshot is stored.** As captured, or as a lossless WebP when libwebp's `cwebp` and
  `dwebp` are installed and the report found that the WebP decodes to the captured pixels. A
  screenshot it could not verify stays a PNG, and the line the add prints names the reason.
  `evidence.report.webp` set to `off` keeps every PNG, and on Windows every screenshot stays a
  PNG ([Evidence Reports](configuration.md#evidence-reports)).
- **When a report stays PNG although libwebp is installed** and no line names a reason, one of
  four things holds: `evidence.report.webp` is `off`, the run is on Windows, no absolute `PATH`
  entry of the shell that runs the verb holds `cwebp`, or the pair found there was not accepted.
  The first `PATH` entry that holds `cwebp` decides: `dwebp` has to sit beside it, and both have
  to lie outside the project, in a place that not everyone may write or replace through a
  directory above it.
- **What the page can do.** `index.html` carries no script and, when this release or a later one
  rendered it, a Content-Security-Policy that allows only images and the page's own style sheet.
  Opened from disk in Chrome, Safari or Firefox it sent no request to a network when it was
  measured. The policy still lets an image from another local file load and does not keep a link
  from being followed, and Firefox does not apply it to files on your disk
  ([the evidence report spec](verify-feature-evidence-report-spec.md), section 6.6).
- **Its verdict is the run's verdict.** The report refuses a verdict its own records contradict,
  and the run then renders the verdict the refusal names, unless it only lacked the row of a
  criterion it passed, which it writes first; the report and the chat state the same verdict. A
  PASS is refused when a criterion or a P0 row failed or did not pass (`verdict.contradiction`),
  when nothing passed (`verdict.empty`), in a local run in matrix mode when the working tree
  changed between begin and render or could not be fingerprinted (`verdict.tree-changed`; a file
  that a runtime, fixture or authentication step writes outside `.zensu/` and git does not ignore
  is enough, and a project that was outside git at begin is exempt), and when a criterion passed
  through `browser`, `mobile` or `desktop` without an image (`criterion.no-image`; a `desktop`
  criterion off macOS has no file capture, so in matrix mode it ends partial). Setting
  `evidence.report.enabled` to `false` turns the report and these refusals off together.
- **One lane.** While a report is begun, the run drives every row in one lane, because a report
  takes only the files of its own run directory; parallel lanes run only when no report is begun.
- **When there is none.** With `evidence.report.enabled` set to `false` no report is written, and
  the report to you has no location line. When a report cannot begin, for example because git
  does not ignore the run directory, the run goes on with its verdict unchanged, writes
  `Evidence report: none — <cause>` as the location line and names the remedy under Limitations;
  it never edits `.gitignore` itself. The ignore rule for `.zensu/verify-feature-runs/` is in
  [the build workflow](build-workflow.md#publication-safety-of-the-plan-and-log).
- **Earlier reports.** Ask for them: `--report-list` lists this repository's reports, newest
  first, and `--report-export --report <id>` writes one shareable `export.html` with every image
  inlined. Asked to show you an earlier report, the run exports it with `--to-project` and shows
  that page as above.
