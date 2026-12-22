const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const path=require('node:path');
const {createClient}=require('@supabase/supabase-js');
const {pathToFileURL}=require('node:url');
const api=process.env.LOCAL_API_URL,key=process.env.LOCAL_ANON_KEY,serviceKey=process.env.LOCAL_SERVICE_ROLE_KEY;
if(!api||!key||!serviceKey||!['localhost','127.0.0.1'].includes(new URL(api).hostname))throw Error('Local API and isolated service-role key required');
const admin=createClient(api,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
const file=pathToFileURL(path.resolve('s02/GM_Masasi_A16_35_0_S02.html')).href;
const sdk=path.resolve('node_modules/@supabase/supabase-js/dist/umd/supabase.js');
let stage='start';
const observedPages=[];
function watch(page,label='Browser'){
  page.on('console',msg=>{if(msg.type()==='error')console.error(label+' console error:',msg.text());});
  page.on('pageerror',error=>console.error(label+' page error:',error.stack||error.message));
  page.on('response',async response=>{
    if(/\/rest\/v1\/rpc\/(s02_join|s02_roll_story_request|s02_authorize_story_request)$/.test(response.url())){
      console.log(label+' '+response.url().split('/').pop()+' response:',response.status(),(await response.text().catch(()=>'' )).slice(0,1800));
    }
  });
}
async function identity(page){
  return page.evaluate(()=>Object.keys(localStorage).filter(k=>k.endsWith('-auth-token'))
    .map(k=>JSON.parse(localStorage.getItem(k))?.user?.id).find(Boolean));
}
async function observeToast(page){
  await page.evaluate(()=>{
    window.__toastHistory=[];
    const el=document.querySelector('#toast');
    if(!el)return;
    const record=()=>{const value=(el.textContent||'').trim();if(value)window.__toastHistory.push(value);};
    record();
    new MutationObserver(record).observe(el,{subtree:true,childList:true,characterData:true,attributes:true});
  });
}
async function waitForRoomSession(page,label){
  try{
    await page.waitForFunction(()=>!!localStorage.getItem('gm_masasi_session_v1'),null,{timeout:30000});
  }catch(error){
    const state=await page.evaluate(()=>({
      toast:document.querySelector('#toast')?.textContent||'',
      toastHistory:window.__toastHistory||[],
      body:(document.body?.innerText||'').slice(0,1800),
      href:location.href,
      localStorageKeys:Object.keys(localStorage),
      session:localStorage.getItem('gm_masasi_session_v1'),
      config:localStorage.getItem('gm_masasi_config_v1'),
      authKeys:Object.keys(localStorage).filter(k=>k.endsWith('-auth-token'))
    }));
    console.error(label+' join diagnostics:',JSON.stringify(state));
    throw error;
  }
}
(async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true});
  try{
    async function context(){
      const c=await browser.newContext();
      await c.addInitScript(({api,key})=>{
        localStorage.setItem('gm_masasi_config_v1',JSON.stringify({url:api,key}));
      },{api,key});
      await c.route('**/*',async route=>{
        const url=route.request().url();
        if(url.startsWith('file:')||url.startsWith(api+'/'))return route.continue();
        if(url.includes('cdn.jsdelivr.net/npm/@supabase/supabase-js'))return route.fulfill({path:sdk,contentType:'application/javascript'});
        return route.abort();
      });
      return c;
    }
    const gm=await context(), gp=await gm.newPage();observedPages.push(gp);watch(gp,'GM');await gp.goto(file);
    stage='GM create';
    await gp.locator('#createForm [name=room]').fill('S02 isolated');
    await gp.locator('#createForm [name=name]').fill('GM');
    await gp.locator('#createForm button[type=submit]').click();
    await gp.waitForFunction(()=>!!localStorage.getItem('gm_masasi_session_v1'),null,{timeout:30000});
    const room=await gp.evaluate(()=>JSON.parse(localStorage.getItem('gm_masasi_session_v1')));
    const gmId=await identity(gp);assert.ok(gmId);assert.ok(room.gmKey);
    await gp.reload();await gp.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    assert.equal(await identity(gp),gmId);
    stage='GM publication panel';
    await gp.locator('#s02-panel > summary').click();
    assert.equal(await gp.locator('#s02-publish').isVisible(),true);
    await gp.locator('#s02-publish summary').click();
    await gp.locator('#s02-visibility-load').click();
    await gp.waitForFunction(()=>document.querySelector('#s02-visibility-status')?.textContent.includes('Liste yüklendi'));
    await gp.locator('#s02-public-world-state').fill('CI tarafından açıkça yayımlanan dünya özeti');
    await gp.locator('#s02-world-publish').click();
    await gp.waitForFunction(()=>document.querySelector('#s02-visibility-status')?.textContent.includes('yayımlandı'));
    const player=await context(), pp=await player.newPage();observedPages.push(pp);watch(pp,'Player A');await pp.goto(file);await observeToast(pp);
    stage='player join';
    await pp.locator('#joinForm [name=code]').fill(room.code);
    await pp.locator('#joinForm [name=invite]').fill(room.inviteKey);
    await pp.locator('#joinForm [name=name]').fill('Player');
    await pp.locator('#joinForm button[type=submit]').click();
    await waitForRoomSession(pp,'Player A');
    const playerId=await identity(pp);assert.ok(playerId);assert.notEqual(playerId,gmId);
    await pp.reload();await pp.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    assert.equal(await identity(pp),playerId);
    const playerSession=await pp.evaluate(()=>JSON.parse(localStorage.getItem('gm_masasi_session_v1')));

    stage='second player join';
    const playerB=await context(), p2=await playerB.newPage();observedPages.push(p2);watch(p2,'Player B');await p2.goto(file);await observeToast(p2);
    await p2.locator('#joinForm [name=code]').fill(room.code);
    await p2.locator('#joinForm [name=invite]').fill(room.inviteKey);
    await p2.locator('#joinForm [name=name]').fill('Player B');
    await p2.locator('#joinForm button[type=submit]').click();
    await waitForRoomSession(p2,'Player B');
    const playerBId=await identity(p2);assert.ok(playerBId);assert.notEqual(playerBId,playerId);
    const playerBSession=await p2.evaluate(()=>JSON.parse(localStorage.getItem('gm_masasi_session_v1')));
    await p2.reload();await p2.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    assert.equal(await identity(p2),playerBId);

    stage='player publication isolation';
    await pp.locator('#s02-panel > summary').click();
    assert.equal(await pp.locator('#s02-publish').isVisible(),false);
    const published=await pp.evaluate(async({api,key})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {data,error}=await db.rpc('s02_snapshot',{p_code:s.code,p_invite:s.inviteKey});
      if(error)throw Error(error.message);
      return data.room.world_state;
    },{api,key});
    assert.equal(published,'CI tarafından açıkça yayımlanan dünya özeti');

    stage='message visibility inventory';
    const ownerMessage='PLAYER_MESSAGE_FOR_OWNER_UI';
    await pp.evaluate(async({api,key,message})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {error}=await db.rpc('s02_chat',{p_code:s.code,p_invite:s.inviteKey,p_content:message});
      if(error)throw Error(error.message);
    },{api,key,message:ownerMessage});
    await gp.locator('#s02-visibility-load').click();
    await gp.waitForFunction((message)=>document.querySelector('#s02-visibility-list')?.textContent.includes(message),ownerMessage);
    const messageCard=gp.locator('#s02-visibility-list > div').filter({hasText:ownerMessage}).first();
    await messageCard.locator('select').nth(0).selectOption('owner');
    await messageCard.locator('select').nth(1).selectOption(playerSession.memberId);
    await messageCard.locator('button').click();
    await gp.waitForFunction(async({api,key,message,ownerId})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {data,error}=await db.rpc('s02_gm_visibility_content',{p_code:s.code,p_gm_key:s.gmKey});
      if(error)return false;
      const row=(data.messages||[]).find(item=>(item.summary||'').includes(message));
      return row?.visibility==='owner'&&row?.owner_player_id===ownerId;
    },{api,key,message:ownerMessage,ownerId:playerSession.memberId},{timeout:15000});
    const ownerRecord=await gp.evaluate(async({api,key,message})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {data,error}=await db.rpc('s02_gm_visibility_content',{p_code:s.code,p_gm_key:s.gmKey});
      if(error)throw Error(error.message);
      return (data.messages||[]).find(row=>(row.summary||'').includes(message))||null;
    },{api,key,message:ownerMessage});
    console.log('Owner message GM inventory state:',JSON.stringify(ownerRecord));
    assert.equal(ownerRecord?.visibility,'owner');
    assert.equal(ownerRecord?.owner_player_id,playerSession.memberId);
    const playerCanReadOwnerMessage=await pp.evaluate(async({api,key,message})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {data,error}=await db.rpc('s02_snapshot',{p_code:s.code,p_invite:s.inviteKey});
      if(error)throw Error(error.message);
      return {memberId:data.member_id,found:(data.messages||[]).some(row=>(row.content||'').includes(message))};
    },{api,key,message:ownerMessage});
    console.log('Player A snapshot owner message:',JSON.stringify(playerCanReadOwnerMessage));
    assert.equal(playerCanReadOwnerMessage.memberId,playerSession.memberId);
    assert.equal(playerCanReadOwnerMessage.found,true);
    const playerBCanReadOwnerMessage=await p2.evaluate(async({api,key,message})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {data,error}=await db.rpc('s02_snapshot',{p_code:s.code,p_invite:s.inviteKey});
      if(error)throw Error(error.message);
      return {memberId:data.member_id,found:(data.messages||[]).some(row=>(row.content||'').includes(message))};
    },{api,key,message:ownerMessage});
    console.log('Player B snapshot owner message:',JSON.stringify(playerBCanReadOwnerMessage));
    assert.equal(playerBCanReadOwnerMessage.memberId,playerBSession.memberId);
    assert.equal(playerBCanReadOwnerMessage.found,false);

    stage='seed character';
    // Seed a character through the same authenticated RPC used by the HTML.
    await pp.evaluate(async({api,key})=>{
      const db=window.supabase.createClient(api,key);
      const s=JSON.parse(localStorage.getItem('gm_masasi_session_v1'));
      const {error}=await db.rpc('s02_save',{p_code:s.code,p_invite:s.inviteKey,
        p_character:{name:'Player',level:1,abilityScores:{wis:14}}});
      if(error)throw Error(error.message);
    },{api,key});
    if(!(await gp.locator('#s02-member').isVisible())) await gp.locator('#s02-panel > summary').click();
    stage='GM review';
    await gp.locator('#s02-member').fill(playerSession.memberId);
    await gp.locator('#s02-review').click();
    await gp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('Player'));
    await gp.locator('#s02-ranks').fill('{"perception":2}');
    stage='GM approval';
    await gp.locator('#s02-approve').click();
    await gp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('Onaylandı'));
    const content='Yerel test: çevreyi inceliyorum';
    stage='assert player-facing one-click UI';
    if(!(await pp.locator('#s02-panel > summary').isVisible()))throw Error('S-02 panel summary missing');
    if(!(await pp.locator('#s02-panel').evaluate(el=>el.open)))await pp.locator('#s02-panel > summary').click();
    assert.equal(await pp.locator('#s02-manual-permit-tools').evaluate(el=>el.hidden),true);
    assert.equal(await pp.locator('#s02-auto-roll-status').isVisible(),true);

    stage='seed current action and GM story-roll marker';
    const {data:roomRow,error:roomError}=await admin.from('dnd_rooms')
      .select('id,turn_no').eq('room_code',room.code).single();
    if(roomError)throw Error(roomError.message);
    const {error:actionError}=await admin.from('dnd_messages')
      .insert({room_id:roomRow.id,turn_no:roomRow.turn_no,player_id:playerSession.memberId,kind:'action',content});
    if(actionError)throw Error(actionError.message);
    const marker='[[ZAR_ISTEGI:wis:15:kontrol]]';
    const gmNarrative='Bilgelik (Algı) kontrolü gerekiyor.\\n\\n'+marker;
    const {data:gmRow,error:gmMessageError}=await admin.from('dnd_messages')
      .insert({room_id:roomRow.id,turn_no:roomRow.turn_no,player_id:null,kind:'gm',content:gmNarrative})
      .select('id').single();
    if(gmMessageError)throw Error(gmMessageError.message);
    const requestKey=String(gmRow.id)+':0:'+marker;
    const requestId=await pp.evaluate(async({roomCode,memberId,requestKey})=>{
      const seed='GM-S02-STORY-ROLL-V1|'+String(roomCode).toUpperCase()+'|'+String(memberId)+'|'+String(requestKey);
      let hex='';
      if(globalThis.crypto?.subtle&&typeof TextEncoder!=='undefined'){
        const digest=await globalThis.crypto.subtle.digest('SHA-256',new TextEncoder().encode(seed));
        hex=[...new Uint8Array(digest)].slice(0,16).map(x=>x.toString(16).padStart(2,'0')).join('');
      }else{
        const hash=(start)=>{let h=start>>>0;for(let i=0;i<seed.length;i++)h=Math.imul(h^seed.charCodeAt(i),0x01000193)>>>0;return h.toString(16).padStart(8,'0');};
        hex=hash(0x811c9dc5)+hash(0x9e3779b9)+hash(0x85ebca6b)+hash(0xc2b2ae35);
      }
      const chars=hex.slice(0,32).split('');chars[12]='5';chars[16]=(parseInt(chars[16],16)&3|8).toString(16);
      const id=chars.join('');
      return id.slice(0,8)+'-'+id.slice(8,12)+'-'+id.slice(12,16)+'-'+id.slice(16,20)+'-'+id.slice(20);
    },{roomCode:room.code,memberId:playerSession.memberId,requestKey});

    stage='GM prepares one-use story permit';
    const authorization=await gp.evaluate(async({api,key,code,gmKey,memberId,actionId,content})=>{
      const db=window.supabase.createClient(api,key);
      const {data,error}=await db.rpc('s02_authorize_story_request',{
        p_code:code,p_gm_key:gmKey,p_member:memberId,p_action:actionId,p_content:content,
        p_ability:'wis',p_skill:'perception',p_mode:'advantage',p_target_number:15,p_roll_kind:'kontrol'
      });
      return {data,error:error?.message||null};
    },{api,key,code:room.code,gmKey:room.gmKey,memberId:playerSession.memberId,actionId:requestId,content});
    if(authorization.error)throw Error(authorization.error);

    stage='player one-click requested ability roll';
    await pp.reload();
    await pp.waitForFunction(()=>!!document.querySelector('[data-roll-ability="wis"]'));
    const requestedAria=await pp.locator('[data-roll-ability="wis"]').first().getAttribute('aria-label');
    assert.match(requestedAria,/AKIL.*15/);
    await pp.locator('[data-roll-ability="wis"]').first().click();
    await pp.waitForTimeout(1200);
    console.log('Player one-click immediate diagnostics:',JSON.stringify(await pp.evaluate(()=>({
      toast:document.querySelector('#toast')?.textContent||'',
      status:document.querySelector('#s02-auto-roll-status')?.textContent||'',
      output:document.querySelector('#s02-output')?.textContent||'',
      requestedButton:{
        disabled:document.querySelector('[data-roll-ability="wis"]')?.disabled,
        aria:document.querySelector('[data-roll-ability="wis"]')?.getAttribute('aria-label')
      }
    }))));
    await pp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('"total"'),null,{timeout:15000});
    const first=JSON.parse(await pp.locator('#s02-output').innerText());
    assert.match(await pp.locator('#s02-auto-roll-status').innerText(),/Zar kaydedildi ve Oyun Yöneticisine iletildi/);
    assert.equal(first.ability,'wis');
    assert.equal(first.modifier,6);
    assert.ok(Number.isFinite(first.total));

    stage='verify retry returns the same receipt';
    const repeated=await pp.evaluate(async({api,key,code,actionId})=>{
      const db=window.supabase.createClient(api,key);
      const {data,error}=await db.rpc('s02_roll_story_request',{p_code:code,p_action:actionId,p_ability:'wis'});
      return {data,error:error?.message||null};
    },{api,key,code:room.code,actionId:requestId});
    if(repeated.error)throw Error(repeated.error);
    assert.ok(repeated.data.receipt_id);
    assert.deepEqual(repeated.data.result.dice,first.dice);
    assert.equal(repeated.data.result.total,first.total);

    stage='verify GM-visible roll journal and idempotent receipt';
    const {data:rollRows,error:rollRowsError}=await admin.from('dnd_messages')
      .select('id,kind,content,s02_receipt_id').eq('room_id',roomRow.id).eq('kind','roll')
      .not('s02_receipt_id','is',null);
    if(rollRowsError)throw Error(rollRowsError.message);
    assert.equal(rollRows.length,1);
    assert.match(rollRows[0].content,/ZN 15/);
    assert.equal(rollRows[0].s02_receipt_id,repeated.data.receipt_id);
    const {count,error:countError}=await admin.from('dnd_messages').select('id',{count:'exact',head:true})
      .eq('room_id',roomRow.id).eq('s02_receipt_id',repeated.data.receipt_id);
    if(countError)throw Error(countError.message);
    assert.equal(count,1);
    const gmRolls=await gp.evaluate(async({api,key,code,gmKey})=>{
      const db=window.supabase.createClient(api,key);
      const {data,error}=await db.rpc('s02_gm_visibility_content',{p_code:code,p_gm_key:gmKey});
      if(error)throw Error(error.message);
      return data.messages.filter(row=>row.kind==='roll');
    },{api,key,code:room.code,gmKey:room.gmKey});
    assert.equal(gmRolls.length,1);
    assert.ok(gmRolls[0].summary.includes('ZN 15'));
    console.log('file:// local Auth: distinct identities, GM approval, marker-based one-click roll, GM-visible result and idempotent retry verified');
  }catch(e){
    for(const p of observedPages){
      const text=await p.locator('#s02-output').textContent().catch(()=>null);
      console.error('S-02 test panel:',String(text||'').slice(0,500));
    }
    throw e;
  }finally{await browser.close();}
})().catch(e=>{console.error('Stage:',stage,e.stack);process.exitCode=1;});
