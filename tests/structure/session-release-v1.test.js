import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const mod = await import(new URL('../../plugins/session-hub/skills/session-trail/scripts/session-release-v1.mjs', import.meta.url));
const lineage = await import(new URL('../../plugins/session-hub/skills/session-trail/scripts/session-lineage-v1.mjs', import.meta.url));
const contract = JSON.parse(fs.readFileSync(new URL('../../plugins/session-hub/skills/session-trail/handover-contract.json', import.meta.url), 'utf8'));

const OLD = '15282657-5400-4a16-946b-428ffa25ef3d';
const NEW = '6f0c1a52-9d3e-4b7a-8c21-0e5d4f3a2b19';
const OTHER = 'a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d';
const AT = '2026-10-18T12:30:00.000Z';
const NOW = Date.parse(AT);
const { MALFORMED, SCHEMA_NEWER, SCHEMA_OLDER, CORRUPT, OVERSIZE, NOT_A_FILE } = lineage.EDGE_REFUSALS;

const tmp = () => fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'zensu-release-unit-')));
const built = (extra = {}) => mod.buildRelease({
  from: OLD, by: NEW, verdict: 'released', layout: 'linked', dirty: 2, unpushed: 0, ignored: 14, at: AT, recordedBy: 'session-hub@1.5.0', ...extra,
});
const land = (root, record = built(), now = NOW) => path.basename(lineage.writeEdge(mod.releasePaths(root).releases, record, now, root));
const plant = (root, name, body) => {
  const dir = mod.releasePaths(root).releases;
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  fs.writeFileSync(path.join(dir, name), typeof body === 'string' ? body : JSON.stringify(body));
};

test('the directory and the schema are the ones the handover contract declares, beside the ledger', () => {
  const root = path.join(os.tmpdir(), 'zensu-release-unit-root');
  const dir = mod.releasePaths(root).releases;
  assert.equal(path.dirname(dir), lineage.ledgerPaths(root).base);
  assert.deepEqual(contract.release, {
    contract: 1,
    records: { directory: path.relative(root, dir).split(path.sep).join('/'), schemaVersion: mod.RELEASE_SCHEMA_VERSION },
  });
});

test('a built record holds exactly the contracted fields and no path, title, branch or account', () => {
  const record = built();
  assert.deepEqual(record, {
    schemaVersion: 1,
    kind: 'release',
    from: { sessionId: OLD },
    by: { sessionId: NEW },
    verdict: 'released',
    worktree: { layout: 'linked', dirty: 2, unpushed: 0, ignored: 14 },
    recordedAt: AT,
    recordedBy: 'session-hub@1.5.0',
  });
  const extra = built({ title: 'client work', worktree: '/home/someone/work', branch: 'main', accountUuid: OTHER });
  assert.deepEqual(extra, record);
});

test('a count is a whole number up to a million, and everything else reads as not known', () => {
  assert.equal(mod.RELEASE_COUNT_MAX, 1000000);
  for (const count of [0, 1, 1000000]) {
    assert.deepEqual(built({ dirty: count, unpushed: count, ignored: count }).worktree, { layout: 'linked', dirty: count, unpushed: count, ignored: count });
  }
  for (const count of [null, undefined, -1, 1.5, 1000001, NaN, Infinity, '3', ['a', 'b'], true]) {
    assert.deepEqual(built({ dirty: count, unpushed: count, ignored: count }).worktree, { layout: 'linked', dirty: null, unpushed: null, ignored: null }, String(count));
  }
});

test('a built record survives its own reader unchanged, for both verdicts and every layout', () => {
  for (const verdict of mod.RELEASE_VERDICTS) {
    for (const layout of ['linked', 'gone', 'main-checkout', 'not-a-worktree']) {
      const record = built({ verdict, layout });
      assert.deepEqual(mod.classifyRelease(JSON.parse(JSON.stringify(record))), { ok: true, release: record });
    }
  }
});

test('the reader keeps the contracted fields alone, bounds every text and reads a missing worktree as unknown', () => {
  const judged = mod.classifyRelease({ ...built(), title: 'x', worktree: { ...built().worktree, path: '/w', layout: 'lin\nked' }, recordedBy: `a\u001b${'x'.repeat(400)}` });
  assert.equal(judged.ok, true);
  assert.deepEqual(Object.keys(judged.release), Object.keys(built()));
  assert.deepEqual(judged.release.worktree, { layout: 'lin ked', dirty: 2, unpushed: 0, ignored: 14 });
  assert.ok(judged.release.recordedBy.length <= 200);
  assert.ok(!judged.release.recordedBy.includes('\u001b'));
  for (const worktree of [undefined, null, 'linked', [1]]) {
    assert.deepEqual(mod.classifyRelease({ ...built(), worktree }).release.worktree, { layout: null, dirty: null, unpushed: null, ignored: null });
  }
});

test('an id is admitted in either case and kept as spelled, because the reader compares ids without regard to case, and one id in two spellings is one session', () => {
  const judged = mod.classifyRelease({ ...built(), from: { sessionId: ` ${OLD.toUpperCase()}\n` }, by: { sessionId: NEW.toUpperCase() } });
  assert.deepEqual([judged.ok, judged.release.from.sessionId, judged.release.by.sessionId], [true, OLD.toUpperCase(), NEW.toUpperCase()]);
  assert.equal(mod.classifyRelease({ ...built(), by: { sessionId: OLD.toUpperCase() } }).reason, MALFORMED);
});

test('everything the Session Hub would not read as a release is refused, with the schema named apart', () => {
  const refused = [
    [{ kind: 'edge' }, MALFORMED],
    [{ kind: 'Release' }, MALFORMED],
    [{ kind: undefined }, MALFORMED],
    [{ schemaVersion: 2 }, SCHEMA_NEWER],
    [{ schemaVersion: 0 }, SCHEMA_OLDER],
    [{ schemaVersion: '1' }, MALFORMED],
    [{ schemaVersion: undefined }, MALFORMED],
    [{ verdict: 'blocked' }, MALFORMED],
    [{ verdict: 'releasable' }, MALFORMED],
    [{ verdict: undefined }, MALFORMED],
    [{ by: { sessionId: OLD } }, MALFORMED],
    [{ from: { sessionId: '' } }, MALFORMED],
    [{ from: { sessionId: ' \u0000 ' } }, MALFORMED],
    [{ from: { sessionId: 'not-a-session' } }, MALFORMED],
    [{ from: { sessionId: `${OLD}0` } }, MALFORMED],
    [{ by: { sessionId: 7 } }, MALFORMED],
    [{ from: null }, MALFORMED],
    [{ by: 'someone' }, MALFORMED],
    [{ recordedAt: 'yesterday' }, MALFORMED],
    [{ recordedAt: '2026-10-18T12:30:00Z' }, MALFORMED],
    [{ recordedAt: '2026-02-31T00:00:00.000Z' }, MALFORMED],
    [{ recordedAt: '9999-12-31T23:59:59.999Z' }, MALFORMED],
    [{ recordedAt: NOW }, MALFORMED],
    [{ recordedAt: undefined }, MALFORMED],
  ];
  for (const [change, reason] of refused) {
    assert.deepEqual(mod.classifyRelease({ ...built(), ...change }), { ok: false, reason }, JSON.stringify(change));
  }
  for (const raw of [null, undefined, 'x', 7, [built()]]) assert.equal(mod.classifyRelease(raw).reason, MALFORMED);
});

test('a record lands beside the ledger under a name that sorts by time, private and without a temp file', () => {
  const root = tmp();
  const first = land(root, built(), NOW);
  const second = land(root, built({ by: OTHER }), NOW + 1);
  const dir = mod.releasePaths(root).releases;
  assert.match(first, /^\d{13}-[0-9a-f]{16}\.json$/);
  assert.deepEqual(fs.readdirSync(dir).sort(), [first, second]);
  assert.ok(fs.statSync(path.join(dir, first)).size < 256 * 1024);
  if (process.platform !== 'win32') {
    assert.equal(fs.statSync(path.join(dir, first)).mode & 0o777, 0o600);
    assert.equal(fs.statSync(dir).mode & 0o777, 0o700);
  }
  const read = mod.readReleases(dir, root);
  assert.deepEqual(read, {
    releases: [{ ...built(), file: first }, { ...built({ by: OTHER }), file: second }],
    refused: [], directoryError: null, truncated: false,
  });
  assert.deepEqual(lineage.readEdges(lineage.ledgerPaths(root).edges, root).edges, [], 'no reader of the ledger sees a release as an edge');
  fs.rmSync(root, { recursive: true, force: true });
});

test('a missing directory holds no record, and one that cannot be listed is an error of its own', () => {
  const root = tmp();
  const dir = mod.releasePaths(root).releases;
  assert.deepEqual(mod.readReleases(dir, root), { releases: [], refused: [], directoryError: null, truncated: false });
  fs.mkdirSync(path.dirname(dir), { recursive: true });
  fs.writeFileSync(dir, 'x');
  assert.equal(mod.readReleases(dir, root).directoryError, 'ENOTDIR');
  fs.rmSync(root, { recursive: true, force: true });
});

test('a record that cannot be read is refused under its own name, and names no reader lists stay out', () => {
  const root = tmp();
  const kept = land(root);
  plant(root, '1-corrupt.json', '{ not json');
  plant(root, '2-edge.json', { ...built(), kind: 'edge' });
  plant(root, '3-newer.json', { ...built(), schemaVersion: 2 });
  plant(root, '4-oversize.json', JSON.stringify({ ...built(), padding: 'x'.repeat(256 * 1024) }));
  fs.mkdirSync(path.join(mod.releasePaths(root).releases, '5-directory.json'));
  plant(root, '.6-hidden.json', built());
  plant(root, '.edge-7.tmp', built());
  plant(root, '8-other.txt', built());
  const read = mod.readReleases(mod.releasePaths(root).releases, root);
  assert.deepEqual(read.releases.map((release) => release.file), [kept]);
  assert.deepEqual(read.refused.sort((a, b) => (a.file < b.file ? -1 : 1)), [
    { file: '1-corrupt.json', reason: CORRUPT },
    { file: '2-edge.json', reason: MALFORMED },
    { file: '3-newer.json', reason: SCHEMA_NEWER },
    { file: '4-oversize.json', reason: OVERSIZE },
    { file: '5-directory.json', reason: NOT_A_FILE },
  ]);
  fs.rmSync(root, { recursive: true, force: true });
});

test('a symbolic link is refused as a record, as the directory and above it, on write, read and delete', { skip: process.platform === 'win32' }, () => {
  const root = tmp();
  const kept = land(root);
  const dir = mod.releasePaths(root).releases;
  const outside = path.join(root, 'outside.json');
  fs.writeFileSync(outside, JSON.stringify(built()));
  fs.symlinkSync(outside, path.join(dir, '1-link.json'));
  const read = mod.readReleases(dir, root);
  assert.deepEqual(read.releases.map((release) => release.file), [kept]);
  assert.deepEqual(read.refused, [{ file: '1-link.json', reason: NOT_A_FILE }]);
  fs.rmSync(root, { recursive: true, force: true });

  for (const link of ['zensu', path.join('zensu', 'session-lineage', 'v1', 'releases')]) {
    const linked = tmp();
    const target = tmp();
    fs.mkdirSync(path.join(target, 'session-lineage', 'v1', 'releases'), { recursive: true });
    fs.mkdirSync(path.dirname(path.join(linked, link)), { recursive: true });
    fs.symlinkSync(link === 'zensu' ? target : path.join(target, 'session-lineage', 'v1', 'releases'), path.join(linked, link));
    const through = mod.releasePaths(linked).releases;
    assert.throws(() => land(linked), /symlinked ledger path/);
    assert.equal(mod.readReleases(through, linked).directoryError, 'ESYMLINK');
    assert.deepEqual(lineage.removeEdgeFiles(through, [kept], linked), { removed: [], failed: [{ file: kept, reason: 'ledger-path-unsafe' }] });
    assert.deepEqual(fs.readdirSync(path.join(target, 'session-lineage', 'v1', 'releases')), []);
    fs.rmSync(linked, { recursive: true, force: true });
    fs.rmSync(target, { recursive: true, force: true });
  }
});

test('a FIFO among the records never blocks the read', { skip: process.platform === 'win32' }, () => {
  const root = tmp();
  const kept = land(root);
  const dir = mod.releasePaths(root).releases;
  execFileSync('mkfifo', [path.join(dir, '1-fifo.json')]);
  const url = new URL('../../plugins/session-hub/skills/session-trail/scripts/session-release-v1.mjs', import.meta.url).href;
  const out = execFileSync(process.execPath, ['--input-type=module', '-e', `
    const { readReleases } = await import(${JSON.stringify(url)});
    process.stdout.write(JSON.stringify(readReleases(process.argv[1], process.argv[2])));
  `, dir, root], { encoding: 'utf8', timeout: 20000 });
  const read = JSON.parse(out);
  assert.deepEqual(read.releases.map((release) => release.file), [kept]);
  assert.deepEqual(read.refused, [{ file: '1-fifo.json', reason: NOT_A_FILE }]);
  fs.rmSync(root, { recursive: true, force: true });
});

test('past the record cap the newest names are read and the read says so, and a record that vanished is no refusal', () => {
  const root = tmp();
  const dir = mod.releasePaths(root).releases;
  const name = (n) => `${String(1700000000000 + n)}-0123456789abcdef.json`;
  plant(root, name(0), built());
  plant(root, name(mod.MAX_RELEASE_RECORDS), built({ by: OTHER }));
  const listing = Array.from({ length: mod.MAX_RELEASE_RECORDS + 1 }, (_, n) => name(n)).reverse();
  const real = fs.readdirSync;
  let capped;
  let whole;
  try {
    fs.readdirSync = () => listing;
    capped = mod.readReleases(dir, root);
    fs.readdirSync = () => listing.slice(1);
    whole = mod.readReleases(dir, root);
  } finally {
    fs.readdirSync = real;
  }
  assert.equal(mod.MAX_RELEASE_RECORDS, 20000);
  assert.deepEqual(capped.releases.map((release) => release.by.sessionId), [OTHER]);
  assert.deepEqual([capped.truncated, capped.refused], [true, []]);
  assert.deepEqual(whole.releases.map((release) => release.by.sessionId), [NEW]);
  assert.deepEqual([whole.truncated, whole.refused], [false, []]);
  fs.rmSync(root, { recursive: true, force: true });
});
