// Offline regression checks. Uses the production functions, never connects to a KVM.
const fs=require('node:fs'),assert=require('node:assert/strict');
const text=fs.readFileSync(__dirname+'/mini.js','utf8');
function section(a,b){const x=text.indexOf(a),y=text.indexOf(b,x);assert(x>=0&&y>x);return text.slice(x,y)}
const scroll=section(' let speed=0',' function editMove');

function run(gesture,inertia=true,frameMs=16){
 let t=100,cb,due,history=[];
 const stats={wheel:0,coasts:0},opts={speed:{value:3},reverse:{checked:false},inertia:{checked:inertia}};
 const simulate=Function('setTimeout','clearTimeout','performance','sink','$','stats',`
 const src={videoHeight:1440},pad={clientHeight:836},crop={h:.981},window={},document={},pos={},temp=null;
 let scrollTimer=0;
 const clamp=(n,a,b)=>Math.min(b,Math.max(a,n)),ready=()=>true;
 class WheelEvent{constructor(type,opts){this.deltaY=opts.deltaY}}
 ${scroll}
 lastMove=performance.now();
 return {wheel,glide,stopScroll};`);
 const sim=simulate((f,delay)=>(cb=f,due=t+delay,1),()=>cb=null,{now:()=>t},{dispatchEvent:e=>history.push([t,e.deltaY])},s=>opts[s.slice(1)],stats);
 function frame(){const end=t+frameMs;while(cb&&due<=end){t=due;const f=cb;cb=null;f()}t=end}
 for(const dy of gesture){frame();if(dy==='release')sim.glide();else if(dy==='brake')sim.stopScroll();else if(dy)sim.wheel(dy)}
 const count=history.length;
 for(let i=0;i<90;i++)frame();
 for(let i=1;i<history.length;i++)assert(history[i][0]-history[i-1][0]>=56);
 return {history,count,stats}
}

const flick=[...Array(10).fill(24),'release'];
const coast=run(flick),brake=run([...flick,0,'brake']),slow=run([...Array(25).fill(4),'release']);
const fast=run(flick,false);
console.log('slow',slow.history,'flick',coast.history,'no glide',fast.history,'brake',brake.history);
assert(coast.history.length>fast.history.length);
assert.equal(brake.history.length,brake.count);
assert(slow.history.length>=3 && slow.history.length<coast.history.length);
assert(run([36,36,36,0,0,0,0,-36,-36,-36,'release']).history.at(-1)[1]<0);
assert.equal(run([10,1,'brake']).history.length,1);
assert.equal(run([0,0,'release']).history.length,0);
assert(run([...Array(100).fill(25),'release']).history.length<32);
// Coasting must stop on a new touch even when the screen refresh rate changes.
for (const ms of [8,16,17,33]) {
  const n=Math.round(200/ms);
  const fastSwipe=Array(n).fill(220/n);
  const paused=run([...fastSwipe,...Array(Math.ceil(165/ms)).fill(0),'release'],true,ms);
  assert.equal(paused.stats.coasts,0);
  const held=run([...fastSwipe,'release','brake'],true,ms);
  assert.equal(held.count,held.history.length);
  const back=run([...fastSwipe,...fastSwipe.map(y=>-y),'release'],true,ms);
  const firstBack=back.history.findIndex(([,dy])=>dy<0);
  assert(firstBack>=0 && back.history.slice(firstBack).every(([,dy])=>dy<0));
}
// Small opposite deltas must not start a reverse pulse or reset the clock.
const bumps=run([10,3,3,3,-.4,4,4,4,-.4,3,3,3,3,3,'release']);
assert(bumps.history.length>=2 && bumps.history.every(([,dy])=>dy>0));
const turn=run([8,4,3,2,-.7,-.7,-.7,-.7,-1,-1,-1,-1,-1,'release']);
assert(turn.history.at(-1)[1]<0);
// Evenly dragging for 1.65 s must not cause a long pause halfway through.
for(const ms of [8,16,17,33]){
  const gesture=Array(Math.floor(1650/ms)).fill(.142*ms);
  const h=run([...gesture,'release'],true,ms).history;
  assert(h.length>=13 && h.length<=16);
  for(let j=1;j<h.length;j++)assert(h[j][0]-h[j-1][0]<=128);
}
const connectionLost=Function('q','vid',section(' function connectionLost()', " $('#lost').onclick")+'return connectionLost()');
assert.equal(connectionLost(()=>null,{srcObject:{active:true}}),false);
assert.equal(connectionLost(()=>null,{srcObject:{active:false}}),true);
assert.equal(connectionLost(()=>({getClientRects:()=>[1]}),{srcObject:{active:true}}),true);
console.log('PASS');
