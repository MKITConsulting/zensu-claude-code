import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import childProcess from 'node:child_process';

const HOOK = new URL('../../plugins/session-hub/hooks/lib/session-hub-decision-v1.mjs', import.meta.url);
const mod = await import(HOOK);
const courier = await import(new URL('../../plugins/session-hub/hooks/lib/session-hub-courier-v1.mjs', import.meta.url));
const hooks = JSON.parse(fs.readFileSync(new URL('../../plugins/session-hub/hooks/hooks.json', import.meta.url), 'utf8'));
const contract = JSON.parse(fs.readFileSync(new URL('../../plugins/session-hub/hooks/interaction-contract.json', import.meta.url), 'utf8'));

const tmp = () => fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'zensu-decision-unit-')));
const SESSION = '0f8fad5b-d9cb-469f-a165-70867728950e';
const HOOK_PATH = path.resolve(new URL(HOOK).pathname);
const POSIX = process.platform !== 'win32';

const event = (overrides = {}) => ({
  session_id: SESSION,
  transcript_path: '/Users/dev/.claude/projects/app/session.jsonl',
  cwd: '/Users/dev/Code/app',
  permission_mode: 'default',
  hook_event_name: 'PermissionRequest',
  tool_name: 'Bash',
  tool_input: { command: 'npm test', description: 'Run the tests' },
  ...overrides,
});

const lineBytes = (request) => Buffer.byteLength(courier.requestLine(request) ?? '', 'utf8');

function writePointer(root, socket, file) {
  const dir = path.join(root, 'zensu', 'session-hub', 'v1');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(dir, 'hub.json'), `${JSON.stringify({ schemaVersion: 1, protocol: 1, socket, courier: file })}\n`, { mode: 0o600 });
}

const STAND_IN = `
import fs from 'node:fs';
import path from 'node:path';
const args = process.argv.slice(2);
const socket = args[args.indexOf('--socket') + 1];
const mode = path.basename(socket, '.sock');
let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => { input += chunk; });
process.stdin.on('end', () => {
  fs.writeFileSync(socket + '.started', JSON.stringify({ pid: process.pid, input, args }));
  if (mode === 'withdrawn') process.stdout.write('{"v":1,"kind":"withdrawn"}\\n');
  else setInterval(() => {}, 1000);
});
`;

function standIn(mode) {
  const root = tmp();
  const script = path.join(root, 'stand-in.mjs');
  fs.writeFileSync(script, STAND_IN);
  const socket = path.join(root, `${mode}.sock`);
  const file = path.join(root, 'zensu-session-hub-courier');
  writePointer(root, socket, file);
  const spawn = (command, args, options) => childProcess.spawn(process.execPath, [script, ...args], options);
  return { root, socket, file, script, spawn };
}

async function until(check, limit = 10_000) {
  const end = Date.now() + limit;
  while (Date.now() < end) {
    const value = check();
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  return check();
}

const unverified = (relayRequest) => (request, options) => relayRequest(request, { ...options, verify: async () => false });

test('the hook speaks the decision contract, waits inside its own timeout and runs for every tool', () => {
  assert.equal(contract.interaction.contract, 2);
  assert.equal(courier.CONTRACT, contract.interaction.contract);
  assert.equal(mod.EVENT, 'PermissionRequest');
  assert.equal(mod.KIND, 'decision');
  assert.equal(mod.MAX_FIELD_BYTES, 64 * 1024);
  assert.equal(mod.FIELD_BOUNDS[0], mod.MAX_FIELD_BYTES);
  assert.ok(mod.FIELD_BOUNDS.every((bound, index) => index === 0 || bound < mod.FIELD_BOUNDS[index - 1]));
  const entries = hooks.hooks.PermissionRequest;
  assert.equal(entries.length, 1);
  assert.equal(entries[0].matcher, '*');
  assert.deepEqual(entries[0].hooks, [
    { type: 'command', command: 'node', args: ['${CLAUDE_PLUGIN_ROOT}/hooks/lib/session-hub-decision-v1.mjs'], timeout: mod.HOOK_TIMEOUT_SECONDS },
  ]);
  assert.equal(mod.HOOK_TIMEOUT_SECONDS, 3600);
  assert.ok(mod.WAIT_SECONDS < mod.HOOK_TIMEOUT_SECONDS);
  assert.ok(mod.WAIT_SECONDS <= courier.MAX_WAIT_SECONDS);
});

test('a text is cut on a character boundary and reports the cut', () => {
  assert.deepEqual(mod.cutText('short', 64), { text: 'short', cut: false });
  assert.deepEqual(mod.cutText('ab', 2), { text: 'ab', cut: false });
  assert.deepEqual(mod.cutText('aé', 2), { text: 'a', cut: true });
  assert.deepEqual(mod.cutText('😀😀', 6), { text: '😀', cut: true });
  assert.deepEqual(mod.cutText('😀', 3), { text: '', cut: true });
});

test('every text of a value is cut, keys included, and nothing else changes', () => {
  const kept = mod.cutValue({ long: 'x'.repeat(10), ['k'.repeat(9)]: [1, true, null, 'yyyyyyyyyy'], n: 7 }, 4);
  assert.equal(kept.cut, true);
  assert.deepEqual(JSON.parse(JSON.stringify(kept.value)), { long: 'xxxx', kkkk: [1, true, null, 'yyyy'], n: 7 });
  assert.deepEqual(mod.cutValue({ a: 'b' }, 4), { value: Object.assign(Object.create(null), { a: 'b' }), cut: false });
  const polluted = mod.cutValue(JSON.parse('{"__proto__": {"admin": true}}'), 64);
  assert.equal(Object.getPrototypeOf(polluted.value), null);
  assert.deepEqual(JSON.parse(JSON.stringify(polluted.value)), JSON.parse('{"__proto__": {"admin": true}}'));
  assert.equal({}.admin, undefined);
});

test('a permission request becomes one decision request with the tool, its input, the mode and the folder', () => {
  const request = mod.decisionRequest(event());
  assert.deepEqual(JSON.parse(JSON.stringify(request)), {
    kind: 'decision',
    session: SESSION,
    tool: 'Bash',
    input: { command: 'npm test', description: 'Run the tests' },
    mode: 'default',
    folder: '/Users/dev/Code/app',
    cut: false,
  });
  assert.deepEqual(JSON.parse(JSON.stringify(mod.decisionRequest(event({ tool_input: undefined, permission_mode: 7, cwd: '' })))), {
    kind: 'decision',
    session: SESSION,
    tool: 'Bash',
    input: null,
    mode: null,
    folder: null,
    cut: false,
  });
});

test('anything but a permission request of a named session and tool reports nothing', () => {
  for (const other of [
    null,
    [],
    'PermissionRequest',
    event({ hook_event_name: 'PreToolUse' }),
    event({ hook_event_name: undefined }),
    event({ session_id: '' }),
    event({ session_id: 42 }),
    event({ session_id: 's'.repeat(129) }),
    event({ tool_name: '' }),
    event({ tool_name: undefined }),
  ]) {
    assert.equal(mod.decisionRequest(other), null, JSON.stringify(other)?.slice(0, 80));
  }
});

test('a field over 64 KiB is cut and the request says so', () => {
  const request = mod.decisionRequest(event({ tool_name: 'Write', tool_input: { file_path: '/x', content: 'z'.repeat(100 * 1024) } }));
  assert.equal(request.cut, true);
  assert.equal(Buffer.byteLength(request.input.content, 'utf8'), mod.MAX_FIELD_BYTES);
  assert.equal(request.input.file_path, '/x');
  assert.ok(lineBytes(request) <= courier.MAX_LINE_BYTES);
});

test('fields that together pass the line bound are cut to a smaller bound until the line fits', () => {
  const input = Object.fromEntries(Array.from({ length: 8 }, (_, index) => [`part${index}`, 'q'.repeat(60 * 1024)]));
  const request = mod.decisionRequest(event({ tool_input: input }));
  assert.equal(request.cut, true);
  assert.ok(lineBytes(request) <= courier.MAX_LINE_BYTES);
  for (const value of Object.values(request.input)) assert.equal(value.length, 16 * 1024);
});

test('an input too large at every bound is sent without its content, marked as cut', () => {
  const input = Array.from({ length: 2000 }, () => 'w'.repeat(300));
  const request = mod.decisionRequest(event({ tool_input: input, cwd: '/Users/dev/Code/app' }));
  assert.deepEqual(JSON.parse(JSON.stringify(request)), {
    kind: 'decision',
    session: SESSION,
    tool: 'Bash',
    input: null,
    mode: null,
    folder: null,
    cut: true,
  });
});

test('a report hands the relay the request, the development switch, the wait and a spawn it tracks', async () => {
  const calls = [];
  const relayRequest = async (request, options) => {
    calls.push({ request, options });
    return { ok: true, reply: { v: 1, kind: 'withdrawn' }, trust: 'signed' };
  };
  const outcome = await mod.report(JSON.stringify(event()), { relayRequest, allowUnsigned: () => true, root: '/nowhere' });
  assert.deepEqual(outcome, { ok: true, reply: { v: 1, kind: 'withdrawn' }, trust: 'signed' });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].request.kind, 'decision');
  assert.equal(calls[0].options.allowUnsigned, true);
  assert.equal(calls[0].options.wait, mod.WAIT_SECONDS);
  assert.equal(calls[0].options.root, '/nowhere');
  assert.equal(typeof calls[0].options.spawn, 'function');
  await mod.report(JSON.stringify(event()), { relayRequest, allowUnsigned: () => 'true' });
  assert.equal(calls[1].options.allowUnsigned, false);
  assert.equal(Object.hasOwn(calls[1].options, 'root'), false);
});

test('a report that is no decision never starts the relay, and a failing relay ends quietly', async () => {
  let started = 0;
  const relayRequest = async () => {
    started += 1;
    throw new Error('relay broke');
  };
  for (const text of ['', 'not json', JSON.stringify(event({ hook_event_name: 'Stop' })), null]) {
    assert.deepEqual(await mod.report(text, { relayRequest, allowUnsigned: () => false }), { ok: false, reason: 'event' });
  }
  assert.equal(started, 0);
  assert.deepEqual(await mod.report(JSON.stringify(event()), { relayRequest, allowUnsigned: () => false }), { ok: false, reason: 'relay' });
  assert.equal(started, 1);
});

test('without a pointer the report ends at once and starts nothing', async () => {
  let spawned = 0;
  const started = Date.now();
  const outcome = await mod.report(JSON.stringify(event()), {
    allowUnsigned: () => true,
    root: tmp(),
    spawn: () => {
      spawned += 1;
      throw new Error('must not start');
    },
  });
  assert.deepEqual(outcome, { ok: false, reason: 'no-pointer' });
  assert.equal(spawned, 0);
  assert.ok(Date.now() - started < 2000);
});

test('the courier receives exactly the decision line, and a withdrawn reply ends the report', { skip: !POSIX }, async () => {
  const hub = standIn('withdrawn');
  const children = new Set();
  const outcome = await mod.report(JSON.stringify(event()), {
    relayRequest: unverified(courier.relay),
    allowUnsigned: () => true,
    root: hub.root,
    spawn: hub.spawn,
    children,
  });
  assert.deepEqual(outcome, { ok: true, reply: { v: 1, kind: 'withdrawn' }, trust: 'unsigned' });
  const seen = JSON.parse(fs.readFileSync(`${hub.socket}.started`, 'utf8'));
  assert.deepEqual(seen.args, ['--socket', hub.socket, '--wait', String(mod.WAIT_SECONDS)]);
  assert.equal(seen.input, courier.requestLine(mod.decisionRequest(event())));
  assert.equal(children.size, 0);
});

test('stopping the report kills the courier it started, so the Hub lets the decision go', { skip: !POSIX }, async () => {
  const hub = standIn('hold');
  const children = new Set();
  const running = mod.report(JSON.stringify(event()), {
    relayRequest: unverified(courier.relay),
    allowUnsigned: () => true,
    root: hub.root,
    spawn: hub.spawn,
    children,
  });
  const seen = await until(() => fs.existsSync(`${hub.socket}.started`) && JSON.parse(fs.readFileSync(`${hub.socket}.started`, 'utf8')));
  assert.ok(seen, 'the stand-in courier started');
  assert.equal(children.size, 1);
  mod.stopAll(children);
  assert.equal(children.size, 0);
  const outcome = await running;
  assert.equal(outcome.ok, false);
  assert.throws(() => process.kill(seen.pid, 0), { code: 'ESRCH' });
});

test('run as a hook it prints nothing and exits 0, with or without a Hub', { skip: !POSIX }, () => {
  const home = tmp();
  for (const input of [JSON.stringify(event()), 'not json', '']) {
    const run = childProcess.spawnSync(process.execPath, [HOOK_PATH], { input, env: { HOME: home }, encoding: 'utf8', timeout: 20_000 });
    assert.equal(run.status, 0, run.stderr);
    assert.equal(run.stdout, '');
    assert.equal(run.stderr, '');
  }
});

test('a hook that Claude Code ends takes its courier with it', { skip: !POSIX }, async () => {
  const home = tmp();
  const root = path.join(home, '.claude');
  const socket = path.join(home, 'hold.sock');
  const file = path.join(home, 'zensu-session-hub-courier');
  fs.writeFileSync(file, `#!${process.execPath}\n${STAND_IN}`, { mode: 0o700 });
  writePointer(root, socket, file);
  fs.mkdirSync(path.join(home, '.zensu'), { mode: 0o700 });
  fs.writeFileSync(path.join(home, '.zensu', 'config.json'), JSON.stringify({ sessionHub: { allowDevelopmentCourier: true } }), { mode: 0o600 });
  const hook = childProcess.spawn(process.execPath, [HOOK_PATH], { env: { HOME: home }, stdio: ['pipe', 'pipe', 'pipe'] });
  let stdout = '';
  hook.stdout.on('data', (chunk) => { stdout += chunk; });
  hook.stdin.end(JSON.stringify(event()));
  const seen = await until(() => fs.existsSync(`${socket}.started`) && JSON.parse(fs.readFileSync(`${socket}.started`, 'utf8')), 20_000);
  assert.ok(seen, 'the hook started the courier');
  const exited = new Promise((resolve) => hook.on('exit', (code, signal) => resolve({ code, signal })));
  hook.kill('SIGTERM');
  assert.deepEqual(await exited, { code: 0, signal: null });
  assert.equal(stdout, '');
  const gone = await until(() => {
    try {
      process.kill(seen.pid, 0);
      return false;
    } catch (error) {
      return error.code === 'ESRCH';
    }
  });
  assert.equal(gone, true);
});
