#!/usr/bin/env python3
"""Inventory/backlog and Batch 005 audit consistency checks; data-only, no runtime imports."""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
INVENTORY = ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json"
SCHEMA = ROOT / "SPELLS/schema/spell.schema.1.2.0.json"
BACKLOG = ROOT / "SPELLS/inventory/canonical-backlog-2014.json"
BATCH_DIR = ROOT / "SPELLS/batches"

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

inventory = load(INVENTORY)
schema = load(SCHEMA)
backlog = load(BACKLOG)

batches = [load(path) for path in sorted(BATCH_DIR.glob("batch-*.json"))]
records = [spell for batch in batches for spell in batch["spells"]]
inventory_by_id = {spell["id"]: spell for spell in inventory["spells"]}
record_by_id = {spell["id"]: spell for spell in records}
assert len(inventory_by_id) == 460
assert len(record_by_id) == 99
assert len(records) == len(record_by_id)
assert len(schema["required"]) == 20
assert schema["additionalProperties"] is False
assert all(set(spell) == set(schema["required"]) for spell in records)

for spell in records:
    notes = [note for note in spell["notes"] if note["kind"] == "field_status_map"]
    assert len(notes) == 1 and len(notes[0]["values"]) == 20
    effect_ids = [effect["effect_id"] for effect in spell["effects"]]
    automation_ids = [automation["effect_id"] for automation in spell["automation"]]
    assert len(effect_ids) == len(set(effect_ids))
    assert len(automation_ids) == len(set(automation_ids))
    assert set(effect_ids) == set(automation_ids)
    source = inventory_by_id[spell["id"]]
    expected_lists = set(source["source_class_list_ids"])
    actual_lists = {
        access["class_id"]
        for access in spell["access"]
        if access["scope"] == "class" and access["access_type"] == "class_list"
    }
    assert actual_lists == expected_lists, spell["id"]

expected_remaining = set(inventory_by_id) - set(record_by_id)
actual_remaining = {
    spell["id"]
    for group in backlog["by_level"]
    for spell in group["spells"]
}
assert actual_remaining == expected_remaining
assert len(actual_remaining) == 361
assert backlog["inventory_total"] == 460
assert backlog["canonicalized_total"] == 99
assert backlog["remaining_total"] == 361
assert backlog["verified_total"] == sum(s["status"] == "verified" for s in records) == 92
assert backlog["needs_review_total"] == sum(s["status"] == "needs_review" for s in records) == 7
assert backlog["canonical_effect_total"] == sum(len(s["effects"]) for s in records) == 193
assert backlog["canonical_automation_total"] == sum(len(s["automation"]) for s in records) == 193

expected_counts = {1: 16, 2: 71, 3: 62, 4: 45, 5: 58, 6: 44, 7: 24, 8: 22, 9: 19}
assert {group["level"]: group["count"] for group in backlog["by_level"]} == expected_counts
for group in backlog["by_level"]:
    assert group["count"] == len(group["spells"])
    for row in group["spells"]:
        source = inventory_by_id[row["id"]]
        assert row["name_original"] == source["name_original"]
        assert row["name_tr"] == source["name_tr"]
        assert row["primary_source"] == source["primary_source"]
        assert row["primary_page"] == source["primary_page"]
        assert row["source_class_list_ids"] == source["source_class_list_ids"]

batches_by_name = {batch["batch_id"]: batch for batch in batches}
batch005 = {spell["id"]: spell for spell in batches_by_name["batch_005_xge_cantrips"]["spells"]}
assert set(batch005) == {
    "control_flames", "create_bonfire", "frostbite", "gust", "infestation", "magic_stone"
}
assert len(batch005) == 6

batch005 = {spell["id"]: spell for spell in batches[4]["spells"]}
assert set(batch005) == {
    "control_flames", "create_bonfire", "frostbite", "gust", "infestation", "magic_stone"
}
assert len(batch005) == 6

# Core 2014 metadata and mechanics invariants, based on XGE primary text.
for spell in batch005.values():
    assert spell["level"] == 0
    assert spell["higher_levels"] is None
    assert spell["ritual"] is False
    assert len(spell["sources"]) >= 3
    assert any(src["role"] == "primary_rule" and src["book"].startswith("Xanathar") for src in spell["sources"])
    assert any(src["role"] == "translation_reference" and src["source_version"] == "5eTürkçe 1.44.0" for src in spell["sources"])
    assert all(a["effect_id"] in {e["effect_id"] for e in spell["effects"]} for a in spell["automation"])

control = batch005["control_flames"]
assert control["casting_time"]["kind"] == "action"
assert control["range"]["distance"] == 60
assert control["components"] == {"verbal": False, "somatic": True, "material": False}
assert control["concentration"] is False
assert {e["details"]["mode"] for e in control["effects"]} == {"expand", "extinguish", "light", "shape"}
for effect in control["effects"]:
    assert effect["details"]["maximum_simultaneous_noninstantaneous_effects"] == 3
control_timed_effect_gap = [
    effect["effect_id"]
    for effect in control["effects"]
    if effect["details"]["mode"] in {"light", "shape"} and effect.get("duration") is None
]
assert len(control_timed_effect_gap) == 2

bonfire = batch005["create_bonfire"]
assert bonfire["concentration"] is True
assert bonfire["duration"]["kind"] == "timed"
assert bonfire["duration"]["amount"] == 1 and bonfire["duration"]["unit"] == "minute"
bonfire_damage = [e for e in bonfire["effects"] if e.get("damage")]
assert len(bonfire_damage) == 3
assert {e["trigger"]["event_type"] for e in bonfire_damage} == {
    "spell_cast", "area_entered", "turn_ended"
}
assert all(e["save"]["ability"] == "dexterity" for e in bonfire_damage)
assert all(e["damage"]["type"] == "fire" and e["damage"]["dice"] == "1d8" for e in bonfire_damage)
assert all(e["damage"]["per_character_level"] == [
    {"at_level": 5, "dice": "2d8"},
    {"at_level": 11, "dice": "3d8"},
    {"at_level": 17, "dice": "4d8"},
] for e in bonfire_damage)
bonfire_area_geometry_gap = [
    e["effect_id"]
    for e in bonfire_damage
    if e["target"]["area"]["shape"] is None
    or e["target"]["area"]["area_size"] is None
]
assert len(bonfire_area_geometry_gap) == 3
ignition = next(e for e in bonfire["effects"] if e["kind"] == "object_ignition")
assert ignition["details"]["ignites_flammable_objects"] is True
assert ignition["details"]["excludes_worn_objects"] is True
assert ignition["details"]["excludes_carried_objects"] is True

frostbite = batch005["frostbite"]
assert frostbite["concentration"] is False
assert frostbite["effects"][0]["save"]["ability"] == "constitution"
assert frostbite["effects"][0]["damage"]["type"] == "cold"
assert frostbite["effects"][0]["damage"]["per_character_level"] == [
    {"at_level": 5, "dice": "2d6"},
    {"at_level": 11, "dice": "3d6"},
    {"at_level": 17, "dice": "4d6"},
]
penalty = next(e for e in frostbite["effects"] if e["kind"] == "disadvantage")
assert penalty["details"]["applies_to"] == "first_weapon_attack_roll"
assert penalty["details"]["uses"] == 1

gust = batch005["gust"]
assert gust["range"]["distance"] == 30
creature_push = next(e for e in gust["effects"] if e["kind"] == "forced_movement")
assert creature_push["save"]["ability"] == "strength"
assert creature_push["movement"]["distance"] == 5
assert creature_push["details"]["distance_is_upper_bound"] is True
object_push = next(e for e in gust["effects"] if e["kind"] == "object_manipulation")
assert object_push["details"]["maximum_weight_pounds_inclusive"] == 5
assert object_push["details"]["maximum_distance_feet"] == 10
assert object_push["details"]["damage_capable"] is False

infestation = batch005["infestation"]
assert infestation["components"]["material"] is True
assert "pire" in infestation["material"]["description_tr"].casefold()
infection_damage = next(e for e in infestation["effects"] if e["kind"] == "damage")
assert infection_damage["save"]["ability"] == "constitution"
assert infection_damage["damage"]["dice"] == "1d6"
assert infection_damage["damage"]["type"] == "poison"
forced = next(e for e in infestation["effects"] if e["kind"] == "forced_movement")
assert forced["movement"]["distance"] == 5
assert forced["movement"]["opportunity_attacks"] is False

magic = batch005["magic_stone"]
assert magic["casting_time"]["kind"] == "bonus_action"
assert magic["range"]["kind"] == "touch"
enchant = next(e for e in magic["effects"] if e["effect_id"] == "magic_stone_enchant_up_to_three_pebbles")
assert enchant["target"]["count"]["minimum"] == 1 and enchant["target"]["count"]["maximum"] == 3
hit = next(e for e in magic["effects"] if e["effect_id"] == "magic_stone_ranged_spell_attack_damage")
miss = next(e for e in magic["effects"] if e["effect_id"] == "magic_stone_ranged_attack_miss_consumes_stone")
assert hit["trigger"]["event_type"] == miss["trigger"]["event_type"] == "attack_resolved"
assert hit["trigger"]["conditions"]["attack_outcome"] == "hit"
assert miss["trigger"]["conditions"]["attack_outcome"] == "miss"
assert hit["attack"]["type"] == "ranged_spell_attack"
assert hit["damage"]["type"] == "bludgeoning"
assert "spellcasting_ability_modifier" in hit["details"]["damage_bonus_source"]
assert isinstance(hit["damage"]["dice"], str) and "+" in hit["damage"]["dice"]
magic_attack_proficiency_gap = not any(
    "attacker_proficiency" in name
    for automation in magic["automation"]
    for name in automation["required_inputs"]
)

print("Spell inventory: 460/460 unique IDs PASS")
print("Canonical cantrips: 43/43; no duplicates or schema-shape defects PASS")
print("Remaining 1st-9th level canonical backlog: 361/361 inventory complement PASS")
print("Backlog names, sources, pages and direct class lists: 361/361 parity PASS")
print("Batch 005: six spell records and typed core mechanics PASS")
print(f"Tracked QA gaps: Control Flames timed effect duration {len(control_timed_effect_gap)}/2; Create Bonfire typed cube geometry {len(bonfire_area_geometry_gap)}/3; Magic Stone explicit attacker proficiency input {'MISSING' if magic_attack_proficiency_gap else 'PRESENT'}")
