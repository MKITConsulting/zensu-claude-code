#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const path = require('node:path');

const MAX_DEPENDENCIES = 1000;
const MAX_EVIDENCE = 2000;
const MAX_REQUEST_BYTES = 1024 * 1024;
const MAX_LINE_FILE_BYTES = 8 * 1024 * 1024;
const SHOWN_EVIDENCE = 120;
const GONE_LIFECYCLES = Object.freeze(['archived', 'removed']);
const HUB_MINIMUM = 5;
const KINDS = Object.freeze(['requires', 'uses']);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const REFERENCE_RE = /^([^:\r\n]+):([1-9][0-9]{0,8})(?![0-9])/;
const HOME_PATH_RE = /(?:^|[^\w.])(?:\/(?:Users|home)\/[^/\s]+\/|[A-Za-z]:[\\/]Users[\\/])/;
const MARKDOWN_RE = /[\\`*|<>[\]~&]|(?<![a-z0-9])_|_(?![a-z0-9])/gi;
const BREAK_RE = /[\t\n\v\f\r\u0085\u2028\u2029\ufeff]+/g;
const HIDDEN_RE = /[\p{Cc}\p{Cf}\p{Cs}\p{Default_Ignorable_Code_Point}]+/gu;
const CANDIDATE_IDS = 'candidate-ids.json';
const DEPENDENCY_IDS = 'dependency-ids.json';
const SHOWN = 'shown.json';
const SHOWN_TEXT = 'shown.md';
const USAGE = [
  'usage: ghost-scan-lists.js check --dir <dir> --repo <dir> [--repo <dir> ...]',
  '       ghost-scan-lists.js show --dir <dir>',
  '       ghost-scan-lists.js compare --shown <dir> --now <dir>',
].join('\n');
const VERBS = Object.freeze({
  check: { dir: 'one', repo: 'many' },
  show: { dir: 'one' },
  compare: { shown: 'one', now: 'one' },
});

class Refusal extends Error {}

function refuse(message) {
  throw new Refusal(message);
}

function clean(value, limit) {
  const text = String(value === undefined || value === null ? '' : value).replace(BREAK_RE, ' ').replace(HIDDEN_RE, '\ufffd').trim();
  const signs = Array.from(text);
  return limit && signs.length > limit ? `${signs.slice(0, limit).join('')}\u2026 (${signs.length - limit} more characters)` : text;
}

function cell(value, limit) {
  return clean(value, limit).replace(/\\/g, '\\\\').replace(/\|/g, '\\|');
}

function plain(value, limit) {
  return clean(value, limit).replace(MARKDOWN_RE, '\\$&');
}

function table(head, rows) {
  const line = (cells) => `| ${cells.join(' | ')} |`;
  return [line(head), line(head.map(() => '---')), ...rows.map(line)];
}

function parseArgs(argv) {
  const [verb, ...rest] = argv;
  const spec = Object.prototype.hasOwnProperty.call(VERBS, verb) ? VERBS[verb] : null;
  if (!spec) refuse(USAGE);
  const flags = {};
  for (let index = 0; index < rest.length; index += 2) {
    const name = rest[index].startsWith('--') ? rest[index].slice(2) : '';
    const value = rest[index + 1];
    if (!Object.prototype.hasOwnProperty.call(spec, name) || !value) refuse(USAGE);
    if (spec[name] === 'many') flags[name] = [...(flags[name] || []), value];
    else if (flags[name] === undefined) flags[name] = value;
    else refuse(`--${name} is given twice`);
  }
  for (const name of Object.keys(spec)) {
    if (flags[name] === undefined) refuse(USAGE);
  }
  return { verb, flags };
}

function readJson(dir, name, required) {
  const file = path.join(dir, name);
  let text;
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (error) {
    if (error.code === 'ENOENT' && !required) return undefined;
    refuse(`cannot read ${file}: ${error.code || error.message}`);
  }
  try {
    return JSON.parse(text);
  } catch {
    return refuse(`${file} holds no valid JSON`);
  }
}

function rowsOf(value, file) {
  if (value === null) return [];
  const list = Array.isArray(value) ? value : value && value.data;
  if (list === null) return [];
  if (!Array.isArray(list)) refuse(`${file} holds no list`);
  if (!Array.isArray(value) && Number.isInteger(value.total) && value.total !== list.length) {
    refuse(`${file} holds ${list.length} of ${value.total} rows, so it is incomplete`);
  }
  return list;
}

function slugIndex(slugs) {
  const exact = new Set(slugs);
  const folded = new Map();
  for (const slug of exact) {
    const key = slug.toLowerCase();
    folded.set(key, folded.has(key) ? null : slug);
  }
  return (slug) => (exact.has(slug) ? slug : folded.get(String(slug).toLowerCase()) || null);
}

function sourceLine(repos, evidence) {
  const match = REFERENCE_RE.exec(evidence);
  if (!match) return { problem: 'evidence must start with <file>:<line>, the file relative to the repository root' };
  const name = match[1].trim();
  const wanted = Number(match[2]);
  if (path.isAbsolute(name) || path.win32.isAbsolute(name) || name.startsWith('~')) {
    return { problem: `evidence names the absolute path ${clean(name, 200)}; name the file relative to the repository root` };
  }
  let found = null;
  const hits = [];
  for (const repo of repos) {
    let file;
    let root;
    let lines;
    try {
      root = fs.realpathSync(repo);
      file = fs.realpathSync(path.resolve(root, name));
      if (!file.startsWith(root + path.sep)) continue;
      const stat = fs.statSync(file);
      if (!stat.isFile() || stat.size > MAX_LINE_FILE_BYTES) continue;
      lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
    } catch {
      continue;
    }
    if (lines[lines.length - 1] === '') lines.pop();
    if (wanted <= lines.length) hits.push({ repo: path.basename(root), text: lines[wanted - 1].trim() });
    else found = lines.length;
  }
  if (hits.length > 0) {
    const text = hits.length === 1 ? hits[0].text : hits.map((hit) => `in ${hit.repo}: ${clean(hit.text, 80)}`).join('; ');
    return { reference: `${name}:${wanted}`, text };
  }
  if (found !== null) return { problem: `evidence names line ${wanted} of ${clean(name, 200)}, which has ${found} lines` };
  return { problem: `evidence names ${clean(name, 200)}, which is no file in the repository` };
}

function chainBetween(edges, from, to) {
  const before = new Map([[from, null]]);
  const queue = [from];
  while (queue.length > 0) {
    const at = queue.shift();
    if (at === to) {
      const chain = [];
      for (let slug = to; slug !== null; slug = before.get(slug)) chain.unshift(slug);
      return chain;
    }
    for (const next of edges.get(at) || []) {
      if (!before.has(next)) {
        before.set(next, at);
        queue.push(next);
      }
    }
  }
  return null;
}

function addEdge(edges, from, to) {
  if (!edges.has(from)) edges.set(from, new Set());
  edges.get(from).add(to);
}

function entryProblem(entry) {
  if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return 'is no object';
  for (const name of ['dependentSlug', 'prerequisiteSlug']) {
    if (typeof entry[name] !== 'string' || entry[name].trim() === '') return `${name} is missing`;
  }
  if (!KINDS.includes(entry.kind)) return `kind must be ${KINDS.join(' or ')}`;
  if (typeof entry.confidenceScore !== 'number' || !(entry.confidenceScore >= 0 && entry.confidenceScore <= 1)) {
    return 'confidenceScore must be a number from 0 to 1';
  }
  if (typeof entry.evidence !== 'string' || entry.evidence.trim() === '') return 'evidence is missing';
  const length = Array.from(entry.evidence).length;
  if (length > MAX_EVIDENCE) return `evidence holds ${length} characters, at most ${MAX_EVIDENCE} are allowed`;
  return '';
}

function productFeatures(dir) {
  return rowsOf(readJson(dir, 'features.json', true), 'features.json')
    .filter((feature) => feature && typeof feature.slug === 'string' && !GONE_LIFECYCLES.includes(feature.lifecycle));
}

function requestBytes(value) {
  const text = JSON.stringify(value);
  return Buffer.byteLength(text) + 5 * (text.match(/[<>&]/g) || []).length;
}

function check({ dir, repo }) {
  const entries = rowsOf(readJson(dir, 'dependencies.json', true), 'dependencies.json');
  const candidates = rowsOf(readJson(dir, 'candidates.json', false) || [], 'candidates.json');
  const features = productFeatures(dir);
  const known = rowsOf(readJson(dir, 'known.json', true), 'known.json')
    .filter((row) => row && row.dependent && row.prerequisite);
  const candidateSlugs = candidates.map((row) => (typeof row === 'string' ? row : row && row.slug)).filter((slug) => typeof slug === 'string' && slug !== '');
  if (candidateSlugs.length !== candidates.length) refuse('candidates.json names a candidate without a slug');
  const candidateOf = slugIndex(candidateSlugs);
  const featureOf = slugIndex(features.map((feature) => feature.slug));
  const resolve = (slug) => candidateOf(slug) || featureOf(slug);
  const featureBySlug = new Map(features.map((feature) => [feature.slug, feature]));
  const knownKinds = new Map(known.map((row) => [`${row.dependent.slug}\n${row.prerequisite.slug}`, row.kind]));
  const errors = [];
  const warnings = [];
  const rows = [];
  const first = new Map();

  if (entries.length > MAX_DEPENDENCIES) errors.push(`${entries.length} dependencies, at most ${MAX_DEPENDENCIES} fit into one scan`);
  entries.forEach((entry, index) => {
    const at = `dependency ${index}`;
    const problem = entryProblem(entry);
    if (problem) {
      errors.push(`${at}: ${problem}`);
      return;
    }
    const dependent = resolve(entry.dependentSlug);
    const prerequisite = resolve(entry.prerequisiteSlug);
    const pair = `${clean(entry.dependentSlug, 120)} ${entry.kind} ${clean(entry.prerequisiteSlug, 120)}`;
    if (!dependent || !prerequisite) {
      const slug = dependent ? entry.prerequisiteSlug : entry.dependentSlug;
      errors.push(`${at}: ${clean(slug, 120)} is neither a candidate of this scan nor a feature the product lists`);
      return;
    }
    if (dependent === prerequisite) {
      errors.push(`${at}: ${clean(dependent, 120)} cannot depend on itself`);
      return;
    }
    const key = `${dependent}\n${prerequisite}`;
    if (first.has(key)) {
      errors.push(`${at}: ${pair} repeats dependency ${first.get(key)}; keep one entry per pair`);
      return;
    }
    first.set(key, index);
    const one = featureBySlug.get(dependent);
    const other = featureBySlug.get(prerequisite);
    if (one && other && (one.parent_feature_id === other.id || other.parent_feature_id === one.id)) {
      errors.push(`${at}: ${pair} links a feature and its own sub-feature, which is no dependency`);
      return;
    }
    const source = sourceLine(repo, entry.evidence.trim());
    if (source.problem) errors.push(`${at}: ${pair}: ${source.problem}`);
    else if (HOME_PATH_RE.test(entry.evidence)) warnings.push(`${at}: ${pair}: evidence seems to name a path of this computer; write it relative to the repository root, because the evidence becomes a note in Zensu`);
    if (knownKinds.has(key)) {
      const kind = knownKinds.get(key);
      warnings.push(`${at}: the product has ${clean(dependent, 120)} ${clean(kind, 20)} ${clean(prerequisite, 120)} already${kind === entry.kind ? '' : `, this entry says ${entry.kind}`}; leave it out`);
    }
    rows.push({ index, dependent, prerequisite, kind: entry.kind, confidence: entry.confidenceScore, source });
  });

  const edges = new Map();
  for (const row of known) {
    if (row.kind === 'requires') addEdge(edges, row.dependent.slug, row.prerequisite.slug);
  }
  for (const row of rows.filter((entry) => entry.kind === 'requires').sort((a, b) => b.confidence - a.confidence || a.index - b.index)) {
    const chain = chainBetween(edges, row.prerequisite, row.dependent);
    if (chain) errors.push(`dependency ${row.index}: closes a cycle: ${[row.dependent, ...chain].map((slug) => clean(slug, 120)).join(' requires ')}`);
    else addEdge(edges, row.dependent, row.prerequisite);
  }

  const users = new Map();
  for (const row of rows) addEdge(users, row.prerequisite, row.dependent);
  const scanned = candidateSlugs.length > 0 ? candidateSlugs : features.map((feature) => feature.slug);
  const population = new Set([...scanned, ...rows.flatMap((row) => [row.dependent, row.prerequisite])]).size;
  for (const [slug, dependents] of users) {
    if (dependents.size >= HUB_MINIMUM && dependents.size * 2 > population) {
      warnings.push(`${dependents.size} of ${population} features depend on ${clean(slug, 120)}; keep only those that call its capability themselves, not through shared code`);
    }
  }

  const bytes = requestBytes({ candidates, dependencies: entries });
  if (bytes > MAX_REQUEST_BYTES) errors.push(`candidates.json and dependencies.json alone take ${bytes} bytes, the whole request may take ${MAX_REQUEST_BYTES}`);

  const lines = [...errors.map((text) => `ERROR ${text}`), ...warnings.map((text) => `WARNING ${text}`)];
  if (rows.length > 0) {
    lines.push(...table(['#', 'Dependent', 'Kind', 'Prerequisite', 'Confidence', 'Source line', 'Text there'], rows.map((row) => [
      row.index, cell(row.dependent, 120), row.kind, cell(row.prerequisite, 120), row.confidence,
      cell(row.source.reference, 200), cell(row.source.text, 160),
    ])), '');
  }
  const requires = rows.filter((row) => row.kind === 'requires').length;
  lines.push(errors.length > 0
    ? `REFUSED fix every ERROR above (${errors.length}) before you send the scan`
    : `CHECKED ${rows.length} dependencies: ${requires} requires, ${rows.length - requires} uses`);
  return { lines, status: errors.length > 0 ? 1 : 0 };
}

function scanRows(dir, name, required) {
  const value = readJson(dir, name, required);
  if (value === undefined) return null;
  const rows = rowsOf(value, name);
  for (const row of rows) {
    if (!row || !UUID_RE.test(row.id) || !UUID_RE.test(row.ghost_scan_id) || typeof row.review_status !== 'string') {
      refuse(`${path.join(dir, name)} holds a row without an id, a scan or a review status`);
    }
  }
  return rows;
}

function readScan(dir) {
  const candidates = scanRows(dir, 'candidates.json', true);
  const dependencies = scanRows(dir, 'dependencies.json', false);
  const scans = new Set([...candidates, ...(dependencies || [])].map((row) => row.ghost_scan_id.toLowerCase()));
  if (scans.size > 1) refuse(`${dir} holds the lists of ${scans.size} scans`);
  const label = (row) => `${clean(row.dependent_slug, 120)} ${clean(row.kind, 20)} ${clean(row.prerequisite_slug, 120)}`;
  return {
    scan: [...scans][0] || null,
    candidates,
    dependencies: dependencies || [],
    dependenciesRead: dependencies !== null,
    waiting: {
      candidates: candidates.filter((row) => row.review_status === 'approved' && !row.created_feature_id),
      dependencies: (dependencies || []).filter((row) => row.review_status === 'approved' && !row.apply_action),
    },
    label,
  };
}

function show({ dir }) {
  for (const name of [CANDIDATE_IDS, DEPENDENCY_IDS, SHOWN, SHOWN_TEXT]) {
    if (fs.existsSync(path.join(dir, name))) refuse(`${dir} holds a shown list already; read both lists into a new directory, show that one and ask again`);
  }
  const state = readScan(dir);
  const { candidates, dependencies } = state.waiting;
  const features = productFeatures(dir);
  const bySlug = new Map(features.map((feature) => [feature.slug, feature]));
  const featureOf = slugIndex([...bySlug.keys()]);
  const productHas = (slug) => bySlug.get(featureOf(slug));
  const lines = [`Features this apply takes: ${candidates.length}`];
  if (candidates.length > 0) {
    const count = (list) => (Array.isArray(list) ? list.length : 0);
    const length = (value) => (typeof value === 'string' && value !== '' ? `${Array.from(value).length} characters` : 'none');
    const extra = [['Priority', 'priority'], ['Effort', 'estimated_effort']].filter(([, name]) => candidates.some((row) => row[name]));
    lines.push('', ...table([
      '#', 'Slug', 'Title', 'Feature', 'Component', 'Classification', ...extra.map(([head]) => head), 'Description', 'Source', 'Tests', 'Docs',
    ], candidates.map((row, index) => {
      const existing = productHas(row.candidate_slug);
      const own = (value) => (existing ? 'unchanged' : value);
      const component = row.component_slug ? `${plain(row.component_slug, 120)}${row.component_exists === false ? ' (new)' : ''}` : 'none';
      return [
        index + 1, plain(row.candidate_slug, 120), plain(existing && existing.title ? existing.title : row.candidate_title, 160), existing ? 'exists' : 'new',
        row.component_slug && row.component_exists === false ? component : own(component),
        own(row.security_classification ? plain(row.security_classification, 40) : 'confidential (not set)'),
        ...extra.map(([, name]) => own(row[name] ? plain(row[name], 40) : 'none')),
        own(length(row.description)), count(row.detected_source_files), count(row.detected_test_files), count(row.detected_doc_files),
      ];
    })));
    const legend = [
      [(row) => productHas(row.candidate_slug), 'exists: the product has this feature already. The apply links these files to it and leaves the rest as it is'],
      [(row) => row.component_slug && row.component_exists === false, '(new): the product lacks this component. The apply creates it'],
      [(row) => count(row.detected_doc_files) > 1, 'Docs: a feature keeps one document of each type, so the apply can link fewer than listed'],
    ].filter(([applies]) => candidates.some(applies)).map(([, text]) => text);
    if (legend.length > 0) lines.push('', ...legend);
  }
  lines.push('', state.dependenciesRead ? `Dependencies this apply takes: ${dependencies.length}` : 'Dependencies: not read, so this list names features only. An apply would also take the dependencies that are approved in this scan');
  if (dependencies.length > 0) {
    lines.push('', ...table(['#', 'Dependent', 'Kind', 'Prerequisite', 'Confidence', 'Evidence'], dependencies.map((row, index) => [
      index + 1, plain(row.dependent_slug, 120), plain(row.kind, 20), plain(row.prerequisite_slug, 120),
      plain(row.confidence_score, 10), plain(row.evidence, SHOWN_EVIDENCE),
    ])));
  }

  const open = [
    ...state.candidates.filter((row) => row.review_status === 'pending').map((row) => `feature ${plain(row.candidate_slug, 120)}`),
    ...state.dependencies.filter((row) => row.review_status === 'pending').map((row) => `dependency ${plain(state.label(row))}`),
  ];
  const undecided = state.dependenciesRead ? 'Undecided' : 'Undecided features';
  lines.push('', open.length > 0
    ? `${undecided}: ${open.length}. The apply closes the scan without them: ${open.join('; ')}`
    : `${undecided}: none`);

  const applied = state.candidates.filter((row) => row.created_feature_id).length;
  const added = state.dependencies.filter((row) => row.apply_action).length;
  if (applied + added > 0) {
    lines.push(`Applied before: ${applied} features${state.dependenciesRead ? ` and ${added} dependencies` : ''} of this scan. An apply closes its scan, so this one is probably closed, and an apply then answers scan_not_in_review`);
  }
  for (const row of candidates.filter((candidate) => !candidate.component_slug && !productHas(candidate.candidate_slug))) {
    lines.push(`No component: feature ${plain(row.candidate_slug, 120)}. It is new, so the server refuses the whole apply`);
  }

  const creates = slugIndex(state.candidates.filter((row) => row.created_feature_id || row.review_status === 'approved').map((row) => row.candidate_slug));
  const statusOf = new Map(state.candidates.map((row) => [row.candidate_slug, row.review_status]));
  for (const row of dependencies) {
    const reasons = [...new Set([row.dependent_slug, row.prerequisite_slug])]
      .filter((slug) => !creates(slug) && !productHas(slug))
      .map((slug) => `${plain(slug, 120)} is ${statusOf.has(slug) ? `a ${plain(statusOf.get(slug), 20)} candidate and ` : ''}no feature of the product`);
    if (reasons.length > 0) lines.push(`Skipped: dependency ${plain(state.label(row))}, because ${reasons.join(', and ')}`);
  }

  const store = (name, text) => fs.writeFileSync(path.join(dir, name), `${text}\n`, { flag: 'wx', mode: 0o600 });
  store(SHOWN_TEXT, lines.join('\n'));
  store(CANDIDATE_IDS, JSON.stringify(candidates.map((row) => row.id)));
  store(DEPENDENCY_IDS, JSON.stringify(dependencies.map((row) => row.id)));
  store(SHOWN, JSON.stringify({
    scan: state.scan,
    dependenciesRead: state.dependenciesRead,
    candidates: candidates.map((row) => ({ id: row.id.toLowerCase(), name: `feature ${clean(row.candidate_slug, 120)}` })),
    dependencies: dependencies.map((row) => ({ id: row.id.toLowerCase(), name: `dependency ${state.label(row)}` })),
  }));
  lines.unshift(`The whole list is also in ${path.join(dir, SHOWN_TEXT)}: read that file to its end when this output is cut. The texts it shortens are whole in the lists beside it.`, '');
  const shown = state.dependenciesRead ? `${candidates.length} features and ${dependencies.length} dependencies` : `${candidates.length} features and no dependencies, which were not read,`;
  lines.push('', `SHOWN ${shown} of scan ${state.scan || 'unknown'} in ${dir}`);
  return { lines, status: 0 };
}

function compare({ shown, now }) {
  const before = readJson(shown, SHOWN, true);
  const valid = before && ['candidates', 'dependencies'].every((kind) => Array.isArray(before[kind])
    && before[kind].every((row) => row && UUID_RE.test(row.id) && typeof row.name === 'string'));
  if (!valid) refuse(`${path.join(shown, SHOWN)} is no list that show wrote`);
  const state = readScan(now);
  if (before.scan && state.scan && before.scan !== state.scan) refuse(`the two directories hold different scans: ${before.scan} and ${state.scan}`);
  const was = new Map([...before.candidates, ...before.dependencies].map((row) => [row.id, row.name]));
  const is = new Map([
    ...state.waiting.candidates.map((row) => [row.id.toLowerCase(), `feature ${clean(row.candidate_slug, 120)}`]),
    ...state.waiting.dependencies.map((row) => [row.id.toLowerCase(), `dependency ${state.label(row)}`]),
  ]);
  const lines = before.dependenciesRead && !state.dependenciesRead
    ? ['UNREAD dependencies: the shown list had read them, this read has not']
    : [
      ...[...is].filter(([id]) => !was.has(id)).map(([, name]) => `ADDED ${plain(name)}`),
      ...[...was].filter(([id]) => !is.has(id)).map(([, name]) => `GONE ${plain(name)}`),
    ];
  if (lines.length > 0) return { lines: [...lines, 'CHANGED since the list was shown; show the new one and ask again'], status: 1 };
  return { lines: [state.dependenciesRead
    ? `SAME ${before.candidates.length} features and ${before.dependencies.length} dependencies still wait as shown`
    : `SAME ${before.candidates.length} features still wait as shown; the dependencies of the scan were not compared`], status: 0 };
}

function main(argv) {
  const { verb, flags } = parseArgs(argv);
  return { check, show, compare }[verb](flags);
}

if (require.main === module) {
  try {
    const { lines, status } = main(process.argv.slice(2));
    process.stdout.write(`${lines.join('\n')}\n`);
    process.exitCode = status;
  } catch (error) {
    process.stderr.write(`ghost-scan-lists: ${error instanceof Refusal ? error.message : `unexpected ${error.name}: ${clean(error.message, 300)}`}\n`);
    process.exitCode = 2;
  }
}

module.exports = { main, Refusal };
