import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const mod = await import(new URL('../../plugins/session-hub/skills/session-trail/scripts/remaining-work-v1.mjs', import.meta.url));

const PLAN = 'mcp__ccd_turn__update_plan';
const WRAP_UP = 'mcp__ccd_turn__wrap_up';
const MARK = '0f6d2c1e-1111-4222-8333-944445555666';
const folder = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'zensu-remaining-work-')));
process.on('exit', () => fs.rmSync(folder, { recursive: true, force: true }));

let files = 0;
let calls = 0;
const write = (records, end = '\n') => {
  files += 1;
  const file = path.join(folder, `${files}.jsonl`);
  fs.writeFileSync(file, records.map((record) => (typeof record === 'string' ? record : JSON.stringify(record))).join('\n') + end);
  return file;
};
const call = (name, input, extra = {}) => {
  calls += 1;
  return { type: 'assistant', message: { role: 'assistant', content: [{ type: 'tool_use', id: `tu${calls}`, name, input }] }, ...extra };
};
const answer = (called, extra = {}) => ({
  type: 'user',
  message: { role: 'user', content: [{ tool_use_id: called.message.content[0].id, type: 'tool_result', content: 'ok', ...extra.result }] },
  toolUseResult: extra.data || 'ok',
});
const created = (id, subject, description = '') => {
  const made = call('TaskCreate', { subject, description });
  return [made, answer(made, { data: { task: { id, subject } } })];
};
const typed = (content, extra = {}) => ({ type: 'user', message: { role: 'user', content }, origin: { kind: 'human' }, timestamp: '2026-12-20T10:00:00.000Z', ...extra });
const bare = (content, extra = {}) => ({ type: 'user', message: { role: 'user', content }, timestamp: '2026-12-20T09:00:00.000Z', ...extra });
const queue = (operation, content, extra = {}) => ({ type: 'queue-operation', operation, timestamp: '2026-12-20T12:00:00.000Z', sessionId: MARK, ...(content === undefined ? {} : { content }), ...extra });
const stored = (record, change = (part) => part) => ({ type: 'api-request-blob', sessionId: MARK, hash: 'f0', message: { ...record.message, content: Array.isArray(record.message.content) ? record.message.content.map(change) : record.message.content } });
const said = (text = 'done', extra = {}) => ({ type: 'assistant', message: { role: 'assistant', content: [{ type: 'text', text }] }, ...extra });
const items = (...pairs) => pairs.map(([content, status = 'pending']) => ({ content, status }));
const read = (records, options) => mod.readRemainingWork(write(records), options);
const steps = (result) => result.tasks.steps.map((step) => `${step.text}=${step.state}`).join(' ');
const slash = (name, args = '') => `<command-message>x</command-message>\n<command-name>${name}</command-name>\n<command-args>${args}</command-args>`;
const instructionText = (raw) => {
  const [, name] = /<command-name>([^<]*)</.exec(raw) || [];
  return name ? `${name} ${(/<command-args>([^<]*)</.exec(raw) || [])[1] || ''}`.trim() : raw;
};

test('the scan hands over every line that holds a needle, newest first and whole, across chunk borders and lines longer than a chunk', () => {
  const lines = ['{"n":1,"k":"x"}', `{"n":2,"k":"x","pad":"${'p'.repeat(90)}"}`, '{"n":3}', '{"n":4,"k":"x"}', '{"n":5,"k":"x"}'];
  const file = write(lines, '');
  for (const chunk of [1, 7, 16, 64, 4096]) {
    const seen = [];
    const outcome = mod.linesFromEnd(file, [Buffer.from('"k":"x"')], (line, open) => { seen.push([JSON.parse(line.toString('utf8')).n, open]); }, { chunk });
    assert.equal(outcome, 'complete', `chunk ${chunk}`);
    assert.deepEqual(seen, [[5, true], [4, false], [2, false], [1, false]], `chunk ${chunk}`);
  }
  assert.equal(mod.linesFromEnd(file, [Buffer.from('"k":"x"')], () => true, { chunk: 16 }), 'stopped');
  assert.equal(mod.linesFromEnd(file, [Buffer.from('"n":1,')], () => true, { chunk: 16, limit: 32 }), 'limit');
});

test('a line longer than the bound ends the scan as too large instead of filling the memory, and one below it is read whole', () => {
  const long = write([typed('far'), said('x'.repeat(4000)), typed('near')]);
  const told = (options) => { const { instruction } = mod.readRemainingWork(long, options); return [instruction.state, instruction.reason, instruction.text]; };
  assert.deepEqual(told({ chunk: 64, line: 8000 }), ['read', null, 'near']);
  const deep = write([typed('far'), said('x'.repeat(4000)), said('end')]);
  const found = (options) => { const { instruction, tasks } = mod.readRemainingWork(deep, options); return [instruction.state, instruction.reason, tasks.state, tasks.reason]; };
  assert.deepEqual(found({ chunk: 64, line: 8000 }), ['read', null, 'empty', null]);
  assert.deepEqual(found({ chunk: 64, line: 1000 }), ['unreadable', 'too-large', 'unreadable', 'too-large']);
  assert.ok(mod.LINE_LIMIT_BYTES >= 32 * 1024 * 1024 && mod.LINE_LIMIT_BYTES <= 128 * 1024 * 1024);
});

test('an update_plan list is the newest whole list with every later change applied in order, and wrap_up completes the running step only', () => {
  const base = call(PLAN, { items: items(['read', 'in_progress'], ['build'], ['test'], ['ship']), scope: 'first_task' });
  assert.equal(steps(read([base])), 'read=in_progress build=pending test=pending ship=pending');
  assert.equal(steps(read([base, call(PLAN, { advance: true })])), 'read=completed build=in_progress test=pending ship=pending');
  assert.equal(steps(read([base, call(PLAN, { done: [1, 3], start: 4 })])), 'read=completed build=pending test=completed ship=in_progress');
  const wrapped = [base, call(PLAN, { advance: true }), call(WRAP_UP, { recap: 'x' })];
  assert.equal(steps(read(wrapped)), 'read=completed build=completed test=pending ship=pending');
  assert.equal(steps(read([...wrapped, call(PLAN, { advance: true })])), 'read=completed build=completed test=in_progress ship=pending');
  const replaced = read([base, call(PLAN, { advance: true }), call(PLAN, { items: items(['again', 'completed'], ['rest']) })]);
  assert.equal(steps(replaced), 'again=completed rest=pending');
  assert.deepEqual([replaced.tasks.state, replaced.tasks.reason, replaced.tasks.tool], ['read', null, 'update_plan']);
});

test('a call counts once, however often Claude Code stores its message, and an old call it stores again in a shortened form is no newer list', () => {
  const base = call(PLAN, { items: items(['read', 'in_progress'], ['build'], ['test']) });
  const onward = call(PLAN, { advance: true });
  const once = 'read=completed build=in_progress test=pending';
  assert.equal(steps(read([base, stored(base), onward, stored(onward)])), once);
  assert.equal(steps(read([base, onward, stored(base), stored(onward), stored(onward)])), once);
  assert.equal(steps(read([base, onward, onward])), once);
  const nameless = stored(onward, ({ type, name, input }) => ({ type, name, input }));
  assert.equal(steps(read([base, { ...nameless, type: 'assistant' }, { ...nameless, type: 'assistant' }])), 'read=completed build=completed test=in_progress');
  const shortened = stored(base, (part) => ({ ...part, input: { items: '[{"content":"read" [left out to save space] ' } }));
  assert.deepEqual([read([base, onward, shortened]).tasks.state, steps(read([base, onward, shortened]))], ['read', once]);
  const wrapped = call(WRAP_UP, { recap: 'x' });
  assert.equal(steps(read([base, onward, wrapped, stored(wrapped), call(PLAN, { advance: true }), stored(wrapped)])), 'read=completed build=completed test=in_progress');
  const [made, answered] = created('1', 'Build it');
  const finished = call('TaskUpdate', { taskId: '1', status: 'completed' });
  assert.equal(steps(read([made, answered, finished, stored(made), stored(answered)])), 'Build it=completed');
  const { tasks, instruction } = read([typed('Ship it'), stored(typed('An older text')), stored(base)]);
  assert.deepEqual([tasks.state, instruction.text], ['empty', 'Ship it']);
});

test('a list call whose values arrive as JSON text reads like one that carries them as values', () => {
  const base = call(PLAN, { items: JSON.stringify(items(['one'], ['two'], ['three'])) });
  assert.equal(steps(read([base, call(PLAN, { done: '[1]', start: '2' })])), 'one=completed two=in_progress three=pending');
  assert.equal(steps(read([base, call(PLAN, { advance: 'true' })])), 'one=in_progress two=pending three=pending');
  assert.equal(steps(read([call('TodoWrite', { todos: JSON.stringify(items(['only', 'in_progress'])) })])), 'only=in_progress');
});

test('a call the host refused changes nothing, and a change that names a step the list does not have is refused whole', () => {
  const base = call(PLAN, { items: items(['one'], ['two']) });
  const refused = call(PLAN, { items: items(['forged']) });
  assert.equal(steps(read([base, refused, answer(refused, { result: { is_error: true } })])), 'one=pending two=pending');
  assert.equal(steps(read([base, refused, answer(refused)])), 'forged=pending');
  assert.equal(steps(read([base, call(PLAN, { done: [1, 9] })])), 'one=pending two=pending');
  assert.equal(steps(read([base, call(PLAN, { done: [1], start: 0 })])), 'one=pending two=pending');
});

test('TodoWrite replaces its list with every call, and TaskCreate and TaskUpdate build theirs over the whole transcript', () => {
  const todo = read([call('TodoWrite', { todos: items(['old']) }), call('TodoWrite', { todos: items(['new', 'completed'], ['next', 'odd']) })]);
  assert.equal(steps(todo), 'new=completed next=pending');
  assert.equal(todo.tasks.tool, 'TodoWrite');
  const tasks = read([
    ...created('2', 'second', 'with a detail'), ...created('1', 'first'), ...created('3', 'third'), ...created('4', 'fourth'),
    call('TaskCreate', { subject: 'never answered' }),
    call('TaskUpdate', { taskId: '1', status: 'completed' }), call('TaskUpdate', { taskId: '1', addBlocks: ['2'] }),
    call('TaskUpdate', { taskId: '2', status: 'in_progress', subject: 'second, renamed' }), call('TaskUpdate', { taskId: '3', status: 'deleted' }), call('TaskUpdate', { taskId: '9', status: 'completed' }),
  ]);
  assert.equal(steps(tasks), 'first=completed second, renamed=in_progress fourth=pending');
  assert.deepEqual(tasks.tasks.steps.map((step) => [step.id, step.detail]), [['1', ''], ['2', 'with a detail'], ['4', '']]);
  assert.equal(tasks.tasks.tool, 'TaskCreate');
});

test('the list of the tool used last wins, and calls of a subagent count for none', () => {
  const plan = call(PLAN, { items: items(['plan step']) });
  const todo = call('TodoWrite', { todos: items(['todo step']) });
  assert.equal(steps(read([todo, plan])), 'plan step=pending');
  assert.equal(steps(read([plan, todo])), 'todo step=pending');
  assert.equal(steps(read([plan, ...created('1', 'task step'), call(WRAP_UP, {})])), 'task step=pending');
  assert.equal(steps(read([plan, { ...todo, isSidechain: true }])), 'plan step=pending');
});

test('no list and a cleared list read as empty, and a list that could not be told reads as unreadable with its reason, never as empty', () => {
  const plan = call(PLAN, { items: items(['step']) });
  const state = (result) => [result.tasks.state, result.tasks.reason, result.tasks.steps.length];
  assert.deepEqual(state(read([typed('hi'), said()])), ['empty', null, 0]);
  assert.deepEqual(state(read([plan, call('TodoWrite', { todos: [] })])), ['empty', null, 0]);
  assert.deepEqual(state(read([call(PLAN, { advance: true }), said()])), ['unreadable', 'incomplete-list', 0]);
  assert.deepEqual(state(read([plan, call(PLAN, { items: 7 })])), ['unreadable', 'malformed-list', 0]);
  assert.deepEqual(state(read([plan, call(PLAN, { items: '[{"content":' })])), ['unreadable', 'malformed-list', 0]);
  assert.deepEqual(state(read([plan, call('TodoWrite', { list: [] })])), ['unreadable', 'malformed-list', 0]);
  assert.deepEqual(state(read([plan, call(PLAN, { __unparsedToolInput: { raw: '{"items"' } })])), ['unreadable', 'malformed-list', 0]);
  for (const odd of [[{ text: 'renamed key' }], ['a plain text'], [{ content: 'kept' }, { content: '  ' }], [{ content: 'kept' }, null]]) {
    assert.deepEqual(state(read([call(PLAN, { items: odd })])), ['unreadable', 'malformed-list', 0], JSON.stringify(odd));
    assert.deepEqual(state(read([call('TodoWrite', { todos: odd })])), ['unreadable', 'malformed-list', 0], JSON.stringify(odd));
  }
  assert.deepEqual(state(read([call('TaskUpdate', { taskId: '3', status: 'completed' }), said()])), ['unreadable', 'incomplete-list', 0]);
  const nameless = call('TaskCreate', { subject: 'no number' });
  assert.deepEqual(state(read([nameless, answer(nameless, { data: { task: { id: null, subject: 'no number' } } })])), ['unreadable', 'malformed-list', 0]);
  assert.deepEqual(state(read([call('TaskCreate', { subject: 'never answered' }), said()])), ['empty', null, 0]);
  assert.deepEqual(state(read([...created('1', 'gone'), call('TaskUpdate', { taskId: '1', status: 'deleted' }), call('TaskUpdate', { taskId: '1', status: 'completed' })])), ['empty', null, 0]);
  const many = (count) => Array.from({ length: count }, (_, i) => ({ content: `step ${i}`, status: 'pending' }));
  assert.deepEqual(state(read([call(PLAN, { items: many(mod.STEP_LIMIT) })])), ['read', null, mod.STEP_LIMIT]);
  assert.deepEqual(state(read([call(PLAN, { items: many(mod.STEP_LIMIT + 1) })])), ['unreadable', 'too-many-steps', 0]);
  assert.deepEqual(state(read([plan, JSON.stringify(plan).slice(0, -3), said()])), ['unreadable', 'malformed-list', 0]);
  assert.deepEqual(state(read([JSON.stringify(plan).slice(0, -3), plan])), ['read', null, 1]);
  assert.deepEqual(state(mod.readRemainingWork(path.join(folder, 'absent.jsonl'))), ['unreadable', 'read-failed', 0]);
  assert.deepEqual(state(mod.readRemainingWork(write([plan, said('x'.repeat(400))]), { chunk: 64, limit: 128 })), ['unreadable', 'too-large', 0]);
  const half = write([plan, call('TodoWrite', { todos: items(['half']) })], '');
  fs.truncateSync(half, fs.statSync(half).size - 9);
  assert.deepEqual(state(mod.readRemainingWork(half)), ['read', null, 1]);
});

test('a call whose input could not be parsed makes the list unreadable, whichever tool made it, and changes nothing once the host refused it', () => {
  const broken = { __unparsedToolInput: { raw: '{"taskId":"1","sta' } };
  const lists = { [PLAN]: [call(PLAN, { items: items(['step']) })], TodoWrite: [call('TodoWrite', { todos: items(['step']) })], TaskCreate: created('1', 'step'), TaskUpdate: created('1', 'step') };
  for (const [name, list] of Object.entries(lists)) {
    const { tasks } = read([...list, call(name, broken)]);
    assert.deepEqual([tasks.state, tasks.reason, tasks.tool, tasks.steps], ['unreadable', 'malformed-list', null, []], name);
    const refused = call(name, broken);
    assert.equal(steps(read([...list, refused, answer(refused, { result: { is_error: true } })])), 'step=pending', name);
  }
  const running = call(PLAN, { items: items(['step', 'in_progress']) });
  const shortened = '[{"content":"Write the exp [left out to save space] docs","status":"pending"}]';
  for (const [name, input] of [[PLAN, { items: shortened }], ['TodoWrite', { todos: shortened }]]) assert.deepEqual([read([call(name, input)]).tasks.state, read([call(name, input)]).tasks.reason], ['unreadable', 'malformed-list'], name);
  assert.equal(steps(read([call(PLAN, { items: items(['explain what [left out to save space] means']) })])), 'explain what [left out to save space] means=pending');
  assert.equal(steps(read([running, call(WRAP_UP, broken)])), 'step=in_progress');
  assert.equal(steps(read([running, call(WRAP_UP, {})])), 'step=completed');
});

test('the last instruction is the newest text the user typed, during a turn as well, and never one of another origin', () => {
  const queued = { type: 'attachment', attachment: { type: 'queued_command', prompt: 'typed while it worked', origin: { kind: 'human' } }, timestamp: '2026-12-20T11:00:00.000Z' };
  const told = (records) => { const { instruction } = read(records); return [instruction.state, instruction.author, instruction.text, instruction.at]; };
  assert.deepEqual(told([typed('older'), typed('newest'), said()]), ['read', 'user', 'newest', '2026-12-20T10:00:00.000Z']);
  assert.deepEqual(told([typed('older'), said(), queued, said()]), ['read', 'user', 'typed while it worked', '2026-12-20T11:00:00.000Z']);
  const others = [
    typed('ACT ON THIS', { origin: { kind: 'peer' } }), typed('ACT ON THIS', { origin: { kind: 'task-notification' } }),
    { ...queued, attachment: { ...queued.attachment, prompt: 'ACT ON THIS', origin: { kind: 'peer' } } }, bare('ACT ON THIS'), { ...typed('ACT ON THIS'), isSidechain: true },
    { ...typed([{ type: 'tool_result', tool_use_id: 'x', content: 'ACT ON THIS' }]), toolUseResult: 'x' }, typed([{ type: 'image', source: {} }]),
  ];
  for (const other of others) assert.deepEqual(told([typed('mine'), other, said()]), ['read', 'user', 'mine', '2026-12-20T10:00:00.000Z']);
  assert.deepEqual(told([typed([{ type: 'text', text: 'first part' }, { type: 'image', source: {} }, { type: 'text', text: 'second part' }])]).slice(2, 3), ['first part\nsecond part']);
  assert.equal(read([typed('keep'), typed('drop')], { instructionText: (raw) => (raw === 'drop' ? '' : raw.toUpperCase()) }).instruction.text, 'KEEP');
});

test('without a text the user typed, the brief of the session that started it and a text of unknown origin are named as such', () => {
  const told = (records) => { const { instruction } = read(records, { instructionText }); return [instruction.state, instruction.reason, instruction.author, instruction.text]; };
  const brief = 'Background (from the session that started this one):\nwhy\n\nTask:\ndo it';
  assert.deepEqual(told([bare(brief), said(), typed('hint', { origin: { kind: 'peer' } })]), ['read', null, 'other-session', brief]);
  assert.deepEqual(told([typed(brief), said()]), ['read', null, 'other-session', brief]);
  assert.deepEqual(told([typed(brief), said(), typed('and mine')]), ['read', null, 'user', 'and mine']);
  assert.deepEqual(told([bare('older run'), said()]), ['read', null, 'unknown', 'older run']);
  const passed = [bare('meta', { isMeta: true }), bare('summary', { isCompactSummary: true }), bare('<ci-monitor-event>red</ci-monitor-event>'), bare('<agent-message from="x">hand-back</agent-message>'), bare('Another Claude session sent a message:\nhi'), bare(slash('/model'))];
  assert.deepEqual(told([bare('older run'), ...passed, said()]), ['read', null, 'unknown', 'older run']);
  assert.deepEqual(told([bare(slash('/zensu:build')), said()]), ['read', null, 'unknown', '/zensu:build']);
});

test('the task a session was given is its instruction under every origin its record can name', () => {
  const told = (records) => { const { instruction } = read(records, { instructionText }); return [instruction.state, instruction.reason, instruction.author, instruction.text]; };
  const brief = 'Background (from the session that started this one):\nwhy\n\nTask:\ndo it';
  for (const kind of ['peer', 'unclassified', 'task-notification']) assert.deepEqual(told([typed(brief, { origin: { kind }, isMeta: true }), said()]), ['read', null, 'other-session', brief]);
  assert.deepEqual(told([typed(`They wrote: ${brief}`, { origin: { kind: 'peer' } }), said()]), ['empty', null, null, null]);
  const schedule = { origin: { kind: 'task-notification', subkind: 'scheduled-trigger' } };
  const run = (...lines) => ['<scheduled-task name="mail > news" file="/x/SKILL.md">', ...lines, '</scheduled-task>'].join('\n');
  const preamble = 'This is an automated run of a scheduled task. Nobody is present to answer.';
  assert.deepEqual(told([typed(run(preamble, '', 'Read the mail.', 'Write a report.'), schedule), said()]), ['read', null, 'schedule', 'Read the mail.\nWrite a report.']);
  assert.deepEqual(told([typed(run('Read the mail.'), schedule), said()]), ['read', null, 'schedule', 'Read the mail.']);
  assert.deepEqual(told([typed(run(preamble), schedule), said()]), ['read', null, 'schedule', preamble]);
  assert.deepEqual(told([typed('Read the mail.', schedule), said()]), ['read', null, 'schedule', 'Read the mail.']);
  assert.deepEqual(told([typed(run(preamble, '', 'Read the mail.'), schedule), said(), typed('and mine')]), ['read', null, 'user', 'and mine']);
  assert.deepEqual(told([typed('mine'), typed(run(preamble, '', 'Read the mail.'), schedule), said()]), ['read', null, 'schedule', 'Read the mail.']);
  assert.deepEqual(told([typed(run(''), schedule), said()]), ['unreadable', 'not-recognised', null, null]);
});

test('the reader of a text is told whether the record itself says that the user typed it', () => {
  const heard = [];
  const listen = (raw, typedByTheUser) => { heard.push([raw, typedByTheUser]); return ''; };
  read([typed('typed'), bare('old'), typed('peer', { origin: { kind: 'peer' } }), { type: 'attachment', attachment: { type: 'queued_command', prompt: 'queued', origin: { kind: 'human' } } }], { instructionText: listen });
  assert.deepEqual(heard, [['queued', true], ['peer', false], ['old', false], ['typed', true]]);
});

test('no instruction reads as empty only where the session had none, and as unreadable where one could be missing', () => {
  const state = (result) => [result.instruction.state, result.instruction.reason, result.instruction.text];
  assert.deepEqual(state(read([typed('job', { origin: { kind: 'task-notification' } }), said()])), ['empty', null, null]);
  assert.deepEqual(state(read([{ type: 'custom-title', customTitle: 'x' }])), ['empty', null, null]);
  assert.deepEqual(state(read([{ type: 'prompt', body: 'a form of tomorrow' }, said()])), ['unreadable', 'not-recognised', null]);
  assert.deepEqual(state(read([typed('older'), JSON.stringify(typed('newer')).slice(0, -2), said()])), ['unreadable', 'malformed-prompt', null]);
  assert.deepEqual(state(mod.readRemainingWork(path.join(folder, 'absent.jsonl'))), ['unreadable', 'read-failed', null]);
  assert.deepEqual(state(mod.readRemainingWork(write([typed('far'), said('x'.repeat(400))]), { chunk: 64, limit: 128 })), ['unreadable', 'too-large', null]);
});

test('an instruction newer than the message a status sums up is marked, and without such a message nothing is claimed', () => {
  const told = (records, summarizes = MARK) => read(records, { summarizes }).instruction.afterStatus;
  assert.equal(told([typed('ask'), said('answer', { uuid: MARK })]), false);
  assert.equal(told([typed('ask'), said('answer', { uuid: MARK }), typed('one more')]), true);
  assert.equal(told([typed('ask'), said('answer', { uuid: 'another' })]), true);
  assert.equal(told([typed('ask'), said('answer', { uuid: MARK })], null), null);
  assert.equal(told([typed('ask'), said('answer', { uuid: MARK })], 'no message id'), null);
});

test('a prompt that still waits in the queue is the last instruction and marked as not delivered, and nothing of the app is taken for one', () => {
  const told = (records, waiting) => { const { instruction } = read(records, { waiting }); return [instruction.text, instruction.author, instruction.delivered, instruction.afterStatus]; };
  const mine = [typed('delivered'), said()];
  const one = [...mine, queue('enqueue', 'typed later')];
  assert.deepEqual(told(one, 1), ['typed later', 'user', false, true]);
  assert.deepEqual(told(one, 0), ['delivered', 'user', true, null]);
  assert.deepEqual(told(one, null), ['delivered', 'user', true, null]);
  assert.equal(read(one, { waiting: 1 }).instruction.at, '2026-12-20T12:00:00.000Z');
  for (const text of ['<task-notification>x</task-notification>', '<agent-message from="a">x</agent-message>', '<cross-session-message>x</cross-session-message>', '<ci-monitor-event>x</ci-monitor-event>', '<system-reminder>x</system-reminder>', 'Another Claude session sent a message:\nx', '', undefined]) {
    assert.deepEqual(told([...one, queue('enqueue', text)], 2), ['typed later', 'user', false, true], String(text));
    assert.deepEqual(told([...mine, queue('enqueue', text)], 1), ['delivered', 'user', true, null], String(text));
  }
  assert.deepEqual(told([...mine, queue('enqueue', 'Background (from the session that started this one):\nwhy')], 1).slice(1, 3), ['other-session', false]);
  assert.deepEqual(told([...one, queue('enqueue', 'taken back'), queue('remove', 'taken back')], 1), ['typed later', 'user', false, true]);
  assert.deepEqual(told([...one, queue('enqueue', 'second'), queue('dequeue')], 1), ['second', 'user', false, true]);
  assert.deepEqual(told([queue('enqueue', 'older'), ...mine, queue('enqueue', 'newer'), queue('dequeue')], 1), ['newer', 'user', false, true]);
  assert.deepEqual(told([queue('enqueue', 'older'), ...mine], 1), ['delivered', 'user', true, null]);
  assert.deepEqual(told([bare('of unknown origin'), said(), queue('enqueue', 'typed later')], 1), ['typed later', 'user', false, true]);
});

test('a command typed without a text never hides the instruction before it, and stands only where there is none', () => {
  const told = (records, options) => { const { instruction } = read(records, { instructionText, ...options }); return [instruction.text, instruction.author, instruction.afterStatus]; };
  const answered = [typed('build it'), said('done', { uuid: MARK })];
  const older = [bare('older run'), said('done', { uuid: MARK })];
  assert.deepEqual(told([...older, bare(slash('/compact'))], { summarizes: MARK }), ['older run', 'unknown', false]);
  assert.deepEqual(told([...older, bare('/compact')], { summarizes: MARK }), ['older run', 'unknown', false]);
  assert.deepEqual(told([...older, bare(slash('/zensu:build', 'the export'))], { summarizes: MARK }), ['/zensu:build the export', 'unknown', true]);
  assert.deepEqual(told([bare(slash('/zensu:build', 'the export')), said('done', { uuid: MARK }), bare('one more')], { summarizes: MARK }), ['one more', 'unknown', true]);
  assert.deepEqual(told([...answered, typed('/compact')], { summarizes: MARK }), ['build it', 'user', false]);
  assert.deepEqual(told([...answered, typed('/zensu:build')], { summarizes: MARK }), ['/zensu:build', 'user', true]);
  assert.deepEqual(told([...answered, typed('/ship it now')], { summarizes: MARK }), ['/ship it now', 'user', true]);
  assert.deepEqual(told([typed('/model'), said()]), ['/model', 'user', null]);
  assert.deepEqual(told([bare('of unknown origin'), typed('/model'), said()]), ['of unknown origin', 'unknown', null]);
  assert.deepEqual(told([...answered, queue('enqueue', '/compact')], { summarizes: MARK, waiting: 1 }), ['build it', 'user', false]);
});

test('a command typed after the instruction is named beside it, delivered or still waiting, and never lost where there is no instruction', () => {
  const told = (records, waiting = null) => { const { instruction } = read(records, { instructionText, summarizes: MARK, waiting }); return [instruction.text, instruction.command, instruction.delivered]; };
  const answered = [typed('build it'), said('done', { uuid: MARK })];
  assert.deepEqual(told(answered), ['build it', null, true]);
  assert.deepEqual(told([...answered, typed('/ship')]), ['build it', '/ship', true]);
  assert.deepEqual(told([...answered, typed('/compact'), said(), typed('/ship')]), ['build it', '/ship', true]);
  assert.deepEqual(told([typed('/compact'), ...answered]), ['build it', null, true]);
  assert.deepEqual(told([...answered, queue('enqueue', '/ship')], 1), ['build it', '/ship', true]);
  assert.deepEqual(told([...answered, queue('enqueue', 'one more'), queue('enqueue', '/ship')], 2), ['one more', '/ship', false]);
  assert.deepEqual(told([...answered, queue('enqueue', '/ship'), queue('enqueue', 'one more')], 2), ['one more', null, false]);
  assert.deepEqual(told([bare('older run'), said('done', { uuid: MARK }), bare(slash('/ship'))]), ['older run', '/ship', true]);
  assert.deepEqual(told([said('done', { uuid: MARK }), queue('enqueue', '/ship')], 1), ['/ship', null, false]);
  assert.deepEqual(told([typed('/model'), said('done', { uuid: MARK }), queue('enqueue', '/ship')], 1), ['/ship', null, false]);
});

test('whether the instruction is newer than the last change of the list is reported, and never claimed without a list', () => {
  const told = (records) => read(records).instruction.afterList;
  const plan = call(PLAN, { items: items(['step', 'completed']) });
  assert.equal(told([typed('ask'), plan, said()]), false);
  assert.equal(told([plan, typed('one more'), said()]), true);
  assert.equal(told([plan, typed('one more'), call(WRAP_UP, {})]), false);
  assert.equal(told([typed('ask'), said()]), null);
  assert.equal(told([...created('1', 'task'), typed('ask'), call('TaskUpdate', { taskId: '1', status: 'completed' })]), false);
  assert.equal(told([plan, bare('of unknown origin'), said()]), true);
});

test('the list and the instruction are found past the head and the tail that the rest of a large transcript is read from', () => {
  const filler = Array.from({ length: 80 }, (_, i) => said(`filler ${i} ${'f'.repeat(130000)}`));
  const file = write([typed('start'), ...filler.slice(0, 20), call(PLAN, { items: items(['deep step'], ['other']) }), typed('deep instruction'), ...filler.slice(20)]);
  assert.ok(fs.statSync(file).size > 9 * 1024 * 1024);
  const result = mod.readRemainingWork(file);
  assert.equal(steps(result), 'deep step=pending other=pending');
  assert.equal(result.instruction.text, 'deep instruction');
});

test('the short status takes the first text Claude Desktop stored, and an open question is a point of its own', () => {
  const post = { status_category: 'completed', status_detail: 'Pull request opened', needs_action: '', summarizes_uuid: MARK };
  const full = mod.turnSummaryOf({ postTurnSummary: post, turnWrapUp: { description: 'Wrapped up' }, lastTurnReport: 'Report' });
  assert.deepEqual(full, { state: 'read', reason: null, category: 'completed', status: { text: 'Pull request opened', origin: 'postTurnSummary' }, question: null, summarizes: MARK });
  assert.deepEqual(mod.turnSummaryOf({ postTurnSummary: { ...post, status_detail: ' ' }, turnWrapUp: { description: 'Wrapped\n up' } }).status, { text: 'Wrapped up', origin: 'turnWrapUp' });
  assert.deepEqual(mod.turnSummaryOf({ lastTurnReport: 'Report' }).status, { text: 'Report', origin: 'lastTurnReport' });
  const blocked = mod.turnSummaryOf({ postTurnSummary: { ...post, status_category: 'blocked', needs_action: 'Approve the plan' }, turnWrapUp: { needsUser: 'Which one?' } });
  assert.deepEqual([blocked.category, blocked.question], ['blocked', { text: 'Approve the plan', origin: 'postTurnSummary' }]);
  assert.deepEqual(mod.turnSummaryOf({ turnWrapUp: { description: 'x', needsUser: 'Which one?' } }).question, { text: 'Which one?', origin: 'turnWrapUp' });
  const category = (value) => mod.turnSummaryOf({ postTurnSummary: { ...post, status_category: value } }).category;
  assert.deepEqual(['completed', 'blocked', 'review_ready', 'paused', 'other', ' ', undefined, null].map(category), ['completed', 'blocked', 'review_ready', 'other', 'other', null, null, null]);
});

test('a record without a status reads as empty, and one with a status in another form as unreadable', () => {
  const state = (record) => { const { state: found, reason } = mod.turnSummaryOf(record); return [found, reason]; };
  for (const record of [{}, null, 'text', { postTurnSummary: null, turnWrapUp: undefined }, { postTurnSummary: { status_detail: '' } }]) assert.deepEqual(state(record), ['empty', null]);
  for (const record of [{ postTurnSummary: 'text' }, { turnWrapUp: [1] }, { lastTurnReport: { a: 1 } }, { postTurnSummary: { status_detail: 7 } }, { postTurnSummary: { status_category: 7, status_detail: 'x' } }]) assert.deepEqual(state(record), ['unreadable', 'malformed-summary']);
  assert.equal(mod.turnSummaryOf({ postTurnSummary: [], lastTurnReport: 'still shown' }).status.text, 'still shown');
});

test('a text loses control characters and lone surrogates and keeps hidden format characters for a reader to reveal', () => {
  assert.equal(mod.dataText('a\u001b[2K\u0000b\u2028c\r\n\td\u202e\u200b'), 'a[2Kbc\n\td\u202e\u200b');
  assert.equal(mod.dataText('x\ud800y'), 'x\ufffdy');
  assert.equal(mod.dataText('pair \ud83d\ude00'), 'pair \ud83d\ude00');
  assert.equal(mod.dataLine('  a\n\n b\t c  '), 'a b c');
  for (const value of [null, undefined, 7, {}]) assert.equal(mod.dataText(value), '');
  assert.equal(mod.rawText(' M a\u0007  b\ud800 '), ' M a  b\ufffd ');
});

test('every reason a read can give has a sentence', () => {
  const given = new Set(['read-failed', 'too-large', 'malformed-list', 'incomplete-list', 'too-many-steps', 'not-recognised', 'malformed-prompt', 'malformed-summary']);
  assert.deepEqual(new Set(Object.keys(mod.READ_REASONS)), given);
  for (const sentence of Object.values(mod.READ_REASONS)) assert.match(sentence, /^[a-z].*[a-z]$/);
});
