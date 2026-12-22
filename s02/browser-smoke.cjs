const {spawn}=require('node:child_process'),fs=require('node:fs'),os=require('node:os'),path=require('node:path');
const {pathToFileURL}=require('node:url'),assert=require('node:assert/strict');
const exe='C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'s02-edge-'));
const proc=spawn(exe,['--headless','--disable-gpu','--no-first-run','--disable-background-networking',
  '--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],{windowsHide:true});
const wait=ms=>new Promise(r=>setTimeout(r,ms));
let ws,seq=0;const pending=new Map();
async function main(){
  const endpoint=await new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>reject(Error('Edge startup timeout')),20000);
    proc.stderr.on('data',b=>{const m=b.toString().match(/DevTools listening on (ws:\/\/\S+)/);
      if(m){clearTimeout(timer);resolve(m[1]);}});
    proc.on('error',reject);
  });
  ws=new WebSocket(endpoint);await new Promise((r,j)=>{ws.onopen=r;ws.onerror=j;});
  ws.onmessage=e=>{const v=JSON.parse(e.data),p=pending.get(v.id);if(p){pending.delete(v.id);v.error?p.reject(Error(v.error.message)):p.resolve(v.result);}};
  function send(method,params={},sessionId){return new Promise((resolve,reject)=>{
    const id=++seq;pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params,sessionId}));
  });}
  const stub=`
    localStorage.setItem('gm_masasi_config_v1',JSON.stringify({url:'http://127.0.0.1:54321',key:'local-test'}));
    window.__calls=[];
    window.supabase={createClient:()=>({
      auth:{
        getSession:async()=>({data:{session:JSON.parse(localStorage.getItem('test-session')||'null')}}),
        signInAnonymously:async()=>{let s={user:{id:crypto.randomUUID()}};localStorage.setItem('test-session',JSON.stringify(s));return {data:{session:s}};}
      },
      rpc:async(n,a)=>{
        window.__calls.push(n);
        let data={};
        if(n==='s02_create_room')data={room_code:'ABC123',room_id:'room',member_id:'gm',invite_key:'invite',gm_key:'gm-key'};
        if(n==='s02_join')data={room_id:'room',member_id:'player'};
        if(n==='s02_gm_snapshot'||n==='s02_snapshot')data={room:{room_code:'ABC123',room_name:'test',turn_no:0,public_state:{}},players:[],messages:[],atlas:[],journal:[]};
        if(n==='s02_review_sheet')data={revision:0,character:{name:'Test'},approved:false};
        return {data,error:null};
      }
    })};`;
  async function page(){
    const c=await send('Target.createBrowserContext');
    const t=await send('Target.createTarget',{url:'about:blank',browserContextId:c.browserContextId});
    const a=await send('Target.attachToTarget',{targetId:t.targetId,flatten:true}),s=a.sessionId;
    await send('Page.enable',{},s);await send('Network.enable',{},s);
    await send('Network.setBlockedURLs',{urls:['http://*','https://*']},s);
    await send('Page.addScriptToEvaluateOnNewDocument',{source:stub},s);
    const ev=async expression=>(await send('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true},s)).result?.value;
    const poll=async expr=>{for(let i=0;i<100;i++){if(await ev(expr))return;await wait(150);}throw Error('Timed out: '+expr);};
    await send('Page.navigate',{url:pathToFileURL(path.resolve('outputs/GM_Masasi_A16_35_0_S02.html')).href},s);
    await poll("!!document.querySelector('#createForm')");return {s,ev,poll};
  }
  const gm=await page();
  await gm.ev("document.querySelector('#createForm [name=room]').value='Test';document.querySelector('#createForm [name=name]').value='GM';document.querySelector('#createForm').requestSubmit()");
  await gm.poll("!!localStorage.getItem('gm_masasi_session_v1') && !!document.querySelector('#s02-panel')");
  const gmId=await gm.ev("JSON.parse(localStorage.getItem('test-session')).user.id");
  assert.ok((await gm.ev('window.__calls')).includes('s02_create_room'));
  await gm.ev("document.querySelector('#s02-member').value='gm';document.querySelector('#s02-review').click()");
  await gm.poll("window.__calls.includes('s02_review_sheet')");
  await send('Page.reload',{},gm.s);await gm.poll("!!document.querySelector('#s02-panel')");
  assert.equal(await gm.ev("JSON.parse(localStorage.getItem('test-session')).user.id"),gmId);
  const player=await page();
  await player.ev("document.querySelector('#joinForm [name=code]').value='ABC123';document.querySelector('#joinForm [name=invite]').value='invite';document.querySelector('#joinForm [name=name]').value='Player';document.querySelector('#joinForm').requestSubmit()");
  await player.poll("!!localStorage.getItem('gm_masasi_session_v1') && !!document.querySelector('#s02-panel')");
  assert.notEqual(await player.ev("JSON.parse(localStorage.getItem('test-session')).user.id"),gmId);
  assert.ok((await player.ev('window.__calls')).includes('s02_join'));
  console.log('Edge file:// smoke passed with mocked Auth/RPC: GM, player, review, reload');
}
main().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{
  if(ws)ws.close();proc.kill();
  setTimeout(()=>{try{fs.rmSync(profile,{recursive:true,force:true});}catch{}},1500);
});
