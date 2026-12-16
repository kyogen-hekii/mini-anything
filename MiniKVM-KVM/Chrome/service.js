'use strict';
const IDX = chrome.runtime.getURL('index.html'), LIST = IDX + '?list';
const OPS = new Set(['state', 'bind', 'send', 'unbind', 'list', 'prev', 'next', 'bb', 'back', 'go', 'pinBB', 'zoom', 'focus', 'close', 'new']);
const blank = () => ({ w: null, bb: null, cur: null, prev: null, list: null, fo: {}, zo: {}, par: {}, hz: {} });
let S = null, Q = Promise.resolve();

const run = f => {
  const p = Q.then(async () => {
    if (!S) { const r = await chrome.storage.session.get('s'); S = Object.assign(blank(), r.s); }
    const b = JSON.stringify(S);
    try { return await f(); }
    finally { if (JSON.stringify(S) !== b) await chrome.storage.session.set({ s: S }); }
  });
  Q = p.catch(() => {});
  return p;
};
const bg = f => { run(f).catch(() => {}); };
const reset = () => { const hz = S.hz; S = blank(); S.hz = hz; };

const url = t => t.pendingUrl || t.url || '';
const isUI = t => url(t).startsWith(IDX);
const ok = t => !isUI(t) && !/^(about:blank)?$/.test(url(t));
const host = u => { try { return new URL(u).hostname; } catch { return ''; } };
const hk = h => { let x = 2166136261; for (let i = 0; i < h.length; i++) x = Math.imul(x ^ h.charCodeAt(i), 16777619); return 'h' + (x >>> 0).toString(36); };
const canF = u => {
  try {
    const { protocol: p, hostname: h } = new URL(u);
    return (p === 'https:' && (h === 'claude.ai' || h === 'chatgpt.com' || h === 'app.github.dev' || h.endsWith('.app.github.dev'))) ||
      (p === 'http:' && (h === '127.0.0.1' || h === 'localhost'));
  } catch { return false; }
};
const cont = w => w.tabs.filter(t => !isUI(t)).sort((a, b) => a.index - b.index);
const active = w => { const a = w.tabs.find(t => t.active); return a && !isUI(a) ? a.id : null; };
const base = w => active(w) ?? S.cur;

async function alive() {
  if (S.w == null) return null;
  const w = await chrome.windows.get(S.w, { populate: true }).catch(() => null);
  if (!w) { reset(); return null; }
  return w;
}
function touch(id) { if (id != null && id !== S.cur) { S.bk = { id, c: S.cur, p: S.prev }; S.prev = S.cur; S.cur = id; } }
function fix(w) {
  for (const t of w.tabs) if (isUI(t) && (t.id === S.cur || t.id === S.prev)) {
    const b = S.bk;
    if (S.cur === t.id) { if (b && b.id === t.id) { S.cur = b.c; S.prev = b.p; } else { S.cur = S.prev; S.prev = null; } }
    if (S.prev === t.id) S.prev = null;
    S.bk = null;
  }
}
async function own(id) {
  const t = Number.isInteger(id) && await chrome.tabs.get(id).catch(() => null);
  if (!t || S.w == null || t.windowId !== S.w || isUI(t)) throw '専用窓のタブではありません';
  return t;
}
async function goTab(id) {
  const t = await own(id);
  if (!t.active) await chrome.tabs.update(t.id, { active: true });
  touch(t.id);
}

async function setZ(id, z) {
  if (!S.zo[id]) {
    const [c, s] = await Promise.all([chrome.tabs.getZoom(id), chrome.tabs.getZoomSettings(id)]);
    S.zo[id] = { z: c, m: s.mode, s: s.scope };
  }
  await chrome.tabs.setZoomSettings(id, { mode: 'automatic', scope: 'per-tab' });
  await chrome.tabs.setZoom(id, z);
}
async function unzoom(id) {
  const o = S.zo[id];
  if (!o) return;
  delete S.zo[id];
  try {
    await chrome.tabs.setZoomSettings(id, { mode: 'automatic', scope: 'per-tab' });
    await chrome.tabs.setZoom(id, o.z);
  } catch {}
  try {
    await chrome.tabs.setZoomSettings(id, { mode: o.m, scope: o.s });
  } catch {}
}
function drop(id) {
  const p = S.par[id];
  for (const k in S.par) if (S.par[k] === id) { if (p != null) S.par[k] = p; else delete S.par[k]; }
  delete S.par[id]; delete S.fo[id]; delete S.zo[id]; S.bk = null;
  if (S.bb === id) S.bb = null;
  if (S.list === id) S.list = null;
  if (S.cur === id) { S.cur = S.prev; S.prev = null; } else if (S.prev === id) S.prev = null;
}
async function release(id) {
  await unzoom(id);
  if (S.fo[id]) chrome.tabs.sendMessage(id, { type: 'pad-focus', enabled: false }, { frameId: 0 }).catch(() => {});
  drop(id);
}

async function step(w, d) {
  const cs = cont(w);
  if (!cs.length) throw 'タブがありません';
  const i = cs.findIndex(t => t.id === base(w));
  await goTab(cs[i < 0 ? (d > 0 ? 0 : cs.length - 1) : (i + d + cs.length) % cs.length].id);
}
async function back(w) {
  if (S.prev == null) throw '直前のタブがありません';
  await goTab(S.prev);
}
const anc = (id, ids) => {
  for (let p = S.par[id], n = 0; p != null && n < 64; p = S.par[p], n++) if (ids.has(p)) return p;
  return null;
};
async function bb(w) {
  const ids = new Set(cont(w).map(t => t.id)), v = active(w);
  for (const t of cont(w)) { const o = t.openerTabId; if (o != null && o !== t.id && ids.has(o) && S.par[t.id] == null) S.par[t.id] = o; }
  let g = ids.has(S.bb) ? S.bb : anc(base(w), ids);
  if (g == null && v != null && anc(S.prev, ids) === v) g = v;
  if (g == null) throw 'bbの対象タブがありません';
  if (g === v) return back(w);
  await goTab(g);
}
async function list(w) {
  const a = w.tabs.find(t => t.active);
  if (a && isUI(a)) {
    const cs = cont(w), g = cs.some(t => t.id === S.cur) ? S.cur : cs[0]?.id;
    if (g != null) await goTab(g);
    return;
  }
  let l = w.tabs.find(t => t.id === S.list && isUI(t)) || w.tabs.find(t => url(t) === LIST);
  if (l) { await chrome.tabs.update(l.id, { active: true }); chrome.runtime.sendMessage({ type: 'pad-refresh' }).catch(() => {}); }
  else l = await chrome.tabs.create({ windowId: w.id, url: LIST, active: true });
  S.list = l.id;
}

async function view(wid) {
  const w = await alive(), here = !!w && wid === w.id, sc = { prev: '', next: '', list: '', bb: '' };
  if (w) fix(w);
  for (const c of await chrome.commands.getAll()) if (Object.hasOwn(sc, c.name)) sc[c.name] = c.shortcut || '';
  const cs = w ? cont(w) : [], ids = new Set(cs.map(t => t.id)), v = id => (ids.has(id) ? id : null);
  const items = here ? await Promise.all(cs.map(async t => ({
    id: t.id,
    title: String(t.title || ''),
    site: host(url(t)),
    zoom: Math.round((await chrome.tabs.getZoom(t.id).catch(() => 1)) * 100) / 100,
    focus: !!S.fo[t.id] && canF(t.url),
    canFocus: canF(t.url),
    pinned: !!t.pinned
  }))) : [];
  return { windowId: w ? w.id : null, here, current: v(S.cur), bb: v(S.bb), previous: v(S.prev), items, shortcuts: sc };
}

async function handle(m, s) {
  const op = m && m.op;
  if (!OPS.has(op)) throw '不明な操作です';
  const wid = s.tab ? s.tab.windowId : (await chrome.windows.getLastFocused({ windowTypes: ['normal'] }).catch(() => null))?.id;
  const w = await alive(), here = !!w && wid === w.id;
  if (here) { fix(w); touch(active(w)); }
  if (!here && !['state', 'bind', 'send'].includes(op)) throw 'この窓は専用窓ではありません(送る・指定のみ可能)';
  switch (op) {
    case 'bind': {
      if (here) break;
      if (w) throw '別の窓が専用です。先にその窓で解除してください';
      const x = wid != null && await chrome.windows.get(wid, { populate: true }).catch(() => null);
      if (!x || x.type !== 'normal' || x.incognito) throw '通常のChrome窓で指定してください';
      reset(); S.w = x.id;
      for (const t of x.tabs) if (t.openerTabId != null) S.par[t.id] = t.openerTabId;
      touch(active(x));
      break;
    }
    case 'send': {
      if (here) throw 'この窓はすでに専用窓です';
      const x = wid != null && await chrome.windows.get(wid, { populate: true }).catch(() => null);
      const t = x && x.type === 'normal' && x.tabs.find(y => y.active);
      if (!t || isUI(t)) throw '送れるタブがありません';
      if (t.incognito) throw 'シークレット窓のタブは送れません';
      if (w) {
        await chrome.tabs.move(t.id, { windowId: w.id, index: -1 });
        await chrome.tabs.update(t.id, { active: true });
      } else {
        const n = await chrome.windows.create({ tabId: t.id, focused: false, width: 922, height: 1404 });
        reset(); S.w = n.id;
      }
      touch(t.id);
      break;
    }
    case 'unbind':
      for (const t of w.tabs) await release(t.id);
      reset();
      break;
    case 'list': await list(w); break;
    case 'prev': await step(w, -1); break;
    case 'next': await step(w, 1); break;
    case 'bb': await bb(w); break;
    case 'back': await back(w); break;
    case 'go': await goTab(m.id); break;
    case 'pinBB': { const t = await own(m.id); S.bb = S.bb === t.id ? null : t.id; break; }
    case 'zoom': {
      const t = await own(m.id), z = m.zoom;
      if (typeof z !== 'number' || !(z >= 0.8 && z <= 1.75)) throw '倍率は0.8〜1.75で指定してください';
      const r = Math.round(z * 100) / 100;
      await setZ(t.id, r);
      const h = host(t.url);
      if (h) S.hz[hk(h)] = r;
      break;
    }
    case 'focus': {
      const t = await own(m.id);
      if (typeof m.enabled !== 'boolean') throw 'enabledが不正です';
      if (!m.enabled) {
        delete S.fo[t.id];
        if (canF(t.url)) await chrome.tabs.sendMessage(t.id, { type: 'pad-focus', enabled: false }, { frameId: 0 }).catch(() => null);
        break;
      }
      if (!canF(t.url)) throw '整形モードの対象外のページです';
      const r = await chrome.tabs.sendMessage(t.id, { type: 'pad-focus', enabled: true }, { frameId: 0 }).catch(() => null);
      if (!r || r.ok !== true) throw 'ページが応答しません。拡張導入前から開いているタブは手動で再読み込みしてください';
      S.fo[t.id] = 1;
      break;
    }
    case 'close': {
      const t = await own(m.id), cs = cont(w);
      if (t.pinned) throw '固定タブは閉じられません';
      if (cs.length < 2) throw '最後のタブは閉じられません';
      const n = cs[(cs.findIndex(x => x.id === t.id) + 1) % cs.length].id, p = S.prev;
      if (t.active) { await goTab(n); S.prev = p === n || p === t.id ? null : p; }
      else if (S.cur === t.id) { S.cur = n; if (S.prev === n) S.prev = null; }
      await chrome.tabs.remove(t.id);
      drop(t.id);
      break;
    }
    case 'new': {
      const t = await own(m.id);
      if (!/^https?:\/\//.test(t.url || '')) throw 'このタブからは新規作成できません';
      const n = await chrome.tabs.create({ windowId: S.w, url: t.url, index: t.index + 1, openerTabId: t.id, active: true });
      S.par[n.id] = t.id;
      touch(n.id);
      break;
    }
  }
  return { ok: true, state: await view(wid) };
}

chrome.runtime.onMessage.addListener((m, s, r) => {
  if (s.id !== chrome.runtime.id) return;
  const u = s.url || '';
  const ui = u === IDX || u.startsWith(IDX + '?') || u.startsWith(IDX + '#');
  if (!ui) {
    if (!s.tab || !m || m.op !== 'hello') return;
    run(async () => ({
      enabled: s.frameId === 0 && canF(u) && s.tab.windowId === S.w && !!S.fo[s.tab.id] && !!(await alive())
    })).then(r, () => r({ enabled: false }));
    return true;
  }
  run(() => handle(m, s)).then(r, e => r({ ok: false, error: typeof e === 'string' ? e : '操作に失敗しました' }));
  return true;
});

const CMD = { prev: w => step(w, -1), next: w => step(w, 1), list, bb };
chrome.commands.onCommand.addListener((c, tab) => {
  if (!Object.hasOwn(CMD, c)) return;
  bg(async () => {
    const w = await alive();
    if (!w) return;
    const lf = await chrome.windows.getLastFocused().catch(() => null);
    if (!lf || lf.id !== w.id || (tab && tab.windowId !== w.id)) return;
    fix(w); touch(active(w));
    await CMD[c](w);
  });
});

chrome.tabs.onActivated.addListener(({ tabId, windowId }) => bg(async () => {
  if (windowId !== S.w) return;
  const t = await chrome.tabs.get(tabId).catch(() => null);
  if (t && t.active && t.windowId === S.w && t.id !== S.list && ok(t)) touch(t.id);
}));
chrome.tabs.onCreated.addListener(t => bg(() => {
  if (t.windowId === S.w && t.openerTabId != null) S.par[t.id] = t.openerTabId;
}));
chrome.tabs.onRemoved.addListener((id, i) => bg(() => { if (i.windowId === S.w) drop(id); }));
chrome.tabs.onDetached.addListener((id, i) => bg(async () => { if (i.oldWindowId === S.w) await release(id); }));
chrome.windows.onRemoved.addListener(id => bg(() => { if (id === S.w) reset(); }));
chrome.tabs.onUpdated.addListener((id, i, tab) => {
  if ((i.status !== 'complete' && !i.url) || (S && tab && tab.windowId !== S.w)) return;
  bg(async () => {
    const t = await chrome.tabs.get(id).catch(() => null);
    if (!t || S.w == null || t.windowId !== S.w) return;
    if (i.url) {
      if (id === S.list && ok(t)) S.list = null;
      const w = await alive();
      if (w) { fix(w); if (t.active && ok(t)) touch(id); }
    }
    if (isUI(t) || i.status !== 'complete') return;
    const h = host(t.url), z = h ? S.hz[hk(h)] : null;
    if (z == null) return;
    const c = await chrome.tabs.getZoom(id).catch(() => null);
    if (c != null && Math.abs(c - z) > 0.005) await setZ(id, z).catch(() => {});
  });
});
