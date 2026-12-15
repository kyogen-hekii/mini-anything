// akapen-card: 素材（rNN.plan.json / rNN.brief.json / rNN.json）の読み込み、
// 材料ファイルの全文バンドル、HTML/SVG サニタイズ、事実の機械照合、カード合流を行う共通ライブラリ。
import fs from 'node:fs';
import path from 'node:path';

// 照合用の正規化：NFKC・空白・改行・Markdown強調記号・バッククォート・<br> を揃える
export const norm = s => String(s ?? '')
  .replace(/<br\s*\/?>/gi, '')
  .normalize('NFKC')
  .replace(/[\s*_`~]/g, '');

const ENTITIES = {
  nbsp: ' ', amp: '&', lt: '<', gt: '>', quot: '"', apos: "'",
  rarr: '→', larr: '←', uarr: '↑', darr: '↓', harr: '↔', rArr: '⇒', lArr: '⇐', hArr: '⇔',
  times: '×', check: '✓', checkmark: '✓', bull: '・', middot: '・',
  mdash: '—', ndash: '–', minus: '−', hellip: '…', copy: '©',
};

export function decodeEntities(str) {
  return String(str ?? '')
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
    .replace(/&([a-zA-Z]+);/g, (m, name) => ENTITIES[name] ?? m);
}

// XSS 対策：figure の HTML / SVG から危険な要素・イベント属性・javascript: URL を除去する
export function sanitizeFigureHtml(raw) {
  return String(raw ?? '')
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<(script|iframe|object|embed|form|meta|link|base)\b[\s\S]*?<\/\1\s*>/gi, '')
    .replace(/<(script|iframe|object|embed|form|meta|link|base)\b[^>]*\/?>/gi, '')
    .replace(/\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, '')
    .replace(/\s+(href|src|xlink:href|action|formaction)\s*=\s*(?:"\s*(?:javascript|vbscript|data\s*:\s*text\/html)[^"]*"|'\s*(?:javascript|vbscript|data\s*:\s*text\/html)[^']*'|(?:\s*(?:javascript|vbscript|data\s*:\s*text\/html)[^\s>]*))/gi, '')
    .replace(/<style\b([^>]*)>([\s\S]*?)<\/style>/gi, (_, attrs, css) => {
      const safeCss = css.replace(/@import\b[^;]*;?/gi, '').replace(/javascript\s*:/gi, '').replace(/expression\s*\(/gi, '(');
      return `<style${attrs}>${safeCss}</style>`;
    });
}

// HTML / SVG から画面に見える文字だけを取り出す（属性値や style/defs は除外）
export function visibleText(htmlOrSvg) {
  const cleaned = String(htmlOrSvg ?? '')
    .replace(/<!--[\s\S]*?-->/g, ' ')
    .replace(/<(style|script|defs|marker|clipPath|linearGradient|radialGradient|pattern)\b[\s\S]*?<\/\1\s*>/gi, ' ')
    .replace(/<[^>]+>/g, ' ');
  return decodeEntities(cleaned).replace(/\s+/g, ' ').trim();
}

// Mermaid コードからラベル文字だけを抽出する（構文キーワードを英単語扱いしないため）
export function mermaidVisibleText(code) {
  const s = String(code ?? '');
  const parts = [];
  for (const m of s.matchAll(/"([^"\n]+)"/g)) parts.push(m[1]);
  for (const m of s.matchAll(/\|([^|\n]+)\|/g)) parts.push(m[1]);
  for (const m of s.matchAll(/\[\(([^)\n]+)\)\]/g)) parts.push(m[1]);
  for (const m of s.matchAll(/\(\(([^)\n]+)\)\)/g)) parts.push(m[1]);
  for (const m of s.matchAll(/\[([^\]"\n]+)\]/g)) parts.push(m[1]);
  for (const m of s.matchAll(/(?:^|\n)\s*title\s+(.+)/g)) parts.push(m[1]);
  for (const m of s.matchAll(/(?:^|\n)\s*(?:participant|actor)\s+(?:[A-Za-z0-9_-]+\s+as\s+)?(.+)/g)) parts.push(m[1]);
  for (const m of s.matchAll(/:\s*([^\n]+)$/gm)) {
    if (!/^\s*(?:stroke|fill|color|width)/i.test(m[1])) parts.push(m[1]);
  }
  return visibleText(parts.join('\n'));
}

export const figureArray = fig => (Array.isArray(fig) ? fig : fig ? [fig] : []);

function figureTexts(fig) {
  const out = [];
  for (const f of figureArray(fig)) {
    if (!f || f.type === 'none') continue;
    if (f.caption) out.push(visibleText(f.caption));
    if (f.note) out.push(visibleText(f.note));
    if (f.type === 'svg') out.push(visibleText(f.svg));
    else if (f.type === 'html') out.push(visibleText(f.html));
    else if (f.type === 'mermaid') out.push(mermaidVisibleText(f.code));
    else if (f.type === 'compare') {
      for (const c of f.columns || []) out.push(visibleText(c));
      for (const r of f.rows || []) for (const cell of r) out.push(visibleText(cell));
    }
  }
  return out.filter(Boolean);
}

// 計画／素材ファイルを読み込む（rNN.plan.json・旧 rNN.brief.json・rNN.json 単体のすべてに対応）
export function loadPlan(inputPath, { roundPath: explicitRoundPath } = {}) {
  const absInput = path.resolve(inputPath);
  if (!fs.existsSync(absInput)) throw new Error(`入力ファイルが見つかりません: ${absInput}`);
  const rawInput = JSON.parse(fs.readFileSync(absInput, 'utf8'));
  const isDirectRound = rawInput.schema === 'answer-view/3' && Array.isArray(rawInput.marks);

  const inferredRoundPath = explicitRoundPath
    ? path.resolve(explicitRoundPath)
    : isDirectRound
      ? absInput
      : absInput.replace(/\.(?:plan|brief)\.json$/i, '.json');

  if (!fs.existsSync(inferredRoundPath)) {
    throw new Error(`ラウンドファイル（rNN.json）が見つかりません: ${inferredRoundPath}（--round で指定できます）`);
  }
  const round = isDirectRound ? rawInput : JSON.parse(fs.readFileSync(inferredRoundPath, 'utf8'));
  const plan = isDirectRound ? { situation: '', materials: [], marks: {} } : rawInput;
  const baseDir = path.dirname(absInput);
  const roundDir = path.dirname(inferredRoundPath);

  // 材料ファイルの解決（rNN.doc.md と rNN.context.md は自動的に含める）
  const materialMap = new Map(); // asName -> { path, as, about, text, normText, bytes }
  const seenRealPaths = new Set();
  const planIssues = [];

  const addMaterial = (filePath, asHint, about = '', required = true) => {
    const abs = path.resolve(baseDir, filePath);
    if (!fs.existsSync(abs)) {
      if (required) planIssues.push(`材料ファイルが見つかりません: ${abs}`);
      return null;
    }
    const real = fs.realpathSync(abs);
    if (seenRealPaths.has(real)) {
      for (const entry of materialMap.values()) if (entry.realPath === real) return entry;
    }
    let as = asHint || path.basename(abs);
    if (materialMap.has(as)) {
      const parent = path.basename(path.dirname(abs));
      as = `${parent}_${as}`;
    }
    const text = fs.readFileSync(abs, 'utf8');
    const entry = {
      path: abs,
      realPath: real,
      as,
      about,
      text,
      normText: norm(text),
      bytes: Buffer.byteLength(text, 'utf8'),
    };
    seenRealPaths.add(real);
    materialMap.set(as, entry);
    return entry;
  };

  if (round.doc) {
    const docAbs = path.resolve(roundDir, round.doc);
    addMaterial(docAbs, path.basename(docAbs), '確認対象の本文（round.doc）', true);
  }
  const autoContext = inferredRoundPath.replace(/\.json$/i, '.context.md');
  if (fs.existsSync(autoContext)) {
    addMaterial(autoContext, path.basename(autoContext), 'このラウンドの経緯メモ（context）', false);
  }

  for (const m of plan.materials || []) {
    const p = typeof m === 'string' ? m : m.path;
    addMaterial(p, typeof m === 'object' ? m.as : undefined, typeof m === 'object' ? (m.about || '') : '', true);
  }

  // 旧 rNN.brief.json の files 互換
  const fileKeyMap = {};
  for (const [key, v] of Object.entries(plan.files || {})) {
    const p = typeof v === 'string' ? v : v.path;
    const label = typeof v === 'object' && v.label ? v.label : path.basename(p);
    const entry = addMaterial(p, undefined, label, true);
    if (entry) fileKeyMap[key] = entry;
  }

  // 旧 brief の facts 抜き出し整合チェック
  const checkPreFact = (where, f) => {
    if (!f || f.reading || !f.quote) return;
    const entry = fileKeyMap[f.file] || materialMap.get(f.file) || [...materialMap.values()].find(x => path.basename(x.path) === f.file);
    if (!entry) planIssues.push(`${where} ${f.id || ''}: ファイル「${f.file}」が materials/files にありません`);
    else if (!entry.normText.includes(norm(f.quote))) {
      planIssues.push(`${where} ${f.id || ''}: 抜き出しが ${entry.as} に一致しません：「${String(f.quote).slice(0, 40)}」`);
    }
  };
  for (const f of plan.background || []) checkPreFact('背景', f);
  for (const [id, m] of Object.entries(plan.marks || {})) {
    for (const f of m.facts || []) checkPreFact(id, f);
  }

  // open な赤と選択肢の effect / replyPrompt 解決
  const openMarks = (round.marks || []).filter(m => (m.state || 'open') === 'open');
  const resolvedOptions = {};
  for (const m of round.marks || []) {
    const pm = plan.marks?.[m.id] || {};
    const optMeta = {};
    for (const o of m.options || []) {
      const common = plan.optionsCommon?.[o.value] || {};
      const specific = pm.options?.[o.value] || {};
      const effect = specific.effect ?? common.effect ?? o.effect ?? '';
      const replyPrompt = specific.replyPrompt ?? common.replyPrompt ?? o.replyPrompt ?? '';
      optMeta[o.value] = {
        ...(effect ? { effect } : {}),
        ...(replyPrompt ? { replyPrompt } : {}),
      };
    }
    // plan 側にだけ書かれた選択肢キーも保持（confirm 等）
    for (const [k, v] of Object.entries(pm.options || {})) {
      if (!optMeta[k]) optMeta[k] = { ...v };
    }
    resolvedOptions[m.id] = optMeta;
  }

  return {
    inputPath: absInput,
    roundPath: inferredRoundPath,
    baseDir,
    roundDir,
    plan,
    round,
    openMarks,
    materials: [...materialMap.values()],
    materialMap,
    fileKeyMap,
    resolvedOptions,
    planIssues,
  };
}

// 材料を一時フォルダに配置し、プロンプトへ全文インライン展開できる分を束ねる（ツール往復ゼロ化）
export function stageAndBundleMaterials(loaded, stageDir, { inlineLimitBytes = 120_000, perFileLimitBytes = 45_000 } = {}) {
  if (stageDir) fs.mkdirSync(stageDir, { recursive: true });
  let totalInlined = 0;
  const indexLines = [];
  const contentBlocks = [];

  for (const m of loaded.materials) {
    if (stageDir) {
      const dest = path.join(stageDir, m.as);
      fs.mkdirSync(path.dirname(dest), { recursive: true });
      fs.copyFileSync(m.path, dest);
    }
    const canInline = m.bytes <= perFileLimitBytes && (totalInlined + m.bytes) <= inlineLimitBytes;
    if (canInline) {
      totalInlined += m.bytes;
      indexLines.push(`- \`${m.as}\`${m.about ? `（${m.about}）` : ''} — 下に全文掲載済み`);
      contentBlocks.push(`<<<FILE: ${m.as}>>>\n${m.text.trimEnd()}\n<<<END FILE: ${m.as}>>>`);
    } else {
      indexLines.push(`- \`${m.as}\`${m.about ? `（${m.about}）` : ''} — ${Math.ceil(m.bytes / 1024)}KB（カレントディレクトリの \`${m.as}\` を view/grep で参照可能）`);
    }
  }

  return {
    materialsIndex: indexLines.join('\n') || '（材料ファイルなし）',
    materialsContent: contentBlocks.join('\n\n'),
    inlinedBytes: totalInlined,
  };
}

// 本文から at 周辺の抜粋テキストを作る
function excerptAround(docText, at) {
  if (!docText || !at) return '';
  const lines = docText.replace(/\r\n?/g, '\n').split('\n');
  const idx = lines.findIndex(l => l.includes(at));
  if (idx < 0) return '';
  return lines.slice(Math.max(0, idx - 3), Math.min(lines.length, idx + 5)).join('\n').trim();
}

// Gemini の対象バッチに渡す問い情報を作る
export function targetMarksPayload(loaded, targetIds) {
  const docEntry = loaded.round.doc
    ? loaded.materials.find(m => path.basename(m.path) === path.basename(loaded.round.doc))
    : null;
  const docText = docEntry?.text || '';
  const bg = (loaded.plan.background || []).map(f => ({
    id: f.id,
    text: f.quote ?? f.reading ?? '',
    ...(f.reading ? { note: '作成者の読み' } : { file: loaded.fileKeyMap[f.file]?.as || f.file }),
  }));

  const marks = {};
  for (const id of targetIds) {
    const rm = loaded.round.marks.find(x => x.id === id);
    if (!rm) continue;
    const pm = loaded.plan.marks?.[id] || {};
    const optMeta = loaded.resolvedOptions[id] || {};
    const around = excerptAround(docText, rm.at);
    marks[id] = {
      kind: rm.kind,
      type: rm.type,
      title: rm.title,
      body: rm.body || '',
      ...(rm.at ? { at: rm.at } : {}),
      ...(around ? { docExcerpt: around } : {}),
      ...(rm.proposed !== undefined ? { proposed: rm.proposed } : {}),
      ...(rm.why ? { why: rm.why } : {}),
      ...(pm.fork ? { fork: pm.fork } : {}),
      ...(pm.notes ? { notes: pm.notes } : {}),
      ...(pm.facts?.length ? {
        facts: pm.facts.map(f => ({
          text: f.quote ?? f.reading ?? '',
          ...(f.reading ? { note: '作成者の読み' } : { file: loaded.fileKeyMap[f.file]?.as || f.file }),
        })),
      } : {}),
      unknown: pm.unknown?.length ? pm.unknown : [rm.title],
      choices: (rm.options || []).map(o => ({
        value: o.value,
        label: o.label,
        ...(o.description ? { description: o.description } : {}),
        ...(optMeta[o.value]?.effect ? { effect: optMeta[o.value].effect } : {}),
      })),
    };
  }
  return {
    topic: loaded.round.topic,
    round: loaded.round.round,
    roundTitle: loaded.round.title || loaded.round.topic,
    ...(loaded.round.tldr ? { roundTldr: loaded.round.tldr } : {}),
    ...(bg.length ? { background: bg } : {}),
    marks,
  };
}

// ---- 事実の機械照合と図解の品質検査 ----

const extractNumbers = s => {
  // 行頭の箇条書き番号（1. 2. 等）を除外してから数値を拾う
  const stripped = String(s ?? '').normalize('NFKC').replace(/(?:^|\n)\s*[1-9]\.\s+/g, '\n');
  return [...stripped.matchAll(/\d+(?:[.,]\d+)?/g)].map(x => x[0]);
};

const extractAsciiWords = s =>
  [...String(s ?? '').normalize('NFKC').matchAll(/[A-Za-z][A-Za-z0-9_-]*[A-Za-z0-9]/g)].map(x => x[0]);

const extractQuotes = s =>
  [...String(s ?? '').matchAll(/「([^「」]{2,})」/g)].map(x => x[1]);

const extractJpNouns = s =>
  [...String(s ?? '').normalize('NFKC').matchAll(/[\p{Script=Han}\p{Script=Katakana}ー]{2,}/gu)].map(x => x[0]);

const COMMON_VISUAL_NOUNS = new Set([
  '比較', '現状', '課題', '差分', '有無', '対象', '範囲', '結果', '構造', '境界',
  '問題', '理由', '確認', '未定', '不明', '未確認', '未記載', '記載', '該当', '項目',
  '一方', '両方', '同じ', '別々', '現行', '今回', '前提', '具体', '方式', '扱い',
  '一致', '相違', '食い違い', '漏れ', '重複', '直接', '経由', '全体', '詳細', '補足',
  '対応', '不要', '必要', '可能', '不可', '場合', '状態', '内容', '設定', '利用',
]);

const COMMON_VISUAL_ASCII = new Set(['vs', 'ok', 'ng']);

const nounInPool = (n, poolNorm) =>
  COMMON_VISUAL_NOUNS.has(n) ||
  poolNorm.includes(n) ||
  (n.length >= 4 && [...Array(n.length - 1).keys()].every(i => poolNorm.includes(n.slice(i, i + 2))));

// 文が「疑問・未確定・選択肢の提示」ではなく断定文かどうかを判定する
const UNCERTAINTY_RE = /(?:か[。？?]?$|[？?]$|未定|不明|未確認|確認する|確認したい|確かめる|決める|判断する|どちら|どれ|かどうか|要否|是非|案では|候補|可能性|疑い|見解|まだ決まっていない|分かっていない)/;
const DECISION_ASSERT_RE = /(?:に決定|と決定|と決まっ|ことにした|で確定|に確定|へ統一した|を採用した)/;

function splitJpSentences(text) {
  return String(text ?? '')
    .replace(/\r\n?/g, '\n')
    .split(/(?:[。\n]+|(?<=[？?]))/)
    .map(s => s.replace(/^\s*[-*+・\d.)]+\s*/, '').trim())
    .filter(s => s.length >= 4);
}

function findMaterialFile(loaded, fileRef) {
  if (!fileRef) return null;
  if (loaded.materialMap.has(fileRef)) return loaded.materialMap.get(fileRef);
  if (loaded.fileKeyMap[fileRef]) return loaded.fileKeyMap[fileRef];
  const base = path.basename(fileRef);
  return loaded.materials.find(m => m.as === base || path.basename(m.path) === base) || null;
}

function parseSourceEntry(entry) {
  if (!entry) return null;
  if (typeof entry === 'object' && (entry.file || entry.quote)) {
    return { file: entry.file || '', quote: entry.quote || '' };
  }
  if (typeof entry === 'string') {
    const m = entry.match(/^([^：:]+)[：:]\s*「([\s\S]+)」$/);
    if (m) return { file: m[1].trim(), quote: m[2] };
  }
  return null;
}

function snippetAround(text, needle) {
  const s = String(text ?? '').normalize('NFKC');
  const escaped = needle.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp((/^\d/.test(needle) ? '(?<!\\d)' : '') + escaped + (/\d$/.test(needle) ? '(?!\\d)' : ''), 'i');
  const m = re.exec(s);
  if (!m) return s.slice(0, 40).replace(/\s+/g, ' ');
  return s.slice(Math.max(0, m.index - 16), m.index + needle.length + 16).replace(/\s+/g, ' ');
}

export function verifyCards(loaded, draftOrCards, { targetIds } = {}) {
  const issues = [];
  const push = (id, severity, kind, text) => issues.push({ id, severity, kind, text });
  const ids = targetIds || loaded.openMarks.map(m => m.id);
  const allMaterialText = loaded.materials.map(m => m.text).join('\n');
  const allMaterialNorm = norm(allMaterialText);

  for (const id of ids) {
    const rm = loaded.round.marks.find(x => x.id === id);
    const pm = loaded.plan.marks?.[id] || {};
    const d = draftOrCards?.marks?.[id];
    if (!rm) continue;
    if (!d) {
      push(id, 'error', 'カード欠落', '出力の marks に含まれていません');
      continue;
    }

    // 1. sources の原文一致チェック
    const parsedSources = [];
    for (const rawSrc of d.sources || []) {
      const src = parseSourceEntry(rawSrc);
      if (!src) continue;
      parsedSources.push(src);
      const mat = findMaterialFile(loaded, src.file);
      if (!mat) {
        push(id, 'error', '根拠のファイル不明', `「${src.file}」が材料一覧にありません`);
      } else if (!src.quote || !mat.normText.includes(norm(src.quote))) {
        push(id, 'error', '根拠の抜き出し不一致', `${src.file}：「${String(src.quote || '').slice(0, 55)}」が原文と一致しません`);
      }
    }

    // このカードで根拠として許される全文プールを構築
    const optTexts = (rm.options || []).flatMap(o => [
      o.label,
      o.description || '',
      loaded.resolvedOptions[id]?.[o.value]?.effect || '',
    ]);
    const preFacts = [
      ...(loaded.plan.background || []).map(f => f.quote ?? f.reading ?? ''),
      ...(pm.facts || []).map(f => f.quote ?? f.reading ?? ''),
      pm.fork || '',
      pm.notes || '',
    ];
    const roundTexts = [
      loaded.round.title || '',
      loaded.round.tldr || '',
      rm.title || '',
      rm.body || '',
      rm.why || '',
      rm.at || '',
      ...optTexts,
    ];
    const factualPool = [allMaterialText, ...preFacts, ...roundTexts].join('\n');
    const fullPool = [factualPool, ...(pm.unknown || [])].join('\n');
    const fullPoolNorm = norm(fullPool);
    const quoteCandidates = [
      allMaterialNorm,
      ...preFacts.map(norm),
      ...roundTexts.map(norm),
    ].filter(Boolean);

    const figVisTexts = figureTexts(d.figure);
    const claimParts = [
      visibleText(d.point || ''),
      visibleText(d.premise || ''),
      ...figVisTexts,
    ].filter(Boolean);
    const claimsBody = claimParts.join('\n');
    const visibleParts = [
      ...claimParts,
      ...(d.terms || []).map(t => visibleText(t.means || '')),
    ].filter(Boolean);
    const combinedBody = visibleParts.join('\n');

    // 2. 「…」の書き換えチェック（2文字以上のかぎ括弧は原文または選択肢ラベルに完全一致すること）
    for (const q of new Set(extractQuotes(combinedBody))) {
      const nq = norm(q);
      if (nq.length < 2) continue;
      if (!quoteCandidates.some(pool => pool.includes(nq))) {
        push(id, 'error', '「」の書き換え', `「${q.slice(0, 50)}」が材料・本文の原文に見つかりません`);
      }
    }

    // 3. 資料に無い数値・英字識別子チェック（terms の用語解説は略語展開のため英字検査から除く）
    const poolNums = new Set(extractNumbers(fullPool));
    for (const num of new Set(extractNumbers(combinedBody))) {
      if (!poolNums.has(num)) {
        push(id, 'warn', '資料に無い数', `${num}（周辺：${snippetAround(combinedBody, num)}）`);
      }
    }
    const poolWords = new Set(extractAsciiWords(fullPool).map(w => w.toLowerCase()));
    const termWords = new Set((d.terms || []).flatMap(t => extractAsciiWords(t.term)).map(w => w.toLowerCase()));
    for (const w of new Set(extractAsciiWords(claimsBody))) {
      const lw = w.toLowerCase();
      if (COMMON_VISUAL_ASCII.has(lw)) continue;
      if (!poolWords.has(lw) && !fullPoolNorm.toLowerCase().includes(lw)) {
        push(id, 'warn', '資料に無い英字語', `${w}${termWords.has(lw) ? '（termsに記載あり）' : ''}（周辺：${snippetAround(claimsBody, w)}）`);
      }
    }

    // 4. 未確定事項（unknown）を前提で既成事実として断定していないかチェック
    const factOnlyNorm = norm([allMaterialText, ...preFacts].join('\n'));
    const unknownList = pm.unknown?.length ? pm.unknown : [rm.title];
    const unknownNouns = new Set(
      unknownList
        .flatMap(extractJpNouns)
        .filter(n => !COMMON_VISUAL_NOUNS.has(n) && !factOnlyNorm.includes(norm(n)))
    );
    const unknownTopicNouns = new Set(
      unknownList.flatMap(extractJpNouns).filter(n => !COMMON_VISUAL_NOUNS.has(n))
    );
    for (const sentence of splitJpSentences(visibleText(d.premise || ''))) {
      if (UNCERTAINTY_RE.test(sentence)) continue;
      const sentNorm = norm(sentence);
      let flagged = false;
      for (const un of unknownNouns) {
        if (sentNorm.includes(norm(un))) {
          push(id, 'error', '未確定事項の断定', `「${un}」を前提で事実のように断定している疑い：「${sentence.slice(0, 55)}」`);
          flagged = true;
          break;
        }
      }
      if (!flagged && DECISION_ASSERT_RE.test(sentence) && !factOnlyNorm.includes(sentNorm)) {
        for (const tn of unknownTopicNouns) {
          if (sentNorm.includes(norm(tn))) {
            push(id, 'error', '未確定事項の断定', `未確定の論点「${tn}」を決定済みとして断定している疑い：「${sentence.slice(0, 55)}」`);
            break;
          }
        }
      }
    }

    // 5. 図・表の中の創作語チェック＋図解のわかりやすさ検査
    const figs = figureArray(d.figure);
    if (!figs.length) {
      push(id, 'warn', '図解なし', 'figure が指定されていません（不要な場合も type:"none", reason:"…" を明記）');
    }
    for (const f of figs) {
      if (!f) continue;
      if (f.type === 'none') {
        if (!String(f.reason || '').trim()) push(id, 'warn', '図解省略の理由なし', 'figure.type="none" には reason が必要です');
        continue;
      }
      if (f.type === 'compare') {
        const cellTexts = [];
        for (const row of f.rows || []) {
          for (const cell of row.slice(1)) {
            const ct = visibleText(cell);
            cellTexts.push(ct);
            const extra = extractJpNouns(ct).filter(n => !nounInPool(norm(n), fullPoolNorm));
            if (extra.length) {
              push(id, 'warn', '図表に資料外の語', `${extra.join('・')}（セル：「${ct.slice(0, 45)}」）`);
            }
          }
        }
        const avgLen = cellTexts.length ? cellTexts.reduce((a, b) => a + b.length, 0) / cellTexts.length : 0;
        const maxLen = cellTexts.reduce((a, b) => Math.max(a, b.length), 0);
        if (avgLen > 28 || maxLen > 48) {
          push(id, 'warn', '図のわかりやすさ注意', `比較表のセルが長文です（平均 ${Math.round(avgLen)} 文字・最大 ${maxLen} 文字）。文字を並べただけの表を避け、短語・記号にするか構造図にしてください`);
        }
      } else if (f.type === 'mermaid') {
        const code = String(f.code || '');
        if (/^\s*(?:flowchart|graph)\b/m.test(code) && !/\bsubgraph\b/.test(code)) {
          const arrows = (code.match(/--+>|\.-+>|==+>/g) || []).length;
          if (arrows > 0 && arrows <= 2) {
            push(id, 'warn', '図のわかりやすさ注意', `矢印 ${arrows} 本だけの単純な流れ図です。箇条書きの言い換えになっていないか確認してください`);
          }
        }
      }
    }

    // 6. Gemini からの材料不足申告
    for (const miss of d.missing || []) {
      push(id, 'info', '材料不足（モデル申告）', String(miss));
    }
  }

  return issues;
}

export function formatCheckReport(issues, layoutFindings = []) {
  const errors = issues.filter(x => x.severity === 'error');
  const warns = issues.filter(x => x.severity === 'warn');
  const infos = issues.filter(x => x.severity === 'info');

  const lines = [
    '# カード照合・レイアウト検査レポート',
    '',
    `- 事実照合エラー: **${errors.length} 件** / 注意: **${warns.length} 件** / 情報: **${infos.length} 件**`,
    `- 見た目の崩れ（はみ出し・孤立矢印）: **${layoutFindings.length} 件**`,
    '',
  ];

  if (!issues.length) {
    lines.push('## 1. 事実照合・図解品質', '', '引っかかった箇所はありません。', '');
  } else {
    lines.push('## 1. 事実照合・図解品質', '', 'Claude はここだけを確認し、必要なら `rNN.cards.json` を直接直すか `--only <id> --revise` を使ってください。', '');
    const byId = {};
    for (const x of issues) (byId[x.id] ||= []).push(x);
    for (const [id, xs] of Object.entries(byId)) {
      lines.push(`### ${id}`, '');
      for (const x of xs) {
        const badge = x.severity === 'error' ? 'ERROR' : x.severity === 'warn' ? 'WARN' : 'INFO';
        lines.push(`- **[${badge}] ${x.kind}** — ${x.text}`);
      }
      lines.push('');
    }
  }

  lines.push('## 2. 見た目の崩れ（Claude が `rNN.cards.json` の HTML/SVG を直接調整する。Gemini は呼び直さない）', '');
  if (!layoutFindings.length) {
    lines.push('はみ出し・折り返し崩れはありません。', '');
  } else {
    for (const f of layoutFindings) {
      lines.push(`- 幅 ${f.width}px \`${f.id}\` 図${f.fig}：**${f.kind}**${f.px ? ` (${f.px}px)` : ''} — ${f.el}`);
    }
    lines.push('');
  }
  return lines.join('\n');
}

// Gemini の下書きと Claude 側の選択肢（effect / replyPrompt）を合流して rNN.cards.json 形式にする
export function mergeCards(loaded, draft, existingCards = null) {
  const marks = { ...(existingCards?.marks || {}) };
  for (const m of loaded.openMarks) {
    const id = m.id;
    const optMeta = loaded.resolvedOptions[id] || {};
    const d = draft?.marks?.[id];
    if (!d) {
      if (!marks[id] && Object.keys(optMeta).length) marks[id] = { options: optMeta };
      continue;
    }
    const figs = figureArray(d.figure);
    const normalizedSources = (d.sources || []).map(x =>
      typeof x === 'object' && x !== null && x.file
        ? { file: x.file, quote: x.quote || '' }
        : String(x)
    );
    marks[id] = {
      ...(d.point ? { point: d.point } : {}),
      ...(d.premise ? { premise: d.premise } : {}),
      ...(figs.length ? { figure: figs.length === 1 ? figs[0] : figs } : {}),
      ...(d.terms?.length ? { terms: d.terms } : {}),
      ...(normalizedSources.length ? { sources: normalizedSources } : {}),
      options: optMeta,
    };
  }
  return { marks };
}
