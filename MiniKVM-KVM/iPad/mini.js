// ==UserScript==
// @name         MiniKVM for Comet Pro
// @match        https://comet.example.invalid/*
// @match        https://comet-alt.example.invalid/*
// @run-at       document-end
// @grant        none
// ==/UserScript==
(()=>{
'use strict';
if(!['https://comet.example.invalid','https://comet-alt.example.invalid'].includes(location.origin))return 'Wrong origin';
const q=s=>document.querySelector(s),clamp=(v,a,b)=>Math.max(a,Math.min(v,b)),sleep=n=>new Promise(r=>setTimeout(r,n));
let tries=0;
function start(){
 if(window.__miniKVM)return;
 const src=q('#stream-box video')||q('.stream-window-inited video'),sink=q('#video-wrapper'),box=sink?.closest('#stream-box');
 if(!src?.srcObject||!box){if(++tries<120)setTimeout(start,500);return}
 const host=document.createElement('div');host.id='mini-kvm-ui';
 host.style.cssText='position:fixed;inset:0;z-index:2147483646;isolation:isolate;touch-action:none';
 const root=host.attachShadow({mode:'open'}),$=s=>root.querySelector(s);
 const icons={
  expand:'M3 9V3h6m6 0h6v6m0 6v6h-6m-6 0H3v-6',shrink:'M9 3v6H3m18 0h-6V3m0 18v-6h6M3 15h6v6',
  mic:'M9 5a3 3 0 0 1 6 0v6a3 3 0 0 1-6 0z M5 10a7 7 0 0 0 14 0 M12 17v5 M8 22h8',
  stop:'M6 6h12v12H6z',
  cross:'M12 2v5m0 10v5M2 12h5m10 0h5 M4 12a8 8 0 1 0 16 0a8 8 0 1 0-16 0 M11 12h2',
  crop:'M3 8V3h5 M16 3h5v5 M21 16v5h-5 M8 21H3v-5 M7 7h10v10H7z',
  keyboard:'M2 5h20v14H2z M5 9h1m3 0h1m3 0h1m3 0h1 M5 12h1m3 0h1m3 0h1m3 0h1 M8 15h8',
  more:'M4 12h1 M11 12h1 M18 12h1',
  back:'M9 5l-7 7 7 7 M3 12h13q6 0 5-6',
  reset:'M4 9V3m0 6h6 M4 9a9 9 0 1 1 0 7',
  right:'M5 12h14 M13 6l6 6-6 6',close:'M6 6l12 12M18 6L6 18',
  send:'M12 20V4 M5 11l7-7 7 7'
 };
 const icon=k=>'<svg viewBox="0 0 24 24"><path d="'+icons[k]+'"/></svg>';
 const b=(id,text,ic='',aria=text)=>'<button id="'+id+'" aria-label="'+aria+'">'+(ic?icon(ic):'')+text+'</button>';
 root.innerHTML=`<style>
 *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
 main{height:100%;background:#080b10;color:#edf4f9;font:500 15px -apple-system,sans-serif;display:flex;flex-direction:column;touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none;padding:env(safe-area-inset-top) env(safe-area-inset-right) env(safe-area-inset-bottom) env(safe-area-inset-left)}
 svg{fill:none;stroke:currentColor;stroke-width:1.9;stroke-linecap:round;stroke-linejoin:round;width:21px;height:21px}
 [hidden]{display:none!important}
 #stage{position:relative;flex:1;overflow:hidden;min-height:0;touch-action:none}
 #surface{position:absolute;overflow:hidden;touch-action:none;cursor:default}
 video{position:absolute;display:block;max-width:none;max-height:none;object-fit:fill;pointer-events:none}
 #lens{position:absolute;left:6px;pointer-events:none;border-radius:13px;box-shadow:0 0 0 2px #65e8d4,0 7px 32px #000c;filter:brightness(1.25) contrast(1.06)}
 #surface video{filter:none}
 #shade{position:absolute;inset:0;z-index:10;display:grid;place-items:center;background:rgba(0,0,0,.96);color:#63696d;font-size:15px;width:100%;height:100%;border-radius:0}
 #read,#smaller,#larger{background:#243243;font-size:17px}#read[aria-pressed=true]{color:#72f2d9;background:#193936}
 @media(max-width:610px){#tools .brand{display:none}#tools{justify-content:space-around}}
 #frame{position:absolute;touch-action:none;border:2px solid #61f3d6;box-shadow:0 0 0 5000px #020814ad;cursor:move}
 i{position:absolute;display:grid;place-items:center;width:48px;height:48px;transform:translate(-50%,-50%);touch-action:none}
 i:after{content:"";width:16px;height:16px;background:#fff;border:2px solid #12ac97;border-radius:50%;box-shadow:0 1px 5px #0007}
 #fit{position:absolute;top:9px;left:50%;transform:translateX(-50%);background:#052621df;color:white;border-radius:12px;font:600 12px ui-monospace,monospace;padding:5px 9px;white-space:nowrap;pointer-events:none}
 #hint,#toast{position:absolute;bottom:16px;left:50%;transform:translateX(-50%);max-width:96%;padding:10px 16px;background:#141d2af2;border-radius:12px;color:#fff;text-align:center;pointer-events:none;font-size:14px;width:max-content}
 #toast{z-index:8;bottom:62px}
 #tools,#editbar,#entry,.row,button,.brand{display:flex;align-items:center;gap:7px}
 #tools,#editbar,#entry{padding:3px 9px;background:#121922;border-top:1px solid #283646}
 .brand{font-size:15px;font-weight:700;letter-spacing:-.4px;margin:0 auto 0 6px}
 .brand:before{content:"";width:7px;height:7px;border-radius:50%;background:#5fe3c6}
 #lost{position:absolute;left:50%;top:7%;transform:translateX(-50%);background:#402120;color:#ffe6d6;padding:14px 18px;border:1px solid #feac74;box-shadow:0 6px 16px #0008;max-width:94%;white-space:normal;z-index:9}
 .offline:before{background:#ff9566}
 button{min-width:44px;min-height:44px;justify-content:center;border:0;border-radius:10px;color:#dce6f0;background:transparent;font:600 14px -apple-system,sans-serif;padding:0 12px;touch-action:manipulation;cursor:pointer;white-space:nowrap}
 button:active{background:#3e5268}button:disabled{opacity:.4}#ok,#send{background:#62e0c5;color:#082b25}#keyboard,#edit{background:#233041}
 #ok,#cancel{margin-left:auto}#editbar{flex-wrap:nowrap;justify-content:flex-start;overflow-x:auto;overflow-y:hidden;min-width:0;max-width:100%}#editbar>*{flex:none;white-space:nowrap}
 #options{position:absolute;bottom:58px;right:10px;border:1px solid #3c4858;background:#192433;box-shadow:0 12px 40px #0008;border-radius:18px;padding:16px;width:300px;max-height:80%;overflow:auto;touch-action:pan-y}
 label{display:flex;align-items:center;justify-content:space-between;min-height:46px}input{accent-color:#55d9bf;touch-action:auto}
 p{color:#becadc;line-height:1.55;font-size:13px;margin:8px 0}
 #exit{width:100%;border-top:1px solid #405063;margin-top:12px}
 #entry{flex-wrap:wrap;padding:6px 10px}
 #draft{background:#fff;color:#121922;padding:10px 12px;min-height:44px;flex:1;min-width:100px;font:17px -apple-system,sans-serif;border:0;border-radius:10px;touch-action:auto;user-select:text;-webkit-user-select:text;-webkit-touch-callout:default}
 .row{width:100%;overflow:auto;touch-action:pan-x}
 .row button{background:#253344;min-height:39px}
 #kbdclose{position:sticky;right:0;margin-left:auto;box-shadow:-4px 0 6px #121922}
 #focuspoint{position:absolute;width:23px;height:23px;transform:translate(-50%,-50%);border:2px solid #00c8a4;box-shadow:0 0 0 1px #1236;border-radius:50%;pointer-events:none}
 @media(max-width:580px){.brand{font-size:12px}button{padding:0 7px;font-size:13px}#tools{gap:3px;padding:3px}#editbar{gap:2px}#ok,#cancel{margin:0}}
 #mic{background:#253344}#mic[aria-pressed=true],#halt{background:#963c39;color:white}
 #draft{resize:none;line-height:23px;max-height:116px}
 #unicodeSetup,#deskSetup{width:100%;padding:8px 12px;background:#213348;border-radius:10px}
 #unicodeSetup p,#deskSetup p{font-size:15px;margin:2px 0 7px;color:white}
 #unicodeOK,#deskConfirm,#deskSend{color:#082b25;background:#62e0c5}#deskSend{font-weight:700;min-width:64px}#deskPaste{min-width:48px}#entry.busy .row,#entry.busy #mic,#deskSetup:not([hidden])~#send{pointer-events:none;opacity:.45}
 #reveal{position:absolute;z-index:7;top:50%;right:max(2px,env(safe-area-inset-right));transform:translateY(-50%);width:44px;height:48px;min-width:0;padding:0;justify-content:center;border-radius:12px;background:#12213199;border:1px solid #ffffff38;color:#fff}
 
 #tools{flex-shrink:0}#tools button{padding:0 9px}main.wide .brand{display:none}main.wide #tools{justify-content:space-between}
 #nativeScreen{background:#284256;width:100%}
 #stage,#surface{overscroll-behavior:none}
 #stage{background:#070a0e}main.wide{padding:0}
 main.wide #tools{padding-bottom:env(safe-area-inset-bottom)}
 @media(max-width:730px){#tools .brand{display:none}#tools{justify-content:space-between;gap:2px}}
 @media(max-width:625px){#tools{overflow-x:auto;touch-action:pan-x}#tools button{padding:0 6px}}
 </style><main>
 <div id="stage"><div id="surface"><video muted playsinline autoplay></video><div id="frame" hidden><div id="fit"></div>${['nw','ne','sw','se'].map(k=>'<i data-h="'+k+'" style="left:'+(k[1]==='e'?100:0)+'%;top:'+(k[0]==='s'?100:0)+'%"></i>').join('')}</div><div id="focuspoint" hidden></div></div>
 ${b('reveal','','more','操作バーを表示')}
 <canvas id="lens"  hidden></canvas><div id="hint" hidden>枠の中をドラッグして移動 ・ 四隅でサイズ変更</div></div>
 <div id="tools"><div class="brand">MiniKVM</div>${b('expand','','expand','全画面')+b('homePointer','','cross','ポインタを中央へ')+b('read','本文')+b('smaller','−','','縮小')+b('larger','＋','','拡大')+b('edit','範囲','crop')}${b('keyboard','文字入力','keyboard')}${b('more','','more','設定')+b('tuck','隠す')}</div>
 <div id="editbar" hidden>${b('pad','Pad')+b('half','左半分')+b('left','左側')+b('center','中央')+b('right','右側')+b('full','全体')+b('cancel','取消')+b('ok','ここに固定')}</div>
 <div id="entry" hidden>
 <div id="unicodeSetup" hidden><p>接続先Macで「Unicode Hex Input」を選び、入力先にカーソルを置いてください。別の入力ソースだと文字が化けます。</p><div class="row">${b('unicodeOK','選択済み・転送')+b('unicodeCancel','戻る')}</div></div>
 <div id="deskSetup" hidden><p>Macの映像でMiniKVM Deskが「受信待ち」で前面か確認してください。送出は約<span id="deskEst"></span>秒、その間に触れると誤入力になります。</p><div class="row">${b('deskConfirm','確認済み・送信')+b('deskCancel','戻る')}</div></div>
 <div class="row">${b('deskSend','Macへ')+b('deskPaste','⌘V','','Macへ⌘Vを送る')+b('ime','日 / 英')+b('space','空白')}${['Esc','Tab','←','→','↑','↓','⌫','Enter'].map((s,i)=>b('key'+i,s)).join('')}${b('copyText','コピー')+b('kbdclose','閉じる')}</div>
 ${b('mic','','mic','日本語の音声入力')}<textarea id="draft" rows="1" lang="ja" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="入力・音声入力して転送" aria-label="転送する文章"></textarea>${b('send','従来','send','従来方式で転送')}<button id="halt" hidden>停止</button></div>
 <aside id="options" hidden>${b('fitMode','全体を収める')}<label>スクロール速度<input type="range" id="speed" min="1" max="5"></label>
 <label>慣性スクロール<input type="checkbox" id="inertia" checked></label>
 <p>接続先での急加速を抑えるため、純正の Session Settings → Mouse → Scroll Rate は 1 で使用します。</p>
 <label>方向を反転<input type="checkbox" id="reverse"></label>
 <div id="nativeOption">${b('nativeScreen','Safariの全画面を使う','expand')}
 <p>下スワイプで解除される場合があります。通常の四隅ボタンはSafariの表示領域だけを広げます。</p></div>
 <p>照準ボタンでマウスを表示範囲の中央に移動します。クリックは送りません。</p>
 <p>タップでクリック、上下スワイプでスクロール。長押しして動かすとドラッグ、2本指タップで右クリック。2本指を滑らせると、指の間を拡大します。範囲は変更するまで固定されます。</p>
 <label>かなもMacにそのまま入力<input type="checkbox" id="hexEnabled" checked></label>
 <p>漢字・かなは接続先の Unicode Hex Input で入力。「かなも」をオフにすると従来の読み転送も使えます。音声はマイクボタンか、キーボードの地球儀からAqua Voiceを選択。転送前に文章を確認してください。</p>
 ${b('night','画面を暗くする')}${b('exit','純正画面に戻る','right')}</aside>
 <div id="toast" role="status" hidden></div>
 <button id="lost" hidden>映像が切断されました。入力停止中 ・ 純正画面で再接続</button>
 <button id="shade" hidden>タップで明るく戻す</button></main>`;
 document.body.append(host);
 const stage=$('#stage'),pad=$('#surface'),vid=$('video'),frame=$('#frame'),draft=$('#draft'),entry=$('#entry'),opts=$('#options');
 const key='akapenPad.view1.'+src.videoWidth+'x'+src.videoHeight;
 const store=(k,v)=>{try{localStorage.setItem(k,JSON.stringify(v))}catch{}};
 const read=k=>{try{return JSON.parse(localStorage.getItem(k))}catch{return null}};
 const all={x:0,y:0,w:1,h:1};
 const preset={half:{x:0,y:0,w:.5,h:1},left:{x:.041,y:.018,w:.491,h:.981},right:{x:.533,y:0,w:.467,h:1},center:{x:.27,y:0,w:.46,h:1},full:all,pad:{x:768/2560,y:31/1440,w:1024/2560,h:1378/1440}};
 const valid=c=>c&&[c.x,c.y,c.w,c.h].every(Number.isFinite)&&c.x>=0&&c.y>=0&&c.w>.04&&c.h>.04&&c.x+c.w<=1.0001&&c.y+c.h<=1.0001;
 const saved=read(key),viewKey=key+'.reading3';
 // Fixed body bounds for the left Chrome window on this 2560x1440 desktop.
 const body={x:.168,y:.118,w:.358,h:.79};
 const initial=valid(saved)?saved:(src.videoWidth===2560&&src.videoHeight===1440?preset.pad:preset.half);
 const calibrated=src.videoWidth===2560&&src.videoHeight===1440;
 let previousCrop=initial,reading=false;
 $('#read').hidden=!calibrated;
 const shade=$('#shade');
 function dim(value){cancel();opts.hidden=true;shade.hidden=!value;return !shade.hidden}
 $('#night').onclick=()=>dim(true);shade.onclick=()=>dim(false);
 for(const id of ['inertia']){
   const el=$('#'+id);el.checked=read('miniKVM.'+id)!==false;
   el.onchange=()=>store('miniKVM.'+id,el.checked);
 }
 function syncView(){
   $('#read').textContent=reading?'枠に戻る':'本文';
   $('#read').setAttribute('aria-pressed',String(reading));
 }
 $('#read').onclick=()=>{
   cancel();restoreCrop();opts.hidden=true;reading=!reading;store(viewKey,reading);
   crop=reading?body:previousCrop;syncView();layout();keepVisible()
 };
 function zoom(factor){
   cancel();opts.hidden=true;
   restoreCrop();const w=clamp(crop.w*factor,.12,1),h=clamp(crop.h*factor,.12,1);
   crop={x:clamp(crop.x+(crop.w-w)/2,0,1-w),y:clamp(crop.y+(crop.h-h)/2,0,1-h),w,h};
   layout();keepVisible();toast('表示幅 '+Math.round(w*src.videoWidth)+' px ・ 位置は固定')
 }
 $('#smaller').onclick=()=>zoom(1.2);$('#larger').onclick=()=>zoom(1/1.2);
 syncView();
 let crop=reading?body:initial,temp=null,closed=false,g=null,hold,down=false,releaseTimer,toastTimer,markTimer,scrollTimer,pos,writing=false,sending=false,deskHeld=[];
 const stats={coasts:0,brakes:0,touches:0,clicks:0,wheel:0,drag:0,keys:0,transfers:0,intervalMs:0};
 $('#speed').value=read('miniKVM.speed')||3;$('#reverse').checked=!!read('miniKVM.reverse');
 $('#speed').oninput=e=>store('miniKVM.speed',Number(e.target.value));$('#reverse').onchange=e=>store('miniKVM.reverse',e.target.checked);
 function toast(text){const t=$('#toast');t.textContent=text;t.hidden=false;clearTimeout(toastTimer);toastTimer=setTimeout(()=>t.hidden=true,2300)}
 function connectionLost(){
   const retry=q('button.refresh-btn');
   return !!(retry&&retry.getClientRects().length)||!!vid.srcObject&&!vid.srcObject.active
 }
 $('#lost').onclick=()=>{
   if(draft.value||writing){toast('下書きを確認して入力欄を閉じてください');return}
   if(connectionLost())close()
 };
 function ready(){return !closed&&!connectionLost()&&sink.isConnected&&src.isConnected&&src.srcObject===vid.srcObject&&!!vid.srcObject&&vid.readyState>=2&&!vid.paused}
 function drawFrame(){
   if(!temp)return;
   Object.assign(frame.style,{left:temp.x*100+'%',top:temp.y*100+'%',width:temp.w*100+'%',height:temp.h*100+'%'});
   $('#fit').textContent=Math.round(temp.w*src.videoWidth)+' × '+Math.round(temp.h*src.videoHeight);
 }
 // Keep ordinary swipes out of iPadOS's native fullscreen dismissal gesture.
 const main=$('main'),expand=$('#expand'),isFull=()=>[document.fullscreenElement,document.webkitFullscreenElement].includes(host);
 let immersive=false,fill=true,normalCrop=null,ownedFull=false,explicitExit=false;
 function updateScreen(){
   if(closed)return;
   const active=isFull()||immersive;
   main.classList.toggle('wide',active);
   $('#reveal').hidden=!active||!!temp||writing||!$('#tools').hidden;
   $('#fitMode').hidden=!active;
   $('#fitMode').textContent=fill?'全体を収める':'画面を満たす';
   $('#tuck').hidden=!active;
   $('#nativeOption').hidden=isFull()||!(host.requestFullscreen||host.webkitRequestFullscreen);
   expand.setAttribute('aria-label',active?'拡大表示を終了':'表示領域いっぱいに広げる');
   expand.innerHTML=icon(active?'shrink':'expand');
   viewport()
 }
 function wideView(active){
   immersive=active;
   opts.hidden=true;
   if(!writing&&!temp)$('#tools').hidden=active||isFull();
   updateScreen()
 }
 function onFullChange(){
   if(closed)return;
   if(isFull()){
     ownedFull=true;explicitExit=false;wideView(false)
   }else if(ownedFull){
     // If Safari ends fullscreen, keep the app expanded. Never force reentry.
     ownedFull=false;cancel();wideView(!explicitExit);explicitExit=false
   }
 }
 for(const name of ['fullscreenchange','webkitfullscreenchange'])document.addEventListener(name,onFullChange);
 expand.onclick=async()=>{
   cancel();opts.hidden=true;
   if(!isFull()){wideView(!immersive);return}
   explicitExit=true;
   try{
     await (document.exitFullscreen||document.webkitExitFullscreen).call(document);
     if(!isFull())onFullChange()
   }catch{explicitExit=false;toast('Safariの全画面を終了してください')}
 };
 $('#nativeScreen').onclick=async()=>{
   cancel();opts.hidden=true;
   const request=host.requestFullscreen||host.webkitRequestFullscreen;
   try{
     if(!request)throw Error();
     await request.call(host,{navigationUI:'hide'});
     if(isFull())onFullChange()
   }catch{
     wideView(true);
     toast('操作バーを隠しました。Safariのページメニューからツールバーも非表示にできます')
   }
 };
 // Finger movement over an overlay is never a request to toggle the view.
 for(const el of [expand,$('#fitMode'),$('#reveal'),$('#tuck'),$('#nativeScreen')]){
   let origin=null,dragged=false;
   el.addEventListener('touchstart',e=>{origin=e.touches[0];dragged=e.touches.length!==1},{passive:true});
   el.addEventListener('touchmove',e=>{
     const t=e.touches[0];
     if(!origin||!t||Math.hypot(t.clientX-origin.clientX,t.clientY-origin.clientY)>6)dragged=true
   },{passive:true});
   el.addEventListener('touchend',e=>{if(dragged&&e.cancelable)e.preventDefault();origin=null},{passive:false});
   el.addEventListener('click',e=>{if(dragged&&e.detail){dragged=false;e.preventDefault();e.stopImmediatePropagation()}},true)
 }
 $('#tuck').onclick=()=>{cancel();$('#tools').hidden=true;opts.hidden=true;updateScreen()};
 $('#reveal').onclick=()=>{cancel();$('#tools').hidden=false;updateScreen()};
 $('#fitMode').onclick=()=>{cancel();fill=!fill;opts.hidden=true;$('#tools').hidden=true;updateScreen();keepVisible()};
 function displayCrop(W,H,a){
   // Recompute from the saved frame each time to prevent drift across resizes.
   if(normalCrop){crop=normalCrop;normalCrop=null}
   if(!(isFull()||immersive)||!fill||temp||writing||!W||!H)return;
   normalCrop=crop;
   const w=Math.min(crop.w,crop.h*W/(H*a)),h=Math.min(crop.h,crop.w*H*a/W);
   if(w>.04&&h>.04)crop={x:crop.x+(crop.w-w)/2,y:crop.y+(crop.h-h)/2,w,h}
 }
 function restoreCrop(){if(normalCrop){crop=normalCrop;normalCrop=null}}
 function layout(){
   const a=src.videoWidth/src.videoHeight||16/9;
   const margin=temp?20:0,W=stage.clientWidth,H=stage.clientHeight;
   displayCrop(W,H,a);const v=temp?all:crop;
   const scale=Math.min((W-margin*2)/(a*v.w),(H-margin*2)/v.h);
   const w=scale*a,h=scale;
   Object.assign(pad.style,{left:(W-w*v.w)/2+'px',top:(H-h*v.h)/2+'px',width:w*v.w+'px',height:h*v.h+'px',overflow:temp?'visible':'hidden'});
   Object.assign(vid.style,{width:w+'px',height:h+'px',left:-v.x*w+'px',top:-v.y*h+'px'});
   drawFrame();
 }
 function viewport(){
   if(g||down||scrollTimer||pos)cancel();
   const vv=window.visualViewport;
   if(vv){Object.assign(host.style,{top:vv.offsetTop+'px',left:vv.offsetLeft+'px',width:vv.width+'px',height:vv.height+'px',bottom:'auto',right:'auto'})}
   layout();
 }
 function point(t){const r=pad.getBoundingClientRect();return {x:(t.clientX-r.left)/r.width,y:(t.clientY-r.top)/r.height}}
 // The receiver rounds (event.clientX - target.left) to a whole pixel, then
 // removes the video bars. Clip in that integer grid, not just in touch space.
 function axis(p,lo,span,view,extent,origin){
   const size=Math.round(extent),bar=Math.round((view-extent)/2);
   const first=Math.ceil(lo*size)+1,last=Math.floor((lo+span)*size)-1;
   if(!Number.isFinite(p+lo+span+view+extent+origin)||size<4||last<first)return null;
   const i=clamp(Math.round((lo+span*clamp(p,0,1))*size),first,last);
   // A half-pixel DOM origin must round back to exactly i even on integer MouseEvents.
   return {client:Math.ceil(origin-.5)+bar+i,unit:i/size}
 }
 function project(p){
   const r=sink.getBoundingClientRect(),W=src.offsetWidth,H=src.offsetHeight;
   if(!W||!H||!r.width||!r.height||!valid(crop)||temp)return null;
   const s=Math.min(W/src.videoWidth,H/src.videoHeight);
   const x=axis(p.x,crop.x,crop.w,W,src.videoWidth*s,r.left);
   const y=axis(p.y,crop.y,crop.h,H,src.videoHeight*s,r.top);
   return x&&y?{clientX:x.client,clientY:y.client,x:x.unit,y:y.unit}:null
 }
 function local(a){return {x:(a.x-crop.x)/crop.w,y:(a.y-crop.y)/crop.h}}
 function inside(p){return p.x>=0&&p.y>=0&&p.x<=1&&p.y<=1}
 let lastPointer=null;
 function homePointer(){
   cancel();opts.hidden=true;
   if(!ready()||temp||writing)return;
   const p={x:.5,y:.5};arm();if(move(p))mark(local(lastPointer))
 }
 $('#homePointer').onclick=homePointer;
 function keepVisible(){
   $('#focuspoint').hidden=true;
   if(lastPointer&&!inside(local(lastPointer)))homePointer()
 }
 function arm(){
   box.dispatchEvent(new MouseEvent('mouseenter',{view:window,bubbles:false}));
   if(!writing&&document.activeElement!==box)box.focus({preventScroll:true});
 }
 function mouse(type,button=0){
   sink.dispatchEvent(new MouseEvent(type,{...pos,button,buttons:type==='mousedown'?(button===2?2:1):type==='mousemove'&&down?1:0,bubbles:true,cancelable:true,view:window}));
 }
 function move(p){
   const a=project(p);
   if(!a){cancel();toast('映像の表示位置を確認できません');return false}
   lastPointer={x:a.x,y:a.y};pos={clientX:a.clientX,clientY:a.clientY};
   mouse('mousemove');return true
 }
 function release(){clearTimeout(hold);clearTimeout(releaseTimer);if(down){mouse('mouseup');down=false}}
 function cancel(){release();stopScroll();lens.hidden=true;g=null;pos=null}
 function mark(p){
   const el=$('#focuspoint');el.hidden=false;el.style.left=p.x*100+'%';el.style.top=p.y*100+'%';
   clearTimeout(markTimer);markTimer=setTimeout(()=>el.hidden=true,320);
 }
 // At Scroll Rate 1 the Mac accelerates smoothly if the wheel cadence is
 // stable. Missing a pulse resets that acceleration. Never bank skipped ticks.
 let speed=0,lastMove=0,lastTick=-Infinity,coast=0,steps=0,direction=0;
 let gain=1,deadline=0,tailEnd=0,released=false,lastDirection=0,travel=0,reverseTravel=0;
 function stopScroll(){
   clearTimeout(scrollTimer);
   scrollTimer=speed=coast=steps=direction=deadline=tailEnd=travel=reverseTravel=0;
   released=false
 }
 function spacing(){
   // Source pixels per millisecond -> pulse interval, calibrated on the
   // connected Mac. The first few pulses ramp up before the steady cadence.
   const rate=Math.abs(speed);
   const curve=[[0,147],[.11,134],[.24,121],[.34,116],[.5,110],[.85,101],[1.25,90],[2,72],[3.3,64]];
   let ms=64;
   for(let i=1;i<curve.length;i++){
     const [b,t]=curve[i],[a,s]=curve[i-1];
     if(rate<=b){ms=s+(t-s)*(rate-a)/(b-a);break}
   }
   const ramp=clamp((5-steps)/2,0,1);
   return Math.max(64,ms-ramp*clamp(rate*28,0,20))
 }
 function queueTick(){
   const now=performance.now();
   if(released&&deadline>tailEnd){stopScroll();return}
   scrollTimer=setTimeout(advance,Math.max(0,deadline-now))
 }
 function advance(){
   scrollTimer=0;
   const now=performance.now(),age=now-lastTick;
   if(!ready()||document.hidden||temp||!pos||now-deadline>115||
       (released?now>tailEnd+4:now-lastMove>90)){stopScroll();return}
   if(age<57){deadline=lastTick+58;queueTick();return}
   if(coast){
     speed*=Math.exp(-clamp(now-coast,0,150)/190);coast=now
   }
   const sign=$('#reverse').checked?-direction:direction;
   sink.dispatchEvent(new WheelEvent('wheel',{...pos,view:window,bubbles:true,cancelable:true,deltaY:sign*100,deltaMode:0}));
   stats.wheel++;stats.intervalMs=steps?Math.round(age):0;
   lastTick=now;lastDirection=direction;steps++;
   // Correct small timer errors; abandon old deadlines following a stall.
   deadline=now+spacing()-clamp(now-deadline,-3,4);
   queueTick()
 }
 function wheel(dy){
   if(!dy)return;
   const now=performance.now(),dt=clamp(now-lastMove,6,95);
   // Ignore sub-point bounce without losing a genuine slow reversal.
   if(direction*dy<0){
     reverseTravel+=dy;
     if(Math.abs(reverseTravel)<2.5)return;
     dy=reverseTravel
   }
   reverseTravel=0;
   if(!direction||direction*dy<0){
     clearTimeout(scrollTimer);coast=0;travel=0;
     gain=clamp(src.videoHeight*crop.h/pad.clientHeight,.55,4)*[.55,.75,1,1.32,1.68][Number($('#speed').value)-1];
     direction=Math.sign(dy);speed=clamp(dy*gain/dt,-3.3,3.3);
     steps=now-lastTick<150&&direction===lastDirection?3:0;
     deadline=Math.max(lastTick+60,now+14);
     queueTick()
   }else{
     speed=clamp(speed+(dy*gain/dt-speed)*(1-Math.exp(-dt/63)),-3.3,3.3)
   }
   travel+=Math.abs(dy);lastMove=now
 }
 function glide(){
   if(!direction)return;
   if(reverseTravel){stopScroll();return}
   const now=performance.now();
   if(now-lastMove>70){stopScroll();return}
   released=true;
   const velocity=Math.abs(speed)/gain;
   if($('#inertia').checked&&velocity>.72&&travel>36){
     coast=now;tailEnd=now+clamp(velocity*145,120,270);stats.coasts++
   }else{
     tailEnd=now+clamp(velocity*142,24,85)
   }
   if(deadline>tailEnd)stopScroll()
 }
 function editMove(p){
   const c=g.rect,k=g.handle,dx=p.x-g.p.x,dy=p.y-g.p.y;
   if(!k){temp={...c,x:clamp(c.x+dx,0,1-c.w),y:clamp(c.y+dy,0,1-c.h)}}
   else{
    const l=k[1]==='w'?clamp(p.x,0,c.x+c.w-.12):c.x,r=k[1]==='e'?clamp(p.x,c.x+.12,1):c.x+c.w;
    const t=k[0]==='n'?clamp(p.y,0,c.y+c.h-.12):c.y,b=k[0]==='s'?clamp(p.y,c.y+.12,1):c.y+c.h;
    temp={x:l,y:t,w:r-l,h:b-t};
   }
   drawFrame();
 }
 // A moving two-finger magnifier is local only. It never changes the remote pointer or crop.
 const lens=$('#lens'),lensCtx=lens.getContext('2d',{alpha:false});
 function magnify(p){
   const r=pad.getBoundingClientRect(),area=stage.getBoundingClientRect();
   const w=Math.max(1,area.width-12),h=Math.min(area.height*.35,242),z=2.3;
   const vw=crop.w*vid.videoWidth,vh=crop.h*vid.videoHeight;
   const width=Math.min(vw,w*vw/(r.width*z)),height=Math.min(vh,h*vh/(r.height*z));
   const x=crop.x*vid.videoWidth+clamp(p.x*vw-width/2,0,vw-width);
   const y=crop.y*vid.videoHeight+clamp(p.y*vh-height/2,0,vh-height);
   if(lens.width!==Math.round(w*2)||lens.height!==Math.round(h*2)){
     lens.width=Math.round(w*2);lens.height=Math.round(h*2);
     Object.assign(lens.style,{width:w+'px',height:h+'px'})
   }
   const focus=r.y-area.y+p.y*r.height;
   if(lens.hidden||Math.abs(focus-area.height*.5)>area.height*.09)
     lens.style.top=(focus<area.height/2?area.height-h-6:6)+'px';
   lensCtx.drawImage(vid,x,y,width,height,0,0,lens.width,lens.height);
   lens.hidden=false
 }
 function centerOf(ts){
   const p=point(ts[0]);if(ts.length!==2)return p;
   const b=point(ts[1]);return {x:(p.x+b.x)/2,y:(p.y+b.y)/2}
 }
 function touch(e){
   if(e.cancelable)e.preventDefault();e.stopPropagation();
   const ts=e.touches;
   if(sending||recognition){cancel();return}
   if(!opts.hidden){opts.hidden=true;cancel();return}
   if(e.type==='touchcancel'||ts.length>2||!ready()){cancel();return}
   if(e.type==='touchstart'){
     const ignore=ts.length===2&&(g?.moved||down||temp);
     const braking=!!coast||!!scrollTimer||performance.now()-lastTick<280;if(braking)stats.brakes++;cancel();if(ignore)return;lastMove=performance.now();
     const p=centerOf(ts);if(!temp&&!inside(p))return;stats.touches++;
     g={braking,n:ts.length,p,last:p,moved:false,rect:temp,handle:e.target.dataset.h};
     if(!temp&&ts.length===1&&!writing&&!braking){
       hold=setTimeout(()=>{
        if(!g||g.moved||!ready())return;
        arm();if(!move(p))return;hold=setTimeout(()=>{if(g&&!g.moved&&ready()){mouse('mousedown');down=true;stats.drag++;mark(local(lastPointer))}},45)
       },520);
     }
   }else if(g&&e.type==='touchmove'&&g.n===ts.length){
     const p=centerOf(ts),dx=(p.x-g.p.x)*pad.clientWidth,dy=(p.y-g.p.y)*pad.clientHeight;
     if(!g.moved&&Math.hypot(dx,dy)<7)return;
     clearTimeout(hold);
     if(temp)editMove(p);
     else if(g.n===2)magnify(p);
     else if(down){if(!move(p))return;mark(local(lastPointer))}
     else{
       if(!g.moved){arm();if(!move(g.p))return}
       if(g.n===1)wheel((g.last.y-p.y)*pad.clientHeight)
     }
     g.moved=true;g.last=p;
   }else if(e.type==='touchend'&&g){
     if(!temp&&g.n===1&&g.moved&&!down)glide();
     const end=e.changedTouches?.[0];
     const releasedHere=!end||inside(point(end))&&(g.n===2||Math.hypot((point(end).x-g.p.x)*pad.clientWidth,(point(end).y-g.p.y)*pad.clientHeight)<7);
     const tap=releasedHere&&!temp&&!g.moved&&!down&&!g.braking,p=g.p,button=g.n===2?2:0;
     release();lens.hidden=true;g=null;
     if(tap){
       arm();if(!move(p))return;mark(local(lastPointer));
       releaseTimer=setTimeout(()=>{if(ready()&&!temp){mouse('mousedown',button);mouse('mouseup',button);stats.clicks++}},55);
     }
   }
 }
 for(const name of ['touchstart','touchmove','touchend','touchcancel'])pad.addEventListener(name,touch,{passive:false});
 pad.oncontextmenu=e=>e.preventDefault();
 function tools(){
   $('#tools').hidden=!!temp||writing;$('#editbar').hidden=$('#hint').hidden=frame.hidden=!temp;entry.hidden=!writing;
   opts.hidden=true;updateScreen();
 }
 $('#edit').onclick=()=>{cancel();restoreCrop();temp={...crop};tools()};
 for(const name of Object.keys(preset))$('#'+name).onclick=()=>{temp={...preset[name]};drawFrame()};
 $('#cancel').onclick=()=>{cancel();temp=null;tools()};
 $('#ok').onclick=()=>{cancel();if(valid(temp)){reading=false;store(viewKey,false);crop=previousCrop={...temp};store(key,crop);syncView()}temp=null;tools();keepVisible();toast('範囲を固定しました')};
 $('#more').onclick=()=>{cancel();opts.hidden=!opts.hidden};
 $('#keyboard').onclick=()=>{cancel();writing=true;tools();sizeDraft();draft.focus({preventScroll:true})};
 $('#kbdclose').onclick=()=>{interruptTyping();stopSpeech();setup.hidden=deskBox.hidden=true;draft.blur();writing=false;tools()};
 for(const name of ['keydown','keyup','keypress','input','paste'])draft.addEventListener(name,e=>e.stopPropagation());
 // The system keyboard (including Aqua Voice) edits this field directly.
 // Web Speech is an independent, explicit alternative; it never calls transfer().
 const mic=$('#mic'),Recognition=window.SpeechRecognition||window.webkitSpeechRecognition;
 let recognition=null,composing=false;
 function voiceEnd(abort=false){
   const rec=recognition;recognition=null;
   if(rec&&abort)try{rec.abort()}catch{}
   mic.setAttribute('aria-pressed','false');mic.innerHTML=icon('mic');
   draft.readOnly=sending;$('#send').disabled=sending;
 }
 function stopSpeech(){voiceEnd(true)}
 mic.onmousedown=e=>e.preventDefault();
 mic.onclick=()=>{
   if(sending||composing)return;
   setup.hidden=true;
   if(recognition){try{recognition.stop()}catch{stopSpeech()}return}
   if(!Recognition||!window.isSecureContext){
     draft.focus();toast('キーボードのマイク、または地球儀からAqua Voiceを使ってください');return
   }
   const before=draft.value,from=draft.selectionStart??before.length,to=draft.selectionEnd??from;
   try{
     const rec=recognition=new Recognition();
     rec.lang='ja-JP';rec.interimResults=true;rec.continuous=false;
     draft.readOnly=true;mic.setAttribute('aria-pressed','true');mic.innerHTML=icon('stop');$('#send').disabled=true;
     rec.onresult=e=>{
       if(rec!==recognition)return;
       const text=Array.from(e.results,r=>r[0].transcript).join('');
       if(text){draft.value=before.slice(0,from)+text+before.slice(to);draft.setSelectionRange(from+text.length,from+text.length);sizeDraft()}
     };
     rec.onerror=e=>{
       if(rec!==recognition)return;
       voiceEnd();toast(e.error==='no-speech'?'音声が聞き取れませんでした':'音声認識を使えません。キーボードのマイクも使えます')
     };
     rec.onend=()=>{if(rec===recognition){voiceEnd();toast('内容を確認して「転送」を押してください')}};
     rec.start()
   }catch{stopSpeech();toast('キーボードのマイクを使ってください')}
 };
 function sizeDraft(){draft.style.height='auto';draft.style.height=clamp(draft.scrollHeight+2,44,116)+'px'}
 draft.addEventListener('input',()=>{setup.hidden=deskBox.hidden=true;sizeDraft()});
 draft.addEventListener('compositionstart',()=>composing=true);
 draft.addEventListener('compositionend',()=>composing=false);
 draft.onkeydown=e=>{
   if(e.key==='Enter'&&!composing&&!e.isComposing&&e.keyCode!==229&&!e.repeat&&!e.shiftKey){
     e.preventDefault();if(e.metaKey||e.ctrlKey)transfer()
   }
 };
 $('#copyText').onclick=async()=>{
   if(!draft.value||recognition||sending)return;
   try{await navigator.clipboard.writeText(draft.value);toast('iPadにコピーしました。共有先の内容を確認して貼り付けてください')}
   catch{draft.focus();draft.select();toast('選択した文章をコピーしてください')}
 };

 function keyPress(code,key){
   if(!ready()||sending||recognition)return;
   box.focus({preventScroll:true});
   for(const type of ['keydown','keyup'])box.dispatchEvent(new KeyboardEvent(type,{code,key,bubbles:true,cancelable:true}));
   stats.keys++;if(writing)draft.focus({preventScroll:true});
 }
 ['Escape','Tab','ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Backspace','Enter'].forEach((code,i)=>{
   const el=$('#key'+i);el.onmousedown=e=>e.preventDefault();el.onclick=()=>keyPress(code,code);
 });
 // Send only keys supported by the Comet paste tool. The remote IME converts the reading.
 function romaji(value){
   const kana='あいうえおかきくけこさしすせそたちつてとなにぬねのはひふへほまみむめもやゆよらりるれろわをんがぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽぁぃぅぇぉゃゅょっゔゎー。、！？　';
   const syllables='a i u e o ka ki ku ke ko sa shi su se so ta chi tsu te to na ni nu ne no ha hi fu he ho ma mi mu me mo ya yu yo ra ri ru re ro wa wo nn ga gi gu ge go za ji zu ze zo da di du de do ba bi bu be bo pa pi pu pe po xa xi xu xe xo xya xyu xyo xtsu vu xwa - . , ! ?'.split(' ').concat(' ');
   const text=Array.from(value.normalize('NFKC'),c=>/[ァ-ヶ]/.test(c)?String.fromCharCode(c.charCodeAt(0)-96):c);
   let out='';
   for(let i=0;i<text.length;i++){
     const c=text[i],idx=kana.indexOf(c);
     if(idx<0){
       if(!/^[ -~]$/.test(c))return null;
       out+=c;continue;
     }
     const next='ゃゅょ'.indexOf(text[i+1]);
     const combo={き:'ky',ぎ:'gy',し:'sh',じ:'j',ち:'ch',ぢ:'dy',に:'ny',ひ:'hy',び:'by',ぴ:'py',み:'my',り:'ry'}[c];
     if(combo&&next>=0){out+=combo+'auo'[next];i++}
     else out+=syllables[idx];
   }
   return out;
 }
 async function switchInput(){
   if(!ready()||sending||recognition)return;
   box.focus({preventScroll:true});
   function emit(type,code,key){box.dispatchEvent(new KeyboardEvent(type,{code,key,ctrlKey:type==='keydown'||code==='Space',bubbles:true,cancelable:true}))}
   $('#ime').disabled=true;
   resetTarget();emit('keydown','ControlLeft','Control');
   try{await sleep(65);if(!closed)emit('keydown','Space',' ');await sleep(45)}
   finally{emit('keyup','Space',' ');emit('keyup','ControlLeft','Control');$('#ime').disabled=false}
   if(closed)return;
   await sleep(100);
   if(writing)draft.focus({preventScroll:true});
   toast('接続先に Ctrl + Space を送りました');
 }
 $('#ime').onclick=switchInput;
 $('#space').onclick=()=>keyPress('Space',' ');
 for(const id of ['ime','space'])$('#'+id).onmousedown=e=>e.preventDefault();
 // macOS Unicode Hex Input accepts Option plus four physical hex keys per UTF-16 unit.
 function hexKeys(character){
   const digits=[];
   for(let i=0;i<character.length;i++){
     for(const key of character.charCodeAt(i).toString(16).padStart(4,'0')){
       digits.push([/[a-f]/.test(key)?'Key'+key.toUpperCase():'Digit'+key,key])
     }
   }
   return digits
 }
 let abortSend=false,held=null,altDown=false,hexConfirmed=false;
 const setup=$('#unicodeSetup'),send=$('#send'),deskBox=$('#deskSetup');
 function emitKey(type,code,key,altKey){
   box.dispatchEvent(new KeyboardEvent(type,{code,key,altKey,bubbles:true,cancelable:true,view:window}))
 }
 function releaseHex(){deskRelease();
   if(held){const pair=held;held=null;emitKey('keyup',...pair,true)}
   if(altDown){altDown=false;emitKey('keyup','AltLeft','Alt',false)}
 }
 function interruptTyping(){abortSend=true;releaseHex()}
 function assertTyping(){
   if(abortSend||!ready()||closed||document.hidden||document.activeElement!==box)throw Error('interrupted')
 }
 async function typeCharacter(character){
   assertTyping();
   try{
     altDown=true;emitKey('keydown','AltLeft','Alt',true);
     await sleep(20);
     for(const pair of hexKeys(character)){
       assertTyping();held=pair;emitKey('keydown',...pair,true);await sleep(12);assertTyping();
       held=null;emitKey('keyup',...pair,true);await sleep(11)
     }
   }finally{releaseHex()}
   await sleep(23)
 }
 async function sendUnicode(text){
   if(sending||recognition||!ready()||!writing||!text)return;
   if(/[\u0000-\u001f\u007f-\u009f\ud800-\udfff]/u.test(text)){
     toast('改行・制御文字を含む場合は「コピー」を使ってください');return
   }
   const chars=Array.from(text);
   setup.hidden=true;cancel();sending=true;abortSend=false;
   $('#halt').hidden=false;send.hidden=true;draft.readOnly=true;
   box.focus({preventScroll:true});
   let count=0;
   try{
     await sleep(75);
     for(const ch of chars){
       $('#halt').textContent='停止 '+count+'/'+chars.length;
       await typeCharacter(ch);count++;assertTyping()
     }
     stats.transfers++;toast('キー送信完了。接続先の文字を確認してください')
   }catch{toast('入力中断。送信済みの部分を確認してください')}
   finally{
     releaseHex();sending=false;$('#halt').hidden=true;send.hidden=false;draft.readOnly=false;send.disabled=false;
     if(!closed&&writing&&!document.hidden){draft.focus({preventScroll:true});if(count===chars.length)draft.select()}
   }
 }
 $('#halt').onmousedown=e=>e.preventDefault();
 $('#halt').onclick=interruptTyping;
 $('#unicodeOK').onclick=()=>{hexConfirmed=true;setup.hidden=true;transfer()};
 $('#unicodeCancel').onclick=()=>{setup.hidden=true;draft.focus({preventScroll:true})};
 $('#hexEnabled').onchange=()=>hexConfirmed=false;
 function resetTarget(){deskBox.hidden=true;hexConfirmed=false;setup.hidden=true}
 async function transfer(){
   if(!draft.value||sending||recognition||composing||!ready()||$('#ime').disabled)return;
   const originalText=draft.value,text=romaji(originalText);
   if(/[\u0000-\u001f\u007f-\u009f\ud800-\udfff]/u.test(originalText)){
     setup.hidden=true;toast('改行・制御文字を含む場合は「コピー」を使ってください');return
   }
   if(text===null||(/[^ -~]/.test(originalText)&&$('#hexEnabled').checked)){
     if(!hexConfirmed){deskBox.hidden=true;setup.hidden=false;draft.blur();return}
     return sendUnicode(originalText)
   }
   setup.hidden=true;
   const input=q('.paste-board textarea'),button=q('.paste-board button');
   if(!input||!button||button.disabled||input.value){toast('純正のクリップボードが使用中です');return}
   sending=true;$('#send').disabled=true;
   try{
     const set=Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set;
     set.call(input,text);input.dispatchEvent(new Event('input',{bubbles:true}));
     await sleep(75);
     if(input.value!==text||!ready()||closed)throw Error();
     button.click();
     for(let n=0;n<100&&input.value&&!closed;n++)await sleep(100);
     if(input.value||closed)throw Error();
     if(draft.value===originalText){draft.select();draft.setSelectionRange(0,draft.value.length)}
     stats.transfers++;toast(text===originalText?'転送しました':'読みを転送しました。接続先で変換を確認してください');
   }catch{toast('転送未確認。接続先を確認してください')}
   finally{sending=false;$('#send').disabled=false;if(writing&&!closed)draft.focus({preventScroll:true})}
 }
 $('#send').onmousedown=e=>e.preventDefault();$('#send').onclick=transfer;
 function deskFrame(text){
   if(typeof text!=='string'||!text)throw Error('空の文章は送れません');
   if(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/.test(text))throw Error('改行・タブ以外の制御文字は送れません');
   const bytes=new TextEncoder().encode(text);
   if(new TextDecoder('utf-8',{ignoreBOM:true}).decode(bytes)!==text)throw Error('不正な文字を含みます');
   if(bytes.length>1024)throw Error('1024バイトを超えています');
   let c=-1,h=bytes.length.toString(16).padStart(4,'0');
   for(const x of bytes){h+=x.toString(16).padStart(2,'0');c^=x;for(let k=0;k<8;k++)c=c>>>1^(c&1?0xEDB88320:0)}
   h+=((c^-1)>>>0).toString(16).padStart(8,'0');
   return 'Q'+Array.from(h,d=>'ABCDEFGHIJKLMNOP'[parseInt(d,16)]).join('')+'R'
 }
 function deskKey(type,code,key){
   deskHeld=deskHeld.filter(c=>c!==code);if(type==='keydown')deskHeld.push(code);
   box.dispatchEvent(new KeyboardEvent(type,{code,key,metaKey:deskHeld.includes('MetaLeft'),bubbles:true,cancelable:true,view:window}))
 }
 function deskRelease(){while(deskHeld.length){const c=deskHeld[deskHeld.length-1];deskKey('keyup',c,c==='MetaLeft'?'Meta':c.slice(3).toLowerCase())}}
 function deskCheck(){assertTyping();if(connectionLost())throw Error('lost')}
 async function deskSendFrame(){if(sending||recognition||composing||!ready()||!writing){deskBox.hidden=true;toast('今は送出できません');return}
   if(sending||recognition||composing||!ready()||!writing)return;
   let frame;try{frame=deskFrame(draft.value)}catch(e){deskBox.hidden=true;toast(e.message);return}
   deskBox.hidden=setup.hidden=true;cancel();sending=true;abortSend=false;
   $('#halt').hidden=false;send.hidden=true;draft.readOnly=true;$('#deskSend').disabled=true;
   $('#entry').classList.add('busy');box.focus({preventScroll:true});let n=0;
   try{
     await sleep(75);
     for(const L of frame){
       $('#halt').textContent='停止 '+n+'/'+frame.length;
       const code='Key'+L,k=L.toLowerCase();
       deskCheck();deskKey('keydown',code,k);await sleep(16);
       deskCheck();deskKey('keyup',code,k);await sleep(18);n++
     }
     stats.transfers++;toast('キー送出完了（受信は未確認）。Macの画面で受信結果を確認してください')
   }catch{toast('送出を中止しました（'+n+'/'+frame.length+'）。Mac側の表示を確認してください')}
   finally{
     deskRelease();sending=false;$('#entry').classList.remove('busy');$('#halt').hidden=true;$('#halt').textContent='停止';send.hidden=false;draft.readOnly=false;$('#deskSend').disabled=false;
     if(!closed&&writing&&!document.hidden)draft.focus({preventScroll:true})
   }
 }
 async function deskPaste(){if(!deskBox.hidden){toast('確認欄を閉じてから⌘Vを送ってください');return}
   if(sending||recognition||!ready())return;
   cancel();sending=true;abortSend=false;box.focus({preventScroll:true});
   try{
     for(const[t,c,k]of[['keydown','MetaLeft','Meta'],['keydown','KeyV','v'],['keyup','KeyV','v'],['keyup','MetaLeft','Meta']]){deskCheck();deskKey(t,c,k);await sleep(30)}
     toast('⌘Vを送りました。Macの画面で確認してください')
   }catch{toast('⌘Vを中止しました')}
   finally{deskRelease();sending=false;if(!closed&&writing&&!document.hidden)draft.focus({preventScroll:true})}
 }
 $('#deskSend').onclick=()=>{
   if(sending||recognition||composing)return;
   let f;try{f=deskFrame(draft.value)}catch(e){toast(e.message);return}$('#deskEst').textContent=(f.length*.034).toFixed(1);
   setup.hidden=true;deskBox.hidden=false;draft.blur()
 };
 for(const id of ['deskPaste','deskConfirm'])$('#'+id).onmousedown=e=>e.preventDefault();
 $('#deskConfirm').onclick=deskSendFrame;
 $('#deskCancel').onclick=()=>{deskBox.hidden=true;draft.focus({preventScroll:true})};
 $('#deskPaste').onclick=deskPaste;

 function refresh(){
   if(!src.isConnected||!sink.isConnected){close();return}
   if(vid.srcObject!==src.srcObject){interruptTyping();resetTarget();cancel();lastPointer=null;vid.muted=true;vid.srcObject=src.srcObject;vid.play().catch(()=>{})}
   $('#lost').hidden=!connectionLost();
   $('.brand').classList.toggle('offline',!ready());
   if(!ready()){interruptTyping();cancel();resetTarget()}
 }
 const ro=new ResizeObserver(layout);ro.observe(stage);const timer=setInterval(refresh,900);
 const suspend=()=>{cancel();interruptTyping();stopSpeech();resetTarget()};
 const visibility=()=>{if(document.hidden)suspend();else vid.play().catch(()=>{})};
 function close(){
   suspend();closed=true;
   for(const name of ['fullscreenchange','webkitfullscreenchange'])document.removeEventListener(name,onFullChange);
   clearTimeout(markTimer);clearTimeout(toastTimer);clearInterval(timer);ro.disconnect();
   window.removeEventListener('blur',suspend);window.removeEventListener('pagehide',close);document.removeEventListener('visibilitychange',visibility);
   for(const name of ['resize','scroll'])window.visualViewport?.removeEventListener(name,viewport);
   vid.srcObject=null;host.remove();delete window.__miniKVM;
 }
 $('#exit').onclick=close;
 for(const name of ['resize','scroll'])window.visualViewport?.addEventListener(name,viewport);
 document.addEventListener('visibilitychange',visibility);window.addEventListener('blur',suspend);window.addEventListener('pagehide',close);
 function rawFrame(){
   if(!ready())return null;
   const c=document.createElement('canvas');
   c.width=Math.round(crop.w*vid.videoWidth);c.height=Math.round(crop.h*vid.videoHeight);
   c.getContext('2d').drawImage(vid,crop.x*vid.videoWidth,crop.y*vid.videoHeight,crop.w*vid.videoWidth,crop.h*vid.videoHeight,0,0,c.width,c.height);
   return c.toDataURL('image/png')
 }
 ;
(()=>{
 // Window alignment via MiniKVM Desk 1.2 global keys. Confirms the HDMI color marker before changing the crop.
 const AW=2560,AH=1440,WAIT_MS=4500;
 const goal={1:{x:819/AW,y:198/AH,w:922/AW,h:1238/AH},2:{x:758/AW,y:32/AH,w:1044/AW,h:1404/AH},3:all};
 const digit={1:'Digit7',2:'Digit8',3:'Digit9'},title={1:'Artifact',2:'アプリ全体',3:'元に戻す'};
 const marks=['101','011','110'],tail={1:'100',2:'010',3:'001'};
 const sheet=document.createElement('style');
 sheet.textContent=`
 #alignOpen{font-size:12px;padding:0 8px;opacity:.9}
 #alignOpen[hidden],#alignMenu[hidden]{display:none!important}
 #alignMenu{position:fixed;inset:0;z-index:7;display:flex;align-items:flex-end;justify-content:center;padding:12px 12px max(12px,env(safe-area-inset-bottom));box-sizing:border-box;background:#000000a0}
 #alignMenu .alCard{width:min(520px,100%);max-height:100%;overflow:auto;box-sizing:border-box;padding:16px;border-radius:18px;background:#141d2a;color:#fff;border:1px solid #2c3b4e;box-shadow:0 10px 30px #000a;font:15px/1.45 -apple-system,system-ui,sans-serif;text-align:left}
 #alignMenu h2{margin:0 0 6px;font-size:18px}
 #alignMenu p{margin:0 0 8px;color:#d6e0ec;white-space:normal}
 #alignMenu .alSend{display:grid;gap:8px;margin:10px 0}
 #alignMenu .alLocal{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:0 0 8px}
 #alignMenu button{display:flex;align-items:center;justify-content:center;width:100%;min-height:52px;box-sizing:border-box;padding:8px 14px;border-radius:12px;border:1px solid #33465c;background:#1e2a3a;color:#fff;font:600 16px/1.3 -apple-system,system-ui,sans-serif}
 #alignMenu .alSend button{flex-direction:column;align-items:flex-start;gap:2px;min-height:62px;background:#123a35;border-color:#2f7d6f}
 #alignMenu small{font:400 12px/1.3 -apple-system,system-ui,sans-serif;color:#b9d8d1}
 #alignMenu button:disabled{opacity:.4}
 #alignMenu .alSub{margin:4px 0 6px;font-size:13px;color:#9fb0c4}
 #alignState{min-height:1.4em;font-size:14px;color:#ffe3a3!important}
 #alignState:empty{display:none}
 #alignClose{background:#2a3442!important}
 main.mkAlignWeb #reveal{top:9.6%!important;left:auto!important;right:22%!important;bottom:auto!important;transform:translateY(-50%)!important;width:44px!important;height:44px!important;min-width:0!important;min-height:0!important;padding:0!important;justify-content:center;border:0!important;border-radius:10px!important;box-shadow:none!important;background:#0b1118a0!important;opacity:.45}
 main.mkAlignWeb #reveal:active{opacity:1}
 main.mkAlignWeb #reveal svg{width:16px;height:16px}`;
 root.append(sheet);
 const opener=document.createElement('button');
 opener.id='alignOpen';opener.type='button';opener.textContent='配置';opener.setAttribute('aria-label','ウィンドウ配置');opener.hidden=!calibrated;
 $('#more').before(opener);
 const menu=document.createElement('div');
 menu.id='alignMenu';menu.hidden=true;menu.dataset.state='idle';
 menu.setAttribute('role','dialog');menu.setAttribute('aria-modal','true');menu.setAttribute('aria-labelledby','alignTitle');
 menu.innerHTML=`<div class="alCard"><h2 id="alignTitle">ウィンドウ配置</h2>
 <p>Macで MiniKVM Desk 1.2 を起動し、配置を有効にしてから、対象の窓を手前に出してください。</p>
 <p>Deskが起動していないと、ショートカットが手前のアプリに届きます。</p>
 <div class="alSend"><button id="alignWeb" type="button">Artifact に合わせる<small>Chromeの通常ウィンドウ ・ 上部を除いて表示</small></button>
 <button id="alignApp" type="button">アプリ全体に合わせる<small>正面の通常アプリのウィンドウ</small></button>
 <button id="alignUndo" type="button">元に戻す<small>Macの配置を戻し、全体を表示</small></button></div>
 <p class="alSub">iPadの表示だけ切り替え(Macには送りません)</p>
 <div class="alLocal"><button id="alignAll" type="button">全体</button><button id="alignLast" type="button">前回の枠</button></div>
 <p id="alignState" role="status" aria-live="polite"></p>
 <button id="alignClose" type="button">閉じる</button></div>`;
 main.append(menu);
 let phase='',run=0,pen=null;
 const lockIds=['alignWeb','alignApp','alignUndo','alignAll','alignLast'];
 function say(text,state){$('#alignState').textContent=text;menu.dataset.state=state}
 function sync(){
   for(const id of lockIds)$('#'+id).disabled=!!phase;
   const c=$('#alignClose');c.disabled=phase==='keys';c.textContent=phase==='wait'?'中止して全体を表示':'閉じる';
 }
 const grab=document.createElement('canvas');grab.width=256;grab.height=64;
 // Majority vote over the central 32x32 of each 64x64 square, relative thresholds tolerate compression and limited range.
 function sample(){
   if(!ready()||vid.videoWidth!==AW||vid.videoHeight!==AH)return null;
   try{
     pen=pen||grab.getContext('2d',{willReadFrequently:true});
     pen.drawImage(vid,1152,0,256,64,0,0,256,64);
     const d=pen.getImageData(0,0,256,64).data,found=[];
     for(let i=0;i<4;i++){
       const tally={};let total=0,best=null;
       for(let y=16;y<48;y+=2)for(let x=i*64+16;x<i*64+48;x+=2){
         const p=(y*256+x)*4,c=[d[p],d[p+1],d[p+2]],hi=Math.max(...c),lo=Math.min(...c),span=hi-lo;total++;
         if(hi<130||span<80)continue;
         let k='';
         for(const v of c){const t=(v-lo)/span;if(t>=.7)k+='1';else if(t<=.3)k+='0';else{k='';break}}
         if(k)tally[k]=(tally[k]||0)+1;
       }
       for(const k in tally)if(tally[k]>=total*.7)best=k;
       found.push(best);
     }
     return found;
   }catch{return null}
 }
 const marked=s=>!!s&&marks.every((k,i)=>s[i]===k);
 function blocked(){
   if(closed||!ready())return '映像が準備できていません。接続を確認してください。';
   if(vid.videoWidth!==AW||vid.videoHeight!==AH)return '2560×1440の映像でのみ使えます(現在 '+vid.videoWidth+'×'+vid.videoHeight+')。';
   if(writing||temp)return '文字入力や範囲編集を閉じてから使ってください。';
   if(sending||recognition||deskHeld?.length)return '転送・音声入力の最中は使えません。終わってから押してください。';
   return '';
 }
 const pause=ms=>new Promise(r=>setTimeout(r,ms));
 const live=id=>id===run&&!closed&&!document.hidden&&ready();
 function fire(type,code,k,mods,location){
   box.dispatchEvent(new KeyboardEvent(type,{code,key:k,location,ctrlKey:mods.c,altKey:mods.a,shiftKey:mods.s,metaKey:false,repeat:false,bubbles:true,cancelable:true}));
 }
 async function press(cmd,id){
   const steps=[['ControlLeft','Control','c'],['AltLeft','Alt','a'],['ShiftLeft','Shift','s'],[digit[cmd],String(cmd+6),'']];
   const mods={c:false,a:false,s:false},held=[];
   try{
     box.focus({preventScroll:true});
     for(const step of steps){
       if(!live(id))return false;
       held.push(step);if(step[2])mods[step[2]]=true;
       fire('keydown',step[0],step[1],mods,step[2]?1:0);
       await pause(45);
     }
     return true;
   }finally{
     // Always release everything that was pressed, in reverse order.
     while(held.length){
       const [code,k,m]=held.pop();if(m)mods[m]=false;
       try{fire('keyup',code,k,mods,m?1:0)}catch{}
       if(held.length&&!document.hidden)await pause(30);
     }
   }
 }
 async function watch(cmd,id){
   const end=performance.now()+WAIT_MS;let hits=0;
   while(performance.now()<end){
     await pause(110);
     if(id!==run||closed)return null;
     const s=sample();
     hits=marked(s)&&s[3]===tail[cmd]?hits+1:0;
     if(hits>=2)return true;
   }
   return false;
 }
 const same=(a,b)=>!!a&&!!b&&['x','y','w','h'].every(k=>Math.abs(a[k]-b[k])<1e-6);
 function markWeb(){if(!closed)main.classList.toggle('mkAlignWeb',!temp&&same(normalCrop||crop,goal[1]))}
 function apply(c,save,wide){
   if(closed)return;
   cancel();restoreCrop();reading=false;crop={...c};
   if(save){previousCrop={...c};store(key,crop);store(viewKey,false)}
   fill=false;syncView();
   if(wide&&!(isFull()||immersive))wideView(true);
   else{if(wide){$('#tools').hidden=true;opts.hidden=true}updateScreen()}
   layout();keepVisible();markWeb();
 }
 function fallback(text,state){apply(all,false,false);say(text,state)}
 function hide(){
   if(phase==='keys')return;
   if(phase==='wait'){run++;phase='';sync();apply(all,false,false);menu.dataset.state='aborted';toast('確認を中止しました。全体を表示しています')}
   menu.hidden=true;
 }
 async function send(cmd){
   if(phase||closed)return;
   const why=blocked();if(why){say(why,'refused');return}
   cancel();
   const before=sample();
   if(!before){say('映像の色を読み取れないため送信しませんでした。','refused');return}
   if(marked(before)){say('Mac上端に前回の4色表示が残っています。消えてからもう一度押してください。','refused');return}
   const id=++run;phase='keys';sync();say(title[cmd]+' をMacへ送信中…画面に触れずにお待ちください','sending');
   let sent=false;
   try{sent=await press(cmd,id)}catch{}
   if(closed)return;
   if(!sent){phase='';sync();fallback('送信を中断しました(映像の切断や画面の切り替え)。キーは離してあります。全体を一時表示しています。','aborted');return}
   phase='wait';sync();say('Macの4色表示を確認しています…','waiting');
   const ok=await watch(cmd,id);
   if(ok===null||closed)return;
   phase='';sync();
   if(!ok){fallback('確認表示が見つかりませんでした。Desk 1.2 の起動と正面ウィンドウを確認し、もう一度押してください(自動では再送しません)。全体を一時表示中で、保存した枠はそのままです。','timeout');return}
   apply(goal[cmd],cmd!==3,cmd!==3);hide();menu.dataset.state='done'+cmd;
   toast(cmd===3?'元に戻しました ・ 全体を表示(保存した枠はそのまま)':title[cmd]+' に合わせて枠を保存しました');
 }
 opener.onclick=()=>{
   if(closed||temp||writing||phase)return;
   cancel();opts.hidden=true;sync();say('','idle');menu.hidden=false;
 };
 $('#alignWeb').onclick=()=>send(1);
 $('#alignApp').onclick=()=>send(2);
 $('#alignUndo').onclick=()=>send(3);
 $('#alignAll').onclick=()=>{
   if(phase)return;
   apply(all,false,false);hide();menu.dataset.state='local';toast('全体を表示しています(保存した枠はそのまま)');
 };
 $('#alignLast').onclick=()=>{
   if(phase)return;
   const s=read(key),c=valid(s)?s:previousCrop;
   if(!valid(c)){say('前回の枠がありません。','refused');return}
   apply(c,false,same(c,goal[1])||same(c,goal[2]));hide();menu.dataset.state='local';toast('前回の枠を表示しています');
 };
 $('#alignClose').onclick=hide;
 menu.addEventListener('click',e=>{if(e.target===menu&&!phase)hide()});
 root.addEventListener('click',()=>setTimeout(markWeb),true);
 pad.addEventListener('touchend',()=>setTimeout(markWeb),{passive:true});
 sync();markWeb();
})();

 ;
(()=>{try{
 const tbar=$('#tools'),more=$('#more');
 if(!tbar||!more||!opts||!box||!stage)return;
 const K='miniKVM.tabs.enabled',codes={prev:['KeyJ','J','前のタブ'],next:['KeyK','K','次のタブ'],list:['KeyU','U','タブ一覧'],bb:['KeyB','B','bb']};
 let on=read(K)===true,barOpen=false,firing=false,lastAt=0,gest=null;
 const css=document.createElement('style');
 css.textContent=`#mkTabs{position:absolute;z-index:9;display:flex;flex-wrap:wrap;align-items:center;gap:6px;box-sizing:border-box;padding:5px;background:#121922f2;border:1px solid #283646;border-radius:12px;box-shadow:0 6px 18px #0009;transform:translateY(-100%);color:#fff;font:13px/1.4 -apple-system,system-ui,sans-serif;-webkit-user-select:none;user-select:none}
 #mkTabs p{margin:0 4px;flex:1 1 220px;color:#fff}
 #mkTabs button{display:flex;align-items:center;justify-content:center;gap:0;box-sizing:border-box;min-width:46px;height:36px;margin:0;padding:0 11px;border:1px solid #ffffff26;border-radius:9px;background:#1e2b3a;color:#fff;font:600 14px -apple-system,system-ui,sans-serif;white-space:nowrap}
 #mkTabs #mkEnable{background:#62e0c5;color:#082b25;border:0}
 #mkTabs.on #mkEnable{background:none;color:#9fb0c2;font-weight:500;min-width:0;padding:0 7px}
 #mkTabs.busy button{opacity:.45;pointer-events:none}
 #mkHandle{position:absolute;z-index:7;width:240px;height:24px;margin-top:max(4px,env(safe-area-inset-top));transform:translateX(-50%);display:flex;align-items:center;justify-content:center;touch-action:none;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none;-webkit-tap-highlight-color:transparent}
 #mkHandle:before{content:"";width:46px;height:5px;border-radius:3px;background:#ffffff59;box-shadow:0 0 0 1px #0000004d;transition:width .15s,background .15s}
 #mkHandle.mkHot:before{width:72px;background:#5fe3c6}
 #mkShield{position:absolute;inset:0;z-index:99;touch-action:none}
 #mkTabs[hidden],#mkTabs [hidden],#mkHandle[hidden],#mkShield[hidden]{display:none!important}`;
 const bar=document.createElement('div');
 bar.id='mkTabs';bar.hidden=true;bar.setAttribute('role','toolbar');bar.setAttribute('aria-label','タブ操作');
 bar.innerHTML='<p id="mkGuide">接続先Macに MiniKVM Tabs 拡張を導入し、Chromeの専用窓を指定してから有効にしてください。Control+Shift+J/K/U/B は手前のアプリに届くため、Chrome以外が前面だと誤操作になります。</p>'
  +[['mkPrev','← 前','前のタブ'],['mkNext','次 →','次のタブ'],['mkList','一覧','タブ一覧を開く・戻る'],['mkBB','bb','bbのタブへ']].map(([id,t,l])=>'<button id="'+id+'" type="button" aria-label="'+l+'">'+t+'</button>').join('')
  +'<button id="mkEnable" type="button"></button>';
 const handle=document.createElement('div');
 handle.id='mkHandle';handle.hidden=true;handle.setAttribute('role','button');
 handle.setAttribute('aria-label','タブ操作つまみ: タップか下へで一覧、左右で前後、長押しでbb');
 const shield=document.createElement('div');shield.id='mkShield';shield.hidden=true;
 root.append(css,bar,handle,shield);
 const wait=ms=>new Promise(r=>setTimeout(r,ms));
 const am=()=>$('#alignMenu');
 function dimmed(){try{return !!shade&&!shade.hidden}catch{return false}}
 function reason(){
  if(!on)return 'タブ操作が有効になっていません';
  if(closed||document.hidden||!host.isConnected)return '表示中のみ使えます';
  try{
   if(!ready())return '映像が準備できていません。接続を確認してください';
   const h=$('#halt');
   if(sending||deskHeld?.length||(h&&!h.hidden))return '転送中は使えません';
   if(writing||!entry.hidden)return '文字入力を閉じてから使ってください';
   if(temp)return '範囲編集を閉じてから使ってください';
   if(recognition)return '音声入力中は使えません';
   const m=am();if(m&&!m.hidden)return '配置メニューを閉じてから使ってください';
   if(dimmed())return '減光を解除してから使ってください';
  }catch{return '状態を確認できません'}
  return '';
 }
 async function press([code,k]){
  const mods={c:false,s:false},held=[],alive=()=>!closed&&!document.hidden&&host.isConnected&&ready();
  const fire=(type,[c,key,m,loc])=>box.dispatchEvent(new KeyboardEvent(type,{code:c,key,location:loc,ctrlKey:mods.c,shiftKey:mods.s,altKey:false,metaKey:false,repeat:false,bubbles:true,cancelable:true}));
  try{
   box.focus({preventScroll:true});
   for(const st of [['ControlLeft','Control','c',1],['ShiftLeft','Shift','s',1],[code,k,'',0]]){
    if(!alive())return false;
    held.push(st);if(st[2])mods[st[2]]=true;
    fire('keydown',st);
    await wait(st[2]?35:60);
   }
   return true;
  }finally{
   // Release everything pressed, in reverse order, even on abort.
   while(held.length){
    const st=held.pop();if(st[2])mods[st[2]]=false;
    try{fire('keyup',st)}catch{}
    if(held.length&&!document.hidden&&!closed)await wait(25);
   }
  }
 }
 async function run(cmd){
  if(firing||performance.now()-lastAt<450)return;
  let why=reason();
  if(!why){try{cancel()}catch{}try{if(down||coast)why='ポインタ操作やスクロールが止まってから使ってください'}catch{why='状態を確認できません'}}
  if(why){toast(why);return}
  firing=true;shield.hidden=false;bar.classList.add('busy');
  let ok=false;
  try{ok=await press(codes[cmd])}catch{}finally{firing=false;lastAt=performance.now();shield.hidden=true;bar.classList.remove('busy')}
  if(closed)return;
  if(barOpen){barOpen=false;opts.hidden=true}
  sync();
  toast(ok?'送信: '+codes[cmd][2]+' (Control+Shift+'+codes[cmd][1]+')':'中断しました(キーは解放済み)');
 }
 function render(){
  bar.classList.toggle('on',on);$('#mkGuide').hidden=on;
  for(const id of ['mkPrev','mkNext','mkList','mkBB'])$('#'+id).hidden=!on;
  const en=$('#mkEnable');
  en.textContent=on?'無効化':'導入済み・有効にする';
  en.setAttribute('aria-label',on?'タブ操作を無効にする':'拡張の導入を確認してタブ操作を有効にする');
 }
 function place(){
  const hr=host.getBoundingClientRect(),tr=tbar.getBoundingClientRect();
  if(!tr.width){bar.hidden=true;return}
  const left=Math.max(8,tr.left-hr.left+8);
  bar.style.left=left+'px';bar.style.maxWidth=Math.max(160,hr.width-left-8)+'px';
  let top=tr.top-hr.top-6;bar.style.top=top+'px';
  if(!opts.hidden){
   const o=opts.getBoundingClientRect(),b=bar.getBoundingClientRect();
   if(o.width&&b.left<o.right&&b.right>o.left&&b.top<o.bottom&&b.bottom>o.top)top=o.top-hr.top-6;
  }
  bar.style.top=Math.max(bar.offsetHeight+4,top)+'px';
 }
 function placeHandle(){
  const hr=host.getBoundingClientRect(),sr=stage.getBoundingClientRect();
  if(!sr.width){handle.hidden=true;return}
  handle.style.left=(sr.left-hr.left+sr.width/2)+'px';handle.style.top=(sr.top-hr.top)+'px';
 }
 function abort(){
  if(gest){clearTimeout(gest.timer);try{handle.releasePointerCapture(gest.id)}catch{}gest=null}
  handle.classList.remove('mkHot');
 }
 function sync(){
  if(closed||!host.isConnected){teardown();return}
  let calm=false,show=false;
  try{
   const m=am();
   calm=!temp&&!writing&&!(m&&!m.hidden)&&!document.hidden&&!dimmed();
   show=on&&calm&&main.classList.contains('wide')&&ready();
  }catch{}
  if(barOpen&&(opts.hidden||tbar.hidden||!calm))barOpen=false;
  bar.hidden=!barOpen;bar.classList.toggle('busy',firing);
  if(barOpen)place();
  if(!show)abort();
  handle.hidden=!show;
  if(show)placeHandle();
 }
 // Gestures are confined to the handle; the video surface is never touched.
 for(const n of ['touchstart','touchmove','touchend','touchcancel'])handle.addEventListener(n,e=>{
  e.stopPropagation();if(e.cancelable)e.preventDefault();
  if(e.touches.length>1||n==='touchcancel')abort();
 },{passive:false});
 handle.addEventListener('pointerdown',e=>{
  e.stopPropagation();abort();
  if(!e.isPrimary||e.button>0)return;
  const g={id:e.pointerId,x:e.clientX,y:e.clientY,t:performance.now(),moved:false,done:false};
  g.timer=setTimeout(()=>{if(gest===g&&!g.moved){g.done=true;run('bb')}},600);
  gest=g;handle.classList.add('mkHot');
  try{handle.setPointerCapture(e.pointerId)}catch{}
 });
 handle.addEventListener('pointermove',e=>{
  e.stopPropagation();const g=gest;
  if(g&&e.pointerId===g.id&&!g.moved&&Math.hypot(e.clientX-g.x,e.clientY-g.y)>10){g.moved=true;clearTimeout(g.timer)}
 });
 handle.addEventListener('pointerup',e=>{
  e.stopPropagation();const g=gest;
  if(!g||e.pointerId!==g.id)return;
  abort();if(g.done)return;
  const dx=e.clientX-g.x,dy=e.clientY-g.y,ax=Math.abs(dx),ay=Math.abs(dy),dt=performance.now()-g.t;
  const cmd=!g.moved?(dt<500?'list':''):dt>1500?'':ax>=36&&ax>ay*1.4?(dx<0?'next':'prev'):dy>=30&&dy>ax*1.4?'list':'';
  if(cmd)run(cmd);
 });
 for(const n of ['pointercancel','lostpointercapture'])handle.addEventListener(n,e=>{e.stopPropagation();if(gest&&e.pointerId===gest.id)abort()});
 handle.oncontextmenu=e=>e.preventDefault();
 root.addEventListener('pointerdown',e=>{if(gest&&e.pointerId!==gest.id)abort()},true);
 for(const [id,cmd] of [['mkPrev','prev'],['mkNext','next'],['mkList','list'],['mkBB','bb']])$('#'+id).addEventListener('click',()=>run(cmd));
 $('#mkEnable').addEventListener('click',()=>{
  on=!on;store(K,on);render();sync();
  toast(on?'タブ操作を有効にしました。全画面では上端中央のつまみ: タップ/下へ=一覧・左右=前後・長押し=bb':'タブ操作を無効にしました');
 });
 more.addEventListener('click',()=>setTimeout(()=>{barOpen=!closed&&!opts.hidden;sync()}));
 const mo=new MutationObserver(()=>sync());
 for(const el of [main,tbar,opts,entry,am()])if(el)mo.observe(el,{attributes:true,attributeFilter:['class','hidden']});
 const tick=setInterval(sync,500);
 function teardown(){clearInterval(tick);mo.disconnect();abort();shield.hidden=true}
 render();sync();
}catch{}})();

 window.__miniKVM={deskFrame,close,dim,rawFrame,project,status:()=>({version:4.0,sending,dictating:!!recognition,fullscreen:isFull(),immersive,voiceAvailable:!!Recognition&&window.isSecureContext,reading,dimmed:!shade.hidden,coasting:!!coast,ready:ready(),editing:!!temp,writing,crop:{...crop},stats:{...stats}})};
 vid.onloadedmetadata=layout;tools();refresh();wideView(true);
}
start();return window.__miniKVM?'MiniKVM active':'Waiting for GLKVM video';
})()
