'use strict';
// node Viewer/browser.cjs : headless-only, offline check of the built Demo.html and bookmark.txt with trusted browser input.
// Writes browser-result.txt and Preview.png (the test page only). No profile, no network, mock data only.
const fs=require('fs'),path=require('path'),A=require('node:assert/strict');
const {chromium}=require(`${process.env.HOME}/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright-core`);
const executablePath=`${process.env.HOME}/Library/Caches/ms-playwright/chromium_headless_shell-1208/chrome-headless-shell-mac-arm64/chrome-headless-shell`;
const file=n=>fs.readFileSync(path.join(__dirname,n),'utf8');
const VIEW={width:744,height:1047},DPR=2,ORIGIN='https://comet-alt.example.invalid/';
const lines=[],requests=[],errors=[];let failed=0;
const log=s=>{lines.push(s);console.log(s)};
const check=async(name,fn)=>{try{const d=await fn();log('PASS '+name+(d?' : '+d:''))}catch(e){failed++;log('FAIL '+name+' : '+String(e&&e.message||e).split('\n').slice(0,6).join(' | '))}};

(async()=>{
const browser=await chromium.launch({headless:true,executablePath,args:['--host-resolver-rules=MAP * ~NOTFOUND','--disable-background-networking','--force-color-profile=srgb']});
try{
log('browser chromium headless shell '+browser.version()+' / viewport 744x1047 dpr=2 touch');
// Every request is answered here or aborted, so nothing reaches the network.
const newPage=async pages=>{
const ctx=await browser.newContext({viewport:VIEW,deviceScaleFactor:DPR,hasTouch:true,isMobile:true,offline:true,serviceWorkers:'block'});
await ctx.route('**/*',r=>{const u=r.request().url(),body=pages[u];if(body!==undefined)return r.fulfill({contentType:'text/html; charset=utf-8',body});requests.push(u);return r.abort()});
const page=await ctx.newPage();
page.on('pageerror',e=>errors.push('pageerror '+e.message));page.on('console',m=>{if(m.type()==='error')errors.push('console '+m.text())});
const cdp=await ctx.newCDPSession(page);
const touch=(type,p)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:p?[{x:p.x,y:p.y,id:1}]:[]});
return{ctx,page,touch}};
const frames=page=>page.evaluate(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))));
// Finger position in CSS pixels for a portrait pixel, computed here and not by the product.
const spot=async(page,u,v)=>{const b=await page.evaluate(()=>{const r=(window.__vpadPortrait||window.__vpadDemo.view()).canvas.getBoundingClientRect();return{x:r.left,y:r.top,w:r.width,h:r.height}});return{x:b.x+(u+.5)/1440*b.w,y:b.y+(v+.5)/1976*b.h}};
const swipe=async(t,a,b,n=10)=>{await t.touch('touchStart',a);for(let i=1;i<=n;i++)await t.touch('touchMove',{x:a.x+(b.x-a.x)*i/n,y:a.y+(b.y-a.y)*i/n});await t.touch('touchEnd')};

// ---- Demo.html ----
const url='https://offline.test/Demo.html',d=await newPage({[url]:file('Demo.html')}),p=d.page;
await p.goto(url);
const st=()=>p.evaluate(()=>{const D=__vpadDemo,s=D.state,v=D.view();return{count:s.count,scroll:s.scroll,tap:s.tap,view:v&&v.state()}});
const diff=()=>p.evaluate(()=>{const D=__vpadDemo,c=D.view().canvas,a=D.P.getContext('2d').getImageData(0,0,1440,1976).data,b=c.getContext('2d').getImageData(0,0,c.width,c.height).data;
if(a.length!==b.length)return{size:c.width+'x'+c.height,bytes:-1};let n=0;for(let i=0;i<a.length;i++)if(a[i]!==b[i])n++;return{size:c.width+'x'+c.height,bytes:n,pixels:a.length/4}});
await check('demo: 等倍で表示',async()=>{await p.waitForFunction(()=>__vpadDemo.view()?.state().shown,null,{timeout:15000});
const f=(await st()).view.fit,dpr=await p.evaluate(()=>devicePixelRatio);A.equal(dpr,2);A.deepEqual(f,{s:1,w:1440,h:1976,left:24,top:60,k:2});
const box=await p.evaluate(()=>{const r=__vpadDemo.view().canvas.getBoundingClientRect();return[r.left,r.top,r.width,r.height]});A.deepEqual(box,[12,30,720,988]);return JSON.stringify(f)+', CSS '+box});
await check('demo: 往復画素一致（canvas）',async()=>{const r=await diff();A.equal(r.size,'1440x1976');A.equal(r.bytes,0);return r.pixels+' px, 差分 0 byte'});
await check('demo: 模擬信号の回転式とカラーバー',async()=>{const n=await p.evaluate(()=>{const D=__vpadDemo,a=new Uint32Array(D.P.getContext('2d').getImageData(0,0,1440,1976).data.buffer),t=D.T.getContext('2d').getImageData(0,0,2560,1440),b=new Uint32Array(t.data.buffer);
let bad=0;for(let v=0;v<1976;v++)for(let u=0;u<1440;u++)if(a[v*1440+u]!==b[u*2560+292+1975-v])bad++;
const bars=['00ffff','ff00ff','ffff00','00ff00','0000ff','ff0000','ffffff','00ffff'].every((c,i)=>[[96,0],[159,47]].every(([x,y])=>{const k=((512+i*48+y)*2560+x)*4;return[0,1,2].every(j=>t.data[k+j]===parseInt(c.slice(j*2,j*2+2),16))}));return{bad,bars}});
A.deepEqual(n,{bad:0,bars:true});return '(292+1975-v,u) 不一致 0 px'});
await check('demo: 画面上の実画素も一致（表示結果）',async()=>{
// Every device pixel is compared: the canvas area with the source, the rest with the plain background.
// Only the two visible buttons are left out, by their own rectangles.
const shot=(await p.screenshot({scale:'device'})).toString('base64');
const r=await p.evaluate(async b64=>{const bin=Uint8Array.from(atob(b64),c=>c.charCodeAt(0)),im=await createImageBitmap(new Blob([bin],{type:'image/png'})),c=document.createElement('canvas');c.width=im.width;c.height=im.height;const x=c.getContext('2d');x.drawImage(im,0,0);
const W=im.width,H=im.height,a=new Uint32Array(x.getImageData(0,0,W,H).data.buffer),b=new Uint32Array(__vpadDemo.P.getContext('2d').getImageData(0,0,1440,1976).data.buffer);
const cut=[...__vpadDemo.view().frame.contentDocument.querySelectorAll('button')].map(e=>e.getBoundingClientRect()).filter(q=>q.width).map(q=>[q.left*2,q.top*2,q.right*2,q.bottom*2]);
let inner=0,innerBad=0,outer=0,outerBad=0,hidden=0;
for(let Y=0;Y<H;Y++)for(let X=0;X<W;X++){const u=X-24,v=Y-60,on=u>=0&&u<1440&&v>=0&&v<1976;
if(cut.some(c=>X>=c[0]&&X<c[2]&&Y>=c[1]&&Y<c[3])){if(on)hidden++;continue}
if(on){inner++;if(a[Y*W+X]!==b[v*1440+u])innerBad++}else{outer++;if(a[Y*W+X]!==0xff100d0b)outerBad++}}
return{W,H,cut,inner,innerBad,outer,outerBad,hidden}},shot);
A.deepEqual([r.W,r.H,r.innerBad,r.outerBad],[1488,2094,0,0],JSON.stringify(r));A.deepEqual(r.cut,[[1400,12,1488,100],[1400,112,1488,200]]);A.equal(r.hidden,64*(40+88));A.equal(r.inner+r.hidden,1440*1976);
return '原点(24,60), 映像 '+r.inner+' px と余白 '+r.outer+' px で不一致 0（ボタン下の '+r.hidden+' px のみ対象外）'});
await p.evaluate(()=>{window.__ev=[];const c=__vpadDemo.view().canvas;for(const n of['pointerdown','pointerup'])c.addEventListener(n,e=>__ev.push([n,e.isTrusted,e.pointerType]))});
await check('demo: 信頼済みタッチのタップ',async()=>{const q=await spot(p,300,300);await d.touch('touchStart',q);await d.touch('touchEnd');await frames(p);
const s=await st(),ev=await p.evaluate(()=>__ev);A.equal(s.count,1);A.deepEqual(s.tap,{u:300,v:300});A.ok(ev.length===2&&ev.every(e=>e[1]===true&&e[2]==='touch'),JSON.stringify(ev));A.match(s.view.say,/\(1967, 300\)/);A.equal((await diff()).bytes,0);return 'isTrusted=true, 回数 1, (300,300)→(1967,300), 再描画後も差分 0'});
await check('demo: スワイプで本文が実際にスクロール',async()=>{
const grab=()=>p.evaluate(()=>{const c=__vpadDemo.view().canvas,x=c.getContext('2d');return Array.from(new Uint32Array(x.getImageData(60,760,1300,1120).data.buffer))});
const before=await grab();await swipe(d,await spot(p,700,1500),await spot(p,700,1000));await frames(p);
const s=await st(),after=await grab(),W=1300,H=1120;A.equal(s.count,1);A.equal(s.scroll,500);let bad=0;for(let i=0;i<(H-500)*W;i++)if(after[i]!==before[i+500*W])bad++;
A.equal(bad,0);A.equal((await diff()).bytes,0);return 'scroll 0→500, 本文が500px上へ移動（不一致 0 px）'});
await check('demo: 逆スワイプは先頭で停止',async()=>{await swipe(d,await spot(p,700,900),await spot(p,700,1800));await frames(p);const s=await st();A.equal(s.scroll,0);return 'scroll 500→0'});
await check('demo: マウスホイール',async()=>{const q=await spot(p,700,1200);
await p.evaluate(()=>{window.__wh=[];__vpadDemo.view().canvas.addEventListener('wheel',e=>__wh.push([e.isTrusted,e.deltaMode,e.deltaY]))});
await p.mouse.move(q.x,q.y);await p.mouse.wheel(0,150);await p.waitForFunction(()=>__vpadDemo.state.scroll>0,null,{timeout:3000});await frames(p);const s=await st(),wh=await p.evaluate(()=>__wh);
// The delta that reaches the page differs from the requested 150, so the expectation starts from the delivered one.
A.ok(wh.length>0&&wh.every(e=>e[0]===true&&e[1]===0&&Number.isFinite(e[2])&&e[2]>0),JSON.stringify(wh));
const css=wh.reduce((n,e)=>n+e[2],0);A.equal(s.scroll,css*DPR);A.equal(s.scroll,150);return 'deltaY '+css+' CSS px × DPR '+DPR+' = scroll '+s.scroll});
await check('Preview.png 保存（テストページのみ）',async()=>{await p.screenshot({path:path.join(__dirname,'Preview.png'),scale:'device'});return '1488x2094'});
await check('demo: ×をタップして終了し、再度開ける',async()=>{const fl=p.frameLocator('iframe[title="MiniKVM Portrait Viewer"]');await fl.locator('button[title="終了"]').tap();
await p.waitForFunction(()=>__vpadDemo.view()===null&&!document.querySelector('iframe'),null,{timeout:3000});await p.locator('#open').tap();await p.waitForFunction(()=>__vpadDemo.view()?.state().shown,null,{timeout:5000});A.equal((await diff()).bytes,0);return 'iframe除去・再表示とも確認'});
await d.ctx.close();

// ---- bookmark.txt on a local stand-in page: the allowed origin is only a label, the body comes from this file ----
const stand="<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><link rel=icon href='data:,'><div id=stream-box><video muted playsinline></video></div>";
const l=await newPage({[ORIGIN]:stand}),q=l.page;
await q.goto(ORIGIN);
await check('bookmark: 模擬映像を表示し、向きが正しい',async()=>{
await q.evaluate(()=>{const C=document.createElement('canvas');C.width=2560;C.height=1440;const x=C.getContext('2d');window.__mark=true;window.__leak=0;
const draw=()=>{x.fillStyle='#050505';x.fillRect(0,0,2560,1440);x.fillStyle='#406080';x.fillRect(292,0,1976,1440);
[['#ff0000',2068,0],['#00ff00',2068,1240],['#0000ff',292,0],['#ffff00',292,1240]].forEach(([c,a,b])=>{x.fillStyle=c;x.fillRect(a,b,200,200)});
if(__mark)['00FFFF','FF00FF','FFFF00','00FF00','0000FF','FF0000','FFFFFF','00FFFF'].forEach((c,i)=>{x.fillStyle='#'+c;x.fillRect(96,512+i*48,64,48)})};
draw();setInterval(draw,50);const v=document.querySelector('video');v.srcObject=C.captureStream(30);v.play();
for(const n of['pointerdown','pointerup','touchstart','click','wheel','keydown'])document.addEventListener(n,()=>__leak++)});
await q.waitForFunction(()=>{const v=document.querySelector('video');return v.videoWidth===2560&&v.readyState>=2},null,{timeout:10000});
await q.evaluate(()=>{window.__html=document.querySelector('video').outerHTML});
await q.evaluate(decodeURIComponent(file('bookmark.txt').trim().slice('javascript:'.length)));
await q.waitForFunction(()=>window.__vpadPortrait?.state().shown,null,{timeout:10000});
const c=await q.evaluate(()=>{const x=__vpadPortrait.canvas.getContext('2d');return[[100,100],[1340,100],[100,1876],[1340,1876]].map(([a,b])=>[...x.getImageData(a,b,1,1).data].slice(0,3))});
[[255,0,0],[0,255,0],[0,0,255],[255,255,0]].forEach((e,i)=>e.forEach((n,j)=>A.ok(Math.abs(n-c[i][j])<=60,JSON.stringify(c))));return '四隅 '+JSON.stringify(c)});
await check('bookmark: タップは座標表示のみ、ページへ伝わらない',async()=>{const a=await spot(q,720,1000);await l.touch('touchStart',a);await l.touch('touchEnd');await q.keyboard.press('a');await frames(q);
const r=await q.evaluate(()=>({say:__vpadPortrait.state().say,leak:__leak}));A.match(r.say,/\(1267, 720\)[\s\S]*送信なし/);A.equal(r.leak,0);return '(720,1000)→(1267,720), 漏れ 0'});
await check('bookmark: カラーバー消失で非表示、復帰で再表示',async()=>{await q.evaluate(()=>{__mark=false});await q.waitForFunction(()=>!__vpadPortrait.state().shown,null,{timeout:5000});await q.evaluate(()=>{__mark=true});await q.waitForFunction(()=>__vpadPortrait.state().shown,null,{timeout:5000})});
await check('bookmark: 終了後に映像要素は不変',async()=>{await q.frameLocator('iframe[title="MiniKVM Portrait Viewer"]').locator('button[title="終了"]').tap();await q.waitForFunction(()=>!window.__vpadPortrait&&!document.querySelector('iframe'),null,{timeout:3000});
A.equal(await q.evaluate(()=>{const v=document.querySelector('video');return v.outerHTML===__html&&!v.paused}),true)});
await l.ctx.close();
await check('外部通信の試行なし・ページエラーなし',async()=>{A.deepEqual(requests,[]);A.deepEqual(errors,[]);return '要求 0, エラー 0'});
}finally{await browser.close()}
})().catch(e=>{failed++;log('ERROR '+(e&&e.stack||e))}).finally(()=>{
log(failed?`RESULT FAIL (${failed})`:'RESULT PASS');
fs.writeFileSync(path.join(__dirname,'browser-result.txt'),lines.join('\n')+'\n');
process.exitCode=failed?1:0});
