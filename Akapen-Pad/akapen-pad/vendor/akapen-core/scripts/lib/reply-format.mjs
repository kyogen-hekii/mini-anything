export function createReplyTools() {
  const isDeferred = answer => Boolean(answer?.deferred);
  const sameValue = (left, right) => Array.isArray(left) && Array.isArray(right)
    ? left.length === right.length && left.every(value => right.includes(value))
    : JSON.stringify(left) === JSON.stringify(right);
  const isChanged = (mark, answer = {}) => !isDeferred(answer) && (Boolean(answer.other?.trim()) || (answer.value !== undefined && !sameValue(answer.value, mark.proposed)));
  const quoteFromText = text => String(text ?? '').trim().slice(0, 20);
  const removeBlueNote = (notes, id) => notes.filter(note => note.id !== id);
  const chooseOption = (mark, answer = {}, value) => {
    const next = { ...answer };
    if (mark.type === 'multi') {
      const values = Array.isArray(next.value) ? next.value.slice() : (Array.isArray(mark.proposed) ? mark.proposed.slice() : []);
      const index = values.indexOf(value);
      if (index >= 0) values.splice(index, 1); else values.push(value);
      next.value = values;
    } else next.value = value;
    delete next.deferred;
    delete next.other;
    return next;
  };
  const setDeferred = (answer = {}, deferred) => ({ ...answer, deferred: Boolean(deferred) });
  const replyFormat = data => {
    const lines = [`【回答】${data.topic} r${String(data.round).padStart(2, '0')}`];
    const enc = value => String(value ?? '').replace(/\r?\n/g, '↵');
    for (const mark of data.marks) {
      const answer = mark.answer ?? {};
      if (mark.state === 'resolved') continue; // 前のラウンドで決まった赤。答える対象ではない
      if (mark.state === 'later') { if (answer.reply) lines.push(`赤 ${mark.id} 返信 / ${enc(answer.reply)}`); continue; }
      if (isDeferred(answer)) {
        // 保留でも、書きかけの自由記述と返信は捨てずに載せる
        const note = [mark.type === 'text' && typeof answer.value === 'string' ? answer.value.trim() : '', (answer.reply || '').trim()].filter(Boolean).join(' / ');
        lines.push(`赤 ${mark.id} 保留${note ? ` / ${enc(note)}` : ''}`);
      }
      else if (answer.other?.trim()) lines.push(`赤 ${mark.id} その他 / ${enc(answer.other)}`);
      else if (isChanged(mark, answer)) lines.push(`赤 ${mark.id} = ${Array.isArray(answer.value) ? answer.value.join(',') : enc(answer.value)}${answer.reply ? ` / ${enc(answer.reply)}` : ''}`);
      else if (answer.reply) lines.push(`赤 ${mark.id} 返信 / ${enc(answer.reply)}`);
    }
    // 一度も開かなかった赤（案どおりで確定するが、見落としとして Claude が報告する）
    if (data.unseen && data.unseen.length) lines.push(`未確認 ${data.unseen.join(',')}`);
    // 青に種類は付けない（指摘か質問かは Claude が文面から判断する。r02 で確定）
    for (const item of data.blue || []) lines.push(`青 @${item.at || '全体'}「${enc(item.quote || '')}」 ${enc(item.text || '')}`.trimEnd());
    if (data.global) lines.push(`全体: ${data.global}`);
    lines.push('---', '上の回答を反映してください。書いていない赤は案どおりで確定です。');
    return lines.join('\n');
  };
  // 「直す」を選んだのに、何を直すかを書いていない赤
  const fixWithoutReply = marks => marks
    .filter(m => (!m.state || m.state === 'open') && m.type === 'confirm' && (m.answer || {}).value === 'fix' && !isDeferred(m.answer) && !String((m.answer || {}).reply || '').trim())
    .map(m => m.id);
  // 同じ節で、同じ形（type と選択肢）の赤が3件以上続くまとまり。本文の余白では「②+n」と1つにまとめて出す。
  // items は本文の順に並んだ赤（{ id, section, m }）。返り値は id → { first, size }。
  const sameShapeGroups = (items, min = 3) => {
    const shape = m => `${m.type}|${(m.options || []).map(o => o.value).join(',')}`;
    const groups = new Map();
    for (let i = 0; i < items.length;) {
      let j = i + 1;
      while (j < items.length && items[j].section === items[i].section && shape(items[j].m) === shape(items[i].m)) j++;
      if (j - i >= min) for (let k = i; k < j; k++) groups.set(items[k].id, { first: items[i].id, size: j - i });
      i = j;
    }
    return groups;
  };
  return { isDeferred, isChanged, quoteFromText, removeBlueNote, chooseOption, setDeferred, replyFormat, fixWithoutReply, sameShapeGroups };
}

const replyTools = createReplyTools();
export const { isDeferred, isChanged, quoteFromText, removeBlueNote, chooseOption, setDeferred, replyFormat, fixWithoutReply, sameShapeGroups } = replyTools;
