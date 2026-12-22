#!/usr/bin/env python3
from __future__ import annotations
import copy,json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
PRE=ROOT/"SPELLS/inventory/level-01-access-audit-preflight.json"
CM=ROOT/"SPELLS/inventory/class-spell-level-access-matrix-2014.json"
MATRIX=ROOT/"SPELLS/inventory/level-01-access-audit-matrix.1.0.0.json"
CASES=ROOT/"SPELLS/tests/level01-access-audit-cases.json"
def load(p): return json.loads(p.read_text(encoding="utf-8"))
def req(x,m):
 if not x: raise AssertionError(m)
def source_ok(r):
 e=r.get("source_evidence",[])
 return bool(e) and all(x.get("book") and x.get("page") is not None for x in e)
def validate(pre,cm,m):
 orig={x["spell_id"]:x for x in pre["records"]}; rows=m["spells"]; ids=[x["spell_id"] for x in rows]
 req(len(orig)==72 and len(rows)==72 and len(set(ids))==72 and set(ids)==set(orig),"72 spell coverage/uniqueness")
 cmrows={x["id"]:x for x in cm["spells"] if x["spell_level"]==1}; all_ids=[]; direct=feature=0
 for s in rows:
  p=orig[s["spell_id"]]; c=cmrows[s["spell_id"]]
  req(s["spell_level"]==1 and s["school"]==p["school"],s["spell_id"]+": level/school")
  req(s["spell_source"]["book"]==p["spell_source"]["book"] and s["spell_source"]["page"]==p["spell_source"]["page"],s["spell_id"]+": source/page")
  req(s["direct_class_list_ids"]==p["direct_class_list_ids"] and s["ritual_tag"]==p["ritual_tag"],s["spell_id"]+": list/ritual")
  expected={a["class_id"]:a for a in c["direct_class_access"]}; classes=[a["owner"]["class_id"] for a in s["direct_class_access"]]
  req(len(classes)==len(set(classes)) and set(classes)==set(expected),s["spell_id"]+": direct class set")
  for r in s["direct_class_access"]:
   all_ids.append(r["access_id"]); direct+=1; cl=r["owner"]["class_id"]
   req(r["verification_status"]=="verified" and r["owner"]["scope"]=="class",r["access_id"]+": direct owner")
   req(r["spell_class_identity"]["mode"]=="explicit_class" and r["spell_class_identity"]["class_id"]==cl,r["access_id"]+": direct identity")
   req(r["acquisition"]["trigger"]=="class_level" and r["acquisition"]["level"]==expected[cl]["minimum_single_class_class_level"],r["access_id"]+": level")
   req(r["casting_ability"]["ability"]==expected[cl]["spellcasting_ability"],r["access_id"]+": ability")
   req(source_ok(r),r["access_id"]+": source page")
   if cl in {"Paladin","Ranger"}: req(r["acquisition"]["level"]==2,r["access_id"]+": half caster start")
  fids=[a["access_id"] for a in s["feature_access"]]
  req(len(fids)==len(set(fids)),s["spell_id"]+": duplicate feature id")
  for r in s["feature_access"]:
   all_ids.append(r["access_id"]); feature+=1
   req(r["verification_status"]=="verified" and source_ok(r),r["access_id"]+": feature source/status")
   if r["owner"]["scope"]=="race": req(r["acquisition"]["trigger"]=="character_creation",r["access_id"]+": race acquisition")
   if r["owner"]["scope"]=="feat": req(r["acquisition"]["trigger"]=="feat_selection",r["access_id"]+": feat acquisition")
   if r["access_behavior"]=="always_prepared":
    req(r["spell_class_identity"]["mode"]=="explicit_class" and r["spell_class_identity"]["class_id"]==r["owner"]["class_id"],r["access_id"]+": owner result identity")
    req(r["accounting"]["counts_toward_prepared_limit"] is False,r["access_id"]+": prepared limit")
   if r["access_behavior"]=="class_list_expansion":
    req(r["spell_class_identity"]["class_id"]=="Warlock" and r["accounting"]["automatically_learned"] is False and r["accounting"]["automatically_prepared"] is False,r["access_id"]+": expanded list semantics")
   if r["access_behavior"]=="additional_known_spell": req(r["accounting"]["counts_toward_known_limit"] is False,r["access_id"]+": additional known")
   if r["access_behavior"]=="ritual_book_entry": req(r["ritual_only"] and s["ritual_tag"],r["access_id"]+": ritual-only")
   if r["owner"].get("feat_id") in {"fey_touched","shadow_touched"}: req(r["selected_from"]["mode"]=="no_class_list_requirement_in_source_text",r["access_id"]+": Touched school-only")
   if r["owner"].get("subclass_id")=="eldritch_knight": req(r["selection"]["groups"][0]["filters"]["allowed_schools"]==["abjuration","evocation"],r["access_id"]+": EK school filter")
   if r["owner"].get("subclass_id")=="arcane_trickster": req(r["selection"]["groups"][0]["filters"]["allowed_schools"]==["enchantment","illusion"],r["access_id"]+": AT school filter")
   for cr in r["casting_routes"]:
    if cr["kind"]=="limited_free_cast":
     req(cr.get("use_limit") and cr.get("recharge"),r["access_id"]+": free route fields")
     req(cr["use_limit"]["scope"]==cr["recharge"]["pool"],r["access_id"]+": route scope/recharge")
    else: req(cr.get("use_limit") is None and cr.get("recharge") is None,r["access_id"]+": non-limited route cannot inherit limit")
 req(len(all_ids)==len(set(all_ids)),"duplicate access_id")
 hints=m["hint_audit"]; hids=[h["hint_id"] for h in hints]
 req(len(hints)==56 and len(set(hids))==56,"56 hint coverage")
 for h in hints:
  req(h["outcome"] in {"verified","corrected","rejected","unresolved"} and h["spell_id"] in orig,h["hint_id"]+": hint result")
  if h["outcome"] in {"verified","corrected"}:
   s=next(s for s in rows if s["spell_id"]==h["spell_id"])
   req(h["access_id"] and any(r["access_id"]==h["access_id"] for r in s["feature_access"]),h["hint_id"]+": hint route")
   req(h["source_evidence"] and h["source_evidence"].get("page") is not None,h["hint_id"]+": hint source")
 for s in rows: req(s["kanguen_hint_count"]==sum(h["spell_id"]==s["spell_id"] for h in hints),s["spell_id"]+": hint count")
 tie=next(r for s in rows if s["spell_id"]=="hellish_rebuke" for r in s["feature_access"] if r["owner"].get("race_id")=="tiefling")
 gith=next(r for s in rows if s["spell_id"]=="shield" for r in s["feature_access"] if r["owner"].get("race_id")=="githzerai")
 art=next(r for s in rows if s["spell_id"]=="absorb_elements" for r in s["feature_access"] if r["owner"].get("feat_id")=="artificer_initiate_2014")
 req(tie["cast_at_level"]==2,"Tiefling cast level")
 req(gith["casting_ability"]["ability"]=="Wisdom","Githzerai ability")
 req(art["spell_class_identity"]["mode"]=="unresolved","Artificer identity")
 req(any(x["kind"]=="limited_free_cast" for x in art["casting_routes"]) and any(x["kind"]=="spell_slot" for x in art["casting_routes"]),"Artificer free/slot routes")
 return {"spells":len(rows),"direct":direct,"features":feature,"hints":len(hints),"rituals":sum(s["ritual_tag"] for s in rows)}
def rejected(pre,cm,m,k):
 x=copy.deepcopy(m)
 if k=="duplicate_spell": x["spells"].append(copy.deepcopy(x["spells"][0]))
 elif k=="remove_spell": x["spells"].pop()
 elif k=="duplicate_access": x["spells"][0]["direct_class_access"].append(copy.deepcopy(x["spells"][0]["direct_class_access"][0]))
 elif k=="remove_source_page": x["spells"][0]["direct_class_access"][0]["source_evidence"][0]["page"]=None
 elif k=="remove_hint_outcome": x["hint_audit"][0]["outcome"]=None
 elif k=="domain_identity": next(r for s in x["spells"] for r in s["feature_access"] if r["access_behavior"]=="always_prepared")["spell_class_identity"]["class_id"]="Wizard"
 elif k=="paladin_class_level": next(r for s in x["spells"] if "Paladin" in s["direct_class_list_ids"] for r in s["direct_class_access"] if r["owner"]["class_id"]=="Paladin")["acquisition"]["level"]=1
 elif k=="nonritual_book_route":
  r=next(r for s in x["spells"] if s["ritual_tag"] for r in s["feature_access"] if r["access_behavior"]=="ritual_book_entry")
  next(s for s in x["spells"] if not s["ritual_tag"])["feature_access"].append(copy.deepcopy(r))
 elif k=="warlock_auto_learn": next(r for s in x["spells"] for r in s["feature_access"] if r["access_behavior"]=="class_list_expansion")["accounting"]["automatically_learned"]=True
 elif k=="ek_school_filter": next(r for s in x["spells"] for r in s["feature_access"] if r["owner"].get("subclass_id")=="eldritch_knight")["selection"]["groups"][0]["filters"]["allowed_schools"]=[]
 elif k=="fey_list_constraint": next(r for s in x["spells"] for r in s["feature_access"] if r["owner"].get("feat_id")=="fey_touched")["selected_from"]["mode"]="any_class_list"
 elif k=="artificer_identity": next(r for s in x["spells"] for r in s["feature_access"] if r["owner"].get("feat_id")=="artificer_initiate_2014")["spell_class_identity"]={"mode":"explicit_class","class_id":"Wizard","unresolved_reason":None}
 elif k=="slot_route_limited":
  r=next(r for s in x["spells"] for r in s["feature_access"] if r["owner"].get("feat_id")=="artificer_initiate_2014")
  c=next(c for c in r["casting_routes"] if c["kind"]=="spell_slot"); c["use_limit"]={"count":1,"scope":"per_spell"};c["recharge"]={"kind":"long_rest","pool":"per_spell"}
 try: validate(pre,cm,x)
 except Exception: return True
 return False
def main():
 pre=load(PRE);cm=load(CM);m=load(MATRIX);cases=load(CASES);stats=validate(pre,cm,m)
 for case in cases["negative_cases"]: req(rejected(pre,cm,m,case["mutation"]),"negative case passed: "+case["id"])
 print(f"Inventory: {stats['spells']}/72 PASS")
 print(f"Direct class routes: {stats['direct']} PASS")
 print(f"Feature access routes: {stats['features']} PASS")
 print(f"Kanguen hints: {stats['hints']}/56 PASS")
 print(f"Ritual-tagged spells: {stats['rituals']}")
 print(f"Negative mutations rejected: {len(cases['negative_cases'])}/{len(cases['negative_cases'])} PASS")
if __name__=="__main__":main()
