-- Run only against an isolated database with the S-02 fixture and migrations.
begin;
create function pg_temp.check_it(ok boolean, label text) returns void language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'Failed: %',label; end if;
end $$;
create function pg_temp.fails(q text) returns void language plpgsql as $$
declare rejected boolean:=false;
begin
  begin execute q; exception when others then rejected:=true; end;
  if not rejected then raise exception 'Expected rejection: %',q; end if;
end $$;
create function pg_temp.s(h integer,st text,ok integer default 0,bad integer default 0,
  tmp integer default 0,due bigint default null) returns jsonb language sql as $$
  select jsonb_build_object('hp',h,'maxHp',10,'tempHp',tmp,'status',st,
    'successes',ok,'failures',bad,'reviveAt',due)
$$;
create function pg_temp.e(k text, extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('kind',k,'now',100,'delay_hours',2)||extra
$$;
do $$
declare s jsonb; n jsonb;
begin
  s:=pg_temp.s(8,'active',0,0,3);
  n:=gm_death2014.reduce(s,pg_temp.e('damage','{"amount":5,"critical":false}'));
  perform pg_temp.check_it(n->>'hp'='6' and n->>'tempHp'='0','temporary HP first');
  n:=gm_death2014.reduce(s,pg_temp.e('damage','{"amount":11,"critical":true}'));
  perform pg_temp.check_it(n->>'status'='dying' and n->>'failures'='0','zero HP');
  n:=gm_death2014.reduce(s,pg_temp.e('damage','{"amount":21,"critical":false}'));
  perform pg_temp.check_it(n->>'status'='dead','massive damage after temporary HP');
  s:=pg_temp.s(0,'dying',1,0);
  n:=gm_death2014.reduce(s,pg_temp.e('death_save','{"die":1}'));
  perform pg_temp.check_it(n->>'failures'='2' and n->>'successes'='1','natural one');
  n:=gm_death2014.reduce(n,pg_temp.e('death_save','{"die":9}'));
  perform pg_temp.check_it(n->>'status'='dead','third failure');
  n:=gm_death2014.reduce(s,pg_temp.e('death_save','{"die":20}'));
  perform pg_temp.check_it(n->>'hp'='1' and n->>'status'='active' and n->>'successes'='0'
    and n->>'failures'='0','natural twenty');
  n:=gm_death2014.reduce(pg_temp.s(0,'dying',2,2),pg_temp.e('death_save','{"die":10}'));
  perform pg_temp.check_it(n->>'status'='stable' and n->>'reviveAt'='7300'
    and n->>'successes'='0' and n->>'failures'='0','third success schedules recovery');
  s:=n;
  n:=gm_death2014.reduce(s,pg_temp.e('advance','{"now":7299}'));
  perform pg_temp.check_it(n->>'status'='stable','not yet recovered');
  n:=gm_death2014.reduce(s,pg_temp.e('advance','{"now":7300}'));
  perform pg_temp.check_it(n->>'status'='active' and n->>'hp'='1','1d4 hours elapsed');
  n:=gm_death2014.reduce(s,pg_temp.e('damage','{"amount":1,"critical":true}'));
  perform pg_temp.check_it(n->>'status'='dying' and n->>'failures'='2' and n->>'reviveAt' is null,
    'critical against stable');
  n:=gm_death2014.reduce(n,pg_temp.e('damage','{"amount":1,"critical":false}'));
  perform pg_temp.check_it(n->>'status'='dead','damage at zero');
  n:=gm_death2014.reduce(pg_temp.s(0,'stable',0,0,0,500),pg_temp.e('damage','{"amount":10,"critical":false}'));
  perform pg_temp.check_it(n->>'status'='dead','massive damage at zero');
  n:=gm_death2014.reduce(s,pg_temp.e('heal','{"amount":4}'));
  perform pg_temp.check_it(n->>'status'='active' and n->>'hp'='4' and n->>'reviveAt' is null,'healing');
  n:=gm_death2014.reduce(pg_temp.s(0,'dying',1,2),pg_temp.e('medicine','{"success":false}'));
  perform pg_temp.check_it(n->>'failures'='2' and n->>'status'='dying','failed Medicine');
  n:=gm_death2014.reduce(n,pg_temp.e('medicine','{"success":true}'));
  perform pg_temp.check_it(n->>'status'='stable' and n->>'failures'='0','successful Medicine');
  n:=gm_death2014.reduce(pg_temp.s(0,'dying',0,2),pg_temp.e('stabilize'));
  perform pg_temp.check_it(n->>'status'='stable' and n->>'failures'='0','Spare the Dying');
  perform pg_temp.fails($q$select gm_death2014.reduce(pg_temp.s(0,'dead',0,3),pg_temp.e('heal','{"amount":1}'))$q$);
  perform pg_temp.fails($q$select gm_death2014.reduce(pg_temp.s(0,'dying'),pg_temp.e('death_save','{"die":21}'))$q$);
  perform pg_temp.fails($q$select gm_death2014.reduce(pg_temp.s(0,'stable'),pg_temp.e('advance'))$q$);
end $$;
do $$
declare u uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
  j jsonb; code text; inv text; gm text; m uuid; healer uuid; room uuid; state jsonb; out1 jsonb;
  ev uuid; rev bigint; permit uuid; receipt uuid; roll jsonb; body text; due bigint;
begin
  insert into auth.users(id) values(u),(v),(outsider);
  perform set_config('request.jwt.claim.sub',u::text,true);
  j:=public.s02_create_room('Death fixture','Target'); code:=j->>'room_code'; inv:=j->>'invite_key';
  gm:=j->>'gm_key'; m:=(j->>'member_id')::uuid; room:=(j->>'room_id')::uuid;
  perform public.s02_save(code,inv,'{"name":"Target","class":"Fighter","race":"Human","level":1,"xp":0,"abilityMethod":"pointbuy","baseAbilityScores":{"str":15,"dex":14,"con":13,"int":12,"wis":10,"cha":8},"abilityScores":{"str":16,"dex":15,"con":14,"int":13,"wis":11,"cha":9},"hp":10,"maxHp":10,"tempHp":0,"conditions":[]}');
  perform set_config('request.jwt.claim.sub',v::text,true);
  j:=public.s02_join(code,inv,'Healer'); healer:=(j->>'member_id')::uuid;
  perform public.s02_save(code,inv,'{"name":"Healer","class":"Fighter","race":"Human","level":1,"xp":0,"abilityMethod":"pointbuy","baseAbilityScores":{"str":8,"dex":12,"con":13,"int":10,"wis":14,"cha":15},"abilityScores":{"str":9,"dex":13,"con":14,"int":11,"wis":15,"cha":16},"hp":10,"maxHp":10,"tempHp":0,"conditions":[]}');
  perform pg_temp.fails(format('select public.death2014_enroll(%L,%L,%L)',code,'wrong',m));
  state:=public.death2014_enroll(code,gm,m);
  perform pg_temp.check_it(state->>'status'='active','enrollment');
  perform pg_temp.check_it(public.death2014_status(code) is null,'no other player state');
  perform pg_temp.fails(format('select public.death2014_gm_status(%L,%L,%L)',code,'wrong',m));
  rev:=(state->>'revision')::bigint; ev:=gen_random_uuid();
  out1:=public.death2014_gm_event(code,gm,m,ev,rev,'damage',10,false);
  perform pg_temp.check_it(out1->>'status'='dying','GM damage');
  perform pg_temp.check_it(public.death2014_gm_event(code,gm,m,ev,rev,'damage',10,false)=out1,'event retry');
  perform pg_temp.fails(format('select public.death2014_gm_event(%L,%L,%L,%L,%s,%L,9,false)',code,gm,m,ev,rev,'damage'));
  perform pg_temp.fails(format('select public.death2014_gm_event(%L,%L,%L,%L,%s,%L,1,false)',code,gm,m,gen_random_uuid(),rev,'heal'));
  perform set_config('request.jwt.claim.sub',u::text,true);
  perform pg_temp.fails(format('select public.s02_save(%L,%L,%L::jsonb)',code,inv,'{"hp":10,"maxHp":10,"tempHp":0,"conditions":[]}'));
  perform pg_temp.fails(format('select public.s02_save(%L,%L,%L::jsonb)',code,inv,'{"hp":0,"maxHp":10,"tempHp":0,"conditions":[]}'));
  update public.dnd_rooms set gm_memory=jsonb_build_object('combat',jsonb_build_object(
    'active',true,'currentActorId',m,'turnId','turn-1'),'game_time_seconds',100) where id=room;
  perform pg_temp.fails(format('select public.death2014_turn_result(%L,%L)',code,'wrong-turn'));
  out1:=public.death2014_turn_result(code,'turn-1');
  perform pg_temp.check_it((out1->>'die')::integer between 1 and 20,'server die range');
  perform pg_temp.check_it(public.death2014_turn_result(code,'turn-1')=out1,'one roll per turn');
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform pg_temp.fails(format('select public.death2014_status(%L)',code));
  perform pg_temp.fails(format('select public.death2014_turn_result(%L,%L)',code,'turn-1'));
  -- Start a fresh dying state for the Medicine receipt integration.
  state:=public.death2014_gm_status(code,gm,m);
  if state->>'status'='dead' then raise exception 'Unexpected first save death'; end if;
  if state->>'status'='active' then
    state:=public.death2014_gm_event(code,gm,m,gen_random_uuid(),(state->>'revision')::bigint,'damage',1,false);
  end if;
  if state->>'status'='dying' then
    perform public.s02_approve_v2(code,gm,healer,(public.s02_review_sheet(code,gm,healer)->>'revision')::bigint,'{"medicine":1}');
    body:='death2014:medicine:'||m::text;
    permit:=public.s02_authorize(code,gm,healer,gen_random_uuid(),body,'wis','medicine','normal');
    perform set_config('request.jwt.claim.sub',v::text,true);
    roll:=public.s02_roll_v2(code,permit,body); receipt:=(roll->>'receipt_id')::uuid;
    ev:=gen_random_uuid(); rev:=(state->>'revision')::bigint;
    out1:=public.death2014_gm_event(code,gm,m,ev,rev,'medicine',null,false,receipt);
    perform pg_temp.check_it((out1->>'status'='stable')=((roll#>>'{result,total}')::integer>=10),'Medicine DC 10');
    perform pg_temp.check_it(public.death2014_gm_event(code,gm,m,ev,rev,'medicine',null,false,receipt)=out1,'Medicine retry');
    perform pg_temp.fails(format('select public.death2014_gm_event(%L,%L,%L,%L,%s,%L,null,false,%L)',code,gm,m,gen_random_uuid(),(out1->>'revision')::bigint,'medicine',receipt));
  end if;
  state:=public.death2014_gm_status(code,gm,m);
  state:=public.death2014_gm_event(code,gm,m,gen_random_uuid(),(state->>'revision')::bigint,'heal',10,false);
  update public.dnd_rooms set gm_memory=jsonb_set(gm_memory,'{combat,turnId}','"turn-2"') where id=room;
  state:=public.death2014_gm_event(code,gm,m,gen_random_uuid(),(state->>'revision')::bigint,'damage',10,false);
  perform set_config('request.jwt.claim.sub',u::text,true);
  perform pg_temp.check_it(public.death2014_turn_result(code,'turn-2') is null,'down during turn waits');
  update public.dnd_rooms set gm_memory=jsonb_set(gm_memory,'{combat,turnId}','"turn-3"') where id=room;
  perform pg_temp.check_it(public.death2014_turn_result(code,'turn-3') is not null,'automatic turn start');
  state:=public.death2014_gm_status(code,gm,m);
  if state->>'status'='active' then
    state:=public.death2014_gm_event(code,gm,m,gen_random_uuid(),(state->>'revision')::bigint,'damage',10,false);
  end if;
  state:=public.death2014_gm_event(code,gm,m,gen_random_uuid(),(state->>'revision')::bigint,'stabilize',null,false);
  due:=(state->>'reviveAt')::bigint;
  perform pg_temp.check_it(due between 3700 and 14500,'1d4 hour schedule');
  update public.dnd_rooms set gm_memory=jsonb_set(gm_memory,'{game_time_seconds}',to_jsonb(due-1)) where id=room;
  perform pg_temp.check_it(public.death2014_gm_status(code,gm,m)->>'status'='stable','before recovery');
  update public.dnd_rooms set gm_memory=jsonb_set(gm_memory,'{game_time_seconds}',to_jsonb(due)) where id=room;
  state:=public.death2014_gm_status(code,gm,m);
  perform pg_temp.check_it(state->>'status'='active' and state->>'hp'='1','automatic recovery');
  perform pg_temp.check_it(not has_table_privilege('authenticated','gm_death2014.states','SELECT'),'private state');
  perform pg_temp.check_it(not has_function_privilege('anon','public.death2014_turn_result(text,text)','EXECUTE'),'anonymous denied');
end $$;
rollback;
