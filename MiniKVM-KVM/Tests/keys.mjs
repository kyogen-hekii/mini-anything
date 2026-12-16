import {resolve,join} from 'node:path'
import {mkdtempSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
const {chromium}=await import(process.env.PW_MODULE || 'playwright')
const ext=resolve(process.argv[2]),dir=mkdtempSync(join(tmpdir(),'tabskvm-'))
const ok=(v,m)=>{if(!v)throw Error(m); console.log('ok',m)}
const wait=n=>new Promise(r=>setTimeout(r,n))
let ctx
try{
ctx=await chromium.launchPersistentContext(dir,{executablePath:process.env.CHROME_PATH,headless:true,channel:'chromium',args:['--host-resolver-rules=MAP * ~NOTFOUND','--no-proxy-server','--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking','--no-first-run'],viewport:{width:744,height:1001}})
ctx.setDefaultTimeout(5000)
await ctx.route(/^https?:/,route=>{
 const u=new URL(route.request().url())
 const title={'/bb':'bb ｜セッション一覧','/review':'Akapen Pad ｜新しい画面のレビュー','/chat':'ChatGPT ｜表示設定を確認','/pc':'PC専用'}[u.pathname]||'サンプル'
 return route.fulfill({contentType:'text/html;charset=utf-8',body:'<!doctype html><meta charset=utf-8><title>'+title+'</title><aside data-bb-sidebar style="width:130px">セッション</aside><aside data-bb-sidebar style="width:160px"><button>承認</button></aside><main style="height:3000px"><textarea></textarea><p>本文</p></main>'})
})
const sw=ctx.serviceWorkers()[0] || await ctx.waitForEvent('serviceworker')
const base=new URL('index.html',sw.url()).href
const api=(f,arg)=>sw.evaluate(f,arg)
console.log(await api(()=>navigator.userAgent))
const tabList=()=>api(()=>chrome.tabs.query({}))
const a=ctx.pages()[0],site='http://localhost:4321/'
await a.goto(site+'bb');await a.fill('textarea','未送信の日本語')
await a.evaluate(()=>scrollTo(0,730))
const b=await ctx.newPage();await b.goto('https://claude.ai/review')
const c=await ctx.newPage();await c.goto('https://chatgpt.com/chat')
const ui=await ctx.newPage();await ui.goto(base+'?list')
const call=(op,args={})=>ui.evaluate(m=>chrome.runtime.sendMessage(m),{op,...args})
await a.bringToFront();await wait(230)
const s=(await call('bind')).state,A=s.items[0].id,B=s.items[1].id,C=s.items[2].id
await call('pinBB',{id:A})
async function key(k,expected){
 await api(async k=>{
 const [tab]=await chrome.tabs.query({lastFocusedWindow:true,active:true})
 globalThis.__testCommand(k,tab)
 },k)
 await wait(200)
 let active=(await tabList()).find(t=>t.active&&t.windowId===s.windowId)
 console.log(k,active.id,active.url)
 ok(expected==='list'?active.url===base+'?list':active.id===expected,k+' routing')
}
await key('next',B);await key('list','list');await key('list',B)
await key('next',C);await key('bb',A);await key('bb',C);await key('prev',B)
const other=await api(()=>chrome.windows.create({focused:true,url:'about:blank'}))
await api(id=>chrome.windows.update(id,{focused:true}),other.id)
await wait(350)
ok(await api(async()=> (await chrome.windows.getLastFocused()).id)===other.id,'normal window foreground')
for(const k of ['next','prev','list','bb'])await key(k,B)
} finally {if(ctx)await ctx.close();rmSync(dir,{recursive:true,force:true})}
