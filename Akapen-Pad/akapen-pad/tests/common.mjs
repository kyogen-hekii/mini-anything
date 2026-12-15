import {pathToFileURL} from 'node:url';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
export const folder=process.env.PAD_RESULTS || fs.mkdtempSync(path.join(os.tmpdir(),'pad-ui-'));
export const {chromium}=await import(process.env.PAD_PLAYWRIGHT||'playwright');
export async function browserTest(fn) {
 const b=await chromium.launch({headless:true,executablePath:process.env.PAD_BROWSER||undefined});
 try{await fn(b)} finally {await b.close()}
}
export async function open(b,file,width=744,height=1001,embed=false){
 const page=await b.newPage({viewport:{width,height}});
 const errors=[];page.on('pageerror',e=>errors.push(String(e)));page.setDefaultTimeout(3500);
 await page.route(/^https?:/,r=>{errors.push('unexpected network');return r.abort()});
 let view=page;
 if(embed){
  await page.setContent('<body style="margin:0"><iframe id="wrap" sandbox="allow-scripts" style="border:0;width:100vw;height:100vh"></iframe></body>');
  await page.locator('iframe').evaluate((f,html)=>{f.srcdoc=html},fs.readFileSync(file,'utf8'));
  view=page.frames()[1]
 }else await page.goto(pathToFileURL(path.resolve(file)).href);
 await view.locator('#decide').waitFor().catch(e=>{console.log(errors);throw e});
 return {page,view,errors}
}
