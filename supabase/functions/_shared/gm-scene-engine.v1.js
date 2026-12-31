/* GM Masası – Prosedürel Sahne Motoru v1.8.0 (şema 1). Bağımlılık yok, çevrimdışı çalışır. */
(function(g){'use strict';
const SV=1,GV='1.8.0',TYPES={orman:'Orman',magara:'Mağara',han:'Han',zindan:'Zindan',koy:'Köy / Kasaba',mahalle:'Şehir Mahallesi',pazar:'Pazar / Çarşı',tapinak:'Tapınak',demirci:'Demirci Atölyesi',mezarlik:'Mezarlık',liman:'Liman / Rıhtım',kale:'Kale / Hisar',maden:'Maden / Ocak',kanalizasyon:'Kanalizasyon',buyucu_kulesi:'Büyücü Kulesi',bataklik:'Bataklık / Sazlık',col:'Çöl / Vaha / Kanyon',tundra:'Kar / Buzul / Tundra',harabe:'Harabe / Kayıp Şehir',gemi:'Gemi / Güverte',malikane:'Malikâne / Saray',kale_alti_zindan:'Kale Altı Zindanı',tarikat_mabedi:'Tarikat Mabedi'};
const KINDS={pc:'Oyuncu',ally:'Dost NPC',neutral:'Tarafsız NPC',enemy:'Düşman',object:'Nesne'};
const OBJ={chest:'Sandık',table:'Masa',door:'Kapı',tree:'Ağaç',rock:'Kaya',pillar:'Sütun',stairs:'Merdiven',altar:'Sunak',fireplace:'Şömine',barrel:'Fıçı'};
const FC={pc:'#4aa3ff',ally:'#4fd06a',neutral:'#e6c84a',enemy:'#ef5b5b'},C=24,ID=/^[\w-]{1,64}$/;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ACTOR_ID=/^(?:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|npc:[a-z0-9][a-z0-9_-]{0,78})$/i;
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function H(s){let h=1779033703^s.length;for(let i=0;i<s.length;i++){h=Math.imul(h^s.charCodeAt(i),3432918353);h=h<<13|h>>>19}h=Math.imul(h^h>>>16,2246822507);h=Math.imul(h^h>>>13,3266489909);return(h^h>>>16)>>>0}
function RNG(seed){let a=H(String(seed));const f=()=>{a=a+0x6D2B79F5|0;let t=Math.imul(a^a>>>15,1|a);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296};f.i=(lo,hi)=>lo+Math.floor(f()*(hi-lo+1));f.p=a=>a[Math.floor(f()*a.length)];f.r=(lo,hi)=>lo+f()*(hi-lo);return f}
const rd=v=>Array.isArray(v)?v.map(rd):v&&typeof v==='object'?Object.fromEntries(Object.entries(v).map(([k,x])=>[k,rd(x)])):typeof v==='number'?(Math.round(v*100)/100||0):v;
const cl=(v,a,b)=>Math.max(a,Math.min(b,v)),hit=(a,b,p=0)=>a.x-p<b.x+b.w&&a.x+a.w+p>b.x&&a.y-p<b.y+b.h&&a.y+a.h+p>b.y;
const scenePathDistance=(points,x,y)=>{
 let best=Infinity;
 for(let i=0;i<points.length-1;i++){
  const a=points[i],b=points[i+1],dx=b.x-a.x,dy=b.y-a.y;
  const t=cl(((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy||1),0,1);
  best=Math.min(best,Math.hypot(x-a.x-dx*t,y-a.y-dy*t));
 }
 return best;
};
const sceneNearestPathPoint=(points,x,y)=>{
 let best=null,dist=Infinity;
 for(let i=0;i<points.length-1;i++){
  const a=points[i],b=points[i+1],dx=b.x-a.x,dy=b.y-a.y;
  const t=cl(((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy||1),0,1);
  const p={x:a.x+dx*t,y:a.y+dy*t},d=Math.hypot(x-p.x,y-p.y);
  if(d<dist){dist=d;best=p}
 }
 return best||{x,y};
};
function wall(out,x1,y1,x2,y2,gaps=[]){
 const horizontal=Math.abs(y2-y1)<=Math.abs(x2-x1),fixed=horizontal?y1:x1;
 const start=horizontal?x1:y1,end=horizontal?x2:y2,dir=Math.sign(end-start)||1;
 const lo=Math.min(start,end),hi=Math.max(start,end);
 const blocked=gaps.map(g=>[Math.max(lo,Math.min(g[0],g[1])),Math.min(hi,Math.max(g[0],g[1]))]).filter(g=>g[1]>g[0]).sort((a,b)=>a[0]-b[0]);
 let cursor=lo;
 const add=(a,b)=>{if(b-a>.015){const p=dir>0?a:b,q=dir>0?b:a;out.push(horizontal?[p,fixed,q,fixed]:[fixed,p,fixed,q])}};
 for(const gap of blocked){if(gap[0]>cursor)add(cursor,gap[0]);cursor=Math.max(cursor,gap[1])}
 if(cursor<hi)add(cursor,hi);
}
/* ---------- ORMAN ---------- */
function genForest(r,W,H){
 const n=r.i(3,4),kinds=['stone_circle','ruin','camp','pond','watch_hut'];
 const path=[
  {x:-1,y:H*.47+r.r(-1,1)},
  {x:W*.18,y:H*.51+r.r(-1.2,1.2)},
  {x:W*.37,y:H*.46+r.r(-1.2,1.2)},
  {x:W*.58,y:H*.53+r.r(-1.2,1.2)},
  {x:W*.81,y:H*.48+r.r(-1.2,1.2)},
  {x:W+1,y:H*.52+r.r(-1,1)}
 ];
 const roadY=x=>{
  const xx=cl(x,0,W);
  for(let i=0;i<path.length-1;i++){
   const a=path[i],b=path[i+1];
   if(xx>=a.x&&xx<=b.x){const t=(xx-a.x)/(b.x-a.x);return a.y+(b.y-a.y)*t}
  }
  return H*.5;
 };
 const clearings=[];
 for(let k=0;k<n;k++){
  const x=cl(W*(.12+.76*k/Math.max(1,n-1))+r.r(-.65,.65),4.8,W-4.8);
  const rx=r.r(3.15,4.05),ry=r.r(2.55,3.25),base=roadY(x);
  const preferred=k%2===0?-1:1;
  let chosen=null;
  for(const side of [preferred,-preferred]){
   const y=base+side*(ry+2.25);
   if(y<ry+1||y>H-ry-1)continue;
   if(scenePathDistance(path,x,y)<ry+1.7)continue;
   const overlaps=clearings.some(c=>Math.hypot((x-c.x)/(rx+c.rx+1.7),(y-c.y)/(ry+c.ry+1.7))<1);
   if(overlaps)continue;
   chosen={x,y,rx,ry,kind:kinds[k],angle:r.r(0,6.283),side};
   break;
  }
  if(!chosen){
   const side=base>H*.5?-1:1,y=cl(base+side*(ry+2.0),ry+1,H-ry-1);
   if(scenePathDistance(path,x,y)>=ry+1.35&&!clearings.some(c=>Math.hypot((x-c.x)/(rx+c.rx+1.4),(y-c.y)/(ry+c.ry+1.4))<1))
    chosen={x,y,rx,ry,kind:kinds[k],angle:r.r(0,6.283),side};
  }
  if(chosen)clearings.push(chosen);
 }
 const accessPaths=[];
 clearings.forEach(c=>{
  const near=sceneNearestPathPoint(path,c.x,c.y);
  const toward=near.y>=c.y?1:-1;
  const edge={x:c.x,y:c.y+toward*(c.ry+.42)};
  const bend={x:(near.x+edge.x)/2+r.r(-.45,.45),y:(near.y+edge.y)/2+r.r(-.45,.45)};
  c.access=[near,bend,edge];
  accessPaths.push(c.access);
 });
 const inClearing=(x,y,p=0)=>clearings.some(c=>((x-c.x)/(c.rx+p))**2+((y-c.y)/(c.ry+p))**2<1);
 const nearAccess=(x,y,p=0)=>accessPaths.some(a=>scenePathDistance(a,x,y)<p);
 const trees=[];
 for(let i=0;i<4200&&trees.length<190;i++){
  const x=r.r(.5,W-.5),y=r.r(.5,H-.5),q=r.r(.8,2.05);
  if(inClearing(x,y,q*.5+1.05)||scenePathDistance(path,x,y)<q+1.25||nearAccess(x,y,q+.65))continue;
  if(trees.some(t=>Math.hypot(t.x-x,t.y-y)<t.r+q+.55))continue;
  trees.push({x,y,r:q,k:r()<.34?1:0});
 }
 trees.sort((a,b)=>a.y-b.y);
 const scattered=[];
 const sc=(count,min,max)=>{
  const out=[];
  for(let i=0,tries=0;tries<count*24&&out.length<count;tries++){
   const x=r.r(.45,W-.45),y=r.r(.45,H-.45),q=r.r(min,max);
   if(inClearing(x,y,q+1.05)||scenePathDistance(path,x,y)<q+1.05||nearAccess(x,y,q+.65))continue;
   if(trees.some(t=>Math.hypot(t.x-x,t.y-y)<t.r*.72+q+.2))continue;
   if(scattered.some(t=>Math.hypot(t.x-x,t.y-y)<t.r+q+.22))continue;
   const item={x,y,r:q,a:r.i(0,359)};
   out.push(item);scattered.push(item);
  }
  return out;
 };
 const bushes=sc(44,.35,.72),rocks=sc(18,.3,.82),stumps=sc(7,.35,.55),flowers=sc(64,.08,.14);
 return{clearings,path,trees,bushes,rocks,stumps,flowers};
}

/* ---------- MAĞARA ---------- */
function genCave(r,W,H){
 const g=Array.from({length:H},()=>Array(W).fill(0)),R=[],target=r.i(6,8);
 for(let t=0;t<180&&R.length<target;t++){
  const rx=r.r(2.9,6.4),ry=r.r(2.5,4.8),x=r.r(rx+2,W-rx-2),y=r.r(ry+2,H-ry-2);
  if(R.some(o=>Math.hypot((o.x-x)/(o.rx+rx+2.4),(o.y-y)/(o.ry+ry+2.1))<1))continue;
  R.push({x,y,rx,ry,ph:r.r(0,6.28),k:r.i(2,5),am:r.r(.15,.30)});
 }
 const roomKinds=['water_cavern','crystal_grotto','fossil_bed','fungal_garden','shrine','echo_chamber'];
 R.forEach((o,i)=>{
  o.kind=roomKinds[i%roomKinds.length];
  for(let j=0;j<H;j++)for(let x=0;x<W;x++){
   const dx=(x+.5-o.x)/o.rx,dy=(j+.5-o.y)/o.ry,rad=1+o.am*Math.sin(Math.atan2(dy,dx)*o.k+o.ph);
   if(dx*dx+dy*dy<rad*rad)g[j][x]=1;
  }
 });
 const carve=(a,b)=>{
  let x=Math.round(a.x),y=Math.round(a.y),tx=Math.round(b.x),ty=Math.round(b.y);
  for(let n=0;n<700&&(x!==tx||y!==ty);n++){
   g[y][x]=1;const dx=tx-x,dy=ty-y,hz=Math.abs(dx)>Math.abs(dy)?r()<.78:r()<.22;
   if(hz&&dx)x+=Math.sign(dx);else if(dy)y+=Math.sign(dy);else x+=Math.sign(dx);
  }
  g[ty][tx]=1;
 };
 for(let i=1;i<R.length;i++){
  let best=0,bd=Infinity;
  for(let j=0;j<i;j++){const d=Math.hypot(R[i].x-R[j].x,R[i].y-R[j].y);if(d<bd){bd=d;best=j}}
  carve(R[i],R[best]);
 }
 if(R.length>3)carve(R[0],R[R.length-1]);
 for(let i=0;i<W;i++)g[0][i]=g[H-1][i]=0;
 for(let j=0;j<H;j++)g[j][0]=g[j][W-1]=0;
 const floor=(x,y)=>x>=0&&y>=0&&x<W&&y<H&&g[y][x]===1,edge=[],floorCells=[];
 for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(floor(x,y)){
  floorCells.push([x,y]);
  if(!floor(x-1,y)||!floor(x+1,y)||!floor(x,y-1)||!floor(x,y+1))edge.push([x,y]);
 }
 const stalagmites=[],crystals=[],pebbles=[],puddles=[],dark=[];
 const targetStalagmites=r.i(9,14);
 for(let tries=0;tries<1800&&stalagmites.length<targetStalagmites;tries++){
  const e=r.p(edge),candidate={x:e[0]+.5+r.r(-.18,.18),y:e[1]+.5+r.r(-.18,.18),s:r.r(.25,.5)};
  if(stalagmites.some(p=>Math.hypot(p.x-candidate.x,p.y-candidate.y)<1.35))continue;
  stalagmites.push(candidate);
 }
 const targetCrystals=r.i(4,6);
 for(let tries=0;tries<1200&&crystals.length<targetCrystals;tries++){
  const e=r.p(edge),candidate={x:e[0]+.5,y:e[1]+.5,c:r.p(['#6fe3ff','#c58bff','#8affc1','#ffd27a']),n:r.i(2,5),a:r.i(0,359)};
  if(stalagmites.some(p=>Math.hypot(p.x-candidate.x,p.y-candidate.y)<1.45))continue;
  if(crystals.some(p=>Math.hypot(p.x-candidate.x,p.y-candidate.y)<1.9))continue;
  crystals.push(candidate);
 }
 const waterRoom=R.find(o=>o.kind==='water_cavern')||R[0];
 if(waterRoom)puddles.push({x:waterRoom.x,y:waterRoom.y,rx:Math.min(waterRoom.rx*.54,2.7),ry:Math.min(waterRoom.ry*.48,2.05),kind:'underground_lake'});
 for(let i=0,tries=0;tries<900&&pebbles.length<150;tries++){
  const e=r.p(floorCells),x=e[0]+r(),y=e[1]+r();
  if(waterRoom&&((x-waterRoom.x)/(waterRoom.rx*.72))**2+((y-waterRoom.y)/(waterRoom.ry*.72))**2<1)continue;
  if(stalagmites.some(p=>Math.hypot(p.x-x,p.y-y)<.5)||crystals.some(p=>Math.hypot(p.x-x,p.y-y)<.55)||pebbles.some(p=>Math.hypot(p.x-x,p.y-y)<.34))continue;
  pebbles.push({x,y,r:r.r(.05,.13)});
 }
 const echo=R.find(o=>o.kind==='echo_chamber');
 if(echo)dark.push({x:echo.x+echo.rx*.5,y:echo.y-echo.ry*.35,r:Math.min(echo.rx,echo.ry)*.42});
 return{grid:g.map(row=>row.map(v=>v?'.':'#').join('')),rooms:R.map(o=>({x:o.x,y:o.y,rx:o.rx,ry:o.ry,kind:o.kind})),stalagmites,crystals,pebbles,puddles,dark};
}

/* ---------- HAN ---------- */
function genInn(r,W,H){
 const bw=r.i(28,35),bh=r.i(18,23),bx=r.i(1,Math.max(1,W-bw-1)),by=r.i(1,Math.max(1,H-bh-3));
 const layout=r.i(0,2),px=bx+Math.round(bw*[.58,.64,.70][layout]),py=by+Math.round(bh*r.r(.40,.60));
 const hall={x:bx,y:by,w:px-bx,h:bh},kit={x:px,y:by,w:bx+bw-px,h:py-by},sto={x:px,y:py,w:bx+bw-px,h:by+bh-py},walls=[];
 const dS=bx+r.i(3,hall.w-5),pdY=by+bh-4,kdX=px+r.i(2,Math.max(2,kit.w-4));
 wall(walls,bx,by,bx+bw,by);wall(walls,bx,by+bh,bx+bw,by+bh,[[dS,dS+2]]);
 wall(walls,bx,by,bx,by+bh);wall(walls,bx+bw,by,bx+bw,by+bh);
 wall(walls,px,by,px,by+bh,[[pdY,pdY+2]]);wall(walls,px,py,bx+bw,py,[[kdX,kdX+2]]);
 const splitY=by+Math.floor(bh*.66),gapX=bx+Math.max(3,Math.floor(hall.w*.72));
 wall(walls,bx,splitY,px,splitY,[[gapX,gapX+2]]);
 const doors=[{x:dS,y:by+bh,o:'h',w:2,main:1},{x:px,y:pdY,o:'v',w:2},{x:kdX,y:py,o:'h',w:2},{x:gapX,y:splitY,o:'h',w:2,sleeping:1}],win=[];
 for(let x=bx+3;x<px-2;x+=r.i(4,6)){win.push({x,y:by,o:'h'});if(Math.abs(x-dS-1)>3)win.push({x,y:by+bh,o:'h'})}
 for(let y=by+4;y<by+bh-3;y+=r.i(5,7))win.push({x:bx,y,o:'v'});
 win.push({x:bx+bw,y:by+3,o:'v'},{x:bx+bw,y:py+3,o:'v'});
 const bs=r.p(['N','E']),len=r.i(7,10),bar=bs==='N'?{x:px-len-1.5,y:by+.6,w:len,h:1.1}:{x:px-1.7,y:by+2,w:1.1,h:len};
 const stools=[];
 for(let i=0;i<Math.floor(len/1.55);i++)stools.push(bs==='N'?{x:bar.x+.9+i*1.55,y:by+2.5}:{x:px-3,y:by+2.9+i*1.55});
 const fire={x:bx+.25,y:by+2.4,w:1.6,h:2.7},oven={x:bx+bw-1.85,y:by+2,w:1.6,h:2.6};
 const counter={x:kit.x+kit.w/2-1.6,y:kit.y+kit.h-2.8,w:3.2,h:1.1};
 const doorBoxes=doors.map(d=>d.o==='h'?{x:d.x-1,y:d.y-.8,w:3,h:1.6}:{x:d.x-1.2,y:d.y-1,w:2.4,h:2});
 const barBox={x:bar.x-.12,y:bar.y-.12,w:bar.w+.24,h:bar.h+.24};
 const fixed=[barBox,{x:fire.x-.65,y:fire.y-.65,w:fire.w+1.3,h:fire.h+1.3},
  {x:oven.x-.3,y:oven.y-.3,w:oven.w+.6,h:oven.h+.6},counter,
  {x:gapX-1,y:splitY-.9,w:2.2,h:2.4},...doorBoxes];
 const stoolFootprints=stools.map(t=>({x:t.x-.42,y:t.y-.42,w:.84,h:.84}));
 const tables=[],tableFootprints=[],tableTarget=r.i(4,7);
 for(let i=0;i<1800&&tables.length<tableTarget;i++){
  const round=r()<.38,t={x:r.r(bx+2.9,px-2.9),y:r.r(by+2.8,splitY-2.15),round,v:r()<.4};
  const footprint={x:t.x-1.55,y:t.y-1.55,w:3.1,h:3.1};
  if(fixed.some(o=>hit(footprint,o,.08))||stoolFootprints.some(o=>hit(footprint,o,.08))||
     tableFootprints.some(o=>hit(footprint,o,.04)))continue;
  tables.push(t);
  tableFootprints.push(footprint);
 }
 const rugs=[];
 for(let i=0,n=r.i(1,3),tries=0;tries<n&&rugs.length<n&&tries<220;tries++){
  const u={x:r.r(bx+4,px-4),y:r.r(by+4,splitY-2.4),rx:r.r(1.5,2.4),ry:r.r(1,1.6),c:r.i(0,3)};
  const footprint={x:u.x-u.rx,y:u.y-u.ry,w:u.rx*2,h:u.ry*2};
  if(fixed.some(o=>hit(footprint,o,.1))||tableFootprints.some(o=>hit(footprint,o,.08))||
     stoolFootprints.some(o=>hit(footprint,o,.1))||
     rugs.some(p=>hit(footprint,{x:p.x-p.rx,y:p.y-p.ry,w:p.rx*2,h:p.ry*2},.15)))continue;
  rugs.push(u);
 }
 const sleep={x:bx+1,y:splitY+.35,w:hall.w-2,h:by+bh-splitY-.7,beds:[]};
 const bedCount=cl(Math.floor((sleep.w-1)/2.5),2,5);
 for(let i=0;i<bedCount;i++)sleep.beds.push({x:sleep.x+.55+i*(sleep.w-1.7)/bedCount,y:sleep.y+Math.max(.5,(sleep.h-2.0)/2),w:Math.max(1.05,(sleep.w-1.8)/bedCount-.25),h:Math.min(2.0,sleep.h-.8),cover:r.i(0,2)});
 const stairs={x:sto.x+sto.w-4.2,y:sto.y+1,w:3.4,h:2.4,sleeping:sleep},barrels=[];
 for(let i=0,n=r.i(6,9);i<900&&barrels.length<n;i++){
  const z=r()<.7?sto:kit,x=r.r(z.x+1.15,z.x+z.w-1.15),y=r.r(z.y+1,z.y+z.h-1),box={x:x-.5,y:y-.5,w:1,h:1};
  if(hit(box,stairs,.2)||hit(box,oven,.4)||hit(box,counter,.35)||doorBoxes.some(d=>hit(box,d,.1))||
     barrels.some(o=>hit(box,{x:o.x-.5,y:o.y-.5,w:1,h:1},.04)))continue;
  barrels.push({x,y});
 }
 const storageProps=[];
 for(let i=0,n=r.i(1,3),tries=0;tries<n&&storageProps.length<n&&tries<240;tries++){
  const x=r.r(sto.x+1.6,sto.x+sto.w-1.6),y=r.r(sto.y+3.65,sto.y+sto.h-.8),box={x:x-.48,y:y-.48,w:.96,h:.96};
  if(hit(box,stairs,.2)||hit(box,oven,.2)||hit(box,counter,.2)||doorBoxes.some(d=>hit(box,d,.1))||
     barrels.some(p=>hit(box,{x:p.x-.45,y:p.y-.45,w:.9,h:.9},.15))||
     storageProps.some(p=>hit(box,{x:p.x-.48,y:p.y-.48,w:.96,h:.96},.04)))continue;
  storageProps.push({x,y,kind:i%2?'sack':'crate'});
 }
 const porch={x:dS-1.5,y:by+bh+.08,w:5,h:1.35};
 return{building:{x:bx,y:by,w:bw,h:bh,style:r.i(0,3),layout,porch,sign:{x:dS+1,y:by+bh-1.2}},hall,kitchen:kit,store:sto,walls,doors,windows:win,bar,barSide:bs,stools,fireplace:fire,oven,counter,tables,rugs,stairs,barrels,storageProps};
}

/* ---------- ZİNDAN ---------- */
function genDungeon(r,W,H){
 const g=Array.from({length:H},()=>Array(W).fill('#')),lv=[];
 (function sp(x,y,w,h,d){
  if(d>3||(w<14&&h<12)||(d>1&&r()<.15)){lv.push({x,y,w,h});return}
  const vertical=w>h*1.25?1:h>w*1.25?0:r()<.5;
  if(vertical){if(w<14){lv.push({x,y,w,h});return}const c=r.i(6,w-6);sp(x,y,c,h,d+1);sp(x+c,y,w-c,h,d+1)}
  else{if(h<12){lv.push({x,y,w,h});return}const c=r.i(5,h-5);sp(x,y,w,c,d+1);sp(x,y+c,w,h-c,d+1)}
 })(1,1,W-2,H-2,0);
 const roles=['guard','cells','crypt','library','barracks','treasury','storage'];
 const rooms=lv.map(l=>{
  const w=r.i(4,Math.max(4,l.w-3)),h=r.i(4,Math.max(4,l.h-3));
  return{x:l.x+r.i(1,Math.max(1,l.w-w-1)),y:l.y+r.i(1,Math.max(1,l.h-h-1)),w,h,kind:r.p(roles)};
 });
 rooms.forEach(o=>{for(let y=o.y;y<o.y+o.h;y++)for(let x=o.x;x<o.x+o.w;x++)g[y][x]='.'});
 const center=o=>({x:Math.floor(o.x+o.w/2),y:Math.floor(o.y+o.h/2)});
 const connect=(a,b)=>{
  let{x,y}=center(a);const t=center(b),horizontalFirst=r()<.5;
  const move=axis=>{while(axis?x!==t.x:y!==t.y){if(g[y][x]==='#')g[y][x]=',';if(axis)x+=Math.sign(t.x-x);else y+=Math.sign(t.y-y)}};
  if(horizontalFirst){move(1);move(0)}else{move(0);move(1)}
 };
 for(let i=1;i<rooms.length;i++)connect(rooms[i-1],rooms[i]);
 for(let k=0;k<3&&rooms.length>3;k++)connect(r.p(rooms),r.p(rooms));
 const big=rooms.reduce((a,b)=>a.w*a.h>=b.w*b.h?a:b);big.kind='ritual';
 const remaining=rooms.filter(o=>o!==big).sort((a,b)=>b.w*b.h-a.w*a.h);
 roles.forEach((role,i)=>{if(remaining[i])remaining[i].kind=role});
 const cell=(x,y)=>g[y]&&g[y][x],doors=[];
 for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(g[y][x]===','){
  const vertical=cell(x,y-1)==='.'||cell(x,y+1)==='.',horizontal=cell(x-1,y)==='.'||cell(x+1,y)==='.';
  if((vertical&&!horizontal)||(horizontal&&!vertical))
   if(!doors.some(d=>Math.abs(d.x-x)<2&&Math.abs(d.y-y)<2))doors.push({x,y,o:vertical?'h':'v'});
 }
 const fixtures=[];
 const reserve=(x,y,w,h,kind)=>{if(w>0&&h>0)fixtures.push({x,y,w,h,kind})};
 const altar={x:Math.floor(big.x+big.w/2)-1,y:big.y+1,w:2,h:1};
 rooms.forEach(o=>{
  const x=o.x,y=o.y,w=o.w,h=o.h,cx=x+w/2,cy=y+h/2;
  if(o.kind==='library'){
   reserve(x+.3,y+.42,w-.6,.42,'bookshelf');
   reserve(x+.3,y+.42+(h-.9),w-.6,.42,'bookshelf');
  }else if(o.kind==='cells'){
   reserve(x+.4,y+.5,w-.8,h-1,'cell-bars');
  }else if(o.kind==='crypt'){
   for(let k=0;k<Math.max(1,Math.floor((w-1)/2.4));k++)reserve(x+.65+k*2.25,cy-.42,1.55,.86,'tomb');
  }else if(o.kind==='guard'){
   reserve(cx-.8,cy-.6,1.6,1.2,'guard-desk');
   reserve(x+.35,y+.35,.95,1.5,'guard-spears');
  }else if(o.kind==='barracks'){
   for(let k=0;k<2;k++)reserve(x+.4,y+.55+k*(h-1.55),w-.8,.78,'bunk');
  }else if(o.kind==='treasury'){
   reserve(cx-1.5,cy-.8,3,1.6,'treasure-pile');
  }else if(o.kind==='storage'){
   reserve(x+.5,y+.5,w-1,.42,'storage-shelf');
  }
 });
 reserve(altar.x-.95,altar.y-1.45,3.9,3.9,'ritual-altar');
 const pillars=[],traps=[],chests=[];
 const canPlace=(box)=>{
  if(fixtures.some(f=>hit(box,f,.12)))return false;
  if(doors.some(d=>Math.abs(d.x-box.x)+Math.abs(d.y-box.y)<2))return false;
  if([...pillars,...traps,...chests].some(p=>hit(box,{x:p.x,y:p.y,w:1,h:1},.12)))return false;
  return true;
 };
 rooms.forEach(o=>{
  if(o.w<8||o.h<7)return;
  [[2,2],[o.w-3,2],[2,o.h-3],[o.w-3,o.h-3]].forEach(([dx,dy])=>{
   const x=o.x+dx,y=o.y+dy,box={x,y,w:1,h:1};
   if(canPlace(box))pillars.push({x,y});
  });
 });
 const corridorCells=[];
 for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(g[y][x]===',')corridorCells.push({x,y});
 for(let i=0,n=r.i(2,4),tries=0;tries<n&&traps.length<n&&tries<600;tries++){
  if(!corridorCells.length)break;
  const c=r.p(corridorCells),box={x:c.x,y:c.y,w:1,h:1};
  if(!canPlace(box))continue;
  traps.push({x:c.x,y:c.y});
 }
 const chestCandidates=[];
 rooms.forEach(o=>{
  const xs=[o.x,o.x+o.w-1],ys=[o.y,o.y+o.h-1];
  [[xs[0],ys[0]],[xs[1],ys[0]],[xs[0],ys[1]],[xs[1],ys[1]]].forEach(([x,y])=>chestCandidates.push({x,y}));
  for(let yy=o.y+1;yy<o.y+o.h-1;yy++)for(let xx=o.x+1;xx<o.x+o.w-1;xx++)chestCandidates.push({x:xx,y:yy});
 });
 for(let i=chestCandidates.length-1;i>0;i--){
  const j=r.i(0,i),tmp=chestCandidates[i];chestCandidates[i]=chestCandidates[j];chestCandidates[j]=tmp;
 }
 const chestTarget=r.i(3,5);
 for(const c of chestCandidates){
  if(chests.length>=chestTarget)break;
  const box={x:c.x,y:c.y,w:1,h:1};
  if(!canPlace(box))continue;
  chests.push({x:c.x,y:c.y});
 }
 const reserved=fixtures.map(({x,y,w,h})=>({x,y,w,h}));
 doors.forEach(d=>reserved.push({x:d.x,y:d.y,w:1,h:1}));
 [...pillars,...traps,...chests].forEach(p=>reserved.push({x:p.x,y:p.y,w:1,h:1}));
 return{grid:g.map(row=>row.join('')),rooms,doors,pillars,traps,chests,altar,tints:rooms.map(()=>r.i(0,3)),fixtures,reserved};
}

/* ---------- KÖY / KASABA ---------- */
function genVillage(r,W,H){
 const mainStart=H*r.r(.49,.60),road=[
  {x:-1,y:mainStart+r.r(-1,1)},{x:W*.17,y:mainStart+r.r(-2.2,1.4)},
  {x:W*.39,y:mainStart+r.r(-1.8,1.8)},{x:W*.64,y:mainStart+r.r(-2.4,1.6)},
  {x:W*.83,y:mainStart+r.r(-2.8,1.5)},{x:W+1,y:mainStart+r.r(-2.2,1.8)}
 ];
 const roadY=x=>{
  const xx=cl(x,0,W);
  for(let i=0;i<road.length-1;i++){const a=road[i],b=road[i+1];if(xx>=a.x&&xx<=b.x){const t=(xx-a.x)/(b.x-a.x);return a.y+(b.y-a.y)*t}}
  return mainStart;
 };
 const square={x:W*r.r(.395,.445),y:H*r.r(.405,.455),w:W*r.r(.18,.22),h:H*r.r(.20,.25)};
 const fields=[
  {x:.015*W,y:.28*H,w:.115*W,h:.19*H,kind:r.p(['wheat','barley','vegetable'])},
  {x:.865*W,y:.68*H,w:.125*W,h:.18*H,kind:r.p(['wheat','vegetable','herb'])}
 ];
 const houses=[],branches=[],gardens=[],fences=[],hay=[],lamps=[],kinds=['home','barn','inn','shop','smithy','chapel','mill','watch','stable','workshop'];
 const target=r.i(10,12);
 for(let attempt=0;attempt<1100&&houses.length<target;attempt++){
  const w=r.r(2.9,4.8),h=r.r(2.7,4.5),x=r.r(.65,W-w-.65),cx=x+w/2,ry=roadY(cx);
  const upper=r()<.5,low=upper?.45:ry+h/2+2.6,high=upper?ry-h/2-2.6:H-h-.45;
  if(high<=low)continue;
  const y=upper?r.r(.45,high):r.r(low,H-h-.45),b={x,y,w,h};
  if(hit(b,square,1.25)||fields.some(f=>hit(b,f,.85))||scenePathDistance(road,cx,y+h/2)<h/2+2.5||houses.some(q=>hit(b,q,1.15))||branches.some(p=>scenePathDistance(p,cx,y+h/2)<Math.hypot(w,h)*.5+.55))continue;
  const doorSide=y+h/2<roadY(cx)?'s':'n',kind=r.p(kinds),i=houses.length;
  const house={x,y,w,h,kind,doorSide,roof:r.i(0,4),windows:r.i(2,4),id:'house-'+(i+1),variant:r.i(0,3)};
  houses.push(house);
  const dx=x+w/2,doorY=doorSide==='s'?y+h+.22:y-.22,roadPoint=sceneNearestPathPoint(road,dx,doorY);
  const branch=[{x:dx,y:doorY},{x:(dx+roadPoint.x)/2+r.r(-.28,.28),y:(doorY+roadPoint.y)/2+r.r(-.28,.28)},roadPoint];
  if(houses.slice(0,-1).some(q=>scenePathDistance(branch,q.x+q.w/2,q.y+q.h/2)<Math.hypot(q.w,q.h)*.5+.45)){houses.pop();continue;}
  branches.push(branch);
  if(i%3!==1){
   const gw=Math.max(.9,w*.28),gh=.72,side=i%2===0?-1:1;
   const candidates=[side,-side].map(s=>({x:s<0?x-gw-.38:x+w+.38,y:y+h*.32,w:gw,h:gh,kind:i%2?'herb':'vegetable'}));
   const garden=candidates.find(a=>a.x>=.25&&a.x+a.w<=W-.25&&!houses.some(q=>q!==house&&hit(a,q,.45))&&!fields.some(f=>hit(a,f,.35))&&!gardens.some(g=>hit(a,g,.35))&&!hit(a,square,.35)&&scenePathDistance(road,a.x+a.w/2,a.y+a.h/2)>1.75&&scenePathDistance(branch,a.x+a.w/2,a.y+a.h/2)>Math.max(a.w,a.h)*.55+.8);
   if(garden)gardens.push(garden);
  }
  if(kind==='barn'||kind==='stable'){
   const candidate={x:x+w+.68,y:y+h*.72,r:r.r(.34,.55)},box={x:candidate.x-candidate.r,y:candidate.y-candidate.r,w:candidate.r*2,h:candidate.r*2};
   if(!houses.some(q=>q!==house&&hit(box,q,.3))&&!gardens.some(g=>hit(box,g,.25))&&!fields.some(f=>hit(box,f,.25))&&!hit(box,square,.25)&&scenePathDistance(road,candidate.x,candidate.y)>candidate.r+2.1&&!branches.some(p=>scenePathDistance(p,candidate.x,candidate.y)<candidate.r+1))hay.push(candidate);
  }
 }
 for(let i=hay.length-1;i>=0;i--){
  const h=hay[i],box={x:h.x-h.r,y:h.y-h.r,w:h.r*2,h:h.r*2};
  if(houses.some(b=>hit(box,b,.3))||gardens.some(g=>hit(box,g,.2))||fields.some(f=>hit(box,f,.2))||hit(box,square,.2)||scenePathDistance(road,h.x,h.y)<h.r+2||branches.some(p=>scenePathDistance(p,h.x,h.y)<h.r+1))hay.splice(i,1);
 }
 for(let i=gardens.length-1;i>=0;i--){
  const a=gardens[i],cx=a.x+a.w/2,cy=a.y+a.h/2;
  if(houses.some(h=>hit(a,h,.35))||fields.some(f=>hit(a,f,.25))||hit(a,square,.25)||scenePathDistance(road,cx,cy)<.9||branches.some(p=>scenePathDistance(p,cx,cy)<Math.max(a.w,a.h)*.5+.65))gardens.splice(i,1);
 }
 const f0=fields[0],f1=fields[1];
 [[f0.x,f0.y,f0.x+f0.w,f0.y],[f0.x,f0.y,f0.x,f0.y+f0.h],[f0.x,f0.y+f0.h,f0.x+f0.w,f0.y+f0.h],
  [f1.x,f1.y,f1.x+f1.w,f1.y],[f1.x+f1.w,f1.y,f1.x+f1.w,f1.y+f1.h],[f1.x,f1.y+f1.h,f1.x+f1.w,f1.y+f1.h]].forEach((p,i)=>fences.push({x1:p[0],y1:p[1],x2:p[2],y2:p[3],gate:i%3===0}));
 for(let i=0;i<4;i++){
  const x=W*(.16+i*.22),side=i%2===0?-1:1,y=roadY(x)+side*2.65,box={x:x-.42,y:y-.42,w:.84,h:.84};
  if(scenePathDistance(road,x,y)>2.15&&!hit(box,square,.3)&&!houses.some(h=>hit(box,h,.55))&&!fields.some(f=>hit(box,f,.25))&&!gardens.some(g=>hit(box,g,.25))&&!hay.some(h=>Math.hypot(h.x-x,h.y-y)<h.r+.6)&&!branches.some(p=>scenePathDistance(p,x,y)<1.2))lamps.push({x,y});
 }
 const trees=[];
 for(let tries=0;tries<1200&&trees.length<42;tries++){
  const side=tries%4,x=side===0?r.r(.5,W-.5):side===1?r.r(.5,W-.5):side===2?r.r(.7,W*.17):r.r(W*.83,W-.7);
  const y=side===0?r.r(.5,H*.12):side===1?r.r(H*.87,H-.5):r.r(.5,H-.5),radius=r.r(.55,1.15);
  const box={x:x-radius,y:y-radius,w:radius*2,h:radius*2};
  if(scenePathDistance(road,x,y)<radius+2.7||hit(box,square,.75)||houses.some(b=>hit(box,b,.6))||
     fields.some(f=>hit(box,f,.35))||gardens.some(g=>hit(box,g,.35))||
     hay.some(h=>Math.hypot(h.x-x,h.y-y)<h.r+radius+.35)||
     lamps.some(l=>Math.hypot(l.x-x,l.y-y)<radius+.7)||
     branches.some(p=>scenePathDistance(p,x,y)<radius+1.15)||
     trees.some(t=>Math.hypot(t.x-x,t.y-y)<t.r+radius+.45))continue;
  trees.push({x,y,r:radius,k:r()<.32?1:0});
 }
 const well={x:square.x+square.w*r.r(.42,.58),y:square.y+square.h*r.r(.42,.58)};
 for(let i=0;i<6;i++){
  const x=square.x+1+i*(square.w-2)/5,y=i%2?square.y+.45:square.y+square.h-.45,box={x:x-.18,y:y-.18,w:.36,h:.36};
  if(scenePathDistance(road,x,y)>.9&&!hit(box,{x:well.x-.8,y:well.y-.8,w:1.6,h:1.6},.1))lamps.push({x,y});
 }
 const entrances=[{x:0,y:road[0].y},{x:W,y:road[road.length-1].y}];
 return{square,road,branches,houses,fences,fields,gardens,trees,well,lamps,hay,entrances};
}

/* ---------- ŞEHİR MAHALLESİ ---------- */
function genDistrict(r,W,H){
 const mainY=H*r.r(.405,.435),mainH=H*r.r(.14,.16),crossX1=W*r.r(.30,.315),crossX2=W*r.r(.63,.645);
 const streets=[
  {x:0,y:mainY,w:W,h:mainH,kind:'main'},
  {x:crossX1,y:0,w:W*r.r(.065,.08),h:H,kind:'cross'},
  {x:crossX2,y:0,w:W*r.r(.065,.08),h:H,kind:'cross'}
 ];
 const blocks=[],buildings=[],courtyards=[],arcades=[],trees=[],lamps=[],drains=[],benches=[];
 for(let row=0;row<2;row++)for(let col=0;col<3;col++){
  const bx=(.035+col*.33)*W+r.r(-.1,.1),by=(row===0?.055:.645)*H+r.r(-.07,.07),bw=.265*W+r.r(-.1,.1),bh=.30*H+r.r(-.05,.05);
  const block={x:bx,y:by,w:bw,h:bh,zone:row*3+col};blocks.push(block);
  const topY=by+bh*.07,buildingH=bh*.37,bw1=bw*.30;
  const left={x:bx+bw*.045,y:topY,w:bw1,h:buildingH,kind:r.p(['shop','residence','workshop','guild']),doorSide:row===0?'s':'n',roof:r.i(0,3),windows:r.i(2,4),id:'district-'+(row*6+col*2+1)};
  const right={x:bx+bw*.655,y:topY+r.r(-.06,.06),w:bw*.30,h:buildingH*r.r(.94,1.04),kind:r.p(['residence','workshop','shop']),doorSide:row===0?'s':'n',roof:r.i(0,3),windows:r.i(2,4),id:'district-'+(row*6+col*2+2)};
  buildings.push(left,right);
  const court={x:bx+bw*.375,y:by+bh*.54,w:bw*.25,h:bh*.39,kind:r.p(['garden','stone']),zone:row*3+col};courtyards.push(court);
  if((row+col)%2===0)arcades.push({x:court.x-.08,y:court.y-.28,w:court.w+.16,h:.48,columns:r.i(3,5),style:r.i(0,2)});
  trees.push({x:court.x+court.w*r.r(.24,.76),y:court.y+court.h*r.r(.24,.76),r:r.r(.42,.68),k:0});
  if(r()<.82)benches.push({x:court.x+court.w*r.r(.25,.75),y:court.y+court.h*r.r(.25,.75),angle:r.p([0,90,180])});
 }
 for(let y=H*.22;y<H*.82;y+=H*.28)for(let x=W*.16;x<W;x+=W*.33)lamps.push({x:x+r.r(-.18,.18),y:y+r.r(-.18,.18)});
 for(let x=W*.09;x<W*.94;x+=W*.165)drains.push({x:x+r.r(-.12,.12),y:mainY+mainH*.5,w:r.r(.75,1.25)});
 const entrances=[{x:0,y:mainY+mainH*.5},{x:W,y:mainY+mainH*.5},{x:crossX1+W*.037,y:0},{x:crossX2+W*.037,y:H}];
 return{streets,blocks,buildings,courtyards,arcades,trees,lamps,drains,benches,entrances};
}
/* ---------- PAZAR / ÇARŞI ---------- */
function genMarket(r,W,H){
 const square={x:W*.045,y:H*.045,w:W*.91,h:H*.91};
 const mainY=H*r.r(.445,.465),mainH=H*r.r(.11,.14),crossX=W*r.r(.445,.465),crossW=W*r.r(.075,.095);
 const lanes=[
  {x:W*.025,y:mainY,w:W*.95,h:mainH,kind:'main'},
  {x:crossX,y:H*.20,w:crossW,h:H*.60,kind:'cross'},
  {x:W*.025,y:H*r.r(.19,.21),w:W*.95,h:H*.075,kind:'upper'},
  {x:W*.025,y:H*r.r(.715,.735),w:W*.95,h:H*.075,kind:'lower'}
 ];
 const shops=[],stalls=[],carts=[],crates=[],lamps=[],banners=[];
 const xs=[.035,.19,.345,.655,.81];
 xs.forEach((x,i)=>{
  const jitter=r.r(-.06,.06);
  shops.push({x:x*W+jitter,y:H*.055+r.r(-.04,.04),w:W*(.118+r.r(-.008,.008)),h:H*(.13+r.r(-.008,.008)),kind:r.p(['shop','spice','cloth']),doorSide:'s',roof:r.i(0,3),windows:r.i(1,3),id:'market-shop-top-'+i});
  shops.push({x:x*W+jitter,y:H*.815+r.r(-.04,.04),w:W*(.118+r.r(-.008,.008)),h:H*(.13+r.r(-.008,.008)),kind:r.p(['shop','cloth','workshop']),doorSide:'n',roof:r.i(0,3),windows:r.i(1,3),id:'market-shop-bottom-'+i});
 });
 const sx=[.08,.23,.38,.60,.75,.90];
 const types=['fruit','spice','pottery','cloth','fish','herbs','bread','meat','metal'];
 sx.forEach((x,i)=>{
  const w=W*(.075+r.r(-.004,.004)),h=H*(.095+r.r(-.004,.004));
  stalls.push({x:x*W+r.r(-.08,.08),y:H*.305+r.r(-.05,.05),w,h,cloth:r.i(0,3),kind:r.p(types),id:'stall-n-'+i});
  stalls.push({x:x*W+r.r(-.08,.08),y:H*.60+r.r(-.05,.05),w,h,cloth:r.i(0,3),kind:r.p(types),id:'stall-s-'+i});
 });
 for(let i=0;i<4;i++)carts.push({x:W*(i%2?.88:.12)+r.r(-.18,.18),y:H*(i<2?.47:.63)+r.r(-.12,.12),w:r.r(1.5,1.95),h:r.r(.9,1.2),kind:r.p(['goods','produce','tools','bread'])});
 for(let i=0;i<10;i++)crates.push({x:W*(.06+(i%5)*.18)+r.r(-.08,.08),y:H*(i<5?.255:.735)+r.r(-.05,.05),type:r.i(0,3)});
 for(let i=0;i<8;i++)lamps.push({x:W*(.07+(i%4)*.285)+r.r(-.06,.06),y:H*(i<4?.29:.70)+r.r(-.05,.05)});
 for(let i=0;i<6;i++)banners.push({x:W*(.12+i*.15)+r.r(-.08,.08),y:(i%2?H*.275:H*.725)+r.r(-.05,.05),color:r.i(0,3)});
 const fountain={x:W*.5+r.r(-.018,.018)*W,y:H*.52+r.r(-.02,.02)*H,r:r.r(.9,1.15)};
 return{square,lanes,shops,stalls,carts,crates,lamps,fountain,banners,entrances:[{x:0,y:mainY+mainH*.5},{x:W,y:mainY+mainH*.5},{x:crossX+crossW*.5,y:0},{x:crossX+crossW*.5,y:H}]};
}

/* ---------- TAPINAK ---------- */
function genTemple(r,W,H){
 const cx=W/2,outer={x:2,y:2,w:W-4,h:H-4},nave={x:4,y:4,w:W-8,h:H-8};
 const sanctuary={x:cx-W*.19,y:5.2,w:W*.38,h:4.3};
 const altar={x:cx-1.35,y:6.2,w:2.7,h:1.15};
 const pews=[],columns=[],windows=[],sideAltars=[],candles=[],lamps=[],banners=[];
 const rows=Math.max(2,Math.min(6,Math.floor((H-15)/3)));
 for(let i=0;i<rows;i++){
  const y=11+i*Math.max(1,(H-15)/Math.max(1,rows-1));
  pews.push({x:cx-8.6,y,w:4.2,h:.62,cushion:r.i(0,2)});
  pews.push({x:cx+4.4,y,w:4.2,h:.62,cushion:r.i(0,2)});
 }
 [5.3,W-5.3].forEach(x=>[7,H/2,H-6].forEach(y=>columns.push({x,y,r:.48})));
 for(let i=0;i<Math.max(2,Math.min(5,Math.floor(H/7)));i++){
  const y=6+i*(H-12)/Math.max(1,Math.max(2,Math.min(5,Math.floor(H/7)))-1);
  windows.push({x:2.25,y,color:i%4},{x:W-2.75,y,color:(i+2)%4});
 }
 sideAltars.push({x:5.8,y:6.6,w:2,h:1.6,kind:"saint"},{x:W-7.8,y:6.6,w:2,h:1.6,kind:"offering"});
 for(let i=0;i<4;i++)candles.push({x:altar.x+.38+i*.62,y:altar.y-.22,h:r.r(.3,.48)});
 for(let i=0;i<4;i++)lamps.push({x:cx-7+i*4.65,y:H-3.8});
 banners.push({x:4.5,y:5,color:0},{x:W-4.5,y:5,color:2});
 return{outer,nave,sanctuary,altar,pews,columns,windows,sideAltars,candles,lamps,banners,entrance:{x:cx-1.8,y:H-3,w:3.6,h:1.2},mosaic:{x:cx,y:10.5,r:1.45,pattern:r.i(0,3)},steps:{x:cx-3,y:H-2.5,w:6,h:1.2}};
}
/* ---------- DEMIRCI ATOLYESI ---------- */
function genSmithy(r,W,H){
 const room={x:2,y:2,w:W-4,h:H-4};
 const forge={x:W*.67,y:4,w:Math.max(4,W*.22),h:Math.max(4,H*.25)};
 const chimney={x:forge.x+.5,y:2.2,w:forge.w-1,h:1.2};
 const workbench={x:4,y:4,w:Math.max(5,W*.28),h:1.65};
 const anvil={x:W*.48,y:H*.52,angle:r.i(-8,8)};
 const waterTrough={x:W*.67,y:H*.69,w:Math.max(3,W*.2),h:1.45};
 const racks=[{x:4,y:H*.68,w:W*.28,h:1.1,kind:"weapons"},{x:W*.39,y:H-4,w:W*.22,h:1,kind:"stock"}];
 const windows=[{x:2.2,y:H*.3},{x:2.2,y:H*.58},{x:W-2.65,y:H*.3}];
 const tools=[],coal=[],bars=[],wood=[];
 for(let i=0;i<7;i++)tools.push({x:workbench.x+.45+i*(workbench.w-.9)/6,y:workbench.y+.83,kind:r.p(["hammer","tongs","chisel","file"])});
 for(let i=0;i<12;i++)coal.push({x:forge.x+.3+r.r(0,forge.w-.6),y:forge.y+forge.h+.3+r.r(0,1),r:r.r(.08,.19)});
 for(let i=0;i<5;i++)bars.push({x:racks[1].x+.3+i*.55,y:racks[1].y+.45,len:r.r(1.2,2),angle:r.i(-5,5)});
 for(let i=0;i<4;i++)wood.push({x:room.x+2+r.r(0,1),y:H*.42+i*.36,len:r.r(1.4,2.2)});
 return{room,forge,chimney,workbench,anvil,waterTrough,racks,windows,tools,coal,bars,wood,door:{x:W/2-1.5,y:H-2.3,w:3,h:.5},bellows:{x:forge.x-1.4,y:forge.y+forge.h*.5,w:1.5,h:1.1},quenchBucket:{x:waterTrough.x+waterTrough.w+.5,y:waterTrough.y+.45,r:.5},entrances:[{x:W/2,y:H-1}]};
}
/* ---------- MEZARLIK ---------- */
function genCemetery(r,W,H){
 const cx=W/2,gate={x:cx-1.8,y:H-2.1,w:3.6,h:.65};
 const walls=[[2,2,W-2,2],[2,2,2,H-2],[W-2,2,W-2,H-2],[2,H-2,cx-1.9,H-2],[cx+1.9,H-2,W-2,H-2]];
 const mausoleums=[{x:cx-3.1,y:3.2,w:6.2,h:4.1,style:r.i(0,2)}];
 const path=[{x:cx,y:H-2.2},{x:cx+.25,y:H*.78},{x:cx-.35,y:H*.62},{x:cx+.3,y:H*.47},{x:cx-.2,y:H*.3},{x:cx,y:7.5}];
 const graves=[],cols=Math.max(1,Math.floor((W-18)/5)),rows=Math.max(2,Math.min(6,Math.floor((H-10)/4)));
 for(const side of [-1,1])for(let row=0;row<rows;row++)for(let col=0;col<cols;col++){
  const x=cx+side*(4+col*2.3)+r.r(-.32,.32),y=8+row*(H-12)/Math.max(1,rows-1)+r.r(-.35,.35);
  if(x<3||x>W-3||y>H-3.7)continue;
  graves.push({x,y,w:r.r(.7,.95),h:r.r(.9,1.25),stone:r.i(0,3),cross:r()<.38,flowers:r()<.28,tilt:r.i(-5,5)});
 }
 const statues=[{x:cx-7,y:H*.43,kind:"angel"},{x:cx+7,y:H*.43,kind:"knight"}],trees=[],shrubs=[],lamps=[],flowers=[];
 [[4,4.5],[W-4,4.5],[4,H-5],[W-4,H-5],[cx-10,H*.2],[cx+10,H*.2]].forEach((p,i)=>trees.push({x:p[0]+r.r(-.4,.4),y:p[1]+r.r(-.4,.4),r:r.r(.85,1.3),k:i%3===0?1:0}));
 for(let i=0;i<12;i++)shrubs.push({x:r.r(3,W-3),y:r.r(3,H-3),r:r.r(.22,.48)});
 for(let i=0;i<5;i++)lamps.push({x:cx+(i-2)*3,y:H-4-r.r(0,.8)});
 graves.filter(g=>g.flowers).forEach(g=>flowers.push({x:g.x+r.r(-.25,.25),y:g.y+g.h*.7,color:r.i(0,2)}));
 return{bounds:{x:2,y:2,w:W-4,h:H-4},gate,walls,mausoleums,path,graves,statues,trees,shrubs,lamps,flowers,crypt:{x:cx-1.4,y:6.5,w:2.8,h:1},entrances:[{x:cx,y:H-1}]};
}
/* ---------- LIMAN ---------- */
function genHarbor(r,W,H){
 const waterW=Math.max(8,Math.min(W*.4,W-14)),water={x:0,y:0,w:waterW,h:H},quay={x:waterW-.9,y:0,w:1.35,h:H};
 const docks=[{x:2,y:H*.24,w:waterW-2.8,h:1.3,kind:"cargo"},{x:2.5,y:H*.68,w:waterW-3.3,h:1.25,kind:"fishing"}];
 const vessels=[{x:2.4,y:docks[0].y-1.4,w:Math.max(3.8,waterW*.5),h:1.15,type:"merchant",sail:r.i(0,3)},{x:2.8,y:docks[1].y+1.35,w:Math.max(3.5,waterW*.43),h:1.05,type:"fishing",sail:r.i(0,3)}];
 const landW=W-waterW;
 const warehouse={x:waterW+2,y:2.3,w:Math.min(7,landW-3),h:Math.max(4,H*.24),kind:"warehouse",doorSide:"w",roof:r.i(0,3),windows:2,id:"harbor-warehouse"};
 const fishMarket={x:waterW+2,y:H*.68,w:Math.min(6.5,landW-3),h:Math.max(3.3,H*.2),kind:"shop",doorSide:"w",roof:r.i(0,3),windows:2,id:"fish-market"};
 const crates=[],barrels=[],bollards=[],lamps=[];
 for(let i=0;i<8;i++)crates.push({x:waterW+1.1+(i%4)*.85,y:H*(i<4?.32:.59)+r.r(-.2,.2),kind:i%3});
 for(let i=0;i<4;i++)barrels.push({x:waterW+4.8+(i%2)*.9,y:H*(i<2?.47:.57)+r.r(-.2,.2)});
 for(let y=2;y<H-1;y+=Math.max(2.4,H/8))bollards.push({x:waterW-.2,y});
 for(let i=0;i<6;i++)lamps.push({x:waterW+1.05+(i%2)*.75,y:2.7+i*(H-5.4)/5});
 return{water,quay,docks,vessels,warehouse,fishMarket,crane:{x:waterW+1.25,y:H*.43,h:Math.min(5,H*.24),arm:Math.min(4,landW*.3)},crates,barrels,bollards,lamps,shoreline:[{x:waterW-.4,y:0},{x:waterW-.6,y:H*.25},{x:waterW-.3,y:H*.52},{x:waterW-.65,y:H*.78},{x:waterW-.4,y:H}],entrances:[{x:W-1,y:H*.52},{x:waterW,y:H*.52}]};
}


/* ---------- KALE / HİSAR ---------- */
function genFortress(r,W,H){
 const wall={x:4.2,y:4.0,w:W-8.4,h:H-8.0},cx=W/2;
 const gateW=3.2,gate={x:cx-gateW/2,y:wall.y+wall.h-.45,w:gateW,h:2.0};
 const moat={x:1.7,y:1.6,w:W-3.4,h:H-3.2};
 const keep={x:cx-W*.16,y:wall.y+H*.17,w:W*.32,h:H*.27};
 const gatehouse={x:cx-3.0,y:wall.y+wall.h-3.4,w:6,h:3.5};
 const towers=[
  {x:wall.x,y:wall.y,r:r.r(1.42,1.68),kind:"round"},
  {x:wall.x+wall.w,y:wall.y,r:r.r(1.42,1.68),kind:"round"},
  {x:wall.x,y:wall.y+wall.h,r:r.r(1.42,1.68),kind:"round"},
  {x:wall.x+wall.w,y:wall.y+wall.h,r:r.r(1.42,1.68),kind:"round"}
 ];
 const walls=[
  [wall.x,wall.y,wall.x+wall.w,wall.y],
  [wall.x,wall.y,wall.x,wall.y+wall.h],
  [wall.x+wall.w,wall.y,wall.x+wall.w,wall.y+wall.h],
  [wall.x,wall.y+wall.h,cx-gateW/2,wall.y+wall.h],
  [cx+gateW/2,wall.y+wall.h,wall.x+wall.w,wall.y+wall.h]
 ];
 const courtyard={x:wall.x+1.1,y:wall.y+1.1,w:wall.w-2.2,h:wall.h-2.2};
 const barracks={x:wall.x+1.8,y:wall.y+wall.h*.53,w:Math.max(4,wall.w*.23),h:Math.max(3,wall.h*.19)};
 const stables={x:wall.x+wall.w*.68,y:wall.y+wall.h*.53,w:Math.max(4,wall.w*.21),h:Math.max(3,wall.h*.19)};
 const bridge={x:cx-.9,y:wall.y+wall.h-.05,w:1.8,h:moat.y+moat.h-(wall.y+wall.h)+.15};
 const flags=towers.map(t=>({x:t.x,y:t.y-1.05,color:r.i(0,3)}));
 const well={x:cx,y:wall.y+wall.h*.55,r:.72};
 const siegeEngines=[];
 for(let i=0;i<3;i++)siegeEngines.push({x:wall.x+wall.w*(.18+i*.32)+r.r(-.3,.3),y:wall.y-1.3+r.r(-.22,.22),kind:r.p(['ram','ballista','trebuchet'])});
 return{moat,wall,walls,towers,gate,gatehouse,keep,courtyard,barracks,stables,bridge,flags,well,siegeEngines,entrances:[{x:cx,y:H-1},{x:W-1,y:H*.52}]};
}

/* ---------- MADEN / OCAK ---------- */
function genMine(r,W,H){
 const chambers=[
  {x:W*.27,y:H*.28,rx:3.2,ry:2.5,kind:"ore"},
  {x:W*.58,y:H*.23,rx:3.8,ry:2.8,kind:"workshop"},
  {x:W*.76,y:H*.57,rx:3.1,ry:2.4,kind:"crystal"},
  {x:W*.48,y:H*.74,rx:4.2,ry:2.8,kind:"underground-lake"},
  {x:W*.19,y:H*.65,rx:2.6,ry:2.2,kind:"abandoned"}
 ];
 const tunnels=[
  [{x:1.2,y:H*.49},{x:W*.12,y:H*.44},{x:W*.22,y:H*.34},{x:W*.27,y:H*.28}],
  [{x:W*.27,y:H*.28},{x:W*.39,y:H*.28},{x:W*.49,y:H*.24},{x:W*.58,y:H*.23}],
  [{x:W*.58,y:H*.23},{x:W*.66,y:H*.33},{x:W*.73,y:H*.46},{x:W*.76,y:H*.57}],
  [{x:W*.76,y:H*.57},{x:W*.67,y:H*.68},{x:W*.57,y:H*.74},{x:W*.48,y:H*.74}],
  [{x:W*.48,y:H*.74},{x:W*.34,y:H*.75},{x:W*.25,y:H*.72},{x:W*.19,y:H*.65}]
 ];
 const tracks=[tunnels[0].slice(0,3),tunnels[1].slice(),tunnels[3].slice(1)];
 const supportFrames=[];
 for(let i=0;i<15;i++)supportFrames.push({x:W*.11+i*(W*.77/14),y:H*.43+Math.sin(i*.8)*H*.045,angle:i%2?90:0});
 const carts=[
  {x:W*.43,y:H*.27,ore:2,rotation:0},
  {x:W*.69,y:H*.45,ore:1,rotation:90}
 ];
 const oreVeins=[];
 for(let i=0;i<24;i++){
  const c=chambers[i%chambers.length];
  oreVeins.push({x:c.x+r.r(-c.rx*.7,c.rx*.7),y:c.y+r.r(-c.ry*.7,c.ry*.7),r:r.r(.12,.34),kind:i%3});
 }
 const shafts=[{x:W*.58,y:H*.23,r:1.1,kind:"lift"},{x:W*.19,y:H*.65,r:.72,kind:"vent"}];
 const pools=[{x:W*.48,y:H*.74,rx:2.2,ry:1.2},{x:W*.77,y:H*.59,rx:.9,ry:.65}];
 const crystals=Array.from({length:9},(_,i)=>({x:W*.72+r.r(-1.5,1.5),y:H*.57+r.r(-1.25,1.25),h:r.r(.35,.9),c:i%3}));
 const props=[{x:W*.56,y:H*.18,kind:"crane"},{x:W*.35,y:H*.29,kind:"ore-pile"},{x:W*.18,y:H*.64,kind:"broken-cart"}];
 return{chambers,tunnels,tracks,supportFrames,carts,oreVeins,shafts,pools,crystals,props,entrances:[{x:.2,y:H*.49}]};
}

/* ---------- KANALİZASYON ---------- */
function genSewer(r,W,H){
 const midX=W*.52,midY=H*.51;
 const channels=[
  {points:[{x:.6,y:H*.32},{x:W*.24,y:H*.32},{x:W*.42,y:H*.47},{x:midX,y:midY},{x:W*.74,y:H*.62},{x:W-.6,y:H*.62}],w:3.4},
  {points:[{x:midX,y:.6},{x:midX,y:H*.3},{x:midX,y:midY},{x:W*.46,y:H*.76},{x:W*.46,y:H-.6}],w:2.8}
 ];
 const walkways=[
  {x:1.1,y:H*.16,w:W-2.2,h:H*.13},
  {x:1.1,y:H*.68,w:W-2.2,h:H*.16},
  {x:W*.39,y:H*.34,w:W*.11,h:H*.32},
  {x:W*.63,y:H*.40,w:W*.12,h:H*.22}
 ];
 const chambers=[
  {x:W*.19,y:H*.32,r:2.4,kind:"catch-basin"},
  {x:midX,y:midY,r:3.0,kind:"junction"},
  {x:W*.78,y:H*.62,r:2.1,kind:"sluice"}
 ];
 const grates=[],pipes=[],bridges=[],gates=[],ladders=[],debris=[],vents=[];
 for(let i=0;i<7;i++)grates.push({x:W*(.12+i*.125),y:i%2?H*.23:H*.75,w:r.r(.5,.9)});
 for(let i=0;i<6;i++)pipes.push({x:W*.08+i*W*.165,y:H*(i%2?.28:.70),len:r.r(2.2,4.6),side:i%2?"left":"right"});
 bridges.push({x:midX-1.4,y:midY-.48,w:2.8,h:.95},{x:W*.72,y:H*.60,w:2.2,h:.8});
 gates.push({x:W*.42,y:H*.47,w:1.1,h:1.2,open:r()<.6},{x:W*.75,y:H*.56,w:1.3,h:1.0,open:r()<.5});
 ladders.push({x:W*.13,y:H*.19,h:3.2},{x:W*.88,y:H*.70,h:3.4});
 for(let i=0;i<18;i++)debris.push({x:r.r(2,W-2),y:r.p([H*.24,H*.76,H*.48]),kind:i%4});
 for(let i=0;i<5;i++)vents.push({x:W*(.12+i*.19),y:H*.11,r:.4});
 return{channels,walkways,chambers,grates,pipes,bridges,gates,ladders,debris,vents,entrances:[{x:.2,y:H*.32},{x:W-.2,y:H*.62}]};
}

/* ---------- BÜYÜCÜ KULESİ ---------- */
function genWizardTower(r,W,H){
 const cx=W/2,cy=H/2,outerR=Math.min(W*.39,H*.43),innerR=outerR*.79;
 const rooms=[
  {x:cx-outerR*.94,y:cy-outerR*.78,w:outerR*.8,h:outerR*.55,kind:"library"},
  {x:cx+outerR*.18,y:cy-outerR*.78,w:outerR*.75,h:outerR*.55,kind:"laboratory"},
  {x:cx-outerR*.95,y:cy+outerR*.25,w:outerR*.8,h:outerR*.55,kind:"study"},
  {x:cx+outerR*.18,y:cy+outerR*.25,w:outerR*.75,h:outerR*.55,kind:"storage"}
 ];
 const walls=[
  [cx-outerR*.05,cy-outerR*.78,cx-outerR*.05,cy-outerR*.18],
  [cx+outerR*.05,cy+outerR*.18,cx+outerR*.05,cy+outerR*.78],
  [cx-outerR*.78,cy,cx-outerR*.22,cy],
  [cx+outerR*.22,cy,cx+outerR*.78,cy]
 ];
 const shelves=[
  {x:rooms[0].x+.2,y:rooms[0].y+.3,w:rooms[0].w*.75,h:.48},
  {x:rooms[1].x+.2,y:rooms[1].y+.3,w:rooms[1].w*.75,h:.48},
  {x:rooms[2].x+.2,y:rooms[2].y+rooms[2].h-.8,w:rooms[2].w*.75,h:.48},
  {x:rooms[3].x+.2,y:rooms[3].y+rooms[3].h-.8,w:rooms[3].w*.75,h:.48}
 ];
 const desks=rooms.map((q,i)=>({x:q.x+q.w*.48,y:q.y+q.h*.55,w:1.9,h:1.0,kind:i===1?"alchemy":"writing"}));
 const crystals=Array.from({length:7},(_,i)=>({x:cx+r.r(-outerR*.55,outerR*.55),y:cy+r.r(-outerR*.48,outerR*.48),r:r.r(.18,.38),c:i%4}));
 const runes=Array.from({length:12},(_,i)=>({a:i*Math.PI/6,r:innerR*.54,glow:i%3}));
 const windows=[0,1,2,3,4,5].map(i=>({a:i*Math.PI/3,r:outerR*.91}));
 return{cx,cy,outerR,innerR,rooms,walls,shelves,desks,crystals,runes,windows,portal:{x:cx,y:cy,r:1.65},stairs:{x:cx+outerR*.48,y:cy+outerR*.42,r:1.35,turns:3},entrances:[{x:cx,y:cy+outerR*.94}]};
}


/* ---------- SAHNE 1.5.0: SEKİZ YENİ GEOMETRİ ÜRETİCİ ---------- */
function genSwamp(r,W,H){const pools=[{x:W*.2,y:H*.25,rx:W*.13,ry:H*.14},{x:W*.6,y:H*.22,rx:W*.17,ry:H*.12},{x:W*.78,y:H*.7,rx:W*.13,ry:H*.16},{x:W*.4,y:H*.76,rx:W*.1,ry:H*.1}],islands=[{x:W*.18,y:H*.62,rx:W*.1,ry:H*.12},{x:W*.48,y:H*.48,rx:W*.13,ry:H*.1},{x:W*.77,y:H*.32,rx:W*.09,ry:H*.1}],channels=[[{x:-1,y:H*.48},{x:W*.2,y:H*.43},{x:W*.36,y:H*.52},{x:W*.56,y:H*.46},{x:W*.76,y:H*.54},{x:W+1,y:H*.44}],[{x:W*.32,y:-1},{x:W*.4,y:H*.22},{x:W*.5,y:H*.46},{x:W*.56,y:H*.72},{x:W*.52,y:H+1}]],boardwalks=[[{x:W*.04,y:H*.59},{x:W*.2,y:H*.58},{x:W*.36,y:H*.49},{x:W*.5,y:H*.48},{x:W*.68,y:H*.59},{x:W*.94,y:H*.59}],[{x:W*.49,y:H*.48},{x:W*.52,y:H*.29},{x:W*.65,y:H*.16}]],reeds=[],deadTrees=[],logs=[],hummocks=[];for(let i=0;i<52;i++)reeds.push({x:r.r(1,W-1),y:r.r(1,H-1),n:r.i(3,7),a:r.r(0,6.28),h:r.r(.35,.85)});for(let i=0;i<8;i++)deadTrees.push({x:r.r(2,W-2),y:r.r(2,H-2),h:r.r(1.2,2.2),lean:r.r(-.35,.35)});for(let i=0;i<9;i++)logs.push({x:r.r(2,W-2),y:r.r(2,H-2),len:r.r(1.1,2.8),a:r.r(0,6.28)});for(let i=0;i<16;i++)hummocks.push({x:r.r(1,W-1),y:r.r(1,H-1),rx:r.r(.25,.8),ry:r.r(.18,.55)});return{pools,islands,channels,reeds,deadTrees,logs,boardwalks,hummocks,entrances:[{x:.2,y:H*.59},{x:W-.2,y:H*.44}]};}
function genDesert(r,W,H){const dunes=[];for(let i=0;i<13;i++)dunes.push({x:r.r(-2,W+2),y:r.r(1,H-1),w:r.r(2.5,7),h:r.r(.55,1.5)});const canyon={x:W*.12,y:H*.18,w:W*.76,h:H*.58,passageY:H*.49,bend:r.r(-2,2)},oasis={x:W*.76,y:H*.26,rx:2.8,ry:1.9},pools=[{x:W*.76,y:H*.26,rx:1.55,ry:.92},{x:W*.72,y:H*.31,rx:.65,ry:.36}],trail=[{x:.5,y:H*.83},{x:W*.18,y:H*.76},{x:W*.34,y:H*.68},{x:W*.46,y:H*.59},{x:W*.62,y:H*.52},{x:W*.72,y:H*.38},{x:W-.5,y:H*.32}],rocks=[],palms=[],tents=[],well={x:W*.76,y:H*.26,r:.34};for(let i=0;i<18;i++)rocks.push({x:r.r(.5,W-.5),y:r.r(.5,H-.5),r:r.r(.2,.85)});for(let i=0;i<7;i++)palms.push({x:oasis.x+r.r(-2.1,2.1),y:oasis.y+r.r(-1.5,1.5),h:r.r(.9,1.55),a:r.r(0,6.28)});for(let i=0;i<4;i++)tents.push({x:W*(.18+i*.055),y:H*(.78+(i%2)*.07),w:r.r(1.5,2.1),h:r.r(1.1,1.5),kind:i%2});return{dunes,canyon,oasis,pools,rocks,palms,tents,trail,well,entrances:[{x:.2,y:H*.83},{x:W-.2,y:H*.32}]};}
function genTundra(r,W,H){const snowDrifts=[],rocks=[],pines=[],crevasses=[];for(let i=0;i<24;i++)snowDrifts.push({x:r.r(0,W),y:r.r(0,H),rx:r.r(1.2,4.8),ry:r.r(.3,1.15),a:r.r(-.25,.25)});for(let i=0;i<17;i++)rocks.push({x:r.r(.5,W-.5),y:r.r(.5,H-.5),r:r.r(.2,.8)});for(let i=0;i<26;i++)pines.push({x:r.r(1,W-1),y:r.r(1,H-1),r:r.r(.35,.8)});for(let i=0;i<7;i++){const x=r.r(2,W-2),y=r.r(2,H-2);crevasses.push([{x,y},{x:x+r.r(-2,2),y:y+r.r(1,3)},{x:x+r.r(-3,3),y:y+r.r(3,5)}]);}const iceFields=[{x:W*.22,y:H*.26,rx:W*.13,ry:H*.14},{x:W*.72,y:H*.67,rx:W*.18,ry:H*.13}],frozenLake={x:W*.52,y:H*.49,rx:W*.19,ry:H*.2},caveMouths=[{x:W*.12,y:H*.22,w:2.8,h:1.2},{x:W*.87,y:H*.78,w:2.4,h:1.1}],tracks=[{x:.4,y:H*.88},{x:W*.22,y:H*.78},{x:W*.34,y:H*.63},{x:W*.48,y:H*.56},{x:W*.54,y:H*.49}],camp={x:W*.14,y:H*.72,tents:[{x:W*.14,y:H*.72,w:2.1,h:1.5},{x:W*.2,y:H*.82,w:1.7,h:1.25}]};return{snowDrifts,iceFields,frozenLake,crevasses,caveMouths,rocks,pines,tracks,camp,entrances:[{x:.2,y:H*.88},{x:W-.2,y:H*.78}]};}
function genRuins(r,W,H){const plazas=[{x:W*.39,y:H*.34,w:W*.24,h:H*.31},{x:W*.08,y:H*.12,w:W*.18,h:H*.16},{x:W*.74,y:H*.72,w:W*.18,h:H*.16}],streets=[[{x:.2,y:H*.5},{x:W*.27,y:H*.5},{x:W*.39,y:H*.49},{x:W*.62,y:H*.49},{x:W-.2,y:H*.5}],[{x:W*.5,y:.2},{x:W*.5,y:H*.34},{x:W*.51,y:H*.65},{x:W*.5,y:H-.2}],[{x:W*.27,y:H*.5},{x:W*.23,y:H*.72},{x:W*.16,y:H*.84}],[{x:W*.62,y:H*.49},{x:W*.72,y:H*.68},{x:W*.83,y:H*.8}]],sp=[[.05,.07,.17,.22],[.28,.08,.14,.18],[.68,.08,.19,.19],[.08,.68,.18,.22],[.29,.73,.16,.17],[.68,.72,.17,.2],[.8,.28,.15,.2]],structures=sp.map((a,i)=>({x:a[0]*W,y:a[1]*H,w:a[2]*W,h:a[3]*H,kind:['temple','house','hall','tower','market','shrine','gate'][i],damage:r.r(.25,.75)})),brokenWalls=[],columns=[],debris=[],overgrowth=[],statues=[],wells=[{x:W*.51,y:H*.51,r:.7},{x:W*.16,y:H*.2,r:.48}];for(let i=0;i<13;i++)brokenWalls.push({x1:r.r(1,W-3),y1:r.r(1,H-2),x2:r.r(2,W-1),y2:r.r(1,H-1),gap:r.r(.2,.7)});for(let i=0;i<17;i++)columns.push({x:r.r(1,W-1),y:r.r(1,H-1),r:r.r(.22,.45)});for(let i=0;i<54;i++)debris.push({x:r.r(1,W-1),y:r.r(1,H-1),r:r.r(.08,.34)});for(let i=0;i<22;i++)overgrowth.push({x:r.r(1,W-1),y:r.r(1,H-1),r:r.r(.25,.8)});for(let i=0;i<5;i++)statues.push({x:r.r(2,W-2),y:r.r(2,H-2)});return{streets,plazas,structures,brokenWalls,columns,debris,overgrowth,statues,wells,entrances:[{x:.2,y:H*.5},{x:W-.2,y:H*.5},{x:W*.5,y:.2}]};}
function genShip(r,W,H){const hull=[{x:W*.18,y:H*.09},{x:W*.82,y:H*.09},{x:W*.91,y:H*.23},{x:W*.86,y:H*.78},{x:W*.68,y:H*.93},{x:W*.32,y:H*.93},{x:W*.14,y:H*.78},{x:W*.09,y:H*.23}],deck={x:W*.2+r.r(-1.8,1.8),y:H*.14+r.r(-.5,.5),w:W*.6+r.r(-.7,.7),h:H*.72},rooms=[{x:W*.25,y:H*.18,w:W*.2,h:H*.16,kind:'captain'},{x:W*.55,y:H*.18,w:W*.2,h:H*.16,kind:'chart-room'},{x:W*.28,y:H*.65,w:W*.44,h:H*.15,kind:'crew'}],walls=[[W*.5,H*.17,W*.5,H*.35],[W*.25,H*.36,W*.75,H*.36],[W*.25,H*.62,W*.75,H*.62]],doors=[{x:W*.5,y:H*.36,o:'h'},{x:W*.5,y:H*.62,o:'h'}],masts=[{x:W*.5+r.r(-1.25,1.25),y:H*.45,r:.65},{x:W*.5+r.r(-.9,.9),y:H*.77,r:.48}],sails=[{x:W*.34,y:H*.43,w:W*.32,h:H*.16},{x:W*.36,y:H*.7,w:W*.28,h:H*.11}],rigging=[[{x:W*.5,y:H*.45},{x:W*.3,y:H*.18}],[{x:W*.5,y:H*.45},{x:W*.7,y:H*.18}],[{x:W*.5,y:H*.45},{x:W*.2,y:H*.82}],[{x:W*.5,y:H*.45},{x:W*.8,y:H*.82}]],hatches=[{x:W*.31,y:H*.52,w:1.6,h:1.4},{x:W*.65,y:H*.52,w:1.6,h:1.4}],cannons=[],cargo=[],wheel={x:W*.5,y:H*.22,r:.5};for(let i=0;i<6;i++)cannons.push({x:W*(.2+(i%2)*.6),y:H*(.28+Math.floor(i/2)*.18),a:i%2?180:0});for(let i=0;i<12;i++)cargo.push({x:W*.32+(i%4)*1.25,y:H*.82+Math.floor(i/4)*.55});return{hull,deck,rooms,walls,doors,masts,sails,rigging,hatches,wheel,cannons,cargo,entrances:[{x:W*.5,y:H*.94},{x:W*.5,y:H*.1}]};}
function genManor(r,W,H){const grounds={x:1.2+r.r(-.8,.8),y:1.2+r.r(-.5,.5),w:W-2.4,h:H-2.4},courtyard={x:W*.34+r.r(-1.4,1.4),y:H*.36+r.r(-1,1),w:W*.32,h:H*.28},mainHall={x:W*.34+r.r(-.9,.9),y:H*.13,w:W*.32,h:H*.2},wings=[{x:W*.12,y:H*.31,w:W*.2,h:H*.39,kind:'west'},{x:W*.68,y:H*.31,w:W*.2,h:H*.39,kind:'east'}],rooms=[{x:W*.38,y:H*.16,w:W*.1,h:H*.12,kind:'ballroom'},{x:W*.51,y:H*.16,w:W*.11,h:H*.12,kind:'dining'},{x:W*.15,y:H*.37,w:W*.14,h:H*.12,kind:'library'},{x:W*.15,y:H*.53,w:W*.14,h:H*.12,kind:'guest'},{x:W*.71,y:H*.37,w:W*.14,h:H*.12,kind:'study'},{x:W*.71,y:H*.53,w:W*.14,h:H*.12,kind:'servants'}],walls=[[W*.34,H*.13,W*.66,H*.13],[W*.34,H*.33,W*.66,H*.33],[W*.34,H*.13,W*.34,H*.33],[W*.66,H*.13,W*.66,H*.33],[W*.12,H*.31,W*.32,H*.31],[W*.12,H*.7,W*.32,H*.7],[W*.68,H*.31,W*.88,H*.31],[W*.68,H*.7,W*.88,H*.7]],doors=[{x:W*.5,y:H*.33,o:'h'},{x:W*.32,y:H*.5,o:'v'},{x:W*.68,y:H*.5,o:'v'}],windows=[];for(let i=0;i<7;i++)windows.push({x:W*(.16+i*.11),y:H*.31,o:'h'});const stairs=[{x:W*.28,y:H*.45,w:2.2,h:4.2},{x:W*.7,y:H*.45,w:2.2,h:4.2}],gardens=[{x:W*.08,y:H*.08,w:W*.22,h:H*.15},{x:W*.7,y:H*.08,w:W*.22,h:H*.15},{x:W*.35,y:H*.76,w:W*.3,h:H*.14}],serviceCorridors=[[{x:W*.2,y:H*.68},{x:W*.2,y:H*.78},{x:W*.5,y:H*.78},{x:W*.5,y:H*.66},{x:W*.8,y:H*.68}]],fountain={x:W*.5+r.r(-.35,.35),y:H*.5+r.r(-.35,.35),r:1.25+r.r(-.45,.45)};return{grounds,courtyard,mainHall,wings,rooms,walls,doors,windows,stairs,gardens,fountain,serviceCorridors,entrances:[{x:W*.5,y:H-.8},{x:W*.12,y:H*.51},{x:W*.88,y:H*.51}]};}
function genUndercroft(r,W,H){const rooms=[{x:2+r.r(-.75,.75),y:2+r.r(-.35,.35),w:10,h:6,kind:'guard-post'},{x:W*.36+r.r(-1.2,1.2),y:2,w:W*.27+r.r(-.6,.6),h:6,kind:'interrogation'},{x:W-12+r.r(-.8,.8),y:2+r.r(-.3,.3),w:10,h:6,kind:'crypt'},{x:2,y:H*.39+r.r(-.65,.65),w:11,h:7,kind:'cells'},{x:W*.39+r.r(-.9,.9),y:H*.37,w:W*.22,h:9,kind:'central-hall'},{x:W-13,y:H*.39+r.r(-.5,.5),w:11,h:7,kind:'chapel'},{x:W*.18,y:H-8,w:10,h:6,kind:'cistern'},{x:W*.67,y:H-8,w:W*.27,h:6,kind:'escape'}],corridors=[[{x:12,y:5},{x:W*.25,y:5},{x:W*.25,y:H*.49},{x:W*.39,y:H*.49}],[{x:W*.63,y:H*.49},{x:W*.75,y:H*.49},{x:W*.75,y:5},{x:W-12,y:5}],[{x:W*.25,y:H*.49},{x:W*.25,y:H*.79},{x:W*.5,y:H*.79},{x:W*.5,y:H}],[{x:W*.63,y:H*.49},{x:W*.75,y:H*.49},{x:W*.75,y:H*.79},{x:W*.67,y:H*.79}]],cells=[];for(let i=0;i<5;i++)cells.push({x:3+i*1.7+r.r(-.12,.12),y:H*.42+r.r(-.12,.12),w:1.45+r.r(-.08,.08),h:2.9,id:'cell-'+(i+1)});const gates=[{x:W*.25,y:H*.49,o:'v',kind:'iron'},{x:W*.63,y:H*.49,o:'v',kind:'iron'},{x:W*.5,y:H*.72,o:'h',kind:'sealed'}],guardPosts=[{x:5,y:5},{x:W-6,y:5},{x:W*.5,y:H*.49}],oubliettes=[{x:W*.48+r.r(-.8,.8),y:H*.18+r.r(-.5,.5),r:1.1+r.r(-.12,.12)},{x:W*.56+r.r(-.8,.8),y:H*.18+r.r(-.5,.5),r:.75+r.r(-.1,.1)}],tortureChamber=rooms[1],chapel=rooms[5],crypts=[{x:W-11,y:3,w:3,h:2},{x:W-7,y:3,w:3,h:2}],staircases=[{x:4,y:H-4,w:2,h:2},{x:W-5,y:H-4,w:2,h:2}],escapeTunnels=[[{x:W*.75+r.r(-.6,.6),y:H*.79},{x:W*.82+r.r(-.8,.8),y:H*.88+r.r(-.4,.4)},{x:W*.94,y:H*.92+r.r(-.35,.35)},{x:W-.2,y:H*.82}]],waterChannels=[[{x:W*.18,y:H*.91},{x:W*.35,y:H*.88},{x:W*.5,y:H*.92},{x:W*.67,y:H*.9}]];return{grid:null,rooms,corridors,cells,gates,guardPosts,oubliettes,tortureChamber,chapel,crypts,staircases,escapeTunnels,waterChannels,entrances:[{x:4,y:H-.5},{x:W-5,y:H-.5}]};}
function genCultSanctum(r,W,H){const bounds={x:2,y:2,w:W-4,h:H-4},rooms=[{x:3+r.r(-.8,.8),y:3+r.r(-.45,.45),w:8+r.r(-.4,.4),h:6,kind:'guard'},{x:W-11+r.r(-.8,.8),y:3+r.r(-.45,.45),w:8+r.r(-.4,.4),h:6,kind:'archive'},{x:3+r.r(-.5,.5),y:H-9+r.r(-.4,.4),w:9,h:6,kind:'cells'},{x:W-12+r.r(-.6,.6),y:H-9+r.r(-.4,.4),w:9,h:6,kind:'initiation'},{x:W*.35+r.r(-1.5,1.5),y:H*.16+r.r(-.8,.8),w:W*.3+r.r(-.8,.8),h:H*.24,kind:'ritual'},{x:W*.36+r.r(-1,1),y:H*.62+r.r(-.5,.5),w:W*.28,h:H*.22,kind:'crypt'}],passages=[[{x:11,y:6},{x:W*.25,y:6},{x:W*.25,y:H*.28},{x:W*.35,y:H*.28}],[{x:W-11,y:6},{x:W*.75,y:6},{x:W*.75,y:H*.28},{x:W*.65,y:H*.28}],[{x:W*.5,y:H*.4},{x:W*.5,y:H*.62}],[{x:W*.25,y:H*.7},{x:W*.36,y:H*.72}],[{x:W*.75,y:H*.7},{x:W*.64,y:H*.72}]],secretEntrances=[{x:W*.05+r.r(-1.2,1.2),y:H*.5+r.r(-1,.1),hidden:true},{x:W*.91+r.r(-1,1),y:H*.88+r.r(-.8,.8),hidden:true}],ritualHall=rooms[4],altar={x:W*.48+r.r(-.6,.6),y:H*.27+r.r(-.4,.4),w:W*.04,h:H*.06},idol={x:W*.5+r.r(-.7,.7),y:H*.21+r.r(-.5,.5),r:1.05+r.r(-.12,.12)},initiation=rooms[3],cells=[{x:4,y:H-8,w:2.8,h:4.2},{x:7.4,y:H-8,w:2.8,h:4.2}],archive=rooms[1],guardPosts=[{x:6,y:6},{x:W-6,y:6},{x:W*.5,y:H*.47}],braziers=[{x:W*.4+r.r(-.6,.6),y:H*.23+r.r(-.3,.3)},{x:W*.6+r.r(-.6,.6),y:H*.23+r.r(-.3,.3)},{x:W*.4+r.r(-.6,.6),y:H*.34+r.r(-.3,.3)},{x:W*.6+r.r(-.6,.6),y:H*.34+r.r(-.3,.3)}],runes=[];const runeOffset=r.r(-.9,.9),runeScale=r.r(.94,1.06);for(let i=0;i<16;i++)runes.push({x:W*.5+Math.cos(i*Math.PI/8)*W*.105*runeScale+runeOffset,y:H*.28+Math.sin(i*Math.PI/8)*H*.09*runeScale,a:i*Math.PI/8});const escapeRoutes=[[{x:W*.5,y:H*.84},{x:W*.72,y:H*.88},{x:W*.91,y:H*.88},{x:W*.95,y:H*.96}]];return{bounds,rooms,passages,secretEntrances,ritualHall,altar,idol,initiation,cells,archive,guardPosts,braziers,runes,escapeRoutes,entrances:[{x:W*.05,y:H*.5},{x:W*.5,y:H-.3}]};}

/* ---------- ÇİZİM YARDIMCILARI (v1.1 görsel detay katmanı; üreticilere dokunmaz) ---------- */
const smooth=p=>{let d=`M${p[0].x} ${p[0].y}`;for(let i=1;i<p.length-1;i++)d+=`Q${p[i].x} ${p[i].y} ${(p[i].x+p[i+1].x)/2} ${(p[i].y+p[i+1].y)/2}`;const l=p[p.length-1];return d+`L${l.x} ${l.y}`};
const runs=(g,f)=>{let d='';g.forEach((row,y)=>{for(let x=0;x<row.length;){if(f(row[x])){const s=x;while(x<row.length&&f(row[x]))x++;d+=`M${s} ${y}h${x-s}v1h${s-x}z`}else x++}});return d};
const edges=(g,f)=>{let d='';const h=g.length,w=g[0].length,o=(x,y)=>x<0||y<0||x>=w||y>=h||!f(g[y][x]);for(let y=0;y<h;y++)for(let x=0;x<w;x++){if(!f(g[y][x]))continue;if(o(x,y-1))d+=`M${x} ${y}h1`;if(o(x,y+1))d+=`M${x} ${y+1}h1`;if(o(x-1,y))d+=`M${x} ${y}v1`;if(o(x+1,y))d+=`M${x+1} ${y}v1`}return d};
const cir=(x,y,r)=>`M${(x-r).toFixed(2)} ${y.toFixed(2)}a${r.toFixed(2)} ${r.toFixed(2)} 0 1 0 ${(2*r).toFixed(2)} 0a${r.toFixed(2)} ${r.toFixed(2)} 0 1 0 ${(-2*r).toFixed(2)} 0Z`;
const HS=(h,s,l)=>`hsl(${h|0},${s|0}%,${l|0}%)`,pp=a=>'M'+a.map(p=>p[0].toFixed(2)+' '+p[1].toFixed(2)).join('L')+'Z';
const ngon=(D,x,y,r,n,j)=>{const a0=D.r(0,6.28);return Array.from({length:n},(_,i)=>{const a=a0+i*6.2832/n,q=r*D.r(1-j,1+j*.4);return[x+Math.cos(a)*q,y+Math.sin(a)*q*.86]})};
const sub=(s,t)=>RNG(s.type+'|'+s.seed+'|d|'+t),lp=(x,y,r,g,o)=>`<circle cx="${x}" cy="${y}" r="${r}" fill="url(#${g})" opacity="${o}"/>`;
const wob=(D,x1,y1,x2,y2,n,a)=>{let d=`M${x1.toFixed(2)} ${y1.toFixed(2)}`;for(let i=1;i<=n;i++){const t=i/n;d+=`L${(x1+(x2-x1)*t+(i<n?D.r(-a,a):0)).toFixed(2)} ${(y1+(y2-y1)*t+(i<n?D.r(-a,a):0)).toFixed(2)}`}return d};
const PAL={stone:['#2b2a30','#7a7780','#b4b1ba','#1c1b20'],cave:['#1f1c1a','#625b53','#948b7f','#100e0d'],mossy:['#25282a','#7c7d78','#a9aa9f','#171a1b'],dun:['#1d1b24','#5b5768','#8c88a0','#0e0d13']};
function rock(D,x,y,r,pal,moss){const v=ngon(D,x,y,r,D.i(7,9),.22),n=v.length;let o=`<ellipse cx="${x+r*.18}" cy="${y+r*.3}" rx="${r*1.05}" ry="${r*.8}" fill="#000" opacity=".32"/><path d="${pp(v)}" fill="${pal[1]}" stroke="${pal[0]}" stroke-width="${Math.max(.03,r*.07).toFixed(3)}" stroke-linejoin="round"/>`,lit='',drk='';
 for(let i=0;i<n;i++){const a=v[i],b=v[(i+1)%n],m=Math.atan2((a[1]+b[1])/2-y,(a[0]+b[0])/2-x),t=`M${a[0].toFixed(2)} ${a[1].toFixed(2)}L${b[0].toFixed(2)} ${b[1].toFixed(2)}L${(x-r*.1).toFixed(2)} ${(y-r*.12).toFixed(2)}Z`;if(Math.cos(m-3.9)>.2)lit+=t;else drk+=t}
 o+=`<path d="${lit}" fill="${pal[2]}" opacity=".5"/><path d="${drk}" fill="${pal[0]}" opacity=".4"/>`;let cx=x+D.r(-.3,.3)*r,cy=y+D.r(-.3,.3)*r,d=`M${cx.toFixed(2)} ${cy.toFixed(2)}`;for(let i=0,m=D.i(3,5);i<m;i++){cx+=D.r(-.35,.35)*r;cy+=D.r(.05,.3)*r;d+=`L${cx.toFixed(2)} ${cy.toFixed(2)}`}
 o+=`<path d="${d}" fill="none" stroke="${pal[3]}" stroke-width="${Math.max(.02,r*.035).toFixed(3)}" opacity=".8"/>`;if(moss)o+=`<path d="${cir(x-r*.25,y-r*.35,r*.28)}${cir(x+r*.1,y-r*.4,r*.2)}" fill="#4f7a34" opacity=".75"/>`;
 return o+`<path d="M${v[0][0].toFixed(2)} ${v[0][1].toFixed(2)}L${v[1][0].toFixed(2)} ${v[1][1].toFixed(2)}L${v[2][0].toFixed(2)} ${v[2][1].toFixed(2)}" fill="none" stroke="#fff" stroke-opacity=".22" stroke-width="${(r*.05).toFixed(3)}"/>`}
const FERN=(()=>{let d='';for(let i=1;i<=8;i++){const y=-i*.11,l=.3*(1-i/10);d+=`M0 ${y.toFixed(2)}l${-l.toFixed(2)} -.07M0 ${y.toFixed(2)}l${l.toFixed(2)} -.07`}return`<g id="fn" fill="none" stroke="#2f6a30" stroke-linecap="round"><path d="M0 0Q.05-.5 0-.95" stroke-width=".05"/><path d="${d}" stroke-width=".04"/></g>`})();
function defs(W,H){const R=`filterUnits="userSpaceOnUse" x="-3" y="-3" width="${W+6}" height="${H+6}"`;
return`<defs><style>.fine{display:none}.zoom .fine{display:inline}</style><filter id="rough" ${R}><feTurbulence type="fractalNoise" baseFrequency=".32" numOctaves="3" seed="4" result="t"/><feDisplacementMap in="SourceGraphic" in2="t" scale=".75" xChannelSelector="R" yChannelSelector="G"/></filter>
<filter id="grain" ${R}><feTurbulence type="fractalNoise" baseFrequency="2.4" numOctaves="2" seed="9"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 .55 0"/></filter>
<filter id="halo" ${R}><feGaussianBlur stdDeviation=".45"/></filter><filter id="blur" ${R}><feGaussianBlur stdDeviation=".3"/></filter>
<filter id="glow" ${R}><feGaussianBlur stdDeviation=".16" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
<radialGradient id="rg"><stop offset="0" stop-color="#000" stop-opacity=".72"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient>
<radialGradient id="fire"><stop offset="0" stop-color="#ffd27a" stop-opacity=".95"/><stop offset=".5" stop-color="#ff8a2a" stop-opacity=".45"/><stop offset="1" stop-color="#ff5a00" stop-opacity="0"/></radialGradient>
<radialGradient id="vig" cx=".5" cy=".5" r=".78"><stop offset=".6" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".6"/></radialGradient>
<linearGradient id="sun" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff2b8" stop-opacity=".26"/><stop offset=".55" stop-color="#fff2b8" stop-opacity="0"/></linearGradient>
<linearGradient id="shaft" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff0c0" stop-opacity=".34"/><stop offset="1" stop-color="#fff0c0" stop-opacity="0"/></linearGradient>
<pattern id="slab" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="2" height="2" fill="#4a4757"/><path d="M0 0h2M0 1h2M1 0v1M.5 1v1M1.5 1v1" stroke="#2a2733" stroke-width=".07" fill="none"/><path d="M.1 .1h.7M1.2 1.2h.6" stroke="#5d5a6b" stroke-width=".05"/></pattern>
<pattern id="wallst" width="2" height="1" patternUnits="userSpaceOnUse"><rect width="2" height="1" fill="#1f1c27"/><path d="M0 1h2M1 0v1" stroke="#15131b" stroke-width=".08"/></pattern>
<pattern id="plank" width="3" height="2" patternUnits="userSpaceOnUse"><rect width="3" height=".5" fill="#8c5d33"/><rect y=".5" width="3" height=".5" fill="#7c5230"/><rect y="1" width="3" height=".5" fill="#946438"/><rect y="1.5" width="3" height=".5" fill="#845731"/><path d="M0 .5h3M0 1h3M0 1.5h3M0 0h3M1.3 0v.5M2.2 .5v.5M.6 1v.5M1.9 1.5v.5" stroke="#4d3119" stroke-width=".05"/></pattern>
<pattern id="tile" width="1" height="1" patternUnits="userSpaceOnUse"><rect width="1" height="1" fill="#6b665e"/><path d="M0 0h1v1" stroke="#44403a" stroke-width=".07" fill="none"/></pattern>
<pattern id="art-stone" width="2.4" height="1.3" patternUnits="userSpaceOnUse"><rect width="2.4" height="1.3" fill="#9a9488" opacity=".16"/><path d="M0 .03h2.4M0 .66h2.4M.48 0v.66m1.08 0v.64m.42-.64v.64" stroke="#ece1ca" stroke-width=".055" opacity=".55"/><path d="M0 .09h2.4M0 .72h2.4M.48 .07v.55m1.08 .07v.53" stroke="#27272a" stroke-width=".045" opacity=".6"/><path d="M.18 .28l.12-.08m1.54 .86l.16-.1" stroke="#d6c8ae" stroke-width=".035" opacity=".5"/></pattern>
<pattern id="art-floor" width="1.6" height="1.35" patternUnits="userSpaceOnUse"><rect width="1.6" height="1.35" fill="#c9c0ae" opacity=".12"/><path d="M0 0h1.6v1.35H0ZM.8 0v.68H0m1.6 0H.8m0 .67v-.67" fill="none" stroke="#eee2c9" stroke-width=".045" opacity=".55"/><path d="M0 .05h1.6M.05 0v1.35" stroke="#25262a" stroke-width=".035" opacity=".34"/></pattern>
<pattern id="art-wood" width="2.2" height=".72" patternUnits="userSpaceOnUse"><rect width="2.2" height=".72" fill="#d5a56b" opacity=".14"/><path d="M0 .12q.5-.08 1.1 0t1.1 0M0 .34q.6-.08 1.1 0t1.1 0M0 .59q.55-.06 1.1 0t1.1 0" fill="none" stroke="#f0cc92" stroke-width=".045" opacity=".65"/><path d="M.44 0v.72m1.28 0V0" stroke="#412a18" stroke-width=".035" opacity=".4"/></pattern>
<pattern id="art-sand" width="2.6" height="1.25" patternUnits="userSpaceOnUse"><path d="M-.2 .32q.65-.3 1.3 0t1.4 0t1.2 0M-.2 .86q.65-.3 1.3 0t1.4 0t1.2 0" fill="none" stroke="#f3d7a2" stroke-width=".06" opacity=".58"/><circle cx=".42" cy=".58" r=".025" fill="#8b633f"/><circle cx="1.8" cy=".17" r=".025" fill="#8b633f"/><circle cx="2.25" cy="1.06" r=".025" fill="#fff0c5"/></pattern>
<pattern id="art-ice" width="2.3" height="2" patternUnits="userSpaceOnUse"><path d="M.12 .1l.42 .5l-.24 .5l.48 .35m1.2-1.3l-.32 .6l.38 .36l-.15 .72M.5 1.7l.42-.28l.55 .2" fill="none" stroke="#f4ffff" stroke-width=".055" opacity=".68"/><path d="M.54 .62l-.27 .23M1.98 1.55l-.32 .16" stroke="#4b8394" stroke-width=".045" opacity=".48"/></pattern>
<pattern id="art-moss" width="1.8" height="1.7" patternUnits="userSpaceOnUse"><circle cx=".25" cy=".32" r=".12" fill="#8fa365" opacity=".36"/><circle cx=".78" cy=".92" r=".18" fill="#536e43" opacity=".34"/><circle cx="1.43" cy=".46" r=".10" fill="#b0a66a" opacity=".28"/><path d="M.2 1.5l.25-.18m.85-1.1l.24-.1m.3 1.18l.18-.16" stroke="#a5b176" stroke-width=".055" opacity=".45"/></pattern>
<linearGradient id="art-stone-light" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff2d5" stop-opacity=".24"/><stop offset=".5" stop-color="#fff2d5" stop-opacity="0"/><stop offset="1" stop-color="#0a0a10" stop-opacity=".18"/></linearGradient>
<linearGradient id="art-water-light" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#e0ffff" stop-opacity=".28"/><stop offset=".45" stop-color="#a8dfe5" stop-opacity=".04"/><stop offset="1" stop-color="#081b27" stop-opacity=".25"/></linearGradient>

<path id="lf" d="M0 0C.06-.07.18-.07.26 0C.18.07.06.07 0 0Z"/><path id="tf" d="M-.1 0L-.16-.3M0 0L-.02-.4M.1 0L.17-.28M-.05 0L-.1-.34M.05 0L.08-.36" fill="none" stroke-width=".035" stroke-linecap="round"/>${FERN}
<g id="mu"><path d="M-.035 0v.12h.07V0" fill="#e9dfc6"/><path d="M-.14 .01Q0-.2.14 .01Z" fill="currentColor"/><circle cx="-.04" cy="-.05" r=".02" fill="#fff" opacity=".7"/><circle cx=".05" cy="-.04" r=".015" fill="#fff" opacity=".7"/></g></defs>`}
/* ---------- ORMAN ---------- */
function oak(s,t,i){const R=RNG(s.type+'|'+s.seed+'|t'+i),q=t.r,x=t.x,y=t.y,dead=R()<.06,warm=!dead&&R()<.12,h=warm?R.r(24,42):R.r(88,126),sa=R.r(34,54),n=R.i(6,9),L=[];
 for(let k=0;k<n;k++){const a=k*6.283/n+R.r(-.3,.3),d=q*R.r(.4,.62);L.push([x+Math.cos(a)*d,y+Math.sin(a)*d,q*R.r(.36,.56),a])}
 let o=`<ellipse cx="${x+q*.32}" cy="${y+q*.28}" rx="${q*1.02}" ry="${q*.86}" fill="#06130a" opacity=".36"/>`,rt='',br='';
 for(let k=0,m=R.i(3,5);k<m;k++){const a=R.r(0,6.283),l=q*R.r(1.05,1.32);rt+=`M${x} ${y}Q${(x+Math.cos(a+.45)*q*.7).toFixed(2)} ${(y+Math.sin(a+.45)*q*.7).toFixed(2)} ${(x+Math.cos(a)*l).toFixed(2)} ${(y+Math.sin(a)*l).toFixed(2)}`}
 o+=`<path d="${rt}" fill="none" stroke="#3a2614" stroke-width="${(.07+q*.05).toFixed(2)}" stroke-linecap="round"/>`;
 L.forEach(l=>{const e=dead?1.55:1;br+=`M${x} ${y}Q${((x+l[0])/2+R.r(-.12,.12)).toFixed(2)} ${((y+l[1])/2+R.r(-.12,.12)).toFixed(2)} ${(x+(l[0]-x)*e).toFixed(2)} ${(y+(l[1]-y)*e).toFixed(2)}`;if(dead){const mx=x+(l[0]-x)*.9,my=y+(l[1]-y)*.9;br+=`M${mx.toFixed(2)} ${my.toFixed(2)}l${(Math.cos(l[3]+.6)*q*.35).toFixed(2)} ${(Math.sin(l[3]+.6)*q*.35).toFixed(2)}M${mx.toFixed(2)} ${my.toFixed(2)}l${(Math.cos(l[3]-.6)*q*.3).toFixed(2)} ${(Math.sin(l[3]-.6)*q*.3).toFixed(2)}`}});
 if(dead)return o+`<path d="${br}" fill="none" stroke="#5a4a3a" stroke-width="${(.06+q*.03).toFixed(2)}" stroke-linecap="round"/><path d="${cir(x,y,q*.14)}" fill="#4a3320" stroke="#241608" stroke-width=".04"/>`;
 const sh=(dx,dy,k)=>L.map(l=>cir(l[0]+dx,l[1]+dy,l[2]*k)).join('');
 o+=`<path d="${sh(q*.04,q*.05,1.14)}${cir(x,y,q*.52)}" fill="${HS(h,sa,15)}"/><path d="${br}" fill="none" stroke="#2a1c0f" stroke-width="${(.06+q*.035).toFixed(2)}" stroke-linecap="round" opacity=".8"/><path d="${cir(x,y,q*.13)}" fill="#5a3d22" stroke="#241608" stroke-width=".04"/>`;
 o+=`<path d="${sh(-q*.03,-q*.04,1)}" fill="${HS(h,sa,24)}"/><path d="${sh(-q*.08,-q*.1,.64)}" fill="${HS(h+4,sa+4,33)}"/><path d="${sh(-q*.14,-q*.17,.3)}" fill="${HS(h+8,sa+8,45)}" opacity=".75"/>`;
 let lf='';for(let k=0,m=Math.round(5+q*6);k<m;k++){const a=R.r(0,6.283),d=q*R.r(.2,.9);lf+=cir(x+Math.cos(a)*d,y+Math.sin(a)*d,R.r(.04,.08))}return o+`<path class="fine" d="${lf}" fill="${HS(h+10,sa+10,R.r(40,52))}" opacity=".7"/>`}
function pine(s,t,i){const R=RNG(s.type+'|'+s.seed+'|t'+i),q=t.r,x=t.x,y=t.y,n=R.i(11,16),h=R.r(128,158),a0=R.r(0,6.28);
 const star=(k,c)=>{let d='';for(let j=0;j<n*2;j++){const a=a0+j*Math.PI/n,rr=q*k*(j%2?R.r(.5,.66):R.r(.92,1.04));d+=(j?'L':'M')+(x+Math.cos(a)*rr).toFixed(2)+' '+(y+Math.sin(a)*rr).toFixed(2)}return`<path d="${d}Z" fill="${c}" stroke="#0d2416" stroke-width=".03" stroke-linejoin="round"/>`};
 let nd='';for(let j=0;j<n;j++){const a=a0+j*2*Math.PI/n;nd+=`M${(x+Math.cos(a)*q*.78).toFixed(2)} ${(y+Math.sin(a)*q*.78).toFixed(2)}L${(x+Math.cos(a)*q*1.02).toFixed(2)} ${(y+Math.sin(a)*q*1.02).toFixed(2)}`}
 return`<ellipse cx="${x+q*.3}" cy="${y+q*.25}" rx="${q*.95}" ry="${q*.8}" fill="#06130a" opacity=".38"/>`+star(1,HS(h,40,14))+star(.78,HS(h,38,21))+star(.55,HS(h,36,29))+`<path d="${nd}" stroke="${HS(h,34,36)}" stroke-width=".04" opacity=".7" fill="none"/><circle cx="${x}" cy="${y}" r="${(q*.1).toFixed(2)}" fill="#6b4a2a"/><circle cx="${x-q*.03}" cy="${y-q*.03}" r="${(q*.04).toFixed(2)}" fill="#c9a06a"/>`}
function rForest(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'f'),P=smooth(g.path),pt=g.path;
 const dP=(x,y)=>{let m=1e9;for(let i=0;i<pt.length-1;i++){const a=pt[i],b=pt[i+1],dx=b.x-a.x,dy=b.y-a.y,t=cl(((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy||1),0,1);m=Math.min(m,Math.hypot(x-a.x-dx*t,y-a.y-dy*t))}return m},nearClearing=(x,y,p=0)=>g.clearings.some(c=>((x-c.x)/(c.rx+p))**2+((y-c.y)/(c.ry+p))**2<1),nearAccess=(x,y,p=.65)=>g.clearings.some(c=>c.access&&scenePathDistance(c.access,x,y)<p),under=(x,y,m)=>g.trees.some(t=>Math.hypot(t.x-x,t.y-y)<t.r*m),T=g.trees,pick=()=>T[D.i(0,T.length-1)];
 let o=`<rect width="${W}" height="${H}" fill="#2a4426"/>`,p='';
 for(let i=0;i<56;i++){const x=D.r(0,W),y=D.r(0,H);p+=`<ellipse cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" rx="${D.r(1.5,4.5).toFixed(1)}" ry="${D.r(1,3).toFixed(1)}" fill="${D.p(['#355a2c','#456b34','#27401f','#516c36','#5c5a38','#3a4a28'])}" opacity="${D.r(.35,.65).toFixed(2)}" transform="rotate(${D.i(0,179)} ${x.toFixed(1)} ${y.toFixed(1)})"/>`}
 o+=`<g filter="url(#rough)">${p}</g><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".5"/>`;
 g.clearings.forEach(c=>{
  o+='<ellipse cx="'+c.x+'" cy="'+c.y+'" rx="'+c.rx+'" ry="'+c.ry+'" fill="#4a7636" filter="url(#rough)"/><ellipse cx="'+c.x+'" cy="'+c.y+'" rx="'+(c.rx*.7)+'" ry="'+(c.ry*.7)+'" fill="#5c8a42" opacity=".6"/>';
  if(c.access){const a=smooth(c.access);o+='<path d="'+a+'" fill="none" stroke="#33281a" stroke-width=".72" stroke-linecap="round"/><path d="'+a+'" fill="none" stroke="#92764b" stroke-width=".43" stroke-linecap="round"/>'}
  const x=c.x,y=c.y;
  if(c.kind==='stone_circle'){
   o+='<circle cx="'+x+'" cy="'+y+'" r="'+Math.min(c.rx,c.ry)*.62+'" fill="none" stroke="#b2a58a" stroke-width=".16" stroke-dasharray=".5 .18"/><circle cx="'+x+'" cy="'+y+'" r=".72" fill="#77756b" stroke="#292923" stroke-width=".12"/><circle cx="'+x+'" cy="'+y+'" r=".35" fill="#4d493f"/>';
   for(let k=0;k<9;k++){const a=k*6.283/9,px=x+Math.cos(a)*Math.min(c.rx,c.ry)*.62,py=y+Math.sin(a)*Math.min(c.rx,c.ry)*.62;o+='<ellipse cx="'+px.toFixed(2)+'" cy="'+py.toFixed(2)+'" rx=".36" ry=".25" transform="rotate('+(k*40)+' '+px+' '+py+')" fill="#88877c" stroke="#34352e" stroke-width=".07"/>'}
  }else if(c.kind==='ruin'){
   o+='<path d="M'+(x-c.rx*.58)+' '+(y-c.ry*.35)+'h'+(c.rx*.45)+'v.28h-'+(c.rx*.45)+'zM'+(x+c.rx*.12)+' '+(y-c.ry*.3)+'h'+(c.rx*.46)+'v.28h-'+(c.rx*.46)+'z" fill="#aaa38d" stroke="#4c4b40" stroke-width=".08"/><rect x="'+(x-.38)+'" y="'+(y-.28)+'" width=".76" height="1.05" fill="#908c7b" stroke="#48483f" stroke-width=".08"/>';
  }else if(c.kind==='camp'){
   o+='<path d="M'+(x-c.rx*.48)+' '+(y+.3)+'l.85-1.12l.85 1.12Z" fill="#a34d35" stroke="#45271e" stroke-width=".08"/><path d="M'+(x+.65)+' '+(y+.45)+'l.7-.85l.7.85Z" fill="#7b9a58" stroke="#303a25" stroke-width=".07"/><circle cx="'+x+'" cy="'+(y+.65)+'" r=".42" fill="url(#fire)"/><path d="M'+(x-.28)+' '+(y+.7)+'l.56-.18M'+(x-.22)+' '+(y+.82)+'l.44-.16" stroke="#51321b" stroke-width=".14"/>';
  }else if(c.kind==='pond'){
   o+='<ellipse cx="'+x+'" cy="'+y+'" rx="'+(c.rx*.62)+'" ry="'+(c.ry*.52)+'" fill="#244e55" stroke="#b1b89a" stroke-width=".1"/><ellipse cx="'+(x-.16)+'" cy="'+(y-.12)+'" rx="'+(c.rx*.4)+'" ry="'+(c.ry*.28)+'" fill="#5b9a9b" opacity=".65"/>';
   for(let k=0;k<7;k++){const a=k*.89,px=x+Math.cos(a)*c.rx*.8,py=y+Math.sin(a)*c.ry*.7;o+='<path d="M'+px+' '+py+'l.12-.62m-.12.62l-.2-.42" stroke="#71934a" stroke-width=".08"/>'}
  }else if(c.kind==='watch_hut'){
   o+='<rect x="'+(x-.9)+'" y="'+(y-.65)+'" width="1.8" height="1.25" fill="#704a2e" stroke="#281b13" stroke-width=".1"/><path d="M'+(x-1.1)+' '+(y-.6)+'L'+x+' '+(y-1.45)+'L'+(x+1.1)+' '+(y-.6)+'Z" fill="#45553a" stroke="#202a1d" stroke-width=".1"/><rect x="'+(x-.2)+'" y="'+(y-.05)+'" width=".4" height=".65" fill="#24170f"/><circle cx="'+(x+.58)+'" cy="'+(y-.2)+'" r=".09" fill="#ffd27a"/>';
  }
 });o+=`<path d="${P}" fill="none" stroke="#6f5d3c" stroke-width="1.9" stroke-linecap="round" filter="url(#rough)"/><path d="${P}" fill="none" stroke="#9a8658" stroke-width="1" stroke-linecap="round" opacity=".7" filter="url(#rough)"/><path d="${P}" fill="none" stroke="#5b4a2c" stroke-width=".06" stroke-dasharray=".6 .5" opacity=".6" transform="translate(0 -.3)"/><path d="${P}" fill="none" stroke="#5b4a2c" stroke-width=".06" stroke-dasharray=".5 .6" opacity=".6" transform="translate(0 .35)"/>`;
 let st='';for(let i=0;i<70;i++){const a=pt[D.i(0,pt.length-1)],x=a.x+D.r(-1,1),y=a.y+D.r(-1,1),r=D.r(.05,.13);st+=`<ellipse cx="${x.toFixed(2)}" cy="${y.toFixed(2)}" rx="${r.toFixed(2)}" ry="${(r*.75).toFixed(2)}" fill="${D.p(['#8a8574','#6e6a5c','#a39d88'])}"/>`}o+=`<g class="fine">${st}</g>`;
 let lt='';for(let i=0;i<300;i++){const t=pick(),a=D.r(0,6.283),d=t.r*D.r(.7,1.8),x=t.x+Math.cos(a)*d,y=t.y+Math.sin(a)*d;if(dP(x,y)<.9||nearClearing(x,y,.65)||nearAccess(x,y,.85))continue;lt+=`<use href="#lf" transform="translate(${x.toFixed(2)} ${y.toFixed(2)}) rotate(${D.i(0,359)}) scale(${D.r(.5,.9).toFixed(2)})" fill="${D.p(['#a3752f','#8a5a22','#b8923e','#6e4a1c','#7a8a34','#9a6a28'])}"/>`}o+=`<g class="fine" opacity=".85">${lt}</g>`;
 let tf='';for(let i=0;i<160;i++){const x=D.r(.3,W-.3),y=D.r(.5,H-.2);if(dP(x,y)<1||under(x,y,.7)||nearClearing(x,y,.85)||nearAccess(x,y,1.0))continue;tf+=`<use href="#tf" x="${x.toFixed(2)}" y="${y.toFixed(2)}" stroke="${D.p(['#4d7a38','#5f8f42','#3b6030','#7a9a48'])}"/>`}o+=`<g opacity=".9">${tf}</g>`;
 for(let i=0;i<30;i++){const t=pick(),a=D.r(0,6.283),d=t.r*D.r(.95,1.5),x=t.x+Math.cos(a)*d,y=t.y+Math.sin(a)*d;if(dP(x,y)<1.2||under(x,y,.85)||nearClearing(x,y,.65)||nearAccess(x,y,.85))continue;for(let k=0;k<3;k++)o+=`<use href="#fn" transform="translate(${x.toFixed(2)} ${y.toFixed(2)}) rotate(${(a*57.3+D.i(-50,50)+k*40-40).toFixed(0)}) scale(${D.r(.55,.95).toFixed(2)})"/>`}
  for(let i=0;i<20;i++){const t=pick(),a=D.r(0,6.283),d=t.r*D.r(.9,1.4),x=t.x+Math.cos(a)*d,y=t.y+Math.sin(a)*d;if(dP(x,y)<1.2||under(x,y,.85)||nearClearing(x,y,.65)||nearAccess(x,y,.85))continue;const c=D.p(['#c0392b','#d9a441','#e8dcc0','#b5651d']);for(let k=0,m=D.i(2,4);k<m;k++){const bx=x+D.r(-.25,.25),by=y+D.r(-.2,.2);if(nearClearing(bx,by,.6)||nearAccess(bx,by,.75))continue;o+='<use href="#mu" x="'+bx.toFixed(2)+'" y="'+by.toFixed(2)+'" color="'+c+'" transform="translate(0 0) scale(1)"/>'}}
 for(let i=0;i<10;i++){const x=D.r(2,W-2),y=D.r(2,H-2);if(dP(x,y)<1.3||under(x,y,.9)||nearClearing(x,y,.65)||nearAccess(x,y,.85))continue;const a=D.r(0,3.14),l=D.r(1,2.1),ex=x+Math.cos(a)*l,ey=y+Math.sin(a)*l;o+=`<path d="M${x.toFixed(2)} ${y.toFixed(2)}L${ex.toFixed(2)} ${ey.toFixed(2)}" stroke="#2a1a0c" stroke-width=".17" stroke-linecap="round" opacity=".5" transform="translate(.06 .08)"/><path d="M${x.toFixed(2)} ${y.toFixed(2)}L${ex.toFixed(2)} ${ey.toFixed(2)}M${(x+(ex-x)*.5).toFixed(2)} ${(y+(ey-y)*.5).toFixed(2)}l${(Math.cos(a+1)*.4).toFixed(2)} ${(Math.sin(a+1)*.4).toFixed(2)}M${(x+(ex-x)*.75).toFixed(2)} ${(y+(ey-y)*.75).toFixed(2)}l${(Math.cos(a-1)*.3).toFixed(2)} ${(Math.sin(a-1)*.3).toFixed(2)}" stroke="#6b4a2a" stroke-width=".12" stroke-linecap="round"/><path d="M${x.toFixed(2)} ${y.toFixed(2)}L${ex.toFixed(2)} ${ey.toFixed(2)}" stroke="#a37a4a" stroke-width=".04" opacity=".7"/>`}
 g.flowers.forEach((f,i)=>{const c=['#e8d36a','#e58fb2','#cfe7ff'][i%3];o+=`<circle cx="${f.x}" cy="${f.y}" r="${f.r*1.3}" fill="${c}" opacity=".9"/><circle cx="${f.x}" cy="${f.y}" r="${f.r*.5}" fill="#8a5a1c"/>`});
 g.rocks.forEach(k=>o+=rock(D,k.x,k.y,k.r,PAL.mossy,D()<.5));
 g.stumps.forEach(k=>{o+=`<ellipse cx="${k.x+.1}" cy="${k.y+.12}" rx="${k.r*1.2}" ry="${k.r}" fill="#000" opacity=".3"/><circle cx="${k.x}" cy="${k.y}" r="${k.r*1.12}" fill="#4a2f18" stroke="#24150a" stroke-width=".04"/><circle cx="${k.x}" cy="${k.y}" r="${k.r*.8}" fill="#c79a5e"/>`;for(let j=1;j<=3;j++)o+=`<circle cx="${k.x}" cy="${k.y}" r="${k.r*.8*j/4}" fill="none" stroke="#8a6335" stroke-width=".03"/>`;o+=`<path d="M${k.x-k.r*.1} ${k.y}l${k.r*.7} ${-k.r*.3}" stroke="#8a6335" stroke-width=".03"/>`});
 g.bushes.forEach(b=>{const l=[[0,0,1],[-.5,.2,.7],[.5,.15,.7],[.1,-.4,.65]].slice(0,D.i(3,4));o+=`<path d="${l.map(a=>cir(b.x+a[0]*b.r,b.y+a[1]*b.r,b.r*a[2])).join('')}" fill="#25502a"/><path d="${l.map(a=>cir(b.x+a[0]*b.r-b.r*.12,b.y+a[1]*b.r-b.r*.14,b.r*a[2]*.72)).join('')}" fill="#3a7536"/><path d="${cir(b.x-b.r*.3,b.y-b.r*.35,b.r*.3)}" fill="#6aa850" opacity=".7"/>`;if(D()<.3)o+=`<path class="fine" d="${cir(b.x+b.r*.2,b.y,.05)}${cir(b.x-b.r*.3,b.y+b.r*.2,.05)}${cir(b.x+b.r*.5,b.y-b.r*.2,.05)}" fill="#c0392b"/>`});
 g.trees.forEach((t,i)=>o+=t.k?pine(s,t,i):oak(s,t,i));
 let dp='';for(let i=0;i<46;i++)dp+=`<ellipse cx="${D.r(0,W).toFixed(1)}" cy="${D.r(0,H).toFixed(1)}" rx="${D.r(.4,1.1).toFixed(2)}" ry="${D.r(.3,.8).toFixed(2)}"/>`;
 return o+`<g fill="#fff3b0" opacity=".1" filter="url(#blur)">${dp}</g><rect width="${W}" height="${H}" fill="url(#sun)"/>`}
/* ---------- MAĞARA ---------- */
function rCave(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'c'),f=c=>c==='.',fl=runs(g.grid,f),E=edges(g.grid,f),G=g.grid,F=(x,y)=>!!G[y]&&G[y][x]==='.';
 const ec=[];for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(F(x,y))[[0,-1],[0,1],[-1,0],[1,0]].forEach(([dx,dy])=>{if(!F(x+dx,y+dy))ec.push([x,y,dx,dy])});
 let o=`<rect width="${W}" height="${H}" fill="#15141a"/>`,m='';
 for(let i=0;i<44;i++)m+=`<ellipse cx="${D.r(0,W).toFixed(1)}" cy="${D.r(0,H).toFixed(1)}" rx="${D.r(1.5,5).toFixed(1)}" ry="${D.r(1,3.5).toFixed(1)}" fill="${D.p(['#1d1b22','#121116','#211e25','#191720'])}" opacity=".6"/>`;
 o+=`<g filter="url(#rough)">${m}</g><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".5"/>`;
 let s1='',s2='';for(let i=0;i<30;i++){const y0=D.r(-3,H+3),sl=D.r(-.3,.3);let d=`M-1 ${y0.toFixed(2)}`;for(let x=2;x<=W+2;x+=D.r(3,6))d+=`L${x.toFixed(2)} ${(y0+sl*x+D.r(-.35,.35)).toFixed(2)}`;if(i%3)s1+=d;else s2+=d}
 o+=`<path d="${s1}" fill="none" stroke="#26232b" stroke-width=".12"/><path d="${s2}" fill="none" stroke="#0c0b0f" stroke-width=".2"/>`;
 let cr='';for(let i=0;i<30&&ec.length;i++){const e=D.p(ec);let x=e[0]+.5+e[2]*.5,y=e[1]+.5+e[3]*.5,d=`M${x} ${y}`;const n=D.i(3,6);for(let k=0;k<n;k++){x+=e[2]*D.r(.3,.7)+D.r(-.4,.4)*Math.abs(e[3]);y+=e[3]*D.r(.3,.7)+D.r(-.4,.4)*Math.abs(e[2]);d+=`L${x.toFixed(2)} ${y.toFixed(2)}`;if(k===1&&D()<.6)d+=`l${D.r(-.7,.7).toFixed(2)} ${D.r(-.7,.7).toFixed(2)}M${x.toFixed(2)} ${y.toFixed(2)}`}cr+=d}
 o+=`<path d="${cr}" fill="none" stroke="#050407" stroke-width=".07" stroke-linecap="round"/>`;
 const VC=[['#c79a3a','#e8c45a'],['#7fb2c9','#bfe3f2'],['#b96b4b','#e0916a']];for(let i=0;i<7;i++){const c=D.p(VC);let x=D.r(2,W-2),y=D.r(2,H-2),a=D.r(0,6.28),d=`M${x.toFixed(2)} ${y.toFixed(2)}`,nu='';for(let k=0,n=D.i(6,11);k<n;k++){a+=D.r(-.5,.5);x+=Math.cos(a)*D.r(.6,1.1);y+=Math.sin(a)*D.r(.6,1.1);d+=`L${x.toFixed(2)} ${y.toFixed(2)}`;if(k%3===1)nu+=cir(x,y,D.r(.06,.12))}o+=`<g opacity=".55"><path d="${d}" fill="none" stroke="${c[0]}" stroke-width="${D.r(.04,.07).toFixed(2)}" stroke-linecap="round" stroke-dasharray="${D.r(.5,1.4).toFixed(2)} ${D.r(.1,.3).toFixed(2)}"/><path d="${nu}" fill="${c[1]}"/></g>`}
 o+=`<path d="${fl}" fill="#050507" stroke="#050507" stroke-width="1.1" stroke-linejoin="round" filter="url(#rough)"/><path d="${fl}" fill="#4d473f" filter="url(#rough)"/>`;
 let pc='';for(let i=0;i<80;i++)pc+=`<ellipse cx="${D.r(0,W).toFixed(1)}" cy="${D.r(0,H).toFixed(1)}" rx="${D.r(.6,2.2).toFixed(1)}" ry="${D.r(.4,1.5).toFixed(1)}" fill="${D.p(['#5a534a','#403b34','#4a463e','#3d3a33','#564c3c','#6a6156'])}" opacity="${D.r(.25,.5).toFixed(2)}" transform="rotate(${D.i(0,179)} 0 0)"/>`;
 pc=pc.replace(/<ellipse cx="([\d.]+)" cy="([\d.]+)"([^>]*?)transform="rotate\((\d+) 0 0\)"/g,(a,x,y,r,k)=>`<ellipse cx="${x}" cy="${y}"${r}transform="rotate(${k} ${x} ${y})"`);
 let gr=[[],[],[]];for(let i=0;i<230;i++)gr[i%3].push(cir(D.r(0,W),D.r(0,H),D.r(.03,.1)));let ck='';for(let i=0;i<30;i++){const x=D.r(1,W-1),y=D.r(1,H-1);ck+=wob(D,x,y,x+D.r(-2.5,2.5),y+D.r(-2.5,2.5),D.i(3,5),.25)}
 o+=`<clipPath id="fc"><path d="${fl}"/></clipPath><g filter="url(#rough)"><g clip-path="url(#fc)">${pc}<path d="${ck}" fill="none" stroke="#2c2823" stroke-width=".05" opacity=".8"/><g class="fine"><path d="${gr[0].join('')}" fill="#2f2b26"/><path d="${gr[1].join('')}" fill="#6d655a"/><path d="${gr[2].join('')}" fill="#8a8074" opacity=".7"/></g></g></g>`;
 o+=`<path d="${E}" fill="none" stroke="#7b7266" stroke-width=".22" opacity=".45" filter="url(#rough)"/>`;
 let te='';ec.forEach(e=>{if(D()<.3){const bx=e[0]+.5+e[2]*.5,by=e[1]+.5+e[3]*.5,tx=-e[3]*.22,ty=e[2]*.22,l=D.r(.22,.5);te+=`M${(bx-tx).toFixed(2)} ${(by-ty).toFixed(2)}L${(bx-e[2]*l).toFixed(2)} ${(by-e[3]*l).toFixed(2)}L${(bx+tx).toFixed(2)} ${(by+ty).toFixed(2)}Z`}});o+=`<path d="${te}" fill="#0a090c" opacity=".7" filter="url(#rough)"/>`;
 let mo='';g.puddles.forEach(p=>{mo+=cir(p.x+D.r(-1,1),p.y+D.r(-.8,.8),D.r(.4,.9))});o+=`<path d="${mo}" fill="#3f6a3a" opacity=".5" filter="url(#rough)"/>`;
 g.puddles.forEach(p=>{
  const lake=p.kind==='underground_lake';
  o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+(p.rx*1.5)+'" ry="'+(p.ry*1.5)+'" fill="#182e3a" opacity=".55" filter="url(#rough)"/><ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="'+(lake?'#123e56':'#1c4a63')+'" stroke="'+(lake?'#8bc5d5':'#0e2432')+'" stroke-width="'+(lake?'.13':'.07')+'" filter="url(#rough)"/><ellipse cx="'+(p.x-p.rx*.13)+'" cy="'+(p.y-p.ry*.1)+'" rx="'+(p.rx*.65)+'" ry="'+(p.ry*.6)+'" fill="#2b6f92" opacity="'+(lake?'.82':'.7')+'"/><ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+(p.rx*.4)+'" ry="'+(p.ry*.35)+'" fill="none" stroke="#bfe3f2" stroke-width=".035" opacity=".58"/><path d="M'+(p.x-p.rx*.5)+' '+(p.y-p.ry*.35)+'q'+(p.rx*.4)+' '+(-p.ry*.25)+' '+(p.rx*.8)+' 0" stroke="#e6f6ff" stroke-width="'+(lake?'.09':'.05')+'" fill="none" opacity=".7"/>';
 });
 g.rooms.forEach(room=>{
  const x=room.x,y=room.y,rx=room.rx,ry=room.ry;
  if(room.kind==='fossil_bed'){
   for(let k=0;k<6;k++){const q=x-rx*.43+k*rx*.17;o+='<path d="M'+q+' '+(y+ry*.34)+'q-.3-'+(ry*.55)+' .42-'+(ry*.58)+'q.55 .03 .45 '+(ry*.58)+'" fill="none" stroke="#c0b39b" stroke-width=".11" opacity=".75"/>'}
  }else if(room.kind==='fungal_garden'){
   for(let k=0;k<10;k++){const a=k*2.4,px=x+Math.cos(a)*rx*.58,py=y+Math.sin(a)*ry*.52,h=.2+(k%3)*.09;o+='<path d="M'+px+' '+py+'v-'+h+'" stroke="#c4c0a4" stroke-width=".07"/><path d="M'+(px-.23)+' '+(py-h)+'q.23-.3.46 0Z" fill="'+(k%2?'#a75e81':'#d1a36c')+'" stroke="#4a3445" stroke-width=".04"/>'}
  }else if(room.kind==='shrine'){
   o+='<rect x="'+(x-.72)+'" y="'+(y-.52)+'" width="1.44" height="1.04" rx=".08" fill="#77736a" stroke="#c4b89f" stroke-width=".09"/><rect x="'+(x-.35)+'" y="'+(y-.2)+'" width=".7" height=".42" fill="#382e38" stroke="#caa46b" stroke-width=".05"/><circle cx="'+x+'" cy="'+(y-.55)+'" r=".34" fill="#8bd8df" opacity=".7" filter="url(#glow)"/>';
  }else if(room.kind==='echo_chamber'){
   for(let k=1;k<=4;k++)o+='<ellipse cx="'+x+'" cy="'+y+'" rx="'+(rx*k*.16)+'" ry="'+(ry*k*.16)+'" fill="none" stroke="#a6abb0" stroke-width=".06" opacity="'+(.58-k*.09)+'"/>';
  }else if(room.kind==='crystal_grotto'){
   for(let k=0;k<7;k++){const a=k*.9,px=x+Math.cos(a)*rx*.52,py=y+Math.sin(a)*ry*.5;o+='<path d="M'+(px-.16)+' '+(py+.28)+'l.16-.82l.22.82Z" fill="'+(k%2?'#7bd4e5':'#be9bea')+'" stroke="#273b47" stroke-width=".04"/>'}
  }
 });
 let pb='';;g.pebbles.forEach((p,i)=>pb+=`<circle cx="${p.x}" cy="${p.y}" r="${p.r}" fill="${i%3?'#3a352f':'#6a6258'}"/>`);o+=`<g class="fine">${pb}</g>`;
 let rb=0;ec.forEach(e=>{if(rb<44&&D()<.07){rb++;o+=rock(D,e[0]+.5+D.r(-.2,.2)-e[2]*.25,e[1]+.5+D.r(-.2,.2)-e[3]*.25,D.r(.12,.26),PAL.cave)}});
 for(let k=0;k<5&&ec.length;k++){const e=D.p(ec);for(let j=0,n=D.i(4,7);j<n;j++)o+=rock(D,e[0]+.5-e[2]*.5+D.r(-.6,.6),e[1]+.5-e[3]*.5+D.r(-.6,.6),D.r(.12,.3),PAL.cave)}
 g.stalagmites.forEach(p=>{const w=p.s*.5;o+=`<ellipse cx="${p.x}" cy="${p.y+p.s*.4}" rx="${w*1.2}" ry="${w*.5}" fill="#000" opacity=".35"/><path d="M${p.x-w} ${p.y+p.s*.4}L${p.x} ${p.y-p.s}L${p.x+w} ${p.y+p.s*.4}Z" fill="#6b645b" stroke="#2a2723" stroke-width=".04"/><path d="M${p.x} ${p.y-p.s}L${p.x+w} ${p.y+p.s*.4}L${p.x+w*.1} ${p.y+p.s*.4}Z" fill="#3b3732"/><path d="M${p.x-w*.7} ${p.y+p.s*.1}h${w*1.2}M${p.x-w*.45} ${p.y-p.s*.25}h${w*.8}" stroke="#2a2723" stroke-width=".03" opacity=".7"/><path d="M${p.x-w*.2} ${p.y-p.s*.8}L${p.x-w*.6} ${p.y+p.s*.3}" stroke="#a69d90" stroke-width=".03" opacity=".6"/>`});
 g.crystals.forEach(c=>{o+=`<circle cx="${c.x}" cy="${c.y}" r="1.1" fill="${esc(c.c)}" opacity=".4" filter="url(#halo)"/><g filter="url(#glow)">`;for(let i=0;i<c.n+1;i++){const a=(c.a+i*47)*Math.PI/180,x=c.x+Math.cos(a)*.24*i,y=c.y+Math.sin(a)*.2*i,h=.38+.13*((i*7+c.a)%4),w=.1+.02*(i%3),tl=D.r(-.08,.08);o+=`<path d="M${x-w} ${y+.1}L${x+tl} ${y-h}L${x} ${y+.1}Z" fill="${esc(c.c)}"/><path d="M${x} ${y+.1}L${x+tl} ${y-h}L${x+w} ${y+.1}Z" fill="${esc(c.c)}"/><path d="M${x} ${y+.1}L${x+tl} ${y-h}L${x+w} ${y+.1}Z" fill="#000" opacity=".32"/><path d="M${x+tl} ${y-h}L${x-w*.3} ${y}" stroke="#fff" stroke-opacity=".6" stroke-width=".03"/>`}o+='</g>'});
 g.puddles.concat(g.crystals).slice(0,6).forEach((p,i)=>{for(let k=0;k<3;k++)o+=`<use href="#mu" x="${(p.x+D.r(-1.4,1.4)).toFixed(2)}" y="${(p.y+D.r(.5,1.4)).toFixed(2)}" color="#6fe3ff" transform="scale(1)" filter="url(#glow)" opacity=".9"/>`});
 g.dark.forEach(d=>o+=`<circle cx="${d.x}" cy="${d.y}" r="${d.r}" fill="url(#rg)"/>`);return o}
/* ---------- ZİNDAN ---------- */
function rDungeon(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'z'),G=g.grid,fl=(x,y)=>!!G[y]&&G[y][x]!=='#',f=c=>c!=='#',T=['#3a5a9a','#9a3a3a','#3a8a5a','#8a6a2a'];
 let o=`<rect width="${W}" height="${H}" fill="url(#wallst)"/>`;const B=[[],[],[],[],[]],SH=['#2a2733','#332f3d','#3b3746','#26232e','#413c4d'];
 for(let y=0;y<H;y++)for(let x=0;x<W;x++){if(fl(x,y))continue;let adj=false;for(let dy=-1;dy<=1;dy++)for(let dx=-1;dx<=1;dx++)if(fl(x+dx,y+dy))adj=true;if(!adj)continue;
  for(let r=0;r<2;r++){const yy=y+r*.5,c=D.r(.3,.7)+(r?.12:-.12);[[x,c],[x+c,1-c]].forEach(([bx,bw])=>B[D.i(0,4)].push(`M${(bx+.02).toFixed(2)} ${(yy+.02).toFixed(2)}h${(bw-.04).toFixed(2)}v.46h${(-(bw-.04)).toFixed(2)}z`))}}
 B.forEach((a,i)=>o+=`<path d="${a.join('')}" fill="${SH[i]}"/>`);
 o+=`<path d="${runs(G,f)}" fill="url(#slab)"/>`;const S=[[],[],[]];
 for(let y=0;y<H;y++)for(let x=0;x<W;x++)if(fl(x,y)){const r=D();const k=r<.18?0:r<.3?1:r<.35?2:-1;if(k>=0)S[k].push(`M${x} ${y}h1v1h-1z`)}
 o+=`<path d="${S[0].join('')}" fill="#000" opacity=".16"/><path d="${S[1].join('')}" fill="#9a96b0" opacity=".1"/><path d="${S[2].join('')}" fill="#3e5a38" opacity=".22"/>`;
 g.rooms.forEach((r,i)=>o+=`<rect x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}" fill="${T[g.tints[i]%4]}" opacity=".13"/>`);
  g.rooms.forEach(r=>{
   const x=r.x,y=r.y,w=r.w,h=r.h,cx=x+w/2,cy=y+h/2;
   if(r.kind==='library'){
    for(let k=0;k<2;k++){const sy=y+.42+k*(h-.9);o+='<rect x="'+(x+.3)+'" y="'+sy+'" width="'+(w-.6)+'" height=".42" fill="#4a3023" stroke="#1d1514" stroke-width=".05"/>';for(let bx=x+.48;bx<x+w-.45;bx+=.24)o+='<rect x="'+bx+'" y="'+(sy+.06)+'" width=".15" height=".28" fill="'+D.p(['#a46b43','#b19a62','#66809a','#925d72'])+'"/>'}
   }else if(r.kind==='cells'){
    const gx=x+.45,gy=y+.55,gh=h-1.1;o+='<rect x="'+gx+'" y="'+gy+'" width="'+(w-.9)+'" height="'+gh+'" fill="#24262d" stroke="#9a9588" stroke-width=".07"/>';for(let bx=gx+.28;bx<x+w-.6;bx+=.34)o+='<path d="M'+bx+' '+gy+'v'+gh+'" stroke="#aeb0b5" stroke-width=".065"/>';
   }else if(r.kind==='crypt'){
    for(let k=0;k<Math.max(1,Math.floor((w-1)/2.4));k++){const tx=x+.65+k*2.25;o+='<rect x="'+tx+'" y="'+(cy-.42)+'" width="1.55" height=".86" rx=".12" fill="#77716b" stroke="#c4b8a0" stroke-width=".08"/><path d="M'+(tx+.25)+' '+cy+'h1.05M'+(tx+.78)+' '+(cy-.25)+'v.5" stroke="#3c3940" stroke-width=".055"/>'}
   }else if(r.kind==='guard'){
    o+='<rect x="'+(cx-.75)+'" y="'+(cy-.55)+'" width="1.5" height="1.1" fill="#704a2d" stroke="#2b1d14" stroke-width=".08"/><path d="M'+(cx-.48)+' '+(cy-.3)+'h.95M'+(cx-.48)+' '+(cy-.05)+'h.95" stroke="#bf9963" stroke-width=".06"/>';for(let k=0;k<3;k++)o+='<path d="M'+(x+.48+k*.25)+' '+(y+.42)+'l.22 1.15" stroke="#a6a2a0" stroke-width=".08"/>';
   }else if(r.kind==='barracks'){
    for(let k=0;k<2;k++){const by=y+.55+k*(h-1.55);o+='<rect x="'+(x+.45)+'" y="'+by+'" width="'+(w-.9)+'" height=".72" rx=".08" fill="#6c5646" stroke="#2c211b" stroke-width=".06"/><rect x="'+(x+.58)+'" y="'+(by+.1)+'" width=".42" height=".45" fill="#c1b8a4"/><path d="M'+(x+1.08)+' '+(by+.1)+'h'+(w-1.7)+'" stroke="#b38d68" stroke-width=".06"/>'}
   }else if(r.kind==='treasury'){
    for(let k=0;k<5;k++){const tx=x+.7+(k%3)*.9,ty=cy+(Math.floor(k/3)-.5)*.85;o+='<ellipse cx="'+tx+'" cy="'+ty+'" rx=".34" ry=".2" fill="#d3ad4e" stroke="#6c4e19" stroke-width=".04"/><path d="M'+(tx-.18)+' '+ty+'h.36" stroke="#fff0a5" stroke-width=".04"/>'}
   }else if(r.kind==='ritual'){
    o+='<ellipse cx="'+cx+'" cy="'+cy+'" rx="'+Math.max(.8,w*.28)+'" ry="'+Math.max(.65,h*.3)+'" fill="none" stroke="#b65e5c" stroke-width=".09" stroke-dasharray=".3 .14"/><path d="M'+cx+' '+(cy-1)+'l.7 1l-.7 1l-.7-1Z" fill="#a45e65" stroke="#dfb184" stroke-width=".05"/>';
   }else{o+='<rect x="'+(x+.5)+'" y="'+(y+.5)+'" width="'+(w-1)+'" height=".35" fill="#73563a" stroke="#30251d" stroke-width=".04"/>'}
  });

 let ck='',ck2='';for(let i=0;i<36;i++){const r=D.p(g.rooms),x=r.x+D.r(.3,r.w-.3),y=r.y+D.r(.3,r.h-.3),d=wob(D,x,y,x+D.r(-2,2),y+D.r(-2,2),D.i(3,5),.2);if(i<14)ck+=d;else ck2+=d}
 o+=`<path d="${ck}" fill="none" stroke="#14111a" stroke-width=".06" stroke-linecap="round"/><path class="fine" d="${ck2}" fill="none" stroke="#14111a" stroke-width=".04"/>`;
 let mo='';for(let i=0;i<6;i++){const r=D.p(g.rooms);mo+=cir(r.x+D.r(.5,r.w-.5),r.y+D.r(.5,r.h-.5),D.r(.4,1.1))}o+=`<path d="${mo}" fill="#3e5a38" opacity=".35" filter="url(#rough)"/>`;
 const used=new Set([...g.pillars,...g.traps,...g.chests].map(p=>p.x+','+p.y));for(let i=0;i<2;i++)used.add((g.altar.x+i)+','+g.altar.y);g.doors.forEach(d=>used.add(d.x+','+d.y));
 const wc=[];for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(fl(x,y)&&G[y][x]==='.')[[0,-1],[0,1],[-1,0],[1,0]].forEach(([dx,dy])=>{if(!fl(x+dx,y+dy))wc.push([x,y,dx,dy])});
 const free=()=>{for(let k=0;k<120;k++){const r=D.p(g.rooms),x=r.x+D.i(0,r.w-1),y=r.y+D.i(0,r.h-1),box={x,y,w:1,h:1};if(!used.has(x+','+y)&&!(g.reserved||[]).some(p=>hit(box,p,.12))){used.add(x+','+y);return[x,y]}}return null};
 for(let i=0;i<16;i++){const e=wc.length?D.p(wc):null;if(!e)break;const x=e[0]+.5-e[2]*.1+D.r(-.2,.2),y=e[1]+.5-e[3]*.1+D.r(-.2,.2);for(let k=0,n=D.i(3,5);k<n;k++)o+=rock(D,x+D.r(-.35,.35),y+D.r(-.3,.3),D.r(.1,.24),PAL.dun)}
 g.rooms.forEach(r=>[[r.x,r.y,1,1],[r.x+r.w,r.y,-1,1],[r.x,r.y+r.h,1,-1],[r.x+r.w,r.y+r.h,-1,-1]].forEach(([cx,cy,sx,sy])=>{if(D()<.45){const L=D.r(.9,1.5);let d='';for(let k=0;k<=4;k++){const a=k*Math.PI/8;d+=`M${cx} ${cy}L${(cx+sx*Math.cos(a)*L).toFixed(2)} ${(cy+sy*Math.sin(a)*L).toFixed(2)}`}for(let k=1;k<=3;k++){const r2=L*k/3.4;d+=`M${(cx+sx*r2).toFixed(2)} ${cy}Q${(cx+sx*r2*.7).toFixed(2)} ${(cy+sy*r2*.7).toFixed(2)} ${cx} ${(cy+sy*r2).toFixed(2)}`}o+=`<path d="${d}" fill="none" stroke="#d8d8e0" stroke-width=".025" opacity=".5"/>`}}));
 g.traps.forEach(t=>o+=`<rect x="${t.x+.06}" y="${t.y+.06}" width=".88" height=".88" fill="#7a2f2f" opacity=".45" stroke="#3a1111" stroke-width=".05"/><path d="M${t.x+.2} ${t.y+.2}h.6v.6h-.6z" fill="none" stroke="#3a1111" stroke-width=".03" opacity=".7"/><path d="M${t.x+.25} ${t.y+.7}l.1-.3l.1.3M${t.x+.55} ${t.y+.7}l.1-.3l.1.3M${t.x+.4} ${t.y+.45}l.08-.22l.08.22" stroke="#c9c9d0" stroke-width=".04" fill="none"/><circle cx="${t.x+.2}" cy="${t.y+.2}" r=".03" fill="#c9c9d0"/><circle cx="${t.x+.8}" cy="${t.y+.8}" r=".03" fill="#c9c9d0"/>`);
 const E=edges(G,f);o+=`<path d="${E}" stroke="#08070b" stroke-width=".34" fill="none" stroke-linecap="square"/><path d="${E}" stroke="#58536a" stroke-width=".05" fill="none" opacity=".8"/>`;
 for(let i=0;i<7;i++){const e=wc.length?D.p(wc):null;if(!e)break;const bx=e[0]+.5+e[2]*.5,by=e[1]+.5+e[3]*.5;let d=`M${bx} ${by}`,x=bx,y=by;const sg=D.r(.15,.5);for(let k=1;k<=6;k++){x=bx-e[2]*.05+(e[3]?k*.2*(D()<.5?1:1):0)*0;y=by-e[3]*.05;d+=`Q${(bx-e[3]*k*.12+e[2]*.1).toFixed(2)} ${(by+e[2]*k*.12*0+Math.abs(e[3])*0+k*.1*(e[3]?0:1)+(e[3]?0:0)).toFixed(2)} ${(bx+(e[3]?k*.22:-e[2]*.1)).toFixed(2)} ${(by+(e[3]?sg*.2:k*.22)).toFixed(2)}`}o+=`<path d="${d}" fill="none" stroke="#8b8f9a" stroke-width=".07" stroke-dasharray=".07 .05" opacity=".85"/><circle cx="${bx}" cy="${by}" r=".07" fill="#4a4d56"/>`}
 g.doors.forEach(d=>{const hz=d.o==='h',bar=D()<.28;if(bar){let b='';for(let k=0;k<5;k++)b+=hz?`M${d.x+.12+k*.19} ${d.y+.22}v.56`:`M${d.x+.22} ${d.y+.12+k*.19}h.56`;o+=`<rect x="${d.x+.04}" y="${d.y+.04}" width=".92" height=".92" fill="#000" opacity=".25"/><path d="${b}" stroke="#7d818c" stroke-width=".07" stroke-linecap="round"/><path d="${hz?`M${d.x+.06} ${d.y+.3}h.88M${d.x+.06} ${d.y+.7}h.88`:`M${d.x+.3} ${d.y+.06}v.88M${d.x+.7} ${d.y+.06}v.88`}" stroke="#3a3d45" stroke-width=".06"/>`}
  else{o+=hz?`<rect x="${d.x+.04}" y="${d.y+.34}" width=".92" height=".32" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/><path d="M${d.x+.04} ${d.y+.45}h.92M${d.x+.04} ${d.y+.55}h.92" stroke="#3d2511" stroke-width=".02"/><rect x="${d.x+.22}" y="${d.y+.34}" width=".07" height=".32" fill="#3a3d45"/><rect x="${d.x+.7}" y="${d.y+.34}" width=".07" height=".32" fill="#3a3d45"/><circle cx="${d.x+.5}" cy="${d.y+.5}" r=".05" fill="#c9a14a"/>`:`<rect x="${d.x+.34}" y="${d.y+.04}" width=".32" height=".92" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/><path d="M${d.x+.45} ${d.y+.04}v.92M${d.x+.55} ${d.y+.04}v.92" stroke="#3d2511" stroke-width=".02"/><rect x="${d.x+.34}" y="${d.y+.22}" width=".32" height=".07" fill="#3a3d45"/><rect x="${d.x+.34}" y="${d.y+.7}" width=".32" height=".07" fill="#3a3d45"/><circle cx="${d.x+.5}" cy="${d.y+.5}" r=".05" fill="#c9a14a"/>`}});
 g.pillars.forEach(p=>o+=`<ellipse cx="${p.x+.58}" cy="${p.y+.64}" rx=".46" ry=".4" fill="#000" opacity=".35"/><rect x="${p.x+.06}" y="${p.y+.06}" width=".88" height=".88" rx=".05" fill="#6e6a79" stroke="#2c2a34" stroke-width=".04"/><circle cx="${p.x+.5}" cy="${p.y+.5}" r=".36" fill="#8d8a96" stroke="#33313b" stroke-width=".05"/><circle cx="${p.x+.5}" cy="${p.y+.5}" r=".26" fill="none" stroke="#a9a6b4" stroke-width=".03" opacity=".7"/><path d="M${p.x+.3} ${p.y+.4}Q${p.x+.38} ${p.y+.28} ${p.x+.52} ${p.y+.26}" stroke="#c9c6d4" stroke-width=".05" fill="none" opacity=".7"/><path d="M${p.x+.58} ${p.y+.45}l.06.12l-.04.14" stroke="#2c2a34" stroke-width=".02" fill="none"/>`);
 g.chests.forEach(c=>o+=`<rect x="${c.x+.16}" y="${c.y+.3}" width=".7" height=".5" rx=".08" fill="#000" opacity=".3"/><rect x="${c.x+.14}" y="${c.y+.24}" width=".72" height=".52" rx=".08" fill="#7a4a1d" stroke="#2b1708" stroke-width=".05"/><path d="M${c.x+.14} ${c.y+.36}h.72M${c.x+.14} ${c.y+.5}h.72M${c.x+.14} ${c.y+.64}h.72" stroke="#4a2c10" stroke-width=".02"/><rect x="${c.x+.22}" y="${c.y+.24}" width=".08" height=".52" fill="#4a4d56"/><rect x="${c.x+.7}" y="${c.y+.24}" width=".08" height=".52" fill="#4a4d56"/><rect x="${c.x+.43}" y="${c.y+.4}" width=".14" height=".16" rx=".02" fill="#d6a93a" stroke="#6a4c10" stroke-width=".02"/>`);
 const a=g.altar;let rn='',tk='';for(let k=0;k<16;k++){const t=k*Math.PI/8;tk+=`M${a.x+1+Math.cos(t)*1.55} ${a.y+.5+Math.sin(t)*1.55}L${a.x+1+Math.cos(t)*1.8} ${a.y+.5+Math.sin(t)*1.8}`}
 o+=`<circle cx="${a.x+1}" cy="${a.y+.5}" r="1.6" fill="none" stroke="#8b3a3a" stroke-width=".05" stroke-dasharray=".25 .12" opacity=".75"/><circle cx="${a.x+1}" cy="${a.y+.5}" r="1.9" fill="none" stroke="#8b3a3a" stroke-width=".03" opacity=".6"/><path d="${tk}" stroke="#8b3a3a" stroke-width=".04" opacity=".7"/><circle cx="${a.x}" cy="${a.y+.5}" r="1.3" fill="url(#fire)" opacity=".55"/><circle cx="${a.x+2}" cy="${a.y+.5}" r="1.3" fill="url(#fire)" opacity=".55"/><rect x="${a.x+.05}" y="${a.y+.1}" width="1.9" height=".8" rx=".06" fill="#7a7686" stroke="#2c2a34" stroke-width=".06"/><rect x="${a.x+.3}" y="${a.y+.28}" width="1.4" height=".44" fill="#7a2a2a" opacity=".9"/><path d="M${a.x+.3} ${a.y+.4}h1.4M${a.x+.3} ${a.y+.6}h1.4" stroke="#d6a93a" stroke-width=".02"/><circle cx="${a.x+1}" cy="${a.y+.5}" r=".16" fill="#3a3640" stroke="#c9c6d4" stroke-width=".03"/><circle cx="${a.x+.2}" cy="${a.y+.2}" r=".07" fill="#ffd27a"/><circle cx="${a.x+1.8}" cy="${a.y+.2}" r=".07" fill="#ffd27a"/>`;
 for(let i=0;i<6;i++){const p=free();if(!p)break;const k=D.i(0,2),x=p[0]+.5,y=p[1]+.5,r=D.i(0,179);if(k===0)o+=`<g transform="rotate(${r} ${x} ${y})"><rect x="${x-.4}" y="${y-.07}" width=".8" height=".14" fill="#6b4423" stroke="#2c1a0c" stroke-width=".03"/><rect x="${x-.1}" y="${y-.3}" width=".5" height=".12" fill="#7a5028" stroke="#2c1a0c" stroke-width=".03" transform="rotate(25 ${x} ${y})"/></g>`;else if(k===1)o+=`<g transform="rotate(${r} ${x} ${y})"><path d="M${x-.3} ${y}l.25-.12l.3.1l.18.2l-.22.1l-.3-.05Z" fill="#6b4423" stroke="#2c1a0c" stroke-width=".03"/><path d="M${x+.05} ${y+.2}l.3.1" stroke="#8a5a2c" stroke-width=".06"/></g>`;else for(let j=0;j<4;j++)o+=rock(D,x+D.r(-.3,.3),y+D.r(-.3,.3),D.r(.1,.2),PAL.dun)}
 for(let i=0;i<14&&wc.length;i++){const e=D.p(wc);if(e[3]===1||D()<.4)continue;const bx=e[0]+.5+e[2]*.46,by=e[1]+.5+e[3]*.46;o+=lp(e[0]+.5,e[1]+.5,2.6,'fire',.5)+`<rect x="${bx-.07}" y="${by-.07}" width=".14" height=".14" fill="#2a2a32"/><path d="M${bx} ${by-.04}q-.11-.14 0-.3q.12.14 0 .3Z" fill="#ff8a2a"/><path d="M${bx} ${by-.04}q-.05-.08 0-.16q.05.08 0 .16Z" fill="#ffe27a"/>`}
 return o}
/* ---------- HAN ---------- */
function rInn(s){const g=s.geometry,W=s.width,H=s.height,b=g.building,D=sub(s,'h'),R=(r,f)=>`<rect x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}" fill="${f}"/>`,hall=g.hall,sto=g.store,kit=g.kitchen,door0=g.doors[0];
 let o=`<rect width="${W}" height="${H}" fill="#243a1e"/><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".5"/>`;
 const dx=door0.x+1;o+=`<path d="M${dx} ${b.y+b.h}Q${dx+D.r(-2,2).toFixed(2)} ${(b.y+b.h+H)/2} ${(dx+D.r(-3,3)).toFixed(2)} ${H+1}" fill="none" stroke="#6e5c3a" stroke-width="2.3" filter="url(#rough)"/><path d="M${dx} ${b.y+b.h}Q${dx} ${(b.y+b.h+H)/2} ${dx+1} ${H+1}" fill="none" stroke="#8d7a50" stroke-width="1.1" opacity=".6" filter="url(#rough)"/>`;
 let tf='',sh='';for(let i=0;i<60;i++){const x=D.r(.5,W-.5),y=D.r(.5,H-.5);if(x>b.x-.8&&x<b.x+b.w+.8&&y>b.y-.8&&y<b.y+b.h+.8)continue;tf+=`<use href="#tf" x="${x.toFixed(2)}" y="${y.toFixed(2)}" stroke="${D.p(['#4d7a38','#5f8f42','#3b6030'])}"/>`}
 for(let i=0;i<30;i++){const x=D.r(.8,W-.8),y=D.r(.8,H-.8);if(x>b.x-1.4&&x<b.x+b.w+1.4&&y>b.y-1.4&&y<b.y+b.h+1.4)continue;const r=D.r(.3,.65);sh+=`<path d="${cir(x,y,r)}${cir(x-r*.7,y+r*.2,r*.7)}${cir(x+r*.7,y+r*.15,r*.7)}" fill="#27522a"/><path d="${cir(x-r*.15,y-r*.15,r*.6)}" fill="#3d7a38"/>`;if(D()<.4)sh+=`<path class="fine" d="${cir(x+r*.3,y,.05)}${cir(x-r*.2,y+r*.2,.05)}" fill="${D.p(['#e58fb2','#e8d36a','#fff'])}"/>`}
 o+=`<g opacity=".9">${tf}</g>${sh}<rect x="${b.x+.5}" y="${b.y+.6}" width="${b.w}" height="${b.h}" fill="#000" opacity=".35"/>`;
 o+=R(hall,'url(#plank)')+R(kit,'url(#tile)')+R(sto,'url(#plank)');
  if(b.porch){const p=b.porch;o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#785331" stroke="#2d1b10" stroke-width=".1"/>';for(let q=p.x+.2;q<p.x+p.w;q+=.6)o+='<path d="M'+q+' '+p.y+'v'+p.h+'" stroke="#3c2818" stroke-width=".055"/>';o+='<path d="M'+p.x+' '+(p.y+.18)+'h'+p.w+'" stroke="#b48b56" stroke-width=".08"/>';}
  if(b.sign){const sign=b.sign;o+='<path d="M'+sign.x+' '+(sign.y-.25)+'v-.9" stroke="#3b2417" stroke-width=".13"/><path d="M'+(sign.x-.8)+' '+(sign.y-1.15)+'h1.6v.68h-1.6Z" fill="#8c542e" stroke="#2b1a10" stroke-width=".08"/><text x="'+sign.x+'" y="'+(sign.y-.68)+'" text-anchor="middle" font-size=".32" font-family="serif" fill="#f0d18a">HAN</text>';}
 const PL=[[],[],[],[],[],[]],PC=['#a06f40','#8a5c32','#74502e','#b17c48','#684729','#94653a'];const plank=(z,dark)=>{for(let y=z.y;y<z.y+z.h-.01;y+=.5){let x=z.x+D.r(-1.2,0);while(x<z.x+z.w){const l=D.r(2.2,5.6),x0=Math.max(x,z.x),x1=Math.min(x+l,z.x+z.w);if(x1>x0)PL[D.i(0,5)].push(`M${x0.toFixed(2)} ${y.toFixed(2)}h${(x1-x0).toFixed(2)}v.46h${(x0-x1).toFixed(2)}z`);x+=l}}};plank(hall);plank(sto);
 PL.forEach((a,i)=>o+=`<path d="${a.join('')}" fill="${PC[i]}" opacity=".55"/>`);
 let kn='',nl='';for(let i=0;i<50;i++){const z=D()<.7?hall:sto;kn+=`<ellipse cx="${D.r(z.x+.5,z.x+z.w-.5).toFixed(2)}" cy="${D.r(z.y+.5,z.y+z.h-.5).toFixed(2)}" rx=".09" ry=".05" fill="#3a2412" opacity=".7"/>`}for(let i=0;i<120;i++){const z=D()<.75?hall:sto;nl+=cir(D.r(z.x+.4,z.x+z.w-.4),D.r(z.y+.4,z.y+z.h-.4),.025)}o+=`<g class="fine">${kn}<path d="${nl}" fill="#2a190a" opacity=".8"/></g>`;
 let kt=[[],[]];for(let y=kit.y;y<kit.y+kit.h;y++)for(let x=kit.x;x<kit.x+kit.w;x++)if(D()<.3)kt[D.i(0,1)].push(`M${x} ${y}h1v1h-1z`);o+=`<path d="${kt[0].join('')}" fill="#000" opacity=".12"/><path d="${kt[1].join('')}" fill="#fff" opacity=".07"/>`;
 let wr='';const wx=door0.x+1;for(let k=0;k<5;k++)wr+=`<ellipse cx="${(wx+(g.bar.x+g.bar.w/2-wx)*k/4+D.r(-.4,.4)).toFixed(2)}" cy="${(b.y+b.h-2.2-(b.h-5)*k/4+D.r(-.3,.3)).toFixed(2)}" rx="${D.r(1,1.8).toFixed(2)}" ry="${D.r(.8,1.4).toFixed(2)}"/>`;let stn='';for(let i=0;i<7;i++)stn+=`<ellipse cx="${D.r(hall.x+1,hall.x+hall.w-1).toFixed(2)}" cy="${D.r(hall.y+1,hall.y+hall.h-1).toFixed(2)}" rx="${D.r(.2,.5).toFixed(2)}" ry="${D.r(.15,.35).toFixed(2)}"/>`;
 o+=`<g fill="#d8b070" opacity=".12" filter="url(#blur)">${wr}</g><g fill="#1c0e05" opacity=".16" filter="url(#blur)">${stn}</g>`;
 let bm='';for(let x=hall.x+3;x<hall.x+hall.w-1;x+=4.5)bm+=`<rect x="${x.toFixed(2)}" y="${hall.y}" width=".34" height="${hall.h}" fill="#1d1008" opacity=".22"/><rect x="${(x+.03).toFixed(2)}" y="${hall.y}" width=".05" height="${hall.h}" fill="#e0b070" opacity=".12"/>`;o+=bm;
 g.rugs.forEach(u=>{const c=['#7a2a2a','#2a4a7a','#5a6a2a'][u.c%3];let fr='';for(let k=0;k<14;k++){const t=k*Math.PI/7;fr+=`M${(u.x+Math.cos(t)*u.rx).toFixed(2)} ${(u.y+Math.sin(t)*u.ry).toFixed(2)}l${(Math.cos(t)*.18).toFixed(2)} ${(Math.sin(t)*.18).toFixed(2)}M${(u.x-Math.cos(t)*u.rx).toFixed(2)} ${(u.y-Math.sin(t)*u.ry).toFixed(2)}l${(-Math.cos(t)*.18).toFixed(2)} ${(-Math.sin(t)*.18).toFixed(2)}`}
  o+=`<path d="${fr}" stroke="#e6c46a" stroke-width=".04"/><ellipse cx="${u.x}" cy="${u.y}" rx="${u.rx}" ry="${u.ry}" fill="${c}" opacity=".88"/><ellipse cx="${u.x}" cy="${u.y}" rx="${u.rx*.82}" ry="${u.ry*.8}" fill="none" stroke="#e6c46a" stroke-width=".07"/><path d="M${u.x-u.rx*.4} ${u.y}L${u.x} ${u.y-u.ry*.45}L${u.x+u.rx*.4} ${u.y}L${u.x} ${u.y+u.ry*.45}Z" fill="none" stroke="#e6c46a" stroke-width=".05" opacity=".8"/><circle cx="${u.x}" cy="${u.y}" r=".14" fill="#e6c46a" opacity=".8"/>`});
 const br=g.bar,N=g.barSide==='N';
  
 for(let i=0;i<Math.floor(br.w>br.h?br.w:br.h)*1.6;i++){const t=i/1.6+.3,x=N?br.x+t:b.x+hall.w-.45,y=N?b.y+.45:br.y+t;if(t>(N?br.w:br.h)-.2)break;o+=`<rect x="${(x-.06).toFixed(2)}" y="${(y-.12).toFixed(2)}" width=".12" height=".24" rx=".04" fill="${D.p(['#2e7d4a','#7a2a2a','#c9a14a','#2a4a7a','#6a3a7a'])}" stroke="#111" stroke-width=".02"/>`}
 o+=`<rect x="${br.x+.1}" y="${br.y+.12}" width="${br.w}" height="${br.h}" fill="#000" opacity=".3"/><rect x="${br.x}" y="${br.y}" width="${br.w}" height="${br.h}" rx=".1" fill="#5a3a1c" stroke="#2a190a" stroke-width=".06"/><rect x="${br.x+.08}" y="${br.y+.08}" width="${br.w-.16}" height="${br.h-.16}" fill="#7a5128"/>`;
 let bg='';for(let k=1;k<4;k++)bg+=N?`M${br.x+.2} ${br.y+.08+k*br.h/4}h${br.w-.4}`:`M${br.x+.08+k*br.w/4} ${br.y+.2}v${br.h-.4}`;o+=`<path d="${bg}" stroke="#5a3a1c" stroke-width=".02" opacity=".8"/>`;
 for(let i=0;i<5;i++){const t=D.r(.8,(N?br.w:br.h)-.8),x=N?br.x+t:br.x+.55,y=N?br.y+.55:br.y+t;o+=D()<.4?`<circle cx="${x.toFixed(2)}" cy="${y.toFixed(2)}" r=".1" fill="#8d6a2a" stroke="#2a190a" stroke-width=".02"/><path d="M${x.toFixed(2)} ${(y-.1).toFixed(2)}v-.18" stroke="#c9a14a" stroke-width=".06"/>`:`<circle cx="${x.toFixed(2)}" cy="${y.toFixed(2)}" r=".1" fill="#b8903a" stroke="#4a2f18" stroke-width=".02"/>`}
 g.stools.forEach(t=>o+=`<circle cx="${t.x+.05}" cy="${t.y+.06}" r=".34" fill="#000" opacity=".3"/><circle cx="${t.x}" cy="${t.y}" r=".34" fill="#6b4423" stroke="#2a190a" stroke-width=".05"/><circle cx="${t.x}" cy="${t.y}" r=".22" fill="#85582c"/><circle cx="${t.x-.07}" cy="${t.y-.07}" r=".07" fill="#b8884a" opacity=".6"/>`);
 g.tables.forEach(t=>{const ch=[];if(t.round)for(let i=0;i<5;i++){const a=i*1.2566+t.x;ch.push([t.x+Math.cos(a)*1.25,t.y+Math.sin(a)*1.25,a])}else for(let i=-1;i<=1;i+=2)for(let j=-1;j<=1;j+=2)ch.push(t.v?[t.x+i*.95,t.y+j*.6,i>0?0:Math.PI]:[t.x+j*.6,t.y+i*.95,i>0?Math.PI/2:-Math.PI/2]);
  ch.forEach(c=>o+=`<g transform="translate(${c[0].toFixed(2)} ${c[1].toFixed(2)}) rotate(${(c[2]*57.3-90).toFixed(0)})"><rect x="-.27" y="-.25" width=".54" height=".5" rx=".08" fill="#000" opacity=".3" transform="translate(.04 .05)"/><rect x="-.26" y="-.26" width=".52" height=".52" rx=".08" fill="#5d3a1b" stroke="#25150a" stroke-width=".05"/><rect x="-.2" y="-.2" width=".4" height=".4" rx=".06" fill="#7a4e26"/><rect x="-.28" y=".16" width=".56" height=".12" rx=".04" fill="#3d2511" stroke="#1d1008" stroke-width=".03"/></g>`);
  const hw=t.round?.85:t.v?.6:1.1,hh=t.round?.85:t.v?1.1:.6;
  o+=t.round?`<circle cx="${t.x+.1}" cy="${t.y+.12}" r=".85" fill="#000" opacity=".3"/><circle cx="${t.x}" cy="${t.y}" r=".85" fill="#8a5a2c" stroke="#3a2412" stroke-width=".06"/><circle cx="${t.x}" cy="${t.y}" r=".5" fill="none" stroke="#a9733a" stroke-width=".04"/><path d="M${t.x-.7} ${t.y-.2}Q${t.x} ${t.y-.35} ${t.x+.7} ${t.y-.2}M${t.x-.7} ${t.y+.25}Q${t.x} ${t.y+.1} ${t.x+.7} ${t.y+.25}" stroke="#6a4220" stroke-width=".025" fill="none"/>`:`<rect x="${t.x-hw+.1}" y="${t.y-hh+.12}" width="${hw*2}" height="${hh*2}" fill="#000" opacity=".3"/><rect x="${t.x-hw}" y="${t.y-hh}" width="${hw*2}" height="${hh*2}" rx=".08" fill="#8a5a2c" stroke="#3a2412" stroke-width=".06"/>${t.v?`<path d="M${t.x-.15} ${t.y-hh}v${hh*2}M${t.x+.2} ${t.y-hh}v${hh*2}" stroke="#6a4220" stroke-width=".025"/>`:`<path d="M${t.x-hw} ${t.y-.15}h${hw*2}M${t.x-hw} ${t.y+.2}h${hw*2}" stroke="#6a4220" stroke-width=".025"/>`}`;
  o+=`<circle cx="${t.x-.3}" cy="${t.y-.1}" r=".16" fill="#e8e4d8" stroke="#9a9588" stroke-width=".02"/><circle cx="${t.x+.3}" cy="${t.y+.15}" r=".16" fill="#e8e4d8" stroke="#9a9588" stroke-width=".02"/><circle cx="${t.x+.05}" cy="${t.y-.05}" r=".11" fill="#8a6a2a" stroke="#3a2a0a" stroke-width=".03"/><path d="M${t.x+.16} ${t.y-.05}q.1 0 .1.06" stroke="#3a2a0a" stroke-width=".03" fill="none"/><circle cx="${t.x+.05}" cy="${t.y+.3}" r=".06" fill="#ffe27a"/>${lp(t.x+.05,t.y+.3,.9,'fire',.28)}`});
 [[g.fireplace,3.3],[g.oven,2]].forEach(([f,rr],k)=>{const cx=f.x+f.w/2,cy=f.y+f.h/2;o+=lp(cx,cy,rr+(k?0:2.4),'fire',k?.55:.7)+`<rect x="${f.x-.12}" y="${f.y-.12}" width="${f.w+.24}" height="${f.h+.24}" fill="#4d4a52" stroke="#25232a" stroke-width=".07"/><path d="M${f.x-.12} ${f.y+.35}h${f.w+.24}M${f.x-.12} ${f.y+f.h-.35}h${f.w+.24}M${f.x+.5} ${f.y-.12}v${f.h+.24}" stroke="#2c2a30" stroke-width=".04"/><rect x="${f.x+.2}" y="${f.y+.2}" width="${f.w-.4}" height="${f.h-.4}" fill="#150b0b"/><rect x="${cx-.5}" y="${cy-.09}" width="1" height=".18" rx=".08" fill="#5a3418" transform="rotate(20 ${cx} ${cy})"/><rect x="${cx-.5}" y="${cy-.09}" width="1" height=".18" rx=".08" fill="#4a2a12" transform="rotate(-24 ${cx} ${cy})"/><path d="M${cx-.3} ${cy+.2}Q${cx-.4} ${cy-.3} ${cx-.1} ${cy-.5}Q${cx} ${cy-.1} ${cx+.15} ${cy-.4}Q${cx+.4} ${cy-.1} ${cx+.3} ${cy+.2}Z" fill="#ff7a1a"/><path d="M${cx-.18} ${cy+.2}Q${cx-.2} ${cy-.1} ${cx} ${cy-.3}Q${cx+.2} ${cy-.05} ${cx+.18} ${cy+.2}Z" fill="#ffc84a"/><path d="M${cx-.07} ${cy+.18}Q${cx-.05} ${cy} ${cx} ${cy-.1}Q${cx+.07} ${cy} ${cx+.07} ${cy+.18}Z" fill="#fff0a0"/>`;for(let i=0;i<6;i++)o+=`<circle cx="${(cx+D.r(-.5,.5)).toFixed(2)}" cy="${(cy+D.r(.1,.35)).toFixed(2)}" r=".03" fill="#ff9a3a"/>`});
 g.barrels.forEach(p=>{let st='';for(let k=0;k<8;k++){const t=k*Math.PI/8;st+=`M${(p.x+Math.cos(t)*.34).toFixed(2)} ${(p.y+Math.sin(t)*.34).toFixed(2)}L${(p.x-Math.cos(t)*.34).toFixed(2)} ${(p.y-Math.sin(t)*.34).toFixed(2)}`}o+=`<circle cx="${p.x+.05}" cy="${p.y+.06}" r=".4" fill="#000" opacity=".3"/><circle cx="${p.x}" cy="${p.y}" r=".4" fill="#7a4e26" stroke="#2f1d0e" stroke-width=".05"/><circle cx="${p.x}" cy="${p.y}" r=".33" fill="#8a5a2c"/><path d="${st}" stroke="#4a2c12" stroke-width=".025"/><circle cx="${p.x}" cy="${p.y}" r=".26" fill="none" stroke="#c9a14a" stroke-width=".04"/><circle cx="${p.x+.1}" cy="${p.y-.1}" r=".04" fill="#2a190a"/>`});
  (g.storageProps||[]).forEach(p=>{if(p.kind==="sack")o+=`<ellipse cx="${p.x}" cy="${p.y}" rx=".42" ry=".34" fill="#c9b27a" stroke="#6a5a30" stroke-width=".04"/><path d="M${p.x-.2} ${p.y}q.2-.15.4 0" stroke="#6a5a30" stroke-width=".03" fill="none"/>`;else o+=`<rect x="${p.x-.4}" y="${p.y-.4}" width=".8" height=".8" fill="#8a6a3a" stroke="#3a2412" stroke-width=".05"/><path d="M${p.x-.4} ${p.y-.4}l.8 .8M${p.x+.4} ${p.y-.4}l-.8 .8" stroke="#5a4020" stroke-width=".04"/>`});
 const kx=g.counter?g.counter.x:kit.x+kit.w/2-1.6,ky=g.counter?g.counter.y:kit.y+kit.h-2.8;o+=`<rect x="${kx+.1}" y="${ky+.12}" width="3.2" height="1.1" fill="#000" opacity=".3"/><rect x="${kx}" y="${ky}" width="3.2" height="1.1" rx=".06" fill="#8a6a3a" stroke="#3a2412" stroke-width=".06"/><circle cx="${kx+.8}" cy="${ky+.55}" r=".36" fill="#3a3d45" stroke="#15161a" stroke-width=".05"/><circle cx="${kx+.8}" cy="${ky+.55}" r=".26" fill="#6a4a2a"/><rect x="${kx+1.7}" y="${ky+.25}" width=".9" height=".6" fill="#c9b27a" stroke="#6a5a30" stroke-width=".03"/><path d="M${kx+1.8} ${ky+.4}h.7M${kx+1.8} ${ky+.55}h.7" stroke="#8a7a50" stroke-width=".02"/><circle cx="${kx+2.9}" cy="${ky+.5}" r=".12" fill="#c0392b"/>`;
 const st=g.stairs;o+=`<rect x="${st.x}" y="${st.y}" width="${st.w}" height="${st.h}" fill="#7a5a3a" stroke="#2a190a" stroke-width=".06"/>`;for(let i=1;i<8;i++)o+=`<path d="M${(st.x+i*st.w/8).toFixed(2)} ${st.y}v${st.h}" stroke="#3a2412" stroke-width=".06"/><path d="M${(st.x+i*st.w/8+.05).toFixed(2)} ${st.y}v${st.h}" stroke="#b88a5a" stroke-width=".02" opacity=".6"/>`;o+=`<rect x="${st.x}" y="${st.y-.1}" width="${st.w}" height=".16" fill="#4a2f18"/><rect x="${st.x}" y="${st.y+st.h-.06}" width="${st.w}" height=".16" fill="#4a2f18"/><path d="M${st.x+.2} ${st.y+st.h/2}h${st.w-.5}l-.3-.2m.3.2l-.3.2" stroke="#e8d9a8" stroke-width=".06" fill="none" opacity=".5"/>`;
 if(st.sleeping){const sl=st.sleeping;o+='<rect x="'+sl.x+'" y="'+sl.y+'" width="'+sl.w+'" height="'+sl.h+'" fill="#392d28" opacity=".22"/>';sl.beds.forEach(bed=>{o+='<rect x="'+bed.x+'" y="'+bed.y+'" width="'+bed.w+'" height="'+bed.h+'" rx=".12" fill="#5c4332" stroke="#241912" stroke-width=".08"/><rect x="'+(bed.x+.1)+'" y="'+(bed.y+.12)+'" width="'+Math.max(.35,bed.w-.2)+'" height=".42" rx=".06" fill="'+(bed.cover===0?'#a4a0a0':bed.cover===1?'#6d7890':'#8d5d57')+'"/><path d="M'+(bed.x+.15)+' '+(bed.y+.7)+'h'+(bed.w-.3)+'" stroke="#d2b68b" stroke-width=".05"/>'});o+='<rect x="'+(sl.x+.16)+'" y="'+(sl.y+.18)+'" width="'+Math.min(1.45,sl.w*.16)+'" height=".45" fill="#8a6a3a" stroke="#3a2412" stroke-width=".05"/>';}g.walls.forEach(w=>{const L=Math.hypot(w[2]-w[0],w[3]-w[1]);o+=`<path d="M${w[0]} ${w[1]}L${w[2]} ${w[3]}" stroke="#2e1d10" stroke-width=".6" stroke-linecap="square"/><path d="M${w[0]} ${w[1]}L${w[2]} ${w[3]}" stroke="#7c746a" stroke-width=".44" stroke-dasharray=".72 .08"/><path d="M${w[0]} ${w[1]}L${w[2]} ${w[3]}" stroke="#665e54" stroke-width=".18" stroke-dasharray=".36 .44" stroke-dashoffset=".3"/>`;for(let t=0;t<=L+.01;t+=Math.max(3.5,L/Math.round(L/4))){const x=w[0]+(w[2]-w[0])*(L?t/L:0),y=w[1]+(w[3]-w[1])*(L?t/L:0);o+=`<rect x="${(x-.3).toFixed(2)}" y="${(y-.3).toFixed(2)}" width=".6" height=".6" fill="#4a2f18" stroke="#1d1008" stroke-width=".04"/><path d="M${(x-.3).toFixed(2)} ${(y-.3).toFixed(2)}l.6 .6" stroke="#2a190a" stroke-width=".03"/>`}});
 g.windows.forEach(w=>{const hz=w.o==='h',vx=w.x===b.x?1:w.x===b.x+b.w?-1:0,vy=w.y===b.y?1:w.y===b.y+b.h?-1:0;if(hz&&w.y===b.y)o+=`<polygon points="${w.x},${w.y+.2} ${w.x+1.6},${w.y+.2} ${w.x+4.6},${w.y+4.4} ${w.x+3},${w.y+4.4}" fill="url(#shaft)" opacity=".5"/>`;else if(!hz&&w.x===b.x)o+=`<polygon points="${w.x+.2},${w.y} ${w.x+.2},${w.y+1.6} ${w.x+4.2},${w.y+3.6} ${w.x+4.2},${w.y+2}" fill="url(#shaft)" opacity=".45"/>`;
  o+=hz?`<rect x="${w.x}" y="${w.y-.24}" width="1.6" height=".48" fill="#a9d6ea" stroke="#2e1d10" stroke-width=".07"/><path d="M${w.x+.8} ${w.y-.24}v.48M${w.x} ${w.y}h1.6" stroke="#2e1d10" stroke-width=".04"/><path d="M${w.x+.1} ${w.y-.12}l.4 -.06" stroke="#fff" stroke-width=".04" opacity=".7"/>`:`<rect x="${w.x-.24}" y="${w.y}" width=".48" height="1.6" fill="#a9d6ea" stroke="#2e1d10" stroke-width=".07"/><path d="M${w.x-.24} ${w.y+.8}h.48M${w.x} ${w.y}v1.6" stroke="#2e1d10" stroke-width=".04"/><path d="M${w.x-.12} ${w.y+.1}l-.06 .4" stroke="#fff" stroke-width=".04" opacity=".7"/>`});
 g.doors.forEach((d,i)=>{const hz=d.o==='h';o+=hz?`<rect x="${d.x}" y="${d.y-.2}" width="2" height=".4" fill="#9a8f80" stroke="#3a352c" stroke-width=".04"/><path d="M${d.x} ${d.y}v-.95" stroke="#2a190a" stroke-width=".26" stroke-linecap="round"/><path d="M${d.x} ${d.y}v-.95" stroke="#6b4423" stroke-width=".18" stroke-linecap="round"/><path d="M${d.x} ${d.y-.9}A.9.9 0 0 1 ${d.x+.9} ${d.y}" fill="none" stroke="#fff" stroke-opacity=".25" stroke-width=".04" stroke-dasharray=".1 .1"/><circle cx="${d.x}" cy="${d.y-.3}" r=".05" fill="#c9a14a"/><circle cx="${d.x}" cy="${d.y-.7}" r=".05" fill="#c9a14a"/>`:`<path d="M${d.x} ${d.y}h.95" stroke="#2a190a" stroke-width=".26" stroke-linecap="round"/><path d="M${d.x} ${d.y}h.95" stroke="#6b4423" stroke-width=".18" stroke-linecap="round"/>`;if(i===0)o+=lp(d.x+1,d.y+1.1,2.4,'fire',.3)+`<path d="M${d.x+3.6} ${d.y+.5}v1.7" stroke="#3a2412" stroke-width=".14"/><path d="M${d.x+3.6} ${d.y+.7}h.9" stroke="#3a2412" stroke-width=".08"/><rect x="${d.x+4.1}" y="${d.y+.75}" width="1.5" height=".8" rx=".06" fill="#6a4220" stroke="#2a190a" stroke-width=".05"/><path d="M${d.x+4.5} ${d.y+1.1}h.7M${d.x+4.5} ${d.y+1.3}h.5" stroke="#e6c46a" stroke-width=".06"/><circle cx="${d.x+4.85}" cy="${d.y+1.0}" r=".1" fill="#c9a14a"/>`});
 return o+`<rect width="${W}" height="${H}" fill="#ff9a3a" opacity=".05"/>`}

/* ---------- KALE / HİSAR ÇİZİMİ ---------- */
function rFortress(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'fortress-render'),m=g.moat,w=g.wall,k=g.keep;
 let o='<rect width="'+W+'" height="'+H+'" fill="#4a5b37"/>';
 for(let i=0;i<170;i++){const x=D.r(0,W),y=D.r(0,H);o+='<ellipse cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" rx="'+D.r(.12,.42).toFixed(2)+'" ry="'+D.r(.08,.2).toFixed(2)+'" fill="'+D.p(['#71814b','#35482d','#8a8050'])+'" opacity=".38"/>';}
 o+='<rect x="'+m.x+'" y="'+m.y+'" width="'+m.w+'" height="'+m.h+'" fill="#244c5a" stroke="#142e39" stroke-width=".22"/>';
 for(let i=0;i<130;i++){const x=D.r(m.x,m.x+m.w),y=D.r(m.y,m.y+m.h);o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'q.35-.12 .7 0" stroke="'+D.p(['#6ea1a2','#497b87','#a2b8a2'])+'" stroke-width=".045" opacity=".42" fill="none"/>';}
 o+='<rect x="'+g.courtyard.x+'" y="'+g.courtyard.y+'" width="'+g.courtyard.w+'" height="'+g.courtyard.h+'" fill="#6a7350" stroke="#2e382b" stroke-width=".12"/>';
 o+='<path d="M'+g.bridge.x+' '+g.bridge.y+'h'+g.bridge.w+'v'+g.bridge.h+'h-'+g.bridge.w+'Z" fill="#87633d" stroke="#352719" stroke-width=".1"/>';
 for(let y=g.bridge.y+.15;y<g.bridge.y+g.bridge.h;y+=.36)o+='<path d="M'+g.bridge.x+' '+y.toFixed(2)+'h'+g.bridge.w+'" stroke="#49301d" stroke-width=".045"/>';
 g.walls.forEach(a=>{o+='<path d="M'+a[0]+' '+a[1]+'L'+a[2]+' '+a[3]+'" stroke="#292a31" stroke-width=".88" stroke-linecap="square"/><path d="M'+a[0]+' '+(a[1]-.12)+'L'+a[2]+' '+(a[3]-.12)+'" stroke="#a7a39a" stroke-width=".18"/>';});
 g.towers.forEach(t=>{o+='<circle cx="'+t.x+'" cy="'+t.y+'" r="'+(t.r+.22)+'" fill="#24252b" stroke="#151519" stroke-width=".12"/><circle cx="'+t.x+'" cy="'+t.y+'" r="'+t.r+'" fill="#8b8984" stroke="#39373a" stroke-width=".1"/><circle cx="'+t.x+'" cy="'+t.y+'" r="'+(t.r*.66)+'" fill="#b6b0a1"/>';for(let a=0;a<8;a++){const q=a*Math.PI/4;o+='<rect x="'+(t.x+Math.cos(q)*(t.r+.04)-.16)+'" y="'+(t.y+Math.sin(q)*(t.r+.04)-.16)+'" width=".32" height=".32" fill="#99968e" stroke="#464449" stroke-width=".035"/>'; }});
 o+='<rect x="'+(g.gatehouse.x+.16)+'" y="'+(g.gatehouse.y+.18)+'" width="'+g.gatehouse.w+'" height="'+g.gatehouse.h+'" fill="#000" opacity=".25"/><rect x="'+g.gatehouse.x+'" y="'+g.gatehouse.y+'" width="'+g.gatehouse.w+'" height="'+g.gatehouse.h+'" fill="#77756f" stroke="#29282b" stroke-width=".14"/><path d="M'+(g.gatehouse.x+g.gatehouse.w*.33)+' '+(g.gatehouse.y+g.gatehouse.h)+'v-2.6q0-1.1 1.1-1.1h1.2q1.1 0 1.1 1.1v2.6Z" fill="#29252a" stroke="#c3ae8c" stroke-width=".08"/>';
 o+='<rect x="'+(k.x+.2)+'" y="'+(k.y+.35)+'" width="'+k.w+'" height="'+k.h+'" fill="#000" opacity=".3"/><rect x="'+k.x+'" y="'+k.y+'" width="'+k.w+'" height="'+k.h+'" fill="#77726b" stroke="#302d30" stroke-width=".16"/><rect x="'+(k.x+.55)+'" y="'+(k.y+.55)+'" width="'+(k.w-1.1)+'" height="'+(k.h-1.1)+'" fill="#999185" stroke="#d1c1a4" stroke-width=".08"/><path d="M'+(k.x-.35)+' '+(k.y+.35)+'L'+(k.x+k.w*.5)+' '+(k.y-1.25)+'L'+(k.x+k.w+.35)+' '+(k.y+.35)+'Z" fill="#454652" stroke="#24232a" stroke-width=".12"/>';
 for(let x=k.x+1.1;x<k.x+k.w-0.5;x+=1.6)o+='<rect x="'+x+'" y="'+(k.y+1.3)+'" width=".42" height=".75" fill="#293744" stroke="#d0bd9e" stroke-width=".06"/>';
 const structures=[g.barracks,g.stables];structures.forEach((b,i)=>{o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="'+(i?'#77674f':'#706b60')+'" stroke="#2c2926" stroke-width=".1"/><path d="M'+(b.x-.15)+' '+(b.y+.15)+'L'+(b.x+b.w*.5)+' '+(b.y-1)+'L'+(b.x+b.w+.15)+' '+(b.y+.15)+'Z" fill="'+(i?'#54483a':'#514b47')+'" stroke="#272321" stroke-width=".08"/><rect x="'+(b.x+b.w*.43)+'" y="'+(b.y+b.h-.9)+'" width="'+(b.w*.16)+'" height=".9" fill="#2c2520"/>';});
 o+='<circle cx="'+g.well.x+'" cy="'+g.well.y+'" r="'+g.well.r+'" fill="#3d5053" stroke="#c0b69c" stroke-width=".15"/><circle cx="'+g.well.x+'" cy="'+g.well.y+'" r="'+(g.well.r*.56)+'" fill="#203c48"/>';
 g.flags.forEach(f=>{o+='<path d="M'+f.x+' '+(f.y+1.8)+'v-2.8" stroke="#382b20" stroke-width=".1"/><path d="M'+f.x+' '+(f.y-1)+'l1.4 .4l-1.4 .65Z" fill="'+['#a63d39','#415d83','#a58a3b','#506c4b'][f.color]+'" stroke="#29241e" stroke-width=".035"/>';});
 g.siegeEngines.forEach(v=>{o+='<rect x="'+(v.x-.65)+'" y="'+(v.y-.36)+'" width="1.3" height=".72" rx=".12" fill="#694626" stroke="#2e1d10" stroke-width=".07"/><circle cx="'+(v.x-.42)+'" cy="'+(v.y+.35)+'" r=".18" fill="#30251d"/><circle cx="'+(v.x+.42)+'" cy="'+(v.y+.35)+'" r=".18" fill="#30251d"/>';});
 o+='<g class="fine">';for(let i=0;i<90;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.025,.075).toFixed(3)+'" fill="'+D.p(['#c1b48f','#34442e','#9c947e'])+'" opacity=".45"/>';}o+='</g>';return o;
}

/* ---------- MADEN / OCAK ÇİZİMİ ---------- */
function rMine(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'mine-render');
 const line=pts=>'M'+pts.map(p=>p.x.toFixed(2)+' '+p.y.toFixed(2)).join('L');
 let o='<rect width="'+W+'" height="'+H+'" fill="#282522"/>';
 for(let i=0;i<210;i++){const x=D.r(0,W),y=D.r(0,H),q=D.r(.08,.36);o+='<path d="M'+(x-q).toFixed(2)+' '+y.toFixed(2)+'l'+(q*1.6).toFixed(2)+' '+D.r(-.12,.12).toFixed(2)+'" stroke="'+D.p(['#665e54','#3d3935','#8c8170','#171615'])+'" stroke-width=".06" opacity=".55"/>';}
 g.tunnels.forEach((p,i)=>{o+='<path d="'+line(p)+'" fill="none" stroke="#100f0e" stroke-width="'+(i===0?4.1:3.35)+'" stroke-linecap="round" stroke-linejoin="round"/><path d="'+line(p)+'" fill="none" stroke="'+(i===3?'#5e594e':'#6c665b')+'" stroke-width="'+(i===0?3.25:2.65)+'" stroke-linecap="round" stroke-linejoin="round"/>';});
 g.chambers.forEach((c,i)=>{o+='<ellipse cx="'+c.x+'" cy="'+c.y+'" rx="'+c.rx+'" ry="'+c.ry+'" fill="'+(c.kind==='underground-lake'?'#454a45':'#625c52')+'" stroke="#171615" stroke-width=".2"/><ellipse cx="'+(c.x-.2)+'" cy="'+(c.y-.12)+'" rx="'+(c.rx*.78)+'" ry="'+(c.ry*.75)+'" fill="'+(c.kind==='underground-lake'?'#254c58':'#82796a')+'" opacity=".38"/>';});
 g.pools.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#214c5a" stroke="#8c9b90" stroke-width=".08"/>');
 g.supportFrames.forEach(f=>{o+='<g transform="translate('+f.x+' '+f.y+') rotate('+f.angle+')"><path d="M-.75 .7V-.72H.75V.7M-.75-.35H.75" fill="none" stroke="#8a6339" stroke-width=".16"/><path d="M-.86 .72h1.72" stroke="#3e2c1c" stroke-width=".12"/></g>';});
 g.tracks.forEach(p=>{o+='<path d="'+line(p)+'" stroke="#2b2927" stroke-width=".42" fill="none"/><path d="'+line(p)+'" stroke="#b0a18a" stroke-width=".095" fill="none"/>';for(let i=0;i<Math.floor(p.length*4);i++){const a=p[Math.min(p.length-1,Math.floor(i/4))],b=p[Math.min(p.length-1,Math.floor(i/4)+1)],t=(i%4)/4,x=a.x+(b.x-a.x)*t,y=a.y+(b.y-a.y)*t;o+='<path d="M'+(x-.25)+' '+(y-.17)+'l.5 .34" stroke="#7b6550" stroke-width=".07"/>'; }});
 g.oreVeins.forEach(v=>{o+='<path d="M'+(v.x-v.r)+' '+(v.y+v.r*.5)+'l'+(v.r*.8)+' '+(-v.r*1.2)+'l'+(v.r*.8)+' .2l'+(-v.r*.2)+' '+(v.r)+'Z" fill="'+['#a7773d','#5d9a9c','#8767a8'][v.kind]+'" stroke="#181615" stroke-width=".04"/>';});
 g.crystals.forEach(c=>{o+='<path d="M'+c.x+' '+(c.y-c.h)+'L'+(c.x+.22)+' '+c.y+'L'+c.x+' '+(c.y+c.h*.5)+'L'+(c.x-.22)+' '+c.y+'Z" fill="'+['#72d4d7','#a78ce0','#8fba8c'][c.c]+'" stroke="#1a2122" stroke-width=".045"/>';});
 g.carts.forEach(c=>{o+='<g transform="translate('+c.x+' '+c.y+') rotate('+c.rotation+')"><rect x="-.58" y="-.34" width="1.16" height=".68" fill="#754b28" stroke="#1b1712" stroke-width=".08"/><path d="M-.5-.18h1M-.5 .02h1" stroke="#d0a166" stroke-width=".06"/><circle cx="-.38" cy=".4" r=".18" fill="#292522"/><circle cx=".38" cy=".4" r=".18" fill="#292522"/></g>';});
 g.shafts.forEach(v=>{o+='<circle cx="'+v.x+'" cy="'+v.y+'" r="'+v.r+'" fill="#171719" stroke="#a08a66" stroke-width=".15"/><circle cx="'+v.x+'" cy="'+v.y+'" r="'+(v.r*.58)+'" fill="#35322e" stroke="#6c5d4b" stroke-width=".08"/>';});
 o+='<g class="fine">';for(let i=0;i<85;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r=".035" fill="#c7b89b" opacity=".48"/>';}return o+'</g>';
}

/* ---------- KANALİZASYON ÇİZİMİ ---------- */
function rSewer(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'sewer-render'),line=pts=>'M'+pts.map(p=>p.x.toFixed(2)+' '+p.y.toFixed(2)).join('L');
 let o='<rect width="'+W+'" height="'+H+'" fill="#56554d"/>';
 for(let y=0;y<H;y+=.72)for(let x=0;x<W;x+=1.05)o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h.92v.6h-.92Z" fill="'+(Math.floor(x+y)%3?'#77766b':'#41423e')+'" stroke="#302f2b" stroke-width=".025" opacity=".55"/>';
 g.walkways.forEach(w=>{o+='<rect x="'+w.x+'" y="'+w.y+'" width="'+w.w+'" height="'+w.h+'" fill="#77776d" stroke="#343531" stroke-width=".13"/>';for(let y=w.y+.22;y<w.y+w.h;y+=.56)o+='<path d="M'+w.x+' '+y.toFixed(2)+'h'+w.w+'" stroke="#484943" stroke-width=".035"/>';});
 g.channels.forEach(c=>{o+='<path d="'+line(c.points)+'" fill="none" stroke="#292f31" stroke-width="'+(c.w+.6)+'" stroke-linecap="round"/><path d="'+line(c.points)+'" fill="none" stroke="#244e59" stroke-width="'+c.w+'" stroke-linecap="round"/><path d="'+line(c.points)+'" fill="none" stroke="#72969a" stroke-width=".1" stroke-dasharray=".35 .6" opacity=".65"/>';});
 g.chambers.forEach(c=>{o+='<circle cx="'+c.x+'" cy="'+c.y+'" r="'+c.r+'" fill="#294d57" stroke="#252b2c" stroke-width=".4"/><circle cx="'+c.x+'" cy="'+c.y+'" r="'+(c.r*.76)+'" fill="#547d7d" opacity=".25"/>';});
 g.bridges.forEach(b=>{o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="#795638" stroke="#261c13" stroke-width=".1"/>';for(let x=b.x+.2;x<b.x+b.w;x+=.4)o+='<path d="M'+x.toFixed(2)+' '+b.y+'v'+b.h+'" stroke="#3e2b1d" stroke-width=".045"/>';});
 g.grates.forEach(a=>{o+='<rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height=".45" fill="#292e30" stroke="#a09b8c" stroke-width=".05"/>';for(let x=a.x+.12;x<a.x+a.w;x+=.18)o+='<path d="M'+x.toFixed(2)+' '+a.y+'v.45" stroke="#acaa9e" stroke-width=".045"/>';});
 g.pipes.forEach(p=>{o+='<path d="M'+p.x+' '+p.y+'h'+p.len+'" stroke="#252a2b" stroke-width=".38"/><path d="M'+p.x+' '+(p.y-.08)+'h'+p.len+'" stroke="#aa9879" stroke-width=".08"/>';});
 g.gates.forEach(v=>{o+='<rect x="'+v.x+'" y="'+v.y+'" width="'+v.w+'" height="'+v.h+'" fill="#3a3530" stroke="#b3a58c" stroke-width=".08"/>';if(!v.open)for(let x=v.x+.12;x<v.x+v.w;x+=.22)o+='<path d="M'+x.toFixed(2)+' '+v.y+'v'+v.h+'" stroke="#aaa08b" stroke-width=".07"/>';});
 g.ladders.forEach(l=>{o+='<path d="M'+(l.x-.18)+' '+(l.y)+'v'+l.h+'M'+(l.x+.18)+' '+l.y+'v'+l.h+'" stroke="#c5a779" stroke-width=".09"/>';for(let y=l.y+.25;y<l.y+l.h;y+=.4)o+='<path d="M'+(l.x-.18)+' '+y.toFixed(2)+'h.36" stroke="#c5a779" stroke-width=".07"/>';});
 g.vents.forEach(v=>o+='<circle cx="'+v.x+'" cy="'+v.y+'" r="'+v.r+'" fill="#393b38" stroke="#aaa18c" stroke-width=".08"/><path d="'+cir(v.x,v.y,v.r*.5)+'" fill="none" stroke="#aaa18c" stroke-width=".05"/>');
 g.debris.forEach(v=>{const size=.18+v.kind*.06;o+='<path d="M'+(v.x-size)+' '+v.y+'l'+size+' '+(-size)+'l'+size+' '+size+'l'+(-size)+' '+size+'Z" fill="'+D.p(['#3a342d','#82755f','#4b5551','#9a8060'])+'" opacity=".8"/>';});
 o+='<g class="fine">';for(let i=0;i<75;i++){const x=D.r(0,W),y=D.r(0,H);o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h'+D.r(.04,.18).toFixed(2)+'" stroke="'+D.p(['#a2a08e','#91a4a0','#31312d'])+'" stroke-width=".04" opacity=".55"/>';}o+='</g>';return o;
}

/* ---------- BÜYÜCÜ KULESİ ÇİZİMİ ---------- */
function rWizardTower(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'wizard-tower-render'),c=g.portal;
 let o='<rect width="'+W+'" height="'+H+'" fill="#34303e"/><circle cx="'+g.cx+'" cy="'+g.cy+'" r="'+g.outerR+'" fill="#24212d" stroke="#111019" stroke-width=".42"/><circle cx="'+g.cx+'" cy="'+g.cy+'" r="'+(g.outerR-.3)+'" fill="#777283" stroke="#d0c3a6" stroke-width=".12"/><circle cx="'+g.cx+'" cy="'+g.cy+'" r="'+g.innerR+'" fill="#8e8794" stroke="#393342" stroke-width=".18"/>';
 for(let a=0;a<g.windows.length;a++){const w=g.windows[a],x=g.cx+Math.cos(w.a)*w.r,y=g.cy+Math.sin(w.a)*w.r;o+='<path d="'+cir(x,y,.42)+'" fill="#6d9ab0" stroke="#30283c" stroke-width=".12"/><path d="M'+(x-.32)+' '+y+'h.64M'+x+' '+(y-.32)+'v.64" stroke="#e3d2b2" stroke-width=".055"/>';}
 g.rooms.forEach((q,i)=>{o+='<rect x="'+q.x+'" y="'+q.y+'" width="'+q.w+'" height="'+q.h+'" rx=".18" fill="'+(i===1?'#6c514d':'#645c70')+'" stroke="#2d2737" stroke-width=".12"/><path d="M'+(q.x+.18)+' '+(q.y+.3)+'h'+(q.w-.36)+'M'+(q.x+.18)+' '+(q.y+q.h-.3)+'h'+(q.w-.36)+'" stroke="#c1ae92" stroke-width=".05" opacity=".5"/>';});
 g.walls.forEach(a=>o+='<path d="M'+a[0]+' '+a[1]+'L'+a[2]+' '+a[3]+'" stroke="#332c3d" stroke-width=".34"/><path d="M'+a[0]+' '+(a[1]-.08)+'L'+a[2]+' '+(a[3]-.08)+'" stroke="#d0c5ad" stroke-width=".07"/>');
 g.shelves.forEach(b=>{o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="#432d28" stroke="#211817" stroke-width=".07"/>';for(let x=b.x+.1;x<b.x+b.w-.1;x+=.24)o+='<path d="M'+x.toFixed(2)+' '+(b.y+.07)+'v'+(b.h-.14)+'" stroke="'+D.p(['#bd8650','#8e9baf','#9b6b7d','#c3b16e'])+'" stroke-width=".11"/>';});
 g.desks.forEach(b=>{o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" rx=".08" fill="#754c37" stroke="#281a16" stroke-width=".08"/><path d="M'+(b.x+.2)+' '+(b.y+.25)+'h'+(b.w-.4)+'M'+(b.x+.2)+' '+(b.y+.5)+'h'+(b.w-.4)+'" stroke="#d8bd8f" stroke-width=".045"/>';});
 g.crystals.forEach(v=>{o+='<path d="M'+v.x+' '+(v.y-v.r)+'L'+(v.x+v.r*.65)+' '+v.y+'L'+v.x+' '+(v.y+v.r)+'L'+(v.x-v.r*.65)+' '+v.y+'Z" fill="'+['#7bd5e2','#b69be8','#d69ac9','#99d6ac'][v.c]+'" stroke="#372945" stroke-width=".06"/>';});
 g.runes.forEach(v=>{const x=g.cx+Math.cos(v.a)*v.r,y=g.cy+Math.sin(v.a)*v.r;o+='<circle cx="'+x+'" cy="'+y+'" r=".2" fill="none" stroke="'+['#88cce2','#b89de7','#e0ba7c'][v.glow]+'" stroke-width=".07"/><path d="M'+x+' '+(y-.12)+'v.24M'+(x-.1)+' '+y+'h.2" stroke="#d8c4ef" stroke-width=".04"/>';});
 o+='<circle cx="'+c.x+'" cy="'+c.y+'" r="'+(c.r+0.35)+'" fill="none" stroke="#332143" stroke-width=".35"/><circle cx="'+c.x+'" cy="'+c.y+'" r="'+c.r+'" fill="#29233e" stroke="#b99adf" stroke-width=".14"/><circle cx="'+c.x+'" cy="'+c.y+'" r="'+(c.r*.58)+'" fill="#5d82a0" opacity=".68"/><path d="M'+(c.x-c.r*.48)+' '+c.y+'Q'+c.x+' '+(c.y-c.r*.9)+' '+(c.x+c.r*.48)+' '+c.y+'Q'+c.x+' '+(c.y+c.r*.9)+' '+(c.x-c.r*.48)+' '+c.y+'Z" fill="none" stroke="#e5c9ff" stroke-width=".09"/>';
 const st=g.stairs;o+='<circle cx="'+st.x+'" cy="'+st.y+'" r="'+st.r+'" fill="#4d485b" stroke="#c8b59b" stroke-width=".12"/>';for(let i=0;i<st.turns*8;i++){const a=i*Math.PI/4;o+='<path d="M'+(st.x+Math.cos(a)*.35)+' '+(st.y+Math.sin(a)*.35)+'L'+(st.x+Math.cos(a)*st.r)+' '+(st.y+Math.sin(a)*st.r)+'" stroke="#b0a28e" stroke-width=".07"/>';}
 o+='<g class="fine">';for(let i=0;i<85;i++){const a=D.r(0,6.283),rr=D.r(g.innerR*.1,g.outerR*.78),x=g.cx+Math.cos(a)*rr,y=g.cy+Math.sin(a)*rr;o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r=".035" fill="'+D.p(['#d9c8f0','#a7d9e4','#d4ba8a'])+'" opacity=".6"/>';}o+='</g>';return o;
}

/* ---------- SAHNE 1.5.0: SEKİZ YENİ SVG ÇİZİCİ ---------- */
function rSwamp(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'swamp');let o='<rect width="'+W+'" height="'+H+'" fill="#283b2d"/>';g.channels.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#17333a" stroke-width="3" fill="none"/><path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#477176" stroke-width="2" fill="none"/>');g.pools.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#203c45" stroke="#101f25" stroke-width=".18"/>');g.islands.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#626b43" stroke="#26372a" stroke-width=".16"/>');g.boardwalks.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#392a1d" stroke-width="1.2" fill="none"/><path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#ae8050" stroke-width=".8" fill="none"/>');g.logs.forEach(p=>o+='<g transform="translate('+p.x+' '+p.y+') rotate('+(p.a*57.3)+')"><rect width="'+p.len+'" y="-.2" height=".4" rx=".16" fill="#694a2d"/></g>');g.deadTrees.forEach(p=>o+='<path d="M'+p.x+' '+p.y+'l'+p.lean+' '+(-p.h)+'m-.3 '+(p.h*.45)+'l-.8 -.55m1.1 -.65l.8 -.7" stroke="#392e25" stroke-width=".22" fill="none"/>');g.reeds.forEach(p=>{for(let i=0;i<p.n;i++)o+='<path d="M'+p.x+' '+p.y+'q.2 -.4 .5 -.8" stroke="'+(i%2?'#8c9254':'#647744')+'" stroke-width=".07" fill="none"/>';});o+='<g class="fine">';for(let i=0;i<40;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".03" fill="#a7a06a"/>';return o+'</g>';}
function rDesert(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'desert');let o='<rect width="'+W+'" height="'+H+'" fill="#b98b54"/>';g.dunes.forEach(p=>o+='<path d="M'+(p.x-p.w)+' '+p.y+'q'+(p.w*.5)+' '+(-p.h)+' '+p.w+' 0q'+(-p.w*.5)+' '+(p.h*.6)+' '+(-p.w)+' 0Z" fill="'+D.p(['#d6ae70','#c79a5b','#e2c38b'])+'"/>');const c=g.canyon;o+='<path d="M'+c.x+' '+c.y+'h'+c.w+'v'+c.h+'h-'+c.w+'Z" fill="#8d6444" opacity=".55"/><path d="M'+c.x+' '+c.y+'l'+(c.w*.16)+' '+(c.h*.16)+'l'+(c.w*.04)+' '+(c.h*.68)+'l-'+(c.w*.2)+' '+(c.h*.16)+'ZM'+(c.x+c.w)+' '+c.y+'l-'+(c.w*.16)+' '+(c.h*.16)+'l-'+(c.w*.04)+' '+(c.h*.68)+'l'+(c.w*.2)+' '+(c.h*.16)+'Z" fill="#684832"/><path d="M'+g.trail.map(p=>p.x+' '+p.y).join('L')+'" stroke="#8f6943" stroke-width=".42" stroke-dasharray=".3 .22" fill="none"/>';g.pools.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#32717a" stroke="#d9c18d" stroke-width=".12"/>');g.palms.forEach(p=>{o+='<path d="M'+p.x+' '+p.y+'q.15 '+(-p.h*.6)+' -.1 '+(-p.h)+'" stroke="#654323" stroke-width=".2" fill="none"/>';for(let i=0;i<6;i++){const a=i*6.283/6;o+='<path d="M'+p.x+' '+(p.y-p.h)+'q'+(Math.cos(a)*.45)+' '+(Math.sin(a)*.2)+' '+(Math.cos(a)*.85)+' '+(Math.sin(a)*.52)+'" stroke="#55713c" stroke-width=".13" fill="none"/>';}});g.rocks.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#8b7254" stroke="#584632" stroke-width=".08"/>');g.tents.forEach(p=>o+='<path d="M'+p.x+' '+(p.y+p.h*.5)+'l'+(p.w*.5)+' '+(-p.h)+'l'+(p.w*.5)+' '+p.h+'Z" fill="#a94f36" stroke="#533a2c" stroke-width=".1"/>');o+='<circle cx="'+g.well.x+'" cy="'+g.well.y+'" r="'+g.well.r+'" fill="#51432f" stroke="#d0b17b" stroke-width=".12"/><g class="fine">';for(let i=0;i<40;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".025" fill="#f2d6a2"/>';return o+'</g>';}
function rTundra(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'tundra');let o='<rect width="'+W+'" height="'+H+'" fill="#aebfca"/>';g.snowDrifts.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#dbe7ea" opacity=".65"/>');g.iceFields.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="#91bac6" stroke="#e5f4f7" stroke-width=".2"/>');o+='<ellipse cx="'+g.frozenLake.x+'" cy="'+g.frozenLake.y+'" rx="'+g.frozenLake.rx+'" ry="'+g.frozenLake.ry+'" fill="#5c9eaf" stroke="#d9f0f2" stroke-width=".18"/>';g.crevasses.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#385c72" stroke-width=".22" fill="none"/>');g.caveMouths.forEach(p=>o+='<ellipse cx="'+(p.x+p.w/2)+'" cy="'+(p.y+p.h/2)+'" rx="'+(p.w/2)+'" ry="'+(p.h/2)+'" fill="#273743" stroke="#6f8793" stroke-width=".18"/>');g.pines.forEach(p=>o+='<path d="M'+p.x+' '+(p.y-p.r)+'l'+(-p.r*.75)+' '+(p.r*1.5)+'h'+(p.r*1.5)+'Z" fill="#395d63" stroke="#203b41" stroke-width=".06"/>');g.rocks.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#768b96"/>');g.camp.tents.forEach(p=>o+='<path d="M'+p.x+' '+(p.y+p.h*.55)+'l'+(p.w*.5)+' '+(-p.h)+'l'+(p.w*.5)+' '+p.h+'Z" fill="#7d4c45"/>');o+='<path d="M'+g.tracks.map(p=>p.x+' '+p.y).join('L')+'" stroke="#829ba5" stroke-width=".3" stroke-dasharray=".35 .28" fill="none"/><g class="fine">';for(let i=0;i<40;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".025" fill="#fff"/>';return o+'</g>';}
function rRuins(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'ruins');let o='<rect width="'+W+'" height="'+H+'" fill="#6d7257"/>';g.streets.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#b0a58a" stroke-width="2.1" fill="none"/>');g.plazas.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#9e9278" stroke="#625846" stroke-width=".16"/>');g.structures.forEach((p,idx)=>{
  o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="'+(p.kind==='temple'?'#77766e':'#918a76')+'" stroke="#393c36" stroke-width=".15"/>';
  // Büyük X kirişleri yok: hasar, yapının içinde kalan kısa ve kesintili taş çatlaklarıyla gösterilir.
  const marks=2+idx%3;
  for(let k=0;k<marks;k++){
   const x=p.x+p.w*(.16+((k*37+idx*13)%68)/100),y=p.y+p.h*(.18+((k*29+idx*17)%64)/100),len=.22+(k%2)*.16,side=k%2?1:-1;
   o+='<path d="M'+x+' '+y+'l'+(len*.55)+' '+(-len*.24)+'l'+(len*.18*side)+' '+(len*.48)+'" stroke="#45483f" stroke-width=".07" fill="none" stroke-linecap="round" opacity=".8"/>';
  }
 });g.brokenWalls.forEach(p=>o+='<path d="M'+p.x1+' '+p.y1+'L'+(p.x1+(p.x2-p.x1)*p.gap)+' '+(p.y1+(p.y2-p.y1)*p.gap)+'M'+(p.x1+(p.x2-p.x1)*(p.gap+.2))+' '+(p.y1+(p.y2-p.y1)*(p.gap+.2))+'L'+p.x2+' '+p.y2+'" stroke="#4c4b42" stroke-width=".25" fill="none"/>');g.columns.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#b1a88f" stroke="#5c594e" stroke-width=".08"/>');g.overgrowth.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.r+'" ry="'+(p.r*.65)+'" fill="#3b5735" opacity=".55"/>');g.debris.forEach(p=>o+='<path d="M'+(p.x-p.r)+' '+p.y+'l'+p.r+' '+(-p.r)+'l'+p.r+' '+p.r+'Z" fill="'+D.p(['#85806e','#5e6053','#a69b7f'])+'"/>');g.wells.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#303c3b" stroke="#b5a783" stroke-width=".12"/>');o+='<g class="fine">';for(let i=0;i<40;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".025" fill="#d7c9a9"/>';return o+'</g>';}
function rShip(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'ship'),ln=p=>'M'+p.map(q=>q.x+' '+q.y).join('L');let o='<rect width="'+W+'" height="'+H+'" fill="#254a60"/>';for(let i=0;i<20;i++)o+='<path d="M0 '+D.r(0,H).toFixed(2)+'q4 -.2 8 0" stroke="#79a7b4" stroke-width=".05" fill="none"/>';o+='<path d="'+g.hull.map(p=>p.x+' '+p.y).join('L')+'Z" fill="#5d4028" stroke="#17130f" stroke-width=".55"/><rect x="'+g.deck.x+'" y="'+g.deck.y+'" width="'+g.deck.w+'" height="'+g.deck.h+'" fill="#a27a4b" stroke="#382719" stroke-width=".2"/>';for(let y=g.deck.y+.3;y<g.deck.y+g.deck.h;y+=.55)o+='<path d="M'+g.deck.x+' '+y+'h'+g.deck.w+'" stroke="#684a2e" stroke-width=".04"/>';g.rooms.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#896846" stroke="#2e2015" stroke-width=".15"/>');g.walls.forEach(p=>o+='<path d="M'+p.join(' ')+'" stroke="#3c2919" stroke-width=".2"/>');g.masts.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#7b5735" stroke="#382719" stroke-width=".1"/>');g.sails.forEach(p=>o+='<path d="M'+p.x+' '+(p.y+p.h)+'l'+(p.w*.5)+' '+(-p.h)+'l'+(p.w*.5)+' '+p.h+'Z" fill="#d6cfb7" stroke="#6a5b45" stroke-width=".1"/>');g.rigging.forEach(p=>o+='<path d="'+ln(p)+'" stroke="#302a20" stroke-width=".05" fill="none"/>');g.hatches.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#55391f" stroke="#291a10" stroke-width=".12"/>');g.cannons.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".34" fill="#252a2b" stroke="#b3a48a" stroke-width=".08"/>');g.cargo.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width=".78" height=".55" fill="#8b6139" stroke="#382719" stroke-width=".05"/>');o+='<circle cx="'+g.wheel.x+'" cy="'+g.wheel.y+'" r="'+g.wheel.r+'" fill="none" stroke="#4e2d19" stroke-width=".1"/><g class="fine">';for(let i=0;i<30;i++)o+='<path d="M'+D.r(g.deck.x,g.deck.x+g.deck.w)+' '+D.r(g.deck.y,g.deck.y+g.deck.h)+'h.1" stroke="#e0c08a" stroke-width=".02"/>';return o+'</g>';}
function rManor(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'manor');let o='<rect width="'+W+'" height="'+H+'" fill="#506442"/><rect x="'+g.grounds.x+'" y="'+g.grounds.y+'" width="'+g.grounds.w+'" height="'+g.grounds.h+'" fill="#66734b" stroke="#34442f" stroke-width=".14"/>';g.gardens.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#304b31" stroke="#91a06a" stroke-width=".1"/>');o+='<rect x="'+g.courtyard.x+'" y="'+g.courtyard.y+'" width="'+g.courtyard.w+'" height="'+g.courtyard.h+'" fill="#b2a58c"/><path d="M'+g.serviceCorridors[0].map(p=>p.x+' '+p.y).join('L')+'" stroke="#b2a58c" stroke-width="1" stroke-dasharray=".4 .16" fill="none"/><rect x="'+g.mainHall.x+'" y="'+g.mainHall.y+'" width="'+g.mainHall.w+'" height="'+g.mainHall.h+'" fill="#98816a" stroke="#302923" stroke-width=".2"/>';g.wings.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#887764" stroke="#302923" stroke-width=".2"/>');g.rooms.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#a58c77" stroke="#362d27" stroke-width=".12"/>');g.walls.forEach(p=>o+='<path d="M'+p.join(' ')+'" stroke="#332c27" stroke-width=".25"/>');g.windows.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="1.05" height=".22" fill="#79a7b5"/>');g.doors.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width=".55" height=".24" fill="#4d3421"/>');g.stairs.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#7b6a58"/>');o+='<circle cx="'+g.fountain.x+'" cy="'+g.fountain.y+'" r="'+g.fountain.r+'" fill="#4c8790" stroke="#ddd0b0" stroke-width=".15"/><g class="fine">';for(let i=0;i<25;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".025" fill="#d6c29a"/>';return o+'</g>';}
function rUndercroft(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'undercroft');let o='<rect width="'+W+'" height="'+H+'" fill="#26252a"/>';g.corridors.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#6a6258" stroke-width="2" fill="none"/>');g.rooms.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="'+(p.kind==='chapel'?'#4e4356':p.kind==='crypt'?'#3a3634':'#5a5650')+'" stroke="#1a191c" stroke-width=".2"/>');g.cells.forEach(p=>{o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#39393a" stroke="#b0a58b" stroke-width=".1"/>';for(let x=p.x+.25;x<p.x+p.w;x+=.28)o+='<path d="M'+x+' '+p.y+'v'+p.h+'" stroke="#aaa18d" stroke-width=".04"/>';});g.gates.forEach(p=>o+='<path d="M'+p.x+' '+p.y+'v1m.3-1v1m.3-1v1m.3-1v1" stroke="#c4b18b" stroke-width=".1"/>');g.guardPosts.forEach(p=>o+='<rect x="'+(p.x-.7)+'" y="'+(p.y-.7)+'" width="1.4" height="1.4" fill="#806346"/>');g.oubliettes.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#090a0d" stroke="#887b68" stroke-width=".14"/>');g.crypts.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#474047" stroke="#b19b8a" stroke-width=".08"/>');g.staircases.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#82715b"/>');g.escapeTunnels.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#b79b70" stroke-width=".35" stroke-dasharray=".4 .2" fill="none"/>');g.waterChannels.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#3b7880" stroke-width=".35" fill="none"/>');o+='<rect x="'+g.tortureChamber.x+'" y="'+g.tortureChamber.y+'" width="'+g.tortureChamber.w+'" height="'+g.tortureChamber.h+'" fill="none" stroke="#c18b62" stroke-width=".08" stroke-dasharray=".2 .12"/><rect x="'+(g.chapel.x+g.chapel.w*.35)+'" y="'+(g.chapel.y+g.chapel.h*.35)+'" width="1.6" height=".7" fill="#a393b1"/><g class="fine">';for(let i=0;i<25;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".024" fill="#c4b8a0"/>';return o+'</g>';}
function rCultSanctum(s){const g=s.geometry,W=s.width,H=s.height,D=sub(s,'cult');let o='<rect width="'+W+'" height="'+H+'" fill="#1d1b28"/><rect x="'+g.bounds.x+'" y="'+g.bounds.y+'" width="'+g.bounds.w+'" height="'+g.bounds.h+'" fill="#292632" stroke="#8a6a54" stroke-width=".18"/>';g.passages.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#6d5a60" stroke-width="1.2" fill="none"/>');g.rooms.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="'+(p.kind==='ritual'?'#453044':p.kind==='archive'?'#4c433d':'#37333c')+'" stroke="#14131b" stroke-width=".2"/>');g.braziers.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".28" fill="#e06b2e" stroke="#3d1e24" stroke-width=".08"/><circle cx="'+p.x+'" cy="'+p.y+'" r=".65" fill="#b94432" opacity=".16"/>');o+='<ellipse cx="'+(g.ritualHall.x+g.ritualHall.w/2)+'" cy="'+(g.ritualHall.y+g.ritualHall.h/2)+'" rx="'+(g.ritualHall.w*.38)+'" ry="'+(g.ritualHall.h*.37)+'" fill="none" stroke="#bd8a59" stroke-width=".08"/><rect x="'+g.altar.x+'" y="'+g.altar.y+'" width="'+g.altar.w+'" height="'+g.altar.h+'" fill="#a98a76" stroke="#24151f" stroke-width=".12"/><path d="M'+g.idol.x+' '+(g.idol.y-g.idol.r)+'l'+g.idol.r+' '+(g.idol.r*1.8)+'h'+(-g.idol.r*2)+'Z" fill="#211923" stroke="#c29a70" stroke-width=".08"/>';g.cells.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#28242b" stroke="#a18b73" stroke-width=".08"/>');g.guardPosts.forEach(p=>o+='<rect x="'+(p.x-.5)+'" y="'+(p.y-.5)+'" width="1" height="1" fill="#74543d"/>');g.secretEntrances.forEach(p=>o+='<rect x="'+(p.x-.45)+'" y="'+(p.y-.22)+'" width=".9" height=".44" fill="#16151c" stroke="#d09b5d" stroke-width=".08" stroke-dasharray=".12 .06"/>');g.escapeRoutes.forEach(p=>o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#ba8658" stroke-width=".22" stroke-dasharray=".3 .18" fill="none"/>');o+='<g class="fine">';for(let i=0;i<25;i++)o+='<circle cx="'+D.r(0,W).toFixed(2)+'" cy="'+D.r(0,H).toFixed(2)+'" r=".025" fill="#bb9878"/>';return o+'</g>';}

const RD={orman:rForest,magara:rCave,zindan:rDungeon,han:rInn,koy:rVillage,mahalle:rDistrict,pazar:rMarket,tapinak:rTemple,demirci:rSmithy,mezarlik:rCemetery,liman:rHarbor,kale:rFortress,maden:rMine,kanalizasyon:rSewer,buyucu_kulesi:rWizardTower,bataklik:rSwamp,col:rDesert,tundra:rTundra,harabe:rRuins,gemi:rShip,malikane:rManor,kale_alti_zindan:rUndercroft,tarikat_mabedi:rCultSanctum},GEN={orman:genForest,magara:genCave,han:genInn,zindan:genDungeon,koy:genVillage,mahalle:genDistrict,pazar:genMarket,tapinak:genTemple,demirci:genSmithy,mezarlik:genCemetery,liman:genHarbor,kale:genFortress,maden:genMine,kanalizasyon:genSewer,buyucu_kulesi:genWizardTower,bataklik:genSwamp,col:genDesert,tundra:genTundra,harabe:genRuins,gemi:genShip,malikane:genManor,kale_alti_zindan:genUndercroft,tarikat_mabedi:genCultSanctum};
/* ---------- VARLIKLAR ---------- */
const OS={chest:'<rect x="-.36" y="-.26" width=".72" height=".52" rx=".08" fill="#7a4a1d" stroke="#2b1708" stroke-width=".05"/><path d="M-.36-.12h.72M-.36 .04h.72M-.36 .18h.72" stroke="#4a2c10" stroke-width=".02"/><rect x="-.28" y="-.26" width=".08" height=".52" fill="#4a4d56"/><rect x=".2" y="-.26" width=".08" height=".52" fill="#4a4d56"/><rect x="-.07" y="-.08" width=".14" height=".16" rx=".02" fill="#d6a93a"/>',table:'<rect x="-.42" y="-.3" width=".84" height=".6" rx=".06" fill="#8a5a2c" stroke="#3a2412" stroke-width=".05"/><path d="M-.4-.1h.8M-.4 .1h.8" stroke="#6a4220" stroke-width=".025"/><circle cx="-.15" r=".07" fill="#e8e4d8"/><circle cx=".2" cy=".05" r=".07" fill="#e8e4d8"/>',door:'<rect x="-.45" y="-.12" width=".9" height=".24" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/><circle cx=".3" r=".04" fill="#d6a93a"/>',tree:'<circle r=".46" fill="#1f4a22"/><circle cx="-.06" cy="-.06" r=".34" fill="#33702f"/><circle cx="-.14" cy="-.14" r=".16" fill="#5aa04a" opacity=".8"/>',rock:'<path d="M-.4 .22L-.28-.2L.05-.34L.36-.1L.42.2L0 .32Z" fill="#7d7a80" stroke="#37353b" stroke-width=".05"/>',pillar:'<circle r=".38" fill="#8d8a96" stroke="#33313b" stroke-width=".06"/><circle cx="-.1" cy="-.1" r=".16" fill="#b8b5c2" opacity=".7"/>',stairs:'<rect x="-.42" y="-.42" width=".84" height=".84" fill="#6b6272"/><path d="M-.42-.2h.84M-.42 0h.84M-.42.2h.84" stroke="#2d2833" stroke-width=".05"/>',altar:'<rect x="-.44" y="-.26" width=".88" height=".52" rx=".05" fill="#767282" stroke="#2c2a34" stroke-width=".05"/><circle cx="-.3" cy="-.34" r=".07" fill="#ffd27a"/><circle cx=".3" cy="-.34" r=".07" fill="#ffd27a"/>',fireplace:'<rect x="-.45" y="-.32" width=".9" height=".64" fill="#5d5a62" stroke="#2c2a30" stroke-width=".05"/><circle r=".28" fill="url(#fire)"/>',barrel:'<circle r=".36" fill="#7a4e26" stroke="#2f1d0e" stroke-width=".05"/><circle r=".3" fill="#8a5a2c"/><path d="M-.3 0h.6M0-.3v.6M-.21-.21l.42.42M.21-.21l-.42.42" stroke="#4a2c12" stroke-width=".025"/><circle r=".24" fill="none" stroke="#c9a14a" stroke-width=".04"/>'};
function entSvg(e,labels){const x=e.x+.5,y=e.y+.5,id=esc(e.id),n=labels&&e.name?`<text y="${e.kind==='object'?.78:.86}" text-anchor="middle" font-size=".34" font-family="system-ui,sans-serif" fill="#fff" stroke="#000" stroke-width=".1" paint-order="stroke">${esc(e.name)}</text>`:'';
 if(e.kind==='object')return`<g class="ent" data-id="${id}" transform="translate(${x} ${y})" style="cursor:grab">${OS[e.type]||OS.chest}${n}</g>`;
 const c=FC[e.kind]||'#fff',av=e.avatar?`<clipPath id="cp-${id}"><circle r=".36"/></clipPath><image href="${esc(e.avatar)}" x="-.36" y="-.36" width=".72" height=".72" clip-path="url(#cp-${id})" preserveAspectRatio="xMidYMid slice"/>`:`<text y=".13" text-anchor="middle" font-size=".4" font-weight="700" font-family="system-ui,sans-serif" fill="#fff">${esc((e.name||'?').trim().charAt(0).toUpperCase()||'?')}</text>`;
 return`<g class="ent" data-id="${id}" transform="translate(${x} ${y})" style="cursor:grab"><ellipse cy=".08" rx=".44" ry=".4" fill="#000" opacity=".4"/><circle r=".42" fill="#1b1b24" stroke="${c}" stroke-width=".1"/>${av}${n}</g>`}

/* ---------- KÖY / KASABA ÇİZİMİ ---------- */
function villageBuildingSvg(D,b,i){
 const roof=['#70402c','#8b4c32','#5f6470','#9a6b36'][b.roof%4],wall=['#b9a27b','#c6b18b','#a99a7e','#cdb994'][i%4];
 let o='<g>';
 o+='<rect x="'+(b.x+.2)+'" y="'+(b.y+.28)+'" width="'+b.w+'" height="'+b.h+'" fill="#090a08" opacity=".35"/>';
 o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="'+wall+'" stroke="#40352a" stroke-width=".14"/>';
 o+='<rect x="'+(b.x+.18)+'" y="'+(b.y+.18)+'" width="'+(b.w-.36)+'" height="'+(b.h-.36)+'" fill="'+roof+'" stroke="#33251e" stroke-width=".12"/>';
 const tile=[];
 for(let y=b.y+.35,row=0;y<b.y+b.h-.2;y+=.38,row++){
  tile.push('M'+(b.x+.2)+' '+y+'h'+(b.w-.4));
  for(let x=b.x+.25+(row%2)*.28;x<b.x+b.w-.2;x+=.56)tile.push('M'+x+' '+(y-.15)+'v.3');
 }
 o+='<g class="fine" stroke="#e4b77c" stroke-opacity=".32" stroke-width=".045" fill="none">'+tile.join('')+'</g>';
 o+='<path d="M'+(b.x+.2)+' '+(b.y+b.h*.5)+'h'+(b.w-.4)+'" stroke="#2c211c" stroke-width=".12"/>';
 o+='<path d="M'+(b.x+.25)+' '+(b.y+.2)+'v'+(b.h-.4)+'M'+(b.x+b.w-.25)+' '+(b.y+.2)+'v'+(b.h-.4)+'" stroke="#d6a779" stroke-width=".08" opacity=".6"/>';
 const doorX=b.x+b.w*.5-.28,doorY=b.doorSide==='n'?b.y+.16:b.y+b.h-.56;
 o+='<rect x="'+(doorX-.09)+'" y="'+(doorY-.08)+'" width=".74" height=".72" fill="#27180f" opacity=".45"/>';
 o+='<rect x="'+doorX+'" y="'+doorY+'" width=".56" height=".64" rx=".04" fill="#654020" stroke="#21150e" stroke-width=".08"/>';
 o+='<path d="M'+(doorX+.28)+' '+doorY+'v.64" stroke="#b7894e" stroke-width=".035"/><circle cx="'+(doorX+.45)+'" cy="'+(doorY+.34)+'" r=".045" fill="#e1bd64"/>';
 const wy=b.doorSide==='n'?b.y+b.h-.42:b.y+.12;
 for(let k=0;k<b.windows;k++){
  const wx=b.x+.55+k*(b.w-1.1)/Math.max(1,b.windows-1);
  o+='<rect x="'+(wx-.24)+'" y="'+(wy-.1)+'" width=".48" height=".2" fill="#30251e"/><rect x="'+(wx-.19)+'" y="'+(wy-.075)+'" width=".38" height=".12" fill="#9ec5c8"/><path d="M'+wx+' '+(wy-.08)+'v.16M'+(wx-.19)+' '+wy+'h.38" stroke="#f1d9a8" stroke-width=".035"/>';
 }
 if(b.kind==='barn'||b.kind==='workshop'){
   o+='<rect x="'+(b.x+b.w*.16)+'" y="'+(b.y+b.h*.37)+'" width="'+(b.w*.68)+'" height="'+(b.h*.25)+'" fill="#3b2519" stroke="#24170f" stroke-width=".07"/><path d="M'+(b.x+b.w*.5)+' '+(b.y+b.h*.37)+'v'+(b.h*.25)+'" stroke="#ba8c5a" stroke-width=".06"/>';
  }else if(b.kind==='inn'||b.kind==='shop'){
   o+='<rect x="'+(b.x+b.w*.28)+'" y="'+(b.doorSide==='n'?b.y+b.h-.72:b.y+.52)+'" width="'+(b.w*.44)+'" height=".22" fill="#e6c57d" stroke="#48301b" stroke-width=".06"/>';
  }else if(b.kind==='chapel'){
   const cx=b.x+b.w*.5;o+='<path d="M'+(cx-.45)+' '+(b.y+.28)+'h.9v.75h-.9Z" fill="#d2c5a8" stroke="#4c4033" stroke-width=".05"/><path d="M'+cx+' '+(b.y-.15)+'v1.05M'+(cx-.34)+' '+(b.y+.2)+'h.68" stroke="#e9dcb9" stroke-width=".13"/><rect x="'+(cx-.13)+'" y="'+(b.y+b.h-.82)+'" width=".26" height=".64" fill="#39261b"/>';
  }else if(b.kind==='smithy'){
   o+='<rect x="'+(b.x+b.w*.72)+'" y="'+(b.y-.12)+'" width=".48" height="1.12" fill="#51473d" stroke="#211b17" stroke-width=".08"/><circle cx="'+(b.x+b.w*.42)+'" cy="'+(b.y+b.h*.52)+'" r=".28" fill="url(#fire)"/>';
  }else if(b.kind==='mill'){
   const cx=b.x+b.w*.5,cy=b.y+b.h*.46;o+='<circle cx="'+cx+'" cy="'+cy+'" r=".17" fill="#e3cf9c" stroke="#3a2a1c" stroke-width=".06"/>';for(let a=0;a<4;a++){const q=a*Math.PI/2;o+='<path d="M'+cx+' '+cy+'L'+(cx+Math.cos(q)*(b.w*.43))+' '+(cy+Math.sin(q)*(b.h*.38))+'" stroke="#ead6a5" stroke-width=".12"/>'}
  }else if(b.kind==='watch'){
   o+='<rect x="'+(b.x+b.w*.2)+'" y="'+(b.y+.18)+'" width="'+(b.w*.6)+'" height=".34" fill="#b6a78a" stroke="#40352a" stroke-width=".06"/>';for(let k=0;k<4;k++)o+='<rect x="'+(b.x+b.w*.2+k*(b.w*.6/4))+'" y="'+(b.y+.05)+'" width=".2" height=".22" fill="#d2c4a6"/>';
  }else if(b.kind==='stable'){
   o+='<path d="M'+(b.x+b.w*.18)+' '+(b.y+b.h*.42)+'v'+(b.h*.34)+'M'+(b.x+b.w*.5)+' '+(b.y+b.h*.42)+'v'+(b.h*.34)+'M'+(b.x+b.w*.82)+' '+(b.y+b.h*.42)+'v'+(b.h*.34)+'" stroke="#34251b" stroke-width=".09"/><circle cx="'+(b.x+b.w*.34)+'" cy="'+(b.y+b.h*.62)+'" r=".19" fill="#3a2b20"/><circle cx="'+(b.x+b.w*.66)+'" cy="'+(b.y+b.h*.62)+'" r=".19" fill="#3a2b20"/>';
  }o+='</g>';return o;
}
function rVillage(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'v');
 let o='<rect width="'+W+'" height="'+H+'" fill="#344b2d"/>';
 for(let i=0;i<125;i++){
  const x=D.r(0,W),y=D.r(0,H),rx=D.r(.18,.8),ry=rx*D.r(.45,.9);
  o+='<ellipse cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" rx="'+rx.toFixed(2)+'" ry="'+ry.toFixed(2)+'" fill="'+D.p(['#60713a','#78834a','#243b27','#967d4e'])+'" opacity="'+D.r(.12,.35).toFixed(2)+'"/>';
 }
 g.fields.forEach((f,idx)=>{
  o+='<rect x="'+f.x+'" y="'+f.y+'" width="'+f.w+'" height="'+f.h+'" fill="'+(idx?'#465d2b':'#8b793e')+'" stroke="#28361e" stroke-width=".12"/>';
  for(let x=f.x+.25;x<f.x+f.w-.1;x+=.52)o+='<path d="M'+x+' '+(f.y+.12)+'q.25 '+(f.h*.45)+' 0 '+(f.h-.24)+'" stroke="'+(idx?'#263f22':'#c0a65b')+'" stroke-width=".09" fill="none" opacity=".8"/>';
  o+='<path d="M'+f.x+' '+(f.y+f.h*.33)+'h'+f.w+'M'+f.x+' '+(f.y+f.h*.68)+'h'+f.w+'" stroke="#d1b16c" stroke-width=".06" opacity=".5"/>';
 });
 const road=smooth(g.road);
 o+='<path d="'+road+'" fill="none" stroke="#30291f" stroke-width="4.1" stroke-linecap="round"/><path d="'+road+'" fill="none" stroke="#91764e" stroke-width="3.25" stroke-linecap="round"/><path d="'+road+'" fill="none" stroke="#b29a6c" stroke-width="2.35" stroke-linecap="round"/><path class="fine" d="'+road+'" fill="none" stroke="#5d5039" stroke-width=".06" stroke-dasharray=".45 .45"/>';
 g.branches.forEach((p,i)=>{const d=smooth(p);o+='<path d="'+d+'" fill="none" stroke="#4c4030" stroke-width="1.2" stroke-linecap="round"/><path d="'+d+'" fill="none" stroke="#9b8358" stroke-width=".78" stroke-linecap="round"/>';});
 o+='<rect x="'+g.square.x+'" y="'+g.square.y+'" width="'+g.square.w+'" height="'+g.square.h+'" rx=".35" fill="#8b8068" stroke="#342f28" stroke-width=".16"/>';
 for(let y=g.square.y+.3;y<g.square.y+g.square.h-.1;y+=.65)for(let x=g.square.x+.3;x<g.square.x+g.square.w-.1;x+=.7)o+='<path d="M'+x+' '+y+'h.52v.45h-.52z" fill="#c0b393" opacity=".32"/>';
 g.houses.forEach((b,i)=>o+=villageBuildingSvg(D,b,i));
 g.gardens.forEach((a,i)=>{
  o+='<rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height="'+a.h+'" fill="#453c29" stroke="#231f18" stroke-width=".08"/>';
  for(let k=0;k<3;k++)o+='<path d="M'+(a.x+.12)+' '+(a.y+.18+k*.2)+'h'+(a.w-.24)+'" stroke="#9e9a4c" stroke-width=".07"/>';
  for(let k=0;k<5;k++)o+='<circle cx="'+(a.x+.2+k*(a.w-.4)/4)+'" cy="'+(a.y+.27+(k%2)*.22)+'" r=".055" fill="'+(i%2?'#75a24c':'#d0a74c')+'"/>';
 });
 g.fences.forEach(f=>{
  o+='<path d="M'+f.x1+' '+f.y1+'L'+f.x2+' '+f.y2+'" stroke="#392719" stroke-width=".12" fill="none"/>';
  const length=Math.hypot(f.x2-f.x1,f.y2-f.y1),n=Math.max(2,Math.floor(length/.55));
  for(let k=0;k<=n;k++){const t=k/n;o+='<circle cx="'+(f.x1+(f.x2-f.x1)*t)+'" cy="'+(f.y1+(f.y2-f.y1)*t)+'" r=".075" fill="#b18b58" stroke="#402918" stroke-width=".035"/>';}
 });
 g.trees.forEach((t,i)=>o+=t.k?pine(s,t,i):oak(s,t,i));
 g.hay.forEach(h=>{
  o+='<ellipse cx="'+(h.x+.12)+'" cy="'+(h.y+.12)+'" rx="'+(h.r*1.2)+'" ry="'+h.r+'" fill="#000" opacity=".3"/><ellipse cx="'+h.x+'" cy="'+h.y+'" rx="'+h.r+'" ry="'+(h.r*.82)+'" fill="#b88a3f" stroke="#694b25" stroke-width=".08"/><path d="M'+(h.x-h.r*.7)+' '+h.y+'q'+(h.r*.7)+' '+(-h.r*.65)+' '+(h.r*1.4)+' 0M'+(h.x-h.r*.35)+' '+(h.y+h.r*.45)+'q'+(h.r*.35)+' '+(-h.r*.5)+' '+(h.r*.7)+' 0" stroke="#e1bd69" stroke-width=".06" fill="none"/>';
 });
 const w=g.well;
 o+='<ellipse cx="'+(w.x+.08)+'" cy="'+(w.y+.18)+'" rx=".9" ry=".72" fill="#000" opacity=".38"/><circle cx="'+w.x+'" cy="'+w.y+'" r=".72" fill="#69675e" stroke="#2b2925" stroke-width=".12"/><circle cx="'+w.x+'" cy="'+w.y+'" r=".51" fill="#293f45" stroke="#b4a98e" stroke-width=".09"/><circle cx="'+w.x+'" cy="'+w.y+'" r=".34" fill="#4e7d8a"/><path d="M'+(w.x-.48)+' '+(w.y-.15)+'q.48-.3.96 0M'+(w.x-.4)+' '+(w.y+.18)+'q.4-.18.8 0" stroke="#d0e2dd" stroke-width=".04" fill="none"/><path d="M'+(w.x-.55)+' '+(w.y-.65)+'v-.6h1.1v.6M'+w.x+' '+(w.y-1.25)+'v.6" stroke="#563a21" stroke-width=".09" fill="none"/>';
 g.lamps.forEach(l=>o+='<ellipse cx="'+l.x+'" cy="'+(l.y+.12)+'" rx=".17" ry=".13" fill="#000" opacity=".25"/><path d="M'+l.x+' '+(l.y+.1)+'v-.62" stroke="#2b2117" stroke-width=".12"/><rect x="'+(l.x-.16)+'" y="'+(l.y-.62)+'" width=".32" height=".28" rx=".04" fill="#48331f" stroke="#1c1712" stroke-width=".05"/><circle cx="'+l.x+'" cy="'+(l.y-.48)+'" r=".11" fill="#ffd47c" opacity=".85"/><circle cx="'+l.x+'" cy="'+(l.y-.48)+'" r=".36" fill="url(#fire)" opacity=".35"/>');
 o+='<g class="fine">';
 for(let i=0;i<110;i++){const x=D.r(.2,W-.2),y=D.r(.2,H-.2);o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'l'+D.r(-.1,.1).toFixed(2)+' '+D.r(.06,.18).toFixed(2)+'" stroke="#d6c18b" stroke-width=".025" opacity=".6"/>';}
 o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".28"/>';
 return o;
}
/* ---------- ŞEHİR MAHALLESİ ÇİZİMİ ---------- */
function districtBuildingSvg(D,b,i){
 const roofs=['#4c4241','#5d5962','#7e4e3b','#6b624e'],wall=['#b6a78f','#c1b69e','#a99d87','#c6bda8'];
 let o='<g><rect x="'+(b.x+.2)+'" y="'+(b.y+.25)+'" width="'+b.w+'" height="'+b.h+'" fill="#000" opacity=".35"/>';
 o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="'+wall[i%4]+'" stroke="#35312d" stroke-width=".12"/>';
 o+='<rect x="'+(b.x+.16)+'" y="'+(b.y+.16)+'" width="'+(b.w-.32)+'" height="'+(b.h-.32)+'" fill="'+roofs[b.roof]+'" stroke="#211d20" stroke-width=".12"/>';
 for(let y=b.y+.28,row=0;y<b.y+b.h-.18;y+=.42,row++){
  o+='<path d="M'+(b.x+.18)+' '+y+'h'+(b.w-.36)+'" stroke="#d6c8b0" stroke-opacity=".24" stroke-width=".055"/>';
  for(let x=b.x+.3+(row%2)*.3;x<b.x+b.w-.2;x+=.58)o+='<path d="M'+x+' '+(y-.1)+'v.2" stroke="#17171b" stroke-opacity=".35" stroke-width=".06"/>';
 }
 o+='<path d="M'+(b.x+.18)+' '+(b.y+b.h*.5)+'h'+(b.w-.36)+'" stroke="#1c1b21" stroke-width=".12"/>';
 o+='<rect x="'+(b.x+b.w*.5-.26)+'" y="'+(b.doorSide==='n'?b.y+.14:b.y+b.h-.48)+'" width=".52" height=".58" fill="#39271d" stroke="#17120e" stroke-width=".06"/><circle cx="'+(b.x+b.w*.5+.12)+'" cy="'+(b.doorSide==='n'?b.y+.43:b.y+b.h-.2)+'" r=".04" fill="#d5b56b"/>';
 for(let k=0;k<b.windows;k++){
  const x=b.x+.48+k*(b.w-.96)/Math.max(1,b.windows-1),y=b.doorSide==='n'?b.y+b.h-.25:b.y+.25;
  o+='<rect x="'+(x-.22)+'" y="'+(y-.11)+'" width=".44" height=".22" fill="#282c32" stroke="#2d211a" stroke-width=".04"/><rect x="'+(x-.16)+'" y="'+(y-.07)+'" width=".32" height=".14" fill="#93b3b7"/><path d="M'+x+' '+(y-.08)+'v.16" stroke="#eee0c4" stroke-width=".04"/>';
 }
 if(b.kind==='shop'||b.kind==='workshop')o+='<rect x="'+(b.x+b.w*.28)+'" y="'+(b.doorSide==='n'?b.y+b.h-.75:b.y+.48)+'" width="'+(b.w*.44)+'" height=".2" fill="#d1b476" stroke="#48351f" stroke-width=".05"/>';
 o+='</g>';return o;
}
function rDistrict(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'d');
 let o='<rect width="'+W+'" height="'+H+'" fill="#5d5b55"/>';
 for(let y=.3;y<H;y+=.75)for(let x=.3;x<W;x+=.82)o+='<path d="M'+x+' '+y+'l.55 .22l-.08 .28l-.55-.22z" fill="#b7ae9b" opacity=".12"/>';
 g.streets.forEach(st=>{
  o+='<rect x="'+st.x+'" y="'+st.y+'" width="'+st.w+'" height="'+st.h+'" fill="'+(st.kind==='main'?'#5c4f43':'#685b4d')+'" stroke="#2b2825" stroke-width=".16"/>';
  if(st.kind==='main'){
   o+='<path d="M'+st.x+' '+(st.y+.2)+'h'+st.w+'M'+st.x+' '+(st.y+st.h-.2)+'h'+st.w+'" stroke="#ae9a79" stroke-width=".11"/>';
   o+='<path class="fine" d="M'+st.x+' '+(st.y+st.h*.5)+'h'+st.w+'" stroke="#d4c29e" stroke-width=".045" stroke-dasharray=".5 .45"/>';
  }
 });
 g.blocks.forEach((b,i)=>{
  o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="'+(i%2?'#706b5d':'#777160')+'" stroke="#302e29" stroke-width=".14"/>';
  for(let x=b.x+.3;x<b.x+b.w-.1;x+=.8)o+='<path d="M'+x+' '+(b.y+.1)+'v'+(b.h-.2)+'" stroke="#c5b99d" stroke-opacity=".1" stroke-width=".04"/>';
 });
 g.courtyards.forEach((c,i)=>{
  o+='<rect x="'+c.x+'" y="'+c.y+'" width="'+c.w+'" height="'+c.h+'" fill="'+(c.kind==='garden'?'#52633d':'#8b806c')+'" stroke="#302b25" stroke-width=".1"/>';
  for(let x=c.x+.2;x<c.x+c.w-.1;x+=.45)o+='<path d="M'+x+' '+(c.y+.1)+'v'+(c.h-.2)+'" stroke="#d7c8aa" stroke-width=".035" opacity=".25"/>';
 });
 g.buildings.forEach((b,i)=>o+=districtBuildingSvg(D,b,i));
 g.arcades.forEach(a=>{
  o+='<rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height="'+a.h+'" fill="#4e463d" stroke="#241f1a" stroke-width=".08"/>';
  for(let k=0;k<a.columns;k++){const x=a.x+.2+k*(a.w-.4)/Math.max(1,a.columns-1);o+='<circle cx="'+x+'" cy="'+(a.y+a.h*.5)+'" r=".16" fill="#c4b89b" stroke="#4c443b" stroke-width=".06"/><circle cx="'+x+'" cy="'+(a.y+a.h*.5)+'" r=".06" fill="#eee0c4"/>';}
 });
 g.trees.forEach((t,i)=>o+=oak(s,t,i));
 g.benches.forEach(b=>o+='<g transform="translate('+b.x+' '+b.y+') rotate('+b.angle+')"><rect x="-.52" y="-.2" width="1.04" height=".4" rx=".06" fill="#5f3e24" stroke="#24160d" stroke-width=".07"/><path d="M-.4-.1h.8M-.4 .1h.8M-.35-.22v.44M.35-.22v.44" stroke="#c18c55" stroke-width=".035"/></g>');
 g.lamps.forEach(l=>o+='<path d="M'+l.x+' '+(l.y+.25)+'v-.72" stroke="#24201b" stroke-width=".12"/><rect x="'+(l.x-.15)+'" y="'+(l.y-.48)+'" width=".3" height=".28" fill="#483622" stroke="#18130f" stroke-width=".05"/><circle cx="'+l.x+'" cy="'+(l.y-.34)+'" r=".09" fill="#ffe09a"/><circle cx="'+l.x+'" cy="'+(l.y-.34)+'" r=".3" fill="url(#fire)" opacity=".28"/>');
 g.drains.forEach(d=>{o+='<rect x="'+d.x+'" y="'+d.y+'" width="'+d.w+'" height=".35" fill="#292b2b" stroke="#171918" stroke-width=".06"/>';for(let k=0;k<5;k++)o+='<path d="M'+(d.x+.1+k*.2)+' '+(d.y+.04)+'v.27" stroke="#8b8a7e" stroke-width=".04"/>';});
 o+='<g class="fine">';
 for(let i=0;i<150;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.025,.065).toFixed(3)+'" fill="#d8cab1" opacity=".5"/>';}
 o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".26"/>';
 return o;
}
/* ---------- PAZAR / ÇARŞI ÇİZİMİ ---------- */
function marketShopSvg(D,b,i){
 return districtBuildingSvg(D,b,i);
}
function marketStallSvg(D,b,i){
 const cloth=['#a23c31','#315b78','#b68a3c','#48633e'][b.cloth%4],dark=['#68251f','#203a4d','#765725','#2f442b'][b.cloth%4];
 let o='<g><rect x="'+(b.x+.13)+'" y="'+(b.y+.2)+'" width="'+b.w+'" height="'+b.h+'" fill="#000" opacity=".35"/>';
 o+='<rect x="'+(b.x+.18)+'" y="'+(b.y+.55)+'" width="'+(b.w-.36)+'" height="'+(b.h-.7)+'" fill="#795632" stroke="#2a1b12" stroke-width=".08"/>';
 o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+(b.h*.52)+'" fill="'+cloth+'" stroke="'+dark+'" stroke-width=".08"/>';
 for(let k=1;k<5;k++)o+='<path d="M'+(b.x+b.w*k/5)+' '+b.y+'v'+(b.h*.52)+'" stroke="'+(k%2?'#f1d8a4':dark)+'" stroke-width=".09" opacity=".75"/>';
 o+='<path d="M'+b.x+' '+(b.y+b.h*.5)+'q'+(b.w*.5)+' .55 '+b.w+' 0" fill="none" stroke="'+dark+'" stroke-width=".12"/>';
 o+='<path d="M'+(b.x+.15)+' '+(b.y+b.h*.52)+'h'+(b.w-.3)+'" stroke="#e0bd7d" stroke-width=".06"/>';
 for(let k=0;k<4;k++){const x=b.x+.38+k*(b.w-.76)/3,y=b.y+b.h*.72;o+='<ellipse cx="'+x+'" cy="'+y+'" rx=".22" ry=".18" fill="'+(i%2?'#b4a06b':'#a84d35')+'" stroke="#3a2a1a" stroke-width=".04"/><circle cx="'+(x-.05)+'" cy="'+(y-.05)+'" r=".06" fill="#e5c57b"/>';}
 o+='<path d="M'+(b.x+.18)+' '+(b.y+b.h*.88)+'h'+(b.w-.36)+'" stroke="#352317" stroke-width=".08"/>';
 o+='<g class="fine">';
 for(let k=0;k<8;k++)o+='<path d="M'+(b.x+.15+k*b.w/8)+' '+(b.y+.08)+'v'+(b.h*.38)+'" stroke="#fff" stroke-opacity=".12" stroke-width=".035"/>';
 o+='</g></g>';return o;
}
function rMarket(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'m');
 let o='<rect width="'+W+'" height="'+H+'" fill="#8a806d"/>';
 for(let y=.2;y<H;y+=.65)for(let x=.2;x<W;x+=.7)o+='<path d="M'+x+' '+y+'l.46 .08l-.05 .32l-.46-.08z" fill="#d2c2a3" opacity=".18"/>';
 g.lanes.forEach(l=>{
  o+='<rect x="'+l.x+'" y="'+l.y+'" width="'+l.w+'" height="'+l.h+'" fill="'+(l.kind==='main'?'#6b5d4b':'#776851')+'" stroke="#3a3025" stroke-width=".12"/>';
  if(l.kind==='main')o+='<path d="M'+l.x+' '+(l.y+.14)+'h'+l.w+'M'+l.x+' '+(l.y+l.h-.14)+'h'+l.w+'" stroke="#c9b48a" stroke-width=".07"/>';
 });
 g.shops.forEach((b,i)=>o+=marketShopSvg(D,b,i));
 g.stalls.forEach((b,i)=>o+=marketStallSvg(D,b,i));
 g.carts.forEach((c,i)=>{
  o+='<g><rect x="'+(c.x+.12)+'" y="'+(c.y+.16)+'" width="'+c.w+'" height="'+c.h+'" fill="#000" opacity=".35"/><rect x="'+c.x+'" y="'+c.y+'" width="'+c.w+'" height="'+c.h*.62+'" fill="#82552b" stroke="#2c1b10" stroke-width=".08"/>';
  o+='<path d="M'+(c.x+.15)+' '+(c.y+.18)+'h'+(c.w-.3)+'M'+(c.x+.15)+' '+(c.y+.43)+'h'+(c.w-.3)+'" stroke="#c18c55" stroke-width=".06"/><circle cx="'+(c.x+.22)+'" cy="'+(c.y+c.h*.82)+'" r=".27" fill="#35251a" stroke="#b28a51" stroke-width=".06"/><circle cx="'+(c.x+c.w-.22)+'" cy="'+(c.y+c.h*.82)+'" r=".27" fill="#35251a" stroke="#b28a51" stroke-width=".06"/>';
  for(let k=0;k<3;k++)o+='<circle cx="'+(c.x+.35+k*(c.w-.7)/2)+'" cy="'+(c.y+.22)+'" r=".12" fill="'+(i%2?'#ad4a32':'#d1a43f')+'"/>';
  o+='</g>';
 });
 g.crates.forEach((c,i)=>{
  o+='<rect x="'+c.x+'" y="'+c.y+'" width=".72" height=".72" fill="#78502b" stroke="#2b1b10" stroke-width=".07"/><path d="M'+(c.x+.08)+' '+(c.y+.08)+'l.56 .56M'+(c.x+.64)+' '+(c.y+.08)+'l-.56 .56M'+(c.x+.1)+' '+(c.y+.36)+'h.52" stroke="#c18c55" stroke-width=".06"/>';
 });
 const f=g.fountain;
 o+='<ellipse cx="'+(f.x+.1)+'" cy="'+(f.y+.2)+'" rx="'+(f.r*1.35)+'" ry="'+(f.r*1.12)+'" fill="#000" opacity=".35"/><circle cx="'+f.x+'" cy="'+f.y+'" r="'+f.r+'" fill="#9b927d" stroke="#38332b" stroke-width=".12"/><circle cx="'+f.x+'" cy="'+f.y+'" r="'+(f.r*.78)+'" fill="#315968" stroke="#d3c8aa" stroke-width=".08"/><circle cx="'+f.x+'" cy="'+f.y+'" r="'+(f.r*.46)+'" fill="#4f8896"/><path d="M'+(f.x-f.r*.45)+' '+f.y+'q'+(f.r*.45)+' -.32 '+(f.r*.9)+' 0M'+(f.x-f.r*.28)+' '+(f.y+.2)+'q.28-.16.56 0" stroke="#d5e6dc" stroke-width=".05" fill="none"/><path d="M'+f.x+' '+(f.y-.42)+'v.4" stroke="#dbd4ba" stroke-width=".1"/>';
 g.lamps.forEach(l=>o+='<path d="M'+l.x+' '+(l.y+.2)+'v-.65" stroke="#312519" stroke-width=".1"/><rect x="'+(l.x-.14)+'" y="'+(l.y-.48)+'" width=".28" height=".24" fill="#49331e" stroke="#21170f" stroke-width=".04"/><circle cx="'+l.x+'" cy="'+(l.y-.36)+'" r=".08" fill="#ffe29a"/><circle cx="'+l.x+'" cy="'+(l.y-.36)+'" r=".28" fill="url(#fire)" opacity=".28"/>');
 g.banners.forEach(b=>{
  const c=['#a33c31','#294e6a','#b18a39','#405b3d'][b.color];
  o+='<path d="M'+b.x+' '+b.y+'v-.95" stroke="#3a2818" stroke-width=".07"/><path d="M'+b.x+' '+(b.y-.92)+'h.85l-.12 .5l.12 .5h-.85z" fill="'+c+'" stroke="#332315" stroke-width=".045"/><path d="M'+(b.x+.08)+' '+(b.y-.8)+'h.6" stroke="#e8d6a9" stroke-width=".035"/>';
 });
 o+='<g class="fine">';
 for(let i=0;i<190;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.02,.07).toFixed(3)+'" fill="'+D.p(['#443b30','#d9c9a9','#b5a88f'])+'" opacity=".55"/>';}
 o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".25"/>';
 return o;
}


/* ---------- TAPINAK ÇIZIMI ---------- */
function rTemple(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'temple-render');
 let o='<rect width="'+W+'" height="'+H+'" fill="#35432c"/>';
 for(let i=0;i<180;i++){const x=D.r(0,W),y=D.r(0,H);o+='<ellipse cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" rx="'+D.r(.12,.42).toFixed(2)+'" ry="'+D.r(.08,.22).toFixed(2)+'" fill="'+D.p(['#536b3d','#66764a','#263b2c','#8b8051'])+'" opacity=".3"/>';}
 const b=g.outer,n=g.nave,z=g.sanctuary;
 o+='<rect x="'+(b.x+.3)+'" y="'+(b.y+.4)+'" width="'+b.w+'" height="'+b.h+'" fill="#000" opacity=".35"/><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="#82796e" stroke="#302a29" stroke-width=".2"/><rect x="'+(b.x+.55)+'" y="'+(b.y+.55)+'" width="'+(b.w-1.1)+'" height="'+(b.h-1.1)+'" fill="#55535a" stroke="#302a29" stroke-width=".12"/>';
 o+='<rect x="'+n.x+'" y="'+n.y+'" width="'+n.w+'" height="'+n.h+'" fill="#918879" stroke="#393238" stroke-width=".1"/>';
 for(let y=n.y+.2;y<n.y+n.h-.2;y+=.72)for(let x=n.x+.2;x<n.x+n.w-.2;x+=.78)o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h.58v.5h-.58z" fill="'+(Math.floor(x+y)%3?'#c0b39a':'#716b68')+'" opacity=".2"/>';
 for(let x=n.x+.3;x<n.x+n.w-.2;x+=2.4)o+='<path d="M'+x+' '+n.y+'v'+n.h+'" stroke="#4e4742" stroke-width=".035" opacity=".22"/>';
 o+='<rect x="'+z.x+'" y="'+z.y+'" width="'+z.w+'" height="'+z.h+'" fill="#786b6b" stroke="#30262a" stroke-width=".12"/><rect x="'+(z.x+.3)+'" y="'+(z.y+.3)+'" width="'+(z.w-.6)+'" height="'+(z.h-.6)+'" fill="#a29187" stroke="#d1b99a" stroke-width=".07"/><path d="M'+(z.x+.4)+' '+(z.y+z.h-.2)+'Q'+(z.x+z.w*.5)+' '+(z.y-1.2)+' '+(z.x+z.w-.4)+' '+(z.y+z.h-.2)+'" fill="none" stroke="#d7c3a6" stroke-width=".17"/>';
 g.pews.forEach(p=>{
  o+='<rect x="'+(p.x+.12)+'" y="'+(p.y+.16)+'" width="'+p.w+'" height="'+p.h+'" rx=".1" fill="#000" opacity=".3"/><rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" rx=".1" fill="#583720" stroke="#21150d" stroke-width=".07"/><rect x="'+(p.x+.12)+'" y="'+(p.y+.07)+'" width="'+(p.w-.24)+'" height="'+(p.h*.4)+'" rx=".05" fill="'+['#7a2b2d','#294a69','#59623d'][p.cushion]+'" stroke="#c5a875" stroke-width=".03"/>';
  for(let k=0;k<Math.floor(p.w);k++)o+='<path d="M'+(p.x+.25+k*(p.w-.5)/Math.max(1,Math.floor(p.w)-1))+' '+(p.y+.05)+'v'+(p.h-.1)+'" stroke="#c28d56" stroke-width=".025" opacity=".5"/>';
 });
 g.columns.forEach(c=>o+='<ellipse cx="'+(c.x+.12)+'" cy="'+(c.y+.18)+'" rx=".56" ry=".4" fill="#000" opacity=".28"/><circle cx="'+c.x+'" cy="'+c.y+'" r="'+c.r+'" fill="#8d8581" stroke="#393236" stroke-width=".11"/><circle cx="'+(c.x-.08)+'" cy="'+(c.y-.1)+'" r="'+(c.r*.62)+'" fill="#b9ada0"/><circle cx="'+c.x+'" cy="'+c.y+'" r="'+(c.r*.22)+'" fill="#ded0bb" opacity=".72"/><path d="M'+(c.x-.58)+' '+(c.y-.55)+'h1.16M'+(c.x-.58)+' '+(c.y+.55)+'h1.16" stroke="#5b5150" stroke-width=".08"/>');
 g.windows.forEach(w=>{
  const c=['#9b4e54','#497da0','#b18b46','#64845b'][w.color];
  o+='<rect x="'+w.x+'" y="'+(w.y-.5)+'" width=".5" height="1.15" rx=".18" fill="#28252c" stroke="#d6c4a5" stroke-width=".07"/><rect x="'+(w.x+.08)+'" y="'+(w.y-.42)+'" width=".34" height=".98" rx=".14" fill="'+c+'" opacity=".85"/><path d="M'+(w.x+.25)+' '+(w.y-.4)+'v.96M'+(w.x+.08)+' '+w.y+'h.34" stroke="#ead7b1" stroke-width=".05"/><path d="M'+(w.x+.45)+' '+(w.y-.4)+'L'+(w.x+1.8)+' '+(w.y+2.4)+'L'+(w.x+1.1)+' '+(w.y+2.6)+'Z" fill="url(#shaft)" opacity=".2"/>';
 });
 g.sideAltars.forEach((a,i)=>o+='<rect x="'+(a.x+.1)+'" y="'+(a.y+.15)+'" width="'+a.w+'" height="'+a.h+'" fill="#000" opacity=".25"/><rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height="'+a.h+'" fill="#77727a" stroke="#302b32" stroke-width=".07"/><rect x="'+(a.x+.18)+'" y="'+(a.y+.18)+'" width="'+(a.w-.36)+'" height="'+(a.h-.36)+'" fill="#b6a58d"/><circle cx="'+(a.x+a.w/2)+'" cy="'+(a.y+a.h/2)+'" r=".32" fill="'+(i?'#9c713c':'#557c91')+'" stroke="#e3d2b3" stroke-width=".07"/><path d="M'+(a.x+a.w/2)+' '+(a.y+.3)+'v'+(a.h-.6)+'M'+(a.x+.3)+' '+(a.y+a.h/2)+'h'+(a.w-.6)+'" stroke="#e8d9b9" stroke-width=".055"/>');
 const a=g.altar;
 o+='<rect x="'+(a.x-.12)+'" y="'+(a.y+.18)+'" width="'+(a.w+.24)+'" height="'+(a.h+.18)+'" fill="#000" opacity=".3"/><rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height="'+a.h+'" rx=".07" fill="#8f898b" stroke="#363039" stroke-width=".08"/><rect x="'+(a.x+.16)+'" y="'+(a.y+.12)+'" width="'+(a.w-.32)+'" height=".18" fill="#d7c7ab"/><path d="M'+(a.x+a.w/2)+' '+(a.y+.34)+'v.55M'+(a.x+a.w/2-.3)+' '+(a.y+.62)+'h.6" stroke="#b08c50" stroke-width=".1"/>';
 g.candles.forEach(c=>o+='<circle cx="'+c.x+'" cy="'+c.y+'" r=".3" fill="url(#fire)" opacity=".4"/><rect x="'+(c.x-.07)+'" y="'+(c.y-.06)+'" width=".14" height="'+c.h+'" fill="#d6c6a7" stroke="#665b4c" stroke-width=".025"/><path d="M'+c.x+' '+(c.y-.08)+'q-.14-.2 0-.34q.14 .13 0 .34Z" fill="#ffbd59"/>');
 const m=g.mosaic;
 o+='<circle cx="'+m.x+'" cy="'+m.y+'" r="'+(m.r+.14)+'" fill="#3b3338" stroke="#d4bd94" stroke-width=".1"/><circle cx="'+m.x+'" cy="'+m.y+'" r="'+m.r+'" fill="'+['#7f4240','#425e78','#687342','#826c49'][m.pattern]+'" stroke="#d2b987" stroke-width=".07"/><circle cx="'+m.x+'" cy="'+m.y+'" r="'+(m.r*.66)+'" fill="none" stroke="#e5d2a9" stroke-width=".08"/><path d="M'+m.x+' '+(m.y-m.r)+'L'+(m.x+m.r)+' '+m.y+'L'+m.x+' '+(m.y+m.r)+'L'+(m.x-m.r)+' '+m.y+'Z" fill="none" stroke="#d8c59f" stroke-width=".07"/><circle cx="'+m.x+'" cy="'+m.y+'" r=".22" fill="#f0d69c"/>';
 g.lamps.forEach(l=>o+='<path d="M'+l.x+' '+(l.y+.28)+'v-.7" stroke="#382b20" stroke-width=".1"/><circle cx="'+l.x+'" cy="'+(l.y-.42)+'" r=".12" fill="#ffe2a0"/><circle cx="'+l.x+'" cy="'+(l.y-.42)+'" r=".62" fill="url(#fire)" opacity=".28"/>');
 g.banners.forEach(b=>o+='<path d="M'+b.x+' '+b.y+'v-1.45" stroke="#30241b" stroke-width=".08"/><path d="M'+b.x+' '+(b.y-1.42)+'h.82l-.12 .7l.12 .42h-.82Z" fill="'+['#9a3437','#294b70','#b08a3c'][b.color]+'" stroke="#3a2a20" stroke-width=".05"/>');
 const st=g.steps,e=g.entrance;
 o+='<rect x="'+st.x+'" y="'+st.y+'" width="'+st.w+'" height="'+st.h+'" fill="#6d6662" stroke="#29272a" stroke-width=".1"/><path d="M'+st.x+' '+(st.y+.34)+'h'+st.w+'M'+st.x+' '+(st.y+.7)+'h'+st.w+'" stroke="#bdb09a" stroke-width=".07"/><rect x="'+e.x+'" y="'+e.y+'" width="'+e.w+'" height="'+e.h+'" fill="#2c211b" stroke="#c3a477" stroke-width=".07"/>';
 o+='<g class="fine">';for(let i=0;i<130;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.02,.07).toFixed(3)+'" fill="#e9ddc9" opacity=".45"/>';}o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".22"/>';
 return o;
}
/* ---------- DEMIRCI ATOLYESI ÇIZIMI ---------- */
function rSmithy(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'smithy-render'),b=g.room;
 let o='<rect width="'+W+'" height="'+H+'" fill="#514b43"/>';
 for(let y=0;y<H;y+=1.1)for(let x=0;x<W;x+=1.3)o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h1.15v.92h-1.15z" fill="'+(Math.floor(x+y)%3?'#71685b':'#827969')+'" opacity=".38" stroke="#292725" stroke-width=".035"/>';
 o+='<rect x="'+(b.x+.25)+'" y="'+(b.y+.3)+'" width="'+b.w+'" height="'+b.h+'" fill="#000" opacity=".32"/><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" fill="#5b5750" stroke="#211f1d" stroke-width=".18"/>';
 for(let y=b.y+.25;y<b.y+b.h;y+=.8)for(let x=b.x+.2+(Math.floor(y*2)%2?.35:0);x<b.x+b.w-.2;x+=1.1)o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h.92" stroke="#c2b49a" stroke-width=".04" opacity=".25"/>';
 const f=g.forge,fcx=f.x+f.w/2,fcy=f.y+f.h/2;
 o+='<rect x="'+(f.x-.3)+'" y="'+(f.y-.24)+'" width="'+(f.w+.6)+'" height="'+(f.h+.5)+'" rx=".15" fill="#242326" stroke="#100f11" stroke-width=".12"/><rect x="'+(f.x+.18)+'" y="'+(f.y+.18)+'" width="'+(f.w-.36)+'" height="'+(f.h-.36)+'" fill="#514b48" stroke="#c08b4d" stroke-width=".09"/><rect x="'+(f.x+.55)+'" y="'+(f.y+.5)+'" width="'+(f.w-1.1)+'" height="'+(f.h-1)+'" fill="#171112" stroke="#292022" stroke-width=".07"/><ellipse cx="'+fcx+'" cy="'+fcy+'" rx="'+(f.w*.46)+'" ry="'+(f.h*.4)+'" fill="url(#fire)" opacity=".86"/><path d="M'+(fcx-1)+' '+(fcy+.65)+'Q'+(fcx-1.1)+' '+(fcy-.65)+' '+(fcx-.3)+' '+(fcy-.95)+'Q'+fcx+' '+(fcy-.2)+' '+(fcx+.3)+' '+(fcy-.95)+'Q'+(fcx+1.1)+' '+(fcy-.3)+' '+(fcx+1)+' '+(fcy+.65)+'Z" fill="#ff7922"/><path d="M'+(fcx-.42)+' '+(fcy+.6)+'Q'+(fcx-.35)+' '+(fcy-.08)+' '+fcx+' '+(fcy-.4)+'Q'+(fcx+.4)+' '+(fcy-.05)+' '+(fcx+.42)+' '+(fcy+.6)+'Z" fill="#ffd05c"/>';
 for(let i=0;i<30;i++)o+='<circle cx="'+(fcx+D.r(-1.7,1.7)).toFixed(2)+'" cy="'+(fcy+D.r(-1.2,1.2)).toFixed(2)+'" r="'+D.r(.025,.08).toFixed(3)+'" fill="'+D.p(['#ffd26d','#ff8c32','#fff0a6'])+'" opacity=".85"/>';
 const ch=g.chimney;
 o+='<rect x="'+(ch.x-.14)+'" y="'+(ch.y-.1)+'" width="'+(ch.w+.28)+'" height="'+(ch.h+.2)+'" fill="#282427" stroke="#121114" stroke-width=".07"/><rect x="'+ch.x+'" y="'+ch.y+'" width="'+ch.w+'" height="'+ch.h+'" fill="#514a45"/>';
 for(let i=0;i<5;i++)o+='<path d="M'+(ch.x+.1)+' '+(ch.y+.16+i*.2)+'h'+(ch.w-.2)+'" stroke="#a99b84" stroke-width=".035"/>';
 const wb=g.workbench;
 o+='<rect x="'+(wb.x+.12)+'" y="'+(wb.y+.16)+'" width="'+wb.w+'" height="'+wb.h+'" fill="#000" opacity=".3"/><rect x="'+wb.x+'" y="'+wb.y+'" width="'+wb.w+'" height="'+wb.h+'" fill="#614021" stroke="#24160c" stroke-width=".08"/><rect x="'+(wb.x+.12)+'" y="'+(wb.y+.12)+'" width="'+(wb.w-.24)+'" height="'+(wb.h*.55)+'" fill="#986337" stroke="#3a2514" stroke-width=".05"/>';
 for(let k=0;k<Math.floor(wb.w*1.2);k++)o+='<path d="M'+(wb.x+.2+k*(wb.w-.4)/Math.max(1,Math.floor(wb.w*1.2)-1))+' '+(wb.y+.18)+'v'+(wb.h*.45)+'" stroke="#3c2715" stroke-width=".035"/>';
 g.tools.forEach(t=>{
  if(t.kind==="hammer")o+='<path d="M'+(t.x-.24)+' '+(t.y+.2)+'l.5-.5M'+(t.x-.27)+' '+(t.y-.3)+'l.48.2l-.14.35l-.48-.2Z" stroke="#2b211a" stroke-width=".12" fill="#94704d"/>';
  else if(t.kind==="tongs")o+='<path d="M'+(t.x-.3)+' '+(t.y-.3)+'l.6 .6M'+(t.x+.28)+' '+(t.y-.3)+'l-.6 .6" stroke="#373337" stroke-width=".12" fill="none"/>';
  else o+='<path d="M'+(t.x-.26)+' '+(t.y+.25)+'l.5-.5M'+(t.x-.28)+' '+(t.y-.35)+'h.45v.16h-.45Z" stroke="#302a27" stroke-width=".1" fill="#9b9b98"/>';
 });
 const an=g.anvil;
 o+='<g transform="translate('+an.x+' '+an.y+') rotate('+an.angle+')"><ellipse cx=".1" cy=".3" rx="1" ry=".4" fill="#000" opacity=".3"/><path d="M-.9-.05L-.52-.4L.22-.4L.62-.18L1.05-.1L1.2-.27L1.43-.3L1.5-.05L1.2.14L.44.14L.2.52L-.62.52L-.38.12Z" fill="#5c6064" stroke="#17191c" stroke-width=".11"/><path d="M-.48-.25L.23-.25L.62-.1L1.2-.04" fill="none" stroke="#b8c0c1" stroke-width=".08"/><rect x="-.45" y=".46" width=".8" height=".65" fill="#4c4e50" stroke="#202124" stroke-width=".07"/></g>';
 const wt=g.waterTrough;
 o+='<rect x="'+(wt.x+.1)+'" y="'+(wt.y+.12)+'" width="'+wt.w+'" height="'+wt.h+'" rx=".15" fill="#000" opacity=".28"/><rect x="'+wt.x+'" y="'+wt.y+'" width="'+wt.w+'" height="'+wt.h+'" rx=".13" fill="#57402c" stroke="#1d1915" stroke-width=".08"/><rect x="'+(wt.x+.17)+'" y="'+(wt.y+.16)+'" width="'+(wt.w-.34)+'" height="'+(wt.h-.32)+'" fill="#315e68" stroke="#9a8c70" stroke-width=".05"/><path d="M'+(wt.x+.3)+' '+(wt.y+.48)+'q.8-.25 1.5 0t1.5 0M'+(wt.x+.3)+' '+(wt.y+.9)+'q.8-.2 1.5 0t1.5 0" fill="none" stroke="#b6d0ca" stroke-width=".05"/>';
 g.racks.forEach((r,i)=>{
  o+='<rect x="'+r.x+'" y="'+r.y+'" width="'+r.w+'" height="'+r.h+'" fill="#4a3320" stroke="#1e140d" stroke-width=".07"/><path d="M'+r.x+' '+(r.y+.16)+'h'+r.w+'M'+r.x+' '+(r.y+r.h-.14)+'h'+r.w+'" stroke="#b1844c" stroke-width=".08"/>';
  if(r.kind==="weapons")for(let k=0;k<5;k++){const x=r.x+.35+k*(r.w-.7)/4;o+='<path d="M'+x+' '+(r.y+.22)+'l.07 .55M'+(x-.14)+' '+(r.y+.32)+'h.28" stroke="#bec0bb" stroke-width=".075"/>';}
  else for(let k=0;k<5;k++)o+='<rect x="'+(r.x+.15+k*(r.w-.35)/5)+'" y="'+(r.y+.28)+'" width=".16" height=".4" fill="#77756e"/>';
 });
 g.bars.forEach(b=>o+='<path d="M'+b.x+' '+b.y+'l'+b.len+' .04" stroke="#a7aaa8" stroke-width=".13" stroke-linecap="round"/><path d="M'+b.x+' '+(b.y-.06)+'l'+b.len+' .04" stroke="#e0ded2" stroke-width=".025"/>');
 g.wood.forEach(w=>o+='<path d="M'+w.x+' '+w.y+'l'+w.len+' .12M'+(w.x+.12)+' '+(w.y+.22)+'l'+w.len+' .12" stroke="#8c5c2c" stroke-width=".17" stroke-linecap="round"/>');
 g.coal.forEach(c=>o+='<path d="M'+(c.x-c.r)+' '+c.y+'l'+(c.r*.55)+' '+(-c.r)+'l'+(c.r*1.5)+' .06l'+(-c.r*.4)+' '+c.r+'Z" fill="#211f20" stroke="#080809" stroke-width=".03"/>');
 const be=g.bellows,q=g.quenchBucket;
 o+='<rect x="'+be.x+'" y="'+be.y+'" width="'+be.w+'" height="'+be.h+'" rx=".1" fill="#744329" stroke="#2b1b12" stroke-width=".06"/><path d="M'+(be.x+.16)+' '+(be.y+.14)+'L'+(be.x+be.w-.16)+' '+(be.y+be.h*.5)+'L'+(be.x+.16)+' '+(be.y+be.h-.14)+'Z" fill="#b06c3a" stroke="#3b2114" stroke-width=".05"/><path d="M'+(be.x+be.w-.16)+' '+(be.y+be.h*.5)+'h.7" stroke="#49413b" stroke-width=".1"/><circle cx="'+q.x+'" cy="'+q.y+'" r="'+q.r+'" fill="#57402b" stroke="#1e1711" stroke-width=".07"/><circle cx="'+q.x+'" cy="'+q.y+'" r="'+(q.r*.72)+'" fill="#315e68"/><path d="M'+(q.x-.24)+' '+q.y+'q.24-.18.48 0" stroke="#cee5de" stroke-width=".05" fill="none"/>';
 g.windows.forEach(w=>o+='<rect x="'+w.x+'" y="'+(w.y-.55)+'" width=".42" height="1.1" fill="#24282b" stroke="#b8aa8e" stroke-width=".06"/><rect x="'+(w.x+.06)+'" y="'+(w.y-.46)+'" width=".3" height=".92" fill="#8ab3b7" opacity=".7"/><path d="M'+(w.x+.21)+' '+(w.y-.45)+'v.9" stroke="#e0d2b4" stroke-width=".05"/>');
 o+='<rect x="'+g.door.x+'" y="'+g.door.y+'" width="'+g.door.w+'" height="'+g.door.h+'" fill="#322216" stroke="#c29a64" stroke-width=".08"/><path d="M'+(g.door.x+g.door.w/2)+' '+g.door.y+'v'+g.door.h+'" stroke="#98663a" stroke-width=".06"/><g class="fine">';
 for(let i=0;i<110;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.02,.07).toFixed(3)+'" fill="'+D.p(['#e0d4bb','#3c3329','#a39a87'])+'" opacity=".5"/>';}
 o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".2"/>';return o;
}
/* ---------- MEZARLIK ÇIZIMI ---------- */
function rCemetery(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'cemetery-render');
 let o='<rect width="'+W+'" height="'+H+'" fill="#39442f"/>';
 for(let i=0;i<230;i++){const x=D.r(0,W),y=D.r(0,H);o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'l'+D.r(-.18,.18).toFixed(2)+' '+D.r(.06,.25).toFixed(2)+'" stroke="'+D.p(['#65734b','#283b2e','#8a8156','#303b2c'])+'" stroke-width=".05" opacity=".6"/>';}
 const p=smooth(g.path);o+='<path d="'+p+'" fill="none" stroke="#342f2a" stroke-width="3.1" stroke-linecap="round"/><path d="'+p+'" fill="none" stroke="#8e826b" stroke-width="2.3" stroke-linecap="round"/><path class="fine" d="'+p+'" fill="none" stroke="#c1b394" stroke-width=".08" stroke-dasharray=".3 .55"/>';
 g.graves.forEach(v=>{
  const stone=['#777c7b','#8a8375','#6b7174','#a29b8c'][v.stone];
  o+='<ellipse cx="'+(v.x+.15)+'" cy="'+(v.y+v.h*.65)+'" rx="'+(v.w*.8)+'" ry="'+(v.h*.65)+'" fill="#000" opacity=".25"/><g transform="translate('+v.x+' '+v.y+') rotate('+v.tilt+')"><rect x="'+(-v.w*.5)+'" y="'+(-v.h*.3)+'" width="'+v.w+'" height="'+(v.h*.8)+'" rx=".1" fill="'+stone+'" stroke="#343638" stroke-width=".07"/><rect x="'+(-v.w*.38)+'" y="'+(-v.h*.22)+'" width="'+(v.w*.76)+'" height="'+(v.h*.58)+'" rx=".07" fill="#b1aa99" opacity=".18"/><path d="M'+(-v.w*.32)+' '+(-v.h*.1)+'h'+(v.w*.64)+'M'+(-v.w*.25)+' '+(v.h*.05)+'h'+(v.w*.5)+'" stroke="#d0c9b8" stroke-width=".035" opacity=".6"/>';
  if(v.cross)o+='<path d="M0 '+(-v.h*.62)+'v'+(v.h*.44)+'M'+(-v.w*.22)+' '+(-v.h*.48)+'h'+(v.w*.44)+'" stroke="#d4c9ae" stroke-width=".13" stroke-linecap="round"/>';
  else o+='<path d="M0 '+(-v.h*.57)+'q-.35-.36 0-.58q.35.22 0 .58Z" fill="#d9cfb8" opacity=".55"/>';
  o+='</g>';
  if(v.flowers)o+='<circle cx="'+(v.x-.2)+'" cy="'+(v.y+v.h*.8)+'" r=".09" fill="#c35d75"/><circle cx="'+(v.x+.05)+'" cy="'+(v.y+v.h*.86)+'" r=".1" fill="#e4c66a"/><circle cx="'+(v.x+.26)+'" cy="'+(v.y+v.h*.8)+'" r=".08" fill="#d6d6cb"/>';
 });
 g.mausoleums.forEach(m=>{
  o+='<rect x="'+(m.x+.16)+'" y="'+(m.y+.24)+'" width="'+m.w+'" height="'+m.h+'" fill="#000" opacity=".32"/><rect x="'+m.x+'" y="'+m.y+'" width="'+m.w+'" height="'+m.h+'" fill="#8c877e" stroke="#292a2b" stroke-width=".11"/><rect x="'+(m.x+.32)+'" y="'+(m.y+.32)+'" width="'+(m.w-.64)+'" height="'+(m.h-.64)+'" fill="#b7ad9b" stroke="#4b4744" stroke-width=".07"/><path d="M'+(m.x+.2)+' '+(m.y+.36)+'L'+(m.x+m.w/2)+' '+(m.y-.7)+'L'+(m.x+m.w-.2)+' '+(m.y+.36)+'Z" fill="#77736f" stroke="#343238" stroke-width=".08"/>';
  for(let i=0;i<3;i++){const x=m.x+.65+i*(m.w-1.3)/2;o+='<rect x="'+x+'" y="'+(m.y+.58)+'" width=".26" height="'+(m.h-1.35)+'" fill="#77716a" stroke="#3e3a39" stroke-width=".05"/><path d="M'+(x-.1)+' '+(m.y+.58)+'h.46M'+(x-.1)+' '+(m.y+m.h-.78)+'h.46" stroke="#d2c5ad" stroke-width=".06"/>';}
  o+='<rect x="'+(m.x+m.w*.38)+'" y="'+(m.y+m.h*.5)+'" width="'+(m.w*.24)+'" height="'+(m.h*.48)+'" rx=".35" fill="#252327" stroke="#4e4948" stroke-width=".07"/><circle cx="'+(m.x+m.w/2)+'" cy="'+(m.y+m.h*.62)+'" r=".055" fill="#c3a16b"/>';
 });
 const cr=g.crypt;o+='<rect x="'+(cr.x-.12)+'" y="'+(cr.y-.1)+'" width="'+(cr.w+.24)+'" height="'+(cr.h+.2)+'" fill="#000" opacity=".26"/><rect x="'+cr.x+'" y="'+cr.y+'" width="'+cr.w+'" height="'+cr.h+'" fill="#6e6964" stroke="#272629" stroke-width=".07"/><rect x="'+(cr.x+.25)+'" y="'+(cr.y+.1)+'" width="'+(cr.w-.5)+'" height="'+(cr.h-.1)+'" fill="#211e21"/><path d="M'+(cr.x+.28)+' '+(cr.y+.16)+'Q'+(cr.x+cr.w/2)+' '+(cr.y-.7)+' '+(cr.x+cr.w-.28)+' '+(cr.y+.16)+'" fill="none" stroke="#a49a87" stroke-width=".07"/>';
 g.statues.forEach(st=>o+='<rect x="'+(st.x-.6)+'" y="'+(st.y+.52)+'" width="1.2" height=".46" fill="#77756e" stroke="#343330" stroke-width=".05"/><rect x="'+(st.x-.46)+'" y="'+(st.y+.16)+'" width=".92" height=".36" fill="#979184" stroke="#45423c" stroke-width=".05"/><circle cx="'+st.x+'" cy="'+(st.y-.34)+'" r=".32" fill="#989286" stroke="#45413c" stroke-width=".06"/><path d="M'+st.x+' '+(st.y-.02)+'l-.43 .52l.86 0Z" fill="#8a857a" stroke="#403c38" stroke-width=".05"/>');
 g.trees.forEach((t,i)=>o+=t.k?pine(s,t,i):oak(s,t,i));
 g.shrubs.forEach(b=>o+='<circle cx="'+b.x+'" cy="'+b.y+'" r="'+b.r+'" fill="#243c2a"/><circle cx="'+(b.x-.12)+'" cy="'+(b.y-.12)+'" r="'+(b.r*.58)+'" fill="#46653b"/>');
 g.flowers.forEach(f=>{const c=['#c45e72','#e3c76b','#d7d9d1'][f.color];for(let k=0;k<5;k++){const a=k*1.2566;o+='<circle cx="'+(f.x+Math.cos(a)*.11)+'" cy="'+(f.y+Math.sin(a)*.11)+'" r=".06" fill="'+c+'"/>';}o+='<circle cx="'+f.x+'" cy="'+f.y+'" r=".04" fill="#9a7139"/>';});
 g.lamps.forEach(l=>o+='<path d="M'+l.x+' '+(l.y+.35)+'v-1.1" stroke="#29251f" stroke-width=".11"/><path d="M'+(l.x-.2)+' '+(l.y-.8)+'h.4l-.06 .4h-.28Z" fill="#40301d" stroke="#1b1711" stroke-width=".04"/><circle cx="'+l.x+'" cy="'+(l.y-.62)+'" r=".1" fill="#ffe19a"/><circle cx="'+l.x+'" cy="'+(l.y-.62)+'" r=".5" fill="url(#fire)" opacity=".25"/>');
 g.walls.forEach(w=>o+='<path d="M'+w[0]+' '+w[1]+'L'+w[2]+' '+w[3]+'" stroke="#343431" stroke-width=".4" fill="none"/><path d="M'+w[0]+' '+(w[1]-.07)+'L'+w[2]+' '+(w[3]-.07)+'" stroke="#a69d89" stroke-width=".13" fill="none"/>');
 const gate=g.gate;o+='<rect x="'+gate.x+'" y="'+gate.y+'" width="'+gate.w+'" height="'+gate.h+'" fill="#4a3320" stroke="#1f1710" stroke-width=".08"/><path d="M'+(gate.x+.22)+' '+(gate.y+.1)+'v'+(gate.h-.18)+'M'+(gate.x+gate.w-.22)+' '+(gate.y+.1)+'v'+(gate.h-.18)+'" stroke="#c09052" stroke-width=".055"/><path d="M'+gate.x+' '+(gate.y+.16)+'h'+gate.w+'" stroke="#24170e" stroke-width=".07"/>';
 o+='<g class="fine">';for(let i=0;i<90;i++){const x=D.r(0,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.02,.07).toFixed(3)+'" fill="#b3a98f" opacity=".5"/>';}o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".2"/>';return o;
}
/* ---------- LIMAN ÇIZIMI ---------- */
function rHarbor(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'harbor-render'),water=g.water;
 let o='<rect width="'+W+'" height="'+H+'" fill="#7c7665"/><rect x="'+water.x+'" y="'+water.y+'" width="'+water.w+'" height="'+water.h+'" fill="#244d5c"/>';
 for(let i=0;i<180;i++){const x=D.r(.2,water.w-.2),y=D.r(.2,H-.2),len=D.r(.25,1.8);o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'q'+(len*.35).toFixed(2)+' -.12 '+len.toFixed(2)+' 0" stroke="'+D.p(['#8ab8b6','#4d8590','#173b4b','#b3c7b8'])+'" stroke-width="'+D.r(.025,.07).toFixed(3)+'" opacity="'+D.r(.18,.48).toFixed(2)+'" fill="none"/>';}
 const sh=smooth(g.shoreline);o+='<path d="'+sh+'" fill="none" stroke="#d1c4a4" stroke-width=".3"/><rect x="'+g.quay.x+'" y="'+g.quay.y+'" width="'+g.quay.w+'" height="'+g.quay.h+'" fill="#777064" stroke="#302c28" stroke-width=".12"/>';
 for(let y=.3;y<H;y+=.7)for(let x=g.quay.x+.08;x<g.quay.x+g.quay.w-.08;x+=.52)o+='<path d="M'+x.toFixed(2)+' '+y.toFixed(2)+'h.4v.5h-.4z" fill="#c6b89a" opacity=".26"/>';
 g.docks.forEach(d=>{
  o+='<rect x="'+(d.x+.1)+'" y="'+(d.y+.14)+'" width="'+d.w+'" height="'+d.h+'" fill="#000" opacity=".3"/><rect x="'+d.x+'" y="'+d.y+'" width="'+d.w+'" height="'+d.h+'" fill="url(#plank)" stroke="#2c2118" stroke-width=".09"/>';
  for(let x=d.x+.18;x<d.x+d.w-.1;x+=.52)o+='<path d="M'+x.toFixed(2)+' '+d.y+'v'+d.h+'" stroke="#4c311b" stroke-width=".05" opacity=".7"/>';
  for(let x=d.x+.4;x<d.x+d.w-.2;x+=1.05)o+='<circle cx="'+x.toFixed(2)+'" cy="'+(d.y-.07)+'" r=".13" fill="#51361e" stroke="#1e170f" stroke-width=".03"/><circle cx="'+x.toFixed(2)+'" cy="'+(d.y+d.h+.07)+'" r=".13" fill="#51361e" stroke="#1e170f" stroke-width=".03"/>';
 });
 g.vessels.forEach(v=>{
  const x=v.x,y=v.y,w=v.w,h=v.h,colors=['#a33e31','#315b79','#b18b3d','#526b48'];
  o+='<path d="M'+x+' '+(y+h*.2)+'Q'+(x+w*.12)+' '+(y+h*1.05)+' '+(x+w*.5)+' '+(y+h*.92)+'Q'+(x+w*.88)+' '+(y+h*1.05)+' '+(x+w)+' '+(y+h*.2)+'Z" fill="#1b2227" stroke="#070c10" stroke-width=".11"/><path d="M'+(x+.3)+' '+(y+h*.28)+'Q'+(x+w*.5)+' '+(y+h*.58)+' '+(x+w-.3)+' '+(y+h*.28)+'" fill="none" stroke="#986b3c" stroke-width=".1"/>';
  for(let k=1;k<6;k++)o+='<path d="M'+(x+w*k/6)+' '+(y+h*.36)+'v'+(h*.4)+'" stroke="#8f6139" stroke-width=".05" opacity=".8"/>';
  const mast=x+w*.55;o+='<path d="M'+mast+' '+(y+h*.18)+'v-'+(h*2)+'" stroke="#392b1c" stroke-width=".12"/><path d="M'+(mast-.07)+' '+(y-h*1.8)+'Q'+(mast-w*.2)+' '+(y-h*.8)+' '+(mast-.07)+' '+(y+h*.04)+'Z" fill="'+colors[v.sail]+'" stroke="#ead8b5" stroke-width=".05"/><path d="M'+(mast+.09)+' '+(y-h*1.65)+'Q'+(mast+w*.16)+' '+(y-h*.8)+' '+(mast+.09)+' '+(y+h*.03)+'Z" fill="#e0d2b4" stroke="#806b4c" stroke-width=".045"/><path d="M'+(mast-w*.18)+' '+(y-h*.78)+'h'+(w*.36)+'" stroke="#4b3926" stroke-width=".055"/><circle cx="'+mast+'" cy="'+(y-h*1.98)+'" r=".07" fill="#a98b55"/>';
 });
 o+=districtBuildingSvg(D,g.warehouse,0)+districtBuildingSvg(D,g.fishMarket,1);
 g.crates.forEach((c,i)=>o+='<rect x="'+(c.x+.08)+'" y="'+(c.y+.1)+'" width=".7" height=".7" fill="#000" opacity=".22"/><rect x="'+c.x+'" y="'+c.y+'" width=".7" height=".7" fill="'+(i%2?'#86552d':'#9a6939')+'" stroke="#302014" stroke-width=".055"/><path d="M'+(c.x+.07)+' '+(c.y+.07)+'l.56 .56M'+(c.x+.63)+' '+(c.y+.07)+'l-.56 .56" stroke="#d0a36a" stroke-width=".045"/>');
 g.barrels.forEach(b=>o+='<ellipse cx="'+(b.x+.07)+'" cy="'+(b.y+.1)+'" rx=".36" ry=".42" fill="#000" opacity=".22"/><ellipse cx="'+b.x+'" cy="'+b.y+'" rx=".32" ry=".4" fill="#7c4c26" stroke="#2d1b10" stroke-width=".055"/><path d="M'+(b.x-.27)+' '+(b.y-.17)+'h.54M'+(b.x-.28)+' '+(b.y+.17)+'h.56" stroke="#c29657" stroke-width=".055"/>');
 const c=g.crane;o+='<path d="M'+c.x+' '+(c.y+c.h/2)+'v-'+c.h+'M'+(c.x-.1)+' '+(c.y+c.h/2)+'h.2M'+(c.x-.1)+' '+(c.y-.2)+'h'+c.arm+'" stroke="#392919" stroke-width=".18" fill="none"/><path d="M'+(c.x+.08)+' '+(c.y-.16)+'v'+(c.h*.48)+'q0 .32 .28 .32" stroke="#292522" stroke-width=".05" fill="none"/>';
 g.bollards.forEach(b=>o+='<ellipse cx="'+b.x+'" cy="'+(b.y+.07)+'" rx=".2" ry=".13" fill="#000" opacity=".25"/><rect x="'+(b.x-.12)+'" y="'+(b.y-.22)+'" width=".24" height=".35" rx=".06" fill="#4b3b2a" stroke="#1f1912" stroke-width=".035"/><ellipse cx="'+b.x+'" cy="'+(b.y-.22)+'" rx=".12" ry=".06" fill="#a58a5c"/>');
 g.lamps.forEach(l=>o+='<path d="M'+l.x+' '+(l.y+.28)+'v-.76" stroke="#302417" stroke-width=".09"/><rect x="'+(l.x-.12)+'" y="'+(l.y-.54)+'" width=".24" height=".2" fill="#47321f" stroke="#1d160e" stroke-width=".035"/><circle cx="'+l.x+'" cy="'+(l.y-.44)+'" r=".07" fill="#ffe0a0"/><circle cx="'+l.x+'" cy="'+(l.y-.44)+'" r=".34" fill="url(#fire)" opacity=".24"/>');
 o+='<g class="fine">';for(let i=0;i<150;i++){const x=D.r(g.quay.x,W),y=D.r(0,H);o+='<circle cx="'+x.toFixed(2)+'" cy="'+y.toFixed(2)+'" r="'+D.r(.02,.06).toFixed(3)+'" fill="'+D.p(['#e0d4bb','#3c3329','#a39a87'])+'" opacity=".42"/>';}o+='</g><rect width="'+W+'" height="'+H+'" filter="url(#grain)" opacity=".18"/>';return o;
}

/* ---------- GENEL API ---------- */

function safeScatter(r,count,W,H,radius,blocked,minGap=1,margin=1){
 const out=[];
 for(let tries=0;out.length<count&&tries<count*100;tries++){
  const p={x:r.r(margin+radius,W-margin-radius),y:r.r(margin+radius,H-margin-radius)};
  if(blocked&&blocked(p))continue;
  if(out.some(q=>Math.hypot(q.x-p.x,q.y-p.y)<radius*2+minGap))continue;
  out.push(p);
 }
 return out;
}
const rectContainsPoint=(b,p,pad=0)=>p.x>=b.x-pad&&p.x<=b.x+b.w+pad&&p.y>=b.y-pad&&p.y<=b.y+b.h+pad;
const ellipseContainsPoint=(e,p,pad=0)=>((p.x-e.x)/(e.rx+pad))**2+((p.y-e.y)/(e.ry+pad))**2<=1;
const boxOverlap=(a,b,p=0)=>a.x-p<b.x+b.w&&a.x+a.w+p>b.x&&a.y-p<b.y+b.h&&a.y+a.h+p>b.y;
const pointBox=(p,r)=>({x:p.x-r,y:p.y-r,w:r*2,h:r*2});
const rectCenter=b=>({x:b.x+b.w/2,y:b.y+b.h/2});
const pathNear=(paths,p,d)=>paths.some(path=>scenePathDistance(path,p.x,p.y)<d);
const pathSamples=(path,step=.45)=>{const out=[];for(let i=1;i<path.length;i++){const a=path[i-1],b=path[i],n=Math.max(1,Math.ceil(Math.hypot(b.x-a.x,b.y-a.y)/step));for(let k=0;k<=n;k++){const t=k/n;out.push({x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t});}}return out;};
const pathsNear=(a,b,d)=>pathSamples(a).some(p=>scenePathDistance(b,p.x,p.y)<d);

function pathOutsideBoxes(points,boxes,pad=.12){
 const visible=[];
 for(let i=1;i<points.length;i++){
  const a=points[i-1],b=points[i],dx=b.x-a.x,dy=b.y-a.y,ts=[0,1];
  for(const box of boxes){
   const x1=box.x-pad,x2=box.x+box.w+pad,y1=box.y-pad,y2=box.y+box.h+pad;
   if(Math.abs(dx)>1e-9){ts.push((x1-a.x)/dx,(x2-a.x)/dx);}
   if(Math.abs(dy)>1e-9){ts.push((y1-a.y)/dy,(y2-a.y)/dy);}
  }
  const cuts=[...new Set(ts.filter(t=>t>=0&&t<=1).map(t=>Math.round(t*1e8)/1e8))].sort((x,y)=>x-y);
  for(let j=1;j<cuts.length;j++){
   const t0=cuts[j-1],t1=cuts[j],tm=(t0+t1)/2,p={x:a.x+dx*tm,y:a.y+dy*tm};
   if(boxes.some(box=>rectContainsPoint(box,p,pad)))continue;
   const p0={x:a.x+dx*t0,y:a.y+dy*t0},p1={x:a.x+dx*t1,y:a.y+dy*t1};
   if(Math.hypot(p1.x-p0.x,p1.y-p0.y)>.08)visible.push([p0,p1]);
  }
 }
 return visible;
}

const ellipseOverlap=(a,b,p=0)=>Math.hypot((a.x-b.x)/(a.rx+b.rx+p),(a.y-b.y)/(a.ry+b.ry+p))<1;
function refineExtendedGeometry(type,g,W,H,seed){
 const r=RNG(type+'|'+seed+'|layout-1.7'),cx=W/2,cy=H/2;
 if(type==='kale'){
  const wall={x:4.6,y:3.6,w:W-9.2,h:H-7.2},gateW=3.2;
  g.wall=wall;g.moat={x:1.35,y:1.2,w:W-2.7,h:H-2.4};
  g.gate={x:cx-gateW/2,y:wall.y+wall.h-.38,w:gateW,h:1.65};
  const gatehouseW=Math.min(4.4,W*.18);g.gatehouse={x:cx-gatehouseW/2,y:wall.y+wall.h-2.1,w:gatehouseW,h:2.0};
  g.keep={x:cx-W*.11+r.r(-.12,.12),y:wall.y+.8,w:W*.22,h:H*.15};
  g.courtyard={x:wall.x+1,y:wall.y+1,w:wall.w-2,h:wall.h-2};
  g.barracks={x:wall.x+1.6+r.r(-.08,.08),y:wall.y+wall.h*.40,w:W*.18,h:H*.11};
  g.stables={x:wall.x+wall.w-W*.18-1.6+r.r(-.08,.08),y:wall.y+wall.h*.40,w:W*.18,h:H*.11};
  g.trainingYard={x:cx-W*.11,y:wall.y+wall.h*.62,w:W*.22,h:H*.09};
  g.well={x:cx,y:wall.y+wall.h*.56,r:.34};
  g.bridge={x:cx-.82,y:wall.y+wall.h-.02,w:1.64,h:g.moat.y+g.moat.h-(wall.y+wall.h)+.04};
  g.towers=[{x:wall.x,y:wall.y,r:1.22,kind:'round'},{x:wall.x+wall.w,y:wall.y,r:1.22,kind:'round'},{x:wall.x,y:wall.y+wall.h,r:1.22,kind:'round'},{x:wall.x+wall.w,y:wall.y+wall.h,r:1.22,kind:'round'}];
  g.walls=[[wall.x,wall.y,wall.x+wall.w,wall.y],[wall.x,wall.y,wall.x,wall.y+wall.h],[wall.x+wall.w,wall.y,wall.x+wall.w,wall.y+wall.h],[wall.x,wall.y+wall.h,cx-gateW/2,wall.y+wall.h],[cx+gateW/2,wall.y+wall.h,wall.x+wall.w,wall.y+wall.h]];
  g.keep.x+=r.r(-.18,.18);g.barracks.x+=r.r(-.16,.16);g.stables.x+=r.r(-.16,.16);g.flags=g.towers.map((t,i)=>({x:t.x,y:t.y-1.02,color:r.i(0,3)}));
  g.siegeEngines=[{x:wall.x+wall.w*.21,y:wall.y-1.0,kind:'ballista'},{x:wall.x+wall.w*.50,y:wall.y-1.15,kind:'ballista'},{x:wall.x+wall.w*.79,y:wall.y-1.0,kind:'trebuchet'}];
  g.armory={x:wall.x+1.6,y:wall.y+wall.h*.62,w:W*.12,h:H*.09};
 }
 if(type==='maden'){
  g.chambers=[
   {x:W*.19,y:H*.23,rx:W*.075,ry:H*.085,kind:'ore'},
   {x:W*.68,y:H*.22,rx:W*.085,ry:H*.085,kind:'workshop'},
   {x:W*.81,y:H*.55,rx:W*.075,ry:H*.09,kind:'crystal'},
   {x:W*.49,y:H*.78,rx:W*.14,ry:H*.105,kind:'underground-lake'},
   {x:W*.18,y:H*.68,rx:W*.07,ry:H*.08,kind:'abandoned'}
  ];
  g.chambers.forEach(c=>{c.x+=r.r(-.12,.12);c.y+=r.r(-.10,.10)});
  const c=g.chambers;
  g.tunnels=[
   [{x:.5,y:H*.49},{x:W*.08,y:H*.43},{x:W*.14,y:H*.31},{x:c[0].x,y:c[0].y}],
   [{x:c[0].x+c[0].rx,y:c[0].y},{x:W*.40,y:H*.25},{x:W*.55,y:H*.22},{x:c[1].x-c[1].rx,y:c[1].y}],
   [{x:c[1].x,y:c[1].y+c[1].ry},{x:W*.73,y:H*.39},{x:W*.77,y:H*.47},{x:c[2].x,y:c[2].y-c[2].ry}],
   [{x:c[2].x-c[2].rx,y:c[2].y},{x:W*.66,y:H*.68},{x:W*.57,y:H*.76},{x:c[3].x+c[3].rx,y:c[3].y}],
   [{x:c[3].x-c[3].rx,y:c[3].y},{x:W*.33,y:H*.79},{x:W*.25,y:H*.74},{x:c[4].x,y:c[4].y}]
  ];
  g.tracks=[g.tunnels[0].slice(0,3),g.tunnels[1].slice(),g.tunnels[4].slice(1)];
  g.supportFrames=[];
  for(let i=1;i<=5;i++){const t=i/6,a=g.tunnels[0][1],b=g.tunnels[0][2];g.supportFrames.push({x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t,angle:0});}
  for(let i=1;i<=5;i++){const t=i/6,a=g.tunnels[1][1],b=g.tunnels[1][2];g.supportFrames.push({x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t,angle:90});}
  g.carts=[{x:W*.42,y:H*.255,ore:2,rotation:0},{x:W*.70,y:H*.39,ore:1,rotation:90}];
  g.oreVeins=Array.from({length:20},(_,i)=>{const row=Math.floor(i/5),col=i%5;return{x:c[0].x+(col-2)*c[0].rx*.31,y:c[0].y+(row-1.5)*c[0].ry*.31,r:.085+(i%3)*.012,kind:i%3};});
  const crystalOffsets=[[-.78,-.48],[0,-.72],[.78,-.43],[-.72,.42],[.08,.66],[.76,.38]];
  g.crystals=crystalOffsets.map((p,i)=>({x:c[2].x+p[0],y:c[2].y+p[1],h:.42+(i%3)*.12,c:i%3}));
  g.shafts=[{x:c[1].x+c[1].rx*.52,y:c[1].y-c[1].ry*.42,r:.72,kind:'lift'},{x:c[4].x-c[4].rx*.35,y:c[4].y,r:.58,kind:'vent'}];
  g.pools=[{x:c[3].x,y:c[3].y,rx:c[3].rx*.62,ry:c[3].ry*.58,kind:'main-lake'}];
  g.props=[{x:c[1].x-c[1].rx*.46,y:c[1].y+c[1].ry*.42,kind:'crane'},{x:c[0].x+c[0].rx*.38,y:c[0].y-c[0].ry*.30,kind:'ore-pile'},{x:c[4].x,y:c[4].y+c[4].ry*.34,kind:'broken-cart'}];
  // Kaya çıkıntıları ana galeri, cevher damarları ve taşıma araçlarının üzerinde oluşmaz.
  g.outcrops=[];
  for(let ci=0;ci<c.length;ci++){
   const chamber=c[ci];if(chamber.kind==='underground-lake')continue;
   for(let j=0;j<12;j++){
    const a=j*Math.PI/6+r.r(-.025,.025),rockRadius=.15+(j%3)*.04;
    const candidate={x:chamber.x+Math.cos(a)*chamber.rx*.79,y:chamber.y+Math.sin(a)*chamber.ry*.78,r:rockRadius,chamber:chamber.kind};
    const blockedPath=g.tunnels.some(path=>scenePathDistance(path,candidate.x,candidate.y)<candidate.r+.72);
    const blockedOre=g.oreVeins.some(v=>Math.hypot(v.x-candidate.x,v.y-candidate.y)<v.r+candidate.r+.22);
    const blockedCrystal=g.crystals.some(v=>Math.hypot(v.x-candidate.x,v.y-candidate.y)<candidate.r+.68);
    const blockedProp=g.props.some(v=>Math.hypot(v.x-candidate.x,v.y-candidate.y)<candidate.r+.92);
    const blockedShaft=g.shafts.some(v=>Math.hypot(v.x-candidate.x,v.y-candidate.y)<v.r+candidate.r+.12);
    const blockedOther=g.outcrops.some(v=>Math.hypot(v.x-candidate.x,v.y-candidate.y)<v.r+candidate.r+.20);
    if(!blockedPath&&!blockedOre&&!blockedCrystal&&!blockedProp&&!blockedShaft&&!blockedOther&&ellipseContainsPoint(chamber,candidate,.08))g.outcrops.push(candidate);
   }
  }
 }
 if(type==='kanalizasyon'){
  const my=H*.51,mx=W*.52;
  g.channels=[
   {points:[{x:.2,y:my},{x:W*.17,y:H*.48},{x:W*.36,y:H*.53},{x:mx,y:my},{x:W*.73,y:H*.47},{x:W-.2,y:H*.5}],w:2.45},
   {points:[{x:mx,y:.4},{x:mx,y:H*.34},{x:mx,y:my},{x:W*.58,y:H*.68},{x:W*.58,y:H-.4}],w:1.8}
  ];
  g.walkways=[
   {x:1.2,y:H*.11,w:W*.36,h:H*.105},{x:W*.62,y:H*.11,w:W*.36,h:H*.105},
   {x:1.2,y:H*.785,w:W*.35,h:H*.10},{x:W*.63,y:H*.785,w:W*.35,h:H*.10},
   {x:1.1,y:H*.31,w:2.45,h:H*.34},{x:W-3.55,y:H*.31,w:2.45,h:H*.34}
  ];
  g.chambers=[{x:W*.18,y:my,r:1.55,kind:'catch-basin'},{x:mx,y:my,r:1.95,kind:'junction'},{x:W*.82,y:my,r:1.5,kind:'sluice'}];
  g.bridges=[{x:W*.36,y:my-.42,w:2.45,h:.84},{x:W*.69,y:my-.40,w:2.45,h:.8},{x:mx-.4,y:H*.65,w:.8,h:1.75}];
  g.grates=[{x:W*.14,y:H*.14,w:.78},{x:W*.37,y:H*.14,w:.78},{x:W*.68,y:H*.14,w:.78},{x:W*.86,y:H*.81,w:.78},{x:W*.29,y:H*.81,w:.78}];
  g.pipes=[{x:W*.055,y:H*.245,len:W*.20,side:'left'},{x:W*.745,y:H*.245,len:W*.18,side:'right'},{x:W*.055,y:H*.72,len:W*.18,side:'left'},{x:W*.76,y:H*.72,len:W*.17,side:'right'}];
  g.gates=[{x:W*.425,y:my-.52,w:1.0,h:1.04,open:false},{x:W*.755,y:my-.5,w:1.0,h:1.0,open:true}];
  g.ladders=[{x:W*.12,y:H*.16,h:2.35},{x:W*.9,y:H*.78,h:2.35}];
  const channelPaths=g.channels.map(c=>c.points),walkPaths=g.walkways.map(w=>[{x:w.x,y:w.y+w.h/2},{x:w.x+w.w,y:w.y+w.h/2}]);
  g.debris=safeScatter(r,12,W,H,.14,p=>pathNear(channelPaths,p,.72)||g.walkways.some(w=>rectContainsPoint(w,p,.12))||g.bridges.some(b=>rectContainsPoint(b,p,.12))||g.chambers.some(c=>Math.hypot(c.x-p.x,c.y-p.y)<c.r+.35),.34,.75).map((p,i)=>({x:p.x,y:p.y,kind:i%4}));
  g.vents=[{x:W*.13,y:H*.075,r:.32},{x:W*.38,y:H*.075,r:.32},{x:W*.65,y:H*.075,r:.32},{x:W*.88,y:H*.075,r:.32}];
  g.pumpStations=[{x:W*.12,y:H*.59,r:.58},{x:W*.89,y:H*.42,r:.56}];
 }
 if(type==='buyucu_kulesi'){
  const outer=Math.min(W*.39,H*.43),inner=outer*.78;
  g.cx=cx;g.cy=cy;g.outerR=outer;g.innerR=inner;
  g.rooms=[
   {x:cx-outer*.92+r.r(-.12,.12),y:cy-outer*.78,w:outer*.70,h:outer*.46,kind:'library'},
   {x:cx+outer*.22+r.r(-.12,.12),y:cy-outer*.78,w:outer*.70,h:outer*.46,kind:'laboratory'},
   {x:cx-outer*.92+r.r(-.12,.12),y:cy+outer*.32,w:outer*.70,h:outer*.46,kind:'study'},
   {x:cx+outer*.22+r.r(-.12,.12),y:cy+outer*.32,w:outer*.70,h:outer*.46,kind:'storage'}
  ];
  g.walls=[[cx,cy-outer*.76,cx,cy-outer*.25],[cx,cy+outer*.25,cx,cy+outer*.76],[cx-outer*.72,cy,cx-outer*.24,cy],[cx+outer*.24,cy,cx+outer*.72,cy]];
  g.shelves=g.rooms.map((q,i)=>({x:q.x+.16,y:i<2?q.y+.20:q.y+q.h-.58,w:q.w*.70,h:.38,kind:i===1?'vials':'books'}));
  g.desks=g.rooms.map((q,i)=>({x:q.x+q.w*.43,y:q.y+q.h*.58,w:Math.min(1.55,q.w*.38),h:.78,kind:i===1?'alchemy':'writing'}));
  g.crystals=[{x:cx,y:cy-outer*.55,r:.26,c:0},{x:cx-outer*.60,y:cy,r:.26,c:1},{x:cx+outer*.60,y:cy,r:.26,c:2},{x:cx,y:cy+outer*.55,r:.26,c:3}];
  g.runes=Array.from({length:16},(_,i)=>({a:i*Math.PI/8,r:inner*.53,glow:i%3}));
  g.windows=Array.from({length:8},(_,i)=>({a:i*Math.PI/4,r:outer*.91}));
  g.portal={x:cx,y:cy,r:1.25};
  g.stairs={x:cx+Math.cos(Math.PI/4)*inner*.91,y:cy+Math.sin(Math.PI/4)*inner*.91,r:1.0,turns:3};
  g.observatory={x:cx-outer*.57,y:cy+outer*.55,r:.72};
  g.telescopes=[{x:g.observatory.x,y:g.observatory.y,angle:-38}];
 }
 if(type==='bataklik'){
  // The boardwalk follows dry islands through the middle band; water channels stay in the upper/lower bands.
  g.pools=[{x:W*.16,y:H*.19,rx:W*.09,ry:H*.095},{x:W*.68,y:H*.18,rx:W*.125,ry:H*.085},{x:W*.85,y:H*.82,rx:W*.095,ry:H*.085}];
  g.islands=[{x:W*.17,y:H*.65,rx:W*.085,ry:H*.085},{x:W*.49,y:H*.52,rx:W*.095,ry:H*.075},{x:W*.78,y:H*.60,rx:W*.075,ry:H*.075}];
  g.channels=[
   [{x:.1,y:H*.35},{x:W*.22,y:H*.31},{x:W*.40,y:H*.35},{x:W*.60,y:H*.31},{x:W*.80,y:H*.35},{x:W-.1,y:H*.32}],
   [{x:W*.04,y:H*.87},{x:W*.20,y:H*.91},{x:W*.34,y:H*.85},{x:W*.43,y:H*.78}]
  ];
  g.boardwalks=[
   [{x:.1,y:H*.70},{x:W*.17,y:H*.65},{x:W*.33,y:H*.58},{x:W*.49,y:H*.52},{x:W*.67,y:H*.55},{x:W*.82,y:H*.62},{x:W*.94,y:H*.64}],
   [{x:W*.49,y:H*.52},{x:W*.45,y:H*.47},{x:W*.39,y:H*.44}]
  ];
  const boardPaths=g.boardwalks,poolBlocked=p=>g.pools.some(e=>ellipseContainsPoint(e,p,.25));
  g.deadTrees=safeScatter(r,7,W,H,.35,p=>pathNear(boardPaths,p,1.15)||poolBlocked(p)||g.islands.some(e=>ellipseContainsPoint(e,p,.25)),1.0,1).map((p,i)=>({x:p.x,y:p.y,h:1.3+(i%3)*.2,lean:r.r(-.3,.3)}));
  g.logs=safeScatter(r,7,W,H,.18,p=>pathNear(boardPaths,p,.95)||poolBlocked(p)||g.deadTrees.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<1.2),.55,1).map((p,i)=>({x:p.x,y:p.y,len:1.2+(i%3)*.35,a:r.r(0,6.28)}));
  g.reeds=safeScatter(r,42,W,H,.10,p=>pathNear(boardPaths,p,.7)||poolBlocked(p)||g.deadTrees.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<.85)||g.logs.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<.75),.25,.8).map((p,i)=>({x:p.x,y:p.y,n:3+i%4,a:r.r(0,6.28),h:.4+(i%4)*.1}));
  g.hummocks=g.islands.map((e,i)=>({x:e.x+(i%2?-.55:.55),y:e.y+(i%2?.18:-.18),rx:.72,ry:.46}));
  g.stiltHuts=[{x:W*.07,y:H*.54,w:1.85,h:1.35,posts:4}];
  g.bogLights=[{x:W*.70,y:H*.44},{x:W*.86,y:H*.49},{x:W*.32,y:H*.76}];
 }
 if(type==='col'){
  g.canyon={x:W*.18,y:H*.29,w:W*.63,h:H*.42,passageY:H*.51,bend:r.r(-1,1)};
  g.oasis={x:W*.82,y:H*.16,rx:2.8,ry:1.7};
  g.pools=[{x:g.oasis.x,y:g.oasis.y,rx:1.38,ry:.78},{x:g.oasis.x-.62,y:g.oasis.y+.22,rx:.48,ry:.28}];
  g.well={x:g.oasis.x+2.0,y:g.oasis.y+.1,r:.30};
  g.trail=[{x:.35,y:H*.88},{x:W*.12,y:H*.82},{x:W*.25,y:H*.72},{x:W*.38,y:H*.63},{x:W*.52,y:H*.52},{x:W*.67,y:H*.39},{x:W*.80,y:H*.23}];
  g.tents=[{x:W*.045,y:H*.12,w:1.45,h:1.1,kind:0},{x:W*.045,y:H*.26,w:1.55,h:1.15,kind:1},{x:W*.045,y:H*.40,w:1.4,h:1.05,kind:0}];
  g.palms=Array.from({length:6},(_,i)=>{const a=i*Math.PI/3;return{x:g.oasis.x+Math.cos(a)*4.25,y:g.oasis.y+Math.sin(a)*2.65,h:.92+(i%3)*.16,a};});
  const canyonBox={x:g.canyon.x,y:g.canyon.y,w:g.canyon.w,h:g.canyon.h};
  g.rocks=safeScatter(r,11,W,H,.20,p=>rectContainsPoint(canyonBox,p,.55)||pathNear([g.trail],p,.78)||ellipseContainsPoint(g.oasis,p,.72)||g.tents.some(t=>rectContainsPoint(t,p,.62))||g.palms.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<1.12),.62,.8).map((p,i)=>({x:p.x,y:p.y,r:.20+(i%3)*.11}));
  g.dunes=Array.from({length:12},(_,i)=>({x:r.r(-1,W+1),y:H*(.08+(i%6)*.16),w:r.r(2.1,5),h:r.r(.4,1.0)}));
  g.waystone={x:W*.115,y:H*.55,r:.56};
 }
 if(type==='tundra'){
  g.frozenLake={x:W*.60,y:H*.47,rx:W*.145,ry:H*.16};
  g.iceFields=[{x:W*.22,y:H*.25,rx:W*.12,ry:H*.12},{x:W*.83,y:H*.74,rx:W*.105,ry:H*.11}];
  g.caveMouths=[{x:W*.11,y:H*.18,w:2.25,h:1.0},{x:W*.88,y:H*.82,w:2.15,h:.95}];
  g.camp={x:W*.14,y:H*.73,tents:[{x:W*.11,y:H*.70,w:1.8,h:1.25},{x:W*.19,y:H*.79,w:1.5,h:1.05}]};
  g.tracks=[{x:.35,y:H-.5},{x:W*.12,y:H*.84},{x:W*.22,y:H*.77},{x:W*.29,y:H*.67},{x:W*.36,y:H*.58}];
  g.crevasses=[[{x:W*.35,y:H*.14},{x:W*.39,y:H*.22},{x:W*.36,y:H*.29}],[{x:W*.77,y:H*.22},{x:W*.73,y:H*.31},{x:W*.78,y:H*.40}],[{x:W*.82,y:H*.51},{x:W*.78,y:H*.60},{x:W*.83,y:H*.67}],[{x:W*.47,y:H*.82},{x:W*.51,y:H*.88},{x:W*.55,y:H*.92}],[{x:W*.92,y:H*.42},{x:W*.94,y:H*.48},{x:W*.91,y:H*.54}]];
  const lake=g.frozenLake,cave=g.caveMouths,camp=g.camp,trackPaths=[g.tracks],crackPaths=g.crevasses;
  const blocked=p=>ellipseContainsPoint(lake,p,.8)||cave.some(c=>rectContainsPoint(c,p,.55))||rectContainsPoint({x:camp.x-2.2,y:camp.y-2.0,w:4.6,h:3.2},p)||pathNear(trackPaths,p,1.0)||pathNear(crackPaths,p,.8);
  g.pines=safeScatter(r,17,W,H,.34,p=>blocked(p),.85,1).map((p,i)=>({x:p.x,y:p.y,r:.38+(i%3)*.07}));
  g.rocks=safeScatter(r,12,W,H,.22,p=>blocked(p)||g.pines.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<1.0),.45,.8).map((p,i)=>({x:p.x,y:p.y,r:.20+(i%3)*.1}));
  g.snowDrifts=Array.from({length:22},(_,i)=>({x:r.r(0,W),y:r.r(0,H),rx:r.r(1.2,3.8),ry:r.r(.32,.9),a:r.r(-.22,.22)}));
  g.iceBridge={x:W*.45,y:H*.35,w:2.4,h:.55,angle:-8};
  g.beacon={x:W*.34,y:H*.49,r:.48};
 }
 if(type==='harabe'){
  g.plazas=[{x:W*.39,y:H*.36,w:W*.22,h:H*.25},{x:W*.075,y:H*.39,w:W*.14,h:H*.13},{x:W*.785,y:H*.39,w:W*.14,h:H*.13}];
  g.structures=[
   {x:W*.055,y:H*.08,w:W*.17,h:H*.18,kind:'temple',damage:.42},
   {x:W*.30,y:H*.075,w:W*.15,h:H*.15,kind:'house',damage:.68},
   {x:W*.765,y:H*.075,w:W*.18,h:H*.18,kind:'hall',damage:.56},
   {x:W*.055,y:H*.73,w:W*.17,h:H*.17,kind:'tower',damage:.72},
   {x:W*.30,y:H*.755,w:W*.16,h:H*.15,kind:'market',damage:.61},
   {x:W*.765,y:H*.73,w:W*.18,h:H*.17,kind:'shrine',damage:.38},
   {x:W*.55,y:H*.755,w:W*.13,h:H*.14,kind:'gate',damage:.50}
  ];
  g.streets=[[{x:.2,y:H*.52},{x:W*.24,y:H*.52},{x:W*.37,y:H*.5},{x:W*.63,y:H*.5},{x:W-.2,y:H*.52}],[{x:W*.5,y:.2},{x:W*.5,y:H*.31},{x:W*.5,y:H*.65},{x:W*.5,y:H-.2}],[{x:W*.22,y:H*.52},{x:W*.20,y:H*.68},{x:W*.15,y:H*.81}],[{x:W*.78,y:H*.52},{x:W*.80,y:H*.66},{x:W*.85,y:H*.8}]];
  g.statues=[{x:W*.34,y:H*.33,r:.34},{x:W*.66,y:H*.67,r:.34},{x:W*.68,y:H*.17,r:.34}];
  g.wells=[{x:W*.50,y:H*.50,r:.55},{x:W*.145,y:H*.30,r:.40}];
  g.monuments=[{x:W*.5,y:H*.36,kind:'obelisk',h:1.5,r:.42},{x:W*.85,y:H*.56,kind:'arch',h:1.25,r:.46}];
  const structureBlocked=(p,pad=.6)=>g.structures.some(b=>rectContainsPoint(b,p,pad))||g.plazas.some(b=>rectContainsPoint(b,p,pad*.6));
  const fixedBlocked=(p,pad=.5)=>g.statues.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+pad)||g.wells.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+pad)||g.monuments.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+pad);
  const streetBlocked=(p,pad=.9)=>pathNear(g.streets,p,pad);
  const baseBlocked=(p,pad=.6)=>structureBlocked(p,pad)||streetBlocked(p,pad+.25)||fixedBlocked(p,pad);
  const columns=safeScatter(r,11,W,H,.25,p=>baseBlocked(p,.72),.62,.8).map((p,i)=>({x:p.x,y:p.y,r:.20+(i%3)*.06}));
  const debris=safeScatter(r,28,W,H,.18,p=>baseBlocked(p,.50)||columns.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+.27),.38,.65).map((p,i)=>({x:p.x,y:p.y,r:.09+(i%3)*.05}));
  const over=safeScatter(r,13,W,H,.38,p=>baseBlocked(p,.76)||columns.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+.48)||debris.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<q.r+.62),.32,.75).map((p,i)=>({x:p.x,y:p.y,r:.26+(i%3)*.09}));
  g.columns=columns;g.debris=debris;g.overgrowth=over;
  const wallCandidates=safeScatter(r,8,W,H,.34,p=>{
   const line=[{x:p.x-.36,y:p.y},{x:p.x+.36,y:p.y+.12}];
   return pathSamples(line,.10).some(q=>baseBlocked(q,.50)||columns.some(v=>Math.hypot(q.x-v.x,q.y-v.y)<v.r+.30)||debris.some(v=>Math.hypot(q.x-v.x,q.y-v.y)<v.r+.24)||over.some(v=>Math.hypot(q.x-v.x,q.y-v.y)<v.r+.24));
  },.55,.8);
  g.brokenWalls=wallCandidates.map((p,i)=>({x1:p.x-.36,y1:p.y,x2:p.x+.36,y2:p.y+.12,gap:.34+(i%3)*.08}));
 }
 if(type==='gemi'){
  g.hull=[{x:W*.18,y:H*.07},{x:W*.82,y:H*.07},{x:W*.91,y:H*.21},{x:W*.86,y:H*.78},{x:W*.68,y:H*.94},{x:W*.32,y:H*.94},{x:W*.14,y:H*.78},{x:W*.09,y:H*.21}];
  g.deck={x:W*.20,y:H*.13,w:W*.60,h:H*.74};
  g.rooms=[{x:W*.32,y:H*.19,w:W*.15,h:H*.13,kind:'captain'},{x:W*.53,y:H*.19,w:W*.15,h:H*.13,kind:'chart-room'},{x:W*.32,y:H*.68,w:W*.15,h:H*.12,kind:'galley'},{x:W*.53,y:H*.68,w:W*.15,h:H*.12,kind:'crew'}];
  g.walls=[[W*.5,H*.16,W*.5,H*.34],[W*.27,H*.36,W*.73,H*.36],[W*.27,H*.64,W*.73,H*.64]];
  g.doors=[{x:W*.5,y:H*.36,o:'h'},{x:W*.5,y:H*.64,o:'h'}];
  g.masts=[{x:W*.5+r.r(-.22,.22),y:H*.48,r:.62},{x:W*.5+r.r(-.18,.18),y:H*.32,r:.46}];
  g.sails=[{x:W*.38,y:H*.42,w:W*.24,h:H*.09},{x:W*.39,y:H*.55,w:W*.22,h:H*.07}];
  g.rigging=[[{x:W*.5,y:H*.48},{x:W*.22,y:H*.16}],[{x:W*.5,y:H*.48},{x:W*.78,y:H*.16}],[{x:W*.5,y:H*.48},{x:W*.18,y:H*.82}],[{x:W*.5,y:H*.48},{x:W*.82,y:H*.82}]];
  g.hatches=[{x:W*.32,y:H*.49,w:1.3,h:1.1},{x:W*.65,y:H*.49,w:1.3,h:1.1}];
  // Arma halatları kabinlere ve ambar kapaklarına basılmaz: görüşte kesilen parçalar ayrı çizgi parçaları olur.
  g.rigging=g.rigging.flatMap(path=>pathOutsideBoxes(path,[...g.rooms,...g.hatches,...g.sails.map(p=>({x:p.x,y:p.y,w:p.w,h:p.h}))],.16));
  g.cannons=[];for(let i=0;i<3;i++){const y=H*(.39+i*.14);g.cannons.push({x:W*.225,y,a:180},{x:W*.775,y,a:0});}
  g.cargo=[{x:W*.38+r.r(-.08,.08),y:H*.83},{x:W*.49+r.r(-.08,.08),y:H*.83},{x:W*.60+r.r(-.08,.08),y:H*.83}];
  g.wheel={x:W*.5,y:H*.115,r:.43};
  g.railings=[{x:W*.22,y:H*.15,w:W*.56,h:.04},{x:W*.16,y:H*.32,w:.04,h:H*.34},{x:W*.84,y:H*.32,w:.04,h:H*.34}];
  g.lifeboats=[{x:W*.105,y:H*.65,w:2.0,h:1.05},{x:W*.895,y:H*.65,w:2.0,h:1.05}];
 }
 if(type==='malikane'){
  g.grounds={x:1.1,y:1.1,w:W-2.2,h:H-2.2};
  g.mainHall={x:W*.35,y:H*.11,w:W*.30,h:H*.21};
  g.wings=[{x:W*.08,y:H*.36,w:W*.22,h:H*.35,kind:'west'},{x:W*.70,y:H*.36,w:W*.22,h:H*.35,kind:'east'}];
  g.courtyard={x:W*.36+r.r(-.08,.08),y:H*.39,w:W*.28,h:H*.25};
  g.rooms=[{x:W*.38,y:H*.14,w:W*.11,h:H*.14,kind:'ballroom'},{x:W*.51,y:H*.14,w:W*.11,h:H*.14,kind:'dining'},{x:W*.11,y:H*.39,w:W*.16,h:H*.12,kind:'library'},{x:W*.11,y:H*.55,w:W*.16,h:H*.12,kind:'guest'},{x:W*.73,y:H*.39,w:W*.16,h:H*.12,kind:'study'},{x:W*.73,y:H*.55,w:W*.16,h:H*.12,kind:'servants'}];
  g.walls=[[W*.35,H*.11,W*.65,H*.11],[W*.35,H*.32,W*.65,H*.32],[W*.35,H*.11,W*.35,H*.32],[W*.65,H*.11,W*.65,H*.32],[W*.08,H*.36,W*.30,H*.36],[W*.08,H*.71,W*.30,H*.71],[W*.70,H*.36,W*.92,H*.36],[W*.70,H*.71,W*.92,H*.71]];
  g.doors=[{x:W*.5,y:H*.32,o:'h'},{x:W*.30,y:H*.52,o:'v'},{x:W*.70,y:H*.52,o:'v'}];
  g.windows=Array.from({length:8},(_,i)=>({x:W*(.12+i*.105),y:H*.36,o:'h'}));
  g.stairs=[{x:W*.28,y:H*.45,w:1.45,h:2.9},{x:W*.72,y:H*.45,w:1.45,h:2.9}];
  g.gardens=[{x:W*.06,y:H*.08,w:W*.21,h:H*.18},{x:W*.73,y:H*.08,w:W*.21,h:H*.18},{x:W*.39,y:H*.025,w:W*.22,h:H*.065}];
  g.fountain={x:W*.5+r.r(-.12,.12),y:H*.515+r.r(-.10,.10),r:.92};
  g.serviceCorridors=[[{x:W*.075,y:H*.75},{x:W*.075,y:H*.94},{x:W*.31,y:H*.94},{x:W*.31,y:H*.75},{x:W*.69,y:H*.75},{x:W*.69,y:H*.94},{x:W*.925,y:H*.94},{x:W*.925,y:H*.75}]];
  g.carriageDrive=[{x:W*.5,y:H-.2},{x:W*.5,y:H*.91},{x:W*.5,y:H*.78},{x:W*.5,y:H*.67}];
  g.hedges=[{x:W*.07,y:H*.29,w:W*.20,h:.28},{x:W*.73,y:H*.29,w:W*.20,h:.28}];
 }
 if(type==='kale_alti_zindan'){
  const sideW=W*.22,midW=W*.22,leftX=W*.05,midX=W*.39,rightX=W*.73,topY=H*.08,topH=H*.20,midY=H*.40,midH=H*.24,botY=H*.75,botH=H*.18;
  g.rooms=[{x:leftX,y:topY,w:sideW,h:topH,kind:'guard-post'},{x:midX,y:topY,w:midW,h:topH,kind:'interrogation'},{x:rightX,y:topY,w:sideW,h:topH,kind:'crypt'},{x:leftX,y:midY,w:sideW,h:midH,kind:'cells'},{x:midX,y:midY,w:midW,h:midH,kind:'central-hall'},{x:rightX,y:midY,w:sideW,h:midH,kind:'chapel'},{x:W*.09,y:botY,w:W*.25,h:botH,kind:'cistern'},{x:W*.66,y:botY,w:W*.25,h:botH,kind:'escape'}];
  const guard=g.rooms[0],interrogation=g.rooms[1],crypt=g.rooms[2],cellsRoom=g.rooms[3],central=g.rooms[4],chapel=g.rooms[5],cistern=g.rooms[6],escape=g.rooms[7];
  g.corridors=[[{x:guard.x+guard.w,y:guard.y+guard.h*.58},{x:W*.35,y:guard.y+guard.h*.58},{x:W*.35,y:central.y+central.h*.48},{x:central.x,y:central.y+central.h*.48}],[{x:central.x+central.w,y:central.y+central.h*.48},{x:W*.65,y:central.y+central.h*.48},{x:W*.65,y:crypt.y+crypt.h*.58},{x:crypt.x,y:crypt.y+crypt.h*.58}],[{x:cellsRoom.x+cellsRoom.w*.5,y:cellsRoom.y+cellsRoom.h},{x:cellsRoom.x+cellsRoom.w*.5,y:H*.70},{x:cistern.x+cistern.w*.5,y:cistern.y}],[{x:chapel.x+chapel.w*.5,y:chapel.y+chapel.h},{x:chapel.x+chapel.w*.5,y:H*.70},{x:escape.x+escape.w*.5,y:escape.y}]];
  g.cells=Array.from({length:5},(_,i)=>({x:cellsRoom.x+.30+i*(cellsRoom.w-1.0)/5+r.r(-.025,.025),y:cellsRoom.y+.9,w:(cellsRoom.w-1.9)/5,h:cellsRoom.h-1.7,id:'cell-'+(i+1)}));
  g.gates=[{x:central.x-.35,y:central.y+central.h*.48,o:'v',kind:'iron'},{x:central.x+central.w-.5,y:central.y+central.h*.48,o:'v',kind:'iron'},{x:W*.5,y:H*.72,o:'h',kind:'sealed'}];
  g.guardPosts=[{x:guard.x+1.0,y:guard.y+1.0},{x:crypt.x+crypt.w-1.1,y:crypt.y+1.0},{x:central.x+central.w*.5,y:central.y+central.h*.5}];
  g.oubliettes=[{x:interrogation.x+interrogation.w*.32+r.r(-.08,.08),y:interrogation.y+interrogation.h*.6,r:.52},{x:interrogation.x+interrogation.w*.70+r.r(-.08,.08),y:interrogation.y+interrogation.h*.6,r:.48}];
  g.tortureChamber=interrogation;g.chapel=chapel;
  g.crypts=[{x:crypt.x+.55,y:crypt.y+1.0,w:1.9,h:1.25},{x:crypt.x+crypt.w-2.45,y:crypt.y+1.0,w:1.9,h:1.25}];
  g.staircases=[{x:cistern.x+.5,y:cistern.y+cistern.h-1.9,w:1.35,h:1.35},{x:escape.x+escape.w-1.85,y:escape.y+escape.h-1.9,w:1.35,h:1.35}];
  g.escapeTunnels=[[{x:escape.x+escape.w*.62,y:escape.y+escape.h*.55},{x:W*.88,y:H*.89},{x:W-.2,y:H*.82}]];
  g.waterChannels=[[{x:cistern.x+1,y:cistern.y+cistern.h*.65},{x:cistern.x+cistern.w*.5,y:cistern.y+cistern.h*.82},{x:cistern.x+cistern.w-1,y:cistern.y+cistern.h*.65}]];
  g.tortureProps=[{x:interrogation.x+interrogation.w*.36,y:interrogation.y+interrogation.h*.35,kind:'rack'},{x:interrogation.x+interrogation.w*.66,y:interrogation.y+interrogation.h*.35,kind:'table'}];
 }
 if(type==='tarikat_mabedi'){
  const rooms=[{x:W*.07,y:H*.11,w:W*.20,h:H*.19,kind:'guard'},{x:W*.73,y:H*.11,w:W*.20,h:H*.19,kind:'archive'},{x:W*.36,y:H*.11,w:W*.28,h:H*.27,kind:'ritual'},{x:W*.07,y:H*.69,w:W*.21,h:H*.19,kind:'cells'},{x:W*.72,y:H*.69,w:W*.21,h:H*.19,kind:'initiation'},{x:W*.38,y:H*.66,w:W*.24,h:H*.21,kind:'crypt'}];
  g.bounds={x:2,y:2,w:W-4,h:H-4};g.rooms=rooms;g.ritualHall=rooms[2];g.initiation=rooms[4];g.archive=rooms[1];
  g.passages=[[{x:rooms[0].x+rooms[0].w,y:H*.22},{x:W*.32,y:H*.22},{x:rooms[2].x,y:H*.22}],[{x:rooms[1].x,y:H*.22},{x:W*.68,y:H*.22},{x:rooms[2].x+rooms[2].w,y:H*.22}],[{x:W*.5,y:rooms[2].y+rooms[2].h},{x:W*.5,y:H*.66}],[{x:rooms[3].x+rooms[3].w,y:H*.78},{x:W*.34,y:H*.78},{x:rooms[5].x,y:H*.76}],[{x:rooms[4].x,y:H*.78},{x:W*.66,y:H*.78},{x:rooms[5].x+rooms[5].w,y:H*.76}]];
  g.secretEntrances=[{x:W*.035,y:H*.50,hidden:true},{x:W*.965,y:H*.88,hidden:true}];
  g.altar={x:W*.475,y:H*.235,w:W*.05,h:H*.052};g.idol={x:W*.5+r.r(-.08,.08),y:H*.165,r:.48};
  g.cells=[{x:rooms[3].x+.65,y:rooms[3].y+.85,w:2.0,h:rooms[3].h-1.7},{x:rooms[3].x+3.0,y:rooms[3].y+.85,w:2.0,h:rooms[3].h-1.7}];
  // Orta nöbet noktası ana geçidin merkezinden yana alınır; geçiş hattı boş kalır.
  g.guardPosts=[{x:rooms[0].x+1.0,y:rooms[0].y+1.0},{x:rooms[1].x+rooms[1].w-1.0,y:rooms[1].y+1.0},{x:W*.42,y:H*.52}];
  g.braziers=[{x:W*.405,y:H*.22},{x:W*.595,y:H*.22},{x:W*.405,y:H*.34},{x:W*.595,y:H*.34}].map(p=>({x:p.x,y:p.y,r:.20}));
  g.runes=Array.from({length:16},(_,i)=>({x:W*.5+Math.cos(i*Math.PI/8)*W*.083,y:H*.275+Math.sin(i*Math.PI/8)*H*.09,a:i*Math.PI/8}));
  g.escapeRoutes=[[{x:W*.5,y:H*.87},{x:W*.68,y:H*.91},{x:W*.88,y:H*.91},{x:W*.965,y:H*.96}]];
  // Üçüncü koruma taşı da merkez geçide değil, açık zemine yerleştirilir.
  g.wardStones=[{x:W*.32+r.r(-.08,.08),y:H*.52},{x:W*.68+r.r(-.08,.08),y:H*.52},{x:W*.58,y:H*.60+r.r(-.04,.04)}];
 }
 return g;
}
function auditExtendedScene(s){
 const g=s&&s.geometry,errors=[];if(!g)return['geometri yok'];
 const add=(ok,msg)=>{if(!ok)errors.push(msg);};
 const pair=(items,boxOf,label,pad=0)=>{for(let i=0;i<items.length;i++)for(let j=i+1;j<items.length;j++)add(!boxOverlap(boxOf(items[i]),boxOf(items[j]),pad),label+' çakışıyor');};
 const box=b=>({x:b.x,y:b.y,w:b.w,h:b.h});
 if(s.type==='kale'){
  const areas=[g.keep,g.barracks,g.stables,g.gatehouse,g.trainingYard,g.armory];
  pair(areas,box,'kale yapı/avlu alanları',.02);
  for(const t of g.towers)add(!areas.some(a=>boxOverlap(pointBox(t,t.r),a,.05)),'kale kulesi yapı alanına taşıyor');
 }
 if(s.type==='maden'){
  for(let i=0;i<g.chambers.length;i++)for(let j=i+1;j<g.chambers.length;j++)add(!ellipseOverlap(g.chambers[i],g.chambers[j],.1),'maden galerileri çakışıyor');
  const water=g.chambers.find(c=>c.kind==='underground-lake'),crystal=g.chambers.find(c=>c.kind==='crystal');
  add(!!water&&g.pools.length===1&&ellipseContainsPoint(water,g.pools[0]),'maden ana gölü su salonunun dışında');
  for(const c of g.crystals)add(!!crystal&&ellipseContainsPoint(crystal,c,.25),'maden kristali kristal odasının dışında');
  for(const p of g.outcrops){
   const room=g.chambers.find(c=>c.kind===p.chamber);
   add(!!room&&ellipseContainsPoint(room,p,.08),'maden kaya çıkıntısı galerinin dışında');
   add(!g.oreVeins.some(v=>Math.hypot(v.x-p.x,v.y-p.y)<v.r+p.r+.22),'maden kaya çıkıntısı cevher damarını kapatıyor');
   add(!g.crystals.some(v=>Math.hypot(v.x-p.x,v.y-p.y)<p.r+.68),'maden kaya çıkıntısı kristalle çakışıyor');
   add(!g.tunnels.some(path=>scenePathDistance(path,p.x,p.y)<p.r+.72),'maden kaya çıkıntısı geçiş tünelini daraltıyor');
   add(!g.props.some(v=>Math.hypot(v.x-p.x,v.y-p.y)<p.r+.92)&&!g.shafts.some(v=>Math.hypot(v.x-p.x,v.y-p.y)<v.r+p.r+.12),'maden kaya çıkıntısı işlevsel ekipmanla çakışıyor');
  }
  for(let i=0;i<g.outcrops.length;i++)for(let j=i+1;j<g.outcrops.length;j++)add(Math.hypot(g.outcrops[i].x-g.outcrops[j].x,g.outcrops[i].y-g.outcrops[j].y)>=g.outcrops[i].r+g.outcrops[j].r+.20,'maden kaya çıkıntıları üst üste biniyor');
 }
 if(s.type==='kanalizasyon'){
  pair(g.walkways,box,'kanalizasyon yürüyüş platformları',.015);
  const paths=g.channels.map(c=>c.points);
  for(const d of g.debris)add(!pathNear(paths,d,.70)&&!g.walkways.some(w=>rectContainsPoint(w,d,.1)),'kanalizasyon döküntüsü su/platform üzerinde');
 }
 if(s.type==='buyucu_kulesi'){
  pair(g.rooms,box,'büyücü kulesi odaları',.01);
  for(let i=0;i<g.desks.length;i++)add(rectContainsPoint(g.rooms[i],rectCenter(g.desks[i])),'büyücü kulesi masası odanın dışında');
  for(const b of g.desks)add(!boxOverlap(b,{x:g.portal.x-g.portal.r,y:g.portal.y-g.portal.r,w:g.portal.r*2,h:g.portal.r*2},.02),'büyücü kulesi masası portalı kapatıyor');
 }
 if(s.type==='bataklik'){
  const boards=g.boardwalks,channels=g.channels.map(c=>Array.isArray(c)?c:c.points);
  for(const board of boards){
   for(const water of channels)add(!pathsNear(board,water,.72),'bataklık yürüyüş yolu köprü olmadan su kanalını kesiyor');
   for(const pool of g.pools)add(!pathSamples(board).some(p=>ellipseContainsPoint(pool,p,.22)),'bataklık yürüyüş yolu su havuzuna giriyor');
  }
  for(const p of g.deadTrees)add(!pathNear(boards,p,1.0),'bataklık ölü ağacı ahşap yolu kapatıyor');
  for(const p of g.logs)add(!pathNear(boards,p,.82),'bataklık kütüğü yürüyüş yolunda');
  for(const p of g.reeds)add(!pathNear(boards,p,.55),'bataklık sazı tahta yolu kapatıyor');
 }
 if(s.type==='col'){
  for(const t of g.tents)add(!pathNear([g.trail],{x:t.x+t.w/2,y:t.y+t.h/2},.85),'çöl kampı kervan izini kapatıyor');
  for(const p of g.rocks)add(!pathNear([g.trail],p,.68),'çöl kayası kervan yolunda');
  for(const p of g.palms)add(g.pools.every(w=>((p.x-w.x)/(w.rx+.55))**2+((p.y-w.y)/(w.ry+.55))**2>1),'vaha palmiyesi su havuzunun üstünde');
  for(const rock of g.rocks){
   add(!g.palms.some(p=>Math.hypot(p.x-rock.x,p.y-rock.y)<rock.r+.62),'çöl kayası palmiye gövdesine biniyor');
   add(!g.tents.some(t=>boxOverlap(pointBox(rock,rock.r),t,.04)),'çöl kayası çadır alanına biniyor');
   add(!g.pools.some(p=>ellipseContainsPoint(p,rock,rock.r+.12)),'çöl kayası vaha havuzuna biniyor');
  }
  for(let i=0;i<g.rocks.length;i++)for(let j=i+1;j<g.rocks.length;j++)add(Math.hypot(g.rocks[i].x-g.rocks[j].x,g.rocks[i].y-g.rocks[j].y)>=g.rocks[i].r+g.rocks[j].r+.06,'çöl kayaları üst üste biniyor');
 }
 if(s.type==='tundra'){
  for(const p of g.pines)add(!ellipseContainsPoint(g.frozenLake,p,.55)&&!pathNear([g.tracks],p,.92),'tundra çamı göl/iz patikasında');
  for(const p of g.rocks)add(!ellipseContainsPoint(g.frozenLake,p,.35)&&!pathNear([g.tracks],p,.65),'tundra kayası göl/iz patikasında');
 }
 if(s.type==='harabe'){
  pair(g.structures,box,'harabe yapıları',.01);
  for(const b of g.structures)add(!g.plazas.some(p=>boxOverlap(b,p,.01)),'harabe yapısı kent meydanına taşıyor');
  for(const p of g.columns)add(!g.structures.some(b=>rectContainsPoint(b,p,.2))&&!g.plazas.some(b=>rectContainsPoint(b,p,.2)),'harabe sütunu bina/meydana taşıyor');
  for(const p of g.debris)add(!g.structures.some(b=>rectContainsPoint(b,p,p.r+.12))&&!pathNear(g.streets,p,p.r+.42),'harabe molozu yapı/sokak üstünde');
  const clutter=[...g.columns,...g.debris,...g.overgrowth];
  for(let i=0;i<clutter.length;i++)for(let j=i+1;j<clutter.length;j++)add(Math.hypot(clutter[i].x-clutter[j].x,clutter[i].y-clutter[j].y)>=clutter[i].r+clutter[j].r+.04,'harabe dekorları birbirine biniyor');
  for(const p of [...g.columns,...g.debris,...g.overgrowth]){
   add(!g.structures.some(b=>rectContainsPoint(b,p,p.r+.08)),'harabe dekoru bina tabanına taşıyor');
   add(!g.plazas.some(b=>rectContainsPoint(b,p,p.r*.65)),'harabe dekoru meydan zeminine taşıyor');
   add(!pathNear(g.streets,p,p.r+.38),'harabe dekoru sokak geçişini kapatıyor');
   add(!g.statues.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<p.r+q.r+.04)&&!g.wells.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<p.r+q.r+.04)&&!g.monuments.some(q=>Math.hypot(p.x-q.x,p.y-q.y)<p.r+q.r+.04),'harabe dekoru sabit anıt/kuyu/heykelle çakışıyor');
  }
  for(const p of g.brokenWalls){const line=[{x:p.x1,y:p.y1},{x:p.x2,y:p.y2}];add(!g.structures.some(b=>pathSamples(line,.12).some(q=>rectContainsPoint(b,q,.12)))&&!g.streets.some(street=>pathsNear(line,street,.65)),'harabe kırık duvarı yapı/sokakla çakışıyor');}

 }
 if(s.type==='gemi'){
  pair(g.rooms,box,'gemi güverte bölmeleri',.01);
  for(const p of g.cargo){const b={x:p.x,y:p.y,w:.78,h:.55};add(!g.rooms.some(q=>boxOverlap(b,q,.01)),'gemi yük sandığı kabin içinde');add(!g.hatches.some(q=>boxOverlap(b,q,.01)),'gemi yük sandığı ambar kapağını kapatıyor');}
  for(const p of g.cannons)add(!g.rooms.some(q=>rectContainsPoint(q,p,.25)),'gemi topu kabin iç alanına girmiş');
  const rigObstacles=[...g.rooms,...g.hatches];
  for(const path of g.rigging)add(!pathSamples(path,.12).some(p=>rigObstacles.some(b=>rectContainsPoint(b,p,.04))),'gemi arma halatı kabin/ambar kapağının üzerinden geçiyor');
 }
 if(s.type==='malikane'){
  pair([g.mainHall,...g.wings],box,'malikâne ana yapı ve kanatlar',.01);
  for(const garden of g.gardens)add(![g.mainHall,...g.wings].some(b=>boxOverlap(garden,b,.01))&&!boxOverlap(garden,g.courtyard,.01),'malikâne bahçesi yapı/avlu alanına taşıyor');
  add(rectContainsPoint(g.courtyard,g.fountain),'malikâne çeşmesi avlunun dışında');
 }
 if(s.type==='kale_alti_zindan'){
  pair(g.rooms,box,'kale altı zindan odaları',.01);pair(g.cells,box,'kale altı hücreler',.01);
  const cellRoom=g.rooms.find(q=>q.kind==='cells');
  for(const c of g.cells)add(rectContainsPoint(cellRoom,rectCenter(c)),'kale altı hücresi hücre odasının dışında');
  for(const o of g.oubliettes)add(rectContainsPoint(g.tortureChamber,o),'kale altı çukuru sorgu odasının dışında');
 }
 if(s.type==='tarikat_mabedi'){
  pair(g.rooms,box,'tarikat mabedi odaları',.01);
  const ritual=g.rooms.find(q=>q.kind==='ritual');
  add(rectContainsPoint(ritual,rectCenter(g.altar)),'tarikat sunağı ritüel salonunun dışında');
  add(!boxOverlap(g.altar,{x:g.idol.x-g.idol.r,y:g.idol.y-g.idol.r,w:g.idol.r*2,h:g.idol.r*2},.03),'tarikat sunağı putla çakışıyor');
  for(const b of g.braziers)add(!boxOverlap(g.altar,{x:b.x-.3,y:b.y-.3,w:.6,h:.6},.02),'tarikat mangalı sunakla çakışıyor');
  // Dekoratif nöbet/koruma taşları hiçbir yürüme koridoruna yerleşemez.
  for(const p of g.guardPosts)add(!pathNear(g.passages,p,1.15),'tarikat nöbet noktası geçidi kapatıyor');
  for(const p of g.wardStones)add(!pathNear(g.passages,p,1.15),'tarikat koruma taşı geçidi kapatıyor');
  for(let i=0;i<g.guardPosts.length;i++)for(let j=i+1;j<g.guardPosts.length;j++)
   add(Math.hypot(g.guardPosts[i].x-g.guardPosts[j].x,g.guardPosts[i].y-g.guardPosts[j].y)>=1.2,'tarikat nöbet noktaları üst üste biniyor');
  for(let i=0;i<g.wardStones.length;i++)for(let j=i+1;j<g.wardStones.length;j++)
   add(Math.hypot(g.wardStones[i].x-g.wardStones[j].x,g.wardStones[i].y-g.wardStones[j].y)>=1.2,'tarikat koruma taşları üst üste biniyor');
  for(const p of g.guardPosts)for(const q of g.wardStones)
   add(Math.hypot(p.x-q.x,p.y-q.y)>=1.2,'tarikat nöbet noktası/koruma taşı çakışıyor');
 }
 return errors;
}

function renderArtPass(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'art-direction-v1.8');
 let o='';
 const rect=(b,p,opacity=.22,rx=0)=>'<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'"'+(rx?' rx="'+rx+'"':'')+' fill="url(#'+p+')" opacity="'+opacity+'"/>';
 const line=(pts)=>'M'+pts.map(p=>p.x.toFixed(2)+' '+p.y.toFixed(2)).join('L');
 const ellipse=(p,rx,ry,stroke,width,opacity=.55)=>'<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+rx+'" ry="'+ry+'" fill="none" stroke="'+stroke+'" stroke-width="'+width+'" opacity="'+opacity+'"/>';
 const shadow=(b,dx=.18,dy=.24,op=.22)=>'<rect x="'+(b.x+dx)+'" y="'+(b.y+dy)+'" width="'+b.w+'" height="'+b.h+'" fill="#07090b" opacity="'+op+'"/>';
 const edge=(b,c='#e5d5b4',w=.055,op=.55)=>'<path d="M'+b.x+' '+(b.y+.05)+'h'+b.w+'M'+(b.x+.05)+' '+b.y+'v'+b.h+'" stroke="'+c+'" stroke-width="'+w+'" opacity="'+op+'" fill="none"/>';
 const stone=(b,alpha=.25)=>rect(b,'art-stone',alpha,.04);
 const floor=(b,alpha=.22)=>rect(b,'art-floor',alpha,.025);
 const wood=(b,alpha=.30)=>rect(b,'art-wood',alpha,.025);
 const crack=(x,y,a,len,color='#393b3a',w=.07)=>'<path d="M'+x+' '+y+'l'+(Math.cos(a)*len*.42)+' '+(Math.sin(a)*len*.42)+'l'+(Math.cos(a+1.0)*len*.28)+' '+(Math.sin(a+1.0)*len*.28)+'l'+(Math.cos(a-.7)*len*.3)+' '+(Math.sin(a-.7)*len*.3)+'" fill="none" stroke="'+color+'" stroke-width="'+w+'" stroke-linecap="round"/>';
 const bolts=(x,y,cols,rows,dx,dy)=>{let q='';for(let j=0;j<rows;j++)for(let i=0;i<cols;i++)q+='<circle cx="'+(x+i*dx)+'" cy="'+(y+j*dy)+'" r=".045" fill="#29251f" stroke="#d4bd8c" stroke-width=".018"/>';return q;};
 if(s.type==='kale'){
  o+=stone(g.courtyard,.34)+stone(g.keep,.42)+stone(g.gatehouse,.35)+stone(g.barracks,.23)+stone(g.stables,.23)+stone(g.armory,.25);
  g.walls.forEach(w=>{
   const x1=w[0],y1=w[1],x2=w[2],y2=w[3],len=Math.hypot(x2-x1,y2-y1),n=Math.max(1,Math.floor(len/1.05));
   for(let i=1;i<n;i++){const t=i/n,x=x1+(x2-x1)*t,y=y1+(y2-y1)*t;o+='<path d="M'+x+' '+(y-.28)+'l.09 .30l-.09 .30" fill="none" stroke="#c1b6a4" stroke-width=".055" opacity=".65"/>';}
   o+='<path d="M'+x1+' '+(y1-.44)+'L'+x2+' '+(y2-.44)+'" stroke="#e1d6c5" stroke-width=".055" opacity=".3"/>';
  });
  [g.keep,g.barracks,g.stables,g.gatehouse].forEach((b,i)=>{o+=shadow(b,.22,.30,.22);o+='<path d="M'+(b.x+.18)+' '+(b.y+.18)+'h'+(b.w-.36)+'M'+(b.x+.18)+' '+(b.y+b.h-.18)+'h'+(b.w-.36)+'" stroke="#e6d7bd" stroke-width=".06" opacity=".4"/>';for(let x=b.x+.7;x<b.x+b.w-.45;x+=1.15)o+='<path d="M'+x+' '+(b.y+.12)+'v.28" stroke="#34302c" stroke-width=".05" opacity=".65"/>';});
  for(let x=g.courtyard.x+.65;x<g.courtyard.x+g.courtyard.w;x+=1.7)o+='<path d="M'+x+' '+g.courtyard.y+'v'+g.courtyard.h+'" stroke="#d5c7a9" stroke-width=".035" opacity=".25"/>';
  g.towers.forEach(t=>{o+='<circle cx="'+t.x+'" cy="'+t.y+'" r="'+(t.r*.86)+'" fill="none" stroke="#d9d0c0" stroke-width=".055" opacity=".55"/>';for(let a=0;a<8;a++){const q=a*Math.PI/4,x=t.x+Math.cos(q)*(t.r+.04),y=t.y+Math.sin(q)*(t.r+.04);o+='<path d="M'+x+' '+y+'l'+(Math.cos(q)*.16)+' '+(Math.sin(q)*.16)+'" stroke="#4e4d4f" stroke-width=".08"/>'; }});
  o+='<g opacity=".48">'+bolts(g.bridge.x+.18,g.bridge.y+.16,Math.max(1,Math.floor(g.bridge.w/.55)),Math.max(1,Math.floor(g.bridge.h/.42)),.55,.42)+'</g>';
  o+='<path d="M'+(g.well.x-g.well.r*.8)+' '+g.well.y+'q'+(g.well.r*.8)+' '+(-g.well.r*.45)+' '+(g.well.r*1.6)+' 0" fill="none" stroke="#b4d0c8" stroke-width=".055"/>';
  o+=g.towers.map(t=>'<path d="M'+(t.x-.22)+' '+(t.y-.08)+'h.44M'+t.x+' '+(t.y-.3)+'v.44" stroke="#d7c4a2" stroke-width=".045" opacity=".7"/>').join('');
 }
 if(s.type==='maden'){
  g.chambers.forEach((c,i)=>{
   for(let k=1;k<=3;k++){const rx=c.rx*(.82+k*.065),ry=c.ry*(.82+k*.065);o+=ellipse(c,rx,ry,k===1?'#b1a18a':'#302d29',k===1?.075:.05,.3);}
   const n=14;for(let j=0;j<n;j++){const a=j*Math.PI*2/n+D.r(-.12,.12),x=c.x+Math.cos(a)*c.rx*.82,y=c.y+Math.sin(a)*c.ry*.82;o+='<path d="M'+x+' '+y+'l'+(Math.cos(a)*.28)+' '+(Math.sin(a)*.22)+'" stroke="#b9ab92" stroke-width=".07" opacity=".38"/>';}
  });
  g.pools.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="url(#art-water-light)" opacity=".32"/>');
  g.tunnels.forEach((p,i)=>{const pts=pathDensify(p,.72);pts.forEach((v,j)=>{if(j%2===0){const a=pts[Math.min(j+1,pts.length-1)],ang=Math.atan2(a.y-v.y,a.x-v.x)+Math.PI/2;o+='<path d="M'+(v.x+Math.cos(ang)*.44)+' '+(v.y+Math.sin(ang)*.44)+'l'+(-Math.cos(ang)*.88)+' '+(-Math.sin(ang)*.88)+'" stroke="#392b20" stroke-width=".11" opacity=".9"/>';}});});
  g.crystals.forEach(c=>{o+='<circle cx="'+c.x+'" cy="'+c.y+'" r=".55" fill="#7ed9dd" opacity=".10" filter="url(#glow)"/><path d="M'+(c.x-.16)+' '+(c.y+c.h*.6)+'L'+c.x+' '+(c.y-c.h*1.2)+'L'+(c.x+.15)+' '+(c.y+c.h*.4)+'" stroke="#e1ffff" stroke-width=".055" opacity=".8"/>';});
  g.oreVeins.forEach(v=>{for(let j=0;j<3;j++)o+=crack(v.x+(j-1)*.12,v.y+(j-1)*.08,D.r(0,6.28),v.r*2.8,['#d39c5c','#79b6b9','#aa8fce'][v.kind],.045);});
  g.carts.forEach(c=>{o+='<path d="M'+(c.x-.44)+' '+(c.y-.2)+'h.88M'+(c.x-.44)+' '+(c.y+.12)+'h.88" stroke="#d0a46b" stroke-width=".055"/>';bolts(c.x-.30,c.y-.27,3,1,.3,.1);});
  g.shafts.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.74)+'" fill="none" stroke="#c1a16e" stroke-width=".08" stroke-dasharray=".2 .12"/>';for(let j=0;j<6;j++){const a=j*Math.PI/3;o+='<path d="M'+p.x+' '+p.y+'l'+(Math.cos(a)*p.r*.65)+' '+(Math.sin(a)*p.r*.65)+'" stroke="#866b4e" stroke-width=".07"/>'; }});
 }
 if(s.type==='kanalizasyon'){
  g.walkways.forEach(w=>{o+=floor(w,.38);for(let x=w.x+.18;x<w.x+w.w;x+=1.25)o+='<path d="M'+x+' '+w.y+'v'+w.h+'" stroke="#c2bba9" stroke-width=".045" opacity=".42"/>';for(let y=w.y+.25;y<w.y+w.h;y+=.68)o+='<path d="M'+w.x+' '+y+'h'+w.w+'" stroke="#292b2a" stroke-width=".055" opacity=".6"/>';o+=edge(w,'#dbd3bd',.08,.38);});
  g.channels.forEach((c,i)=>{const pts=pathDensify(c.points,.7);pts.forEach((p,j)=>{if(j%3===0){const a=pts[Math.min(j+2,pts.length-1)];o+='<path d="M'+(p.x-.18)+' '+(p.y-.10)+'q.22-.1 .45 .02" stroke="#9bc3c3" stroke-width=".055" opacity=".42" fill="none"/>';}});o+='<path d="'+line(c.points)+'" fill="none" stroke="url(#art-water-light)" stroke-width="'+(c.w*.46)+'" opacity=".65" stroke-linecap="round"/>';});
  g.chambers.forEach(c=>{for(let r=.35;r<c.r*.86;r+=.37)o+=ellipse(c,r,r,'#9bb7b0',.035,.25);});
  g.grates.forEach(a=>{o+=bolts(a.x+.08,a.y+.08,4,1,.18,.1);o+='<path d="M'+(a.x+.05)+' '+(a.y+.22)+'h'+(a.w-.1)+'" stroke="#dad3bd" stroke-width=".045" opacity=".5"/>';});
  g.pipes.forEach(p=>{for(let x=p.x+.65;x<p.x+p.len;x+=1.35)o+='<rect x="'+(x-.07)+'" y="'+(p.y-.24)+'" width=".14" height=".48" rx=".03" fill="#b3a48a" stroke="#383735" stroke-width=".035"/>';});
  g.bridges.forEach(b=>{o+=wood(b,.34);for(let y=b.y+.16;y<b.y+b.h;y+=.22)o+='<path d="M'+b.x+' '+y+'h'+b.w+'" stroke="#d0a36d" stroke-width=".04" opacity=".55"/>';o+=bolts(b.x+.08,b.y+.08,Math.max(1,Math.floor(b.w/.5)),1,.5,.2);});
  g.pumpStations.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.7)+'" fill="none" stroke="#d0c1a6" stroke-width=".06"/><path d="M'+(p.x-.22)+' '+p.y+'h.44M'+p.x+' '+(p.y-.22)+'v.44" stroke="#dbd0bb" stroke-width=".06"/>';});
 }
 if(s.type==='buyucu_kulesi'){
  g.rooms.forEach((b,i)=>{o+=floor(b,.32);o+=edge(b,'#d8cbb0',.07,.55);const center={x:b.x+b.w/2,y:b.y+b.h/2};for(let r=.5;r<Math.min(b.w,b.h)*.4;r+=.52)o+=ellipse(center,r,r*.68,i===1?'#bc9b84':'#c3b7c9',.04,.22);});
  g.walls.forEach(a=>o+='<path d="M'+a[0]+' '+a[1]+'L'+a[2]+' '+a[3]+'" stroke="#e1d2b7" stroke-width=".055" opacity=".6"/>');
  g.shelves.forEach(b=>{for(let y=b.y+.08;y<b.y+b.h;y+=.16)o+='<path d="M'+(b.x+.06)+' '+y+'h'+(b.w-.12)+'" stroke="#d0a56f" stroke-width=".035" opacity=".5"/>';});
  g.desks.forEach(b=>{o+='<rect x="'+(b.x+.15)+'" y="'+(b.y+.14)+'" width="'+(b.w*.38)+'" height="'+(b.h*.22)+'" fill="#e2d5b5" stroke="#564233" stroke-width=".035"/><path d="M'+(b.x+.19)+' '+(b.y+.22)+'h'+(b.w*.28)+'m-.28 .08h.22" stroke="#8f6d55" stroke-width=".028"/><circle cx="'+(b.x+b.w*.78)+'" cy="'+(b.y+b.h*.30)+'" r=".11" fill="#8ad2d8" stroke="#d9f4f1" stroke-width=".035"/>';});
  g.crystals.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".45" fill="#b9a4e7" opacity=".12" filter="url(#glow)"/>');
  for(let i=0;i<32;i++){const a=i*Math.PI/16,x=g.cx+Math.cos(a)*g.innerR*.42,y=g.cy+Math.sin(a)*g.innerR*.42;o+='<path d="M'+x+' '+y+'l'+(Math.cos(a)*.22)+' '+(Math.sin(a)*.22)+'" stroke="#e4c9fa" stroke-width=".055" opacity=".7"/>'; }
  o+='<circle cx="'+g.portal.x+'" cy="'+g.portal.y+'" r="'+(g.portal.r*1.5)+'" fill="none" stroke="#a5d9ed" stroke-width=".06" opacity=".6" stroke-dasharray=".16 .14"/>';
  g.windows.forEach(w=>{const x=g.cx+Math.cos(w.a)*w.r,y=g.cy+Math.sin(w.a)*w.r;o+='<circle cx="'+x+'" cy="'+y+'" r=".22" fill="#d6efff" opacity=".45" filter="url(#glow)"/>';});
  if(g.observatory){o+='<circle cx="'+g.observatory.x+'" cy="'+g.observatory.y+'" r="'+(g.observatory.r*.76)+'" fill="none" stroke="#d4c6aa" stroke-width=".065"/>';for(let a=0;a<4;a++){const q=a*Math.PI/2;o+='<path d="M'+g.observatory.x+' '+g.observatory.y+'l'+(Math.cos(q)*g.observatory.r*.72)+' '+(Math.sin(q)*g.observatory.r*.72)+'" stroke="#c7b9a3" stroke-width=".045"/>';}}
 }
 if(s.type==='bataklik'){
  g.pools.forEach(p=>{o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx*.94+'" ry="'+p.ry*.94+'" fill="url(#art-water-light)" opacity=".30"/>';for(let k=1;k<=3;k++)o+=ellipse(p,p.rx*(.25+k*.18),p.ry*(.25+k*.18),'#86b3a4',.045,.28);});
  g.islands.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="url(#art-moss)" opacity=".68"/>');
  g.boardwalks.forEach(path=>{const pts=pathDensify(path,.45);pts.forEach((p,i)=>{if(i%1===0){const a=pts[Math.min(i+1,pts.length-1)],ang=Math.atan2(a.y-p.y,a.x-p.x)+Math.PI/2;o+='<path d="M'+(p.x+Math.cos(ang)*.43)+' '+(p.y+Math.sin(ang)*.43)+'l'+(-Math.cos(ang)*.86)+' '+(-Math.sin(ang)*.86)+'" stroke="#563c27" stroke-width=".075"/>';o+=bolts(p.x-.08,p.y-.08,2,1,.16,.1);}});});
  g.deadTrees.forEach(p=>{o+='<path d="M'+p.x+' '+p.y+'q-.35 .25 -.62 .55M'+p.x+' '+p.y+'q.32 .26 .58 .62" fill="none" stroke="#4b3422" stroke-width=".11"/>';});
  g.logs.forEach(p=>{o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+(p.len*.16)+'" ry=".17" fill="#b18a59" stroke="#39291c" stroke-width=".045"/>';});
  g.reeds.forEach(p=>{for(let i=0;i<p.n;i++){const a=p.a+i*.42;o+='<path d="M'+p.x+' '+p.y+'q'+(Math.cos(a)*.15)+' -.30 '+(Math.cos(a)*.25)+' -.58" stroke="#9fa66b" stroke-width=".055" fill="none"/>'; }});
  g.islands.forEach(p=>{for(let i=0;i<5;i++){const a=i*Math.PI*2/5,x=p.x+Math.cos(a)*p.rx*.52,y=p.y+Math.sin(a)*p.ry*.55;o+='<ellipse cx="'+x+'" cy="'+y+'" rx=".18" ry=".11" fill="#90985b" opacity=".5"/>'; }});
  g.stiltHuts.forEach(h=>{for(let x=h.x+.22;x<h.x+h.w-.1;x+=.38)o+='<path d="M'+x+' '+(h.y+h.h*.5)+'v'+(h.h*.5)+'" stroke="#3e2e20" stroke-width=".07"/>';o+='<path d="M'+(h.x+.18)+' '+(h.y+h.h*.65)+'h'+(h.w-.36)+'" stroke="#bb9566" stroke-width=".05"/>';});
  g.bogLights.forEach(p=>o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".72" fill="#98d8a1" opacity=".11" filter="url(#glow)"/>');
 }
 if(s.type==='col'){
  g.dunes.forEach(p=>{o+='<path d="M'+(p.x-p.w)+' '+p.y+'q'+(p.w*.5)+' '+(-p.h)+' '+p.w+' 0q'+(-p.w*.5)+' '+(p.h*.6)+' '+(-p.w)+' 0Z" fill="url(#art-sand)" opacity=".20"/>';for(let k=1;k<=3;k++)o+='<path d="M'+(p.x-p.w*.72)+' '+(p.y-p.h*.14*k)+'q'+(p.w*.52)+' '+(-p.h*.45*k)+' '+p.w*1.2+' '+(p.h*.05*k)+'" fill="none" stroke="'+(k===1?'#f1d29c':'#9b6d43')+'" stroke-width="'+(k===1?.07:.045)+'" opacity="'+(.42-k*.08)+'"/>';});
  const c=g.canyon;for(let j=0;j<8;j++){const y=c.y+c.h*(.12+j*.105);o+='<path d="M'+(c.x+c.w*.02)+' '+y+'q'+(c.w*.18)+' '+D.r(-.13,.13)+' '+(c.w*.38)+' 0t'+(c.w*.55)+' 0" stroke="'+(j%2?'#d4a46c':'#64432f')+'" stroke-width="'+(.07+(j%3)*.025)+'" fill="none" opacity=".55"/>'; }
  g.pools.forEach(p=>{for(let i=0;i<4;i++)o+=ellipse(p,p.rx*(.25+i*.16),p.ry*(.22+i*.16),'#b8e0d8',.035,.34);});
  g.palms.forEach(p=>{o+='<path d="M'+p.x+' '+(p.y-p.h*.38)+'l-.1 '+(-p.h*.52)+'" stroke="#d2ac70" stroke-width=".055"/>';for(let i=0;i<7;i++){const a=i*Math.PI*2/7,x=p.x+Math.cos(a)*.55,y=p.y-p.h+Math.sin(a)*.32;o+='<path d="M'+p.x+' '+(p.y-p.h)+'q'+(Math.cos(a)*.22)+' '+(Math.sin(a)*.1)+' '+(x-p.x)+' '+(y-(p.y-p.h))+'" stroke="#9fb36b" stroke-width=".065" fill="none"/>'; }});
  g.tents.forEach(p=>{o+='<path d="M'+(p.x+p.w*.5)+' '+(p.y+p.h*.08)+'v'+(p.h*.9)+'M'+p.x+' '+(p.y+p.h*.5)+'h'+p.w+'" stroke="#e3c18a" stroke-width=".04"/><path d="M'+(p.x+p.w*.5)+' '+(p.y+p.h*.1)+'l.18 .3" stroke="#4a3021" stroke-width=".06"/>';});
  g.waystone&& (o+='<path d="M'+(g.waystone.x-.12)+' '+(g.waystone.y+.08)+'l.24-.34l.24 .34" stroke="#e8d0a4" stroke-width=".055" fill="none"/>');
 }
 if(s.type==='tundra'){
  g.frozenLake&& (o+='<ellipse cx="'+g.frozenLake.x+'" cy="'+g.frozenLake.y+'" rx="'+g.frozenLake.rx+'" ry="'+g.frozenLake.ry+'" fill="url(#art-ice)" opacity=".34"/>');
  g.iceFields.forEach(p=>o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'" fill="url(#art-ice)" opacity=".30"/>');
  g.frozenLake&&[0,1,2].forEach((k)=>{const a=g.frozenLake;o+=crack(a.x-a.rx*.3,a.y-a.ry*.25,k*.9,Math.min(a.rx,a.ry)*.9,'#d5f4f7',.055);o+=crack(a.x+a.rx*.25,a.y+a.ry*.22,k*1.1+2.2,Math.min(a.rx,a.ry)*.65,'#427b91',.045);});
  g.iceFields.forEach(p=>{o+=crack(p.x-p.rx*.2,p.y,p.rx*.85,.8,'#e7f7f7',.055);});
  g.snowDrifts.forEach((p,i)=>{for(let k=1;k<=2;k++)o+='<path d="M'+(p.x-p.rx*.65)+' '+(p.y-p.ry*.15*k)+'q'+(p.rx*.55)+' '+(-p.ry*.28)+' '+p.rx*1.25+' 0" stroke="#f6fcfd" stroke-width=".055" opacity=".48" fill="none"/>';});
  g.pines.forEach(p=>{for(let k=0;k<3;k++){const y=p.y-p.r*.5+k*p.r*.42;o+='<path d="M'+(p.x-p.r*.36)+' '+y+'h'+(p.r*.72)+'" stroke="#789b9e" stroke-width=".055"/>'; }});
  g.rocks.forEach(p=>o+='<path d="M'+(p.x-p.r*.42)+' '+(p.y-p.r*.38)+'l'+(p.r*.25)+' '+(-p.r*.4)+'l'+(p.r*.48)+' '+p.r*.22+'" stroke="#d9e7e9" stroke-width=".055" fill="none"/>');
  g.caveMouths.forEach(p=>{const c={x:p.x+p.w/2,y:p.y+p.h/2};o+=ellipse(c,p.w*.36,p.h*.34,'#b5ced5',.09,.7);});
  g.iceBridge&& (o+='<path d="M'+g.iceBridge.x+' '+(g.iceBridge.y+g.iceBridge.h*.5)+'h'+g.iceBridge.w+'" stroke="#f6ffff" stroke-width=".055" opacity=".8"/>');
 }
 if(s.type==='harabe'){
  g.structures.forEach((b,i)=>{o+=floor(b,.30);for(let k=0;k<3;k++){const x=b.x+b.w*(.2+k*.25),y=b.y+b.h*(.28+(k%2)*.35);o+=crack(x,y,D.r(0,6.28),Math.min(b.w,b.h)*.32,'#4b4b41',.065);}o+=edge(b,'#d5c5a4',.07,.44);});
  g.plazas.forEach(p=>{o+=floor(p,.36);for(let x=p.x+.4;x<p.x+p.w;x+=.85)o+='<path d="M'+x+' '+p.y+'v'+p.h+'" stroke="#514d41" stroke-width=".035" opacity=".36"/>';for(let y=p.y+.4;y<p.y+p.h;y+=.85)o+='<path d="M'+p.x+' '+y+'h'+p.w+'" stroke="#514d41" stroke-width=".035" opacity=".36"/>';});
  g.brokenWalls.forEach(p=>{o+='<path d="M'+p.x1+' '+p.y1+'L'+p.x2+' '+p.y2+'" stroke="#b3a68d" stroke-width=".06" opacity=".55"/>';});
  g.columns.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.68)+'" fill="none" stroke="#ded1b7" stroke-width=".05"/>';});
  g.overgrowth.forEach(p=>{for(let i=0;i<5;i++){const a=i*Math.PI*2/5;o+='<path d="M'+p.x+' '+p.y+'l'+(Math.cos(a)*p.r*.7)+' '+(Math.sin(a)*p.r*.7)+'" stroke="#82945b" stroke-width=".07"/>'; }});
  g.statues.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".32" fill="#b1a38a" stroke="#514c41" stroke-width=".07"/><path d="M'+p.x+' '+(p.y-.23)+'v.45m-.14-.08h.28" stroke="#e1d2b1" stroke-width=".045"/>';});
 }
 if(s.type==='gemi'){
  const d=g.deck;o+=wood(d,.34);
  for(let y=d.y+.35;y<d.y+d.h;y+=.65){o+='<path d="M'+d.x+' '+y+'h'+d.w+'" stroke="#4e321e" stroke-width=".055" opacity=".72"/>';for(let x=d.x+.6+(Math.floor(y*10)%2)*.4;x<d.x+d.w;x+=2.1)o+='<path d="M'+x+' '+(y-.24)+'v.42" stroke="#c79c65" stroke-width=".035" opacity=".7"/>'; }
  for(let i=0;i<36;i++){const x=D.r(d.x,d.x+d.w),y=D.r(d.y,d.y+d.h);o+='<path d="M'+x+' '+y+'q.22-.06 .45 .01" stroke="#e0bb80" stroke-width=".035" opacity=".42" fill="none"/>';}
  g.hull.forEach((p,i)=>{const q=g.hull[(i+1)%g.hull.length];o+='<path d="M'+p.x+' '+p.y+'L'+q.x+' '+q.y+'" stroke="#d4a56b" stroke-width=".06" opacity=".7"/>';});
  g.rooms.forEach(b=>{o+=shadow(b,.14,.18,.28)+wood(b,.24);o+=edge(b,'#d8b987',.07,.65);for(let x=b.x+.3;x<b.x+b.w;x+=.65)o+='<path d="M'+x+' '+(b.y+.12)+'v'+(b.h-.24)+'" stroke="#523a25" stroke-width=".035" opacity=".55"/>';});
  g.masts.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.7)+'" fill="none" stroke="#d9b67e" stroke-width=".08"/><circle cx="'+p.x+'" cy="'+p.y+'" r=".1" fill="#302318"/>';});
  g.sails.forEach(p=>{for(let k=1;k<=5;k++){const y=p.y+p.h*k/6;o+='<path d="M'+(p.x+p.w*.08)+' '+y+'q'+(p.w*.42)+' .16 '+(p.w*.84)+' 0" stroke="#8a7960" stroke-width=".04" opacity=".58" fill="none"/>'; }o+='<path d="M'+(p.x+p.w*.5)+' '+p.y+'v'+p.h+'" stroke="#897a63" stroke-width=".05"/>';});
  g.cannons.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".22" fill="#666b67" stroke="#d0c0a2" stroke-width=".05"/><path d="M'+(p.x-.2)+' '+p.y+'h.4" stroke="#191c1c" stroke-width=".06"/>';});
  g.cargo.forEach(p=>{o+='<path d="M'+p.x+' '+(p.y+.18)+'h.78M'+p.x+' '+(p.y+.36)+'h.78" stroke="#d0a36a" stroke-width=".05"/>';});
  g.wheel&& (o+='<circle cx="'+g.wheel.x+'" cy="'+g.wheel.y+'" r="'+(g.wheel.r*.68)+'" fill="none" stroke="#d8b47b" stroke-width=".055"/>');
 }
 if(s.type==='malikane'){
  o+=stone(g.mainHall,.26)+stone(g.wings[0],.22)+stone(g.wings[1],.22);
  o+=floor(g.courtyard,.48);
  g.rooms.forEach((b,i)=>{o+=floor(b,.35)+edge(b,'#dfd0b5',.075,.62);for(let x=b.x+.4;x<b.x+b.w;x+=.78)o+='<path d="M'+x+' '+(b.y+.12)+'v'+(b.h-.24)+'" stroke="#765e4b" stroke-width=".035" opacity=".45"/>';});
  g.walls.forEach(p=>{o+='<path d="M'+p.join(' ')+'" stroke="#d1c2a8" stroke-width=".06" opacity=".55"/>';});
  g.gardens.forEach((b,i)=>{for(let x=b.x+.4;x<b.x+b.w;x+=.75)for(let y=b.y+.4;y<b.y+b.h;y+=.65)o+='<circle cx="'+x+'" cy="'+y+'" r=".16" fill="'+(i%2?'#759053':'#829b5b')+'" stroke="#31482f" stroke-width=".035"/>';});
  for(let a=0;a<12;a++){const q=a*Math.PI/6,x=g.fountain.x+Math.cos(q)*g.fountain.r*.7,y=g.fountain.y+Math.sin(q)*g.fountain.r*.7;o+='<path d="M'+g.fountain.x+' '+g.fountain.y+'L'+x+' '+y+'" stroke="#c4e4dd" stroke-width=".045" opacity=".55"/>'; }
  g.hedges.forEach(b=>{for(let x=b.x+.3;x<b.x+b.w;x+=.55)o+='<circle cx="'+x+'" cy="'+(b.y+b.h*.5)+'" r=".17" fill="#63834a" stroke="#263c28" stroke-width=".035"/>';});
  o+='<circle cx="'+g.fountain.x+'" cy="'+g.fountain.y+'" r="'+(g.fountain.r*.5)+'" fill="none" stroke="#d7e6d6" stroke-width=".06"/>';
 }
 if(s.type==='kale_alti_zindan'){
  g.rooms.forEach((b,i)=>{o+=floor(b,.27)+stone(b,.21);o+=edge(b,'#b9ab98',.055,.5);for(let x=b.x+.38;x<b.x+b.w;x+=.82)o+='<path d="M'+x+' '+(b.y+.12)+'v'+(b.h-.24)+'" stroke="#17191b" stroke-width=".04" opacity=".55"/>';});
  g.corridors.forEach(p=>{const pts=pathDensify(p,.65);pts.forEach((a,i)=>{if(i%2===0)o+='<path d="M'+(a.x-.25)+' '+(a.y-.12)+'l.5 .24" stroke="#d3c4aa" stroke-width=".045" opacity=".42"/>';});});
  g.cells.forEach(b=>{for(let x=b.x+.18;x<b.x+b.w;x+=.2)o+='<path d="M'+x+' '+b.y+'v'+b.h+'" stroke="#c8c0ac" stroke-width=".045" opacity=".7"/>';o+='<path d="M'+b.x+' '+(b.y+.08)+'h'+b.w+'" stroke="#d9c9ac" stroke-width=".065"/>';});
  g.crypts.forEach(b=>{o+=shadow(b,.12,.15,.3);o+='<path d="M'+(b.x+.12)+' '+(b.y+.18)+'h'+(b.w-.24)+'v'+(b.h-.36)+'h'+(-b.w+.24)+'Z" fill="none" stroke="#c5b49b" stroke-width=".07"/><path d="M'+(b.x+b.w*.5)+' '+(b.y+.22)+'v'+(b.h-.44)+'" stroke="#b0a18c" stroke-width=".05"/>';});
  g.oubliettes.forEach(p=>{o+=ellipse(p,p.r*.65,p.r*.65,'#c1a885',.07,.7);});
  g.guardPosts.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".42" fill="#e5a25c" opacity=".1" filter="url(#glow)"/><circle cx="'+p.x+'" cy="'+p.y+'" r=".16" fill="#e0a15f" stroke="#e3c58e" stroke-width=".04"/>';});
  g.tortureProps.forEach(p=>{if(p.kind==='rack')o+='<path d="M'+(p.x-.38)+' '+(p.y-.22)+'v.44m.76-.44v.44m-.76-.22h.76" stroke="#d0a46c" stroke-width=".075"/>';});
  g.waterChannels.forEach(p=>{const pts=pathDensify(p,.5);pts.forEach((a,i)=>{if(i%2===0)o+='<path d="M'+a.x+' '+a.y+'q.15-.08 .3 0" stroke="#9dc9ce" stroke-width=".055" fill="none"/>';});});
 }
 if(s.type==='tarikat_mabedi'){
  g.rooms.forEach((b,i)=>{o+=floor(b,.26)+stone(b,.12);o+=edge(b,'#bba17e',.06,.5);for(let x=b.x+.4;x<b.x+b.w;x+=.85)o+='<path d="M'+x+' '+(b.y+.15)+'v'+(b.h-.3)+'" stroke="#9b8172" stroke-width=".035" opacity=".38"/>';});
  const cx=g.ritualHall.x+g.ritualHall.w/2,cy=g.ritualHall.y+g.ritualHall.h/2;
  for(let r=1;r<=4;r++)o+=ellipse({x:cx,y:cy},r*.72,r*.55,'#d4a86c',.055,.5);
  for(let i=0;i<8;i++){const a=i*Math.PI/4,x=cx+Math.cos(a)*g.ritualHall.w*.27,y=cy+Math.sin(a)*g.ritualHall.h*.29;o+='<path d="M'+cx+' '+cy+'L'+x+' '+y+'" stroke="#b78d69" stroke-width=".045" opacity=".65"/><circle cx="'+x+'" cy="'+y+'" r=".1" fill="#e2bd8d"/>'; }
  // Ritüel ışınları altar yüzeyinden geçse bile son çizim katmanı sunak taşını kapatır.
  // Böylece altındaki geometrik desen sunağın üstüne basılmaz; sunak kendi işlemesini en son alır.
  o+='<rect x="'+g.altar.x+'" y="'+g.altar.y+'" width="'+g.altar.w+'" height="'+g.altar.h+'" fill="#a98a76" stroke="#24151f" stroke-width=".12"/>';
  o+='<path d="M'+(g.altar.x+.12)+' '+(g.altar.y+.12)+'h'+(g.altar.w-.24)+'M'+(g.altar.x+g.altar.w*.5)+' '+(g.altar.y+.08)+'v'+(g.altar.h-.16)+'" stroke="#e2ccb0" stroke-width=".05"/>';
  g.braziers.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".8" fill="#ff8d40" opacity=".13" filter="url(#glow)"/><path d="M'+p.x+' '+(p.y+.1)+'q-.18-.25 0-.4q.18 .15 0 .4" fill="#ffc66f"/>';});
  g.cells.forEach(b=>{for(let x=b.x+.18;x<b.x+b.w;x+=.22)o+='<path d="M'+x+' '+b.y+'v'+b.h+'" stroke="#c5b49a" stroke-width=".04"/>';});
  g.guardPosts.forEach(p=>{o+='<path d="M'+(p.x-.28)+' '+(p.y+.28)+'l.56-.56M'+(p.x-.28)+' '+(p.y-.28)+'l.56 .56" stroke="#d3b28b" stroke-width=".055"/>';});
  g.wardStones.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".48" fill="none" stroke="#d5b88e" stroke-width=".065"/><path d="M'+p.x+' '+(p.y-.3)+'v.6m-.3-.3h.6" stroke="#e4c79a" stroke-width=".055"/>';});
 }
 return o;
}
function pathDensify(p,step){
 const out=[];for(let i=1;i<p.length;i++){const a=p[i-1],b=p[i],n=Math.max(1,Math.ceil(Math.hypot(b.x-a.x,b.y-a.y)/step));for(let k=0;k<n;k++){const t=k/n;out.push({x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t});}}out.push(p[p.length-1]);return out;
}


function renderIllustratedProps(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'illustrated-props-v1.8'),o=[];
 const rockP=['#363b3a','#777b75','#a8a89a','#d2c9b3'];
 const woodP=['#3e2718','#82502b','#bd8851','#e0b77d'];
 const stoneP=['#383944','#777984','#aeb0ae','#e1d8c6'];
 const R=(b)=>({x:b.x,y:b.y,w:b.w,h:b.h});
 const beam=(x1,y1,x2,y2,w=.1,c='#68462a')=>'<path d="M'+x1+' '+y1+'L'+x2+' '+y2+'" stroke="'+c+'" stroke-width="'+w+'" stroke-linecap="round"/>';
 const box=(x,y,w,h,fill,stroke='#211d1a',sw=.07,rx=.06)=>'<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx="'+rx+'" fill="'+fill+'" stroke="'+stroke+'" stroke-width="'+sw+'"/>';
 const plank=(x,y,w,h,rows=3)=>{let z=box(x,y,w,h,'#81552f','#342319',.07,.04);for(let j=1;j<rows;j++)z+=beam(x,y+h*j/rows,x+w,y+h*j/rows,.035,'#d0a06a');for(let xx=x+.35;xx<x+w;xx+=.8)z+='<circle cx="'+xx+'" cy="'+(y+.12)+'" r=".035" fill="#d2aa75"/>';return z;};
 const torch=(x,y)=>'<circle cx="'+x+'" cy="'+y+'" r=".8" fill="url(#fire)" opacity=".42"/><path d="M'+x+' '+(y+.22)+'l-.08-.38l.16-.28l.12.28l-.08.38" fill="#ffd27a" stroke="#a75b2e" stroke-width=".045"/>';
 const book=(x,y,c)=>'<rect x="'+x+'" y="'+y+'" width=".20" height=".48" rx=".025" fill="'+c+'" stroke="#302019" stroke-width=".025"/><path d="M'+(x+.04)+' '+(y+.05)+'v.36" stroke="#e0c28a" stroke-width=".025"/>';
 const smallTable=(x,y,w=.9,h=.55)=>box(x,y,w,h,'#8b5a32','#3a2517',.08,.04)+beam(x+.12,y+.12,x+w-.12,y+.12,.035,'#d4ad77');
 const shrub=(x,y,r=.4)=>'<circle cx="'+(x+.06)+'" cy="'+(y+.06)+'" r="'+r+'" fill="#142918" opacity=".3"/><circle cx="'+x+'" cy="'+y+'" r="'+r+'" fill="#315b32" stroke="#1f3923" stroke-width=".04"/><circle cx="'+(x-r*.22)+'" cy="'+(y-r*.25)+'" r="'+(r*.55)+'" fill="#5b8741"/><circle cx="'+(x+r*.2)+'" cy="'+(y-r*.12)+'" r="'+(r*.34)+'" fill="#78994e"/>';
 if(s.type==='kale'){
  g.walls.forEach(w=>{
   const x1=w[0],y1=w[1],x2=w[2],y2=w[3],len=Math.hypot(x2-x1,y2-y1),n=Math.floor(len/.85);
   for(let i=0;i<=n;i++){const t=(i+.5)/(n+1),x=x1+(x2-x1)*t,y=y1+(y2-y1)*t,cr={x:x-.22,y:y-.40,w:.44,h:.8};if(g.towers.some(q=>boxOverlap(cr,pointBox(q,q.r),.08))||boxOverlap(cr,g.gatehouse,.06)||boxOverlap(cr,g.bridge,.06))continue;o.push('<rect x="'+cr.x+'" y="'+cr.y+'" width="'+cr.w+'" height="'+cr.h+'" fill="#b0aa9e" stroke="#45444a" stroke-width=".05"/>');}
  });
  [g.keep,g.barracks,g.stables,g.gatehouse].forEach((b,i)=>{
   const roofY=b.y-.16,rows=Math.max(2,Math.floor(b.w/.9));
   for(let j=0;j<rows;j++){const x=b.x+.18+j*(b.w-.36)/rows;o.push(beam(x,roofY,x+.2,roofY-.18,.07,i===2?'#6f5037':'#5a5355'));}
   o.push(box(b.x+.12,b.y+.2,.18,.2,'#2b2b35','#c4b49a',.035,.02));
   o.push(box(b.x+b.w-.3,b.y+.2,.18,.2,'#2b2b35','#c4b49a',.035,.02));
  });
  const yard=g.trainingYard;
  if(yard){for(let i=0;i<3;i++){const x=yard.x+yard.w*(.2+i*.3),y=yard.y+yard.h*.52;o.push('<ellipse cx="'+x+'" cy="'+(y+.18)+'" rx=".34" ry=".16" fill="#090b0e" opacity=".25"/>');o.push(box(x-.11,y-.42,.22,.75,'#7b5535','#2c2118',.06,.08));o.push('<circle cx="'+x+'" cy="'+(y-.53)+'" r=".19" fill="#b58a57" stroke="#33271d" stroke-width=".06"/>');o.push(beam(x-.36,y-.2,x+.36,y-.2,.09,'#6e4727'));o.push(beam(x-.28,y+.1,x+.28,y+.1,.06,'#b98d5e'));}}
  g.stables&&[0,1,2].forEach(i=>{const x=g.stables.x+.25+i*(g.stables.w-.5)/3;o.push(beam(x,g.stables.y+.22,x,g.stables.y+g.stables.h-.2,.08,'#382719'));o.push('<ellipse cx="'+(x+.35)+'" cy="'+(g.stables.y+g.stables.h*.58)+'" rx=".28" ry=".18" fill="#5e4937"/><circle cx="'+(x+.58)+'" cy="'+(g.stables.y+g.stables.h*.52)+'" r=".11" fill="#8c7153"/>');});
  g.well&&o.push(beam(g.well.x-.5,g.well.y-g.well.r-.15,g.well.x+.5,g.well.y-g.well.r-.15,.11,'#714c2d')+beam(g.well.x,g.well.y-g.well.r-.15,g.well.x,g.well.y-g.well.r+.38,.055,'#d1b27e'));
  g.siegeEngines.forEach(v=>{o.push(beam(v.x-.5,v.y-.35,v.x+.5,v.y+.35,.13,'#32241a'));o.push(beam(v.x+.5,v.y-.35,v.x-.5,v.y+.35,.13,'#32241a'));o.push(beam(v.x,v.y-.4,v.x,v.y+.2,.12,'#a77b49'));o.push('<circle cx="'+v.x+'" cy="'+v.y+'" r=".12" fill="#d3b27c"/>');});
  g.towers.forEach(t=>{for(let i=0;i<8;i++){const a=i*Math.PI/4,x=t.x+Math.cos(a)*t.r*.83,y=t.y+Math.sin(a)*t.r*.83;o.push('<circle cx="'+x+'" cy="'+y+'" r=".055" fill="#e1d9c9"/>');}});
  o.push(torch(g.gatehouse.x+g.gatehouse.w*.5,g.gatehouse.y+.2));
 }
 if(s.type==='maden'){
  g.outcrops.forEach((p,i)=>o.push(rock(D,p.x,p.y,p.r,rockP,i%4===0)));
  const chambers=g.chambers.filter(c=>c.kind!=='underground-lake');
  chambers.forEach((c,ci)=>{
   for(let i=0;i<3;i++){const x=c.x+D.r(-c.rx*.30,c.rx*.30),y=c.y+D.r(-c.ry*.28,c.ry*.28);if(g.oreVeins.some(v=>Math.hypot(v.x-x,v.y-y)<v.r+.52)||g.crystals.some(v=>Math.hypot(v.x-x,v.y-y)<.58)||g.props.some(v=>Math.hypot(v.x-x,v.y-y)<.9))continue;o.push('<path d="M'+x+' '+(y+.25)+'l.15-.58l.17 .32l.18-.62l.18 .88Z" fill="#77776e" stroke="#343330" stroke-width=".04"/>');}
  });
  g.supportFrames.forEach(f=>{o.push('<ellipse cx="'+f.x+'" cy="'+f.y+'" rx=".62" ry=".18" fill="none" stroke="#c89b65" stroke-width=".045" opacity=".6"/>');});
  g.carts.forEach(c=>{for(let i=0;i<3;i++){const x=c.x-.3+i*.3,y=c.y-.12;o.push(rock(D,x,y,.16,['#493e31','#9a7040','#b58b52','#e0c18c'],false));}});
 }
 if(s.type==='kanalizasyon'){
  g.pumpStations.forEach(p=>{o.push('<circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.82)+'" fill="none" stroke="#d6c5a4" stroke-width=".11"/><circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.24)+'" fill="#b2a181" stroke="#363533" stroke-width=".06"/>');for(let i=0;i<6;i++){const a=i*Math.PI/3,x=p.x+Math.cos(a)*p.r*.58,y=p.y+Math.sin(a)*p.r*.58;o.push('<circle cx="'+x+'" cy="'+y+'" r=".045" fill="#d4c4a3"/>');}});
  g.pipes.forEach(p=>{o.push(beam(p.x,p.y-.18,p.x+p.len,p.y-.18,.06,'#c2b28f'));for(let x=p.x+.6;x<p.x+p.len;x+=1.6)o.push(box(x-.08,p.y-.34,.16,.34,'#7d7462','#2d2a26',.04,.03));});
  g.ladders.forEach(l=>{o.push('<path d="M'+(l.x-.27)+' '+l.y+'v'+l.h+'M'+(l.x+.27)+' '+l.y+'v'+l.h+'" stroke="#b5a27f" stroke-width=".085"/>');});
  for(let i=0;i<10;i++){const x=D.r(2,W-2),y=D.r(2,H-2);if(g.walkways.some(w=>rectContainsPoint(w,{x,y},.1)))continue;o.push('<path d="M'+x+' '+y+'q.28-.18 .48 0q-.18 .18-.48 0Z" fill="#303f38" stroke="#b0a58a" stroke-width=".035"/>');}
 }
 if(s.type==='buyucu_kulesi'){
  g.rooms.forEach((b,i)=>{
   if(i===0||i===3){for(let row=0;row<2;row++)for(let col=0;col<Math.max(2,Math.floor(b.w/.35));col++){const x=b.x+.22+col*.32,y=b.y+.2+row*(b.h*.55);o.push(book(x,y,['#7e3b3f','#355a76','#9b7940','#65734b'][col%4]));}}
   if(i===1){for(let v=0;v<5;v++){const x=b.x+.35+v*.42,y=b.y+b.h*.66;o.push('<path d="M'+x+' '+(y+.2)+'l-.04-.32q.04-.22 .18-.22q.16 0 .2 .22l-.04 .32Z" fill="'+['#5ab9c1','#b18ad6','#8dbd75'][v%3]+'" stroke="#282330" stroke-width=".04"/><circle cx="'+(x+.1)+'" cy="'+(y-.4)+'" r=".035" fill="#e4d7bb"/>');}}
   if(i===2){smallTable(b.x+b.w*.25,b.y+b.h*.45,.9,.5);o.push('<path d="M'+(b.x+b.w*.7)+' '+(b.y+b.h*.55)+'q.5-.5 .9 0q-.45 .55-.9 0Z" fill="#a7d4e2" opacity=".62"/>');}
  });
  for(let i=0;i<12;i++){const a=i*Math.PI/6,x=g.cx+Math.cos(a)*g.outerR*.62,y=g.cy+Math.sin(a)*g.outerR*.62;o.push('<circle cx="'+x+'" cy="'+y+'" r=".075" fill="#d5c3e4" stroke="#59486b" stroke-width=".035"/>');}
  o.push('<path d="M'+(g.cx-g.innerR*.34)+' '+g.cy+'q'+(g.innerR*.34)+' '+(-g.innerR*.18)+' '+(g.innerR*.68)+' 0q'+(-g.innerR*.34)+' '+(g.innerR*.18)+' '+(-g.innerR*.68)+' 0Z" fill="#5e4a72" stroke="#d6bce9" stroke-width=".07"/>');
 }
 if(s.type==='bataklik'){
  g.pools.forEach(p=>{for(let i=0;i<4;i++){const a=i*Math.PI/2+.6,x=p.x+Math.cos(a)*p.rx*.45,y=p.y+Math.sin(a)*p.ry*.45;o.push('<path d="M'+x+' '+y+'q.35-.22 .62-.04q-.18 .36-.62 .04Z" fill="#517d4b" stroke="#243b2c" stroke-width=".035"/><path d="M'+x+' '+y+'l.48-.12" stroke="#b4bd7b" stroke-width=".035"/>');}});
  g.deadTrees.forEach(p=>{for(let i=0;i<4;i++){const a=i*Math.PI/2,x=p.x+Math.cos(a)*.55,y=p.y+Math.sin(a)*.48;o.push(beam(p.x,p.y,x,y,.095,'#4b3424'));o.push('<circle cx="'+x+'" cy="'+y+'" r=".1" fill="#6e4d30"/>');}});
  g.stiltHuts.forEach(h=>{for(let x=h.x+.25;x<h.x+h.w-.12;x+=.25)o.push(beam(x,h.y+h.h*.5,x,h.y+h.h,.04,'#b38959'));o.push(beam(h.x+.12,h.y+h.h*.55,h.x+h.w-.12,h.y+h.h*.55,.07,'#d0aa73'));});
  g.reeds.forEach(p=>{for(let i=0;i<2;i++){const a=p.a+i*.9,x=p.x+Math.cos(a)*.2,y=p.y-.35;o.push('<path d="M'+p.x+' '+p.y+'q'+(x-p.x)+' -.18 '+(x-p.x)+' -.42" fill="none" stroke="#a0a66b" stroke-width=".045"/>');}});
 }
 if(s.type==='col'){
  g.rocks.forEach(p=>o.push(rock(D,p.x,p.y,p.r, ['#60472f','#a37c53','#c69c6a','#e3c18b'],false)));
  g.tents.forEach(p=>{o.push(beam(p.x+p.w*.5,p.y+.08,p.x+p.w*.5,p.y+p.h-.08,.045,'#453122'));o.push('<path d="M'+(p.x+p.w*.5)+' '+(p.y+p.h*.15)+'l'+(p.w*.14)+' '+(p.h*.38)+'l'+(-p.w*.14)+' '+(p.h*.25)+'" fill="none" stroke="#f2d4a4" stroke-width=".045"/>');});
  g.well&&o.push('<path d="M'+(g.well.x-g.well.r*.55)+' '+(g.well.y-.1)+'h'+(g.well.r*1.1)+'M'+(g.well.x-g.well.r*.38)+' '+(g.well.y+.17)+'h'+(g.well.r*.76)+'" stroke="#e0c08c" stroke-width=".07"/>');
  for(let i=0;i<24;i++){const x=D.r(.5,W-.5),y=D.r(.5,H-.5);if(Math.hypot(x-g.oasis.x,y-g.oasis.y)<4||g.tents.some(t=>rectContainsPoint(t,{x,y},.3)))continue;o.push('<ellipse cx="'+x+'" cy="'+y+'" rx=".035" ry=".08" transform="rotate(35 '+x+' '+y+')" fill="#6e573d" opacity=".5"/>');}
 }
 if(s.type==='tundra'){
  g.pines.forEach((p,i)=>o.push(pine(s,p,i+500)));
  g.rocks.forEach(p=>o.push(rock(D,p.x,p.y,p.r,['#41525b','#859ba4','#cbd9dd','#f0f7f8'],false)));
  g.caveMouths.forEach(p=>{for(let i=0;i<6;i++){const x=p.x+p.w*(.1+i*.16);o.push('<path d="M'+x+' '+(p.y+p.h*.6)+'l.1.3l.16-.18" stroke="#e0f0f3" stroke-width=".055"/>');}});
  g.frozenLake&&o.push('<path d="M'+(g.frozenLake.x-g.frozenLake.rx*.7)+' '+(g.frozenLake.y+g.frozenLake.ry*.2)+'q'+(g.frozenLake.rx*.6)+' '+(-g.frozenLake.ry*.35)+' '+(g.frozenLake.rx*1.3)+' 0" stroke="#f6ffff" stroke-width=".09" fill="none" opacity=".72"/>');
 }
 if(s.type==='harabe'){
  g.debris.forEach(p=>o.push(rock(D,p.x,p.y,p.r,['#494c45','#8e8b7b','#bdb6a1','#ded3bb'],true)));
  g.structures.forEach(b=>{for(let i=0;i<5;i++){const x=b.x+b.w*(.12+i*.17),y=b.y+b.h*(.2+(i%2)*.55);o.push('<path d="M'+x+' '+y+'l.28-.24l.18.28" stroke="#423f38" stroke-width=".055" fill="none"/>');}});
  g.overgrowth.forEach(p=>o.push(shrub(p.x,p.y,p.r*.68)));
 }
 if(s.type==='gemi'){
  g.rooms.forEach(b=>{
   const x=b.x+b.w/2,y=b.y+b.h/2;
   if(b.kind==='captain'||b.kind==='chart-room'){o.push(smallTable(x-.5,y-.28,1,.56));o.push('<circle cx="'+x+'" cy="'+y+'" r=".18" fill="none" stroke="#d9bd83" stroke-width=".05"/><path d="M'+x+' '+(y-.14)+'v.28m-.14-.14h.28" stroke="#e1d0ad" stroke-width=".04"/>');}
   if(b.kind==='galley'){o.push(box(x-.3,y-.3,.6,.6,'#343538','#b49a70',.07,.03));o.push('<circle cx="'+x+'" cy="'+y+'" r=".18" fill="#8b4d2f" stroke="#d8b27e" stroke-width=".05"/>');}
   if(b.kind==='crew'){for(let i=0;i<2;i++){const by=b.y+.25+i*.46;o.push(box(b.x+.22,by,b.w*.55,.32,'#745239','#2c2118',.055,.05));o.push('<path d="M'+(b.x+.24)+' '+(by+.07)+'h'+(b.w*.5)+'" stroke="#d5b88a" stroke-width=".05"/>');}}
  });
  g.masts.forEach(p=>{for(let i=0;i<8;i++){const a=i*Math.PI/4,x=p.x+Math.cos(a)*p.r*.8,y=p.y+Math.sin(a)*p.r*.8;o.push('<circle cx="'+x+'" cy="'+y+'" r=".05" fill="#e0c18b"/>');}});
  g.hatches.forEach(b=>{for(let i=0;i<4;i++)o.push(beam(b.x+.2,b.y+.15+i*.2,b.x+b.w-.2,b.y+.15+i*.2,.04,'#d0aa72'));});
 }
 if(s.type==='malikane'){
  g.rooms.forEach(b=>{
   const x=b.x+b.w/2,y=b.y+b.h/2,k=b.kind;
   if(k==='library'){for(let i=0;i<4;i++){const by=b.y+.18+i*.24;o.push(box(b.x+.18,by,b.w-.36,.16,'#61432e','#2e221a',.04,.02));for(let j=0;j<Math.floor((b.w-.5)/.24);j++)o.push(book(b.x+.23+j*.24,by-.12,['#7d3938','#435d7f','#9d7a3b'][j%3]));}}
   else if(k==='guest'||k==='servants'){for(let i=0;i<2;i++){const bx=b.x+.2+i*(b.w*.48);o.push(box(bx,y-.28,b.w*.39,.75,'#72523e','#38271b',.05,.04));o.push(box(bx+.08,y-.2,b.w*.39-.16,.24,'#b99a7a','#5a4435',.04,.03));}}
   else if(k==='study'){o.push(smallTable(x-.48,y-.25,.96,.54));o.push('<path d="M'+(x-.3)+' '+(y-.13)+'h.6m-.6 .1h.48" stroke="#e0cca6" stroke-width=".04"/>');}
   else if(k==='dining'){o.push(smallTable(x-.55,y-.3,1.1,.62));for(let i=0;i<4;i++){const a=i*Math.PI/2,cx=x+Math.cos(a)*.72,cy=y+Math.sin(a)*.45;o.push('<rect x="'+(cx-.1)+'" y="'+(cy-.1)+'" width=".2" height=".2" rx=".04" fill="#68462d" stroke="#271b13" stroke-width=".03"/>');}}
   else if(k==='ballroom'){o.push('<ellipse cx="'+x+'" cy="'+y+'" rx="'+(b.w*.29)+'" ry="'+(b.h*.25)+'" fill="none" stroke="#d4bc90" stroke-width=".07"/><path d="M'+(x-b.w*.2)+' '+y+'h'+(b.w*.4)+'m'+(-b.w*.2)+' '+(-b.h*.18)+'v'+(b.h*.36)+'" stroke="#c3aa82" stroke-width=".05"/>');}
  });
  g.gardens.forEach(b=>{for(let x=b.x+.3;x<b.x+b.w-.2;x+=.65)for(let y=b.y+.3;y<b.y+b.h-.2;y+=.62)o.push(shrub(x,y,.22));});
  g.fountain&&o.push('<circle cx="'+g.fountain.x+'" cy="'+g.fountain.y+'" r="'+(g.fountain.r*.22)+'" fill="#d8e9da" stroke="#eff6df" stroke-width=".055"/>');
 }
 if(s.type==='kale_alti_zindan'){
  g.crypts.forEach(b=>{o.push(box(b.x+.12,b.y+.15,b.w-.24,b.h-.3,'#69616a','#231f25',.08,.08));o.push('<path d="M'+(b.x+.34)+' '+(b.y+.35)+'h'+(b.w-.68)+'m'+(b.x+b.w*.5)+' '+(b.y+.25)+'v'+(b.h-.5)+'" stroke="#d4c3aa" stroke-width=".06"/>');});
  g.rooms.forEach(b=>{if(b.kind==='chapel'){const x=b.x+b.w*.5,y=b.y+b.h*.5;o.push('<path d="M'+x+' '+(y-.75)+'l.45 .45l-.45 .45l-.45-.45Z" fill="#9a83a6" stroke="#d9bf9e" stroke-width=".05"/>');}if(b.kind==='guard-post'){o.push(smallTable(b.x+.35,b.y+.3,.9,.52));}});
  g.cells.forEach(b=>{o.push('<path d="M'+(b.x+.08)+' '+(b.y+b.h*.5)+'h'+(b.w-.16)+'" stroke="#a5a097" stroke-width=".045"/>');});
 }
 if(s.type==='tarikat_mabedi'){
  g.archive&&[0,1,2,3].forEach(i=>{const y=g.archive.y+.32+i*.42;o.push(box(g.archive.x+.18,y,g.archive.w-.36,.18,'#654739','#261c1b',.04,.025));for(let j=0;j<Math.floor((g.archive.w-.5)/.25);j++)o.push(book(g.archive.x+.25+j*.25,y-.11,['#74373c','#445e7d','#a17b3c'][j%3]));});
  g.initiation&&o.push('<ellipse cx="'+(g.initiation.x+g.initiation.w*.5)+'" cy="'+(g.initiation.y+g.initiation.h*.5)+'" rx="'+(g.initiation.w*.27)+'" ry="'+(g.initiation.h*.28)+'" fill="none" stroke="#c39a75" stroke-width=".07"/>');
  g.idol&&o.push('<path d="M'+(g.idol.x-.22)+' '+(g.idol.y+.25)+'l.22-.78l.22 .78Z" fill="#be9772" stroke="#2a1e27" stroke-width=".05"/><circle cx="'+g.idol.x+'" cy="'+(g.idol.y-.05)+'" r=".1" fill="#e5b77d"/>');
  g.cells.forEach(b=>{o.push(box(b.x+.14,b.y+.16,b.w-.28,b.h-.32,'#24212a','#a88d70',.045,.02));});
 }
 return o.join('');
}

function renderExtendedLandmarks(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'extended-landmarks');let o='';
 if(s.type==='kale'&&g.trainingYard){
  const b=g.trainingYard;o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" rx=".12" fill="#8b805f" stroke="#35352e" stroke-width=".09"/>';
  for(let i=0;i<3;i++){const x=b.x+b.w*(.2+i*.3),y=b.y+b.h*.52;o+='<circle cx="'+x+'" cy="'+y+'" r=".48" fill="none" stroke="#c4b486" stroke-width=".08"/><path d="M'+x+' '+(y-.7)+'v1.4M'+(x-.7)+' '+y+'h1.4" stroke="#c4b486" stroke-width=".05"/>';}
  const a=g.armory;o+='<rect x="'+a.x+'" y="'+a.y+'" width="'+a.w+'" height="'+a.h+'" fill="#66574a" stroke="#282522" stroke-width=".1"/><path d="M'+(a.x+a.w*.18)+' '+(a.y+a.h*.25)+'h'+(a.w*.64)+'M'+(a.x+a.w*.18)+' '+(a.y+a.h*.5)+'h'+(a.w*.64)+'" stroke="#c0a17a" stroke-width=".06"/>';
 }
 if(s.type==='maden')g.props.forEach(p=>{if(p.kind==='crane')o+='<path d="M'+(p.x-.7)+' '+(p.y+.75)+'v-1.5h1.4M'+p.x+' '+(p.y-.75)+'v.85m-.45 0h.9" stroke="#8e6b43" stroke-width=".16" fill="none"/>';else if(p.kind==='ore-pile')o+='<path d="M'+(p.x-.65)+' '+(p.y+.35)+'l.35-.65l.4.3l.35-.8l.45 1.15Z" fill="#a47c4b" stroke="#443326" stroke-width=".06"/>';else o+='<path d="M'+(p.x-.5)+' '+(p.y-.35)+'h1v.55h-1ZM'+(p.x-.35)+' '+(p.y+.2)+'v.28m.7-.28v.28" fill="#704b2b" stroke="#2b2119" stroke-width=".07"/>';});
 if(s.type==='kanalizasyon')g.pumpStations.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#343a38" stroke="#b2a58a" stroke-width=".10"/><circle cx="'+p.x+'" cy="'+p.y+'" r="'+(p.r*.48)+'" fill="#47747b" stroke="#252d30" stroke-width=".07"/><path d="M'+(p.x-p.r*.65)+' '+p.y+'h'+(p.r*1.3)+'M'+p.x+' '+(p.y-p.r*.65)+'v'+(p.r*1.3)+'" stroke="#b2a58a" stroke-width=".07"/>';});
 if(s.type==='buyucu_kulesi'&&g.observatory){const p=g.observatory;o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#4d5667" stroke="#d0c4ab" stroke-width=".10"/>';g.telescopes.forEach(t=>{const x=t.x,y=t.y,a=t.angle*Math.PI/180;o+='<path d="M'+(x-Math.cos(a)*.8)+' '+(y-Math.sin(a)*.8)+'L'+(x+Math.cos(a)*.8)+' '+(y+Math.sin(a)*.8)+'" stroke="#d0bd94" stroke-width=".16"/><circle cx="'+x+'" cy="'+y+'" r=".16" fill="#a7c7d4"/>';});}
 if(s.type==='bataklik'){
  g.stiltHuts.forEach(h=>{o+='<path d="M'+(h.x+.25)+' '+(h.y+h.h)+'v.65m'+(h.w-.5)+' 0v-.65m'+(-h.w+.5)+' 0h'+(h.w-.5)+'" stroke="#4b3828" stroke-width=".12"/><path d="M'+h.x+' '+(h.y+h.h*.45)+'l'+(h.w*.5)+' '+(-h.h*.45)+'l'+(h.w*.5)+' '+(h.h*.45)+'Z" fill="#786044" stroke="#2d251c" stroke-width=".09"/><rect x="'+(h.x+.12)+'" y="'+(h.y+h.h*.45)+'" width="'+(h.w-.24)+'" height="'+(h.h*.55)+'" fill="#62482e" stroke="#2d251c" stroke-width=".08"/>';});
  g.bogLights.forEach(p=>{o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".48" fill="#9bcf9b" opacity=".10"/><circle cx="'+p.x+'" cy="'+p.y+'" r=".13" fill="#b4e7a0" stroke="#e0edb7" stroke-width=".04"/>';});
 }
 if(s.type==='col'&&g.waystone){const p=g.waystone;o+='<path d="M'+p.x+' '+(p.y-p.r)+'l'+(p.r*.7)+' '+(p.r*1.7)+'h'+(-p.r*1.4)+'Z" fill="#8b7657" stroke="#493c2d" stroke-width=".1"/><path d="M'+(p.x-.2)+' '+(p.y-.15)+'l.2-.28l.2 .28m-.2 0v.3" stroke="#dbc49a" stroke-width=".06" fill="none"/>';}
 if(s.type==='tundra'&&g.beacon){const p=g.beacon;o+='<circle cx="'+p.x+'" cy="'+p.y+'" r="'+p.r+'" fill="#506777" stroke="#d1e6eb" stroke-width=".10"/><path d="M'+p.x+' '+(p.y-p.r*.78)+'l.25 '+(p.r*1.55)+'h-.5Z" fill="#e0a96c"/>';const b=g.iceBridge;o+='<rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" rx=".12" transform="rotate('+b.angle+' '+(b.x+b.w/2)+' '+(b.y+b.h/2)+')" fill="#d7eef1" stroke="#537b8b" stroke-width=".08"/>';for(let x=b.x+.3;x<b.x+b.w;x+=.45)o+='<path d="M'+x+' '+b.y+'v'+b.h+'" stroke="#84aebb" stroke-width=".035"/>';}
 if(s.type==='harabe')g.monuments.forEach(p=>{if(p.kind==='obelisk')o+='<path d="M'+p.x+' '+(p.y-p.h)+'l.42 '+p.h+'h-.84Z" fill="#b0a48c" stroke="#4a493f" stroke-width=".08"/>';else o+='<path d="M'+(p.x-.55)+' '+(p.y+.55)+'v-.9q0-.7 .55-.7q.55 0 .55 .7v.9" stroke="#b0a48c" stroke-width=".16" fill="none"/>';});
 if(s.type==='gemi'){
  g.railings.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" fill="#d1b58a" stroke="#4a3421" stroke-width=".025"/>');
  g.lifeboats.forEach(p=>o+='<path d="M'+p.x+' '+(p.y+p.h*.45)+'q'+(p.w*.5)+' '+p.h+' '+p.w+' 0l-.3-.45h-'+(p.w-.6)+'Z" fill="#7b5432" stroke="#291c13" stroke-width=".08"/>');
 }
 if(s.type==='malikane'){
  g.hedges.forEach(p=>o+='<rect x="'+p.x+'" y="'+p.y+'" width="'+p.w+'" height="'+p.h+'" rx=".12" fill="#334d32" stroke="#8b9b65" stroke-width=".08"/>');
  const p=g.carriageDrive;o+='<path d="M'+p.map(q=>q.x+' '+q.y).join('L')+'" stroke="#927d61" stroke-width=".55" stroke-dasharray=".18 .08" fill="none"/>';
 }
 if(s.type==='kale_alti_zindan')g.tortureProps.forEach(p=>{if(p.kind==='rack')o+='<path d="M'+(p.x-.48)+' '+(p.y+.35)+'v-.8h.96v.8M'+(p.x-.42)+' '+p.y+'h.84" stroke="#a48c6a" stroke-width=".12" fill="none"/>';else o+='<rect x="'+(p.x-.42)+'" y="'+(p.y-.22)+'" width=".84" height=".44" fill="#735237" stroke="#211b17" stroke-width=".07"/>';});
 if(s.type==='tarikat_mabedi')g.wardStones.forEach(p=>o+='<path d="M'+(p.x-.32)+' '+(p.y+.38)+'l.08-.75l.25-.35l.22 .35l.08 .75Z" fill="#796a62" stroke="#d0aa82" stroke-width=".07"/>');
 return o;
}



// İlk beş mekân için sahne kimliğini güçlendiren, geometriye dokunmayan ayrıntı katmanı.
function renderBatchOneArtPass(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'batch-01-art-direction-v1');let o='';
 const clipRect=(b,id)=>'<clipPath id="'+id+'"><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'"/></clipPath>';
 const masonry=(b,id,stepX=.78,stepY=.42,color='#e3d8c4',opacity=.22)=>{
  let z='<defs>'+clipRect(b,id)+'</defs><g clip-path="url(#'+id+')" fill="none" stroke="'+color+'" stroke-width=".035" opacity="'+opacity+'">';
  for(let y=b.y+stepY;y<b.y+b.h;y+=stepY)z+='<path d="M'+b.x+' '+y+'h'+b.w+'"/>';
  let row=0;for(let y=b.y+stepY*.5;y<b.y+b.h;y+=stepY){const off=row++%2?stepX*.5:0;for(let x=b.x+off+stepX;x<b.x+b.w;x+=stepX)z+='<path d="M'+x+' '+(y-stepY*.5)+'v'+stepY*.5+'"/>';}return z+'</g>';
 };
 const woodGrain=(b,id,color='#e0b77d',opacity=.34)=>{
  let z='<defs>'+clipRect(b,id)+'</defs><g clip-path="url(#'+id+')" fill="none" stroke="'+color+'" stroke-width=".035" opacity="'+opacity+'">';
  for(let y=b.y+.18;y<b.y+b.h;y+=.32){z+='<path d="M'+(b.x+.08)+' '+y+'q'+(b.w*.22)+' -.07 '+(b.w*.42)+' 0t'+(b.w*.42)+' 0"/>';}
  for(let x=b.x+.3;x<b.x+b.w;x+=1.2)z+='<path d="M'+x+' '+(b.y+.08)+'v'+(b.h-.16)+'" opacity=".35"/>';
  return z+'</g>';
 };
 if(s.type==='kale'){
  const c=g.courtyard;
  // Taş avlu döşemesi: derzler avlu sınırında kırpılır, ana binaların üstüne taşmaz.
  o+='<g data-batch-art-pass="1" data-batch-art="kale"><rect x="'+c.x+'" y="'+c.y+'" width="'+c.w+'" height="'+c.h+'" fill="#b3a78e" opacity=".075"/>'+masonry(c,'b1-kale-courtyard',.82,.46,'#ddd2bc',.28)+'</g>';
  [g.keep,g.barracks,g.stables,g.gatehouse].forEach((b,i)=>{if(!b)return;const id='b1-kale-roof-'+i;o+=woodGrain(b,id,i===2?'#c49a68':'#c5bdad',.23);o+='<path d="M'+(b.x+.22)+' '+(b.y+b.h*.5)+'h'+(b.w-.44)+'" stroke="#2b2929" stroke-width=".055" opacity=".42"/>';for(let x=b.x+.32;x<b.x+b.w-.3;x+=1.15)o+='<rect x="'+x+'" y="'+(b.y+.24)+'" width=".16" height=".22" fill="#252b31" stroke="#d0c3a8" stroke-width=".035"/>';});
  // Eğitim alanı çevresindeki silah rafları ve avlu kenarındaki fener taşları.
  const y=g.trainingYard;if(y){for(let i=0;i<4;i++){const x=y.x+y.w*(.12+i*.25);o+='<path d="M'+x+' '+(y.y+.16)+'v'+(y.h-.32)+'" stroke="#59452f" stroke-width=".08" opacity=".8"/>';}}
  g.flags.forEach((f)=>{o+='<path d="M'+f.x+' '+(f.y-.58)+'v.8" stroke="#d2c5aa" stroke-width=".055"/><path d="M'+f.x+' '+(f.y-.56)+'l.48 .14l-.48 .25Z" fill="#a64b42" stroke="#382b29" stroke-width=".035" opacity=".85"/>';});
 }
 if(s.type==='maden'){
  o+='<g data-batch-art-pass="1" data-batch-art="maden">';
  // Galeri içinde kalan küçük kaya pulları; tünel, kristal, cevher ve ekipmandan emniyet payıyla uzak tutulur.
  g.chambers.filter(c=>c.kind!=='underground-lake').forEach((c,ci)=>{
   let placed=0;for(let tries=0;tries<180&&placed<15;tries++){
    const p={x:c.x+D.r(-c.rx*.72,c.rx*.72),y:c.y+D.r(-c.ry*.72,c.ry*.72)};
    if(!ellipseContainsPoint(c,p,-.08)||g.tunnels.some(path=>scenePathDistance(path,p.x,p.y)<.56)||g.crystals.some(q=>Math.hypot(q.x-p.x,q.y-p.y)<.42)||g.props.some(q=>Math.hypot(q.x-p.x,q.y-p.y)<.62)||g.outcrops.some(q=>Math.hypot(q.x-p.x,q.y-p.y)<q.r+.25)||g.oreVeins.some(q=>Math.hypot(q.x-p.x,q.y-p.y)<q.r+.22))continue;
    const r=D.r(.055,.12),a=D.r(0,6.28);o+='<path d="M'+(p.x+Math.cos(a)*r)+' '+p.y+'l'+(-Math.sin(a)*r*.7)+' '+(r*.7)+'l'+(-Math.cos(a)*r*1.6)+' '+(-r*.2)+'l'+(Math.sin(a)*r*.7)+' '+(-r*.7)+'Z" fill="'+(ci%2?'#a59b89':'#6d6b65')+'" stroke="#292724" stroke-width=".025" opacity=".72"/>';
    placed++;
   }
   // Damar duvarlarında ince, kırık kristal parıltıları.
   for(let k=0;k<5;k++){const a=k*1.256+c.x*.07,x=c.x+Math.cos(a)*c.rx*.55,y=c.y+Math.sin(a)*c.ry*.55;if(g.tunnels.some(path=>scenePathDistance(path,x,y)<.48))continue;o+='<path d="M'+x+' '+y+'l.10-.19l.09 .12l.13-.24" fill="none" stroke="#9bcbd0" stroke-width=".035" opacity=".45"/>';}
  });
  // Ahşap tahkimatların başlık ve metal bağlantı izleri.
  g.supportFrames.forEach(f=>{for(let side of [-1,1])o+='<circle cx="'+(f.x+side*.42)+'" cy="'+f.y+'" r=".045" fill="#d2a26d" stroke="#33261c" stroke-width=".02"/>';});
  o+='</g>';
 }
 if(s.type==='kanalizasyon'){
  o+='<g data-batch-art-pass="1" data-batch-art="kanalizasyon">';
  g.walkways.forEach((w,i)=>{o+=masonry(w,'b1-sewer-walk-'+i,.68,.38,'#ded6c4',.24);});
  // Kanal yüzeyindeki akış çizgileri ve köprü altı köpükleri, yalnızca su kanalının içinde çizilir.
  g.channels.forEach((ch,ci)=>{const pts=pathDensify(ch.points,.48);pts.forEach((p,j)=>{if(j%3!==0)return;const q=pts[Math.min(j+1,pts.length-1)];if(g.bridges.some(b=>rectContainsPoint(b,p,.18)||rectContainsPoint(b,q,.18)))return;const a=Math.atan2(q.y-p.y,q.x-p.x)+Math.PI/2;for(let k=-1;k<=1;k++){const x=p.x+Math.cos(a)*k*.22,y=p.y+Math.sin(a)*k*.22;o+='<path d="M'+(x-.13)+' '+(y-.045)+'q.13-.07 .26 0" stroke="'+(ci?'#a5cfca':'#c0ded5')+'" stroke-width=".035" fill="none" opacity=".50"/>';}});});
  g.grates.forEach((r,i)=>{const y=r.y??(i%2?H*.81:H*.14),x=r.x??0,w=r.w??.78;for(let k=0;k<4;k++)o+='<path d="M'+(x+.12+k*.16)+' '+(y+.10)+'v.38" stroke="#d0c5af" stroke-width=".035" opacity=".62"/>';});
  g.pipes.forEach(p=>{for(let x=p.x+1.05;x<p.x+p.len-.2;x+=2.4)o+='<circle cx="'+x+'" cy="'+(p.y-.18)+'" r=".09" fill="#7c7567" stroke="#c5b593" stroke-width=".035"/>';});
  g.debris.forEach((p,i)=>{if(i%2===0)o+='<ellipse cx="'+p.x+'" cy="'+p.y+'" rx=".14" ry=".07" fill="#263a31" opacity=".5"/>';});
  o+='</g>';
 }
 if(s.type==='buyucu_kulesi'){
  o+='<g data-batch-art-pass="1" data-batch-art="buyucu_kulesi">';
  // Raflardaki cilt çizgileri ve deney masalarındaki şişe/alev halkaları.
  g.shelves.forEach((b,i)=>{for(let x=b.x+.16;x<b.x+b.w-.12;x+=.31){const hue=['#9a4f54','#52789b','#b39155','#637b58'][Math.floor((x-b.x)*7+i)%4];o+='<rect x="'+x+'" y="'+(b.y+.05)+'" width=".17" height=".25" rx=".025" fill="'+hue+'" stroke="#302633" stroke-width=".025"/><path d="M'+(x+.04)+' '+(b.y+.09)+'v.17" stroke="#e2c99b" stroke-width=".025"/>';}});
  g.desks.forEach((b,i)=>{const x=b.x+b.w*.72,y=b.y+b.h*.28;o+='<ellipse cx="'+x+'" cy="'+y+'" rx=".31" ry=".20" fill="#8fd5dd" opacity=".16"/><path d="M'+(x-.20)+' '+(y+.10)+'l.06-.26q.15-.16 .28 0l.06 .26Z" fill="'+(i%2?'#a985d1':'#65b8c3')+'" stroke="#292433" stroke-width=".035"/><circle cx="'+(x+.31)+'" cy="'+(y-.08)+'" r=".055" fill="#f3d48d"/> ';});
  // Portal merkezini kapatmadan, dış halkaya takımyıldız bağlantıları.
  const rr=g.runes.map(p=>({x:g.cx+Math.cos(p.a)*g.innerR*.52,y:g.cy+Math.sin(p.a)*g.innerR*.52}));
  // Yıldız ağı yalnızca dış halkada çizilir; portalın merkez alanı maskeyle tamamen boş bırakılır.
  o+='<defs><mask id="b1-wizard-star-mask" maskUnits="userSpaceOnUse" x="0" y="0" width="'+W+'" height="'+H+'"><rect x="0" y="0" width="'+W+'" height="'+H+'" fill="#fff"/><circle cx="'+g.portal.x+'" cy="'+g.portal.y+'" r="'+(g.portal.r*1.9)+'" fill="#000"/></mask></defs><g mask="url(#b1-wizard-star-mask)">';
  for(let i=0;i<rr.length;i++){const a=rr[i],b=rr[(i+5)%rr.length];o+='<path d="M'+a.x+' '+a.y+'L'+b.x+' '+b.y+'" stroke="#b7a3d5" stroke-width=".028" opacity=".32"/>';}
  for(const p of rr)o+='<circle cx="'+p.x+'" cy="'+p.y+'" r=".055" fill="#e6d7fa" stroke="#796494" stroke-width=".025"/>';
  o+='</g>';
  o+='</g>';
 }
 if(s.type==='bataklik'){
  o+='<g data-batch-art-pass="1" data-batch-art="bataklik">';
  // Nilüfer yaprakları yalnızca göletlerde ve yürüyüş tahtalarından uzakta belirir.
  g.pools.forEach((pool,pi)=>{let made=0;for(let tries=0;tries<90&&made<7;tries++){
   const p={x:pool.x+D.r(-pool.rx*.7,pool.rx*.7),y:pool.y+D.r(-pool.ry*.7,pool.ry*.7)};
   if(!ellipseContainsPoint(pool,p,-.04)||pathNear(g.boardwalks,p,.9)||pathNear(g.channels,p,.65))continue;
   const a=D.r(0,6.28);o+='<path d="M'+p.x+' '+p.y+'q'+(Math.cos(a)*.30)+' '+(Math.sin(a)*.17)+' '+(Math.cos(a+1.2)*.42)+' '+(Math.sin(a+1.2)*.22)+'q-.22 .22 -.42-.02Z" fill="#66854b" stroke="#263f2c" stroke-width=".035" opacity=".82"/><path d="M'+p.x+' '+p.y+'l'+(Math.cos(a+1.2)*.30)+' '+(Math.sin(a+1.2)*.15)+'" stroke="#c0c58a" stroke-width=".025"/>';
   made++;
  }});
  // Saz kümeleri: kanal, havuz, tahta yol, kulübe ve ağaçların etrafında boşluk korunur.
  let tufts=0;for(let tries=0;tries<900&&tufts<70;tries++){
   const p={x:D.r(1,W-1),y:D.r(1,H-1)};
   if(g.pools.some(q=>ellipseContainsPoint(q,p,.12))||pathNear(g.boardwalks,p,.95)||pathNear(g.channels,p,.7)||g.stiltHuts.some(h=>rectContainsPoint(h,p,.5))||g.deadTrees.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<1.05)||g.logs.some(t=>Math.hypot(t.x-p.x,t.y-p.y)<.85)||g.islands.some(q=>ellipseContainsPoint(q,p,.12)))continue;
   const h=D.r(.22,.54),a=D.r(-.35,.35);o+='<path d="M'+p.x+' '+p.y+'q'+a+' '+(-h*.55)+' '+(a-.04)+' '+(-h)+'m.04 '+(h*.52)+'q.20 -.24 .30 -.36m-.3 .22q-.18-.20-.28-.34" fill="none" stroke="'+(tufts%3?'#9ba66a':'#748b55')+'" stroke-width=".045" stroke-linecap="round" opacity=".82"/>';
   if(tufts%5===0)o+='<circle cx="'+(p.x+.06)+'" cy="'+(p.y-h)+'" r=".045" fill="#b8a36a"/>';
   tufts++;
  }
  o+='</g>';
 }
 return o;
}

 
// İkinci beş mekân için malzeme ve mimari kimliğini güçlendiren, ana geometriye dokunmayan çizim katmanı.
function renderBatchTwoArtPass(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'batch-02-art-direction-v1');let o='';
 const inRect=(b,p,pad=0)=>!!b&&p.x>=b.x-pad&&p.x<=b.x+b.w+pad&&p.y>=b.y-pad&&p.y<=b.y+b.h+pad;
 const nearPath=(path,p,pad)=>!!(path&&path.length>1&&scenePathDistance(path,p.x,p.y)<pad);
 const nearPathList=(paths,p,pad)=>(paths||[]).some(path=>nearPath(path,p,pad));
 const inEllipse=(b,p,pad=0)=>!!b&&(((p.x-b.x)/(b.rx+pad))**2+((p.y-b.y)/(b.ry+pad))**2<=1);
 const dist=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
 const inTriangle=(p,a,b,c)=>{
  const s1=(p.x-b.x)*(a.y-b.y)-(a.x-b.x)*(p.y-b.y);
  const s2=(p.x-c.x)*(b.y-c.y)-(b.x-c.x)*(p.y-c.y);
  const s3=(p.x-a.x)*(c.y-a.y)-(c.x-a.x)*(p.y-a.y);
  return (s1<0||s2<0||s3<0)&&(s1>0||s2>0||s3>0) ? false : true;
 };
 if(s.type==='col'){
  o+='<g data-batch-art-pass="2" data-batch-art="col">';
  const c=g.canyon;
  // Kanyon duvarlarında katmanlı aşınma çizgileri; geçit ve ana patika boş bırakılır.
  for(let side=0;side<2;side++)for(let row=0;row<7;row++){
   const y=side===0?c.y+.28+row*.31:c.y+c.h-.28-row*.31;
   if(side===0&&y>c.passageY-1.35)continue;
   if(side===1&&y<c.passageY+1.35)continue;
   for(let x=c.x+.18;x<c.x+c.w-.25;x+=1.05){
    const p={x:x+.45,y};
    if(nearPath(g.trail,p,.92)||g.pools.some(q=>inEllipse(q,p,.2))||g.tents.some(q=>inRect(q,p,.25)))continue;
    o+='<path d="M'+x+' '+(y+D.r(-.045,.045))+'q.24 -.08 .48 0t.48 0" stroke="'+(row%3===0?'#f1d29c':'#9c704b')+'" stroke-width="'+(row%3===0?'.055':'.035')+'" fill="none" opacity="'+(row%3===0?'.42':'.33')+'"/>';
   }
  }
  // Kum tepesi dalga izleri yalnızca açık zeminde; vaha, çadır ve kaya çevresinde boşluk korunur.
  g.dunes.forEach((d,i)=>{
   for(let row=0;row<3;row++){
    const y=d.y+d.h*(.24+row*.26);
    for(let x=d.x+.18;x<d.x+d.w-.12;x+=.62){
     const p={x:x+.28,y};
     if(inRect(c,p,.05)||nearPath(g.trail,p,.78)||g.pools.some(q=>inEllipse(q,p,.28))||
        g.rocks.some(q=>dist(q,p)<q.r+.28)||g.palms.some(q=>dist(q,p)<.68)||
        g.tents.some(q=>inRect(q,p,.22)))continue;
     o+='<path d="M'+x+' '+y+'q.15-.09 .30 0t.30 0" stroke="'+(row===1?'#f5d8a6':'#8e694a')+'" stroke-width=".035" fill="none" opacity=".48"/>';
    }
   }
  });
  // Vaha halkaları, su yüzeyinin içinde kalır ve kuyunun ağzını kapatmaz.
  g.pools.forEach((p,i)=>{
   for(let k=0;k<2;k++)o+='<ellipse cx="'+(p.x+(i%2?.08:-.06))+'" cy="'+(p.y+(k?-.04:.05))+'" rx="'+(p.rx*(.53+k*.22))+'" ry="'+(p.ry*(.48+k*.20))+'" fill="none" stroke="'+(k?'#d3e0b7':'#8dc2ae')+'" stroke-width=".045" opacity="'+(k?'.38':'.54')+'"/>';
   o+='<path d="M'+(p.x-p.rx*.25)+' '+p.y+'q.22-.10 .44 0" fill="none" stroke="#e1e9c2" stroke-width=".045" opacity=".62"/>';
  });
  o+='</g>';
 }
 if(s.type==='tundra'){
  o+='<g data-batch-art-pass="2" data-batch-art="tundra">';
  // Buz alanları için kırık kristal damarları; her çizgi ilgili buz kütlesinin maskesi içinde kalır.
  g.iceFields.forEach((p,i)=>{
   const id='b2-tundra-ice-'+i;
   o+='<defs><clipPath id="'+id+'"><ellipse cx="'+p.x+'" cy="'+p.y+'" rx="'+p.rx+'" ry="'+p.ry+'"/></clipPath></defs><g clip-path="url(#'+id+')" fill="none">';
   for(let k=0;k<7;k++){
    const x=p.x-p.rx*.62+k*p.rx*.19,y=p.y-p.ry*.48+(k%3)*p.ry*.23,q={x,y};
    if(nearPath(g.tracks,q,.42)||nearPathList(g.crevasses,q,.5)||g.camp.tents.some(t=>inRect(t,q,.25)))continue;
    const dx=p.rx*(.13+(k%2)*.04),dy=p.ry*(.20+(k%3)*.035);
    o+='<path d="M'+x+' '+y+'l'+dx+' '+(-dy)+'l'+(dx*.62)+' '+(dy*.34)+'m'+(-dx*.62)+' '+(-dy*.34)+'l'+(dx*.42)+' '+(-dy*.28)+'" stroke="'+(k%2?'#789b9e':'#f4ffff')+'" stroke-width="'+(k%2?'.045':'.06')+'" opacity=".62"/>';
   }
   o+='</g>';
  });
  const lake=g.frozenLake;
  o+='<defs><clipPath id="b2-tundra-lake"><ellipse cx="'+lake.x+'" cy="'+lake.y+'" rx="'+lake.rx+'" ry="'+lake.ry+'"/></clipPath></defs><g clip-path="url(#b2-tundra-lake)" fill="none">';
  for(let k=0;k<8;k++){
   const x=lake.x-lake.rx*.72+k*lake.rx*.20,y=lake.y-lake.ry*.62+(k%3)*lake.ry*.24,p={x,y};
   if(nearPath(g.tracks,p,.45)||g.beacon&&dist(g.beacon,p)<g.beacon.r+.5)continue;
   o+='<path d="M'+x+' '+y+'l.42-.26l.36 .10l.28-.20m-.64 .10l.10 .34" stroke="'+(k%2?'#789b9e':'#f4ffff')+'" stroke-width=".055" opacity=".66"/>';
  }
  o+='<ellipse cx="'+lake.x+'" cy="'+lake.y+'" rx="'+(lake.rx*.74)+'" ry="'+(lake.ry*.70)+'" stroke="#e9fbff" stroke-width=".055" opacity=".45"/></g>';
  // Kar birikintilerinin kıvrımlı sırtları, iz ve kamp çadırlarından uzakta çizilir.
  g.snowDrifts.forEach((p,i)=>{
   if(i%2) return;
   const q={x:p.x,y:p.y};
   if(nearPath(g.tracks,q,.85)||inEllipse(lake,q,.4)||g.iceFields.some(f=>inEllipse(f,q,.1))||
      g.caveMouths.some(c=>inRect(c,q,.5))||g.camp.tents.some(t=>inRect(t,q,.35)))return;
   const a=p.a||0,dx=Math.cos(a)*p.rx*.55,dy=Math.sin(a)*p.rx*.55;
   o+='<path d="M'+(p.x-dx)+' '+(p.y-dy)+'q'+(dx*.65)+' '+(-p.ry*.20)+' '+(dx*1.25)+' 0" stroke="#f4ffff" stroke-width=".055" fill="none" opacity=".55"/>';
  });
  // Kervan ayak izleri patikanın iki yanında çiftler halinde ve göl kıyısında sonlandırılır.
  const prints=pathDensify(g.tracks,.68);
  prints.forEach((p,i)=>{
   if(i%3!==1||inEllipse(lake,p,.25))return;
   const q=prints[Math.min(i+1,prints.length-1)],a=Math.atan2(q.y-p.y,q.x-p.x),nx=Math.cos(a+Math.PI/2)*.12,ny=Math.sin(a+Math.PI/2)*.12;
   o+='<ellipse cx="'+(p.x+nx)+'" cy="'+(p.y+ny)+'" rx=".075" ry=".12" transform="rotate('+(a*180/Math.PI)+' '+(p.x+nx)+' '+(p.y+ny)+')" fill="#dbe8ea" opacity=".72"/><ellipse cx="'+(p.x-nx)+'" cy="'+(p.y-ny)+'" rx=".075" ry=".12" transform="rotate('+(a*180/Math.PI)+' '+(p.x-nx)+' '+(p.y-ny)+')" fill="#dbe8ea" opacity=".72"/>';
  });
  o+='</g>';
 }
 if(s.type==='harabe'){
  o+='<g data-batch-art-pass="2" data-batch-art="harabe">';
  // Meydan taş derzleri kırpılır; sokak çizgileri ve kuyuların çevresinde açık koridor bırakılır.
  g.plazas.forEach((b,i)=>{
   const id='b2-ruins-plaza-'+i;
   o+='<defs><clipPath id="'+id+'"><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'"/></clipPath></defs><g clip-path="url(#'+id+')" fill="none">';
   for(let y=b.y+.35;y<b.y+b.h;y+=.52)for(let x=b.x+.12;x<b.x+b.w-.12;x+=.78){
    const p={x:x+.32,y};
    if(nearPathList(g.streets,p,.62)||g.wells.some(w=>dist(w,p)<w.r+.38))continue;
    o+='<path d="M'+x+' '+y+'h.55" stroke="#d5c5a4" stroke-width=".04" opacity=".46"/>';
   }
   for(let x=b.x+.42;x<b.x+b.w;x+=.78)for(let y=b.y+.10;y<b.y+b.h-.10;y+=.52){
    const p={x,y:y+.22};
    if(nearPathList(g.streets,p,.62)||g.wells.some(w=>dist(w,p)<w.r+.38))continue;
    o+='<path d="M'+x+' '+y+'v.34" stroke="#6c695e" stroke-width=".035" opacity=".40"/>';
   }
   o+='</g>';
  });
  // Yıkık yapıların cephelerinde kırık taş örgüsü ve kontrollü çatlak çizgileri.
  g.structures.forEach((b,i)=>{
   const id='b2-ruins-wall-'+i;
   o+='<defs><clipPath id="'+id+'"><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'"/></clipPath></defs><g clip-path="url(#'+id+')" fill="none" stroke="#d5c5a4" stroke-width=".04" opacity=".42">';
   for(let y=b.y+.48;y<b.y+b.h;y+=.62){
    o+='<path d="M'+b.x+' '+y+'h'+b.w+'"/>';
    const off=(Math.floor((y-b.y)/.62)%2)*.42;
    for(let x=b.x+.42+off;x<b.x+b.w;x+=.84)o+='<path d="M'+x+' '+(y-.31)+'v.31"/>';
   }
   o+='</g>';
   const x=b.x+b.w*(.22+(i%3)*.19),y=b.y+b.h*(.30+(i%2)*.22);
   o+='<path d="M'+x+' '+y+'l.18 .34l-.12 .28l.26 .22" stroke="#413f39" stroke-width=".075" fill="none" stroke-linecap="round" opacity=".72"/>';
   if(i%2===0)o+='<path d="M'+(b.x+.16)+' '+(b.y+b.h*.78)+'q.26-.34 .48-.04q.22-.26 .42-.05" stroke="#82945b" stroke-width=".08" fill="none" opacity=".74"/>';
  });
  // Kuyuların içindeki su parıltısı ve sütun başlıklarındaki aşınmış taş halkası.
  g.wells.forEach(w=>o+='<ellipse cx="'+w.x+'" cy="'+w.y+'" rx="'+(w.r*.56)+'" ry="'+(w.r*.48)+'" fill="none" stroke="#8fb3a6" stroke-width=".055" opacity=".62"/><path d="M'+(w.x-w.r*.24)+' '+w.y+'q.22-.10 .44 0" stroke="#d0d6c0" stroke-width=".045" fill="none"/>');
  g.columns.forEach(p=>o+='<path d="M'+(p.x-p.r*.45)+' '+(p.y-p.r*.2)+'q'+(p.r*.5)+' '+(-p.r*.38)+' '+(p.r*.9)+' 0" stroke="#e2d7c1" stroke-width=".045" fill="none" opacity=".66"/>');
  o+='</g>';
 }
 if(s.type==='gemi'){
  o+='<g data-batch-art-pass="2" data-batch-art="gemi">';
  const deck=g.deck;
  const inHull=p=>{
   let inside=false;
   for(let i=0,j=g.hull.length-1;i<g.hull.length;j=i++){
    const a=g.hull[i],b=g.hull[j];
    if(((a.y>p.y)!==(b.y>p.y))&&(p.x<(b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x))inside=!inside;
   }
   return inside;
  };
  const onSail=p=>g.sails.some(b=>inTriangle(p,{x:b.x,y:b.y+b.h},{x:b.x+b.w*.5,y:b.y},{x:b.x+b.w,y:b.y+b.h}));
  const blockedDeck=p=>g.rooms.some(b=>inRect(b,p,.15))||g.hatches.some(b=>inRect(b,p,.14))||
   g.cargo.some(b=>inRect({x:b.x,y:b.y,w:.78,h:.55},p,.12))||g.cannons.some(b=>dist(b,p)<.48)||
   g.masts.some(b=>dist(b,p)<b.r+.22)||g.wheel&&dist(g.wheel,p)<g.wheel.r+.20||
   onSail(p)||nearPathList(g.rigging,p,.14);
  // Güverte kalaslarının kısa damar parçaları; kabin, ambar kapağı, top, direk ve arma çizgileri maskelenir.
  for(let y=deck.y+.22;y<deck.y+deck.h-.18;y+=.42){
   const stagger=Math.floor((y-deck.y)/.42)%2?.38:0;
   for(let x=deck.x+.12+stagger;x<deck.x+deck.w-.18;x+=1.04){
    const p={x:x+.39,y:y+.04},q={x:x+.72,y:y+.04};
    if(!inHull(p)||!inHull(q)||blockedDeck(p)||blockedDeck(q)||blockedDeck({x:x+.55,y:y+.04}))continue;
    o+='<path d="M'+x+' '+y+'h.78" stroke="'+(Math.floor(y*10)%3?'#d4a56b':'#e6c28c')+'" stroke-width=".045" opacity=".54"/>';
    if(Math.floor(x*10)%3===0)o+='<circle cx="'+(x+.12)+'" cy="'+(y+.035)+'" r=".025" fill="#392719" opacity=".72"/>';
   }
  }
  // Yelken üçgenlerinde dikiş hatları ve kenar takviyesi.
  g.sails.forEach((b,i)=>{
   const id='b2-ship-sail-'+i;
   o+='<defs><clipPath id="'+id+'"><polygon points="'+b.x+','+(b.y+b.h)+' '+(b.x+b.w*.5)+','+b.y+' '+(b.x+b.w)+','+(b.y+b.h)+'"/></clipPath></defs><g clip-path="url(#'+id+')" fill="none">';
   for(let k=1;k<=4;k++){
    const x=b.x+b.w*k/5;
    o+='<path d="M'+x+' '+(b.y+b.h*.82)+'L'+(b.x+b.w*.5+(x-(b.x+b.w*.5))*.18)+' '+(b.y+b.h*.12)+'" stroke="#aa9e86" stroke-width=".045" stroke-dasharray=".14 .09" opacity=".70"/>';
   }
   o+='<path d="M'+(b.x+.12)+' '+(b.y+b.h*.86)+'q'+(b.w*.5)+' '+(-b.h*.20)+' '+(b.w-.24)+' 0" stroke="#8e806d" stroke-width=".055" opacity=".55"/></g>';
  });
  // Küpeşte bağlantı çivileri ve sandal omurgasında metal başlıklar.
  g.railings.forEach((b,i)=>{
   const count=Math.max(2,Math.floor((b.w||b.h)/.72));
   for(let k=0;k<=count;k++){
    const x=b.x+(b.w||0)*(b.w? k/count:0.5),y=b.y+(b.h||0)*(b.h? k/count:0.5);
    o+='<circle cx="'+x+'" cy="'+y+'" r=".035" fill="#e4c997" stroke="#493522" stroke-width=".025"/>';
   }
  });
  g.lifeboats.forEach(b=>{
   o+='<path d="M'+(b.x+b.w*.25)+' '+(b.y+b.h*.48)+'h'+(b.w*.5)+'M'+(b.x+b.w*.35)+' '+(b.y+b.h*.58)+'h'+(b.w*.3)+'" stroke="#d6b58a" stroke-width=".045" fill="none" opacity=".78"/>';
  });
  o+='</g>';
 }
 if(s.type==='malikane'){
  o+='<g data-batch-art-pass="2" data-batch-art="malikane">';
  const c=g.courtyard;
  const inBuilding=(p)=>[g.mainHall,...g.wings].some(b=>inRect(b,p,.08))||g.stairs.some(b=>inRect(b,p,.08))||
   g.doors.some(b=>inRect({x:b.x,y:b.y,w:.55,h:.24},p,.08));
  // Avlu taşları; çeşme havuzu ve servis/araç yolu çevresinde derzler kesilir.
  const drive=g.carriageDrive||[];
  for(let y=c.y+.26;y<c.y+c.h-.12;y+=.46)for(let x=c.x+.18;x<c.x+c.w-.14;x+=.72){
   const p={x:x+.28,y};
   if(inBuilding(p)||dist(g.fountain,p)<g.fountain.r+.38||nearPath(drive,p,.52)||
      nearPathList(g.serviceCorridors,p,.42))continue;
   o+='<path d="M'+x+' '+y+'h.48" stroke="#e2d6bd" stroke-width=".045" opacity=".56"/>';
  }
  for(let x=c.x+.48;x<c.x+c.w-.10;x+=.72)for(let y=c.y+.08;y<c.y+c.h-.10;y+=.46){
   const p={x,y:y+.18};
   if(inBuilding(p)||dist(g.fountain,p)<g.fountain.r+.38||nearPath(drive,p,.52)||
      nearPathList(g.serviceCorridors,p,.42))continue;
   o+='<path d="M'+x+' '+y+'v.30" stroke="#827762" stroke-width=".035" opacity=".48"/>';
  }
  // Saray cephelerinde derinlik veren taş hatlar ve pencere pervazları.
  [g.mainHall,...g.wings].forEach((b,i)=>{
   const top=b.y+.08,bottom=b.y+b.h-.08;
   o+='<path d="M'+(b.x+.12)+' '+top+'h'+(b.w-.24)+'M'+(b.x+.12)+' '+bottom+'h'+(b.w-.24)+'" stroke="#d9c7a9" stroke-width=".07" opacity=".55"/>';
   for(let x=b.x+.48;x<b.x+b.w-.22;x+=.82){
    const p={x,y:b.y+b.h*.5};
    if(g.windows.some(w=>Math.abs(w.x-x)<.72&&Math.abs(w.y-p.y)<.55)||g.doors.some(d=>dist(d,p)<.72))continue;
    o+='<path d="M'+x+' '+top+'v.20M'+x+' '+(bottom-.20)+'v.20" stroke="#55483c" stroke-width=".055" opacity=".66"/>';
   }
  });
  // Bahçe topiary'lerine yaprak damarı, çiçek merkezleri ve simetrik parter vurguları.
  g.gardens.forEach((b,bi)=>{
   let n=0;
   for(let x=b.x+.3;x<b.x+b.w-.2;x+=.65)for(let y=b.y+.3;y<b.y+b.h-.2;y+=.62){
    const a=(n++%4)*Math.PI/2;
    o+='<path d="M'+(x-.10)+' '+(y+.04)+'q.08-.20 .18-.30m-.08 .22q.16-.12 .26-.10" stroke="'+(bi%2?'#b3c58a':'#c4ca91')+'" stroke-width=".035" fill="none" opacity=".8"/>';
    if((n+bi)%5===0)o+='<circle cx="'+x+'" cy="'+y+'" r=".055" fill="#e1d3a2" opacity=".86"/>';
   }
  });
  // Çeşme suyunda iç içe halkalar ve ışık yansımaları.
  o+='<ellipse cx="'+g.fountain.x+'" cy="'+g.fountain.y+'" rx="'+(g.fountain.r*.70)+'" ry="'+(g.fountain.r*.66)+'" fill="none" stroke="#c3e2d7" stroke-width=".06" opacity=".78"/><ellipse cx="'+g.fountain.x+'" cy="'+g.fountain.y+'" rx="'+(g.fountain.r*.40)+'" ry="'+(g.fountain.r*.36)+'" fill="none" stroke="#e3f2e5" stroke-width=".045" opacity=".68"/><path d="M'+(g.fountain.x-g.fountain.r*.22)+' '+(g.fountain.y-.08)+'q.22-.10 .44 0" stroke="#f4f6de" stroke-width=".05" fill="none"/>';
  // Araç yolunun iki kenarındaki küçük parke çizgileri yaya açıklıklarına girmez.
  const marks=pathDensify(drive,.56);
  marks.forEach((p,i)=>{
   if(i%2||g.gardens.some(b=>inRect(b,p,.2))||[g.mainHall,...g.wings].some(b=>inRect(b,p,.2)))return;
   const q=marks[Math.min(i+1,marks.length-1)],a=Math.atan2(q.y-p.y,q.x-p.x),nx=Math.cos(a+Math.PI/2)*.18,ny=Math.sin(a+Math.PI/2)*.18;
   o+='<path d="M'+(p.x-nx)+' '+(p.y-ny)+'l.12 .04m'+(nx*2)+' '+(ny*2)+'l.12 .04" stroke="#dbc5a1" stroke-width=".055" opacity=".66" fill="none"/>';
  });
  o+='</g>';
 }
 return o;
}


// Son iki mekân için ritüel/zindan mimarisini belirginleştiren; yalnızca çizim katmanında çalışan ayrıntılar.
function renderBatchThreeArtPass(s){
 const g=s.geometry,W=s.width,H=s.height,D=sub(s,'batch-03-art-direction-v1');let o='';
 const inRect=(b,p,pad=0)=>!!b&&p.x>=b.x-pad&&p.x<=b.x+b.w+pad&&p.y>=b.y-pad&&p.y<=b.y+b.h+pad;
 const nearPaths=(paths,p,pad)=>(paths||[]).some(path=>scenePathDistance(path,p.x,p.y)<pad);
 const dist=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
 const box=(b,id)=>'<defs><clipPath id="'+id+'"><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'"/></clipPath></defs>';
 if(s.type==='kale_alti_zindan'){
  o+='<g data-batch-art-pass="3" data-batch-art="kale_alti_zindan">';
  // Oda içi taş derzleri kısa parçalardır; hücre eşyası, kuyu ağzı ve geçiş koridorlarında kesilir.
  g.rooms.forEach((b,ri)=>{
   const id='b3-undercroft-room-'+ri;
   o+=box(b,id)+'<g clip-path="url(#'+id+')" fill="none">';
   for(let y=b.y+.34;y<b.y+b.h-.12;y+=.46){
    for(let x=b.x+.16;x<b.x+b.w-.14;x+=.62){
     const p={x:x+.23,y};
     if(nearPaths(g.corridors,p,.72)||g.oubliettes.some(q=>dist(q,p)<q.r+.28)||
        g.guardPosts.some(q=>dist(q,p)<.52)||g.tortureProps.some(q=>dist(q,p)<.65))continue;
     o+='<path d="M'+x+' '+y+'h.42" stroke="'+(ri%2?'#b5a998':'#d2c3aa')+'" stroke-width=".035" opacity=".44"/>';
    }
   }
   for(let x=b.x+.40;x<b.x+b.w-.12;x+=.82)for(let y=b.y+.16;y<b.y+b.h-.10;y+=.46){
    const p={x,y:y+.18};
    if(nearPaths(g.corridors,p,.72)||g.oubliettes.some(q=>dist(q,p)<q.r+.28)||
       g.guardPosts.some(q=>dist(q,p)<.52)||g.tortureProps.some(q=>dist(q,p)<.65))continue;
    o+='<path d="M'+x+' '+y+'v.28" stroke="#77736d" stroke-width=".03" opacity=".38"/>';
   }
   o+='</g>';
  });
  // Hücre kapaklarında kilit plakası ve perçinler; bütün çizgiler hücre sınırında kırpılır.
  g.cells.forEach((b,i)=>{
   const id='b3-undercroft-cell-'+i;
   o+=box(b,id)+'<g clip-path="url(#'+id+')">';
   const cy=b.y+b.h*.50,lx=b.x+b.w-.18;
   o+='<path d="M'+(b.x+.08)+' '+(b.y+.42)+'h'+(b.w-.16)+'" stroke="#d1c4ac" stroke-width=".055" opacity=".62"/>';
   o+='<rect x="'+(lx-.12)+'" y="'+(cy-.24)+'" width=".22" height=".48" rx=".035" fill="#8e7b61" stroke="#29282b" stroke-width=".045"/>';
   o+='<circle cx="'+lx+'" cy="'+cy+'" r=".075" fill="#d6ba83" stroke="#392f26" stroke-width=".035"/>';
   o+='<circle cx="'+(b.x+.14)+'" cy="'+(b.y+.14)+'" r=".035" fill="#d6ba83"/><circle cx="'+(b.x+b.w-.14)+'" cy="'+(b.y+.14)+'" r=".035" fill="#d6ba83"/>';
   o+='</g>';
  });
  // Lahit kapakları: taş çerçeve, oyma iç panel ve köşe metal başlıkları.
  g.crypts.forEach((b,i)=>{
   const id='b3-undercroft-crypt-'+i,x=b.x+.22,y=b.y+.18,w=b.w-.44,h=b.h-.36;
   o+=box(b,id)+'<g clip-path="url(#'+id+')">';
   o+='<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx=".10" fill="#71665e" stroke="#27252a" stroke-width=".075"/>';
   o+='<rect x="'+(x+.12)+'" y="'+(y+.10)+'" width="'+(w-.24)+'" height="'+(h-.20)+'" rx=".07" fill="#938574" stroke="#d0bea1" stroke-width=".055"/>';
   o+='<path d="M'+(x+.34)+' '+(y+h*.5)+'h'+(w-.68)+'M'+(x+w*.5)+' '+(y+.20)+'v'+(h-.40)+'" stroke="#574b43" stroke-width=".055" opacity=".78"/>';
   o+='<path d="M'+(x+w*.5)+' '+(y+.22)+'l.16 .20l-.16 .20l-.16-.20Z" fill="#d7c39e" stroke="#413a35" stroke-width=".035"/>';
   for(const [cx,cy] of [[x+.16,y+.14],[x+w-.16,y+.14],[x+.16,y+h-.14],[x+w-.16,y+h-.14]])
    o+='<circle cx="'+cx+'" cy="'+cy+'" r=".055" fill="#cfb783" stroke="#463b31" stroke-width=".025"/>';
   o+='</g>';
  });
  // Sarnıç kanalında kısa su parıltıları; yalnızca su yolunun yakınında ve merdivenlerden uzakta.
  const cistern=g.rooms.find(b=>b.kind==='cistern');
  (g.waterChannels||[]).forEach(path=>{
   const pts=pathDensify(path,.55);
   pts.forEach((p,i)=>{
    if(i%2||!inRect(cistern,p,.12)||g.staircases.some(st=>inRect(st,p,.35)))return;
    const q=pts[Math.min(i+1,pts.length-1)],a=Math.atan2(q.y-p.y,q.x-p.x)+Math.PI/2;
    o+='<path d="M'+(p.x+Math.cos(a)*.12)+' '+(p.y+Math.sin(a)*.12)+'q.12-.07 .24 0" stroke="#b6d4d2" stroke-width=".045" fill="none" opacity=".68"/>';
   });
  });
  // Merkez salon nöbet ateşinin etrafına, ışık alanını kapatmayan ince taş rozet.
  const hall=g.rooms.find(b=>b.kind==='central-hall'),post=g.guardPosts.find(p=>hall&&inRect(hall,p));
  if(hall&&post){
   o+='<circle cx="'+post.x+'" cy="'+post.y+'" r=".58" fill="none" stroke="#c7b28e" stroke-width=".045" stroke-dasharray=".18 .10" opacity=".48"/>';
   for(let i=0;i<8;i++){const a=i*Math.PI/4,x=post.x+Math.cos(a)*.72,y=post.y+Math.sin(a)*.72;o+='<path d="M'+(x-.08)+' '+(y-.08)+'l.16 .16m0-.16l-.16 .16" stroke="#8d8374" stroke-width=".035" opacity=".58"/>';}
  }
  o+='</g>';
 }
 if(s.type==='tarikat_mabedi'){
  o+='<g data-batch-art-pass="3" data-batch-art="tarikat_mabedi">';
  // Karanlık taş döşeme: geçitler, sunak, idol, mangallar ve koruma noktaları çevresinde boşluk bırakılır.
  g.rooms.forEach((b,ri)=>{
   const id='b3-cult-room-'+ri;
   o+=box(b,id)+'<g clip-path="url(#'+id+')" fill="none">';
   for(let y=b.y+.30;y<b.y+b.h-.10;y+=.48){
    for(let x=b.x+.14;x<b.x+b.w-.12;x+=.68){
     const p={x:x+.24,y};
     if(nearPaths(g.passages,p,.78)||inRect(g.altar,p,.45)||dist(g.idol,p)<g.idol.r+.30||
        g.braziers.some(q=>dist(q,p)<.58)||g.guardPosts.some(q=>dist(q,p)<.58)||
        g.wardStones.some(q=>dist(q,p)<.58))continue;
     o+='<path d="M'+x+' '+y+'h.46" stroke="'+(ri===2?'#c09b75':'#a68d7d')+'" stroke-width=".04" opacity=".48"/>';
    }
   }
   for(let x=b.x+.38;x<b.x+b.w-.10;x+=.76)for(let y=b.y+.10;y<b.y+b.h-.10;y+=.48){
    const p={x,y:y+.18};
    if(nearPaths(g.passages,p,.78)||inRect(g.altar,p,.45)||dist(g.idol,p)<g.idol.r+.30||
       g.braziers.some(q=>dist(q,p)<.58)||g.guardPosts.some(q=>dist(q,p)<.58)||
       g.wardStones.some(q=>dist(q,p)<.58))continue;
    o+='<path d="M'+x+' '+y+'v.28" stroke="#554b4a" stroke-width=".035" opacity=".52"/>';
   }
   o+='</g>';
  });
  // Ritüel salonunun kenar pilasterleri; merkezdeki idol, rün çemberi, sunak ve mangallara yaklaşmaz.
  const ritual=g.ritualHall;
  const pilasterX=[ritual.x+.34,ritual.x+ritual.w-.34];
  pilasterX.forEach((x,i)=>{
   o+='<path data-b3="ritual-pilaster" d="M'+x+' '+(ritual.y+.64)+'v'+(ritual.h-.86)+'" stroke="#d0b18a" stroke-width=".12" opacity=".55"/>';
   for(let y=ritual.y+.86;y<ritual.y+ritual.h-.32;y+=.82){
    const p={x,y};
    if(nearPaths(g.passages,p,.55)||g.braziers.some(q=>dist(q,p)<.62)||dist(g.idol,p)<g.idol.r+.65||inRect(g.altar,p,.70))continue;
    o+='<path d="M'+(x-.12)+' '+y+'l.12-.18l.12 .18l-.12 .18Z" fill="#d0b18a" stroke="#4d3b36" stroke-width=".035" opacity=".72"/>';
   }
  });
  // Başlatılma odasında iç içe taş eşikler; hücre ve kaçış rotalarının üstüne taşmaz.
  const init=g.initiation,ic={x:init.x+init.w*.5,y:init.y+init.h*.5};
  o+='<ellipse cx="'+ic.x+'" cy="'+ic.y+'" rx="'+(init.w*.34)+'" ry="'+(init.h*.34)+'" fill="none" stroke="#bd9a78" stroke-width=".06" opacity=".62"/>';
  o+='<ellipse cx="'+ic.x+'" cy="'+ic.y+'" rx="'+(init.w*.23)+'" ry="'+(init.h*.24)+'" fill="none" stroke="#74606a" stroke-width=".045" opacity=".68"/>';
  // Alt kriptteki lahitler odanın alt yarısına alınır; geçit bağlantılarından uzak kalır.
  const crypt=g.rooms.find(b=>b.kind==='crypt');
  const sarcophagi=[
   {x:crypt.x+crypt.w*.20,y:crypt.y+crypt.h*.68,w:crypt.w*.25,h:.72},
   {x:crypt.x+crypt.w*.55,y:crypt.y+crypt.h*.68,w:crypt.w*.25,h:.72}
  ];
  sarcophagi.forEach((b,i)=>{
   const p={x:b.x+b.w*.5,y:b.y+b.h*.5};
   if(nearPaths(g.passages,p,.78))return;
   o+='<g data-b3="cult-sarcophagus-'+i+'"><rect x="'+b.x+'" y="'+b.y+'" width="'+b.w+'" height="'+b.h+'" rx=".10" fill="#746b68" stroke="#2b2530" stroke-width=".08"/>';
   o+='<rect x="'+(b.x+.10)+'" y="'+(b.y+.08)+'" width="'+(b.w-.20)+'" height="'+(b.h-.16)+'" rx=".07" fill="#a18c78" stroke="#d2b797" stroke-width=".05"/>';
   o+='<path d="M'+(b.x+b.w*.5)+' '+(b.y+.18)+'l.18 .18l-.18 .18l-.18-.18Z" fill="#3d3138" stroke="#dbc19b" stroke-width=".035"/>';
   o+='<path d="M'+(b.x+.24)+' '+(b.y+b.h*.70)+'h'+(b.w-.48)+'" stroke="#574944" stroke-width=".045"/></g>';
  });
  // Arşiv ve hücre kapılarında küçük bronz bağlantı başları; rafların ve geçitlerin üzerinde değil.
  g.cells.forEach((b,i)=>{
   o+='<g data-b3="cult-cell-lock-'+i+'"><rect x="'+(b.x+b.w-.22)+'" y="'+(b.y+b.h*.5-.13)+'" width=".16" height=".26" rx=".025" fill="#8f7658" stroke="#33272a" stroke-width=".035"/>';
   o+='<circle cx="'+(b.x+b.w-.14)+'" cy="'+(b.y+b.h*.5)+'" r=".045" fill="#dfc18f"/></g>';
  });
  o+='</g>';
 }
 return o;
}

function generateScene(o){o=o||{};const type=o.type;if(!TYPES[type])throw new Error('Geçersiz mekân türü: '+type);const seed=String(o.seed==null?'':o.seed).trim().slice(0,64);if(!seed)throw new Error('Seed boş olamaz.');
 const W=cl(Math.round(o.width||40),24,60),Hh=cl(Math.round(o.height||28),18,44),r=RNG(type+'|'+seed);
 const geometry=GEN[type](r,W,Hh);if(['kale','maden','kanalizasyon','buyucu_kulesi','bataklik','col','tundra','harabe','gemi','malikane','kale_alti_zindan','tarikat_mabedi'].includes(type))refineExtendedGeometry(type,geometry,W,Hh,seed);
 return{schemaVersion:SV,generatorVersion:GV,type,seed,width:W,height:Hh,settings:Object.assign({grid:true,labels:true,vignette:true},o.settings),geometry:rd(geometry),entities:[],meta:{nextId:1}}}

const BG=new WeakMap();
function renderToString(s,opt){opt=Object.assign({},s.settings,opt);const W=s.width,H=s.height,k=s.type+"|"+s.seed+"|"+W+"|"+H;let bg=BG.get(s.geometry);if(!bg||bg.k!==k){bg={k,v:defs(W,H)+RD[s.type](s)+renderArtPass(s)+renderIllustratedProps(s)+renderExtendedLandmarks(s)+renderBatchOneArtPass(s)+renderBatchTwoArtPass(s)+renderBatchThreeArtPass(s)};BG.set(s.geometry,bg)}
 let o=`<svg xmlns="http://www.w3.org/2000/svg" class="${opt.zoom?"zoom":""}" viewBox="0 0 ${W*C} ${H*C}" width="100%" preserveAspectRatio="xMidYMid meet" role="img" aria-label="${esc(TYPES[s.type])} haritası"><g transform="scale(${C})"><g pointer-events="none">${bg.v}`;
 if(opt.grid){let d='';for(let i=1;i<W;i++)d+=`M${i} 0V${H}`;for(let j=1;j<H;j++)d+=`M0 ${j}H${W}`;o+=`<path d="${d}" stroke="#fff" stroke-opacity=".07" stroke-width=".03" fill="none"/>`}
 if(opt.vignette)o+=`<rect width="${W}" height="${H}" fill="url(#vig)"/>`;
 const difficultCells=Array.isArray(s.geometry?.movementTerrain?.difficultCells)?s.geometry.movementTerrain.difficultCells:[];
 const coverSegments=Array.isArray(s.geometry?.coverSegments)?s.geometry.coverSegments:[];
 const coverMarks=coverSegments.filter(segment=>
   segment&&Number.isFinite(segment.x1)&&Number.isFinite(segment.y1)&&Number.isFinite(segment.x2)&&Number.isFinite(segment.y2)&&
   segment.x1>=0&&segment.x1<=W&&segment.x2>=0&&segment.x2<=W&&
   segment.y1>=0&&segment.y1<=H&&segment.y2>=0&&segment.y2<=H&&
   (segment.level==='half'||segment.level==='three_quarters'||segment.level==='total')&&
   (segment.x1!==segment.x2||segment.y1!==segment.y2)
 ).map(segment=>{
   const color=segment.level==='half'?'#e4b45f':segment.level==='three_quarters'?'#e98b69':'#e5eaf2';
   const width=segment.level==='half'?'.12':segment.level==='three_quarters'?'.16':'.2';
   const dash=segment.level==='half'?'.22 .12':segment.level==='three_quarters'?'.18 .08':'';
   const label=segment.level==='half'?'YARIM':segment.level==='three_quarters'?'3/4':'TAM';
   const mx=(segment.x1+segment.x2)/2,my=(segment.y1+segment.y2)/2;
   return '<g data-cover-level="'+segment.level+'" pointer-events="none"><line x1="'+segment.x1+'" y1="'+segment.y1+'" x2="'+segment.x2+'" y2="'+segment.y2+'" stroke="'+color+'" stroke-width="'+width+'" stroke-linecap="round" '+(dash?'stroke-dasharray="'+dash+'"':'')+'/><text x="'+mx+'" y="'+(my-.18)+'" text-anchor="middle" font-size=".28" font-family="system-ui,sans-serif" font-weight="700" fill="'+color+'" stroke="#17131a" stroke-width=".035" paint-order="stroke">'+label+'</text></g>';
 }).join('');
 if(coverMarks)o+='<g id="combat-cover-segments">'+coverMarks+'</g>';
 const difficultMarks=difficultCells.filter(cell=>Number.isInteger(cell?.x)&&Number.isInteger(cell?.y)&&cell.x>=0&&cell.x<W&&cell.y>=0&&cell.y<H)
   .map(cell=>`<rect x="${cell.x}" y="${cell.y}" width="1" height="1" fill="#c18b42" fill-opacity=".25" stroke="#f0c77e" stroke-opacity=".95" stroke-width=".045" stroke-dasharray=".12 .08"/>`).join('');
 if(difficultMarks)o+=`<g id="movement-terrain-difficult" pointer-events="none">${difficultMarks}</g>`;
 o+=`<g transform="translate(${W-1.6} 1.6)" opacity=".8"><circle r=".7" fill="#000" opacity=".4"/><path d="M0-.55L.18 0L0 .55L-.18 0Z" fill="#e8d9a8"/><text y="-.75" text-anchor="middle" font-size=".4" fill="#e8d9a8" font-family="serif">K</text></g>`;
 const rendered=s.entities.slice().sort((a,b)=>entityLayer(a,opt.assets)-entityLayer(b,opt.assets)||entityWorldPose(s,a).y-entityWorldPose(s,b).y||a.id.localeCompare(b.id)).map(e=>renderEntitySvg(s,e,opt.labels,opt.assets,opt.assetBaseUrl)).join('');o+='</g><g id="entities">'+rendered+'</g></g></svg>';return o}
function renderScene(t,s,opt){const h=renderToString(s,opt);if(t&&'innerHTML'in t)t.innerHTML=h;return h}
function serializeScene(s){return JSON.stringify(s)}
function bad(m){throw new Error('Geçersiz sahne dosyası: '+m)}
function chk(v,d){if(d>8||v==null)return;if(typeof v==='number'){if(!Number.isFinite(v))bad('sayı değeri sonsuz veya geçersiz')}else if(typeof v==='string'){if(!/^[\w#.,\- ]{0,2000}$/.test(v))bad('izin verilmeyen karakter')}else if(Array.isArray(v)){if(v.length>3000)bad('liste çok büyük');v.forEach(x=>chk(x,d+1))}else if(typeof v==='object')Object.values(v).forEach(x=>chk(x,d+1))}
const NEED={orman:['clearings','path','trees','bushes','rocks','stumps','flowers'],magara:['grid','rooms','stalagmites','crystals','pebbles','puddles','dark'],han:['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels'],zindan:['grid','rooms','doors','pillars','traps','chests','altar','tints'],koy:['square','road','branches','houses','fences','fields','gardens','trees','well','lamps','hay','entrances'],mahalle:['streets','blocks','buildings','courtyards','arcades','trees','lamps','drains','benches','entrances'],pazar:['square','lanes','shops','stalls','carts','crates','lamps','fountain','banners','entrances'],tapinak:['outer','nave','sanctuary','altar','pews','columns','windows','sideAltars','candles','lamps','banners','entrance','mosaic','steps'],demirci:['room','forge','chimney','workbench','anvil','waterTrough','racks','windows','tools','coal','bars','wood','door','bellows','quenchBucket','entrances'],mezarlik:['bounds','gate','walls','mausoleums','path','graves','statues','trees','shrubs','lamps','flowers','crypt','entrances'],liman:['water','quay','docks','vessels','warehouse','fishMarket','crane','crates','barrels','bollards','lamps','shoreline','entrances'],kale:['moat','wall','walls','towers','gate','gatehouse','keep','courtyard','barracks','stables','bridge','flags','well','siegeEngines','entrances'],maden:['chambers','tunnels','tracks','supportFrames','carts','oreVeins','shafts','pools','crystals','props','entrances'],kanalizasyon:['channels','walkways','chambers','grates','pipes','bridges','gates','ladders','debris','vents','entrances'],buyucu_kulesi:['cx','cy','outerR','innerR','rooms','walls','shelves','desks','crystals','runes','windows','portal','stairs','entrances'],bataklik:['pools','islands','channels','reeds','deadTrees','logs','boardwalks','hummocks','entrances'],col:['dunes','canyon','oasis','pools','rocks','palms','tents','trail','well','entrances'],tundra:['snowDrifts','iceFields','frozenLake','crevasses','caveMouths','rocks','pines','tracks','camp','entrances'],harabe:['streets','plazas','structures','brokenWalls','columns','debris','overgrowth','statues','wells','entrances'],gemi:['hull','deck','rooms','walls','doors','masts','sails','rigging','hatches','wheel','cannons','cargo','entrances'],malikane:['grounds','courtyard','mainHall','wings','rooms','walls','doors','windows','stairs','gardens','fountain','serviceCorridors','entrances'],kale_alti_zindan:['rooms','corridors','cells','gates','guardPosts','oubliettes','tortureChamber','chapel','crypts','staircases','escapeTunnels','waterChannels','entrances'],tarikat_mabedi:['bounds','rooms','passages','secretEntrances','ritualHall','altar','idol','initiation','cells','archive','guardPosts','braziers','runes','escapeRoutes','entrances']}

// Asset Manifest V1 is separate from the scene document. Scene instances store references only.
const ASSET_ID=/^[a-z0-9][a-z0-9._-]{0,95}$/i,ASSET_VERSION=/^[a-z0-9][a-z0-9._-]{0,31}$/i;
const ASSET_LAYERS={'zemin-dekoru':10,'fiziksel-nesne':20,'yuzey-esyasi':30,'karakter-tokeni':40,'ust-katman':50};
const ASSET_FLAGS=['blocksMovement','blocksVision','providesCover','interactable','walkable','supportsItems','flammable'];
function assetError(m){throw new Error('Geçersiz asset manifesti: '+m)}
function safeAssetFile(file,format){
 if(typeof file!=='string'||file.length<1||file.length>240||/^(?:[a-z]+:|\/|\\)/i.test(file)||file.includes('\\')||!/^[-A-Za-z0-9._/]+$/.test(file))return false;
 const parts=file.split('/');if(parts.some(p=>!p||p==='.'||p==='..'))return false;
 return(file.split('.').pop()||'').toLowerCase()===String(format).toLowerCase();
}
function validateAssetManifest(manifest){
 const assets=Array.isArray(manifest)?manifest:manifest&&manifest.assets,version=Array.isArray(manifest)?1:manifest&&manifest.manifestVersion;
 if(version!==1||!Array.isArray(assets)||assets.length>5000)assetError('manifestVersion 1 ve en çok 5000 asset bekleniyor');
 const seen=new Set(),out=[],placements=new Set(['floor','wall','wall_mount','water','deck','roof','ceiling']);
 for(const raw of assets){
  if(!raw||typeof raw!=='object'||!ASSET_ID.test(String(raw.assetId||''))||!ASSET_VERSION.test(String(raw.version||'')))assetError('assetId veya version geçersiz');
  const key=String(raw.assetId)+'@'+String(raw.version);if(seen.has(key))assetError('yinelenen asset sürümü: '+key);seen.add(key);
  const format=String(raw.format||'').toLowerCase();
  if(!['png','webp','svg'].includes(format)||!safeAssetFile(raw.file,format))assetError('dosya yolu veya biçimi güvenli değil: '+key);
  let sourceFile;if(raw.sourceFile!=null){if(typeof raw.sourceFile!=='string'||!safeAssetFile(raw.sourceFile,'svg'))assetError('sourceFile güvenli bir SVG yolu olmalı: '+key);sourceFile=raw.sourceFile;}
  if(!Number.isInteger(raw.widthPx)||!Number.isInteger(raw.heightPx)||raw.widthPx<=0||raw.widthPx>8192||raw.heightPx<=0||raw.heightPx>8192||!Number.isFinite(raw.footprintW)||raw.footprintW<=0||raw.footprintW>60||!Number.isFinite(raw.footprintH)||raw.footprintH<=0||raw.footprintH>44)assetError('piksel veya footprint boyutu geçersiz: '+key);
  const anchor=raw.anchor;if(!anchor||!Number.isFinite(anchor.x)||!Number.isFinite(anchor.y)||anchor.x<0||anchor.x>1||anchor.y<0||anchor.y>1)assetError('anchor x/y 0..1 aralığında olmalı: '+key);
  const defaultRotation=Number.isFinite(raw.defaultRotation)?((raw.defaultRotation%360)+360)%360:0;
  const layer=raw.renderLayer||'fiziksel-nesne';if(!Object.prototype.hasOwnProperty.call(ASSET_LAYERS,layer))assetError('renderLayer bilinmiyor: '+key);
  const visualFootprintW=raw.visualFootprintW==null?raw.footprintW:raw.visualFootprintW,visualFootprintH=raw.visualFootprintH==null?raw.footprintH:raw.visualFootprintH;
  if(!Number.isFinite(visualFootprintW)||visualFootprintW<=0||visualFootprintW>60||!Number.isFinite(visualFootprintH)||visualFootprintH<=0||visualFootprintH>44)assetError('visualFootprintW/H geçersiz: '+key);
  const placementType=raw.placementType==null?'floor':raw.placementType;if(!placements.has(placementType))assetError('placementType bilinmiyor: '+key);
  let allowedRotations;
  if(raw.allowedRotations!=null){
   if(!Array.isArray(raw.allowedRotations)||!raw.allowedRotations.length||raw.allowedRotations.length>360||raw.allowedRotations.some(v=>!Number.isInteger(v)||v<0||v>359)||new Set(raw.allowedRotations).size!==raw.allowedRotations.length||!raw.allowedRotations.includes(defaultRotation))assetError('allowedRotations geçersiz veya defaultRotation listede değil: '+key);
   allowedRotations=raw.allowedRotations.slice();
  }
  const gp=raw.gameplayProperties&&typeof raw.gameplayProperties==='object'?raw.gameplayProperties:{},gameplayProperties={};
  if(gp.flammable!=null&&typeof gp.flammable!=='boolean')assetError('flammable true/false olmalı: '+key);
  ASSET_FLAGS.forEach(k=>gameplayProperties[k]=gp[k]===true);
  if(gp.coverLevel!=null){if(!['none','half','three-quarters','full'].includes(gp.coverLevel))assetError('coverLevel geçersiz: '+key);gameplayProperties.coverLevel=gp.coverLevel}
  if(gp.collisionFootprint!=null){const f=gp.collisionFootprint;if(!f||!['x','y','w','h'].every(k=>Number.isFinite(f[k]))||f.w<=0||f.h<=0||Math.abs(f.x)>60||Math.abs(f.y)>44||f.w>60||f.h>44)assetError('collisionFootprint geçersiz: '+key);gameplayProperties.collisionFootprint={x:f.x,y:f.y,w:f.w,h:f.h}}
  const variants=raw.variants==null?[]:raw.variants;if(!Array.isArray(variants)||variants.length>64)assetError('variants liste olmalı: '+key);
  const variantIds=new Set(),normalizedVariants=variants.map(v=>{if(!v||typeof v!=='object'||!ASSET_ID.test(String(v.id||'')))assetError('variant id geçersiz: '+key);if(variantIds.has(v.id))assetError('yinelenen variant: '+key+'/'+v.id);variantIds.add(v.id);const vf=String(v.format||format).toLowerCase();if(!['png','webp','svg'].includes(vf)||!safeAssetFile(v.file,vf))assetError('variant dosyası güvenli değil: '+key+'/'+v.id);return{id:v.id,file:v.file,format:vf}});
  const stateOptions=raw.stateOptions==null?[]:raw.stateOptions;if(!Array.isArray(stateOptions)||stateOptions.length>64||stateOptions.some(v=>typeof v!=='string'||!ASSET_ID.test(v))||new Set(stateOptions).size!==stateOptions.length)assetError('stateOptions geçersiz: '+key);
  const tags=raw.tags==null?[]:raw.tags;if(!Array.isArray(tags)||tags.length>64||tags.some(t=>typeof t!=='string'||t.length>48||!/^[\p{L}\p{N}_ -]+$/u.test(t)))assetError('tags geçersiz: '+key);
  const normalized={assetId:raw.assetId,version:String(raw.version),name:String(raw.name||raw.assetId).slice(0,100),category:String(raw.category||'diger').slice(0,64),file:raw.file,sourceFile,format,widthPx:raw.widthPx,heightPx:raw.heightPx,footprintW:raw.footprintW,footprintH:raw.footprintH,visualFootprintW,visualFootprintH,anchor:{x:anchor.x,y:anchor.y},defaultRotation,allowedRotations,placementType,renderLayer:layer,variants:normalizedVariants,stateOptions:stateOptions.slice(),tags:tags.slice(),gameplayProperties};
  if(raw.sourceMetadata!=null){
   if(!raw.sourceMetadata||typeof raw.sourceMetadata!=='object'||Array.isArray(raw.sourceMetadata))assetError('sourceMetadata bir JSON nesnesi olmalı: '+key);
   let encoded;
   try{encoded=JSON.stringify(raw.sourceMetadata)}catch(_){assetError('sourceMetadata JSON olarak serileştirilemiyor: '+key)}
   if(typeof encoded!=='string'||new TextEncoder().encode(encoded).length>32768)assetError('sourceMetadata 32 KiB sınırını aşıyor: '+key);
   normalized.sourceMetadata=JSON.parse(encoded);
  }
  out.push(normalized);
 }
 return{manifestVersion:1,assets:out};
}
function resolveAsset(manifest,assetId,version){
 if(!ASSET_ID.test(String(assetId||''))||!ASSET_VERSION.test(String(version||'')))throw new Error('Asset kimliği ve sürümü zorunlu.');
 const m=validateAssetManifest(manifest),a=m.assets.find(x=>x.assetId===assetId&&x.version===String(version));
 if(!a)throw new Error('Asset bulunamadı veya sürümü eşleşmiyor: '+assetId+'@'+version);return a;
}
function resolveAssetUrl(file,assetBaseUrl){
 const ext=String(file||'').split('.').pop().toLowerCase();
 if(!safeAssetFile(file,ext))throw new Error('Asset dosya yolu güvenli değil.');
 if(!assetBaseUrl)return file;
 const base=String(assetBaseUrl).replace(/\/+$/,'')+'/';
 if(!/^https:\/\/[a-z0-9-]+\.supabase\.co\/storage\/v1\/object\/public\/gm-scene-assets\/$/i.test(base))throw new Error('Asset base URL izin verilen Storage bucket adresi değil.');
 return base+file.split('/').map(encodeURIComponent).join('/');
}
function normalizeRotation(v){if(!Number.isFinite(v))throw new Error('Dönüş açısı geçersiz.');return Math.round((((v%360)+360)%360)*100)/100}
function rotatePoint(p,angle){const r=angle*Math.PI/180,c=Math.cos(r),s=Math.sin(r);return{x:p.x*c-p.y*s,y:p.x*s+p.y*c}}
function entityAsset(e,manifest){return e&&e.assetId?resolveAsset(manifest,e.assetId,e.assetVersion):null}
function entityMap(s){return new Map(s.entities.map(e=>[e.id,e]))}
function entityWorldPose(s,e,seen){
 const map=entityMap(s),visited=seen||new Set();if(visited.has(e.id))throw new Error('Nesne ebeveyn döngüsü tespit edildi.');visited.add(e.id);
 const parentId=e.parentId||e.surfaceId;if(!parentId)return{x:e.x,y:e.y,rotation:e.rotation||0};
 const parent=map.get(parentId);if(!parent)throw new Error('Bağlı nesnenin ebeveyni bulunamadı: '+parentId);
 const pp=entityWorldPose(s,parent,visited),local=rotatePoint({x:e.x,y:e.y},pp.rotation);
 return{x:pp.x+local.x,y:pp.y+local.y,rotation:normalizeRotation(pp.rotation+(e.rotation||0))};
}
function footprintPolygon(asset,x,y,rotation,rect){
 const f=rect||{x:-asset.anchor.x*asset.footprintW,y:-asset.anchor.y*asset.footprintH,w:asset.footprintW,h:asset.footprintH};
 return[{x:f.x,y:f.y},{x:f.x+f.w,y:f.y},{x:f.x+f.w,y:f.y+f.h},{x:f.x,y:f.y+f.h}].map(p=>{const q=rotatePoint(p,rotation);return{x:x+q.x,y:y+q.y}});
}
function polygonsOverlap(a,b){
 for(const poly of[a,b])for(let i=0;i<poly.length;i++){
  const p=poly[i],q=poly[(i+1)%poly.length],axis={x:-(q.y-p.y),y:q.x-p.x};
  const project=points=>{const vals=points.map(v=>v.x*axis.x+v.y*axis.y);return[Math.min(...vals),Math.max(...vals)]};
  const pa=project(a),pb=project(b);if(pa[1]<=pb[0]+1e-8||pb[1]<=pa[0]+1e-8)return false;
 }
 return true;
}
function validateSceneObjects(s,manifest){
 const map=entityMap(s),poses=new Map();s.entities.forEach(e=>{if(e.assetId)entityAsset(e,manifest);if(e.parentId&&e.surfaceId&&e.parentId!==e.surfaceId)throw new Error('parentId ve surfaceId aynı yüzeyi göstermeli.')});
 function pose(e){if(!poses.has(e.id))poses.set(e.id,entityWorldPose(s,e));return poses.get(e.id)}
 for(const e of s.entities){
  if(!e.assetId)continue;
  const a=entityAsset(e,manifest),p=pose(e),parentId=e.parentId||e.surfaceId;
  if(parentId){
   const parent=map.get(parentId),pa=parent&&entityAsset(parent,manifest);
   if(!parent||parent.kind!=='object'||!pa)throw new Error('Üst nesne bulunamadı veya asset tabanlı nesne değil.');
   if(e.surfaceId&&!pa.gameplayProperties.supportsItems)throw new Error('Bu nesne destek yüzeyi olarak eşya taşıyamaz.');
   const poly=footprintPolygon(a,e.x,e.y,e.rotation||0),visual=visualFootprintPolygon(a,e.x,e.y,e.rotation||0),px=-pa.anchor.x*pa.footprintW,py=-pa.anchor.y*pa.footprintH;
   if(poly.some(v=>v.x<px-1e-7||v.y<py-1e-7||v.x>px+pa.footprintW+1e-7||v.y>py+pa.footprintH+1e-7))throw new Error('Üst yüzeye yerleştirilen eşya yüzey sınırlarını aşıyor.');
   if(visual.some(v=>v.x<px-1e-7||v.y<py-1e-7||v.x>px+pa.footprintW+1e-7||v.y>py+pa.footprintH+1e-7))throw new Error('Üst yüzeye yerleştirilen eşyanın görsel footprint alanı yüzeyi aşıyor.');
  }else{
   const poly=footprintPolygon(a,p.x,p.y,p.rotation),visual=visualFootprintPolygon(a,p.x,p.y,p.rotation),xs=poly.map(v=>v.x),ys=poly.map(v=>v.y),vxs=visual.map(v=>v.x),vys=visual.map(v=>v.y);
   if(Math.min(...xs)<-1e-7||Math.min(...ys)<-1e-7||Math.max(...xs)>s.width+1e-7||Math.max(...ys)>s.height+1e-7)throw new Error('Nesne footprint alanı harita sınırlarını aşıyor.');
   if(Math.min(...vxs)<-1e-7||Math.min(...vys)<-1e-7||Math.max(...vxs)>s.width+1e-7||Math.max(...vys)>s.height+1e-7)throw new Error('Nesnenin görsel footprint alanı harita sınırlarını aşıyor.');
  }
 }
 const blockers=s.entities.filter(e=>e.assetId&&!e.parentId&&!e.surfaceId&&entityAsset(e,manifest).gameplayProperties.blocksMovement);
 for(let i=0;i<blockers.length;i++)for(let j=i+1;j<blockers.length;j++){
  const a=blockers[i],b=blockers[j],aa=entityAsset(a,manifest),bb=entityAsset(b,manifest),ap=pose(a),bp=pose(b);
  if(polygonsOverlap(footprintPolygon(aa,ap.x,ap.y,ap.rotation,aa.gameplayProperties.collisionFootprint),footprintPolygon(bb,bp.x,bp.y,bp.rotation,bb.gameplayProperties.collisionFootprint)))throw new Error('Fiziksel nesnelerin çarpışan footprint alanları üst üste gelemez.');
 }
 return true;
}

function visualFootprintPolygon(asset,x,y,rotation){
 const visual={...asset,footprintW:asset.visualFootprintW||asset.footprintW,footprintH:asset.visualFootprintH||asset.footprintH};
 return footprintPolygon(visual,x,y,rotation);
}

const ROUTE_KEYS=['path','road','trail','streets','tunnels','tracks','channels','walkways','boardwalks','corridors','passages','serviceCorridors','escapeTunnels','escapeRoutes','waterChannels','carriageDrive','crevasses'];
const AREA_KEYS=['walkways','bridges','reserved'];
function collectPlacementPaths(value,out){
 if(!value)return;
 if(Array.isArray(value)){
  if(value.length>=2&&value.every(p=>p&&Number.isFinite(p.x)&&Number.isFinite(p.y))){out.push(value);return;}
  value.forEach(v=>collectPlacementPaths(v,out));return;
 }
 if(typeof value==='object'){
  if(Array.isArray(value.points))collectPlacementPaths(value.points,out);
  else if(Array.isArray(value.path))collectPlacementPaths(value.path,out);
 }
}
function polygonIntersectsRect(poly,rect){
 const q=[{x:rect.x,y:rect.y},{x:rect.x+rect.w,y:rect.y},{x:rect.x+rect.w,y:rect.y+rect.h},{x:rect.x,y:rect.y+rect.h}];
 return polygonsOverlap(poly,q);
}
function collectWallSegments(value,out){
 if(!value)return;
 if(Array.isArray(value)){
  if(value.length===4&&value.every(Number.isFinite)){
   out.push({a:{x:value[0],y:value[1]},b:{x:value[2],y:value[3]}});
   return;
  }
  if(value.length>=2&&value.every(p=>p&&Number.isFinite(p.x)&&Number.isFinite(p.y))){
   for(let i=1;i<value.length;i++)out.push({a:value[i-1],b:value[i]});
   return;
  }
  value.forEach(v=>collectWallSegments(v,out));
  return;
 }
 if(typeof value!=='object')return;
 if(['x1','y1','x2','y2'].every(k=>Number.isFinite(value[k]))){
  out.push({a:{x:value.x1,y:value.y1},b:{x:value.x2,y:value.y2}});
  return;
 }
 if(value.a&&value.b&&Number.isFinite(value.a.x)&&Number.isFinite(value.a.y)&&Number.isFinite(value.b.x)&&Number.isFinite(value.b.y)){
  out.push({a:value.a,b:value.b});
  return;
 }
 if(['x','y','w','h'].every(k=>Number.isFinite(value[k]))&&value.w>0&&value.h>0){
  const x=value.x,y=value.y,w=value.w,h=value.h;
  out.push(
   {a:{x,y},b:{x:x+w,y}},
   {a:{x:x+w,y},b:{x:x+w,y:y+h}},
   {a:{x:x+w,y:y+h},b:{x,y:y+h}},
   {a:{x,y:y+h},b:{x,y}}
  );
 }
}
function wallSegmentBufferPolygon(segment,halfWidth){
 const dx=segment.b.x-segment.a.x,dy=segment.b.y-segment.a.y,length=Math.hypot(dx,dy);
 if(length<1e-8)return null;
 const nx=-dy/length*halfWidth,ny=dx/length*halfWidth,a=segment.a,b=segment.b;
 return[
  {x:a.x+nx,y:a.y+ny},{x:b.x+nx,y:b.y+ny},
  {x:b.x-nx,y:b.y-ny},{x:a.x-nx,y:a.y-ny}
 ];
}
function polygonInsideRect(poly,rect){
 return poly.every(p=>p.x>=rect.x-1e-8&&p.x<=rect.x+rect.w+1e-8&&p.y>=rect.y-1e-8&&p.y<=rect.y+rect.h+1e-8);
}
function placementRouteConflict(scene,asset,pose,visualPolygon){
 const g=scene.geometry||{},placementType=asset.placementType;
 if(placementType==='wall'||placementType==='wall_mount'){
  const segments=[];
  collectWallSegments(g.walls,segments);
  // Prefer explicit wall segments; a bounding rectangle can include gate gaps
  // that the generator intentionally removes from its segment list.
  if(!segments.length)collectWallSegments(g.wall,segments);
  if(!segments.length)return{code:'wall-surface-unavailable',message:'Bu mekânın geometrisinde doğrulanabilir duvar çizgisi yok.'};
  const touchesWall=segments.some(segment=>{
   const buffer=wallSegmentBufferPolygon(segment,.35);
   return buffer&&polygonsOverlap(visualPolygon,buffer);
  });
  if(!touchesWall)return{code:'wall-surface-mismatch',message:'Duvar objesi bir duvar çizgisine temas etmiyor.'};
  return null;
 }
 if(placementType==='deck'){
  const deck=g.deck;
  if(!deck||!['x','y','w','h'].every(k=>Number.isFinite(deck[k]))||deck.w<=0||deck.h<=0)
   return{code:'deck-surface-unavailable',message:'Bu mekânın geometrisinde doğrulanabilir güverte alanı yok.'};
  if(!polygonInsideRect(visualPolygon,deck))
   return{code:'deck-surface-mismatch',message:'Güverte objesinin görsel alanı güverte sınırları dışına taşıyor.'};
  return null;
 }
 if(placementType==='water'){
  const water=g.water;
  if(!water||!['x','y','w','h'].every(k=>Number.isFinite(water[k]))||water.w<=0||water.h<=0)
   return{code:'water-surface-unavailable',message:'Bu mekânın geometrisinde doğrulanabilir su yüzeyi yok.'};
  if(!polygonInsideRect(visualPolygon,water))
   return{code:'water-surface-mismatch',message:'Tekne veya yüzen nesnenin görsel alanı su yüzeyinin dışına taşıyor.'};
  return null;
 }
 if(placementType!=='floor')return{code:'unsupported-placement-type',message:'Bu yerleşim türü için bu mekânda henüz doğrulanabilir yüzey kuralı yok.'};
 const radius=Math.hypot(asset.visualFootprintW||asset.footprintW,asset.visualFootprintH||asset.footprintH)*.5;
 if(Array.isArray(g.grid)){
  const xs=visualPolygon.map(p=>p.x),ys=visualPolygon.map(p=>p.y);
  const x0=Math.max(0,Math.floor(Math.min(...xs))),x1=Math.min(scene.width-1,Math.floor(Math.max(...xs)-1e-8));
  const y0=Math.max(0,Math.floor(Math.min(...ys))),y1=Math.min(scene.height-1,Math.floor(Math.max(...ys)-1e-8));
  for(let y=y0;y<=y1;y++)for(let x=x0;x<=x1;x++){
   const cell=String(g.grid[y]||'')[x];
   if((cell==='#'||cell===',')&&polygonIntersectsRect(visualPolygon,{x,y,w:1,h:1}))
    return{code:cell===','?'protected-corridor':'blocked-grid-cell',message:cell===','?'Nesne korunan koridorun üzerine yerleşemez.':'Nesne duvar/kapalı hücre üzerine yerleşemez.'};
  }
 }
 const paths=[];
 for(const key of ROUTE_KEYS)collectPlacementPaths(g[key],paths);
 for(const path of paths){
  const pad=path.length>2?0.85:0.65;
  if(scenePathDistance(path,pose.x,pose.y)<radius+pad)
   return{code:'protected-route',message:'Nesne korunan geçit, yol veya su hattına fazla yakın.'};
 }
 for(const key of AREA_KEYS){
  const values=Array.isArray(g[key])?g[key]:[];
  for(const area of values){
   if(area&&Number.isFinite(area.x)&&Number.isFinite(area.y)&&Number.isFinite(area.w)&&Number.isFinite(area.h)&&polygonIntersectsRect(visualPolygon,{x:area.x,y:area.y,w:area.w,h:area.h}))
    return{code:'protected-area',message:'Nesne korunan yürüyüş/bağlantı alanının üzerine yerleşemez.'};
  }
 }
 for(const entrance of (Array.isArray(g.entrances)?g.entrances:[])){
  if(entrance&&Number.isFinite(entrance.x)&&Number.isFinite(entrance.y)&&Math.hypot(entrance.x-pose.x,entrance.y-pose.y)<radius+1.05)
   return{code:'protected-entrance',message:'Nesne kapı veya giriş açıklığını kapatamaz.'};
 }
 for(const door of [...(Array.isArray(g.doors)?g.doors:[]),...(Array.isArray(g.gates)?g.gates:[])]){
  if(door&&Number.isFinite(door.x)&&Number.isFinite(door.y)&&Math.hypot(door.x-pose.x,door.y-pose.y)<radius+.9)
   return{code:'protected-door',message:'Nesne kapı/geçit açıklığını kapatamaz.'};
 }
 return null;
}

function auditScenePlacements(s,manifest){
 const issues=[],entries=[];
 for(const e of s.entities){
  if(!e.assetId)continue;
  const a=entityAsset(e,manifest),p=entityWorldPose(s,e),polygon=visualFootprintPolygon(a,p.x,p.y,p.rotation);
  entries.push({entity:e,asset:a,pose:p,polygon});
  const protectedConflict=placementRouteConflict(s,a,p,polygon);
  if(protectedConflict)issues.push({code:protectedConflict.code,severity:'warning',entityIds:[e.id],assetIds:[a.assetId],message:protectedConflict.message});
 }
 for(let i=0;i<entries.length;i++)for(let j=i+1;j<entries.length;j++){
  const a=entries[i],b=entries[j];
  if(a.entity.parentId===b.entity.id||a.entity.surfaceId===b.entity.id||b.entity.parentId===a.entity.id||b.entity.surfaceId===a.entity.id)continue;
  // Floor decals and upper overlays are explicitly allowed to layer across objects.
  if(a.asset.renderLayer==='zemin-dekoru'||b.asset.renderLayer==='zemin-dekoru'||a.asset.renderLayer==='ust-katman'||b.asset.renderLayer==='ust-katman')continue;
  if(polygonsOverlap(a.polygon,b.polygon)){
   issues.push({code:'visual-overlap',severity:'warning',entityIds:[a.entity.id,b.entity.id],assetIds:[a.asset.assetId,b.asset.assetId],message:'Görsel footprint alanları çakışıyor; yerleşim gözden geçirilmeli.'});
  }
 }
 return{ok:issues.length===0,checkedEntityCount:entries.length,issues};
}
function findFreePlacement(s,entity,manifest,options){
 const opts=options&&typeof options==='object'?options:{},step=Number.isFinite(opts.step)&&opts.step>0?Math.min(2,opts.step):0.5;
 const maxRadius=Number.isFinite(opts.maxRadius)&&opts.maxRadius>=0?Math.min(30,opts.maxRadius):8;
 const maxCandidates=Number.isInteger(opts.maxCandidates)&&opts.maxCandidates>0?Math.min(5000,opts.maxCandidates):512;
 const asset=resolveAsset(manifest,entity.assetId,entity.assetVersion),rotation=normalizeRotation(entity.rotation==null?asset.defaultRotation:entity.rotation);
 if(entity.parentId||entity.surfaceId||asset.placementType!=='floor')return null;
 const origin={x:Number(entity.x),y:Number(entity.y)};
 if(!Number.isFinite(origin.x)||!Number.isFinite(origin.y))throw new Error('Yerleşim başlangıç noktası geçersiz.');
 const candidates=[{x:origin.x,y:origin.y}];
 const rings=Math.ceil(maxRadius/step);
 for(let ring=1;ring<=rings&&candidates.length<maxCandidates;ring++){
  for(let dy=-ring;dy<=ring&&candidates.length<maxCandidates;dy++){
   for(let dx=-ring;dx<=ring&&candidates.length<maxCandidates;dx++){
    if(Math.max(Math.abs(dx),Math.abs(dy))!==ring)continue;
    candidates.push({x:Math.round((origin.x+dx*step)*100)/100,y:Math.round((origin.y+dy*step)*100)/100});
   }
  }
 }
 const id='e-placement-probe';
 if(s.entities.some(e=>e.id===id))throw new Error('Yerleşim denetimi için ayrılmış kimlik zaten kullanılıyor.');
 for(const candidate of candidates){
  const probeScene=JSON.parse(JSON.stringify(s));
  const probe=Object.assign({},entity,{id,x:candidate.x,y:candidate.y,rotation});
  try{
   const protectedConflict=placementRouteConflict(probeScene,asset,{x:candidate.x,y:candidate.y,rotation},visualFootprintPolygon(asset,candidate.x,candidate.y,rotation));
   if(protectedConflict)continue;
   addEntity(probeScene,probe,manifest);
   const audit=auditScenePlacements(probeScene,manifest);
   if(audit.issues.some(issue=>issue.entityIds.includes(id)))continue;
   return{x:candidate.x,y:candidate.y,rotation};
  }catch(_){/* candidate is outside bounds or collides with a blocking footprint */}
 }
 return null;
}

function normalizeAssetState(state){
 if(state==null)return undefined;if(!state||typeof state!=='object'||Array.isArray(state)||Object.keys(state).length>32)throw new Error('Nesne durumu geçersiz.');
 const out={};for(const[k,v]of Object.entries(state)){if(!/^[A-Za-z][A-Za-z0-9_-]{0,31}$/.test(k))throw new Error('Nesne durum alanı geçersiz.');if(typeof v==='string'){if(v.length>96||/[<>]/.test(v))throw new Error('Nesne durum metni geçersiz.');out[k]=v}else if(typeof v==='boolean'||(typeof v==='number'&&Number.isFinite(v)))out[k]=v;else throw new Error('Nesne durum değeri desteklenmiyor.')}return out;
}
function validateAssetStateOptions(asset,state){
 if(!state||!asset||!Array.isArray(asset.stateOptions)||!asset.stateOptions.length||state.assetState==null)return state;
 if(typeof state.assetState!=='string'||!asset.stateOptions.includes(state.assetState))throw new Error('Bu nesne için seçilen durum desteklenmiyor.');
 return state;
}
function entityLayer(e,manifest){if(e.kind==='object'&&e.assetId)return ASSET_LAYERS[resolveAsset(manifest,e.assetId,e.assetVersion).renderLayer];return e.kind==='object'?ASSET_LAYERS['fiziksel-nesne']:ASSET_LAYERS['karakter-tokeni']}
function renderEntitySvg(s,e,labels,manifest,assetBaseUrl){
 if(!e.assetId)return entSvg(e,labels);
 const a=resolveAsset(manifest,e.assetId,e.assetVersion),p=entityWorldPose(s,e),variant=e.variant&&a.variants.find(v=>v.id===e.variant),file=resolveAssetUrl(variant?variant.file:a.file,assetBaseUrl);
 const vw=a.visualFootprintW||a.footprintW,vh=a.visualFootprintH||a.footprintH,x=-a.anchor.x*vw,y=-a.anchor.y*vh;
 const name=labels&&e.name?'<text y="'+(y+vh+.24)+'" text-anchor="middle" font-size=".34" font-family="system-ui,sans-serif" fill="#fff" stroke="#000" stroke-width=".1" paint-order="stroke">'+esc(e.name)+'</text>':'';
 return'<g class="ent asset-entity" data-id="'+esc(e.id)+'" data-asset-id="'+esc(e.assetId)+'" data-asset-version="'+esc(e.assetVersion)+'" transform="translate('+p.x+' '+p.y+') rotate('+p.rotation+')" style="cursor:grab"><image href="'+esc(file)+'" x="'+x+'" y="'+y+'" width="'+vw+'" height="'+vh+'" preserveAspectRatio="none"/>'+name+'</g>';
}

function normEnt(e,W,H,manifest){
 if(!e||typeof e!=='object')bad('varlık nesne olmalı');if(!ID.test(String(e.id||'')))bad('varlık kimliği geçersiz');if(!KINDS[e.kind])bad('varlık türü geçersiz');if(!Number.isFinite(e.x)||!Number.isFinite(e.y))bad('varlık konumu geçersiz');
 const actorId=e.actorId==null?'':String(e.actorId).trim();if(actorId&&!ACTOR_ID.test(actorId))bad('savaşçı bağlantı kimliği geçersiz');if(actorId&&e.kind==='object')bad('nesne savaşçıya bağlanamaz');if(e.assetId!=null&&e.kind!=='object')bad('asset referansı yalnızca nesne varlıklarında kullanılabilir');
 const o={id:String(e.id),kind:e.kind,name:String(e.name||'').slice(0,60),x:cl(Math.round(e.x),0,W-1),y:cl(Math.round(e.y),0,H-1)};if(actorId)o.actorId=actorId.toLowerCase();
 if(e.kind==='object'&&e.assetId!=null){
  const a=resolveAsset(manifest,e.assetId,e.assetVersion);if(e.type!=null)bad('asset tabanlı nesnede eski type alanı kullanılamaz');
  o.assetId=a.assetId;o.assetVersion=a.version;o.x=Math.round(e.x*100)/100;o.y=Math.round(e.y*100)/100;o.rotation=normalizeRotation(e.rotation==null?a.defaultRotation:e.rotation);
  if(a.allowedRotations&&!a.allowedRotations.includes(o.rotation))bad('Bu nesne için izin verilmeyen dönüş açısı.');
  if(e.variant!=null){if(!a.variants.some(v=>v.id===e.variant))bad('asset varyantı bulunamadı');o.variant=e.variant}
  const state=validateAssetStateOptions(a,normalizeAssetState(e.state));if(state)o.state=state;
  if(e.parentId!=null){if(!ID.test(String(e.parentId))||e.parentId===o.id)bad('parentId geçersiz');o.parentId=String(e.parentId)}
  if(e.surfaceId!=null){if(!ID.test(String(e.surfaceId))||e.surfaceId===o.id)bad('surfaceId geçersiz');o.surfaceId=String(e.surfaceId)}
 }else if(e.kind==='object'){o.type=OBJ[e.type]?e.type:'chest'}
 if(e.avatar){if(!/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+\/=]{1,200000}$/.test(e.avatar))bad('avatar biçimi geçersiz');o.avatar=e.avatar}
 return o;
}
function validateCoverSegments2014(geometry,width,height){
 const segments=geometry?.coverSegments;
 if(segments==null)return;
 if(!Array.isArray(segments)||segments.length>200)bad('siper çizgileri geçersiz');
 for(const segment of segments){
  if(!segment||typeof segment!=='object'||Array.isArray(segment)||
     Object.keys(segment).some(key=>!['x1','y1','x2','y2','level'].includes(key))||
     !['x1','y1','x2','y2'].every(key=>typeof segment[key]==='number'&&Number.isFinite(segment[key]))||
     !['half','three_quarters','total'].includes(segment.level)||
     segment.x1<0||segment.x1>width||segment.x2<0||segment.x2>width||
     segment.y1<0||segment.y1>height||segment.y2<0||segment.y2>height||
     (segment.x1===segment.x2&&segment.y1===segment.y2))bad('siper çizgisi koordinatı veya seviyesi geçersiz');
 }
}
function deserializeScene(j,opt){if(typeof j!=='string'||j.length>4e6)bad('metin değil ya da çok büyük');let s;try{s=JSON.parse(j)}catch(e){bad('JSON okunamadı')}
 if(!s||typeof s!=='object')bad('kök nesne bekleniyor');if(s.schemaVersion!==SV)bad('desteklenmeyen şema sürümü: '+s.schemaVersion);if(!TYPES[s.type])bad('mekân türü bilinmiyor');
 if(typeof s.seed!=='string'||!s.seed||s.seed.length>64)bad('seed geçersiz');if(!Number.isInteger(s.width)||s.width<24||s.width>60||!Number.isInteger(s.height)||s.height<18||s.height>44)bad('harita boyutu geçersiz');
 const gm=s.geometry;if(!gm||typeof gm!=='object')bad('geometri yok');NEED[s.type].forEach(k=>{if(gm[k]==null)bad('geometri alanı eksik: '+k)});chk(gm,0);validateCoverSegments2014(gm,s.width,s.height);
 if(gm.grid&&(!Array.isArray(gm.grid)||gm.grid.length!==s.height||gm.grid.some(r=>typeof r!=='string'||r.length!==s.width||/[^#.,]/.test(r))))bad('ızgara boyutu haritayla uyuşmuyor');
 if(!Array.isArray(s.entities)||s.entities.length>500)bad('varlık listesi geçersiz');const manifest=opt&&opt.assets,seen=new Set(),actorSeen=new Set(),ents=s.entities.map(e=>{const n=normEnt(e,s.width,s.height,manifest);if(seen.has(n.id))bad('yinelenen kimlik: '+n.id);seen.add(n.id);if(n.actorId){if(actorSeen.has(n.actorId))bad('savaşçı birden fazla harita varlığına bağlanmış');actorSeen.add(n.actorId)}return n});
 const mx=ents.reduce((a,e)=>{const m=/^e-(\d+)$/.exec(e.id);return m?Math.max(a,+m[1]):a},0);
 const meta={nextId:Math.max(mx+1,Number.isInteger(s.meta&&s.meta.nextId)?s.meta.nextId:1)};
 if(s.meta&&s.meta.combatEncounterId!=null){if(typeof s.meta.combatEncounterId!=='string'||!UUID.test(s.meta.combatEncounterId))bad('karşılaşma bağlantı kimliği geçersiz');meta.combatEncounterId=s.meta.combatEncounterId.toLowerCase()}
 if(actorSeen.size&&!meta.combatEncounterId)bad('bağlı savaşçılar için karşılaşma kimliği eksik');
 const result={schemaVersion:SV,generatorVersion:String(s.generatorVersion||'').slice(0,20),type:s.type,seed:s.seed,width:s.width,height:s.height,settings:Object.assign({grid:true,labels:true,vignette:true},s.settings&&typeof s.settings==='object'?{grid:!!s.settings.grid,labels:!!s.settings.labels,vignette:!!s.settings.vignette}:{}),geometry:gm,entities:ents,meta};if(ents.some(e=>e.assetId))validateSceneObjects(result,manifest);return result}
function addEntity(s,e,manifest){e=Object.assign({},e);if(!e.id)e.id='e-'+(s.meta.nextId++);const n=normEnt(e,s.width,s.height,manifest);if(s.entities.some(x=>x.id===n.id))throw new Error('Bu kimlik zaten kullanılıyor: '+n.id);if(n.actorId&&s.entities.some(x=>x.actorId===n.actorId))throw new Error('Bu savaşçı zaten haritada bağlı.');s.entities.push(n);try{if(n.assetId)validateSceneObjects(s,manifest)}catch(err){s.entities.pop();throw err}return n}
function find(s,id){const e=s.entities.find(x=>x.id===id);if(!e)throw new Error('Varlık bulunamadı: '+id);return e}
function bindEntity(s,id,actorId,encounterId){const e=find(s,id),value=String(actorId||'').trim().toLowerCase();
 if(!value){delete e.actorId;if(!s.entities.some(x=>x.actorId)){delete s.meta.combatEncounterId}return e}
 if(!ACTOR_ID.test(value))throw new Error('Geçersiz savaşçı kimliği.');
 if(e.kind==='object')throw new Error('Nesne savaşçıya bağlanamaz.');
 if(!UUID.test(String(encounterId||'')))throw new Error('Aktif karşılaşma seçimi bulunamadı.');
 if(s.entities.some(x=>x!==e&&x.actorId===value))throw new Error('Bu savaşçı zaten haritada bağlı.');
 e.actorId=value;s.meta=s.meta||{};s.meta.combatEncounterId=String(encounterId).toLowerCase();return e}
function moveEntity(s,id,p,manifest){
 const e=find(s,id);if(!p||!Number.isFinite(p.x)||!Number.isFinite(p.y))throw new Error('Geçersiz konum.');
 if(!e.assetId){e.x=cl(Math.round(p.x),0,s.width-1);e.y=cl(Math.round(p.y),0,s.height-1);return e}
 const a=resolveAsset(manifest,e.assetId,e.assetVersion),old={x:e.x,y:e.y,rotation:e.rotation};e.x=Math.round(p.x*100)/100;e.y=Math.round(p.y*100)/100;
 if(p.rotation!=null){e.rotation=normalizeRotation(p.rotation);if(a.allowedRotations&&!a.allowedRotations.includes(e.rotation)){Object.assign(e,old);throw new Error('Bu nesne için izin verilmeyen dönüş açısı.');}}
 try{validateSceneObjects(s,manifest)}catch(err){Object.assign(e,old);throw err}return e;
}
function updateEntityState(s,id,patch,manifest){
 const e=find(s,id);if(!e.assetId||e.kind!=='object')throw new Error('Durum yalnızca asset tabanlı nesnelere uygulanabilir.');
 if(!patch||typeof patch!=='object'||Array.isArray(patch))throw new Error('Nesne durumu güncellemesi nesne olmalı.');
 const current=Object.assign({},e.state||{}),merged=Object.assign(current,patch),state=validateAssetStateOptions(manifest?resolveAsset(manifest,e.assetId,e.assetVersion):null,normalizeAssetState(merged));
 if(state)e.state=state;else delete e.state;return e;
}
function setEntityState(s,id,nextState,manifest){
 const e=find(s,id);if(!e.assetId||e.kind!=='object')throw new Error('Durum yalnızca asset tabanlı nesnelere uygulanabilir.');
 const state=validateAssetStateOptions(manifest?resolveAsset(manifest,e.assetId,e.assetVersion):null,normalizeAssetState(nextState));if(state)e.state=state;else delete e.state;return e;
}
function setEntityVariant(s,id,variant,manifest){
 const e=find(s,id);if(!e.assetId||e.kind!=='object')throw new Error('Varyant yalnızca asset tabanlı nesnelere uygulanabilir.');
 const asset=entityAsset(e,manifest);
 if(variant==null||variant===''){delete e.variant;return e}
 if(!asset.variants.some(v=>v.id===variant))throw new Error('Asset varyantı bulunamadı: '+variant);
 e.variant=variant;return e;
}
function attachEntity(s,childId,parentId,position,manifest){const child=find(s,childId),parent=find(s,parentId);if(!child.assetId||!parent.assetId||child.kind!=='object'||parent.kind!=='object')throw new Error('Yalnızca asset tabanlı nesneler ilişkilendirilebilir.');if(child.id===parent.id)throw new Error('Nesne kendisine bağlanamaz.');let p=parent;while(p&&(p.parentId||p.surfaceId)){const next=p.parentId||p.surfaceId;if(next===child.id)throw new Error('Döngüsel nesne ilişkisi kurulamaz.');p=s.entities.find(x=>x.id===next)}if(!entityAsset(parent,manifest).gameplayProperties.supportsItems)throw new Error('Bu nesne eşya destekleyen bir yüzeye sahip değil.');if(!position||!Number.isFinite(position.x)||!Number.isFinite(position.y))throw new Error('Yüzey yerel koordinatı geçersiz.');const old={x:child.x,y:child.y,parentId:child.parentId,surfaceId:child.surfaceId};child.x=Math.round(position.x*100)/100;child.y=Math.round(position.y*100)/100;child.parentId=parent.id;child.surfaceId=parent.id;try{validateSceneObjects(s,manifest)}catch(err){Object.assign(child,old);throw err}return child}
function detachEntity(s,id,manifest){const e=find(s,id);if(!e.parentId&&!e.surfaceId)return e;const p=entityWorldPose(s,e),old={x:e.x,y:e.y,rotation:e.rotation,parentId:e.parentId,surfaceId:e.surfaceId};e.x=Math.round(p.x*100)/100;e.y=Math.round(p.y*100)/100;e.rotation=p.rotation;delete e.parentId;delete e.surfaceId;try{validateSceneObjects(s,manifest)}catch(err){Object.assign(e,old);throw err}return e}
function getEntityWorldPose(s,id){return entityWorldPose(s,find(s,id))}
function removeEntity(s,id){find(s,id);if(s.entities.some(x=>x.parentId===id||x.surfaceId===id))throw new Error('Önce bu nesneye bağlı eşyaları ayırın.');s.entities=s.entities.filter(x=>x.id!==id);if(!s.entities.some(x=>x.actorId))delete s.meta.combatEncounterId}
function renameEntity(s,id,name){const e=find(s,id);e.name=String(name||'').slice(0,60);return e}
const api={generateScene,renderScene,renderToString,auditExtendedScene,auditScenePlacements,findFreePlacement,serializeScene,deserializeScene,addEntity,bindEntity,moveEntity,updateEntityState,setEntityState,setEntityVariant,attachEntity,detachEntity,getEntityWorldPose,removeEntity,renameEntity,validateAssetManifest,resolveAsset,resolveAssetUrl,validateSceneObjects,TYPES,KINDS,OBJECTS:OBJ,CELL:C,version:GV,rendererVersion:GV};
if(typeof module==='object'&&module.exports)module.exports=api;else g.GMSceneEngine=api})(typeof globalThis!=='undefined'?globalThis:this);
