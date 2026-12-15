import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { spawn } from 'node:child_process';
import { resolveConfig } from './lib/config.mjs';
import { markdownBlocks, markdownToHtml, markdownContentToHtml } from './lib/markdown.mjs';
import { createReplyTools } from './lib/reply-format.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const fail = message => { throw new Error(message); };

export function validateRound(round, source, blocks) {
  if (round.schema !== 'answer-view/3') fail('schema は answer-view/3 である必要があります');
  if (!/^[A-Za-z0-9-]+$/.test(round.topic || '')) fail('topic は英数とハイフンのみです');
  if (!Number.isInteger(round.round) || round.round < 1) fail('round は1以上の整数です');
  const ids = new Set();
  for (const mark of round.marks || []) {
    if (!/^[A-Za-z0-9._-]+$/.test(mark.id || '')) fail(`不正な mark id: ${mark.id}`);
    if (ids.has(mark.id)) fail(`mark id が重複しています: ${mark.id}`); ids.add(mark.id);
    if (!['question', 'issue', 'term', 'adr'].includes(mark.kind)) fail(`${mark.id}: 不正な kind`);
    if (!['open', 'later', 'resolved'].includes(mark.state || 'open')) fail(`${mark.id}: 不正な state`);
    if (mark.state === 'resolved' && !String(mark.resolution || '').trim()) fail(`${mark.id}: resolved の赤には resolution（何に決まったか）が要ります`);
    if (!['choice', 'multi', 'confirm', 'text'].includes(mark.type)) fail(`${mark.id}: 不正な type`);
    const needsOptions = ['choice', 'multi'].includes(mark.type);
    if (needsOptions !== Array.isArray(mark.options)) fail(`${mark.id}: type と options の組が不正です`);
    if (needsOptions && (!mark.options.length || (mark.proposed !== undefined && !mark.options.some(o => o.value === mark.proposed || (Array.isArray(mark.proposed) && mark.proposed.every(v => mark.options.some(x => x.value === v))))))) fail(`${mark.id}: proposed が options にありません`);
    if (mark.type === 'confirm' && mark.proposed !== undefined && !['ok', 'fix'].includes(mark.proposed)) fail(`${mark.id}: confirm の proposed は ok / fix です`);
    if (mark.at) {
      const found = blocks.some(b => b.pin === mark.at || b.id === mark.at || b.source.includes(mark.at));
      if (!found) fail(`${mark.id}: at が本文に見つかりません: ${mark.at}`);
    }
  }
}

const htmlBlockPattern = /<hr\b[^>]*>|<(h[1-6]|p|pre|blockquote|ul|ol|table|section|article|div)\b[^>]*>[\s\S]*?<\/\1\s*>/gi;
function htmlBlocks(source) {
  const matches = [...source.matchAll(htmlBlockPattern)];
  if (!matches.length) return [{ id: 'b1', pin: null, source, html: source }];
  return matches.map((m, i) => ({ id: `b${i + 1}`, pin: m[0].match(/data-pin=["']([^"']+)["']/)?.[1] ?? null, source: m[0], html: m[0] }));
}

async function main() {
  const args = process.argv.slice(2);
  const input = args.find(a => !a.startsWith('--'));
  if (!input) fail('使い方: node scripts/build.mjs <round.json> [--config path] [--no-open]');
  const config = resolveConfig(args.filter(a => a !== input));
  const roundPath = path.resolve(input);
  const round = JSON.parse(fs.readFileSync(roundPath, 'utf8'));
  const docPath = round.doc ? path.resolve(path.dirname(roundPath), round.doc) : null;
  if (!docPath || !fs.existsSync(docPath)) fail(`本文ファイルがありません: ${round.doc || '(doc未指定)'}`);
  const doc = fs.readFileSync(docPath, 'utf8');
  const isHtml = /\.html?$/i.test(docPath);
  const source = isHtml ? doc.replace(/<script\b[^>]*>[\s\S]*?<\/script\s*>/gi, '') : doc;
  const blocks = isHtml ? htmlBlocks(source) : markdownBlocks(source);
  validateRound(round, source, blocks);
  let docHtml;
  if (isHtml) {
    let i = 0;
    docHtml = source.replace(htmlBlockPattern, match => {
      const block = blocks[i++];
      return `<div class="doc-block" data-block-id="${block.id}"${block.pin ? ` data-pin="${block.pin}"` : ''}>${match}</div>`;
    });
  } else docHtml = markdownToHtml(source);
  const placed = round.marks.map(m => {
    const target = m.at ? blocks.find(b => b.pin === m.at || b.id === m.at || b.source.includes(m.at))?.id : null;
    return { ...m, bodyHtml: markdownContentToHtml(m.body || ''), whyHtml: markdownContentToHtml(m.why || ''), resolutionHtml: markdownContentToHtml(m.resolution || ''), state: m.state || 'open', target };
  });
  const context = fs.existsSync(config.contextFile) ? fs.readFileSync(config.contextFile, 'utf8') : '';
  const termDefinitions = {};
  for (const mark of placed.filter(m => m.kind === 'term')) {
    const label = mark.title?.match(/[「『](.+?)[」』]/)?.[1] || mark.id.split(/[._-]/).at(-1);
    const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const match = context.match(new RegExp(`^\\*\\*${escaped}\\*\\*:\\s*([\\s\\S]*?)(?=^\\*\\*|\\s*$)`, 'm'));
    if (match) termDefinitions[mark.id] = match[1].trim();
  }
  const carryOver = (round.carryOver || []).map(item => ({ ...item, noteHtml: markdownContentToHtml(item.note || '') }));
  const payload = { topic: round.topic, round: round.round, title: round.title || round.topic, tldrHtml: markdownContentToHtml(round.tldr || ''), carryOver, marks: placed, docHtml, blockCount: blocks.length, termDefinitions };
  let template = fs.readFileSync(path.resolve(here, '../assets/viewer.html'), 'utf8');
  template = template.replace('/*__REPLY_TOOLS__*/', `window.replyTools = (${createReplyTools.toString()})();`)
    .replace('/*__DATA__*/', JSON.stringify(payload).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028'));
  const outPath = path.join(path.dirname(roundPath), `${path.basename(roundPath, '.json')}.html`);
  fs.writeFileSync(outPath, template, 'utf8');
  if (config.openBrowser) {
    const opener = process.platform === 'win32' ? ['cmd', ['/c', 'start', '', outPath]] : process.platform === 'darwin' ? ['open', [outPath]] : ['xdg-open', [outPath]];
    const opened = await new Promise(resolve => { const child = spawn(opener[0], opener[1], { detached: true, stdio: 'ignore' }); child.on('error', () => resolve(false)); child.on('spawn', () => { child.unref(); resolve(true); }); });
    if (!opened) console.log(`ブラウザーで開けませんでした: ${path.resolve(outPath)} (${pathToFileURL(path.resolve(outPath)).href})`);
  }
  const later = placed.filter(m => m.state === 'later').length;
  const resolved = placed.filter(m => m.state === 'resolved').length;
  console.log(`${path.basename(outPath)}  赤 ${placed.length}（後で ${later}${resolved ? `・解決 ${resolved}` : ''}）· 本文ブロック ${blocks.length}`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(error => { console.error(error.message); process.exitCode = 1; });
}
