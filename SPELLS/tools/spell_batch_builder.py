#!/usr/bin/env python3
"""Universal D&D 5e (2014) spell-batch authoring helper.

prepare: inventory -> authoring workpack + exact 20-field draft batch scaffold
finalize: completed draft batch -> canonical schema validation + safe assembly
Draft scaffolds contain explicit TODOs and unknown evidence states; the tool never
invents mechanics, translations, source verification, errata, effects, or automation.
"""
from __future__ import annotations
import argparse, copy, json, os, re, sys
from pathlib import Path

ROOT = Path(os.environ.get("GM_SPELLS_ROOT", Path(__file__).resolve().parents[2])).resolve()
INV = Path("SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json")
SCHEMA = Path("SPELLS/schema/spell.schema.1.2.0.json")
BATCHES = Path("SPELLS/batches")
FIELDS = ["id","name_tr","name_original","level","school","casting_time","range","components","material","duration","concentration","ritual","description","higher_levels","access","effects","automation","sources","status","notes"]
BOOKS = {"PHB":"Player's Handbook (2014)","XGE":"Xanathar's Guide to Everything (2017)","SCAG":"Sword Coast Adventurer's Guide (2015)"}
PLACEHOLDER = re.compile(r"(__TODO__|\bTODO\b|\bTBD\b|PLACEHOLDER|FILL_ME)", re.I)

class BuildError(Exception): pass

def pathof(p):
    p=Path(p)
    return p if p.is_absolute() else ROOT/p

def read(p):
    try: return json.loads(pathof(p).read_text(encoding="utf-8"))
    except FileNotFoundError as e: raise BuildError(f"Dosya yok: {p}") from e
    except json.JSONDecodeError as e: raise BuildError(f"JSON hatalı ({p}): {e}") from e

def inventory():
    data=read(INV); rows=data.get("spells")
    if not isinstance(rows,list): raise BuildError("Katalogda spells dizisi yok.")
    result={}
    for x in rows:
        sid=x.get("id")
        if not sid or sid in result: raise BuildError(f"Envanterde boş/tekrarlı ID: {sid}")
        result[sid]=x
    return result

def canonical_ids():
    ids=set()
    for p in sorted((ROOT/BATCHES).glob("batch-*.json")):
        for x in read(p).get("spells",[]):
            sid=x.get("id")
            if sid in ids: raise BuildError(f"Kanonik batch'lerde yinelenen ID: {sid}")
            if sid: ids.add(sid)
    return ids

def direct_access(item):
    classes=item.get("source_class_list_ids") or []
    allowed={"Barbarian","Bard","Cleric","Druid","Fighter","Monk","Paladin","Ranger","Rogue","Sorcerer","Warlock","Wizard"}
    if len(classes)!=len(set(classes)) or set(classes)-allowed:
        raise BuildError(f"{item['id']}: direct class list hatalı: {classes}")
    return [{"scope":"class","class_id":c,"subclass_id":None,"feature_id":None,"race_id":None,
             "access_type":"class_list","level":None,"source":item.get("primary_source"),
             "eligible_list_mode":"not_applicable","eligible_list_class_ids":[]} for c in classes]

def record_draft(item):
    """Create a schema-shaped authoring draft without asserting unresearched facts."""
    unknown={field:"unknown" for field in FIELDS}
    unknown["id"]="normalized"
    return {
        "id":item["id"],
        "name_tr":item.get("name_tr") or "__TODO__",
        "name_original":item.get("name_original") or "__TODO__",
        "level":item.get("level") if item.get("level") is not None else "__TODO__",
        "school":item.get("school") or "__TODO__",
        "casting_time":{"kind":"__TODO__","amount":None,"unit":None,"trigger":None,"special_text":None},
        "range":{"kind":"__TODO__","distance":None,"unit":None,"shape":None,"area_size":None,"special_text":None},
        "components":{"verbal":"__TODO__","somatic":"__TODO__","material":"__TODO__"},
        "material":{"required":"__TODO__","description_tr":"__TODO__","cost_gp":None,"consumed":None},
        "duration":{"kind":"__TODO__","amount":None,"unit":None,"ends_when":[],"special_text":None},
        "concentration":"__TODO__",
        "ritual":"__TODO__",
        "description":"__TODO__",
        "higher_levels":"__TODO__",
        "access":direct_access(item),
        "effects":[],
        "automation":[],
        "sources":[],
        "status":"needs_review",
        "notes":[
            {"kind":"field_status_map","values":unknown,
             "text":"Otomatik authoring taslağı: her alan, 2014 birincil kaynak ve çeviri kanıtıyla tek tek tamamlanmalıdır.",
             "field":None,"source_ids":[]},
            {"kind":"research_note",
             "text":"Bu kayıttaki envanter değerleri yalnız başlangıç ipucudur. Mekanik, çeviri, kaynak/sayfa, errata, effect ve automation araştırılmadan doğrulanmış kabul edilmez. access[] doğrudan sınıf listesi seed'idir; kaynak kontrolü gerekir.",
             "field":None,"source_ids":[]}
        ]
    }


def list_cmd(a):
    rows=[x for x in inventory().values() if x.get("level")==a.level and x["id"] not in canonical_ids()]
    print(f"Seviye {a.level}: {len(rows)} büyü henüz kanonik değil.")
    for n,x in enumerate(rows,1):
        print(f"{n:>2}. {x['id']} | {x.get('name_original')} | {x.get('primary_source')} p.{x.get('primary_page')} | {', '.join(x.get('source_class_list_ids') or [])}")
    return 0

def prepare(a):
    inv=inventory(); done=canonical_ids()
    remaining=[x for x in inv.values() if x.get("level")==a.level and x["id"] not in done]
    if a.ids:
        if len(a.ids)!=len(set(a.ids)): raise BuildError("--ids içinde tekrar var.")
        missing=[s for s in a.ids if s not in inv]
        wrong=[s for s in a.ids if s in inv and inv[s].get("level")!=a.level]
        used=[s for s in a.ids if s in done]
        if missing or wrong or used: raise BuildError(f"ID kontrolü: bulunmayan={missing}, yanlış_seviye={wrong}, zaten_kanonik={used}")
        chosen=[inv[s] for s in a.ids]
    else: chosen=remaining[:a.size]
    if not chosen: raise BuildError("Hazırlanacak büyü bulunamadı.")
    if len(chosen)>10: raise BuildError("Batch en fazla 10 büyü olabilir.")
    if not re.fullmatch(r"batch-[0-9]{3}-level-[0-9]",a.batch_id): raise BuildError("batch-id örneği: batch-013-level-2")
    spells=[]
    for x in chosen:
        spells.append({
            "id":x["id"],"name_original":x.get("name_original"),"name_tr_inventory":x.get("name_tr"),
            "name_tr_status_hint":"known_in_inventory" if x.get("name_tr") else "unknown_translation",
            "level":x.get("level"),"school_inventory_hint":x.get("school"),
            "primary_source_inventory_hint":x.get("primary_source"),
            "primary_page_inventory_hint_not_verified":x.get("primary_page"),
            "source_class_list_ids":x.get("source_class_list_ids") or [],
            "access_seed_direct_class_lists_only":direct_access(x),
            "subclass_access_hints_not_canonical":x.get("subclass_access") or [],
            "checks":["Basılı 2014 ilk yayın kaynağını ve sayfayı doğrula; envanter locator'ı yalnız ipucudur.",
             "Resmî errata, yeniden basım ve kaynak çelişkilerini ayrı kontrol et/REVIEW et.",
             "Kanguen Türkçe adını referans al; doğrulanmayan çeviriyi verified yapma.",
             "Tüm 20 alanı ve field_status_map'i kanıta göre tamamla.",
             "Her gerçek mekanik için typed effect; her effect_id için birebir automation üret.",
             "Tier'ı uygulama koduna değil, kuralın deterministikliğine göre seç.",
             "Subclass/race/feat/expanded-list erişimini canonical access[] içine koyma."]
        })
    sources=sorted({x.get("primary_source") for x in chosen if x.get("primary_source")})
    out=pathof(a.output or f"SPELLS/workpacks/drafts/{a.batch_id}.authoring.json")
    draft_out=None if a.no_draft_batch else pathof(a.draft_batch_output or f"SPELLS/workpacks/drafts/{a.batch_id}.draft-batch.json")
    targets=[out]+([draft_out] if draft_out else [])
    if len({p.resolve() for p in targets})!=len(targets): raise BuildError("Workpack ve batch taslak çıktıları farklı dosyalar olmalı.")
    existing=[str(p) for p in targets if p.exists()]
    if existing and not a.force: raise BuildError(f"Dosya mevcut: {existing}; --force olmadan üzerine yazmıyorum.")
    pack={"format":"gm_masasi_spell_authoring_workpack_v1","draft_only":True,"ruleset":"D&D 5e 2014","schema_version":"1.2.0",
      "tool":"SPELLS/tools/spell_batch_builder.py","batch":{"batch_id":a.batch_id,"level":a.level,"record_count":len(chosen),
      "source_boundary":[BOOKS.get(s,s) for s in sources]},"canonical_record_fields":FIELDS,"spells":spells,
      "canonical_output_path":f"SPELLS/batches/{a.batch_id}.json",
      "draft_batch_output_path":(str(draft_out.relative_to(ROOT)) if draft_out.is_relative_to(ROOT) else str(draft_out)) if draft_out else None,
      "hard_guards":["Bu dosya kanonik kayıt değildir; mekanik/kaynak uydurmaz.",
       "Companion draft-batch dosyası tam 20 alanlı authoring iskeletidir; placeholder içerir ve JSON Schema'dan geçmesi beklenmez.",
       "Envanter değerleri yalnız ipucudur; field_status_map başlangıçta unknown bırakılır.",
       "access[] finalleştirmede inventory.source_class_list_ids üzerinden yeniden kurulur.",
       "effects, automation ve sources araştırma olmadan boş bırakılır.",
       "Schema 1.2.0 değiştirilemez; yalnız D&D 5e 2014, 2024/5.5e/UA hariç."]}
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(pack,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    if draft_out:
        draft_out.parent.mkdir(parents=True,exist_ok=True)
        draft_batch={"schema_version":"1.2.0","ruleset":"D&D 5e 2014","batch_id":a.batch_id,
          "record_count":len(chosen),"source_boundary":[],"spells":[record_draft(x) for x in chosen]}
        draft_out.write_text(json.dumps(draft_batch,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(f"Workpack: {out} | {len(chosen)} büyü | {', '.join(x['id'] for x in chosen)}")
    if draft_out: print(f"20 alanlı batch taslağı: {draft_out} | TODO alanları araştırmayla tamamla")
    print("Sayfa ipuçları doğrulanmış provenans değildir; source verification zorunludur.")
    return 0

def walk_strings(v,p="$"):
    if isinstance(v,str) and PLACEHOLDER.search(v): yield p,v
    elif isinstance(v,list):
        for i,x in enumerate(v): yield from walk_strings(x,f"{p}[{i}]")
    elif isinstance(v,dict):
        for k,x in v.items(): yield from walk_strings(x,f"{p}.{k}")

def status_map(r):
    maps=[n for n in r.get("notes",[]) if isinstance(n,dict) and n.get("kind")=="field_status_map"]
    if len(maps)!=1 or not isinstance(maps[0].get("values"),dict) or set(maps[0]["values"])!=set(FIELDS):
        raise BuildError(f"{r.get('id')}: tam bir field_status_map / 20 alan gerekli.")
    return maps[0]["values"],maps[0]

def finalize(a):
    wp=read(a.workpack); batch=read(a.input)
    if wp.get("format")!="gm_masasi_spell_authoring_workpack_v1" or wp.get("draft_only") is not True:
        raise BuildError("Tanımlı authoring workpack değil.")
    if wp.get("schema_version")!="1.2.0" or batch.get("schema_version")!="1.2.0" or batch.get("ruleset")!="D&D 5e 2014":
        raise BuildError("Yalnız D&D 5e 2014 / schema 1.2.0 kabul edilir.")
    bid=wp["batch"]["batch_id"]
    if batch.get("batch_id")!=bid: raise BuildError(f"batch_id {bid} olmalı.")
    inv=inventory(); expected=[x["id"] for x in wp["spells"]]; rows=batch.get("spells",[])
    ids=[x.get("id") for x in rows]
    if len(ids)!=len(set(ids)) or set(ids)!=set(expected): raise BuildError(f"Workpack kapsamı değişti. Eksik={set(expected)-set(ids)}, fazla={set(ids)-set(expected)}")
    if batch.get("record_count")!=len(rows): raise BuildError("record_count yanlış.")
    for r in rows:
        item=inv[r["id"]]
        for k in ("name_original","level","school"):
            if r.get(k)!=item.get(k): raise BuildError(f"{r['id']}: {k} envanterle uyuşmuyor.")
        r["access"]=direct_access(item)
        values,note=status_map(r)
        if values.get("id")=="unknown": values["id"]="normalized"
        if not item.get("name_tr"): values["name_tr"]="unknown"
        note["text"]="20 alanlı kanıt haritası. access[] yalnız inventory.source_class_list_ids ile yeniden oluşturuldu; basılı kaynak kontrolü ayrıca yapılmalıdır."
        r["notes"]=[n for n in r["notes"] if not (isinstance(n,dict) and n.get("kind")=="research_note" and n.get("field")=="access" and "spell_batch_builder.py" in n.get("text",""))]
        r["notes"].append({"kind":"research_note","text":"spell_batch_builder.py yalnız doğrudan inventory.source_class_list_ids üyeliklerini canonical access[] alanına ekledi. Subclass/race/feat/expanded-list/feature yolları hariçtir; birincil kaynak sınıf listeleri ayrıca doğrulanmalıdır.","field":"access","source_ids":[]})
        if set(r)!=set(FIELDS) or len(r)!=20: raise BuildError(f"{r['id']}: kayıt tam 20 alan değil.")
        eids=[e.get("effect_id") for e in r.get("effects",[])]
        aids=[x.get("effect_id") for x in r.get("automation",[])]
        if not eids or not aids or len(eids)!=len(set(eids)) or len(aids)!=len(set(aids)) or set(eids)!=set(aids):
            raise BuildError(f"{r['id']}: effects/automation boş, tekrarlı veya eşleşmiyor.")
        roles={s.get("role") for s in r.get("sources",[]) if isinstance(s,dict)}
        if not {"primary_rule","translation_reference","errata"}.issubset(roles):
            raise BuildError(f"{r['id']}: primary_rule, translation_reference ve errata kaynak rolleri zorunlu.")
        unknown=[k for k,v in values.items() if v=="unknown"]
        if r.get("status")=="verified" and unknown: r["status"]="needs_review"
        if r.get("status")=="verified" and not all(s.get("verified") is True for s in r["sources"]):
            r["status"]="needs_review"
    placeholders=list(walk_strings(batch))
    if placeholders: raise BuildError(f"Placeholder kaldı: {placeholders[0]}")
    try:
        from jsonschema import Draft202012Validator,FormatChecker
    except ImportError as e: raise BuildError("jsonschema paketi gerekli; requirements-validation.txt kur.") from e
    schema=read(SCHEMA); Draft202012Validator.check_schema(schema)
    validator=Draft202012Validator(schema,format_checker=FormatChecker())
    errors=[f"{r['id']} /{'/'.join(map(str,e.path))}: {e.message}" for r in rows for e in validator.iter_errors(r)]
    if errors: raise BuildError("JSON Schema hataları:\n"+"\n".join(errors[:30]))
    if canonical_ids().intersection(ids): raise BuildError("Bu batch içindeki ID'lerden biri zaten kanonik.")
    batch["source_boundary"]=sorted({s["book"] for r in rows for s in r["sources"] if s.get("role")=="primary_rule"})
    out=pathof(a.output)
    if out.exists() and not a.force: raise BuildError(f"Kanonik çıktı mevcut: {out}; korunan batch üzerine yazılmaz.")
    out.parent.mkdir(parents=True,exist_ok=True); out.write_text(json.dumps(batch,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(f"Kanonik çıktı hazır: {out} | {len(rows)} kayıt | Schema 1.2.0 PASS | 20 alan PASS | effect/automation parity PASS")
    print("Şimdi genel validator ve batch'e özel mekanik regresyon testlerini çalıştır.")
    return 0

def main():
    p=argparse.ArgumentParser(description="Her seviye için genel D&D 5e 2014 spell batch aracı.")
    sub=p.add_subparsers(dest="cmd",required=True)
    q=sub.add_parser("list"); q.add_argument("--level",type=int,choices=range(10),required=True); q.set_defaults(fn=list_cmd)
    q=sub.add_parser("prepare"); q.add_argument("--level",type=int,choices=range(10),required=True); q.add_argument("--batch-id",required=True)
    q.add_argument("--size",type=int,default=8); q.add_argument("--ids",nargs="+"); q.add_argument("--output")
    q.add_argument("--draft-batch-output"); q.add_argument("--no-draft-batch",action="store_true")
    q.add_argument("--force",action="store_true"); q.set_defaults(fn=prepare)
    q=sub.add_parser("finalize"); q.add_argument("--workpack",required=True); q.add_argument("--input",required=True); q.add_argument("--output",required=True); q.add_argument("--force",action="store_true"); q.set_defaults(fn=finalize)
    a=p.parse_args()
    if a.cmd=="prepare" and not 1<=a.size<=10: p.error("--size 1-10 olmalı.")
    try: return a.fn(a)
    except BuildError as e: print(f"HATA: {e}",file=sys.stderr); return 2

if __name__=="__main__": raise SystemExit(main())
