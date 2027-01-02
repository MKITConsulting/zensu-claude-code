import fs from 'node:fs';
import { RECORD_CONTROL } from './linked-sessions-v1.mjs';

const KNOWN_CATEGORIES = Object.freeze(['completed', 'blocked', 'review_ready']);
export const STATUS_CATEGORIES = Object.freeze([...KNOWN_CATEGORIES, 'other']);
export const STATUS_ORIGINS = Object.freeze(['postTurnSummary', 'turnWrapUp', 'lastTurnReport']);
export const STEP_STATES = Object.freeze(['pending', 'in_progress', 'completed']);
export const SCAN_LIMIT_BYTES = 1024 * 1024 * 1024;
export const SCAN_CHUNK_BYTES = 4 * 1024 * 1024;
export const LINE_LIMIT_BYTES = 64 * 1024 * 1024;
export const STEP_LIMIT = 1000;

export const LIST_TOOLS = Object.freeze({
  plan: 'mcp__ccd_turn__update_plan',
  wrapUp: 'mcp__ccd_turn__wrap_up',
  todo: 'TodoWrite',
  create: 'TaskCreate',
  update: 'TaskUpdate',
});

export const LIST_NAMES = Object.freeze(['update_plan', LIST_TOOLS.todo, LIST_TOOLS.create]);

export const READ_REASONS = Object.freeze({
  'read-failed': 'the transcript could not be read',
  'too-large': 'the transcript is larger than this command reads',
  'malformed-list': 'its newest task list has a form this version does not know',
  'incomplete-list': 'its transcript holds changes to a task list but not the list itself',
  'too-many-steps': 'its task list has more steps than this command reads',
  'not-recognised': 'no instruction could be recognised in its transcript',
  'malformed-prompt': 'a record that may hold a newer instruction could not be read',
  'malformed-summary': 'its Claude Desktop record holds a status in a form this version does not know',
});

const NEWLINE = 0x0a;
const LEFT_OUT = '[left out to save space]';
const LONE_SURROGATE = /\p{Cs}/gu;
const PARENT_BRIEF = 'Background (from the session that started this one)';
const SCHEDULED_OPENING = /^<scheduled-task(?=[\s>])(?:"[^"]*"|[^">])*>/;
const SCHEDULED_CLOSING = '</scheduled-task>';
const SCHEDULED_PREAMBLE = 'This is an automated run of a scheduled task.';
export const INSTRUCTION_AUTHORS = Object.freeze(['user', 'other-session', 'schedule', 'unknown']);
const APP_TEXT = /^(?:<(?!command-)[a-z]+(?:-[a-z]+)+[\s>]|Another Claude session sent a message)/;
const QUEUE_TAKES = ['dequeue', 'remove', 'popOne', 'popAll'];
const BARE_COMMAND = /^\/[A-Za-z0-9][A-Za-z0-9_-]*$/;
const MESSAGE_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const needle = (text) => Buffer.from(text);
const LIST_NEEDLES = Object.values(LIST_TOOLS).map((name) => needle(`"name":"${name}"`));
const TASK_RESULT_NEEDLE = needle('"task":{"id":');
const ERROR_NEEDLE = needle('"is_error":true');
const PROMPT_NEEDLES = [
  needle('"kind":"human"'),
  needle('"role":"user","content":"'),
  needle('"role":"user","content":[{"type":"text"'),
];
const QUEUE_NEEDLE = needle('"type":"queue-operation"');
const MESSAGE_RECORDS = ['assistant', 'user'];
const NEEDLES = [...LIST_NEEDLES, TASK_RESULT_NEEDLE, ERROR_NEEDLE, ...PROMPT_NEEDLES, QUEUE_NEEDLE];
const TURN_NEEDLES = [needle('"type":"assistant"')];

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const present = (value) => value !== undefined && value !== null;

export function rawText(value) {
  return typeof value === 'string' ? value.replace(RECORD_CONTROL, '').replace(LONE_SURROGATE, '\ufffd') : '';
}

export function dataText(value) {
  return rawText(value).trim();
}

export function dataLine(value) {
  return dataText(value).replace(/\s+/g, ' ').trim();
}

function lineStarts(block, needles) {
  const starts = new Set();
  for (const wanted of needles) {
    let at = block.indexOf(wanted);
    while (at !== -1) {
      starts.add(block.lastIndexOf(NEWLINE, at) + 1);
      const next = block.indexOf(NEWLINE, at);
      if (next === -1) break;
      at = block.indexOf(wanted, next);
    }
  }
  return [...starts].sort((a, b) => b - a);
}

export function linesFromEnd(file, needles, visit, { limit = SCAN_LIMIT_BYTES, chunk = SCAN_CHUNK_BYTES, line = LINE_LIMIT_BYTES } = {}) {
  const fd = fs.openSync(file, 'r');
  try {
    const size = fs.fstatSync(fd).size;
    let end = size;
    let rest = [];
    let held = 0;
    while (end > 0) {
      if (size - end >= limit || held > line) return 'limit';
      const want = Math.min(chunk, end);
      const bytes = Buffer.allocUnsafe(want);
      let got = 0;
      while (got < want) {
        const read = fs.readSync(fd, bytes, got, want - got, end - want + got);
        if (read === 0) throw new Error('the file became shorter while it was read');
        got += read;
      }
      end -= want;
      const cut = end === 0 ? 0 : bytes.indexOf(NEWLINE) + 1;
      if (end > 0 && cut === 0) {
        rest.unshift(bytes);
        held += want;
        continue;
      }
      const block = rest.length ? Buffer.concat([bytes.subarray(cut), ...rest]) : bytes.subarray(cut);
      rest = cut === 0 ? [] : [bytes.subarray(0, cut)];
      held = cut;
      for (const start of lineStarts(block, needles)) {
        const stop = block.indexOf(NEWLINE, start);
        const open = stop === -1;
        if (visit(block.subarray(start, open ? block.length : stop), open) === true) return 'stopped';
      }
    }
    return 'complete';
  } finally {
    fs.closeSync(fd);
  }
}

const promptText = (content) => (typeof content === 'string'
  ? content
  : Array.isArray(content) ? content.filter((part) => isObject(part) && part.type === 'text' && typeof part.text === 'string').map((part) => part.text).join('\n') : '');

function parsed(value) {
  if (typeof value !== 'string') return value;
  try { return JSON.parse(value); } catch { return undefined; }
}

function stepState(value) {
  return STEP_STATES.includes(value) ? value : 'pending';
}

function planSteps(items) {
  if (items.length > STEP_LIMIT) return 'too-many-steps';
  if (!items.every((item) => isObject(item) && dataLine(item.content))) return 'malformed-list';
  return items.map((item) => ({ text: dataLine(item.content), state: stepState(item.status) }));
}

function applyPlanCall(steps, call) {
  const known = (number) => Number.isInteger(number) && number >= 1 && number <= steps.length;
  if (call.wrapUp) {
    for (const step of steps) if (step.state === 'in_progress') step.state = 'completed';
    return;
  }
  const done = [parsed(call.done)].flat().filter(present);
  const start = parsed(call.start);
  if (![...done, start].filter(present).every(known)) return;
  for (const number of done) steps[number - 1].state = 'completed';
  if (known(start)) steps[start - 1].state = 'in_progress';
  if (call.advance === true || call.advance === 'true') {
    const at = steps.findIndex((step) => step.state === 'in_progress');
    if (at !== -1) steps[at].state = 'completed';
    const after = steps.findIndex((step, index) => index > at && step.state === 'pending');
    const following = after !== -1 ? after : steps.findIndex((step) => step.state === 'pending');
    if (following !== -1) steps[following].state = 'in_progress';
  }
}

function taskSteps(calls, created) {
  const tasks = new Map();
  const listed = new Set();
  let strange = false;
  for (const { name, id, input } of calls) {
    if (name === LIST_TOOLS.create) {
      const task = created.get(id);
      if (!task) continue;
      if (!present(task.id)) return 'malformed-list';
      const number = String(task.id);
      listed.add(number);
      tasks.set(number, { id: number, text: dataLine(task.subject) || dataLine(input.subject) || '(untitled)', detail: dataText(input.description), state: 'pending' });
      if (tasks.size > STEP_LIMIT) return 'too-many-steps';
      continue;
    }
    const task = tasks.get(String(input.taskId));
    if (!task) {
      strange = true;
      continue;
    }
    if (input.status === 'deleted') tasks.delete(task.id);
    else if (typeof input.status === 'string') task.state = stepState(input.status);
    if (dataLine(input.subject)) task.text = dataLine(input.subject);
    if (dataText(input.description)) task.detail = dataText(input.description);
  }
  if (strange && listed.size === 0) return 'incomplete-list';
  return [...tasks.values()].sort((a, b) => Number(a.id) - Number(b.id));
}

function readListCall(seen, part) {
  const input = isObject(part.input) ? part.input : {};
  const unparsed = present(input.__unparsedToolInput);
  if (part.name === LIST_TOOLS.wrapUp) {
    if (!unparsed && (seen.family === null || seen.family === 'plan')) seen.calls.push({ wrapUp: true });
    return;
  }
  const family = part.name === LIST_TOOLS.plan ? 'plan' : part.name === LIST_TOOLS.todo ? 'todo' : 'tasks';
  if (seen.family === null) {
    seen.family = family;
    if (family !== 'plan') seen.calls = [];
  }
  if (seen.family !== family) return;
  if (unparsed) {
    seen.base = 'malformed-list';
    seen.settled = true;
  } else if (family === 'tasks') {
    seen.calls.push({ name: part.name, id: part.id, input });
  } else if (family === 'todo' || present(input.items)) {
    const given = family === 'todo' ? input.todos : input.items;
    const items = typeof given === 'string' && given.includes(LEFT_OUT) ? null : parsed(given);
    seen.settled = true;
    seen.base = Array.isArray(items) ? planSteps(items) : 'malformed-list';
  } else {
    seen.calls.push(input);
  }
}

function readListRecord(seen, record) {
  const content = MESSAGE_RECORDS.includes(record.type) && isObject(record.message) ? record.message.content : null;
  if (!Array.isArray(content)) return;
  const task = isObject(record.toolUseResult) && isObject(record.toolUseResult.task) ? record.toolUseResult.task : null;
  for (const part of [...content].reverse()) {
    if (!isObject(part)) continue;
    if (part.type === 'tool_result') {
      if (part.is_error === true) seen.failed.add(part.tool_use_id);
      else if (task) seen.created.set(part.tool_use_id, task);
    } else if (part.type === 'tool_use' && !seen.settled && Object.values(LIST_TOOLS).includes(part.name) && !seen.failed.has(part.id) && !seen.read.has(part.id)) {
      if (part.id) seen.read.add(part.id);
      readListCall(seen, part);
    }
  }
}

function readQueueRecord(seen, record) {
  const text = typeof record.content === 'string' ? record.content.trim() : '';
  if (record.operation === 'enqueue') seen.queue.push({ text, at: isoTime(record.timestamp) });
  else if (QUEUE_TAKES.includes(record.operation)) seen.queue.push({ taken: text });
}

function waitingPrompt(seen, waiting, instructionText) {
  if (!Number.isInteger(waiting) || waiting <= 0) return null;
  const records = seen.queue.slice().reverse();
  let older = waiting + records.filter((entry) => 'taken' in entry).length - records.filter((entry) => 'at' in entry).length;
  const queue = [];
  for (const entry of records) {
    if ('at' in entry) queue.push(entry);
    else {
      const named = entry.taken ? queue.map((held) => held.text).lastIndexOf(entry.taken) : -1;
      if (named !== -1) queue.splice(named, 1);
      else if (older > 0) older -= 1;
      else queue.shift();
    }
  }
  let command = null;
  for (const entry of queue.slice(-waiting).reverse()) {
    const text = dataText(instructionText(entry.text));
    if (!text || APP_TEXT.test(text)) continue;
    const found = { text, at: entry.at, author: authorOf(text, 'user'), command: command ? command.text : null };
    if (!BARE_COMMAND.test(text)) return found;
    command = command || found;
  }
  return command;
}

const authorOf = (text, author) => (text.startsWith(PARENT_BRIEF) ? 'other-session' : author);
const isoTime = (value) => (typeof value === 'string' && Number.isFinite(Date.parse(value)) ? new Date(value).toISOString() : null);

function scheduledTask(raw) {
  const text = dataText(raw);
  const opening = SCHEDULED_OPENING.exec(text);
  if (!opening) return text;
  const closing = text.lastIndexOf(SCHEDULED_CLOSING);
  const task = text.slice(opening[0].length, closing === -1 ? text.length : closing).trim();
  const own = task.startsWith(SCHEDULED_PREAMBLE) && task.includes('\n') ? task.slice(task.indexOf('\n')).trim() : '';
  return own || task;
}

function readPromptRecord(seen, record, instructionText) {
  const queued = record.type === 'attachment' && isObject(record.attachment) && record.attachment.type === 'queued_command' ? record.attachment : null;
  if (!queued && (record.type !== 'user' || present(record.toolUseResult))) return;
  const origin = (queued && isObject(queued.origin) ? queued.origin : null) || (isObject(record.origin) ? record.origin : null);
  const typed = origin !== null && origin.kind === 'human';
  const scheduled = origin !== null && origin.kind === 'task-notification' && origin.subkind === 'scheduled-trigger';
  const raw = promptText(queued ? queued.prompt : isObject(record.message) ? record.message.content : null);
  const text = scheduled ? scheduledTask(raw) : dataText(instructionText(raw, typed));
  if (origin && !typed && !scheduled && !text.startsWith(PARENT_BRIEF)) {
    seen.others = true;
    return;
  }
  if (!text) return;
  const author = scheduled ? 'schedule' : authorOf(text, origin ? 'user' : 'unknown');
  if (!origin && (queued || record.isMeta === true || record.isCompactSummary === true || APP_TEXT.test(text))) return;
  const found = { text, at: isoTime(record.timestamp), author, command: seen.newestCommand, afterMark: !seen.marked, afterList: seen.family === null && seen.calls.length === 0 };
  const bare = BARE_COMMAND.test(text);
  if (bare && seen.newestCommand === null) seen.newestCommand = text;
  if (origin && !bare) seen.prompt = found;
  const slot = origin ? 'standIn' : bare ? 'command' : 'fallback';
  if (!seen[slot]) seen[slot] = found;
}

const unread = (reason) => ({ state: 'unreadable', reason });

function listFrom(seen, outcome) {
  const none = { tool: null, steps: [] };
  if (seen.brokenList) return { ...unread('malformed-list'), ...none };
  if (outcome === 'limit' && !seen.settled) return { ...unread('too-large'), ...none };
  if (seen.family === null) return { state: 'empty', reason: null, ...none };
  if (typeof seen.base === 'string') return { ...unread(seen.base), ...none };
  if (seen.family === 'plan' && !seen.settled) return { ...unread('incomplete-list'), ...none };
  const calls = seen.calls.slice().reverse();
  const tool = LIST_NAMES[['plan', 'todo', 'tasks'].indexOf(seen.family)];
  const steps = seen.family === 'tasks' ? taskSteps(calls, seen.created) : seen.base;
  if (typeof steps === 'string') return { ...unread(steps), ...none };
  if (seen.family === 'plan') for (const call of calls) applyPlanCall(steps, call);
  return { state: steps.length ? 'read' : 'empty', reason: null, tool, steps };
}

const NO_PROMPT = Object.freeze({ text: null, at: null, author: null, command: null, delivered: null, afterStatus: null, afterList: null });

function promptFrom(seen, outcome, file, waiting) {
  const none = NO_PROMPT;
  const last = { state: 'read', reason: null, ...waiting, delivered: false, afterStatus: true, afterList: true };
  const after = waiting && BARE_COMMAND.test(waiting.text) ? waiting.text : null;
  const found = ({ afterMark, afterList, ...prompt }) => ({
    state: 'read', reason: null, ...prompt, command: after || prompt.command, delivered: true, afterStatus: seen.mark === null ? null : afterMark, afterList: seen.family === null ? null : afterList,
  });
  if (seen.brokenPrompt) return { ...unread('malformed-prompt'), ...none };
  if (waiting && !after) return last;
  if (seen.prompt) return found(seen.prompt);
  if (outcome === 'limit') return { ...unread('too-large'), ...none };
  if (seen.fallback) return found(seen.fallback);
  if (after) return last;
  const other = seen.command || seen.standIn;
  if (other) return found(other);
  const unknown = !seen.others && linesFromEnd(file, TURN_NEEDLES, () => true) === 'stopped';
  return unknown ? { ...unread('not-recognised'), ...none } : { state: 'empty', reason: null, ...none };
}

export function readRemainingWork(file, { instructionText = (raw) => raw, summarizes = null, waiting = null, limit, chunk, line: longest } = {}) {
  const mark = typeof summarizes === 'string' && MESSAGE_ID.test(summarizes) ? summarizes : null;
  const needles = mark ? [...NEEDLES, needle(`"uuid":"${mark}"`)] : NEEDLES;
  const seen = {
    mark, marked: false, command: null, standIn: null, newestCommand: null,
    failed: new Set(), read: new Set(), created: new Map(), calls: [], base: [], family: null, settled: false, queue: [],
    brokenList: false, prompt: null, fallback: null, others: false, brokenPrompt: false,
  };
  try {
    const outcome = linesFromEnd(file, needles, (line, open) => {
      let record = null;
      try { record = JSON.parse(line.toString('utf8')); } catch { record = null; }
      if (!isObject(record)) {
        if (open) return false;
        const holds = (needles) => needles.some((wanted) => line.includes(wanted));
        if (!seen.settled && holds([...LIST_NEEDLES, TASK_RESULT_NEEDLE])) seen.brokenList = true;
        if (!seen.prompt && holds(PROMPT_NEEDLES)) seen.brokenPrompt = true;
        return false;
      }
      if (record.isSidechain === true) return false;
      if (record.type === 'queue-operation') {
        if (!seen.prompt) readQueueRecord(seen, record);
        return false;
      }
      if (mark && record.uuid === mark) seen.marked = true;
      if (!seen.settled) readListRecord(seen, record);
      if (!seen.prompt) readPromptRecord(seen, record, instructionText);
      return seen.settled && seen.prompt !== null;
    }, { limit, chunk, line: longest });
    return { tasks: listFrom(seen, outcome), instruction: promptFrom(seen, outcome, file, waitingPrompt(seen, waiting, instructionText)) };
  } catch {
    return {
      tasks: { ...unread('read-failed'), tool: null, steps: [] },
      instruction: { ...unread('read-failed'), ...NO_PROMPT },
    };
  }
}

export function turnSummaryOf(record) {
  const own = isObject(record) ? record : {};
  const post = isObject(own.postTurnSummary) ? own.postTurnSummary : {};
  const wrap = isObject(own.turnWrapUp) ? own.turnWrapUp : {};
  const malformed = [own.postTurnSummary, own.turnWrapUp].some((value) => present(value) && !isObject(value))
    || [post.status_category, post.status_detail, post.needs_action, wrap.description, wrap.needsUser, own.lastTurnReport].some((value) => present(value) && typeof value !== 'string');
  const first = (candidates) => {
    for (const [origin, value] of candidates) {
      const text = dataLine(value);
      if (text) return { text, origin };
    }
    return null;
  };
  const told = dataLine(post.status_category);
  const category = !told ? null : KNOWN_CATEGORIES.includes(told) ? told : 'other';
  const [byPost, byWrap, byReport] = STATUS_ORIGINS;
  const status = first([[byPost, post.status_detail], [byWrap, wrap.description], [byReport, own.lastTurnReport]]);
  const question = first([[byPost, post.needs_action], [byWrap, wrap.needsUser]]);
  const found = category !== null || status !== null || question !== null;
  return {
    state: malformed ? 'unreadable' : found ? 'read' : 'empty',
    reason: malformed ? 'malformed-summary' : null,
    category,
    status,
    question,
    summarizes: typeof post.summarizes_uuid === 'string' && MESSAGE_ID.test(post.summarizes_uuid) ? post.summarizes_uuid : null,
  };
}
