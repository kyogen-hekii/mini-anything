// Shared by the bookmarklet and the offline demo. Whole-line comments are stripped by build.cjs.
// Transport: portrait (u,v) 1440x1976 -> physical (x,y)=(292+1975-v, u) inside 2560x1440.
const VP=(()=>{
const TW=2560,TH=1440,PW=1440,PH=1976,X0=292;
const MX=96,MY=512,MW=64,MH=48,PAD=20,DARK=12;
const COLORS=['00FFFF','FF00FF','FFFF00','00FF00','0000FF','FF0000','FFFFFF','00FFFF'];
const RX=MX-PAD,RY=MY-PAD,RW=MW+PAD*2,RH=MH*COLORS.length+PAD*2;
const CHECK_MS=250,NEED=2,STALL_MS=3000;
const clamp=(n,a,b)=>Math.max(a,Math.min(n,b));
const toPhysical=(u,v)=>({x:X0+PH-1-v,y:u});
const toPortrait=(x,y)=>({u:y,v:X0+PH-1-x});
// k = device pixels per CSS pixel. The result is in whole device pixels and never enlarges.
// At 1:1 with a whole k the origin is also a whole CSS pixel, so no browser has to snap it.
// round(gap/2/q)*q never exceeds gap and stays within q/2 device pixels of the exact centre.
const fit=(vw,vh,k)=>{
const W=Math.floor(vw*k+1e-6),H=Math.floor(vh*k+1e-6),s=Math.min(1,W/PW,H/PH);
const w=Math.max(1,Math.floor(PW*s+1e-6)),h=Math.max(1,Math.floor(PH*s+1e-6));
const n=Math.round(k),q=s===1&&n>1&&Math.abs(k-n)<1e-6?n:1,mid=gap=>q>1?Math.round(gap/2/q)*q:Math.floor(gap/2);
return{s,w,h,left:mid(W-w),top:mid(H-h),k}
};
const pick=(f,cx,cy)=>{
const u=Math.floor((cx*f.k-f.left)/f.w*PW),v=Math.floor((cy*f.k-f.top)/f.h*PH);
return{inside:u>=0&&u<PW&&v>=0&&v<PH,u:clamp(u,0,PW-1),v:clamp(v,0,PH-1)}
};
const unpick=(f,u,v)=>({cx:(f.left+(u+.5)/PW*f.w)/f.k,cy:(f.top+(v+.5)/PH*f.h)/f.k});
// Inverse rotation (counter-clockwise) of the unscaled 1976x1440 crop.
const paint=(ctx,image,f)=>{
ctx.setTransform(1,0,0,1,0,0);
ctx.imageSmoothingEnabled=f.s<1;
ctx.imageSmoothingQuality='high';
ctx.setTransform(0,-f.h/PH,f.w/PW,0,0,f.h);
ctx.drawImage(image,X0,0,PH,PW,0,0,PH,PW);
ctx.setTransform(1,0,0,1,0,0)
};
// Each colour channel is only classified as high or low, so range and matrix errors in video are tolerated.
const verify=d=>{
const most=(x0,y0,w,h,hex)=>{
let n=0,ok=0;
for(let y=y0;y<y0+h;y+=3)for(let x=x0;x<x0+w;x+=3){
const i=(y*RW+x)*4;let good=true;
for(let c=0;c<3;c++)good=good&&(hex?(hex[c*2]==='F'?d[i+c]>=150:d[i+c]<=105):d[i+c]<=72);
n++;if(good)ok++
}
return ok>=n*.85
};
return COLORS.every((c,i)=>most(PAD+5,PAD+i*MH+5,MW-10,MH-10,c))&&
most(0,0,DARK,RH)&&most(RW-DARK,0,DARK,RH)&&most(0,0,RW,DARK)&&most(0,RH-DARK,RW,DARK)
};
// o: win, tag, note, src{problem,size,image,version,live}, gesture, actions[[label,fn]], closed
const open=o=>{
const w=o.win,frame=w.document.createElement('iframe');
// An iframe keeps every touch, click, wheel and key away from the page's own remote-input handlers.
frame.title='MiniKVM Portrait Viewer';
frame.style.cssText='position:fixed;left:0;top:0;width:100%;height:100%;max-width:none;max-height:none;border:0;margin:0;padding:0;z-index:2147483647;background:#0b0d10;color-scheme:dark';
w.document.documentElement.append(frame);
const fw=frame.contentWindow,fd=frame.contentDocument;
const el=(tag,css,text,parent)=>{const e=fd.createElement(tag);e.style.cssText=css;e.textContent=text||'';parent.append(e);return e};
const FONT='font:15px/1.5 -apple-system,"Hiragino Sans",sans-serif;color:#eef2f6;';
const CARD='background:rgba(18,22,28,.94);border:1px solid #475262;border-radius:12px;';
fd.body.style.cssText='margin:0;overflow:hidden;background:#0b0d10;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent;touch-action:none';
const stage=el('div','position:absolute;overflow:hidden;touch-action:none;'+FONT,'',fd.body);
const canvas=el('canvas','position:absolute;visibility:hidden;touch-action:none;cursor:crosshair','',stage);
const ctx=canvas.getContext('2d',{alpha:false});
const probe=fd.createElement('canvas');probe.width=RW;probe.height=RH;
const pctx=probe.getContext('2d',{willReadFrequently:true});
const msg=el('div','position:absolute;left:10%;right:10%;top:38%;text-align:center;font-size:18px','',stage);
const ret=el('div','position:absolute;width:0;height:0;display:none;pointer-events:none','',stage);
el('div','position:absolute;left:-22px;top:-22px;width:40px;height:40px;border:2px solid #ff3b7f;border-radius:50%;box-shadow:0 0 0 1px #000','',ret);
el('div','position:absolute;left:-34px;top:-1px;width:68px;height:2px;background:#ff3b7f','',ret);
el('div','position:absolute;left:-1px;top:-34px;width:2px;height:68px;background:#ff3b7f','',ret);
const say=el('div','position:absolute;left:50%;bottom:14px;transform:translateX(-50%);display:none;pointer-events:none;padding:6px 14px;white-space:pre;text-align:center;'+CARD,'',stage);
const stall=el('div','position:absolute;left:8px;top:8px;display:none;pointer-events:none;padding:4px 10px;color:#ffd479;'+CARD,'映像の更新が止まっています',stage);
const panel=el('div','position:absolute;right:52px;top:6px;width:290px;display:none;padding:12px 14px;box-sizing:border-box;'+CARD,'',stage);
const BTN='position:absolute;right:0;width:44px;height:44px;padding:0;font-size:20px;'+CARD+'color:#fff;';
const quit=el('button',BTN+'top:6px','×',stage),menu=el('button',BTN+'top:56px','≡',stage);
quit.title='終了';menu.title='情報';
el('div','font-weight:700',o.tag,panel);
const info=el('div','white-space:pre-line','',panel);
el('div','color:#aeb9c6;font-size:13px;margin-top:6px',o.note,panel);
let f=null,key='',ox=0,oy=0,shown=false,good=0,checked=-1e9,drawn=null,seen=null,seenAt=0,g=null,raf=0,closed=false,sayAt=0;
const set=(e,v)=>{if(e.textContent!==v)e.textContent=v};
const vis=(e,on)=>{const v=on?'block':'none';if(e.style.display!==v)e.style.display=v};
const blank=why=>{
if(shown){shown=false;canvas.style.visibility='hidden';ctx.setTransform(1,0,0,1,0,0);ctx.clearRect(0,0,canvas.width,canvas.height)}
drawn=null;g=null;vis(ret,false);vis(say,false);vis(stall,false);vis(msg,true);set(msg,why)
};
const layout=()=>{
const vv=w.visualViewport,z=vv?vv.scale:1,vw=vv?vv.width:w.innerWidth,vh=vv?vv.height:w.innerHeight,k=(w.devicePixelRatio||1)*z;
ox=vv?vv.offsetLeft:0;oy=vv?vv.offsetTop:0;
const next=[vw,vh,k,ox,oy].join();
if(next===key)return false;
key=next;f=fit(vw,vh,k);g=null;vis(ret,false);
Object.assign(stage.style,{left:ox+'px',top:oy+'px',width:vw+'px',height:vh+'px'});
canvas.width=f.w;canvas.height=f.h;
Object.assign(canvas.style,{left:f.left/k+'px',top:f.top/k+'px',width:f.w/k+'px',height:f.h/k+'px'});
set(info,(f.s===1?'表示: 等倍（1440×1976）':'表示: 縮小 '+(f.s*100).toFixed(1)+'%（'+f.w+'×'+f.h+'）')+'\n伝送: 2560×1440・左回り90°で復元');
return true
};
const marker=()=>{
pctx.drawImage(o.src.image(),RX,RY,RW,RH,0,0,RW,RH);
return verify(pctx.getImageData(0,0,RW,RH).data)
};
const tick=()=>{
if(closed)return;
raf=w.requestAnimationFrame(tick);
if(!frame.isConnected)return close();
const moved=layout(),now=w.performance.now();
let why=o.src.problem();
if(closed)return;
if(!why){const s=o.src.size();if(s.w!==TW||s.h!==TH)why='映像が '+s.w+'×'+s.h+' です。\n2560×1440 のときだけ表示します。'}
if(why){good=0;return blank(why)}
try{
if(now-checked>=CHECK_MS){checked=now;good=marker()?good+1:0}
if(!good)return blank('デモ信号のカラーバーを確認できません。\nMac側のデモが終了したか、別の画面です。');
if(good<NEED)return blank('デモ信号を確認中…');
const ver=o.src.version();
if(ver!==seen){seen=ver;seenAt=now}
if(!shown||moved||ver!==drawn){paint(ctx,o.src.image(),f);drawn=ver}
if(!shown){shown=true;canvas.style.visibility='visible';vis(msg,false)}
vis(stall,!!o.src.live&&now-seenAt>STALL_MS);
if(now-sayAt>2500&&!g){vis(say,false);vis(ret,false)}
}catch(e){good=0;blank('映像を読み取れません（'+(e&&e.name||'エラー')+'）。')}
};
const at=e=>pick(f,e.clientX-ox,e.clientY-oy);
const report=(type,a,b,dy)=>{
const p=toPhysical(a.u,a.v),q=toPhysical(b.u,b.v),c=unpick(f,b.u,b.v),xy=n=>'('+n.x+', '+n.y+')';
ret.style.left=c.cx+'px';ret.style.top=c.cy+'px';vis(ret,true);vis(say,true);sayAt=w.performance.now();
const s=g&&g.drag?toPhysical(g.start.u,g.start.v):p;
set(say,(type==='tap'?'タップ':type==='drag'?'スワイプ':'ホイール')+' 縦画面 ('+b.u+', '+b.v+')\n伝送座標 '+(type==='drag'?xy(s)+' → ':'')+xy(q)+(o.src.live?'　※送信なし':''));
if(o.gesture)o.gesture({type,from:p,to:q,dy:dy||0})
};
canvas.addEventListener('pointerdown',e=>{
if(!shown||g||e.isPrimary===false||e.button>0)return;
const p=at(e);if(!p.inside)return;
g={id:e.pointerId,start:p,last:p,cx:e.clientX,cy:e.clientY,drag:false};
try{canvas.setPointerCapture(e.pointerId)}catch(_){}
});
canvas.addEventListener('pointermove',e=>{
if(!g||e.pointerId!==g.id)return;
if(!g.drag&&Math.hypot(e.clientX-g.cx,e.clientY-g.cy)<8)return;
const p=at(e),a=g.last;g.drag=true;g.last=p;report('drag',a,p)
});
canvas.addEventListener('pointerup',e=>{
if(!g||e.pointerId!==g.id)return;
const d=g;g=null;if(!d.drag)report('tap',d.start,d.start)
});
canvas.addEventListener('pointercancel',e=>{if(g&&e.pointerId===g.id)g=null});
canvas.addEventListener('wheel',e=>{
e.preventDefault();const p=at(e);
if(shown&&p.inside)report('wheel',p,p,e.deltaY*(e.deltaMode===1?16:1)*f.k/f.h*PH)
},{passive:false});
for(const n of['touchmove','gesturestart','contextmenu'])fd.addEventListener(n,e=>e.preventDefault(),{passive:false});
fd.addEventListener('keydown',e=>{if(e.key==='Escape')close()});
// If focus ever falls back to the page, swallow the key there and take focus again.
const guard=e=>{e.stopImmediatePropagation();fw.focus()},refocus=()=>fw.focus(),KEYS=['keydown','keypress','keyup'];
KEYS.forEach(n=>w.addEventListener(n,guard,true));
w.addEventListener('focus',refocus);
const hide=()=>{if(w.document.hidden&&!closed){good=0;blank('デモ信号を確認中…')}};
w.document.addEventListener('visibilitychange',hide);
const close=()=>{
if(closed)return;
closed=true;w.cancelAnimationFrame(raf);
KEYS.forEach(n=>w.removeEventListener(n,guard,true));
w.removeEventListener('focus',refocus);w.document.removeEventListener('visibilitychange',hide);
canvas.width=canvas.height=probe.width=probe.height=0;
frame.remove();if(o.closed)o.closed()
};
quit.addEventListener('click',close);
menu.addEventListener('click',()=>vis(panel,panel.style.display==='none'));
for(const[label,fn]of o.actions||[])el('button','display:block;width:100%;min-height:44px;margin-top:8px;'+FONT+CARD,label,panel).addEventListener('click',fn);
fw.focus();blank('デモ信号を確認中…');tick();
return{close,state:()=>({shown,fit:f,message:msg.textContent,say:say.textContent}),canvas,frame}
};
return{TW,TH,PW,PH,X0,MX,MY,MW,MH,RX,RY,RW,RH,COLORS,toPhysical,toPortrait,fit,pick,unpick,paint,verify,open}
})();
