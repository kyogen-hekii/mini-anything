// Read-only viewer on the Comet page. The page's video is only read, never changed.
const w=window,doc=w.document;
const EXIT='MiniKVMが動作中です。\n先にMiniKVMの終了操作で閉じるか、ページを再読み込みしてから、もう一度このブックマークを押してください。\n（MiniKVMには何も変更していません）';
if(!['https://comet.example.invalid','https://comet-alt.example.invalid'].includes(w.location.origin)){w.alert('このブックマークはCometの画面を開いた状態で押してください。');return}
if(w.__miniKVM){w.alert(EXIT);return}
if(w.__vpadPortrait)return;
if(doc.pointerLockElement){w.alert('マウスの固定を解除（Esc）してから、もう一度押してください。');return}
let video=null,frames=0,id=0;
const release=()=>{if(video&&id&&video.cancelVideoFrameCallback)video.cancelVideoFrameCallback(id);id=0};
const watch=v=>{
release();video=v;frames++;
if(!v||!v.requestVideoFrameCallback)return;
const next=()=>{if(video!==v)return;frames++;id=v.requestVideoFrameCallback(next)};
id=v.requestVideoFrameCallback(next)
};
let view=null;
const src={
live:true,
problem(){
if(w.__miniKVM&&view){view.close();w.alert(EXIT);return'終了'}
const v=doc.querySelector('#stream-box video')||doc.querySelector('.stream-window-inited video');
if(v!==video)watch(v);
if(!v||!v.srcObject)return'Cometの映像が見つかりません。\n映像が表示されるまで待っています…';
const t=v.srcObject.getVideoTracks();
if(!t.some(a=>a.readyState==='live'&&!a.muted))return'Cometの映像が途切れました。\n再接続を待っています…';
if(v.readyState<2||!v.videoWidth)return'Cometの映像を待っています…';
if(v.paused)return'Cometの映像が一時停止中です。';
return''
},
size:()=>({w:video.videoWidth,h:video.videoHeight}),
image:()=>video,
version:()=>video.requestVideoFrameCallback?frames:frames+':'+video.currentTime
};
view=VP.open({win:w,src,tag:'縦画面ビューア（閲覧専用）',
note:'タップやスワイプは、対応する座標をこのiPad上に表示するだけです。Macへの入力は送信しません。×で終了します。',
closed(){release();video=null;delete w.__vpadPortrait}});
w.__vpadPortrait=view;
