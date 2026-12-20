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
 return any(e.get("kind")=="attack" and e.get("attack",{}).get("type") in {"melee_spell_attack","ranged_spell_attack"} for e in r.get("effects",[]))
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
next(r for r in mut if r["id"]=="acid_splash")["access"].append(copy.deepcopy(next(a for a in by_id["spare_the_dying"]["access"] if a.get("feature_id")=="cleric.death_domain.reaper")))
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
print("Batch 002 mechanics/access vectors: 6/6 PASS")
