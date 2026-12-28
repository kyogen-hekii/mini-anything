// Offline demo: portrait canvas -> simulated 2560x1440 transport -> the same viewer as the bookmarklet.
const {TW,TH,PW,PH,X0,MX,MY,MW,MH,COLORS}=VP;
const make=(w,h)=>{const c=document.createElement('canvas');c.width=w;c.height=h;return c};
const P=make(PW,PH),T=make(TW,TH),S=make(1920,1080),p=P.getContext('2d'),t=T.getContext('2d'),s=S.getContext('2d');
const LINE=46,TOP=760,BOTTOM=1880;
const SAMPLE=['// 縦画面の読みやすさを確認するサンプル','function 挨拶(名前) {','  const 時刻 = new Date().getHours();','  if (時刻 < 12) return `おはよう、${名前}さん`;','  return `こんにちは、${名前}さん`;','}','','const 一覧 = ["東京", "大阪", "札幌", "福岡"];','for (const 都市 of 一覧) {','  console.log(挨拶(都市)); // 0O 1lI 8B {}[]();','}','/* 細かい文字: 鬱 驚 議 競 響 ぱばは パバハ */'];
const LINES=Array.from({length:120},(_,i)=>String(i+1).padStart(3,' ')+'  '+SAMPLE[i%SAMPLE.length]);
const MAX=LINES.length*LINE-(BOTTOM-TOP);
const ADD={x:80,y:180,w:860,h:220},RESET={x:980,y:180,w:380,h:220};
const st={count:0,scroll:0,tap:null,hidden:false,wrong:false,version:0,dirty:true};
const text=(v,x,y,size,color,mono)=>{p.font=size+'px '+(mono?'ui-monospace,Menlo,"Hiragino Sans",monospace':'-apple-system,"Hiragino Sans",sans-serif');p.fillStyle=color;p.fillText(v,x,y)};
const box=(r,color)=>{p.fillStyle=color;p.fillRect(r.x,r.y,r.w,r.h)};
const drawPortrait=()=>{
box({x:0,y:0,w:PW,h:PH},'#10151c');
const first=Math.floor(st.scroll/LINE);
for(let i=first;i<LINES.length&&i*LINE-st.scroll<BOTTOM-TOP;i++){
const y=TOP+i*LINE-st.scroll;
if(i%2)box({x:40,y,w:PW-80,h:LINE},'#161d26');
text(LINES[i],60,y+33,28,/\/\/|\/\*/.test(LINES[i])?'#8fd6a0':'#e6edf3',true)
}
// Header and footer are painted last so scrolled lines never spill over them.
box({x:0,y:0,w:PW,h:TOP},'#10151c');box({x:0,y:BOTTOM,w:PW,h:PH-BOTTOM},'#10151c');
text('オフライン表示デモ',80,90,52,'#ffffff');
text('通信なし・Macとは未接続。画面内で作った模擬信号を復元しています。',80,142,28,'#9fb0c3');
box(ADD,'#1f6feb');box(RESET,'#3a4452');
text('タップで +1',130,270,44,'#ffffff');text('回数 '+st.count,130,350,60,'#ffffff');text('リセット',1070,305,44,'#ffffff');
text('細線テスト（左から縦1・2・3px、横1・2・3px、市松1px）',80,460,26,'#9fb0c3');
for(let n=0;n<7;n++){
const x0=80+n*184,y0=485,size=168;box({x:x0,y:y0,w:size,h:size},'#000000');p.fillStyle='#ffffff';
if(n<3)for(let a=0;a<size;a+=2*(n+1))p.fillRect(x0+a,y0,n+1,size);
else if(n<6)for(let a=0;a<size;a+=2*(n-2))p.fillRect(x0,y0+a,size,n-2);
else for(let a=0;a<size;a++)for(let b=a%2;b<size;b+=2)p.fillRect(x0+b,y0+a,1,1)
}
text('スワイプでスクロール（全120行）',80,720,30,'#ffffff');
box({x:PW-26,y:TOP,w:10,h:BOTTOM-TOP},'#26303c');
box({x:PW-26,y:TOP+Math.round(st.scroll/MAX*(BOTTOM-TOP-120)),w:10,h:120},'#58a6ff');
text('スクロール '+Math.round(st.scroll)+' / '+MAX+'　最後のタップ '+(st.tap?'('+st.tap.u+', '+st.tap.v+')':'なし'),80,1935,28,'#9fb0c3');
// Distinct corners make a wrong rotation or mirror obvious.
box({x:0,y:0,w:24,h:24},'#ff0000');box({x:PW-24,y:0,w:24,h:24},'#00ff00');
box({x:0,y:PH-24,w:24,h:24},'#0000ff');box({x:PW-24,y:PH-24,w:24,h:24},'#ffff00');
if(st.tap){box({x:st.tap.u-14,y:st.tap.v-1,w:29,h:3},'#ffd400');box({x:st.tap.u-1,y:st.tap.v-14,w:3,h:29},'#ffd400')}
};
const render=()=>{
st.dirty=false;st.version++;drawPortrait();
t.setTransform(1,0,0,1,0,0);t.imageSmoothingEnabled=false;t.fillStyle='#050505';t.fillRect(0,0,TW,TH);
// Clockwise 90 degrees, no resampling.
t.setTransform(0,1,-1,0,X0+PH,0);t.drawImage(P,0,0);t.setTransform(1,0,0,1,0,0);
if(!st.hidden)COLORS.forEach((c,i)=>{t.fillStyle='#'+c;t.fillRect(MX,MY+i*MH,MW,MH)});
if(st.wrong)s.drawImage(T,0,0,1920,1080)
};
const inside=(r,a)=>a.u>=r.x&&a.u<r.x+r.w&&a.v>=r.y&&a.v<r.y+r.h;
const scroll=d=>{st.scroll=Math.max(0,Math.min(MAX,st.scroll+d))};
// Gestures arrive as physical transport coordinates and are mapped back here independently.
const gesture=e=>{
const back=q=>({u:q.y,v:2267-q.x}),a=back(e.from),b=back(e.to);
if(e.type==='tap'){st.tap=b;if(inside(ADD,b))st.count++;if(inside(RESET,b)){st.count=0;st.scroll=0}}
else scroll(e.type==='drag'?a.v-b.v:e.dy);
st.dirty=true
};
const flip=k=>()=>{st[k]=!st[k];st.dirty=true};
let view=null;
const start=()=>{
if(view)return;
view=VP.open({win:window,tag:'オフラインデモ（模擬信号）',note:'下の2つは異常時に表示が消えることの確認用です。もう一度押すと戻ります。×で終了します。',
src:{live:false,problem(){if(st.dirty)render();return''},size:()=>st.wrong?{w:1920,h:1080}:{w:TW,h:TH},image:()=>st.wrong?S:T,version:()=>st.version},
gesture,actions:[['カラーバーを隠す／戻す',flip('hidden')],['解像度を変える／戻す',flip('wrong')]],closed(){view=null}})
};
render();
T.style.cssText='width:100%;height:auto;display:block';
document.getElementById('raw').append(T);
document.getElementById('open').addEventListener('click',start);
window.__vpadDemo={state:st,P,T,view:()=>view};
start();
