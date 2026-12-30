-- The encounter turn owner can use stable string actor IDs for NPCs (for example npc:bandit).
-- Death-save state is keyed only by UUID player member IDs; do not cast NPC actor IDs.
BEGIN;

CREATE OR REPLACE FUNCTION gm_death2014.v5_domain_event_bridge_2014()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $$
DECLARE
  v_effect jsonb;
  v_actor_id uuid;
  v_before_hp integer;
  v_before_temp integer;
  v_after_hp integer;
  v_damage integer;
  v_request jsonb;
  v_turn_id text;
  v_state gm_death2014.states%ROWTYPE;
BEGIN
  IF NEW.event_type='combat.damage.applied' THEN
    v_effect:=NEW.payload->'effect';
    IF coalesce(v_effect->>'actor_type','')<>'player'
       OR coalesce(v_effect->>'target_actor_id','') !~
         '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR coalesce(v_effect->>'final_damage','') !~ '^[1-9][0-9]{0,8}$'
       OR coalesce(v_effect #>> '{after,hp}','') !~ '^[0-9]{1,6}$'
       OR coalesce(v_effect #>> '{before,hp}','') !~ '^[0-9]{1,6}$'
       OR coalesce(v_effect #>> '{before,temporary_hp}','') !~ '^[0-9]{1,6}$' THEN
      RETURN NEW;
    END IF;
    v_after_hp:=(v_effect #>> '{after,hp}')::integer;
    IF v_after_hp>0 THEN RETURN NEW; END IF;
    v_actor_id:=(v_effect->>'target_actor_id')::uuid;
    v_before_hp:=(v_effect #>> '{before,hp}')::integer;
    v_before_temp:=(v_effect #>> '{before,temporary_hp}')::integer;
    v_damage:=(v_effect->>'final_damage')::integer;

    INSERT INTO gm_death2014.states(room_id,member_id,status,successes,failures)
    VALUES(NEW.room_id,v_actor_id,
      CASE WHEN v_before_hp>0 THEN 'active' ELSE 'dying' END,0,0)
    ON CONFLICT(member_id) DO NOTHING;

    SELECT * INTO v_state FROM gm_death2014.states
     WHERE room_id=NEW.room_id AND member_id=v_actor_id FOR UPDATE;
    IF NOT FOUND OR v_state.status='dead' THEN RETURN NEW; END IF;

    v_request:=jsonb_build_object(
      'kind','damage',
      'amount',v_damage,
      'critical',coalesce((v_effect->>'critical')::boolean,false),
      '_v5_before_hp',v_before_hp,
      '_v5_before_temp_hp',v_before_temp
    );
    PERFORM gm_death2014.apply_v5(NEW.room_id,v_actor_id,NEW.event_id,v_request,NULL);
    PERFORM gm_death2014.sync_v5_projection(NEW.room_id,NEW.aggregate_id,v_actor_id);
    RETURN NEW;
  END IF;

  IF NEW.event_type='combat.turn_advanced' THEN
    v_turn_id:=nullif(NEW.payload->>'turn_id','');
    -- NPC actor IDs are stable strings; only UUID player IDs may own death saves.
    IF coalesce(NEW.payload->>'current_actor_id','') !~
         '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR v_turn_id IS NULL THEN
      RETURN NEW;
    END IF;
    v_actor_id:=(NEW.payload->>'current_actor_id')::uuid;

    SELECT * INTO v_state FROM gm_death2014.states
     WHERE room_id=NEW.room_id AND member_id=v_actor_id AND status='dying'
     FOR UPDATE;
    IF NOT FOUND THEN RETURN NEW; END IF;

    PERFORM gm_death2014.apply_v5(
      NEW.room_id,v_actor_id,NEW.event_id,
      jsonb_build_object('kind','death_save'),v_turn_id
    );
    PERFORM gm_death2014.sync_v5_projection(NEW.room_id,NEW.aggregate_id,v_actor_id);
  END IF;
  RETURN NEW;
END;
$$;

COMMIT;
