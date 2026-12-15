import {browserTest,open,folder} from './common.mjs'
import {parseReply} from '../vendor/akapen-core/scripts/parse-reply.mjs'
import fs from 'node:fs'
import path from 'node:path'
import assert from 'node:assert/strict'
const round=JSON.parse(fs.readFileSync('examples/r01.json','utf-8'))
await browserTest(async b=>{
 const fresh=()=>open(b,'examples/Demo.html')
 const {page:p, errors}=await fresh()
 const wait=()=>p.waitForTimeout(800)
 const click=async selector=>{await p.locator(selector).first().click();await wait()}
 const title=()=>p.locator('h1').first().innerText()
 const selected=async v=>assert.equal(await p.locator('[data-opt="'+v+'"]').first().getAttribute('aria-pressed'),'true')
 const fill=async (id,v)=>{await p.locator(id).fill(v);await p.waitForTimeout(100)}
 const read=async()=>parseReply(await p.locator('#output').inputValue(),round)
 const at=async i=>assert.equal((await title()).trim(),round.marks[i].title)
 const blocked=async i=>{if(await p.locator('#decide').isEnabled())await click('#decide');await at(i)}
 try{
  await at(0);await selected('next')
  await click('[data-opt="all"]');await at(0);await selected('all')
  await p.reload();await p.locator('#decide').waitFor();await selected('all')
  await wait();await p.locator('#decide').dblclick({delay:36});await wait();await at(1)
  console.log('PASS select without decision, reload, double-click guard')
  await click('#undo');await at(0)
  await click('[data-opt="all"]');await click('#decide');await at(1)
  await click('[data-opt="eve"]');await click('[data-opt="other"]');await blocked(1)
  await fill('#reply','追加の案内');await click('#decide');await at(2)
  await click('[data-opt="fix"]');await blocked(2)
  await fill('#reply','確認方法を追記');await click('#decide');await at(3);await blocked(3)
  await fill('#value','入口で集合\n9時');await click('#decide')
  await fill('#global','全体の確認');const a=await read()
  assert.deepEqual(a.unknownLines,[]);assert.deepEqual(a.unseen,[])
  assert.equal(a.marks.invite.value,'all');assert.deepEqual(a.marks.notice.value,['book','eve','other'])
  assert.equal(a.marks.notice.reply,'追加の案内');assert.equal(a.marks.reception.reply,'確認方法を追記')
  assert.equal(a.marks.place.value,'入口で集合\n9時');assert.equal(a.marks.guide.status,'later');assert.equal(a.marks.size.status,'resolved')
  assert.equal(a.global,'全体の確認')
  await p.screenshot({path:path.join(folder,'summary.png')})
  console.log('PASS undo, multi, mandatory comment, fix, text, later, resolved, global and core parser')
  assert.deepEqual(errors,[])
 }catch(e){await p.screenshot({path:path.join(folder,'flow-error.png')});console.log((await p.locator('#app').innerText()).slice(0,520),errors);throw e}
 await p.close()
 for(const which of ['skip','defer','accept']){
  const {page:q,errors:err}=await fresh()
  const tap=async sel=>{await q.locator(sel).click();await q.waitForTimeout(800)}
  await q.waitForTimeout(700)
  await tap('#'+(which==='accept'?'decide':which));await tap('#index')
  const x=parseReply(await q.locator('#output').inputValue(),round)
  assert.equal(x.unseen.includes('invite'),which==='skip')
  assert.equal(x.marks.invite.status,which==='defer'?'deferred':'accepted')
  assert(x.unseen.includes('notice'))
  await tap('#copy')
  assert(await q.locator('#confirm[open]').count())
  assert.deepEqual(err,[]);await q.close()
  console.log('PASS '+which+' and unseen guard')
 }
})
