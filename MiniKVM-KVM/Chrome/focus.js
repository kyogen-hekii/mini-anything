(()=>{'use strict';
const A='data-mkt',H=location.hostname,D=document.documentElement;
const DEV=/^(localhost|127\.0\.0\.1)$/.test(H)||H.endsWith('.app.github.dev');
const KEEP=/承認|許可|拒否|実行|送信|停止|確認|続行|approve|allow|deny|reject|accept|confirm|run|submit|send|stop|continue/i;
const IA='a,button,input,select,textarea,[role=button],[contenteditable=true]';
const FOLD='[data-testid*=sidebar i],[aria-label*=sidebar i],[aria-label*="サイドバー"],[data-sidebar=sidebar],[data-slot=sidebar],[data-bb-sidebar]';
const SLIM='header[data-testid*=artifact i],[data-testid*=artifact i]>header,[data-testid*=artifact i] [data-testid*=header i],[aria-label*=artifact i]>header';
const O=`html[${A}-on]`,M=':where(main,[role=main],article)';
const CSS=`${O} ${M} :where(p,li,blockquote,td,th,h1,h2,h3,h4,h5,h6){overflow-wrap:anywhere!important;word-break:normal!important;line-break:strict!important;text-wrap:pretty}
${O} ${M} pre{white-space:pre-wrap!important;overflow-wrap:anywhere!important}
${O} [${A}=fold]{display:none!important}
${O} [${A}=slim]{min-height:0!important;padding-top:2px!important;padding-bottom:2px!important;margin-top:0!important;gap:4px!important}
${O} [${A}=slim]>[aria-hidden=true]:not(:has(${IA})){display:none!important}`;
let on=false,mo=null,t=0,st=null,seq=0;
const isBB=()=>DEV&&(/(^|[^a-z\d])bb([^a-z\d]|$)/i.test(document.title)||!!document.querySelector('meta[name=application-name][content=bb i],[data-app=bb],#bb-root'));
const risky=e=>e.matches(IA+',main,[role=main],form')
 ||!!e.querySelector('main,[role=main],form,textarea,[contenteditable=true],[role=dialog],[role=alertdialog]')
 ||[...e.querySelectorAll('button,[role=button],input[type=submit]')].some(b=>KEEP.test((b.getAttribute('aria-label')||'')+' '+(b.value||'')+' '+b.textContent))
 ||e.getBoundingClientRect().width>innerWidth*.6;
const clear=()=>{for(const e of document.querySelectorAll(`[${A}]`))e.removeAttribute(A)};
const pass=()=>{t=0;if(!on)return;
 if(!st){st=document.createElement('style');st.id='mkt-pad-focus';st.textContent=CSS}
 if(!st.isConnected)D.append(st);
 D.setAttribute(A+'-on','');
 clear();
 if(isBB())for(const e of document.querySelectorAll(FOLD))if(!risky(e))e.setAttribute(A,'fold');
 if(H==='claude.ai')for(const e of document.querySelectorAll(SLIM))e.setAttribute(A,'slim');
};
const sch=()=>{if(!t)t=setTimeout(pass,120)};
const set=v=>{v=v===true;if(v===on){if(on)sch();return}on=v;
 if(on){mo=new MutationObserver(sch);mo.observe(D,{childList:true,subtree:true});pass()}
 else{if(mo)mo.disconnect();mo=null;clearTimeout(t);t=0;if(st)st.remove();D.removeAttribute(A+'-on');clear()}
};
chrome.runtime.onMessage.addListener((m,s,r)=>{
 if(s.id!==chrome.runtime.id||s.tab||!m||m.type!=='pad-focus'||typeof m.enabled!=='boolean')return;
 seq++;set(m.enabled);r({ok:true});
});
const hello=()=>{const n=++seq;try{chrome.runtime.sendMessage({op:'hello'}).then(v=>{if(n===seq&&v&&typeof v.enabled==='boolean')set(v.enabled)},()=>{})}catch(e){}};
hello();
addEventListener('pageshow',e=>{if(e.persisted)hello()});
})();
