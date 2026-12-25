#!/usr/bin/env python3
"""Positive and negative research-stage mechanics regressions for Batch 013."""
from __future__ import annotations
import copy
import json
import re
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
WORKPACK = ROOT / "SPELLS/workpacks/completed/batch-013-level-2.completed.json"
SCHEMA = ROOT / "SPELLS/schema/spell.schema.1.2.0.json"
BACKLOG = ROOT / "SPELLS/inventory/canonical-backlog-2014.json"
CANONICAL = ROOT / "SPELLS/batches/batch-013-level-2.json"
EXPECTED = {
    "aganazzar_s_scorcher": ("Aganazzar's Scorcher", "XGE", 150),
    "aid": ("Aid", "PHB", 211),
    "alter_self": ("Alter Self", "PHB", 211),
    "animal_messenger": ("Animal Messenger", "PHB", 212),
    "arcane_lock": ("Arcane Lock", "PHB", 215),
    "augury": ("Augury", "PHB", 215),
    "barkskin": ("Barkskin", "PHB", 217),
    "beast_sense": ("Beast Sense", "PHB", 217),
}
FIELDS = {
    "id","name_tr","name_original","level","school","casting_time","range","components",
    "material","duration","concentration","ritual","description","higher_levels","access",
    "effects","automation","sources","status","notes"
}
PLACEHOLDER = re.compile(r"(__TODO__|\bTODO\b|\bTBD\b|PLACEHOLDER|FILL_ME)", re.I)
SHA1 = re.compile(r"^[0-9a-f]{40}$")

def load():
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    batch = json.loads(WORKPACK.read_text(encoding="utf-8"))
    backlog = json.loads(BACKLOG.read_text(encoding="utf-8"))
    level2 = next(row for row in backlog["by_level"] if row["level"] == 2)
    return schema, batch, {x["id"]:x for x in level2["spells"]}

def by_id(batch):
    return {s["id"]:s for s in batch["spells"]}

def effect_index(spell):
    return {e["effect_id"]:e for e in spell["effects"]}

def check_mechanics(rows):
    # 1. Aganazzar's Scorcher: XGE 2017 line, DEX half-save, 3d8 fire.
    s=rows["aganazzar_s_scorcher"]; e=effect_index(s)["aganazzars_scorcher_line_damage"]
    assert e["kind"]=="damage"
    assert e["damage"]["dice"]=="3d8" and e["damage"]["type"]=="fire"
    assert e["save"]["ability"]=="dexterity"
    assert e["save"]["success"]=="Başarıda yarım hasar."
    assert e["area"]["shape"]=="line"
    assert e["area"]["area_size"]["length"]==30 and e["area"]["area_size"]["width"]==5
    assert e["damage"]["per_slot_level"]=={"dice":"1d8","type":"fire"}
    assert e["details"]["additional_damage_per_slot_level_above_2"]=="1d8"
    assert s["range"]["kind"]=="self" and s["concentration"] is False

    # 2. Aid: current and maximum HP, not temporary HP; three targets; 8 hours.
    s=rows["aid"]; e=effect_index(s)["aid_hit_point_maximum_and_current_increase"]
    assert e["details"]["maximum_hp_increase"]==5
    assert e["details"]["current_hp_increase"]==5
    assert e["details"]["maximum_targets"]==3
    assert e["details"]["not_temporary_hit_points"] is True
    assert e["duration"]["amount"]==8 and e["duration"]["unit"]=="hour"
    assert len(e["scaling"])==2
    assert all(x["by"]=="spell_slot_level" and x["at_level"]==3 and x["value"]==5 for x in e["scaling"])
    assert s["material"]["description_tr"]=="Küçük bir beyaz kumaş şeridi."
    assert s["concentration"] is False

    # 3. Alter Self: all three mutually exclusive options are independent effects.
    s=rows["alter_self"]; e=effect_index(s)
    assert set(e)=={"alter_self_aquatic_adaptation","alter_self_change_appearance","alter_self_natural_weapons"}
    assert s["concentration"] is True and s["duration"]["amount"]==1 and s["duration"]["unit"]=="hour"
    aquatic=e["alter_self_aquatic_adaptation"]
    assert aquatic["details"]["underwater_breathing"] is True
    assert aquatic["movement"]["direction"]=="swim_speed_equal_to_walking_speed"
    assert aquatic["details"]["can_use_action_to_switch_options"] is True
    appearance=e["alter_self_change_appearance"]
    assert appearance["details"]["same_size_as_original_form"] is True
    assert appearance["details"]["same_basic_limb_arrangement_and_shape"] is True
    assert appearance["details"]["game_statistics_unchanged"] is True
    assert appearance["details"]["clothing_and_equipment_change_not_defined_by_spell_text"] is True
    natural=e["alter_self_natural_weapons"]
    assert natural["attack"]["type"]=="melee_weapon_attack"
    assert natural["attack"]["uses_spell_attack_modifier"] is False
    assert natural["damage"]["dice"]=="1d6" and natural["damage"]["type"] is None
    assert set(natural["choices"])=={"bludgeoning","piercing","slashing"}
    assert natural["details"]["attack_roll_bonus"]==1 and natural["details"]["damage_roll_bonus"]==1
    assert natural["details"]["natural_weapons_are_magical"] is True

    # 4. Animal Messenger: the 2014 text contains no saving throw.
    s=rows["animal_messenger"]; e=effect_index(s)["animal_messenger_message_delivery"]
    assert s["ritual"] is True and s["concentration"] is False
    assert "save" not in e and e["details"]["no_saving_throw_in_2014_text"] is True
    assert e["details"]["target_creature_type"]=="beast" and e["details"]["maximum_size"]=="Tiny"
    assert e["details"]["maximum_message_words"]==25
    assert e["details"]["flying_travel_miles_per_24_hours"]==50
    assert e["details"]["non_flying_travel_miles_per_24_hours"]==25
    assert e["details"]["undelivered_messenger_returns_to_caster"] is True
    assert e["details"]["additional_duration_hours_per_slot_level_above_2"]==48
    assert "scaling" not in e, "communication recipe carries duration upcast in explicit details, not unsupported scaling field"

    # 5. Arcane Lock: closed entry, consumed 25 gp, +10 DC, suppressions.
    s=rows["arcane_lock"]; e=effect_index(s)["arcane_lock_closed_entryway"]
    assert s["material"]["required"] is True and s["material"]["cost_gp"]==25
    assert s["material"]["consumed"] is True
    assert s["duration"]["kind"]=="until_dispelled"
    assert e["target"]["entity_type"]=="object" and e["target"]["count"]["unit"]=="objects"
    assert e["details"]["break_or_pick_lock_dc_increase"]==10
    assert e["details"]["password_within_5_feet_suppresses_for_minutes"]==1
    assert e["details"]["knock_spell_suppresses_for_minutes"]==10
    assert e["details"]["caster_and_designated_creatures_can_open_normally"] is True

    # 6. Augury: ritual, minute casting, four omens, DM and repeat-cast randomization.
    s=rows["augury"]; e=effect_index(s)["augury_omen_reading"]
    assert s["ritual"] is True
    assert s["casting_time"]["kind"]=="timed" and s["casting_time"]["amount"]==1
    assert s["casting_time"]["unit"]=="minute"
    assert s["material"]["cost_gp"]==25 and s["material"]["consumed"] is False
    assert set(e["details"]["possible_omens"])=={"weal","woe","weal_and_woe","nothing"}
    assert e["details"]["dm_selects_the_omen"] is True
    assert e["details"]["after_first_cast_before_next_long_rest_each_additional_cast_adds_25_percent_random_result_chance"] is True
    assert e["details"]["dm_rolls_repeat_cast_random_result_secretly"] is True
    assert e["details"]["answers_a_specific_course_of_action_within_minutes"]==30

    # 7. Barkskin: 2014 AC floor is 16, not a flat bonus and not revised AC 17.
    s=rows["barkskin"]; e=effect_index(s)["barkskin_ac_floor"]
    assert s["concentration"] is True and s["duration"]["amount"]==1 and s["duration"]["unit"]=="hour"
    assert e["bonus"]["dice"]=="16"
    assert e["bonus"]["applies_to"]=="minimum_armor_class"
    assert e["details"]["minimum_armor_class"]==16
    assert e["details"]["not_a_flat_plus_16_bonus"] is True
    assert e["details"]["2014_phb_value"]==16
    assert e["details"]["current_sage_advice_ac_17_version_conflict_requires_pdf_review"] is True

    # 8. Beast Sense: ritual sensory link, concentration and manual text-review gate.
    s=rows["beast_sense"]; e=effect_index(s)["beast_sense_sensory_link"]
    assert s["ritual"] is True and s["concentration"] is True
    assert s["duration"]["amount"]==1 and s["duration"]["unit"]=="hour"
    assert e["details"]["target_creature_type"]=="beast"
    assert e["details"]["target_must_be_willing"] is True
    assert e["details"]["caster_uses_action_to_perceive_through_beast_eyes_and_ears"] is True
    assert e["details"]["caster_gains_benefits_of_beasts_special_senses"] is True
    assert e["details"]["caster_is_blinded_and_deafened_to_own_surroundings_while_linked"] is True
    assert e["details"]["manual_phb_page_217_confirmation_required"] is True

def main():
    schema,batch,inventory=load()
    assert batch["batch_id"]=="batch-013-level-2"
    assert batch["schema_version"]=="1.2.0" and batch["ruleset"]=="D&D 5e 2014"
    assert batch["record_count"]==8 and len(batch["spells"])==8
    rows=by_id(batch)
    assert set(rows)==set(EXPECTED)
    effect_validator=Draft202012Validator({
        "$schema":schema["$schema"],"$defs":schema["$defs"],"$ref":"#/$defs/effect"
    })
    total_effects=0
    total_automation=0
    for sid,(name,book,page) in EXPECTED.items():
        s=rows[sid]; inv=inventory[sid]
        assert set(s)==FIELDS and len(s)==20, sid
        assert s["name_original"]==name and s["level"]==2
        assert inv["primary_source"]==book and inv["primary_page"]==page
        assert s["status"]=="needs_review"
        assert s["access"]==[], "access[] intentionally awaits builder canonical finalization"
        maps=[n for n in s["notes"] if n.get("kind")=="field_status_map"]
        assert len(maps)==1 and set(maps[0]["values"])==FIELDS
        assert maps[0]["values"]["sources"]=="unknown" and maps[0]["values"]["status"]=="unknown"
        assert maps[0]["values"]["effects"]=="verified" and maps[0]["values"]["automation"]=="verified"
        roles=[x["role"] for x in s["sources"]]
        assert roles.count("primary_rule")==1 and roles.count("translation_reference")==1
        primary=next(x for x in s["sources"] if x["role"]=="primary_rule")
        translation=next(x for x in s["sources"] if x["role"]=="translation_reference")
        assert primary["verified"] is False and primary["page"] is None and primary["blob_sha"] is None
        assert translation["verified"] is True and SHA1.fullmatch(translation["blob_sha"])
        errata=[x for x in s["sources"] if x["role"]=="errata"]
        assert len(errata)>=2 and all(x["verified"] is True and SHA1.fullmatch(x["blob_sha"]) for x in errata)
        audit_receipts=[n for n in s["notes"] if n.get("kind")=="research_note"
                        and n.get("field")=="sources"
                        and "errata PDF was fetched and SHA-pinned" in n.get("text","")]
        assert any({x["source_id"] for x in errata}.issubset(set(n.get("source_ids",[]))) for n in audit_receipts)
        locator_notes=[n.get("text","") for n in s["notes"] if "locator/check" in n.get("text","")]
        assert locator_notes and f"{book} p.{page}" in locator_notes[0]
        direct_classes=inv["source_class_list_ids"]
        assert direct_classes and ", ".join(direct_classes) in locator_notes[0]
        effect_ids=[e["effect_id"] for e in s["effects"]]
        automation_ids=[a["effect_id"] for a in s["automation"]]
        assert effect_ids and len(effect_ids)==len(set(effect_ids))
        assert len(automation_ids)==len(set(automation_ids)) and set(effect_ids)==set(automation_ids)
        assert all(a["tier"] in ("A","B","C","D") and a["automated_steps"] and a["required_inputs"]
                   and "TODO" not in json.dumps(a) for a in s["automation"])
        for e in s["effects"]:
            errors=list(effect_validator.iter_errors(e))
            assert not errors, f"{sid}/{e['effect_id']}: "+ "; ".join(x.message for x in errors[:4])
            receipts=[n for n in s["notes"] if n.get("kind")=="research_note"
                      and n.get("field")=="effects"
                      and f"Typed effect {e['effect_id']} composed with recipe " in n.get("text","")
                      and primary["source_id"] in (n.get("source_ids") or [])]
            assert len(receipts)==1, f"{sid}/{e['effect_id']}: composer receipt not exactly once"
        serialized=json.dumps(s,ensure_ascii=False)
        assert not PLACEHOLDER.search(serialized), sid
        assert any(primary["source_id"] in n.get("source_ids",[]) and "attestation" in n.get("text","").lower()
                   for n in s["notes"])
        total_effects+=len(effect_ids); total_automation+=len(automation_ids)
    assert total_effects==10 and total_automation==10
    assert not CANONICAL.exists(), "Research-stage gate: Batch 013 canonical JSON must not be created."
    check_mechanics(rows)

    # Explicit negative mutation vectors: each must be rejected by the mechanics contract.
    def rejected(label,mutator):
        changed=copy.deepcopy(rows)
        mutator(changed)
        try:
            check_mechanics(changed)
        except (AssertionError,KeyError,TypeError):
            return
        raise AssertionError("Negative regression was not rejected: "+label)
    rejected("Aganazzar wrong save ability",lambda r: effect_index(r["aganazzar_s_scorcher"])["aganazzars_scorcher_line_damage"]["save"].update(ability="constitution"))
    rejected("2024 Animal Messenger CHA save leakage",lambda r: effect_index(r["animal_messenger"])["animal_messenger_message_delivery"].update(save={"ability":"charisma"}))
    rejected("Barkskin revised AC 17 leakage",lambda r: effect_index(r["barkskin"])["barkskin_ac_floor"]["details"].update(minimum_armor_class=17))
    rejected("Aid modelled as temporary HP",lambda r: effect_index(r["aid"])["aid_hit_point_maximum_and_current_increase"]["details"].update(not_temporary_hit_points=False))
    rejected("Arcane Lock material not consumed",lambda r: r["arcane_lock"]["material"].update(consumed=False))
    rejected("Augury DM choice omitted",lambda r: effect_index(r["augury"])["augury_omen_reading"]["details"].update(dm_selects_the_omen=False))
    print("Batch 013 research records and backlog identity: 8/8 PASS")
    print("Batch 013 typed-effect schema validation: 10/10 PASS")
    print("Batch 013 exact effect_id/automation parity: 10/10 PASS")
    print("Batch 013 targeted 2014 mechanics vectors: 8/8 PASS")
    print("Batch 013 positive/negative mutation regressions: 6/6 negative mutations rejected")
    print("Primary PDF attestation deliberately remains pending; no canonical batch was produced.")
    return 0

if __name__=="__main__":
    raise SystemExit(main())
