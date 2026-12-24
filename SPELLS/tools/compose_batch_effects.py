#!/usr/bin/env python3
"""Prepare, verify and retain tool-composed effect receipts for a reviewed spell batch.

This helper does not write canonical files or alter spell mechanics. It feeds the
existing typed effects into spell_research_engine.compose-effects, then requires
the composed schema objects to be byte-semantically identical to the authored
objects before retaining the engine's per-effect source-linked receipts.
"""
from __future__ import annotations
import argparse, copy, json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
RECIPE_BY_EFFECT={
 "magic_missile_dart_damage":"direct_damage",
 "purify_food_drink_nonmagical_food":"utility",
 "ray_of_sickness_spell_attack":"attack_roll",
 "ray_of_sickness_poison_damage":"direct_damage",
 "ray_of_sickness_poisoned":"save_condition",
 "searing_smite_initial_fire_damage":"direct_damage",
 "searing_smite_ignite_target":"condition_grant",
 "searing_smite_turn_start_burn":"save_damage_none",
 "silent_image_visual_illusion":"illusion",
 "silent_image_move_illusion":"utility",
 "silent_image_discern_illusion":"utility",
 "sleep_hit_point_pool_unconscious":"condition_grant",
 "snare_trap_creation":"utility",
 "snare_trigger_and_restrain":"save_condition",
 "snare_end_of_turn_escape":"condition_save_escape",
 "snare_arcana_release":"utility",
 "speak_with_animals_beast_communication":"communication",
 "tasha_laughter_initial_save_and_conditions":"save_condition",
 "tasha_laughter_repeat_saves":"utility_save_gate",
 "tenser_disk_summon_and_capacity":"summon",
 "tenser_disk_follow_and_path":"forced_movement",
 "thunderous_smite_thunder_damage":"direct_damage",
 "thunderous_smite_push_and_prone":"forced_movement",
 "thunderwave_creature_thunder_damage":"save_damage_half",
 "thunderwave_failed_save_push":"forced_movement",
 "thunderwave_unsecured_object_push":"forced_movement",
 "unseen_servant_summon":"summon",
 "unseen_servant_bonus_action_commands":"object_manipulation",
 "witch_bolt_ranged_attack":"attack_roll",
 "witch_bolt_initial_lightning_damage":"direct_damage",
 "witch_bolt_repeat_lightning_damage":"direct_damage",
 "wrathful_smite_psychic_damage":"direct_damage",
 "wrathful_smite_frightened_condition":"save_condition",
 "wrathful_smite_wisdom_check_escape":"utility",
 "zephyr_strike_no_opportunity_attacks":"immunity",
 "zephyr_strike_empowered_weapon_attack":"advantage_attack_once",
 "aganazzars_scorcher_line_damage":"save_damage_half",
 "aid_hit_point_maximum_and_current_increase":"healing",
 "alter_self_aquatic_adaptation":"speed_change",
 "alter_self_change_appearance":"illusion",
 "alter_self_natural_weapons":"spell_attack_damage",
 "animal_messenger_message_delivery":"communication",
 "arcane_lock_closed_entryway":"utility",
 "augury_omen_reading":"utility",
 "barkskin_ac_floor":"armor_class",
 "beast_sense_sensory_link":"utility",
}
FIXED={"effect_id","kind","trigger","target","trigger_text"}

def read(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

def write(path,value):
    out=Path(path); out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(value,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    return out

def prepare(args):
    batch=read(args.input)
    composer_batch=copy.deepcopy(batch)
    params={"spells":[]}
    total=0
    for spell in batch.get("spells",[]):
        sid=spell["id"]
        primary=[s["source_id"] for s in spell.get("sources",[]) if s.get("role")=="primary_rule"]
        if len(primary)!=1:
            raise ValueError(f"{sid}: exactly one primary_rule source is needed for composer provenance.")
        specs=[]
        for effect in spell.get("effects",[]):
            eid=effect["effect_id"]
            recipe=RECIPE_BY_EFFECT.get(eid)
            if not recipe:
                raise ValueError(f"{sid}/{eid}: no reviewed recipe mapping.")
            fields={k:copy.deepcopy(v) for k,v in effect.items() if k not in FIXED}
            specs.append({
                "effect_id":eid,"recipe":recipe,"source_ids":primary,
                "target":copy.deepcopy(effect["target"]),
                "trigger":copy.deepcopy(effect["trigger"]),
                "fields":fields,
            })
            total+=1
        params["spells"].append({"spell_id":sid,"effects":specs})
        composer_spell=next(s for s in composer_batch["spells"] if s["id"]==sid)
        composer_spell["effects"]=[]
        # Completed workpacks may already contain receipts from an earlier
        # composer pass. Do not feed those receipts back into the engine:
        # it must generate exactly one fresh, source-linked receipt per effect.
        composer_spell["notes"]=[note for note in composer_spell.get("notes",[]) if not (
            note.get("kind")=="research_note" and note.get("field")=="effects"
            and "Typed effect " in note.get("text","")
        )]
    if total==0:
        raise ValueError("No typed effects to compose.")
    write(args.composer_input,composer_batch)
    write(args.params,params)
    print(f"Prepared shared composer input: {total} effects across {len(params['spells'])} spells.")
    print("Source policy: --allow-unverified-source is required because primary PDF attestations are still pending.")
    return 0

def merge(args):
    expected=read(args.expected)
    composed=read(args.composed)
    composed_by={s["id"]:s for s in composed.get("spells",[])}
    receipt_count=0
    for spell in expected.get("spells",[]):
        sid=spell["id"]
        actual=composed_by.get(sid)
        if actual is None:
            raise ValueError(f"{sid}: composer output is missing the spell.")
        original_effects=spell.get("effects",[])
        generated_effects=actual.get("effects",[])
        if original_effects != generated_effects:
            original={e["effect_id"]:e for e in original_effects}
            generated={e["effect_id"]:e for e in generated_effects}
            raise ValueError(
                f"{sid}: composer changed authored effect objects. "
                f"missing={sorted(set(original)-set(generated))}, extra={sorted(set(generated)-set(original))}"
            )
        primary_id=next(s["source_id"] for s in spell["sources"] if s["role"]=="primary_rule")
        receipts=[
            n for n in actual.get("notes",[])
            if n.get("kind")=="research_note" and n.get("field")=="effects"
            and primary_id in (n.get("source_ids") or [])
        ]
        by_receipt={}
        for note in receipts:
            for eid in [e["effect_id"] for e in original_effects]:
                if f"Typed effect {eid} composed with recipe " in note.get("text",""):
                    by_receipt.setdefault(eid,[]).append(note)
        if set(by_receipt)!={e["effect_id"] for e in original_effects}:
            raise ValueError(f"{sid}: composer receipts do not cover every effect exactly once.")
        if any(len(items)!=1 for items in by_receipt.values()):
            raise ValueError(f"{sid}: duplicate composer receipt.")
        spell["notes"]=[n for n in spell.get("notes",[]) if not (
            n.get("kind")=="research_note" and n.get("field")=="effects"
            and "Typed effect " in n.get("text","")
        )]
        spell["notes"].extend(by_receipt[eid][0] for eid in sorted(by_receipt))
        receipt_count+=len(by_receipt)
    out=write(args.output,expected)
    print(f"Retained {receipt_count} source-linked composer receipts.")
    print("Composed effect objects match the author-reviewed typed effects exactly.")
    print(f"Non-canonical reviewed input written: {out}")
    return 0

def main():
    p=argparse.ArgumentParser(description="Batch-level orchestrator for the shared typed-effect composer.")
    sub=p.add_subparsers(dest="cmd",required=True)
    q=sub.add_parser("prepare"); q.add_argument("--input",required=True); q.add_argument("--composer-input",required=True); q.add_argument("--params",required=True); q.set_defaults(fn=prepare)
    q=sub.add_parser("merge"); q.add_argument("--expected",required=True); q.add_argument("--composed",required=True); q.add_argument("--output",required=True); q.set_defaults(fn=merge)
    a=p.parse_args()
    try: return a.fn(a)
    except (ValueError,KeyError,json.JSONDecodeError) as exc:
        p.error(str(exc))

if __name__=="__main__": raise SystemExit(main())
