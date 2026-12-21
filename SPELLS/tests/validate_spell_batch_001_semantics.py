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
def spell_attack(r):
 return any(e.get("kind")=="attack" and e.get("trigger",{}).get("event_type") in {"spell_cast","effect_applied"} and e.get("attack",{}).get("type") in {"melee_spell_attack","ranged_spell_attack"} for e in r.get("effects",[]))
def expected(r,src,f):
 if f["grant_type"]=="fixed_grant":return r["id"] in f.get("fixed_spell_ids",[])
 s=f.get("selection") or {}
 if not s:return False
 lf=s["spell_level_filter"]
 if not lf["minimum"]<=r["level"]<=lf["maximum"]:return False
 filt=s["filters"];schools=filt.get("allowed_schools") or []
 if schools and r["school"] not in schools:return False
 atk=spell_attack(r);req=filt.get("requires_attack_roll")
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

# Batch 005 XGE cantrip-specific regression vectors.
b005={r["id"]:r for r in by_id.values() if r["id"] in {"control_flames","create_bonfire","frostbite","gust","infestation","magic_stone"}}
assert set(b005)=={"control_flames","create_bonfire","frostbite","gust","infestation","magic_stone"}
assert b005["control_flames"]["range"]["distance"]==60 and len(b005["control_flames"]["effects"])==4
assert b005["create_bonfire"]["concentration"] and len(b005["create_bonfire"]["effects"])==3
assert {e["trigger"]["event_type"] for e in b005["create_bonfire"]["effects"]}=={"spell_cast","area_entered","turn_ended"}
assert b005["frostbite"]["effects"][0]["damage"]["type"]=="cold" and b005["frostbite"]["effects"][1]["kind"]=="disadvantage"
assert len(b005["gust"]["effects"])==3 and any(e["kind"]=="forced_movement" for e in b005["gust"]["effects"])
assert b005["infestation"]["effects"][0]["damage"]["type"]=="poison" and b005["infestation"]["effects"][1]["movement"]["opportunity_attacks"] is False
assert b005["magic_stone"]["casting_time"]["kind"]=="bonus_action" and b005["magic_stone"]["effects"][1]["attack"]["type"]=="ranged_spell_attack"
assert b005["magic_stone"]["effects"][2]["trigger"]["conditions"]["attack_outcome"]=="miss"
assert b005["magic_stone"]["effects"][1]["trigger"]["event_type"]=="attack_resolved"
assert "feat.spell_sniper_2014" not in {a["feature_id"] for a in b005["magic_stone"]["access"] if a.get("feature_id")}
for r in b005.values():
 assert len(r)==20 and len(r["notes"][0]["values"])==20
 assert len(r["effects"])==len(r["automation"]) and {e["effect_id"] for e in r["effects"]}=={a["effect_id"] for a in r["automation"]}
 assert r["sources"][0]["page"] is not None and r["sources"][0]["role"]=="primary_rule"
 assert r["sources"][1]["role"]=="translation_reference" and r["sources"][1]["source_version"]=="5eTürkçe 1.44.0"
 assert r["sources"][2]["role"]=="errata"
print("Batch 005 mechanics/access vectors: 6/6 PASS")
