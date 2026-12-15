import {buildPad} from '../scripts/build-pad.mjs';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import assert from 'node:assert/strict';
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'akapen-test-'));
try{
 for(const f of ['r01.doc.md','r01.json','r01.cards.json'])fs.copyFileSync('examples/'+f,path.join(tmp,f));
 const input=path.join(tmp,'r01.json'), cp=path.join(tmp,'r01.cards.json'),out=path.join(tmp,'a.html');
 const original=fs.readFileSync(input,'utf8'), origCards=fs.readFileSync(cp,'utf8');
 await buildPad({input,out});assert.ok(fs.readFileSync(out,'utf8').includes('先頭の1人'));
 assert.equal(fs.readFileSync(input,'utf8'),original);assert.equal(fs.readFileSync(cp,'utf8'),origCards);
 console.log('PASS original unchanged');
 await assert.rejects(buildPad({input,out,cards:out+'.missing'}));
 await assert.rejects(buildPad({input,out:input}));assert.equal(fs.readFileSync(input,'utf8'),original);
 console.log('PASS explicit missing cards & input guard');
 let r=JSON.parse(original); r.marks[0].id=r.marks[1].id;
 fs.writeFileSync(input,JSON.stringify(r));await assert.rejects(buildPad({input,out}));
 console.log('PASS duplicate id rejected');
 fs.writeFileSync(input,original);fs.writeFileSync(cp,JSON.stringify({marks:{invite:{id:'badID',state:'resolved',proposed:'all',options:{all:{label:'wronglabel',value:'bad'},next:{effect:'text</script><script>window.BAD=true</script>'}}}}}));
 await buildPad({input,out});const doc=fs.readFileSync(out,'utf8');
 assert(!doc.includes('wronglabel')&&!doc.includes('badID')&&!doc.includes('</script><script>window.BAD=true'));
 console.log('PASS presentation overlay isolation and script encoding');
}finally{fs.rmSync(tmp,{recursive:true,force:true})}
