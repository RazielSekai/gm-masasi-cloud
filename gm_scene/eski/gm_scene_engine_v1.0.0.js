/* GM Masası – Prosedürel Sahne Motoru v1.0.0 (şema 1). Bağımlılık yok, çevrimdışı çalışır. */
(function(g){'use strict';
const SV=1,GV='1.0.0',TYPES={orman:'Orman',magara:'Mağara',han:'Han',zindan:'Zindan'};
const KINDS={pc:'Oyuncu',ally:'Dost NPC',neutral:'Tarafsız NPC',enemy:'Düşman',object:'Nesne'};
const OBJ={chest:'Sandık',table:'Masa',door:'Kapı',tree:'Ağaç',rock:'Kaya',pillar:'Sütun',stairs:'Merdiven',altar:'Sunak',fireplace:'Şömine',barrel:'Fıçı'};
const FC={pc:'#4aa3ff',ally:'#4fd06a',neutral:'#e6c84a',enemy:'#ef5b5b'},C=24,ID=/^[\w-]{1,64}$/;
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function H(s){let h=1779033703^s.length;for(let i=0;i<s.length;i++){h=Math.imul(h^s.charCodeAt(i),3432918353);h=h<<13|h>>>19}h=Math.imul(h^h>>>16,2246822507);h=Math.imul(h^h>>>13,3266489909);return(h^h>>>16)>>>0}
function RNG(seed){let a=H(String(seed));const f=()=>{a=a+0x6D2B79F5|0;let t=Math.imul(a^a>>>15,1|a);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296};f.i=(lo,hi)=>lo+Math.floor(f()*(hi-lo+1));f.p=a=>a[Math.floor(f()*a.length)];f.r=(lo,hi)=>lo+f()*(hi-lo);return f}
const rd=v=>Array.isArray(v)?v.map(rd):v&&typeof v==='object'?Object.fromEntries(Object.entries(v).map(([k,x])=>[k,rd(x)])):typeof v==='number'?Math.round(v*100)/100:v;
const cl=(v,a,b)=>Math.max(a,Math.min(b,v)),hit=(a,b,p=0)=>a.x-p<b.x+b.w&&a.x+a.w+p>b.x&&a.y-p<b.y+b.h&&a.y+a.h+p>b.y;
/* ---------- ORMAN ---------- */
function genForest(r,W,H){const cs=[],n=r.i(2,3);
 for(let k=0;k<n;k++)cs.push({x:r.r(W*(.12+.72*k/n),W*(.28+.72*k/n)),y:r.r(H*.25,H*.75),rx:r.r(3,5.5),ry:r.r(2.4,4.2)});
 cs.sort((a,b)=>a.x-b.x);const w=[{x:-1,y:r.r(H*.3,H*.7)}];cs.forEach(c=>w.push({x:c.x+r.r(-1,1),y:c.y+r.r(-1,1)}));w.push({x:W+1,y:r.r(H*.3,H*.7)});
 const pts=[];for(let i=0;i<w.length-1;i++){const a=w[i],b=w[i+1];pts.push(a);for(let j=1,m=r.i(1,2);j<=m;j++){const t=j/(m+1);pts.push({x:a.x+(b.x-a.x)*t+r.r(-1.5,1.5),y:a.y+(b.y-a.y)*t+r.r(-2.5,2.5)})}}pts.push(w[w.length-1]);
 const dP=(x,y)=>{let m=1e9;for(let i=0;i<pts.length-1;i++){const a=pts[i],b=pts[i+1],dx=b.x-a.x,dy=b.y-a.y,t=cl(((x-a.x)*dx+(y-a.y)*dy)/(dx*dx+dy*dy||1),0,1);m=Math.min(m,Math.hypot(x-a.x-dx*t,y-a.y-dy*t))}return m};
 const inC=(x,y,p)=>cs.some(c=>((x-c.x)/(c.rx+p))**2+((y-c.y)/(c.ry+p))**2<1),trees=[];
 for(let i=0;i<1100&&trees.length<190;i++){const x=r.r(0,W),y=r.r(0,H),q=r.r(.8,2.1);if(inC(x,y,q*.5)||dP(x,y)<q+.9||trees.some(t=>Math.hypot(t.x-x,t.y-y)<(t.r+q)*.72))continue;trees.push({x,y,r:q,k:r()<.3?1:0})}
 trees.sort((a,b)=>a.y-b.y);
 const sc=(n,a,b)=>{const o=[];for(let i=0;i<n*6&&o.length<n;i++){const x=r.r(.5,W-.5),y=r.r(.5,H-.5),q=r.r(a,b);if(dP(x,y)<q+.7||trees.some(t=>Math.hypot(t.x-x,t.y-y)<t.r*.6+q))continue;o.push({x,y,r:q,a:r.i(0,359)})}return o};
 return{clearings:cs,path:pts,trees,bushes:sc(55,.35,.7),rocks:sc(16,.3,.8),stumps:sc(6,.35,.5),flowers:sc(70,.08,.14)}}
/* ---------- MAĞARA ---------- */
function genCave(r,W,H){const g=Array.from({length:H},()=>Array(W).fill(0)),R=[];
 for(let t=0;t<80&&R.length<r.i(5,7);t++){const rx=r.r(3,6.5),ry=r.r(2.5,5),x=r.r(rx+2,W-rx-2),y=r.r(ry+2,H-ry-2);if(R.some(o=>Math.hypot((o.x-x)/(o.rx+rx+2),(o.y-y)/(o.ry+ry+2))<1))continue;R.push({x,y,rx,ry,ph:r.r(0,6.28),k:r.i(2,4),am:r.r(.15,.3)})}
 R.forEach(o=>{for(let j=0;j<H;j++)for(let i=0;i<W;i++){const dx=(i+.5-o.x)/o.rx,dy=(j+.5-o.y)/o.ry,rad=1+o.am*Math.sin(Math.atan2(dy,dx)*o.k+o.ph);if(dx*dx+dy*dy<rad*rad)g[j][i]=1}});
 const carve=(a,b)=>{let x=Math.round(a.x),y=Math.round(a.y);const tx=Math.round(b.x),ty=Math.round(b.y);for(let n=0;n<600&&(x!==tx||y!==ty);n++){g[y][x]=1;const dx=tx-x,dy=ty-y,hz=Math.abs(dx)>Math.abs(dy)?r()<.85:r()<.15;if(hz&&dx)x+=Math.sign(dx);else if(dy)y+=Math.sign(dy);else x+=Math.sign(dx)}g[ty][tx]=1};
 for(let i=1;i<R.length;i++){let b=0,bd=1e9;for(let j=0;j<i;j++){const d=Math.hypot(R[i].x-R[j].x,R[i].y-R[j].y);if(d<bd){bd=d;b=j}}carve(R[i],R[b])}
 if(R.length>3)carve(R[0],R[R.length-1]);
 for(let i=0;i<W;i++){g[0][i]=g[H-1][i]=0}for(let j=0;j<H;j++){g[j][0]=g[j][W-1]=0}
 const F=(x,y)=>x>=0&&y>=0&&x<W&&y<H&&g[y][x],edge=[],fl=[];
 for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(g[y][x]){fl.push([x,y]);if(!F(x-1,y)||!F(x+1,y)||!F(x,y-1)||!F(x,y+1))edge.push([x,y])}
 const st=[],cr=[],pb=[],pd=[],dk=[];
 edge.forEach(([x,y])=>{if(r()<.2)st.push({x:x+.5+r.r(-.3,.3),y:y+.5+r.r(-.3,.3),s:r.r(.25,.48)})});
 for(let k=0;k<4&&edge.length;k++){const e=r.p(edge),c=r.p(['#6fe3ff','#c58bff','#8affc1']);cr.push({x:e[0]+.5,y:e[1]+.5,c,n:r.i(2,4),a:r.i(0,359)})}
 for(let i=0;i<150&&fl.length;i++){const e=r.p(fl);pb.push({x:e[0]+r(),y:e[1]+r(),r:r.r(.05,.14)})}
 R.slice().sort(()=>r()-.5).slice(0,r.i(2,3)).forEach(o=>pd.push({x:o.x+r.r(-.3,.3)*o.rx,y:o.y+r.r(-.3,.3)*o.ry,rx:r.r(.9,1.8),ry:r.r(.6,1.2)}));
 R.slice().sort(()=>r()-.5).slice(0,r.i(1,2)).forEach(o=>dk.push({x:o.x,y:o.y,r:Math.max(o.rx,o.ry)*r.r(1,1.3)}));
 return{grid:g.map(row=>row.map(v=>v?'.':'#').join('')),rooms:R.map(o=>({x:o.x,y:o.y,rx:o.rx,ry:o.ry})),stalagmites:st,crystals:cr,pebbles:pb,puddles:pd,dark:dk}}
/* ---------- HAN ---------- */
function wall(o,x1,y1,x2,y2,gaps){const h=y1===y2,a=h?x1:y1,b=h?x2:y2;let c=a;(gaps||[]).slice().sort((p,q)=>p[0]-q[0]).forEach(([g0,g1])=>{if(g0>c)o.push(h?[c,y1,g0,y1]:[x1,c,x1,g0]);c=g1});if(b>c)o.push(h?[c,y1,b,y1]:[x1,c,x1,b])}
function genInn(r,W,H){const bw=r.i(28,34),bh=r.i(18,22),bx=Math.floor((W-bw)/2),by=Math.floor((H-bh)/2);
 const px=bx+r.i(Math.round(bw*.62),Math.round(bw*.7)),py=by+r.i(Math.round(bh*.4),Math.round(bh*.6)),hall={x:bx,y:by,w:px-bx,h:bh},kit={x:px,y:by,w:bx+bw-px,h:py-by},sto={x:px,y:py,w:bx+bw-px,h:by+bh-py};
 const dS=bx+r.i(3,hall.w-5),pdY=by+bh-4,kdX=px+r.i(2,kit.w-4),walls=[];
 wall(walls,bx,by,bx+bw,by);wall(walls,bx,by+bh,bx+bw,by+bh,[[dS,dS+2]]);wall(walls,bx,by,bx,by+bh);wall(walls,bx+bw,by,bx+bw,by+bh);wall(walls,px,by,px,by+bh,[[pdY,pdY+2]]);wall(walls,px,py,bx+bw,py,[[kdX,kdX+2]]);
 const doors=[{x:dS,y:by+bh,o:'h',w:2,main:1},{x:px,y:pdY,o:'v',w:2},{x:kdX,y:py,o:'h',w:2}],win=[];
 for(let x=bx+3;x<px-2;x+=r.i(4,6)){win.push({x,y:by,o:'h'});if(Math.abs(x-dS-1)>3)win.push({x,y:by+bh,o:'h'})}
 for(let y=by+4;y<by+bh-3;y+=r.i(5,7))win.push({x:bx,y,o:'v'});win.push({x:bx+bw,y:by+3,o:'v'},{x:bx+bw,y:py+3,o:'v'});
 const bs=r.p(['N','E']),len=r.i(7,9),bar=bs==='N'?{x:px-len-1.5,y:by+.6,w:len,h:1.1}:{x:px-1.7,y:by+2,w:1.1,h:len};
 const stools=[];for(let i=0;i<Math.floor(len/1.6);i++)stools.push(bs==='N'?{x:bar.x+.9+i*1.6,y:by+2.5}:{x:px-3,y:by+2.9+i*1.6});
 let fs=r.p(['W','N']);const fx=bx+hall.w*.3+r.r(-2,2);if(fs==='N'&&bs==='N'&&fx+3>bar.x-1)fs='W';
 const fire=fs==='W'?{x:bx+.25,y:by+bh/2-1.5+r.r(-2,2),w:1.6,h:3}:{x:fx,y:by+.25,w:3,h:1.6},oven={x:bx+bw-1.85,y:by+2,w:1.6,h:2.6};
 const obs=[{x:bar.x-2.4,y:bar.y-1.5,w:bar.w+4.8,h:bar.h+4.5},{x:fire.x-2.2,y:fire.y-2.2,w:fire.w+4.4,h:fire.h+4.4},{x:dS-1,y:by+bh-4,w:4,h:4},{x:px-4,y:pdY-1,w:4,h:4}],tabs=[];
 for(let i=0;i<120&&tabs.length<7;i++){const round=r()<.4,t={x:r.r(bx+2.8,px-2.8),y:r.r(by+2.8,by+bh-2.8),round,v:r()<.4};const bb={x:t.x-1.6,y:t.y-1.6,w:3.2,h:3.2};if(obs.some(o=>hit(bb,o))||tabs.some(o=>Math.hypot(o.x-t.x,o.y-t.y)<4.6))continue;tabs.push(t)}
 const rugs=[];for(let i=0,n=r.i(0,2);i<n;i++)rugs.push({x:r.r(bx+5,px-5),y:r.r(by+5,by+bh-5),rx:r.r(2.2,3.6),ry:r.r(1.6,2.6),c:r.i(0,2)});
 const stairs={x:sto.x+sto.w-4.2,y:sto.y+1,w:3.4,h:2.4},bar2=[];
 for(let i=0,n=r.i(6,9);i<400&&bar2.length<n;i++){const z=r()<.7?sto:kit,x=r.r(z.x+.9,z.x+z.w-.9),y=r.r(z.y+.9,z.y+z.h-.9),b={x:x-.5,y:y-.5,w:1,h:1};if(hit(b,stairs,.4)||hit(b,oven,.6)||doors.some(d=>hit(b,{x:d.o==='h'?d.x:d.x-1,y:d.o==='h'?d.y-1:d.y,w:d.o==='h'?d.w:2,h:d.o==='h'?2:d.w},.3))||bar2.some(o=>Math.hypot(o.x-x,o.y-y)<1.1))continue;bar2.push({x,y})}
 return{building:{x:bx,y:by,w:bw,h:bh},hall,kitchen:kit,store:sto,walls,doors,windows:win,bar,barSide:bs,stools,fireplace:fire,oven,tables:tabs,rugs,stairs,barrels:bar2}}
/* ---------- ZİNDAN ---------- */
function genDungeon(r,W,H){const g=Array.from({length:H},()=>Array(W).fill('#')),lv=[];
 (function sp(x,y,w,h,d){if(d>3||(w<14&&h<12)||(d>1&&r()<.15)){lv.push({x,y,w,h});return}const v=w>h*1.25?1:h>w*1.25?0:r()<.5;
  if(v){if(w<14){lv.push({x,y,w,h});return}const c=r.i(6,w-6);sp(x,y,c,h,d+1);sp(x+c,y,w-c,h,d+1)}else{if(h<12){lv.push({x,y,w,h});return}const c=r.i(5,h-5);sp(x,y,w,c,d+1);sp(x,y+c,w,h-c,d+1)}})(1,1,W-2,H-2,0);
 const rooms=lv.map(l=>{const w=r.i(4,Math.max(4,l.w-3)),h=r.i(4,Math.max(4,l.h-3));return{x:l.x+r.i(1,Math.max(1,l.w-w-1)),y:l.y+r.i(1,Math.max(1,l.h-h-1)),w,h}});
 rooms.forEach(o=>{for(let j=o.y;j<o.y+o.h;j++)for(let i=o.x;i<o.x+o.w;i++)g[j][i]='.'});
 const cen=o=>({x:Math.floor(o.x+o.w/2),y:Math.floor(o.y+o.h/2)}),cor=(a,b)=>{let{x,y}=cen(a);const t=cen(b),hf=r()<.5,mv=(ax)=>{while(ax?x!==t.x:y!==t.y){if(g[y][x]==='#')g[y][x]=',';if(ax)x+=Math.sign(t.x-x);else y+=Math.sign(t.y-y)}};if(hf){mv(1);mv(0)}else{mv(0);mv(1)}};
 for(let i=1;i<rooms.length;i++)cor(rooms[i-1],rooms[i]);for(let k=0;k<2&&rooms.length>3;k++)cor(r.p(rooms),r.p(rooms));
 const A=(x,y)=>g[y]&&g[y][x],doors=[];
 for(let y=1;y<H-1;y++)for(let x=1;x<W-1;x++)if(g[y][x]===','){const rv=A(x,y-1)==='.'||A(x,y+1)==='.',rh=A(x-1,y)==='.'||A(x+1,y)==='.';if((rv&&!rh)||(rh&&!rv)){if(!doors.some(d=>Math.abs(d.x-x)<2&&Math.abs(d.y-y)<2))doors.push({x,y,o:rv?'h':'v'})}}
 const used=new Set(doors.map(d=>d.x+','+d.y)),pil=[],trp=[],ch=[],big=rooms.reduce((a,b)=>a.w*a.h>=b.w*b.h?a:b);
 rooms.forEach(o=>{if(o.w>=8&&o.h>=7){[[2,2],[o.w-3,2],[2,o.h-3],[o.w-3,o.h-3]].forEach(([a,b])=>{pil.push({x:o.x+a,y:o.y+b});used.add((o.x+a)+','+(o.y+b))});}});
 const altar={x:Math.floor(big.x+big.w/2)-1,y:big.y+1,w:2,h:1};for(let i=0;i<2;i++)used.add((altar.x+i)+','+altar.y);
 rooms.filter(o=>o!==big).sort(()=>r()-.5).slice(0,2).forEach(o=>{const x=o.x+r.i(1,Math.max(1,o.w-3)),y=o.y+r.i(1,Math.max(1,o.h-3));const c=[];for(let a=0;a<2;a++)for(let b=0;b<2;b++)if(!used.has((x+a)+','+(y+b))&&A(x+a,y+b)==='.'){c.push({x:x+a,y:y+b});used.add((x+a)+','+(y+b))}trp.push(...c)});
 for(let i=0,n=r.i(3,5);i<300&&ch.length<n;i++){const o=r.p(rooms),x=o.x+r.p([0,o.w-1]),y=o.y+r.i(0,o.h-1);if(used.has(x+','+y)||doors.some(d=>Math.abs(d.x-x)+Math.abs(d.y-y)<2))continue;used.add(x+','+y);ch.push({x,y})}
 return{grid:g.map(row=>row.join('')),rooms,doors,pillars:pil,traps:trp,chests:ch,altar,tints:rooms.map(()=>r.i(0,3))}}
/* ---------- ÇİZİM YARDIMCILARI ---------- */
const smooth=p=>{let d=`M${p[0].x} ${p[0].y}`;for(let i=1;i<p.length-1;i++)d+=`Q${p[i].x} ${p[i].y} ${(p[i].x+p[i+1].x)/2} ${(p[i].y+p[i+1].y)/2}`;const l=p[p.length-1];return d+`L${l.x} ${l.y}`};
const runs=(g,f)=>{let d='';g.forEach((row,y)=>{for(let x=0;x<row.length;){if(f(row[x])){const s=x;while(x<row.length&&f(row[x]))x++;d+=`M${s} ${y}h${x-s}v1h${s-x}z`}else x++}});return d};
const edges=(g,f)=>{let d='';const h=g.length,w=g[0].length,o=(x,y)=>x<0||y<0||x>=w||y>=h||!f(g[y][x]);for(let y=0;y<h;y++)for(let x=0;x<w;x++){if(!f(g[y][x]))continue;if(o(x,y-1))d+=`M${x} ${y}h1`;if(o(x,y+1))d+=`M${x} ${y+1}h1`;if(o(x-1,y))d+=`M${x} ${y}v1`;if(o(x+1,y))d+=`M${x+1} ${y}v1`}return d};
function defs(W,H){const R=`filterUnits="userSpaceOnUse" x="-3" y="-3" width="${W+6}" height="${H+6}"`;
return`<defs><filter id="rough" ${R}><feTurbulence type="fractalNoise" baseFrequency=".32" numOctaves="3" seed="4" result="t"/><feDisplacementMap in="SourceGraphic" in2="t" scale=".75" xChannelSelector="R" yChannelSelector="G"/></filter>
<filter id="grain" ${R}><feTurbulence type="fractalNoise" baseFrequency="2.4" numOctaves="2" seed="9"/><feColorMatrix values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 .55 0"/></filter>
<filter id="halo" ${R}><feGaussianBlur stdDeviation=".45"/></filter>
<filter id="glow" ${R}><feGaussianBlur stdDeviation=".16" result="b"/><feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
<radialGradient id="rg"><stop offset="0" stop-color="#000" stop-opacity=".72"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient>
<radialGradient id="fire"><stop offset="0" stop-color="#ffd27a" stop-opacity=".95"/><stop offset=".5" stop-color="#ff8a2a" stop-opacity=".45"/><stop offset="1" stop-color="#ff5a00" stop-opacity="0"/></radialGradient>
<radialGradient id="vig" cx=".5" cy=".5" r=".78"><stop offset=".6" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity=".6"/></radialGradient>
<linearGradient id="sun" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff2b8" stop-opacity=".26"/><stop offset=".55" stop-color="#fff2b8" stop-opacity="0"/></linearGradient>
<pattern id="slab" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="2" height="2" fill="#4a4757"/><path d="M0 0h2M0 1h2M1 0v1M.5 1v1M1.5 1v1" stroke="#2a2733" stroke-width=".07" fill="none"/><path d="M.1 .1h.7M1.2 1.2h.6" stroke="#5d5a6b" stroke-width=".05"/></pattern>
<pattern id="wallst" width="2" height="1" patternUnits="userSpaceOnUse"><rect width="2" height="1" fill="#1f1c27"/><path d="M0 1h2M1 0v1" stroke="#15131b" stroke-width=".08"/></pattern>
<pattern id="plank" width="3" height="2" patternUnits="userSpaceOnUse"><rect width="3" height=".5" fill="#8c5d33"/><rect y=".5" width="3" height=".5" fill="#7c5230"/><rect y="1" width="3" height=".5" fill="#946438"/><rect y="1.5" width="3" height=".5" fill="#845731"/><path d="M0 .5h3M0 1h3M0 1.5h3M0 0h3M1.3 0v.5M2.2 .5v.5M.6 1v.5M1.9 1.5v.5" stroke="#4d3119" stroke-width=".05"/></pattern>
<pattern id="tile" width="1" height="1" patternUnits="userSpaceOnUse"><rect width="1" height="1" fill="#6b665e"/><path d="M0 0h1v1" stroke="#44403a" stroke-width=".07" fill="none"/></pattern></defs>`}
function treeSvg(t){const q=t.r;if(t.k)return`<ellipse cx="${t.x+q*.3}" cy="${t.y+q*.25}" rx="${q*.95}" ry="${q*.8}" fill="#06130a" opacity=".38"/>`+`<path d="${Array.from({length:16},(_,i)=>{const a=i*Math.PI/8,rr=i%2?q*.74:q;return(i?'L':'M')+(t.x+Math.cos(a)*rr)+' '+(t.y+Math.sin(a)*rr)}).join('')}Z" fill="#1f4a26"/><circle cx="${t.x}" cy="${t.y}" r="${q*.55}" fill="#2d6a35"/><circle cx="${t.x-q*.12}" cy="${t.y-q*.12}" r="${q*.22}" fill="#5a9a4e" opacity=".8"/>`;
return`<ellipse cx="${t.x+q*.3}" cy="${t.y+q*.28}" rx="${q}" ry="${q*.85}" fill="#06130a" opacity=".38"/><circle cx="${t.x}" cy="${t.y}" r="${q}" fill="#1f4a22"/><circle cx="${t.x-q*.1}" cy="${t.y-q*.1}" r="${q*.78}" fill="#2f6a30"/><circle cx="${t.x-q*.25}" cy="${t.y-q*.28}" r="${q*.42}" fill="#52964a" opacity=".8"/><circle cx="${t.x+q*.3}" cy="${t.y+q*.05}" r="${q*.18}" fill="#1b3f1e" opacity=".7"/>`}
function rForest(s){const g=s.geometry,W=s.width,H=s.height,P=smooth(g.path);let o=`<rect width="${W}" height="${H}" fill="#2b4527"/><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".5"/>`;
 g.clearings.forEach(c=>o+=`<ellipse cx="${c.x}" cy="${c.y}" rx="${c.rx}" ry="${c.ry}" fill="#4a7636" filter="url(#rough)"/><ellipse cx="${c.x}" cy="${c.y}" rx="${c.rx*.7}" ry="${c.ry*.7}" fill="#5c8a42" opacity=".6" filter="url(#rough)"/>`);
 o+=`<path d="${P}" fill="none" stroke="#6f5d3c" stroke-width="1.9" stroke-linecap="round" filter="url(#rough)"/><path d="${P}" fill="none" stroke="#9a8658" stroke-width="1" stroke-linecap="round" opacity=".7" filter="url(#rough)"/>`;
 g.flowers.forEach((f,i)=>o+=`<circle cx="${f.x}" cy="${f.y}" r="${f.r}" fill="${['#e8d36a','#e58fb2','#cfe7ff'][i%3]}"/>`);
 g.rocks.forEach(k=>o+=`<ellipse cx="${k.x+.08}" cy="${k.y+.1}" rx="${k.r}" ry="${k.r*.8}" fill="#000" opacity=".3"/><path d="M${k.x-k.r} ${k.y+k.r*.4}L${k.x-k.r*.5} ${k.y-k.r*.6}L${k.x+k.r*.3} ${k.y-k.r*.75}L${k.x+k.r} ${k.y}L${k.x+k.r*.6} ${k.y+k.r*.6}Z" fill="#85828a" stroke="#3a383f" stroke-width=".05"/>`);
 g.stumps.forEach(k=>o+=`<circle cx="${k.x}" cy="${k.y}" r="${k.r}" fill="#5a3b20"/><circle cx="${k.x}" cy="${k.y}" r="${k.r*.72}" fill="#c79a5e"/><circle cx="${k.x}" cy="${k.y}" r="${k.r*.38}" fill="none" stroke="#8a6335" stroke-width=".04"/>`);
 g.bushes.forEach(b=>o+=`<circle cx="${b.x}" cy="${b.y}" r="${b.r}" fill="#2c5a2a"/><circle cx="${b.x-b.r*.3}" cy="${b.y-b.r*.3}" r="${b.r*.6}" fill="#3e7a38"/>`);
 g.trees.forEach(t=>o+=treeSvg(t));
 return o+`<rect width="${W}" height="${H}" fill="url(#sun)"/>`}
function rCave(s){const g=s.geometry,W=s.width,H=s.height,f=c=>c==='.',fl=runs(g.grid,f);let o=`<rect width="${W}" height="${H}" fill="#17161b"/><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".6"/>`;
 o+=`<path d="${fl}" fill="#050507" stroke="#050507" stroke-width="1.1" stroke-linejoin="round" filter="url(#rough)"/><path d="${fl}" fill="#4d473f" filter="url(#rough)"/><path d="${edges(g.grid,f)}" fill="none" stroke="#7b7266" stroke-width=".22" opacity=".45" filter="url(#rough)"/>`;
 g.pebbles.forEach((p,i)=>o+=`<circle cx="${p.x}" cy="${p.y}" r="${p.r}" fill="${i%3?'#3a352f':'#6a6258'}"/>`);
 g.puddles.forEach(p=>o+=`<ellipse cx="${p.x}" cy="${p.y}" rx="${p.rx}" ry="${p.ry}" fill="#24546e" opacity=".85" filter="url(#rough)"/><ellipse cx="${p.x-p.rx*.25}" cy="${p.y-p.ry*.3}" rx="${p.rx*.4}" ry="${p.ry*.15}" fill="#9fd4ee" opacity=".5"/>`);
 g.stalagmites.forEach(p=>o+=`<path d="M${p.x-p.s*.5} ${p.y+p.s*.4}L${p.x} ${p.y-p.s}L${p.x+p.s*.5} ${p.y+p.s*.4}Z" fill="#6b645b" stroke="#2a2723" stroke-width=".04"/><path d="M${p.x} ${p.y-p.s}L${p.x+p.s*.5} ${p.y+p.s*.4}L${p.x+p.s*.1} ${p.y+p.s*.4}Z" fill="#3b3732"/>`);
 g.crystals.forEach(c=>{o+=`<circle cx="${c.x}" cy="${c.y}" r="1.1" fill="${esc(c.c)}" opacity=".4" filter="url(#halo)"/><g filter="url(#glow)">`;for(let i=0;i<c.n;i++){const a=(c.a+i*47)*Math.PI/180,x=c.x+Math.cos(a)*.22*i,y=c.y+Math.sin(a)*.2*i,h=.4+.12*((i*7+c.a)%4);o+=`<path d="M${x-.1} ${y+.1}L${x} ${y-h}L${x+.1} ${y+.1}Z" fill="${esc(c.c)}" stroke="#fff" stroke-opacity=".5" stroke-width=".03"/>`}o+='</g>'});
 g.dark.forEach(d=>o+=`<circle cx="${d.x}" cy="${d.y}" r="${d.r}" fill="url(#rg)"/>`);return o}
function rDungeon(s){const g=s.geometry,W=s.width,H=s.height,f=c=>c!=='#',T=['#3a5a9a','#9a3a3a','#3a8a5a','#8a6a2a'];let o=`<rect width="${W}" height="${H}" fill="url(#wallst)"/><path d="${runs(g.grid,f)}" fill="url(#slab)"/>`;
 g.rooms.forEach((r,i)=>o+=`<rect x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}" fill="${T[g.tints[i]%4]}" opacity=".13"/>`);
 g.traps.forEach(t=>o+=`<rect x="${t.x+.06}" y="${t.y+.06}" width=".88" height=".88" fill="#7a2f2f" opacity=".45" stroke="#3a1111" stroke-width=".05"/><path d="M${t.x+.25} ${t.y+.7}l.1-.3l.1.3M${t.x+.55} ${t.y+.7}l.1-.3l.1.3" stroke="#c9c9d0" stroke-width=".04" fill="none"/>`);
 const E=edges(g.grid,f);o+=`<path d="${E}" stroke="#08070b" stroke-width=".34" fill="none" stroke-linecap="square"/><path d="${E}" stroke="#58536a" stroke-width=".05" fill="none" opacity=".8"/>`;
 g.doors.forEach(d=>o+=d.o==='h'?`<rect x="${d.x+.06}" y="${d.y+.36}" width=".88" height=".28" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/>`:`<rect x="${d.x+.36}" y="${d.y+.06}" width=".28" height=".88" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/>`);
 g.pillars.forEach(p=>o+=`<circle cx="${p.x+.55}" cy="${p.y+.6}" r=".4" fill="#000" opacity=".35"/><circle cx="${p.x+.5}" cy="${p.y+.5}" r=".4" fill="#8d8a96" stroke="#33313b" stroke-width=".06"/><circle cx="${p.x+.4}" cy="${p.y+.4}" r=".16" fill="#b8b5c2" opacity=".7"/>`);
 g.chests.forEach(c=>o+=`<rect x="${c.x+.15}" y="${c.y+.25}" width=".7" height=".5" rx=".08" fill="#7a4a1d" stroke="#2b1708" stroke-width=".05"/><rect x="${c.x+.15}" y="${c.y+.45}" width=".7" height=".08" fill="#d6a93a"/>`);
 const a=g.altar;o+=`<circle cx="${a.x}" cy="${a.y+.5}" r="1.3" fill="url(#fire)" opacity=".6"/><circle cx="${a.x+2}" cy="${a.y+.5}" r="1.3" fill="url(#fire)" opacity=".6"/><rect x="${a.x+.05}" y="${a.y+.1}" width="1.9" height=".8" rx=".06" fill="#7a7686" stroke="#2c2a34" stroke-width=".06"/><circle cx="${a.x+.2}" cy="${a.y+.2}" r=".07" fill="#ffd27a"/><circle cx="${a.x+1.8}" cy="${a.y+.2}" r=".07" fill="#ffd27a"/>`;return o}
function rInn(s){const g=s.geometry,W=s.width,H=s.height,b=g.building,R=(r,f)=>`<rect x="${r.x}" y="${r.y}" width="${r.w}" height="${r.h}" fill="${f}"/>`;
 let o=`<rect width="${W}" height="${H}" fill="#263a1f"/><rect width="${W}" height="${H}" filter="url(#grain)" opacity=".5"/><rect x="${b.x+.5}" y="${b.y+.6}" width="${b.w}" height="${b.h}" fill="#000" opacity=".35"/>`;
 o+=R(g.hall,'url(#plank)')+R(g.kitchen,'url(#tile)')+R(g.store,'url(#plank)')+`<rect x="${g.store.x}" y="${g.store.y}" width="${g.store.w}" height="${g.store.h}" fill="#000" opacity=".22"/>`;
 g.rugs.forEach(u=>o+=`<ellipse cx="${u.x}" cy="${u.y}" rx="${u.rx}" ry="${u.ry}" fill="${['#7a2a2a','#2a4a7a','#5a6a2a'][u.c%3]}" opacity=".85"/><ellipse cx="${u.x}" cy="${u.y}" rx="${u.rx*.8}" ry="${u.ry*.78}" fill="none" stroke="#e6c46a" stroke-width=".07"/>`);
 const br=g.bar;o+=`<rect x="${br.x+.1}" y="${br.y+.12}" width="${br.w}" height="${br.h}" fill="#000" opacity=".3"/><rect x="${br.x}" y="${br.y}" width="${br.w}" height="${br.h}" rx=".1" fill="#5a3a1c" stroke="#2a190a" stroke-width=".06"/><rect x="${br.x+.08}" y="${br.y+.08}" width="${br.w-.16}" height="${br.h-.16}" fill="#7a5128"/>`;
 g.stools.forEach(t=>o+=`<circle cx="${t.x}" cy="${t.y}" r=".34" fill="#6b4423" stroke="#2a190a" stroke-width=".05"/>`);
 g.tables.forEach(t=>{const ch=[];if(t.round)for(let i=0;i<5;i++){const a=i*1.2566+t.x;ch.push([t.x+Math.cos(a)*1.25,t.y+Math.sin(a)*1.25])}else for(let i=-1;i<=1;i+=2)for(let j=-1;j<=1;j+=2)ch.push(t.v?[t.x+i*.95,t.y+j*.6]:[t.x+j*.6,t.y+i*.95]);
  ch.forEach(c=>o+=`<rect x="${c[0]-.26}" y="${c[1]-.26}" width=".52" height=".52" rx=".08" fill="#5d3a1b" stroke="#25150a" stroke-width=".05"/>`);
  o+=t.round?`<circle cx="${t.x+.1}" cy="${t.y+.12}" r=".85" fill="#000" opacity=".3"/><circle cx="${t.x}" cy="${t.y}" r=".85" fill="#8a5a2c" stroke="#3a2412" stroke-width=".06"/><circle cx="${t.x}" cy="${t.y}" r=".5" fill="none" stroke="#a9733a" stroke-width=".04"/>`:`<rect x="${t.x-(t.v?.6:1.1)+.1}" y="${t.y-(t.v?1.1:.6)+.12}" width="${t.v?1.2:2.2}" height="${t.v?2.2:1.2}" fill="#000" opacity=".3"/><rect x="${t.x-(t.v?.6:1.1)}" y="${t.y-(t.v?1.1:.6)}" width="${t.v?1.2:2.2}" height="${t.v?2.2:1.2}" rx=".08" fill="#8a5a2c" stroke="#3a2412" stroke-width=".06"/>`;
  o+=`<circle cx="${t.x-.2}" cy="${t.y-.1}" r=".1" fill="#d9b25a"/><circle cx="${t.x+.25}" cy="${t.y+.12}" r=".1" fill="#d9b25a"/>`});
 [g.fireplace,g.oven].forEach(f=>o+=`<circle cx="${f.x+f.w/2}" cy="${f.y+f.h/2}" r="3" fill="url(#fire)"/><rect x="${f.x}" y="${f.y}" width="${f.w}" height="${f.h}" fill="#5d5a62" stroke="#2c2a30" stroke-width=".07"/><rect x="${f.x+.2}" y="${f.y+.2}" width="${f.w-.4}" height="${f.h-.4}" fill="#1a1012"/><circle cx="${f.x+f.w/2}" cy="${f.y+f.h/2}" r=".35" fill="#ffb347"/>`);
 const st=g.stairs;o+=`<rect x="${st.x}" y="${st.y}" width="${st.w}" height="${st.h}" fill="#7a5a3a" stroke="#2a190a" stroke-width=".06"/>`;for(let i=1;i<7;i++)o+=`<path d="M${st.x+i*st.w/7} ${st.y}v${st.h}" stroke="#3a2412" stroke-width=".06"/>`;
 g.barrels.forEach(p=>o+=`<circle cx="${p.x}" cy="${p.y}" r=".4" fill="#7a4e26" stroke="#2f1d0e" stroke-width=".05"/><circle cx="${p.x}" cy="${p.y}" r=".4" fill="none" stroke="#c9a14a" stroke-width=".05" stroke-dasharray=".25 .12"/>`);
 g.walls.forEach(w=>o+=`<path d="M${w[0]} ${w[1]}L${w[2]} ${w[3]}" stroke="#2e1d10" stroke-width=".55" stroke-linecap="square"/><path d="M${w[0]} ${w[1]}L${w[2]} ${w[3]}" stroke="#6a4a2a" stroke-width=".18" stroke-linecap="square"/>`);
 g.windows.forEach(w=>o+=w.o==='h'?`<rect x="${w.x}" y="${w.y-.22}" width="1.6" height=".44" fill="#9fd0e6" stroke="#2e1d10" stroke-width=".06"/>`:`<rect x="${w.x-.22}" y="${w.y}" width=".44" height="1.6" fill="#9fd0e6" stroke="#2e1d10" stroke-width=".06"/>`);
 g.doors.forEach(d=>o+=d.o==='h'?`<path d="M${d.x} ${d.y}v-.9" stroke="#6b4423" stroke-width=".18"/><path d="M${d.x} ${d.y-.9}A.9.9 0 0 1 ${d.x+.9} ${d.y}" fill="none" stroke="#fff" stroke-opacity=".25" stroke-width=".04" stroke-dasharray=".1 .1"/>`:`<path d="M${d.x} ${d.y}h.9" stroke="#6b4423" stroke-width=".18"/>`);
 return o}
const RD={orman:rForest,magara:rCave,zindan:rDungeon,han:rInn},GEN={orman:genForest,magara:genCave,han:genInn,zindan:genDungeon};
/* ---------- VARLIKLAR ---------- */
const OS={chest:'<rect x="-.36" y="-.26" width=".72" height=".52" rx=".08" fill="#7a4a1d" stroke="#2b1708" stroke-width=".05"/><rect x="-.36" y="-.06" width=".72" height=".1" fill="#d6a93a"/>',table:'<rect x="-.42" y="-.3" width=".84" height=".6" rx=".06" fill="#8a5a2c" stroke="#3a2412" stroke-width=".05"/>',door:'<rect x="-.45" y="-.12" width=".9" height=".24" fill="#6b4423" stroke="#2c1a0c" stroke-width=".05"/><circle cx=".3" r=".04" fill="#d6a93a"/>',tree:'<circle r=".46" fill="#1f4a22"/><circle cx="-.06" cy="-.06" r=".34" fill="#33702f"/><circle cx="-.14" cy="-.14" r=".16" fill="#5aa04a" opacity=".8"/>',rock:'<path d="M-.4 .22L-.28-.2L.05-.34L.36-.1L.42.2L0 .32Z" fill="#7d7a80" stroke="#37353b" stroke-width=".05"/>',pillar:'<circle r=".38" fill="#8d8a96" stroke="#33313b" stroke-width=".06"/><circle cx="-.1" cy="-.1" r=".16" fill="#b8b5c2" opacity=".7"/>',stairs:'<rect x="-.42" y="-.42" width=".84" height=".84" fill="#6b6272"/><path d="M-.42-.2h.84M-.42 0h.84M-.42.2h.84" stroke="#2d2833" stroke-width=".05"/>',altar:'<rect x="-.44" y="-.26" width=".88" height=".52" rx=".05" fill="#767282" stroke="#2c2a34" stroke-width=".05"/><circle cx="-.3" cy="-.34" r=".07" fill="#ffd27a"/><circle cx=".3" cy="-.34" r=".07" fill="#ffd27a"/>',fireplace:'<rect x="-.45" y="-.32" width=".9" height=".64" fill="#5d5a62" stroke="#2c2a30" stroke-width=".05"/><circle r=".28" fill="url(#fire)"/>',barrel:'<circle r=".34" fill="#7a4e26" stroke="#2f1d0e" stroke-width=".05"/><circle r=".34" fill="none" stroke="#c9a14a" stroke-width=".04" stroke-dasharray=".2 .1"/>'};
function entSvg(e,labels){const x=e.x+.5,y=e.y+.5,id=esc(e.id),n=labels&&e.name?`<text y="${e.kind==='object'?.78:.86}" text-anchor="middle" font-size=".34" font-family="system-ui,sans-serif" fill="#fff" stroke="#000" stroke-width=".1" paint-order="stroke">${esc(e.name)}</text>`:'';
 if(e.kind==='object')return`<g class="ent" data-id="${id}" transform="translate(${x} ${y})" style="cursor:grab">${OS[e.type]||OS.chest}${n}</g>`;
 const c=FC[e.kind]||'#fff',av=e.avatar?`<clipPath id="cp-${id}"><circle r=".36"/></clipPath><image href="${esc(e.avatar)}" x="-.36" y="-.36" width=".72" height=".72" clip-path="url(#cp-${id})" preserveAspectRatio="xMidYMid slice"/>`:`<text y=".13" text-anchor="middle" font-size=".4" font-weight="700" font-family="system-ui,sans-serif" fill="#fff">${esc((e.name||'?').trim().charAt(0).toUpperCase()||'?')}</text>`;
 return`<g class="ent" data-id="${id}" transform="translate(${x} ${y})" style="cursor:grab"><ellipse cy=".08" rx=".44" ry=".4" fill="#000" opacity=".4"/><circle r=".42" fill="#1b1b24" stroke="${c}" stroke-width=".1"/>${av}${n}</g>`}
/* ---------- GENEL API ---------- */
function generateScene(o){o=o||{};const type=o.type;if(!TYPES[type])throw new Error('Geçersiz mekân türü: '+type);const seed=String(o.seed==null?'':o.seed).trim().slice(0,64);if(!seed)throw new Error('Seed boş olamaz.');
 const W=cl(Math.round(o.width||40),24,60),Hh=cl(Math.round(o.height||28),18,44),r=RNG(type+'|'+seed);
 return{schemaVersion:SV,generatorVersion:GV,type,seed,width:W,height:Hh,settings:Object.assign({grid:true,labels:true,vignette:true},o.settings),geometry:rd(GEN[type](r,W,Hh)),entities:[],meta:{nextId:1}}}
function renderToString(s,opt){opt=Object.assign({},s.settings,opt);const W=s.width,H=s.height;let o=`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W*C} ${H*C}" width="100%" preserveAspectRatio="xMidYMid meet" role="img" aria-label="${esc(TYPES[s.type])} haritası"><g transform="scale(${C})">${defs(W,H)}${RD[s.type](s)}`;
 if(opt.grid){let d='';for(let i=1;i<W;i++)d+=`M${i} 0V${H}`;for(let j=1;j<H;j++)d+=`M0 ${j}H${W}`;o+=`<path d="${d}" stroke="#fff" stroke-opacity=".07" stroke-width=".03" fill="none"/>`}
 if(opt.vignette)o+=`<rect width="${W}" height="${H}" fill="url(#vig)"/>`;
 o+=`<g transform="translate(${W-1.6} 1.6)" opacity=".8"><circle r=".7" fill="#000" opacity=".4"/><path d="M0-.55L.18 0L0 .55L-.18 0Z" fill="#e8d9a8"/><text y="-.75" text-anchor="middle" font-size=".4" fill="#e8d9a8" font-family="serif">K</text></g>`;
 o+=`<g id="entities">${s.entities.map(e=>entSvg(e,opt.labels)).join('')}</g></g></svg>`;return o}
function renderScene(t,s,opt){const h=renderToString(s,opt);if(t&&'innerHTML'in t)t.innerHTML=h;return h}
function serializeScene(s){return JSON.stringify(s)}
function bad(m){throw new Error('Geçersiz sahne dosyası: '+m)}
function chk(v,d){if(d>8||v==null)return;if(typeof v==='number'){if(!Number.isFinite(v))bad('sayı değeri sonsuz veya geçersiz')}else if(typeof v==='string'){if(!/^[\w#.,\- ]{0,2000}$/.test(v))bad('izin verilmeyen karakter')}else if(Array.isArray(v)){if(v.length>3000)bad('liste çok büyük');v.forEach(x=>chk(x,d+1))}else if(typeof v==='object')Object.values(v).forEach(x=>chk(x,d+1))}
const NEED={orman:['clearings','path','trees','bushes','rocks','stumps','flowers'],magara:['grid','rooms','stalagmites','crystals','pebbles','puddles','dark'],han:['building','hall','kitchen','store','walls','doors','windows','bar','stools','fireplace','oven','tables','rugs','stairs','barrels'],zindan:['grid','rooms','doors','pillars','traps','chests','altar','tints']};
function normEnt(e,W,H){if(!e||typeof e!=='object')bad('varlık nesne olmalı');if(!ID.test(String(e.id||'')))bad('varlık kimliği geçersiz');if(!KINDS[e.kind])bad('varlık türü geçersiz');if(!Number.isFinite(e.x)||!Number.isFinite(e.y))bad('varlık konumu geçersiz');
 const o={id:String(e.id),kind:e.kind,name:String(e.name||'').slice(0,60),x:cl(Math.round(e.x),0,W-1),y:cl(Math.round(e.y),0,H-1)};if(e.kind==='object')o.type=OBJ[e.type]?e.type:'chest';
 if(e.avatar){if(!/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+\/=]{1,200000}$/.test(e.avatar))bad('avatar biçimi geçersiz');o.avatar=e.avatar}return o}
function deserializeScene(j){if(typeof j!=='string'||j.length>4e6)bad('metin değil ya da çok büyük');let s;try{s=JSON.parse(j)}catch(e){bad('JSON okunamadı')}
 if(!s||typeof s!=='object')bad('kök nesne bekleniyor');if(s.schemaVersion!==SV)bad('desteklenmeyen şema sürümü: '+s.schemaVersion);if(!TYPES[s.type])bad('mekân türü bilinmiyor');
 if(typeof s.seed!=='string'||!s.seed||s.seed.length>64)bad('seed geçersiz');if(!Number.isInteger(s.width)||s.width<24||s.width>60||!Number.isInteger(s.height)||s.height<18||s.height>44)bad('harita boyutu geçersiz');
 const gm=s.geometry;if(!gm||typeof gm!=='object')bad('geometri yok');NEED[s.type].forEach(k=>{if(gm[k]==null)bad('geometri alanı eksik: '+k)});chk(gm,0);
 if(gm.grid&&(!Array.isArray(gm.grid)||gm.grid.length!==s.height||gm.grid.some(r=>typeof r!=='string'||r.length!==s.width||/[^#.,]/.test(r))))bad('ızgara boyutu haritayla uyuşmuyor');
 if(!Array.isArray(s.entities)||s.entities.length>500)bad('varlık listesi geçersiz');const seen=new Set(),ents=s.entities.map(e=>{const n=normEnt(e,s.width,s.height);if(seen.has(n.id))bad('yinelenen kimlik: '+n.id);seen.add(n.id);return n});
 const mx=ents.reduce((a,e)=>{const m=/^e-(\d+)$/.exec(e.id);return m?Math.max(a,+m[1]):a},0);
 return{schemaVersion:SV,generatorVersion:String(s.generatorVersion||'').slice(0,20),type:s.type,seed:s.seed,width:s.width,height:s.height,settings:Object.assign({grid:true,labels:true,vignette:true},s.settings&&typeof s.settings==='object'?{grid:!!s.settings.grid,labels:!!s.settings.labels,vignette:!!s.settings.vignette}:{}),geometry:gm,entities:ents,meta:{nextId:Math.max(mx+1,Number.isInteger(s.meta&&s.meta.nextId)?s.meta.nextId:1)}}}
function addEntity(s,e){e=Object.assign({},e);if(!e.id)e.id='e-'+(s.meta.nextId++);const n=normEnt(e,s.width,s.height);if(s.entities.some(x=>x.id===n.id))throw new Error('Bu kimlik zaten kullanılıyor: '+n.id);s.entities.push(n);return n}
function find(s,id){const e=s.entities.find(x=>x.id===id);if(!e)throw new Error('Varlık bulunamadı: '+id);return e}
function moveEntity(s,id,p){const e=find(s,id);if(!p||!Number.isFinite(p.x)||!Number.isFinite(p.y))throw new Error('Geçersiz konum.');e.x=cl(Math.round(p.x),0,s.width-1);e.y=cl(Math.round(p.y),0,s.height-1);return e}
function removeEntity(s,id){find(s,id);s.entities=s.entities.filter(x=>x.id!==id)}
function renameEntity(s,id,name){const e=find(s,id);e.name=String(name||'').slice(0,60);return e}
const api={generateScene,renderScene,renderToString,serializeScene,deserializeScene,addEntity,moveEntity,removeEntity,renameEntity,TYPES,KINDS,OBJECTS:OBJ,CELL:C,version:GV};
if(typeof module==='object'&&module.exports)module.exports=api;else g.GMSceneEngine=api})(typeof globalThis!=='undefined'?globalThis:this);
