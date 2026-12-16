'use strict';
(() => {
const LIST = new URLSearchParams(location.search).has('list');
const app = document.getElementById('app');
const NS = 'http://www.w3.org/2000/svg';
const Z = [0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75];
const OPS = new Set(['state','bind','send','unbind','list','prev','next','bb','back','go','pinBB','zoom','focus','close','new']);
const KEYN = { prev: '前へ', next: '次へ', list: '一覧', bb: 'bb' };
const P = {
  logo: 'M3 9h18v11H3zM3 9V5h7v4M10 6h6v3',
  prev: 'M15 5l-7 7 7 7', next: 'M9 5l7 7-7 7',
  back: 'M9 5L4 10l5 5M4 10h10a5 5 0 0 1 0 10h-3',
  bb: 'M7 3h10v18l-5-4-5 4z',
  list: 'M4 6h16M4 12h16M4 18h16',
  search: 'M10.5 4a6.5 6.5 0 1 0 0 13a6.5 6.5 0 1 0 0-13zM15.5 15.5L20 20',
  more: 'M5 12h.01M12 12h.01M19 12h.01',
  minus: 'M6 12h12', plus: 'M12 6v12M6 12h12',
  focus: 'M5 6h14M5 10h14M5 14h9M5 18h6',
  copy: 'M9 9h11v11H9zM15 9V4H4v11h5',
  close: 'M6 6l12 12M18 6L6 18',
  unlink: 'M10 14l-2.5 2.5a3.2 3.2 0 0 1-4.5-4.5L5.5 9.5M14 10l2.5-2.5a3.2 3.2 0 0 1 4.5 4.5L18.5 14.5M8 3v3M3 8h3M16 21v-3M21 16h-3',
  move: 'M13 5H4v14h9M9 12h11M16 8l4 4-4 4',
  win: 'M3 5h18v14H3zM3 9h18',
  warn: 'M12 4l9 16H3zM12 10v4M12 17h.01'
};
const CSS = `
:root{--bg:#0d1828;--sf:#14233a;--s2:#1a2d48;--ln:#284263;--tx:#e6edf6;--mu:#98abc4;--ac:#2db3a3;--ad:#16655d;--pv:#d8b065;--bb:#8db1ff;--dg:#e27b7f;color-scheme:dark}
*{box-sizing:border-box}[hidden]{display:none!important}
html,body{margin:0;background:var(--bg);color:var(--tx)}
body{font:500 15px/1.45 -apple-system,BlinkMacSystemFont,"Hiragino Sans","Hiragino Kaku Gothic ProN","Noto Sans JP",system-ui,sans-serif;-webkit-text-size-adjust:100%;-webkit-font-smoothing:antialiased}
.popup body{width:380px}.popup body.modal{min-height:380px}.list body{font-size:17px}
#app{max-width:744px;margin:0 auto;padding:0 12px 14px}.list #app{padding:0 16px 104px}#app.busy{cursor:progress}
svg{width:22px;height:22px;flex:none;fill:none;stroke:currentColor;stroke-width:1.6;stroke-linecap:round;stroke-linejoin:round}svg.k{stroke-width:3}
.hd{display:flex;align-items:center;gap:8px;height:44px;color:var(--mu);font-size:13px;font-weight:700;letter-spacing:.03em}
.hd svg{width:18px;height:18px;color:var(--ac)}
.list .hd{height:90px;align-items:flex-end;padding-bottom:14px;pointer-events:none;user-select:none}
button{font:inherit;font-weight:600;color:inherit;min-height:44px;min-width:44px;padding:0 12px;border:1px solid var(--ln);border-radius:10px;background:var(--sf);display:inline-flex;align-items:center;justify-content:center;gap:6px;cursor:pointer;touch-action:manipulation;-webkit-tap-highlight-color:transparent}
button:hover:not(:disabled){border-color:#3b5d86}button:disabled{opacity:.38;cursor:default}
:focus-visible{outline:2px solid var(--ac);outline-offset:1px}
.pri{background:var(--ad);border-color:var(--ac);color:#fff}.dg{color:#f2b3b5;border-color:#6d3640}.pri.dg{background:#8c3640;border-color:var(--dg);color:#fff}
.on{border-color:var(--ac);color:#bff3ea}.wide{width:100%}
.panel{display:flex;flex-direction:column;gap:8px;padding:12px;margin:0 0 10px;background:var(--sf);border:1px solid var(--ln);border-radius:12px}
.panel strong{display:flex;align-items:center;gap:8px}.warn{border-color:#66552c;color:#f1d89e}
.note{margin:0;color:var(--mu);font-size:13px;font-weight:500}
.sum{display:flex;flex-wrap:wrap;align-items:center;gap:4px 10px;margin:0 0 10px;font-size:13px;color:var(--mu)}
.sum b{color:var(--tx);font-weight:700}
.pill{color:var(--ac);border:1px solid var(--ac);border-radius:999px;padding:0 8px;font-weight:700}
.nav{display:grid;grid-template-columns:repeat(5,1fr);gap:6px;margin:0 0 10px}
.nav button{flex-direction:column;gap:1px;min-height:58px;padding:6px 2px;font-size:12.5px}
.nav small{max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:10.5px;font-weight:500;color:var(--mu)}
.nav .pv svg{color:var(--pv)}.nav .bbk svg{color:var(--bb)}
.list .nav{position:fixed;left:0;right:0;bottom:0;z-index:5;margin:0;padding:8px max(16px,calc(50% - 356px)) calc(8px + env(safe-area-inset-bottom));background:rgba(13,24,40,.97);border-top:1px solid var(--ln)}
.list .nav button{min-height:66px;font-size:14px}
.curc{padding:10px 12px 12px;margin:0 0 10px;background:var(--s2);border:1px solid var(--ln);border-left:3px solid var(--ac);border-radius:12px}
.lab{display:block;font-size:11.5px;color:var(--ac);font-weight:700;margin-bottom:2px}
.tt{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;overflow-wrap:anywhere;font-weight:650;line-height:1.3;text-align:left}
.mt{display:flex;flex-wrap:wrap;align-items:center;gap:3px 6px;margin-top:3px;font-size:12px;font-weight:500;color:var(--mu)}
.site{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:100%}
.bd{padding:0 6px;border:1px solid;border-radius:999px;font-size:11px;font-weight:700;line-height:17px}
.bd.c{color:var(--ac)}.bd.p{color:var(--pv)}.bd.b{color:var(--bb)}.bd.f{color:#b9e6df}.bd.g{color:#aab8ca}
.srch{display:flex;align-items:center;gap:6px;padding:0 2px 0 12px;margin:0 0 8px;background:var(--sf);border:1px solid var(--ln);border-radius:12px;color:var(--mu)}
.srch input{flex:1;min-width:0;min-height:44px;border:0;background:none;color:var(--tx);font:inherit;outline:none}
.cnt{font-size:12px;font-variant-numeric:tabular-nums}.srch button{border:0;background:none}
.ls{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:4px}
.it{background:var(--sf);border-left:3px solid transparent;border-radius:10px}
.it.cur{background:var(--s2);border-left-color:var(--ac)}.it.bbm{border-left-color:var(--bb)}.it.pv{border-left-color:var(--pv)}
.row{display:flex}
.main{flex:1;min-width:0;display:block;min-height:52px;padding:7px 8px 7px 10px;border:0;background:none;text-align:left}
.list .main{min-height:60px;padding:9px 10px 9px 12px}
.more{border:0;background:none;color:var(--mu);width:48px}
.acts{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;padding:4px 8px 10px 10px}.curc .acts{padding:10px 0 0}
.acts>button{padding:0 4px;font-size:13px;white-space:nowrap}.acts>button svg{width:18px;height:18px}
.zm{grid-column:1/-1;display:flex;align-items:center;gap:6px}.zm .lab{color:var(--mu);margin:0 auto 0 0;font-size:13px}
.zm output{min-width:56px;text-align:center;font-weight:700;font-variant-numeric:tabular-nums}
.empty{padding:18px;text-align:center;color:var(--mu)}
.ft{margin-top:14px;display:flex;flex-direction:column;gap:10px}
.keys{display:flex;flex-wrap:wrap;gap:6px 14px;font-size:12px;color:var(--mu)}.kv{display:inline-flex;align-items:center;gap:5px}
kbd{padding:1px 6px;border:1px solid var(--ln);border-radius:6px;background:var(--s2);color:var(--tx);font:600 12px ui-monospace,Menlo,monospace}
kbd.no{color:var(--pv);border-color:#66552c}
.toast{position:fixed;left:12px;right:12px;bottom:12px;z-index:20;max-width:560px;margin:0 auto;padding:10px 14px;border:1px solid var(--ac);border-radius:10px;background:#10303a;font-size:13.5px;pointer-events:none}
.toast.err{border-color:var(--dg);background:#3a1820}.list .toast{bottom:96px}
.dlg{position:fixed;inset:0;z-index:30;display:flex;align-items:flex-end;justify-content:center;padding:12px 12px 20px;background:rgba(3,9,18,.66)}
.sheet{width:100%;max-width:520px;display:flex;flex-direction:column;gap:10px;padding:16px;background:var(--s2);border:1px solid var(--ln);border-radius:14px}
.sheet h2{margin:0;font-size:16px}.tgt{padding:8px 10px;border:1px solid var(--ln);border-radius:10px;background:var(--sf)}
.bt{display:flex;gap:12px}.bt button{flex:1;min-height:50px}`;

const el = (t, c, x) => { const e = document.createElement(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; };
function icon(n) {
  const s = document.createElementNS(NS, 'svg'); s.setAttribute('viewBox', '0 0 24 24'); s.setAttribute('aria-hidden', 'true');
  if (n === 'more') s.setAttribute('class', 'k');
  const p = document.createElementNS(NS, 'path'); p.setAttribute('d', P[n]); s.append(p); return s;
}
function btn(o) {
  const b = el('button', o.cls || ''); b.type = 'button';
  if (o.op) b.dataset.op = o.op;
  if (o.ask) b.dataset.ask = o.ask;
  if (o.ui) b.dataset.ui = o.ui;
  if (o.id != null) b.dataset.id = String(o.id);
  if (o.zoom != null) b.dataset.zoom = String(o.zoom);
  if (o.enabled != null) b.dataset.enabled = String(o.enabled);
  if (o.icon) b.append(icon(o.icon));
  if (o.label) b.append(el('span', '', o.label));
  if (o.sub != null) b.append(el('small', '', o.sub));
  if (o.aria) b.setAttribute('aria-label', o.aria);
  if (o.title) b.title = o.title;
  if (o.pressed != null) b.setAttribute('aria-pressed', String(!!o.pressed));
  b.disabled = !!o.dis; return b;
}
const near = (a, b) => Math.abs(a - b) < 0.005;
const pct = z => Math.round(z * 100) + '%';
const step = (z, d) => { const v = d > 0 ? Z.find(x => x > z + 0.005) : Z.slice().reverse().find(x => x < z - 0.005); return v === undefined ? null : v; };

function norm(s) {
  s = s && typeof s === 'object' ? s : {};
  const n = v => Number.isInteger(v) ? v : null;
  const sc = s.shortcuts && typeof s.shortcuts === 'object' ? s.shortcuts : {};
  return {
    windowId: n(s.windowId), here: s.here === true, current: n(s.current), bb: n(s.bb), previous: n(s.previous),
    items: (Array.isArray(s.items) ? s.items : []).filter(i => i && Number.isInteger(i.id)).map(i => ({
      id: i.id, title: String(i.title ?? ''), site: String(i.site ?? ''),
      zoom: Number.isFinite(+i.zoom) && +i.zoom > 0 ? +i.zoom : 1,
      focus: i.focus === true, canFocus: i.canFocus === true, pinned: i.pinned === true })),
    shortcuts: { prev: String(sc.prev || ''), next: String(sc.next || ''), list: String(sc.list || ''), bb: String(sc.bb || '') }
  };
}

let state = norm(null), loaded = false, busy = false, open = null, query = '', pending = null, armT = 0, toastT = 0;
const find = id => id == null ? null : state.items.find(i => i.id === id) || null;

const style = document.createElement('style'); style.textContent = CSS; document.head.append(style);
document.documentElement.classList.add(LIST ? 'list' : 'popup');

const hd = el('header', 'hd'); hd.append(icon('logo'), el('span', '', LIST ? 'MiniKVM Tabs · 一覧' : 'MiniKVM Tabs'));
const stEl = el('section'), nav = el('nav', 'nav'), cur = el('section', 'curc');
nav.setAttribute('aria-label', 'タブ移動');
const sb = el('div', 'srch'), q = el('input'), cnt = el('span', 'cnt');
q.type = 'search'; q.placeholder = 'タイトル・ホスト名で検索'; q.autocomplete = 'off'; q.spellcheck = false; q.setAttribute('aria-label', 'タブを検索');
const clr = btn({ ui: 'clear', icon: 'close', aria: '検索をクリア' });
sb.append(icon('search'), q, cnt, clr);
const ls = el('ul', 'ls'), ft = el('footer', 'ft'), toastEl = el('div', 'toast');
toastEl.hidden = true; toastEl.setAttribute('aria-live', 'polite');
const dlg = el('div', 'dlg'), sheet = el('div', 'sheet');
dlg.hidden = true; sheet.setAttribute('role', 'dialog'); sheet.setAttribute('aria-modal', 'true'); dlg.append(sheet);
app.append(hd, stEl, nav, cur, sb, ls, ft, toastEl, dlg);

function info(it, w) {
  const s = state, m = el('span', 'mt');
  w.append(el('span', 'tt', it.title || '(無題)'));
  m.append(el('span', 'site', it.site || 'ホストなし'));
  if (it.id === s.current) m.append(el('span', 'bd c', '現在'));
  if (it.id === s.previous) m.append(el('span', 'bd p', '直前'));
  if (it.id === s.bb) m.append(el('span', 'bd b', 'bb'));
  if (it.pinned) m.append(el('span', 'bd g', '固定'));
  if (it.focus) m.append(el('span', 'bd f', '整形'));
  if (!near(it.zoom, 1)) m.append(el('span', 'bd g', pct(it.zoom)));
  w.append(m); return w;
}
function acts(it) {
  const s = state, id = it.id, lo = step(it.zoom, -1), hi = step(it.zoom, 1), isBB = s.bb === id, last = s.items.length <= 1;
  const d = el('div', 'acts'), z = el('div', 'zm');
  z.append(el('span', 'lab', '文字サイズ'),
    btn({ op: 'zoom', id, zoom: lo, icon: 'minus', aria: '文字を小さく', dis: lo == null }),
    el('output', '', pct(it.zoom)),
    btn({ op: 'zoom', id, zoom: hi, icon: 'plus', aria: '文字を大きく', dis: hi == null }),
    btn({ op: 'zoom', id, zoom: 1, label: '標準', dis: near(it.zoom, 1) }));
  d.append(z,
    btn({ op: 'focus', id, enabled: !it.focus, icon: 'focus', label: it.canFocus ? (it.focus ? '整形 オン' : '整形 オフ') : '整形 対象外', dis: !it.canFocus, pressed: it.focus, cls: it.focus ? 'on' : '' }),
    btn({ op: 'pinBB', id, icon: 'bb', label: isBB ? 'bb解除' : 'bbに指定', pressed: isBB, cls: isBB ? 'on' : '' }),
    btn({ op: 'new', id, icon: 'copy', label: '複製', title: '元のページを新しいタブで開きます。入力内容は送りません。' }),
    btn({ ask: 'close', id, icon: 'close', label: '閉じる', cls: 'dg', dis: it.pinned || last, title: it.pinned ? '固定タブは閉じられません' : last ? '最後のタブは閉じられません' : '確認してから閉じます' }));
  return d;
}

function renderStatus() {
  const s = state, k = [];
  if (!loaded) k.push(el('p', 'note', '読み込み中…'));
  else if (!s.here) {
    const p = el('div', 'panel'), h = el('strong');
    h.append(icon('win'), el('span', '', s.windowId == null ? '専用窓が未指定です' : 'この窓は専用窓ではありません'));
    p.append(h, el('p', 'note', s.windowId == null
      ? '操作したい通常のChrome窓で指定してください。Chromeの再起動後は指定し直します。'
      : '専用窓は別の窓です。切り替えるときは、専用窓で解除してから指定し直してください。'));
    if (s.windowId == null) p.append(btn({ op: 'bind', icon: 'win', label: 'この窓を専用にする', cls: 'pri wide' }));
    if (!LIST) p.append(btn({ ask: 'send', icon: 'move', label: s.windowId == null ? 'このタブを新しい専用窓へ移す' : 'このタブを専用窓へ移す', cls: 'wide' }));
    k.push(p);
  } else {
    const m = el('div', 'sum'), c = find(s.current), n = el('span');
    n.append('タブ ', el('b', '', String(s.items.length)));
    m.append(el('span', 'pill', '専用窓'), n);
    if (c) { const x = el('span'); x.append('現在 ', el('b', '', c.site || '—')); m.append(x); }
    k.push(m);
  }
  const miss = loaded ? Object.keys(KEYN).filter(x => !s.shortcuts[x]) : [];
  if (miss.length) {
    const w = el('div', 'panel warn'), h = el('strong');
    h.append(icon('warn'), el('span', '', 'ショートカット未登録: ' + miss.map(x => KEYN[x]).join('、')));
    w.append(h, el('p', 'note', 'chrome://extensions/shortcuts で割り当ててください。ボタン操作はそのまま使えます。'));
    k.push(w);
  }
  stEl.replaceChildren(...k);
}
function renderNav() {
  const s = state; nav.hidden = !s.here;
  if (!s.here) return nav.replaceChildren();
  const pv = find(s.previous), bb = find(s.bb), sc = s.shortcuts, few = s.items.length < 2, k = v => v || '未登録';
  nav.replaceChildren(
    btn({ op: 'prev', icon: 'prev', label: '前へ', sub: k(sc.prev), dis: few }),
    btn({ op: 'next', icon: 'next', label: '次へ', sub: k(sc.next), dis: few }),
    btn({ op: 'back', icon: 'back', label: '直前', sub: pv ? pv.site || '—' : 'なし', dis: !pv, cls: 'pv' }),
    btn({ op: 'bb', icon: 'bb', label: 'bb', sub: bb ? bb.site || '—' : '未指定', cls: 'bbk' }),
    btn({ op: 'list', icon: LIST ? 'win' : 'list', label: LIST ? '元のタブ' : '一覧', sub: k(sc.list) }));
}
function renderCur() {
  const c = state.here ? find(state.current) : null; cur.hidden = !c;
  if (!c) return cur.replaceChildren();
  cur.replaceChildren(el('span', 'lab', LIST ? '一覧を開く前のタブ' : '現在のタブ'), info(c, el('div')), acts(c));
}
function renderList() {
  const s = state, terms = query.split(/\s+/).filter(Boolean);
  sb.hidden = ls.hidden = !s.here; clr.hidden = !query;
  const hit = s.items.filter(it => { const t = (it.title + ' ' + it.site).toLowerCase(); return terms.every(w => t.includes(w)); });
  cnt.textContent = query ? `${hit.length}/${s.items.length}` : String(s.items.length);
  if (!s.here) return ls.replaceChildren();
  if (!hit.length) return ls.replaceChildren(el('li', 'empty', query ? '一致するタブはありません' : 'タブがありません'));
  ls.replaceChildren(...hit.map(it => {
    const li = el('li', 'it' + (it.id === s.current ? ' cur' : it.id === s.bb ? ' bbm' : it.id === s.previous ? ' pv' : ''));
    const r = el('div', 'row'), b = info(it, btn({ op: 'go', id: it.id, cls: 'main' }));
    if (it.id === s.current) b.setAttribute('aria-current', 'true');
    const mo = btn({ ui: 'more', id: it.id, icon: 'more', cls: 'more', aria: '操作を表示' });
    mo.setAttribute('aria-expanded', String(open === it.id));
    r.append(b, mo); li.append(r);
    if (open === it.id) li.append(acts(it));
    return li;
  }));
}
function renderFoot() {
  const s = state, kl = el('div', 'keys'), k = [kl];
  for (const [x, n] of Object.entries(KEYN)) {
    const w = el('span', 'kv'); w.append(el('span', '', n), el('kbd', s.shortcuts[x] ? '' : 'no', s.shortcuts[x] || '未登録')); kl.append(w);
  }
  if (s.here) k.push(btn({ ask: 'unbind', icon: 'unlink', label: 'この窓の専用指定を解除', cls: 'dg wide' }));
  ft.hidden = !loaded; ft.replaceChildren(...k);
}
function render() {
  if (pending && ((pending.id != null && !find(pending.id)) || (pending.kind === 'unbind' && !state.here) || (pending.kind === 'send' && state.here))) closeDlg();
  if (open != null && !find(open)) open = null;
  renderStatus(); renderNav(); renderCur(); renderList(); renderFoot();
}

function ask(kind, id) {
  const s = state, it = id != null ? find(id) : null;
  if (kind === 'close' && (!it || it.pinned || s.items.length <= 1)) return;
  if (kind === 'unbind' && !s.here) return;
  const C = {
    close: ['このタブを閉じますか', '閉じたタブはここから戻せません。', '閉じる'],
    unbind: ['専用指定を解除しますか', 'タブは閉じずにそのまま残ります。再び使うときは窓を指定し直します。', '解除する'],
    send: ['このタブを専用窓へ移しますか', (s.windowId == null ? '新しい専用窓を作って' : '既存の専用窓へ') + '移動します。複製や再読み込みはしません。', '移動する']
  }[kind];
  if (!C) return;
  pending = { kind, id: it ? it.id : null };
  const t = el('h2', '', C[0]); t.id = 'dlg-t'; sheet.setAttribute('aria-labelledby', 'dlg-t');
  const parts = [t];
  if (it) parts.push(info(it, el('div', 'tgt')));
  parts.push(el('p', 'note', C[1]));
  const no = btn({ ui: 'cancel', label: 'やめる' });
  const ok = btn({ op: kind, id: pending.id, label: C[2], cls: kind === 'send' ? 'pri' : 'pri dg', dis: true });
  const bt = el('div', 'bt'); bt.append(no, ok); parts.push(bt);
  sheet.replaceChildren(...parts); dlg.hidden = false; document.body.classList.add('modal');
  clearTimeout(armT); armT = setTimeout(() => { ok.disabled = false; }, 500);
  no.focus();
}
function closeDlg() { clearTimeout(armT); pending = null; dlg.hidden = true; document.body.classList.remove('modal'); sheet.replaceChildren(); }

function toast(t, err) {
  toastEl.textContent = t; toastEl.className = 'toast' + (err ? ' err' : '');
  toastEl.setAttribute('role', err ? 'alert' : 'status'); toastEl.hidden = false;
  clearTimeout(toastT); toastT = setTimeout(() => { toastEl.hidden = true; }, err ? 6000 : 2200);
}
const DONE = {
  bind: () => 'この窓を専用にしました', send: () => '専用窓へ移しました', unbind: () => '専用指定を解除しました',
  close: () => 'タブを閉じました', new: () => '複製を開きました',
  pinBB: m => state.bb === m.id ? 'bbに指定しました' : 'bb指定を解除しました',
  focus: m => m.enabled ? '整形をオンにしました' : '整形をオフにしました'
};
async function run(m, quiet) {
  if (busy || !OPS.has(m.op)) return;
  busy = true; app.classList.add('busy');
  try {
    const r = await chrome.runtime.sendMessage(m);
    if (r && r.ok === true && r.state) {
      state = norm(r.state); loaded = true;
      if (m.op === 'close' && open === m.id) open = null;
      render();
      if (!quiet && DONE[m.op]) toast(DONE[m.op](m));
    } else {
      toast('失敗: ' + (r && typeof r.error === 'string' && r.error ? r.error : '応答がありません')
        + (m.op === 'focus' ? '　拡張の導入前から開いているタブは、手動で再読み込みしてから試してください。' : ''), true);
      if (!loaded) renderStatus();
    }
  } catch (e) {
    toast('拡張と通信できません。拡張を再読み込みした場合は、この画面を開き直してください。', true);
  } finally {
    busy = false; app.classList.remove('busy');
    if (refreshAgain) { refreshAgain = false; refresh(); }
  }
}
let refreshAgain = false;
const refresh = () => { if (busy) { refreshAgain = true; return; } run({ op: 'state' }, true); };

app.addEventListener('click', e => {
  if (e.target === dlg) return closeDlg();
  const b = e.target.closest('button');
  if (!b || b.disabled || !app.contains(b)) return;
  if (pending && !dlg.contains(b)) return;
  const d = b.dataset;
  if (d.ui === 'cancel') return closeDlg();
  if (d.ui === 'more') { const id = +d.id; open = open === id ? null : id; return renderList(); }
  if (d.ui === 'clear') { q.value = ''; query = ''; renderList(); return q.focus(); }
  if (d.ask) return ask(d.ask, d.id != null ? +d.id : null);
  if (!d.op) return;
  const m = { op: d.op };
  if (d.id != null) m.id = +d.id;
  if (d.op === 'zoom') { m.zoom = +d.zoom; if (!(m.zoom >= 0.8 && m.zoom <= 1.75)) return; }
  if (d.op === 'focus') m.enabled = d.enabled === 'true';
  if (pending) closeDlg();
  run(m);
});
q.addEventListener('input', () => { query = q.value.trim().toLowerCase(); renderList(); });
document.addEventListener('keydown', e => {
  if (e.isComposing) return;
  if (e.key === 'Escape') {
    if (pending) { e.preventDefault(); closeDlg(); }
    else if (open != null) { e.preventDefault(); open = null; renderList(); }
    else if (query) { e.preventDefault(); q.value = ''; query = ''; renderList(); }
    return;
  }
  if (pending) return;
  if (e.target === q && e.key === 'Enter') {
    const f = ls.querySelector('button.main');
    if (f) { e.preventDefault(); run({ op: 'go', id: +f.dataset.id }); }
    return;
  }
  if (e.key === '/' && e.target !== q && !e.metaKey && !e.ctrlKey && !e.altKey && state.here) { e.preventDefault(); q.focus(); }
});
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') refresh(); });
window.addEventListener('focus', refresh);
chrome.runtime.onMessage.addListener((msg, sender) => {
  if (LIST && msg && msg.type === 'pad-refresh' && sender && sender.id === chrome.runtime.id) refresh();
});

render();
refresh();
})();
