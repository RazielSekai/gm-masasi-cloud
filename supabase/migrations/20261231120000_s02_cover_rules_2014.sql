-- D&D 5e 2014 cover: GM-authored map segments, server-owned cover calculation,
-- weapon/spell attack AC and Dexterity saving throw bonuses.
BEGIN;

CREATE OR REPLACE FUNCTION gm_scene.validate_cover_segments_2014(p_scene jsonb)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path=pg_catalog
AS $fn$
DECLARE
  v_width integer;
  v_height integer;
  v_segments jsonb;
  v_segment jsonb;
  v_seen integer:=0;
  v_x1 numeric;
  v_y1 numeric;
  v_x2 numeric;
  v_y2 numeric;
BEGIN
  -- Legacy scenes have no cover metadata. Preserve their prior attack/save
  -- behavior and require map dimensions only when GM-authored cover exists.
  v_segments:=p_scene #> '{geometry,coverSegments}';
  IF v_segments IS NULL THEN RETURN; END IF;

  IF jsonb_typeof(p_scene) IS DISTINCT FROM 'object'
     OR coalesce(p_scene->>'width','') !~ '^[0-9]{1,3}  IF jsonb_typeof(v_segments) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_segments)>200 THEN
    RAISE EXCEPTION 'S02_COVER_SEGMENTS_INVALID';
  END IF;

  FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
    v_seen:=v_seen+1;
    IF jsonb_typeof(v_segment) IS DISTINCT FROM 'object'
       OR NOT (v_segment ?& ARRAY['x1','y1','x2','y2','level'])
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(v_segment) AS field(key)
          WHERE field.key NOT IN ('x1','y1','x2','y2','level')
       )
       OR jsonb_typeof(v_segment->'x1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'x2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'level') IS DISTINCT FROM 'string'
       OR v_segment->>'level' NOT IN ('half','three_quarters','total') THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_INVALID';
    END IF;
    v_x1:=(v_segment->>'x1')::numeric;
    v_y1:=(v_segment->>'y1')::numeric;
    v_x2:=(v_segment->>'x2')::numeric;
    v_y2:=(v_segment->>'y2')::numeric;
    IF v_x1<0 OR v_x1>v_width OR v_x2<0 OR v_x2>v_width
       OR v_y1<0 OR v_y1>v_height OR v_y2<0 OR v_y2>v_height
       OR (v_x1=v_x2 AND v_y1=v_y2) THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_BOUNDS_INVALID';
    END IF;
  END LOOP;
END;
$fn$;
ALTER FUNCTION gm_scene.validate_cover_segments_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_cover_segments_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.cover_between_actors_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text,p_target_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_segments jsonb;
  v_segment jsonb;
  v_attacker_size integer;
  v_target_size integer;
  v_from_x double precision;
  v_from_y double precision;
  v_to_x double precision;
  v_to_y double precision;
  v_source_x double precision;
  v_source_y double precision;
  v_sample_x double precision;
  v_sample_y double precision;
  v_sx integer;
  v_sy integer;
  v_dx double precision;
  v_dy double precision;
  v_sdx double precision;
  v_sdy double precision;
  v_denom double precision;
  v_t double precision;
  v_u double precision;
  v_ray_level integer;
  v_level integer;
  v_half_count integer:=0;
  v_three_quarters_count integer:=0;
  v_total_count integer:=0;
  v_samples integer:=0;
  v_cover_level text:='none';
  v_ac_bonus integer:=0;
  v_dex_bonus integer:=0;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(p_attacker_actor_id,'') IS NULL
     OR nullif(p_target_actor_id,'') IS NULL
     OR p_attacker_actor_id=p_target_actor_id THEN
    RAISE EXCEPTION 'S02_COVER_INPUT_INVALID';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object(
      'status','no_scene','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0
    );
  END IF;

  -- Existing map scenes without an explicit cover layer keep the old
  -- combat behavior and do not need cover-only dimensions or token bindings.
  v_segments:=v_scene.scene_json #> '{geometry,coverSegments}';
  IF v_segments IS NULL THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0,'half_samples',0,'three_quarters_samples',0,'total_samples',0
    );
  END IF;
  PERFORM gm_scene.validate_cover_segments_2014(v_scene.scene_json);
  IF jsonb_array_length(v_segments)=0 THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',9,'half_samples',0,'three_quarters_samples',0,'total_samples',0
    );
  END IF;

  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_actor_id;
  IF v_attacker.actor_id IS NULL OR v_target.actor_id IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_COMBATANT_NOT_FOUND';
  END IF;

  SELECT entity.value INTO v_attacker_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_attacker_actor_id;
  SELECT entity.value INTO v_target_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_target_actor_id;
  IF v_attacker_token IS NULL OR v_target_token IS NULL
     OR coalesce(v_attacker_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$' THEN
    RAISE EXCEPTION 'S02_COVER_TOKEN_BINDING_REQUIRED';
  END IF;

  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_attacker.actor_type,v_attacker.sheet_snapshot
  );
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_target.actor_type,v_target.sheet_snapshot
  );
  IF v_attacker_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_CREATURE_SIZE_UNKNOWN';
  END IF;

  v_from_x:=(v_attacker_token->>'x')::double precision;
  v_from_y:=(v_attacker_token->>'y')::double precision;
  v_to_x:=(v_target_token->>'x')::double precision;
  v_to_y:=(v_target_token->>'y')::double precision;
  v_source_x:=v_from_x+(v_attacker_size/2.0);
  v_source_y:=v_from_y+(v_attacker_size/2.0);

  -- Nine deterministic rays sample the target footprint. Cover from multiple
  -- segments never stacks; each sample keeps only the strongest intersecting level.
  FOR v_sx IN 0..2 LOOP
    FOR v_sy IN 0..2 LOOP
      v_samples:=v_samples+1;
      v_sample_x:=v_to_x+((v_sx+0.5)*v_target_size/3.0);
      v_sample_y:=v_to_y+((v_sy+0.5)*v_target_size/3.0);
      v_dx:=v_sample_x-v_source_x;
      v_dy:=v_sample_y-v_source_y;
      v_ray_level:=0;

      FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
        v_level:=CASE v_segment->>'level'
          WHEN 'half' THEN 1 WHEN 'three_quarters' THEN 2 WHEN 'total' THEN 3 ELSE 0 END;
        v_sdx:=(v_segment->>'x2')::double precision-(v_segment->>'x1')::double precision;
        v_sdy:=(v_segment->>'y2')::double precision-(v_segment->>'y1')::double precision;
        v_denom:=v_dx*v_sdy-v_dy*v_sdx;
        IF abs(v_denom)>0.0000001 THEN
          v_t:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_sdy
            -((v_segment->>'y1')::double precision-v_source_y)*v_sdx
          )/v_denom;
          v_u:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_dy
            -((v_segment->>'y1')::double precision-v_source_y)*v_dx
          )/v_denom;
          IF v_t>0.000001 AND v_t<0.999999 AND v_u>=-0.000001 AND v_u<=1.000001 THEN
            v_ray_level:=greatest(v_ray_level,v_level);
          END IF;
        END IF;
      END LOOP;

      IF v_ray_level>=1 THEN v_half_count:=v_half_count+1; END IF;
      IF v_ray_level>=2 THEN v_three_quarters_count:=v_three_quarters_count+1; END IF;
      IF v_ray_level=3 THEN v_total_count:=v_total_count+1; END IF;
    END LOOP;
  END LOOP;

  IF v_total_count=9 THEN
    v_cover_level:='total';
  ELSIF v_three_quarters_count>=7 THEN
    v_cover_level:='three_quarters';
    v_ac_bonus:=5;v_dex_bonus:=5;
  ELSIF v_half_count>=5 THEN
    v_cover_level:='half';
    v_ac_bonus:=2;v_dex_bonus:=2;
  END IF;

  RETURN jsonb_build_object(
    'status','ok','cover_level',v_cover_level,
    'ac_bonus',v_ac_bonus,'dex_save_bonus',v_dex_bonus,
    'sample_count',v_samples,'half_samples',v_half_count,
    'three_quarters_samples',v_three_quarters_count,'total_samples',v_total_count
  );
END;
$fn$;
ALTER FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_scene_cover_validator$
DECLARE
  v_definition text;
  v_old text:=E'  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);\n';
  v_new text:=v_old||E'  PERFORM gm_scene.validate_cover_segments_2014(p_scene);\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)'::regprocedure
  ),E'\\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_SAVE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_scene_cover_validator$;

DO $patch_weapon_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  v_new:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
    ||E'      ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
    ||E'      ''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_weapon_attack_cover$;

DO $patch_spell_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    v_old:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,\n';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_COVER_SPELL_RECEIPT_ANCHOR_MISSING';
    END IF;
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,\n';
  ELSE
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,''critical'',v_critical,\n';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_attack_cover$;

DO $patch_spell_save_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_save_bonus integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_caster_member_id::text,v_member::text);\n'
    ||E'  IF v_save_ability=''dex'' THEN\n'
    ||E'    v_save_bonus:=v_save_bonus+coalesce((v_cover->>''dex_save_bonus'')::integer,0);\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RULE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n';
  v_new:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n'
    ||E'    ''cover_level'',v_cover->>''cover_level'',''cover_dex_save_bonus'',coalesce((v_cover->>''dex_save_bonus'')::integer,0),\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_save_cover$;

-- Verify final owner bindings, not merely helper existence.
DO $verify_cover_owners$
DECLARE
  v_weapon text:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_spell text:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  v_save text:=pg_get_functiondef('public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure);
BEGIN
  IF position('cover_between_actors_2014' IN v_weapon)=0
     OR position('S02_ATTACK_TARGET_TOTAL_COVER' IN v_weapon)=0
     OR position('cover_between_actors_2014' IN v_spell)=0
     OR position('S02_SPELL_ATTACK_TARGET_TOTAL_COVER' IN v_spell)=0
     OR position('cover_between_actors_2014' IN v_save)=0
     OR position('cover_dex_save_bonus' IN v_save)=0 THEN
    RAISE EXCEPTION 'S02_COVER_OWNER_REBIND_VERIFICATION_FAILED';
  END IF;
END;
$verify_cover_owners$;

COMMIT;

     OR coalesce(p_scene->>'height','') !~ '^[0-9]{1,3}  IF jsonb_typeof(v_segments) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_segments)>200 THEN
    RAISE EXCEPTION 'S02_COVER_SEGMENTS_INVALID';
  END IF;

  FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
    v_seen:=v_seen+1;
    IF jsonb_typeof(v_segment) IS DISTINCT FROM 'object'
       OR NOT (v_segment ?& ARRAY['x1','y1','x2','y2','level'])
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(v_segment) AS field(key)
          WHERE field.key NOT IN ('x1','y1','x2','y2','level')
       )
       OR jsonb_typeof(v_segment->'x1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'x2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'level') IS DISTINCT FROM 'string'
       OR v_segment->>'level' NOT IN ('half','three_quarters','total') THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_INVALID';
    END IF;
    v_x1:=(v_segment->>'x1')::numeric;
    v_y1:=(v_segment->>'y1')::numeric;
    v_x2:=(v_segment->>'x2')::numeric;
    v_y2:=(v_segment->>'y2')::numeric;
    IF v_x1<0 OR v_x1>v_width OR v_x2<0 OR v_x2>v_width
       OR v_y1<0 OR v_y1>v_height OR v_y2<0 OR v_y2>v_height
       OR (v_x1=v_x2 AND v_y1=v_y2) THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_BOUNDS_INVALID';
    END IF;
  END LOOP;
END;
$fn$;
ALTER FUNCTION gm_scene.validate_cover_segments_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_cover_segments_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.cover_between_actors_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text,p_target_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_segments jsonb;
  v_segment jsonb;
  v_attacker_size integer;
  v_target_size integer;
  v_from_x double precision;
  v_from_y double precision;
  v_to_x double precision;
  v_to_y double precision;
  v_source_x double precision;
  v_source_y double precision;
  v_sample_x double precision;
  v_sample_y double precision;
  v_sx integer;
  v_sy integer;
  v_dx double precision;
  v_dy double precision;
  v_sdx double precision;
  v_sdy double precision;
  v_denom double precision;
  v_t double precision;
  v_u double precision;
  v_ray_level integer;
  v_level integer;
  v_half_count integer:=0;
  v_three_quarters_count integer:=0;
  v_total_count integer:=0;
  v_samples integer:=0;
  v_cover_level text:='none';
  v_ac_bonus integer:=0;
  v_dex_bonus integer:=0;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(p_attacker_actor_id,'') IS NULL
     OR nullif(p_target_actor_id,'') IS NULL
     OR p_attacker_actor_id=p_target_actor_id THEN
    RAISE EXCEPTION 'S02_COVER_INPUT_INVALID';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object(
      'status','no_scene','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0
    );
  END IF;

  PERFORM gm_scene.validate_cover_segments_2014(v_scene.scene_json);
  v_segments:=coalesce(v_scene.scene_json #> '{geometry,coverSegments}','[]'::jsonb);
  IF jsonb_array_length(v_segments)=0 THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',9,'half_samples',0,'three_quarters_samples',0,'total_samples',0
    );
  END IF;

  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_actor_id;
  IF v_attacker.actor_id IS NULL OR v_target.actor_id IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_COMBATANT_NOT_FOUND';
  END IF;

  SELECT entity.value INTO v_attacker_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_attacker_actor_id;
  SELECT entity.value INTO v_target_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_target_actor_id;
  IF v_attacker_token IS NULL OR v_target_token IS NULL
     OR coalesce(v_attacker_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$' THEN
    RAISE EXCEPTION 'S02_COVER_TOKEN_BINDING_REQUIRED';
  END IF;

  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_attacker.actor_type,v_attacker.sheet_snapshot
  );
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_target.actor_type,v_target.sheet_snapshot
  );
  IF v_attacker_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_CREATURE_SIZE_UNKNOWN';
  END IF;

  v_from_x:=(v_attacker_token->>'x')::double precision;
  v_from_y:=(v_attacker_token->>'y')::double precision;
  v_to_x:=(v_target_token->>'x')::double precision;
  v_to_y:=(v_target_token->>'y')::double precision;
  v_source_x:=v_from_x+(v_attacker_size/2.0);
  v_source_y:=v_from_y+(v_attacker_size/2.0);

  -- Nine deterministic rays sample the target footprint. Cover from multiple
  -- segments never stacks; each sample keeps only the strongest intersecting level.
  FOR v_sx IN 0..2 LOOP
    FOR v_sy IN 0..2 LOOP
      v_samples:=v_samples+1;
      v_sample_x:=v_to_x+((v_sx+0.5)*v_target_size/3.0);
      v_sample_y:=v_to_y+((v_sy+0.5)*v_target_size/3.0);
      v_dx:=v_sample_x-v_source_x;
      v_dy:=v_sample_y-v_source_y;
      v_ray_level:=0;

      FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
        v_level:=CASE v_segment->>'level'
          WHEN 'half' THEN 1 WHEN 'three_quarters' THEN 2 WHEN 'total' THEN 3 ELSE 0 END;
        v_sdx:=(v_segment->>'x2')::double precision-(v_segment->>'x1')::double precision;
        v_sdy:=(v_segment->>'y2')::double precision-(v_segment->>'y1')::double precision;
        v_denom:=v_dx*v_sdy-v_dy*v_sdx;
        IF abs(v_denom)>0.0000001 THEN
          v_t:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_sdy
            -((v_segment->>'y1')::double precision-v_source_y)*v_sdx
          )/v_denom;
          v_u:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_dy
            -((v_segment->>'y1')::double precision-v_source_y)*v_dx
          )/v_denom;
          IF v_t>0.000001 AND v_t<0.999999 AND v_u>=-0.000001 AND v_u<=1.000001 THEN
            v_ray_level:=greatest(v_ray_level,v_level);
          END IF;
        END IF;
      END LOOP;

      IF v_ray_level>=1 THEN v_half_count:=v_half_count+1; END IF;
      IF v_ray_level>=2 THEN v_three_quarters_count:=v_three_quarters_count+1; END IF;
      IF v_ray_level=3 THEN v_total_count:=v_total_count+1; END IF;
    END LOOP;
  END LOOP;

  IF v_total_count=9 THEN
    v_cover_level:='total';
  ELSIF v_three_quarters_count>=7 THEN
    v_cover_level:='three_quarters';
    v_ac_bonus:=5;v_dex_bonus:=5;
  ELSIF v_half_count>=5 THEN
    v_cover_level:='half';
    v_ac_bonus:=2;v_dex_bonus:=2;
  END IF;

  RETURN jsonb_build_object(
    'status','ok','cover_level',v_cover_level,
    'ac_bonus',v_ac_bonus,'dex_save_bonus',v_dex_bonus,
    'sample_count',v_samples,'half_samples',v_half_count,
    'three_quarters_samples',v_three_quarters_count,'total_samples',v_total_count
  );
END;
$fn$;
ALTER FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_scene_cover_validator$
DECLARE
  v_definition text;
  v_old text:=E'  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);\n';
  v_new text:=v_old||E'  PERFORM gm_scene.validate_cover_segments_2014(p_scene);\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)'::regprocedure
  ),E'\\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_SAVE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_scene_cover_validator$;

DO $patch_weapon_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  v_new:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
    ||E'      ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
    ||E'      ''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_weapon_attack_cover$;

DO $patch_spell_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    v_old:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,\n';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_COVER_SPELL_RECEIPT_ANCHOR_MISSING';
    END IF;
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,\n';
  ELSE
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,''critical'',v_critical,\n';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_attack_cover$;

DO $patch_spell_save_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_save_bonus integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_caster_member_id::text,v_member::text);\n'
    ||E'  IF v_save_ability=''dex'' THEN\n'
    ||E'    v_save_bonus:=v_save_bonus+coalesce((v_cover->>''dex_save_bonus'')::integer,0);\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RULE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n';
  v_new:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n'
    ||E'    ''cover_level'',v_cover->>''cover_level'',''cover_dex_save_bonus'',coalesce((v_cover->>''dex_save_bonus'')::integer,0),\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_save_cover$;

-- Verify final owner bindings, not merely helper existence.
DO $verify_cover_owners$
DECLARE
  v_weapon text:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_spell text:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  v_save text:=pg_get_functiondef('public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure);
BEGIN
  IF position('cover_between_actors_2014' IN v_weapon)=0
     OR position('S02_ATTACK_TARGET_TOTAL_COVER' IN v_weapon)=0
     OR position('cover_between_actors_2014' IN v_spell)=0
     OR position('S02_SPELL_ATTACK_TARGET_TOTAL_COVER' IN v_spell)=0
     OR position('cover_between_actors_2014' IN v_save)=0
     OR position('cover_dex_save_bonus' IN v_save)=0 THEN
    RAISE EXCEPTION 'S02_COVER_OWNER_REBIND_VERIFICATION_FAILED';
  END IF;
END;
$verify_cover_owners$;

COMMIT;
 THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_INVALID';
  END IF;
  v_width:=(p_scene->>'width')::integer;
  v_height:=(p_scene->>'height')::integer;
  IF v_width NOT BETWEEN 24 AND 60 OR v_height NOT BETWEEN 18 AND 44 THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_INVALID';
  END IF;
  IF jsonb_typeof(v_segments) IS DISTINCT FROM 'array'
     OR jsonb_array_length(v_segments)>200 THEN
    RAISE EXCEPTION 'S02_COVER_SEGMENTS_INVALID';
  END IF;

  FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
    v_seen:=v_seen+1;
    IF jsonb_typeof(v_segment) IS DISTINCT FROM 'object'
       OR NOT (v_segment ?& ARRAY['x1','y1','x2','y2','level'])
       OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(v_segment) AS field(key)
          WHERE field.key NOT IN ('x1','y1','x2','y2','level')
       )
       OR jsonb_typeof(v_segment->'x1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y1') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'x2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'y2') IS DISTINCT FROM 'number'
       OR jsonb_typeof(v_segment->'level') IS DISTINCT FROM 'string'
       OR v_segment->>'level' NOT IN ('half','three_quarters','total') THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_INVALID';
    END IF;
    v_x1:=(v_segment->>'x1')::numeric;
    v_y1:=(v_segment->>'y1')::numeric;
    v_x2:=(v_segment->>'x2')::numeric;
    v_y2:=(v_segment->>'y2')::numeric;
    IF v_x1<0 OR v_x1>v_width OR v_x2<0 OR v_x2>v_width
       OR v_y1<0 OR v_y1>v_height OR v_y2<0 OR v_y2>v_height
       OR (v_x1=v_x2 AND v_y1=v_y2) THEN
      RAISE EXCEPTION 'S02_COVER_SEGMENT_BOUNDS_INVALID';
    END IF;
  END LOOP;
END;
$fn$;
ALTER FUNCTION gm_scene.validate_cover_segments_2014(jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.validate_cover_segments_2014(jsonb)
  FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION gm_scene.cover_between_actors_2014(
  p_room_id uuid,p_encounter_id uuid,p_attacker_actor_id text,p_target_actor_id text
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path=pg_catalog,gm_scene,gm_combat,gm_s02
AS $fn$
DECLARE
  v_scene gm_scene.room_scenes%ROWTYPE;
  v_attacker gm_combat.combatant_states%ROWTYPE;
  v_target gm_combat.combatant_states%ROWTYPE;
  v_attacker_token jsonb;
  v_target_token jsonb;
  v_segments jsonb;
  v_segment jsonb;
  v_attacker_size integer;
  v_target_size integer;
  v_from_x double precision;
  v_from_y double precision;
  v_to_x double precision;
  v_to_y double precision;
  v_source_x double precision;
  v_source_y double precision;
  v_sample_x double precision;
  v_sample_y double precision;
  v_sx integer;
  v_sy integer;
  v_dx double precision;
  v_dy double precision;
  v_sdx double precision;
  v_sdy double precision;
  v_denom double precision;
  v_t double precision;
  v_u double precision;
  v_ray_level integer;
  v_level integer;
  v_half_count integer:=0;
  v_three_quarters_count integer:=0;
  v_total_count integer:=0;
  v_samples integer:=0;
  v_cover_level text:='none';
  v_ac_bonus integer:=0;
  v_dex_bonus integer:=0;
BEGIN
  IF p_room_id IS NULL OR p_encounter_id IS NULL
     OR nullif(p_attacker_actor_id,'') IS NULL
     OR nullif(p_target_actor_id,'') IS NULL
     OR p_attacker_actor_id=p_target_actor_id THEN
    RAISE EXCEPTION 'S02_COVER_INPUT_INVALID';
  END IF;

  SELECT * INTO v_scene
    FROM gm_scene.room_scenes
   WHERE room_id=p_room_id;
  IF NOT FOUND
     OR v_scene.scene_json #>> '{settings,grid}' IS DISTINCT FROM 'true'
     OR v_scene.scene_json #>> '{meta,combatEncounterId}' IS DISTINCT FROM p_encounter_id::text THEN
    RETURN jsonb_build_object(
      'status','no_scene','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0
    );
  END IF;

  PERFORM gm_scene.validate_cover_segments_2014(v_scene.scene_json);
  v_segments:=coalesce(v_scene.scene_json #> '{geometry,coverSegments}','[]'::jsonb);
  IF jsonb_array_length(v_segments)=0 THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',9,'half_samples',0,'three_quarters_samples',0,'total_samples',0
    );
  END IF;

  SELECT * INTO v_attacker FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_attacker_actor_id;
  SELECT * INTO v_target FROM gm_combat.combatant_states
   WHERE room_id=p_room_id AND encounter_id=p_encounter_id
     AND actor_id=p_target_actor_id;
  IF v_attacker.actor_id IS NULL OR v_target.actor_id IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_COMBATANT_NOT_FOUND';
  END IF;

  SELECT entity.value INTO v_attacker_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_attacker_actor_id;
  SELECT entity.value INTO v_target_token
    FROM jsonb_array_elements(coalesce(v_scene.scene_json->'entities','[]'::jsonb)) entity(value)
   WHERE entity.value->>'actorId'=p_target_actor_id;
  IF v_attacker_token IS NULL OR v_target_token IS NULL
     OR coalesce(v_attacker_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_attacker_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'x','') !~ '^[0-9]+([.][0-9]+)?$'
     OR coalesce(v_target_token->>'y','') !~ '^[0-9]+([.][0-9]+)?$' THEN
    RAISE EXCEPTION 'S02_COVER_TOKEN_BINDING_REQUIRED';
  END IF;

  v_attacker_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_attacker.actor_type,v_attacker.sheet_snapshot
  );
  v_target_size:=gm_s02.scene_grid_footprint_cells_2014(
    v_target.actor_type,v_target.sheet_snapshot
  );
  IF v_attacker_size IS NULL OR v_target_size IS NULL THEN
    RAISE EXCEPTION 'S02_COVER_CREATURE_SIZE_UNKNOWN';
  END IF;

  v_from_x:=(v_attacker_token->>'x')::double precision;
  v_from_y:=(v_attacker_token->>'y')::double precision;
  v_to_x:=(v_target_token->>'x')::double precision;
  v_to_y:=(v_target_token->>'y')::double precision;
  v_source_x:=v_from_x+(v_attacker_size/2.0);
  v_source_y:=v_from_y+(v_attacker_size/2.0);

  -- Nine deterministic rays sample the target footprint. Cover from multiple
  -- segments never stacks; each sample keeps only the strongest intersecting level.
  FOR v_sx IN 0..2 LOOP
    FOR v_sy IN 0..2 LOOP
      v_samples:=v_samples+1;
      v_sample_x:=v_to_x+((v_sx+0.5)*v_target_size/3.0);
      v_sample_y:=v_to_y+((v_sy+0.5)*v_target_size/3.0);
      v_dx:=v_sample_x-v_source_x;
      v_dy:=v_sample_y-v_source_y;
      v_ray_level:=0;

      FOR v_segment IN SELECT value FROM jsonb_array_elements(v_segments) AS segment(value) LOOP
        v_level:=CASE v_segment->>'level'
          WHEN 'half' THEN 1 WHEN 'three_quarters' THEN 2 WHEN 'total' THEN 3 ELSE 0 END;
        v_sdx:=(v_segment->>'x2')::double precision-(v_segment->>'x1')::double precision;
        v_sdy:=(v_segment->>'y2')::double precision-(v_segment->>'y1')::double precision;
        v_denom:=v_dx*v_sdy-v_dy*v_sdx;
        IF abs(v_denom)>0.0000001 THEN
          v_t:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_sdy
            -((v_segment->>'y1')::double precision-v_source_y)*v_sdx
          )/v_denom;
          v_u:=(
            ((v_segment->>'x1')::double precision-v_source_x)*v_dy
            -((v_segment->>'y1')::double precision-v_source_y)*v_dx
          )/v_denom;
          IF v_t>0.000001 AND v_t<0.999999 AND v_u>=-0.000001 AND v_u<=1.000001 THEN
            v_ray_level:=greatest(v_ray_level,v_level);
          END IF;
        END IF;
      END LOOP;

      IF v_ray_level>=1 THEN v_half_count:=v_half_count+1; END IF;
      IF v_ray_level>=2 THEN v_three_quarters_count:=v_three_quarters_count+1; END IF;
      IF v_ray_level=3 THEN v_total_count:=v_total_count+1; END IF;
    END LOOP;
  END LOOP;

  IF v_total_count=9 THEN
    v_cover_level:='total';
  ELSIF v_three_quarters_count>=7 THEN
    v_cover_level:='three_quarters';
    v_ac_bonus:=5;v_dex_bonus:=5;
  ELSIF v_half_count>=5 THEN
    v_cover_level:='half';
    v_ac_bonus:=2;v_dex_bonus:=2;
  END IF;

  RETURN jsonb_build_object(
    'status','ok','cover_level',v_cover_level,
    'ac_bonus',v_ac_bonus,'dex_save_bonus',v_dex_bonus,
    'sample_count',v_samples,'half_samples',v_half_count,
    'three_quarters_samples',v_three_quarters_count,'total_samples',v_total_count
  );
END;
$fn$;
ALTER FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

DO $patch_scene_cover_validator$
DECLARE
  v_definition text;
  v_old text:=E'  PERFORM gm_scene.validate_movement_terrain_2014(p_scene);\n';
  v_new text:=v_old||E'  PERFORM gm_scene.validate_cover_segments_2014(p_scene);\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_scene_save_v1(text,text,text,uuid,bigint,jsonb)'::regprocedure
  ),E'\\r','');
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SCENE_SAVE_ANCHOR_MISSING';
  END IF;
  EXECUTE replace(v_definition,v_old,v_new);
END;
$patch_scene_cover_validator$;

DO $patch_weapon_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  v_new:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
    ||E'      ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
    ||E'      ''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_WEAPON_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_weapon_attack_cover$;

DO $patch_spell_attack_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_target_ac integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  v_target_ac:=v_target.armor_class;\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_member::text,v_target_id);\n'
    ||E'  IF v_cover->>''cover_level''=''total'' THEN RAISE EXCEPTION ''S02_SPELL_ATTACK_TARGET_TOTAL_COVER''; END IF;\n'
    ||E'  v_target_ac:=v_target.armor_class+coalesce((v_cover->>''ac_bonus'')::integer,0);\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SPELL_AC_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'      ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,''critical'',v_critical,\n';
  IF position(v_old IN v_definition)=0 THEN
    v_old:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''hit'',v_hit,\n';
    IF position(v_old IN v_definition)=0 THEN
      RAISE EXCEPTION 'S02_COVER_SPELL_RECEIPT_ANCHOR_MISSING';
    END IF;
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,\n';
  ELSE
    v_new:=E'       ''target_actor_id'',v_target_id,''target_ac'',v_target_ac,''base_target_ac'',v_target.armor_class,\n'
      ||E'       ''cover_level'',v_cover->>''cover_level'',''cover_ac_bonus'',coalesce((v_cover->>''ac_bonus'')::integer,0),\n'
      ||E'       ''hit'',v_hit,''critical'',v_critical,\n';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_attack_cover$;

DO $patch_spell_save_cover$
DECLARE
  v_definition text;
  v_old text;
  v_new text;
  v_decl text:=E'  v_save_bonus integer;\n';
  v_decl_new text:=v_decl||E'  v_cover jsonb;\n';
BEGIN
  v_definition:=replace(pg_get_functiondef(
    'public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure
  ),E'\\r','');
  IF position(v_decl IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_DECL_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_decl,v_decl_new);
  v_old:=E'  -- Restrained DEX saves have disadvantage; petrified STR/DEX saves have advantage.\n';
  v_new:=E'  v_cover:=gm_scene.cover_between_actors_2014(v_room.id,v_encounter.encounter_id,v_caster_member_id::text,v_member::text);\n'
    ||E'  IF v_save_ability=''dex'' THEN\n'
    ||E'    v_save_bonus:=v_save_bonus+coalesce((v_cover->>''dex_save_bonus'')::integer,0);\n'
    ||E'  END IF;\n'
    ||v_old;
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RULE_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  v_old:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n';
  v_new:=E'    ''saving_throw_bonus'',v_save_bonus,''total'',v_total,''success'',v_success,\n'
    ||E'    ''cover_level'',v_cover->>''cover_level'',''cover_dex_save_bonus'',coalesce((v_cover->>''dex_save_bonus'')::integer,0),\n';
  IF position(v_old IN v_definition)=0 THEN
    RAISE EXCEPTION 'S02_COVER_SAVE_RECEIPT_ANCHOR_MISSING';
  END IF;
  v_definition:=replace(v_definition,v_old,v_new);
  EXECUTE v_definition;
END;
$patch_spell_save_cover$;

-- Verify final owner bindings, not merely helper existence.
DO $verify_cover_owners$
DECLARE
  v_weapon text:=pg_get_functiondef('public.s02_roll_gm_weapon_attack_v1(text,text,integer)'::regprocedure);
  v_spell text:=pg_get_functiondef('public.s02_roll_gm_spell_attack_v1(text,text,integer)'::regprocedure);
  v_save text:=pg_get_functiondef('public.s02_roll_gm_spell_save_v1(text,text,integer)'::regprocedure);
BEGIN
  IF position('cover_between_actors_2014' IN v_weapon)=0
     OR position('S02_ATTACK_TARGET_TOTAL_COVER' IN v_weapon)=0
     OR position('cover_between_actors_2014' IN v_spell)=0
     OR position('S02_SPELL_ATTACK_TARGET_TOTAL_COVER' IN v_spell)=0
     OR position('cover_between_actors_2014' IN v_save)=0
     OR position('cover_dex_save_bonus' IN v_save)=0 THEN
    RAISE EXCEPTION 'S02_COVER_OWNER_REBIND_VERIFICATION_FAILED';
  END IF;
END;
$verify_cover_owners$;

COMMIT;
