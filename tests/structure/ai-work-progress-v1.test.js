'use strict';

const assert = require('node:assert/strict');
const childProcess = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');

const ROOT = path.resolve(__dirname, '..', '..');
const LIB = path.join(ROOT, 'hooks', 'lib');
const MODULE = path.join(LIB, 'ai-work-progress-v1.js');
const progress = require(MODULE);
const core = require(path.join(LIB, 'session-control-core-v1.js'));
const packets = require(path.join(LIB, 'review-packet-v1.js'));
const { DISPATCHER_MODULE, dispatcherEvent } = require(path.join(LIB, 'hook-registration-v1.js'));
const CONTRACT = require('./fixtures/work-status-vocabulary.v1.json');
const MANIFEST = JSON.parse(fs.readFileSync(path.join(ROOT, 'hooks', 'hooks.json'), 'utf8')).hooks;
const VERSION = require(path.join(ROOT, '.claude-plugin', 'plugin.json')).version;
const WRAPPER = path.join(ROOT, 'hooks', 'ai-work-progress.sh');

const POSIX = process.platform !== 'win32';
const ROOT_USER = POSIX && process.getuid() === 0;
const SESSION = 'progress-session';
const KEY = core.sessionKey(SESSION);
const WORK = '11111111-1111-4111-8111-111111111111';
const NEXT_WORK = '22222222-2222-4222-8222-222222222222';
const PRODUCT = '33333333-3333-4333-8333-333333333333';
const HEAD = 'a'.repeat(40);
const ACCOUNT = 'c'.repeat(16);
const HOST = os.hostname().split('.')[0];
const WAIT_MS = 120000;
const DISPATCHED = Object.freeze({ PreToolUse: 'pre', PostToolUse: 'post' });
const ENTRY = Object.freeze({
  SessionStart: 'session-start-ai-work.sh',
  Stop: 'stop-ai-work-capture.sh',
  UserPromptSubmit: 'ai-work-progress.sh',
  PermissionRequest: 'ai-work-progress.sh',
  StopFailure: 'ai-work-progress.sh',
  Interrupt: 'ai-work-progress.sh',
  SessionEnd: 'ai-work-progress.sh',
});
const STUB = `#!/bin/sh
case "$1 $2" in
  'ai-work report') ;;
  *) exit 1 ;;
esac
call="$(mktemp -d "$ZP_CALLS/call.XXXXXXXX")" || exit 1
: > "$call/started"
for argument in "$@"; do printf '%s\\n' "$argument"; done > "$call/args"
cat > "$call/stdin"
env > "$call/env"
pwd -P > "$call/cwd"
[ -z "\${ZP_SLEEP:-}" ] || sleep "$ZP_SLEEP"
while [ -n "\${ZP_HOLD:-}" ] && [ -e "$ZP_HOLD" ]; do sleep 0.1; done
: > "$call/finished"
case "\${ZP_MODE:-ok}" in
  unsupported) printf '{"status":"unsupported"}\\n' ;;
  unknown) printf 'error: unknown command "report" for "zensu ai-work"\\n' >&2; exit 1 ;;
  fail) exit 7 ;;
esac
`;

const STOPWATCH = `
const Module = require('node:module');
const { performance } = require('node:perf_hooks');
const load = Module._load;
Module._load = function (request, parent, isMain) {
  if (isMain || !request.endsWith('ai-work-progress-v1.js')) return load.call(this, request, parent, isMain);
  const used = process.cpuUsage();
  const started = performance.now();
  const loaded = load.call(this, request, parent, isMain);
  const report = (...args) => {
    const reported = loaded.report(...args);
    const wall = performance.now() - started;
    const { user, system } = process.cpuUsage(used);
    require('node:fs').appendFileSync(process.env.ZP_TIMES, JSON.stringify({ reported, wall, cpu: (user + system) / 1000 }) + '\\n');
    return reported;
  };
  return { ...loaded, report };
};
`;
const REVIEWED = Object.freeze({ active: true, vanilla: true, implComplete: true, reviewTicket: `rt_${'0'.repeat(32)}`, reviewTicketConsumed: true });

const delay = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

function executable(file, body) {
  fs.writeFileSync(file, body, { mode: 0o755 });
  fs.chmodSync(file, 0o755);
}

function bareGit(directory, branch) {
  for (const name of ['objects', 'refs/heads']) fs.mkdirSync(path.join(directory, name), { recursive: true });
  fs.writeFileSync(path.join(directory, 'HEAD'), `ref: refs/heads/${branch}\n`);
}

function goalReceipt(overrides = {}) {
  return {
    schema: 1,
    scope: { workScope: 'product', productId: PRODUCT, crossProductReason: '', taskScope: 'feature', featureId: PRODUCT, featureRevisionId: null, maintenanceReason: '' },
    id: WORK,
    task: 'demo-task',
    title: 'Demo task',
    criteria: 'v1',
    apiUrl: 'https://api.zensu.dev',
    startHead: HEAD,
    ...overrides,
  };
}

function fixture(t, { receipt = goalReceipt(), branch = 'feature/reporter', folder = 'demo-worktree' } = {}) {
  const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'zensu-progress-')));
  const at = (name) => path.join(base, name);
  const fx = {
    base,
    repo: at(folder),
    git: path.join(at(folder), '.git'),
    home: at('home-of-somebody'),
    bin: at('bin'),
    calls: at('calls'),
    data: at('data'),
    temporary: at('temporary'),
  };
  for (const directory of [fx.repo, fx.home, fx.bin, fx.calls, fx.data, fx.temporary]) fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
  t.after(async () => {
    await settle(fx);
    fs.rmSync(base, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  bareGit(fx.git, branch);
  executable(path.join(fx.bin, 'zensu'), STUB);
  fx.store = path.join(fx.git, 'zensu-ai-work-v1');
  fx.receipt = path.join(fx.store, `${KEY}.json`);
  fx.record = path.join(fx.store, 'reporter', `${KEY}.json`);
  if (receipt !== null) begin(fx, receipt);
  return fx;
}

function begin(fx, receipt) {
  fs.mkdirSync(fx.store, { recursive: true, mode: 0o700 });
  fs.writeFileSync(fx.receipt, typeof receipt === 'string' ? receipt : `${JSON.stringify(receipt)}\n`, { mode: 0o600 });
}

function preload(fx, body) {
  const file = path.join(fx.base, 'preload.js');
  fs.writeFileSync(file, body);
  return { NODE_OPTIONS: `--require ${file}` };
}

function environment(fx, extra = {}) {
  const env = {
    PATH: [fx.bin, path.dirname(process.execPath), '/usr/bin', '/bin'].join(':'),
    HOME: fx.home,
    TMPDIR: fx.temporary,
    LANG: 'C',
    CLAUDE_PLUGIN_ROOT: ROOT,
    CLAUDE_PLUGIN_DATA: fx.data,
    CLAUDE_PROJECT_DIR: fx.repo,
    ZP_CALLS: fx.calls,
    ...extra,
  };
  for (const name of Object.keys(env)) if (env[name] === undefined) delete env[name];
  return env;
}

function registered(event) {
  const phase = DISPATCHED[event];
  const reaches = (hook) => (phase ? dispatcherEvent(hook) === event : hook.command.endsWith(`/hooks/${ENTRY[event]}"`));
  const found = MANIFEST[event].flatMap((group) => group.hooks).filter(reaches);
  assert.equal(found.length, 1, `${event} reaches the reporter through one registration`);
  if (phase) return ['node', [path.join(ROOT, DISPATCHER_MODULE), phase]];
  return ['bash', ['-c', found[0].command.replaceAll('${CLAUDE_PLUGIN_ROOT}', ROOT)]];
}

function payloadOf(fx, event, fields = {}) {
  return { session_id: SESSION, cwd: fx.repo, permission_mode: 'default', hook_event_name: event, ...fields };
}

function fire(fx, event, fields = {}, extra = {}) {
  const [command, args] = registered(event);
  const result = childProcess.spawnSync(command, args, {
    cwd: fx.repo,
    encoding: 'utf8',
    env: environment(fx, extra),
    input: JSON.stringify(payloadOf(fx, event, fields)),
    timeout: WAIT_MS,
  });
  assert.equal(result.error, undefined);
  return { status: result.status, stdout: result.stdout, stderr: result.stderr };
}

function fireAsync(fx, event, fields = {}, extra = {}) {
  const [command, args] = registered(event);
  return new Promise((resolve, reject) => {
    const child = childProcess.spawn(command, args, { cwd: fx.repo, env: environment(fx, extra), stdio: ['pipe', 'ignore', 'ignore'] });
    child.on('error', reject);
    child.on('exit', (status) => resolve(status));
    child.stdin.end(JSON.stringify(payloadOf(fx, event, fields)));
  });
}

function readCalls(fx) {
  return fs.readdirSync(fx.calls)
    .map((name) => path.join(fx.calls, name))
    .filter((directory) => fs.existsSync(path.join(directory, 'finished')))
    .map((directory) => {
      const read = (name) => fs.readFileSync(path.join(directory, name), 'utf8');
      const moment = (name) => fs.statSync(path.join(directory, name), { bigint: true }).mtimeNs;
      return {
        args: read('args').trimEnd().split('\n'),
        cwd: read('cwd').trimEnd(),
        env: Object.fromEntries(read('env').split('\n').filter((line) => /^[A-Za-z_][A-Za-z0-9_]*=/.test(line)).map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)])),
        raw: read('stdin'),
        facts: read('stdin').split('\n').filter(Boolean).map((line) => JSON.parse(line)),
        started: moment('started'),
        finished: moment('finished'),
      };
    })
    .sort((left, right) => (left.started < right.started ? -1 : left.started > right.started ? 1 : 0));
}

function readRecord(fx) {
  return JSON.parse(fs.readFileSync(fx.record, 'utf8'));
}

function patchRecord(fx, change) {
  const record = readRecord(fx);
  fs.writeFileSync(fx.record, JSON.stringify({ ...record, ...change(record) }), { mode: 0o600 });
}

function age(fx, milliseconds) {
  patchRecord(fx, (record) => ({
    at: record.at - milliseconds,
    ...(record.wait ? { wait: { ...record.wait, at: record.wait.at - milliseconds } } : {}),
    ...(record.request ? { request: { ...record.request, asked: record.request.asked - milliseconds, ...(record.request.seen ? { seen: record.request.seen - milliseconds } : {}) } } : {}),
  }));
}

async function until(reached) {
  const deadline = Date.now() + WAIT_MS;
  while (!reached() && Date.now() < deadline) await delay(25);
}

function gone(pid) {
  try {
    process.kill(pid, 0);
    return false;
  } catch (_error) {
    return true;
  }
}

async function settle(fx) {
  let pid = 0;
  try {
    ({ pid } = readRecord(fx));
  } catch (_error) {
    return;
  }
  await until(() => pid === 0 || gone(pid));
}

async function callsAfter(fx, expected) {
  await until(() => readCalls(fx).length >= expected);
  await settle(fx);
  const calls = readCalls(fx);
  assert.equal(calls.length, expected, `the CLI ran ${expected} time(s)`);
  return calls;
}

async function silent(fx, before = 0) {
  await delay(400);
  await settle(fx);
  assert.equal(readCalls(fx).length, before, 'no further CLI call started');
}

function workflowFile(fx) {
  return path.join(fx.repo, ...core.WORKFLOW_STATE_SEGMENTS, `${core.WORKFLOW_STATE_PREFIX}${KEY}.json`);
}

function mintSession(fx) {
  const result = childProcess.spawnSync('bash', [path.join(ROOT, 'hooks', 'session-start-session-control.sh')], {
    cwd: fx.repo,
    encoding: 'utf8',
    env: environment(fx),
    input: JSON.stringify(payloadOf(fx, 'SessionStart', { source: 'startup' })),
  });
  assert.equal(result.status, 0, result.stderr);
  const file = workflowFile(fx);
  assert.ok(fs.existsSync(file), 'the session has a workflow document');
  return (change) => fs.writeFileSync(file, `${JSON.stringify({ ...JSON.parse(fs.readFileSync(file, 'utf8')), ...change }, null, 2)}\n`, { mode: 0o600 });
}

function reviewLog(fx, lines) {
  const log = path.join(fx.repo, '.zensu', 'logs', 'run.log');
  fs.mkdirSync(path.dirname(log), { recursive: true });
  fs.writeFileSync(log, `BUILD STARTED\n${lines}`);
  fs.writeFileSync(path.join(fx.repo, '.zensu', 'state', `edit-landing-${KEY}.json`), JSON.stringify({ schema: 'edit-landing-v2', session: KEY, log: '.zensu/logs/run.log' }));
  return log;
}

const fact = (kind, payload) => (payload === undefined ? { kind } : { kind, payload });
const STARTED = fact('session_started', { harness: 'claude_code', clientVersion: VERSION, branch: 'feature/reporter', worktree: 'demo-worktree' });
const TURN = fact('turn_started');
const OVER = fact('turn_ended');
const asked = (subject) => fact('wait_requested', { subject });
const resolved = (subject, outcome) => fact('wait_resolved', { subject, outcome });
const segment = (phase) => fact('segment_started', { phase });
const segmentEnd = (phase, outcome) => fact('segment_ended', { phase, outcome });

const planned = { fx: null };

function step(record, event, fields = {}, { work = WORK, account = ACCOUNT, now = 1000000, chain, denied = false, subagent = false } = {}) {
  const goal = { session: KEY, work, account, root: planned.fx.repo, gitDir: planned.fx.git, store: planned.fx.store };
  const observation = { event, payload: payloadOf(planned.fx, event, fields), subagent, denied, chain: () => chain };
  const plan = progress.planReport(record, observation, goal, now);
  if (plan === null) return { facts: [], earlier: [], record };
  const main = plan.batches[plan.batches.length - 1];
  const admitted = (facts) => facts.map(({ kind, payload }) => progress.admit(kind, payload)).filter(Boolean);
  return { facts: admitted(main.facts), earlier: plan.batches.slice(0, -1).map(({ work: id, facts }) => ({ work: id, facts: admitted(facts) })), record: plan.record };
}

function known(overrides = {}) {
  return { work: WORK, account: ACCOUNT, at: 1000000, pid: 0, turn: 'open', ...overrides };
}

test('AC-001 every mapped host event reaches the CLI as one batch through its registered hook', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const bash = { tool_name: 'Bash', tool_use_id: 'toolu_bash', tool_input: { command: 'make test', description: 'Run it' } };
  const question = { tool_name: 'AskUserQuestion', tool_use_id: 'toolu_ask', tool_input: { questions: [{ question: 'Which one?' }] } };
  const plan = { tool_name: 'ExitPlanMode', tool_use_id: 'toolu_plan', tool_input: { plan: 'Do it' } };
  const todos = { todos: [{ content: 'Write the tests', status: 'completed' }, { content: 'Wire the hooks', status: 'in_progress' }, { content: 'Ship', status: 'pending' }] };
  const steps = [
    ['SessionStart', { source: 'startup' }, [STARTED]],
    ['UserPromptSubmit', { prompt: 'build it' }, [TURN]],
    ['PreToolUse', question, [asked('question')]],
    ['PostToolUse', { ...question, tool_response: { questions: [], answers: { 'Which one?': 'This one' } } }, [resolved('question', 'answered')]],
    ['PreToolUse', plan, [asked('plan_approval')]],
    ['PostToolUse', { ...plan, tool_response: { plan: 'Do it' } }, [resolved('plan_approval', 'approved')]],
    ['PermissionRequest', bash, [asked('permission')]],
    ['PostToolUse', { ...bash, tool_response: { stdout: 'ok' } }, [resolved('permission', 'granted')]],
    ['PostToolUse', { tool_name: 'TodoWrite', tool_input: todos, tool_response: {} }, [fact('step_progress', { done: 1, total: 3, label: 'Wire the hooks' })]],
    ['PreToolUse', { tool_name: 'Edit', tool_input: { file_path: path.join(fx.repo, 'a.txt'), old_string: 'a', new_string: 'b' } }, [fact('signal', { activity: 'editing' })], 91000],
    ['PreToolUse', { tool_name: 'Read', tool_input: { file_path: path.join(fx.repo, 'a.txt') } }, [fact('signal')], 91000],
    ['PreToolUse', { tool_name: 'Read', tool_input: { file_path: path.join(fx.repo, 'a.txt') }, agent_id: 'agent-1', agent_type: 'Explore' }, [fact('signal', { activity: 'delegating' })], 91000],
    ['Stop', { background_tasks: [{ id: 'abc123', type: 'subagent', status: 'running', description: 'Review' }] }, [fact('signal', { activity: 'delegating' })]],
    ['Stop', {}, [OVER]],
    ['UserPromptSubmit', { prompt: 'go on' }, [TURN]],
    ['StopFailure', { error: 'rate_limit', last_assistant_message: 'API Error' }, [OVER]],
    ['Interrupt', { source: 'user', reason: 'stop', via: 'terminal' }, [OVER]],
    ['SessionEnd', { reason: 'other' }, [fact('session_ended', { reason: 'unknown' })]],
    ['SessionEnd', { reason: 'logout' }, [fact('session_ended', { reason: 'ended' })]],
  ];
  assert.deepEqual([...new Set(steps.map(([event]) => event))].sort(), [...progress.EVENTS].sort());
  for (const [index, [event, fields, facts, older]] of steps.entries()) {
    if (older) age(fx, older);
    assert.equal(fire(fx, event, fields).status, 0, event);
    const calls = await callsAfter(fx, index + 1);
    const call = calls[index];
    assert.deepEqual(call.facts, facts, `${event} ${JSON.stringify(fields).slice(0, 80)}`);
    assert.deepEqual(call.args, ['ai-work', 'report', '--session', KEY, '--batch']);
    assert.equal(call.cwd, fx.repo);
  }
});

test('AC-001 the first event of a goal announces the session, and a new goal closes the earlier one first', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const bash = { tool_name: 'Bash', tool_use_id: 'toolu_begin', tool_input: { command: 'begin' }, tool_response: { stdout: '{}' } };
  assert.equal(fire(fx, 'PostToolUse', bash).status, 0);
  assert.deepEqual((await callsAfter(fx, 1))[0].facts, [STARTED, TURN]);
  begin(fx, goalReceipt({ id: NEXT_WORK }));
  assert.equal(fire(fx, 'PostToolUse', bash).status, 0);
  const calls = await callsAfter(fx, 3);
  assert.deepEqual(calls[1].args, ['ai-work', 'report', WORK, '--session', KEY, '--batch']);
  assert.deepEqual(calls[1].facts, [OVER]);
  assert.deepEqual(calls[2].args, ['ai-work', 'report', '--session', KEY, '--batch']);
  assert.deepEqual(calls[2].facts, [STARTED, TURN]);
  assert.equal(readRecord(fx).work, NEXT_WORK);
});

test('AC-002 nothing starts without an active confirmed goal of the main thread', { skip: !POSIX }, async (t) => {
  const prompt = { prompt: 'build it' };
  const paused = (fx) => fs.writeFileSync(`${fx.receipt}.paused`, 'paused\n');
  const configured = (where, body) => (fx) => {
    fs.mkdirSync(path.join(fx[where], '.zensu'), { recursive: true });
    fs.writeFileSync(path.join(fx[where], '.zensu', 'config.json'), body);
  };
  const cases = [
    ['no receipt', { receipt: null }, null, {}, {}],
    ['another session', {}, null, { session_id: 'another-session' }, {}],
    ['a legacy receipt', { receipt: goalReceipt({ scope: undefined }) }, null, {}, {}],
    ['a receipt without a goal scope', { receipt: goalReceipt({ scope: { workScope: 'product', productId: PRODUCT } }) }, null, {}, {}],
    ['a paused receipt', { receipt: goalReceipt({ capturePaused: true }) }, null, {}, {}],
    ['the pause marker', {}, paused, {}, {}],
    ['the switch in the project layer', {}, configured('repo', '{"hooks":{"aiWorkProgress":false}}'), {}, {}],
    ['the switch in the global layer', {}, configured('home', '{"hooks":{"aiWorkProgress":false}}'), {}, {}],
    ['an unreadable config', {}, configured('repo', '{"hooks":'), {}, {}],
    ['an --agent session', {}, null, { agent_type: 'reviewer' }, {}],
    ['a work-order session', {}, null, {}, { ZENSU_SESSION_TOKEN: 'placeholder' }],
    ['a shell input', {}, null, { prompt: '<system-reminder>\nnote\n</system-reminder>\n\n<bash-input>ls</bash-input>' }, {}],
  ];
  const quiet = [];
  for (const [label, options, prepare, fields, extra] of cases) {
    const fx = fixture(t, options);
    if (prepare) prepare(fx);
    assert.deepEqual(fire(fx, 'UserPromptSubmit', { ...prompt, ...fields }, extra), { status: 0, stdout: '', stderr: '' }, label);
    quiet.push([label, fx]);
  }
  const compacted = fixture(t);
  assert.equal(fire(compacted, 'SessionStart', { source: 'compact' }).status, 0);
  quiet.push(['a compaction', compacted]);
  await delay(400);
  for (const [label, fx] of quiet) {
    assert.equal(fs.existsSync(fx.record), false, `${label} leaves no record`);
    assert.deepEqual(fs.readdirSync(fx.calls), [], `${label} starts no CLI`);
  }
  const control = fixture(t);
  assert.deepEqual(fire(control, 'UserPromptSubmit', prompt), { status: 0, stdout: '', stderr: '' });
  assert.deepEqual((await callsAfter(control, 1))[0].facts, [STARTED, TURN]);
});

test('AC-002 the user-level switch also holds for a hook that gets no HOME', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const homeless = { HOME: undefined, USERPROFILE: fx.home };
  const config = path.join(fx.home, '.zensu', 'config.json');
  const read = { tool_name: 'Read', tool_use_id: 'toolu_read', tool_input: { file_path: 'a.txt' } };
  fs.mkdirSync(path.dirname(config));
  fs.writeFileSync(config, '{"hooks":{"aiWorkProgress":false}}');
  fire(fx, 'PreToolUse', read, homeless);
  fire(fx, 'UserPromptSubmit', { prompt: 'x' }, homeless);
  await silent(fx);
  fs.rmSync(config);
  fire(fx, 'PreToolUse', read, homeless);
  assert.deepEqual((await callsAfter(fx, 1))[0].facts, [STARTED, TURN]);
});

test('AC-002 the dispatcher reports no wait for a question it denied, and nothing for a blocked call or a single check', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  mintSession(fx);
  fire(fx, 'UserPromptSubmit', { prompt: 'x' });
  await callsAfter(fx, 1);
  const ask = { tool_name: 'AskUserQuestion', tool_use_id: 'toolu_ask', tool_input: { questions: [] } };
  const bound = path.join(fx.data, 'session-control', 'v1', 'records', `${KEY}.json`);
  const kept = fs.readFileSync(bound);
  fs.writeFileSync(bound, 'not json');
  const denied = fire(fx, 'PreToolUse', ask);
  assert.equal(denied.status, 0);
  assert.equal(JSON.parse(denied.stdout).hookSpecificOutput.permissionDecision, 'deny');
  await silent(fx, 1);
  fs.writeFileSync(bound, kept);
  assert.equal(fire(fx, 'PreToolUse', ask, { CLAUDE_PLUGIN_ROOT: fx.home }).status, 2);
  const single = childProcess.spawnSync('node', [path.join(ROOT, DISPATCHER_MODULE), 'pre', '--only', 'reviewer-capability'], {
    cwd: fx.repo, encoding: 'utf8', env: environment(fx), input: JSON.stringify(payloadOf(fx, 'PreToolUse', ask)),
  });
  assert.equal(single.status, 0, single.stderr);
  await silent(fx, 1);
  fire(fx, 'PreToolUse', ask);
  assert.deepEqual((await callsAfter(fx, 2))[1].facts, [asked('question')]);
});

test('AC-002 a pause marker without a receipt and a capture directory of another user stay silent', { skip: !POSIX }, async (t) => {
  const fx = fixture(t, { receipt: null });
  const other = path.join(fx.base, 'other-project');
  const store = path.join(other, '.git', 'zensu-ai-work-v1');
  bareGit(path.join(other, '.git'), 'other');
  for (const directory of [store, fx.store]) fs.mkdirSync(directory, { mode: 0o700 });
  fs.writeFileSync(path.join(store, `${KEY}.json`), JSON.stringify(goalReceipt()));
  const elsewhere = { CLAUDE_PROJECT_DIR: other };
  fs.writeFileSync(`${fx.receipt}.paused`, 'paused\n');
  fire(fx, 'UserPromptSubmit', { prompt: 'x' }, elsewhere);
  await silent(fx);
  fs.rmSync(`${fx.receipt}.paused`);
  fire(fx, 'UserPromptSubmit', { prompt: 'x' }, { ...elsewhere, ...preload(fx, 'process.getuid = () => 4242;') });
  await silent(fx);
  fire(fx, 'UserPromptSubmit', { prompt: 'x' }, elsewhere);
  assert.equal((await callsAfter(fx, 1))[0].facts[0].payload.worktree, 'other-project');
});

test('AC-002 subagent events start at most one signal in 90 seconds', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const child = { tool_name: 'Read', tool_input: { file_path: 'a.txt' }, agent_id: 'agent-1', agent_type: 'Explore' };
  fire(fx, 'PreToolUse', child);
  await silent(fx);
  assert.equal(fs.existsSync(fx.record), false, 'a subagent never opens the record');
  fire(fx, 'UserPromptSubmit', { prompt: 'build it' });
  await callsAfter(fx, 1);
  fire(fx, 'PreToolUse', child);
  await silent(fx, 1);
  age(fx, 45000);
  fire(fx, 'PreToolUse', child);
  await silent(fx, 1);
  age(fx, 46000);
  await Promise.all([1, 2, 3].map((index) => fireAsync(fx, index % 2 ? 'PreToolUse' : 'PostToolUse', { ...child, agent_id: `agent-${index}` })));
  assert.deepEqual((await callsAfter(fx, 2))[1].facts, [fact('signal', { activity: 'delegating' })]);
  await silent(fx, 2);
});

function withinBudget(t, label, runs) {
  assert.equal(runs.length, 5, label);
  assert.ok(runs.every(({ reported }) => reported), `${label}: every measured run started a reporter process`);
  const median = (name) => runs.map((run) => run[name]).sort((left, right) => left - right)[2];
  const crowded = os.loadavg()[0] > 2 * os.cpus().length;
  t.diagnostic(`${label}, median of five: ${median('wall').toFixed(1)} ms, ${median('cpu').toFixed(1)} ms of processor time${crowded ? ', crowded machine' : ''}`);
  assert.ok(median('cpu') <= 50, `${label}: processor time ${median('cpu').toFixed(1)} ms`);
  if (!crowded) assert.ok(median('wall') <= 50, `${label}: wall time ${median('wall').toFixed(1)} ms`);
}

test('AC-003 the reporter takes at most 50 ms of a hook, median of five fresh processes', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const script = `
    const { performance } = require('node:perf_hooks');
    const payload = JSON.parse(process.argv[2]);
    const used = process.cpuUsage();
    const started = performance.now();
    const reported = require(process.argv[1]).report(payload, { event: payload.hook_event_name, environment: process.env, cwd: payload.cwd });
    const wall = performance.now() - started;
    const { user, system } = process.cpuUsage(used);
    process.stdout.write(JSON.stringify({ reported, wall, cpu: (user + system) / 1000 }));
  `;
  const runs = [];
  for (let index = 0; index < 5; index += 1) {
    const payload = JSON.stringify(payloadOf(fx, index % 2 ? 'Interrupt' : 'UserPromptSubmit', { prompt: 'build it' }));
    const result = childProcess.spawnSync(process.execPath, ['-e', script, MODULE, payload], { encoding: 'utf8', env: environment(fx) });
    runs.push(JSON.parse(result.stdout));
    await callsAfter(fx, index + 1);
  }
  withinBudget(t, 'prompt and interrupt', runs);
});

test('AC-003 the reporter takes at most 50 ms of a tool call while a review runs', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const workflow = mintSession(fx);
  const steps = Array.from({ length: 2000 }, (_, index) => `[12:00:00] S${index} IMPL completed — files: hooks/lib/module-${index}.js, tests/structure/module-${index}.test.js\n`);
  const findings = Array.from({ length: 40 }, (_, index) => `FINDING LEDGER — R1-F${index + 1} ${index % 2 ? 'routed' : 'deferred'} IMPORTANT hooks/a${index}.sh:3 | finding ${index}\n`);
  reviewLog(fx, [...steps, ...findings].join(''));
  workflow({ ...REVIEWED, reviewRound: 1 });
  const times = path.join(fx.base, 'times');
  const extra = { ...preload(fx, STOPWATCH), ZP_TIMES: times };
  const calls = {
    PostToolUse: (index) => ({ tool_name: 'TodoWrite', tool_input: { todos: Array.from({ length: index + 1 }, () => ({ content: 'Do it', status: 'pending' })) }, tool_response: {} }),
    PreToolUse: (index) => ({ tool_name: 'AskUserQuestion', tool_use_id: `toolu_${index}`, tool_input: { questions: [] } }),
  };
  for (const [event, fields] of Object.entries(calls)) {
    fs.rmSync(times, { force: true });
    for (let index = 0; index < 5; index += 1) {
      assert.equal(fire(fx, event, fields(index), extra).status, 0, event);
      await settle(fx);
    }
    withinBudget(t, event, fs.readFileSync(times, 'utf8').trimEnd().split('\n').map((line) => JSON.parse(line)));
  }
  assert.equal(readRecord(fx).chain.numbers, '40 0 40 0', 'the measured calls read the ledger');
});

test('AC-003 a hook ends while a CLI that blocks for five seconds still runs, and that CLI finishes', { skip: !POSIX }, async (t) => {
  for (const [event, fields] of [['PreToolUse', { tool_name: 'Read', tool_input: { file_path: 'a.txt' } }], ['UserPromptSubmit', { prompt: 'build it' }]]) {
    const fx = fixture(t);
    assert.equal(fire(fx, event, fields, { ZP_SLEEP: '5' }).status, 0, event);
    assert.equal(readCalls(fx).length, 0, `the CLI had not finished when the ${event} hook ended`);
    const [call] = await callsAfter(fx, 1);
    assert.deepEqual(call.facts, [STARTED, TURN]);
    assert.ok(call.finished - call.started >= 4900000000n);
  }
});

test('AC-004 a failing report leaves the exit code and the output of every hook unchanged', { skip: !POSIX }, async (t) => {
  const hooks = [
    ['PreToolUse', { tool_name: 'Read', tool_use_id: 'toolu_1', tool_input: { file_path: 'a.txt' } }],
    ['PostToolUse', { tool_name: 'Read', tool_use_id: 'toolu_1', tool_input: { file_path: 'a.txt' }, tool_response: {} }],
    ['UserPromptSubmit', { prompt: 'build it' }],
    ['SessionEnd', { reason: 'logout' }],
  ];
  const plain = fixture(t, { receipt: null });
  const expected = hooks.map(([event, fields]) => fire(plain, event, fields));
  let label = '';
  const compare = (fx, extra) => assert.deepEqual(hooks.map(([event, fields]) => fire(fx, event, fields, extra)), expected, label);
  const cases = {
    'a CLI that fails': (fx) => compare(fx, { ZP_MODE: 'fail' }),
    'a CLI that does not know report': (fx) => compare(fx, { ZP_MODE: 'unknown' }),
    'a server without the route': (fx) => compare(fx, { ZP_MODE: 'unsupported' }),
    'a missing CLI': (fx) => {
      fs.rmSync(path.join(fx.bin, 'zensu'));
      compare(fx);
    },
    'a broken receipt': (fx) => {
      begin(fx, '{"schema":1,');
      compare(fx);
    },
    'a broken record': (fx) => {
      fs.mkdirSync(path.dirname(fx.record), { recursive: true });
      fs.writeFileSync(fx.record, 'not json');
      compare(fx);
      assert.equal(readRecord(fx).work, WORK, 'the next report replaces the broken record');
    },
    'a record that is a directory': (fx) => {
      fs.mkdirSync(fx.record, { recursive: true });
      compare(fx);
      assert.equal(readCalls(fx).length, 0);
    },
    'a record directory that leads elsewhere': (fx) => {
      const target = path.join(fx.base, 'elsewhere');
      fs.mkdirSync(target);
      fs.symlinkSync(target, path.dirname(fx.record));
      compare(fx);
      assert.deepEqual(fs.readdirSync(target), []);
    },
    'a broken workflow document': (fx) => {
      mintSession(fx);
      fs.writeFileSync(workflowFile(fx), 'not json');
      const reporting = hooks.map(([event, fields]) => fire(fx, event, fields));
      assert.ok(fs.existsSync(fx.record), 'the goal was reported beside the broken document');
      fs.rmSync(fx.receipt);
      assert.deepEqual(reporting, hooks.map(([event, fields]) => fire(fx, event, fields)), label);
    },
    'a runner that throws at start': (fx) => compare(fx, preload(fx, "require('node:child_process').spawn = () => { throw Object.assign(new Error('refused'), { code: 'EAGAIN' }); };")),
    'a runner that fails after start': (fx) => compare(fx, preload(fx, `
      const childProcess = require('node:child_process');
      const real = childProcess.spawn;
      childProcess.spawn = (file, args, options) => real('/nonexistent/node', args, options);
    `)),
  };
  for (const [name, run] of Object.entries(cases)) {
    label = name;
    const fx = fixture(t);
    run(fx);
    await settle(fx);
  }
  if (!ROOT_USER) {
    label = 'an unwritable record directory';
    const fx = fixture(t);
    fs.chmodSync(fx.store, 0o500);
    compare(fx);
    fs.chmodSync(fx.store, 0o700);
    assert.equal(fs.existsSync(fx.record), false, label);
    await silent(fx);
  }
  const stopping = fixture(t);
  const on = fire(stopping, 'Stop');
  await callsAfter(stopping, 1);
  fs.mkdirSync(path.join(stopping.home, '.zensu'), { recursive: true });
  fs.writeFileSync(path.join(stopping.home, '.zensu', 'config.json'), '{"hooks":{"aiWorkProgress":false}}');
  assert.deepEqual(fire(stopping, 'Stop'), on, 'the Stop hook prints what it prints with the reporter off');
  await silent(stopping, 1);
});

test('AC-005 the allow-list holds only kinds, fields and values of the contract', () => {
  const { vocabulary, payloadFields } = CONTRACT;
  const expected = {
    harnesses: ['claude_code'],
    sessionEndReasons: ['ended', 'unknown'],
    phases: ['implement', 'review', 'fix'],
    segmentOutcomes: ['completed', 'interrupted', 'failed'],
    waitSubjectOutcomes: { plan_approval: ['approved', 'cancelled'], question: ['answered', 'cancelled'], permission: ['granted', 'cancelled'] },
    changeRequestStates: ['open', 'merged', 'closed'],
    activities: ['editing', 'delegating'],
  };
  assert.deepEqual(JSON.parse(JSON.stringify(progress.VOCABULARY)), expected);
  for (const [name, values] of Object.entries(expected)) {
    if (name === 'waitSubjectOutcomes') {
      for (const [subject, outcomes] of Object.entries(values)) assert.ok(outcomes.every((outcome) => vocabulary[name][subject].includes(outcome)), subject);
    } else {
      assert.ok(values.every((value) => vocabulary[name].includes(value)), name);
    }
  }
  assert.deepEqual(Object.keys(progress.FACTS).sort(), [
    'change_request_linked', 'review_round_ended', 'review_round_started', 'segment_ended', 'segment_started', 'session_ended',
    'session_started', 'signal', 'step_progress', 'turn_ended', 'turn_started', 'wait_requested', 'wait_resolved',
  ]);
  for (const [kind, fields] of Object.entries(progress.FACTS)) {
    assert.ok(vocabulary.factKinds.includes(kind), kind);
    assert.ok(Object.keys(fields).every((field) => payloadFields[kind].includes(field)), kind);
  }
});

test('AC-005 admit builds each fact anew and refuses what the contract refuses', () => {
  const refused = [
    ['workspace_state', { commitsAhead: 1 }], ['unknown', {}], ['toString', {}],
    ['session_started', { harness: 'codex' }], ['session_ended', { reason: 'crashed' }], ['segment_started', { phase: 'plan' }],
    ['segment_ended', { phase: 'review', outcome: 'done' }], ['step_progress', { done: 4, total: 3 }], ['step_progress', { done: 0, total: 0 }],
    ['step_progress', { done: 1, total: 501 }], ['step_progress', { done: 1.5, total: 3 }], ['wait_requested', { subject: 'input' }],
    ['wait_resolved', { subject: 'question', outcome: 'approved' }], ['wait_resolved', { subject: 'permission', outcome: 'denied' }],
    ['review_round_started', { round: 0 }], ['review_round_started', { round: 51 }],
    ['review_round_ended', { round: 1, findings: { open: 1, fixed: 0, blocking: 2 } }], ['review_round_ended', { round: 1, findings: { open: -1, fixed: 0, blocking: 0 } }],
    ['change_request_linked', { repository: 'demo', number: 1, state: 'open' }], ['change_request_linked', { repository: '../demo', number: 1, state: 'open' }],
    ['change_request_linked', { repository: 'acme/demo', number: 0, state: 'open' }], ['change_request_linked', { repository: 'acme/demo', number: 1, state: 'draft' }],
  ];
  for (const [kind, payload] of refused) assert.equal(progress.admit(kind, payload), null, `${kind} ${JSON.stringify(payload)}`);
  assert.deepEqual(progress.admit('turn_started', { prompt: 'secret' }), fact('turn_started'));
  assert.deepEqual(progress.admit('signal', { activity: 'testing', command: 'rm' }), fact('signal'));
  assert.deepEqual(
    progress.admit('review_round_ended', { round: 2, findings: { open: 2, fixed: 1, blocking: 1, title: 'x' }, items: [{ title: 'x' }], chainClosed: true, limitReached: false }),
    fact('review_round_ended', { round: 2, findings: { open: 2, fixed: 1, blocking: 1 }, chainClosed: true }),
  );
  for (const branch of ['main', 'feature/x-1', 'claude/work-status_2', 'café-menu', 'a@b', '#712', `x${HOST}`]) {
    assert.equal(progress.admit('session_started', { harness: 'claude_code', branch }).payload.branch, branch);
  }
  for (const branch of ['@', '-x', 'x.', 'a..b', 'a@{b', '/a', 'a/', 'a//b', '.a', 'a/.b', 'a.lock', 'a b', 'a~b', 'a^b', 'a:b', 'a?b', 'a*b', 'a[b', 'a\\b', 'a\u0007b', 'x'.repeat(201), `feature/${HOST}`]) {
    assert.deepEqual(progress.admit('session_started', { harness: 'claude_code', branch }).payload, { harness: 'claude_code' }, branch);
  }
  assert.equal(progress.admit('session_started', { harness: 'claude_code', worktree: `x${HOST}` }).payload.worktree, `x${HOST}`);
  for (const worktree of ['a/b', 'a b', '', 'x'.repeat(101), path.basename(os.homedir()), HOST, `${HOST}-tree`]) {
    assert.deepEqual(progress.admit('session_started', { harness: 'claude_code', worktree }).payload, { harness: 'claude_code' }, worktree);
  }
  const link = (url) => progress.admit('change_request_linked', { repository: 'acme/demo', number: 7, state: 'open', url }).payload.url;
  assert.equal(link('https://github.com/acme/demo/pull/7'), 'https://github.com/acme/demo/pull/7');
  for (const url of ['http://github.com/a/b/pull/7', 'https://user:pw@github.com/a', 'https://github.com/a?x=1', 'https://github.com/a#x', 'https://github.com/a(b)', 'https://github.com/a[b]', 'javascript:alert(1)', `https://github.com/${'a'.repeat(500)}`, `https://${HOST}.example.com/acme/demo/pull/7`]) {
    assert.equal(link(url), undefined, url);
  }
});

test('AC-005 a step label is one plain line without paths, names, links or tokens', () => {
  const home = path.basename(os.homedir());
  for (const label of ['Wire the hooks', 'Re-check main, PR #712 and versions', 'Check e.g. the café hand-over (AC-005)', 'Prepare release 0.45.0!', 'Move from Node 24.9 to 26.1 (v0.45.0).', 'Raise it by 3.5%, i.e. a little', 'E.g. the hooks', 'Tests: 14 of 14', 'a'.repeat(40)]) {
    assert.equal(progress.isLabel(label), true, label);
  }
  const mixed = `${'ab12'.repeat(4)}`;
  for (const label of [
    '', 'Edit src/app.ts', 'Edit app.ts', 'Open main.c', 'Open a.c', 'Open a.c.', 'Read .env first', 'Open x.y.z', 'Open backup.7z', 'Load dump.001!', 'Unpack 1.7z', 'Read logs.2026-12', 'Say i.e.this', 'Read ~ first', 'C:\\Users\\x', 'Run `make`', 'Say "hi"', "Don't", 'See https://example.com', 'See example.com',
    'Use <b>', 'Set {x}', 'Set [x]', 'a|b', 'a=b', '*bold*', 'a^b', 'mail@example', 'cost $5', 'snake_case', 'two\nlines', 'tab\there', 'x'.repeat(121), 'a'.repeat(41),
    `Use ${mixed}`, 'Ask 192.168.0.1', `Copy from ${HOST}`, `Copy from ${home}`, 'bell\u0007', 'zero\u200bwidth',
  ]) {
    assert.equal(progress.isLabel(label), false, JSON.stringify(label));
  }
});

test('AC-005 adversarial content of any event never reaches a batch, an argument or an added variable', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const marks = {
    prompt: 'PROMPTMARK please deploy', answer: 'ANSWERMARK yes', question: 'QUESTIONMARK which?', plan: 'PLANMARK step one', command: 'COMMANDMARK --flag',
    code: 'CODEMARK = 1;', location: path.join(fx.repo, 'PATHMARK', 'secret.txt'), token: 'ghp_TOKENMARK0123456789abcdefghijklmnopqr', message: 'MESSAGEMARK done',
    label: 'Fix /srv/LABELMARK/app.ts for LABELMARK',
  };
  const { prompt, answer, question, plan, command, code, location, token, message, label } = marks;
  const noise = { transcript_path: location, last_assistant_message: `${message} ${token}`, prompt_id: token };
  const ask = { tool_name: 'AskUserQuestion', tool_use_id: token, tool_input: { questions: [{ question, header: 'H', options: [{ label: answer }] }] } };
  const exit = { tool_name: 'ExitPlanMode', tool_use_id: 'toolu_plan', tool_input: { plan, planFilePath: location } };
  const bash = { tool_name: 'Bash', tool_use_id: 'toolu_bash', tool_input: { command: `${command} ${location}`, description: message } };
  const write = { tool_name: 'Write', tool_use_id: 'toolu_write', tool_input: { file_path: location, content: `${code} ${token}` } };
  const todos = { todos: [{ content: label, status: 'in_progress', activeForm: label }, { content: `Rotate ${token}`, status: 'pending' }] };
  const events = [
    ['SessionStart', { source: 'resume', model: token }],
    ['UserPromptSubmit', { prompt: `${prompt} ${token} ${location}` }],
    ['PreToolUse', ask],
    ['PostToolUse', { ...ask, tool_response: { answers: { [question]: answer } } }],
    ['PreToolUse', exit],
    ['PostToolUse', { ...exit, tool_response: { plan, filePath: location } }],
    ['PermissionRequest', bash],
    ['PostToolUse', { ...bash, tool_response: { stdout: `${message} ${token}` } }],
    ['PermissionRequest', write],
    ['PostToolUse', { tool_name: 'TodoWrite', tool_input: todos, tool_response: {} }],
    ['PostToolUse', { tool_name: 'mcp__ccd_turn__update_plan', tool_input: { items: todos.todos }, tool_response: [{ type: 'text', text: `${message} ${location}` }] }],
    ['StopFailure', { error: token, error_details: location }],
    ['Interrupt', { source: token, reason: location }],
    ['Stop', { stop_hook_active: false }],
    ['SessionEnd', { reason: token }],
  ];
  for (const [index, [event, fields]] of events.entries()) {
    fire(fx, event, { ...noise, ...fields });
    await callsAfter(fx, index + 1);
  }
  const calls = readCalls(fx);
  const base = Object.keys(environment(fx));
  const shell = ['PWD', 'OLDPWD', 'SHLVL', '_', '__CF_USER_TEXT_ENCODING'];
  const machine = [os.hostname(), path.basename(os.homedir()), path.basename(fx.home), fx.base];
  for (const call of calls) {
    const added = Object.keys(call.env).filter((name) => !base.includes(name) && !shell.includes(name));
    assert.deepEqual(added.sort(), ['ZENSU_NO_UPDATE_CHECK'], 'the reporter adds one variable');
    const sent = [call.raw, ...call.args, ...added.map((name) => call.env[name])].join('\n');
    for (const mark of ['PROMPTMARK', 'ANSWERMARK', 'QUESTIONMARK', 'PLANMARK', 'COMMANDMARK', 'CODEMARK', 'PATHMARK', 'TOKENMARK', 'MESSAGEMARK', 'LABELMARK', 'ghp_', ...machine]) {
      assert.equal(sent.includes(mark), false, `${mark} in ${sent}`);
    }
    for (const { kind, payload } of call.facts) assert.deepEqual(progress.admit(kind, payload), payload === undefined ? { kind } : { kind, payload });
  }
  assert.equal(fs.readFileSync(fx.record, 'utf8').includes('MARK'), false, 'the record holds none of it');
});

function filesUnder(directory) {
  return fs.readdirSync(directory, { recursive: true, withFileTypes: true })
    .filter((entry) => !entry.isDirectory())
    .map((entry) => path.join(entry.parentPath || entry.path, entry.name));
}

test('AC-006 the reporter leaves one private record per session and no other file', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const present = () => [fx.repo, fx.home, fx.temporary].flatMap(filesUnder).sort();
  const before = present();
  const events = [
    ['SessionStart', { source: 'startup' }], ['UserPromptSubmit', { prompt: 'x' }], ['PreToolUse', { tool_name: 'Read', tool_input: {} }],
    ['PermissionRequest', { tool_name: 'Bash', tool_input: { command: 'x' } }], ['PostToolUse', { tool_name: 'Bash', tool_input: { command: 'x' }, tool_response: {} }],
    ['Stop', {}], ['Interrupt', {}], ['StopFailure', {}], ['SessionEnd', { reason: 'other' }],
  ];
  for (const [event, fields] of events) fire(fx, event, fields);
  await callsAfter(fx, 8);
  assert.deepEqual(present(), [...before, fx.record].sort());
  assert.equal(fs.statSync(fx.record).mode & 0o777, 0o600);
  assert.equal(fs.statSync(path.dirname(fx.record)).mode & 0o777, 0o700);
  const record = readRecord(fx);
  assert.deepEqual(Object.keys(record).sort(), ['account', 'at', 'pid', 'request', 'schema', 'turn', 'work']);
  assert.ok(fs.statSync(fx.record).size <= 8192);
});

test('AC-006 a session start removes idle records and strays, and the record never outgrows 8 KiB', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const directory = path.dirname(fx.record);
  fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
  const other = (digit) => `scv1_${digit.repeat(64)}.json`;
  const old = (name, days) => {
    const file = path.join(directory, name);
    fs.writeFileSync(file, '{}');
    const when = new Date(fs.statSync(file).mtimeMs - days * 24 * 3600000);
    fs.utimesSync(file, when, when);
  };
  old(other('1'), 31);
  old(other('2'), 29);
  old(`${other('3')}.lock`, 1);
  old(`${other('4')}.99.tmp`, 1);
  old('notes.txt', 90);
  fire(fx, 'SessionStart', { source: 'startup' });
  await callsAfter(fx, 1);
  assert.deepEqual(fs.readdirSync(directory).sort(), ['notes.txt', path.basename(fx.record), other('2')].sort());
  const wide = Array.from({ length: 48 }, (_, index) => ({ content: `${'é'.repeat(39)} `.repeat(2) + index, status: index ? 'pending' : 'in_progress' }));
  fire(fx, 'PostToolUse', { tool_name: 'mcp__ccd_turn__update_plan', tool_input: { items: wide }, tool_response: [] });
  await callsAfter(fx, 2);
  assert.ok(fs.statSync(fx.record).size <= 8192);
  assert.equal(readRecord(fx).steps.length, 48);
  assert.equal(readRecord(fx).steps[0][1], '');
});

test('AC-007 a report waits for the reporter process before it, so batches keep the order of the events', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  fire(fx, 'UserPromptSubmit', { prompt: 'one' }, { ZP_SLEEP: '2' });
  fire(fx, 'Interrupt', {});
  fire(fx, 'UserPromptSubmit', { prompt: 'two' });
  const calls = await callsAfter(fx, 3);
  assert.deepEqual(calls.map(({ facts }) => facts), [[STARTED, TURN], [OVER], [TURN]]);
  assert.ok(calls[1].started >= calls[0].finished, 'the second CLI started after the first ended');
  assert.ok(calls[2].started >= calls[1].finished, 'the third CLI started after the second ended');
});

test('AC-007 a batch that waits while the goal changes reaches the goal it was made for, and nobody after a pause', { skip: !POSIX }, async (t) => {
  const waiting = async (change) => {
    const fx = fixture(t);
    const hold = path.join(fx.base, 'hold');
    fs.writeFileSync(hold, '');
    fire(fx, 'UserPromptSubmit', { prompt: 'one' }, { ZP_HOLD: hold });
    await until(() => fs.readdirSync(fx.calls).length > 0);
    fire(fx, 'Interrupt', {});
    change(fx);
    fs.rmSync(hold);
    return fx;
  };
  const changed = await callsAfter(await waiting((fx) => begin(fx, goalReceipt({ id: NEXT_WORK }))), 2);
  assert.deepEqual(changed.map(({ args, facts }) => [args, facts]), [
    [['ai-work', 'report', '--session', KEY, '--batch'], [STARTED, TURN]],
    [['ai-work', 'report', WORK, '--session', KEY, '--batch'], [OVER]],
  ]);
  for (const change of [
    (fx) => fs.writeFileSync(`${fx.receipt}.paused`, 'paused\n'),
    (fx) => begin(fx, goalReceipt({ id: NEXT_WORK, apiUrl: 'https://other.example.com' })),
  ]) {
    const fx = await waiting(change);
    await callsAfter(fx, 1);
    await silent(fx, 1);
  }
});

test('the reporter process runs no program from a relative PATH entry', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const planted = path.join(fx.base, 'planted');
  fs.mkdirSync(path.join(fx.repo, 'tools'));
  for (const name of ['ps', 'git', 'bash', 'zensu']) executable(path.join(fx.repo, 'tools', name), `#!/bin/sh\necho "${name}" >> "${planted}"\nexit 1\n`);
  fire(fx, 'UserPromptSubmit', { prompt: 'one' });
  await callsAfter(fx, 1);
  const env = environment(fx, { PATH: `tools:${environment(fx).PATH}` });
  const start = (mode, fields) => childProcess.spawnSync(process.execPath, [MODULE, mode], {
    cwd: fx.repo, env, input: `${JSON.stringify({ root: fx.repo, session: KEY, ...fields })}\n`,
  });
  start('link', { base: fx.repo });
  const sleeper = childProcess.spawn('sleep', ['1'], { stdio: 'ignore' });
  start('run', { after: sleeper.pid, batches: [{ work: WORK, lines: ['{"kind":"turn_ended"}'] }] });
  assert.deepEqual((await callsAfter(fx, 2))[1].facts, [OVER]);
  assert.equal(fs.existsSync(planted) ? fs.readFileSync(planted, 'utf8') : '', '');
});

test('AC-007 the wait for an earlier process is bounded, and an ended or reaped process ends it at once', { skip: !POSIX }, async () => {
  assert.equal(progress.LIMITS.predecessorMs, 30000);
  const sleeper = childProcess.spawn('sleep', ['30'], { stdio: 'ignore' });
  try {
    const started = Date.now();
    assert.equal(progress.waitForExit(sleeper.pid, 300), false);
    assert.ok(Date.now() - started >= 300);
    sleeper.kill('SIGKILL');
    assert.equal(progress.waitForExit(sleeper.pid, 30000), true, 'a killed child nobody reaped yet counts as ended');
  } finally {
    sleeper.kill('SIGKILL');
  }
  assert.equal(progress.waitForExit(process.pid, 30000), true);
  assert.equal(progress.waitForExit(0, 30000), true);
});

test('AC-007 parallel tool events lose no wait and no turn', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  fire(fx, 'UserPromptSubmit', { prompt: 'build it' });
  fire(fx, 'Interrupt', {});
  await callsAfter(fx, 2);
  const read = (index) => ({ tool_name: 'Read', tool_use_id: `toolu_${index}`, tool_input: { file_path: `${index}.txt` } });
  await Promise.all([
    fireAsync(fx, 'PreToolUse', read(1)),
    fireAsync(fx, 'PreToolUse', { tool_name: 'AskUserQuestion', tool_use_id: 'toolu_ask', tool_input: { questions: [] } }),
    fireAsync(fx, 'PreToolUse', read(2)),
    fireAsync(fx, 'PreToolUse', read(3)),
    fireAsync(fx, 'PreToolUse', read(4)),
  ]);
  const sent = () => readCalls(fx).slice(2).flatMap((call) => call.facts);
  await until(() => ['turn_started', 'wait_requested'].every((expected) => sent().some(({ kind }) => kind === expected)));
  await silent(fx, readCalls(fx).length);
  const facts = sent();
  assert.ok(facts.some(({ kind }) => kind === 'turn_started'));
  assert.deepEqual(facts.filter(({ kind }) => kind === 'wait_requested'), [asked('question')]);
  assert.equal(facts.some(({ kind }) => kind === 'wait_resolved'), false, 'a parallel call does not end the wait');
  assert.equal(readRecord(fx).turn, 'open');
});

test('AC-007 a stamp another process just wrote ahead of this clock counts as now, and one far ahead as old', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const read = { tool_name: 'Read', tool_use_id: 'toolu_read', tool_input: { file_path: 'a.txt' } };
  fire(fx, 'PreToolUse', { tool_name: 'AskUserQuestion', tool_use_id: 'toolu_ask', tool_input: { questions: [] } });
  await callsAfter(fx, 1);
  const ahead = (milliseconds) => patchRecord(fx, (record) => ({ at: Date.now() + milliseconds, wait: { ...record.wait, at: Date.now() + milliseconds } }));
  ahead(20000);
  fire(fx, 'PreToolUse', read);
  fire(fx, 'PreToolUse', { ...read, agent_id: 'agent-1', agent_type: 'Explore' });
  await silent(fx, 1);
  ahead(3600000);
  fire(fx, 'PreToolUse', read);
  assert.deepEqual((await callsAfter(fx, 2))[1].facts, [resolved('question', 'cancelled')]);
});

test('AC-008 a wait ends with its answer or as cancelled, and a turn reopens at the next tool call', (t) => {
  planned.fx = fixture(t);
  const ask = { tool_name: 'AskUserQuestion', tool_use_id: 'toolu_ask', tool_input: { questions: [] } };
  const read = { tool_name: 'Read', tool_use_id: 'toolu_read', tool_input: {} };
  const bash = { tool_name: 'Bash', tool_use_id: 'toolu_bash', tool_input: { command: 'make' } };
  const waiting = step(known(), 'PreToolUse', ask);
  assert.deepEqual(waiting.facts, [asked('question')]);
  const later = 1000000 + progress.LIMITS.siblingMs;
  assert.deepEqual(step(waiting.record, 'PreToolUse', read, { now: later - 1 }).facts, [], 'a call within the window counts as parallel');
  const moved = step(waiting.record, 'PreToolUse', read, { now: later });
  assert.deepEqual(moved.facts, [resolved('question', 'cancelled')]);
  assert.equal(moved.record.wait, undefined);
  assert.deepEqual(step(waiting.record, 'UserPromptSubmit', { prompt: 'x' }).facts, [resolved('question', 'cancelled'), TURN]);
  assert.deepEqual(step(waiting.record, 'Stop').facts, [resolved('question', 'cancelled'), OVER]);
  assert.deepEqual(step(waiting.record, 'StopFailure').facts, [resolved('question', 'cancelled'), OVER]);
  assert.deepEqual(step(waiting.record, 'Interrupt').facts, [resolved('question', 'cancelled'), OVER]);
  assert.deepEqual(step(waiting.record, 'PostToolUse', { ...ask, tool_response: { answers: { a: 'b' } } }).facts, [resolved('question', 'answered')]);
  assert.deepEqual(step(waiting.record, 'PostToolUse', { ...ask, tool_response: { answers: {} } }).facts, [resolved('question', 'cancelled')]);
  assert.deepEqual(step(known(), 'PreToolUse', ask, { denied: true }).facts, [], 'a call the plugin denied opens no wait');

  const permission = step(known(), 'PermissionRequest', bash);
  assert.deepEqual(permission.facts, [asked('permission')]);
  assert.deepEqual(step(permission.record, 'PostToolUse', { ...bash, tool_input: { command: 'other' }, tool_response: {} }).facts, []);
  assert.deepEqual(step(permission.record, 'PostToolUse', { ...bash, tool_response: {} }).facts, [resolved('permission', 'granted')]);
  assert.deepEqual(step(known(), 'PermissionRequest', ask).facts, []);
  const second = step(permission.record, 'PermissionRequest', { ...bash, tool_input: { command: 'other' } });
  assert.deepEqual(second.facts, [resolved('permission', 'cancelled'), asked('permission')], 'the newest request is the open one');
  assert.deepEqual(step(second.record, 'PostToolUse', { ...bash, tool_response: {} }).facts, []);
  const plan = step(known(), 'PreToolUse', { tool_name: 'ExitPlanMode', tool_use_id: 'toolu_plan', tool_input: { plan: 'x' } });
  const instead = step(plan.record, 'PreToolUse', ask, { now: 1000001 });
  assert.deepEqual(instead.facts, [resolved('plan_approval', 'cancelled'), asked('question')], 'a question right after a rejected plan ends the plan wait');
  assert.deepEqual(step(instead.record, 'PostToolUse', { ...ask, tool_response: { answers: { a: 'b' } } }).facts, [resolved('question', 'answered')]);
  assert.deepEqual(step(known(), 'PermissionRequest', { ...bash, agent_id: 'a' }, { subagent: true }).facts, []);

  const ended = step(known(), 'Stop');
  assert.deepEqual(ended.facts, [OVER]);
  assert.deepEqual(step(ended.record, 'PreToolUse', read).facts, [TURN]);
  assert.deepEqual(step(ended.record, 'PostToolUse', { ...read, tool_response: {} }).facts, []);

  const running = (type, status = 'running') => ({ background_tasks: [{ id: 'abc123', type, status }] });
  for (const type of ['subagent', 'workflow']) {
    const held = step(known(), 'Stop', running(type));
    assert.deepEqual(held.facts, [fact('signal', { activity: 'delegating' })], type);
    assert.equal(held.record.turn, 'open');
  }
  for (const fields of [running('shell'), running('monitor'), running('subagent', 'completed'), { background_tasks: 'none' }]) {
    assert.deepEqual(step(known(), 'Stop', fields).facts, [OVER], JSON.stringify(fields));
  }
});

test('AC-008 a session that starts again closes what the last process left open', (t) => {
  planned.fx = fixture(t);
  const open = known({ wait: { subject: 'question', digest: '0'.repeat(16), at: 1 } });
  assert.deepEqual(step(open, 'SessionStart', { source: 'resume' }).facts, [STARTED, resolved('question', 'cancelled'), OVER]);
  assert.deepEqual(step(known({ turn: 'closed' }), 'SessionStart', { source: 'resume' }).facts, [STARTED]);
  const other = step(open, 'UserPromptSubmit', { prompt: 'x' }, { work: NEXT_WORK });
  assert.deepEqual(other.earlier, [{ work: WORK, facts: [resolved('question', 'cancelled'), OVER] }]);
  assert.deepEqual(other.facts, [STARTED, TURN]);
  const reviewing = { ...open, chain: { segment: 'review', fixing: true, round: 1, open: false } };
  assert.deepEqual(step(reviewing, 'UserPromptSubmit', { prompt: 'x' }, { work: NEXT_WORK }).earlier, [
    { work: WORK, facts: [resolved('question', 'cancelled'), segmentEnd('fix', 'interrupted'), segmentEnd('review', 'interrupted'), OVER] },
  ]);
  assert.deepEqual(step(known({ turn: 'closed' }), 'UserPromptSubmit', { prompt: 'x' }, { work: NEXT_WORK }).earlier, []);
  assert.deepEqual(step(open, 'UserPromptSubmit', { prompt: 'x' }, { work: NEXT_WORK, account: 'd'.repeat(16) }).earlier, [], 'another account learns nothing about the earlier goal');
});

test('AC-010 step counts and labels follow both task-list tools', (t) => {
  planned.fx = fixture(t);
  const progressed = (record, name, input, response) => step(record, 'PostToolUse', { tool_name: name, tool_input: input, tool_response: response });
  const PLAN = 'mcp__ccd_turn__update_plan';
  const says = (text) => [{ type: 'text', text }];
  const at = (done, total, label) => [fact('step_progress', label ? { done, total, label } : { done, total })];
  const items = [{ content: 'Read the code', status: 'completed' }, { content: 'Write it', status: 'in_progress' }, { content: 'Edit src/a.ts', status: 'pending' }, { content: 'Ship it', status: 'pending' }];

  const shown = progressed(known(), PLAN, { items }, says('Plan shown (4 steps).'));
  assert.deepEqual(shown.facts, at(1, 4, 'Write it'));
  const second = progressed(shown.record, PLAN, { advance: true }, says('Plan updated: step 3 of 4 is in progress.'));
  assert.deepEqual(second.facts, at(2, 4), 'a label outside the screen is dropped and the counts stay');
  const third = progressed(second.record, PLAN, { advance: true }, says('Plan updated: step 4 of 4 is in progress.'));
  assert.deepEqual(third.facts, at(3, 4, 'Ship it'));
  assert.deepEqual(progressed(third.record, PLAN, { advance: true }, says('Plan updated: every step is done.')).facts, at(4, 4));
  assert.deepEqual(progressed(shown.record, PLAN, { done: [2], start: 4 }, says('Plan updated: step 4 of 4 is in progress.')).facts, at(2, 4, 'Ship it'));

  assert.deepEqual(progressed(known(), PLAN, { advance: true }, says('Plan updated: step 3 of 7 is in progress.')).facts, at(2, 7), 'without a list the host gives the counts');
  assert.deepEqual(progressed(known(), PLAN, { advance: true }, says('Plan updated: every step is done.')).facts, []);
  const stale = progressed(shown.record, PLAN, { advance: true }, says('Plan updated: step 6 of 9 is in progress.'));
  assert.deepEqual(stale.facts, at(5, 9), 'the host wins over a stale list');
  assert.equal(stale.record.steps, undefined);
  const long = progressed(shown.record, PLAN, { items: Array.from({ length: 51 }, () => ({ content: 'One more', status: 'pending' })) }, says('Plan shown (51 steps).'));
  assert.deepEqual(long.facts, at(0, 51));
  assert.equal(long.record.steps, undefined, 'a list too long for the record leaves no earlier one behind');

  const both = [{ content: 'Write it', status: 'in_progress' }, { content: 'Ship it', status: 'in_progress' }];
  assert.deepEqual(progressed(known(), PLAN, { items: both }, says('Plan updated: step 2 of 2 is in progress.')).facts, at(0, 2, 'Ship it'), 'the host names the current step');

  assert.deepEqual(progressed(known(), 'TodoWrite', { todos: items }, {}).facts, at(1, 4, 'Write it'));
  assert.deepEqual(progressed(known(), 'TodoWrite', { todos: items.map((item) => ({ ...item, status: 'completed' })) }, {}).facts, at(4, 4));
  assert.deepEqual(progressed(known(), 'TodoWrite', { todos: [] }, {}).facts, []);
  assert.deepEqual(progressed(known(), 'TodoWrite', {}, {}).facts, []);
  assert.deepEqual(progressed(known(), 'TaskUpdate', { taskId: '1', status: 'completed' }, {}).facts, []);
});

const CLEAN = { open: 0, fixed: 0, blocking: 0, unfixed: false };

function chainOf(overrides = {}) {
  const { counts = null, packet = false, readable = true, ...rest } = overrides;
  const read = (_round, closed) => counts || (closed && readable ? CLEAN : null);
  return { complete: false, done: false, reviewed: false, limited: false, ledgered: true, claimed: 0, packet: () => packet, counts: read, ...rest };
}

function follow(states) {
  const record = {};
  return states.map((chain) => {
    const facts = [];
    progress.chainFacts(record, chain, (kind, payload) => facts.push(progress.admit(kind, payload)));
    return facts;
  });
}

test('AC-009 segments and rounds follow the chain from its start to its end', () => {
  const round = (number, findings, extra = {}) => fact('review_round_ended', { round: number, findings, ...extra });
  const starts = (number) => fact('review_round_started', { round: number });
  const defects = { open: 2, fixed: 0, blocking: 1, unfixed: true };
  const mended = { open: 0, fixed: 2, blocking: 0, unfixed: false };
  const counted = ({ unfixed, ...counts }) => counts;
  assert.deepEqual(follow([
    null,
    chainOf(),
    chainOf(),
    chainOf({ complete: true }),
    chainOf({ complete: true, packet: true }),
    chainOf({ complete: true, packet: true }),
    chainOf({ complete: true, claimed: 1 }),
    chainOf({ complete: true, claimed: 1, counts: defects }),
    chainOf({ complete: true, claimed: 1, counts: defects }),
    chainOf({ complete: true, claimed: 1, counts: mended, packet: true }),
    chainOf({ complete: true, claimed: 2, reviewed: true, counts: mended }),
    chainOf({ complete: true, claimed: 2, reviewed: true, done: true, counts: mended }),
    chainOf({ complete: true, claimed: 2, reviewed: true, done: true, counts: mended }),
    chainOf(),
  ]), [
    [],
    [segment('implement')],
    [],
    [segmentEnd('implement', 'completed'), segment('review')],
    [starts(1)],
    [],
    [],
    [round(1, counted(defects)), segment('fix')],
    [],
    [round(1, counted(mended)), segmentEnd('fix', 'completed'), starts(2)],
    [round(2, counted(mended))],
    [round(2, counted(mended), { chainClosed: true }), segmentEnd('review', 'completed')],
    [],
    [segment('implement')],
  ]);
});

test('AC-009 a round is reported again whenever its findings change, and its fix starts with the first routed one', () => {
  const at = (counts) => chainOf({ complete: true, claimed: 1, counts });
  const round = (open, fixed, blocking) => fact('review_round_ended', { round: 1, findings: { open, fixed, blocking } });
  const routed = { open: 3, fixed: 0, blocking: 2, unfixed: true };
  assert.deepEqual(follow([
    chainOf({ complete: true, packet: true }),
    at({ open: 1, fixed: 0, blocking: 0, unfixed: false }),
    at({ open: 1, fixed: 0, blocking: 0, unfixed: false }),
    at(routed),
    at(routed),
    at(null),
    at({ open: 1, fixed: 2, blocking: 0, unfixed: false }),
    chainOf({ complete: true, claimed: 1, reviewed: true, counts: { open: 1, fixed: 2, blocking: 0, unfixed: false } }),
  ]), [
    [segment('review'), fact('review_round_started', { round: 1 })],
    [round(1, 0, 0)],
    [],
    [round(3, 0, 2), segment('fix')],
    [],
    [],
    [round(1, 2, 0)],
    [segmentEnd('fix', 'completed')],
  ]);
});

test('AC-009 a limit, a replacement, a missing ledger and an unknown document are stated as they are', () => {
  const ends = (extra) => fact('review_round_ended', { round: 1, findings: { open: 0, fixed: 0, blocking: 0 }, ...extra });
  const reviewing = [chainOf(), chainOf({ complete: true, packet: true })];
  const opened = [[segment('implement')], [segmentEnd('implement', 'completed'), segment('review'), fact('review_round_started', { round: 1 })]];
  const after = (...states) => {
    const facts = follow([...reviewing, ...states]);
    assert.deepEqual(facts.slice(0, 2), opened);
    return facts.slice(2);
  };
  assert.deepEqual(after(chainOf({ complete: true, claimed: 1, done: true, limited: true, counts: CLEAN })), [[ends({ limitReached: true }), segmentEnd('review', 'failed')]]);
  assert.deepEqual(after(chainOf()), [[ends({}), segmentEnd('review', 'interrupted'), segment('implement')]]);
  assert.deepEqual(after(null), [[ends({}), segmentEnd('review', 'interrupted')]]);
  assert.deepEqual(after(undefined, chainOf({ complete: true, claimed: 1 })), [[], []], 'an unreadable document or ledger yields no fact');
  const unread = { complete: true, claimed: 1, reviewed: true, done: true, readable: false };
  assert.deepEqual(after(chainOf(unread)), [[segmentEnd('review', 'completed')]], 'no ledger, no round end');
  assert.deepEqual(after(chainOf({ ...unread, limited: true })), [[segmentEnd('review', 'failed')]]);
  assert.deepEqual(follow([
    chainOf({ complete: true, packet: true, readable: false }),
    chainOf({ complete: true, claimed: 1, reviewed: true, done: true, readable: false }),
  ]), [[segment('review')], [segmentEnd('review', 'completed')]], 'a round whose end nobody could report is not announced');
  const spent = { complete: true, claimed: 3, reviewed: true, limited: true, counts: CLEAN };
  const limit = fact('review_round_ended', { round: 3, findings: { open: 0, fixed: 0, blocking: 0 }, limitReached: true });
  assert.deepEqual(follow([chainOf({ complete: true }), chainOf(spent), chainOf(spent), chainOf({ ...spent, done: true })]), [
    [segment('review')], [limit], [], [limit, segmentEnd('review', 'failed')],
  ], 'the limit is stated as soon as the last round is claimed');
  assert.deepEqual(follow([
    chainOf({ complete: true, claimed: 2, counts: CLEAN }),
    chainOf({ complete: true, packet: true }),
    chainOf({ complete: true, claimed: 1, counts: CLEAN }),
  ]).slice(1), [[fact('review_round_started', { round: 1 })], [ends({})]], 'a review budget granted again counts its rounds from one');
  assert.deepEqual(follow([chainOf({ ledgered: false }), chainOf({ ledgered: false, complete: true, packet: true, counts: CLEAN }), chainOf({ ledgered: false, complete: true, claimed: 1, done: true, reviewed: true, counts: CLEAN })]), [
    [segment('implement')], [segmentEnd('implement', 'completed'), segment('review')], [segmentEnd('review', 'completed')],
  ], 'without review convergence only segments go out');
  assert.deepEqual(follow([chainOf({ complete: true, done: true, claimed: 3, counts: CLEAN })]), [[]], 'a chain that ended before the goal began says nothing');
  assert.deepEqual(follow([chainOf(), chainOf({ complete: true, done: true })]), [[segment('implement')], [segmentEnd('implement', 'completed')]], 'a chain without a review ends no review');
});

test('AC-009 a chain that closes without a review ends its review phase as interrupted', () => {
  const nothing = fact('review_round_ended', { round: 1, findings: { open: 0, fixed: 0, blocking: 0 } });
  const marked = { complete: true, reviewed: true };
  assert.deepEqual(follow([chainOf(), chainOf({ complete: true }), chainOf({ complete: true, done: true })]), [
    [segment('implement')], [segmentEnd('implement', 'completed'), segment('review')], [segmentEnd('review', 'interrupted')],
  ]);
  assert.deepEqual(follow([chainOf({ complete: true, packet: true }), chainOf(marked), chainOf({ ...marked, done: true })]), [
    [segment('review'), fact('review_round_started', { round: 1 })], [], [nothing, segmentEnd('review', 'interrupted')],
  ], 'a mark without a review is no review');
});

test('AC-009 an announced round ends with the last numbers read when its review is given up', (t) => {
  const routed = { open: 3, fixed: 1, blocking: 1, unfixed: true };
  const second = [chainOf({ complete: true, claimed: 1, counts: routed }), chainOf({ complete: true, claimed: 1, counts: routed, packet: true })];
  const ended = fact('review_round_ended', { round: 2, findings: { open: 3, fixed: 1, blocking: 1 } });
  const last = (state) => follow([...second, state]).at(-1);
  assert.deepEqual(last(null), [ended, segmentEnd('review', 'interrupted')]);
  assert.deepEqual(last(chainOf()), [ended, segmentEnd('review', 'interrupted'), segment('implement')]);
  assert.deepEqual(last(chainOf({ complete: true, packet: true })), [ended, fact('review_round_started', { round: 1 })], 'a review budget granted again');
  const unread = { complete: true, reviewed: true, done: true, readable: false };
  assert.deepEqual(last(chainOf({ ...unread, claimed: 1 })), [ended, segmentEnd('review', 'completed')], 'a round nobody reviewed');
  assert.deepEqual(last(chainOf({ ...unread, claimed: 2 })), [segmentEnd('review', 'completed')], 'a reviewed round without its ledger');
  planned.fx = fixture(t);
  const reviewing = known({ chain: { segment: 'review', fixing: false, round: 2, open: true, numbers: '3 1 1 0' } });
  assert.deepEqual(step(reviewing, 'UserPromptSubmit', { prompt: 'x' }, { work: NEXT_WORK }).earlier, [
    { work: WORK, facts: [ended, segmentEnd('review', 'interrupted'), OVER] },
  ], 'another goal');
});

test('AC-009 no order of workflow states leaves a phase or an announced round open', () => {
  const routed = { open: 1, fixed: 0, blocking: 1, unfixed: true };
  const at = (claimed, fields) => chainOf({ complete: true, claimed, ...fields });
  const closed = [null, at(0, { done: true }), at(1, { done: true }), at(2, { done: true }), at(3, { done: true, limited: true })];
  const states = [
    undefined, chainOf(), at(0), at(0, { packet: true }), at(1), at(1, { counts: routed }), at(1, { counts: routed, packet: true }),
    at(1, { reviewed: true, readable: false }), at(1, { ledgered: false }), at(2, { reviewed: true }), ...closed,
  ];
  const left = (history) => {
    const open = new Set();
    for (const { kind, payload } of follow(history).flat()) {
      const [, subject, change] = kind.match(/^(segment|review_round)_(started|ended)$/);
      const name = subject === 'segment' ? payload.phase : 'round';
      if (change === 'started') open.add(name);
      else open.delete(name);
    }
    return [...open];
  };
  const histories = (length) => (length === 0 ? [[]] : histories(length - 1).flatMap((history) => states.map((state) => [...history, state])));
  for (const history of histories(3)) {
    for (const end of closed) assert.deepEqual(left([...history, end]), [], JSON.stringify([...history, end]));
    assert.deepEqual(left([...history, chainOf()]), ['implement'], JSON.stringify(history));
  }
});

test('AC-009 the documents the workflow writes drive segments and rounds through the tool hook', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const workflow = mintSession(fx);
  const tool = { tool_name: 'Read', tool_use_id: 'toolu_1', tool_input: { file_path: 'a.txt' }, tool_response: {} };
  const log = reviewLog(fx, '');
  let expected = 0;
  const reports = async (facts, label) => {
    fire(fx, 'PostToolUse', tool);
    if (facts.length === 0) {
      await silent(fx, expected);
      return;
    }
    expected += 1;
    assert.deepEqual((await callsAfter(fx, expected))[expected - 1].facts, facts, label);
  };
  const store = packets.storeDirectory(fx.repo, SESSION);
  const packet = (index) => {
    fs.mkdirSync(store, { recursive: true, mode: 0o700 });
    fs.writeFileSync(packets.packetFile(store, index), '{}');
  };
  await reports([STARTED, TURN], 'no chain');
  workflow({ active: true, vanilla: true });
  await reports([segment('implement')], 'armed');
  workflow({ implComplete: true });
  await reports([segmentEnd('implement', 'completed'), segment('review')], 'implementation complete');
  packet(0);
  await reports([fact('review_round_started', { round: 1 })], 'packet of round one');
  workflow({ ...REVIEWED, reviewRound: 1 });
  await reports([], 'the ledger does not hold round one yet');
  fs.appendFileSync(log, 'FINDING LEDGER — R1-F2 deferred SUGGESTION hooks/b.sh:4 | second\n');
  await reports([fact('review_round_ended', { round: 1, findings: { open: 1, fixed: 0, blocking: 0 } })], 'the first finding of round one ledgered');
  fs.appendFileSync(log, 'FINDING LEDGER — R1-F1 routed IMPORTANT hooks/a.sh:3 | first\n');
  await reports([fact('review_round_ended', { round: 1, findings: { open: 2, fixed: 0, blocking: 1 } }), segment('fix')], 'round one ledgered');
  fs.appendFileSync(log, 'FINDING LEDGER — R1-F1 fixed IMPORTANT hooks/a.sh:3 | first\n');
  packet(1);
  await reports([fact('review_round_ended', { round: 1, findings: { open: 1, fixed: 1, blocking: 0 } }), segmentEnd('fix', 'completed'), fact('review_round_started', { round: 2 })], 'packet of round two');
  workflow({ reviewRound: 2, codeReviewDone: true });
  await reports([fact('review_round_ended', { round: 2, findings: { open: 1, fixed: 1, blocking: 0 } })], 'review closed');
  workflow({ chainDone: true });
  await reports([fact('review_round_ended', { round: 2, findings: { open: 1, fixed: 1, blocking: 0 }, chainClosed: true }), segmentEnd('review', 'completed')], 'chain done');
  await reports([], 'nothing changed');
  fs.writeFileSync(workflowFile(fx), 'not json');
  await reports([], 'a broken workflow document');
});

test('AC-009 a workflow that moves on before the lock is held is reported from its new state', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const workflow = mintSession(fx);
  reviewLog(fx, 'FINDING LEDGER — R1-F1 deferred SUGGESTION hooks/a.sh:3 | first\n');
  workflow({ ...REVIEWED, reviewRound: 0 });
  fire(fx, 'UserPromptSubmit', { prompt: 'x' });
  await callsAfter(fx, 1);
  patchRecord(fx, () => ({ chain: { segment: 'review', fixing: false, round: 1, open: true, numbers: '0 0 0 0' } }));
  const todos = { tool_name: 'TodoWrite', tool_input: { todos: [{ content: 'Do it', status: 'pending' }] }, tool_response: {} };
  const open = fs.openSync;
  fs.openSync = (file, ...rest) => {
    if (String(file).endsWith('.json.lock')) workflow({ reviewRound: 1 });
    return open(file, ...rest);
  };
  try {
    assert.equal(progress.report(payloadOf(fx, 'PostToolUse', todos), { environment: environment(fx), cwd: fx.repo }), true);
  } finally {
    fs.openSync = open;
  }
  assert.deepEqual((await callsAfter(fx, 2))[1].facts, [
    fact('step_progress', { done: 0, total: 1 }),
    fact('review_round_ended', { round: 1, findings: { open: 1, fixed: 0, blocking: 0 } }),
  ]);
});

test('AC-009 a chain ends as reviewed, limited or never reviewed, read from its own documents', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const workflow = mintSession(fx);
  const tool = { tool_name: 'Read', tool_use_id: 'toolu_1', tool_input: { file_path: 'a.txt' }, tool_response: {} };
  reviewLog(fx, 'FINDING LEDGER — R1-F1 fixed IMPORTANT hooks/a.sh:3 | first\n');
  fire(fx, 'PostToolUse', tool);
  await callsAfter(fx, 1);
  const ends = (round, extra) => fact('review_round_ended', { round, findings: { open: 0, fixed: 1, blocking: 0 }, ...extra });
  const limit = (round) => [ends(round, { limitReached: true }), segmentEnd('review', 'failed')];
  const closed = (round) => [ends(round, { chainClosed: true }), segmentEnd('review', 'completed')];
  const bound = (chainOutcome) => ({ autopilotRunId: 'run-1', autopilotAttempt: 1, autopilotReturnStage: 'GATES', chainId: 'chain-1', chainOutcome });
  const announced = { segment: 'review', fixing: false, round: 1, open: true, numbers: '2 1 1 0' };
  const kept = fact('review_round_ended', { round: 1, findings: { open: 2, fixed: 1, blocking: 1 } });
  const unreviewed = `zc_${'0'.repeat(32)}`;
  const closesUnreviewed = (ticket) => childProcess.spawnSync('bash', ['-c', '. "$1/hooks/lib/zensu-tdd-phase.sh"; _tdd_zero_change_ticket "$2"', 'ticket', ROOT, ticket], { env: environment(fx) }).status === 0;
  assert.deepEqual([unreviewed, REVIEWED.reviewTicket].map(closesUnreviewed), [true, false]);
  const cases = [
    ['a chain of its own above two rounds', { reviewRound: 3 }, {}, limit(3)],
    ['a chain of its own at two rounds', { reviewRound: 2 }, {}, closed(2)],
    ['a configured limit', { reviewRound: 3 }, { autoFixMaxRounds: 3 }, closed(3)],
    ['a switch turned off after the round was announced, which stays open', { reviewRound: 1 }, { autoFix: false }, [segmentEnd('review', 'completed')]],
    ['a mark without a review', { reviewRound: 1, reviewTicket: unreviewed }, {}, [kept, segmentEnd('review', 'interrupted')]],
    ['no mark and no review', { reviewRound: 0, reviewTicket: '' }, {}, [kept, segmentEnd('review', 'interrupted')]],
    ['a record that lost its numbers', { reviewRound: 0, reviewTicket: '' }, {}, [segmentEnd('review', 'interrupted')], { numbers: '2 1' }],
    ['an Autopilot chain that converged above two rounds', { reviewRound: 3, ...bound('converged') }, {}, closed(3)],
    ['an Autopilot chain at its limit', { reviewRound: 1, ...bound('max-rounds') }, {}, limit(1)],
  ];
  for (const [index, [label, document, hooks, facts, damage]] of cases.entries()) {
    workflow({ ...REVIEWED, codeReviewDone: true, chainDone: true, ...document });
    fs.writeFileSync(path.join(fx.repo, '.zensu', 'config.json'), JSON.stringify({ hooks }));
    patchRecord(fx, () => ({ chain: { ...announced, ...damage } }));
    fire(fx, 'PostToolUse', tool);
    assert.deepEqual((await callsAfter(fx, index + 2))[index + 1].facts, facts, label);
  }
});

test('AC-009 the review settings are the ones the workflow hooks read', { skip: !POSIX }, (t) => {
  const fx = fixture(t);
  const bodies = [
    '{}', '{"hooks":{"autoFixMaxRounds":5,"autoFix":false}}', '{"hooks":{"autoFixMaxRounds":0,"reviewConvergence":false}}', '{"hooks":{"autoFixMaxRounds":100}}',
    '{"hooks":{"autoFixMaxRounds":"3"}}', '{"hooks":[5]}', 'null', 'not json',
  ];
  const homes = bodies.map((body, index) => {
    const home = path.join(fx.base, `settings-${index}`);
    fs.mkdirSync(path.join(home, '.zensu'), { recursive: true });
    fs.writeFileSync(path.join(home, '.zensu', 'config.json'), body);
    return home;
  });
  const script = `
    . "$1/hooks/lib/zensu-config.sh"
    shift
    for HOME in "$@"; do
      ledgered=false
      zensu_hook_enabled autoFix && zensu_hook_enabled reviewConvergence && ledgered=true
      echo "$(zensu_autofix_max_rounds) $ledgered"
    done
  `;
  const extra = { CLAUDE_PROJECT_DIR: undefined };
  const shell = childProcess.spawnSync('bash', ['-c', script, 'settings', ROOT, ...homes], { encoding: 'utf8', env: environment(fx, extra) });
  assert.equal(shell.status, 0, shell.stderr);
  const read = homes.map((HOME) => progress.reviewSettings(environment(fx, { ...extra, HOME }), fx.repo));
  assert.deepEqual(read.map(({ rounds, ledgered }) => `${rounds} ${ledgered}`), shell.stdout.trimEnd().split('\n'));
});

const GH = `#!/bin/sh
case "$1 $2" in
  'auth status') exit 0 ;;
  'pr view')
    ps -o pgid= -p $$ >> "$ZP_FORGE.askers"
    printf '%s\\n' "\${ZENSU_VCS_NO_PROBE:-}" >> "$ZP_FORGE.probing"
    ;;
  *) exit 1 ;;
esac
for argument in "$@"; do number="$argument"; done
case "$number" in
  *[!0-9]*) answer="$ZP_FORGE.branch" ;;
  *) answer="$ZP_FORGE.$number" ;;
esac
[ -f "$answer" ] || { echo 'no pull requests found for branch "feature/reporter"' >&2; exit 1; }
cat "$answer"
`;

const GLAB = `#!/bin/sh
[ "$1 $2" = 'mr view' ] || exit 1
ps -o pgid= -p $$ >> "$ZP_FORGE.askers"
cat "$ZP_FORGE.merge-request"
`;

function forge(t, remote = 'https://github.com/acme/demo.git') {
  const fx = fixture(t);
  fs.rmSync(fx.git, { recursive: true, force: true });
  const git = (...args) => childProcess.execFileSync('git', args, {
    cwd: fx.repo,
    stdio: 'pipe',
    env: { PATH: process.env.PATH, HOME: fx.home, GIT_AUTHOR_NAME: 'T', GIT_AUTHOR_EMAIL: 't@example.com', GIT_COMMITTER_NAME: 'T', GIT_COMMITTER_EMAIL: 't@example.com' },
  });
  git('init', '-q', '-b', 'feature/reporter');
  git('commit', '-q', '--allow-empty', '-m', 'one');
  git('remote', 'add', 'origin', remote);
  begin(fx, goalReceipt());
  executable(path.join(fx.bin, 'gh'), GH);
  fx.forge = path.join(fx.base, 'forge');
  fx.answers = (name, number, state) => fs.writeFileSync(`${fx.forge}.${name}`, JSON.stringify({ number, state, url: `https://github.com/acme/demo/pull/${number}`, baseRefName: 'main', headRefName: 'feature/reporter' }));
  fx.commit = () => git('commit', '-q', '--allow-empty', '-m', 'more');
  fx.askers = () => (fs.existsSync(`${fx.forge}.askers`) ? fs.readFileSync(`${fx.forge}.askers`, 'utf8').split('\n').filter(Boolean).map(Number) : []);
  fx.stop = async (asks) => {
    const before = fx.askers().length;
    assert.equal(fire(fx, 'Stop', {}, { ZP_FORGE: fx.forge }).status, 0);
    if (asks) await until(() => fx.askers().length > before && fx.askers().every(gone));
    else await delay(800);
    await settle(fx);
  };
  fx.linked = () => readCalls(fx).flatMap(({ facts }) => facts).filter(({ kind }) => kind === 'change_request_linked').map(({ payload }) => payload);
  return fx;
}

const linkTo = (number, state) => ({ repository: 'acme/demo', number, state, url: `https://github.com/acme/demo/pull/${number}` });

test('AC-011 the pull request of the branch is reported once per change', { skip: !POSIX }, async (t) => {
  const fx = forge(t);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [], 'no pull request yet');
  fx.answers('branch', 7, 'OPEN');
  await fx.stop(false);
  assert.deepEqual(fx.linked(), [], 'the forge is asked at most once a minute');
  age(fx, 61000);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [linkTo(7, 'open')]);
  const questions = fx.askers().length;
  age(fx, 61000);
  await fx.stop(false);
  assert.equal(fx.askers().length, questions, 'an unchanged head with a known open pull request waits five minutes');
  fx.commit();
  age(fx, 61000);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [linkTo(7, 'open')], 'the same answer is not sent twice');
  fx.answers('branch', 7, 'MERGED');
  age(fx, 301000);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [linkTo(7, 'open'), linkTo(7, 'merged')]);
  age(fx, 301000);
  await fx.stop(true);
  assert.deepEqual(fx.linked().length, 2);
  assert.deepEqual([...new Set(fs.readFileSync(`${fx.forge}.probing`, 'utf8').trimEnd().split('\n'))], ['1'], 'no background call probes a host');
});

test('AC-011 an older pull request of a reused branch name stays unreported, and a known one is followed by number', { skip: !POSIX }, async (t) => {
  const fx = forge(t);
  fx.answers('branch', 3, 'MERGED');
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [], 'a merged pull request this session never saw open says nothing');
  fx.answers('branch', 8, 'OPEN');
  age(fx, 61000);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [linkTo(8, 'open')]);
  fs.rmSync(`${fx.forge}.branch`);
  fx.answers('8', 8, 'CLOSED');
  age(fx, 301000);
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [linkTo(8, 'open'), linkTo(8, 'closed')]);
  fx.answers('branch', 9, 'OPEN');
  age(fx, 61000);
  await fx.stop(true);
  fx.answers('branch', 10, 'OPEN');
  fx.answers('9', 9, 'MERGED');
  age(fx, 301000);
  await fx.stop(true);
  assert.deepEqual(fx.linked().slice(2), [linkTo(9, 'open'), linkTo(9, 'merged'), linkTo(10, 'open')], 'the end of the known one goes out before the new one');
  fx.answers('branch', 11, 'OPEN');
  fx.answers('10', 10, 'OPEN');
  age(fx, 301000);
  await fx.stop(true);
  assert.deepEqual(fx.linked().slice(5), [linkTo(11, 'open')], 'one pull request is followed at a time');
});

test('AC-011 a GitLab merge request is linked with the full path of its project', { skip: !POSIX }, async (t) => {
  const fx = forge(t, 'https://gitlab.com/acme/tools/demo.git');
  const url = 'https://gitlab.com/acme/tools/demo/-/merge_requests/12';
  executable(path.join(fx.bin, 'glab'), GLAB);
  fs.writeFileSync(`${fx.forge}.merge-request`, JSON.stringify({ iid: 12, web_url: url, state: 'opened', source_branch: 'feature/reporter', target_branch: 'main' }));
  await fx.stop(true);
  assert.deepEqual(fx.linked(), [{ repository: 'acme/tools/demo', number: 12, state: 'open', url }]);
});

test('AC-012 the wrapper starts no node process while the repository holds no capture directory', { skip: !POSIX }, (t) => {
  const fx = fixture(t, { receipt: null });
  const marker = path.join(fx.base, 'node-started');
  executable(path.join(fx.bin, 'node'), `#!/bin/sh\n: > "${marker}"\nexec "${process.execPath}" "$@"\n`);
  const nested = path.join(fx.repo, 'deep', 'er');
  fs.mkdirSync(nested, { recursive: true });
  const run = (cwd, extra = {}) => {
    fs.rmSync(marker, { force: true });
    const result = childProcess.spawnSync('bash', [WRAPPER], {
      cwd,
      encoding: 'utf8',
      env: environment(fx, extra),
      input: JSON.stringify(payloadOf(fx, 'UserPromptSubmit', { prompt: 'x'.repeat(300000) })),
    });
    assert.deepEqual([result.error, result.status, result.stdout, result.stderr], [undefined, 0, '', '']);
    return fs.existsSync(marker);
  };
  assert.equal(run(nested), false);
  assert.equal(run(fx.home, { CLAUDE_PROJECT_DIR: undefined }), false);
  fs.mkdirSync(fx.store, { recursive: true });
  assert.equal(run(nested), true, 'a capture directory above the working directory is found');
  assert.equal(run(fx.home), true, 'the project directory counts as well');
  assert.equal(run(nested, { CLAUDE_PLUGIN_ROOT: fx.home }), false, 'another declared plugin root starts nothing');
  const linked = path.join(fx.base, 'linked-worktree');
  const admin = path.join(fx.git, 'worktrees', 'linked-worktree');
  fs.mkdirSync(linked);
  bareGit(admin, 'other');
  fs.writeFileSync(path.join(linked, '.git'), `gitdir: ${admin}\n`);
  assert.equal(run(linked, { CLAUDE_PROJECT_DIR: undefined }), false, 'a linked worktree has its own capture directory');
  fs.mkdirSync(path.join(admin, 'zensu-ai-work-v1'));
  assert.equal(run(linked, { CLAUDE_PROJECT_DIR: undefined }), true);
});

test('AC-012 the wrapper and the module find the same repository in every layout', { skip: !POSIX }, (t) => {
  const fx = fixture(t);
  const started = path.join(fx.base, 'node-started');
  executable(path.join(fx.bin, 'node'), `#!/bin/sh\n: > "${started}"\n`);
  const bare = path.join(fx.base, 'without-capture');
  bareGit(bare, 'other');
  const pointer = (content) => (entry) => fs.writeFileSync(entry, typeof content === 'function' ? content(entry) : content);
  const layouts = [
    ['a folder of the repository', true, () => {}],
    ['a malformed pointer', true, pointer('no pointer\n')],
    ['a pointer to a missing directory', true, pointer(`gitdir: ${fx.base}/missing\n`)],
    ['an empty git directory', true, (entry) => fs.mkdirSync(entry)],
    ['a pipe', true, (entry) => childProcess.execFileSync('mkfifo', [entry])],
    ['a repository without capture', false, pointer(`gitdir: ${bare}\n`)],
    ['a pointer with tabs, trailing blanks and a carriage return', false, pointer(`gitdir:\t ${bare} \t\r\nmore\n`)],
    ['a relative pointer without a line end', false, pointer((entry) => `gitdir: ${path.relative(path.dirname(entry), bare)}`)],
  ];
  const alone = { CLAUDE_PROJECT_DIR: undefined };
  const check = (label, cwd, captured, extra = {}) => {
    fs.rmSync(started, { force: true });
    childProcess.spawnSync('bash', [WRAPPER], { cwd, env: environment(fx, { ...alone, ...extra }), input: '{}' });
    assert.equal(fs.existsSync(started), captured, `${label}, wrapper`);
    const reported = progress.report(payloadOf(fx, 'UserPromptSubmit', { cwd, prompt: 'x' }), { environment: environment(fx, alone), cwd: fx.repo });
    assert.equal(reported, captured, `${label}, module`);
  };
  for (const [index, [label, captured, prepare]] of layouts.entries()) {
    const inside = path.join(fx.repo, `layout-${index}`);
    fs.mkdirSync(path.join(inside, 'deep'), { recursive: true });
    prepare(path.join(inside, '.git'));
    check(label, path.join(inside, 'deep'), captured);
  }
  const alias = path.join(fx.base, 'alias');
  fs.symlinkSync(path.join(fx.repo, 'layout-0', 'deep'), alias);
  check('a linked working directory', alias, true, { PWD: alias });
});

test('a linked worktree reports its own branch and folder, and a home directory gives no folder name', { skip: !POSIX }, async (t) => {
  const fx = fixture(t);
  const linked = path.join(fx.base, 'side-tree');
  const admin = path.join(fx.git, 'worktrees', 'side-tree');
  fs.mkdirSync(linked);
  bareGit(admin, 'side/branch');
  fs.writeFileSync(path.join(linked, '.git'), 'gitdir: ../demo-worktree/.git/worktrees/side-tree\n');
  fs.mkdirSync(path.join(admin, 'zensu-ai-work-v1'));
  fs.writeFileSync(path.join(admin, 'zensu-ai-work-v1', `${KEY}.json`), JSON.stringify(goalReceipt({ id: NEXT_WORK })));
  fire(fx, 'UserPromptSubmit', { cwd: linked, prompt: 'x' });
  const [call] = await callsAfter(fx, 1);
  assert.equal(call.cwd, linked);
  assert.deepEqual(call.facts[0].payload, { harness: 'claude_code', clientVersion: VERSION, branch: 'side/branch', worktree: 'side-tree' });
  planned.fx = fx;
  const before = process.env.HOME;
  process.env.HOME = fx.repo;
  try {
    assert.deepEqual(step(null, 'UserPromptSubmit', { prompt: 'x' }).facts[0].payload, { harness: 'claude_code', clientVersion: VERSION, branch: 'feature/reporter' });
  } finally {
    process.env.HOME = before;
  }
});

test('AC-013 the documentation names every fact kind, host event and switch of the reporter', () => {
  const read = (name) => fs.readFileSync(path.join(ROOT, name), 'utf8');
  const capture = read('docs/ai-work-capture.md');
  const fields = Object.values(progress.FACTS).flatMap((rules) => Object.keys(rules));
  for (const name of [...Object.keys(progress.FACTS), ...fields.map((field) => `\`${field}\``), ...progress.EVENTS, 'hooks.aiWorkProgress', '0.24.0', 'zensu-ai-work-v1/reporter']) {
    assert.ok(capture.includes(name), `docs/ai-work-capture.md names ${name}`);
  }
  const configuration = read('docs/configuration.md');
  for (const name of ['`ai-work-progress.sh`', '`hooks.aiWorkProgress: false`', '`aiWorkProgress`']) assert.ok(configuration.includes(name), name);
  assert.match(read('README.md'), /progress facts/i);
  assert.equal(JSON.parse(read('config.example.json')).hooks.aiWorkProgress, true);
});
