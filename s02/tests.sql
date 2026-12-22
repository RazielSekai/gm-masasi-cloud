-- Disposable local Supabase only. All fixtures roll back.
begin;
create function pg_temp.must_fail(q text) returns void language plpgsql as $$
declare failed boolean:=false;
begin
  begin execute q; exception when others then failed:=true; end;
  if not failed then raise exception 'Expected rejection: %',q; end if;
end $$;
do $$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
  x jsonb; y jsonb; z jsonb; code text; inv text; gm text; ma uuid; mb uuid;
  permit uuid; action uuid:=gen_random_uuid(); roll jsonb; receipt uuid;
begin
  insert into auth.users(id) values(a),(b),(c);
  perform set_config('request.jwt.claim.sub',a::text,true);
  x:=public.s02_create_room('S02 test','A');
  code:=x->>'room_code'; inv:=x->>'invite_key'; gm:=x->>'gm_key'; ma:=(x->>'member_id')::uuid;
  perform set_config('request.jwt.claim.sub',b::text,true);
  y:=public.s02_join(code,inv,'B'); mb:=(y->>'member_id')::uuid;
  if ma=mb then raise exception 'Identity collision'; end if;
  perform pg_temp.must_fail(format('select public.s02_issue_claim(%L,%L,%L)',code,'wrong',ma));
  perform pg_temp.must_fail(format('select public.s02_submit(%L,%L,%L,%L,%L)',code,inv,gen_random_uuid(),gen_random_uuid(),'spoof'));
  perform set_config('request.jwt.claim.sub',c::text,true);
  perform pg_temp.must_fail(format('select public.s02_snapshot(%L,%L)',code,inv));
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.s02_save(code,inv,'{"name":"A","level":1,"abilityScores":{"wis":14}}'::jsonb);
  perform public.s02_approve_sheet(code,gm,ma,'{"perception":2}'::jsonb);
  permit:=public.s02_permit(code,gm,ma,action,'wis','perception','advantage');
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform pg_temp.must_fail(format('select public.s02_roll(%L,%L)',code,permit));
  perform pg_temp.must_fail(format('select public.s02_approve_sheet(%L,%L,%L,%L::jsonb)',code,'wrong',ma,'{}'));
  perform set_config('request.jwt.claim.sub',a::text,true);
  roll:=public.s02_roll(code,permit); receipt:=(roll->>'receipt_id')::uuid;
  if (roll#>>'{result,modifier}')::integer<>6 or jsonb_array_length(roll#>'{result,dice}')<>2 then
    raise exception 'Incorrect mechanics';
  end if;
  perform pg_temp.must_fail(format('select public.s02_roll(%L,%L)',code,permit));
  perform public.s02_submit(code,inv,action,receipt,'test');
  perform pg_temp.must_fail(format('select public.s02_submit(%L,%L,%L,%L,%L)',code,inv,action,receipt,'again'));
  permit:=public.s02_permit(code,gm,ma,gen_random_uuid(),'wis',null,'disadvantage');
  update gm_s02.permits set expires_at=now()-interval '1 second' where id=permit;
  perform pg_temp.must_fail(format('select public.s02_roll(%L,%L)',code,permit));
  if has_function_privilege('authenticated','public.dnd_submit_action(text,text,uuid,text)','EXECUTE') then
    raise exception 'Legacy action still callable';
  end if;
end $$;
rollback;

