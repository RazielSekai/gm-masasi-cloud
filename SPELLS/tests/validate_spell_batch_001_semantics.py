#!/usr/bin/env python3
import copy,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
inventory=json.loads((ROOT/"SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
reconciliation=json.loads((ROOT/"SPELLS/inventory/application-catalogue-reconciliation.json").read_text(encoding="utf-8"))
registry=json.loads((ROOT/"SPELLS/access-features.json").read_text(encoding="utf-8"))
source_by_id={r["id"]:r for r in inventory["spells"]}
batches=[json.loads(p.read_text(encoding="utf-8")) for p in sorted((ROOT/"SPELLS/batches").glob("batch-*.json"))]
records=[r for b in batches for r in b["spells"]];by_id={r["id"]:r for r in records}
assert len(records)==len(by_id)
assert inventory["counts"]["records"]==460 and inventory["counts"]["distinct_canonical_ids"]==460
assert inventory["counts"]["by_level"]=={"0":43,"1":72,"2":71,"3":62,"4":45,"5":58,"6":44,"7":24,"8":22,"9":19}
assert reconciliation["local_fallback"]["record_count"]==159
assert reconciliation["matching"]["matched_local_count"]==159
assert reconciliation["matching"]["local_unmatched_count"]==0
assert reconciliation["matching"]["alias_matches"]==6
assert reconciliation["matching"]["remote_without_local_fallback_count"]==301
assert reconciliation["remote_catalogue"]["total_records"]==460
def requires_attack_roll(r):
 # Spell Sniper PHB p.170 says "attack roll", not "spell attack".
 # Include melee/ranged weapon attacks as well as spell attacks when they are part of casting.
 return any(e.get("kind")=="attack" and e.get("trigger",{}).get("event_type") in {"spell_cast","effect_applied"} and e.get("attack",{}).get("type") in {"melee_spell_attack","ranged_spell_attack","melee_weapon_attack","ranged_weapon_attack"} for e in r.get("effects",[]))
def expected(r,src,f):
 if f["grant_type"]=="fixed_grant":return r["id"] in f.get("fixed_spell_ids",[])
 s=f.get("selection") or {}
 if not s:return False
 lf=s["spell_level_filter"]
 if not lf["minimum"]<=r["level"]<=lf["maximum"]:return False
 filt=s["filters"];schools=filt.get("allowed_schools") or []
 if schools and r["school"] not in schools:return False
 atk=requires_attack_roll(r);req=filt.get("requires_attack_roll")
 if req is True and not atk:return False
 if req is False and atk:return False
 lists=set(src["source_class_list_ids"]);el=s["eligible_lists"]
 if el["mode"]=="specific_class_lists" and not lists.intersection(el["class_ids"]):return False
 if el["mode"]=="any_class_list" and not lists:return False
 if f["feature_id"]=="cleric.death_domain.reaper" and not any(e.get("target",{}).get("entity_type")=="creature" and e.get("target",{}).get("count",{}).get("maximum")==1 for e in r.get("effects",[])):return False
 return True
def expected_lists(r,src,f):
 if f["grant_type"]=="fixed_grant" or f["selection"]["eligible_lists"]["mode"]=="any_class_list":return []
 ids=set(src["source_class_list_ids"])
 return [c for c in f["selection"]["eligible_lists"]["class_ids"] if c in ids]
def source_code(f):
 b=f.get("sources",[{}])[0].get("book","")
 if "Sword Coast" in b:return "SCAG"
 if "Xanathar" in b:return "XGE"
 if "Tasha" in b:return "TCE"
 if "Dungeon Master's Guide" in b:return "DMG"
 return "PHB"
def validate(rs,reg):
 feature_by={f["feature_id"]:f for f in reg["features"]}
 for f in reg["features"]:
  sel=f.get("selection") or {}
  for sid in sel.get("mandatory_spell_ids",[])+f.get("fixed_spell_ids",[]):assert sid in source_by_id,f["feature_id"]+": unknown mandatory/fixed ID "+sid
 for r in rs:
  assert r["id"] in source_by_id
  src=source_by_id[r["id"]];assert r["level"]==src["level"]
  direct={a["class_id"] for a in r["access"] if a["scope"]=="class" and a["access_type"]=="class_list"}
  assert direct==set(src["source_class_list_ids"]),r["id"]+": direct source list mismatch"
  fr=[a for a in r["access"] if a.get("feature_id")];actual=[a["feature_id"] for a in fr]
  assert len(actual)==len(set(actual)),r["id"]+": duplicate feature access"
  expected_ids={f["feature_id"] for f in reg["features"] if expected(r,src,f)}
  assert set(actual)==expected_ids,r["id"]+": feature filter mismatch; missing "+str(sorted(expected_ids-set(actual)))+" forbidden "+str(sorted(set(actual)-expected_ids))
  for a in fr:
   f=feature_by[a["feature_id"]];o=f["owner"]
   assert a["scope"]==o["scope"] and a["class_id"]==o.get("class_id") and a["subclass_id"]==o.get("subclass_id") and a["race_id"]==o.get("race_id")
   assert a["access_type"]==f["access_type"]
   lv=f["acquisition"]["level"] if f["acquisition"]["kind"]=="class_level" else None
   assert a["level"]==lv and a["source"]==source_code(f)
   if f["grant_type"]=="fixed_grant":assert a["eligible_list_mode"]=="not_applicable" and a["eligible_list_class_ids"]==[]
   else:
    mode=f["selection"]["eligible_lists"]["mode"]
    assert a["eligible_list_mode"]==mode
    assert a["eligible_list_class_ids"]==expected_lists(r,src,f),r["id"]+"/"+a["feature_id"]+": eligible-list filter mismatch"
  for f in reg["features"]:
   sel=f.get("selection") or {}
   if r["id"] in sel.get("mandatory_spell_ids",[]):assert f["feature_id"] in actual,r["id"]+": mandatory feature missing"
   if r["id"] in f.get("fixed_spell_ids",[]):assert f["feature_id"] in actual,r["id"]+": fixed grant missing"
validate(records,registry)
for r in records:
 e=[x["effect_id"] for x in r["effects"]];a=[x["effect_id"] for x in r["automation"]]
 assert len(e)==len(set(e)) and len(a)==len(set(a)) and set(e)==set(a),r["id"]+": effect/automation mismatch"
 assert r["sources"][0]["role"]=="primary_rule" and r["sources"][1]["role"]=="translation_reference"
 assert r["sources"][1]["source_version"]=="5eTürkçe 1.44.0" and r["sources"][0]["page"] is not None
 maps=[n for n in r["notes"] if n["kind"]=="field_status_map"]
 assert len(maps)==1 and len(maps[0]["values"])==20
assert not any(a.get("feature_id")=="feat.spell_sniper_2014" for a in by_id["acid_splash"]["access"])
assert by_id["acid_splash"]["effects"][0]["save"]["ability"]=="dexterity"
assert {e["kind"] for e in by_id["chill_touch"]["effects"]}=={"attack","healing_prevention","disadvantage"}
assert len(by_id["druidcraft"]["effects"])==4 and by_id["dancing_lights"]["concentration"]
assert [x["value"] for x in by_id["eldritch_blast"]["effects"][0]["scaling"]]==[2,3,4]
assert len(by_id["fire_bolt"]["effects"])==3 and by_id["friends"]["concentration"]
assert by_id["guidance"]["effects"][0]["bonus"]["uses"]==1
assert "rogue.arcane_trickster.spellcasting_cantrips" in {a["feature_id"] for a in by_id["mage_hand"]["access"] if a.get("feature_id")}
assert "feat.spell_sniper_2014" in {a["feature_id"] for a in by_id["ray_of_frost"]["access"] if a.get("feature_id")}
for sid in ("acid_splash","poison_spray","sacred_flame"):assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in by_id[sid]["access"] if a.get("feature_id")}
assert "cleric.light_domain.bonus_cantrip" in {a["feature_id"] for a in by_id["light"]["access"] if a.get("feature_id")}
negative=0
def reject(label,rs,reg):
 global negative
 try:validate(rs,reg)
 except AssertionError:negative+=1;return
 raise AssertionError("negative mutation was not rejected: "+label)
mut=copy.deepcopy(records)
next(r for r in mut if r["id"]=="acid_splash")["access"].append(copy.deepcopy(next(a for a in by_id["ray_of_frost"]["access"] if a.get("feature_id")=="feat.spell_sniper_2014")))
reject("requires_attack_roll",mut,copy.deepcopy(registry))
mut=copy.deepcopy(records)
next(r for r in mut if r["id"]=="acid_splash")["access"].append(copy.deepcopy(next(a for a in by_id["chill_touch"]["access"] if a.get("feature_id")=="cleric.death_domain.reaper")))
reject("allowed_schools",mut,copy.deepcopy(registry))
mr=copy.deepcopy(registry)
next(f for f in mr["features"] if f["feature_id"]=="fighter.eldritch_knight.spellcasting_cantrips")["selection"]["spell_level_filter"]={"minimum":1,"maximum":3}
reject("spell_level_filter",copy.deepcopy(records),mr)
mut=copy.deepcopy(records)
next(a for a in next(r for r in mut if r["id"]=="acid_splash")["access"] if a.get("feature_id")=="fighter.eldritch_knight.spellcasting_cantrips")["eligible_list_class_ids"]=["Bard"]
reject("eligible_list_class_ids",mut,copy.deepcopy(registry))
mr=copy.deepcopy(registry)
next(f for f in mr["features"] if f["feature_id"]=="rogue.arcane_trickster.spellcasting_cantrips")["selection"]["mandatory_spell_ids"]=["not_a_real_spell"]
reject("mandatory_spell_ids",copy.deepcopy(records),mr)
assert negative==5
print("Cross-record filters: PASS")
print("Negative mutations rejected: 5/5 PASS")
print("Effects/automation one-to-one: all records PASS")
print("Batch 001 mechanics: 9/9 PASS")

# Batch 003 PHB cantrip-specific vectors.
message=by_id["message"]
assert message["range"]["distance"]==120 and message["duration"]["unit"]=="round"
assert message["effects"][0]["kind"]=="communication"
assert message["effects"][0]["details"]["only_target_hears"] is True
assert message["effects"][0]["details"]["can_pass_around_corners"] is True
produce=by_id["produce_flame"]
assert {e["kind"] for e in produce["effects"]}=={"light","attack"}
produce_attack=next(e for e in produce["effects"] if e["kind"]=="attack")
assert produce_attack["attack"]["type"]=="ranged_spell_attack"
assert produce_attack["attack"]["range"]==30 and produce_attack["damage"]["on_hit"] is True
assert [x["at_level"] for x in produce_attack["damage"]["per_character_level"]]==[5,11,17]
assert "feat.spell_sniper_2014" in {a["feature_id"] for a in produce["access"] if a.get("feature_id")}
resistance=by_id["resistance"]
assert resistance["concentration"] is True
assert resistance["effects"][0]["bonus"]["dice"]=="1d4"
assert resistance["effects"][0]["bonus"]["applies_to"]=="one_saving_throw"
assert resistance["effects"][0]["bonus"]["exclusions"]==["ability_check","attack_roll"]
shillelagh=by_id["shillelagh"]
assert shillelagh["casting_time"]["kind"]=="bonus_action"
assert shillelagh["effects"][0]["details"]["weapon_damage_die"]=="1d8"
assert shillelagh["effects"][0]["details"]["replace_strength_with_spellcasting_ability_for_melee_attack_and_damage"] is True
shocking=by_id["shocking_grasp"]
assert {e["kind"] for e in shocking["effects"]}=={"attack","condition"}
assert next(e for e in shocking["effects"] if e["kind"]=="attack")["attack"]["type"]=="melee_spell_attack"
assert "feat.spell_sniper_2014" in {a["feature_id"] for a in shocking["access"] if a.get("feature_id")}
spare=by_id["spare_the_dying"]
assert spare["effects"][0]["kind"]=="stabilize"
assert spare["effects"][0]["details"]["excludes_undead"] is True
assert "cleric.death_domain.reaper" in {a["feature_id"] for a in spare["access"] if a.get("feature_id")}
vicious=by_id["vicious_mockery"]
assert vicious["effects"][0]["save"]["ability"]=="wisdom"
assert vicious["effects"][0]["damage"]["type"]=="psychic"
assert vicious["effects"][1]["kind"]=="disadvantage"
assert vicious["effects"][1]["trigger"]["conditions"]["saving_throw_outcome"]=="failure"
assert vicious["effects"][1]["details"]["applies_to"]=="next_attack_roll"
for sid in ("message","resistance","shillelagh","spare_the_dying","vicious_mockery"):
    assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in by_id[sid]["access"] if a.get("feature_id")}

# Level 1-9 direct class spell-list access mapped to the PHB 2014 single-class spell-slot thresholds.
matrix=json.loads((ROOT/"SPELLS/inventory/class-spell-level-access-matrix-2014.json").read_text(encoding="utf-8"))
assert len(matrix["spells"])==417
assert {s["id"] for s in matrix["spells"]}=={s["id"] for s in inventory["spells"] if s["level"]>=1}
full_thresholds={1:1,2:3,3:5,4:7,5:9,6:11,7:13,8:15,9:17}
half_thresholds={1:2,2:5,3:9,4:13,5:17}
pact_thresholds={1:1,2:3,3:5,4:7,5:9}
arcanum_thresholds={6:11,7:13,8:15,9:17}
for row in matrix["spells"]:
    src=source_by_id[row["id"]]
    assert row["spell_level"]==src["level"]
    assert [a["class_id"] for a in row["direct_class_access"]]==src["source_class_list_ids"]
    for access in row["direct_class_access"]:
        level=row["spell_level"]
        if access["progression"]=="full_caster":
            assert access["minimum_single_class_class_level"]==full_thresholds[level]
        elif access["progression"]=="half_caster":
            assert access["minimum_single_class_class_level"]==half_thresholds.get(level)
        elif access["progression"]=="pact_magic":
            assert access["minimum_single_class_class_level"]==pact_thresholds[level]
        elif access["progression"]=="mystic_arcanum":
            assert access["minimum_single_class_class_level"]==arcanum_thresholds[level]
        else:
            raise AssertionError("unknown class progression: "+access["progression"])
assert next(a for a in next(s for s in matrix["spells"] if s["id"]=="absorb_elements")["direct_class_access"] if a["class_id"]=="Ranger")["minimum_single_class_class_level"]==2
assert next(a for a in next(s for s in matrix["spells"] if s["id"]=="aid")["direct_class_access"] if a["class_id"]=="Paladin")["minimum_single_class_class_level"]==5
assert next(a for a in next(s for s in matrix["spells"] if s["id"]=="foresight")["direct_class_access"] if a["class_id"]=="Warlock")["access_route"]=="mystic_arcanum"
assert next(a for a in next(s for s in matrix["spells"] if s["id"]=="foresight")["direct_class_access"] if a["class_id"]=="Warlock")["minimum_single_class_class_level"]==17
assert all(not any(a["class_id"] in {"Paladin","Ranger"} for a in s["direct_class_access"]) or s["spell_level"]<=5 for s in matrix["spells"])

print("Batch 002 mechanics/access vectors: 6/6 PASS")
print("Batch 003 mechanics/access vectors: 7/7 PASS")


# Batch 004 PHB cantrip-specific vectors.
minor=by_id["minor_illusion"]
assert minor["duration"]["unit"]=="minute" and minor["range"]["distance"]==30
assert minor["effects"][0]["kind"]=="illusion"
assert minor["effects"][0]["details"]["one_mode_per_cast"]==["sound","object_image"]
assert minor["effects"][0]["details"]["object_image"]["maximum_size"]["side"]==5
assert "race.forest_gnome.natural_illusionist" in {a["feature_id"] for a in minor["access"] if a.get("feature_id")}
assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in minor["access"] if a.get("feature_id")}
prestidigitation=by_id["prestidigitation"]
assert len(prestidigitation["effects"])==6
assert {e["effect_id"] for e in prestidigitation["effects"]}=={a["effect_id"] for a in prestidigitation["automation"]}
assert all(e["details"]["one_option_per_cast"] is True for e in prestidigitation["effects"])
assert all(e["details"]["noninstantaneous_active_effect_limit"]==3 for e in prestidigitation["effects"])
thaumaturgy=by_id["thaumaturgy"]
assert len(thaumaturgy["effects"])==6
assert sum(1 for e in thaumaturgy["effects"] if e["duration"]["kind"]=="timed")==4
assert all(e["details"]["ongoing_one_minute_effect_limit"]==3 for e in thaumaturgy["effects"] if e["duration"]["kind"]=="timed")
assert "race.tiefling.infernal_legacy" in {a["feature_id"] for a in thaumaturgy["access"] if a.get("feature_id")}
thorn=by_id["thorn_whip"]
thorn_attack=next(e for e in thorn["effects"] if e["kind"]=="attack")
thorn_pull=next(e for e in thorn["effects"] if e["kind"]=="forced_movement")
assert thorn_attack["attack"]["type"]=="melee_spell_attack" and thorn_attack["attack"]["range"]==30
assert thorn_attack["damage"]["type"]=="piercing" and thorn_attack["damage"]["on_hit"] is True
assert [x["at_level"] for x in thorn_attack["damage"]["per_character_level"]]==[5,11,17]
assert thorn_pull["trigger"]["conditions"]["attack_outcome"]=="hit"
assert thorn_pull["movement"]["distance"]==10 and thorn_pull["movement"]["movement_type"]=="forced"
assert "feat.spell_sniper_2014" in {a["feature_id"] for a in thorn["access"] if a.get("feature_id")}
true_strike=by_id["true_strike"]
assert true_strike["concentration"] is True and true_strike["duration"]["unit"]=="round"
assert true_strike["effects"][0]["kind"]=="advantage"
assert true_strike["effects"][0]["details"]["uses"]==1
assert true_strike["effects"][0]["details"]["applies_to"]=="first_attack_roll_against_selected_target_on_caster_next_turn"
assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in true_strike["access"] if a.get("feature_id")}

print("Batch 004 mechanics/access vectors: 5/5 PASS")

print("Level 1-9 direct class-level access matrix: 417/417 records PASS")

# Batch 005 XGE cantrip-specific regression vectors and negative mutations.
b005={r["id"]:r for r in by_id.values() if r["id"] in {"control_flames","create_bonfire","frostbite","gust","infestation","magic_stone"}}
assert set(b005)=={"control_flames","create_bonfire","frostbite","gust","infestation","magic_stone"}

def effect_by_id(spell,effect_id):
    return next(e for e in spell["effects"] if e["effect_id"]==effect_id)

def automation_by_id(spell,effect_id):
    return next(a for a in spell["automation"] if a["effect_id"]==effect_id)

def assert_control_flames_semantics(spell):
    assert spell["range"]["distance"]==60 and len(spell["effects"])==4
    assert {e["details"]["mode"] for e in spell["effects"]}=={"expand","extinguish","light","shape"}
    assert all(a["effect_id"]==e["effect_id"] for e,a in zip(spell["effects"],spell["automation"]))
    for a in spell["automation"]:
        assert not ({"saving_throw_or_attack_result","attack_outcome","caster_total_character_level"} & set(a["required_inputs"]))
    assert "up to three" in " ".join(c.lower() for e in spell["effects"] for c in e.get("constraints",[])) or all(e["details"]["maximum_simultaneous_noninstantaneous_effects"]==3 for e in spell["effects"])
def assert_create_bonfire_semantics(spell):
    assert spell["concentration"] is True and len(spell["effects"])==4
    assert {"spell_cast","area_entered","turn_ended"} <= {e["trigger"]["event_type"] for e in spell["effects"]}
    assert "yanıcı nesneleri tutuşturur" in spell["description"].casefold()
    damage_effects=[e for e in spell["effects"] if e.get("damage")]
    assert len(damage_effects)==3
    assert all(e["damage"]["type"]=="fire" and e["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d8"},{"at_level":11,"dice":"3d8"},{"at_level":17,"dice":"4d8"}] for e in damage_effects)
    initial=automation_by_id(spell,"create_bonfire_dexterity_save_fire_damage")
    entered=automation_by_id(spell,"create_bonfire_area_entered_damage")
    ended=automation_by_id(spell,"create_bonfire_turn_ended_in_area_damage")
    ignition=effect_by_id(spell,"create_bonfire_ignite_flammable_objects_in_area")
    ignition_auto=automation_by_id(spell,ignition["effect_id"])
    assert "creature_ids_in_area_at_cast" in initial["required_inputs"]
    assert "first_entry_this_turn" in entered["required_inputs"]
    assert "target_ends_turn_in_area" in ended["required_inputs"]
    assert ignition["kind"]=="object_ignition" and ignition["target"]["entity_type"]=="object"
    assert ignition["details"]["ignites_flammable_objects"] is True
    assert ignition["details"]["objects_must_be_inside_bonfire_area"] is True
    assert ignition["details"]["excludes_worn_objects"] is True and ignition["details"]["excludes_carried_objects"] is True
    assert "object_ids_in_area_at_cast" in ignition_auto["required_inputs"]
    assert "objects_entering_area_while_bonfire_active" in ignition_auto["required_inputs"]
    assert "object_is_flammable" in ignition_auto["required_inputs"]
def assert_frostbite_semantics(spell):
    assert spell["effects"][0]["damage"]["type"]=="cold"
    penalty=effect_by_id(spell,"frostbite_first_weapon_attack_disadvantage")
    a=automation_by_id(spell,penalty["effect_id"])
    assert penalty["trigger"]["consume_on_trigger"] is True
    assert penalty["details"]["applies_to"]=="first_weapon_attack_roll"
    assert "caster_total_character_level" not in a["required_inputs"]
    assert "target_first_weapon_attack_roll_event" in a["required_inputs"]
def assert_gust_semantics(spell):
    assert "en fazla 5 fit" in spell["description"]
    assert "5 libreden fazla olmayan" in spell["description"]
    assert "en fazla 10 fit" in spell["description"]
    creature=effect_by_id(spell,"gust_push_medium_or_smaller_creature")
    obj=effect_by_id(spell,"gust_push_unheld_object")
    sensory=effect_by_id(spell,"gust_harmless_sensory_effect")
    assert creature["movement"]["distance"]==5 and creature["movement"]["direction"]=="away_from_caster_up_to"
    assert creature["details"]["distance_is_upper_bound"] is True and creature["details"]["maximum_distance_feet"]==5
    assert obj["movement"]["distance"]==10 and obj["movement"]["direction"]=="away_from_caster_up_to"
    assert obj["details"]["distance_is_upper_bound"] is True and obj["details"]["maximum_weight_pounds_inclusive"]==5
    assert obj["details"]["maximum_distance_feet"]==10
    sensory_auto=automation_by_id(spell,sensory["effect_id"])
    obj_auto=automation_by_id(spell,obj["effect_id"])
    for a in [sensory_auto,obj_auto]:
        assert not ({"saving_throw_result","attack_roll_result","caster_total_character_level","saving_throw_or_attack_result"} & set(a["required_inputs"]))
    creature_auto=automation_by_id(spell,creature["effect_id"])
    assert "target_strength_save_result" in creature_auto["required_inputs"]
def assert_infestation_semantics(spell):
    damage=effect_by_id(spell,"infestation_constitution_save_poison_damage")
    movement=effect_by_id(spell,"infestation_random_forced_movement")
    ma=automation_by_id(spell,movement["effect_id"])
    assert damage["damage"]["type"]=="poison" and damage["save"]["ability"]=="constitution"
    assert movement["movement"]["opportunity_attacks"] is False
    assert "caster_total_character_level" not in ma["required_inputs"]
    assert {"target_speed_feet","target_can_move","random_direction_d4_result","selected_direction_is_blocked"} <= set(ma["required_inputs"])

def assert_spell_sniper_weapon_attack_eligible(spell,effect_id):
    route=next(a for a in spell["access"] if a.get("feature_id")=="feat.spell_sniper_2014")
    effect=effect_by_id(spell,effect_id)
    assert route["scope"]=="feature" and route["access_type"]=="feature_choice"
    assert route["source"]=="PHB" and route["eligible_list_mode"]=="specific_class_lists"
    assert route["eligible_list_class_ids"]==["Sorcerer","Warlock","Wizard"]
    assert effect["attack"]["type"]=="melee_weapon_attack"
    assert effect["attack"]["uses_spell_attack_modifier"] is False
    assert effect["details"]["requires_attack_roll"] is True
    assert spell["range"]["kind"]=="self" and spell["range"]["distance"]==5
    assert any(s["source_id"]=="phb_spell_sniper_2014" and s["page"]==170 for s in spell["sources"])

def assert_magic_stone_semantics(spell):
    enchant=effect_by_id(spell,"magic_stone_enchant_up_to_three_pebbles")
    hit=effect_by_id(spell,"magic_stone_ranged_spell_attack_damage")
    miss=effect_by_id(spell,"magic_stone_ranged_attack_miss_consumes_stone")
    enchant_auto=automation_by_id(spell,enchant["effect_id"])
    hit_auto=automation_by_id(spell,hit["effect_id"])
    miss_auto=automation_by_id(spell,miss["effect_id"])
    assert enchant["trigger"]["event_type"]=="spell_cast"
    assert not ({"attack_outcome","attack_hit_event","attack_miss_event","caster_spell_attack_bonus"} & set(enchant_auto["required_inputs"]))
    assert "selected_pebble_ids" in enchant_auto["required_inputs"]
    assert hit["trigger"]["event_type"]=="attack_resolved" and hit["trigger"]["conditions"]["attack_outcome"]=="hit"
    assert miss["trigger"]["event_type"]=="attack_resolved" and miss["trigger"]["conditions"]["attack_outcome"]=="miss"
    assert hit["trigger"]["consume_on_trigger"] is True and miss["trigger"]["consume_on_trigger"] is True
    assert hit["damage"]["type"]=="bludgeoning" and hit["damage"]["on_hit"] is True
    assert "enchanting_caster_spellcasting_ability_modifier" in hit_auto["required_inputs"]
    assert "caster_spell_attack_bonus" not in hit_auto["required_inputs"]
    assert miss_auto["required_inputs"]==["attack_miss_event","used_pebble_id"]

def validate_005(spell):
    {"control_flames":assert_control_flames_semantics,
     "create_bonfire":assert_create_bonfire_semantics,
     "frostbite":assert_frostbite_semantics,
     "gust":assert_gust_semantics,
     "infestation":assert_infestation_semantics,
     "magic_stone":assert_magic_stone_semantics}[spell["id"]](spell)

for s in b005.values():
    assert len(s)==20 and len(s["notes"][0]["values"])==20
    assert len(s["effects"])==len(s["automation"])
    assert {e["effect_id"] for e in s["effects"]}=={a["effect_id"] for a in s["automation"]}
    validate_005(s)

# Negative mutations must be rejected by the Batch 005 semantic guards.
def must_reject(label, validator, mutation):
    changed=copy.deepcopy(mutation[0])
    mutation[1](changed)
    try:
        validator(changed)
    except (AssertionError,KeyError,StopIteration,TypeError):
        return
    raise AssertionError("negative mutation was accepted: "+label)

gust_spell=b005["gust"]
must_reject("Gust fixed 5-foot creature push",assert_gust_semantics,(gust_spell,lambda x:effect_by_id(x,"gust_push_medium_or_smaller_creature")["movement"].update(direction="away_from_caster_fixed")))
must_reject("Gust excludes exactly 5-pound object",assert_gust_semantics,(gust_spell,lambda x:x.update(description=x["description"].replace("5 libreden fazla olmayan","5 libreden hafif"))))
must_reject("Gust fixed 10-foot object push",assert_gust_semantics,(gust_spell,lambda x:effect_by_id(x,"gust_push_unheld_object")["movement"].update(direction="away_from_caster_fixed")))
must_reject("Control Flames fake save input",assert_control_flames_semantics,(b005["control_flames"],lambda x:x["automation"][0]["required_inputs"].append("saving_throw_or_attack_result")))
must_reject("Create Bonfire removes primary-source object ignition",assert_create_bonfire_semantics,(b005["create_bonfire"],lambda x:(x["effects"].__setitem__(slice(None),[e for e in x["effects"] if e["kind"]!="object_ignition"]),x["automation"].__setitem__(slice(None),[a for a in x["automation"] if a["effect_id"]!="create_bonfire_ignite_flammable_objects_in_area"]))))
must_reject("Create Bonfire ignites worn objects",assert_create_bonfire_semantics,(b005["create_bonfire"],lambda x:effect_by_id(x,"create_bonfire_ignite_flammable_objects_in_area")["details"].update(excludes_worn_objects=False)))
must_reject("Create Bonfire ignites carried objects",assert_create_bonfire_semantics,(b005["create_bonfire"],lambda x:effect_by_id(x,"create_bonfire_ignite_flammable_objects_in_area")["details"].update(excludes_carried_objects=False)))
must_reject("Create Bonfire ignores flammability classification",assert_create_bonfire_semantics,(b005["create_bonfire"],lambda x:automation_by_id(x,"create_bonfire_ignite_flammable_objects_in_area")["required_inputs"].remove("object_is_flammable")))
must_reject("Frostbite false level dependency",assert_frostbite_semantics,(b005["frostbite"],lambda x:automation_by_id(x,"frostbite_first_weapon_attack_disadvantage")["required_inputs"].append("caster_total_character_level")))
must_reject("Magic Stone cast conflated with attack",assert_magic_stone_semantics,(b005["magic_stone"],lambda x:effect_by_id(x,"magic_stone_enchant_up_to_three_pebbles")["trigger"].update(event_type="attack_resolved")))
must_reject("Magic Stone enchant waits for hit",assert_magic_stone_semantics,(b005["magic_stone"],lambda x:automation_by_id(x,"magic_stone_enchant_up_to_three_pebbles")["required_inputs"].append("attack_hit_event")))
print("Batch 005 mechanics/access vectors: 6/6 PASS")
print("Batch 005 semantic negative mutations rejected: 11/11 PASS")


# Batch 006 XGE cantrip mechanics and robust negative mutation vectors.
b006={r["id"]:r for r in by_id.values() if r["id"] in {"mold_earth","primal_savagery","shape_water","thunderclap","toll_the_dead","word_of_radiance"}}
assert set(b006)=={"mold_earth","primal_savagery","shape_water","thunderclap","toll_the_dead","word_of_radiance"}

def assert_mold_earth_semantics(spell):
    assert spell["range"]["distance"]==30 and len(spell["effects"])==3
    dig=effect_by_id(spell,"mold_earth_excavate_loose_earth")
    assert dig["movement"]["distance"]==5 and dig["movement"]["direction"].endswith("_up_to")
    assert dig["details"]["damage_capable"] is False
    assert all(e.get("duration",{}).get("unit")=="hour" for e in spell["effects"][1:])
    assert all(e["details"]["maximum_simultaneous_noninstantaneous_effects"]==2 for e in spell["effects"][1:])
    assert "target_is_loose_earth" in automation_by_id(spell,"mold_earth_excavate_loose_earth")["required_inputs"]
    assert "current_terrain_difficulty" in automation_by_id(spell,"mold_earth_toggle_terrain_difficulty")["required_inputs"]
def assert_primal_savagery_semantics(spell):
    e=spell["effects"][0]
    assert spell["range"]["kind"]=="self"
    assert e["kind"]=="attack" and e["trigger"]["event_type"]=="spell_cast"
    assert e["attack"]["type"]=="melee_spell_attack" and e["attack"]["range"]==5
    assert e["damage"]["type"]=="acid" and e["damage"]["on_hit"] is True
    assert e["damage"]["dice"]=="1d10" and [x["at_level"] for x in e["damage"]["per_character_level"]]==[5,11,17]
    assert "feat.spell_sniper_2014" in {a["feature_id"] for a in spell["access"] if a.get("feature_id")}
    pa=automation_by_id(spell,e["effect_id"])
    assert "spell_attack_roll" in pa["required_inputs"] and "caster_total_character_level" in pa["required_inputs"]
    assert not ({"saving_throw_result","target_constitution_save_result"} & set(pa["required_inputs"]))
def assert_shape_water_semantics(spell):
    assert spell["range"]["distance"]==30 and len(spell["effects"])==4
    move=effect_by_id(spell,"shape_water_move_water_flow")
    freeze=effect_by_id(spell,"shape_water_freeze_water")
    assert move["movement"]["distance"]==5 and move["movement"]["direction"]=="chosen_direction_up_to"
    assert move["details"]["distance_is_upper_bound"] is True
    assert freeze["details"]["requires_zero_creatures_in_water"] is True
    assert freeze["duration"]["amount"]==1 and freeze["duration"]["unit"]=="hour"
    assert all(e["details"]["maximum_simultaneous_noninstantaneous_effects"]==2 for e in spell["effects"])
    assert "creature_count_in_water" in automation_by_id(spell,freeze["effect_id"])["required_inputs"]
    assert "path_distance_up_to_5_feet" in automation_by_id(spell,move["effect_id"])["required_inputs"]
def assert_thunderclap_semantics(spell):
    e=spell["effects"][0]
    assert spell["range"]["distance"]==5
    assert e["damage"]["type"]=="thunder" and e["save"]["ability"]=="constitution"
    assert e["details"]["caster_excluded"] is True
    assert e["details"]["sound_audible_up_to_feet"]==100
    assert e["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d6"},{"at_level":11,"dice":"3d6"},{"at_level":17,"dice":"4d6"}]
    ta=automation_by_id(spell,e["effect_id"])
    assert "caster_creature_id" in ta["required_inputs"]
    assert "each_creature_constitution_save_result" in ta["required_inputs"]
    assert "caster_total_character_level" in ta["required_inputs"]
def assert_toll_the_dead_semantics(spell):
    full=effect_by_id(spell,"toll_the_dead_full_hp_wisdom_save_necrotic_damage")
    injured=effect_by_id(spell,"toll_the_dead_missing_hp_wisdom_save_necrotic_damage")
    assert full["save"]["ability"]==injured["save"]["ability"]=="wisdom"
    assert full["damage"]["dice"]=="1d8" and injured["damage"]["dice"]=="1d12"
    assert full["details"]["target_hp_condition"]=="current_hp_equals_max_hp"
    assert injured["details"]["target_hp_condition"]=="current_hp_below_max_hp"
    assert full["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d8"},{"at_level":11,"dice":"3d8"},{"at_level":17,"dice":"4d8"}]
    assert injured["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d12"},{"at_level":11,"dice":"3d12"},{"at_level":17,"dice":"4d12"}]
    access=next(a for a in spell["access"] if a.get("feature_id")=="cleric.death_domain.reaper")
    assert access["source"]=="DMG" and access["level"]==1 and access["eligible_list_mode"]=="any_class_list"
    assert access["eligible_list_class_ids"]==[]
    assert any(s["source_id"]=="dmg_death_domain_reaper" and s["page"]==96 for s in spell["sources"])
    assert all("target_current_hit_points" in automation_by_id(spell,e["effect_id"])["required_inputs"] for e in [full,injured])
def assert_word_of_radiance_semantics(spell):
    e=spell["effects"][0]
    assert spell["components"]["verbal"] is True and spell["components"]["somatic"] is False and spell["components"]["material"] is True
    assert spell["material"]["required"] is True and "kutsal sembol" in spell["material"]["description_tr"].casefold()
    assert e["save"]["ability"]=="constitution" and e["damage"]["type"]=="radiant"
    assert e["details"]["targets_chosen_by_caster"] is True and e["details"]["targets_must_be_visible"] is True
    assert spell["range"]["distance"]==5
    wa=automation_by_id(spell,e["effect_id"])
    assert "selected_visible_creature_ids_within_5_feet" in wa["required_inputs"]
    assert "each_selected_creature_constitution_save_result" in wa["required_inputs"]
def validate_006(spell):
    {"mold_earth":assert_mold_earth_semantics,
     "primal_savagery":assert_primal_savagery_semantics,
     "shape_water":assert_shape_water_semantics,
     "thunderclap":assert_thunderclap_semantics,
     "toll_the_dead":assert_toll_the_dead_semantics,
     "word_of_radiance":assert_word_of_radiance_semantics}[spell["id"]](spell)
for s in b006.values():
    assert len(s)==20 and len(s["notes"][0]["values"])==20
    assert len(s["effects"])==len(s["automation"])
    assert {e["effect_id"] for e in s["effects"]}=={a["effect_id"] for a in s["automation"]}
    validate_006(s)
# Negative semantic mutations for XGE Batch 006.
must_reject("Mold Earth changes 5-foot upper bound to fixed move",assert_mold_earth_semantics,(b006["mold_earth"],lambda x:effect_by_id(x,"mold_earth_excavate_loose_earth")["movement"].update(direction="fixed_5_feet")))
must_reject("Primal Savagery loses melee spell attack type",assert_primal_savagery_semantics,(b006["primal_savagery"],lambda x:x["effects"][0]["attack"].update(type="melee_weapon_attack")))
must_reject("Primal Savagery becomes ineligible for Spell Sniper",assert_primal_savagery_semantics,(b006["primal_savagery"],lambda x:x["access"].__setitem__(slice(None),[a for a in x["access"] if a.get("feature_id")!="feat.spell_sniper_2014"])))
must_reject("Shape Water freezes water containing a creature",assert_shape_water_semantics,(b006["shape_water"],lambda x:effect_by_id(x,"shape_water_freeze_water")["details"].update(requires_zero_creatures_in_water=False)))
must_reject("Thunderclap treats sound range as spell range",assert_thunderclap_semantics,(b006["thunderclap"],lambda x:x["range"].update(distance=100)))
must_reject("Toll the Dead uses same damage die for all HP states",assert_toll_the_dead_semantics,(b006["toll_the_dead"],lambda x:effect_by_id(x,"toll_the_dead_missing_hp_wisdom_save_necrotic_damage")["damage"].update(dice="1d8")))
must_reject("Toll the Dead omits Death Domain Reaper route",assert_toll_the_dead_semantics,(b006["toll_the_dead"],lambda x:x["access"].__setitem__(slice(None),[a for a in x["access"] if a.get("feature_id")!="cleric.death_domain.reaper"])))
must_reject("Word of Radiance omits visible selected targets",assert_word_of_radiance_semantics,(b006["word_of_radiance"],lambda x:effect_by_id(x,"word_of_radiance_selected_creatures_constitution_save_radiant_damage")["details"].update(targets_must_be_visible=False)))
print("Batch 006 mechanics/access vectors: 6/6 PASS")
print("Batch 006 semantic negative mutations rejected: 8/8 PASS")



# Batch 007 SCAG cantrip mechanics, access, and errata regression vectors.
b007={r["id"]:r for r in by_id.values() if r["id"] in {"booming_blade","green_flame_blade","lightning_lure","sword_burst"}}
assert set(b007)=={"booming_blade","green_flame_blade","lightning_lure","sword_burst"}

def no_spell_sniper(spell):
    assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in spell["access"] if a.get("feature_id")}

def assert_booming_blade_semantics(spell):
    assert spell["range"]["kind"]=="self" and spell["range"]["distance"]==5 and spell["range"]["special_text"]=="Self (5-foot radius)"
    assert spell["components"]=={"verbal":False,"somatic":True,"material":True}
    assert spell["material"]["required"] is True and spell["material"]["cost_gp"]==0.1
    assert spell["duration"]["kind"]=="timed" and spell["duration"]["amount"]==1 and spell["duration"]["unit"]=="round"
    attack_effect=effect_by_id(spell,"booming_blade_primary_melee_weapon_attack")
    move=effect_by_id(spell,"booming_blade_willing_movement_thunder_damage")
    assert attack_effect["kind"]=="attack" and attack_effect["attack"]["type"]=="melee_weapon_attack"
    assert attack_effect["attack"]["uses_spell_attack_modifier"] is False and attack_effect["damage"]["type"]=="thunder"
    assert attack_effect["damage"]["per_character_level"]==[{"at_level":5,"dice":"1d8"},{"at_level":11,"dice":"2d8"},{"at_level":17,"dice":"3d8"}]
    assert move["trigger"]["event_type"]=="creature_moved" and move["trigger"]["conditions"]["movement"]=={"movement_type":"voluntary","minimum_distance":5,"maximum_distance":None,"unit":"feet"}
    assert move["trigger"]["expires_on"]["event_type"]=="turn_started" and move["trigger"]["expires_on"]["actor_role"]=="caster"
    assert move["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d8"},{"at_level":11,"dice":"3d8"},{"at_level":17,"dice":"4d8"}]
    assert "weapon_attack_modifier" in automation_by_id(spell,attack_effect["effect_id"])["required_inputs"]
    assert_spell_sniper_weapon_attack_eligible(spell,"booming_blade_primary_melee_weapon_attack")

def assert_green_flame_blade_semantics(spell):
    assert spell["range"]["kind"]=="self" and spell["range"]["distance"]==5 and spell["range"]["special_text"]=="Self (5-foot radius)"
    assert spell["components"]=={"verbal":False,"somatic":True,"material":True}
    assert spell["material"]["required"] is True and spell["material"]["cost_gp"]==0.1
    assert spell["duration"]["kind"]=="instant"
    attack_effect=effect_by_id(spell,"green_flame_blade_primary_melee_weapon_attack")
    secondary=effect_by_id(spell,"green_flame_blade_secondary_creature_fire_damage")
    assert attack_effect["attack"]["type"]=="melee_weapon_attack" and attack_effect["attack"]["uses_spell_attack_modifier"] is False
    assert attack_effect["damage"]["per_character_level"]==[{"at_level":5,"dice":"1d8"},{"at_level":11,"dice":"2d8"},{"at_level":17,"dice":"3d8"}]
    assert secondary["trigger"]["event_type"]=="attack_resolved" and secondary["trigger"]["conditions"]["attack_outcome"]=="hit"
    assert secondary["details"]["optional_secondary_target"] is True and secondary["details"]["secondary_must_differ_from_primary"] is True
    assert secondary["details"]["secondary_must_be_visible_to_caster"] is True and secondary["details"]["secondary_distance_from_primary_target_feet"]==5
    assert secondary["details"]["damage_ability_modifier_source"]=="caster_spellcasting_ability_modifier"
    assert "caster_spellcasting_ability_modifier" in automation_by_id(spell,secondary["effect_id"])["required_inputs"]
    assert_spell_sniper_weapon_attack_eligible(spell,"green_flame_blade_primary_melee_weapon_attack")

def assert_lightning_lure_semantics(spell):
    assert spell["range"]["kind"]=="self" and spell["range"]["distance"]==15 and spell["range"]["special_text"]=="Self (15-foot radius)"
    move=effect_by_id(spell,"lightning_lure_failed_strength_save_pull")
    damage_effect=effect_by_id(spell,"lightning_lure_post_pull_lightning_damage")
    assert move["save"]["ability"]=="strength" and move["movement"]["distance"]==10
    assert move["movement"]["movement_type"]=="forced" and move["movement"]["direction"]=="straight_toward_caster_up_to"
    assert move["details"]["target_must_be_visible"] is True
    assert damage_effect["trigger"]["conditions"]["saving_throw_outcome"]=="failure"
    assert damage_effect["details"]["damage_condition"]=="target_is_within_5_feet_of_caster_after_pull"
    assert damage_effect["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d8"},{"at_level":11,"dice":"3d8"},{"at_level":17,"dice":"4d8"}]
    assert "target_position_after_pull" in automation_by_id(spell,damage_effect["effect_id"])["required_inputs"]
    no_spell_sniper(spell)

def assert_sword_burst_semantics(spell):
    assert spell["range"]["kind"]=="self" and spell["range"]["distance"]==5 and spell["range"]["shape"]=="sphere"
    assert spell["range"]["area_size"]["radius"]==5
    effect=effect_by_id(spell,"sword_burst_dexterity_save_force_damage")
    assert effect["save"]["ability"]=="dexterity" and effect["damage"]["type"]=="force"
    assert effect["details"]["caster_excluded"] is True and effect["details"]["targets_all_other_creatures_within_5_feet"] is True
    assert effect["damage"]["dice"]=="1d6"
    assert effect["damage"]["per_character_level"]==[{"at_level":5,"dice":"2d6"},{"at_level":11,"dice":"3d6"},{"at_level":17,"dice":"4d6"}]
    assert "each_target_dexterity_save_result" in automation_by_id(spell,effect["effect_id"])["required_inputs"]
    no_spell_sniper(spell)

def validate_007(spell):
    {"booming_blade":assert_booming_blade_semantics,
     "green_flame_blade":assert_green_flame_blade_semantics,
     "lightning_lure":assert_lightning_lure_semantics,
     "sword_burst":assert_sword_burst_semantics}[spell["id"]](spell)

for s in b007.values():
    assert len(s)==20 and len(s["notes"][0]["values"])==20
    assert len(s["effects"])==len(s["automation"])
    assert {e["effect_id"] for e in s["effects"]}=={a["effect_id"] for a in s["automation"]}
    assert s["sources"][0]["role"]=="primary_rule" and s["sources"][1]["role"]=="translation_reference"
    validate_007(s)

# Four independent negative vectors per spell: reject common errata, target, and attack-type regressions.
must_reject("Booming Blade mistaken for a melee spell attack / Spell Sniper eligible",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:effect_by_id(x,"booming_blade_primary_melee_weapon_attack")["attack"].update(type="melee_spell_attack",uses_spell_attack_modifier=True)))
must_reject("Booming Blade old V/M component profile",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:x["components"].update(verbal=True,somatic=False)))
must_reject("Booming Blade movement trigger ignores voluntary 5-foot threshold",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:effect_by_id(x,"booming_blade_willing_movement_thunder_damage")["trigger"]["conditions"].update(movement={"movement_type":"any","minimum_distance":1,"maximum_distance":None,"unit":"feet"})))
must_reject("Booming Blade omits one-round duration",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:x["duration"].update(amount=None,unit=None,kind="instant")))
must_reject("Green-Flame Blade mistaken for spell attack",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:effect_by_id(x,"green_flame_blade_primary_melee_weapon_attack")["attack"].update(type="melee_spell_attack",uses_spell_attack_modifier=True)))
must_reject("Green-Flame Blade imports obsolete one-round duration",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:x["duration"].update(kind="timed",amount=1,unit="round")))
must_reject("Green-Flame Blade secondary fire can trigger on a miss",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:effect_by_id(x,"green_flame_blade_secondary_creature_fire_damage")["trigger"]["conditions"].update(attack_outcome="miss")))
must_reject("Green-Flame Blade secondary target can equal primary target",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:effect_by_id(x,"green_flame_blade_secondary_creature_fire_damage")["details"].update(secondary_must_differ_from_primary=False)))
must_reject("Lightning Lure old point range instead of self radius",assert_lightning_lure_semantics,(b007["lightning_lure"],lambda x:x["range"].update(kind="point",special_text=None)))
must_reject("Lightning Lure targets an unseen creature",assert_lightning_lure_semantics,(b007["lightning_lure"],lambda x:effect_by_id(x,"lightning_lure_failed_strength_save_pull")["details"].update(target_must_be_visible=False)))
must_reject("Lightning Lure wrong saving throw ability",assert_lightning_lure_semantics,(b007["lightning_lure"],lambda x:effect_by_id(x,"lightning_lure_failed_strength_save_pull")["save"].update(ability="dexterity")))
must_reject("Lightning Lure damage not bounded by post-pull 5-foot position",assert_lightning_lure_semantics,(b007["lightning_lure"],lambda x:effect_by_id(x,"lightning_lure_post_pull_lightning_damage")["details"].update(damage_condition="always_on_failed_save")))
must_reject("Sword Burst old point range instead of self radius",assert_sword_burst_semantics,(b007["sword_burst"],lambda x:x["range"].update(kind="point",shape=None,area_size=None)))
must_reject("Sword Burst targets caster",assert_sword_burst_semantics,(b007["sword_burst"],lambda x:effect_by_id(x,"sword_burst_dexterity_save_force_damage")["details"].update(caster_excluded=False)))
must_reject("Sword Burst uses wrong save or damage type",assert_sword_burst_semantics,(b007["sword_burst"],lambda x:effect_by_id(x,"sword_burst_dexterity_save_force_damage")["save"].update(ability="strength")))
must_reject("Sword Burst fails to apply force damage",assert_sword_burst_semantics,(b007["sword_burst"],lambda x:effect_by_id(x,"sword_burst_dexterity_save_force_damage")["damage"].update(type="thunder")))
must_reject("Booming Blade missing Spell Sniper attack-roll choice",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:x["access"].__setitem__(slice(None),[a for a in x["access"] if a.get("feature_id")!="feat.spell_sniper_2014"])))
must_reject("Green-Flame Blade wrong Spell Sniper list intersection",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:next(a for a in x["access"] if a.get("feature_id")=="feat.spell_sniper_2014").update(eligible_list_class_ids=["Bard"])))
must_reject("Booming Blade lost explicit attack-roll requirement",assert_booming_blade_semantics,(b007["booming_blade"],lambda x:effect_by_id(x,"booming_blade_primary_melee_weapon_attack")["details"].update(requires_attack_roll=False)))
must_reject("Green-Flame Blade lost explicit attack-roll requirement",assert_green_flame_blade_semantics,(b007["green_flame_blade"],lambda x:effect_by_id(x,"green_flame_blade_primary_melee_weapon_attack")["details"].update(requires_attack_roll=False)))
print("Batch 007 mechanics/access vectors: 4/4 PASS")
print("Batch 007 semantic negative mutations rejected: 20/20 PASS")
