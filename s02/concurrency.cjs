// Run against an isolated PostgreSQL database with the fixture and migrations.
const {execFile}=require('node:child_process');
const {promisify}=require('node:util');
const assert=require('node:assert/strict');
const run=promisify(execFile);
const url=process.env.LOCAL_DB_URL;
if(!url) throw Error('LOCAL_DB_URL required');
async function sql(q){return (await run('psql',[url,'-X','-qAt','-v','ON_ERROR_STOP=1','-c',q])).stdout.trim();}
(async()=>{
  const uid=await sql('select gen_random_uuid()');
  await sql("insert into auth.users(id) values ('"+uid+"')");
  const prefix="select set_config('request.jwt.claim.sub','"+uid+"',false); ";
  const room=JSON.parse((await sql(prefix+"select public.s02_create_room('race','A')")).split('\n').pop());
  const {room_code:c,invite_key:i,gm_key:g,member_id:m}=room;
  const body='test';
  await sql(prefix+`select public.s02_save('${c}','${i}','{"name":"A","level":1,"abilityScores":{"wis":14}}'); select public.s02_approve_sheet('${c}','${g}','${m}','{}');`);
  const permit=await sql(prefix+`select public.s02_authorize('${c}','${g}','${m}',gen_random_uuid(),'test','wis',null,'normal')`);
  const id=permit.split('\n').pop();
  const rolls=await Promise.all(Array.from({length:8},()=>sql(prefix+`select public.s02_roll_v2('${c}','${id}','test')`)));
  const parsed=rolls.map(s=>JSON.parse(s.split('\n').pop()));
  assert.equal(new Set(parsed.map(r=>r.receipt_id)).size,1);
  assert.equal(new Set(parsed.map(r=>JSON.stringify(r.result))).size,1);
  const {receipt_id,action_id}=parsed[0];
  const submits=await Promise.allSettled(Array.from({length:8},()=>sql(prefix+`select public.s02_submit_v2('${c}','${i}','${action_id}','${receipt_id}','test')`)));
  assert.equal(submits.filter(x=>x.status==='fulfilled').length,1);
  console.log('Concurrent retries: one receipt, one consumption');
})().catch(e=>{console.error(e.message);process.exitCode=1;});
