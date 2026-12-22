begin;
create function pg_temp.fails(q text) returns void language plpgsql as $$
declare ok boolean:=false;
begin
  begin execute q; exception when others then ok:=true; end;
  if not ok then raise exception 'Expected rejection: %',q; end if;
end $$;
do $$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); x jsonb; y jsonb;
  code text; inv text; gm text; ma uuid; mb uuid; permit uuid; resolved jsonb; other_code text;
begin
  insert into auth.users(id) values(a),(b);
  perform set_config('request.jwt.claim.sub',a::text,true);
  x:=public.s02_create_room('handoff fixture','A');
  code:=x->>'room_code';inv:=x->>'invite_key';gm:=x->>'gm_key';ma:=(x->>'member_id')::uuid;
  perform set_config('request.jwt.claim.sub',b::text,true);
  y:=public.s02_join(code,inv,'B');mb:=(y->>'member_id')::uuid;
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',code,'wis'));
  perform pg_temp.fails(format('select public.s02_authorize(%L,%L,%L,%L,%L,%L,null,%L)',code,'wrong',ma,gen_random_uuid(),'test','wis','normal'));
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.s02_save(code,inv,'{"name":"A","level":1,"abilityScores":{"wis":14}}');
  perform pg_temp.fails(format('select public.s02_authorize(%L,%L,%L,%L,%L,%L,null,%L)',code,gm,ma,gen_random_uuid(),'test','wis','normal'));
  perform public.s02_approve_v2(code,gm,ma,(public.s02_review_sheet(code,gm,ma)->>'revision')::bigint,'{}');
  permit:=public.s02_authorize(code,gm,ma,gen_random_uuid(),'test','wis',null,'normal');
  resolved:=public.s02_resolve_roll_permit(code,'wis');
  if resolved->>'permit_id'<>permit::text or resolved->>'content'<>'test' then raise exception 'Wrong permit'; end if;
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',code,'dex'));
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',code,'wis'));
  y:=public.s02_create_room('other fixture','Other');other_code:=y->>'room_code';
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',other_code,'wis'));
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.s02_authorize(code,gm,ma,gen_random_uuid(),'second','wis',null,'normal');
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',code,'wis'));
  perform public.s02_revoke_permit(code,gm,permit);
  resolved:=public.s02_resolve_roll_permit(code,'wis');
  if resolved->>'content'<>'second' then raise exception 'Revoked permit returned'; end if;
  perform public.s02_reject_sheet(code,gm,ma);
  perform pg_temp.fails(format('select public.s02_resolve_roll_permit(%L,%L)',code,'wis'));
end $$;
rollback;
