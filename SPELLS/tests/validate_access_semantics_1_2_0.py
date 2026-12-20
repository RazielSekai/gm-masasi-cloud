#!/usr/bin/env python3
"""Custom cross-record and feature-selection semantics; not a JSON Schema validator."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPELLS = ROOT / "SPELLS"
REGISTRY = json.loads((SPELLS / "access-features.json").read_text(encoding="utf-8"))
EXAMPLES = json.loads((SPELLS / "examples" / "access-model-examples.1.2.0.json").read_text(encoding="utf-8"))
CASES = json.loads((SPELLS / "tests" / "access-model-cases.1.2.0.json").read_text(encoding="utf-8"))

features = {item["feature_id"]: item for item in REGISTRY["features"]}
assert len(features) == len(REGISTRY["features"]), "duplicate feature_id in feature registry"

# Ensure every example's feature reference resolves and that owner/list data matches its registry entry.
for example in EXAMPLES["examples"]:
    for entry in example["access"]:
        feature_id = entry["feature_id"]
        assert feature_id in features, "unresolved feature_id: " + str(feature_id)
        feature = features[feature_id]
        owner = feature["owner"]
        for key in ("scope", "class_id", "subclass_id", "race_id"):
            assert entry[key] == owner[key], feature_id + " owner mismatch for " + key
        if feature["grant_type"] == "list_choice":
            selected = feature["selection"]["eligible_lists"]
            assert entry["eligible_list_mode"] == selected["mode"], feature_id + " list mode mismatch"
            assert entry["eligible_list_class_ids"] == selected["class_ids"], feature_id + " list IDs mismatch"
        else:
            assert entry["eligible_list_mode"] == "not_applicable", feature_id + " fixed grant has list selector"

# Three separate concepts must remain separate and machine-readable.
nature = features["cleric.nature_domain.acolyte_of_nature"]
assert nature["selection"]["eligible_lists"]["class_ids"] == ["Druid"]
assert nature["spell_class_identity"] == {"mode":"explicit_class","class_id":"Cleric","unresolved_reason":None}
assert nature["casting_ability"]["mode"] == "owner_class_spellcasting"
assert features["race.high_elf.cantrip"]["casting_ability"] == {"mode":"fixed","ability":"Intelligence","allowed_abilities":[]}
assert features["race.drow.drow_magic"]["casting_ability"]["ability"] == "Charisma"
assert features["race.tiefling.infernal_legacy"]["casting_ability"]["ability"] == "Charisma"
assert features["race.forest_gnome.natural_illusionist"]["casting_ability"]["ability"] == "Intelligence"
assert features["fighter.eldritch_knight.spellcasting_cantrips"]["casting_ability"]["mode"] == "owner_subclass_spellcasting"
tome = features["warlock.pact_of_the_tome"]
assert tome["selection"]["eligible_lists"]["mode"] == "any_class_list"
assert tome["selection"]["eligible_lists"]["class_ids"] == []
assert tome["selection"]["eligible_lists"]["binding"] == "independent_list_per_choice"
assert tome["spell_class_identity"]["class_id"] == "Warlock"
mi = features["feat.magic_initiate_2014"]["selection"]
assert mi["eligible_lists"]["binding"] == "same_selected_list_for_all_choices"
death = features["cleric.death_domain.reaper"]["selection"]
assert death["filters"]["allowed_schools"] == ["necromancy"]
assert features["cleric.death_domain.reaper"]["spell_class_identity"]["mode"] == "unresolved"
sniper = features["feat.spell_sniper_2014"]["selection"]
assert sniper["filters"]["requires_attack_roll"] is True
trickster = features["rogue.arcane_trickster.spellcasting_cantrips"]["selection"]
assert "mage_hand" in trickster["mandatory_spell_ids"]

canonical_classes = {"Barbarian","Bard","Cleric","Druid","Fighter","Monk","Paladin","Ranger","Rogue","Sorcerer","Warlock","Wizard"}
passed = 0
failed = []
for case in CASES["selection_cases"]:
    rule = features[case["feature_id"]]["selection"]
    actual = True
    selected_lists = case.get("selected_list_class_ids", [])
    selected_spells = case.get("selected_spell_ids", [])
    if selected_spells and len(selected_spells) != rule["count"]:
        actual = False
    list_rule = rule["eligible_lists"]
    if list_rule["mode"] == "specific_class_lists":
        if any(item not in list_rule["class_ids"] for item in selected_lists):
            actual = False
        if list_rule["binding"] == "same_selected_list_for_all_choices" and len(set(selected_lists)) > 1:
            actual = False
    elif list_rule["mode"] == "any_class_list":
        if any(item not in canonical_classes for item in selected_lists):
            actual = False
    schools = case.get("spell_schools", [])
    if rule["filters"]["allowed_schools"] and any(item not in rule["filters"]["allowed_schools"] for item in schools):
        actual = False
    attack_requirements = case.get("requires_attack_roll", [])
    if rule["filters"]["requires_attack_roll"] is True and any(item is not True for item in attack_requirements):
        actual = False
    if rule["mandatory_spell_ids"] and not set(rule["mandatory_spell_ids"]).issubset(set(case.get("selected_spell_ids", []))):
        actual = False
    resulting = case.get("resulting_spell_class_id")
    identity = features[case["feature_id"]]["spell_class_identity"]
    if resulting is not None and identity["mode"] == "explicit_class" and resulting != identity["class_id"]:
        actual = False
    if actual == case["expected_valid"]:
        passed += 1
    else:
        failed.append(case["id"] + ": expected " + str(case["expected_valid"]) + ", got " + str(actual))
for case in CASES.get("reference_cases", []):
    feature = features.get(case["feature_id"])
    actual = feature is not None
    if actual:
        for key in ("scope", "class_id", "subclass_id", "race_id"):
            actual = actual and feature["owner"][key] == case[key]
    if actual != case["expected_valid"]:
        failed.append(case["id"] + ": registry reference/owner mismatch")
if failed:
    raise SystemExit("Semantic case failures: " + " | ".join(failed))

print("Custom semantic checks: PASS (" + str(passed) + "/" + str(len(CASES["selection_cases"])) + ")")
print("Feature IDs, owner routes, selected source lists, resulting spell identities, list binding, filters, casting-ability metadata, and mandatory spell IDs: PASS")
