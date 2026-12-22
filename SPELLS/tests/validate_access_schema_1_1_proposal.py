#!/usr/bin/env python3
"""Validate the design-only access feature schema 1.1 proposal and regression guards."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator, FormatChecker

ROOT = Path(__file__).resolve().parents[2]
SPELLS = ROOT / "SPELLS"
SCHEMA_PATH = SPELLS / "schema" / "access-feature.schema.1.1.0.proposal.json"
FIXTURES_PATH = SPELLS / "examples" / "access-schema-1.1-fixtures.json"
LOCK_PATH = SPELLS / "tests" / "srd51-protected-files.lock.json"
CLASS_IDS = {
    "Barbarian", "Bard", "Cleric", "Druid", "Fighter", "Monk",
    "Paladin", "Ranger", "Rogue", "Sorcerer", "Warlock", "Wizard", "Artificer",
}
ARTIFICER_INITIATE_ID = "feat.artificer_initiate_2014"


def load(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as stream:
        return json.load(stream)


def git_blob_sha1(path: Path) -> str:
    content = path.read_bytes()
    header = b"blob " + str(len(content)).encode("ascii") + b"\0"
    return hashlib.sha1(header + content).hexdigest()


def envelope(features: list[dict[str, Any]]) -> dict[str, Any]:
    return {
        "schema_version": "1.1.0-proposal",
        "ruleset": "D&D 5e 2014",
        "proposal_status": "design_only_not_canonical",
        "catalogue_scope": {
            "spell_levels": [0, 1],
            "spell_sources": ["PHB", "XGE", "TCoE"],
            "supported_class_ids": sorted(CLASS_IDS),
            "class_scope_exceptions": [{
                "class_id": "Artificer",
                "status": "outside_srd_5_1",
                "source_id": "tcoe_2020_artificer_class_pp9_14",
                "reason": "Official 2014-era class source; not SRD 5.1."
            }]
        },
        "features": features,
    }


def validate_selection(feature: dict[str, Any], selected_spells: list[dict[str, Any]]) -> bool:
    groups = {group["group_id"]: group for group in feature["selection_groups"]}
    if sum(group["count"] for group in feature["selection_groups"]) != feature["selection_total"]:
        return False
    if len(selected_spells) != feature["selection_total"] or (not groups and selected_spells):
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
        if lists["mode"] == "any_class_list" and selected_list not in CLASS_IDS:
            return False
        list_by_group[group_id].add(selected_list)
        allowed = group["filters"]["allowed_schools"]
        if allowed and spell["school"] not in allowed:
            return False
        ritual_filter = group["filters"]["requires_ritual_tag"]
        if ritual_filter is True and spell["has_ritual_tag"] is not True:
            return False
        if ritual_filter is False and spell["has_ritual_tag"] is not False:
            return False
    for group_id, group in groups.items():
        if group_counts[group_id] != group["count"]:
            return False
        if group["eligible_lists"]["binding"] == "same_selected_list_for_all_choices" and len(list_by_group[group_id]) > 1:
            return False
    return True


def validate_route_semantics(routes: list[dict[str, Any]], scope: str) -> list[str]:
    issues: list[str] = []
    route_ids = [route["route_id"] for route in routes]
    if len(route_ids) != len(set(route_ids)):
        issues.append(scope + ": duplicate route_id")
    for route in routes:
        if route["kind"] == "limited_free_cast":
            use_limit, recharge = route["use_limit"], route["recharge"]
            if not isinstance(use_limit, dict) or not isinstance(recharge, dict):
                issues.append(scope + "/" + route["route_id"] + ": limited free cast requires a use limit and recharge")
            elif use_limit["scope"] != recharge["pool"]:
                issues.append(scope + "/" + route["route_id"] + ": use_limit.scope must equal recharge.pool")
        elif route["use_limit"] is not None or route["recharge"] is not None:
            issues.append(scope + "/" + route["route_id"] + ": this route kind cannot carry the limited-free-cast counter")
    return issues


def validate_feature_semantics(feature: dict[str, Any]) -> list[str]:
    """Reusable structural and cross-field semantics for every feature example."""
    issues: list[str] = []
    feature_id = feature["feature_id"]
    groups = feature["selection_groups"]
    group_ids = [group["group_id"] for group in groups]
    total = feature["selection_total"]

    if len(group_ids) != len(set(group_ids)):
        issues.append("selection_groups.group_id values must be unique")
    if sum(group["count"] for group in groups) != total:
        issues.append("selection group count sum must equal selection_total")
    if total == 0 and groups:
        issues.append("selection_total=0 requires an empty selection_groups array")
    if total > 0 and not groups:
        issues.append("positive selection_total requires selection_groups")
    if groups and feature["casting_routes"]:
        issues.append("feature-level routes cannot coexist with selection-group routes")

    issues.extend(validate_route_semantics(feature["casting_routes"], feature_id + "/feature"))
    for group in groups:
        issues.extend(validate_route_semantics(group["casting_routes"], feature_id + "/" + group["group_id"]))

    owner = feature["owner"]
    acquisition = feature["acquisition"]
    owner_class = owner["class_id"]
    if owner["scope"] in {"class", "subclass"} and acquisition["type"] == "class_level":
        if acquisition["class_id"] != owner_class:
            issues.append("class_level trigger class must match owner.class_id")
    if owner["scope"] == "race" and acquisition["type"] != "character_creation":
        issues.append("race-owned feature must be acquired at character_creation")
    if owner["scope"] == "feature" and acquisition["type"] == "feat_selection":
        if feature_id.startswith("feat.") and acquisition["feat_id"] != feature_id.removeprefix("feat."):
            issues.append("feat_selection.feat_id must match the feat feature identifier")

    identity = feature["spell_class_identity"]
    if identity["mode"] == "owner_class" and identity["class_id"] != owner_class:
        issues.append("owner_class identity must match owner.class_id")
    if identity["mode"] == "selected_source_list":
        identity_class = identity["class_id"]
        if not groups:
            issues.append("selected_source_list identity requires selection groups")
        for group in groups:
            eligible = group["eligible_lists"]
            if eligible["mode"] != "specific_class_lists" or identity_class not in eligible["class_ids"]:
                issues.append("selected_source_list identity must be eligible in every selection group")
                break

    behaviors = set(feature["access"]["behaviors"])
    if identity["mode"] == "explicit_class" and owner_class is not None and behaviors.intersection(
        {"class_list_expansion", "always_prepared", "additional_known_spell"}
    ):
        if identity["class_id"] != owner_class:
            issues.append("explicit class identity must match owner class for this access behavior")
    if "class_list_expansion" in behaviors:
        expansion = feature["access"]["class_list_expansion"]
        if expansion is None:
            issues.append("class_list_expansion requires expansion metadata")
        elif identity["mode"] == "explicit_class" and expansion["class_id"] != identity["class_id"]:
            issues.append("expanded list class must match explicit spell identity")
    if feature["casting_ability"]["mode"] == "owner_class_spellcasting" and owner_class is None:
        issues.append("owner_class_spellcasting requires owner.class_id")

    return issues


def validate_cast_sequence(feature: dict[str, Any], group_id: str, events: list[dict[str, Any]]) -> bool:
    """A free-use cap only counts that route; spell-slot events use the separate slot route."""
    group = next((item for item in feature["selection_groups"] if item["group_id"] == group_id), None)
    if group is None:
        return False
    routes = {route["route_id"]: route for route in group["casting_routes"]}
    route_uses: dict[tuple[str, str], int] = {}
    for event in events:
        route = routes.get(event["route_id"])
        if route is None:
            return False
        if route["kind"] == "limited_free_cast":
            cycle = event.get("recharge_cycle")
            if not cycle:
                return False
            key = (route["route_id"], cycle)
            route_uses[key] = route_uses.get(key, 0) + 1
            if route_uses[key] > route["use_limit"]["count"]:
                return False
        elif route["kind"] not in {"spell_slot", "at_will", "ritual"}:
            return False
    return True


schema = load(SCHEMA_PATH)
fixtures = load(FIXTURES_PATH)
lock = load(LOCK_PATH)
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema, format_checker=FormatChecker())

errors = sorted(validator.iter_errors(envelope(fixtures["feature_examples"])), key=lambda e: list(e.path))
if errors:
    raise SystemExit("Feature examples invalid: " + "; ".join(e.message for e in errors))

features = {feature["feature_id"]: feature for feature in fixtures["feature_examples"]}
if len(features) != len(fixtures["feature_examples"]):
    raise SystemExit("Duplicate feature_id in 1.1 fixtures")

general_failures = []
for feature in fixtures["feature_examples"]:
    problems = validate_feature_semantics(feature)
    if problems:
        general_failures.append(feature["feature_id"] + ": " + " | ".join(problems))
if general_failures:
    raise SystemExit("General feature semantic failures: " + " || ".join(general_failures))

for case in fixtures["positive_selection_cases"]:
    if not validate_selection(features[case["feature_id"]], case["selected_spells"]):
        raise SystemExit("Expected-valid selection failed: " + case["id"])
for case in fixtures["negative_selection_cases"]:
    if validate_selection(features[case["feature_id"]], case["selected_spells"]):
        raise SystemExit("Expected-invalid selection passed: " + case["id"])

schema_negative_passed = 0
for case in fixtures["negative_feature_fixtures"]:
    if not list(validator.iter_errors(envelope([case["feature"]]))):
        raise SystemExit("Expected-invalid feature passed schema: " + case["id"])
    schema_negative_passed += 1

semantic_negative_passed = 0
for case in fixtures["negative_semantic_fixtures"]:
    if list(validator.iter_errors(envelope([case["feature"]]))):
        raise SystemExit("Semantic negative must remain structurally valid: " + case["id"])
    if not validate_feature_semantics(case["feature"]):
        raise SystemExit("Expected semantic violation not detected: " + case["id"])
    semantic_negative_passed += 1

art = features[ARTIFICER_INITIATE_ID]
art_group = next(group for group in art["selection_groups"] if group["group_id"] == "one_first_level_spell")
art_routes = {route["route_id"]: route for route in art_group["casting_routes"]}
free_route = art_routes.get("free_once_per_long_rest")
slot_route = art_routes.get("spell_slot")
if free_route is None or slot_route is None:
    raise SystemExit("Artificer Initiate requires independent free-cast and spell-slot routes")
if free_route != {
    "route_id":"free_once_per_long_rest","kind":"limited_free_cast",
    "use_limit":{"count":1,"scope":"per_spell"},
    "recharge":{"kind":"long_rest","pool":"per_spell"},"cast_at_level":None
}:
    raise SystemExit("Artificer Initiate free route differs from TCoE p.79")
if slot_route != {
    "route_id":"spell_slot","kind":"spell_slot","use_limit":None,"recharge":None,"cast_at_level":None
}:
    raise SystemExit("Artificer Initiate slot route must not inherit the free-use counter")
if art["casting_routes"]:
    raise SystemExit("Artificer Initiate feature-level casting_routes must be empty")

casting_positive = casting_negative = 0
for case in fixtures["casting_route_cases"]:
    valid = validate_cast_sequence(features[case["feature_id"]], case["group_id"], case["events"])
    if case["expected_valid"] and valid:
        casting_positive += 1
    elif not case["expected_valid"] and not valid:
        casting_negative += 1
    else:
        raise SystemExit("Casting route case failed: " + case["id"])

ek = features["fighter.eldritch_knight.spellcasting_level_3"]
at = features["rogue.arcane_trickster.spellcasting_level_3"]
assert [group["count"] for group in ek["selection_groups"]] == [2, 1]
assert ek["selection_groups"][0]["filters"]["allowed_schools"] == ["abjuration", "evocation"]
assert ek["selection_groups"][1]["filters"]["allowed_schools"] == []
assert [group["count"] for group in at["selection_groups"]] == [2, 1]
assert at["selection_groups"][0]["filters"]["allowed_schools"] == ["enchantment", "illusion"]
assert art["selection_groups"][0]["casting_routes"][0]["kind"] == "at_will"

warlock = features["warlock.fiend.expanded_spell_list"]
assert warlock["access"]["behaviors"] == ["class_list_expansion"]
assert warlock["access"]["class_list_expansion"]["automatically_learned"] is False
assert warlock["access"]["class_list_expansion"]["automatically_prepared"] is False
assert warlock["access"]["accounting"]["counts_toward_known_limit"] is False
assert warlock["fixed_spell_ids"] == ["burning_hands", "command"]
assert warlock["casting_routes"] == []

domain = features["cleric.life_domain.domain_spells"]
assert "always_prepared" in domain["access"]["behaviors"]
assert domain["access"]["accounting"]["counts_toward_prepared_limit"] is False
assert domain["spell_class_identity"] == {"mode":"explicit_class","class_id":"Cleric","unresolved_reason":None}

ritual = features["feat.ritual_caster_2014"]
assert ritual["access"]["behaviors"] == ["ritual_book_entry"]
assert ritual["access"]["accounting"]["ritual_only"] is True
assert ritual["selection_groups"][0]["filters"]["requires_ritual_tag"] is True
assert ritual["selection_groups"][0]["casting_routes"][0]["kind"] == "ritual"

tiefling = features["race.tiefling.infernal_legacy.hellish_rebuke"]
assert tiefling["acquisition"]["type"] == "character_creation"
assert tiefling["availability_trigger"]["type"] == "character_level"
assert tiefling["availability_trigger"]["level"] == 3
assert tiefling["casting_routes"][0]["cast_at_level"] == 2
assert tiefling["casting_routes"][0]["use_limit"]["count"] == 1
assert tiefling["casting_routes"][0]["recharge"]["kind"] == "long_rest"

drow = features["race.drow.drow_magic.faerie_fire"]
assert drow["acquisition"]["type"] == "character_creation"
assert drow["availability_trigger"]["type"] == "character_level"
assert drow["availability_trigger"]["level"] == 3
assert drow["casting_routes"][0]["kind"] == "limited_free_cast"

additional = features["ranger.gloom_stalker.additional_spell_disguise_self"]
assert "additional_known_spell" in additional["access"]["behaviors"]
assert additional["access"]["accounting"]["counts_toward_known_limit"] is False
assert additional["spell_class_identity"]["class_id"] == "Ranger"

assert schema["$defs"]["classId"]["enum"].count("Artificer") == 1
assert schema["$defs"]["classId"]["enum"].count("Wizard") == 1

protected = lock["protected_git_blob_sha1"]
for relative_path, expected_sha in protected.items():
    actual_sha = git_blob_sha1(ROOT / relative_path)
    if actual_sha != expected_sha:
        raise SystemExit("Protected file changed: " + relative_path + " expected=" + expected_sha + " actual=" + actual_sha)
cantrip_batches = [path for path in protected if path.startswith("SPELLS/batches/batch-") and path.endswith(".json")]
if len(cantrip_batches) != 7:
    raise SystemExit("Protection lock must cover all seven cantrip batch files")

print("Draft 2020-12 meta-schema: PASS (1/1)")
print("1.1 feature examples: PASS (" + str(len(features)) + "/" + str(len(features)) + ")")
print("General feature semantic validation: PASS (" + str(len(features)) + "/" + str(len(features)) + ")")
print("Positive selection fixtures: PASS (" + str(len(fixtures["positive_selection_cases"])) + "/" + str(len(fixtures["positive_selection_cases"])) + ")")
print("Negative selection fixtures: PASS (" + str(len(fixtures["negative_selection_cases"])) + "/" + str(len(fixtures["negative_selection_cases"])) + ")")
print("Negative schema fixtures: PASS (" + str(schema_negative_passed) + "/" + str(schema_negative_passed) + ")")
print("Negative general-semantic fixtures: PASS (" + str(semantic_negative_passed) + "/" + str(semantic_negative_passed) + ")")
print("Artificer Initiate casting-route tests: PASS (" + str(casting_positive) + " positive, " + str(casting_negative) + " negative)")
print("Warlock expansion, Domain accounting, Ritual Caster, racial innate casting, and additional-known semantics: PASS")
print("Accepted spell.schema.1.2.0 + seven cantrip batch blob lock: PASS (" + str(len(protected)) + "/" + str(len(protected)) + ")")
