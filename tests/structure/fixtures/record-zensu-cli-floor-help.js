'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { commands, laterCommands } = require('../lib-skill-free-text.js');
const { REQUIRED } = require('../../../hooks/lib/ai-work-preflight-v1.js');

function run(binary, args) {
  const result = spawnSync(binary, args, {
    encoding: 'utf8',
    env: Object.assign({}, process.env, { ZENSU_NO_UPDATE_CHECK: '1' }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`${binary} ${args.join(' ')} exited ${result.status}: ${result.stderr}`);
  return result.stdout;
}

function main(argv) {
  const [source, binary = 'zensu', floorFixture] = argv;
  if (!source) {
    console.error([
      'usage: record-zensu-cli-floor-help.js "<archive> of the zensu-cli v<floor> release, sha256 <digest>" [<zensu binary>] > tests/structure/fixtures/zensu-cli-<floor>-floor-help.json',
      '       record-zensu-cli-floor-help.js "<source of a later release>" <zensu binary> <floor fixture> > tests/structure/fixtures/zensu-cli-<version>-later-help.json',
    ].join('\n'));
    return 2;
  }
  const root = path.resolve(__dirname, '..', '..', '..');
  const version = run(binary, ['--version']).split('\n')[0];
  const helpOf = (names) => Object.fromEntries(names.flatMap((command) => {
    try {
      return [[command, run(binary, [...command.split(' '), '--help'])]];
    } catch (error) {
      console.error(`left out ${command}: ${error.message.trim()}`);
      return [];
    }
  }));
  const recorded = floorFixture
    ? { version, source, commands: helpOf(laterCommands(root, JSON.parse(fs.readFileSync(floorFixture, 'utf8')))) }
    : {
      version,
      source,
      help: Object.fromEntries(Object.keys(REQUIRED).map((sub) => [sub, run(binary, ['ai-work', sub, '--help'])])),
      commands: helpOf(commands(root)),
    };
  process.stdout.write(`${JSON.stringify(recorded, null, 2)}\n`);
  return 0;
}

process.exitCode = main(process.argv.slice(2));
