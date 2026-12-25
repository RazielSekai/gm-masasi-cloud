#!/usr/bin/env python3
"""Batch 010 canonical schema, mechanics, provenance and direct-access tests."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
BATCH = ROOT / "SPELLS/batches/batch-010-level-1.json"
SCHEMA = ROOT / "SPELLS/schema/spell.schema.1.2.0.json"
INVENTORY = ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json"
BATCH_009 = ROOT / "SPELLS/batches/batch-009-level-1.json"
REVIEW = ROOT / "SPELLS/reviews/REVIEW_009_SOURCE_PROVENANCE_2026-12-23.md"

batch = json.loads(BATCH.read_text(encoding="utf-8"))
schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
inventory = json.loads(INVENTORY.read_text(encoding="utf-8"))
batch009 = json.loads(BATCH_009.read_text(encoding="utf-8"))
review_text = REVIEW.read_text(encoding="utf-8")
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)

expected_ids = {
    "longstrider", "mage_armor", "protection_from_evil_and_good",
    "shield", "shield_of_faith", "sanctuary",
}
records = batch["spells"]
by_id = {r["id"]: r for r in records}
inv_by_id = {r["id"]: r for r in inventory["spells"]}
b9_ids = {r["id"] for r in batch009["spells"]}

assert batch["ruleset"] == "D&D 5e 2014"
assert batch["schema_version"] == "1.2.0"
assert batch["batch_id"] == "batch_010_level_1"
assert batch["record_count"] == 6 == len(records)
assert set(by_id) == expected_ids
assert not (set(by_id) & b9_ids)
assert REVIEW.is_file()
assert "Published March 2015" in review_text
assert "p.17" in review_text and "p.19" in review_text
assert "SRD 5.2" in review_text and "Taslak çeviri" in review_text

for record in records:
    errors = list(validator.iter_errors(record))
    assert not errors, "\n".join(
        f"{record['id']} /{'/'.join(map(str, e.path))}: {e.message}"
        for e in errors
    )
    assert set(record) == set(schema["required"]) and len(record) == 20
    status_maps = [n for n in record["notes"] if n["kind"] == "field_status_map"]
    assert len(status_maps) == 1
    assert set(status_maps[0]["values"]) == set(schema["required"])
    assert record["level"] == 1
    assert record["status"] == "verified"
    assert [a["class_id"] for a in record["access"]] == inv_by_id[record["id"]]["source_class_list_ids"]
    assert all(
        a["scope"] == "class" and a["access_type"] == "class_list"
        and a["subclass_id"] is None and a["feature_id"] is None
        and a["race_id"] is None and a["eligible_list_mode"] == "not_applicable"
        and a["eligible_list_class_ids"] == []
        for a in record["access"]
    )
    effect_ids = [e["effect_id"] for e in record["effects"]]
    automation_ids = [a["effect_id"] for a in record["automation"]]
    assert len(effect_ids) == len(set(effect_ids))
    assert len(automation_ids) == len(set(automation_ids))
    assert set(effect_ids) == set(automation_ids)
    assert [s["role"] for s in record["sources"]] == [
        "primary_rule", "translation_reference", "errata"
    ]
    assert record["sources"][0]["book"] == "Player's Handbook (2014)"
    assert record["sources"][1]["source_version"] == "5eTürkçe 1.44.0"

# Longstrider: +10 feet and the correct extra-target upcast clause.
longstrider = by_id["longstrider"]
long_fx = longstrider["effects"][0]
assert long_fx["kind"] == "speed"
assert long_fx["movement"]["distance"] == 10
assert long_fx["details"]["speed_bonus_feet"] == 10
assert "bir ek yaratık" in longstrider["higher_levels"]

# Mage Armor sets base AC to 13 + Dexterity; it is not a flat +13 AC bonus.
mage = by_id["mage_armor"]
mage_fx = mage["effects"][0]
assert mage["duration"]["amount"] == 8 and mage["duration"]["unit"] == "hour"
assert mage_fx["kind"] == "armor_class"
assert mage_fx["bonus"]["applies_to"] == "base_armor_class"
assert mage_fx["details"]["sets_base_ac_to_13_plus_dexterity_modifier"] is True
assert mage_fx["details"]["not_flat_plus_13_bonus"] is True
assert mage_fx["details"]["requires_target_not_wearing_armor"] is True
assert mage_fx["details"]["ends_if_target_dons_armor"] is True
assert mage_fx["details"]["ends_if_caster_uses_action_to_dismiss"] is True
assert mage["concentration"] is False

# Protection from Evil and Good: six creature types, three different benefits, concentration.
protection = by_id["protection_from_evil_and_good"]
protection_fx = {e["effect_id"]: e for e in protection["effects"]}
assert protection["concentration"] is True
assert protection["duration"]["amount"] == 10 and protection["duration"]["unit"] == "minute"
assert protection["material"]["consumed"] is True
assert protection_fx["protection_eg_attack_disadvantage"]["kind"] == "disadvantage"
assert set(protection_fx["protection_eg_attack_disadvantage"]["details"]["attacker_creature_types"]) == {
    "aberration", "celestial", "elemental", "fey", "fiend", "undead"
}
assert protection_fx["protection_eg_condition_immunity"]["details"]["immune_to_conditions"] == [
    "charmed", "frightened", "possessed"
]
assert protection_fx["protection_eg_repeat_save_advantage"]["kind"] == "advantage"
assert protection_fx["protection_eg_repeat_save_advantage"]["trigger"]["event_type"] == "spell_cast"
assert protection_fx["protection_eg_repeat_save_advantage"]["details"]["does_not_end_existing_condition_automatically"] is True

# Shield: reaction timing; +5 AC includes the triggering attack; no Magic Missile damage.
shield = by_id["shield"]
assert shield["casting_time"]["kind"] == "reaction"
assert "saldırı sana isabet ettiğinde" in shield["casting_time"]["trigger"]
assert "Magic Missile" in shield["casting_time"]["trigger"]
shield_fx = {e["effect_id"]: e for e in shield["effects"]}
assert shield_fx["shield_ac_bonus"]["bonus"]["dice"] == "5"
assert shield_fx["shield_ac_bonus"]["details"]["includes_triggering_attack"] is True
assert shield_fx["shield_magic_missile_immunity"]["details"]["takes_no_damage_from_magic_missile"] is True
assert shield["duration"]["amount"] == 1 and shield["duration"]["unit"] == "round"
assert shield["concentration"] is False

# Shield of Faith: +2 AC, 10 minutes, concentration.
faith = by_id["shield_of_faith"]
assert faith["casting_time"]["kind"] == "bonus_action"
assert faith["effects"][0]["bonus"]["dice"] == "2"
assert faith["duration"]["amount"] == 10 and faith["duration"]["unit"] == "minute"
assert faith["concentration"] is True

# Sanctuary: WIS save against attacks/harmful spells, no area protection, three errata end conditions.
sanctuary = by_id["sanctuary"]
san_fx = {e["effect_id"]: e for e in sanctuary["effects"]}
gate = san_fx["sanctuary_ward_target_gate"]
assert gate["save"]["ability"] == "wisdom"
assert gate["details"]["does_not_protect_against_area_effects"] is True
assert gate["details"]["failed_save_requires_retarget_or_loss"] if "failed_save_requires_retarget_or_loss" in gate["details"] else gate["save"]["failure"] is not None
assert san_fx["sanctuary_ends_on_attack_hit"]["trigger"]["conditions"]["attack_outcome"] == "hit"
assert san_fx["sanctuary_ends_on_attack_miss"]["trigger"]["conditions"]["attack_outcome"] == "miss"
assert san_fx["sanctuary_ends_on_enemy_spell"]["details"]["ends_if_warded_creature_casts_spell_affecting_enemy"] is True
assert san_fx["sanctuary_ends_on_damage"]["details"]["ends_if_warded_creature_deals_damage_to_another_creature"] is True
assert sanctuary["duration"]["amount"] == 1 and sanctuary["duration"]["unit"] == "minute"
assert sanctuary["concentration"] is False
assert any(s["role"] == "errata" for s in sanctuary["sources"])

# Every effect must have exactly one paired automation row.
assert sum(len(r["effects"]) for r in records) == 13
assert sum(len(r["automation"]) for r in records) == 13

# Batch 009 is only read as a baseline: all six Batch 010 records are distinct.
assert len(batch009["spells"]) == 25

print("Batch 010 JSON Schema 1.2.0: 6/6 PASS")
print("Batch 010 exact 20-field/status-map contract: 6/6 PASS")
print("Batch 010 direct class-list parity and feature-access exclusion: 6/6 PASS")
print("Batch 010 effect_id/automation one-to-one: 13/13 PASS")
print("Longstrider, Mage Armor, Protection, Shield, Shield of Faith, Sanctuary mechanics: PASS")
print("REVIEW-009 source-provenance / Hex uncertainty report presence: PASS")
print("Existing Batch 009 read-only baseline and non-overlap: PASS")
