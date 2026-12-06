import fs from 'node:fs';
import childProcess from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { developmentCourierAllowed, relay, requestLine } from './session-hub-courier-v1.mjs';

export const EVENT = 'PermissionRequest';
export const KIND = 'decision';
export const MAX_INPUT_BYTES = 8 * 1024 * 1024;
export const MAX_FIELD_BYTES = 64 * 1024;
export const FIELD_BOUNDS = [MAX_FIELD_BYTES, 16 * 1024, 4 * 1024, 1024, 256];
export const MAX_SESSION_BYTES = 128;
export const HOOK_TIMEOUT_SECONDS = 3600;
export const WAIT_SECONDS = HOOK_TIMEOUT_SECONDS - 10;
export const SIGNALS = ['SIGTERM', 'SIGINT', 'SIGHUP'];

function plainObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

export function cutText(text, max) {
  if (Buffer.byteLength(text, 'utf8') <= max) return { text, cut: false };
  const bytes = Buffer.from(text, 'utf8');
  let end = max;
  while (end > 0 && (bytes[end] & 0xc0) === 0x80) end -= 1;
  return { text: bytes.subarray(0, end).toString('utf8'), cut: true };
}

export function cutValue(value, max) {
  if (typeof value === 'string') {
    const kept = cutText(value, max);
    return { value: kept.text, cut: kept.cut };
  }
  if (Array.isArray(value)) {
    let cut = false;
    const items = value.map((item) => {
      const kept = cutValue(item, max);
      cut ||= kept.cut;
      return kept.value;
    });
    return { value: items, cut };
  }
  if (plainObject(value)) {
    let cut = false;
    const fields = Object.create(null);
    for (const [key, item] of Object.entries(value)) {
      const name = cutText(key, max);
      const kept = cutValue(item, max);
      cut ||= name.cut || kept.cut;
      fields[name.text] = kept.value;
    }
    return { value: fields, cut };
  }
  return { value, cut: false };
}

const optionalText = (value) => (typeof value === 'string' && value.length > 0 ? value : null);

export function decisionRequest(event) {
  if (!plainObject(event) || event.hook_event_name !== EVENT) return null;
  const session = optionalText(event.session_id);
  const tool = optionalText(event.tool_name);
  if (session === null || tool === null || Buffer.byteLength(session, 'utf8') > MAX_SESSION_BYTES) return null;
  const input = event.tool_input === undefined ? null : event.tool_input;
  const mode = optionalText(event.permission_mode);
  const folder = optionalText(event.cwd);
  for (const bound of FIELD_BOUNDS) {
    const name = cutText(tool, bound);
    const kept = cutValue(input, bound);
    const place = folder === null ? { text: null, cut: false } : cutText(folder, bound);
    const how = mode === null ? { text: null, cut: false } : cutText(mode, bound);
    const request = {
      kind: KIND,
      session,
      tool: name.text,
      input: kept.value,
      mode: how.text,
      folder: place.text,
      cut: name.cut || kept.cut || place.cut || how.cut,
    };
    if (requestLine(request) !== null) return request;
  }
  const bare = { kind: KIND, session, tool: cutText(tool, FIELD_BOUNDS.at(-1)).text, input: null, mode: null, folder: null, cut: true };
  return requestLine(bare) === null ? null : bare;
}

export function readInput(fd = 0, max = MAX_INPUT_BYTES) {
  const buffer = Buffer.alloc(max + 1);
  let length = 0;
  try {
    while (length < buffer.length) {
      const read = fs.readSync(fd, buffer, length, buffer.length - length, null);
      if (read === 0) break;
      length += read;
    }
  } catch {
    return null;
  }
  return length > max ? null : buffer.subarray(0, length).toString('utf8');
}

export function parseEvent(text) {
  if (typeof text !== 'string' || text.length === 0) return null;
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

export function trackedSpawn(children, spawn = childProcess.spawn) {
  return (command, args, options) => {
    const child = spawn(command, args, options);
    children.add(child);
    child.on('close', () => children.delete(child));
    child.on('error', () => children.delete(child));
    return child;
  };
}

export function stopAll(children) {
  for (const child of children) {
    try { child.kill('SIGKILL'); } catch {}
  }
  children.clear();
}

export async function report(text, settings = {}) {
  const {
    relayRequest = relay,
    allowUnsigned = developmentCourierAllowed,
    spawn = childProcess.spawn,
    children = new Set(),
    root,
  } = settings;
  const request = decisionRequest(parseEvent(text));
  if (request === null) return { ok: false, reason: 'event' };
  const options = { allowUnsigned: allowUnsigned() === true, wait: WAIT_SECONDS, spawn: trackedSpawn(children, spawn) };
  if (root !== undefined) options.root = root;
  try {
    return await relayRequest(request, options);
  } catch {
    return { ok: false, reason: 'relay' };
  }
}

function isEntryPoint() {
  const invoked = process.argv[1];
  if (typeof invoked !== 'string' || invoked === '') return false;
  const real = (file) => { try { return fs.realpathSync.native(file); } catch { return file; } };
  return real(invoked) === real(fileURLToPath(import.meta.url));
}

let entry = false;
try { entry = isEntryPoint(); } catch {}
if (entry) {
  const children = new Set();
  for (const signal of SIGNALS) {
    process.on(signal, () => {
      stopAll(children);
      process.exit(0);
    });
  }
  const text = readInput();
  report(text, { children })
    .catch(() => null)
    .finally(() => {
      stopAll(children);
      process.exitCode = 0;
    });
}
