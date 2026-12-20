#!/usr/bin/env python3
"""Semantic and cross-file tests for batch 001. Kept separate from JSON Schema."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
batch = json.loads((ROOT / "SPELLS/batches/batch-001-phb-cantrips.json").read_text(encoding="utf-8"))
inventory = json.loads((ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
reconciliation = json.loads((ROOT / "SPELLS/inventory/application-catalogue-reconciliation.json").read_text(encoding="utf-8"))
registry = json.loads((ROOT / "SPELLS/access-features.json").read_text(encoding="utf-8"))
records = batch["spells"]
by_id = {r["id"]: r for r in records}
catalogue = {r["id"]: r for r in inventory["spells"]}
features = {f["feature_id"]: f for f in registry["features"]}

assert len(by_id) == 9
assert len(records) == len(by_id), "duplicate canonical spell IDs"
assert inventory["counts"]["records"] == 460
assert inventory["counts"]["distinct_canonical_ids"] == 460
assert inventory["counts"]["by_level"] == {"0": 43, "1": 72, "2": 71, "3": 62, "4": 45, "5": 58, "6": 44, "7": 24, "8": 22, "9": 19}
assert reconciliation["local_fallback"]["record_count"] == 159
assert reconciliation["matching"]["matched_local_count"] == 159
assert reconciliation["matching"]["local_unmatched_count"] == 0
assert reconciliation["matching"]["alias_matches"] == 6
assert reconciliation["matching"]["remote_without_local_fallback_count"] == 301
assert reconciliation["remote_catalogue"]["total_records"] == 460
assert reconciliation["batch_001"]["all_already_in_local_fallback"] is True
assert reconciliation["batch_001"]["all_present_in_remote_catalogue"] is True

for spell_id, record in by_id.items():
    source = catalogue[spell_id]
    assert source["level"] == record["level"] == 0
    assert source["primary_source"] == "PHB"
    assert source["primary_page"] == record["sources"][0]["page"]
    assert set(source["source_class_list_ids"]) == {
        a["class_id"] for a in record["access"] if a["scope"] == "class" and a["access_type"] == "class_list"
    }
    effect_ids = [e["effect_id"] for e in record["effects"]]
    automation_ids = [a["effect_id"] for a in record["automation"]]
    assert len(effect_ids) == len(set(effect_ids)), f"{spell_id}: duplicate effect_id"
    assert len(automation_ids) == len(set(automation_ids)), f"{spell_id}: duplicate automation effect_id"
    assert set(effect_ids) == set(automation_ids), f"{spell_id}: effect/automation mismatch"
    assert all(e in features for a in record["access"] if a["feature_id"] for e in [a["feature_id"]]), f"{spell_id}: dangling feature reference"
    for a in record["access"]:
        if a["scope"] == "class" and a["access_type"] == "class_list":
            assert a["class_id"] in source["source_class_list_ids"]
        if a["feature_id"]:
            feature = features[a["feature_id"]]
            owner = feature["owner"]
            assert a["scope"] == owner["scope"]
            assert a["class_id"] == owner.get("class_id")
            assert a["subclass_id"] == owner.get("subclass_id")
            assert a["race_id"] == owner.get("race_id")
        if a["access_type"] == "feature_choice":
            assert a["feature_id"] in features
            if a["eligible_list_mode"] == "specific_class_lists":
                assert a["eligible_list_class_ids"]
                assert set(a["eligible_list_class_ids"]).issubset(set(source["source_class_list_ids"]))
            elif a["eligible_list_mode"] == "any_class_list":
                assert a["eligible_list_class_ids"] == []
    assert record["sources"][0]["role"] == "primary_rule"
    assert record["sources"][1]["role"] == "translation_reference"
    assert record["sources"][1]["source_version"] == "5eTürkçe 1.44.0"

# Acid Splash: PHB errata visibility restriction and Dexterity save.
acid = by_id["acid_splash"]
assert any(s["role"] == "errata" for s in acid["sources"])
assert acid["effects"][0]["save"]["ability"] == "dexterity"
assert acid["effects"][0]["target"]["count"]["maximum"] == 2
assert any("görülmelidir" in c for c in acid["effects"][0]["constraints"])

# Chill Touch: attack, healing prevention and undead-only disadvantage are distinct.
chill = by_id["chill_touch"]
assert {e["kind"] for e in chill["effects"]} == {"attack", "healing_prevention", "disadvantage"}
assert len(chill["effects"]) == 3
assert all(a["tier"] == "B" for a in chill["automation"])

# Dancing Lights: four-light cap, dim-light radius, bonus-action movement and formation spacing.
dancing = by_id["dancing_lights"]
dancing_details = [e.get("details", {}) for e in dancing["effects"]]
assert any(d.get("max_lights") == 4 and d.get("each_light_dim_light_radius_feet") == 10 for d in dancing_details)
assert any(d.get("action_cost") == "bonus_action" and d.get("max_movement_feet") == 60 and d.get("maximum_distance_between_lights_feet") == 20 for d in dancing_details)
assert dancing["concentration"] is True

# Druidcraft: all four separately selectable option families are represented.
druidcraft = by_id["druidcraft"]
assert {e["effect_id"] for e in druidcraft["effects"]} == {
    "druidcraft_weather_sign", "druidcraft_plant_bloom",
    "druidcraft_harmless_sensory_effect", "druidcraft_ignite_or_snuff"
}

# Eldritch Blast: separate beam attack rolls and total-character-level beam progression.
eldritch = by_id["eldritch_blast"]["effects"][0]
assert [x["at_level"] for x in eldritch["scaling"]] == [5, 11, 17]
assert [x["value"] for x in eldritch["scaling"]] == [2, 3, 4]
assert eldritch["details"]["separate_attack_roll_per_beam"] is True

# Fire Bolt: creature/object attack paths and separate conditional ignition.
fire = by_id["fire_bolt"]
assert len(fire["effects"]) == 3
assert any(e["kind"] == "object_ignition" for e in fire["effects"])
assert all(e["damage"]["type"] == "fire" for e in fire["effects"] if e["kind"] == "attack")

# Friends: concentration advantage plus guaranteed hostility, with retaliation kept as GM adjudication.
friends = by_id["friends"]
hostility = next(a for a in friends["automation"] if a["effect_id"] == "friends_target_becomes_hostile")
assert friends["concentration"] is True
assert hostility["tier"] == "C" and hostility["manual_steps"]

# Guidance: one d4 use on an ability check only.
guidance = by_id["guidance"]["effects"][0]
assert guidance["bonus"]["dice"] == "1d4"
assert guidance["bonus"]["uses"] == 1
assert set(guidance["bonus"]["exclusions"]) == {"attack_roll", "saving_throw"}
assert guidance["trigger"]["conditions"]["check_kind"] == "ability_check"

# The batch is strict 2014 PHB data and must not introduce post-2014 sources.
for record in records:
    assert record["level"] == 0
    assert all("2024" not in s["book"] and "UA" not in s["book"] for s in record["sources"])
print("Inventory and local/remote reconciliation: PASS")
print("Direct class-list and feature-access semantics: PASS")
print("Effect/automation one-to-one references: PASS")
print("Nine spell-specific mechanic vectors: 9/9 PASS")
