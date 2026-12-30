const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const api=process.env.LOCAL_API_URL,key=process.env.LOCAL_ANON_KEY;
if(!api||!key||!['localhost','127.0.0.1'].includes(new URL(api).hostname))throw Error('Local API required');
const file=pathToFileURL(path.resolve('s02/GM_Masasi_A16_35_0_S02.html')).href;
const sdk=path.resolve('node_modules/@supabase/supabase-js/dist/umd/supabase.js');
let stage='start';
const observedPages=[];
function watch(page,label='Browser'){
  page.on('console',msg=>{if(msg.type()==='error')console.error(label+' console error:',msg.text());});
  page.on('pageerror',error=>console.error(label+' page error:',error.stack||error.message));
  page.on('response',async response=>{
    if(/\/rest\/v1\/rpc\/s02_join$/.test(response.url())){
      console.log(label+' s02_join response:',response.status(),(await response.text().catch(()=>'' )).slice(0,1200));
    }
    if(/\/rest\/v1\/rpc\/s02_set_content_visibility$/.test(response.url())){
      console.log(label+' visibility update response:',response.status(),(await response.text().catch(()=>'' )).slice(0,1600));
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

async function waitForS02Panel(page,label){
  try{
    await page.waitForFunction(()=>!!document.querySelector('#s02-panel'),null,{timeout:30000});
  }catch(error){
    const state=await page.evaluate(()=>({
      href:location.href,
      readyState:document.readyState,
      body:(document.body?.innerText||'').slice(0,2200),
      panelExists:!!document.querySelector('#s02-panel'),
      panelCount:document.querySelectorAll('#s02-panel').length,
      s02Nodes:Array.from(document.querySelectorAll('[id^="s02-"]')).slice(0,30).map(node=>node.id),
      session:localStorage.getItem('gm_masasi_session_v1'),
      config:localStorage.getItem('gm_masasi_config_v1'),
      authKeys:Object.keys(localStorage).filter(k=>k.endsWith('-auth-token')),
      scripts:Array.from(document.scripts).map(script=>({src:script.src,type:script.type})),
      resources:performance.getEntriesByType('resource').slice(-30).map(entry=>entry.name)
    }));
    console.error(label+' panel diagnostics:',JSON.stringify(state));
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
    await gp.reload();await waitForS02Panel(gp,'GM');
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
    await pp.reload();await waitForS02Panel(pp,'Player A');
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
    await p2.reload();await waitForS02Panel(p2,'Player B');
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
    await gp.waitForTimeout(500);
    console.log('Visibility UI status after click:',await gp.locator('#s02-visibility-status').textContent());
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
    stage='GM authorize';
    await gp.locator('#s02-content').fill(content);
    await gp.locator('#s02-ability').selectOption('wis');
    await gp.locator('#s02-skill').fill('perception');
    await gp.locator('#s02-mode').selectOption('advantage');
    await gp.locator('#s02-issue').click();
    await gp.waitForFunction(()=>!!document.querySelector('#s02-permit')?.value);
    const permit=await gp.locator('#s02-permit').inputValue();
    stage='player roll';
    if(!(await pp.locator('#s02-content').isVisible())) await pp.locator('#s02-panel > summary').click();
    await pp.locator('#s02-content').fill(content);
    await pp.locator('#s02-ability').selectOption('wis');
    await pp.locator('#s02-permit').fill(permit);
    await pp.locator('#s02-roll').click();
    await pp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('"total"'));
    const first=JSON.parse(await pp.locator('#s02-output').innerText());
    assert.equal(first.modifier,6);
    stage='reload and recover';
    await pp.reload();await pp.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    await pp.locator('#s02-panel > summary').click();
    await pp.locator('#s02-recover').click();
    await pp.waitForFunction(()=>!!document.querySelector('#s02-permit')?.value);
    await pp.locator('#s02-content').fill(content);
    await pp.locator('#s02-ability').selectOption('wis');
    stage='retry roll';
    await pp.locator('#s02-roll').click();
    await pp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('"total"') &&
      !document.querySelector('#s02-output')?.textContent.trim().startsWith('['));
    const again=JSON.parse(await pp.locator('#s02-output').innerText());
    assert.deepEqual(again.dice,first.dice);
    stage='submit receipt';
    await pp.locator('#s02-send').click();
    await pp.waitForFunction(()=>document.querySelector('#s02-output')?.textContent.includes('"ok"'));
    console.log('file:// local Auth: distinct identities, reload, GM approval, permit, recovery and submission verified');
  }catch(e){
    for(const p of observedPages){
      const text=await p.locator('#s02-output').textContent().catch(()=>null);
      console.error('S-02 test panel:',String(text||'').slice(0,500));
    }
    throw e;
  }finally{await browser.close();}
})().catch(e=>{console.error('Stage:',stage,e.stack);process.exitCode=1;});
