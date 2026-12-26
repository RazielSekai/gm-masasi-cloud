-- S-02 weapon attack receipts for the V5 authoritative encounter.
-- The GM's latest narrative marker grants one player one roll with one approved,
-- equipped weapon. All stats and the weapon snapshot come from the current approved sheet.
BEGIN;

ALTER TABLE gm_s02.roll_requests
  DROP CONSTRAINT IF EXISTS roll_requests_request_kind_check;
ALTER TABLE gm_s02.roll_requests
  ADD CONSTRAINT roll_requests_request_kind_check
  CHECK (request_kind IN ('check','initiative','attack'));

CREATE OR REPLACE FUNCTION public.s02_roll_gm_weapon_attack_v1(
  p_code text,
  p_invite text,
  p_marker_index integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,public,gm_s02,gm_combat
AS $fn$
DECLARE
  v_room public.dnd_rooms%ROWTYPE;
  v_member uuid;
  v_message public.dnd_messages%ROWTYPE;
  v_binding gm_s02.bindings%ROWTYPE;
  v_encounter gm_combat.encounters%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_match text[];
  v_ordinality bigint;
  v_marker integer := -1;
  v_target_id text;
  v_weapon_id text;
  v_mode text;
  v_sheet jsonb;
  v_inventory jsonb;
  v_weapon jsonb;
  v_snapshot jsonb;
  v_properties jsonb;
  v_effects jsonb;
  v_ability text;
  v_score integer;
  v_modifier integer;
  v_level integer;
  v_proficiency integer;
  v_proficient boolean := false;
  v_weapon_name text;
  v_weapon_category text;
  v_weapon_kind text;
  v_damage_formula text;
  v_dice_match text[];
  v_dice_count integer;
  v_dice_sides integer;
  v_damage_dice_count integer;
  v_damage_flat integer;
  v_damage_type text;
  v_damage_magical boolean := false;
  v_ranged boolean;
  v_finesse boolean;
  v_magic_attack integer := 0;
  v_attack_bonus integer;
  v_natural_a integer;
  v_natural_b integer;
  v_natural integer;
  v_dice jsonb := '[]'::jsonb;
  v_damage_dice jsonb := '[]'::jsonb;
  v_damage_sum integer := 0;
  v_damage_total integer := 0;
  v_target_ac integer;
  v_hit boolean := false;
  v_critical boolean := false;
  v_action_id uuid;
  v_permit_id uuid;
  v_receipt_id uuid;
  v_request_result jsonb;
  v_output jsonb;
  v_message_text text;
  v_fighting_style text;
  v_item jsonb;
  v_item_snapshot jsonb;
  v_item_effects jsonb;
  v_item_category text;
  v_has_offhand boolean := false;
  v_action_used boolean;
  v_dueling boolean := false;
BEGIN
  IF p_marker_index IS NOT NULL AND p_marker_index<0 THEN
    RAISE EXCEPTION 'S02_ATTACK_MARKER_INDEX_INVALID';
  END IF;

  SELECT * INTO v_room
    FROM public.dnd_rooms
   WHERE room_code=upper(trim(p_code))
     AND invite_key=trim(p_invite)
   FOR SHARE;
  IF v_room.id IS NULL THEN RAISE EXCEPTION 'S02_ROOM_OR_INVITE_INVALID'; END IF;

  v_member:=gm_s02.member(v_room.id);
  SELECT * INTO v_message
    FROM public.dnd_messages
   WHERE room_id=v_room.id AND kind='gm'
   ORDER BY id DESC LIMIT 1
   FOR UPDATE;
  IF v_message.id IS NULL OR v_message.turn_no<>v_room.turn_no-1 THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_ATTACK_MARKER_REQUIRED';
  END IF;

  FOR v_match,v_ordinality IN
    SELECT captures,ordinality
      FROM regexp_matches(
        v_message.content,
        '\[\[SALDIRI_ISTEGI:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):((npc:[a-z0-9][a-z0-9_-]{1,78})|([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})):([^:\]]{1,110}):(normal|advantage|disadvantage)\]\]',
        'gi'
      ) WITH ORDINALITY AS x(captures,ordinality)
     ORDER BY ordinality
  LOOP
    IF v_match[1]::uuid<>v_member THEN CONTINUE; END IF;
    IF p_marker_index IS NOT NULL AND (v_ordinality-1)::integer<>p_marker_index THEN CONTINUE; END IF;
    v_marker:=(v_ordinality-1)::integer;
    v_target_id:=v_match[2];
    v_weapon_id:=v_match[5];
    v_mode:=lower(v_match[6]);
    EXIT;
  END LOOP;
  IF v_marker<0 THEN RAISE EXCEPTION 'S02_NO_VALID_GM_WEAPON_ATTACK_MARKER'; END IF;

  SELECT rpc_result INTO v_request_result
    FROM gm_s02.roll_requests
   WHERE room_id=v_room.id AND member_id=v_member
     AND gm_message_id=v_message.id AND request_kind='attack'
     AND marker_index=v_marker
   FOR UPDATE;
  IF FOUND THEN RETURN v_request_result; END IF;

  SELECT * INTO v_binding
    FROM gm_s02.bindings
   WHERE room_id=v_room.id AND member_id=v_member
   FOR UPDATE;
  IF NOT FOUND OR v_binding.approved_sheet IS NULL
     OR v_binding.approved_revision IS DISTINCT FROM v_binding.revision THEN
    RAISE EXCEPTION 'S02_CURRENT_GM_APPROVED_SHEET_REQUIRED';
  END IF;
  v_sheet:=v_binding.approved_sheet;
  IF jsonb_typeof(v_sheet->'abilityScores') IS DISTINCT FROM 'object'
     OR coalesce(v_sheet->>'level','') !~ '^[1-9][0-9]?$' THEN
    RAISE EXCEPTION 'S02_ATTACK_APPROVED_SHEET_INVALID';
  END IF;
  v_level:=(v_sheet->>'level')::integer;
  IF v_level NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'S02_ATTACK_LEVEL_INVALID'; END IF;

  SELECT * INTO v_encounter
    FROM gm_combat.encounters
   WHERE room_id=v_room.id AND status='active'
     AND initiative_state->>'status'='active'
   ORDER BY updated_at DESC LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ATTACK_ACTIVE_V5_ENCOUNTER_REQUIRED'; END IF;
  IF v_encounter.initiative_state->>'current_actor_id'<>v_member::text THEN
    RAISE EXCEPTION 'S02_ATTACK_NOT_PLAYERS_TURN';
  END IF;
  IF to_regclass('gm_combat.turn_economy') IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_TURN_ECONOMY_NOT_INSTALLED';
  END IF;
  EXECUTE 'SELECT action_used FROM gm_combat.turn_economy
    WHERE encounter_id=$1 AND room_id=$2 AND actor_id=$3 FOR UPDATE'
    INTO v_action_used
    USING v_encounter.encounter_id,v_room.id,v_member::text;
  IF v_action_used IS NULL THEN
    RAISE EXCEPTION 'S02_ATTACK_TURN_ECONOMY_NOT_INITIALIZED';
  END IF;
  IF v_action_used THEN
    RAISE EXCEPTION 'S02_ATTACK_ACTION_ALREADY_USED';
  END IF;

  SELECT * INTO v_attacker
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_member::text
   FOR UPDATE;
  IF NOT FOUND OR v_attacker.actor_type<>'player' THEN
    RAISE EXCEPTION 'S02_ATTACK_ACTOR_NOT_IN_ENCOUNTER';
  END IF;
  SELECT * INTO v_target
    FROM gm_combat.combatant_states
   WHERE room_id=v_room.id AND encounter_id=v_encounter.encounter_id
     AND actor_id=v_target_id
   FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'S02_ATTACK_TARGET_NOT_IN_ENCOUNTER'; END IF;
  IF v_target.actor_id=v_member::text OR v_target.hit_points<=0 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(coalesce(v_target.conditions,'[]'::jsonb)) condition(value)
     WHERE lower(coalesce(condition.value->>'condition_id',
       condition.value->>'conditionId',condition.value #>> '{}'))='unconscious'
  ) THEN
    RAISE EXCEPTION 'S02_ATTACK_TARGET_NOT_VALID';
  END IF;

  v_inventory:=coalesce(v_sheet->'inventoryState','{}'::jsonb);
  IF jsonb_typeof(v_inventory) IS DISTINCT FROM 'object'
     OR jsonb_typeof(v_inventory->'items') IS DISTINCT FROM 'array'
     OR (v_sheet ? 'weaponProficiencies' AND jsonb_typeof(v_sheet->'weaponProficiencies')<>'array')
     OR (v_sheet ? 'classWeaponProficiencies' AND jsonb_typeof(v_sheet->'classWeaponProficiencies')<>'array') THEN
    RAISE EXCEPTION 'S02_ATTACK_INVENTORY_SNAPSHOT_REQUIRED';
  END IF;
  SELECT wi.item INTO v_weapon
    FROM jsonb_array_elements(v_inventory->'items') AS wi(item)
   WHERE coalesce(wi.item->>'instanceId',wi.item->>'instance_id')=v_weapon_id
   LIMIT 1;
  IF v_weapon IS NULL OR coalesce((v_weapon->>'quantity')::integer,0)<1
     OR coalesce(v_weapon->>'equippedSlot','') NOT IN ('mainHand','rangedWeapon') THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_NOT_EQUIPPED';
  END IF;
  v_snapshot:=v_weapon->'snapshot';
  IF jsonb_typeof(v_snapshot) IS DISTINCT FROM 'object'
     OR v_snapshot->>'category'<>'weapon'
     OR (v_snapshot ? 'magical' AND jsonb_typeof(v_snapshot->'magical') IS DISTINCT FROM 'boolean') THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_SNAPSHOT_INVALID';
  END IF;
  v_damage_magical:=coalesce((v_snapshot->>'magical')::boolean,false);
  v_weapon_name:=left(coalesce(v_snapshot->>'name',v_weapon->>'name','Silah'),100);
  v_weapon_category:=lower(coalesce(v_snapshot->>'weaponCategory',''));
  v_weapon_kind:=coalesce(v_snapshot->>'weaponKindCode','');
  v_properties:=coalesce(v_snapshot->'properties','[]'::jsonb);
  IF jsonb_typeof(v_properties)<>'array' THEN RAISE EXCEPTION 'S02_ATTACK_WEAPON_PROPERTIES_INVALID'; END IF;
  v_ranged:=v_weapon->>'equippedSlot'='rangedWeapon'
    OR v_properties ? 'A'
    OR v_weapon_kind='R'
    OR lower(coalesce(v_snapshot->>'weaponCategory','')) IN ('ranged','menzilli');
  v_finesse:=v_properties ? 'F' OR v_properties ? 'finesse';
  v_ability:=CASE WHEN v_ranged THEN 'dex'
    WHEN v_finesse AND
      coalesce((v_sheet->'abilityScores'->>'dex')::integer,10)>
      coalesce((v_sheet->'abilityScores'->>'str')::integer,10) THEN 'dex'
    ELSE 'str' END;
  IF coalesce(v_sheet->'abilityScores'->>v_ability,'') !~ '^[0-9]{1,2}$' THEN
    RAISE EXCEPTION 'S02_ATTACK_ABILITY_SCORE_INVALID';
  END IF;
  v_score:=(v_sheet->'abilityScores'->>v_ability)::integer;
  IF v_score NOT BETWEEN 3 AND 30 THEN RAISE EXCEPTION 'S02_ATTACK_ABILITY_SCORE_INVALID'; END IF;
  v_modifier:=floor((v_score-10)::numeric/2)::integer;
  v_proficiency:=2+floor((v_level-1)::numeric/4)::integer;

  -- Canonical 2014 class weapon proficiencies plus explicit character grants.
  v_proficient:=EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'weaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  ) OR EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(coalesce(v_sheet->'classWeaponProficiencies','[]'::jsonb)) p(value)
     WHERE lower(p.value) IN ('all','tüm silahlar','tum silahlar')
        OR lower(p.value) LIKE '%'||lower(v_weapon_name)||'%'
        OR lower(p.value) LIKE '%'||lower(coalesce(v_snapshot->>'weaponSourceName',''))||'%'
  );
  IF NOT v_proficient THEN
    v_proficient:=CASE
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('fighter','savaşçı','savasci','barbarian','barbar','paladin','paladin','ranger','korucu')
        THEN v_weapon_category IN ('basit','simple','askeri','martial')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('bard','ozan','büyücü ozan')
        THEN v_weapon_category IN ('basit','simple')
          OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('cleric','rahip')
        THEN v_weapon_category IN ('basit','simple')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('druid','druid')
        THEN lower(v_weapon_name) IN ('sopa','club','hançer','dagger','dart','javelin','topuz','mace','asa','quarterstaff','scimitar','sickle','sling','mızrak','spear')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('monk','keşiş','kesiş')
        THEN (v_weapon_category IN ('basit','simple') AND coalesce(v_weapon_kind,'')<>'R')
          OR lower(v_weapon_name) IN ('kısa kılıç','shortsword')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('rogue','haydut')
        THEN v_weapon_category IN ('basit','simple')
          OR lower(v_weapon_name) IN ('el arbaleti','hand crossbow','uzun kılıç','longsword','rapier','kısa kılıç','shortsword')
      WHEN lower(coalesce(v_sheet->>'class','')) IN ('sorcerer','büyücü','warlock','büyücü büyücü','wizard','büyücü')
        THEN lower(v_weapon_name) IN ('hançer','dagger','dart','sapan','sling','asa','quarterstaff','hafif arbalet','light crossbow')
      ELSE false
    END;
  END IF;

  v_fighting_style:=lower(coalesce(v_sheet->>'fightingStyle',''));
  IF v_ranged AND (v_fighting_style LIKE '%archery%' OR v_fighting_style LIKE '%okçuluk%' OR v_fighting_style LIKE '%okculuk%') THEN
    v_magic_attack:=v_magic_attack+2;
  END IF;

  -- Bonuses on the weapon and currently equipped non-weapon items are read only
  -- from the GM-approved sheet snapshot. Unknown formulas fail closed.
  v_effects:=coalesce(v_snapshot->'effects','{}'::jsonb);
  IF coalesce(v_effects->>'attackBonus','') ~ '^-?[0-9]{1,3}$' THEN
    v_magic_attack:=v_magic_attack+(v_effects->>'attackBonus')::integer;
  END IF;
  v_effects:=coalesce(v_weapon->'appliedEffects','{}'::jsonb);
  IF coalesce(v_effects->>'attackBonus','') ~ '^-?[0-9]{1,3}$' THEN
    v_magic_attack:=v_magic_attack+(v_effects->>'attackBonus')::integer;
  END IF;
  FOR v_item IN SELECT value FROM jsonb_array_elements(v_inventory->'items')
  LOOP
    IF v_item->>'instanceId'=v_weapon_id THEN CONTINUE; END IF;
    IF coalesce(v_item->>'quantity','0') !~ '^[0-9]+$' OR (v_item->>'quantity')::integer<1
       OR coalesce(v_item->>'equippedSlot','')='' THEN CONTINUE; END IF;
    v_item_snapshot:=coalesce(v_item->'snapshot','{}'::jsonb);
    v_item_category:=coalesce(v_item_snapshot->>'category','');
    IF v_item_category='weapon' THEN CONTINUE; END IF;
    IF coalesce(v_item->>'attuned','false')='false'
       AND coalesce(v_item_snapshot->>'requiresAttunement','false')='true' THEN CONTINUE; END IF;
    v_item_effects:=coalesce(v_item_snapshot->'effects','{}'::jsonb)
      || coalesce(v_item->'appliedEffects','{}'::jsonb);
    IF coalesce(v_item_effects->>'attackBonus','') ~ '^-?[0-9]{1,3}$' THEN
      v_magic_attack:=v_magic_attack+(v_item_effects->>'attackBonus')::integer;
    END IF;
  END LOOP;

  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_inventory->'items') x(value)
      WHERE x.value->>'equippedSlot'='offHand' AND coalesce(x.value->>'quantity','0')~'^[0-9]+$'
        AND (x.value->>'quantity')::integer>0) THEN
    v_has_offhand:=true;
  END IF;
  v_dueling:=NOT v_ranged AND NOT v_has_offhand AND v_weapon->>'equippedSlot'='mainHand'
    AND (v_fighting_style LIKE '%dueling%' OR v_fighting_style LIKE '%düello%' OR v_fighting_style LIKE '%duello%');

  v_attack_bonus:=v_modifier+CASE WHEN v_proficient THEN v_proficiency ELSE 0 END+v_magic_attack;
  v_damage_flat:=v_modifier
    + CASE WHEN coalesce(v_weapon->'appliedEffects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_weapon->'appliedEffects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN coalesce(v_snapshot->'effects'->>'damageBonusFlat','') ~ '^-?[0-9]{1,3}$'
       THEN (v_snapshot->'effects'->>'damageBonusFlat')::integer ELSE 0 END
    + CASE WHEN v_dueling THEN 2 ELSE 0 END;
  IF v_weapon->>'equippedSlot'='offHand' THEN
    RAISE EXCEPTION 'S02_ATTACK_OFFHAND_REQUIRES_BONUS_ACTION_OWNER';
  END IF;
  v_damage_formula:=coalesce(v_snapshot->>'damage','');
  IF coalesce(v_weapon->>'twoHanded','false')='true'
     AND coalesce(v_snapshot->>'versatileDamage','')<>'' THEN
    v_damage_formula:=v_snapshot->>'versatileDamage';
  END IF;
  v_dice_match:=regexp_match(v_damage_formula,'^([1-9][0-9]?)d([2-9][0-9]*)$');
  IF v_dice_match IS NULL THEN RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED'; END IF;
  v_dice_count:=v_dice_match[1]::integer;
  v_dice_sides:=v_dice_match[2]::integer;
  IF v_dice_count>10 OR v_dice_sides NOT IN (4,6,8,10,12,20) THEN
    RAISE EXCEPTION 'S02_ATTACK_WEAPON_DAMAGE_FORMULA_UNSUPPORTED';
  END IF;

  v_damage_type:=lower(coalesce(v_snapshot->>'damageType',''));
  v_damage_type:=CASE v_damage_type
    WHEN 's' THEN 'slashing' WHEN 'kesici' THEN 'slashing'
    WHEN 'p' THEN 'piercing' WHEN 'delici' THEN 'piercing'
    WHEN 'b' THEN 'bludgeoning' WHEN 'ezici' THEN 'bludgeoning'
    ELSE v_damage_type END;
  IF v_damage_type NOT IN ('acid','bludgeoning','cold','fire','force','lightning',
    'necrotic','piercing','poison','psychic','radiant','slashing','thunder') THEN
    RAISE EXCEPTION 'S02_ATTACK_DAMAGE_TYPE_INVALID';
  END IF;

  v_natural_a:=1+floor(random()*20)::integer;
  v_natural_b:=CASE WHEN v_mode='normal' THEN NULL ELSE 1+floor(random()*20)::integer END;
  v_natural:=CASE v_mode WHEN 'advantage' THEN greatest(v_natural_a,v_natural_b)
    WHEN 'disadvantage' THEN least(v_natural_a,v_natural_b) ELSE v_natural_a END;
  v_dice:=CASE WHEN v_natural_b IS NULL THEN jsonb_build_array(v_natural_a)
    ELSE jsonb_build_array(v_natural_a,v_natural_b) END;
  v_target_ac:=v_target.armor_class;
  v_critical:=v_natural=20;
  v_hit:=v_natural=20 OR (v_natural<>1 AND v_natural+v_attack_bonus>=v_target_ac);
  IF v_hit THEN
    v_damage_dice_count:=v_dice_count*CASE WHEN v_critical THEN 2 ELSE 1 END;
    FOR v_ordinality IN 1..v_damage_dice_count LOOP
      v_natural_a:=1+floor(random()*v_dice_sides)::integer;
      v_damage_sum:=v_damage_sum+v_natural_a;
      v_damage_dice:=v_damage_dice||jsonb_build_array(v_natural_a);
    END LOOP;
    v_damage_total:=greatest(0,v_damage_sum+v_damage_flat);
  END IF;

  v_action_id:=gen_random_uuid();
  v_permit_id:=gen_random_uuid();
  INSERT INTO gm_s02.permits(
    id,room_id,member_id,action_id,turn_no,ability,skill,mode,
    expires_at,content_hash,sheet_revision
  ) VALUES (
    v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,v_ability,NULL,v_mode,
    now()+interval '5 minutes',
    encode(sha256(convert_to(v_message.id::text||'|'||v_marker::text||'|'||v_member::text||'|'||v_target_id||'|'||v_weapon_id,'UTF8')),'hex'),
    v_binding.revision
  );
  v_receipt_id:=gen_random_uuid();
  v_request_result:=jsonb_build_object(
    'receipt_id',v_receipt_id,'action_id',v_action_id,'permit_id',v_permit_id,
    'result',jsonb_build_object(
      'roll_kind','weapon_attack','request_kind','attack',
      'dice',v_dice,'natural',v_natural,'natural_20',v_critical,'natural_1',v_natural=1,
      'ability',v_ability,'ability_modifier',v_modifier,
      'proficiency_bonus',CASE WHEN v_proficient THEN v_proficiency ELSE 0 END,
      'proficient',v_proficient,'equipment_attack_bonus',v_magic_attack,
      'modifier',v_attack_bonus,'total',v_natural+v_attack_bonus,
      'target_actor_id',v_target_id,'target_ac',v_target_ac,'hit',v_hit,'critical',v_critical,
      'weapon_instance_id',v_weapon_id,'weapon_name',v_weapon_name,
      'damage_dice_formula',v_damage_formula,
      'damage_dice',v_damage_dice,'damage_dice_total',v_damage_sum,
      'damage_flat_bonus',v_damage_flat,'damage_type',v_damage_type,
      'damage_magical',v_damage_magical,
      'damage_total',v_damage_total,'damage_applied',false,
      'mode',v_mode,'encounter_id',v_encounter.encounter_id,
      'encounter_revision',v_encounter.revision,
      'sheet_revision',v_binding.revision
    )
  );
  INSERT INTO gm_s02.receipts(id,permit_id,room_id,member_id,action_id,turn_no,result,expires_at)
  VALUES(v_receipt_id,v_permit_id,v_room.id,v_member,v_action_id,v_room.turn_no,
    v_request_result->'result',now()+interval '1 year');
  UPDATE gm_s02.receipts SET consumed_at=now() WHERE id=v_receipt_id;
  v_message_text:=format('Saldırı · %s · D20 [%s] · %s%s = %s · Hedef AC %s · %s%s',
    v_weapon_name,array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_dice)),', '),
    CASE WHEN v_attack_bonus>=0 THEN '+' ELSE '−' END,abs(v_attack_bonus),
    v_natural+v_attack_bonus,v_target_ac,
    CASE WHEN v_hit THEN 'İSABET' ELSE 'ISKA' END,
    CASE WHEN v_hit THEN format(' · Hasar [%s] %s%s = %s %s',
      array_to_string(ARRAY(SELECT jsonb_array_elements_text(v_damage_dice)),', '),
      CASE WHEN v_damage_flat>=0 THEN '+' ELSE '−' END,abs(v_damage_flat),v_damage_total,v_damage_type)
      ELSE '' END
  );
  INSERT INTO public.dnd_messages(room_id,turn_no,player_id,kind,content,visibility)
  VALUES(v_room.id,v_room.turn_no,v_member,'roll',v_message_text,'party');
  v_output:=v_request_result||jsonb_build_object(
    'request_kind','attack','gm_message_id',v_message.id,'marker_index',v_marker,
    'roll_message',v_message_text
  );
  INSERT INTO gm_s02.roll_requests(room_id,member_id,gm_message_id,request_kind,marker_index,permit_id,rpc_result)
  VALUES(v_room.id,v_member,v_message.id,'attack',v_marker,v_permit_id,v_output);
  RETURN v_output;
END;
$fn$;

REVOKE ALL ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.s02_roll_gm_weapon_attack_v1(text,text,integer) TO authenticated;

COMMIT;
