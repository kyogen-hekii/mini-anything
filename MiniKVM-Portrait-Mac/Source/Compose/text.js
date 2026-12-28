/* Explicit text transfer: 10 begin, 11 symbol, 12 finish. Block comments only, so it survives one-line bookmarklets. */
const mkTextPackets = text => {
  if (typeof text !== 'string' || !text) throw new Error('文字を入力してください');
  const symbols = Array.from(text, c => c.codePointAt(0));
  if (symbols.length > 96) throw new Error(`96文字以内にしてください（現在${symbols.length}文字）`);
  let check = 0;
  for (const c of symbols) {
    if (c < 32 || (c >= 127 && c <= 159) || c === 0x2028 || c === 0x2029) throw new Error('改行・タブ・制御文字は送信できません');
    if (c >= 0xD800 && c <= 0xDFFF) throw new Error('壊れた文字が含まれています');
    check = (check * 31 + c) & 65535;
  }
  const packet = (op, value) => [op, value >> 12, value & 4095];
  const header = symbols.length << 16 | check;
  return [packet(10, header), ...symbols.map(c => packet(11, c)), packet(12, header)];
};

/* host must be a positioned element. Returns cancel(): stops a transfer, keeps the draft, no-op while idle. */
const mkTextUI = ({ doc, host, enabled, issue, abort }) => {
  const packetLimit = 2400, totalLimit = 68000; /* just inside the receiver's 2.5 s idle and 70 s total */
  const add = (parent, tag, css, text) => {
    const e = doc.createElement(tag);
    e.style.cssText = css;
    if (text) e.textContent = text;
    parent.appendChild(e);
    return e;
  };
  const face = 'font:600 16px -apple-system,sans-serif;color:#fff;border:0;border-radius:10px;min-height:44px;padding:0 14px;touch-action:manipulation;';
  const root = add(host, 'div', 'position:absolute;right:68px;bottom:12px;z-index:2147483000;display:flex;flex-direction:column;align-items:flex-end;gap:8px;max-width:calc(100% - 80px)');
  const panel = add(root, 'div', 'display:none;box-sizing:border-box;width:460px;max-width:100%;padding:10px;border-radius:14px;background:#1c1c1eee');
  const input = add(panel, 'input', 'box-sizing:border-box;width:100%;height:44px;padding:0 10px;border:0;border-radius:10px;background:#fff;color:#000;font:18px -apple-system,sans-serif;-webkit-user-select:text;user-select:text');
  const status = add(panel, 'div', 'min-height:20px;margin:6px 2px;color:#fff;font:14px -apple-system,sans-serif');
  const row = add(panel, 'div', 'display:flex;gap:8px;justify-content:flex-end');
  const clearButton = add(row, 'button', face + 'background:#636366', '消去');
  const stopButton = add(row, 'button', face + 'background:#c0392b', '中止');
  const sendButton = add(row, 'button', face + 'background:#0a66d8', '送信');
  const toggle = add(root, 'button', face + 'background:#3a3a3ce6', '入力');
  for (const b of [clearButton, stopButton, sendButton, toggle]) b.type = 'button';
  input.type = 'text';
  for (const [k, v] of [['autocomplete', 'off'], ['autocapitalize', 'off'], ['autocorrect', 'off'], ['spellcheck', 'false'], ['aria-label', '送信する文章']]) input.setAttribute(k, v);
  status.setAttribute('aria-live', 'polite');

  /* Draft typing and taps must not reach the viewer's own bubbling handlers. */
  for (const type of ['keydown', 'keypress', 'keyup', 'beforeinput', 'input', 'compositionstart', 'compositionupdate', 'compositionend', 'copy', 'cut', 'paste', 'click', 'dblclick', 'contextmenu', 'wheel', 'pointerdown', 'pointermove', 'pointerup', 'pointercancel', 'mousedown', 'mousemove', 'mouseup', 'touchstart', 'touchmove', 'touchend', 'touchcancel']) root.addEventListener(type, e => e.stopPropagation());

  let run = null, composing = false;
  const say = text => { status.textContent = text; };
  const finish = text => { run = null; refresh(); say(text); };
  const refresh = () => {
    input.readOnly = clearButton.disabled = sendButton.disabled = toggle.disabled = !!run;
    stopButton.disabled = !run;
    for (const b of [clearButton, stopButton, sendButton, toggle]) b.style.opacity = b.disabled ? '.4' : '1';
  };
  const drop = () => { try { Promise.resolve(abort()).catch(() => {}); } catch (e) { /* already stopped */ } };
  const cancel = () => {
    if (!run) return;
    finish('中止しました（下書きは残っています）');
    drop();
  };
  /* true sent, false refused, null no answer in time */
  const deliver = packet => new Promise((resolve, reject) => {
    const timer = setTimeout(() => resolve(null), packetLimit);
    const settle = f => v => { clearTimeout(timer); f(v); };
    try { Promise.resolve(issue(...packet)).then(settle(v => resolve(v === true)), settle(reject)); } catch (e) { settle(reject)(e); }
  });

  const send = async () => {
    if (run) return;
    const unsettled = composing;
    input.blur(); /* ends dictation and frees the focus for the transfer */
    if (unsettled) return say('変換を確定しました。もう一度「送信」を押してください');
    let packets;
    try { packets = mkTextPackets(input.value); } catch (e) { return say(e.message); }
    const me = run = {}, start = performance.now();
    refresh();
    try {
      for (let i = 0; i < packets.length; i++) {
        if (!enabled()) return finish(i ? '接続が変わったため中止しました' : '操作をオンにしてから送信してください');
        if (performance.now() - start > totalLimit) return finish('時間切れです。短く分けて送信してください');
        say(`送信中 ${i + 1}/${packets.length}`);
        const sent = await deliver(packets[i]);
        if (run !== me) return;
        if (sent === null) { finish('応答がないため中止しました'); return drop(); }
        if (!sent) return finish('送信できませんでした。もう一度お試しください');
      }
      finish('送信しました。Macの画面で確認してください');
    } catch (e) {
      if (run === me) finish('送信できませんでした。もう一度お試しください');
    }
  };

  input.addEventListener('compositionstart', () => { composing = true; });
  for (const type of ['compositionend', 'blur']) input.addEventListener(type, () => { composing = false; });
  input.addEventListener('input', () => say(`${Array.from(input.value).length}/96文字`));
  toggle.addEventListener('click', () => {
    const open = panel.style.display === 'none';
    panel.style.display = open ? 'block' : 'none';
    if (open) input.focus(); else input.blur();
  });
  clearButton.addEventListener('click', () => { if (!run) { input.value = ''; say(''); input.focus(); } });
  stopButton.addEventListener('click', cancel);
  sendButton.addEventListener('click', send);
  refresh();
  return cancel;
};
