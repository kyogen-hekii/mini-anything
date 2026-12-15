// Akapen Pad: akapen-core のラウンド（rNN.json）＋本文＋任意のカード情報（rNN.cards.json）から、
// 無通信で動く単体 HTML（rNN.pad.html）を生成する。akapen-core・原稿・ラウンド・カード情報は変更しない。
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { sanitizeFigureHtml, figureArray } from './lib/plan.mjs';
import { diagramScripts } from './lib/diagrams.mjs';

const self = fileURLToPath(import.meta.url);
const here = path.dirname(self);
const root = path.resolve(here, '..');
const GENERATOR = 'Akapen Pad 1.0';
const USAGE = '使い方: node scripts/build-pad.mjs <rNN.json> [--cards rNN.cards.json] [--out file.html] [--core dir] [--strict]';
const CORE_FILES = ['scripts/build.mjs', 'scripts/lib/markdown.mjs', 'scripts/lib/reply-format.mjs'];
const fail = msg => { throw new Error(msg); };
const normalize = s => String(s).replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
const sha = (s, enc) => crypto.createHash('sha256').update(s, 'utf8').digest(enc);
const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

function parseArgs(argv) {
  const o = { input: null, out: null, core: null, cards: null, strict: false, help: false };
  for (let i = 0; i < argv.length; i++) {
    let a = argv[i];
    let v;
    const eq = a.startsWith('--') ? a.indexOf('=') : -1;
    if (eq > 0) { v = a.slice(eq + 1); a = a.slice(0, eq); }
    if (a === '--strict') o.strict = true;
    else if (a === '-h' || a === '--help') o.help = true;
    else if (['--out', '--core', '--cards'].includes(a)) {
      o[a.slice(2)] = v ?? (i + 1 < argv.length ? argv[++i] : fail(`${a} の値がありません`));
    } else if (a.startsWith('-')) fail(`不明なオプション: ${a}\n${USAGE}`);
    else if (o.input) fail(`入力は1つだけ指定してください: ${a}`);
    else o.input = a;
  }
  return o;
}

// --core 明示 → AKAPEN_CORE → 同梱 vendor/akapen-core の順。明示された場所が不完全なら他へ逃げずに止める。
export function findCore(explicit) {
  const given = explicit || process.env.AKAPEN_CORE;
  const dir = path.resolve(given || path.join(root, 'vendor/akapen-core'));
  const missing = CORE_FILES.filter(f => !fs.existsSync(path.join(dir, f)));
  if (missing.length) fail(`akapen-core が使えません: ${dir}（不足: ${missing.join(', ')}）${given ? '' : '。--core か AKAPEN_CORE で指定してください'}`);
  return dir;
}

function readJson(p, what) {
  let text;
  try { text = fs.readFileSync(p, 'utf8'); } catch { fail(`${what}が読めません: ${p}`); }
  try { return JSON.parse(text.replace(/^\uFEFF/, '')); } catch (e) { fail(`${what}の JSON が不正です: ${p}（${e.message}）`); }
}

// akapen-core/scripts/build.mjs と同じ HTML ブロック分割（at の解決を完全一致させる）
const htmlBlockPattern = /<hr\b[^>]*>|<(h[1-6]|p|pre|blockquote|ul|ol|table|section|article|div)\b[^>]*>[\s\S]*?<\/\1\s*>/gi;
function htmlBlocks(source) {
  const matches = [...source.matchAll(htmlBlockPattern)];
  if (!matches.length) return [{ id: 'b1', pin: null, source, html: source }];
  return matches.map((m, i) => ({
    id: `b${i + 1}`,
    pin: m[0].match(/data-pin=["']([^"']+)["']/)?.[1] ?? null,
    source: m[0],
    html: m[0],
  }));
}

const isHeading = block => /^\s*(#{1,6}\s|<h[1-6]\b)/i.test(block.source);
const headingText = block => block.source.replace(/<[^>]+>/g, '').replace(/^\s*#{1,6}\s*/, '').trim();

function blockHtml(block, escapeHtml) {
  if (block.blockType === 'tr') {
    return `<table><thead><tr>${(block.tableHeader || []).map(c => `<th>${escapeHtml(c)}</th>`).join('')}</tr></thead><tbody>${block.html}</tbody></table>`;
  }
  if (block.blockType === 'li') return `<${block.listTag}><li>${block.html}</li></${block.listTag}>`;
  return block.html;
}

// カード情報は見せ方だけを重ねる。id・種類・状態・案・決定内容・選択肢の値とラベルは原本のまま。返信文言（選択肢の replyPrompt）は原本優先で、原本の選択肢に無いときだけカード側を補う。
const VIEW_KEYS = new Set(['point', 'premise', 'figure', 'terms']); // カード側を採用
const FILL_KEYS = new Set(['why', 'sources']);                    // 原本が空のときだけ補う
const OPT_VIEW = new Set(['effect']);
const OPT_FILL = new Set(['description', 'replyPrompt']); // 原本が空のときだけ補う（原本優先）
const isEmpty = v => v == null || (typeof v === 'string' && !v.trim()) || (Array.isArray(v) && !v.length);

function applyView(target, src, view, fill, where, warn) {
  for (const [k, v] of Object.entries(src)) {
    if (view.has(k)) target[k] = v;
    else if (fill.has(k)) {
      if (isEmpty(target[k])) target[k] = v;
      else if (JSON.stringify(target[k]) !== JSON.stringify(v)) warn(`${where}: ${k} は原本を優先しました`);
    } else warn(`${where}: ${k} は表示用の項目ではないため無視しました`);
  }
}

export function overlayCards(round, cards, warn = () => {}) {
  const list = cards?.marks;
  if (!list || typeof list !== 'object') { warn('カード情報に marks がありません'); return round; }
  const byId = new Map((round.marks || []).map(m => [String(m.id), m]));
  const entries = Array.isArray(list) ? list.map(c => [c?.id, c]) : Object.entries(list);
  for (const [id, c] of entries) {
    const m = byId.get(String(id));
    if (!m) { warn(`カード情報の未知の id「${id}」は無視しました`); continue; }
    if (!c || typeof c !== 'object' || Array.isArray(c)) { warn(`${id}: カード情報が object ではありません`); continue; }
    const { id: _id, options, ...rest } = c;
    applyView(m, rest, VIEW_KEYS, FILL_KEYS, id, warn);
    if (options == null) continue;
    const opts = Array.isArray(options) ? options.map(o => [o?.value, o]) : Object.entries(options);
    for (const [value, oc] of opts) {
      const o = (m.options || []).find(x => String(x.value) === String(value));
      if (!o) { warn(`${id}: 未知の選択肢「${value}」は無視しました`); continue; }
      if (!oc || typeof oc !== 'object') continue;
      const { value: _v, ...orest } = oc;
      applyView(o, orest, OPT_VIEW, OPT_FILL, `${id}/${value}`, warn);
    }
  }
  return round;
}

function formatSourceText(src) {
  if (typeof src === 'string') return src;
  if (src && typeof src === 'object') {
    if (src.file && src.quote) return `\`${src.file}\`：「${src.quote}」`;
    return src.quote || src.file || '';
  }
  return '';
}

// akapen-card と同じ図の形
function renderFigure(f, inlineHtml, escapeHtml) {
  const caption = f.caption ? inlineHtml(f.caption) : '';
  if (f.type === 'mermaid') return { type: 'mermaid', code: String(f.code || ''), caption };
  if (f.type === 'compare') {
    const width = Math.max(0, ...(f.rows || []).map(r => r.length));
    const cols = f.columns || [];
    const labelHeader = cols.length === width ? inlineHtml(cols[0]) : '';
    const columns = (cols.length === width ? cols.slice(1) : cols).map(c => inlineHtml(c));
    const hl = new Set((f.highlight || []).map(String));
    const rows = (f.rows || []).map((r, i) => {
      const [label, ...cells] = r;
      return { labelHtml: inlineHtml(label), cells: cells.map(c => inlineHtml(c ?? '')), differs: hl.has(String(i)) || hl.has(String(label)) };
    });
    return { type: 'compare', labelHeader, columns, rows, caption, noteHtml: f.note ? inlineHtml(f.note) : '' };
  }
  if (f.type === 'svg') return { type: 'svg', svg: sanitizeFigureHtml(f.svg || ''), caption };
  if (f.type === 'html') return { type: 'html', html: sanitizeFigureHtml(f.html || ''), caption };
  return { type: 'html', html: `<pre>${escapeHtml(JSON.stringify(f, null, 2))}</pre>`, caption: '不明な図の形式' };
}

export function lintPad(rawMarks) {
  const out = [];
  for (const m of (rawMarks || []).filter(x => (x.state || 'open') === 'open')) {
    const w = msg => out.push(`${m.id}: ${msg}`);
    if (!String(m.premise || '').trim()) w('premise（前提）がありません。カード単体で判断できるよう前提を補ってください');
    if (!m.figure) w('figure（図解）がありません。図が不要な例外は {"type":"none","reason":"…"} を指定してください');
    else if (!Array.isArray(m.figure) && m.figure.type === 'none' && !String(m.figure.reason || '').trim()) w('figure.type="none" には reason が必要です');
    if (['choice', 'multi'].includes(m.type)) {
      if (!(m.options || []).length) w('選択肢がありません');
      for (const o of m.options || []) {
        if (!String(o.effect || o.description || '').trim()) w(`選択肢 ${o.value} に effect（選ぶとどうなるか）がありません`);
      }
    }
  }
  return out;
}

// 無通信 CSP では data: 以外の画像等は読めない。生成時に気づけるよう警告する。
const EXT_REF = [/\s(?:src|srcset|poster)\s*=\s*\\?["']?(?![\\"']|data:|blob:|#)/i, /url\(\s*\\?["']?(?![\\"']|data:|#)/i];

// インライン script/style が途中で閉じたり HTML コメント状態に入ったりしないようにする（JS の意味は変えない）
const inlineJs = s => normalize(s).replace(/<\/(script)/gi, '<\\/$1').replace(/<!--/g, '\\x3C!--');
const inlineCss = s => normalize(s).replace(/<\/(style)/gi, '<\\/$1');
const jsonForScript = v => JSON.stringify(v).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');

// 同梱スクリプトだけをハッシュで許可。
// 通信系はすべて 'none'。srcdoc の iframe はこの方針を継承する。
const cspFor = scripts => [
  "default-src 'none'",
  `script-src ${scripts.map(s => `'sha256-${sha(s, 'base64')}'`).join(' ')}`,
  "style-src 'unsafe-inline'",
  'img-src data: blob:',
  'font-src data:',
  'media-src data: blob:',
  'frame-src blob:',
  "connect-src 'none'",
  "worker-src 'none'",
  "manifest-src 'none'",
  "object-src 'none'",
  "base-uri 'none'",
  "form-action 'none'",
].join('; ');

const page = ({ title, css, csp, scripts }) => `<!doctype html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="generator" content="${GENERATOR}">
<meta http-equiv="Content-Security-Policy" content="${csp}">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${title ? `${esc(title)} · ` : ''}Akapen Pad</title>
<style>
${css}
</style>
</head>
<body>
<div id="app"></div><dialog id="zoom"></dialog><dialog id="confirm"></dialog>
${scripts.map(s => `<script>${s}</script>`).join('\n')}
</body>
</html>
`;

// 入力（ラウンド・カード・原稿・アセット）を上書きしない。既存の別物 HTML も上書きしない。
function guardOut(outPath, inputs) {
  if (!/\.html?$/i.test(outPath)) fail(`出力先は .html にしてください: ${outPath}`);
  if (!fs.existsSync(outPath)) return;
  const st = fs.statSync(outPath);
  if (!st.isFile()) fail(`出力先がファイルではありません: ${outPath}`);
  for (const p of inputs) {
    if (!p || !fs.existsSync(p)) continue;
    const s = fs.statSync(p);
    if (s.dev === st.dev && s.ino === st.ino) fail(`入力ファイルは上書きできません: ${p}`);
  }
  if (!st.size) return;
  const fd = fs.openSync(outPath, 'r');
  const buf = Buffer.alloc(2048);
  const n = fs.readSync(fd, buf, 0, buf.length, 0);
  fs.closeSync(fd);
  if (!buf.subarray(0, n).toString('utf8').includes('<meta name="generator" content="Akapen Pad')) {
    fail(`既存の ${outPath} は Akapen Pad の生成物ではないため上書きしません`);
  }
}

export async function buildPad({ input, out, core, cards } = {}) {
  if (!input) fail(USAGE);
  const coreDir = findCore(core);
  const imp = rel => import(pathToFileURL(path.join(coreDir, rel)).href);
  const [{ validateRound }, md, { createReplyTools }] = await Promise.all(CORE_FILES.map(imp));
  if (typeof validateRound !== 'function' || typeof createReplyTools !== 'function' || typeof md.markdownContentToHtml !== 'function') {
    fail(`akapen-core の形式が想定と異なります: ${coreDir}`);
  }

  const roundPath = path.resolve(input);
  const dir = path.dirname(roundPath);
  const base = path.basename(roundPath).replace(/\.json$/i, '');
  const round = readJson(roundPath, 'ラウンド');
  const cardsPath = cards ? path.resolve(cards) : path.join(dir, `${base}.cards.json`);
  const usedCards = fs.existsSync(cardsPath) ? cardsPath : null;
  if (cards && !usedCards) fail(`カードファイルが見つかりません: ${cardsPath}`);

  const docPath = round.doc ? path.resolve(dir, String(round.doc)) : null;
  if (!docPath || !fs.existsSync(docPath)) fail(`本文ファイルがありません: ${round.doc || '(doc未指定)'}`);
  const doc = fs.readFileSync(docPath, 'utf8');
  const isHtml = /\.html?$/i.test(docPath);
  const source = isHtml ? doc.replace(/<script\b[^>]*>[\s\S]*?<\/script\s*>/gi, '') : doc;
  const blocks = isHtml ? htmlBlocks(source) : md.markdownBlocks(source);
  validateRound(round, source, blocks); // 原本の構造で検証する

  const warnings = [];
  const view = structuredClone(round);
  if (usedCards) overlayCards(view, readJson(usedCards, 'カード情報'), w => warnings.push(w));
  warnings.push(...lintPad(view.marks));

  const mdHtml = s => md.markdownContentToHtml(String(s ?? ''));
  const inlineHtml = s => mdHtml(s).replace(/^<p>([\s\S]*)<\/p>$/, '$1');

  const marks = view.marks.map(m => {
    const idx = m.at ? blocks.findIndex(b => b.pin === m.at || b.id === m.at || b.source.includes(m.at)) : -1;
    let section = '';
    for (let i = idx; i >= 0; i--) {
      if (isHeading(blocks[i])) { section = headingText(blocks[i]); break; }
    }
    const around = idx < 0 ? null : {
      before: blocks.slice(Math.max(0, idx - 2), idx).filter(b => !isHeading(b)).map(b => blockHtml(b, md.escapeHtml)).join('\n'),
      target: blockHtml(blocks[idx], md.escapeHtml),
      after: blocks.slice(idx + 1, idx + 3).filter(b => !isHeading(b)).map(b => blockHtml(b, md.escapeHtml)).join('\n'),
    };
    const { figure, ...rest } = m; // 未加工の図は渡さない
    const mark = {
      ...rest,
      state: m.state || 'open',
      section,
      around,
      pointHtml: m.point ? inlineHtml(m.point) : '',
      premiseHtml: m.premise ? mdHtml(m.premise) : '',
      whyHtml: mdHtml(m.why),
      bodyHtml: mdHtml(m.body),
      resolutionHtml: mdHtml(m.resolution),
      figures: figureArray(figure).filter(f => f && f.type !== 'none').map(f => renderFigure(f, inlineHtml, md.escapeHtml)),
      terms: (m.terms || []).map(t => ({ term: t.term, meansHtml: inlineHtml(t.means) })),
      sourcesHtml: (m.sources || []).map(formatSourceText).filter(Boolean).map(inlineHtml),
      options: (m.options || []).map(o => ({
        ...o,
        descriptionHtml: o.description ? mdHtml(o.description) : '',
        effectHtml: o.effect ? inlineHtml(o.effect) : '',
      })),
    };
    const json = JSON.stringify(mark);
    if (EXT_REF.some(re => re.test(json))) warnings.push(`${m.id}: data: 以外の画像などの参照があります（無通信のため表示されません。data: で埋め込んでください）`);
    return mark;
  });

  const payload = {
    topic: view.topic,
    round: view.round,
    title: view.title || view.topic,
    tldrHtml: mdHtml(view.tldr || ''),
    carryOver: (view.carryOver || []).map(item => ({ ...item, noteHtml: mdHtml(item.note || '') })),
    marks,
  };

  const assetPaths = ['style.css', 'story.js', 'controller.js'].map(name => {
    const p = path.join(root, 'assets', name);
    if (!fs.existsSync(p)) fail(`アセットがありません: ${p}`);
    return p;
  });
  const [css, story, controller] = assetPaths.map(p => fs.readFileSync(p, 'utf8'));

  const scriptsFor = key => [
    inlineJs(`window.replyTools = (${createReplyTools.toString()})();`),
    `window.PAD = ${jsonForScript(payload)};\nwindow.PAD_KEY = ${JSON.stringify(key)};`,
    inlineJs(story),
    inlineJs(controller),
    ...diagramScripts(payload),
  ];
  const shell = { title: String(payload.title ?? ''), css: inlineCss(css) };
  // PAD_KEY: CSP と鍵自身を空にした全文の SHA-256。内容・アセットが同じときだけ途中状態を復帰できる。
  const key = sha(page({ ...shell, csp: '', scripts: scriptsFor('') }), 'hex');
  const scripts = scriptsFor(key);
  const text = page({ ...shell, csp: cspFor(scripts), scripts });

  const outPath = path.resolve(out || path.join(dir, `${base}.pad.html`));
  guardOut(outPath, [roundPath, usedCards, docPath, ...assetPaths, self, path.join(here, 'lib/plan.mjs')]);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  const tmp = `${outPath}.${process.pid}.tmp`;
  try {
    fs.writeFileSync(tmp, text, 'utf8');
    fs.renameSync(tmp, outPath);
  } finally {
    fs.rmSync(tmp, { force: true });
  }

  const count = s => marks.filter(m => m.state === s).length;
  return { outPath, coreDir, usedCards, key, open: count('open'), later: count('later'), resolved: count('resolved'), warnings };
}

const invoked = (() => {
  try { return !!process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(self); } catch { return false; }
})();

if (invoked) {
  (async () => {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help || !opts.input) {
      console.log(USAGE);
      if (!opts.help) process.exitCode = 1;
      return;
    }
    const r = await buildPad(opts);
    console.log(`${r.outPath}${r.usedCards ? `\nカード情報: ${r.usedCards}` : ''}\nカード ${r.open} 枚（あとで ${r.later}・決定済み ${r.resolved}）· akapen-core: ${r.coreDir}`);
    if (r.warnings.length) {
      console.log(`\nカードの注意 ${r.warnings.length} 件:\n` + r.warnings.map(x => `  - ${x}`).join('\n'));
      if (opts.strict) process.exitCode = 2;
    }
  })().catch(err => {
    console.error(err.message);
    process.exitCode = 1;
  });
}
