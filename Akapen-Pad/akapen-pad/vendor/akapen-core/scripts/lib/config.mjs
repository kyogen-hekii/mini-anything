import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const DEFAULTS = { reviewDir: 'review', contextFile: 'CONTEXT.md', adrDir: 'docs/adr', openBrowser: true };

// 説明係（explain-server.mjs）の設定。回答の受け渡しには使わない。
export const EXPLAINER_DEFAULTS = { tool: 'codex', model: null, effort: null, port: 8747, delegateScript: null };

const VALUE_ARGS = {
  '--config': 'config', '--review-dir': 'reviewDir', '--context': 'contextFile', '--adr-dir': 'adrDir',
  '--tool': 'explainer.tool', '--model': 'explainer.model', '--effort': 'explainer.effort', '--port': 'explainer.port',
  '--delegate-script': 'explainer.delegateScript',
};

export function parseArgs(args) {
  const values = {};
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === '--open') values.openBrowser = true;
    else if (arg === '--no-open') values.openBrowser = false;
    else if (Object.hasOwn(VALUE_ARGS, arg)) {
      if (!args[i + 1]) throw new Error(`引数 ${arg} の値がありません`);
      values[VALUE_ARGS[arg]] = args[++i];
    } else throw new Error(`不明な引数: ${arg}`);
  }
  return values;
}

export function resolveConfig(args = [], cwd = process.cwd()) {
  const cli = parseArgs(args);
  const configPath = cli.config ? path.resolve(cwd, cli.config) : path.join(cwd, 'akapen.config.json');
  const hasFile = fs.existsSync(configPath);
  if (cli.config && !hasFile) throw new Error(`設定ファイルがありません: ${configPath}`);
  const file = hasFile ? JSON.parse(fs.readFileSync(configPath, 'utf8')) : {};
  const base = hasFile ? path.dirname(configPath) : cwd;
  const result = {};
  const sources = {};
  for (const key of Object.keys(DEFAULTS)) {
    const argValue = Object.hasOwn(cli, key) ? cli[key] : undefined;
    const value = argValue ?? file[key] ?? DEFAULTS[key];
    result[key] = ['reviewDir', 'contextFile', 'adrDir'].includes(key) ? path.resolve(base, value) : value;
    sources[key] = argValue !== undefined ? 'arg' : file[key] !== undefined ? 'file' : 'default';
  }
  const explainer = { ...EXPLAINER_DEFAULTS, ...(file.explainer || {}) };
  for (const key of Object.keys(EXPLAINER_DEFAULTS)) {
    const argValue = cli[`explainer.${key}`];
    if (argValue !== undefined) explainer[key] = argValue;
  }
  // codex のときの既定。文脈を十分に渡すので、軽めのモデルを深く考えさせる
  if (explainer.tool === 'codex') {
    explainer.model ??= 'gpt-6-luna';
    explainer.effort ??= 'high';
  }
  explainer.port = Number(explainer.port);
  if (!['codex', 'copilot'].includes(explainer.tool)) throw new Error(`explainer.tool は codex か copilot です: ${explainer.tool}`);
  explainer.delegateScript = explainer.delegateScript
    ? path.resolve(base, explainer.delegateScript)
    : path.join(os.homedir(), '.claude', 'skills', `delegate-${explainer.tool}`, 'scripts', `delegate-${explainer.tool}.mjs`);
  result.explainer = explainer;
  result.sources = sources;
  result.configFile = hasFile ? path.resolve(configPath) : null;
  return result;
}
