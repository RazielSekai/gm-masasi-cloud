#!/usr/bin/env python3
from __future__ import annotations
import copy,json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[2]
PRE=ROOT/"SPELLS/inventory/level-01-access-audit-preflight.json"
CM=ROOT/"SPELLS/inventory/class-spell-level-access-matrix-2014.json"
MATRIX=ROOT/"SPELLS/inventory/level-01-access-audit-matrix.1.0.0.json"
CASES=ROOT/"SPELLS/tests/level01-access-audit-cases.json"

def load(p):
    return json.loads(p.read_text(encoding="utf-8"))

def require(value,message):
    if not value:
        raise AssertionError(message)

def source_ok(route):
    evidence=route.get("source_evidence",[])
    return bool(evidence) and all(item.get("book") and item.get("page") is not None for item in evidence)


CLASS_SPELLCASTING_ABILITIES = {
    "Bard": "Charisma",
    "Cleric": "Wisdom",
    "Druid": "Wisdom",
    "Sorcerer": "Charisma",
    "Warlock": "Charisma",
    "Wizard": "Intelligence",
}
OPTIONAL_DM_APPROVAL_FEATURES = {
    "cleric.death_domain.domain_spells",
    "paladin.oathbreaker.oath_spells",
}
FEATURE_PARITY_FIELDS = (
    "owner",
    "acquisition",
    "access_behavior",
    "spell_class_identity",
    "casting_ability",
    "accounting",
    "casting_routes",
    "optional_source_option",
)

def feature_id_for_route(route):
    parts = route["access_id"].split("::", 1)
    require(len(parts) == 2 and parts[1], "invalid feature access_id: " + route["access_id"])
    return parts[1]

def routes_for_feature(matrix, feature_id):
    return [
        (spell, route)
        for spell in matrix["spells"]
        for route in spell["feature_access"]
        if feature_id_for_route(route) == feature_id
    ]

def validate_feature_specific_semantics(matrix, definitions):
    definition_by_id = {item["feature_id"]: item for item in definitions}

    # A. This flag means explicit DM approval language in the feature's own source,
    # not "published outside the PHB" and not campaign source availability.
    for feature_id, feature in definition_by_id.items():
        expected = feature_id in OPTIONAL_DM_APPROVAL_FEATURES
        require(feature.get("optional_source_option") is expected,
                "optional_source_option source semantics: " + feature_id)
        for _spell, route in routes_for_feature(matrix, feature_id):
            require(route.get("optional_source_option") is expected,
                    "optional_source_option route semantics: " + route["access_id"])

    # B. Source-list selection and resulting class identity are separate dimensions.
    # Magic Initiate explicitly follows the selected class list.
    magic_id = "feat.magic_initiate_2014"
    magic = definition_by_id[magic_id]
    require(magic["spell_class_identity"]["mode"] == "selected_source_list" and
            magic["spell_class_identity"]["class_id"] is None and
            bool(magic["spell_class_identity"].get("unresolved_reason")),
            "Magic Initiate identity must be selected_source_list")
    require(magic["casting_ability"]["mode"] == "selected_source_list" and
            magic["casting_ability"]["ability"] is None,
            "Magic Initiate ability must follow selected source list")
    magic_eligible = set(magic["selection"]["groups"][0]["eligible_lists"])
    for spell, route in routes_for_feature(matrix, magic_id):
        selected = route["selected_from"]
        require(selected["mode"] == "source_list_selection" and
                isinstance(selected["class_ids"], list) and bool(selected["class_ids"]),
                route["access_id"] + ": Magic Initiate selected source list")
        require(set(selected["class_ids"]) <= magic_eligible,
                route["access_id"] + ": Magic Initiate selected list outside feat options")
        ability = route["casting_ability"]
        require(ability["mode"] == "selected_source_list" and ability["ability"] is None,
                route["access_id"] + ": Magic Initiate ability mode")
        for class_id in selected["class_ids"]:
            require(class_id in CLASS_SPELLCASTING_ABILITIES and
                    CLASS_SPELLCASTING_ABILITIES[class_id] in ability["allowed_abilities"],
                    route["access_id"] + ": Magic Initiate ability does not cover selected class")

    # Ritual Caster chooses one class list and takes its ability, but the text does
    # not expressly turn the resulting entries into spells of that class.
    ritual_id = "feat.ritual_caster_2014"
    ritual = definition_by_id[ritual_id]
    require(ritual["spell_class_identity"]["mode"] == "unresolved" and
            ritual["spell_class_identity"]["class_id"] is None and
            bool(ritual["spell_class_identity"].get("unresolved_reason")),
            "Ritual Caster result identity must remain unresolved")
    require(ritual["casting_ability"]["mode"] == "selected_source_list" and
            ritual["casting_ability"]["ability"] is None,
            "Ritual Caster ability must follow selected source list")
    ritual_eligible = set(ritual["selection"]["groups"][0]["eligible_lists"])
    for spell, route in routes_for_feature(matrix, ritual_id):
        selected = route["selected_from"]
        require(selected["mode"] == "source_list_selection" and
                isinstance(selected["class_ids"], list) and bool(selected["class_ids"]),
                route["access_id"] + ": Ritual Caster selected source list")
        require(set(selected["class_ids"]) <= ritual_eligible,
                route["access_id"] + ": Ritual Caster selected list outside feat options")
        ability = route["casting_ability"]
        require(ability["mode"] == "selected_source_list" and ability["ability"] is None,
                route["access_id"] + ": Ritual Caster ability mode")
        for class_id in selected["class_ids"]:
            require(class_id in CLASS_SPELLCASTING_ABILITIES and
                    CLASS_SPELLCASTING_ABILITIES[class_id] in ability["allowed_abilities"],
                    route["access_id"] + ": Ritual Caster ability does not cover selected class")
        require(route["spell_class_identity"]["mode"] == "unresolved" and
                route["spell_class_identity"]["class_id"] is None and
                bool(route["spell_class_identity"].get("unresolved_reason")),
                route["access_id"] + ": Ritual Caster identity was guessed")
        require(route["ritual_only"] is True and spell["ritual_tag"] is True,
                route["access_id"] + ": Ritual Caster must remain ritual-only")

    # Book of Ancient Secrets allows ritual entries from different class lists.
    book_id = "warlock.book_of_ancient_secrets"
    book = definition_by_id[book_id]
    require(book["selection"]["groups"][0]["eligible_lists"] == "any_class_spell_list" and
            book["selection"]["filters"].get("lists_may_differ") is True,
            "Book of Ancient Secrets must permit different class lists")
    require(book["spell_class_identity"]["mode"] == "unresolved" and
            book["spell_class_identity"]["class_id"] is None and
            bool(book["spell_class_identity"].get("unresolved_reason")),
            "Book of Ancient Secrets result identity must remain unresolved")
    require(book["casting_ability"]["mode"] == "unresolved" and
            book["casting_ability"]["ability"] is None,
            "Book of Ancient Secrets casting ability must remain unresolved")
    for spell, route in routes_for_feature(matrix, book_id):
        require(route["selected_from"]["mode"] == "any_class_spell_list",
                route["access_id"] + ": Book of Ancient Secrets source list")
        require(route["spell_class_identity"]["mode"] == "unresolved" and
                route["spell_class_identity"]["class_id"] is None and
                bool(route["spell_class_identity"].get("unresolved_reason")),
                route["access_id"] + ": Book of Ancient Secrets identity was guessed")
        require(route["casting_ability"]["mode"] == "unresolved" and
                route["casting_ability"]["ability"] is None,
                route["access_id"] + ": Book of Ancient Secrets ability was guessed")
        require(route["ritual_only"] is True and spell["ritual_tag"] is True,
                route["access_id"] + ": Book of Ancient Secrets must remain ritual-only")

    # Fey Touched and Shadow Touched are school-filtered, not class-list-filtered.
    touched = {
        "feat.fey_touched": {"divination", "enchantment"},
        "feat.shadow_touched": {"illusion", "necromancy"},
    }
    for feature_id, schools in touched.items():
        feature = definition_by_id[feature_id]
        group = feature["selection"]["groups"][0]
        require(group["eligible_lists"] == "no_class_list_requirement_in_source_text" and
                set(group["filters"]["allowed_schools"]) == schools,
                feature_id + ": source selection must be school-only")
        require(feature["spell_class_identity"]["mode"] == "unresolved" and
                feature["spell_class_identity"]["class_id"] is None and
                bool(feature["spell_class_identity"].get("unresolved_reason")),
                feature_id + ": result identity must remain unresolved")
        require(feature["casting_ability"]["mode"] == "feat_ability_choice" and
                feature["casting_ability"]["ability"] is None and
                set(feature["casting_ability"]["allowed_abilities"]) ==
                {"Intelligence", "Wisdom", "Charisma"},
                feature_id + ": ability must be the feat ability choice")
        for _spell, route in routes_for_feature(matrix, feature_id):
            require(route["selected_from"]["mode"] == "no_class_list_requirement_in_source_text",
                    route["access_id"] + ": invented class-list requirement")
            require(route["spell_class_identity"]["mode"] == "unresolved" and
                    route["spell_class_identity"]["class_id"] is None and
                    bool(route["spell_class_identity"].get("unresolved_reason")),
                    route["access_id"] + ": unresolved identity was filled")
            require(route["casting_ability"]["mode"] == "feat_ability_choice" and
                    route["casting_ability"]["ability"] is None,
                    route["access_id"] + ": wrong touched-feat casting ability mode")

    # Artificer Initiate explicitly selects the Artificer list and Intelligence,
    # but does not expressly assign Artificer spell identity.
    artificer_id = "feat.artificer_initiate_2014"
    artificer = definition_by_id[artificer_id]
    require(artificer["selection"]["groups"][0]["eligible_lists"] == ["Artificer"],
            "Artificer Initiate must select the Artificer list")
    require(artificer["spell_class_identity"]["mode"] == "unresolved" and
            artificer["spell_class_identity"]["class_id"] is None and
            bool(artificer["spell_class_identity"].get("unresolved_reason")),
            "Artificer Initiate result identity must remain unresolved")
    require(artificer["casting_ability"]["mode"] == "fixed" and
            artificer["casting_ability"]["ability"] == "Intelligence",
            "Artificer Initiate must use Intelligence")
    require(artificer["accounting"]["counts_toward_known_limit"] is None and
            artificer["accounting"]["counts_toward_prepared_limit"] is None,
            "Artificer Initiate known/prepared accounting must remain unresolved")
    for _spell, route in routes_for_feature(matrix, artificer_id):
        require(route["selected_from"]["mode"] == "specific_class_list" and
                route["selected_from"]["class_ids"] == ["Artificer"],
                route["access_id"] + ": Artificer Initiate source list")
        require(route["spell_class_identity"]["mode"] == "unresolved" and
                route["spell_class_identity"]["class_id"] is None and
                bool(route["spell_class_identity"].get("unresolved_reason")),
                route["access_id"] + ": Artificer Initiate result identity was guessed")
        require(route["casting_ability"]["mode"] == "fixed" and
                route["casting_ability"]["ability"] == "Intelligence",
                route["access_id"] + ": Artificer Initiate ability must be Intelligence")
        require(route["accounting"]["counts_toward_known_limit"] is None and
                route["accounting"]["counts_toward_prepared_limit"] is None,
                route["access_id"] + ": Artificer Initiate accounting was guessed")
        kinds = [cast["kind"] for cast in route["casting_routes"]]
        require("limited_free_cast" in kinds and "spell_slot" in kinds,
                route["access_id"] + ": free and any-slot routes must be separate")

    # Aberrant Dragonmark selects from the Sorcerer list and uses Constitution,
    # but the source does not explicitly classify the spell as a Sorcerer spell.
    dragonmark_id = "feat.aberrant_dragonmark"
    dragonmark = definition_by_id[dragonmark_id]
    require(dragonmark["selection"]["groups"][0]["eligible_lists"] == ["Sorcerer"],
            "Aberrant Dragonmark must select the Sorcerer list")
    require(dragonmark["spell_class_identity"]["mode"] == "unresolved" and
            dragonmark["spell_class_identity"]["class_id"] is None and
            bool(dragonmark["spell_class_identity"].get("unresolved_reason")),
            "Aberrant Dragonmark result identity must remain unresolved")
    require(dragonmark["casting_ability"]["mode"] == "fixed" and
            dragonmark["casting_ability"]["ability"] == "Constitution",
            "Aberrant Dragonmark must use Constitution")
    for _spell, route in routes_for_feature(matrix, dragonmark_id):
        require(route["spell_class_identity"]["mode"] == "unresolved" and
                route["spell_class_identity"]["class_id"] is None and
                bool(route["spell_class_identity"].get("unresolved_reason")),
                route["access_id"] + ": Aberrant Dragonmark identity was guessed")
        require(route["casting_ability"]["mode"] == "fixed" and
                route["casting_ability"]["ability"] == "Constitution",
                route["access_id"] + ": Aberrant Dragonmark ability must be Constitution")
        require(not any(cast["kind"] == "spell_slot" for cast in route["casting_routes"]),
                route["access_id"] + ": Aberrant Dragonmark has no source-defined slot route")

    # Intentional source-list/result-identity divergence: Divine Soul's Cleric-list
    # spells become Sorcerer spells; Magical Secrets become Bard spells.
    divine_id = "sorcerer.divine_soul.divine_magic"
    divine = definition_by_id[divine_id]
    require(set(divine["selection"]["eligible_lists"]) == {"Cleric", "Sorcerer"} and
            divine["spell_class_identity"]["mode"] == "explicit_class" and
            divine["spell_class_identity"]["class_id"] == "Sorcerer",
            "Divine Soul source-list/result identity rule")
    for _spell, route in routes_for_feature(matrix, divine_id):
        identity = route["spell_class_identity"]
        require(identity["mode"] == "explicit_class" and identity["class_id"] == "Sorcerer",
                route["access_id"] + ": Divine Soul result must be Sorcerer")
        selected = route["selected_from"].get("class_ids", [])
        if isinstance(selected, list) and "Cleric" in selected:
            require(route["casting_ability"]["ability"] == "Charisma",
                    route["access_id"] + ": Divine Soul Cleric-list spell uses Sorcerer Charisma")

    for feature_id in ("bard.magical_secrets", "bard.college_of_lore.additional_magical_secrets"):
        feature = definition_by_id[feature_id]
        require(feature["spell_class_identity"]["mode"] == "explicit_class" and
                feature["spell_class_identity"]["class_id"] == "Bard",
                feature_id + ": Magical Secrets result must be Bard")
        for _spell, route in routes_for_feature(matrix, feature_id):
            require(route["spell_class_identity"]["mode"] == "explicit_class" and
                    route["spell_class_identity"]["class_id"] == "Bard",
                    route["access_id"] + ": Magical Secrets result must be Bard")

def validate_positive_case(pre, cm, matrix, stats, case_id):
    definitions = {item["feature_id"]: item for item in matrix["feature_definitions"]}
    direct = [route for spell in matrix["spells"] for route in spell["direct_class_access"]]
    features = [route for spell in matrix["spells"] for route in spell["feature_access"]]

    if case_id == "all_72_spells":
        require(stats["spells"] == 72, "positive all_72_spells")
    elif case_id == "all_56_hints":
        require(stats["hints"] == 56, "positive all_56_hints")
    elif case_id == "paladin_ranger_level_2":
        require(all(route["acquisition"]["level"] == 2 for route in direct
                    if route["owner"]["class_id"] in {"Paladin", "Ranger"}),
                "positive paladin_ranger_level_2")
    elif case_id == "domain_oath_accounting":
        rows = [route for route in features if route["access_behavior"] == "always_prepared"]
        require(bool(rows) and all(
            route["spell_class_identity"]["mode"] == "explicit_class" and
            route["spell_class_identity"]["class_id"] == route["owner"]["class_id"] and
            route["accounting"]["counts_toward_prepared_limit"] is False
            for route in rows), "positive domain_oath_accounting")
    elif case_id == "warlock_expansion_semantics":
        rows = [route for route in features if route["access_behavior"] == "class_list_expansion"]
        require(bool(rows) and all(
            route["spell_class_identity"]["class_id"] == "Warlock" and
            route["accounting"]["automatically_learned"] is False and
            route["accounting"]["automatically_prepared"] is False
            for route in rows), "positive warlock_expansion_semantics")
    elif case_id == "divine_soul_affinity_one_choice":
        rows = [feature for fid, feature in definitions.items() if ".divine_soul.affinity_" in fid]
        require(len(rows) == 5 and all(
            len(feature["selection"].get("feature_spell_ids", [])) == 1 and
            feature["accounting"]["counts_toward_known_limit"] is False
            for feature in rows), "positive divine_soul_affinity_one_choice")
    elif case_id == "artificer_free_and_slot_route":
        rows = routes_for_feature(matrix, "feat.artificer_initiate_2014")
        require(bool(rows) and all(
            {cast["kind"] for cast in route["casting_routes"]} >= {"limited_free_cast", "spell_slot"}
            for _spell, route in rows), "positive artificer_free_and_slot_route")
    elif case_id == "tiefling_cast_at_2":
        rows = [route for spell in matrix["spells"] if spell["spell_id"] == "hellish_rebuke"
                for route in spell["feature_access"] if route["owner"].get("race_id") == "tiefling"]
        require(bool(rows) and all(route["cast_at_level"] == 2 for route in rows),
                "positive tiefling_cast_at_2")
    elif case_id == "githzerai_wisdom":
        rows = [route for spell in matrix["spells"] if spell["spell_id"] == "shield"
                for route in spell["feature_access"] if route["owner"].get("race_id") == "githzerai"]
        require(bool(rows) and all(route["casting_ability"]["ability"] == "Wisdom" for route in rows),
                "positive githzerai_wisdom")
    elif case_id == "touched_feats_school_only":
        for feature_id in ("feat.fey_touched", "feat.shadow_touched"):
            feature = definitions[feature_id]
            require(feature["selection"]["groups"][0]["eligible_lists"] ==
                    "no_class_list_requirement_in_source_text",
                    "positive touched_feats_school_only: " + feature_id)
    elif case_id == "ritual_tagged_spell_only":
        rows = [(spell, route) for spell in matrix["spells"] for route in spell["feature_access"]
                if route["access_behavior"] == "ritual_book_entry"]
        require(bool(rows) and all(spell["ritual_tag"] is True and route["ritual_only"] is True
                                   for spell, route in rows),
                "positive ritual_tagged_spell_only")
    elif case_id == "optional_source_option_source_semantics":
        require(all(feature["optional_source_option"] is
                    (feature["feature_id"] in OPTIONAL_DM_APPROVAL_FEATURES)
                    for feature in matrix["feature_definitions"]),
                "positive optional_source_option_source_semantics")
    elif case_id == "feature_route_definition_parity_486":
        by_id = {feature["feature_id"]: feature for feature in matrix["feature_definitions"]}
        require(len(features) == 486 and all(
            all(route[field] == by_id[feature_id_for_route(route)][field]
                for field in FEATURE_PARITY_FIELDS)
            for route in features), "positive feature_route_definition_parity_486")
    elif case_id == "feature_specific_class_identity":
        validate_feature_specific_semantics(matrix, matrix["feature_definitions"])
    elif case_id == "selected_class_spellcasting_ability":
        validate_feature_specific_semantics(matrix, matrix["feature_definitions"])
    elif case_id == "unresolved_fields_preserved":
        validate_feature_specific_semantics(matrix, matrix["feature_definitions"])
    else:
        raise AssertionError("unknown positive case: " + case_id)
    return True


def validate(pre,cm,matrix):
    original={row["spell_id"]:row for row in pre["records"]}
    spell_rows=matrix["spells"]
    spell_ids=[row["spell_id"] for row in spell_rows]
    require(len(original)==72 and len(spell_rows)==72 and len(set(spell_ids))==72 and set(spell_ids)==set(original),
            "72-spell inventory coverage/uniqueness")
    class_rows={row["id"]:row for row in cm["spells"] if row["spell_level"]==1}
    all_access_ids=[]
    direct_count=feature_count=0

    # Feature definition-level invariants, not only hard-coded named fixtures.
    definitions=matrix["feature_definitions"]
    definition_ids=[item["feature_id"] for item in definitions]
    require(len(definition_ids)==len(set(definition_ids)),"duplicate feature_definition feature_id")
    definition_by_id={item["feature_id"]:item for item in definitions}
    for feature_id,feature in definition_by_id.items():
        expected_optional=feature_id in OPTIONAL_DM_APPROVAL_FEATURES
        require(feature.get("optional_source_option") is expected_optional,
                "optional_source_option source semantics: "+feature_id)
    for feature in definitions:
        selection=feature.get("selection",{})
        groups=selection.get("groups",[])
        group_ids=[group.get("group_id") for group in groups]
        require(len(group_ids)==len(set(group_ids)),"duplicate group_id in "+feature["feature_id"])
        if selection.get("type")=="selection_groups":
            require(isinstance(selection.get("count"),int),"selection_groups needs integer total: "+feature["feature_id"])
            require(sum(group.get("count",0) for group in groups)==selection["count"],
                    "selection group count sum mismatch: "+feature["feature_id"])
        owner=feature["owner"]
        acquisition=feature["acquisition"]
        if owner["scope"] in {"class","subclass"} and acquisition["trigger"]=="class_level":
            require(acquisition["class_id"]==owner["class_id"],
                    "class-level acquisition does not match owner class: "+feature["feature_id"])
        if owner["scope"]=="race":
            require(acquisition["trigger"]=="character_creation","race feature must be acquired at creation: "+feature["feature_id"])
        if owner["scope"]=="feat":
            require(acquisition["trigger"]=="feat_selection" and acquisition["feat_id"]==owner["feat_id"],
                    "feat acquisition mismatch: "+feature["feature_id"])
        ident=feature["spell_class_identity"]
        if feature["access_behavior"] in {"always_prepared","class_list_expansion","additional_known_spell"}:
            require(ident["mode"]=="explicit_class" and ident["class_id"]==owner["class_id"],
                    "owner/result class mismatch: "+feature["feature_id"])
        for cast in feature["casting_routes"]:
            if cast["kind"]=="limited_free_cast":
                require(cast.get("use_limit") and cast.get("recharge"),"limited route missing limit/recharge: "+feature["feature_id"])
                require(cast["use_limit"]["scope"]==cast["recharge"]["pool"],
                        "use-limit scope/recharge pool mismatch: "+feature["feature_id"])
            else:
                require(cast.get("use_limit") is None and cast.get("recharge") is None,
                        "non-limited route has free-use counter: "+feature["feature_id"])

    for spell in spell_rows:
        preflight=original[spell["spell_id"]]
        source_row=class_rows[spell["spell_id"]]
        require(spell["spell_level"]==1 and spell["school"]==preflight["school"],spell["spell_id"]+": level/school")
        require(spell["spell_source"]["book"]==preflight["spell_source"]["book"] and
                spell["spell_source"]["page"]==preflight["spell_source"]["page"],spell["spell_id"]+": spell source/page")
        require(spell["direct_class_list_ids"]==preflight["direct_class_list_ids"] and
                spell["ritual_tag"]==preflight["ritual_tag"],spell["spell_id"]+": direct list/ritual tag")

        expected={item["class_id"]:item for item in source_row["direct_class_access"]}
        route_classes=[item["owner"]["class_id"] for item in spell["direct_class_access"]]
        require(len(route_classes)==len(set(route_classes)) and set(route_classes)==set(expected),
                spell["spell_id"]+": direct class route set")

        for route in spell["direct_class_access"]:
            all_access_ids.append(route["access_id"])
            direct_count+=1
            class_id=route["owner"]["class_id"]
            require(route["verification_status"]=="verified" and route["owner"]["scope"]=="class",
                    route["access_id"]+": direct owner/status")
            require(route["acquisition"]["trigger"]=="class_level" and route["acquisition"]["class_id"]==class_id,
                    route["access_id"]+": direct acquisition owner")
            require(route["spell_class_identity"]["mode"]=="explicit_class" and
                    route["spell_class_identity"]["class_id"]==class_id,route["access_id"]+": direct result class")
            require(route["acquisition"]["level"]==expected[class_id]["minimum_single_class_class_level"],
                    route["access_id"]+": class-level threshold")
            require((route["casting_ability"]["ability"] or "").casefold()==
                    expected[class_id]["spellcasting_ability"].casefold(),route["access_id"]+": casting ability")
            require(source_ok(route),route["access_id"]+": missing direct primary source/page")
            if class_id in {"Paladin","Ranger"}:
                require(route["acquisition"]["level"]==2,route["access_id"]+": Paladin/Ranger casting begins at class 2")
            if class_id=="Wizard":
                require(route["accounting"]["spellbook_entry"] is True and
                        route["accounting"]["counts_toward_prepared_limit"]=="only_when_prepared",
                        route["access_id"]+": spellbook/preparation accounting")
            if spell["ritual_tag"] and class_id in {"Bard","Cleric","Druid","Wizard"}:
                require(route["accounting"]["ritual_casting"] is True,route["access_id"]+": class ritual eligibility")

        feature_access_ids=[item["access_id"] for item in spell["feature_access"]]
        require(len(feature_access_ids)==len(set(feature_access_ids)),spell["spell_id"]+": duplicate feature access id")
        for route in spell["feature_access"]:
            all_access_ids.append(route["access_id"])
            feature_count+=1
            feature_id=feature_id_for_route(route)
            require(feature_id in definition_by_id,route["access_id"]+": feature definition missing")
            definition=definition_by_id[feature_id]
            for field in FEATURE_PARITY_FIELDS:
                require(route.get(field)==definition.get(field),
                        route["access_id"]+": feature definition/route mismatch for "+field)
            require(route["verification_status"]=="verified" and source_ok(route),
                    route["access_id"]+": feature status/source page")
            owner=route["owner"]
            require(owner["scope"] in {"class","subclass","race","feat"},route["access_id"]+": owner scope")
            if owner["scope"] in {"class","subclass"} and route["acquisition"]["trigger"]=="class_level":
                require(route["acquisition"]["class_id"]==owner["class_id"],route["access_id"]+": owner/acquisition class")
            if owner["scope"]=="race":
                require(route["acquisition"]["trigger"]=="character_creation",route["access_id"]+": race acquisition")
            if owner["scope"]=="feat":
                require(route["acquisition"]["trigger"]=="feat_selection" and route["acquisition"]["feat_id"]==owner["feat_id"],
                        route["access_id"]+": feat acquisition")
            identity=route["spell_class_identity"]
            require(identity["mode"] in {"explicit_class","selected_source_list","unresolved","not_applicable"},
                    route["access_id"]+": identity mode")
            if route["access_behavior"]=="always_prepared":
                require(identity["mode"]=="explicit_class" and identity["class_id"]==owner["class_id"],
                        route["access_id"]+": Domain/Oath owner/result identity")
                require(route["accounting"]["counts_toward_prepared_limit"] is False,
                        route["access_id"]+": Domain/Oath prepared limit")
            if route["access_behavior"]=="class_list_expansion":
                require(identity["mode"]=="explicit_class" and identity["class_id"]=="Warlock",
                        route["access_id"]+": patron result identity")
                require(route["accounting"]["automatically_learned"] is False and
                        route["accounting"]["automatically_prepared"] is False,
                        route["access_id"]+": patron spells are not automatic")
            if route["access_behavior"]=="additional_known_spell":
                require(route["accounting"]["counts_toward_known_limit"] is False,
                        route["access_id"]+": Ranger additional spell known count")
            if route["access_behavior"]=="ritual_book_entry":
                require(route["ritual_only"] is True and spell["ritual_tag"] is True,
                        route["access_id"]+": ritual-only book route needs ritual spell")
            if owner.get("feat_id") in {"fey_touched","shadow_touched"}:
                require(route["selected_from"]["mode"]=="no_class_list_requirement_in_source_text",
                        route["access_id"]+": no invented class-list requirement for Touched feat")
            if owner.get("subclass_id")=="eldritch_knight":
                require(route["selection"]["groups"][0]["filters"]["allowed_schools"]==["abjuration","evocation"],
                        route["access_id"]+": Eldritch Knight school filter")
            if owner.get("subclass_id")=="arcane_trickster":
                require(route["selection"]["groups"][0]["filters"]["allowed_schools"]==["enchantment","illusion"],
                        route["access_id"]+": Arcane Trickster school filter")
            groups=route.get("selection",{}).get("groups",[])
            group_ids=[group.get("group_id") for group in groups]
            require(len(group_ids)==len(set(group_ids)),route["access_id"]+": duplicate selection group id")
            if route.get("selection",{}).get("type")=="selection_groups":
                require(sum(group.get("count",0) for group in groups)==route["selection"]["count"],
                        route["access_id"]+": group count does not equal selection total")
            for cast in route["casting_routes"]:
                if cast["kind"]=="limited_free_cast":
                    require(cast.get("use_limit") and cast.get("recharge"),route["access_id"]+": free route fields")
                    require(cast["use_limit"]["scope"]==cast["recharge"]["pool"],route["access_id"]+": use/recharge alignment")
                else:
                    require(cast.get("use_limit") is None and cast.get("recharge") is None,
                            route["access_id"]+": non-limited route cannot inherit free-use counter")

    require(len(all_access_ids)==len(set(all_access_ids)),"duplicate access_id across matrix")
    validate_feature_specific_semantics(matrix,definitions)
    hints=matrix["hint_audit"]
    hint_ids=[item["hint_id"] for item in hints]
    require(len(hints)==56 and len(set(hint_ids))==56,"56 Kanguen hint occurrences")
    for hint in hints:
        require(hint["outcome"] in {"verified","corrected","rejected","unresolved"} and hint["spell_id"] in original,
                hint["hint_id"]+": missing/invalid outcome")
        if hint["outcome"] in {"verified","corrected"}:
            spell=next(item for item in spell_rows if item["spell_id"]==hint["spell_id"])
            require(hint["access_id"] and any(item["access_id"]==hint["access_id"] for item in spell["feature_access"]),
                    hint["hint_id"]+": matching route missing")
            require(hint.get("source_evidence") and hint["source_evidence"].get("page") is not None,
                    hint["hint_id"]+": hint primary source/page")
    for spell in spell_rows:
        require(spell["kanguen_hint_count"]==sum(item["spell_id"]==spell["spell_id"] for item in hints),
                spell["spell_id"]+": per-spell hint count")

    tiefling=next(route for spell in spell_rows if spell["spell_id"]=="hellish_rebuke"
                  for route in spell["feature_access"] if route["owner"].get("race_id")=="tiefling")
    githzerai=next(route for spell in spell_rows if spell["spell_id"]=="shield"
                   for route in spell["feature_access"] if route["owner"].get("race_id")=="githzerai")
    artificer=next(route for spell in spell_rows if spell["spell_id"]=="absorb_elements"
                   for route in spell["feature_access"] if route["owner"].get("feat_id")=="artificer_initiate_2014")
    require(tiefling["cast_at_level"]==2,"Infernal Legacy Hellish Rebuke must be cast at 2nd level")
    require(githzerai["casting_ability"]["ability"]=="Wisdom","MToF Githzerai Psionics uses Wisdom")
    require(artificer["spell_class_identity"]["mode"]=="unresolved","Artificer Initiate result class remains unresolved")
    require(any(item["kind"]=="limited_free_cast" for item in artificer["casting_routes"]) and
            any(item["kind"]=="spell_slot" for item in artificer["casting_routes"]),
            "Artificer Initiate free-use and spell-slot routes must be separate")
    return {"spells":len(spell_rows),"direct_routes":direct_count,"feature_routes":feature_count,
            "feature_definition_parity_routes":feature_count,"hints":len(hints),
            "ritual_tagged":sum(item["ritual_tag"] for item in spell_rows)}

def mutation_rejected(pre,cm,matrix,kind):
    changed=copy.deepcopy(matrix)
    if kind=="duplicate_spell":
        changed["spells"].append(copy.deepcopy(changed["spells"][0]))
    elif kind=="remove_spell":
        changed["spells"].pop()
    elif kind=="duplicate_access":
        changed["spells"][0]["direct_class_access"].append(copy.deepcopy(changed["spells"][0]["direct_class_access"][0]))
    elif kind=="remove_source_page":
        changed["spells"][0]["direct_class_access"][0]["source_evidence"][0]["page"]=None
    elif kind=="remove_hint_outcome":
        changed["hint_audit"][0]["outcome"]=None
    elif kind=="domain_identity":
        next(route for spell in changed["spells"] for route in spell["feature_access"]
             if route["access_behavior"]=="always_prepared")["spell_class_identity"]["class_id"]="Wizard"
    elif kind=="paladin_class_level":
        next(route for spell in changed["spells"] if "Paladin" in spell["direct_class_list_ids"]
             for route in spell["direct_class_access"] if route["owner"]["class_id"]=="Paladin")["acquisition"]["level"]=1
    elif kind=="nonritual_book_route":
        ritual_route=next(route for spell in changed["spells"] if spell["ritual_tag"] for route in spell["feature_access"]
                          if route["access_behavior"]=="ritual_book_entry")
        next(spell for spell in changed["spells"] if not spell["ritual_tag"])["feature_access"].append(copy.deepcopy(ritual_route))
    elif kind=="warlock_auto_learn":
        next(route for spell in changed["spells"] for route in spell["feature_access"]
             if route["access_behavior"]=="class_list_expansion")["accounting"]["automatically_learned"]=True
    elif kind=="ek_school_filter":
        next(route for spell in changed["spells"] for route in spell["feature_access"]
             if route["owner"].get("subclass_id")=="eldritch_knight")["selection"]["groups"][0]["filters"]["allowed_schools"]=[]
    elif kind=="fey_list_constraint":
        next(route for spell in changed["spells"] for route in spell["feature_access"]
             if route["owner"].get("feat_id")=="fey_touched")["selected_from"]["mode"]="any_class_list"
    elif kind=="artificer_identity":
        next(route for spell in changed["spells"] for route in spell["feature_access"]
             if route["owner"].get("feat_id")=="artificer_initiate_2014")["spell_class_identity"]={
                 "mode":"explicit_class","class_id":"Wizard","unresolved_reason":None}
    elif kind=="slot_route_limited":
        route=next(route for spell in changed["spells"] for route in spell["feature_access"]
                   if route["owner"].get("feat_id")=="artificer_initiate_2014")
        slot=next(cast for cast in route["casting_routes"] if cast["kind"]=="spell_slot")
        slot["use_limit"]={"count":1,"scope":"per_spell"}
        slot["recharge"]={"kind":"long_rest","pool":"per_spell"}
    elif kind=="duplicate_group_id":
        next(item for item in changed["feature_definitions"] if item["selection"].get("groups"))["selection"]["groups"].append(
            copy.deepcopy(next(item for item in changed["feature_definitions"] if item["selection"].get("groups"))["selection"]["groups"][0]))
    elif kind=="selection_count_sum":
        next(item for item in changed["feature_definitions"] if item["selection"].get("type")=="selection_groups")["selection"]["groups"][0]["count"]+=1
    elif kind=="owner_class_mismatch":
        next(item for item in changed["feature_definitions"] if item["access_behavior"]=="always_prepared")["acquisition"]["class_id"]="Wizard"

    elif kind=="optional_source_option":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="warlock.undying.expanded_spell_list")
        feature["optional_source_option"]=True
    elif kind=="feature_definition_route_mismatch":
        route=next(route for spell in changed["spells"] for route in spell["feature_access"])
        route["optional_source_option"]=not route["optional_source_option"]
    elif kind=="magic_initiate_identity_guess":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.magic_initiate_2014")
        feature["spell_class_identity"]={"mode":"explicit_class","class_id":"Wizard","unresolved_reason":None}
    elif kind=="ritual_caster_identity_guess":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.ritual_caster_2014")
        identity={"mode":"selected_source_list","class_id":None,
                  "unresolved_reason":"guessed from selected source list"}
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"feat.ritual_caster_2014"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="divine_soul_result_identity_mismatch":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="sorcerer.divine_soul.divine_magic")
        identity={"mode":"explicit_class","class_id":"Cleric","unresolved_reason":None}
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"sorcerer.divine_soul.divine_magic"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="magic_initiate_wrong_ability":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.magic_initiate_2014")
        ability={"mode":"fixed","ability":"Charisma","allowed_abilities":[]}
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"feat.magic_initiate_2014"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="ritual_caster_wrong_ability":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.ritual_caster_2014")
        ability={"mode":"fixed","ability":"Wisdom","allowed_abilities":[]}
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"feat.ritual_caster_2014"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="artificer_wrong_ability":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.artificer_initiate_2014")
        ability={"mode":"fixed","ability":"Wisdom","allowed_abilities":[]}
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"feat.artificer_initiate_2014"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="aberrant_wrong_ability":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.aberrant_dragonmark")
        ability={"mode":"fixed","ability":"Intelligence","allowed_abilities":[]}
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"feat.aberrant_dragonmark"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="book_ancient_ability_guess":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="warlock.book_of_ancient_secrets")
        ability={"mode":"fixed","ability":"Charisma","allowed_abilities":[]}
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"warlock.book_of_ancient_secrets"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="fey_touched_identity_guess":
        identity={"mode":"explicit_class","class_id":"Wizard","unresolved_reason":None}
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.fey_touched")
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"feat.fey_touched"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="shadow_touched_identity_guess":
        identity={"mode":"explicit_class","class_id":"Wizard","unresolved_reason":None}
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.shadow_touched")
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"feat.shadow_touched"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="aberrant_identity_guess":
        identity={"mode":"explicit_class","class_id":"Sorcerer","unresolved_reason":None}
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.aberrant_dragonmark")
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"feat.aberrant_dragonmark"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="canonicalization_unresolved_identity_fill":
        identity={"mode":"explicit_class","class_id":"Warlock","unresolved_reason":None}
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="warlock.book_of_ancient_secrets")
        feature["spell_class_identity"]=copy.deepcopy(identity)
        for _spell,route in routes_for_feature(changed,"warlock.book_of_ancient_secrets"):
            route["spell_class_identity"]=copy.deepcopy(identity)
    elif kind=="canonicalization_unresolved_ability_fill":
        ability={"mode":"fixed","ability":"Charisma","allowed_abilities":[]}
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="warlock.book_of_ancient_secrets")
        feature["casting_ability"]=copy.deepcopy(ability)
        for _spell,route in routes_for_feature(changed,"warlock.book_of_ancient_secrets"):
            route["casting_ability"]=copy.deepcopy(ability)
    elif kind=="ritual_caster_source_list_mismatch":
        _spell,route=routes_for_feature(changed,"feat.ritual_caster_2014")[0]
        route["selected_from"]={"mode":"source_list_selection","class_ids":["Artificer"]}
    elif kind=="aberrant_spell_slot_invented":
        feature=next(item for item in changed["feature_definitions"]
                     if item["feature_id"]=="feat.aberrant_dragonmark")
        slot={"route_id":"spell_slot","kind":"spell_slot","use_limit":None,
              "recharge":None,"cast_at_level":None}
        feature["casting_routes"].append(copy.deepcopy(slot))
        for _spell,route in routes_for_feature(changed,"feat.aberrant_dragonmark"):
            route["casting_routes"].append(copy.deepcopy(slot))
    else:
        raise AssertionError("unknown mutation "+kind)
    try:
        validate(pre,cm,changed)
    except Exception:
        return True
    return False

def main():
    pre=load(PRE);cm=load(CM);matrix=load(MATRIX);cases=load(CASES)
    stats=validate(pre,cm,matrix)
    for case in cases["positive_cases"]:
        require(case["expected"]=="pass","unsupported positive expectation: "+case["id"])
        require(validate_positive_case(pre,cm,matrix,stats,case["id"]),
                "positive case failed: "+case["id"])
    for case in cases["negative_cases"]:
        require(case["expected"]=="reject","unsupported negative expectation: "+case["id"])
        require(mutation_rejected(pre,cm,matrix,case["mutation"]),"negative case passed: "+case["id"])
    print(f"Inventory: {stats['spells']}/72 PASS")
    print(f"Direct class-list routes: {stats['direct_routes']} PASS")
    print(f"Feature-derived routes: {stats['feature_routes']} PASS")
    print(f"Kanguen hints: {stats['hints']}/56 PASS")
    print(f"Ritual-tagged spells: {stats['ritual_tagged']}")
    print(f"Feature definition/route parity: {stats['feature_definition_parity_routes']}/486 PASS")
    print(f"Positive acceptance cases executed: {len(cases['positive_cases'])}/{len(cases['positive_cases'])} PASS")
    print(f"Negative mutations rejected: {len(cases['negative_cases'])}/{len(cases['negative_cases'])} PASS")

if __name__=="__main__":
    main()
