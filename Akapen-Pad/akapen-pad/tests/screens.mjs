import assert from 'node:assert/strict'
import path from 'node:path'
import {open,browserTest,folder} from './common.mjs'
await browserTest(async b=>{
 for(const file of process.argv.slice(2)){
  const {page,view,errors}=await open(b,file);
  const tag=path.basename(file,'.html')
  async function geometry(w,h,scale){
   await page.setViewportSize({width:w,height:h})
   await page.waitForTimeout(140)
   const g=await view.evaluate(()=>{
    const rect=s=>document.querySelector(s).getBoundingClientRect(),sc=document.querySelector('#scroll')
    const bar=rect('.bar')
    return {win:innerWidth,body:document.documentElement.scrollWidth,sc:[sc.clientWidth,sc.scrollWidth],text:getComputedStyle(document.querySelector('h1')).fontSize,bar:[bar.y,bar.bottom],buttons:[...document.querySelectorAll('.top button,.bar button')].filter(el=>el.getClientRects().length).map(e=>{const r=e.getBoundingClientRect();return [e.id,r.x,r.y,r.right,r.bottom]})}
   })
   console.log(tag,w,h,scale,JSON.stringify(g))
   await page.screenshot({path:path.join(folder,tag+'-'+w+'-'+scale+'.png')})
   assert(g.body<=w+2 && g.sc[1]<=g.sc[0]+3 && g.bar[1]<=h+1 && g.bar[0]>h*.5);
   assert(g.buttons.every(([_,x,y,r,d])=>x>=-1&&y>=-1&&r<=w+1&&d<=h+1))
  }
  for(const [w,h] of [[744,1001],[520,780],[1280,1440],[375,667],[960,660]])await geometry(w,h,'std')
  const initial=await page.locator('h1').innerText()
  await page.mouse.move(260,315);await page.mouse.wheel(0,680);await page.waitForTimeout(300)
  assert.equal(await page.locator('h1').innerText(),initial)
  for(let i=0;i<4;i++){if(await page.locator('#larger').isEnabled())await page.locator('#larger').click()}
  for(const [w,h] of [[520,780],[744,1001],[375,667]])await geometry(w,h,'big')
  assert.deepEqual(errors,[]);await page.close()
  const em=await open(b,file,710,840,true);
  assert.deepEqual(em.errors,[]);await em.page.close()
  console.log('PASS layout, wheel, zoom, sandbox',tag)
 }
})
