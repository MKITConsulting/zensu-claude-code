import fs from 'node:fs';
import path from 'node:path';
import {
  ledgerPaths, ledgerPathUnlinked, isIsoInstant, boundText, EDGE_REFUSALS, MAX_EDGE_RECORDS,
} from './session-lineage-v1.mjs';

export const RELEASE_SCHEMA_VERSION = 1;
export const RELEASE_KIND = 'release';
export const RELEASE_VERDICTS = Object.freeze(['released', 'ready']);
export const RELEASE_COUNT_MAX = 1000000;
export const MAX_RELEASE_RECORDS = MAX_EDGE_RECORDS;

const MAX_RECORD_BYTES = 256 * 1024;
const SESSION_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NOFOLLOW = process.platform !== 'win32' && Number.isInteger(fs.constants.O_NOFOLLOW)
  ? fs.constants.O_NOFOLLOW
  : 0;
const NONBLOCK = process.platform !== 'win32' && Number.isInteger(fs.constants.O_NONBLOCK)
  ? fs.constants.O_NONBLOCK
  : 0;

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const textOf = (value) => (typeof value === 'string' ? boundText(value) : null);
const countOf = (value) => (Number.isInteger(value) && value >= 0 && value <= RELEASE_COUNT_MAX ? value : null);

function sessionIdOf(side) {
  const id = isObject(side) ? textOf(side.sessionId) : null;
  return id !== null && SESSION_ID.test(id) ? id : null;
}

export function releasePaths(configRoot) {
  return { releases: path.join(ledgerPaths(configRoot).base, 'releases') };
}

export function buildRelease({ from, by, verdict, layout, dirty, unpushed, ignored, at, recordedBy }) {
  return {
    schemaVersion: RELEASE_SCHEMA_VERSION,
    kind: RELEASE_KIND,
    from: { sessionId: from },
    by: { sessionId: by },
    verdict,
    worktree: {
      layout: textOf(layout),
      dirty: countOf(dirty),
      unpushed: countOf(unpushed),
      ignored: countOf(ignored),
    },
    recordedAt: at,
    recordedBy: textOf(recordedBy),
  };
}

export function classifyRelease(raw) {
  if (!isObject(raw) || !Number.isFinite(raw.schemaVersion)) return { ok: false, reason: EDGE_REFUSALS.MALFORMED };
  if (raw.schemaVersion !== RELEASE_SCHEMA_VERSION) {
    return {
      ok: false,
      reason: raw.schemaVersion > RELEASE_SCHEMA_VERSION ? EDGE_REFUSALS.SCHEMA_NEWER : EDGE_REFUSALS.SCHEMA_OLDER,
    };
  }
  const from = sessionIdOf(raw.from);
  const by = sessionIdOf(raw.by);
  const at = textOf(raw.recordedAt);
  if (raw.kind !== RELEASE_KIND || !RELEASE_VERDICTS.includes(raw.verdict)
    || from === null || by === null || from.toLowerCase() === by.toLowerCase() || !isIsoInstant(at)) {
    return { ok: false, reason: EDGE_REFUSALS.MALFORMED };
  }
  const { layout, dirty, unpushed, ignored } = isObject(raw.worktree) ? raw.worktree : {};
  return {
    ok: true,
    release: buildRelease({ from, by, verdict: raw.verdict, layout, dirty, unpushed, ignored, at, recordedBy: raw.recordedBy }),
  };
}

function readBounded(file) {
  let fd;
  try {
    fd = fs.openSync(file, fs.constants.O_RDONLY | NOFOLLOW | NONBLOCK);
  } catch (error) {
    const code = error && error.code;
    if (code === 'ELOOP' || code === 'ENXIO') return { text: null, reason: EDGE_REFUSALS.NOT_A_FILE };
    return { text: null, reason: code === 'ENOENT' ? EDGE_REFUSALS.VANISHED : EDGE_REFUSALS.UNREADABLE };
  }
  try {
    const st = fs.fstatSync(fd);
    if (!st.isFile()) return { text: null, reason: EDGE_REFUSALS.NOT_A_FILE };
    if (st.size > MAX_RECORD_BYTES) return { text: null, reason: EDGE_REFUSALS.OVERSIZE };
    const bytes = Buffer.alloc(st.size);
    let offset = 0;
    while (offset < bytes.length) {
      const read = fs.readSync(fd, bytes, offset, bytes.length - offset, offset);
      if (read <= 0) break;
      offset += read;
    }
    return { text: bytes.subarray(0, offset).toString('utf8'), reason: null };
  } catch {
    return { text: null, reason: EDGE_REFUSALS.UNREADABLE };
  } finally {
    try { fs.closeSync(fd); } catch {}
  }
}

export function readReleases(releasesDir, stopAt = null) {
  const releases = [];
  const refused = [];
  if (!ledgerPathUnlinked(releasesDir, stopAt)) {
    return { releases, refused, directoryError: 'ESYMLINK', truncated: false };
  }
  let names;
  try {
    names = fs.readdirSync(releasesDir);
  } catch (error) {
    const code = (error && error.code) || 'EUNKNOWN';
    return { releases, refused, directoryError: code === 'ENOENT' ? null : code, truncated: false };
  }
  const listed = names.filter((name) => name.endsWith('.json') && !name.startsWith('.')).sort();
  const kept = listed.slice(Math.max(0, listed.length - MAX_RELEASE_RECORDS));
  for (const file of kept) {
    const read = readBounded(path.join(releasesDir, file));
    if (read.reason === EDGE_REFUSALS.VANISHED) continue;
    if (read.reason !== null) { refused.push({ file, reason: read.reason }); continue; }
    let raw;
    try { raw = JSON.parse(read.text); } catch { refused.push({ file, reason: EDGE_REFUSALS.CORRUPT }); continue; }
    const judged = classifyRelease(raw);
    if (judged.ok) releases.push({ ...judged.release, file });
    else refused.push({ file, reason: judged.reason });
  }
  return { releases, refused, directoryError: null, truncated: listed.length > kept.length };
}
