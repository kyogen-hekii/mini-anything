(() => {
  'use strict';
  /* Akapen Pad story.js：判断材料の表示、安全化、図の隔離と拡大 */
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const r1 = v => Math.round(v * 10) / 10;
  const tpl = h => { const t = document.createElement('template'); t.innerHTML = String(h ?? ''); return t; };
  const text = h => tpl(h).content.textContent.replace(/\s+/g, ' ').trim();
  const opened = new Set();
  const det = (k, s, h) => `<details data-k="${esc(k)}"${opened.has(k) ? ' open' : ''}><summary>${s}</summary>${h}</details>`;
  const ICON = '<svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" focusable="false"><path d="M9 4H4v5M15 4h5v5M9 20H4v-5M15 20h5v-5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>';

  /* clean：template経由の許可リスト。外部読込・script・id/class/style・イベント属性は通さない */
  const DROP = /^(script|style|template|noscript|iframe|frame|frameset|object|embed|link|meta|base|title|head|form|input|button|textarea|select|svg|math|canvas|audio|video|source|track|portal|applet|dialog)$/;
  const OK = new Set('p br hr div span strong b em i u s del ins mark small sub sup code kbd samp var pre blockquote q cite abbr time ul ol li dl dt dd h3 h4 h5 h6 table thead tbody tfoot tr th td caption colgroup col details summary img ruby rt rp wbr'.split(' '));
  const KEEP = new Set('title colspan rowspan scope lang dir start reversed open alt width height datetime span align'.split(' '));
  const BLOCK = /^(section|article|header|footer|aside|nav|main|figure|figcaption|center|address)$/;
  function scrub(p) {
    for (const n of [...p.childNodes]) {
      if (n.nodeType === 3) continue;
      const t = n.nodeType === 1 ? n.localName : '';
      if (t === 'input' && n.getAttribute('type') === 'checkbox') { n.replaceWith(n.hasAttribute('checked') ? '☑ ' : '☐ '); continue; }
      if (!t || DROP.test(t) || (t === 'img' && !/^data:image\/(png|gif|jpe?g|webp|svg\+xml)[;,]/i.test(n.getAttribute('src') || ''))) { n.remove(); continue; }
      scrub(n);
      const to = /^h[12]$/.test(t) ? 'h3' : t === 'a' ? 'span' : BLOCK.test(t) ? 'div' : OK.has(t) ? '' : '#';
      if (to) {
        const r = to === '#' ? new DocumentFragment() : document.createElement(to);
        if (t === 'a' && n.getAttribute('href')) r.title = n.getAttribute('href');
        r.append(...n.childNodes); n.replaceWith(r); continue;
      }
      for (const a of [...n.attributes]) if (!KEEP.has(a.name) && !(a.name === 'src' && t === 'img')) n.removeAttribute(a.name);
    }
  }
  const clean = window.clean = h => { const t = tpl(h); scrub(t.content); return t.innerHTML.trim(); };

  /* 図の隔離：HTMLはscript不可のsandbox+CSP、SVGはimg化（スクリプト・外部読込が働かない） */
  const CSP = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:; form-action 'none'; base-uri 'none'";
  const URLA = /^(src|href|xlink:href|srcset|action|formaction|poster|background|data|ping|cite|longdesc|manifest|codebase|lowsrc)$/i;
  const css = s => s.replace(/@import[^;]*;?/gi, '').replace(/url\(\s*(?!['"]?\s*(?:data:|#))[^)]*\)/gi, 'none');
  function defang(root) {
    root.querySelectorAll('script,iframe,frame,frameset,object,embed,link,meta,base,portal,applet,noscript').forEach(e => e.remove());
    for (const el of [root, ...root.querySelectorAll('*')]) {
      for (const a of [...(el.attributes || [])]) {
        if (/^on/i.test(a.name) || (URLA.test(a.name) && !/^\s*(#|data:image\/)/i.test(a.value))) el.removeAttribute(a.name);
        else if (a.name === 'style') a.value = css(a.value);
      }
      if (el.localName === 'style') el.textContent = css(el.textContent);
    }
  }
  function frameDoc(src) {
    const d = new DOMParser().parseFromString(src, 'text/html'), m = d.createElement('meta'), s = d.createElement('style');
    defang(d);
    m.httpEquiv = 'Content-Security-Policy'; m.content = CSP;
    s.textContent = 'html,body{margin:0;background:#fff;color:#1f2328}body{padding:12px;font:16px/1.6 -apple-system,system-ui,"Hiragino Sans",sans-serif}';
    d.head.prepend(m, s);
    return '<!doctype html>' + d.documentElement.outerHTML;
  }
  function svgImg(src, alt) {
    const s = new DOMParser().parseFromString(src, 'text/html').querySelector('svg');
    if (!s) return '';
    defang(s);
    const g = a => (/^\s*[\d.]+\s*(px)?\s*$/.test(s.getAttribute(a) || '') ? parseFloat(s.getAttribute(a)) : 0);
    const vb = (s.getAttribute('viewBox') || '').trim().split(/[\s,]+/).map(Number);
    let w = g('width'), h = g('height');
    if (vb.length === 4 && vb[2] > 0 && vb[3] > 0) { const k = vb[3] / vb[2]; if (!w && !h) [w, h] = [vb[2], vb[3]]; else if (!h) h = w * k; else if (!w) w = h / k; }
    else s.setAttribute('viewBox', `0 0 ${w ||= 800} ${h ||= 450}`);
    s.setAttribute('width', w); s.setAttribute('height', h);
    return `<img alt="${esc(alt)}" width="${Math.round(w)}" height="${Math.round(h)}" src="data:image/svg+xml;charset=utf-8,${encodeURIComponent(new XMLSerializer().serializeToString(s))}">`;
  }

  /* 図の組み立て */
  const raw = f => ['svg', 'html', 'code', 'content', 'source'].map(k => f[k]).find(v => typeof v === 'string') || '';
  function table(f) {
    const cols = f.columns || [];
    const rows = (f.rows || []).map(r => (Array.isArray(r) ? [r[0], r.slice(1), 0] : [r.labelHtml, r.cells, r.differs]));
    return `<table class="compare">${cols.length ? `<thead><tr><th scope="col">${clean(f.labelHeader)}</th>${cols.map(c => `<th scope="col">${clean(c)}</th>`).join('')}</tr></thead>` : ''}<tbody>${rows.map(([l, cs, d]) => `<tr${d ? ' class="diff"' : ''}><th scope="row">${clean(l)}</th>${(cs || []).map(c => `<td>${clean(c)}</td>`).join('')}</tr>`).join('')}</tbody></table>`;
  }
  function fig(f, key) {
    if (!f || typeof f !== 'object') return '';
    const cap = clean(f.caption), alt = text(cap) || '図', src = raw(f), t = f.type, pre = `<pre><code>${esc(src)}</code></pre>`;
    let body = '', more = '', attr = '';
    if (t === 'compare') { body = table(f); if (f.noteHtml) more = `<p class="small">${clean(f.noteHtml)}</p>`; }
    else if (t === 'mermaid') {
      body = pre; attr = ` data-pad-mm="${esc(src)}"`;
    } else if (t === 'svg' || (t !== 'html' && /^\s*(<\?xml|<svg)/i.test(src))) body = svgImg(src, alt) || pre;
    else if (t === 'html' || /<[a-z]/i.test(src)) { body = `<iframe sandbox="allow-same-origin" referrerpolicy="no-referrer" tabindex="-1" title="${esc(alt)}" srcdoc="${esc(frameDoc(src))}"></iframe>`; attr = ' data-frame'; }
    else if (/^data:image\/(png|gif|jpe?g|webp);/i.test(f.src || '')) body = `<img alt="${esc(alt)}" src="${esc(f.src)}">`;
    else if (src) body = pre;
    if (!body) return '';
    return `<figure class="figure">${cap ? `<figcaption>${cap}</figcaption>` : ''}<div class="figbody"${attr}>${body}</div><p class="hint" data-wide hidden>横に長い図です。「拡大」で細部を確認できます。</p><button type="button" class="expand" aria-label="${esc('拡大表示：' + alt)}">${ICON}<span>拡大</span></button>${more}</figure>`;
  }

  /* 決めること→前提・なぜ→図→詳細（折りたたみ）。同文は一度だけ */
  window.story = m => {
    if (!m) return '';
    const id = String(m.id ?? ''), seen = new Set([String(m.title ?? '').replace(/\s+/g, ' ').trim()]), out = [], more = [];
    const once = h => { h = clean(h); const k = text(h); if (!k || seen.has(k)) return ''; seen.add(k); return h; };
    let h;
    if ((h = once(m.pointHtml))) out.push(`<div class="point">${h}</div>`);
    if ((h = once(m.premiseHtml))) out.push(`<section class="premise"><h2>前提</h2>${h}</section>`);
    if ((h = once(m.whyHtml))) out.push(`<section class="why"><h2>なぜ決めるのか</h2>${h}</section>`);
    (m.figures || []).forEach((f, i) => out.push(fig(f, id + ':f' + i)));
    const terms = (m.terms || []).filter(t => t && t.term);
    if (terms.length) more.push(det(id + ':terms', `用語（${terms.length}）`, `<dl>${terms.map(t => `<dt>${esc(t.term)}</dt><dd>${clean(t.meansHtml)}</dd>`).join('')}</dl>`));
    if ((h = once(m.bodyHtml))) more.push(det(id + ':body', '詳しい説明', h));
    const a = m.around, s = v => clean(Array.isArray(v) ? v.join('') : v ?? '');
    if (a && (a.before || a.target || a.after)) more.push(det(id + ':around', '周辺の本文', `<blockquote>${a.before ? `<div>${s(a.before)}</div>` : ''}${a.target ? `<div style="background:rgba(235,97,1,.12);border-radius:4px;padding:.2em .4em">${s(a.target)}</div>` : ''}${a.after ? `<div>${s(a.after)}</div>` : ''}</blockquote>`));
    const src = (m.sourcesHtml || []).map(clean).filter(Boolean);
    if (src.length) more.push(det(id + ':src', `根拠（${src.length}）`, `<ul>${src.map(x => `<li>${x}</li>`).join('')}</ul>`));
    return out.join('') + more.join('');
  };

  /* 図枠の調整と #zoom */
  const CSS = `.figure .figbody{overflow-x:auto;overflow-y:hidden}
.figure .figbody>img,.figure .figbody>svg{display:block;max-width:100%;height:auto;margin:0 auto}
.figure .figbody[data-frame]{position:relative;height:20rem;overflow:hidden;padding:0}
.figure iframe{width:100%;height:100%}
.figure iframe,#zoom iframe{display:block;border:0;transform-origin:0 0;pointer-events:none;background:#fff}
.figure [hidden]{display:none!important}
:where(.figure .hint){font-size:.85em;opacity:.75;margin:.4em 0}
:where(.figure pre){overflow-x:auto;white-space:pre}
:where(#zoom[open]){display:flex;flex-direction:column;box-sizing:border-box;width:96vw;height:94vh;max-width:none;max-height:none;padding:0}
:where(#zoom .zoomtools){display:flex;gap:.5rem;align-items:center;flex-wrap:wrap;padding:.5rem}
#zoom .zoomview{flex:1 1 auto;min-height:0;position:relative;overflow:hidden;cursor:grab;touch-action:none;user-select:none;overscroll-behavior:contain}
:where(#zoom .zoomview){background:#fff}
#zoom .zoomview.drag{cursor:grabbing}
#zoom .zoomstage{position:absolute;left:0;top:0;width:max-content;transform-origin:0 0}
#zoom .zoomstage>img,#zoom .zoomstage>svg{display:block;max-width:none}`;
  let ready, ro, Z = { s: 1, x: 0, y: 0 }, zv, zs, zo, opener;
  const hint = (b, on) => { const p = b.parentNode.querySelector('[data-wide]'); if (p) p.hidden = !on; };
  function frame(fr) {
    const d = fr.contentDocument, b = fr.parentNode, W = b && b.clientWidth;
    if (!d || d.URL !== 'about:srcdoc' || !W) return;
    const e = d.documentElement;
    if (!e || d.readyState === 'loading') return;
    const m = w => ((fr.style.cssText = `width:${w}px;height:0`), [e.scrollWidth, e.scrollHeight]);
    let [w, h] = m(W);
    if (w > W) h = m(w)[1]; else w = W;
    const s = W / w;
    fr.dataset.w = w; fr.dataset.h = h;
    fr.style.cssText = `width:${w}px;height:${h}px;transform:scale(${s})`;
    b.style.height = Math.ceil(h * s) + 'px';
    hint(b, s < 0.8);
  }
  function fit(b) {
    const fr = b.querySelector(':scope>iframe');
    if (fr) return frame(fr);
    const g = b.querySelector(':scope>img,:scope>svg'), n = g && +g.getAttribute('width');
    hint(b, n ? g.getBoundingClientRect().width < n * 0.8 : b.scrollWidth > b.clientWidth + 2);
  }
  function paint() {
    const r = zv.getBoundingClientRect(), w = zs.offsetWidth * Z.s, h = zs.offsetHeight * Z.s;
    Z.x = Math.min(r.width - 48, Math.max(48 - w, Z.x)); Z.y = Math.min(r.height - 48, Math.max(48 - h, Z.y));
    zs.style.transform = `translate(${Z.x}px,${Z.y}px) scale(${Z.s})`;
    zo.value = Math.round(Z.s * 100) + '%';
  }
  function act(k, f = 1, p) {
    if (!zv) return;
    const r = zv.getBoundingClientRect(), cw = zs.offsetWidth || 1, ch = zs.offsetHeight || 1;
    if (k === 'fit' || k === 'one') {
      const s = k === 'one' ? 1 : Math.min(r.width / cw, r.height / ch, 2) * 0.96;
      Z = { s, x: Math.max(0, (r.width - cw * s) / 2), y: Math.max(0, (r.height - ch * s) / 2) };
    } else {
      const s = Math.min(8, Math.max(0.1, Z.s * f)), [px, py] = p || [r.width / 2, r.height / 2];
      Z = { s, x: px - ((px - Z.x) * s) / Z.s, y: py - ((py - Z.y) * s) / Z.s };
    }
    paint();
  }
  function init() {
    if (ready) return;
    ready = 1;
    const st = document.createElement('style'); st.textContent = CSS; document.head.append(st);
    document.addEventListener('toggle', e => { const k = e.target.dataset?.k; if (k) e.target.open ? opened.add(k) : opened.delete(k); }, true);
    ro = new ResizeObserver(es => es.forEach(e => { const b = e.target, w = b.clientWidth; if (w && w !== b._w) { b._w = w; fit(b); } }));
    const z = document.getElementById('zoom');
    if (!z) return;
    z.setAttribute('aria-label', '図の拡大表示');
    let drag = null, self = false;
    const at = e => { const r = zv.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
    z.addEventListener('wheel', e => {
      e.preventDefault(); e.stopPropagation();
      if (!zv) return;
      const k = e.deltaMode ? 16 : 1;
      if (Math.abs(e.deltaX) > Math.abs(e.deltaY)) { Z.x -= e.deltaX * k; return paint(); }
      act('z', Math.min(2, Math.max(0.5, Math.exp((-e.deltaY * k) / 400))), zv.contains(e.target) ? at(e) : null);
    }, { passive: false });
    z.addEventListener('pointerdown', e => {
      self = e.target === z;
      if (e.button || !zv?.contains(e.target)) return;
      drag = [e.clientX - Z.x, e.clientY - Z.y]; zv.setPointerCapture(e.pointerId); zv.classList.add('drag');
    });
    z.addEventListener('pointermove', e => { if (drag && zv) { Z.x = e.clientX - drag[0]; Z.y = e.clientY - drag[1]; paint(); } });
    const up = () => { drag = null; zv?.classList.remove('drag'); };
    z.addEventListener('pointerup', up); z.addEventListener('pointercancel', up);
    z.addEventListener('click', e => {
      e.stopPropagation();
      const k = e.target.closest('[data-z]')?.dataset.z;
      if (k === 'close' || (e.target === z && self)) z.close();
      else if (k === 'in' || k === 'out') act('z', k === 'in' ? 1.25 : 0.8);
      else if (k) act(k);
    });
    z.addEventListener('dblclick', e => { if (zv?.contains(e.target)) act('z', 2, at(e)); });
    z.addEventListener('keydown', e => {
      e.stopPropagation();
      if (!zv || e.metaKey || e.ctrlKey) return;
      const k = e.key, f = { '+': 1.25, '=': 1.25, ';': 1.25, '-': 0.8 }[k], d = { ArrowLeft: [60, 0], ArrowRight: [-60, 0], ArrowUp: [0, 60], ArrowDown: [0, -60] }[k];
      if (f) act('z', f); else if (k === '0') act('fit'); else if (k === '1') act('one'); else if (d) { Z.x += d[0]; Z.y += d[1]; paint(); } else return;
      e.preventDefault();
    });
    z.addEventListener('close', () => { z.textContent = ''; zv = zs = zo = null; if (opener?.isConnected) opener.focus({ preventScroll: true }); });
  }
  function zoom(b, x) {
    init();
    const z = document.getElementById('zoom');
    if (!z || z.open) return;
    opener = x;
    z.innerHTML = '<div class="zoomtools" role="toolbar" aria-label="図の操作"><button type="button" data-z="out" aria-label="縮小">−</button><output>100%</output><button type="button" data-z="in" aria-label="拡大">＋</button><button type="button" data-z="fit">全体</button><button type="button" data-z="one">等倍</button><button type="button" data-z="close">閉じる</button></div><div class="zoomview" tabindex="0" aria-label="図。ホイールで拡大・縮小、ドラッグで移動"><div class="zoomstage"></div></div>';
    zv = z.querySelector('.zoomview'); zs = zv.firstChild; zo = z.querySelector('output');
    const fr = b.querySelector(':scope>iframe');
    if (fr) { const c = fr.cloneNode(); c.style.cssText = `width:${fr.dataset.w || 800}px;height:${fr.dataset.h || 600}px`; zs.append(c); }
    else zs.append(...[...b.children].map(n => n.cloneNode(true)));
    z.showModal(); zv.focus({ preventScroll: true });
    requestAnimationFrame(() => act('fit'));
  }
  window.mountStory = () => {
    document.querySelectorAll('#scroll .sheet').forEach(sh => {
      const c = sh.querySelector('.choices'), ds = [...sh.querySelectorAll(':scope>details:is([data-k$=":body"],[data-k$=":around"],[data-k$=":src"])')];
      if (ds.length === 1 && ds[0].matches('[data-k$=":body"]') && !sh.querySelector('.point,.premise,.why,.figure')) {
        if (!ds[0].dataset.auto) { ds[0].dataset.auto = '1'; ds[0].open = true; }
      } else if (c) c.after(...ds.filter(d => c.compareDocumentPosition(d) & Node.DOCUMENT_POSITION_PRECEDING));
    });
    init(); ro.disconnect();
    document.querySelectorAll('.figure').forEach(f => {
      const b = f.querySelector('.figbody'), x = f.querySelector('.expand');
      if (!b) return;
      const fr = b.querySelector(':scope>iframe');
      if (x) x.onclick = e => { e.preventDefault(); e.stopPropagation(); zoom(b, x); };
      if (fr) { fr.onload = () => frame(fr); frame(fr); }
      b._w = 0; ro.observe(b);
    });
  };
})();
