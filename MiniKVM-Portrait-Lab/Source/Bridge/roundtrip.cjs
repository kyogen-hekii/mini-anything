'use strict';
// Offline round trip: Mac Stage PNGs -> shipped Client/src/core.js (VP.verify, VP.paint) -> Bridge/Compare.html.
//   zsh Stage/test.command;   node Bridge/roundtrip.cjs Stage/build
//   zsh Release/test.command; node Bridge/roundtrip.cjs Release/build
// Compare.html is written only when every pixel check passes. The headless browser check runs if Chromium is already installed.
const fs=require('fs'),path=require('path'),os=require('os'),vm=require('vm'),zlib=require('zlib'),crypto=require('crypto');
const ROOT=path.join(__dirname,'..'),arg=process.argv[2]||'Stage/build',DIR=path.resolve(ROOT,arg),OUT=path.join(__dirname,'Compare.html');
let failed=0;
const check=(ok,what)=>{console.log((ok?'PASS ':'FAIL ')+what);if(!ok)failed++};
const finish=()=>{console.log(failed?`NG (${failed} failed)`:'OK (0 failed)');process.exitCode=failed?1:0};

// 8-bit RGB/RGBA, non-interlaced PNG -> RGBA
function png(buf){
  if(buf.readUInt32BE(0)!==0x89504e47)throw Error('not a PNG');
  let w,h,n;const idat=[];
  for(let p=8;p<buf.length;){
    const len=buf.readUInt32BE(p),type=buf.toString('latin1',p+4,p+8),d=buf.subarray(p+8,p+8+len);p+=len+12;
    if(type==='IHDR'){
      w=d.readUInt32BE(0);h=d.readUInt32BE(4);n={2:3,6:4}[d[9]];
      if(d[8]!==8||!n||d[12])throw Error('unsupported PNG format');
    }else if(type==='IDAT')idat.push(d);
  }
  const raw=zlib.inflateSync(Buffer.concat(idat)),stride=w*n,cur=Buffer.alloc(stride*h),data=new Uint8ClampedArray(w*h*4);
  if(raw.length!==(stride+1)*h)throw Error('PNG data length');
  for(let y=0;y<h;y++){
    const f=raw[y*(stride+1)],s=y*(stride+1)+1,o=y*stride;
    if(f>4)throw Error('PNG filter');
    for(let x=0;x<stride;x++){
      const a=x>=n?cur[o+x-n]:0,b=y?cur[o+x-stride]:0,c=x>=n&&y?cur[o+x-stride-n]:0;let q=0;
      if(f===1)q=a;else if(f===2)q=b;else if(f===3)q=(a+b)>>1;
      else if(f===4){const pa=Math.abs(b-c),pb=Math.abs(a-c),pc=Math.abs(a+b-2*c);q=pa<=pb&&pa<=pc?a:pb<=pc?b:c}
      cur[o+x]=raw[s+x]+q;
    }
  }
  for(let i=0,j=0;i<cur.length;i+=n,j+=4){data[j]=cur[i];data[j+1]=cur[i+1];data[j+2]=cur[i+2];data[j+3]=n===4?cur[i+3]:255}
  return{width:w,height:h,data};
}
// Minimal 2D context: only what VP.paint uses, nearest sampling at pixel centres.
function context(w,h){
  const data=new Uint8ClampedArray(w*h*4),out=new Uint32Array(data.buffer);let m=[1,0,0,1,0,0];
  return{width:w,height:h,data,setTransform(...v){m=v},drawImage(img,sx,sy,sw,sh,dx,dy,dw,dh){
    const src=new Uint32Array(img.data.buffer),[a,b,c,d,e,f]=m,det=a*d-b*c;
    for(let y=0;y<h;y++)for(let x=0;x<w;x++){
      const X=x+.5-e,Y=y+.5-f,lx=(d*X-c*Y)/det-dx,ly=(a*Y-b*X)/det-dy;
      if(lx<0||ly<0||lx>=dw||ly>=dh)continue;
      const u=Math.floor(sx+lx/dw*sw),v=Math.floor(sy+ly/dh*sh);
      if(u>=0&&v>=0&&u<img.width&&v<img.height)out[y*w+x]=src[v*img.width+u];
    }
  }};
}
const crop=(img,x,y,w,h)=>{const o=new Uint8ClampedArray(w*h*4);for(let j=0;j<h;j++){const s=((y+j)*img.width+x)*4;o.set(img.data.subarray(s,s+w*4),j*w*4)}return o};
function diff(a,b){let pixels=0,max=0;for(let i=0;i<a.length;i+=4){let d=0;for(let c=0;c<4;c++)d=Math.max(d,Math.abs(a[i+c]-b[i+c]));if(d)pixels++;max=Math.max(max,d)}return{pixels,max}}

// Runs in the page. It uses the embedded, unmodified core.js as VP.
function page(){
  const $=i=>document.getElementById(i),box=$('box'),views={mac:$('mac'),qhd:$('qhd'),ipad:$('ipad')};
  let view='ipad',full=false;const pos={};
  const group=()=>view==='qhd'?'wide':'tall';
  const show=()=>{
    const k=window.devicePixelRatio||1;
    for(const n in views){
      const e=views[n],w=n==='qhd'?VP.TW:VP.PW,h=n==='qhd'?VP.TH:VP.PH;
      e.hidden=n!==view;e.style.width=full?w/k+'px':'min(100%, calc((100dvh - 190px) * '+w/h+'))';
    }
    box.className=full?'full':'';
    document.querySelectorAll('[data-view]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.view===view));
    document.querySelectorAll('[data-full]').forEach(b=>b.setAttribute('aria-pressed',(b.dataset.full==='1')===full));
    const p=pos[group()];if(full&&p){box.scrollLeft=p[0];box.scrollTop=p[1]}
  };
  const keep=()=>{if(full)pos[group()]=[box.scrollLeft,box.scrollTop]};
  document.querySelectorAll('[data-view]').forEach(b=>b.addEventListener('click',()=>{keep();view=b.dataset.view;show()}));
  document.querySelectorAll('[data-full]').forEach(b=>b.addEventListener('click',()=>{keep();full=b.dataset.full==='1';show()}));
  addEventListener('resize',show);show();
  const pixels=(w,h,draw)=>{const c=document.createElement('canvas');c.width=w;c.height=h;const x=c.getContext('2d',{willReadFrequently:true});draw(x);return x.getImageData(0,0,w,h).data};
  window.result=Promise.all([$('mac').decode(),$('qhd').decode()]).then(()=>{
    const f=VP.fit(VP.PW,VP.PH,1),c=$('ipad');c.width=f.w;c.height=f.h;
    const verified=VP.verify(pixels(VP.RW,VP.RH,x=>x.drawImage($('qhd'),VP.RX,VP.RY,VP.RW,VP.RH,0,0,VP.RW,VP.RH)));
    if(verified)VP.paint(c.getContext('2d',{alpha:false}),$('qhd'),f);
    const a=pixels(VP.PW,VP.PH,x=>x.drawImage($('mac'),0,0)),b=pixels(VP.PW,VP.PH,x=>x.drawImage(c,0,0));
    let n=0;for(let i=0;i<a.length;i+=4)if(a[i]!==b[i]||a[i+1]!==b[i+1]||a[i+2]!==b[i+2])n++;
    $('mark').textContent=verified?'マーカー 確認済み':'マーカー 不一致';$('mark').className=verified?'ok':'ng';
    $('diff').textContent='画素差 '+n.toLocaleString('ja-JP')+' / '+(a.length/4).toLocaleString('ja-JP');$('diff').className=n?'ng':'ok';
    return{verified,diff:n,scale:f.s};
  }).catch(e=>{$('mark').textContent='確認できません: '+e.message;$('mark').className='ng';throw e});
}
const html=(core,mac,qhd,note)=>`<!doctype html>
<html lang="ja"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none';img-src data:;style-src 'unsafe-inline';script-src 'unsafe-inline'">
<title>縦画面 往復比較</title>
<style>
*{box-sizing:border-box}[hidden]{display:none!important}
body{margin:0;padding:12px;background:#14181d;color:#eef2f6;font:15px/1.5 -apple-system,"Hiragino Sans",sans-serif}
h1{font-size:18px;margin:0 12px 0 0}
header,nav{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-bottom:10px}
nav>div{display:flex;border:1px solid #475262;border-radius:10px;overflow:hidden}
button{min-height:44px;padding:4px 14px;border:0;background:#1e252d;color:inherit;font:inherit;cursor:pointer}
button small{display:block;font-size:11px;line-height:1.2;color:#aeb9c6}
button[aria-pressed=true]{background:#2563a8}button[aria-pressed=true] small{color:#dbe8f7}
button:focus-visible{outline:2px solid #ffd479;outline-offset:-3px}
.ok{color:#7fe0a3}.ng{color:#ff8a8a;font-weight:700}
#box{text-align:center}#box>*{height:auto;vertical-align:top}
#box.full{height:calc(100dvh - 190px);min-height:280px;overflow:auto;text-align:left;border:1px solid #475262}
#box.full>*{max-width:none;image-rendering:pixelated}
footer{margin-top:8px;color:#aeb9c6;font-size:12px;overflow-wrap:anywhere}
</style></head><body>
<header><h1>縦画面 往復比較</h1><span id="mark">確認中…</span><span id="diff"></span></header>
<nav><div role="group" aria-label="画像">
<button data-view="mac">Mac原画<small>1440×1976</small></button><button data-view="qhd">QHD伝送<small>2560×1440</small></button><button data-view="ipad">iPad復元<small>1440×1976</small></button>
</div><div role="group" aria-label="大きさ"><button data-full="0">全体</button><button data-full="1">等倍 100%</button></div></nav>
<div id="box"><img id="mac" alt="Mac原画" src="data:image/png;base64,${mac}"><img id="qhd" alt="QHD伝送" src="data:image/png;base64,${qhd}"><canvas id="ipad" role="img" aria-label="iPad復元"></canvas></div>
<footer>${note}</footer>
<script>
${core}
</script>
<script>
(${page})();
</script></body></html>
`;

async function browser(){
  const lib=path.join(os.homedir(),'.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/playwright-core');
  const exe=path.join(os.homedir(),'Library/Caches/ms-playwright/chromium_headless_shell-1208/chrome-headless-shell-mac-arm64/chrome-headless-shell');
  if(!fs.existsSync(lib)||!fs.existsSync(exe))return console.log('SKIP browser check: Chromium not found');
  const b=await require(lib).chromium.launch({executablePath:exe,headless:true}),shots=path.join(__dirname,'check');
  fs.mkdirSync(shots,{recursive:true});
  try{
    for(const[name,width,height,dpr]of[['ipad',1024,1366,2],['phone',390,844,3],['desktop',1440,900,1]]){
      const c=await b.newContext({viewport:{width,height},deviceScaleFactor:dpr,offline:true}),p=await c.newPage(),bad=[];
      p.on('pageerror',e=>bad.push(e.message));p.on('console',m=>{if(m.type()==='error')bad.push(m.text())});
      p.on('request',r=>{if(!/^(file|data):/.test(r.url()))bad.push('request '+r.url())});
      await p.goto('file://'+encodeURI(OUT));
      const r=await p.evaluate(()=>window.result);
      check(r.verified&&r.diff===0&&r.scale===1,`${name}: Chromium canvas, marker verified, ${r.diff} pixels differ`);
      await p.screenshot({path:path.join(shots,name+'.png')});
      const seen=[];
      for(const full of['0','1'])for(const v of['mac','qhd','ipad']){
        await p.click(`[data-full="${full}"]`);await p.click(`[data-view="${v}"]`);
        seen.push(await p.evaluate(([v,full])=>{
          const on=[...document.querySelectorAll('#box>*')].filter(e=>e.getClientRects().length),r=on[0].getBoundingClientRect(),want=v==='qhd'?2560:1440;
          const size=full==='1'?Math.abs(r.width*devicePixelRatio-want)<1:r.width<=innerWidth&&r.height<=innerHeight;
          return on.length===1&&on[0].id===v&&size&&document.documentElement.scrollWidth<=innerWidth;
        },[v,full]));
      }
      check(seen.every(Boolean),`${name}: 3 views, fit and 100% (1 image px = 1 device px), no page overflow`);
      await p.screenshot({path:path.join(shots,name+'-100.png')});
      check(!bad.length,`${name}: no script error, no network request ${bad.join('; ')}`);
      await c.close();
    }
  }finally{await b.close()}
}

(async()=>{
  const read=n=>fs.readFileSync(path.join(DIR,n)),macFile=read('demo-portrait.png'),qhdFile=read('demo-transport.png');
  const core=fs.readFileSync(path.join(ROOT,'Client/src/core.js'),'utf8'),VP=vm.runInNewContext(core+';VP',{Uint8ClampedArray,Math});
  const mac=png(macFile),qhd=png(qhdFile),total=VP.PW*VP.PH;
  console.log('input '+DIR);
  check(mac.width===1440&&mac.height===1976&&qhd.width===2560&&qhd.height===1440,`sizes ${mac.width}x${mac.height}, ${qhd.width}x${qhd.height}`);
  if(failed)return finish();

  const mark=crop(qhd,VP.RX,VP.RY,VP.RW,VP.RH),swap=mark.slice();
  for(let i=0;i<swap.length;i+=4){swap[i]=mark[i+2];swap[i+2]=mark[i]}
  check(VP.verify(mark),'VP.verify accepts the Mac marker');
  check(!VP.verify(swap)&&!VP.verify(crop(qhd,VP.RX,VP.RY+48,VP.RW,VP.RH))&&!VP.verify(crop(qhd,1000,VP.RY,VP.RW,VP.RH)),'VP.verify rejects swapped colours, a 48px shift and demo content');

  const f=VP.fit(VP.PW,VP.PH,1),back=context(f.w,f.h);
  VP.paint(back,qhd,f);
  const d=diff(mac.data,back.data);
  check(f.s===1&&d.pixels===0,`VP.paint restores the Mac image: ${d.pixels} of ${total} pixels differ, max channel difference ${d.max}`);
  let bad=0;
  for(let v=0;v<VP.PH;v++)for(let u=0;u<VP.PW;u++){const i=(v*VP.PW+u)*4,j=(u*2560+292+1975-v)*4;if(mac.data[i]!==qhd.data[j]||mac.data[i+1]!==qhd.data[j+1]||mac.data[i+2]!==qhd.data[j+2])bad++}
  check(bad===0,`contract formula, without VP: ${bad} pixels differ`);
  const one=back.data.slice();one[4*12345]^=1;
  check(diff(mac.data,one).pixels===1,'comparison detects a single changed pixel');
  check(!/<\/script/i.test(core),'core.js can be embedded unchanged');
  if(failed)return finish();

  const hash=b=>crypto.createHash('sha256').update(b).digest('hex').slice(0,12);
  const note=`Mac側テストの模擬描画です。実機の映像ではありません。入力 ${path.relative(ROOT,DIR).replace(/[<&]/g,'')}・原画 ${hash(macFile)}・伝送 ${hash(qhdFile)}・core.js ${hash(core)}`;
  fs.writeFileSync(OUT,html(core,macFile.toString('base64'),qhdFile.toString('base64'),note));
  console.log(`wrote ${OUT} (${fs.statSync(OUT).size} bytes)`);
  await browser();
  finish();
})().catch(e=>{console.error('ERROR '+(e.stack||e));process.exitCode=1});
