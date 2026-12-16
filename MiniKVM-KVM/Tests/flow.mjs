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
const popup=await ctx.newPage()
await popup.setViewportSize({width:380,height:600})
await popup.goto(base)
await popup.waitForSelector('[data-op=bind]')
await popup.screenshot({path:'popup.png'})
ok(await popup.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'380px popup')
await popup.locator('[data-op=bind]').first().click()
await wait(350)
let win=await api(()=>chrome.windows.getLastFocused())
let A=(await tabList()).find(x=>x.url===site+'bb').id
await api(id=>chrome.tabs.update(id,{active:true}),A)
const newTab=await api(x=>chrome.tabs.create(x),{url:'about:blank',openerTabId:A,windowId:win.id})
await wait(200)
const B=newTab.id
const review=ctx.pages().find(t=>t!==a&&t!==popup)
await review.goto('https://claude.ai/review')
await api(url=>chrome.tabs.create({url,active:true}),base+'?list')
await wait(450)
const p=ctx.pages().find(x=>x.url()===base+'?list')
await wait(350)
const call=async (op,v={})=>p.evaluate(msg=>chrome.runtime.sendMessage(msg),{op,...v})
const state=async()=> (await call('state')).state
const s=await state();console.log('flow',JSON.stringify(s))
ok(s.windowId===win.id&&s.here,'popup指定')
ok(s.current===B,'新規一覧を作っても現在タブ維持')
const search=p.locator('input[type=search],input[placeholder]').first()
await search.fill('Akapen')
ok(await p.locator('[data-op=go][data-id="'+B+'"]:visible').count()>0&&!await p.locator('[data-op=go][data-id="'+A+'"]:visible').count(),'一覧の絞り込み')
await search.fill('')
await call('go',{id:B})
console.log('parent ids',await api(async()=> (await chrome.tabs.query({})).map(t=>[t.id,t.openerTabId])),await api(()=>chrome.storage.session.get()))
console.log('bb response',await call('bb'));ok((await state()).current===A,'開いた元のタブへ')
await call('go',{id:A})
await call('focus',{id:A,enabled:true})
await wait(270)
await a.reload()
await wait(400)
ok(!await a.locator('aside').first().isVisible(),'リロード時の整形')
const other=await api(()=>chrome.windows.create({url:'about:blank'}))
await api(x=>chrome.tabs.move(x.id,{windowId:x.w,index:-1}),{id:A,w:other.id})
await wait(470)
ok(await a.locator('aside').first().isVisible(),'専用窓から出たら整形解除')
ok(!(await state()).items.some(t=>t.id===A),'移動したIDが一覧から消える')
if(!popup.isClosed())await popup.close()
await wait(180)
ok(!(await call('close',{id:B})).ok,'最後のコンテンツタブを保護')
console.log('storage keys',await api(async()=>Object.keys(await chrome.storage.session.get())))
ok(!await api(async()=>/http:|https:|未送信|Akapen/.test(JSON.stringify(await chrome.storage.session.get()))),'本文・URL・タイトル未保存')
}finally{if(ctx)await ctx.close();rmSync(dir,{recursive:true,force:true})}
