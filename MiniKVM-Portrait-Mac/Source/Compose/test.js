// Offline: packets, then the UI on a tiny fake DOM with a manual clock. Writes vectors for test.m.
'use strict';
const assert = require('node:assert/strict'), fs = require('node:fs'), path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, 'text.js'), 'utf8');

let now = 0, timers = new Map(), nextTimer = 1;
const env = {
  setTimeout: (f, ms) => { timers.set(nextTimer, { f, at: now + ms }); return nextTimer++; },
  clearTimeout: id => timers.delete(id),
  performance: { now: () => now }
};
const load = code => new Function(...Object.keys(env), code + '\nreturn { mkTextPackets, mkTextUI };')(...Object.values(env));
const { mkTextPackets, mkTextUI } = load(source);
const settle = () => new Promise(r => setImmediate(r));
const advance = async ms => {
  now += ms;
  for (const [id, t] of [...timers]) if (t.at <= now) { timers.delete(id); t.f(); }
  await settle();
};

class Node {
  constructor(tag) { this.tag = tag; this.style = {}; this.children = []; this.on = {}; this.attrs = {}; this.value = ''; this.textContent = ''; }
  appendChild(c) { c.parent = this; this.children.push(c); return c; }
  setAttribute(k, v) { this.attrs[k] = v; }
  addEventListener(t, f) { (this.on[t] ||= []).push(f); }
  fire(type) {
    if (type === 'click' && this.disabled) return;
    let stopped = false;
    const e = { type, stopPropagation() { stopped = true; } };
    for (let n = this; n && !stopped; n = n.parent) for (const f of n.on[type] || []) f(e);
  }
  focus() { this.focused = true; }
  blur() { this.focused = false; for (const f of this.on.blur || []) f({ type: 'blur' }); }
  all() { return [this, ...this.children.flatMap(c => c.all())]; }
}
const setup = (over = {}) => {
  const host = new Node('div'), sent = [], leaked = [], state = { on: true, aborts: 0 };
  for (const t of ['keydown', 'click', 'pointerdown', 'touchstart', 'input']) host.addEventListener(t, () => leaked.push(t));
  const cancel = mkTextUI({
    doc: { createElement: t => new Node(t) }, host, enabled: () => state.on,
    issue: async (...p) => { sent.push(p); return true; }, abort: () => { state.aborts++; }, ...over(state, sent)
  });
  const all = host.all(), button = t => all.find(n => n.tag === 'button' && n.textContent === t);
  const input = all.find(n => n.tag === 'input'), status = all.find(n => n.attrs['aria-live']);
  // cssText is a plain string here, so give the panel its parsed initial value.
  const panel = input.parent; panel.style.display = 'none';
  return { host, sent, leaked, state, cancel, button, input, status, panel, root: host.children[0] };
};
const plain = () => ({});
let count = 0;
const test = async (name, f) => { now = 0; timers.clear(); try { await f(); count++; } catch (e) { console.error('FAIL', name); throw e; } };

(async () => {
  const texts = ['あ', '今日は、音声入力のテストです。', 'ああああ', 'が が', 'が', '𠮷野家で🍣👨‍👩‍👧‍👦と🇯🇵', '葛\u{E0100}城市', 'Codex で npm test を実行', '﻿先頭', ' 前後の空白 ', '\u{10FFFF}퟿', '漢'.repeat(96), '🍣'.repeat(96)];
  await test('packets', () => {
    for (const t of texts) {
      const p = mkTextPackets(t), cps = Array.from(t, c => c.codePointAt(0));
      const check = cps.reduce((h, c) => (h * 31 + c) & 65535, 0), value = ([, x, y]) => x * 4096 + y;
      assert.deepEqual(p.map(q => q[0]), [10, ...cps.map(() => 11), 12]);
      assert.deepEqual(p.slice(1, -1).map(value), cps);
      assert.equal(value(p[0]), cps.length * 65536 + check);
      assert.equal(value(p.at(-1)), value(p[0]));
      assert(p.every(q => q.length === 3 && q.slice(1).every(v => Number.isInteger(v) && v >= 0 && v <= 4095)));
    }
    assert.deepEqual(mkTextPackets('あ'), [[10, 19, 66], [11, 3, 66], [12, 19, 66]]);
  });
  await test('rejects', () => {
    for (const bad of [undefined, null, 5, {}, '', 'あ\n', '\r', '\t', '\0', '\x1b', '\x7f', '\x85', '\x9f', ' ', ' ', '\ud800', 'あ\udc00い', '\udc00\ud800', '漢'.repeat(97), '🍣'.repeat(97)])
      assert.throws(() => mkTextPackets(bad), e => e instanceof Error && /[ぁ-ん]/.test(e.message));
  });
  await test('source stays plain', () => {
    assert(!/fetch|XMLHttp|WebSocket|Storage|console|cookie|innerHTML|Enter/.test(source));
    assert.deepEqual(load(source.replace(/\n/g, ' ')).mkTextPackets('あ'), mkTextPackets('あ'));
  });
  await test('sends once, keeps draft', async () => {
    const u = setup(() => plain());
    assert.match(u.root.style.cssText, /right:68px/);
    u.button('入力').fire('click');
    assert.equal(u.panel.style.display, 'block'); assert(u.input.focused);
    u.input.value = '音声🍣'; u.input.fire('input'); u.input.fire('keydown'); u.input.fire('touchstart');
    assert.equal(u.status.textContent, '3/96文字');
    await settle(); assert.equal(u.sent.length, 0);
    u.button('送信').fire('click'); u.button('送信').fire('click');
    assert(!u.input.focused); assert(u.input.readOnly);
    await settle();
    assert.deepEqual(u.sent, mkTextPackets('音声🍣'));
    assert.equal(u.input.value, '音声🍣'); assert.match(u.status.textContent, /^送信しました/);
    assert.equal(timers.size, 0); assert.equal(u.state.aborts, 0); assert.deepEqual(u.leaked, []);
    u.cancel(); assert.equal(u.state.aborts, 0);
    u.button('消去').fire('click'); assert.equal(u.input.value, '');
    u.button('送信').fire('click'); await settle();
    assert.equal(u.status.textContent, '文字を入力してください'); assert.equal(u.sent.length, 5);
  });
  await test('off, composing', async () => {
    const u = setup(() => plain());
    u.input.value = 'あ'; u.state.on = false; u.button('送信').fire('click'); await settle();
    assert.equal(u.sent.length, 0); assert.match(u.status.textContent, /オン/);
    u.state.on = true; u.input.fire('compositionstart'); u.button('送信').fire('click'); await settle();
    assert.equal(u.sent.length, 0); assert.match(u.status.textContent, /もう一度/);
    u.button('送信').fire('click'); await settle(); assert.equal(u.sent.length, 3);
  });
  for (const how of ['cancel()', '中止']) await test('cancel ' + how, async () => {
    let release; const u = setup((s, sent) => ({ issue: (...p) => { sent.push(p); return sent.length < 3 ? Promise.resolve(true) : new Promise(r => { release = r; }); } }));
    u.input.value = 'あいう'; u.button('送信').fire('click'); await settle();
    assert.equal(u.status.textContent, '送信中 3/5');
    if (how === '中止') u.button(how).fire('click'); else u.cancel();
    u.cancel(); release(true); await settle();
    assert.equal(u.sent.length, 3); assert.equal(u.state.aborts, 1);
    assert.equal(u.input.value, 'あいう'); assert.match(u.status.textContent, /^中止/); assert(!u.input.readOnly);
  });
  await test('link lost midway', async () => {
    const u = setup((s, sent) => ({ issue: async (...p) => { sent.push(p); if (sent.length === 2) s.on = false; return true; } }));
    u.input.value = 'あいう'; u.button('送信').fire('click'); await settle();
    assert.equal(u.sent.length, 2); assert.match(u.status.textContent, /接続/); assert.equal(u.input.value, 'あいう');
  });
  for (const issue of [async () => false, async () => { throw new Error('x'); }, () => { throw new Error('x'); }, () => undefined])
    await test('failed packet', async () => {
      let calls = 0; const u = setup(() => ({ issue: () => { calls++; return issue(); } }));
      u.input.value = 'あ'; u.button('送信').fire('click'); await settle();
      assert.equal(calls, 1); assert.match(u.status.textContent, /できませんでした/); assert(!u.button('送信').disabled); assert.equal(timers.size, 0);
    });
  await test('silent packet', async () => {
    const u = setup((s, sent) => ({ issue: (...p) => { sent.push(p); return new Promise(() => {}); }, abort: () => { s.aborts++; throw new Error('x'); } }));
    u.input.value = 'あ'; u.button('送信').fire('click'); await settle();
    await advance(2399); assert.equal(u.state.aborts, 0);
    await advance(1); assert.equal(u.state.aborts, 1); assert.equal(u.sent.length, 1); assert.match(u.status.textContent, /応答/);
  });
  await test('overall limit', async () => {
    const u = setup((s, sent) => ({ issue: async (...p) => { sent.push(p); now += 1000; return true; } }));
    u.input.value = '漢'.repeat(96); u.button('送信').fire('click'); await settle();
    assert.equal(u.sent.length, 69); assert.match(u.status.textContent, /時間切れ/);
  });
  fs.writeFileSync(path.join(__dirname, 'build/vectors.json'), JSON.stringify(texts.map(text => ({ units: text.split('').map(c => c.charCodeAt(0)), packets: mkTextPackets(text) }))));
  console.log(`text.js: ${count} tests passed, ${texts.length} vectors`);
})().catch(e => { console.error(e); process.exit(1); });
