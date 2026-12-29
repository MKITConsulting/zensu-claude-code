'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { msysDrivePrefix } = require('./claude-path-v1.js');

function readConfigFile(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (_error) {
    return {};
  }
}

function mergeConfig(base, overlay) {
  if (overlay === null || typeof overlay !== 'object' || Array.isArray(overlay)) return overlay;
  const merged = base && typeof base === 'object' && !Array.isArray(base) ? Object.assign({}, base) : {};
  for (const key of Object.keys(overlay)) {
    if (key === '__proto__' || key === 'constructor' || key === 'prototype') continue;
    merged[key] = Object.prototype.hasOwnProperty.call(merged, key) ? mergeConfig(merged[key], overlay[key]) : overlay[key];
  }
  return merged;
}

function effectiveConfig(environment, base) {
  const at = (value) => path.resolve(base, msysDrivePrefix(value));
  if (environment.ZENSU_CONFIG) return readConfigFile(at(environment.ZENSU_CONFIG));
  const global = readConfigFile(at(`${environment.HOME || ''}/.zensu/config.json`));
  const projectDir = environment.CLAUDE_PROJECT_DIR;
  const project = projectDir ? readConfigFile(at(`${projectDir}/.zensu/config.json`)) : {};
  return mergeConfig(global, project);
}

function configHookEnabled(key, environment, base) {
  try {
    const config = effectiveConfig(environment, base);
    return !(config.hooks && config.hooks[key] === false);
  } catch (_error) {
    return true;
  }
}

function configHookOptedIn(key, environment, base) {
  try {
    const config = effectiveConfig(environment, base);
    return Boolean(config.hooks && config.hooks[key] === true);
  } catch (_error) {
    return false;
  }
}

function configHookEnabledStrict(key, environment, base) {
  const inputs = [environment.ZENSU_CONFIG, environment.HOME, environment.CLAUDE_PROJECT_DIR];
  if (inputs.some((value) => /[\r\n]/.test(value || ''))) return false;
  const at = (value) => path.resolve(base, msysDrivePrefix(value));
  const candidates = environment.ZENSU_CONFIG
    ? [environment.ZENSU_CONFIG]
    : [
      environment.HOME ? `${environment.HOME}/.zensu/config.json` : '',
      environment.CLAUDE_PROJECT_DIR ? `${environment.CLAUDE_PROJECT_DIR}/.zensu/config.json` : '',
    ].filter(Boolean);
  if (candidates.length === 0) return false;
  for (const candidate of candidates) {
    const file = at(candidate);
    try {
      fs.statSync(file);
    } catch (error) {
      if (error && error.code === 'ENOENT') continue;
      return false;
    }
    let value;
    try {
      value = JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch (_error) {
      return false;
    }
    if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
    const hooks = value.hooks;
    if (hooks === undefined) continue;
    if (!hooks || typeof hooks !== 'object' || Array.isArray(hooks)) return false;
    if (hooks[key] === false) return false;
  }
  return true;
}

function bashForDelegates(environment) {
  if (process.platform !== 'win32') return 'bash';
  const usable = (candidate) => {
    if (typeof candidate !== 'string' || !path.win32.isAbsolute(candidate)) return false;
    if (!['bash.exe', 'sh.exe', 'bash', 'sh'].includes(path.win32.basename(candidate).toLowerCase())) return false;
    try {
      return fs.statSync(candidate).isFile();
    } catch (_error) {
      return false;
    }
  };
  const candidates = [
    environment.SHELL,
    environment.CLAUDE_CODE_GIT_BASH_PATH,
    'C:\\Program Files\\Git\\bin\\bash.exe',
    'C:\\Program Files (x86)\\Git\\bin\\bash.exe',
  ];
  for (const directory of String(environment.PATH || environment.Path || '').split(path.win32.delimiter)) {
    if (directory && fs.existsSync(path.win32.join(directory, 'git.exe'))) {
      candidates.push(path.win32.join(directory, '..', 'bin', 'bash.exe'));
    }
  }
  return candidates.find(usable) || null;
}

module.exports = {
  bashForDelegates,
  configHookEnabled,
  configHookEnabledStrict,
  configHookOptedIn,
  effectiveConfig,
};
