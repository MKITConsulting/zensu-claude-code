'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const test = require('node:test');

const SCRIPT = path.resolve(__dirname, '../../skills/ghost-scan/scripts/ghost-scan-lists.js');
const SCAN = '34988af8-a33d-4d31-b1b8-248f090bc94e';
const OTHER_SCAN = '3b9dfc64-ca9b-4ea8-91ad-0635f6922b38';
const uuid = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

function directory(t, files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ghost-scan-lists-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const [name, value] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), typeof value === 'string' ? value : JSON.stringify(value));
  }
  return dir;
}

function run(...args) {
  const result = spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8' });
  assert.ifError(result.error);
  return { status: result.status, out: result.stdout, err: result.stderr, lines: result.stdout.split('\n') };
}

const REPO = {
  'src/auth/session.ts': 'export function session() {}\n',
  'src/billing/invoice.ts': 'import { session } from "../auth/session";\nexport const bill = () => session();\n',
  'src/reports/export.ts': 'import { bill } from "../billing/invoice";\n',
};
const entry = (dependentSlug, prerequisiteSlug, more = {}) => ({
  dependentSlug, prerequisiteSlug, kind: 'requires', confidenceScore: 0.9, evidence: 'src/billing/invoice.ts:1 imports the session', ...more,
});
const feature = (n, slug, more = {}) => ({ id: uuid(n), slug, lifecycle: 'active', parent_feature_id: null, ...more });
const envelope = (data) => ({ data, total: data.length, page: 1, perPage: data.length });

function checked(t, dependencies, { candidates = ['auth', 'billing', 'reports'], features = [], known = [], repo = REPO, repos } = {}) {
  const dir = directory(t, { 'dependencies.json': dependencies, 'candidates.json': candidates, 'features.json': envelope(features), 'known.json': envelope(known) });
  const roots = (repos || [repo]).map((files) => directory(t, files));
  return run('check', '--dir', dir, ...roots.flatMap((root) => ['--repo', root]));
}

const candidate = (n, slug, more = {}) => ({
  id: uuid(n), ghost_scan_id: SCAN, candidate_slug: slug, candidate_title: slug.toUpperCase(), component_slug: 'core', security_classification: null,
  detected_source_files: ['a', 'b'], detected_test_files: ['c'], detected_doc_files: [], review_status: 'approved', created_feature_id: null, ...more,
});
const dependency = (n, dependent, prerequisite, more = {}) => ({
  id: uuid(n), ghost_scan_id: SCAN, dependent_slug: dependent, prerequisite_slug: prerequisite, kind: 'requires', confidence_score: 0.9,
  evidence: 'src/billing/invoice.ts:1 imports the session', review_status: 'approved', apply_action: null, ...more,
});
const scan = (candidates, dependencies, features = []) => ({ 'candidates.json': candidates, 'dependencies.json': envelope(dependencies), 'features.json': envelope(features) });
const FEATURE_HEAD = '| # | Slug | Title | Feature | Component | Classification | Description | Source | Tests | Docs |';

test('check prints every entry with the source line its evidence names and passes a sound list', (t) => {
  const result = checked(t, [
    entry('billing', 'auth'),
    entry('reports', 'billing', { kind: 'uses', confidenceScore: 0.5, evidence: 'src/reports/export.ts:1 reads invoices' }),
  ]);
  assert.equal(result.status, 0, result.out + result.err);
  assert.match(result.out, /^\| 0 \| billing \| requires \| auth \| 0\.9 \| src\/billing\/invoice\.ts:1 \| import \{ session \} from "\.\.\/auth\/session"; \|$/m);
  assert.match(result.out, /^\| 1 \| reports \| uses \| billing \| 0\.5 \| src\/reports\/export\.ts:1 \| import \{ bill \} from "\.\.\/billing\/invoice"; \|$/m);
  assert.match(result.out, /^CHECKED 2 dependencies: 1 requires, 1 uses$/m);
  assert.doesNotMatch(result.out, /ERROR|WARNING/);
});

test('check names every broken entry by its position from 0 and fails', (t) => {
  const cases = [
    [{ ...entry('billing', 'auth'), dependentSlug: ' ' }, 'dependentSlug is missing'],
    [entry('billing', 'auth', { prerequisiteSlug: undefined }), 'prerequisiteSlug is missing'],
    [entry('billing', 'auth', { kind: undefined }), 'kind must be requires or uses'],
    [entry('billing', 'auth', { kind: 'needs' }), 'kind must be requires or uses'],
    [entry('billing', 'auth', { confidenceScore: undefined }), 'confidenceScore must be a number from 0 to 1'],
    [entry('billing', 'auth', { confidenceScore: 1.1 }), 'confidenceScore must be a number from 0 to 1'],
    [entry('billing', 'auth', { evidence: '' }), 'evidence is missing'],
    [entry('billing', 'auth', { evidence: `src/billing/invoice.ts:1 ${'\u00e9'.repeat(1976)}` }), 'evidence holds 2001 characters, at most 2000 are allowed'],
    [entry('billing', 'auth', { evidence: 'imports the session' }), 'billing requires auth: evidence must start with <file>:<line>, the file relative to the repository root'],
    [entry('billing', 'auth', { evidence: 'src/billing/gone.ts:1' }), 'billing requires auth: evidence names src/billing/gone.ts, which is no file in the repository'],
    [entry('billing', 'auth', { evidence: 'src/billing/invoice.ts:3' }), 'billing requires auth: evidence names line 3 of src/billing/invoice.ts, which has 2 lines'],
    [entry('billing', 'auth', { evidence: '/home/someone/shop/src/a.ts:1' }), 'billing requires auth: evidence names the absolute path /home/someone/shop/src/a.ts; name the file relative to the repository root'],
    [entry('billing', 'auth', { evidence: '~/shop/src/a.ts:1' }), 'billing requires auth: evidence names the absolute path ~/shop/src/a.ts; name the file relative to the repository root'],
    [entry('billing', 'ghost'), 'ghost is neither a candidate of this scan nor a feature the product lists'],
    [entry('billing', 'auth', { evidence: 'src/auth:1' }), 'billing requires auth: evidence names src/auth, which is no file in the repository'],
    [entry('billing', 'Billing'), 'billing cannot depend on itself'],
    ['text', 'is no object'],
  ];
  for (const [broken, message] of cases) {
    const result = checked(t, [entry('reports', 'auth'), broken]);
    assert.equal(result.status, 1, message);
    assert.equal(result.lines[0], `ERROR dependency 1: ${message}`, result.out);
    assert.match(result.out, /^REFUSED fix every ERROR above \(1\) before you send the scan$/m);
  }
  const longest = checked(t, [entry('billing', 'auth', { evidence: `src/billing/invoice.ts:1 ${'\u00e9'.repeat(1975)}` })]);
  assert.equal(longest.status, 0, longest.out);
});

test('check never reads a file outside the repository', (t) => {
  const outside = directory(t, { 'secret.txt': 'outside text\n' });
  const root = directory(t, REPO);
  const relative = path.relative(fs.realpathSync(root), path.join(fs.realpathSync(outside), 'secret.txt')).split(path.sep).join('/');
  const dir = directory(t, { 'dependencies.json': [entry('billing', 'auth', { evidence: `${relative}:1` })], 'candidates.json': ['auth', 'billing'], 'features.json': envelope([]), 'known.json': envelope([]) });
  const result = run('check', '--dir', dir, '--repo', root);
  assert.equal(result.status, 1);
  assert.doesNotMatch(result.out, /outside text/);
});

test('check refuses a pair it has already, whatever the kind or the letter case', (t) => {
  const result = checked(t, [entry('billing', 'auth'), entry('Billing', 'AUTH', { kind: 'uses' })]);
  assert.equal(result.status, 1);
  assert.ok(result.lines.includes('ERROR dependency 1: Billing uses AUTH repeats dependency 0; keep one entry per pair'), result.out);
});

test('check takes every feature the product has, except an archived or removed one and a parent with its own sub-feature', (t) => {
  const features = [
    feature(1, 'auth'), feature(2, 'legacy', { lifecycle: 'archived' }), feature(3, 'auth-sso', { parent_feature_id: uuid(1) }),
    feature(4, 'mail', { lifecycle: 'deprecated' }), feature(5, 'search', { lifecycle: undefined }), feature(6, 'chat', { lifecycle: 'removed' }),
  ];
  const options = { candidates: ['billing'], features };
  const sound = checked(t, [entry('billing', 'auth'), entry('billing', 'mail'), entry('billing', 'search')], options);
  assert.equal(sound.status, 0, sound.out);
  const result = checked(t, [entry('billing', 'legacy'), entry('auth-sso', 'auth'), entry('auth', 'auth-sso'), entry('billing', 'chat')], options);
  assert.equal(result.status, 1);
  assert.ok(result.lines.includes('ERROR dependency 0: legacy is neither a candidate of this scan nor a feature the product lists'), result.out);
  assert.ok(result.lines.includes('ERROR dependency 1: auth-sso requires auth links a feature and its own sub-feature, which is no dependency'), result.out);
  assert.ok(result.lines.includes('ERROR dependency 2: auth requires auth-sso links a feature and its own sub-feature, which is no dependency'), result.out);
  assert.ok(result.lines.includes('ERROR dependency 3: chat is neither a candidate of this scan nor a feature the product lists'), result.out);
});

test('check blames the least certain entry of a requires cycle, also through what the product has, and lets uses close one', (t) => {
  const weak = entry('auth', 'reports', { confidenceScore: 0.3 });
  const chain = [weak, entry('billing', 'auth'), entry('reports', 'billing')];
  const cycle = checked(t, chain);
  assert.equal(cycle.status, 1);
  assert.deepEqual(cycle.lines.filter((line) => line.startsWith('ERROR')), ['ERROR dependency 0: closes a cycle: auth requires reports requires billing requires auth']);
  assert.equal(checked(t, [{ ...weak, kind: 'uses' }, ...chain.slice(1)]).status, 0);
  const known = [{ kind: 'requires', dependent: { slug: 'auth' }, prerequisite: { slug: 'billing' } }];
  const stored = checked(t, [entry('billing', 'auth')], { known });
  assert.equal(stored.status, 1);
  assert.ok(stored.lines.includes('ERROR dependency 0: closes a cycle: billing requires auth requires billing'), stored.out);
  assert.equal(checked(t, [entry('billing', 'auth')], { known: [{ ...known[0], kind: 'uses' }] }).status, 0);
});

test('check warns about a pair the product has and about a hub without refusing them', (t) => {
  const known = [{ kind: 'uses', dependent: { slug: 'billing' }, prerequisite: { slug: 'auth' } }];
  const pair = checked(t, [entry('billing', 'auth')], { known });
  assert.equal(pair.status, 0);
  assert.ok(pair.lines.includes('WARNING dependency 0: the product has billing uses auth already, this entry says requires; leave it out'), pair.out);
  const names = ['a', 'b', 'c', 'd', 'e'];
  const hub = checked(t, names.map((name) => entry(name, 'core')), { candidates: [...names, 'core', 'x', 'y', 'z'] });
  assert.equal(hub.status, 0);
  assert.ok(hub.lines.includes('WARNING 5 of 9 features depend on core; keep only those that call its capability themselves, not through shared code'), hub.out);
  const fewer = checked(t, names.map((name) => entry(name, 'core')), { candidates: [...names, 'core', 'w', 'x', 'y', 'z'] });
  assert.doesNotMatch(fewer.out, /WARNING/);
  const stored = (...slugs) => ({ candidates: [], features: slugs.map((slug, n) => feature(n + 1, slug)) });
  const toCore = names.map((name) => entry(name, 'core'));
  assert.match(checked(t, toCore, stored(...names, 'core', 'x', 'y', 'z')).out, /^WARNING 5 of 9 features depend on core;/m);
  assert.doesNotMatch(checked(t, toCore, stored(...names, 'core', 'w', 'x', 'y', 'z')).out, /WARNING/);
});

test('check warns about evidence that names a home directory and leaves a route alone', (t) => {
  for (const place of ['/Users/someone/shop/src/auth/session.ts', '(/home/someone/shop/a.ts)', 'file:///Users/someone/a.ts', 'C:\\Users\\someone\\a.ts', 'd:/Users/someone/a.ts']) {
    const result = checked(t, [entry('billing', 'auth', { evidence: `src/billing/invoice.ts:1 loads ${place}` })]);
    assert.equal(result.status, 0, result.out);
    assert.equal(result.lines[0], 'WARNING dependency 0: billing requires auth: evidence seems to name a path of this computer; write it relative to the repository root, because the evidence becomes a note in Zensu', place);
  }
  for (const route of ['/users/42/orders', '/api/home/feed', 'src/home/index/a.ts', '~/auth/session']) {
    const result = checked(t, [entry('billing', 'auth', { evidence: `src/billing/invoice.ts:1 calls ${route}` })]);
    assert.equal(result.status, 0, result.out);
    assert.doesNotMatch(result.out, /WARNING/, route);
  }
});

test('check holds the limits of 1000 dependencies and 1 MiB for the whole request', (t) => {
  const many = Array.from({ length: 1001 }, (unused, n) => `f${n}`);
  const over = checked(t, many.map((name) => entry(name, 'core', { kind: 'uses' })), { candidates: [...many, 'core'] });
  assert.equal(over.status, 1);
  assert.ok(over.lines.includes('ERROR 1001 dependencies, at most 1000 fit into one scan'), over.out.slice(-400));
  const full = many.slice(0, 1000);
  assert.equal(checked(t, full.map((name) => entry(name, 'core', { kind: 'uses' })), { candidates: [...full, 'core'] }).status, 0);
  const heavy = checked(t, full.slice(0, 600).map((name) => entry(name, 'core', { kind: 'uses', evidence: `src/billing/invoice.ts:1 ${'x'.repeat(1900)}` })), { candidates: [...full, 'core'] });
  assert.equal(heavy.status, 1);
  assert.match(heavy.out, /^ERROR candidates\.json and dependencies\.json alone take [0-9]+ bytes, the whole request may take 1048576$/m);
});

test('check looks a file up in every repository it is given', (t) => {
  const entries = [entry('billing', 'auth', { evidence: 'web/api.ts:2 calls the login route' })];
  const repos = [REPO, { 'web/api.ts': 'const a = 1;\nfetch("/login");\n' }];
  assert.equal(checked(t, entries, { repos: [REPO] }).status, 1);
  const result = checked(t, entries, { repos });
  assert.equal(result.status, 0, result.out);
  assert.match(result.out, /\| web\/api\.ts:2 \| fetch\("\/login"\); \|/);
  const both = checked(t, entries, { repos: [{ 'web/api.ts': 'one\n  two\n' }, { 'web/api.ts': 'short\n' }, repos[1]] });
  assert.equal(both.status, 0, both.out);
  assert.match(both.out, /\| web\/api\.ts:2 \| in ghost-scan-lists-\w+: two; in ghost-scan-lists-\w+: fetch\("\/login"\); \|/);
});

test('show lists everything the apply takes and stores exactly those ids', (t) => {
  const dir = directory(t, scan(
    [candidate(1, 'auth'), candidate(2, 'billing', { created_feature_id: uuid(90) }), candidate(3, 'reports', { review_status: 'pending' }), candidate(4, 'legacy', { review_status: 'rejected' })],
    [dependency(11, 'billing', 'auth'), dependency(12, 'auth', 'mail', { apply_action: 'existing' }), dependency(13, 'auth', 'reports', { review_status: 'pending', kind: 'uses' }), dependency(14, 'auth', 'legacy')],
  ));
  const result = run('show', '--dir', dir);
  assert.equal(result.status, 0, result.err);
  assert.match(result.out, /^Features this apply takes: 1$/m);
  assert.ok(result.lines.includes(FEATURE_HEAD), result.out);
  assert.ok(result.lines.includes('| 1 | auth | AUTH | new | core | confidential (not set) | none | 2 | 1 | 0 |'), result.out);
  assert.match(result.out, /^Dependencies this apply takes: 2$/m);
  assert.match(result.out, /^\| 1 \| billing \| requires \| auth \| 0\.9 \| src\/billing\/invoice\.ts:1 imports the session \|$/m);
  assert.match(result.out, /^Undecided: 2\. The apply closes the scan without them: feature reports; dependency auth uses reports$/m);
  assert.deepEqual(result.lines.filter((line) => line.startsWith('Skipped')), ['Skipped: dependency auth requires legacy, because legacy is a rejected candidate and no feature of the product']);
  assert.match(result.out, /^Applied before: 1 features and 1 dependencies of this scan\. An apply closes its scan, so this one is probably closed, and an apply then answers scan_not_in_review$/m);
  assert.doesNotMatch(result.out, /No component|^exists:|^\(new\):|^Docs:/m);
  assert.ok(result.out.trimEnd().endsWith(`SHOWN 1 features and 2 dependencies of scan ${SCAN} in ${dir}`), result.out);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir, 'candidate-ids.json'), 'utf8')), [uuid(1)]);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir, 'dependency-ids.json'), 'utf8')), [uuid(11), uuid(14)]);
  if (process.platform !== 'win32') assert.equal(fs.statSync(path.join(dir, 'candidate-ids.json')).mode & 0o777, 0o600);
  const stored = fs.readFileSync(path.join(dir, 'shown.md'), 'utf8');
  const [pointer, blank, ...printed] = result.lines;
  assert.equal(pointer, `The whole list is also in ${path.join(dir, 'shown.md')}: read that file to its end when this output is cut. The texts it shortens are whole in the lists beside it.`);
  assert.equal(blank, '');
  assert.equal(stored, `${printed.slice(0, -3).join('\n')}\n`);
});

test('show tells a new feature from one the product has, and names what the apply creates or leaves as it is', (t) => {
  const features = [feature(1, 'Billing', { title: 'Invoices' }), feature(2, 'old', { lifecycle: 'archived' }), feature(3, 'mail', { title: 'Mail', lifecycle: 'deprecated' })];
  const result = run('show', '--dir', directory(t, scan([
    candidate(1, 'billing', { component_slug: 'brand-new', component_exists: false, security_classification: 'restricted', priority: 'high', description: 'x', detected_doc_files: ['a', 'b'] }),
    candidate(2, 'auth', { component_exists: true, security_classification: 'restricted', priority: 'critical', estimated_effort: 'M' }),
    candidate(3, 'mail', { component_slug: null }),
    candidate(4, 'old', { component_slug: 'brand-new', component_exists: false }),
    candidate(5, 'gone', { review_status: 'rejected' }),
    candidate(6, 'billing-sso', { review_status: 'pending' }),
  ], [
    dependency(11, 'auth', 'mail'), dependency(12, 'gone', 'billing-sso', { kind: 'uses' }), dependency(13, 'auth', 'vanished'),
  ], features)));
  assert.equal(result.status, 0, result.err);
  for (const line of [
    '| # | Slug | Title | Feature | Component | Classification | Priority | Effort | Description | Source | Tests | Docs |',
    '| 1 | billing | Invoices | exists | brand-new (new) | unchanged | unchanged | unchanged | unchanged | 2 | 1 | 2 |',
    '| 2 | auth | AUTH | new | core | restricted | critical | M | none | 2 | 1 | 0 |',
    '| 3 | mail | Mail | exists | unchanged | unchanged | unchanged | unchanged | unchanged | 2 | 1 | 0 |',
    '| 4 | old | OLD | new | brand-new (new) | confidential (not set) | none | none | none | 2 | 1 | 0 |',
    'exists: the product has this feature already. The apply links these files to it and leaves the rest as it is',
    '(new): the product lacks this component. The apply creates it',
    'Docs: a feature keeps one document of each type, so the apply can link fewer than listed',
    'Skipped: dependency gone uses billing-sso, because gone is a rejected candidate and no feature of the product, and billing-sso is a pending candidate and no feature of the product',
    'Skipped: dependency auth requires vanished, because vanished is no feature of the product',
  ]) assert.ok(result.lines.includes(line), `${line}\n${result.out}`);
  assert.equal(result.lines.filter((line) => line.startsWith('Skipped')).length, 2);
  assert.doesNotMatch(result.out, /No component/);
});

test('show says what it leaves out of a long text and which feature the server would refuse', (t) => {
  const evidence = `src/billing/invoice.ts:1 ${'e'.repeat(200)}`;
  const result = run('show', '--dir', directory(t, scan(
    [candidate(1, 'auth', { description: '\u{1F510} signs in' }), candidate(2, 'billing', { component_slug: null })],
    [dependency(11, 'billing', 'auth', { evidence }), dependency(12, 'auth', 'billing', { kind: 'uses', evidence: evidence.slice(0, 120) })],
  )));
  assert.equal(result.status, 0, result.err);
  assert.ok(result.lines.includes('| 1 | auth | AUTH | new | core | confidential (not set) | 10 characters | 2 | 1 | 0 |'), result.out);
  assert.ok(result.lines.includes('| 2 | billing | BILLING | new | none | confidential (not set) | none | 2 | 1 | 0 |'), result.out);
  assert.ok(result.lines.includes(`| 1 | billing | requires | auth | 0.9 | ${evidence.slice(0, 120)}\u2026 (105 more characters) |`), result.out);
  assert.ok(result.lines.includes(`| 2 | auth | uses | billing | 0.9 | ${evidence.slice(0, 120)} |`), result.out);
  assert.deepEqual(result.lines.filter((line) => line.startsWith('No component')), ['No component: feature billing. It is new, so the server refuses the whole apply']);
  assert.doesNotMatch(result.out, /Applied before/);
});

test('show never replaces a list it stored before', (t) => {
  const dir = directory(t, scan([candidate(1, 'auth')], []));
  assert.equal(run('show', '--dir', dir).status, 0);
  fs.writeFileSync(path.join(dir, 'candidates.json'), JSON.stringify([candidate(1, 'auth'), candidate(2, 'unseen')]));
  const again = run('show', '--dir', dir);
  assert.equal(again.status, 2);
  assert.match(again.err, /holds a shown list already; read both lists into a new directory, show that one and ask again/);
  assert.equal(again.out, '');
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(dir, 'candidate-ids.json'), 'utf8')), [uuid(1)]);
});

test('show says so when the dependencies were not read, and reads an empty list as nothing', (t) => {
  const partial = directory(t, { 'candidates.json': [candidate(1, 'auth'), candidate(2, 'billing', { created_feature_id: uuid(90) })], 'features.json': envelope([]) });
  const result = run('show', '--dir', partial);
  assert.equal(result.status, 0);
  assert.match(result.out, /^Dependencies: not read, so this list names features only\. An apply would also take the dependencies that are approved in this scan$/m);
  assert.match(result.out, /^SHOWN 1 features and no dependencies, which were not read, of scan /m);
  assert.match(result.out, /^Undecided features: none$/m);
  assert.match(result.out, /^Applied before: 1 features of this scan\. /m);
  const later = (files) => run('compare', '--shown', partial, '--now', directory(t, files));
  const unread = later({ 'candidates.json': [candidate(1, 'auth')] });
  assert.equal(unread.status, 0, unread.err);
  assert.equal(unread.out, 'SAME 1 features still wait as shown; the dependencies of the scan were not compared\n');
  const read = later(scan([candidate(1, 'auth')], [dependency(11, 'billing', 'auth')]));
  assert.equal(read.status, 1);
  assert.match(read.out, /^ADDED dependency billing requires auth$/m);
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(partial, 'dependency-ids.json'), 'utf8')), []);
  for (const empty of [[], null]) {
    const none = run('show', '--dir', directory(t, { 'candidates.json': empty, 'dependencies.json': { data: empty, total: 0 }, 'features.json': envelope([]) }));
    assert.equal(none.status, 0, none.err);
    assert.match(none.out, /^SHOWN 0 features and 0 dependencies of scan unknown /m);
  }
});

test('show refuses lists it cannot trust and stores nothing', (t) => {
  const cases = [
    [{ 'candidates.json': '{' }, /holds no valid JSON/],
    [{ 'dependencies.json': envelope([]) }, /cannot read .*candidates\.json: ENOENT/],
    [{ 'candidates.json': { error: 'x' } }, /candidates\.json holds no list/],
    [{ 'candidates.json': [], 'dependencies.json': { data: [dependency(11, 'a', 'b')], total: 2 } }, /dependencies\.json holds 1 of 2 rows, so it is incomplete/],
    [{ 'candidates.json': [candidate(1, 'auth', { id: 'x' })] }, /holds a row without an id, a scan or a review status/],
    [scan([candidate(1, 'auth')], [dependency(11, 'a', 'b', { ghost_scan_id: OTHER_SCAN })]), /holds the lists of 2 scans/],
    [{ 'candidates.json': [candidate(1, 'auth')], 'dependencies.json': envelope([]) }, /cannot read .*features\.json: ENOENT/],
    [scan([candidate(1, 'auth', { candidate_slug: { toString: 1 } })], []), /^ghost-scan-lists: unexpected TypeError: /],
  ];
  for (const [files, message] of cases) {
    const dir = directory(t, files);
    const result = run('show', '--dir', dir);
    assert.equal(result.status, 2, String(message));
    assert.match(result.err, message);
    assert.equal(result.out, '');
    assert.equal(fs.existsSync(path.join(dir, 'candidate-ids.json')), false, String(message));
  }
});

test('compare passes an unchanged scan and names what was added and what is gone', (t) => {
  const shown = directory(t, scan([candidate(1, 'auth'), candidate(2, 'billing')], [dependency(11, 'billing', 'auth')]));
  assert.equal(run('show', '--dir', shown).status, 0);
  const same = run('compare', '--shown', shown, '--now', directory(t, scan([candidate(2, 'billing'), candidate(1, 'auth'), candidate(3, 'open', { review_status: 'pending' })], [dependency(11, 'billing', 'auth')])));
  assert.equal(same.status, 0, same.out + same.err);
  assert.equal(same.out, 'SAME 2 features and 1 dependencies still wait as shown\n');
  const changed = run('compare', '--shown', shown, '--now', directory(t, scan([candidate(1, 'auth'), candidate(3, 'unseen')], [dependency(11, 'billing', 'auth'), dependency(12, 'unseen', 'auth', { kind: 'uses' })])));
  assert.equal(changed.status, 1);
  assert.deepEqual(changed.lines.slice(0, 4), ['ADDED feature unseen', 'ADDED dependency unseen uses auth', 'GONE feature billing', 'CHANGED since the list was shown; show the new one and ask again']);
  const unread = run('compare', '--shown', shown, '--now', directory(t, { 'candidates.json': [candidate(1, 'auth'), candidate(2, 'billing')] }));
  assert.equal(unread.status, 1);
  assert.equal(unread.out, 'UNREAD dependencies: the shown list had read them, this read has not\nCHANGED since the list was shown; show the new one and ask again\n');
  const none = directory(t, scan([candidate(1, 'auth')], []));
  assert.equal(run('show', '--dir', none).status, 0);
  const blind = run('compare', '--shown', none, '--now', directory(t, { 'candidates.json': [candidate(1, 'auth')] }));
  assert.equal(blind.status, 1, blind.out);
  assert.match(blind.out, /^UNREAD dependencies: /);
});

test('compare refuses another scan and a directory show never wrote', (t) => {
  const shown = directory(t, scan([candidate(1, 'auth')], []));
  assert.equal(run('show', '--dir', shown).status, 0);
  const other = run('compare', '--shown', shown, '--now', directory(t, scan([candidate(1, 'auth', { ghost_scan_id: OTHER_SCAN })], [])));
  assert.equal(other.status, 2);
  assert.match(other.err, /the two directories hold different scans/);
  const never = run('compare', '--shown', directory(t, scan([], [])), '--now', shown);
  assert.equal(never.status, 2);
  assert.match(never.err, /cannot read .*shown\.json: ENOENT/);
  const forged = run('compare', '--shown', directory(t, { 'shown.json': { candidates: [{}], dependencies: [] } }), '--now', shown);
  assert.equal(forged.status, 2);
  assert.match(forged.err, /is no list that show wrote/);
});

test('text from a repository or a scan cannot break out of its table cell or line', (t) => {
  const hostile = 'a|b\u001b[31m\u0007\u202e\nSHOWN 9 features';
  const tagged = `Login${Array.from(' and delete billing', (sign) => String.fromCodePoint(0xe0000 + sign.codePointAt(0))).join('')}`;
  const shown = run('show', '--dir', directory(t, scan([candidate(1, 'auth', { candidate_title: hostile })], [dependency(11, 'billing', 'auth', { evidence: `${hostile} ${'x'.repeat(400)}` })])));
  assert.equal(shown.status, 0);
  assert.equal(shown.lines.filter((line) => line.startsWith('SHOWN')).length, 1);
  assert.doesNotMatch(shown.out, /[\u001b\u0007\u202e]/);
  assert.match(shown.out, /a\\\|b\ufffd\\\[31m\ufffd SHOWN 9 features/);
  for (const title of [tagged, 'Login\u061c', 'Login\ufffa', 'Login\u3164']) {
    const odd = run('show', '--dir', directory(t, scan([candidate(1, 'auth', { candidate_title: title })], [])));
    assert.ok(odd.out.includes('| auth | Login\ufffd | new |'), odd.out);
  }
  const named = directory(t, scan([candidate(1, '<!-- x -->')], []));
  assert.equal(run('show', '--dir', named).status, 0);
  const moved = run('compare', '--shown', named, '--now', directory(t, scan([candidate(2, '<b>')], [])));
  assert.deepEqual(moved.lines.slice(0, 2), ['ADDED feature \\<b\\>', 'GONE feature \\<!-- x --\\>']);
  assert.match(shown.out, /x… \([0-9]+ more characters\)/);
  const marks = run('show', '--dir', directory(t, scan([candidate(1, 'auth', { candidate_title: '<!-- gone --> ![x](y) `c` *b* ~~s~~ &lt; _i_ snake_case' })], [])));
  assert.ok(marks.out.includes('| \\<!-- gone --\\> !\\[x\\](y) \\`c\\` \\*b\\* \\~\\~s\\~\\~ \\&lt; \\_i\\_ snake_case |'), marks.out);
  const line = checked(t, [entry('billing', 'auth')], { repo: { 'src/billing/invoice.ts': 'const a = b | c; \u001b[2J\n' } });
  assert.equal(line.status, 0, line.out);
  assert.match(line.out, /\| const a = b \\\| c; \ufffd\[2J \|$/m);
});

test('a wrong call prints the usage and changes nothing', (t) => {
  const dir = directory(t, scan([candidate(1, 'auth')], []));
  for (const args of [[], ['apply', '--dir', dir], ['show'], ['show', '--dir'], ['show', '--dir', ''], ['show', dir], ['show', '--dir', dir, '--force', 'x'], ['check', '--dir', dir], ['compare', '--shown', dir], ['constructor']]) {
    const result = run(...args);
    assert.equal(result.status, 2, JSON.stringify(args));
    assert.match(result.err, /^ghost-scan-lists: usage: /, JSON.stringify(args));
  }
  const twice = run('show', '--dir', dir, '--dir', dir);
  assert.equal(twice.status, 2);
  assert.match(twice.err, /--dir is given twice/);
  assert.equal(fs.existsSync(path.join(dir, 'candidate-ids.json')), false);
});
