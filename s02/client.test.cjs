const test = require('node:test');
const assert = require('node:assert/strict');
require('./client.js');
test('anonymous session and safe save mapping', async () => {
  let signed=0, calls=[];
  const db={auth:{getSession:async()=>({data:{session:null}}),
    signInAnonymously:async()=>{signed++;return {data:{session:{user:{id:'a'}}}};}},
    rpc:async(n,a)=>{calls.push([n,a]);return {data:true};}};
  await Promise.all([GmS02.route(db,'dnd_save_character_v4',{p_room_code:'R',p_invite_key:'I',p_member_id:'other',p_character:{}}),
    GmS02.route(db,'dnd_submit_chat',{p_room_code:'R',p_invite_key:'I',p_content:'hi'})]);
  assert.equal(signed,1);
  assert.equal(calls[0][0],'s02_save');
  assert.equal('p_member_id' in calls[0][1],false);
});
test('legacy mechanical dice are blocked',async()=>{
  const db={auth:{getSession:async()=>({data:{session:{}}})}};
  await assert.rejects(GmS02.route(db,'dnd_roll_dice',{p_modifier:99}));
});

