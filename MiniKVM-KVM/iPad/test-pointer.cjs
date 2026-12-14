// Reconstruct the target's integer pixel conversion without sending input.
const assert=require('node:assert/strict');
const text=require('node:fs').readFileSync(__dirname+'/mini.js','utf8');
const piece=(a,b)=>{const i=text.indexOf(a),j=text.indexOf(b,i);assert(i>=0&&j>i);return text.slice(i,j)};
const make=Function('src','sink','crop',`
const temp=null,valid=()=>true,clamp=(v,a,b)=>Math.max(a,Math.min(v,b));
${piece(' function axis(', ' let lastPointer=')}
return {project,local,inside}
`);
const views=[[744,540,0,239.5],[744,1001,.5,0],[1001,480,16.75,30.25],[634,304,5.375,60.625]];
const crops=[[0,0,1,1],[.041,.018,.491,.981],[.168,.118,.358,.79],[.83,.7,.17,.3],[.01,.9,.12,.1]];
const values=[-10,-1,-.02,0,.001,.25,.5,.75,.999,1,1.01,2,10];
let count=0;
for(const [W,H,left,top] of views)for(const [x,y,w,h] of crops){
 const src={offsetWidth:W,offsetHeight:H,videoWidth:2560,videoHeight:1440};
 const sink={getBoundingClientRect:()=>({left,top,width:W,height:H})};
 const {project,inside,local}=make(src,sink,{x,y,w,h});
 const scale=Math.min(W/2560,H/1440),dw=2560*scale,dh=1440*scale;
 const calc=(v,origin,view,extent)=>(Math.round(v-origin)-Math.round((view-extent)/2))/Math.round(extent);
 for(const u of values)for(const v of values){
   const a=project({x:u,y:v});
   const rx=calc(a.clientX,left,W,dw),ry=calc(a.clientY,top,H,dh);
   assert(inside(local({x:rx,y:ry})));
   assert.equal(rx,a.x);assert.equal(ry,a.y);
   if(u===.5&&v===.5){
     assert(Math.abs(rx-x-w/2)<=.51/Math.round(dw));
     assert(Math.abs(ry-y-h/2)<=.51/Math.round(dh));
   }
   count++;
 }
 assert.equal(project({x:NaN,y:.5}),null);
 src.offsetWidth=0;assert.equal(project({x:0,y:0}),null)
}
console.log('PASS',count,'pointer coordinates');
