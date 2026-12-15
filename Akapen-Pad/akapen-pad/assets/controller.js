(function () {
  'use strict';
  // Akapen Pad controller：1件ずつ判断 → 一覧で見直し → 回答をコピー。外部送信なし。
  const P = window.PAD || { marks: [] }, T = window.replyTools, app = document.getElementById('app');
  if (!app) return;
  if (!T) { app.textContent = '回答処理（replyTools）を読み込めませんでした。'; return; }
  const $ = s => document.querySelector(s);
  const KEY = 'akapen-pad:' + (window.PAD_KEY || `${P.topic}-${P.round}`), ZKEY = 'akapen-pad:scale';
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const C = h => h ? (window.clean ? window.clean(String(h)) : esc(h)) : '';
  const cut = s => { s = String(s ?? ''); return esc(s.length > 80 ? s.slice(0, 80) + '…' : s); };
  const clone = v => v === undefined ? undefined : JSON.parse(JSON.stringify(v));
  const store = (k, v) => { try { localStorage.setItem(k, v); } catch (e) { /* 保存できなくても動かす */ } };
  const load = k => { try { return localStorage.getItem(k); } catch (e) { return null; } };
  const story = m => { try { return window.story ? window.story(m) : ''; } catch (e) { return ''; } };

  const M = (P.marks || []).map(m => {
    const n = { ...m, state: m.state || 'open', options: m.options || [] };
    if (n.type === 'confirm') {
      if (!n.options.length) n.options = [{ label: 'このままでよい', value: 'ok' }, { label: '直す', value: 'fix', replyPrompt: 'どこをどう直すか' }];
      if (n.proposed === undefined) n.proposed = 'ok';
    }
    if (n.type === 'multi') n.proposed = n.proposed == null ? [] : [].concat(n.proposed);
    return n;
  });
  const open = M.filter(m => m.state === 'open');
  const byId = id => M.find(m => m.id === id);

  let S = { done: {}, draft: {}, skip: [], undo: [], global: '' };
  try { const r = JSON.parse(load(KEY) || 'null'); if (r && r.done && typeof r.done === 'object') S = { ...S, ...r }; } catch (e) { /* 壊れた保存は無視 */ }
  const save = () => store(KEY, JSON.stringify(S));
  let scale = Math.min(1.5, Math.max(0.85, +load(ZKEY) || 1)), lock = 0;

  const undecided = () => open.filter(m => !S.done[m.id]);
  const cur = () => S.at ? byId(S.at) : null;
  const draft = m => S.draft[m.id] || (S.draft[m.id] = m.state === 'open' ? { value: clone(m.proposed) } : {});
  const vals = a => [].concat(a.value ?? []).map(String);
  const isOther = a => typeof a.other === 'string';
  const label = (m, v) => (m.options.find(o => String(o.value) === String(v)) || {}).label ?? v;
  const valText = (m, v) => m.type === 'text' ? String(v ?? '') : [].concat(v ?? []).map(x => label(m, x)).join('、');
  const needReply = (m, a) => {
    if (isOther(a) || m.state !== 'open') return '';
    const ps = m.options.filter(o => vals(a).includes(String(o.value))).map(o => o.replyPrompt).filter(Boolean);
    if (m.type === 'confirm' && a.value === 'fix' && !ps.length) ps.push('どこをどう直すか');
    return ps.join(' / ');
  };
  const problem = (m, a) => {
    if (m.state !== 'open') return null;
    if (m.type === 'text') return String(a.value ?? '').trim() ? null : ['記述を入力してください。', 'value'];
    if (isOther(a)) return a.other.trim() ? null : ['「その他」の内容を入力してください。', 'other'];
    if (!vals(a).length) return ['選択肢を選んでください。', ''];
    const p = needReply(m, a);
    return p && !String(a.reply ?? '').trim() ? [`返信を書いてください：${p}`, 'reply'] : null;
  };
  const tidy = (m, a) => {
    for (const k of ['reply', 'other']) if (typeof a[k] === 'string') { a[k] = a[k].trim(); if (!a[k]) delete a[k]; }
    if (m.type === 'text' && typeof a.value === 'string') a.value = a.value.trim();
    if (m.state !== 'open') delete a.value;
    return a;
  };
  const data = () => ({
    topic: P.topic, round: P.round, global: (S.global || '').trim(),
    unseen: undecided().map(m => m.id),
    marks: M.map(m => ({ ...m, answer: m.state === 'resolved' ? {} : S.done[m.id] || {} }))
  });
  const out = () => { const t = $('#output'); if (t) t.value = T.replyFormat(data()); };
  const note = t => { const e = $('.error'); if (e) e.textContent = t; };

  const show = (id, fi) => {
    S.at = id || null; S.fi = !!(id && fi);
    if (id && S.done[id]) S.draft[id] = clone(S.done[id]); // 未確定の再編集は捨て、送る内容と表示を一致させる
    save(); render();
  };
  const advance = m => {
    if (S.fi || m.state !== 'open') return show(null);
    const i = open.indexOf(m), rest = undecided().filter(x => x !== m && !S.skip.includes(x.id));
    const n = rest.find(x => open.indexOf(x) > i) || rest[0];
    show(n ? n.id : null);
  };
  const commit = (m, a) => {
    S.undo = S.undo.concat({ id: m.id, prev: S.done[m.id] || null }).slice(-30);
    S.done[m.id] = a; S.draft[m.id] = clone(a);
    S.skip = S.skip.filter(id => id !== m.id);
    advance(m);
  };
  const ask = (msg, ok, fn) => {
    const d = $('#confirm');
    if (!d || !d.showModal) { if (window.confirm(msg)) fn(); return; }
    d.innerHTML = `<p>${esc(msg)}</p><div><button type="button">戻って確認</button> <button type="button" class="primary" data-yes>${esc(ok)}</button></div>`;
    const t0 = Date.now();
    d.onclick = e => { const b = e.target.closest('button'); if (!b || Date.now() - t0 < 600) return; d.close(); if (b.hasAttribute('data-yes')) fn(); };
    d.showModal(); d.querySelector('button').focus();
  };
  const copyNow = () => {
    const t = $('#output'); out(); t.focus({ preventScroll: true }); t.select();
    let ok = false; try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    const fail = () => note('自動でコピーできませんでした。選択中の回答を ⌘C（Ctrl+C）でコピーしてください。');
    if (ok) note('コピーしました。貼り付けて送ってください（自動送信はしません）。');
    else if (navigator.clipboard) navigator.clipboard.writeText(t.value).then(() => note('コピーしました。'), fail);
    else fail();
  };

  const act = {
    decide() {
      const m = cur(); if (!m || m.state === 'resolved') return show(null);
      const a = { ...draft(m) }; delete a.deferred;
      const err = problem(m, a);
      if (err) { note(err[0]); const f = err[1] && $('#' + err[1]); return f ? f.focus() : $('.choices')?.scrollIntoView({ block: 'nearest', behavior: 'smooth' }); }
      commit(m, tidy(m, a));
    },
    defer() { const m = cur(); if (m && m.allowDefer && m.state === 'open') commit(m, tidy(m, T.setDeferred(draft(m), true))); },
    skip() {
      const m = cur(); if (!m) return;
      if (m.state === 'open' && !S.done[m.id] && !S.skip.includes(m.id)) S.skip.push(m.id);
      advance(m);
    },
    undo() {
      const u = S.undo.pop(); if (!u) return;
      const back = clone(S.done[u.id]); if (back) delete back.deferred;
      if (u.prev) S.done[u.id] = u.prev; else { delete S.done[u.id]; S.draft[u.id] = back; }
      show(u.id, S.fi || !S.at);
    },
    index() { show(null); },
    copy() {
      const d = data(), bad = T.fixWithoutReply(d.marks);
      if (bad.length) return note(`「直す」の返信がありません：${bad.join('、')}`);
      if (d.unseen.length) ask(`未決定が ${d.unseen.length} 件あります（${d.unseen.join('、')}）。このままコピーすると「未確認」として報告され、案どおり確定として扱われます。`, '未決定のままコピー', copyNow);
      else copyNow();
    }
  };

  const LOGO = '<svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><rect width="24" height="24" rx="6" fill="#c8312b"/><path d="M7 17l1-4 7-7 3 3-7 7z" fill="#fff"/></svg>';
  const head = () => {
    const n = open.length, d = n - undecided().length;
    return `<header class="top"><span class="brand">${LOGO}Akapen Pad</span><span class="counter">決定 ${d}/${n}</span>` +
      '<button type="button" id="smaller" aria-label="文字を小さく">A−</button><button type="button" id="larger" aria-label="文字を大きく">A＋</button>' +
      '<button type="button" id="up" aria-label="1画面上へ">▲</button><button type="button" id="down" aria-label="1画面下へ">▼</button>' +
      `<button type="button" id="index">一覧</button></header><div class="track"><i style="width:${n ? Math.round(d / n * 100) : 100}%"></i></div>`;
  };
  const foot = m => {
    const b = (id, t, c) => `<button type="button" id="${id}"${c ? ` class="${c}"` : ''}${id === 'undo' && !S.undo.length ? ' disabled' : ''}>${t}</button>`;
    if (!m) return `<footer class="bar">${b('undo', '戻す')}${b('copy', '回答をコピー', 'primary')}</footer>`;
    if (m.state === 'resolved') return `<footer class="bar">${b('undo', '戻す')}${b('decide', '一覧へ', 'primary')}</footer>`;
    const lat = m.state === 'later';
    return `<footer class="bar">${b('undo', '戻す')}${b('skip', lat || S.fi ? '一覧へ' : 'あとで')}${m.allowDefer && !lat ? b('defer', '保留') : ''}${b('decide', lat ? '返信を確定' : '決定', 'primary')}</footer>`;
  };
  const jump = m => m && m.state === 'open' && /^(choice|confirm|multi)$/.test(m.type) ? '<button type="button" id="jump" style="display:flex;flex:none;align-items:center;gap:.5em;width:100%;box-sizing:border-box;height:44px;min-height:44px;margin:0;padding:0 var(--edge);border:0;border-top:1px solid var(--line);border-radius:0;background:var(--paper);color:var(--ink)"><span style="flex:none">選択中</span><strong id="jumpv" style="min-width:0;overflow:hidden;text-overflow:ellipsis"></strong><span style="flex:none" aria-hidden="true">⌄</span><span style="flex:none;margin-left:auto;color:var(--shu-ink)">選択肢へ ↓</span></button>' : '';
  const opt = (m, o) => `<button type="button" class="option" data-opt="${esc(o.value)}" aria-pressed="false"><span class="check" aria-hidden="true"></span><span class="copy"><strong>${esc(o.label ?? o.value)}</strong>` +
    (o.descriptionHtml ? `<span class="small">${C(o.descriptionHtml)}</span>` : '') +
    (o.effectHtml ? `<span class="small">影響：${C(o.effectHtml)}</span>` : '') +
    (o.replyPrompt ? `<span class="small">選ぶと返信が必要：${esc(o.replyPrompt)}</span>` : '') +
    `</span>${vals({ value: m.proposed }).includes(String(o.value)) ? '<span class="badge">案</span>' : ''}</button>`;
  const card = m => {
    const lat = m.state === 'later', ro = m.state === 'resolved';
    const where = ro ? '決定済み' : lat ? '後のラウンド・返信のみ' : `問い ${open.indexOf(m) + 1}/${open.length}`;
    let h = `<p class="eyebrow">${[m.section, where, m.type === 'multi' && !lat && !ro ? '複数選択可' : '', m.id].filter(Boolean).map(esc).join(' · ')}</p><h1>${esc(m.title || m.id)}</h1>${story(m)}`;
    if (ro) return h + (m.resolutionHtml ? `<div class="choices"><div class="option" aria-pressed="true"><span class="check" aria-hidden="true">✓</span><span class="copy"><strong>決まったこと</strong><span class="small">${C(m.resolutionHtml)}</span></span></div></div>` : '');
    if (!lat && m.type === 'text') h += '<label><span>記述（必須）</span><textarea id="value" rows="6"></textarea></label>';
    else if (!lat) h += `<div class="choices">${m.options.map(o => opt(m, o)).join('')}` +
      (m.allowOther ? '<button type="button" class="option" data-other aria-pressed="false"><span class="check" aria-hidden="true"></span><span class="copy"><strong>その他</strong><span class="small">選択肢にない答えを書く</span></span></button>' : '') + '</div>' +
      (m.allowOther ? '<label style="display:none"><span>その他の内容（必須）</span><textarea id="other" rows="3"></textarea></label>' : '');
    if (m.type !== 'text' || lat) h += '<label><span></span><textarea id="reply" rows="3"></textarea></label>';
    return h + '<p class="error" role="alert"></p>';
  };
  const status = m => {
    const a = S.done[m.id];
    if (m.state === 'resolved') return ['決定済み', ''];
    if (m.state === 'later') return a && a.reply ? ['返信', cut(a.reply)] : ['後のラウンド', ''];
    if (!a) return [S.skip.includes(m.id) ? 'あとで' : '未決定', '案：' + (cut(valText(m, m.proposed)) || '—')];
    const r = a.reply ? ' / ' + cut(a.reply) : '';
    if (a.deferred) return ['保留', r.slice(3)];
    if (a.other) return ['その他', cut(a.other)];
    return [T.isChanged(m, a) ? '変更' : '案どおり', cut(valText(m, a.value)) + r];
  };
  const summary = () => {
    const u = undecided().length;
    const co = [].concat(P.carryOver || []).map(x => typeof x === 'string' ? C(x) : x ? esc(x.text || x.title) + (x.noteHtml ? `<div class="small">${C(x.noteHtml)}</div>` : '') : '').filter(Boolean);
    return `<p class="eyebrow">${esc(P.topic)} r${esc(String(P.round ?? '').padStart(2, '0'))} · まとめ</p><h1>${esc(P.title || 'まとめと回答')}</h1>` +
      (P.tldrHtml ? `<div class="point">${C(P.tldrHtml)}</div>` : '') +
      (co.length ? `<details><summary>前回からの持ち越し</summary>${co.map(x => `<div>${x}</div>`).join('')}</details>` : '') +
      `<p class="small">${u ? `未決定 ${u} 件（行を押すと開きます）` : 'すべて決定しました。'}</p>` +
      M.map(m => { const [b, d] = status(m); return `<button type="button" class="review" data-id="${esc(m.id)}"><span class="badge">${b}</span><span class="copy"><strong>${esc(m.id)}　${esc(m.title || '')}</strong>${d ? `<span class="small">${d}</span>` : ''}</span></button>`; }).join('') +
      '<label><span>全体コメント（1行・任意）</span><input id="global" type="text" maxlength="400" autocomplete="off"></label>' +
      '<label><span>回答（コピーして Claude に貼り付け）</span><textarea id="output" rows="8" readonly></textarea></label><p class="error" role="status"></p>';
  };
  const fill = m => {
    const a = draft(m);
    for (const k of ['value', 'other', 'reply']) { const t = $('#' + k); if (t) t.value = typeof a[k] === 'string' ? a[k] : ''; }
  };
  const sync = m => { // 選択は表示をその場で更新するだけ（再描画しないので位置が飛ばない）
    const a = draft(m), oth = isOther(a), on = vals(a);
    app.querySelectorAll('.option[data-opt],.option[data-other]').forEach(b => {
      const p = b.hasAttribute('data-other') ? oth : !oth && on.includes(b.dataset.opt);
      b.setAttribute('aria-pressed', String(p)); b.firstChild.textContent = p ? '✓' : '';
    });
    const j = $('#jumpv'); if (j) j.textContent = oth ? 'その他' : on.length ? valText(m, on) : '未選択';
    const o = $('#other'); if (o) { o.parentNode.style.display = oth ? '' : 'none'; if (!oth) o.value = ''; }
    const r = $('#reply');
    if (r) {
      const p = needReply(m, a);
      r.parentNode.style.display = oth ? 'none' : '';
      r.previousElementSibling.textContent = p ? `返信（必須）：${p}` : m.state === 'later' ? '返信（任意）' : '補足・返信（任意）';
      r.placeholder = p || '';
    }
  };
  const render = () => {
    const m = cur();
    app.innerHTML = head() + `<main id="scroll" tabindex="-1"><div class="sheet">${m ? card(m) : summary()}</div></main>` + jump(m) + foot(m);
    if (m) { fill(m); sync(m); } else { $('#global').value = S.global || ''; out(); }
    try { if (window.mountStory) window.mountStory(); } catch (e) { /* 図の調整失敗でも操作は続ける */ }
    $('#scroll').focus({ preventScroll: true });
  };

  const STEPS = [0.85, 0.92, 1, 1.1, 1.2, 1.35, 1.5];
  const setScale = v => {
    const s = $('#scroll'), r = s ? s.scrollTop / Math.max(1, s.scrollHeight) : 0;
    scale = v; document.documentElement.style.setProperty('--scale', String(v)); store(ZKEY, String(v));
    if (s) s.scrollTop = r * s.scrollHeight;
  };
  const zoom = d => { const i = STEPS.findIndex(x => x >= scale - 0.001); setScale(STEPS[Math.max(0, Math.min(STEPS.length - 1, (i < 0 ? STEPS.length - 1 : i) + d))]); };
  const page = d => { const s = $('#scroll'); if (s) s.scrollBy({ top: d * 0.85 * s.clientHeight, behavior: 'smooth' }); };

  app.addEventListener('click', e => {
    const b = e.target.closest('button');
    if (!b || b.disabled || Date.now() < lock) return; // 画面切替直後の2回目のクリックは無視（連打・ダブルクリック対策）
    const m = cur();
    if (m && b.matches('.option[data-opt]')) {
      const o = m.options.find(x => String(x.value) === b.dataset.opt);
      if (o) { S.draft[m.id] = T.chooseOption(m, draft(m), o.value); note(''); save(); sync(m); }
      return;
    }
    if (m && b.hasAttribute('data-other')) {
      const a = draft(m); delete a.deferred; if (!isOther(a)) a.other = '';
      save(); sync(m); return $('#other').focus({ preventScroll: true });
    }
    if (b.id === 'smaller' || b.id === 'larger') return zoom(b.id === 'larger' ? 1 : -1);
    if (b.id === 'jump') return $('.choices')?.scrollIntoView({ block: 'start', behavior: 'smooth' });
    if (b.id === 'up' || b.id === 'down') return page(b.id === 'down' ? 1 : -1);
    lock = Date.now() + 700;
    if (b.classList.contains('review')) return show(b.dataset.id, true);
    if (act[b.id]) act[b.id]();
  });
  app.addEventListener('input', e => {
    const t = e.target, m = cur();
    if (t.id === 'global') { S.global = t.value.replace(/\s*[\r\n]+\s*/g, ' '); save(); return out(); }
    if (!m || !['value', 'other', 'reply'].includes(t.id)) return;
    draft(m)[t.id] = t.value; note(''); save();
  });
  document.addEventListener('keydown', e => {
    if (!/^Page(Up|Down)$/.test(e.key) || /^(TEXTAREA|INPUT)$/.test(e.target.tagName)) return;
    const s = $('#scroll');
    if (s && !s.contains(e.target)) { e.preventDefault(); page(e.key === 'PageDown' ? 1 : -1); }
  });

  setScale(scale);
  if (S.at === undefined || (S.at && !byId(S.at))) { const f = undecided()[0]; S.at = f ? f.id : null; }
  show(S.at, S.fi);
})();
