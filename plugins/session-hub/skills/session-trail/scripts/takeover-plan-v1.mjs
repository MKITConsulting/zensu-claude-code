import crypto from 'node:crypto';
import { LINKED_START_CAP, isoOf } from './linked-sessions-v1.mjs';
import { INSTRUCTION_AUTHORS, LIST_NAMES, READ_REASONS, STATUS_CATEGORIES, STATUS_ORIGINS, STEP_STATES, dataLine, dataText, rawText } from './remaining-work-v1.mjs';

export const PLAN_OUTPUT_VERSION = 1;
export const PLAN_OUTPUT_MAX_BYTES = 256 * 1024;

export const PLAN_CONTRACT = Object.freeze({
  contract: 1,
  script: 'skills/session-trail/scripts/trail.mjs',
  arguments: Object.freeze(['plan', '{session}', '--all', '--json']),
  output: Object.freeze({ schemaVersion: PLAN_OUTPUT_VERSION, maxBytes: PLAN_OUTPUT_MAX_BYTES }),
});

export const PLAN_SOURCES = Object.freeze([
  'status', 'tasks', 'instruction', 'activity', 'branch', 'uncommitted', 'chips', 'linked', 'reports', 'autopilot', 'release', 'archive',
]);

const SOURCE_NAMES = Object.freeze({
  status: 'its short status',
  tasks: 'its task list',
  instruction: 'its last instruction',
  activity: 'the list of running sessions',
  branch: 'its branch',
  uncommitted: 'its uncommitted files',
  chips: 'its open task chips',
  linked: 'its linked sessions',
  reports: 'the unread reports of its linked sessions',
  autopilot: 'its Autopilot runs',
  release: 'what would keep its folder protected',
  archive: 'what an archive of it would delete',
});

export const SOURCE_REASONS = Object.freeze({
  ...READ_REASONS,
  'desktop-record': 'its Claude Desktop record could not be read',
  'registry-incomplete': 'the folder of running sessions could not be read completely',
  'not-recorded': 'neither its folder nor its transcript names one',
  'folder-gone': 'the old folder is gone',
  'no-answer': 'git gave no answer in the old folder',
  'not-asked': 'this call was told to leave git out',
  'records-unread': 'some of the records could not be read',
  'not-attributed': 'its run records could not be attributed to a session',
  'timed-out': 'the release dry run took longer than this call waits for it',
  failed: 'the release dry run failed',
  'not-started': 'the release dry run could not be started',
  'unreadable-answer': 'the release dry run gave an answer this version does not know',
  'own-session': 'the selected session is the one that runs this call, and a session never releases itself',
  'release-unread': 'it comes from the release dry run, which gave no answer',
  'other-worktree': 'the record of Claude Desktop names another worktree, which this call did not look into',
});

export const PLAN_ERRORS = Object.freeze({
  usage: 'The call was refused because of its arguments.',
  'not-found': 'No session matched.',
  ambiguous: 'More than one session matched.',
  failed: 'The plan could not be built.',
  'too-large': 'The plan does not fit into the size bound of this output.',
});

export const LINKED_REASONS = Object.freeze({
  'no-session-id': 'its record names no session, so nothing can take it over',
  self: 'it is this session',
  btw: 'a side question, which is never continued',
  ssh: 'it runs over SSH, not on this Mac',
  continued: 'it already continues in another session',
  started: 'this session already started its continuation',
  place: 'its record names no usable folder',
  fork: 'it is a fork you made yourself',
  'presets-unread': 'whether it runs over SSH could not be read',
  'ledger-unread': 'whether it already continues elsewhere could not be read',
  'started-unread': 'whether this session already started its continuation could not be read',
  cap: `one takeover starts at most ${LINKED_START_CAP}`,
  unplanned: 'your answer did not name it',
});

export const CHIP_REASONS = Object.freeze({
  folder: 'it belongs to a folder in another repository',
  'folder-unmeasured': 'the repository of its folder could not be told',
  'folder-unsafe': 'the name of its folder holds control characters',
  prompt: 'it holds no text',
  repository: 'this session works in another repository',
});

const ACTIVITY_SENTENCES = Object.freeze({
  archived: /^the desktop app archived this session\b/,
  'no-process': /^no live process holds this worktree$/,
  'queued-prompt': /^pid \S+ has \d+ prompt\(s\) queued\b/,
  'turn-in-flight': /^pid \S+ wrote .* ago and its last record is a turn in flight\b/,
  'too-recent': /^pid \S+ wrote .* ago \S too recent to judge\b/,
  'no-record': /^pid \S+ wrote .* ago and no assistant or user record could be read\b/,
  'turn-ended': /^pid \S+ ended its last turn\b/,
  'silent-in-turn': /^pid \S+ is alive but has been silent for .*, and its last record is a turn in flight\b/,
  silent: /^pid \S+ is alive but has been silent for /,
});

export function activityCode(sentenceOfTheVerdict) {
  const found = Object.entries(ACTIVITY_SENTENCES).find(([, shape]) => shape.test(sentenceOfTheVerdict));
  return found ? found[0] : 'other';
}

function activityState({ level, reason, unclear }) {
  if (level === 'BUSY') return ['queued-prompt', 'turn-in-flight'].includes(activityCode(reason)) ? 'working' : 'maybe-working';
  return unclear === true ? 'unclear' : 'quiet';
}

const BLOCKERS = Object.freeze({
  'nested-repositories': ['A repository of its own in the old folder', 'it holds a repository of its own', 'Move that out or delete it on purpose, and I release the folder then.'],
  'session-inside': ['Another session works in the old folder', 'another session still works there', 'I release it once that session has left.'],
  'caller-inside': ['This session works in the old folder', 'this session works inside it itself', 'I continue in a worktree of my own first and release it then.'],
  'registry-incomplete': ['Running sessions could not be read', 'the list of running sessions could not be read completely', 'I try again after the takeover.'],
  'scan-incomplete': ['The search for nested repositories did not finish', 'the search for repositories inside it did not finish', 'I try again after the takeover.'],
  'foreign-marker': ['A keep marker of another origin', 'it holds a keep marker that Zensu did not write', 'Remove that by hand if you placed it there.'],
  'marker-refused': ['A keep marker that is no plain file', 'its keep marker is no plain file', 'Look at it before you remove it.'],
  'marker-unmanaged': ['A keep marker outside the managed worktrees', 'its keep marker lies outside the worktrees that Claude Desktop manages', 'Remove that by hand once nothing works there.'],
  'anchors-unreadable': ['Keep anchors could not be listed', 'the list of sessions that protect it could not be read', 'I try again after the takeover.'],
  'anchor-root-mismatch': ['A keep anchor of another path', 'an older protection still holds it', 'That runs out by itself.'],
  'unattributed-anchor': ['A keep anchor of an unknown session', 'a session that can no longer be found still protects it', 'That runs out by itself.'],
  'rejected-anchor': ['A keep anchor that is not valid', 'a protection there could not be validated', '`/zensu:doctor` names it.'],
  'autopilot-run': ['An unfinished Autopilot run', 'an unfinished Autopilot run is recorded {there}', 'The line about that run says what happens with it.'],
  'autopilot-foreign-run': ['An unfinished Autopilot run of another session', 'an unfinished Autopilot run of another session is recorded {there}', 'The line about that run says what happens with it.'],
  'autopilot-claim': ['An interrupted move of an Autopilot run', 'the move of an Autopilot run was interrupted {there}', 'The line about that run says what happens with it.'],
  'autopilot-unreadable': ['An unreadable Autopilot record', 'an Autopilot record {there} could not be read', 'Look at it before the folder is moved or released.'],
  'autopilot-unattributed': ['An Autopilot run of an unknown owner', 'an Autopilot run {there} could not be attributed to a session', 'Look at it before the folder is moved or released.'],
});
const UNKNOWN_BLOCKER = Object.freeze(['Another reason keeps the old folder protected', 'the release dry run names a reason this version does not know', 'I name it after the takeover.']);
const OWN_TEXT_BLOCKERS = Object.freeze(['session-inside']);

const CAPS = Object.freeze([
  Object.freeze({ text: 4000, line: 400, list: 64, paths: 25 }),
  Object.freeze({ text: 2000, line: 240, list: 64, paths: 25 }),
  Object.freeze({ text: 1000, line: 160, list: 40, paths: 10 }),
  Object.freeze({ text: 400, line: 100, list: 16, paths: 5 }),
]);

const RELEASE_VERDICTS = Object.freeze(['blocked', 'ready', 'releasable']);
const LAYOUTS = Object.freeze(['linked', 'main-checkout', 'not-a-worktree', 'gone']);
const LINKED_TYPES = Object.freeze(['side', 'task', 'fork', 'btw']);
export const SESSION_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const CHIP_ID = /^[A-Za-z0-9_-]{1,64}$/;
const BLOCKER_CODE = /^[a-z][a-z-]{0,39}$/;
const COMMIT_ID = /^[0-9a-f]{4,64}$/;
const COUNT = (value) => (Number.isInteger(value) && value >= 0 ? value : null);
const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);

export function digestOf(...parts) {
  return crypto.createHash('sha256').update(JSON.stringify(parts.map((part) => String(part ?? '')))).digest('hex').slice(0, 32);
}

const tool = (text) => ({ text, from: 'tool', cut: false });

export function sessionText(value, limit, clean = dataLine) {
  const whole = clean(value);
  const near = whole.length > 2 * limit + 2 ? whole.slice(0, 2 * limit + 2) : whole;
  const chars = Array.from(near);
  const cut = chars.length > limit;
  return { text: cut ? chars.slice(0, limit).join('') : near, from: 'session', cut };
}

export function releaseUnread(reason, detail = null) {
  return { reason, detail, blockers: [], alsoEnds: [], nested: [], layout: null, folder: null, elsewhere: null, uncommitted: null, unpushed: null, ignored: null };
}

export function releaseFindings(text, sessionId) {
  let answer = null;
  try { answer = JSON.parse(text); } catch { return null; }
  if (!isObject(answer) || !RELEASE_VERDICTS.includes(answer.verdict) || !Array.isArray(answer.blockers) || !Array.isArray(answer.anchors)) return null;
  const { source, worktreeState, nested } = answer;
  if (!isObject(source) || source.sessionId !== sessionId || !LAYOUTS.includes(source.layout) || !isObject(worktreeState)) return null;
  const blockers = answer.blockers.filter((blocker) => isObject(blocker) && BLOCKER_CODE.test(blocker.code) && typeof blocker.text === 'string');
  if (blockers.length !== answer.blockers.length || (answer.verdict === 'blocked') !== (blockers.length > 0)) return null;
  const repositories = isObject(nested) && Array.isArray(nested.repositories) ? nested.repositories : [];
  return {
    reason: null,
    detail: null,
    blockers: blockers.map(({ code, text: words, inStartFolder }) => ({ code, text: words, inStartFolder: inStartFolder === true })),
    alsoEnds: answer.anchors.filter((anchor) => isObject(anchor) && anchor.owner === 'ended-session' && anchor.action === 'end' && typeof anchor.sessionId === 'string').map((anchor) => anchor.sessionId),
    nested: repositories.filter((entry) => isObject(entry) && entry.kind !== 'submodule' && typeof entry.path === 'string').map((entry) => entry.path),
    layout: source.layout,
    folder: typeof source.worktree === 'string' && source.worktree ? source.worktree : null,
    elsewhere: typeof source.desktopWorktree === 'string' && source.desktopWorktree ? source.desktopWorktree : null,
    uncommitted: COUNT(worktreeState.dirty),
    unpushed: COUNT(worktreeState.unpushed),
    ignored: Array.isArray(worktreeState.ignored) ? worktreeState.ignored.filter((entry) => typeof entry === 'string') : null,
  };
}

export const RUN_ID_SHOWN = 48;

export function shownRunId(runId) {
  return runId.length > RUN_ID_SHOWN ? `${runId.slice(0, RUN_ID_SHOWN - 1)}…` : runId;
}

export function autopilotRoute(run, moveOffered) {
  if (run.innerChain) return 'chain-running';
  if (run.layout !== 'own-tree' || run.workOrder || run.inStartFolder) return 'stays-in-its-folder';
  return moveOffered ? 'moves-with-its-folder' : 'stays-with-the-old-session';
}

function reasonOf(code, text = null) {
  return code ? { code, text: text || SOURCE_REASONS[code] || code } : null;
}

export const RECORD_REASONS = Object.freeze({
  disabled: 'recording is switched off here',
  'self-target': 'the selected session is this one',
  'no-self': 'this call could not tell which session continues',
});

const REPOSITORY_TITLES = Object.freeze({
  none: 'The old folder is in no git repository',
  empty: 'The repository of the old folder has no commit yet',
  other: 'This call ran outside its repository',
  unmeasured: 'Its repository could not be compared',
});

const FIXED = false;
const MOVES = true;

export const POINT_FIELDS = Object.freeze({
  status: Object.freeze({ category: MOVES, origin: MOVES, text: MOVES }),
  question: Object.freeze({ origin: MOVES, text: FIXED }),
  steps: Object.freeze({ tool: MOVES, total: MOVES, open: MOVES }),
  step: Object.freeze({ state: MOVES, position: MOVES }),
  instruction: Object.freeze({ author: FIXED, at: FIXED, delivered: FIXED, afterStatus: MOVES, text: FIXED, command: FIXED }),
  activity: Object.freeze({ level: MOVES, state: MOVES, pid: MOVES, archived: MOVES, reason: MOVES }),
  route: Object.freeze({ path: FIXED, moveOffered: FIXED }),
  folder: Object.freeze({ path: FIXED }),
  'last-folder': Object.freeze({ path: FIXED, branch: FIXED, uncommitted: MOVES }),
  'start-folder': Object.freeze({ path: FIXED, branch: FIXED, uncommitted: MOVES }),
  repository: Object.freeze({ verdict: FIXED }),
  branch: Object.freeze({ name: FIXED, exists: FIXED, checkedOut: FIXED, other: FIXED, commit: MOVES, onlyOnBranch: MOVES, ahead: MOVES, behind: MOVES }),
  uncommitted: Object.freeze({ comesAlong: FIXED, count: MOVES, changes: MOVES, changesOmitted: MOVES }),
  chip: Object.freeze({ decision: FIXED, reason: FIXED }),
  linked: Object.freeze({ decision: FIXED, name: FIXED, type: FIXED, reason: FIXED, openBelow: MOVES, environment: FIXED }),
  report: Object.freeze({ at: FIXED }),
  autopilot: Object.freeze({ role: FIXED, runId: FIXED, stage: MOVES, route: FIXED, pullRequest: FIXED, folder: FIXED }),
  record: Object.freeze({ written: FIXED, reason: FIXED }),
  blocker: Object.freeze({ code: FIXED, paths: FIXED, inStartFolder: FIXED, detail: MOVES }),
  'also-ends': Object.freeze({ sessionId: FIXED }),
  archive: Object.freeze({ layout: FIXED, deletesFolder: FIXED, path: FIXED, uncommitted: MOVES, unpushed: MOVES, ignored: MOVES, ignoredPaths: MOVES }),
});

export const PLAN_CODES = Object.freeze({
  remaining: Object.freeze(['waiting', 'open', 'done', 'unknown']),
  'error.code': Object.freeze(Object.keys(PLAN_ERRORS)),
  'source.state': Object.freeze(['read', 'empty', 'unreadable']),
  'source.reason': Object.freeze(Object.keys(SOURCE_REASONS)),
  'status.category': STATUS_CATEGORIES,
  'status.origin': STATUS_ORIGINS,
  'question.origin': Object.freeze(STATUS_ORIGINS.slice(0, 2)),
  'steps.tool': LIST_NAMES,
  'step.state': Object.freeze(STEP_STATES.slice(0, 2)),
  'instruction.author': INSTRUCTION_AUTHORS,
  'activity.level': Object.freeze(['FREE', 'PROBABLY_FREE', 'BUSY']),
  'activity.state': Object.freeze(['working', 'maybe-working', 'unclear', 'quiet']),
  'activity.reason': Object.freeze([...Object.keys(ACTIVITY_SENTENCES), 'other']),
  'repository.verdict': Object.freeze(Object.keys(REPOSITORY_TITLES)),
  'branch.checkedOut': Object.freeze(['same', 'detached', 'other', 'none', 'unmeasured', 'gone']),
  'chip.decision': Object.freeze(['propose', 'list']),
  'chip.reason': Object.freeze(Object.keys(CHIP_REASONS)),
  'linked.decision': Object.freeze(['start', 'if-named', 'later', 'stays']),
  'linked.type': LINKED_TYPES,
  'linked.reason': Object.freeze(Object.keys(LINKED_REASONS)),
  'autopilot.role': Object.freeze(['own', 'interrupted-move', 'other-owner']),
  'autopilot.route': Object.freeze(['chain-running', 'stays-in-its-folder', 'moves-with-its-folder', 'stays-with-the-old-session']),
  'record.reason': Object.freeze(Object.keys(RECORD_REASONS)),
  'blocker.code': Object.freeze(Object.keys(BLOCKERS)),
  'archive.layout': LAYOUTS,
});

export function remainingState({ summary, tasks, instruction }) {
  const answered = instruction.state === 'empty' || (!instruction.command && (instruction.afterStatus === false || (instruction.afterStatus === null && instruction.afterList === false)));
  const finished = summary.category === 'completed' || (tasks.steps.length > 0 && summary.category === null);
  const unread = tasks.state === 'unreadable' || summary.reason !== null || summary.hidden === true;
  if (summary.question && instruction.afterStatus !== true) return 'waiting';
  if (tasks.steps.some((step) => step.state !== 'completed')) return 'open';
  if (answered && finished && !unread) return 'done';
  return summary.status || summary.category || tasks.steps.length || instruction.text ? 'open' : 'unknown';
}

export function holdsOwnWork(branch) {
  return branch.checkedOut === 'same' || branch.checkedOut === 'detached';
}

function branchId(branch) {
  const folder = branch.checkedOut === 'other' ? `other:${digestOf(branch.other)}` : branch.checkedOut === 'same' ? null : branch.checkedOut;
  const ref = branch.name === null || branch.exists === true ? null : branch.exists === false ? 'missing' : 'unchecked';
  const left = !leavesCommits(branch) ? null : COUNT(branch.onlyOnBranch) === null ? 'branch-uncounted' : 'branch-ahead';
  return ['branch', branch.name === null ? 'unnamed' : digestOf(branch.name), folder, ref, left].filter(Boolean).join(':');
}

export function leavesCommits(branch) {
  return branch.checkedOut === 'detached' && branch.exists === true && COUNT(branch.onlyOnBranch) !== 0;
}

export function hasNoCommit(branch) {
  return branch.checkedOut === 'same' && branch.exists === false;
}

export function takeoverPlan(measured, caps = CAPS[0]) {
  const sources = [];
  const points = [];
  const ids = new Map();
  const source = (id, state, { reason = null, omitted = 0, detail = null } = {}) => {
    sources.push({ id, state, reason, omitted, detail: detail ? sessionText(detail, caps.line) : null });
  };
  const point = (id, kind, title, fields = {}) => {
    const count = (ids.get(id) || 0) + 1;
    ids.set(id, count);
    points.push({ id: count === 1 ? id : `${id}#${count}`, kind, title, ...fields });
  };
  const listed = (entries, each) => {
    entries.slice(0, caps.list).forEach(each);
    return Math.max(0, entries.length - caps.list);
  };
  const line = (value) => sessionText(value, caps.line);
  const named = (value) => (dataLine(value) ? line(value) : tool('(untitled)'));
  const paths = (values) => values.slice(0, caps.paths).map(line);

  const { summary, tasks, instruction, activity, route, branch, uncommitted, chips, linked, reports, autopilot, release, record } = measured;

  if (summary.missing) source('status', 'unreadable', { reason: reasonOf('desktop-record', summary.missing) });
  else source('status', summary.state, { reason: reasonOf(summary.reason) });
  if (summary.status || summary.category) {
    point('status', 'status', tool('Short status'), {
      category: summary.category,
      origin: summary.status ? summary.status.origin : null,
      text: summary.status ? sessionText(summary.status.text, caps.text) : null,
    });
  }
  if (summary.question) {
    point(`question:${digestOf(summary.question.text)}`, 'question', tool('Open question to the user'), {
      origin: summary.question.origin,
      text: sessionText(summary.question.text, caps.text),
    });
  }

  const open = tasks.steps.map((step, index) => ({ ...step, position: index + 1 })).filter((step) => step.state !== 'completed');
  if (tasks.steps.length) {
    point('steps', 'steps', tool('Task list'), { tool: tasks.tool, total: tasks.steps.length, open: open.length });
  }
  const stepsOmitted = listed(open, (step) => {
    point(`step:${digestOf(step.text)}`, 'step', line(step.text), { state: step.state, position: step.position });
  });
  source('tasks', tasks.state, { reason: reasonOf(tasks.reason), omitted: stepsOmitted });

  if (instruction.text) {
    point(`instruction:${digestOf(instruction.author, instruction.at, instruction.delivered, instruction.text, instruction.command)}`, 'instruction', tool('Last instruction'), {
      author: instruction.author,
      at: instruction.at,
      delivered: instruction.delivered,
      afterStatus: instruction.afterStatus,
      text: sessionText(instruction.text, caps.text, dataText),
      command: instruction.command ? line(instruction.command) : null,
    });
  }
  source('instruction', instruction.state, { reason: reasonOf(instruction.reason) });

  source('activity', activity.registryRead ? 'read' : 'unreadable', { reason: activity.registryRead ? null : reasonOf('registry-incomplete') });
  const state = activityState(activity);
  point(['working', 'maybe-working'].includes(state) ? `activity:${state}` : 'activity', 'activity', tool('The old session itself'), {
    level: activity.level,
    state,
    pid: activity.pid,
    archived: activity.archived,
    reason: reasonOf(activityCode(activity.reason), activity.reason),
  });

  if (route.sameFolder) point(`route:same-folder:${digestOf(route.folder)}`, 'route', tool('The folder of the old session'), { path: line(route.folder), moveOffered: false });
  else point(`route:own-worktree${route.moveOffered ? ':move-offered' : ''}`, 'route', tool('A separate worktree'), { path: null, moveOffered: route.moveOffered });
  if (route.folderGone) point(`folder:gone:${digestOf(route.folder)}`, 'folder', tool('The old folder is gone'), { path: line(route.folder) });
  const verdict = route.sameFolder || (route.sameRepository === true ? null : route.sameRepository === false ? 'other' : 'unmeasured');
  if (verdict) point(`repository:${verdict}`, 'repository', tool(REPOSITORY_TITLES[verdict]), { verdict });

  const otherFolder = (kind, title, folder) => {
    if (!folder) return;
    point(`${kind}:${digestOf(folder.path, folder.branch)}`, kind, tool(title), {
      path: line(folder.path),
      branch: folder.branch === null ? null : line(folder.branch),
      uncommitted: COUNT(folder.uncommitted),
    });
  };
  otherFolder('last-folder', 'It last worked in another folder', measured.lastFolder);
  otherFolder('start-folder', 'It started in another folder', measured.startFolder);

  const branched = branch.name !== null || ['detached', 'other'].includes(branch.checkedOut);
  if (branched) {
    point(branchId(branch), 'branch', tool('Branch'), {
      name: branch.name === null ? null : line(branch.name),
      exists: branch.exists,
      checkedOut: branch.checkedOut,
      other: branch.checkedOut === 'other' ? line(branch.other) : null,
      commit: COMMIT_ID.test(branch.commit) ? branch.commit : null,
      onlyOnBranch: COUNT(branch.onlyOnBranch),
      ahead: COUNT(branch.ahead),
      behind: COUNT(branch.behind),
    });
  }
  const branchReason = branch.checkedOut === 'unmeasured' ? 'no-answer' : branched || route.sameFolder ? null : 'not-recorded';
  source('branch', branchReason ? 'unreadable' : branched ? 'read' : 'empty', { reason: reasonOf(branchReason) });

  if (uncommitted.reason) source('uncommitted', 'unreadable', { reason: reasonOf(uncommitted.reason) });
  else {
    source('uncommitted', uncommitted.count ? 'read' : 'empty');
    if (uncommitted.count) {
      const changes = uncommitted.changes.slice(0, caps.paths).map((entry) => sessionText(entry, caps.line, rawText));
      point(uncommitted.comesAlong ? 'uncommitted' : 'uncommitted:stays', 'uncommitted', tool('Uncommitted changes'), { comesAlong: uncommitted.comesAlong, count: uncommitted.count, changes, changesOmitted: Math.max(0, uncommitted.count - changes.length) });
    }
  }

  if (!chips.measured) source('chips', 'unreadable', { reason: reasonOf('desktop-record', chips.reason) });
  else {
    const omitted = listed(chips.chips, (chip) => {
      const decision = chip.proposal ? 'propose' : 'list';
      const name = CHIP_ID.test(chip.id || '') ? chip.id : digestOf(chip.title, chip.prompt);
      const title = (chip.proposal && chip.proposal.title) || dataLine(chip.title);
      point(`chip:${name}:${decision}:${digestOf(title, chip.why)}`, 'chip', named(title), { decision, reason: chip.why ? { code: chip.why, text: CHIP_REASONS[chip.why] } : null });
    });
    source('chips', chips.chips.length ? 'read' : 'empty', { omitted });
  }

  if (!linked.measured) source('linked', 'unreadable', { reason: reasonOf('desktop-record', linked.reason) });
  else {
    const omitted = listed(linked.sessions, (entry) => {
      const { run, name, title, decision, why, kind, preset } = entry;
      const said = digestOf(title, name, kind, why, preset ? 'preset' : '', preset ? preset.name : '');
      point(`linked:${run || digestOf(title)}:${decision}:${said}`, 'linked', named(title || name), {
        decision,
        name,
        type: kind,
        reason: why ? { code: why, text: LINKED_REASONS[why] } : null,
        openBelow: entry.openBelow,
        environment: preset ? { known: preset.name !== null, name: preset.name === null ? null : line(preset.name) } : null,
      });
    });
    source('linked', linked.unreadable ? 'unreadable' : linked.total ? 'read' : 'empty', {
      reason: linked.unreadable ? reasonOf('records-unread') : null,
      omitted: omitted + linked.total - linked.sessions.length,
    });
  }

  if (!reports.measured) source('reports', 'unreadable', { reason: reasonOf('desktop-record', reports.reason) });
  else {
    const omitted = listed(reports.reports, (report) => {
      point(`report:${digestOf(report.run, report.at, report.title)}`, 'report', named(report.title), { at: isoOf(report.at) });
    });
    source('reports', reports.total ? 'read' : 'empty', { omitted: omitted + reports.total - reports.reports.length });
  }

  const unreadRuns = autopilot.unreadable.length + autopilot.truncated;
  const runs = [
    ...autopilot.runs.map((run) => ({ run, role: 'own' })),
    ...autopilot.claims.map((run) => ({ run, role: 'interrupted-move' })),
    ...autopilot.foreign.map((run) => ({ run, role: 'other-owner' })),
  ];
  const runsOmitted = listed(runs, ({ run, role }) => {
    const way = role === 'own' ? autopilotRoute(run, route.moveOffered) : null;
    const pullRequest = run.pr ? run.pr.number : null;
    point(['autopilot', role, run.runId, way, pullRequest === null ? null : `pr-${pullRequest}`, run.inStartFolder ? 'start-folder' : null].filter(Boolean).join(':'), 'autopilot', tool('Autopilot run'), {
      role, runId: run.runId, stage: run.stage, route: way, pullRequest, folder: run.inStartFolder ? line(run.folder) : null,
    });
  });
  const autopilotReason = !autopilot.measured ? 'not-attributed' : unreadRuns ? 'records-unread' : route.folderGone && !runs.length ? 'folder-gone' : null;
  source('autopilot', autopilotReason ? 'unreadable' : runs.length ? 'read' : 'empty', { reason: reasonOf(autopilotReason), omitted: runsOmitted });

  const written = record === 'default';
  point(`record:${written ? 'written' : record}`, 'record', tool('Record of the takeover'), { written, reason: written ? null : { code: record, text: RECORD_REASONS[record] } });

  if (release.reason) {
    source('release', 'unreadable', { reason: reasonOf(release.reason), detail: release.detail });
    source('archive', 'unreadable', { reason: reasonOf('release-unread') });
  } else {
    const blockersOmitted = listed(release.blockers, (blocker) => {
      const known = Boolean(BLOCKERS[blocker.code]);
      const [title] = BLOCKERS[blocker.code] || UNKNOWN_BLOCKER;
      const nested = blocker.code === 'nested-repositories' ? [...release.nested].sort() : null;
      const own = !known || OWN_TEXT_BLOCKERS.includes(blocker.code) ? digestOf(blocker.code, blocker.text) : nested ? digestOf(...nested) : null;
      point(['blocker', known ? blocker.code : 'unknown', blocker.inStartFolder ? 'start-folder' : null, own].filter(Boolean).join(':'), 'blocker', tool(title), {
        code: known ? blocker.code : null,
        paths: nested ? paths(nested) : [],
        inStartFolder: blocker.inStartFolder === true,
        detail: line(blocker.text),
      });
    });
    const endsOmitted = listed(release.alsoEnds, (sessionId) => {
      const known = SESSION_ID.test(sessionId);
      point(`also-ends:${known ? sessionId : digestOf(sessionId)}`, 'also-ends', tool('Another session worked in the old folder'), { sessionId: known ? sessionId : null });
    });
    source('release', release.blockers.length || release.alsoEnds.length ? 'read' : 'empty', { omitted: blockersOmitted + endsOmitted });
    const { elsewhere } = release;
    const layout = elsewhere ? 'linked' : release.layout;
    const deletesFolder = layout === 'linked';
    const folder = elsewhere || release.folder || route.folder;
    const counts = elsewhere ? { uncommitted: null, unpushed: null, ignored: null } : release;
    const unknown = deletesFolder && [counts.uncommitted, counts.unpushed, counts.ignored].includes(null);
    const cause = elsewhere ? 'other-worktree' : measured.gitAsked ? 'no-answer' : 'not-asked';
    source('archive', unknown ? 'unreadable' : 'read', { reason: unknown ? reasonOf(cause) : null });
    point(`archive:${layout}:${digestOf(folder)}`, 'archive', tool('Archive of the old session'), {
      layout,
      deletesFolder,
      path: line(folder),
      uncommitted: COUNT(counts.uncommitted),
      unpushed: COUNT(counts.unpushed),
      ignored: counts.ignored ? counts.ignored.length : null,
      ignoredPaths: paths(counts.ignored || []),
    });
  }

  sources.sort((a, b) => PLAN_SOURCES.indexOf(a.id) - PLAN_SOURCES.indexOf(b.id));
  return { remaining: remainingState(measured), sources, points };
}

export function planErrorDocument(code, message, { plugin = null, measuredAt = null } = {}) {
  return JSON.stringify({
    schemaVersion: PLAN_OUTPUT_VERSION,
    status: 'error',
    plugin,
    measuredAt,
    error: { code, message: PLAN_ERRORS[code], detail: message ? sessionText(message, 2000, dataText) : null },
    session: null,
    remaining: null,
    sources: [],
    points: [],
    skipped: null,
  });
}

export function planDocument(measured, { plugin = null, measuredAt = null, skipped = 0 } = {}, maxBytes = PLAN_OUTPUT_MAX_BYTES) {
  const id = SESSION_ID.test(measured.session.id) ? measured.session.id : null;
  for (const caps of CAPS) {
    const plan = takeoverPlan(measured, caps);
    const text = JSON.stringify({
      schemaVersion: PLAN_OUTPUT_VERSION,
      status: 'ok',
      plugin,
      measuredAt,
      error: null,
      session: { id, title: sessionText(measured.session.title, caps.line), folder: sessionText(measured.route.folder, caps.line) },
      ...plan,
      skipped,
    });
    if (Buffer.byteLength(text) < maxBytes) return { ok: true, text };
  }
  return { ok: false, text: planErrorDocument('too-large', null, { plugin, measuredAt }) };
}

const LIMITS = Object.freeze({ title: 90, text: 300, step: 100, name: 70, path: 80, folder: 200, list: 12 });

const INSTRUCTION_LEADS = Object.freeze({
  user: 'Your last instruction there',
  'other-session': 'Its task from the session that started it',
  schedule: 'Its scheduled task',
  unknown: 'The last instruction in it',
});

const plural = (count, one, many) => (count === 1 ? one : many);
const sentence = (text) => (/[.!?…]$/.test(text) ? text : `${text}.`);

export function planQuestion(plan, measured, quote) {
  const of = (kind) => plan.points.filter((point) => point.kind === kind);
  const one = (kind) => of(kind)[0] || null;
  const source = (id) => plan.sources.find((entry) => entry.id === id);
  const more = (total, shown) => (total > shown ? `; and ${total - shown} more` : '');
  const names = (points, limit, total) => {
    const shown = points.slice(0, LIMITS.list);
    const groups = new Map();
    for (const point of shown) {
      const why = point.reason ? point.reason.text : '';
      groups.set(why, [...(groups.get(why) || []), quote(point.title.text, limit)]);
    }
    const parts = [...groups].map(([why, titles]) => `${titles.join(', ')}${why ? ` (${why})` : ''}`);
    return `${parts.join('; ')}${more(total, shown.length)}`;
  };
  const lines = [`Take over the session ${quote(measured.session.title, LIMITS.title)} and continue its work here?`];

  const status = one('status');
  const question = one('question');
  const steps = one('steps');
  const instruction = one('instruction');
  const stale = Boolean(instruction) && instruction.afterStatus === true;
  if (question && stale) lines.push(`Before that last instruction it asked you: ${quote(question.text.text, LIMITS.text)}.`);
  else if (question) lines.push(`It is waiting for your answer: ${quote(question.text.text, LIMITS.text)}. I ask you that again after the takeover.`);
  if (status && status.text) lines.push(`Where it stands${stale ? ', written before that last instruction' : ''}: ${quote(status.text.text, LIMITS.text)}.`);
  if (steps && steps.open) lines.push(`Open, ${steps.open} of ${steps.total}: ${names(of('step'), LIMITS.step, steps.open)}.`);
  else if (steps) lines.push(`Its task list is done, all ${steps.total} ${plural(steps.total, 'step', 'steps')} of it.`);
  if (instruction) {
    const after = instruction.command ? ` After that came the command ${quote(instruction.command.text, LIMITS.name)}.` : '';
    const text = `${INSTRUCTION_LEADS[instruction.author]}${instruction.delivered === false ? ', which it has not received' : ''}: ${quote(instruction.text.text, LIMITS.text)}.${after}`;
    lines.splice(stale ? 1 : lines.length, 0, text);
  }
  if (plan.remaining === 'done') lines.push('By its own account nothing is left to do. I take over where it stands and wait for you here.');
  if (plan.remaining === 'unknown') lines.push('What is left to do there could not be told.');

  const repository = one('repository');
  const branch = one('branch');
  const route = one('route');
  const gone = Boolean(one('folder'));
  const sameFolder = route.path !== null;
  const activity = one('activity');
  const busy = activity.state === 'working' || activity.state === 'maybe-working';
  const own = holdsOwnWork(measured.branch);
  const beside = sameFolder ? 'side by side in the same folder' : `side by side${own ? ', and a file it is still writing can come along half-written' : ''}`;
  if (activity.state === 'working') lines.push(`The old session is still working: ${sentence(activity.reason.text)} Both would then work ${beside}. Please type nothing more in its window.`);
  else if (activity.state === 'maybe-working') lines.push(`Whether the old session still works could not be told: ${sentence(activity.reason.text)} If it does, both work ${beside}. Please type nothing more in its window.`);
  else if (activity.level !== 'FREE') lines.push(`The old session is still open: ${sentence(activity.reason.text)} Please type nothing more in its window.`);

  const kept = branch && branch.name ? quote(branch.name.text, LIMITS.name) : '';
  const startFrom = (lead, start) => {
    if (branch.exists === true) return `${lead}, so I continue from ${start}.`;
    if (branch.exists === false) return `${lead}, and its own branch ${kept} no longer exists. I first look for where its work went and continue from there. If I cannot find it, I ask you.`;
    return `${lead}. Whether its own branch ${kept} still exists could not be told, so I check that first.`;
  };
  if (gone && branch) lines.push(`${startFrom('Its folder is gone', 'its branch')} Uncommitted work that was only in that folder cannot come along.`);
  else if (gone) lines.push('Its folder is gone and no branch of it is known, so only its conversation is left to continue from. Work that was only in that folder cannot come along.');
  if (sameFolder && repository.verdict === 'empty') lines.push(`The repository in its folder ${quote(route.path.text, LIMITS.folder)} has no commit yet, so a separate worktree would have nothing to start from, and I continue in that folder itself.`);
  else if (sameFolder) lines.push(`Its folder ${quote(route.path.text, LIMITS.folder)} is in no git repository, so there is no separate worktree, and I continue in that folder itself.`);
  else if (repository && repository.verdict === 'other') lines.push('This session does not work in a checkout of its repository, so I have to continue from one.');
  else if (repository) lines.push('Whether this session works in a checkout of its repository could not be told, so I check that first.');
  const uncommitted = one('uncommitted');
  const changes = uncommitted ? `${uncommitted.count} uncommitted ${plural(uncommitted.count, 'change', 'changes')}` : '';
  const { checkedOut } = measured.branch;
  if (checkedOut === 'detached') {
    const left = kept ? `No branch is checked out in its folder, because it left its branch ${kept} itself` : 'No branch is checked out in its folder and none of its own is known';
    let more = '';
    if (leavesCommits(measured.branch)) more = branch.onlyOnBranch === null ? ' Whether its branch has commits that this commit lacks could not be told, so I look before I start.' : ` Its branch has ${branch.onlyOnBranch} ${plural(branch.onlyOnBranch, 'commit', 'commits')} that this commit lacks, so I look at ${plural(branch.onlyOnBranch, 'it', 'them')} before I start and leave none behind unsaid.`;
    lines.push(`${left}, so I continue from the commit ${branch.commit ? `\`${branch.commit}\` ` : ''}that folder stands on.${more}`);
  } else if (!gone && !sameFolder && !own) {
    let lead = 'Which branch its folder has checked out could not be told';
    if (checkedOut === 'other') lead = `Its folder now has the branch ${quote(branch.other.text, LIMITS.name)} checked out`;
    if (checkedOut === 'none') lead = 'Its folder has no branch checked out any more';
    const start = kept ? startFrom(lead, `its own branch ${kept}`) : `${lead}, and none of its own is known, so I look there first.`;
    lines.push(`${start}${uncommitted ? ` The ${changes} in that folder may belong to other work and ${plural(uncommitted.count, 'stays', 'stay')} there. Say so if ${plural(uncommitted.count, 'it is', 'they are')} its own.` : ''}`);
  }
  if (uncommitted && uncommitted.comesAlong) lines.push(`${changes} ${plural(uncommitted.count, 'comes', 'come')} along as a copy, new files included.`);
  if (hasNoCommit(measured.branch) && !sameFolder) lines.push(`Its branch ${kept} has no commit yet, so I start from the base branch and copy its files over by hand.`);
  const folderState = ({ path: folder, branch: checked, uncommitted: count }) => {
    const holds = count === null ? '' : count === 0 ? 'nothing uncommitted' : `${count} uncommitted ${plural(count, 'change', 'changes')}`;
    const state = [checked ? `the branch ${quote(checked.text, LIMITS.name)} checked out` : '', holds].filter(Boolean).join(' and ');
    return `${quote(folder.text, LIMITS.folder)}${state ? `, which has ${state}` : ''}.`;
  };
  const last = one('last-folder');
  if (last) lines.push(`Its last step ran in another folder, ${folderState(last)} I look there for its own work before I start.`);
  const start = one('start-folder');
  if (start) lines.push(`It started in another folder, ${folderState(start)}${start.uncommitted === null ? ' Whether it holds uncommitted changes could not be told.' : ''} I look there for work it left behind before I start.`);

  const chips = of('chip');
  const decidedChips = (decision) => chips.filter((chip) => chip.decision === decision);
  const allChips = measured.chips.measured ? measured.chips.chips : [];
  const proposals = allChips.filter((chip) => chip.proposal).length;
  if (proposals) lines.push(`Open suggestions that I make again here: ${names(decidedChips('propose'), LIMITS.name, proposals)}.`);
  if (allChips.length > proposals) lines.push(`Open suggestions that I only name to you: ${names(decidedChips('list'), LIMITS.name, allChips.length - proposals)}.`);

  const linked = of('linked');
  const decided = (decision) => linked.filter((entry) => entry.decision === decision);
  const linkedLine = (decision, lead, tail = '') => {
    const entries = decided(decision);
    if (entries.length) lines.push(`${lead}: ${names(entries, LIMITS.name, entries.length)}.${tail}`);
  };
  linkedLine('start', 'Linked sessions that start here with your yes', ' Name one if it should stay behind.');
  linkedLine('if-named', 'Linked sessions that I start only if you name them now');
  linkedLine('later', 'Linked sessions that I start only on a later message of yours');
  linkedLine('stays', 'Linked sessions that stay with the old one');
  const unlisted = source('linked').omitted;
  if (unlisted) lines.push(`${unlisted} more linked ${plural(unlisted, 'session is', 'sessions are')} not listed here and ${plural(unlisted, 'stays', 'stay')} with the old one.`);

  const reports = source('reports').state === 'read' ? measured.reports.total : 0;
  if (reports) lines.push(`${reports} unread ${plural(reports, 'report', 'reports')} of its linked sessions ${plural(reports, 'comes', 'come')} along.`);

  const runs = of('autopilot');
  for (const run of runs.slice(0, LIMITS.list)) {
    const pr = run.pullRequest ? ` with pull request #${run.pullRequest}` : '';
    const what = `Autopilot run \`${shownRunId(run.runId)}\`${pr} at \`${run.stage}\``;
    const settle = run.pullRequest && run.role === 'own' ? ' If that pull request is merged, the run ends by itself first.' : '';
    if (run.role === 'interrupted-move') lines.push(run.folder
      ? `${what}: its move was interrupted in the folder the old session started in, ${quote(run.folder.text, LIMITS.folder)}, so I finish that move before the old folder is moved or released.`
      : `${what}: its move was interrupted, so I finish that move before its folder is moved or released.`);
    else if (run.role === 'other-owner') lines.push(`${what} belongs to another session. I do not carry it over. Which session should drive it? If you say nothing about it, it stays as it is.`);
    else if (run.route === 'chain-running') lines.push(`${what} is still building in the old session.${settle} Should the old session finish that, or should I cancel the run? If you say nothing about it, I leave it to the old session.`);
    else if (run.route === 'moves-with-its-folder') lines.push(`${what} comes along only if you choose to move the old folder. Then I ask you once more before I adopt it, by default an hour after the last turn of the old session at the earliest.${settle} Otherwise it stays with the old session.`);
    else if (run.route === 'stays-in-its-folder') lines.push(`${what} stays in ${run.folder ? `the folder the old session started in, ${quote(run.folder.text, LIMITS.folder)},` : 'its folder'} and goes on only from a session that works there.${settle}`);
    else lines.push(`${what} stays with the old session.${settle}`);
  }
  const moreRuns = Math.max(0, runs.length - LIMITS.list) + source('autopilot').omitted;
  if (moreRuns) lines.push(`${moreRuns} more Autopilot ${plural(moreRuns, 'run is', 'runs are')} recorded there and not listed here. ${plural(moreRuns, 'It stays', 'They stay')} as ${plural(moreRuns, 'it is', 'they are')}.`);

  const blockers = of('blocker');
  const reasons = new Set();
  for (const blocker of blockers) {
    const [, why, remedy] = BLOCKERS[blocker.code] || UNKNOWN_BLOCKER;
    const where = blocker.paths.length ? ` (${blocker.paths.slice(0, 5).map((entry) => quote(entry.text, LIMITS.path)).join(', ')}${blocker.paths.length > 5 ? ' and more' : ''})` : '';
    const [lead, there] = blocker.inStartFolder ? ['The', 'in the folder the old session started in'] : [route.moveOffered ? 'Unless I move it here, the' : 'The', 'there'];
    reasons.add(`${lead} old folder stays protected for now, because ${why.replace('{there}', there)}${where}. ${remedy}`);
  }
  lines.push(...reasons);
  const ends = measured.release.alsoEnds.length;
  if (ends) {
    const shown = of('also-ends').slice(0, LIMITS.list);
    lines.push(`${ends} other ${plural(ends, 'session', 'sessions')} worked in the old folder and no longer ${plural(ends, 'runs', 'run')}: ${shown.map((entry) => (entry.sessionId ? `\`${entry.sessionId.slice(0, 8)}\`` : 'one without a usable id')).join(', ')}${more(ends, shown.length)}. I release the folder only once that work is carried over, or if you say now that it can stay behind.`);
  }

  const elsewhere = source('archive').reason !== null && source('archive').reason.code === 'other-worktree';
  const unread = plan.sources.filter((entry) => entry.state === 'unreadable' && !(entry.id === 'archive' && (elsewhere || source('release').state === 'unreadable')));
  const missing = new Map();
  for (const entry of unread) missing.set(entry.reason.text, [...(missing.get(entry.reason.text) || []), SOURCE_NAMES[entry.id]]);
  if (missing.size) lines.push(`Could not be read: ${[...missing].map(([reason, parts]) => `${parts.join(', ')} (${reason})`).join('; ')}.`);

  const record = one('record');
  if (record.written) lines.push('The takeover is recorded on this Mac with both sessions, accounts and folders, and every account here can read that. Say so if you do not want it.');
  else lines.push(`The takeover leaves no record, because ${record.reason.text}.`);

  const archive = one('archive');
  if (elsewhere) lines.push(`The record of Claude Desktop names another worktree for the old session, ${quote(archive.path.text, LIMITS.folder)}, and archiving the session deletes that one. I look into it before I say that you can archive.`);
  const ignored = archive && archive.ignored ? ` with ${archive.ignored} ignored ${plural(archive.ignored, 'path', 'paths')} in it` : '';
  let after = '';
  if (source('release').state === 'empty' && archive && !elsewhere && !last && !start && (!archive.deletesFolder || own)) {
    const waits = linked.some((entry) => entry.decision !== 'stays');
    if (activity.archived) after = archive.deletesFolder ? ` The old session is archived already, and removing it deletes its folder${ignored}.` : '';
    else after = ` ${waits ? 'Once its linked sessions are continued as well,' : 'Afterwards'} you can archive the old session${archive.deletesFolder ? `, which deletes its folder${ignored}` : ''}.`;
  }
  const options = [sameFolder
    ? { label: 'Take over in its folder', recommended: true, description: `I continue in the folder of the old session, where its files are.${after}` }
    : { label: 'Take over in a separate worktree', recommended: true, description: `I continue in a worktree of my own${gone ? '' : ' and leave the old folder as it is'}.${after}` }];
  if (route.moveOffered) {
    const nested = blockers.some((blocker) => blocker.code === 'nested-repositories') ? ', the repository inside it included' : '';
    const others = ends || blockers.some((blocker) => blocker.code === 'session-inside') ? ', and so does every other session that works or worked there' : '';
    const carries = checkedOut === 'detached' ? 'as it stands, on that commit, with everything in it' : 'with its branch and everything in it';
    options.push({ label: 'Move its folder here', recommended: false, description: `Its worktree moves into this checkout ${carries}${nested}. The old session loses its folder${others}.${busy ? ' What it still does there fails then.' : ''}` });
  }
  options.push({ label: 'Only read along', recommended: false, description: 'I take nothing over, record nothing and change nothing.' });
  return { header: 'Takeover', lines, options };
}
