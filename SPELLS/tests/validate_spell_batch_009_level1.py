#!/usr/bin/env python3
"""Batch 009 first-level canonical mechanics, source-review and workpack parity checks."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
BATCH = ROOT / "SPELLS/batches/batch-009-level-1.json"
SCHEMA = ROOT / "SPELLS/schema/spell.schema.1.2.0.json"
WORKPACK = ROOT / "SPELLS/workpacks/workpack-level-01-002.json"

batch = json.loads(BATCH.read_text(encoding="utf-8"))
schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
workpack = json.loads(WORKPACK.read_text(encoding="utf-8"))
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)

records = batch["spells"]
by_id = {r["id"]: r for r in records}
workpack_by_id = {r["id"]: r for r in workpack["items"]}

EXPECTED_IDS = {
    "dissonant_whispers", "divine_favor", "earth_tremor", "ensnaring_strike",
    "entangle", "expeditious_retreat", "faerie_fire", "false_life",
    "feather_fall", "find_familiar", "fog_cloud", "goodberry", "grease",
    "guiding_bolt", "hail_of_thorns", "healing_word", "hellish_rebuke",
    "heroism", "hex", "hunter_s_mark", "ice_knife", "identify",
    "illusory_script", "inflict_wounds", "jump",
}
assert batch["ruleset"] == "D&D 5e 2014"
assert batch["schema_version"] == "1.2.0"
assert batch["batch_id"] == "batch_009_level_1"
assert batch["record_count"] == len(records) == 25
assert set(by_id) == EXPECTED_IDS == set(workpack_by_id)

for record in records:
    errors = list(validator.iter_errors(record))
    if errors:
        detail = "\n".join(
            f"{record['id']}: /{'/'.join(map(str, e.path))}: {e.message}"
            for e in errors
        )
        raise AssertionError(detail)
    assert len(record) == 20 and set(record) == set(schema["required"])
    assert record["level"] == 1
    field_maps = [n for n in record["notes"] if n["kind"] == "field_status_map"]
    assert len(field_maps) == 1
    assert set(field_maps[0]["values"]) == set(schema["required"])
    item = workpack_by_id[record["id"]]
    assert record["name_original"] == item["name_original"]
    assert [a["class_id"] for a in record["access"]] == item["source_class_list_ids"]
    assert all(
        a["scope"] == "class" and a["access_type"] == "class_list"
        and a["feature_id"] is None and a["subclass_id"] is None
        and a["race_id"] is None and a["eligible_list_mode"] == "not_applicable"
        and a["eligible_list_class_ids"] == []
        for a in record["access"]
    )
    effect_ids = [e["effect_id"] for e in record["effects"]]
    automation_ids = [a["effect_id"] for a in record["automation"]]
    assert len(effect_ids) == len(set(effect_ids))
    assert len(automation_ids) == len(set(automation_ids))
    assert set(effect_ids) == set(automation_ids)
    assert record["sources"][0]["role"] == "primary_rule"
    assert record["sources"][1]["role"] == "translation_reference"
    assert record["sources"][1]["source_version"] == "5eTürkçe 1.44.0"
    assert not any("2024" in s["book"] or "UA" in s["book"] for s in record["sources"])

REVIEW = {"earth_tremor", "hex", "ice_knife"}
assert {k for k, r in by_id.items() if r["status"] == "needs_review"} == REVIEW
for sid in ("earth_tremor", "ice_knife"):
    record = by_id[sid]
    assert record["sources"][0]["verified"] is False
    assert record["notes"][-1]["kind"] == "source_conflict"
    assert record["notes"][-1]["field"] == "sources"
hex_record = by_id["hex"]
hex_map = next(n["values"] for n in hex_record["notes"] if n["kind"] == "field_status_map")
assert hex_record["name_tr"] == "Hex" and hex_map["name_tr"] == "unknown"
assert by_id["hex"]["status"] == "needs_review"

# PHB/XGE 2014 mechanics regression vectors.
assert by_id["dissonant_whispers"]["effects"][0]["damage"]["dice"] == "3d6"
assert by_id["dissonant_whispers"]["effects"][0]["save"]["ability"] == "wisdom"
assert by_id["divine_favor"]["effects"][0]["damage"]["dice"] == "1d4"
assert by_id["divine_favor"]["concentration"] is True
assert by_id["earth_tremor"]["effects"][0]["damage"]["dice"] == "1d6"
assert by_id["ensnaring_strike"]["effects"][0]["details"]["condition"] == "restrained"
assert by_id["entangle"]["effects"][0]["target"]["area"]["area_size"]["side"] == 20
assert by_id["expeditious_retreat"]["casting_time"]["kind"] == "bonus_action"
assert by_id["faerie_fire"]["effects"][0]["target"]["area"]["area_size"]["side"] == 20
assert by_id["false_life"]["effects"][0]["details"]["base_temporary_hp"] == "1d4+4"
assert by_id["feather_fall"]["casting_time"]["kind"] == "reaction"
assert by_id["feather_fall"]["material"]["description_tr"] == "Küçük bir tüy veya kuş tüyü."
assert by_id["find_familiar"]["ritual"] is True
assert by_id["find_familiar"]["material"]["cost_gp"] == 10
assert by_id["find_familiar"]["material"]["consumed"] is True
fog = by_id["fog_cloud"]["effects"][0]
assert fog["area"]["area_size"]["radius"] == 20
assert fog["details"]["upcast_radius_increment_feet"] == 20
assert by_id["goodberry"]["effects"][0]["details"]["max_berries"] == 10
assert len(by_id["grease"]["effects"]) == 4
assert by_id["guiding_bolt"]["effects"][1]["damage"]["dice"] == "4d6"
assert by_id["hail_of_thorns"]["effects"][0]["damage"]["dice"] == "1d10"
assert by_id["healing_word"]["casting_time"]["kind"] == "bonus_action"
assert by_id["hellish_rebuke"]["casting_time"]["kind"] == "reaction"
assert by_id["hellish_rebuke"]["effects"][0]["damage"]["dice"] == "2d10"
assert by_id["heroism"]["effects"][0]["details"]["immune_to"] == "frightened"
assert by_id["hex"]["effects"][0]["damage"]["dice"] == "1d6"
assert by_id["hunter_s_mark"]["effects"][0]["details"]["damage_type_matches_weapon"] is True
assert by_id["ice_knife"]["effects"][1]["damage"]["dice"] == "1d10"
assert by_id["ice_knife"]["effects"][2]["damage"]["dice"] == "2d6"
assert by_id["identify"]["ritual"] is True and by_id["identify"]["material"]["cost_gp"] == 100
assert by_id["illusory_script"]["ritual"] is True
assert by_id["illusory_script"]["material"]["consumed"] is True
assert by_id["inflict_wounds"]["effects"][0]["attack"]["type"] == "melee_spell_attack"
assert by_id["inflict_wounds"]["effects"][1]["damage"]["dice"] == "3d10"
assert by_id["jump"]["effects"][0]["details"]["jump_distance_multiplier"] == 3

print("Batch 009 JSON Schema 1.2.0: 25/25 PASS")
print("Batch 009 workpack ID/name/direct-class-list parity: 25/25 PASS")
print("Batch 009 exact 20-field/status-map contract: 25/25 PASS")
print("Batch 009 effect_id/automation parity: 50/50 PASS")
print("Batch 009 source-provenance and missing-translation REVIEW states: 3/3 PASS")
print("Batch 009 targeted 2014 mechanics regression vectors: PASS")
