'use strict';

const childProcess = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const CONFIG_KEY = 'aiWorkProgress';
const STORE_DIRECTORY = 'zensu-ai-work-v1';
const RECORD_DIRECTORY = 'reporter';
const RECORD_SCHEMA = 1;
const LIMITS = Object.freeze({
  receiptBytes: 98304,
  recordBytes: 8192,
  pointerBytes: 4096,
  inputBytes: 16 * 1024 * 1024,
  promptWindow: 16384,
  storedSteps: 50,
  reviewRounds: 2,
  lockWaitMs: 25,
  lockStaleMs: 5000,
  signalMs: 90000,
  siblingMs: 30000,
  aheadMs: 30000,
  predecessorMs: 30000,
  runnerLifeMs: 75000,
  cliMs: 20000,
  forgeMs: 30000,
  forgeAskMs: 60000,
  knownRequestMs: 300000,
  strayMs: 3600000,
  recordIdleMs: 30 * 24 * 3600000,
});
const VOCABULARY = Object.freeze({
  harnesses: Object.freeze(['claude_code']),
  sessionEndReasons: Object.freeze(['ended', 'unknown']),
  phases: Object.freeze(['implement', 'review', 'fix']),
  segmentOutcomes: Object.freeze(['completed', 'interrupted', 'failed']),
  waitSubjectOutcomes: Object.freeze({
    plan_approval: Object.freeze(['approved', 'cancelled']),
    question: Object.freeze(['answered', 'cancelled']),
    permission: Object.freeze(['granted', 'cancelled']),
  }),
  changeRequestStates: Object.freeze(['open', 'merged', 'closed']),
  activities: Object.freeze(['editing', 'delegating']),
});
const TOOL_EVENTS = new Set(['PreToolUse', 'PostToolUse']);
const EVENTS = new Set([
  'SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'PermissionRequest',
  'Stop', 'StopFailure', 'Interrupt', 'SessionEnd',
]);
const WAIT_TOOLS = Object.freeze({ AskUserQuestion: 'question', ExitPlanMode: 'plan_approval' });
const EDIT_TOOLS = new Set(['Edit', 'Write', 'MultiEdit', 'NotebookEdit']);
const DELEGATE_TOOLS = new Set(['Agent', 'Task']);
const TODO_TOOL = 'TodoWrite';
const PLAN_TOOL = 'mcp__ccd_turn__update_plan';
const STEP_STATES = Object.freeze(['pending', 'in_progress', 'completed']);
const BACKGROUND_AGENTS = new Set(['subagent', 'workflow']);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SHA = /^(?:[0-9a-f]{40}|[0-9a-f]{64})$/;
const DIGEST = /^[0-9a-f]{16}$/;
const ROUND_NUMBERS = /^\d{1,9}(?: \d{1,9}){3}$/;
const TICKET_WITHOUT_REVIEW = /^zc_./;
const DOT_INSIDE = /\.[\p{L}\p{N}]/u;
const NUMBER_OR_ABBREVIATION = /^[^\p{L}\p{N}.]*(?:v?\d+(?:\.\d+)+|(?:e\.g|i\.e)(?=\.))[^\p{L}\p{N}]*$/iu;

const isObject = (value) => Boolean(value) && typeof value === 'object' && !Array.isArray(value);
const natural = (value) => (Number.isSafeInteger(value) && value >= 0 ? value : 0);
const ignore = () => undefined;
const digestOf = (value) => crypto.createHash('sha256').update(value).digest('hex').slice(0, 16);

function pause(milliseconds) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, milliseconds);
}

function remove(file) {
  try {
    fs.unlinkSync(file);
  } catch (_error) {
    return;
  }
}

function words(value) {
  return ` ${value.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim()} `;
}

let namesKept = null;

function keptNames() {
  if (namesKept !== null) return namesKept;
  const host = os.hostname();
  const { USER, LOGNAME, USERNAME } = process.env;
  const spoken = (names) => [...new Set(names.filter(Boolean).map(words))].filter((name) => name.trim().length >= 3);
  namesKept = {
    machine: spoken([host, host.split('.')[0]]),
    person: spoken([path.basename(os.homedir()), USER, LOGNAME, USERNAME]),
  };
  return namesKept;
}

function namesMachine(value) {
  const spoken = words(value);
  return keptNames().machine.some((name) => spoken.includes(name));
}

function isLabel(value) {
  if (!/^[\p{L}\p{M}\p{N} .,:!?()+&%#…–—-]+$/u.test(value) || [...value].length > 120) return false;
  if (/\d{1,3}(?:\.\d{1,3}){3}/.test(value)) return false;
  const tokens = value.split(' ');
  if (tokens.some((token) => DOT_INSIDE.test(token) && !NUMBER_OR_ABBREVIATION.test(token))) return false;
  if (tokens.some((token) => token.length > 40 || (token.length >= 16 && /\p{L}/u.test(token) && /\p{N}/u.test(token)))) return false;
  const spoken = words(value);
  if (namesMachine(value) || keptNames().person.some((name) => spoken.includes(name))) return false;
  return require('./secret-patterns.js').scan(value).matches.length === 0;
}

function isBranch(value) {
  if ([...value].length > 200 || !/^[\x21-\x7e\p{L}\p{M}\p{N}]+$/u.test(value)) return false;
  if (/[\\~^:?*[]/.test(value) || value === '@' || value.startsWith('-') || value.endsWith('.')) return false;
  if (value.includes('..') || value.includes('@{') || namesMachine(value)) return false;
  return value.split('/').every((part) => part !== '' && !part.startsWith('.') && !part.endsWith('.lock'));
}

function isFolder(value) {
  return /^[A-Za-z0-9._+-]{1,100}$/.test(value) && !namesMachine(value) && !keptNames().person.includes(words(value));
}

function isVersion(value) {
  return /^[A-Za-z0-9._+-]{1,32}$/.test(value);
}

function isRepository(value) {
  return value.length <= 200 && /^[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)+$/.test(value)
    && value.split('/').every((part) => part !== '.' && part !== '..');
}

function isLink(value) {
  if (value.length > 500 || !/^https:\/\/[\x21-\x7e]+$/.test(value) || /["'<>`\\{}|^()?#]/.test(value)) return false;
  const rest = value.slice('https://'.length);
  const start = rest.indexOf('/');
  if (start !== -1 && /[[\]]/.test(rest.slice(start))) return false;
  try {
    const url = new URL(value);
    return url.hostname !== '' && url.username === '' && url.password === '' && !namesMachine(url.hostname);
  } catch (_error) {
    return false;
  }
}

const oneOf = (values) => (value) => (values.includes(value) ? value : undefined);
const count = (least, most) => (value) => (Number.isSafeInteger(value) && value >= least && value <= most ? value : undefined);
const text = (accepts) => (value) => (typeof value === 'string' && accepts(value) ? value : undefined);
const flag = (value) => (value === true ? true : undefined);
const required = (read) => ({ read, required: true });
const optional = (read) => ({ read, required: false });

function findingCounts(value) {
  const read = count(0, 10000);
  if (!isObject(value)) return undefined;
  const { open, fixed, blocking } = value;
  if ([open, fixed, blocking].some((entry) => read(entry) === undefined) || blocking > open) return undefined;
  return { open, fixed, blocking };
}

const PHASE = required(oneOf(VOCABULARY.phases));
const SUBJECT = required(oneOf(Object.keys(VOCABULARY.waitSubjectOutcomes)));
const ROUND = required(count(1, 50));
const FACTS = Object.freeze({
  session_started: {
    harness: required(oneOf(VOCABULARY.harnesses)),
    clientVersion: optional(text(isVersion)),
    branch: optional(text(isBranch)),
    worktree: optional(text(isFolder)),
  },
  session_ended: { reason: required(oneOf(VOCABULARY.sessionEndReasons)) },
  turn_started: {},
  turn_ended: {},
  segment_started: { phase: PHASE },
  segment_ended: { phase: PHASE, outcome: required(oneOf(VOCABULARY.segmentOutcomes)) },
  step_progress: { done: required(count(0, 500)), total: required(count(1, 500)), label: optional(text(isLabel)) },
  wait_requested: { subject: SUBJECT },
  wait_resolved: { subject: SUBJECT, outcome: required(text(() => true)) },
  review_round_started: { round: ROUND },
  review_round_ended: {
    round: ROUND,
    findings: required(findingCounts),
    chainClosed: optional(flag),
    limitReached: optional(flag),
  },
  change_request_linked: {
    repository: required(text(isRepository)),
    number: required(count(1, 2147483647)),
    state: required(oneOf(VOCABULARY.changeRequestStates)),
    url: optional(text(isLink)),
  },
  signal: { activity: optional(oneOf(VOCABULARY.activities)) },
});

function admit(kind, payload = {}) {
  if (!Object.prototype.hasOwnProperty.call(FACTS, kind)) return null;
  const admitted = {};
  for (const [field, rule] of Object.entries(FACTS[kind])) {
    const value = rule.read(payload[field]);
    if (value === undefined && rule.required) return null;
    if (value !== undefined) admitted[field] = value;
  }
  if (kind === 'step_progress' && admitted.done > admitted.total) return null;
  if (kind === 'wait_resolved' && !VOCABULARY.waitSubjectOutcomes[admitted.subject].includes(admitted.outcome)) return null;
  return Object.keys(admitted).length === 0 ? { kind } : { kind, payload: admitted };
}

function batchLines(facts) {
  return facts.map(({ kind, payload }) => admit(kind, payload)).filter(Boolean).map((fact) => JSON.stringify(fact));
}

function absent(error) {
  return Boolean(error) && (error.code === 'ENOENT' || error.code === 'ENOTDIR');
}

function readBounded(file, limit) {
  const descriptor = fs.openSync(file, fs.constants.O_RDONLY | (fs.constants.O_NONBLOCK || 0));
  try {
    const stat = fs.fstatSync(descriptor);
    if (!stat.isFile() || stat.size > limit) throw new Error('unusable file');
    return fs.readFileSync(descriptor, 'utf8');
  } finally {
    fs.closeSync(descriptor);
  }
}

function readPlainJson(file, limit) {
  let stat;
  try {
    stat = fs.lstatSync(file);
  } catch (error) {
    if (absent(error)) return undefined;
    throw error;
  }
  if (!stat.isFile()) throw new Error('unusable document');
  return JSON.parse(readBounded(file, limit));
}

function repositoryAbove(directory) {
  if (typeof directory !== 'string' || directory === '' || /[\0\r\n]/.test(directory)) return null;
  const { msysDrivePrefix } = require('./claude-path-v1.js');
  let current;
  try {
    current = fs.realpathSync.native(path.resolve(msysDrivePrefix(directory)));
  } catch (_error) {
    return null;
  }
  for (;;) {
    const gitDir = gitDirectoryIn(current);
    if (gitDir !== null) return { root: current, gitDir };
    const parent = path.dirname(current);
    if (parent === current) return null;
    current = parent;
  }
}

function gitDirectoryIn(root) {
  const entry = path.join(root, '.git');
  try {
    let gitDir = entry;
    if (!fs.statSync(entry).isDirectory()) {
      const pointer = /^gitdir:[ \t]*(\S.*?)[ \t]*$/.exec(readBounded(entry, LIMITS.pointerBytes).split(/\r?\n/, 1)[0]);
      if (!pointer) return null;
      gitDir = path.resolve(root, pointer[1]);
    }
    return fs.statSync(path.join(gitDir, 'HEAD')).isFile() ? gitDir : null;
  } catch (_error) {
    return null;
  }
}

function ownDirectory(directory) {
  try {
    const stat = fs.lstatSync(directory);
    return stat.isDirectory() && (typeof process.getuid !== 'function' || stat.uid === process.getuid());
  } catch (_error) {
    return false;
  }
}

function activeGoal(sessionId, directories) {
  let session = '';
  for (const directory of directories) {
    const repository = repositoryAbove(directory);
    if (repository === null) continue;
    const store = path.join(repository.gitDir, STORE_DIRECTORY);
    if (!ownDirectory(store)) continue;
    session = session || require('./session-control-core-v1.js').sessionKey(sessionId);
    const file = path.join(store, `${session}.json`);
    if (pauseMarked(file)) return null;
    const receipt = readPlainJson(file, LIMITS.receiptBytes);
    if (receipt === undefined) continue;
    if (!isObject(receipt) || receipt.schema !== 1 || !UUID.test(receipt.id) || receipt.capturePaused) return null;
    if (require('./ai-work-recovery-v1.js').isLegacy(receipt)) return null;
    const account = digestOf(JSON.stringify([receipt.apiUrl, receipt.user, receipt.organization]));
    return { session, store, root: repository.root, gitDir: repository.gitDir, work: receipt.id, account };
  }
  return null;
}

function pauseMarked(file) {
  try {
    fs.lstatSync(`${file}.paused`);
    return true;
  } catch (error) {
    if (absent(error)) return false;
    throw error;
  }
}

function configEnvironment(environment) {
  return environment.HOME ? environment : { ...environment, HOME: environment.USERPROFILE || os.homedir() };
}

function switchedOn(environment, base) {
  return require('./hook-environment-v1.js').configHookEnabledStrict(CONFIG_KEY, configEnvironment(environment), base);
}

function reviewSettings(environment, base) {
  const config = safely(() => require('./hook-environment-v1.js').effectiveConfig(configEnvironment(environment), base), {});
  const { autoFix, autoFixMaxRounds, reviewConvergence } = isObject(config) && isObject(config.hooks) ? config.hooks : {};
  return {
    ledgered: autoFix !== false && reviewConvergence !== false,
    rounds: count(1, 99)(autoFixMaxRounds) || LIMITS.reviewRounds,
  };
}

function recordDirectory(goal) {
  return path.join(goal.store, RECORD_DIRECTORY);
}

function recordFile(goal) {
  return path.join(recordDirectory(goal), `${goal.session}.json`);
}

function readRecord(file, now) {
  let stat;
  try {
    stat = fs.lstatSync(file);
  } catch (error) {
    if (absent(error)) return null;
    throw error;
  }
  if (!stat.isFile()) throw new Error('the record is not a plain file');
  if (stat.size > LIMITS.recordBytes) return null;
  let value;
  try {
    value = JSON.parse(readBounded(file, LIMITS.recordBytes));
  } catch (_error) {
    return null;
  }
  return usableRecord(value, now);
}

function pastStamp(value, now) {
  const stamp = natural(value);
  if (stamp <= now) return stamp;
  return stamp - now <= LIMITS.aheadMs ? now : 0;
}

function usableRecord(value, now) {
  if (!isObject(value) || value.schema !== RECORD_SCHEMA || !UUID.test(value.work)) return null;
  const past = (stamp) => pastStamp(stamp, now);
  const record = { work: value.work, at: past(value.at), pid: natural(value.pid), turn: value.turn === 'open' ? 'open' : 'closed' };
  const { account, wait, chain, steps, request } = value;
  if (DIGEST.test(account)) record.account = account;
  if (isObject(wait) && Object.keys(VOCABULARY.waitSubjectOutcomes).includes(wait.subject) && DIGEST.test(wait.digest)) {
    record.wait = { subject: wait.subject, digest: wait.digest, at: past(wait.at) };
  }
  if (isObject(chain) && ['implement', 'review', 'done'].includes(chain.segment)) {
    const numbered = typeof chain.numbers === 'string' && ROUND_NUMBERS.test(chain.numbers);
    record.chain = { segment: chain.segment, fixing: chain.fixing === true, round: natural(chain.round), open: chain.open === true && numbered };
    if (numbered) record.chain.numbers = chain.numbers;
  }
  if (Array.isArray(steps) && steps.length <= LIMITS.storedSteps && steps.every(storedStep)) record.steps = steps;
  if (isObject(request)) record.request = usableRequest(request, past);
  return record;
}

function storedStep(step) {
  return Array.isArray(step) && step.length === 2 && STEP_STATES.includes(step[0]) && typeof step[1] === 'string';
}

function usableRequest(value, past) {
  const request = { asked: past(value.asked) };
  if (['github', 'gitlab'].includes(value.provider) && count(1, 2147483647)(value.number) !== undefined
    && VOCABULARY.changeRequestStates.includes(value.state) && SHA.test(value.head)) {
    Object.assign(request, { provider: value.provider, number: value.number, state: value.state, head: value.head, seen: past(value.seen) });
  }
  return request;
}

function serialized(record) {
  const shapes = [
    record,
    { ...record, steps: record.steps && record.steps.map(([state]) => [state, '']) },
    { ...record, steps: undefined },
  ];
  const texts = shapes.map((shape) => `${JSON.stringify({ schema: RECORD_SCHEMA, ...shape })}\n`);
  return texts.find((candidate) => Buffer.byteLength(candidate) <= LIMITS.recordBytes) || texts[2];
}

function ensureRecordDirectory(goal) {
  const directory = recordDirectory(goal);
  try {
    fs.mkdirSync(directory, { mode: 0o700 });
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
  }
  if (!ownDirectory(directory)) throw new Error('the record directory is not a private directory');
}

function commit(file, record, launchRunner) {
  const draft = `${file}.${process.pid}.tmp`;
  remove(draft);
  let descriptor = fs.openSync(draft, 'wx', 0o600);
  const write = (value) => {
    fs.ftruncateSync(descriptor, 0);
    fs.writeSync(descriptor, serialized(value), 0);
  };
  try {
    write(record);
    if (launchRunner) {
      const pid = launchRunner();
      if (!pid) return false;
      write({ ...record, pid });
    }
    fs.closeSync(descriptor);
    descriptor = null;
    fs.renameSync(draft, file);
    return true;
  } finally {
    if (descriptor !== null) fs.closeSync(descriptor);
    remove(draft);
  }
}

function contended(error) {
  return error.code === 'EEXIST' || (process.platform === 'win32' && ['EPERM', 'EACCES', 'EBUSY'].includes(error.code));
}

function clearStaleLock(lock) {
  try {
    if (Date.now() - fs.lstatSync(lock).mtimeMs > LIMITS.lockStaleMs) remove(lock);
  } catch (_error) {
    return;
  }
}

function underLock(file, droppable, action) {
  const lock = `${file}.lock`;
  const deadline = Date.now() + LIMITS.lockWaitMs;
  let handle = null;
  while (handle === null) {
    try {
      handle = fs.openSync(lock, 'wx', 0o600);
    } catch (error) {
      if (!contended(error)) throw error;
      if (Date.now() >= deadline) return droppable ? false : action();
      clearStaleLock(lock);
      pause(3);
    }
  }
  try {
    return action();
  } finally {
    fs.closeSync(handle);
    remove(lock);
  }
}

function sweepRecords(goal, now) {
  const directory = recordDirectory(goal);
  for (const name of fs.readdirSync(directory).slice(0, 512)) {
    if (!/^scv1_[0-9a-f]{64}\.json(?:$|\.)/.test(name)) continue;
    const idle = name.endsWith('.json') ? LIMITS.recordIdleMs : LIMITS.strayMs;
    try {
      const entry = path.join(directory, name);
      const stat = fs.lstatSync(entry);
      if (stat.isFile() && now - stat.mtimeMs > idle) fs.unlinkSync(entry);
    } catch (_error) {
      continue;
    }
  }
}

function childEnvironment(environment) {
  const env = { ...environment, ZENSU_NO_UPDATE_CHECK: '1' };
  for (const name of Object.keys(env)) {
    if (name.startsWith('GIT_')) delete env[name];
    if (name.toUpperCase() !== 'PATH') continue;
    const entries = env[name].split(path.delimiter).filter((entry) => path.isAbsolute(entry));
    if (entries.length > 0) env[name] = entries.join(path.delimiter);
    else delete env[name];
  }
  return env;
}

function launch(mode, job, environment) {
  let child;
  try {
    child = childProcess.spawn(process.execPath, [__filename, mode], {
      cwd: job.root,
      detached: true,
      env: childEnvironment(environment),
      stdio: ['pipe', 'ignore', 'ignore'],
      windowsHide: true,
    });
  } catch (_error) {
    return 0;
  }
  child.on('error', ignore);
  if (child.stdin) {
    child.stdin.on('error', ignore);
    child.stdin.end(`${JSON.stringify(job)}\n`);
  }
  child.unref();
  return natural(child.pid);
}

function shellInput(prompt) {
  if (typeof prompt !== 'string') return false;
  const open = '<system-reminder>';
  const close = '</system-reminder>';
  let rest = prompt.slice(0, LIMITS.promptWindow).trimStart();
  while (rest.startsWith(open) && rest.includes(close)) rest = rest.slice(rest.indexOf(close) + close.length).trimStart();
  return rest.startsWith('<bash-input>');
}

function backgroundAgents(payload) {
  if (!Array.isArray(payload.background_tasks)) return false;
  return require('./stop-background-wait-v1.js').inFlightTasks(payload).some((task) => BACKGROUND_AGENTS.has(task.type));
}

function callDigest(payload) {
  return digestOf(`${payload.tool_name}\0${JSON.stringify(payload.tool_input) || ''}`);
}

function answered(response) {
  if (!isObject(response) || !isObject(response.answers)) return true;
  return Object.keys(response.answers).length > 0;
}

function branchOf(goal) {
  try {
    const head = /^ref: refs\/heads\/(\S+)$/.exec(readBounded(path.join(goal.gitDir, 'HEAD'), LIMITS.pointerBytes).trim());
    return head ? head[1] : undefined;
  } catch (_error) {
    return undefined;
  }
}

function homeDirectory() {
  try {
    return fs.realpathSync.native(os.homedir());
  } catch (_error) {
    return '';
  }
}

function sessionDescription(goal) {
  return {
    harness: VOCABULARY.harnesses[0],
    clientVersion: require('../../.claude-plugin/plugin.json').version,
    branch: branchOf(goal),
    worktree: goal.root === homeDirectory() ? undefined : path.basename(goal.root),
  };
}

function readSteps(entries) {
  if (!Array.isArray(entries) || entries.length === 0) return null;
  return entries.map((entry) => [
    isObject(entry) && STEP_STATES.includes(entry.status) ? entry.status : 'pending',
    isObject(entry) && typeof entry.content === 'string' && isLabel(entry.content.trim()) ? entry.content.trim() : '',
  ]);
}

function stepProgress(steps, position = 0) {
  const current = steps[position - 1] || steps.find(([state]) => state === 'in_progress');
  return {
    done: steps.filter(([state]) => state === 'completed').length,
    total: steps.length,
    label: current ? current[1] : undefined,
  };
}

function movedSteps(steps, input) {
  const moved = steps.map((step) => [...step]);
  const complete = (index) => {
    if (moved[index]) moved[index][0] = 'completed';
  };
  const begin = (index) => {
    if (moved[index]) moved[index][0] = 'in_progress';
  };
  const current = () => moved.findIndex(([state]) => state === 'in_progress');
  if (Array.isArray(input.done)) input.done.forEach((position) => complete(position - 1));
  if (Number.isSafeInteger(input.start)) begin(input.start - 1);
  if (input.advance === true) {
    complete(current());
    if (current() === -1) begin(moved.findIndex(([state]) => state === 'pending'));
  }
  return moved;
}

function hostStep(response) {
  const entries = Array.isArray(response) ? response : [response];
  const answer = entries.map((entry) => (isObject(entry) && typeof entry.text === 'string' ? entry.text : typeof entry === 'string' ? entry : '')).join('\n');
  const step = /\bstep (\d{1,3}) of (\d{1,3}) is in progress\b/.exec(answer);
  return step ? { position: Number(step[1]), total: Number(step[2]) } : null;
}

function planToolProgress(state, payload) {
  const input = isObject(payload.tool_input) ? payload.tool_input : {};
  const host = hostStep(payload.tool_response);
  const listed = readSteps(input.items);
  const steps = listed || (state.steps ? movedSteps(state.steps, input) : null);
  const agrees = steps !== null && (host === null
    || (steps.length === host.total && steps[host.position - 1] && steps[host.position - 1][0] === 'in_progress'));
  if (agrees) {
    state.steps = steps.length <= LIMITS.storedSteps ? steps : undefined;
    return stepProgress(steps, host === null ? 0 : host.position);
  }
  delete state.steps;
  return host === null ? null : { done: host.position - 1, total: host.total };
}

function toolProgress(state, payload) {
  if (payload.tool_name === PLAN_TOOL) return planToolProgress(state, payload);
  if (payload.tool_name !== TODO_TOOL || !isObject(payload.tool_input)) return null;
  const steps = readSteps(payload.tool_input.todos);
  return steps === null ? null : stepProgress(steps);
}

function projectRoot(goal, environment) {
  const { canonicalDirectory, privateRecordsDirectory } = require('./claude-hook-session-v1.js');
  const records = privateRecordsDirectory(canonicalDirectory(environment.CLAUDE_PLUGIN_DATA, 'CLAUDE_PLUGIN_DATA'));
  const context = readPlainJson(path.join(records, `${goal.session}.json`), LIMITS.receiptBytes);
  return isObject(context) && typeof context.project_root === 'string' ? context.project_root : undefined;
}

function readLedger(root, session) {
  const receipts = require('./edit-landing-receipt-v1.js');
  const ledgers = require('./review-ledger-v1.js');
  const located = receipts.receiptRunLog({ receiptPath: receipts.receiptFile(root, session), projectRoot: root });
  if (located.status !== 'ok') return null;
  const ledger = ledgers.ledgerState({ root: located.root, log: path.join(located.root, located.logRel), report: true });
  if (!['ok', 'partial', 'empty'].includes(ledger.status)) return null;
  const current = ledger.entries.filter((entry) => entry.generation === undefined);
  return {
    rounds: current.map((entry) => entry.round),
    open: ledger.open,
    fixed: ledger.entries.filter((entry) => entry.state === 'fixed').length,
    blocking: ledger.entries.filter((entry) => ledgers.openDefect(entry)).length,
    unfixed: current.some((entry) => entry.state === 'routed-unfixed'),
  };
}

function observeChain(goal, environment, base) {
  try {
    const root = projectRoot(goal, environment);
    if (root === undefined) return undefined;
    const document = require('./edit-landing-receipt-v1.js').workflowState(root, goal.session);
    if (document.status === 'absent') return null;
    if (document.status !== 'ok') return undefined;
    const snapshot = document.chain;
    if (!snapshot.active) return null;
    const claimed = TICKET_WITHOUT_REVIEW.test(document.value.reviewTicket) ? 0 : document.value.reviewRound;
    const { ledgered, rounds } = reviewSettings(environment, base);
    let ledger;
    return {
      complete: snapshot.implComplete,
      done: snapshot.chainDone,
      reviewed: snapshot.codeReviewDone,
      limited: snapshot.autopilot ? snapshot.autopilot.outcome === 'max-rounds' : claimed > rounds,
      ledgered,
      claimed,
      packet() {
        const packets = require('./review-packet-v1.js');
        return safely(() => fs.lstatSync(packets.packetFile(packets.storeDirectory(root, goal.session), claimed)).isFile(), false);
      },
      counts(round, closed) {
        if (ledger === undefined) ledger = safely(() => readLedger(root, goal.session), null);
        return ledger !== null && (closed || ledger.rounds.includes(round)) ? ledger : null;
      },
    };
  } catch (_error) {
    return undefined;
  }
}

function safely(action, fallback) {
  try {
    return action();
  } catch (_error) {
    return fallback;
  }
}

function chainFacts(state, chain, add) {
  if (chain === undefined) return;
  const before = state.chain || { segment: '', fixing: false, round: 0, open: false };
  const next = { ...before };
  const start = (phase) => add('segment_started', { phase });
  const end = (phase, outcome) => add('segment_ended', { phase, outcome });
  const endFix = (outcome) => {
    if (next.fixing) end('fix', outcome);
    next.fixing = false;
  };
  const giveUpRound = () => {
    if (!next.open) return;
    const [open, fixed, blocking] = next.numbers.split(' ').map(Number);
    add('review_round_ended', { round: next.round, findings: { open, fixed, blocking } });
    next.open = false;
  };
  const abandon = () => {
    giveUpRound();
    endFix('interrupted');
    if (['implement', 'review'].includes(next.segment)) end(next.segment, 'interrupted');
  };
  if (chain === null) {
    abandon();
    delete state.chain;
    return;
  }
  if (!chain.complete && !chain.done) {
    if (next.segment === 'implement') return;
    abandon();
    start('implement');
    state.chain = { segment: 'implement', fixing: false, round: 0, open: false };
    return;
  }
  if (chain.done) {
    if (next.segment !== 'implement' && next.segment !== 'review') {
      state.chain = { segment: 'done', fixing: false, round: chain.claimed, open: false };
      return;
    }
    if (next.segment === 'implement') end('implement', 'completed');
    endFix('completed');
    const counts = chain.ledgered && chain.claimed > 0 ? chain.counts(chain.claimed, true) : null;
    if (counts) {
      add('review_round_ended', {
        round: chain.claimed,
        findings: counts,
        chainClosed: !chain.limited,
        limitReached: chain.limited,
      });
    } else if (chain.claimed < next.round) {
      giveUpRound();
    }
    if (chain.claimed > 0) end('review', chain.limited ? 'failed' : 'completed');
    else if (next.segment === 'review') end('review', 'interrupted');
    state.chain = { segment: 'done', fixing: false, round: chain.claimed, open: false };
    return;
  }
  if (next.segment === 'implement') end('implement', 'completed');
  if (next.segment !== 'review') {
    start('review');
    Object.assign(next, { segment: 'review', fixing: false, round: 0, open: false });
  }
  if (chain.ledgered) reviewRounds(next, chain, { add, start, endFix, giveUpRound });
  if (chain.reviewed) endFix('completed');
  state.chain = next;
}

function roundNumbers({ open, fixed, blocking }, limited) {
  return [open, fixed, blocking, limited ? 1 : 0].join(' ');
}

function reviewRounds(next, chain, { add, start, endFix, giveUpRound }) {
  if (chain.claimed < next.round - (next.open ? 1 : 0)) {
    giveUpRound();
    Object.assign(next, { round: 0, numbers: undefined });
  }
  const due = next.open ? next.round : chain.claimed;
  const counts = due > 0 && chain.claimed >= due ? chain.counts(due, chain.reviewed) : null;
  if (counts) {
    const numbers = roundNumbers(counts, chain.limited);
    if (next.open || due > next.round || numbers !== next.numbers) {
      add('review_round_ended', { round: due, findings: counts, limitReached: chain.limited });
    }
    Object.assign(next, { round: due, open: false, numbers });
    if (counts.unfixed && !chain.reviewed && !next.fixing) {
      start('fix');
      next.fixing = true;
    }
  }
  const upcoming = chain.claimed + 1;
  if (chain.reviewed || (next.open && next.round === upcoming) || !chain.packet()) return;
  const known = chain.counts(upcoming, true);
  if (!known) return;
  endFix('completed');
  add('review_round_started', { round: upcoming });
  Object.assign(next, { round: upcoming, open: true, numbers: roundNumbers(known, false) });
}

function closeWait(state, add) {
  if (!state.wait) return;
  add('wait_resolved', { subject: state.wait.subject, outcome: 'cancelled' });
  delete state.wait;
}

function openTurn(state, add) {
  add('turn_started');
  state.turn = 'open';
}

function closeTurn(state, add) {
  add('turn_ended');
  state.turn = 'closed';
}

function requestWait(state, add, subject, digest, now) {
  closeWait(state, add);
  add('wait_requested', { subject });
  state.wait = { subject, digest, at: now };
}

const HANDLERS = Object.freeze({
  SessionStart({ state, add, announce }) {
    announce(true);
    closeWait(state, add);
    if (state.turn === 'open') closeTurn(state, add);
  },
  UserPromptSubmit({ state, add, announce }) {
    announce(false);
    closeWait(state, add);
    openTurn(state, add);
  },
  PreToolUse({ state, add, announce, payload, denied, now, chain, facts }) {
    announce(false);
    if (state.wait && now - state.wait.at >= LIMITS.siblingMs) closeWait(state, add);
    if (state.turn !== 'open') openTurn(state, add);
    const subject = WAIT_TOOLS[payload.tool_name];
    if (subject && !denied) requestWait(state, add, subject, digestOf(String(payload.tool_use_id || payload.tool_name)), now);
    chainFacts(state, chain(), add);
    if (facts.length === 0 && now - state.at >= LIMITS.signalMs) {
      const activity = EDIT_TOOLS.has(payload.tool_name) ? 'editing' : DELEGATE_TOOLS.has(payload.tool_name) ? 'delegating' : undefined;
      add('signal', { activity });
    }
  },
  PostToolUse({ known, state, add, announce, payload, chain }) {
    announce(false);
    if (!known) openTurn(state, add);
    const subject = WAIT_TOOLS[payload.tool_name];
    if (subject) {
      const outcome = subject === 'plan_approval' ? 'approved' : answered(payload.tool_response) ? 'answered' : 'cancelled';
      add('wait_resolved', { subject, outcome });
      if (state.wait && state.wait.subject === subject) delete state.wait;
    } else if (state.wait && state.wait.subject === 'permission' && state.wait.digest === callDigest(payload)) {
      add('wait_resolved', { subject: 'permission', outcome: 'granted' });
      delete state.wait;
    }
    const progress = toolProgress(state, payload);
    if (progress) add('step_progress', progress);
    chainFacts(state, chain(), add);
  },
  PermissionRequest({ state, add, announce, payload, now }) {
    if (typeof payload.tool_name !== 'string' || WAIT_TOOLS[payload.tool_name]) return;
    announce(false);
    if (state.turn !== 'open') openTurn(state, add);
    requestWait(state, add, 'permission', callDigest(payload), now);
  },
  Stop({ state, add, announce, payload, chain }) {
    announce(false);
    closeWait(state, add);
    chainFacts(state, chain(), add);
    if (backgroundAgents(payload)) {
      if (state.turn !== 'open') openTurn(state, add);
      add('signal', { activity: 'delegating' });
    } else {
      closeTurn(state, add);
    }
  },
  StopFailure({ state, add, announce }) {
    announce(false);
    closeWait(state, add);
    closeTurn(state, add);
  },
  Interrupt({ state, add, announce }) {
    announce(false);
    closeWait(state, add);
    closeTurn(state, add);
  },
  SessionEnd({ state, add, payload }) {
    add('session_ended', { reason: payload.reason === 'other' ? 'unknown' : 'ended' });
    delete state.wait;
    state.turn = 'closed';
  },
});

function subagentPlan(record, goal, now) {
  if (record === null || record.work !== goal.work || now - record.at < LIMITS.signalMs) return null;
  return {
    batches: [{ facts: [{ kind: 'signal', payload: { activity: 'delegating' } }] }],
    record: { ...record, at: now },
  };
}

function leaveEarlierWork(record) {
  const facts = [];
  const add = (kind, payload) => facts.push({ kind, payload });
  const state = { ...record };
  closeWait(state, add);
  chainFacts(state, null, add);
  if (state.turn === 'open') closeTurn(state, add);
  return facts.length === 0 ? [] : [{ work: record.work, facts }];
}

function planReport(record, observation, goal, now) {
  if (observation.subagent) return TOOL_EVENTS.has(observation.event) ? subagentPlan(record, goal, now) : null;
  const known = record !== null && record.work === goal.work;
  const state = { ...(known ? record : { work: goal.work, at: 0, pid: record ? record.pid : 0, turn: 'closed' }), account: goal.account };
  const facts = [];
  const add = (kind, payload) => facts.push({ kind, payload });
  const announce = (always) => {
    if (always || !known) add('session_started', sessionDescription(goal));
  };
  HANDLERS[observation.event]({ ...observation, known, state, facts, add, announce, now });
  if (facts.length === 0) return null;
  state.at = now;
  const earlier = record !== null && !known && record.account === goal.account ? leaveEarlierWork(record) : [];
  return { batches: [...earlier, { facts }], record: state };
}

function weak(plan) {
  return plan.batches.every(({ facts }) => facts.every(({ kind }) => kind === 'signal'));
}

function jobFor(batches, goal, previous, now) {
  const { root, session, work, account } = goal;
  const recent = previous !== null && previous.pid > 0 && now - previous.at < LIMITS.runnerLifeMs;
  return {
    after: recent ? previous.pid : 0,
    root,
    session,
    account,
    batches: batches
      .map((batch) => ({ work: batch.work || work, lines: batchLines(batch.facts) }))
      .filter(({ lines }) => lines.length > 0),
  };
}

function observationOf(payload, event, options) {
  if (!isObject(payload) || !EVENTS.has(event)) return null;
  const named = (field) => Object.prototype.hasOwnProperty.call(payload, field) && Boolean(payload[field]);
  const subagent = named('agent_id');
  if (!subagent && named('agent_type')) return null;
  if (event === 'SessionStart' && payload.source === 'compact') return null;
  if (event === 'UserPromptSubmit' && shellInput(payload.prompt)) return null;
  return { event, payload, subagent, denied: options.denied === true };
}

function deliver(payload, options) {
  const environment = options.environment || process.env;
  const observation = observationOf(payload, options.event || (isObject(payload) ? payload.hook_event_name : ''), options);
  if (observation === null || environment.ZENSU_SESSION_TOKEN) return false;
  const goal = activeGoal(payload.session_id, [payload.cwd, environment.CLAUDE_PROJECT_DIR]);
  if (goal === null) return false;
  const base = options.cwd || goal.root;
  if (!switchedOn(environment, base)) return false;
  const file = recordFile(goal);
  let chain;
  let looked = false;
  observation.chain = () => {
    if (!looked) chain = observeChain(goal, environment, base);
    looked = true;
    return chain;
  };
  const arrived = Date.now();
  const first = planReport(readRecord(file, arrived), observation, goal, arrived);
  if (first === null) return false;
  ensureRecordDirectory(goal);
  if (observation.event === 'SessionStart') sweepRecords(goal, arrived);
  return underLock(file, weak(first), () => {
    looked = false;
    const now = Date.now();
    const record = readRecord(file, now);
    const plan = planReport(record, observation, goal, now);
    if (plan === null) return false;
    const job = jobFor(plan.batches, goal, record, now);
    if (job.batches.length === 0) return false;
    const asks = observation.event === 'Stop' && now - natural(plan.record.request && plan.record.request.asked) >= LIMITS.forgeAskMs;
    if (asks) plan.record.request = { ...plan.record.request, asked: now };
    if (!commit(file, plan.record, () => launch('run', job, environment))) return false;
    if (asks) launch('link', { root: goal.root, session: goal.session, base }, environment);
    return true;
  });
}

function report(payload, options = {}) {
  return safely(() => deliver(payload, options), false);
}

function ended(pid) {
  try {
    process.kill(pid, 0);
  } catch (_error) {
    return true;
  }
  if (process.platform === 'win32') return false;
  const listed = process.platform === 'linux' ? safely(() => fs.readFileSync(`/proc/${pid}/stat`, 'latin1'), '') : '';
  if (listed !== '') return /^[ZX]/.test(listed.slice(listed.lastIndexOf(')') + 2));
  const state = childProcess.spawnSync('ps', ['-o', 'stat=', '-p', String(pid)], { encoding: 'utf8', env: childEnvironment(process.env), timeout: 2000 });
  return typeof state.stdout === 'string' && /^\s*Z/.test(state.stdout);
}

function waitForExit(pid, limitMs) {
  const deadline = Date.now() + limitMs;
  let step = 50;
  while (pid > 1 && pid !== process.pid && !ended(pid)) {
    const left = deadline - Date.now();
    if (left <= 0) return false;
    pause(Math.min(step, left));
    step = Math.min(step * 2, 1000);
  }
  return true;
}

function cliBinary(environment) {
  const binary = require('./zensu-cli-version-v1.js').findBinary({ PATH: environment.PATH || environment.Path || '' });
  return /\.(?:cmd|bat)$/i.test(binary) ? '' : binary;
}

function addressee(job, work) {
  const goal = safely(() => activeGoal(job.session, [job.root]), null);
  if (goal === null) return null;
  if (goal.work === work) return [];
  return goal.account === job.account ? [work] : null;
}

function runBatches(job, environment) {
  const env = childEnvironment(environment);
  const binary = cliBinary(env);
  if (binary === '') return;
  for (const { work, lines } of job.batches) {
    const named = addressee(job, work);
    if (named === null) continue;
    childProcess.spawnSync(binary, ['ai-work', 'report', ...named, '--session', job.session, '--batch'], {
      cwd: job.root,
      env,
      input: `${lines.join('\n')}\n`,
      killSignal: 'SIGKILL',
      stdio: ['pipe', 'ignore', 'ignore'],
      timeout: LIMITS.cliMs,
      windowsHide: true,
    });
  }
}

function runJob(job, environment) {
  waitForExit(natural(job.after), LIMITS.predecessorMs);
  runBatches(job, environment);
}

function headOf(goal, environment) {
  const result = childProcess.spawnSync('git', ['rev-parse', '--verify', '--quiet', 'HEAD'], {
    cwd: goal.root,
    encoding: 'utf8',
    env: childEnvironment(environment),
    timeout: LIMITS.forgeMs,
    windowsHide: true,
  });
  const head = typeof result.stdout === 'string' ? result.stdout.trim() : '';
  return result.status === 0 && SHA.test(head) ? head : '';
}

function describedRequest(output, provider) {
  const value = JSON.parse(output);
  const located = provider === 'github'
    ? /^\/(.+?)\/pull\/\d+\/?$/.exec(new URL(value.url).pathname)
    : /^\/(.+?)\/(?:-\/)?merge_requests\/\d+\/?$/.exec(new URL(value.url).pathname);
  if (!located) return null;
  return { provider, number: Number(value.id), state: String(value.state).toLowerCase(), repository: decodeURIComponent(located[1]), url: value.url };
}

function locateRequests(goal, known, environment) {
  const shell = require('./hook-environment-v1.js').bashForDelegates(environment);
  if (shell === null) return [];
  const script = path.join(__dirname, 'zensu-vcs.sh').split(path.sep).join('/');
  const driver = (...args) => childProcess.spawnSync(shell, [script, ...args], {
    cwd: goal.root,
    encoding: 'utf8',
    env: { ...childEnvironment(environment), ZENSU_VCS_NO_PROBE: '1' },
    killSignal: 'SIGKILL',
    maxBuffer: 1024 * 1024,
    stdio: ['ignore', 'pipe', 'ignore'],
    timeout: LIMITS.forgeMs,
    windowsHide: true,
  });
  const detected = known.provider ? '' : /^provider=(github|gitlab)$/m.exec(String(driver('--detect').stdout || ''));
  const provider = known.provider || (detected ? detected[1] : '');
  if (provider === '') return [];
  const locate = (...number) => {
    const answer = driver('--locate-pr', '--provider', provider, ...number);
    return answer.status === 0 ? safely(() => describedRequest(answer.stdout, provider), null) : null;
  };
  const found = locate();
  if (known.state !== 'open' || (found !== null && found.number === known.number)) return [found].filter(Boolean);
  const last = locate(String(known.number));
  if (found === null || found.state !== 'open') return [last].filter(Boolean);
  return last !== null && last.state !== 'open' ? [last, found] : [found];
}

function followRequests(last, located, head, now) {
  const facts = [];
  let request = last;
  for (const found of located) {
    const linked = admit('change_request_linked', found);
    const same = request.number === found.number;
    if (linked === null || (found.state !== 'open' && !(same && request.state === 'open'))) continue;
    if (!same || request.state !== found.state) facts.push(linked);
    request = { asked: request.asked, provider: found.provider, number: found.number, state: found.state, head, seen: now };
  }
  return { facts, request };
}

function linkRequest(job, environment) {
  const goal = activeGoal(job.session, [job.root]);
  if (goal === null || !switchedOn(environment, job.base)) return;
  const file = recordFile(goal);
  const before = readRecord(file, Date.now());
  const head = headOf(goal, environment);
  if (before === null || before.work !== goal.work || head === '') return;
  const known = before.request || {};
  if (known.state === 'open' && known.head === head && Date.now() - known.seen < LIMITS.knownRequestMs) return;
  const located = locateRequests(goal, known, environment);
  let next = null;
  underLock(file, false, () => {
    const now = Date.now();
    const record = readRecord(file, now);
    if (record === null || record.work !== goal.work) return;
    const { facts, request } = followRequests(record.request || { asked: now }, located, head, now);
    if (facts.length === 0) {
      if (request.seen === now) commit(file, { ...record, request });
      return;
    }
    if (commit(file, { ...record, request, at: now }, () => process.pid)) next = jobFor([{ facts }], goal, record, now);
  });
  if (next !== null) runJob(next, environment);
}

function readInput(untilLine) {
  const buffer = Buffer.alloc(65536);
  const chunks = [];
  const deadline = Date.now() + LIMITS.predecessorMs;
  let size = 0;
  for (;;) {
    let bytes = 0;
    try {
      bytes = fs.readSync(0, buffer, 0, buffer.length, null);
    } catch (error) {
      if (error.code === 'EOF') break;
      if (error.code !== 'EAGAIN' || Date.now() >= deadline) throw error;
      pause(10);
      continue;
    }
    if (bytes === 0) break;
    size += bytes;
    if (size > LIMITS.inputBytes) throw new Error('oversized input');
    chunks.push(Buffer.from(buffer.subarray(0, bytes)));
    if (untilLine && chunks[chunks.length - 1].includes(10)) break;
  }
  return JSON.parse(Buffer.concat(chunks).toString('utf8'));
}

function main(argv) {
  if (argv[0] === 'hook') report(readInput(false));
  if (argv[0] === 'run') runJob(readInput(true), process.env);
  if (argv[0] === 'link') linkRequest(readInput(true), process.env);
}

module.exports = {
  EVENTS,
  FACTS,
  LIMITS,
  VOCABULARY,
  admit,
  chainFacts,
  isLabel,
  planReport,
  report,
  reviewSettings,
  waitForExit,
};

if (require.main === module) safely(() => main(process.argv.slice(2)));
