begin;
create function pg_temp.fails(q text) returns void language plpgsql as $$
declare ok boolean:=false;
begin
  begin execute q; exception when others then ok:=true; end;
  if not ok then raise exception 'Expected rejection: %',q; end if;
end $$;
do $s02_test$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
  x jsonb; y jsonb; z jsonb; code text; inv text; gm text; ma uuid; mb uuid;
  permit uuid; story_permit uuid; story_result jsonb; story_action uuid:=gen_random_uuid(); act uuid:=gen_random_uuid(); result jsonb; receipt uuid; body text:='Bilgelik kontrolü';
  legacy_member uuid; claim_token text; claimed_member uuid;
begin
  insert into auth.users(id) values(a),(b),(outsider);
  perform set_config('request.jwt.claim.sub',a::text,true);
  x:=public.s02_create_room('fixture','A'); code:=x->>'room_code'; inv:=x->>'invite_key';
  gm:=x->>'gm_key'; ma:=(x->>'member_id')::uuid;
  perform set_config('request.jwt.claim.sub',b::text,true);
  y:=public.s02_join(code,inv,'B'); mb:=(y->>'member_id')::uuid;
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform pg_temp.fails(format('select public.s02_snapshot(%L,%L)',code,inv));
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform public.s02_save(code,inv,'{"name":"A","level":1,"abilityScores":{"wis":14}}');
  perform public.s02_approve_v2(code,gm,ma,(public.s02_review_sheet(code,gm,ma)->>'revision')::bigint,'{"perception":2}');
  permit:=public.s02_authorize(code,gm,ma,act,body,'wis','perception','advantage');
  insert into public.dnd_messages(room_id,turn_no,player_id,kind,content)
    select id,turn_no,ma,'action',body from public.dnd_rooms where room_code=code;
  perform pg_temp.fails(format('select public.s02_authorize_story_request(%L,%L,%L,%L,%L,%L,%L,%L,%L,%L)',code,'wrong-gm-key',ma,story_action,body,'wis','perception','advantage',15,'kontrol'));
  story_permit:=public.s02_authorize_story_request(code,gm,ma,story_action,body,'wis','perception','advantage',15,'kontrol');
  if public.s02_authorize_story_request(code,gm,ma,story_action,body,'wis','perception','advantage',15,'kontrol') is distinct from story_permit then raise exception 'Story-roll authorization retry created another permit'; end if;
  perform pg_temp.fails(format('select public.s02_reject_sheet(%L,%L,%L)',code,'wrong',ma));
  perform pg_temp.fails(format('select public.s02_roll_v2(%L,%L,%L)',code,permit,'changed'));
  perform set_config('request.jwt.claim.sub',b::text,true);
  if has_table_privilege('authenticated','gm_s02.receipts','SELECT') then raise exception 'Receipt table exposed'; end if;
  perform pg_temp.fails(format('select public.s02_save(%L,%L,%L::jsonb)',code,'wrong','{}'));
  perform pg_temp.fails(format('select public.s02_roll_v2(%L,%L,%L)',code,permit,body));
  perform pg_temp.fails(format('select public.s02_roll_story_request(%L,%L,%L)',code,story_action,'wis'));
  if public.s02_recover(code)<>'[]'::jsonb then raise exception 'Private receipt leaked'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  story_result:=public.s02_roll_story_request(code,story_action,'wis');
  if story_result->>'content' is distinct from body then raise exception 'Story-roll action text binding failed'; end if;
  if story_result#>>'{result,ability}' is distinct from 'wis'
     or story_result->>'target_number' is distinct from '15'
     or story_result->>'roll_kind' is distinct from 'kontrol' then
    raise exception 'Story-roll request target/ability metadata mismatch';
  end if;
  if (story_result->>'roll_message_content') is null
     or not exists(select 1 from public.dnd_messages where s02_receipt_id=(story_result->>'receipt_id')::uuid and kind='roll') then
    raise exception 'Story-roll result was not published to GM-visible messages';
  end if;
  if (select consumed_at is null from gm_s02.receipts where id=(story_result->>'receipt_id')::uuid) then
    raise exception 'Story-roll receipt was not consumed';
  end if;
  if public.s02_roll_story_request(code,story_action,'wis') is distinct from story_result then raise exception 'Story-roll retry changed result'; end if;
  if (select count(*) from public.dnd_messages where s02_receipt_id=(story_result->>'receipt_id')::uuid)<>1 then
    raise exception 'Story-roll retry created a duplicate visible roll';
  end if;
  perform pg_temp.fails(format('select public.s02_roll_story_request(%L,%L,%L)',code,story_action,'cha'));
  result:=public.s02_roll_v2(code,permit,body); receipt:=(result->>'receipt_id')::uuid;
  if (result#>>'{result,modifier}')::integer<>6 or jsonb_array_length(result#>'{result,dice}')<>2 then
    raise exception 'Bad mechanics';
  end if;
  if public.s02_roll_v2(code,permit,body)<>result then raise exception 'Retry changed result'; end if;
  if jsonb_array_length(public.s02_recover(code))<>2 then raise exception 'Recovery failed'; end if;
  perform pg_temp.fails(format('select public.s02_submit_v2(%L,%L,%L,%L,%L)',code,inv,act,receipt,'changed'));
  perform public.s02_submit_v2(code,inv,act,receipt,body);
  perform pg_temp.fails(format('select public.s02_submit_v2(%L,%L,%L,%L,%L)',code,inv,act,receipt,body));
  permit:=public.s02_authorize(code,gm,ma,gen_random_uuid(),body,'wis',null,'normal');
  perform public.s02_save(code,inv,'{"name":"A","level":1,"abilityScores":{"wis":20}}');
  perform pg_temp.fails(format('select public.s02_roll_v2(%L,%L,%L)',code,permit,body));
  perform pg_temp.fails(format('select public.s02_approve_v2(%L,%L,%L,%s,%L::jsonb)',code,gm,ma,0,'{}'));
  perform public.s02_approve_sheet(code,gm,ma,'{}');
  permit:=public.s02_authorize(code,gm,ma,gen_random_uuid(),body,'wis',null,'disadvantage');
  perform public.s02_reject_sheet(code,gm,ma);
  perform pg_temp.fails(format('select public.s02_roll_v2(%L,%L,%L)',code,permit,body));
  if has_function_privilege('authenticated','public.s02_roll(text,uuid,text)','EXECUTE') then
    raise exception 'Legacy roll still exposed'; end if;
  if not has_function_privilege('authenticated','public.s02_roll_story_request(text,uuid,text)','EXECUTE') then
    raise exception 'Authenticated story-roll RPC missing'; end if;
  if has_function_privilege('anon','public.s02_roll_story_request(text,uuid,text)','EXECUTE') then
    raise exception 'Anonymous story-roll RPC exposed'; end if;

  -- Existing room members must be claimable by their verified new Auth identity.
  insert into public.dnd_players(room_id,display_name,role)
    select id,'Legacy member','player' from public.dnd_rooms where room_code=code
    returning id into legacy_member;
  if legacy_member is null then raise exception 'Legacy member fixture failed'; end if;
  claim_token:=public.s02_issue_claim(code,gm,legacy_member);
  perform pg_temp.fails(format('select public.s02_issue_claim(%L,%L,%L)',code,'wrong-gm-key',legacy_member));
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  claimed_member:=public.s02_claim(code,claim_token);
  if claimed_member is distinct from legacy_member then raise exception 'Legacy member claim returned wrong member'; end if;
  if not exists(select 1 from gm_s02.bindings
    where room_id=(select id from public.dnd_rooms where room_code=code)
      and member_id=legacy_member and user_id=outsider) then
    raise exception 'Legacy member was not bound to the claimant Auth identity';
  end if;
  perform pg_temp.fails(format('select public.s02_claim(%L,%L)',code,claim_token));
end $s02_test$;
rollback;
