'use strict';

const assert = require('node:assert/strict');
const path = require('node:path');
const test = require('node:test');

const MODULE = path.resolve(__dirname, '../../hooks/lib/zensu-cli-words-v1.js');
const words = require(MODULE);

test('the search skips every flag and the word a flag without = takes, an empty word, and stops at --', () => {
  const cases = [
    [['features', 'create'], ['features', 'create']],
    [['--api-url', 'https://h', 'features', 'create'], ['features', 'create']],
    [['features', '--product', 'p1', 'create', '--title', 'T'], ['features', 'create']],
    [['-p', 'p1', 'features', 'create'], ['features', 'create']],
    [['--product=p1', 'features', 'create'], ['features', 'create']],
    [['-p=p1', 'features'], ['features']],
    [['-abc', 'features', 'create'], ['features', 'create']],
    [['-', 'features'], ['features']],
    [['---x', 'value', 'features'], ['features']],
    [['', 'features', '', 'create'], ['features', 'create']],
    [['--', 'features', 'create'], []],
    [['features', '--', 'create'], ['features']],
    [['work', '--product', 'p1', 'policy', 'set'], ['work', 'policy', 'set']],
    [['work', 'policy', 'set', 'extra'], ['work', 'policy', 'set']],
    [['features', '--title'], ['features']],
    [['--title'], []],
    [[], []],
  ];
  for (const [args, expected] of cases) {
    const before = args.slice();
    assert.deepEqual(words.commandWords(args), expected, JSON.stringify(args));
    assert.deepEqual(args, before, JSON.stringify(args));
  }
});

test('the search returns at most three plain words, in input order, for any input', () => {
  const alphabet = ['--', '-', '', '-p', '-p=1', '--x', '--x=1', '-ab', '---y', 'a', 'b', 'features', 'work', 'policy'];
  let seed = 20261021;
  const next = () => {
    seed = (seed * 1103515245 + 12345) % 2147483648;
    return seed;
  };
  for (let round = 0; round < 5000; round += 1) {
    const args = Array.from({ length: next() % 9 }, () => alphabet[next() % alphabet.length]);
    const found = words.commandWords(args);
    assert.ok(found.length <= 3, JSON.stringify(args));
    let from = 0;
    for (const word of found) {
      assert.ok(word !== '' && !word.startsWith('-'), JSON.stringify(args));
      const at = args.indexOf(word, from);
      assert.ok(at >= from, JSON.stringify(args));
      from = at + 1;
    }
  }
});

test('a noun is canonical or empty, and every alias names a canonical noun', () => {
  assert.deepEqual([...words.NOUNS], [
    'products', 'features', 'subfeatures', 'dependencies', 'roadmap', 'tiers', 'security', 'journeys', 'mocks', 'design',
    'link', 'ci', 'ghost', 'wiki', 'doc', 'knowledge', 'pulse', 'ai-work', 'work', 'plan', 'meta', 'org', 'auth', 'codex',
  ]);
  assert.deepEqual({ ...words.NOUN_ALIASES }, {
    product: 'products',
    feature: 'features',
    subfeature: 'subfeatures',
    deps: 'dependencies',
    roadmaps: 'roadmap',
    tier: 'tiers',
    sec: 'security',
    journey: 'journeys',
    mock: 'mocks',
    docs: 'doc',
    kb: 'knowledge',
    'wiki-pages': 'wiki',
  });
  for (const [alias, noun] of Object.entries(words.NOUN_ALIASES)) {
    assert.ok(words.NOUNS.includes(noun), alias);
    assert.ok(!words.NOUNS.includes(alias), alias);
    assert.equal(words.commandNoun(alias), noun);
  }
  for (const noun of words.NOUNS) assert.equal(words.commandNoun(noun), noun);
  for (const word of ['api', 'Features', '', 'constructor', '__proto__', 'toString', undefined, null]) {
    assert.equal(words.commandNoun(word), '', String(word));
  }
});

test('the work verb alias reads repos as repositories, and no other noun has a verb alias', () => {
  assert.deepEqual(Object.keys(words.VERB_ALIASES), ['work']);
  assert.deepEqual({ ...words.VERB_ALIASES.work }, { repos: 'repositories' });
  assert.equal(words.commandVerb('work', 'repos'), 'repositories');
  assert.equal(words.commandVerb('work', 'repositories'), 'repositories');
  assert.equal(words.commandVerb('work', 'list'), 'list');
  assert.equal(words.commandVerb('work', undefined), undefined);
  assert.equal(words.commandVerb('plan', 'repos'), 'repos');
  assert.equal(words.commandVerb('features', 'repos'), 'repos');
  assert.equal(words.commandVerb('', 'repos'), 'repos');
  assert.equal(words.commandVerb('work', 'constructor'), 'constructor');
});

test('a group is a verb whose third word picks the command, under either spelling of the verb', () => {
  assert.deepEqual(Object.fromEntries(Object.entries(words.GROUPS).map(([noun, verbs]) => [noun, [...verbs]])), {
    work: ['policy', 'repositories'],
    plan: ['followup'],
    wiki: ['images'],
  });
  for (const [noun, verb] of [['work', 'policy'], ['work', 'repositories'], ['work', 'repos'], ['plan', 'followup'], ['wiki', 'images']]) {
    assert.equal(words.isGroup(noun, verb), true, `${noun} ${verb}`);
  }
  for (const [noun, verb] of [['plan', 'followups'], ['work', 'list'], ['work', ''], ['features', 'policy'], ['plan', 'repos'], ['wiki', 'image'], ['wiki', 'list'], ['', ''], ['work', undefined]]) {
    assert.equal(words.isGroup(noun, verb), false, `${noun} ${verb}`);
  }
});

test('update is the one top-level leaf the gates read, under its own name, and no noun or alias is a leaf', () => {
  assert.deepEqual({ ...words.LEAVES }, { update: '--check' });
  assert.equal(words.isLeaf('update'), true);
  assert.equal(words.commandNoun('update'), 'update');
  assert.ok(!words.NOUNS.includes('update'));
  for (const word of [...words.NOUNS, ...Object.keys(words.NOUN_ALIASES), 'Update', 'upgrade', '', 'constructor', '__proto__', 'toString', 'hasOwnProperty', undefined, null]) {
    assert.equal(words.isLeaf(word), false, String(word));
  }
});

test('a leaf call and a call of a verb with read flags read as such a flag only when pflag is certain to set that flag to true', () => {
  const cases = [
    [['update'], ''],
    [['update', '--check'], '--check'],
    [['update', '--check', '--json'], '--check'],
    [['--api-url', 'https://h', 'update', '--check'], '--check'],
    [['--api-url=https://h', 'update', '--check'], '--check'],
    [['--check=1', 'update'], '--check'],
    [['update', '--check=false', '--check'], ''],
    [['update', '--check=true', '--check'], '--check'],
    [['update', '--check', '--api-url', '--', '--check=false'], ''],
    [['update', '--check', '--api-url', '--', '--check'], '--check'],
    [['update', '--api-url', '--', '--check'], ''],
    [['update', '--check', '--', '--check=false'], ''],
    [['update', '--json', '--check'], ''],
    [['update', '--api-url', '--check'], ''],
    [['update', '-p', '--check'], ''],
    [['update', '--check', '--check=false'], ''],
    [['update', '--', '--check'], ''],
    [['update', '-c'], ''],
    [['update', '--checks'], ''],
    [['update', '--check='], ''],
    [['update', '-check'], ''],
    [['--json', '--api-url', 'update', '--check'], ''],
    [['--json', 'x', 'update', '--check'], '--check'],
    [['update', '--json', '--api-url', 'https://h', '--check'], '--check'],
    [[], ''],
  ];
  for (const value of ['1', 't', 'T', 'TRUE', 'true', 'True']) cases.push([['update', `--check=${value}`], '--check']);
  for (const value of ['0', 'f', 'F', 'FALSE', 'false', 'False', 'yes', 'on', 'TRUE ', ' true', 'tRUE']) cases.push([['update', `--check=${value}`], '']);
  for (const [args, expected] of cases) {
    const before = args.slice();
    assert.equal(words.leafVerb('update', args), expected, JSON.stringify(args));
    assert.deepEqual(args, before, JSON.stringify(args));
  }
  for (const noun of ['features', 'auth', '', 'Update', undefined]) {
    assert.equal(words.leafVerb(noun, ['update', '--check']), '', String(noun));
  }
  assert.deepEqual(JSON.parse(JSON.stringify(words.READ_FLAGS)), { codex: { trust: ['--preview', '--json'] } });
  const trustCases = [
    [[], ''],
    [['--preview'], '--preview'],
    [['--json'], '--json'],
    [['--preview', '--json'], '--preview'],
    [['--json', '--preview'], '--json'],
    [['--preview=true'], '--preview'],
    [['--preview', '--json=false'], '--preview'],
    [['--json', '--preview=false'], '--json'],
    [['--from', '0.13.0', '--preview'], '--preview'],
    [['--from=0.13.0', '--json'], '--json'],
    [['--diff', '--from', '0.13.0', '--preview'], '--preview'],
    [['--preview=false'], ''],
    [['--preview', '--preview=0'], ''],
    [['--preview=false', '--json=false'], ''],
    [['--from', '--preview'], ''],
    [['--diff'], ''],
    [['--diff', '--preview'], ''],
    [['--', '--preview'], ''],
    [['--preview', '--', '--preview=false'], ''],
    [['--previews'], ''],
    [['-preview'], ''],
  ];
  for (const [flags, expected] of trustCases) {
    const args = ['codex', 'trust', ...flags], before = args.slice();
    assert.equal(words.readFlag('codex', 'trust', args), expected, JSON.stringify(args));
    assert.deepEqual(args, before, JSON.stringify(args));
  }
  for (const [args, expected] of [
    [['codex', '--diff', '--api-url', 'trust', '--preview'], ''],
    [['--diff', '--api-url', 'codex', 'trust', '--json'], ''],
    [['codex', '--preview=true', 'trust'], '--preview'],
    [['--api-url', 'https://h', 'codex', 'trust', '--json'], '--json'],
  ]) {
    assert.equal(words.readFlag('codex', 'trust', args), expected, JSON.stringify(args));
  }
  for (const [noun, verb] of [['codex', ''], ['codex', undefined], ['codex', 'Trust'], ['codex', 'constructor'], ['features', 'create'], ['update', ''], ['', 'trust'], ['constructor', 'trust'], ['__proto__', 'toString'], [undefined, undefined]]) {
    assert.equal(words.readFlag(noun, verb, ['codex', 'trust', '--preview', '--json']), '', `${noun} ${verb}`);
  }
});

test('a help word counts as help only where cobra is certain to read it as one: before --, not where a flag may take it as its value, and not when another help word or a shorthand cluster that holds h switches help off', () => {
  const cases = [
    [['auth', 'token', '--help'], true],
    [['auth', 'token', '-h'], true],
    [['--help', 'auth', 'token'], true],
    [['auth', '--help', 'token'], true],
    [['auth', 'token', '--api-url=https://h', '--help'], true],
    [['auth', 'token', '--api-url', 'https://h', '--help'], true],
    [['auth', 'token', '--api-url', '--help'], false],
    [['update', '--api-url', '-h'], false],
    [['update', '-p', '--help'], false],
    [['update', '--json', '--help'], false],
    [['auth', 'token', '--', '--help'], false],
    [['auth', 'token', '--api-url', '--', '--help'], false],
    [['auth', 'token', '--help=false'], false],
    [['auth', 'token', '--help', '--help=false'], false],
    [['update', '-h', '-h=0'], false],
    [['update', '-h', '--help=f'], false],
    [['update', '--help', '--', '--help=false'], false],
    [['auth', 'token', '--help', '--help=true'], true],
    [['auth', 'token', '-h=1'], true],
    [['auth', 'token', '--help', '--help='], false],
    [['auth', 'token', '--help', '-hh=false'], false],
    [['update', '-h', '-hh=0'], false],
    [['auth', 'token', '--help', '-hh'], false],
    [['update', '--help', '-xh=1'], false],
    [['ai-work', 'recover', '-h', '--', '-hh=false'], false],
    [['auth', 'token', '--help', '-p', 'x'], true],
    [['auth', 'token', '--helps'], false],
    [['ai-work', '--archive', 'd', '--confirm', '--api-url', 'recover', '--help'], false],
    [['auth', '--api-url', 'https://h', 'token', '--help'], true],
    [['ai-work', 'recover', '--json', '--session', 'k', '--help'], true],
    [['wiki', 'images', '--json', '--api-url', 'upload', '--help'], false],
    [['wiki', 'images', 'upload', '--json', '--api-url', 'https://h', '--help'], true],
    [['auth', 'token'], false],
    [[], false],
  ];
  for (const [args, expected] of cases) {
    const before = args.slice();
    assert.equal(words.helpRequested(args), expected, JSON.stringify(args));
    assert.deepEqual(args, before, JSON.stringify(args));
  }
});

test('the tables are frozen, so no caller can widen or narrow the rule', () => {
  for (const table of [words.NOUNS, words.LEAVES, words.NOUN_ALIASES, words.VERB_ALIASES, words.VERB_ALIASES.work, words.GROUPS, words.GROUPS.work, words.GROUPS.plan, words.GROUPS.wiki, words.READ_FLAGS, words.READ_FLAGS.codex, words.READ_FLAGS.codex.trust]) {
    assert.ok(Object.isFrozen(table));
  }
  assert.throws(() => { words.NOUN_ALIASES.wo = 'work'; }, TypeError);
  assert.equal(words.commandNoun('wo'), '');
  assert.throws(() => { words.LEAVES.upgrade = '--dry-run'; }, TypeError);
  assert.equal(words.isLeaf('upgrade'), false);
  assert.throws(() => { words.READ_FLAGS.codex.trust.push('--diff'); }, TypeError);
  assert.equal(words.readFlag('codex', 'trust', ['codex', 'trust', '--diff']), '');
});
