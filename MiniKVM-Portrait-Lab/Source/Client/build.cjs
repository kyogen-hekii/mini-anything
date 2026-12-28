'use strict';
// node build.cjs -> bookmark.txt, Install.html, Demo.html
const fs=require('fs'),path=require('path');
const read=n=>fs.readFileSync(path.join(__dirname,'src',n),'utf8').split('\n').map(l=>l.trim()).filter(l=>l&&!l.startsWith('//')).join('\n');
const wrap=body=>`(()=>{'use strict';\n${body}\n})()`;
const core=read('core.js'),live=wrap(core+'\n'+read('live.js')),demo=wrap(core+'\n'+read('demo.js'));
for(const code of[live,demo]){new Function(code);if(/<\/script/i.test(code))throw Error('</script in code')}
const url='javascript:void '.replace(' ','%20')+encodeURIComponent(live);
const page=(title,style,body,script)=>`<!doctype html>
<html lang="ja"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>${title}</title>
<style>:root{color-scheme:light dark}body{font:17px/1.7 -apple-system,"Hiragino Sans",sans-serif;max-width:760px;margin:0 auto;padding:24px}button,.bm{display:inline-block;font:inherit;padding:10px 20px;border:0;border-radius:10px;background:#1f6feb;color:#fff;text-decoration:none}${style}</style>
</head><body>${body}
<script>${script}</script></body></html>
`;
const install=page('縦画面ビューアの登録','textarea{width:100%;height:110px;box-sizing:border-box;font:12px monospace}',`
<h1>縦画面ビューアの登録</h1>
<p>Cometの映像から縦画面デモを読み取り専用で表示するSafari用ブックマークです。Macへの入力は送信しません。</p>
<h2>iPadで登録</h2>
<ol><li><button id="copy">コードをコピー</button> <span id="done" role="status"></span></li>
<li>Safariでこのページなどをブックマークに追加します。</li>
<li>ブックマークの「編集」で名前を「縦画面ビューア」にし、アドレスをすべて消して、コピーしたコードを貼り付けます。</li></ol>
<h2>MacのSafariで登録</h2>
<p><a class="bm" href="${url}">縦画面ビューア</a> をお気に入りバーへドラッグします。iCloudでSafariを同期していればiPadにも表示されます。</p>
<h2>使い方</h2>
<ol><li>Macの試作アプリで「QHD全画面」を表示します（2560×1440・等倍の画面が必要です）。「転送形式」の窓（伝送プレビュー）はMac上での確認用で、iPadでは縦画面に復元できません。</li><li>iPadのSafariでCometを開き、映像が出たらブックマークを押します。</li>
<li>左側のカラーバーを確認できた間だけ表示します。右上の×で終了します。</li></ol>
<p>MiniKVMの使用中は起動しません。先にMiniKVMを終了するか、ページを再読み込みしてください。</p>
<h2>コード</h2><textarea id="code" readonly>${url}</textarea>`,
`const c=document.getElementById('code'),d=document.getElementById('done');
document.getElementById('copy').addEventListener('click',async()=>{let ok=false;
try{await navigator.clipboard.writeText(c.value);ok=true}catch(_){c.focus();c.setSelectionRange(0,c.value.length);try{ok=document.execCommand('copy')}catch(_){}}
d.textContent=ok?'コピーしました':'下のコードを長押しして、すべて選択してコピーしてください'})`);
const demoPage=page('縦画面ビューア オフラインデモ','#raw{border:1px solid #888}',`
<h1>縦画面ビューア オフラインデモ</h1>
<p>通信もMacへの接続も行いません。画面内で作った2560×1440の模擬信号を、ビューアと同じ処理で縦画面に戻します。</p>
<p>実際にCometの映像で使うときは、Mac側で「QHD全画面」の表示が必要です。「転送形式」の窓（伝送プレビュー）では復元できません。</p>
<p><button id="open">縦画面で開く</button></p>
<h2>模擬信号（回転後の横画面）</h2><div id="raw"></div>`,demo);
const out={'bookmark.txt':url+'\n','Install.html':install,'Demo.html':demoPage};
for(const[n,v]of Object.entries(out)){fs.writeFileSync(path.join(__dirname,n),v);console.log(n,Buffer.byteLength(v),'bytes')}
