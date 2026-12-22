begin;
create function pg_temp.fails(q text) returns void language plpgsql as $$
declare ok boolean:=false;
begin
  begin execute q; exception when others then ok:=true; end;
  if not ok then raise exception 'Expected rejection: %',q; end if;
end $$;

do $$
begin
  if has_function_privilege('anon','public.s02_journal(text,text,text)','EXECUTE') then
    raise exception 'S02_JOURNAL_ANON_EXECUTE_MUST_BE_REVOKED';
  end if;
  if not has_function_privilege('authenticated','public.s02_journal(text,text,text)','EXECUTE') then
    raise exception 'S02_JOURNAL_AUTHENTICATED_EXECUTE_REQUIRED';
  end if;
end $$;

do $$
declare
  ua uuid:=gen_random_uuid();
  ub uuid:=gen_random_uuid();
  outsider uuid:=gen_random_uuid();
  gm_user uuid:=gen_random_uuid();
  room jsonb;
  joined jsonb;
  code text;
  invite text;
  gm_key text;
  room_id uuid;
  pa uuid;
  pb uuid;
  msg_public bigint;
  msg_private bigint;
  msg_a bigint;
  msg_b bigint;
  archive_public uuid;
  archive_private_a uuid;
  archive_private_b uuid;
  atlas_public uuid;
  atlas_hidden uuid;
  atlas_a uuid;
  atlas_b uuid;
  v_a jsonb;
  v_b jsonb;
  v_a_again jsonb;
  v_b_again jsonb;
  v_gm jsonb;
  v_control jsonb;
begin
  insert into auth.users(id) values(ua),(ub),(outsider),(gm_user);

  perform set_config('request.jwt.claim.sub',ua::text,true);
  room:=public.s02_create_room('Visibility fixture','Player A');
  code:=room->>'room_code'; invite:=room->>'invite_key'; gm_key:=room->>'gm_key';
  room_id:=(room->>'room_id')::uuid; pa:=(room->>'member_id')::uuid;

  perform set_config('request.jwt.claim.sub',ub::text,true);
  joined:=public.s02_join(code,invite,'Player B');
  pb:=(joined->>'member_id')::uuid;

  update public.dnd_rooms
     set world_state='RAW_WORLD_STATE_SECRET',
         gm_memory=jsonb_build_object(
           'quests',jsonb_build_array(
             jsonb_build_object('id','quest-party','scope','party','title','PARTY_QUEST_VISIBLE','status','in_progress'),
             jsonb_build_object('id','quest-a','scope','personal','owner_player_id',pa::text,'title','PLAYER_A_PERSONAL_QUEST'),
             jsonb_build_object('id','quest-b','scope','personal','owner_player_id',pb::text,'title','PLAYER_B_PERSONAL_QUEST'),
             jsonb_build_object('id','quest-orphan','scope','personal','title','ORPHAN_PERSONAL_QUEST_SECRET')
           ),
           'combat',jsonb_build_object(
             'active',true,'round',1,'turnIndex',0,'currentActorId',pa::text,'turnId','compatibility-turn',
             'order',jsonb_build_array(jsonb_build_object(
               'actorId',pa::text,'actorName','Player A','actorType','player',
               'initiativeRoll',12,'initiativeModifier',2,'initiativeTotal',14,'awareOfParty',true
             )),
             'bonusOptions',jsonb_build_array(
               jsonb_build_object('playerId',pa::text,'label','BONUS_OPTION_A'),
               jsonb_build_object('playerId',pb::text,'label','BONUS_OPTION_B')
             ),
             'reactionWindow',jsonb_build_object(
               'playerId',pa::text,'trigger','REACTION_FOR_A',
               'options',jsonb_build_array(jsonb_build_object('id','reaction-a','label','REACTION_FOR_A'))
             )
           )
         )
   where id=room_id;

  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(room_id,null,0,'gm','GM_NARRATION_PARTY_VISIBLE') returning id into msg_public;
  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(room_id,null,0,'gm','GM_PRIVATE_NOTE_SECRET') returning id into msg_private;
  update public.dnd_messages set visibility='gm_only' where id=msg_private;
  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content,visibility,recipient_player_id)
    values(room_id,pa,0,'chat','PLAYER_A_PRIVATE_MESSAGE','owner',pa) returning id into msg_a;
  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content,visibility,recipient_player_id)
    values(room_id,pb,0,'chat','PLAYER_B_PRIVATE_MESSAGE','owner',pb) returning id into msg_b;

  insert into public.dnd_atlas_entries(room_id,entry_key,entry_type,name,summary,details,status,visibility,published_at)
    values(room_id,'npc:published','npc','Published NPC','ATLAS_PARTY_VISIBLE','public detail','known','party',now())
    returning id into atlas_public;
  insert into public.dnd_atlas_entries(room_id,entry_key,entry_type,name,summary,details,status)
    values(room_id,'npc:hidden','npc','Hidden NPC','ATLAS_GM_SECRET','private detail','secret')
    returning id into atlas_hidden;
  insert into public.dnd_atlas_entries(room_id,entry_key,entry_type,name,summary,details,status,visibility,owner_player_id)
    values(room_id,'npc:owner-a','npc','A Private NPC','ATLAS_A_PRIVATE','private','known','owner',pa)
    returning id into atlas_a;
  insert into public.dnd_atlas_entries(room_id,entry_key,entry_type,name,summary,details,status,visibility,owner_player_id)
    values(room_id,'npc:owner-b','npc','B Private NPC','ATLAS_B_PRIVATE','private','known','owner',pb)
    returning id into atlas_b;

  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no,visibility,published_at)
    values(room_id,'journal-party','chapter-one','Chapter One','discovery','Party event','JOURNAL_PARTY_VISIBLE','public',0,'party',now());
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no)
    values(room_id,'journal-legacy','chapter-one','Chapter One','discovery','Legacy source-less','JOURNAL_SOURCELESS_SECRET','private',0);
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no,visibility,owner_player_id)
    values(room_id,'journal-owner-a','chapter-one','Chapter One','discovery','A journal','JOURNAL_A_PRIVATE','private',0,'owner',pa);
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,turn_no,visibility,owner_player_id)
    values(room_id,'journal-owner-b','chapter-one','Chapter One','discovery','B journal','JOURNAL_B_PRIVATE','private',0,'owner',pb);

  -- Source-bound GM archive rows: published party story, A-only story, B-only story.
  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(room_id,null,0,'gm',repeat('ARCHIVE_PARTY_FULL_TEXT_SENTINEL_',20)) returning id into msg_public;
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,source_message_id,full_text,turn_no,visibility,published_at)
    values(room_id,'archive-party','chapter-one','Chapter One','conversation','Party archive','party','party',msg_public::text,
      repeat('ARCHIVE_PARTY_FULL_TEXT_SENTINEL_',20),0,'party',now()) returning id into archive_public;

  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(room_id,null,0,'gm','ARCHIVE_A_FULL_TEXT') returning id into msg_a;
  update public.dnd_messages set visibility='gm_only' where id=msg_a;
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,source_message_id,full_text,turn_no,visibility,owner_player_id)
    values(room_id,'archive-a','chapter-one','Chapter One','conversation','A archive','a','a',msg_a::text,
      'ARCHIVE_A_FULL_TEXT',0,'owner',pa) returning id into archive_private_a;

  insert into public.dnd_messages(room_id,player_id,turn_no,kind,content)
    values(room_id,null,0,'gm','ARCHIVE_B_FULL_TEXT') returning id into msg_b;
  update public.dnd_messages set visibility='gm_only' where id=msg_b;
  insert into public.dnd_campaign_journal(room_id,event_key,chapter_key,chapter_title,event_type,title,summary,details,source_message_id,full_text,turn_no,visibility,owner_player_id)
    values(room_id,'archive-b','chapter-one','Chapter One','conversation','B archive','b','b',msg_b::text,
      'ARCHIVE_B_FULL_TEXT',0,'owner',pb) returning id into archive_private_b;

  -- Seed the two characters through the same character persistence function used by the client.
  perform public.dnd_save_character_v4(code,invite,pa,'{"name":"Player A","level":1,"abilityScores":{"wis":14},"privateMarker":"PLAYER_A_CHARACTER_SECRET"}'::jsonb);
  perform public.dnd_save_character_v4(code,invite,pb,'{"name":"Player B","level":1,"abilityScores":{"wis":15},"privateMarker":"PLAYER_B_CHARACTER_SECRET"}'::jsonb);

  -- GM operations use a distinct fourth Auth identity, not either player.
  perform set_config('request.jwt.claim.sub',gm_user::text,true);
  -- Explicitly publish a distinct world summary. Raw world_state remains private.
  perform public.s02_publish_world_state(code,gm_key,'PUBLIC_WORLD_SUMMARY');
  perform pg_temp.fails(format('select public.s02_publish_world_state(%L,%L,%L)',code,'wrong-gm-key','UNAUTHORIZED_WORLD_SUMMARY'));

  perform set_config('request.jwt.claim.sub',ua::text,true);
  v_a:=public.s02_snapshot(code,invite);
  if position('PLAYER_B_CHARACTER_SECRET' in v_a::text)>0
     or position('PLAYER_B_PERSONAL_QUEST' in v_a::text)>0
     or position('ORPHAN_PERSONAL_QUEST_SECRET' in v_a::text)>0
     or position('PLAYER_B_PRIVATE_MESSAGE' in v_a::text)>0
     or position('GM_PRIVATE_NOTE_SECRET' in v_a::text)>0
     or position('ATLAS_GM_SECRET' in v_a::text)>0
     or position('ATLAS_B_PRIVATE' in v_a::text)>0
     or position('JOURNAL_SOURCELESS_SECRET' in v_a::text)>0
     or position('JOURNAL_B_PRIVATE' in v_a::text)>0
     or position('RAW_WORLD_STATE_SECRET' in v_a::text)>0
     or position('BONUS_OPTION_B' in v_a::text)>0
     or position('REACTION_FOR_A' in v_a::text)=0 then
    raise exception 'PLAYER_A_VISIBILITY_LEAK_OR_MISSING_OWNER_DATA';
  end if;
  if position('PLAYER_A_CHARACTER_SECRET' in v_a::text)=0
     or position('PLAYER_A_PERSONAL_QUEST' in v_a::text)=0
     or position('PLAYER_A_PRIVATE_MESSAGE' in v_a::text)=0
     or position('ATLAS_PARTY_VISIBLE' in v_a::text)=0
     or position('ATLAS_A_PRIVATE' in v_a::text)=0
     or position('JOURNAL_PARTY_VISIBLE' in v_a::text)=0
     or position('JOURNAL_A_PRIVATE' in v_a::text)=0
     or position('GM_NARRATION_PARTY_VISIBLE' in v_a::text)=0
     or position('PUBLIC_WORLD_SUMMARY' in v_a::text)=0
     or position('PARTY_QUEST_VISIBLE' in v_a::text)=0 then
    raise exception 'PLAYER_A_EXPECTED_CONTENT_MISSING';
  end if;

  -- Player A can retrieve public and A-owned archive rows, never B-owned.
  perform public.s02_journal(code,invite,msg_public::text);
  perform public.s02_journal(code,invite,msg_a::text);
  perform pg_temp.fails(format('select public.s02_journal(%L,%L,%L)',code,invite,msg_b::text));

  perform set_config('request.jwt.claim.sub',ub::text,true);
  v_b:=public.s02_snapshot(code,invite);
  if position('PLAYER_A_CHARACTER_SECRET' in v_b::text)>0
     or position('PLAYER_A_PERSONAL_QUEST' in v_b::text)>0
     or position('PLAYER_A_PRIVATE_MESSAGE' in v_b::text)>0
     or position('ATLAS_A_PRIVATE' in v_b::text)>0
     or position('JOURNAL_A_PRIVATE' in v_b::text)>0
     or position('BONUS_OPTION_A' in v_b::text)>0
     or position('REACTION_FOR_A' in v_b::text)>0 then
    raise exception 'PLAYER_B_VISIBILITY_LEAK';
  end if;
  if position('PLAYER_B_CHARACTER_SECRET' in v_b::text)=0
     or position('PLAYER_B_PERSONAL_QUEST' in v_b::text)=0
     or position('PLAYER_B_PRIVATE_MESSAGE' in v_b::text)=0
     or position('ATLAS_B_PRIVATE' in v_b::text)=0
     or position('JOURNAL_B_PRIVATE' in v_b::text)=0
     or position('BONUS_OPTION_B' in v_b::text)=0
     or position('REACTION_FOR_A' in v_b::text)>0 then
    raise exception 'PLAYER_B_EXPECTED_CONTENT_MISSING';
  end if;
  perform public.s02_journal(code,invite,msg_b::text);
  perform pg_temp.fails(format('select public.s02_journal(%L,%L,%L)',code,invite,msg_a::text));

  -- Rotate the reaction window to B and verify it does not leak to A.
  update public.dnd_rooms
     set gm_memory=jsonb_set(gm_memory,'{combat,reactionWindow}',
       jsonb_build_object('playerId',pb::text,'trigger','REACTION_FOR_B',
         'options',jsonb_build_array(jsonb_build_object('id','reaction-b','label','REACTION_FOR_B'))))
   where id=room_id;
  perform set_config('request.jwt.claim.sub',ua::text,true);
  v_a_again:=public.s02_snapshot(code,invite);
  if position('REACTION_FOR_B' in v_a_again::text)>0 then
    raise exception 'PLAYER_A_CAN_READ_PLAYER_B_REACTION';
  end if;
  if position('REACTION_FOR_A' in v_a_again::text)>0 then
    raise exception 'PLAYER_A_STALE_REACTION_WINDOW';
  end if;
  perform set_config('request.jwt.claim.sub',ub::text,true);
  v_b_again:=public.s02_snapshot(code,invite);
  if position('REACTION_FOR_B' in v_b_again::text)=0 then
    raise exception 'PLAYER_B_CANNOT_READ_OWN_REACTION';
  end if;

  -- Outsiders cannot call the member snapshot or archive wrapper.
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform pg_temp.fails(format('select public.s02_snapshot(%L,%L)',code,invite));
  perform pg_temp.fails(format('select public.s02_journal(%L,%L,%L)',code,invite,msg_public::text));

  -- A separate GM Auth session can still retrieve the complete room-facing snapshot.
  perform set_config('request.jwt.claim.sub',gm_user::text,true);
  v_gm:=public.s02_gm_snapshot(code,gm_key);
  if position('PLAYER_B_CHARACTER_SECRET' in v_gm::text)=0
     or position('RAW_WORLD_STATE_SECRET' in v_gm::text)=0 then
    raise exception 'GM_SNAPSHOT_LOST_FULL_ROOM_DATA';
  end if;

  -- GM-only publication inventory lists hidden Atlas and Journal records without
  -- returning archived full-text. A wrong GM key must not list anything.
  v_control:=public.s02_gm_visibility_content(code,gm_key);
  if position('GM_PRIVATE_NOTE_SECRET' in v_control::text)=0
     or position('ATLAS_GM_SECRET' in v_control::text)=0
     or position('JOURNAL_SOURCELESS_SECRET' in v_control::text)=0
     or position('Player A' in v_control::text)=0
     or position(repeat('ARCHIVE_PARTY_FULL_TEXT_SENTINEL_',20) in v_control::text)>0 then
    raise exception 'GM_VISIBILITY_INVENTORY_INCOMPLETE_OR_OVEREXPOSED';
  end if;
  perform pg_temp.fails(format('select public.s02_gm_visibility_content(%L,%L)',code,'INVALID_GM_KEY'));

  -- The GM visibility control can publish Atlas to the party and a message to one owner.
  perform public.s02_set_content_visibility(code,gm_key,'atlas',atlas_hidden::text,'party',null);
  perform public.s02_set_content_visibility(code,gm_key,'message',msg_private::text,'owner',pa);

  perform set_config('request.jwt.claim.sub',ua::text,true);
  v_a:=public.s02_snapshot(code,invite);
  if position('ATLAS_GM_SECRET' in v_a::text)=0
     or position('GM_PRIVATE_NOTE_SECRET' in v_a::text)=0 then
    raise exception 'GM_PUBLISH_OR_OWNER_MESSAGE_CONTROL_FAILED';
  end if;

  perform set_config('request.jwt.claim.sub',ub::text,true);
  v_b:=public.s02_snapshot(code,invite);
  if position('ATLAS_GM_SECRET' in v_b::text)=0
     or position('GM_PRIVATE_NOTE_SECRET' in v_b::text)>0 then
    raise exception 'OWNER_MESSAGE_VISIBILITY_LEAK';
  end if;
end $$;
rollback;
