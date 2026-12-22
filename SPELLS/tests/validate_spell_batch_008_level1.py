#!/usr/bin/env python3
"""Batch 008 first-level spell records: schema-adjacent mechanics and workpack checks."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
batch = json.loads((ROOT / "SPELLS/batches/batch-008-level-1.json").read_text(encoding="utf-8"))
inventory = json.loads((ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
workpack = json.loads((ROOT / "SPELLS/workpacks/workpack-level-01-001.json").read_text(encoding="utf-8"))
records = batch["spells"]
by_id = {r["id"]: r for r in records}
source_by_id = {r["id"]: r for r in inventory["spells"]}
workpack_by_id = {r["id"]: r for r in workpack["items"]}

assert batch["batch_id"] == "batch_008_level_1"
assert batch["schema_version"] == "1.2.0"
assert batch["record_count"] == len(records) == 25
assert set(by_id) == set(workpack_by_id)
assert all(r["level"] == 1 for r in records)

for r in records:
    item = workpack_by_id[r["id"]]
    source = source_by_id[r["id"]]
    assert r["level"] == item["level"] == source["level"]
    assert r["name_original"] == item["name_original"]
    assert [a["class_id"] for a in r["access"]] == item["source_class_list_ids"]
    assert all(a["scope"] == "class" and a["access_type"] == "class_list" for a in r["access"])
    assert all(a["feature_id"] is None and a["subclass_id"] is None and a["race_id"] is None for a in r["access"])
    maps = [n for n in r["notes"] if n["kind"] == "field_status_map"]
    assert len(maps) == 1 and len(maps[0]["values"]) == 20
    effect_ids = [e["effect_id"] for e in r["effects"]]
    automation_ids = [a["effect_id"] for a in r["automation"]]
    assert len(effect_ids) == len(set(effect_ids)) and len(automation_ids) == len(set(automation_ids))
    assert set(effect_ids) == set(automation_ids)
    assert r["sources"][0]["role"] == "primary_rule"
    assert r["sources"][1]["role"] == "translation_reference"
    assert r["sources"][1]["source_version"] == "5eTürkçe 1.44.0"

# The only REVIEW records are the three documented attribution conflicts and Alarm's missing Turkish title.
review_ids = {sid for sid, r in by_id.items() if r["status"] == "needs_review"}
assert review_ids == {"absorb_elements", "beast_bond", "catapult", "alarm"}
for sid in ("absorb_elements", "beast_bond", "catapult"):
    assert by_id[sid]["sources"][0]["verified"] is False
    assert any(n["kind"] == "source_conflict" for n in by_id[sid]["notes"])
assert by_id["alarm"]["name_tr"] == "Alarm"
assert next(n for n in by_id["alarm"]["notes"] if n["kind"] == "field_status_map")["values"]["name_tr"] == "unknown"

absorb = by_id["absorb_elements"]
assert absorb["casting_time"]["kind"] == "reaction" and absorb["range"]["kind"] == "self"
assert absorb["concentration"] is False and absorb["duration"]["unit"] == "round"
absorb_resistance = next(e for e in absorb["effects"] if e["effect_id"] == "absorb_elements_triggering_damage_resistance")
assert absorb_resistance["duration"] == absorb["duration"]
assert absorb_resistance["details"]["expires_at_caster_next_turn_start"] is True
assert next(e for e in absorb["effects"] if e["kind"] == "damage")["damage"]["dice"] == "1d6"

alarm = by_id["alarm"]
assert alarm["ritual"] is True and alarm["duration"]["amount"] == 8 and alarm["duration"]["unit"] == "hour"
assert alarm["effects"][0]["details"]["ward_area_max_cube_side_feet"] == 20
assert set(alarm["effects"][0]["details"]["alarm_modes"]) == {"mental", "audible"}

animal = by_id["animal_friendship"]["effects"][0]
assert animal["save"]["ability"] == "wisdom" and animal["details"]["target_creature_type"] == "beast"
assert animal["details"]["intelligence_must_be_below"] == 4
agathys = by_id["armor_of_agathys"]
assert {e["kind"] for e in agathys["effects"]} == {"temporary_hp", "damage"}
assert next(e for e in agathys["effects"] if e["kind"] == "temporary_hp")["details"]["base_temporary_hp"] == 5

arms = by_id["arms_of_hadar"]
arms_damage = next(e for e in arms["effects"] if e["kind"] == "damage")
assert arms_damage["save"]["ability"] == "strength" and arms_damage["damage"]["dice"] == "2d6"
assert arms_damage["target"]["area"]["shape"] == "sphere"
assert any(e["kind"] == "condition" for e in arms["effects"])

assert by_id["bane"]["concentration"] is True
assert by_id["bane"]["effects"][0]["save"]["ability"] == "charisma"
assert by_id["bless"]["effects"][0]["bonus"]["dice"] == "1d4"

burning = by_id["burning_hands"]
burning_damage = next(e for e in burning["effects"] if e["kind"] == "damage")
ignition = next(e for e in burning["effects"] if e["kind"] == "object_ignition")
assert burning_damage["save"]["ability"] == "dexterity"
assert burning_damage["target"]["area"]["shape"] == "cone"
assert ignition["target"]["entity_type"] == "object" and ignition["target"]["role"] == "affected_object"
assert ignition["details"]["excludes_worn_objects"] and ignition["details"]["excludes_carried_objects"]

catapult = by_id["catapult"]["effects"][0]
assert catapult["damage"]["dice"] == "3d8" and catapult["save"]["ability"] == "dexterity"
assert catapult["details"]["projectile_max_flight_feet"] == 90
fear = by_id["cause_fear"]["effects"][0]
assert fear["save"]["ability"] == "wisdom" and fear["details"]["immune_creature_types"] == ["construct", "undead"]

ceremony = by_id["ceremony"]
assert ceremony["ritual"] is True and ceremony["casting_time"]["unit"] == "hour"
assert ceremony["material"]["consumed"] is True and ceremony["material"]["cost_gp"] == 25
assert len(ceremony["effects"]) == 6
wedding = next(e for e in ceremony["effects"] if e["effect_id"] == "ceremony_wedding")
assert wedding["target"]["role"] == "selected_target" and wedding["target"]["count"]["maximum"] == 2

chaos = by_id["chaos_bolt"]
assert any(e.get("attack", {}).get("type") == "ranged_spell_attack" for e in chaos["effects"])
assert next(e for e in chaos["effects"] if e["kind"] == "attack")["details"]["leap_condition"] == "both_d8_show_same_number"
orb = by_id["chromatic_orb"]
assert orb["material"]["cost_gp"] == 50 and orb["material"]["consumed"] is False
assert len(orb["effects"][0]["details"]["damage_type_choice"]) == 6
spray = by_id["color_spray"]["effects"][0]
assert spray["details"]["hit_point_pool_roll"] == "6d10"
assert spray["details"]["sort_targets_by_current_hit_points_ascending"] is True

command = by_id["command"]["effects"][0]
assert command["save"]["ability"] == "wisdom" and command["details"]["requires_target_understands_language"] is True
duel = by_id["compelled_duel"]
assert duel["casting_time"]["kind"] == "bonus_action" and duel["concentration"] is True
assert any(e["trigger"]["event_type"] == "creature_moved" for e in duel["effects"])

for sid in ("comprehend_languages", "detect_magic", "detect_poison_and_disease"):
    assert by_id[sid]["ritual"] is True
assert by_id["create_or_destroy_water"]["duration"]["kind"] == "instant"
assert by_id["cure_wounds"]["effects"][0]["kind"] == "healing"
assert by_id["detect_good_and_evil"]["concentration"] is True
assert by_id["detect_magic"]["concentration"] is True
assert by_id["disguise_self"]["duration"]["amount"] == 1 and by_id["disguise_self"]["duration"]["unit"] == "hour"

print("Batch 008 workpack/direct-access/effect parity: 25/25 PASS")
print("Batch 008 provenance and missing-translation REVIEW states: 4/4 PASS")
print("Batch 008 targeted 2014 mechanics vectors: PASS")
