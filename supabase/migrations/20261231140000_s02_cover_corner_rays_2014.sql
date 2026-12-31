-- D&D 5e 2014 DMG grid cover: attacker-space corners to one target-square's four corners.
-- Each GM-authored segment is one non-stacking obstruction and its level caps that obstruction's cover degree.
BEGIN;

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
  v_target_square_x double precision;
  v_target_square_y double precision;
  v_target_corner_x double precision;
  v_target_corner_y double precision;
  v_dx double precision;
  v_dy double precision;
  v_sx double precision;
  v_sy double precision;
  v_sdx double precision;
  v_sdy double precision;
  v_denom double precision;
  v_t double precision;
  v_u double precision;
  v_t1 double precision;
  v_t2 double precision;
  v_cross double precision;
  v_intersects boolean;
  v_segment_blocked_lines integer;
  v_segment_cap integer;
  v_segment_grid_level integer;
  v_segment_cover_level integer;
  v_candidate_level integer;
  v_candidate_blocked_lines integer;
  v_candidate_segment_level text;
  v_best_level integer:=4;
  v_best_blocked_lines integer:=4;
  v_best_segment_level text:='none';
  v_best_source_x double precision;
  v_best_source_y double precision;
  v_best_target_square_x double precision;
  v_best_target_square_y double precision;
  v_attacker_corner_index integer;
  v_target_cell_x integer;
  v_target_cell_y integer;
  v_target_corner_index integer;
  v_candidate_count integer:=0;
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
      'sample_count',0,'ray_count',0,'candidate_count',0
    );
  END IF;

  -- Legacy scenes without cover metadata retain the existing combat behavior.
  v_segments:=v_scene.scene_json #> '{geometry,coverSegments}';
  IF v_segments IS NULL THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0,'ray_count',0,'candidate_count',0
    );
  END IF;
  PERFORM gm_scene.validate_cover_segments_2014(v_scene.scene_json);
  IF jsonb_array_length(v_segments)=0 THEN
    RETURN jsonb_build_object(
      'status','ok','cover_level','none','ac_bonus',0,'dex_save_bonus',0,
      'sample_count',0,'ray_count',0,'candidate_count',0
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

  -- The attacker may originate the attack from any outer corner of its space.
  -- The attacker may also choose any one 5-foot square occupied by the target.
  -- The least-covered valid corner/square pair is the available firing lane.
  FOR v_attacker_corner_index IN 0..3 LOOP
    CASE v_attacker_corner_index
      WHEN 0 THEN v_source_x:=v_from_x;                 v_source_y:=v_from_y;
      WHEN 1 THEN v_source_x:=v_from_x+v_attacker_size; v_source_y:=v_from_y;
      WHEN 2 THEN v_source_x:=v_from_x;                 v_source_y:=v_from_y+v_attacker_size;
      ELSE        v_source_x:=v_from_x+v_attacker_size; v_source_y:=v_from_y+v_attacker_size;
    END CASE;

    FOR v_target_cell_x IN 0..(v_target_size-1) LOOP
      FOR v_target_cell_y IN 0..(v_target_size-1) LOOP
        v_candidate_count:=v_candidate_count+1;
        v_target_square_x:=v_to_x+v_target_cell_x;
        v_target_square_y:=v_to_y+v_target_cell_y;
        v_candidate_level:=0;
        v_candidate_blocked_lines:=0;
        v_candidate_segment_level:='none';

        -- Each segment is evaluated independently; different cover sources do not stack.
        FOR v_segment IN
          SELECT value FROM jsonb_array_elements(v_segments) AS segment(value)
        LOOP
          v_segment_blocked_lines:=0;
          FOR v_target_corner_index IN 0..3 LOOP
            CASE v_target_corner_index
              WHEN 0 THEN v_target_corner_x:=v_target_square_x;     v_target_corner_y:=v_target_square_y;
              WHEN 1 THEN v_target_corner_x:=v_target_square_x+1;   v_target_corner_y:=v_target_square_y;
              WHEN 2 THEN v_target_corner_x:=v_target_square_x;     v_target_corner_y:=v_target_square_y+1;
              ELSE        v_target_corner_x:=v_target_square_x+1;   v_target_corner_y:=v_target_square_y+1;
            END CASE;

            v_dx:=v_target_corner_x-v_source_x;
            v_dy:=v_target_corner_y-v_source_y;
            v_sx:=(v_segment->>'x1')::double precision;
            v_sy:=(v_segment->>'y1')::double precision;
            v_sdx:=(v_segment->>'x2')::double precision-v_sx;
            v_sdy:=(v_segment->>'y2')::double precision-v_sy;
            v_denom:=v_dx*v_sdy-v_dy*v_sdx;
            v_intersects:=false;

            -- Ignore zero-length corner-to-corner rays.
            IF abs(v_dx)+abs(v_dy)>0.000001 THEN
              IF abs(v_denom)>0.0000001 THEN
                v_t:=((v_sx-v_source_x)*v_sdy-(v_sy-v_source_y)*v_sdx)/v_denom;
                v_u:=((v_sx-v_source_x)*v_dy-(v_sy-v_source_y)*v_dx)/v_denom;
                -- Segment endpoints count as obstacles; ray endpoints do not.
                v_intersects:=v_t>0.000001 AND v_t<0.999999
                  AND v_u>=-0.000001 AND v_u<=1.000001;
              ELSE
                -- Collinear overlap blocks a ray when the segment occupies its interior.
                v_cross:=(v_sx-v_source_x)*v_dy-(v_sy-v_source_y)*v_dx;
                IF abs(v_cross)<=0.0000001 THEN
                  IF abs(v_dx)>=abs(v_dy) AND abs(v_dx)>0.000001 THEN
                    v_t1:=(v_sx-v_source_x)/v_dx;
                    v_t2:=(v_sx+v_sdx-v_source_x)/v_dx;
                    v_intersects:=greatest(least(v_t1,v_t2),0.000001)
                      < least(greatest(v_t1,v_t2),0.999999);
                  ELSIF abs(v_dy)>0.000001 THEN
                    v_t1:=(v_sy-v_source_y)/v_dy;
                    v_t2:=(v_sy+v_sdy-v_source_y)/v_dy;
                    v_intersects:=greatest(least(v_t1,v_t2),0.000001)
                      < least(greatest(v_t1,v_t2),0.999999);
                  END IF;
                END IF;
              END IF;
            END IF;

            IF v_intersects THEN
              v_segment_blocked_lines:=v_segment_blocked_lines+1;
            END IF;
          END LOOP;

          IF v_segment_blocked_lines>0 THEN
            -- DMG grid method: 1-2 blocked corner rays = half; 3-4 = three-quarters.
            -- A GM-declared segment level caps its own obstruction. Total cover is
            -- possible only when all four lines cross a segment explicitly marked total.
            v_segment_grid_level:=CASE
              WHEN v_segment_blocked_lines>=3 THEN 2
              ELSE 1
            END;
            IF v_segment_blocked_lines=4 AND v_segment->>'level'='total' THEN
              v_segment_grid_level:=3;
            END IF;
            v_segment_cap:=CASE v_segment->>'level'
              WHEN 'half' THEN 1
              WHEN 'three_quarters' THEN 2
              WHEN 'total' THEN 3
              ELSE 0
            END;
            v_segment_cover_level:=least(v_segment_grid_level,v_segment_cap);

            IF v_segment_cover_level>v_candidate_level
               OR (v_segment_cover_level=v_candidate_level
                   AND v_segment_cover_level>0
                   AND v_segment_blocked_lines<v_candidate_blocked_lines) THEN
              v_candidate_level:=v_segment_cover_level;
              v_candidate_blocked_lines:=v_segment_blocked_lines;
              v_candidate_segment_level:=v_segment->>'level';
            END IF;
          END IF;
        END LOOP;

        -- A different obstacle may be stronger, but its degree never stacks with this one.
        IF v_candidate_level<v_best_level
           OR (v_candidate_level=v_best_level
               AND v_candidate_blocked_lines<v_best_blocked_lines) THEN
          v_best_level:=v_candidate_level;
          v_best_blocked_lines:=v_candidate_blocked_lines;
          v_best_segment_level:=v_candidate_segment_level;
          v_best_source_x:=v_source_x;
          v_best_source_y:=v_source_y;
          v_best_target_square_x:=v_target_square_x;
          v_best_target_square_y:=v_target_square_y;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  IF v_best_level=4 THEN
    v_best_level:=0;
    v_best_blocked_lines:=0;
  END IF;
  v_cover_level:=CASE v_best_level
    WHEN 1 THEN 'half'
    WHEN 2 THEN 'three_quarters'
    WHEN 3 THEN 'total'
    ELSE 'none'
  END;
  v_ac_bonus:=CASE v_best_level WHEN 1 THEN 2 WHEN 2 THEN 5 ELSE 0 END;
  v_dex_bonus:=v_ac_bonus;

  RETURN jsonb_build_object(
    'status','ok','cover_level',v_cover_level,
    'ac_bonus',v_ac_bonus,'dex_save_bonus',v_dex_bonus,
    'sample_count',4,'ray_count',4,
    'blocked_lines',v_best_blocked_lines,
    'cover_segment_level',v_best_segment_level,
    'source_corner',CASE WHEN v_best_source_x IS NULL THEN NULL
      ELSE jsonb_build_array(v_best_source_x,v_best_source_y) END,
    'target_square',CASE WHEN v_best_target_square_x IS NULL THEN NULL
      ELSE jsonb_build_array(v_best_target_square_x,v_best_target_square_y) END,
    'candidate_count',v_candidate_count
  );
END;
$fn$;

ALTER FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION gm_scene.cover_between_actors_2014(uuid,uuid,text,text)
  FROM PUBLIC,anon,authenticated,service_role;

COMMIT;
