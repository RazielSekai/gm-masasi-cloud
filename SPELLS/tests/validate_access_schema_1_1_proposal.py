#!/usr/bin/env python3
"""Validate the design-only access feature schema 1.1 proposal and regression guards."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker

ROOT = Path(__file__).resolve().parents[2]
SPELLS = ROOT / "SPELLS"
SCHEMA_PATH = SPELLS / "schema" / "access-feature.schema.1.1.0.proposal.json"
FIXTURES_PATH = SPELLS / "examples" / "access-schema-1.1-fixtures.json"
LOCK_PATH = SPELLS / "tests" / "srd51-protected-files.lock.json"


def load(path: Path):
    with path.open(encoding="utf-8") as stream:
        return json.load(stream)


def git_blob_sha1(path: Path) -> str:
    content = path.read_bytes()
    header = b"blob " + str(len(content)).encode("ascii") + b"\0"
    return hashlib.sha1(header + content).hexdigest()


def validate_selection(feature: dict, selected_spells: list[dict]) -> bool:
    groups = {group["group_id"]: group for group in feature["selection_groups"]}
    if sum(group["count"] for group in feature["selection_groups"]) != feature["selection_total"]:
        return False
    if len(selected_spells) != feature["selection_total"]:
        return False
    if not groups and selected_spells:
        return False

    group_counts = {group_id: 0 for group_id in groups}
    list_by_group: dict[str, set[str]] = {group_id: set() for group_id in groups}
    for spell in selected_spells:
        group_id = spell.get("group_id")
        group = groups.get(group_id)
        if group is None:
            return False
        group_counts[group_id] += 1
        level_filter = group["spell_level_filter"]
        if not level_filter["minimum"] <= spell["spell_level"] <= level_filter["maximum"]:
            return False
        lists = group["eligible_lists"]
        selected_list = spell["selected_list_class_id"]
        if lists["mode"] == "specific_class_lists" and selected_list not in lists["class_ids"]:
            return False
        if lists["mode"] == "any_class_list" and selected_list not in {
            "Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk",
            "Paladin", "Ranger", "Rogue", "Sorcerer", "Warlock", "Wizard", "Artificer"
        }:
            return False
        list_by_group[group_id].add(selected_list)
        allowed_schools = group["filters"]["allowed_schools"]
        if allowed_schools and spell["school"] not in allowed_schools:
            return False
        ritual_filter = group["filters"]["requires_ritual_tag"]
        if ritual_filter is True and spell["has_ritual_tag"] is not True:
            return False
        if ritual_filter is False and spell["has_ritual_tag"] is not False:
            return False

    for group_id, group in groups.items():
        if group_counts[group_id] != group["count"]:
            return False
        if (
            group["eligible_lists"]["binding"] == "same_selected_list_for_all_choices"
            and len(list_by_group[group_id]) > 1
        ):
            return False
    return True


schema = load(SCHEMA_PATH)
fixtures = load(FIXTURES_PATH)
lock = load(LOCK_PATH)

Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema, format_checker=FormatChecker())
errors = sorted(validator.iter_errors({
    "schema_version": "1.1.0-proposal",
    "ruleset": "D&D 5e 2014",
    "proposal_status": "design_only_not_canonical",
    "catalogue_scope": {
        "spell_levels": [0, 1],
        "spell_sources": ["PHB", "XGE", "TCoE"],
        "supported_class_ids": [
            "Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk",
            "Paladin", "Ranger", "Rogue", "Sorcerer", "Warlock", "Wizard", "Artificer"
        ],
        "class_scope_exceptions": [{
            "class_id": "Artificer",
            "status": "outside_srd_5_1",
            "source_id": "tcoe_2020_artificer_class_pp9_14",
            "reason": "Official 2014-era class source; not SRD 5.1."
        }]
    },
    "features": fixtures["feature_examples"]
}), key=lambda e: list(e.path))
if errors:
    raise SystemExit("Feature examples invalid: " + "; ".join(e.message for e in errors))

features = {feature["feature_id"]: feature for feature in fixtures["feature_examples"]}
if len(features) != len(fixtures["feature_examples"]):
    raise SystemExit("Duplicate feature_id in 1.1 fixtures")

for case in fixtures["positive_selection_cases"]:
    feature = features[case["feature_id"]]
    if not validate_selection(feature, case["selected_spells"]):
        raise SystemExit("Expected-valid selection failed: " + case["id"])

for case in fixtures["negative_selection_cases"]:
    feature = features[case["feature_id"]]
    if validate_selection(feature, case["selected_spells"]):
        raise SystemExit("Expected-invalid selection passed: " + case["id"])

schema_negative_passed = 0
for case in fixtures["negative_feature_fixtures"]:
    if not list(validator.iter_errors({
        "schema_version": "1.1.0-proposal",
        "ruleset": "D&D 5e 2014",
        "proposal_status": "design_only_not_canonical",
        "catalogue_scope": {
            "spell_levels": [0, 1],
            "spell_sources": ["PHB", "XGE", "TCoE"],
            "supported_class_ids": [
                "Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk",
                "Paladin", "Ranger", "Rogue", "Sorcerer", "Warlock", "Wizard", "Artificer"
            ],
            "class_scope_exceptions": [{
                "class_id": "Artificer",
                "status": "outside_srd_5_1",
                "source_id": "tcoe_2020_artificer_class_pp9_14",
                "reason": "Official 2014-era class source; not SRD 5.1."
            }]
        },
        "features": [case["feature"]]
    })):
        raise SystemExit("Expected-invalid feature passed schema: " + case["id"])
    schema_negative_passed += 1

# Explicit semantic assertions for the high-risk rule distinctions.
by_id = features
ek = by_id["fighter.eldritch_knight.spellcasting_level_3"]
at = by_id["rogue.arcane_trickster.spellcasting_level_3"]
assert [g["count"] for g in ek["selection_groups"]] == [2, 1]
assert ek["selection_groups"][0]["filters"]["allowed_schools"] == ["abjuration", "evocation"]
assert ek["selection_groups"][1]["filters"]["allowed_schools"] == []
assert [g["count"] for g in at["selection_groups"]] == [2, 1]
assert at["selection_groups"][0]["filters"]["allowed_schools"] == ["enchantment", "illusion"]

art = by_id["feat.artificer_initiate_2014"]
assert art["selection_groups"][0]["eligible_lists"]["class_ids"] == ["Artificer"]
assert art["selection_groups"][1]["eligible_lists"]["class_ids"] == ["Artificer"]
assert art["spell_class_identity"]["mode"] == "unresolved"
assert art["sources"][0]["content_scope"] == "outside_srd_5_1"
assert art["selection_groups"][1]["casting"]["slot_casting_allowed"] is True

warlock = by_id["warlock.fiend.expanded_spell_list"]
assert warlock["access"]["behaviors"] == ["class_list_expansion"]
assert warlock["access"]["class_list_expansion"]["automatically_learned"] is False
assert warlock["access"]["class_list_expansion"]["automatically_prepared"] is False
assert warlock["access"]["accounting"]["counts_toward_known_limit"] is False
assert warlock["fixed_spell_ids"] == ["burning_hands", "command"]

domain = by_id["cleric.life_domain.domain_spells"]
assert "always_prepared" in domain["access"]["behaviors"]
assert domain["access"]["accounting"]["counts_toward_prepared_limit"] is False
assert domain["spell_class_identity"] == {"mode":"explicit_class","class_id":"Cleric","unresolved_reason":None}

ritual = by_id["feat.ritual_caster_2014"]
assert ritual["access"]["behaviors"] == ["ritual_book_entry"]
assert ritual["access"]["accounting"]["ritual_only"] is True
assert ritual["selection_groups"][0]["filters"]["requires_ritual_tag"] is True
assert ritual["selection_groups"][0]["eligible_lists"]["binding"] == "same_selected_list_for_all_choices"

tiefling = by_id["race.tiefling.infernal_legacy.hellish_rebuke"]
assert tiefling["acquisition"]["type"] == "character_creation"
assert tiefling["availability_trigger"]["type"] == "character_level"
assert tiefling["availability_trigger"]["level"] == 3
assert tiefling["casting"]["cast_at_level"] == 2
assert tiefling["casting"]["use_limit"]["count"] == 1
assert tiefling["casting"]["recharge"]["kind"] == "long_rest"
assert tiefling["casting"]["slot_casting_allowed"] is None

drow = by_id["race.drow.drow_magic.faerie_fire"]
assert drow["acquisition"]["type"] == "character_creation"
assert drow["availability_trigger"]["type"] == "character_level"
assert drow["availability_trigger"]["level"] == 3
assert drow["casting"]["slot_casting_allowed"] is None

additional = by_id["ranger.gloom_stalker.additional_spell_disguise_self"]
assert "additional_known_spell" in additional["access"]["behaviors"]
assert additional["access"]["accounting"]["counts_toward_known_limit"] is False
assert additional["spell_class_identity"]["class_id"] == "Ranger"

# Artificer must remain a distinct 2014 class/list identity outside SRD 5.1.
assert schema["$defs"]["classId"]["enum"].count("Artificer") == 1
assert schema["$defs"]["classId"]["enum"].count("Wizard") == 1
artificer_feature = by_id["feat.artificer_initiate_2014"]
assert all(source["content_scope"] == "outside_srd_5_1" for source in artificer_feature["sources"])

# The prior protection lock must still match the exact accepted spell schema and 43 records.
protected = lock["protected_git_blob_sha1"]
for relative_path, expected_sha in protected.items():
    path = ROOT / relative_path
    actual_sha = git_blob_sha1(path)
    if actual_sha != expected_sha:
        raise SystemExit(
            "Protected file changed: " + relative_path
            + " expected=" + expected_sha + " actual=" + actual_sha
        )
if len([p for p in protected if p.startswith("SPELLS/batches/batch-") and p.endswith(".json")]) != 7:
    raise SystemExit("The lock must cover all seven cantrip batch files.")

print("Draft 2020-12 meta-schema: PASS (1/1)")
print("1.1 feature examples: PASS (" + str(len(features)) + "/" + str(len(features)) + ")")
print("Positive selection fixtures: PASS (" + str(len(fixtures["positive_selection_cases"])) + "/" + str(len(fixtures["positive_selection_cases"])) + ")")
print("Negative selection fixtures: PASS (" + str(len(fixtures["negative_selection_cases"])) + "/" + str(len(fixtures["negative_selection_cases"])) + ")")
print("Negative feature/schema fixtures: PASS (" + str(schema_negative_passed) + "/" + str(schema_negative_passed) + ")")
print("Grouped school/list/level/ritual semantics, trigger types, Artificer scope, Warlock list expansion, Domain accounting, Ritual Caster, innate casting, and additional-known accounting: PASS")
print("Accepted spell.schema.1.2.0 + seven cantrip batch Git-blob lock: PASS (" + str(len(protected)) + "/" + str(len(protected)) + ")")
