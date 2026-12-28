'use strict';
// node test.cjs : runs the built bookmark.txt and Demo.html against a fake DOM with a real pixel raster. No network, no browser.
const fs=require('fs'),path=require('path'),vm=require('vm'),test=require('node:test'),A=require('node:assert/strict');
const file=n=>fs.readFileSync(path.join(__dirname,n),'utf8');
const HOSTS=['https://comet.example.invalid','https://comet-alt.example.invalid'];

// ---- pixel canvas (axis-aligned affine transforms, nearest sampling) ----
class Ctx{
constructor(c){this.c=c;this.m=[1,0,0,1,0,0];this.fillStyle='#000000'}
setTransform(...m){this.m=m}
box(x,y,w,h){const[a,b,c,d,e,f]=this.m,X=[a*x+c*y+e,a*(x+w)+c*(y+h)+e],Y=[b*x+d*y+f,b*(x+w)+d*(y+h)+f];
return[Math.max(0,Math.round(Math.min(...X))),Math.max(0,Math.round(Math.min(...Y))),Math.min(this.c.width,Math.round(Math.max(...X))),Math.min(this.c.height,Math.round(Math.max(...Y)))]}
fill(x,y,w,h,v){const[l,t,r,b]=this.box(x,y,w,h);for(let j=t;j<b;j++)if(r>l)this.c.px.fill(v,j*this.c.width+l,j*this.c.width+r)}
fillRect(x,y,w,h){const n=parseInt(this.fillStyle.slice(1),16);this.fill(x,y,w,h,(0xff000000|(n&255)<<16|n&0xff00|n>>16)>>>0)}
clearRect(x,y,w,h){this.fill(x,y,w,h,0)}
// Text is drawn as a stripe whose colour depends on the string, so content changes stay visible.
fillText(s,x,y){let h=7;for(const c of s)h=(h*31+c.codePointAt(0))>>>0;const o=this.fillStyle;this.fillStyle='#'+(h&0xffffff).toString(16).padStart(6,'0');this.fillRect(x,y-12,12*s.length,10);this.fillStyle=o}
drawImage(img,...r){const s=img.surface?img.surface():img;
if(r.length===2)r=[0,0,s.width,s.height,r[0],r[1],s.width,s.height];if(r.length===4)r=[0,0,s.width,s.height,...r];
const[sx,sy,sw,sh,dx,dy,dw,dh]=r,[a,b,c,d,e,f]=this.m,det=a*d-b*c,[l,t,R,B]=this.box(dx,dy,dw,dh),W=this.c.width;
for(let y=t;y<B;y++)for(let x=l;x<R;x++){const X=x+.5-e,Y=y+.5-f,lx=(d*X-c*Y)/det,ly=(a*Y-b*X)/det;
const u=Math.floor(sx+(lx-dx)/dw*sw),v=Math.floor(sy+(ly-dy)/dh*sh);
if(u>=0&&v>=0&&u<s.width&&v<s.height)this.c.px[y*W+x]=s.px[v*s.width+u]}}
getImageData(x,y,w,h){if(this.c.tainted)throw Object.assign(Error('x'),{name:'SecurityError'});const o=new Uint32Array(w*h);for(let j=0;j<h;j++)o.set(this.c.px.subarray((y+j)*this.c.width+x,(y+j)*this.c.width+x+w),j*w);return{data:new Uint8ClampedArray(o.buffer)}}
}
// ---- fake DOM ----
class Target{constructor(){this.l=[]}
addEventListener(n,f,c){this.l.push([n,f,c===true])}
removeEventListener(n,f,c){this.l=this.l.filter(q=>!(q[0]===n&&q[1]===f&&q[2]===(c===true)))}
emit(n,e={}){let stop=false;e={type:n,preventDefault(){},stopImmediatePropagation(){stop=true},...e};for(const q of[...this.l].sort((a,b)=>b[2]-a[2]))if(q[0]===n&&!stop)q[1](e);return stop}}
class Node extends Target{
constructor(tag,doc){super();this.tag=tag;this.doc=doc;this.kids=[];this.parent=null;this.textContent='';const s={};
this.style=new Proxy(s,{set(o,k,v){if(k==='cssText'){for(const p of v.split(';')){const i=p.indexOf(':');if(i>0)o[p.slice(0,i).trim()]=p.slice(i+1).trim()}}else o[k]=v;return true}});
if(tag==='canvas'){this._w=300;this._h=150;this.alloc()}
if(tag==='iframe'){this.contentDocument=new Doc();this.contentWindow={focused:0,focus(){this.focused++}}}}
alloc(){this.px=new Uint32Array(this._w*this._h)}
get width(){return this._w}set width(v){this._w=v;this.alloc()}
get height(){return this._h}set height(v){this._h=v;this.alloc()}
getContext(){return this.x||(this.x=new Ctx(this))}
append(k){this.kids.push(k);k.parent=this}
remove(){this.parent.kids=this.parent.kids.filter(k=>k!==this);this.parent=null}
get isConnected(){return!!this.parent}
setPointerCapture(){}
find(f){for(const k of this.kids){if(f(k))return k;const r=k.find(f);if(r)return r}return null}}
class Doc extends Target{constructor(){super();this.documentElement=new Node('html',this);this.body=new Node('body',this);this.documentElement.append(this.body);this.ids={};this.q={};this.hidden=false}
createElement(t){return new Node(t,this)}
getElementById(i){return this.ids[i]||(this.ids[i]=new Node('div',this))}
querySelector(s){return this.q[s]||null}}
function browser(origin,vw=810,vh=1010,dpr=2){
const w=new Target(),d=new Doc();let now=1000,q=[];const alerts=[];
Object.assign(w,{document:d,location:{origin},innerWidth:vw,innerHeight:vh,devicePixelRatio:dpr,visualViewport:{width:vw,height:vh,scale:1,offsetLeft:0,offsetTop:0},
performance:{now:()=>now},requestAnimationFrame:f=>q.push(f),cancelAnimationFrame(){q=[]},alert:m=>alerts.push(m)});
const sandbox=vm.createContext({window:w,document:d,console});
return{w,d,alerts,run:c=>vm.runInContext(c,sandbox),
step(ms=17){now+=ms;const r=q;q=[];r.forEach(f=>f())},
settle(){for(let i=0;i<4;i++)this.step(260)},
frame:()=>d.documentElement.kids.find(k=>k.tag==='iframe'),
resize(a,b){Object.assign(w.visualViewport,{width:a,height:b})}}}
const LIVE=decodeURIComponent(file('bookmark.txt').trim().slice('javascript:'.length));
const DEMO=file('Demo.html').match(/<script>([\s\S]*)<\/script>/)[1];
const VP=vm.runInNewContext(fs.readFileSync(path.join(__dirname,'src/core.js'),'utf8')+';VP');
const J=o=>JSON.parse(JSON.stringify(o));
function demo(...size){const b=browser('null',...size);b.run(DEMO);b.D=b.w.__vpadDemo;b.settle();b.V=b.D.view();return b}
function live(origin=HOSTS[1],setup=()=>{}){
const src=demo().D,b=browser(origin),v={videoWidth:2560,videoHeight:1440,readyState:4,paused:false,cb:null,cancelled:0,
srcObject:{getVideoTracks:()=>[track]},surface:()=>v.shot,shot:src.T,requestVideoFrameCallback(f){v.cb=f;return 5},cancelVideoFrameCallback(){v.cancelled++}},track={readyState:'live',muted:false};
// The product only ever sees this proxy: any write, or any unexpected access such as style or play, throws.
const deny=(_,k)=>{throw Error('page video changed: '+String(k))};
b.ro=new Proxy(v,{set:deny,deleteProperty:deny,defineProperty:deny,get(o,k){return k in o||typeof k==='symbol'?o[k]:deny(o,k)}});
b.d.q['#stream-box video']=b.ro;b.v=v;b.track=track;b.src=src;setup(b);b.run(LIVE);b.settle();b.V=b.w.__vpadPortrait;return b}
const canvasEvent=(b,n,u,v,x={})=>{const f=b.V.state().fit,c=VP.unpick(f,u,v);b.V.canvas.emit(n,{pointerId:1,isPrimary:true,button:0,clientX:c.cx,clientY:c.cy,...x})};
const same=(a,b)=>a.width===b.width&&a.height===b.height&&Buffer.compare(Buffer.from(a.px.buffer),Buffer.from(b.px.buffer))===0;

test('四隅と全域の座標変換が契約式どおりで往復一致する',()=>{
for(const[u,v,x,y]of[[0,0,2267,0],[1439,0,2267,1439],[0,1975,292,0],[1439,1975,292,1439]]){A.deepEqual(J(VP.toPhysical(u,v)),{x,y});A.deepEqual(J(VP.toPortrait(x,y)),{u,v})}
for(let u=0;u<1440;u+=7)for(let v=0;v<1976;v+=11){const q=VP.toPhysical(u,v);A.deepEqual(J(VP.toPortrait(q.x,q.y)),{u,v})}});
test('縦置きは等倍・中央、横置きは縮小、拡大はしない',()=>{
A.deepEqual(J(VP.fit(810,1010,2)),{s:1,w:1440,h:1976,left:90,top:22,k:2});
const l=VP.fit(1080,740,2);A.ok(l.s<1&&l.h===1480&&Math.abs(l.w/l.h-1440/1976)<.001);A.equal(VP.fit(3000,3000,2).w,1440)});
test('等倍の原点は整数CSS画素かつ整数実画素で、枠内・中央±半CSS画素',()=>{
A.deepEqual(J(VP.fit(744,1047,2)),{s:1,w:1440,h:1976,left:24,top:60,k:2});
for(const k of[1,2,3])for(let a=0;a<=40;a++)for(const e of[0,.5]){const vw=Math.ceil(1440/k)+a+e,vh=Math.ceil(1976/k)+40-a+e,f=VP.fit(vw,vh,k),W=Math.floor(vw*k),H=Math.floor(vh*k);
A.deepEqual([f.s,f.w,f.h],[1,1440,1976]);
for(const[o,size,all]of[[f.left,1440,W],[f.top,1976,H]]){A.ok(Number.isInteger(o)&&Number.isInteger(o/k),`${vw}x${vh}@${k}: ${o}`);A.ok(o>=0&&o+size<=all);A.ok(Math.abs(o-(all-size)/2)<=k/2)}}
const b=demo(744,1047),s=b.V.canvas.style;A.deepEqual([s.left,s.top,s.width,s.height],['12px','30px','720px','988px']);A.ok(same(b.V.canvas,b.D.P));
const f=b.V.state().fit;for(const[x,y,u,v]of[[12,30,0,0],[12.5,30.5,1,1],[731.5,1017.5,1439,1975]])A.deepEqual(J(VP.pick(f,x,y)),{inside:true,u,v});
A.equal(VP.pick(f,12,29.5).inside,false);A.equal(VP.pick(f,12,1018).inside,false)});
test('指の位置は等倍・縮小とも全四隅で同じ画素へ戻る',()=>{
for(const f of[VP.fit(810,1010,2),VP.fit(744,1047,2),VP.fit(1080,740,2),VP.fit(390,660,3)])for(const u of[0,1,719,1438,1439])for(const v of[0,1,987,1974,1975]){
const c=VP.unpick(f,u,v);A.deepEqual(J(VP.pick(f,c.cx,c.cy)),{inside:true,u,v})}
A.equal(VP.pick(VP.fit(810,1010,2),1,1).inside,false)});
test('デモ: 回転→復元が全284万画素で一致し、外周と四隅の向きも正しい',()=>{
const b=demo();A.equal(b.V.state().shown,true);A.ok(same(b.V.canvas,b.D.P));
const at=(x,y)=>(b.D.T.px[y*2560+x]&0xffffff).toString(16).padStart(6,'0');
A.deepEqual([at(2267,0),at(2267,1439),at(292,0),at(292,1439),at(291,0),at(2268,0)],['0000ff','00ff00','ff0000','00ffff','050505','050505'])});
test('カラーバー: 変色・雑音は許容し、欠落・入替・位置ずれ・反転・白背景は拒否',()=>{
const T=demo().D.T,base=()=>new Uint8ClampedArray(T.getContext('2d').getImageData(VP.RX,VP.RY,VP.RW,VP.RH).data);
const map=f=>{const d=base(),o=d.slice();for(let i=0;i<d.length;i+=4)for(let c=0;c<3;c++)o[i+c]=f(d,i,c);return o};let r=1;const rnd=()=>(r=r*16807%2147483647)/2147483647;
A.ok(VP.verify(base()));A.ok(VP.verify(map((d,i,c)=>16+d[i+c]*219/255)));A.ok(VP.verify(map((d,i,c)=>d[i+c]*.8+25+(rnd()-.5)*40)));
const m=709;A.ok(VP.verify(map((d,i,c)=>{const[R,G,B]=[d[i],d[i+1],d[i+2]],Y=.2126*R+.7152*G+.0722*B,b=(B-Y)/1.8556,q=(R-Y)/1.5748;return[Y+1.402*q,Y-.344*b-.714*q,Y+1.772*b][c]})),'709/601 '+m);
const W=VP.RW,H=VP.RH,move=f=>{const d=new Uint32Array(base().buffer),o=new Uint32Array(d.length);for(let y=0;y<H;y++)for(let x=0;x<W;x++){const[a,b]=f(x,y);o[y*W+x]=d[Math.max(0,Math.min(H-1,b))*W+Math.max(0,Math.min(W-1,a))]}return new Uint8ClampedArray(o.buffer)};
A.ok(!VP.verify(map(()=>5)));A.ok(!VP.verify(map(()=>255)));A.ok(!VP.verify(map((d,i,c)=>d[i+2-c])));A.ok(!VP.verify(map((d,i,c)=>Math.max(d[i+c],90))));
A.ok(!VP.verify(move((x,y)=>[x,y-24])));A.ok(!VP.verify(move((x,y)=>[x-24,y])));A.ok(!VP.verify(move((x,y)=>[x,H-1-y])))});
test('デモ: タップ・スワイプ・ホイールが模擬伝送経由で内容を更新する',()=>{
const b=demo(),s=b.D.state,old=b.V.canvas.px.slice();
canvasEvent(b,'pointerdown',300,300);canvasEvent(b,'pointerup',300,300);b.step();
A.equal(s.count,1);A.deepEqual(J(s.tap),{u:300,v:300});A.match(b.V.state().say,/\(300, 300\)[\s\S]*\(1967, 300\)/);A.ok(same(b.V.canvas,b.D.P));A.notDeepEqual(b.V.canvas.px,old);
canvasEvent(b,'pointerdown',700,1500);canvasEvent(b,'pointermove',700,1100);canvasEvent(b,'pointermove',700,1000);canvasEvent(b,'pointerup',700,1000);b.step();
A.equal(s.scroll,500);A.equal(s.count,1);A.ok(same(b.V.canvas,b.D.P));
canvasEvent(b,'wheel',700,1000,{deltaY:-100,deltaMode:0});A.equal(s.scroll,300);
canvasEvent(b,'pointerdown',1100,300);canvasEvent(b,'pointerup',1100,300);A.deepEqual([s.count,s.scroll],[0,0])});
test('デモ: 縦横の切替後もタップ位置が正しい',()=>{
const b=demo();b.resize(1080,740);b.step();const f=b.V.state().fit;A.ok(f.s<1);A.equal(b.V.canvas.height,1480);
canvasEvent(b,'pointerdown',300,300);canvasEvent(b,'pointerup',300,300);A.equal(b.D.state.count,1);
b.resize(810,1010);b.step();A.equal(b.V.state().fit.s,1);A.ok(same(b.V.canvas,b.D.P))});
test('デモ: カラーバー消失と解像度違いで消え、戻ると再表示する',()=>{
const b=demo(),btn=t=>b.frame().contentDocument.body.find(k=>k.textContent.startsWith(t));
for(const[t,re]of[['カラーバーを隠す',/カラーバー/],['解像度を変える',/1920×1080/]]){
btn(t).emit('click');b.step(260);b.step(260);A.equal(b.V.state().shown,false);A.match(b.V.state().message,re);A.equal(b.V.canvas.style.visibility,'hidden');A.ok(b.V.canvas.px.every(p=>p===0));
canvasEvent(b,'pointerdown',300,300);canvasEvent(b,'pointerup',300,300);A.equal(b.D.state.count,0);
btn(t).emit('click');b.settle();A.equal(b.V.state().shown,true);A.ok(same(b.V.canvas,b.D.P))}
btn('×').emit('click');A.equal(b.frame(),undefined);b.d.getElementById('open').emit('click');b.settle();A.equal(b.D.view().state().shown,true)});
test('実機用: 許可した2つの接続元だけで起動する',()=>{
for(const o of HOSTS)A.equal(live(o).V.state().shown,true);
for(const o of['https://example.com','http://comet.example.invalid','https://comet-alt.example.invalid:444','null']){const b=browser(o);b.run(LIVE);A.equal(b.alerts.length,1);A.equal(b.frame(),undefined)}});
test('実機用: MiniKVM動作中は触らず終了方法を案内し、後から起動したら退く',()=>{
const m=Object.freeze({}),b=browser(HOSTS[0]);b.w.__miniKVM=m;b.run(LIVE);A.match(b.alerts[0],/終了操作[\s\S]*再読み込み/);A.equal(b.w.__miniKVM,m);A.equal(b.frame(),undefined);A.equal(b.w.l.length,0);
const c=live();c.w.__miniKVM=m;c.step();A.equal(c.frame(),undefined);A.equal(c.alerts.length,1);A.equal(c.w.__vpadPortrait,undefined)});
test('実機用: 予備セレクタ・確認前は非表示・映像要素は不変・終了で後始末',()=>{
const b=live(HOSTS[1],b=>{b.d.q={'.stream-window-inited video':b.ro};b.late=b.v.shot;b.v.shot=new Node('canvas');b.v.shot.width=2560;b.v.shot.height=1440});
A.equal(b.V.state().shown,false);A.ok(b.V.canvas.px.every(p=>p===0));
b.v.shot=b.late;b.step(260);A.equal(b.V.state().shown,false);b.step(260);A.equal(b.V.state().shown,true);A.ok(same(b.V.canvas,b.src.P));
const cb=b.v.cb;b.v.cb=null;b.run(LIVE);A.equal(b.d.documentElement.kids.filter(k=>k.tag==='iframe').length,1);
b.V.close();A.equal(b.w.l.length,0);A.equal(b.d.l.length,0);A.equal(b.v.cancelled,1);cb();A.equal(b.v.cb,null);b.v.shot=null;A.equal(b.w.__vpadPortrait,undefined)});
test('実機用: 異常な映像では必ず消える',()=>{
const b=live(),bad=(re,on,off)=>{on();b.step(260);A.equal(b.V.state().shown,false);A.match(b.V.state().message,re);off();b.settle();A.equal(b.V.state().shown,true)},s=b.v.srcObject;
bad(/1920×1080/,()=>{b.v.videoWidth=1920;b.v.videoHeight=1080},()=>{b.v.videoWidth=2560;b.v.videoHeight=1440});
bad(/途切れ/,()=>{b.track.muted=true},()=>{b.track.muted=false});bad(/見つかりません/,()=>{b.v.srcObject=null},()=>{b.v.srcObject=s});
bad(/一時停止/,()=>{b.v.paused=true},()=>{b.v.paused=false});
const shot=b.v.shot,none=new Node('canvas');none.width=2560;none.height=1440;bad(/カラーバー/,()=>{b.v.shot=none},()=>{b.v.shot=shot});
b.d.hidden=true;b.d.emit('visibilitychange');A.equal(b.V.state().shown,false);b.d.hidden=false;b.settle();A.equal(b.V.state().shown,true)});
test('実機用: 操作は座標表示だけで、ページへキーもイベントも渡さない',()=>{
const b=live();let leaked=0;for(const n of['keydown','keyup','keypress','pointerdown','pointerup','click','wheel','touchstart','mousedown'])for(const t of[b.d,b.d.documentElement,b.d.body])t.addEventListener(n,()=>leaked++);
b.w.addEventListener('keydown',()=>leaked++);A.equal(b.w.emit('keydown',{key:'a'}),true);
canvasEvent(b,'pointerdown',1439,1975);canvasEvent(b,'pointerup',1439,1975);A.match(b.V.state().say,/\(292, 1439\)[\s\S]*送信なし/);
canvasEvent(b,'pointerdown',10,1500);canvasEvent(b,'pointermove',10,500);canvasEvent(b,'pointerup',10,500);A.match(b.V.state().say,/\(767, 10\) → \(1767, 10\)/);
A.equal(leaked,0);A.doesNotMatch(LIVE,/dispatchEvent|WebSocket|fetch\(|XMLHttpRequest|sendBeacon|\.send\(|localStorage|document\.cookie/)});
test('生成物: 外部参照なし、Install.html のコードは bookmark.txt と同一',()=>{
const url=file('bookmark.txt').trim(),i=file('Install.html');A.ok(url.startsWith('javascript:void%20')&&!/\s|"/.test(url));
A.ok(i.includes(`href="${url}"`)&&i.includes(`readonly>${url}</textarea>`));
for(const h of[file('Demo.html'),i]){A.match(h,/default-src 'none'/);A.match(h,/「QHD全画面」[\s\S]*伝送プレビュー[^<]*復元できません/);A.doesNotMatch(h,/<(link|img|iframe)|<script[^>]+src|https?:\/\//i)}});
