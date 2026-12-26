'use strict';
const { execFile, execFileSync } = require('node:child_process');
const { promisify } = require('node:util');
const { randomUUID } = require('node:crypto');
const assert = require('node:assert/strict');
const exec = promisify(execFile);
const url = process.env.LOCAL_DB_URL;
if (!url || !['localhost', '127.0.0.1', '[::1]'].includes(new URL(url).hostname)) {
  throw new Error('Only an isolated localhost database is allowed.');
}
function sql(q) {
  return execFileSync('psql', [url, '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
}
const user = randomUUID(), roomName = 'death-concurrency-' + randomUUID();
sql(`do $test$ declare j jsonb; begin
  insert into auth.users(id) values('${user}');
  perform set_config('request.jwt.claim.sub','${user}',true);
  j:=public.s02_create_room('${roomName}','Target');
  perform public.s02_save(j->>'room_code',j->>'invite_key','{"name":"Target","class":"Fighter","race":"Human","level":1,"xp":0,"abilityMethod":"pointbuy","baseAbilityScores":{"str":15,"dex":14,"con":13,"int":12,"wis":10,"cha":8},"abilityScores":{"str":16,"dex":15,"con":14,"int":13,"wis":11,"cha":9},"hp":10,"maxHp":10,"tempHp":0,"conditions":[]}');
  perform public.death2014_enroll(j->>'room_code',j->>'gm_key',(j->>'member_id')::uuid);
  perform public.death2014_gm_event(j->>'room_code',j->>'gm_key',(j->>'member_id')::uuid,
    gen_random_uuid(),0,'damage',10,false);
  update public.dnd_rooms set gm_memory=jsonb_build_object('combat',jsonb_build_object(
    'active',true,'currentActorId',j->>'member_id','turnId','turn-1')) where id=(j->>'room_id')::uuid;
end $test$;`);
const room = JSON.parse(sql(`select jsonb_build_object('code',room_code,'id',id) from public.dnd_rooms where room_name='${roomName}'`));
async function main() {
  const results = await Promise.all(Array.from({ length: 8 }, async () => {
    const q = `begin; select set_config('request.jwt.claim.sub','${user}',true); 
      select public.death2014_turn_result('${room.code}','turn-1'); commit;`;
    const { stdout } = await exec('psql', [url, '-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', q]);
    return JSON.parse(stdout.trim().split('\n').at(-1));
  }));
  for (const r of results) assert.deepEqual(r, results[0]);
  assert.equal(sql(`select count(*) from gm_death2014.events where room_id='${room.id}' and kind='death_save'`), '1');
  console.log('Eight simultaneous requests produced one death save.');
}
main().catch(e => { console.error(e); process.exitCode = 1; });
