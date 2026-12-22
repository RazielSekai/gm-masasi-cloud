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
            "hints":len(hints),"ritual_tagged":sum(item["ritual_tag"] for item in spell_rows)}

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
    for case in cases["negative_cases"]:
        require(mutation_rejected(pre,cm,matrix,case["mutation"]),"negative case passed: "+case["id"])
    print(f"Inventory: {stats['spells']}/72 PASS")
    print(f"Direct class-list routes: {stats['direct_routes']} PASS")
    print(f"Feature-derived routes: {stats['feature_routes']} PASS")
    print(f"Kanguen hints: {stats['hints']}/56 PASS")
    print(f"Ritual-tagged spells: {stats['ritual_tagged']}")
    print(f"Negative mutations rejected: {len(cases['negative_cases'])}/{len(cases['negative_cases'])} PASS")

if __name__=="__main__":
    main()
