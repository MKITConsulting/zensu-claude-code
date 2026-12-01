'use strict';

const COMMAND_DEPTH = 3;
const NOUNS = Object.freeze([
  'products', 'features', 'subfeatures', 'roadmap', 'tiers', 'security', 'journeys', 'mocks', 'design', 'link',
  'ci', 'ghost', 'wiki', 'doc', 'knowledge', 'pulse', 'ai-work', 'work', 'plan', 'meta', 'org', 'auth',
]);
const LEAVES = Object.freeze({ update: '--check' });
const TRUE_VALUES = Object.freeze(['1', 't', 'T', 'TRUE', 'true', 'True']);
const HELP_FLAGS = Object.freeze(['--help', '-h']);
const NOUN_ALIASES = Object.freeze({
  product: 'products',
  feature: 'features',
  subfeature: 'subfeatures',
  roadmaps: 'roadmap',
  tier: 'tiers',
  sec: 'security',
  journey: 'journeys',
  mock: 'mocks',
  docs: 'doc',
  kb: 'knowledge',
  'wiki-pages': 'wiki',
});
const VERB_ALIASES = Object.freeze({
  work: Object.freeze({ repos: 'repositories' }),
});
const GROUPS = Object.freeze({
  work: Object.freeze(['policy', 'repositories']),
  plan: Object.freeze(['followup']),
  wiki: Object.freeze(['images']),
});

const NOUN_LOOKUP = new Map([
  ...NOUNS.map((noun) => [noun, noun]),
  ...Object.keys(LEAVES).map((leaf) => [leaf, leaf]),
  ...Object.entries(NOUN_ALIASES),
]);
const VERB_LOOKUP = new Map(Object.entries(VERB_ALIASES).map(([noun, aliases]) => [noun, new Map(Object.entries(aliases))]));
const GROUP_LOOKUP = new Map(Object.entries(GROUPS).map(([noun, verbs]) => [noun, new Set(verbs)]));

function takesNextWord(word) {
  return !word.includes('=') && (word.length === 2 || word[1] === '-');
}

function commandWords(args) {
  const words = [];
  for (let index = 0; index < args.length && words.length < COMMAND_DEPTH; index += 1) {
    const word = args[index];
    if (word === '--') break;
    if (word === '') continue;
    if (word.startsWith('-')) {
      if (takesNextWord(word)) index += 1;
      continue;
    }
    words.push(word);
  }
  return words;
}

function commandNoun(word) {
  return NOUN_LOOKUP.get(word) || '';
}

function commandVerb(noun, word) {
  const aliases = VERB_LOOKUP.get(noun);
  return (aliases && aliases.get(word)) || word;
}

function isGroup(noun, verb) {
  const verbs = GROUP_LOOKUP.get(noun);
  return Boolean(verbs && verbs.has(commandVerb(noun, verb)));
}

function isLeaf(noun) {
  return typeof noun === 'string' && Object.prototype.hasOwnProperty.call(LEAVES, noun);
}

function parsedAsFlag(args, index, end) {
  const before = index > 0 ? args[index - 1] : '';
  return (end === -1 || index < end) && !(before.startsWith('-') && takesNextWord(before));
}

function shorthandCluster(word, letters) {
  if (!/^-[^-]/.test(word)) return false;
  const cluster = word.slice(1).split('=')[0];
  return cluster.length > 1 && letters.some((letter) => cluster.includes(letter));
}

function certainlyTrue(args, names) {
  const end = args.indexOf('--');
  const letters = names.filter((flag) => /^-[^-]$/.test(flag)).map((flag) => flag.slice(1));
  let certain = false;
  for (let index = 0; index < args.length; index += 1) {
    if (shorthandCluster(args[index], letters)) return false;
    const name = names.find((flag) => args[index] === flag || args[index].startsWith(`${flag}=`));
    if (name === undefined) continue;
    if (args[index] !== name && !TRUE_VALUES.includes(args[index].slice(name.length + 1))) return false;
    if (parsedAsFlag(args, index, end)) certain = true;
  }
  return certain;
}

function leafVerb(noun, args) {
  if (!isLeaf(noun)) return '';
  return certainlyTrue(args, [LEAVES[noun]]) ? LEAVES[noun] : '';
}

function helpRequested(args) {
  return certainlyTrue(args, HELP_FLAGS);
}

module.exports = {
  GROUPS,
  LEAVES,
  NOUNS,
  NOUN_ALIASES,
  VERB_ALIASES,
  commandNoun,
  commandVerb,
  commandWords,
  helpRequested,
  isGroup,
  isLeaf,
  leafVerb,
};
