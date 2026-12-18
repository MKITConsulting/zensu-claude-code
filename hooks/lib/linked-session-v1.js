'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { msysDrivePrefix } = require('./claude-path-v1.js');
const {
  DESKTOP_RECORD_MAX_BYTES,
  writableOnlyByCaller,
  anyOwnerOrMode,
  realDirectory,
  ownedDirectoryRefusal,
  readBoundedFile,
} = require('./desktop-store-read-v1.js');

const HOST_SESSION_RE = /^local_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const UNSAFE_PATH_RE = /[\0\t\r\n]/;
const CONTEXT_RECORD_MAX_BYTES = 1024 * 1024;
const CONTEXT_HOST = 'claude';
const GIT_TIMEOUT_MS = 3000;
const STORE_SEGMENTS = Object.freeze(['Claude', 'claude-code-sessions']);
const HUB_PROFILE_SEGMENTS = Object.freeze(['Library', 'Application Support', 'Zensu Session Hub', 'Claude-Profile']);
const EMPTY_FIELD = '-';
const PRIOR_SESSION_LIMIT = 8;
const KEY_SEPARATOR = ',';

const KINDS = Object.freeze({
  LINKED: 'linked',
  NONE: 'none',
  UNRESOLVED: 'unresolved',
});

const REPOSITORY = Object.freeze({
  SAME: 'same',
  FOREIGN: 'foreign',
  UNKNOWN: 'unknown',
});

const TURNS = Object.freeze({
  FIRST: 'first',
  LATER: 'later',
  FORK: 'fork',
});

const REASONS = Object.freeze({
  RESOLVED: 'resolved',
  NO_HOST_SESSION: 'no-host-session',
  MALFORMED_HOST_SESSION: 'malformed-host-session',
  MALFORMED_ACCOUNT: 'malformed-account',
  NO_SESSION_ID: 'no-session-id',
  NO_SESSION_STORE: 'no-session-store',
  OWN_RECORD_MISSING: 'own-record-missing',
  OWN_RECORD_AMBIGUOUS: 'own-record-ambiguous',
  OWN_RECORD_UNREADABLE: 'own-record-unreadable',
  OWN_RECORD_REFUSED: 'own-record-refused',
  OWN_RECORD_MISMATCH: 'own-record-mismatch',
  CLI_SESSION_MISMATCH: 'cli-session-mismatch',
  NOT_LINKED: 'not-linked',
  MALFORMED_PARENT: 'malformed-parent',
  PARENT_RECORD_UNAVAILABLE: 'parent-record-unavailable',
  PARENT_SESSION_UNKNOWN: 'parent-session-unknown',
  RECORDS_UNAVAILABLE: 'records-unavailable',
  PARENT_CONTEXT_UNAVAILABLE: 'parent-context-unavailable',
  PARENT_ROOT_UNAVAILABLE: 'parent-root-unavailable',
  RESOLVER_FAILED: 'resolver-failed',
});

const STORE_SOURCES = Object.freeze({
  OVERRIDE: 'override',
  NAMED: 'named',
  DEFAULT: 'default',
  HUB_PROFILE: 'hub-profile',
});

const STORE_STATES = Object.freeze({
  NO_FOLDER: 'no-folder',
  REFUSED: 'refused',
  SAME_FOLDER: 'same-folder',
  NO_RECORD: 'no-record',
  HOLDS_RECORD: 'holds-record',
});

const STORE_FOLDERS = Object.freeze({
  STORE: 'store',
  ACCOUNT: 'account',
  ORGANIZATION: 'organization',
});

function verdict(kind, reason, extra = {}) {
  return Object.freeze({
    kind,
    reason,
    parentRoot: extra.parentRoot || null,
    parentKey: extra.parentKey || null,
    repository: extra.repository || null,
    turn: extra.turn || null,
    previousKeys: keyList(extra.previousKeys),
    parentPreviousKeys: keyList(extra.parentPreviousKeys),
  });
}

function keyList(keys) {
  return Array.isArray(keys) && keys.length ? Object.freeze(keys.slice()) : null;
}

function earlierSessionIds(record, currentId) {
  const prior = record.priorCliSessionIds;
  if (!Array.isArray(prior)) return [];
  const ids = [];
  for (const id of prior.slice(-PRIOR_SESSION_LIMIT)) {
    if (typeof id === 'string' && UUID_RE.test(id) && id !== currentId && !ids.includes(id)) ids.push(id);
  }
  return ids;
}

function turnOf(record) {
  const completed = record.completedTurns;
  return completed === undefined || completed === null || completed === 0 ? TURNS.FIRST : TURNS.LATER;
}

function isUserFork(record, spawnedFrom, parentSession) {
  if (spawnedFrom.userFork === true) return true;
  const source = record.forkedFromSessionId;
  return typeof source === 'string' && HOST_SESSION_RE.test(source)
    && source !== parentSession && source !== record.sessionId;
}

function forkSourceIds(directory, record, parentSession) {
  const source = record.forkedFromSessionId;
  if (typeof source !== 'string' || !HOST_SESSION_RE.test(source) || source === record.sessionId
    || source === parentSession) {
    return [];
  }
  const forked = readDesktopRecord(directory, source);
  if (forked.state !== 'read' || forked.record.sessionId !== source) return null;
  const cli = forked.record.cliSessionId;
  if (typeof cli !== 'string' || !UUID_RE.test(cli)) return null;
  return [cli, ...earlierSessionIds(forked.record, cli)];
}

function absoluteStore(value, platform) {
  const store = msysDrivePrefix(value, platform);
  const flavor = platform === 'win32' ? path.win32 : path;
  return flavor.isAbsolute(store) ? flavor.resolve(store) : null;
}

function namedStores(platform, env) {
  if (typeof env.ZENSU_CCD_EXTRA_STORES !== 'string') return [];
  return env.ZENSU_CCD_EXTRA_STORES.split(platform === 'win32' ? ';' : ':')
    .map((entry) => entry.trim())
    .filter((entry) => entry !== '')
    .map((entry) => absoluteStore(entry, platform))
    .filter(Boolean);
}

function hubProfileStores(platform, home) {
  if (platform !== 'darwin' || !home || !path.isAbsolute(home)) return [];
  const profiles = path.join(home, ...HUB_PROFILE_SEGMENTS);
  let names;
  try {
    names = fs.readdirSync(profiles);
  } catch (_) {
    return [];
  }
  return names.filter((name) => UUID_RE.test(name)).sort()
    .map((name) => path.join(profiles, name, STORE_SEGMENTS[STORE_SEGMENTS.length - 1]));
}

function storeOverride(env) {
  return typeof env.ZENSU_CCD_STORE === 'string' ? env.ZENSU_CCD_STORE.trim() : '';
}

function taggedStoreCandidates(platform, env) {
  const override = storeOverride(env);
  if (override !== '') {
    const store = absoluteStore(override, platform);
    return store ? [{ store, source: STORE_SOURCES.OVERRIDE }] : [];
  }
  const home = typeof env.HOME === 'string' && env.HOME !== '' ? env.HOME : '';
  const bases = [];
  if (platform === 'darwin') {
    if (home) bases.push(path.join(home, 'Library', 'Application Support'));
  } else if (platform === 'win32') {
    for (const name of ['APPDATA', 'LOCALAPPDATA']) {
      if (typeof env[name] === 'string' && env[name].trim() !== '') bases.push(env[name].trim());
    }
  } else {
    if (typeof env.XDG_CONFIG_HOME === 'string' && env.XDG_CONFIG_HOME.trim() !== '') {
      bases.push(env.XDG_CONFIG_HOME.trim());
    }
    if (home) bases.push(path.join(home, '.config'));
  }
  const defaults = bases.filter((base) => path.isAbsolute(base)).map((base) => path.join(base, ...STORE_SEGMENTS));
  const tagged = [
    ...namedStores(platform, env).map((store) => ({ store, source: STORE_SOURCES.NAMED })),
    ...defaults.map((store) => ({ store, source: STORE_SOURCES.DEFAULT })),
    ...hubProfileStores(platform, home).map((store) => ({ store, source: STORE_SOURCES.HUB_PROFILE })),
  ];
  const seen = new Set();
  return tagged.filter((candidate) => {
    if (seen.has(candidate.store)) return false;
    seen.add(candidate.store);
    return true;
  });
}

function storeCandidates(platform, env) {
  return taggedStoreCandidates(platform, env).map((candidate) => candidate.store);
}

function realFolder(directory) {
  try {
    return fs.realpathSync.native(directory);
  } catch (_) {
    return path.resolve(directory);
  }
}

function storeFolderState(directory) {
  try {
    fs.lstatSync(directory);
  } catch (error) {
    if (error && (error.code === 'ENOENT' || error.code === 'ENOTDIR')) return { state: STORE_STATES.NO_FOLDER };
  }
  return { state: STORE_STATES.REFUSED, cause: ownedDirectoryRefusal(directory) || 'uninspectable' };
}

function searchStores(platform, env, account, organization, hostSession, detail) {
  const seen = new Map();
  const directories = [];
  const stores = detail ? [] : null;
  const searched = [];
  for (const candidate of taggedStoreCandidates(platform, env)) {
    const store = candidate.store;
    const accountDir = path.join(store, account);
    const organizationDir = path.join(accountDir, organization);
    const folders = [
      [store, STORE_FOLDERS.STORE],
      [accountDir, STORE_FOLDERS.ACCOUNT],
      [organizationDir, STORE_FOLDERS.ORGANIZATION],
    ];
    const failed = folders.find(([directory]) => !realDirectory(directory, writableOnlyByCaller));
    if (failed !== undefined) {
      if (stores) stores.push(Object.assign({ store, source: candidate.source, folder: failed[1] }, storeFolderState(failed[0])));
      continue;
    }
    const real = realFolder(organizationDir);
    if (seen.has(real)) {
      if (stores) stores.push({ store, source: candidate.source, state: STORE_STATES.SAME_FOLDER, sameAs: seen.get(real) });
      continue;
    }
    seen.set(real, store);
    directories.push(organizationDir);
    if (stores) {
      const entry = { store, source: candidate.source, state: STORE_STATES.NO_RECORD };
      stores.push(entry);
      searched.push({ directory: organizationDir, entry });
    }
  }
  const holding = directories.filter((directory) => holdsRecord(directory, hostSession));
  for (const { directory, entry } of searched) {
    if (holding.includes(directory)) entry.state = STORE_STATES.HOLDS_RECORD;
  }
  return { directories, holding, stores, override: storeOverride(env) !== '' };
}

function holdsRecord(directory, hostSession) {
  try {
    fs.lstatSync(path.join(directory, `${hostSession}.json`));
    return true;
  } catch (error) {
    return !(error && (error.code === 'ENOENT' || error.code === 'ENOTDIR'));
  }
}

function parseObject(text) {
  try {
    const value = JSON.parse(text);
    return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch (_) {
    return null;
  }
}

function readDesktopRecord(directory, hostSession) {
  const file = readBoundedFile(path.join(directory, `${hostSession}.json`), DESKTOP_RECORD_MAX_BYTES);
  if (file.state === 'changing') return { state: 'unreadable' };
  if (file.state !== 'read') return file;
  const record = parseObject(file.text);
  return record ? { state: 'read', record } : { state: 'unreadable' };
}

function gitEnvironment(env) {
  const out = {};
  for (const [name, value] of Object.entries(env)) {
    if (!name.startsWith('GIT_')) out[name] = value;
  }
  return out;
}

function gitCommonDirectory(root, env, run) {
  try {
    const out = run('git', ['--no-optional-locks', '-C', root, 'rev-parse', '--path-format=absolute', '--git-common-dir'], {
      env: gitEnvironment(env),
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
      timeout: GIT_TIMEOUT_MS,
    });
    const value = String(out).trim();
    if (value === '' || !path.isAbsolute(value) || UNSAFE_PATH_RE.test(value)) return null;
    return fs.realpathSync.native(value);
  } catch (_) {
    return null;
  }
}

function compareRepositories(ownRoot, parentRoot, env, run) {
  if (typeof ownRoot !== 'string' || !path.isAbsolute(ownRoot)) return REPOSITORY.UNKNOWN;
  const own = gitCommonDirectory(ownRoot, env, run);
  const parent = gitCommonDirectory(parentRoot, env, run);
  if (!own || !parent) return REPOSITORY.UNKNOWN;
  return own === parent ? REPOSITORY.SAME : REPOSITORY.FOREIGN;
}

function contextExpectation(sessionId, deps) {
  return {
    key: deps.sessionKey(sessionId),
    hash: deps.sessionIdHash(sessionId),
    schema: deps.contextSchema(),
    host: CONTEXT_HOST,
  };
}

function readContextRoot(pluginData, expected, deps) {
  let recordsDirectory;
  try {
    recordsDirectory = deps.recordsDirectory(pluginData);
  } catch (_) {
    return { reason: REASONS.RECORDS_UNAVAILABLE };
  }
  const file = readBoundedFile(path.join(recordsDirectory, `${expected.key}.json`), CONTEXT_RECORD_MAX_BYTES);
  if (file.state !== 'read') return { reason: REASONS.PARENT_CONTEXT_UNAVAILABLE };
  const context = parseObject(file.text);
  if (
    !context
    || context.schema !== expected.schema.name
    || context.schema_version !== expected.schema.version
    || context.host !== expected.host
    || context.session_id_hash !== expected.hash
  ) {
    return { reason: REASONS.PARENT_CONTEXT_UNAVAILABLE };
  }
  const createdAt = typeof context.created_at === 'string' ? Date.parse(context.created_at) : NaN;
  const root = context.project_root;
  if (typeof root !== 'string' || !path.isAbsolute(root) || UNSAFE_PATH_RE.test(root)) {
    return { reason: REASONS.PARENT_CONTEXT_UNAVAILABLE, createdAt };
  }
  try {
    if (!realDirectory(root, anyOwnerOrMode) || fs.realpathSync.native(root) !== root) {
      return { reason: REASONS.PARENT_ROOT_UNAVAILABLE, createdAt };
    }
  } catch (_) {
    return { reason: REASONS.PARENT_ROOT_UNAVAILABLE, createdAt };
  }
  return { root, createdAt };
}

function canonicalRoot(value, platform) {
  const root = msysDrivePrefix(value, platform);
  if (typeof root !== 'string' || root === '' || !path.isAbsolute(root)) return null;
  try {
    return fs.realpathSync.native(root);
  } catch (_) {
    return null;
  }
}

function previousSessionKeys(ids, excluded, root, pluginData, deps) {
  if (!root || excluded === null) return [];
  const records = [];
  for (const id of ids) {
    if (excluded.includes(id)) continue;
    let expected;
    try {
      expected = contextExpectation(id, deps);
    } catch (_) {
      continue;
    }
    const context = readContextRoot(pluginData, expected, deps);
    if (!Number.isFinite(context.createdAt)) continue;
    records.push({ key: expected.key, root: context.root, createdAt: context.createdAt, order: records.length });
  }
  records.sort((a, b) => b.createdAt - a.createdAt || b.order - a.order);
  const keys = [];
  for (const record of records) {
    if (record.root !== root) break;
    keys.push(record.key);
  }
  return keys;
}

function excludedIds(...groups) {
  return groups.includes(null) ? null : [].concat(...groups);
}

function controlCore() {
  return require('./session-control-core-v1.js');
}

function defaultDeps() {
  return {
    sessionKey: (value) => controlCore().sessionKey(value),
    sessionIdHash: (value) => controlCore().sessionIdHash(value),
    contextSchema: () => ({ name: controlCore().SCHEMA, version: controlCore().SCHEMA_VERSION }),
    recordsDirectory: (pluginData) => {
      const binder = require('./claude-hook-session-v1.js');
      return binder.privateRecordsDirectory(binder.canonicalDirectory(pluginData, 'CLAUDE_PLUGIN_DATA', true));
    },
    run: execFileSync,
  };
}

function resolveLinkedSession(input = {}) {
  const detail = input.detail === true ? { stores: [], override: false, ownStore: null, parentSession: null } : null;
  const result = resolveVerdict(input, detail);
  if (!detail) return result;
  return Object.freeze(Object.assign({}, result, {
    stores: Object.freeze(detail.stores.map((entry) => Object.freeze(entry))),
    override: detail.override,
    ownStore: detail.ownStore,
    parentSession: detail.parentSession,
  }));
}

function resolveVerdict(input, detail) {
  const env = input.env || process.env;
  const platform = input.platform || process.platform;
  const deps = Object.assign(defaultDeps(), input.deps || {});
  const hostSession = env.CLAUDE_CODE_HOST_SESSION_ID;
  if (typeof hostSession !== 'string' || hostSession === '') return verdict(KINDS.NONE, REASONS.NO_HOST_SESSION);
  if (!HOST_SESSION_RE.test(hostSession)) return verdict(KINDS.NONE, REASONS.MALFORMED_HOST_SESSION);
  const account = env.CLAUDE_CODE_ACCOUNT_UUID;
  const organization = env.CLAUDE_CODE_ORGANIZATION_UUID;
  if (!UUID_RE.test(String(account || '')) || !UUID_RE.test(String(organization || ''))) {
    return verdict(KINDS.NONE, REASONS.MALFORMED_ACCOUNT);
  }
  const sessionId = input.sessionId;
  if (typeof sessionId !== 'string' || sessionId === '') return verdict(KINDS.NONE, REASONS.NO_SESSION_ID);
  const search = searchStores(platform, env, account, organization, hostSession, detail !== null);
  if (detail) {
    detail.stores = search.stores;
    detail.override = search.override;
  }
  if (!search.directories.length) return verdict(KINDS.NONE, REASONS.NO_SESSION_STORE);
  if (search.holding.length > 1) return verdict(KINDS.NONE, REASONS.OWN_RECORD_AMBIGUOUS);
  if (!search.holding.length) return verdict(KINDS.UNRESOLVED, REASONS.OWN_RECORD_MISSING);
  const directory = search.holding[0];
  if (detail) detail.ownStore = path.dirname(path.dirname(directory));

  const own = readDesktopRecord(directory, hostSession);
  if (own.state === 'missing' || own.state === 'unreadable') return verdict(KINDS.UNRESOLVED, REASONS.OWN_RECORD_UNREADABLE);
  if (own.state !== 'read') return verdict(KINDS.NONE, REASONS.OWN_RECORD_REFUSED);
  if (own.record.sessionId !== hostSession) return verdict(KINDS.NONE, REASONS.OWN_RECORD_MISMATCH);
  const ownCli = own.record.cliSessionId;
  if (ownCli !== undefined && ownCli !== null && ownCli !== sessionId) {
    return verdict(KINDS.UNRESOLVED, REASONS.CLI_SESSION_MISMATCH);
  }
  const earlier = ownCli === sessionId ? earlierSessionIds(own.record, sessionId) : [];
  const ownRoot = earlier.length ? canonicalRoot(input.projectRoot, platform) : null;
  const spawnedFrom = own.record.spawnedFrom;
  if (!spawnedFrom || typeof spawnedFrom !== 'object' || Array.isArray(spawnedFrom)) {
    const sources = earlier.length ? forkSourceIds(directory, own.record, null) : [];
    return verdict(KINDS.NONE, REASONS.NOT_LINKED, {
      previousKeys: previousSessionKeys(earlier, excludedIds([sessionId], sources), ownRoot, input.pluginData, deps),
    });
  }
  const parentSession = spawnedFrom.sessionId;
  if (typeof parentSession !== 'string' || !HOST_SESSION_RE.test(parentSession) || parentSession === hostSession) {
    return verdict(KINDS.NONE, REASONS.MALFORMED_PARENT);
  }
  if (detail) detail.parentSession = parentSession;
  const turn = isUserFork(own.record, spawnedFrom, parentSession) ? TURNS.FORK : turnOf(own.record);

  const parent = readDesktopRecord(directory, parentSession);
  if (parent.state !== 'read' || parent.record.sessionId !== parentSession) {
    return verdict(KINDS.LINKED, REASONS.PARENT_RECORD_UNAVAILABLE, { turn });
  }
  const parentCli = parent.record.cliSessionId;
  if (typeof parentCli !== 'string' || !UUID_RE.test(parentCli)) {
    return verdict(KINDS.LINKED, REASONS.PARENT_SESSION_UNKNOWN, { turn });
  }
  let expected;
  try {
    expected = contextExpectation(parentCli, deps);
  } catch (_) {
    return verdict(KINDS.LINKED, REASONS.PARENT_SESSION_UNKNOWN, { turn });
  }
  const parentEarlier = earlierSessionIds(parent.record, parentCli);
  const sources = earlier.length || parentEarlier.length ? forkSourceIds(directory, own.record, parentSession) : [];
  const previousKeys = previousSessionKeys(earlier, excludedIds([sessionId, parentCli], parentEarlier, sources),
    ownRoot, input.pluginData, deps);
  const parentRoot = readContextRoot(input.pluginData, expected, deps);
  if (!parentRoot.root) return verdict(KINDS.LINKED, parentRoot.reason, { turn, previousKeys });
  const repository = compareRepositories(input.projectRoot, parentRoot.root, env, deps.run);
  return verdict(KINDS.LINKED, REASONS.RESOLVED, {
    parentRoot: parentRoot.root,
    parentKey: expected.key,
    repository,
    turn,
    previousKeys,
    parentPreviousKeys: previousSessionKeys(parentEarlier, excludedIds([parentCli, sessionId], earlier, sources),
      parentRoot.root, input.pluginData, deps),
  });
}

function renderVerdict(result) {
  return [
    result.kind,
    result.reason,
    result.parentRoot || EMPTY_FIELD,
    result.parentKey || EMPTY_FIELD,
    result.repository || EMPTY_FIELD,
    result.turn || EMPTY_FIELD,
    keyField(result.previousKeys),
    keyField(result.parentPreviousKeys),
  ].join('\t');
}

function keyField(keys) {
  return Array.isArray(keys) && keys.length ? keys.join(KEY_SEPARATOR) : EMPTY_FIELD;
}

function main() {
  let result;
  try {
    result = resolveLinkedSession({
      env: process.env,
      sessionId: process.env.ZENSU_LINKED_SESSION_ID,
      projectRoot: process.env.ZENSU_LINKED_PROJECT_ROOT,
      pluginData: process.env.CLAUDE_PLUGIN_DATA,
    });
  } catch (_) {
    result = verdict(KINDS.NONE, REASONS.RESOLVER_FAILED);
  }
  process.stdout.write(`${renderVerdict(result)}\n`);
}

if (require.main === module) main();

module.exports = {
  KINDS,
  REPOSITORY,
  REASONS,
  TURNS,
  STORE_SOURCES,
  STORE_STATES,
  STORE_FOLDERS,
  HOST_SESSION_RE,
  DESKTOP_RECORD_MAX_BYTES,
  CONTEXT_RECORD_MAX_BYTES,
  storeCandidates,
  isUserFork,
  resolveLinkedSession,
  renderVerdict,
};
