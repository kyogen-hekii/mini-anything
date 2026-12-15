import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
const unescape = value => value.replaceAll('↵', '\n');

export function parseReply(text, roundData) {
  const lines = text.replace(/\r\n?/g, '\n').split('\n');
  const header = lines[0]?.match(/^【回答】(.+) r(\d+)$/);
  if (!header) throw new Error('1行目の形式が正しくありません（【回答】topic rNN）');
  const [, topic, roundText] = header;
  if (topic !== roundData.topic) throw new Error(`topic が一致しません: 回答=${topic}, round=${roundData.topic}`);
  const round = Number(roundText);
  if (round !== Number(roundData.round)) throw new Error(`round が一致しません: 回答=${round}, round=${roundData.round}`);
  const marks = {};
  for (const mark of roundData.marks) {
    if (mark.state === 'resolved') marks[mark.id] = { status: 'resolved' };
    else if (mark.state === 'later') marks[mark.id] = { status: 'later' };
    else if (mark.proposed === undefined) marks[mark.id] = { status: 'unanswered' };
    else marks[mark.id] = { status: 'accepted', value: mark.proposed };
  }
  const blue = [], unknownLines = [], unseen = [];
  let global = '', inGlobal = false;
  const knownIds = new Set(roundData.marks.map(mark => mark.id));
  for (let i = 1; i < lines.length; i++) {
    const line = lines[i];
    if (line === '---') { inGlobal = false; continue; }
    if (inGlobal) { global += `${global ? '\n' : ''}${line}`; continue; }
    if (!line.trim() || /^上の回答を反映してください。/.test(line)) continue;
    if (line.startsWith('全体:')) { global = unescape(line.slice('全体:'.length).replace(/^ /, '')); inGlobal = true; continue; }
    const red = line.match(/^赤 ([A-Za-z0-9._-]+) (.*)$/);
    if (red) {
      const [, id, rest] = red;
      if (!knownIds.has(id)) { unknownLines.push(line); continue; }
      if (rest.startsWith('保留')) {
        const reply = rest.match(/^保留(?:\s*\/\s*(.*))?$/)?.[1];
        marks[id] = { status: 'deferred', ...(reply ? { reply: unescape(reply) } : {}) };
      } else if (rest.startsWith('その他 / ')) marks[id] = { status: 'other', text: unescape(rest.slice('その他 / '.length)) };
      else if (rest.startsWith('返信 / ')) {
        const isLater = roundData.marks.find(mark => mark.id === id)?.state === 'later';
        marks[id] = { status: isLater ? 'later' : 'accepted', ...(marks[id]?.value !== undefined ? { value: marks[id].value } : {}), reply: unescape(rest.slice('返信 / '.length)) };
      }
      else {
        const changed = rest.match(/^=\s*(.*?)(?:\s+\/\s+(.*))?$/);
        if (!changed) { unknownLines.push(line); continue; }
        const valueText = changed[1];
        const value = roundData.marks.find(mark => mark.id === id)?.type === 'multi' ? (valueText ? valueText.split(',').map(x => x.trim()) : []) : unescape(valueText);
        marks[id] = { status: 'changed', value, ...(changed[2] ? { reply: unescape(changed[2]) } : {}) };
      }
      continue;
    }
    const unseenLine = line.match(/^未確認 (.+)$/);
    if (unseenLine) {
      for (const id of unseenLine[1].split(',').map(x => x.trim()).filter(Boolean)) (knownIds.has(id) ? unseen : unknownLines).push(knownIds.has(id) ? id : `未確認 ${id}`);
      continue;
    }
    // 種類（[指摘] など）は付かなくなった。古い回答テキストの種類付きの行も読む
    const blueLine = line.match(/^青 (?:\[([^\]]+)\] )?@([^「 ]+)「([^」]*)」(?:\s+(.*))?$/);
    if (blueLine) { blue.push({ at: blueLine[2] === '全体' ? '' : blueLine[2], quote: unescape(blueLine[3]), text: unescape(blueLine[4] || ''), ...(blueLine[1] ? { kind: blueLine[1] } : {}) }); continue; }
    unknownLines.push(line);
  }
  const summary = { accepted: 0, changed: 0, deferred: 0, other: 0, later: 0, blue: blue.length };
  for (const answer of Object.values(marks)) summary[answer.status] = (summary[answer.status] || 0) + 1;
  summary.unseen = unseen.length;
  return { schema: 'answer-view/3', topic, round, marks, unseen, blue, global, summary, unknownLines };
}

function main() {
  const args = process.argv.slice(2);
  const replyPath = args[0];
  if (!replyPath) throw new Error('使い方: node scripts/parse-reply.mjs <reply.md> [--round round.json]');
  let roundPath;
  const index = args.indexOf('--round');
  if (index >= 0) roundPath = args[index + 1];
  if (!roundPath) roundPath = path.join(path.dirname(replyPath), path.basename(replyPath).replace(/\.reply\.md$/i, '.json'));
  const parsed = parseReply(fs.readFileSync(replyPath, 'utf8'), JSON.parse(fs.readFileSync(roundPath, 'utf8')));
  const output = replyPath.replace(/\.md$/i, '.json');
  fs.writeFileSync(output, JSON.stringify(parsed, null, 2) + '\n', 'utf8');
  console.log(path.resolve(output));
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try { main(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
