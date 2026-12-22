const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const path=require('node:path');
const {pathToFileURL}=require('node:url');
const api=process.env.LOCAL_API_URL,key=process.env.LOCAL_ANON_KEY;
if(!api||!key||!['localhost','127.0.0.1'].includes(new URL(api).hostname))throw Error('Local API required');
const file=pathToFileURL(path.resolve('s02/GM_Masasi_A16_35_0_S02.html')).href;
const sdk=path.resolve('node_modules/@supabase/supabase-js/dist/umd/supabase.js');
async function identity(page){
  return page.evaluate(()=>Object.keys(localStorage).filter(k=>k.endsWith('-auth-token'))
    .map(k=>JSON.parse(localStorage.getItem(k))?.user?.id).find(Boolean));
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
    const gm=await context(), gp=await gm.newPage();await gp.goto(file);
    await gp.locator('#createForm [name=room]').fill('S02 isolated');
    await gp.locator('#createForm [name=name]').fill('GM');
    await gp.locator('#createForm button[type=submit]').click();
    await gp.waitForFunction(()=>!!localStorage.getItem('gm_masasi_session_v1'),null,{timeout:30000});
    const room=await gp.evaluate(()=>JSON.parse(localStorage.getItem('gm_masasi_session_v1')));
    const gmId=await identity(gp);assert.ok(gmId);assert.ok(room.gmKey);
    await gp.reload();await gp.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    assert.equal(await identity(gp),gmId);
    const player=await context(), pp=await player.newPage();await pp.goto(file);
    await pp.locator('#joinForm [name=code]').fill(room.code);
    await pp.locator('#joinForm [name=invite]').fill(room.inviteKey);
    await pp.locator('#joinForm [name=name]').fill('Player');
    await pp.locator('#joinForm button[type=submit]').click();
    await pp.waitForFunction(()=>!!localStorage.getItem('gm_masasi_session_v1'),null,{timeout:30000});
    const playerId=await identity(pp);assert.ok(playerId);assert.notEqual(playerId,gmId);
    await pp.reload();await pp.waitForFunction(()=>!!document.querySelector('#s02-panel'));
    assert.equal(await identity(pp),playerId);
    console.log('file:// local Auth: distinct GM/player identities and reload persistence verified');
  }finally{await browser.close();}
})().catch(e=>{console.error(e.message);process.exitCode=1;});
