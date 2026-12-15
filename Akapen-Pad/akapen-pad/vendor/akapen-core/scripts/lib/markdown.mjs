export function escapeHtml(value) {
  return String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
}

function inline(text) {
  // Protect code spans before applying any other inline syntax. Their contents
  // are escaped separately when the placeholders are restored.
  const code = [];
  const tokenPrefix = '\uE000AVCODE';
  let source = String(text).replace(/`([^`]+)`/g, (_, value) => {
    const index = code.push(value) - 1;
    return `${tokenPrefix}${index}\uE001`;
  });
  // Keep raw inline HTML escaped; only explicit block lines beginning with < pass through.
  let s = escapeHtml(source);
  s = s
    // 表のセルの改行（<br>）だけは通す。設計書の表はセルの中を <br> で区切って書くため
    .replace(/&lt;br\s*\/?&gt;/gi, '<br>')
    .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
    .replace(/~~(.+?)~~/g, '<del>$1</del>')
    .replace(/(?<!\*)\*([^*]+)\*(?!\*)/g, '<em>$1</em>')
    // Underscores are intraword characters in CommonMark-like emphasis.
    .replace(/(?<![\p{L}\p{N}_])_([^_\n]+)_(?![\p{L}\p{N}_])/gu, '<em>$1</em>')
    .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+)\)/g, '<a href="$2">$1</a>')
    // 相対パスのリンク（設計書どうしの参照）は、画面では名前だけを出す（押しても画面が移らないように a にしない）
    .replace(/\[([^\]]+)\]\(([^\s)]+)\)/g, '<span class="rel-link" title="$2"><u>$1</u></span>');
  code.forEach((value, index) => {
    s = s.replace(`${tokenPrefix}${index}\uE001`, `<code>${escapeHtml(value)}</code>`);
  });
  return s;
}

function splitBlocks(source) {
  const lines = source.replace(/\r\n?/g, '\n').split('\n');
  const blocks = [];
  let i = 0;
  while (i < lines.length) {
    if (!lines[i].trim()) { i++; continue; }
    let chunk = [];
    const first = lines[i];
    if (/^```/.test(first)) {
      chunk.push(lines[i++]); while (i < lines.length) { const l = lines[i++]; chunk.push(l); if (/^```/.test(l)) break; }
    } else if (/^\s*</.test(first)) { chunk.push(lines[i++]); while (i < lines.length && lines[i].trim()) chunk.push(lines[i++]); }
    else if (/^\s*\|/.test(first)) { while (i < lines.length && /^\s*\|/.test(lines[i])) chunk.push(lines[i++]); }
    else if (/^\s*(?:[-*+] |\d+\. )/.test(first)) { while (i < lines.length && /^\s*(?:[-*+] |\d+\. |  )/.test(lines[i])) chunk.push(lines[i++]); }
    else if (/^\s*>/.test(first)) { while (i < lines.length && /^\s*>/.test(lines[i])) chunk.push(lines[i++]); }
    else if (/^#{1,6}\s|^\s*(?:---+|\*\*\*+)\s*$/.test(first)) chunk.push(lines[i++]);
    else { chunk.push(lines[i++]); while (i < lines.length && lines[i].trim() && !/^```|^#{1,6}\s|^\s*>|^\s*\||^\s*(?:[-*+] |\d+\. )|^\s*(?:---+|\*\*\*+)\s*$|^\s*</.test(lines[i])) chunk.push(lines[i++]); }
    blocks.push(chunk.join('\n'));
  }
  return blocks;
}

function renderBlock(block, allowRawHtml = true) {
  const lines = block.split('\n');
  if (/^```/.test(lines[0])) {
    const lang = lines[0].slice(3).trim();
    return `<pre><code${lang ? ` class="language-${escapeHtml(lang)}"` : ''}>${escapeHtml(lines.slice(1).join('\n').replace(/\n```\s*$/, ''))}</code></pre>`;
  }
  if (/^\s*</.test(lines[0])) return allowRawHtml ? block : `<p>${lines.map(inline).join('<br>')}</p>`;
  const head = lines[0];
  const h = head.match(/^(#{1,6})\s+(.*)$/);
  if (h) return `<h${h[1].length}>${inline(h[2])}</h${h[1].length}>`;
  if (/^\s*(?:---+|\*\*\*+)\s*$/.test(head)) return '<hr>';
  if (/^\s*>/.test(head)) return `<blockquote>${lines.map(l => inline(l.replace(/^\s*> ?/, ''))).join('<br>')}</blockquote>`;
  if (/^\s*\|/.test(head)) {
    const rows = lines.map(l => l.trim().replace(/^\||\|$/g, '').split('|').map(c => c.trim()));
    const data = rows.filter(r => !r.every(c => /^:?-{3,}:?$/.test(c)));
    if (!data.length) return '';
    return `<table><thead><tr>${data[0].map(c => `<th>${inline(c)}</th>`).join('')}</tr></thead><tbody>${data.slice(1).map(r => `<tr>${r.map(c => `<td>${inline(c)}</td>`).join('')}</tr>`).join('')}</tbody></table>`;
  }
  if (/^\s*(?:[-*+] |\d+\. )/.test(head)) {
    const ordered = /^\s*\d+\. /.test(head);
    const tag = ordered ? 'ol' : 'ul';
    return `<${tag}>${lines.map(l => { const m = l.match(/^\s*(?:[-*+] |\d+\. )(.*)$/); return m ? `<li>${inline(m[1])}</li>` : `<li>${inline(l.trim())}</li>`; }).join('')}</${tag}>`;
  }
  return `<p>${lines.map(inline).join('<br>')}</p>`;
}

export function markdownBlocks(source) {
  let nextId = 1;
  let tableNumber = 0;
  const blocks = [];
  for (const raw of splitBlocks(source)) {
    if (/^\s*(?:[-*+] |\d+\. )/.test(raw)) {
      const ordered = /^\s*\d+\. /.test(raw);
      const listTag = ordered ? 'ol' : 'ul';
      const rows = raw.split('\n').filter(Boolean);
      for (const row of rows) {
        const item = row.match(/^\s*(?:[-*+] |\d+\. )(.*)$/);
        if (!item) continue;
        const itemSource = row.trim();
        blocks.push({ source: itemSource, html: inline(item[1]), id: `b${nextId++}`, pin: null, blockType: 'li', listTag });
      }
      continue;
    }
    if (/^\s*\|/.test(raw)) {
      const rows = raw.split('\n').map(row => row.trim().replace(/^\||\|$/g, '').split('|').map(cell => cell.trim()));
      const dataRows = rows.filter(row => !row.every(cell => /^:?-{3,}:?$/.test(cell)));
      const header = dataRows.shift() || [];
      const tableId = `table-${++tableNumber}`;
      for (const row of dataRows) {
        blocks.push({ source: `| ${row.join(' | ')} |`, html: `<tr>${row.map(cell => `<td>${inline(cell)}</td>`).join('')}</tr>`, id: `b${nextId++}`, pin: null, blockType: 'tr', tableId, tableHeader: header });
      }
      continue;
    }
    const pin = raw.match(/data-pin=["']([^"']+)["']/)?.[1] ?? null;
    blocks.push({ source: raw, html: renderBlock(raw), id: `b${nextId++}`, pin, blockType: 'block' });
  }
  return blocks;
}

export function markdownToHtml(source) {
  const blocks = markdownBlocks(source);
  const html = [];
  for (let i = 0; i < blocks.length;) {
    const block = blocks[i];
    if (block.blockType === 'li') {
      const group = [];
      while (i < blocks.length && blocks[i].blockType === 'li' && blocks[i].listTag === block.listTag) group.push(blocks[i++]);
      html.push(`<${block.listTag}>${group.map(item => `<li class="doc-block" data-block-id="${item.id}">${item.html}</li>`).join('')}</${block.listTag}>`);
    } else if (block.blockType === 'tr') {
      const group = [];
      while (i < blocks.length && blocks[i].blockType === 'tr' && blocks[i].tableId === block.tableId) group.push(blocks[i++]);
      const headers = block.tableHeader.map(cell => `<th>${inline(cell)}</th>`).join('');
      html.push(`<table><thead><tr>${headers}</tr></thead><tbody>${group.map(row => `<tr class="doc-block" data-block-id="${row.id}">${row.html.slice(4, -5)}</tr>`).join('')}</tbody></table>`);
    } else {
      html.push(`<div class="doc-block" data-block-id="${block.id}"${block.pin ? ` data-pin="${escapeHtml(block.pin)}"` : ''}>${block.html}</div>`);
      i++;
    }
  }
  return html.join('\n');
}

export function markdownContentToHtml(source) {
  return splitBlocks(source).map(block => renderBlock(block, false)).join('\n');
}
