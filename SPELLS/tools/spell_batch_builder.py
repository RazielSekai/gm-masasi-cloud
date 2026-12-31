#!/usr/bin/env python3
"""Universal D&D 5e (2014) spell-batch authoring helper.

prepare: inventory -> authoring workpack + exact 20-field draft batch scaffold
finalize: completed draft batch -> canonical schema validation + safe assembly
Draft scaffolds contain explicit TODOs and unknown evidence states; the tool never
invents mechanics, translations, source verification, errata, effects, or automation.
"""
from __future__ import annotations
import argparse, hashlib, json, os, re, sys, urllib.request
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

def reserved_workpack_ids():
    """Return spell IDs held by open authoring workpacks.

    The canonical builder writes workpacks as *.authoring.json under drafts/.
    Completed packs are moved to workpacks/completed/ and no longer reserve IDs.
    A malformed active workpack fails closed rather than allowing duplicate assignment.
    """
    directory=ROOT/"SPELLS/workpacks/drafts"
    reserved=set()
    if not directory.exists():
        return reserved
    for path in sorted(directory.glob("*.authoring.json")):
        pack=read(path)
        if pack.get("format")!="gm_masasi_spell_authoring_workpack_v1" or pack.get("draft_only") is not True:
            continue
        if pack.get("status") in {"completed","cancelled"}:
            continue
        spells=pack.get("spells",[])
        if not isinstance(spells,list):
            raise BuildError(f"Workpack spells alanı dizi değil: {path}")
        for item in spells:
            if not isinstance(item,dict) or not isinstance(item.get("id"),str):
                raise BuildError(f"Workpack içinde geçersiz spell ID: {path}")
            reserved.add(item["id"])
    return reserved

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


SCHOOL_CODES = {
    "A": "abjuration", "C": "conjuration", "D": "divination",
    "E": "enchantment", "V": "evocation", "I": "illusion",
    "N": "necromancy", "T": "transmutation",
}
TIME_UNITS = {"dakika": "minute", "saat": "hour", "sıra": "round"}
DURATION_UNITS = {"dakika": "minute", "saat": "hour", "gün": "day", "sıra": "round"}
AREA_SHAPES = {"radius": "sphere", "sphere": "sphere", "cone": "cone",
               "line": "line", "hemisphere": "hemisphere", "cube": "cube"}

def git_blob_sha(raw):
    """Return the Git object SHA-1 for exact file bytes, not a plain SHA-1."""
    return hashlib.sha1(b"blob " + str(len(raw)).encode("ascii") + b"\0" + raw).hexdigest()

def fetch_kanguen(a):
    data = read(INV)
    out_dir = pathof(a.output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    for source in data.get("source_files", []):
        url = source.get("raw_url", "")
        if not url.startswith("https://raw.githubusercontent.com/kanguen/kanguen.github.io/"):
            raise BuildError(f"Güvenilmeyen Kanguen kaynak URL'si: {url}")
        target = out_dir / source["file"]
        expected = source.get("blob_sha")
        if target.exists() and not a.force:
            actual = git_blob_sha(target.read_bytes())
            if actual != expected:
                raise BuildError(f"Önbellek SHA uyuşmazlığı: {target}; --force ile yeniden indir.")
            print(f"Önbellek doğrulandı: {target} ({actual})")
            continue
        request = urllib.request.Request(url, headers={"User-Agent": "GM-Masasi-Spell-Batch-Builder/2"})
        try:
            with urllib.request.urlopen(request, timeout=45) as response:
                raw = response.read()
        except Exception as e:
            raise BuildError(f"Kanguen kaynağı indirilemedi ({url}): {e}") from e
        actual = git_blob_sha(raw)
        if actual != expected:
            raise BuildError(f"Kanguen SHA uyuşmazlığı ({source['file']}): beklenen {expected}, gelen {actual}")
        target.write_bytes(raw)
        print(f"İndirildi ve Git blob SHA doğrulandı: {target} ({actual})")
    print("Kanguen 1.44.0 üç kaynak dosyası sabit envanter SHA'larıyla doğrulandı.")
    return 0

def load_kanguen_sources(source_dir):
    inventory_data = read(INV)
    loaded = {}
    for source in inventory_data.get("source_files", []):
        path = pathof(Path(source_dir) / source["file"])
        if not path.is_file():
            raise BuildError(f"Kanguen kaynak dosyası bulunamadı: {path}; önce fetch-kanguen çalıştır.")
        raw_bytes = path.read_bytes()
        actual = git_blob_sha(raw_bytes)
        if actual != source.get("blob_sha"):
            raise BuildError(f"Kanguen kaynak SHA uyuşmuyor: {path}; beklenen {source.get('blob_sha')}, gelen {actual}")
        try:
            payload = json.loads(raw_bytes.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as e:
            raise BuildError(f"Kanguen JSON okunamadı ({path}): {e}") from e
        spells = payload.get("spell")
        if not isinstance(spells, list) or len(spells) != source.get("record_count"):
            raise BuildError(f"Kanguen kayıt sayısı uyuşmuyor: {path}")
        loaded[source["source"]] = (source, spells)
    return inventory_data, loaded


def audit_kanguen_sources(source_dir):
    inventory_data, sources = load_kanguen_sources(source_dir)
    inv_by_key = {(x.get("primary_source"), x.get("name_original")): x for x in inventory_data["spells"]}
    seen = set()
    total = 0
    for book_code, (_, raw_spells) in sources.items():
        for raw in raw_spells:
            original, _ = kanguen_title_parts(raw.get("name"))
            key = (book_code, original)
            if key in seen:
                raise BuildError(f"Kanguen kaynağında yinelenen kayıt: {key}")
            seen.add(key)
            item = inv_by_key.get(key)
            if not item:
                raise BuildError(f"Envanter karşılığı bulunamadı: {key}")
            if raw.get("level") != item.get("level"):
                raise BuildError(f"{item['id']}: seviye eşleşmesi başarısız.")
            if SCHOOL_CODES.get(raw.get("school")) != item.get("school"):
                raise BuildError(f"{item['id']}: okul eşleşmesi başarısız.")
            if raw.get("page") != item.get("primary_page"):
                raise BuildError(f"{item['id']}: sayfa eşleşmesi başarısız.")
            total += 1
    if total != len(inventory_data["spells"]) or seen != set(inv_by_key):
        missing = set(inv_by_key) - seen
        extra = seen - set(inv_by_key)
        raise BuildError(f"Kanguen/enkvanter kapsam uyuşmazlığı. Sayı={total}/{len(inv_by_key)}, eksik={list(missing)[:5]}, fazla={list(extra)[:5]}")
    return total

def audit_kanguen(a):
    total = audit_kanguen_sources(a.source_dir)
    print(f"Kanguen 1.44.0 ↔ inventory çapraz denetimi: {total}/{total} büyü | ad, kitap, seviye, okul ve sayfa PASS")
    return 0


def flatten_kanguen_text(value):
    """Flatten Kanguen entries/lists/tables while preserving visible wording."""
    if isinstance(value, str):
        text = re.sub(r"\{@[A-Za-z]+\s+([^}|]+)(?:\|[^}]*)?\}", r"\1", value)
        return text.strip()
    if isinstance(value, list):
        return "\n".join(x for x in (flatten_kanguen_text(v) for v in value) if x)
    if isinstance(value, dict):
        parts = []
        if value.get("name"):
            parts.append(str(value["name"]).strip() + ":")
        for key in ("entries", "items", "colLabels", "rows"):
            if key in value:
                child = flatten_kanguen_text(value[key])
                if child:
                    parts.append(child)
        if not parts and isinstance(value.get("text"), str):
            parts.append(flatten_kanguen_text(value["text"]))
        return "\n".join(parts)
    return ""

def kanguen_title_parts(title):
    title = str(title or "").strip()
    if " (" in title and title.endswith(")"):
        original, translated = title.split(" (", 1)
        return original.strip(), translated[:-1].strip()
    return title, None

def map_kanguen_time(entries):
    if not isinstance(entries, list) or len(entries) != 1:
        return {"kind": "__TODO__", "amount": None, "unit": None, "trigger": None, "special_text": "__TODO__"}, False
    entry = entries[0] or {}
    unit = entry.get("unit")
    amount = entry.get("number")
    if unit == "eylem" and amount == 1:
        return {"kind": "action", "amount": 1, "unit": None, "trigger": None, "special_text": None}, True
    if unit == "bonus" and amount == 1:
        return {"kind": "bonus_action", "amount": 1, "unit": None, "trigger": None, "special_text": None}, True
    if unit == "reaksiyon":
        trigger = entry.get("condition")
        return {"kind": "reaction", "amount": None, "unit": None,
                "trigger": trigger or "__TODO__", "special_text": None}, bool(trigger)
    if unit in TIME_UNITS and isinstance(amount, (int, float)) and amount > 0:
        return {"kind": "timed", "amount": amount, "unit": TIME_UNITS[unit],
                "trigger": None, "special_text": None}, True
    return {"kind": "__TODO__", "amount": None, "unit": None, "trigger": None, "special_text": "__TODO__"}, False

def map_kanguen_range(value):
    value = value or {}
    raw_type = value.get("type")
    distance = value.get("distance") or {}
    dist_type = distance.get("type")
    amount = distance.get("amount")
    if raw_type == "point":
        if dist_type in ("self", "touch", "sight", "unlimited"):
            return {"kind": dist_type, "distance": None, "unit": None,
                    "shape": None, "area_size": None, "special_text": None}, True
        if dist_type in ("feet", "miles") and isinstance(amount, (int, float)) and amount >= 0:
            return {"kind": "point", "distance": amount, "unit": dist_type,
                    "shape": None, "area_size": None, "special_text": None}, True
        return {"kind": "__TODO__", "distance": None, "unit": None,
                "shape": None, "area_size": None, "special_text": "__TODO__"}, False
    if raw_type == "special":
        return {"kind": "special", "distance": None, "unit": None,
                "shape": None, "area_size": None, "special_text": "__TODO__"}, False
    if raw_type in AREA_SHAPES and dist_type in ("feet", "miles") and isinstance(amount, (int, float)) and amount > 0:
        shape = AREA_SHAPES[raw_type]
        if shape == "sphere" or shape == "hemisphere":
            area_size = {"radius": amount, "unit": dist_type}
        elif shape == "cube":
            area_size = {"side": amount, "unit": dist_type}
        else:
            area_size = {"length": amount, "unit": dist_type}
        label = {"sphere": "radius", "hemisphere": "hemisphere", "cone": "cone",
                 "line": "line", "cube": "cube"}[shape]
        return {"kind": "self", "distance": amount, "unit": dist_type,
                "shape": shape, "area_size": area_size,
                "special_text": f"Self ({amount}-{dist_type} {label})"}, True
    return {"kind": "__TODO__", "distance": None, "unit": None,
            "shape": None, "area_size": None, "special_text": "__TODO__"}, False

def map_kanguen_duration(entries):
    if not isinstance(entries, list) or len(entries) != 1:
        return {"kind": "__TODO__", "amount": None, "unit": None, "ends_when": [], "special_text": "__TODO__"}, False
    entry = entries[0] or {}
    kind = entry.get("type")
    if kind == "instant":
        return {"kind": "instant", "amount": None, "unit": None, "ends_when": [], "special_text": None}, True
    if kind == "permanent":
        ends = entry.get("ends") or []
        return {"kind": "permanent", "amount": None, "unit": None,
                "ends_when": [str(x) for x in ends], "special_text": None}, True
    if kind == "timed":
        duration = entry.get("duration") or {}
        unit = duration.get("type")
        amount = duration.get("amount")
        if unit in DURATION_UNITS and isinstance(amount, (int, float)) and amount > 0:
            return {"kind": "timed", "amount": amount, "unit": DURATION_UNITS[unit],
                    "ends_when": [], "special_text": None}, True
    if kind == "special":
        return {"kind": "special", "amount": None, "unit": None,
                "ends_when": [], "special_text": "__TODO__"}, False
    return {"kind": "__TODO__", "amount": None, "unit": None,
            "ends_when": [], "special_text": "__TODO__"}, False

def map_kanguen_material(components):
    material = components.get("m")
    if material is None or material is False:
        return ({"verbal": bool(components.get("v")), "somatic": bool(components.get("s")), "material": False},
                {"required": False, "description_tr": None, "cost_gp": None, "consumed": False})
    if isinstance(material, str):
        description, cost, consumed = material, None, False
    elif isinstance(material, dict):
        description = material.get("text")
        cost = material.get("cost")
        consumed = bool(material.get("consume", False))
    else:
        description, cost, consumed = None, None, False
    if not isinstance(description, str) or not description.strip():
        description = "__TODO__"
    return ({"verbal": bool(components.get("v")), "somatic": bool(components.get("s")), "material": True},
            {"required": True, "description_tr": description, "cost_gp": cost, "consumed": consumed})

def hydrate_record(record, item, raw, source_meta, inventory_data):
    original_name, translated_name = kanguen_title_parts(raw.get("name"))
    if original_name != item.get("name_original"):
        raise BuildError(f"{record['id']}: Kanguen başlığı eşleşmiyor: {raw.get('name')}")
    if raw.get("level") != item.get("level"):
        raise BuildError(f"{record['id']}: Kanguen seviye uyuşmazlığı.")
    school = SCHOOL_CODES.get(raw.get("school"))
    if school != item.get("school"):
        raise BuildError(f"{record['id']}: Kanguen okul uyuşmazlığı: {raw.get('school')} / {school} / {item.get('school')}")
    if raw.get("page") != item.get("primary_page"):
        raise BuildError(f"{record['id']}: Kanguen sayfa locator uyuşmazlığı.")
    book_code = item.get("primary_source")
    time_data, time_ok = map_kanguen_time(raw.get("time"))
    range_data, range_ok = map_kanguen_range(raw.get("range"))
    duration_data, duration_ok = map_kanguen_duration(raw.get("duration"))
    components, material = map_kanguen_material(raw.get("components") or {})
    concentration = any(bool(x.get("concentration")) for x in (raw.get("duration") or []) if isinstance(x, dict))
    ritual = bool((raw.get("meta") or {}).get("ritual"))
    description = flatten_kanguen_text(raw.get("entries"))
    higher = flatten_kanguen_text(raw.get("entriesHigherLevel"))
    if not description:
        description = "__TODO__"
    record.update({
        "name_tr": translated_name or item.get("name_tr") or "__TODO__",
        "name_original": original_name,
        "level": raw["level"],
        "school": school,
        "casting_time": time_data,
        "range": range_data,
        "components": components,
        "material": material,
        "duration": duration_data,
        "concentration": concentration,
        "ritual": ritual,
        "description": description,
        "higher_levels": higher if higher else None,
        "access": direct_access(item),
        "status": "needs_review",
    })
    translation_source = {
        "source_id": f"{record['id']}_kanguen_translation",
        "book": f"Kanguen 5eTürkçe 1.44.0 ({book_code})",
        "page": raw.get("page") if isinstance(raw.get("page"), int) else None,
        "url": source_meta["raw_url"],
        "source_version": inventory_data.get("translation_version", "5eTürkçe 1.44.0"),
        "verified": True,
        "role": "translation_reference",
        "blob_sha": source_meta["blob_sha"],
    }
    primary_source = {
        "source_id": f"{record['id']}_primary_rule",
        "book": BOOKS.get(book_code, book_code or "2014 source book"),
        "page": None, "url": None,
        "source_version": "D&D 5e 2014; original printed entry/page requires independent verification",
        "verified": False, "role": "primary_rule", "blob_sha": None,
    }
    errata_source = {
        "source_id": f"{record['id']}_official_errata_review",
        "book": f"Official {BOOKS.get(book_code, book_code)} errata",
        "page": None, "url": None,
        "source_version": "2014 official errata review required; no finding pre-assumed",
        "verified": False, "role": "errata", "blob_sha": None,
    }
    record["sources"] = [primary_source, translation_source, errata_source]
    maps = [n for n in record.get("notes", []) if isinstance(n, dict) and n.get("kind") == "field_status_map"]
    if len(maps) != 1:
        raise BuildError(f"{record['id']}: hydration öncesi tek field_status_map gerekli.")
    values = maps[0]["values"]
    for key in FIELDS:
        values[key] = "unknown"
    values.update({
        "id": "normalized", "name_tr": "normalized", "name_original": "inferred",
        "level": "inferred", "school": "inferred",
        "casting_time": "inferred" if time_ok else "unknown",
        "range": "inferred" if range_ok else "unknown",
        "components": "inferred", "material": "inferred",
        "duration": "inferred" if duration_ok else "unknown",
        "concentration": "inferred", "ritual": "inferred",
        "description": "inferred",
        "higher_levels": "inferred" if higher else "unknown",
        "access": "inferred", "effects": "unknown", "automation": "unknown",
        "sources": "inferred", "status": "normalized", "notes": "inferred",
    })
    maps[0]["text"] = "Kanguen 5eTürkçe 1.44.0 verisi SHA-1 Git blob kimliğiyle doğrulanmış seed'dir; 2014 birincil kural metni ve resmî errata ayrıca kontrol edilmeden kayıt verified yapılamaz."
    maps[0]["source_ids"] = [translation_source["source_id"]]
    notes = [n for n in record.get("notes", []) if not (isinstance(n, dict) and n.get("kind") == "research_note" and n.get("field") is None)]
    notes.append({
        "kind": "research_note",
        "text": "Bu kayıt Kanguen 5eTürkçe 1.44.0 ham verisinden seed edildi. Türkçe açıklama ve temel alanlar birincil PHB/XGE/SCAG metni yerine geçmez. Primary rule ve errata kaynakları bilerek verified=false bırakıldı. Effects/automation elle kanıta göre modellenmelidir.",
        "field": None,
        "source_ids": [translation_source["source_id"]],
    })
    if not time_ok:
        notes.append({"kind": "research_note", "text": "Kanguen casting-time verisi çoklu veya özel biçimde; canonical tek casting_time nesnesine güvenle indirgenemedi, elle araştırılmalı.", "field": "casting_time", "source_ids": [translation_source["source_id"]]})
    if not range_ok:
        notes.append({"kind": "research_note", "text": "Kanguen range verisi otomatik canonical biçime güvenle eşlenemedi; elle araştırılmalı.", "field": "range", "source_ids": [translation_source["source_id"]]})
    if not duration_ok:
        notes.append({"kind": "research_note", "text": "Kanguen duration birden fazla kip veya special süre içeriyor; tek canonical duration alanına güvenle indirgenemedi.", "field": "duration", "source_ids": [translation_source["source_id"]]})
    if not higher:
        notes.append({"kind": "research_note", "text": "Kanguen kaydında entriesHigherLevel bulunmadı; birincil 2014 kaynaktan upcast maddesi yokluğu ayrıca doğrulanmalı.", "field": "higher_levels", "source_ids": [translation_source["source_id"]]})
    tag_labels = {
        "damageInflict": "hasar tipleri", "savingThrow": "kurtulma zarları",
        "damageResist": "direnç türleri", "damageVulnerable": "hassasiyet türleri",
        "damageImmune": "bağışıklık türleri", "opposedCheck": "karşılaştırmalı kontroller",
    }
    tag_parts = []
    for key, label in tag_labels.items():
        vals = raw.get(key)
        if vals:
            if not isinstance(vals, list):
                vals = [vals]
            tag_parts.append(label + "=" + ", ".join(str(x) for x in vals))
    if tag_parts:
        notes.append({
            "kind": "research_note",
            "text": "Mekanik araştırma ipuçları (Kanguen metadata; typed effect değildir ve eksiksiz liste sayılmaz): " + "; ".join(tag_parts) + ". Her ipucunu birincil 2014 metninden doğrula.",
            "field": "effects",
            "source_ids": [translation_source["source_id"]],
        })
    record["notes"] = notes

def hydrate_batch(a):
    batch = read(a.input)
    if batch.get("schema_version") != "1.2.0" or batch.get("ruleset") != "D&D 5e 2014":
        raise BuildError("Yalnız D&D 5e 2014 / schema 1.2.0 draft batch hydrate edilebilir.")
    inventory_data, sources = load_kanguen_sources(a.source_dir)
    inv = inventory()
    source_index = {}
    for book_code, (meta, raw_spells) in sources.items():
        for raw in raw_spells:
            original, _ = kanguen_title_parts(raw.get("name"))
            key = (book_code, original)
            if key in source_index:
                raise BuildError(f"Kanguen kaynağında yinelenen başlık: {key}")
            source_index[key] = (meta, raw)
    for record in batch.get("spells", []):
        item = inv.get(record.get("id"))
        if not item:
            raise BuildError(f"Envanterde büyü yok: {record.get('id')}")
        key = (item.get("primary_source"), item.get("name_original"))
        match = source_index.get(key)
        if not match:
            raise BuildError(f"Kanguen kaynağında eşleşen büyü bulunamadı: {key}")
        meta, raw = match
        hydrate_record(record, item, raw, meta, inventory_data)
    out = pathof(a.output)
    if out.exists() and not a.force:
        raise BuildError(f"Çıktı mevcut: {out}; --force olmadan üzerine yazmıyorum.")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(batch, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Kanguen hydration tamamlandı: {out} | {len(batch.get('spells', []))} kayıt")
    print("Seed alanlar inferred olarak işaretlendi; primary rule ve errata verified=false.")
    return 0


def audit_hydration(a):
    inventory_data, sources = load_kanguen_sources(a.source_dir)
    inv_by_key = {(x.get("primary_source"), x.get("name_original")): x for x in inventory_data["spells"]}
    source_index = {}
    for book_code, (meta, raw_spells) in sources.items():
        for raw in raw_spells:
            original, _ = kanguen_title_parts(raw.get("name"))
            key = (book_code, original)
            if key in source_index:
                raise BuildError(f"Kanguen kaynağında yinelenen başlık: {key}")
            source_index[key] = (meta, raw)
    if len(inv_by_key) != len(inventory_data["spells"]):
        raise BuildError("Inventory key collision during hydration audit.")
    report = {
        "total": len(inventory_data["spells"]),
        "hydrated": 0,
        "by_level": {},
        "unresolved": {"casting_time": [], "range": [], "duration": [], "higher_levels": []},
        "known_data_only": ["effects", "automation"],
    }
    for item in inventory_data["spells"]:
        key = (item.get("primary_source"), item.get("name_original"))
        match = source_index.get(key)
        if not match:
            raise BuildError(f"Hydration audit: Kanguen source not found for {key}")
        level_bucket = report["by_level"].setdefault(str(item["level"]), {
            "total": 0, "casting_time_mapped": 0, "range_mapped": 0,
            "duration_mapped": 0, "higher_levels_present": 0,
        })
        level_bucket["total"] += 1
        meta, raw = match
        draft = record_draft(item)
        hydrate_record(draft, item, raw, meta, inventory_data)
        status = next(n["values"] for n in draft["notes"] if n.get("kind") == "field_status_map")
        report["hydrated"] += 1
        for field in ("casting_time", "range", "duration", "higher_levels"):
            if status[field] == "unknown":
                report["unresolved"][field].append(item["id"])
            else:
                key_name = {
                    "casting_time": "casting_time_mapped",
                    "range": "range_mapped",
                    "duration": "duration_mapped",
                    "higher_levels": "higher_levels_present",
                }[field]
                level_bucket[key_name] += 1
    if report["hydrated"] != report["total"]:
        raise BuildError(f"Hydration audit incomplete: {report['hydrated']}/{report['total']}")
    for level in sorted(report["by_level"], key=int):
        row = report["by_level"][level]
        print(
            f"Level {level}: {row['total']} spell | "
            f"time {row['casting_time_mapped']}/{row['total']} | "
            f"range {row['range_mapped']}/{row['total']} | "
            f"duration {row['duration_mapped']}/{row['total']} | "
            f"higher-level text present {row['higher_levels_present']}/{row['total']}"
        )
    print(f"Hydration mapping audit: {report['hydrated']}/{report['total']} records PASS")
    for field, ids in report["unresolved"].items():
        print(f"Manual review — {field}: {len(ids)} | {', '.join(ids) if ids else 'none'}")
    print("Typed effects and automation are intentionally not inferred from Kanguen metadata.")
    return 0


def scaffold_automation(a):
    batch = read(a.input)
    if batch.get("schema_version") != "1.2.0" or batch.get("ruleset") != "D&D 5e 2014":
        raise BuildError("Yalnız D&D 5e 2014 / schema 1.2.0 draft batch kabul edilir.")
    total = 0
    for record in batch.get("spells", []):
        effect_ids = [e.get("effect_id") for e in record.get("effects", [])]
        if not effect_ids or any(not x for x in effect_ids):
            raise BuildError(f"{record.get('id')}: önce effect_id içeren typed effects yazılmalı.")
        if len(effect_ids) != len(set(effect_ids)):
            raise BuildError(f"{record.get('id')}: effects içinde yinelenen effect_id var.")
        existing = record.get("automation", [])
        existing_ids = [x.get("effect_id") for x in existing]
        if len(existing_ids) != len(set(existing_ids)):
            raise BuildError(f"{record.get('id')}: automation içinde yinelenen effect_id var.")
        orphaned = set(existing_ids) - set(effect_ids)
        if orphaned:
            raise BuildError(f"{record.get('id')}: effects karşılığı olmayan automation satırı: {sorted(orphaned)}")
        by_id = {x["effect_id"]: x for x in existing}
        for effect_id in effect_ids:
            if effect_id not in by_id:
                existing.append({
                    "effect_id": effect_id,
                    "tier": "__TODO__",
                    "automated_steps": ["__TODO__"],
                    "required_inputs": ["__TODO__"],
                    "manual_steps": [],
                    "reason": "__TODO__",
                })
                total += 1
        record["automation"] = existing
    out = pathof(a.output)
    if out.exists() and not a.force:
        raise BuildError(f"Çıktı mevcut: {out}; --force olmadan üzerine yazmıyorum.")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(batch, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Automation taslak eşleri: {total} yeni satır | {out}")
    print("Tier ve otomasyon içeriği TODO'dur; kural araştırması olmadan otomatik sınıflandırma yapılmaz.")
    return 0


def list_cmd(a):
    done=canonical_ids(); reserved=reserved_workpack_ids(); rows_all=list(inventory().values())
    rows=[x for x in rows_all if x.get("level")==a.level and x["id"] not in done|reserved]
    held=sum(1 for x in rows_all if x.get("level")==a.level and x["id"] in reserved-done)
    print(f"Seviye {a.level}: {len(rows)} büyü henüz kanonik değil; {held} açık workpack içinde rezerve.")
    for n,x in enumerate(rows,1):
        print(f"{n:>2}. {x['id']} | {x.get('name_original')} | {x.get('primary_source')} p.{x.get('primary_page')} | {', '.join(x.get('source_class_list_ids') or [])}")
    return 0

def prepare(a):
    inv=inventory(); done=canonical_ids(); reserved=reserved_workpack_ids()
    remaining=[x for x in inv.values() if x.get("level")==a.level and x["id"] not in done|reserved]
    if a.ids:
        if len(a.ids)!=len(set(a.ids)): raise BuildError("--ids içinde tekrar var.")
        missing=[s for s in a.ids if s not in inv]
        wrong=[s for s in a.ids if s in inv and inv[s].get("level")!=a.level]
        used=[s for s in a.ids if s in done]
        held=[s for s in a.ids if s in reserved]
        if missing or wrong or used or held: raise BuildError(f"ID kontrolü: bulunmayan={missing}, yanlış_seviye={wrong}, zaten_kanonik={used}, açık_workpack_rezervasyonu={held}")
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

def validate_research_toolchain_evidence(record):
    """Require auditable evidence produced by the shared research toolchain."""
    sid = record.get("id", "<unknown>")
    sources = [s for s in record.get("sources", []) if isinstance(s, dict)]
    source_ids = [s.get("source_id") for s in sources]
    if None in source_ids or len(source_ids) != len(set(source_ids)):
        raise BuildError(f"{sid}: source_id values must be present and unique.")
    by_role = {}
    for source in sources:
        by_role.setdefault(source.get("role"), []).append(source)
    for role in ("primary_rule", "translation_reference"):
        if len(by_role.get(role, [])) != 1:
            raise BuildError(f"{sid}: exactly one {role} source is required.")
    primary = by_role["primary_rule"][0]
    primary_id = primary["source_id"]
    sha_pattern = re.compile(r"^[0-9a-f]{40}$")
    if primary.get("verified") is not True:
        raise BuildError(f"{sid}: primary_rule must be manually attested with research attest-primary.")
    if not isinstance(primary.get("page"), int) or primary["page"] < 1:
        raise BuildError(f"{sid}: primary_rule must contain the inspected printed page.")
    if not sha_pattern.fullmatch(str(primary.get("blob_sha") or "")):
        raise BuildError(f"{sid}: primary_rule must include the private indexed PDF Git blob SHA.")
    primary_version = str(primary.get("source_version") or "")
    if "private PDF SHA256 " not in primary_version or "local indexed PDF page " not in primary_version:
        raise BuildError(f"{sid}: primary_rule lacks attest-primary PDF SHA256/page provenance.")
    translation = by_role["translation_reference"][0]
    if translation.get("verified") is not True or not sha_pattern.fullmatch(str(translation.get("blob_sha") or "")):
        raise BuildError(f"{sid}: translation_reference must be the SHA-pinned Kanguen source snapshot.")
    errata = by_role.get("errata", [])
    if not errata:
        raise BuildError(f"{sid}: official errata audit evidence is required.")
    if any(not sha_pattern.fullmatch(str(source.get("blob_sha") or "")) for source in errata):
        raise BuildError(f"{sid}: every official errata source must carry a Git blob SHA.")
    if not any("official Wizards PDF" in str(source.get("source_version") or "") for source in errata):
        raise BuildError(f"{sid}: an official Wizards errata PDF source is required.")
    for source in by_role.get("rules_clarification", []):
        if not sha_pattern.fullmatch(str(source.get("blob_sha") or "")):
            raise BuildError(f"{sid}: Sage Advice/rules_clarification source must be SHA-pinned.")
    notes = [n for n in record.get("notes", []) if isinstance(n, dict)]
    authority_notes = [
        n for n in notes
        if n.get("kind") == "research_note" and n.get("field") == "sources"
        and "errata PDF was fetched and SHA-pinned" in str(n.get("text") or "")
    ]
    errata_ids = {source.get("source_id") for source in errata}
    if not any(errata_ids.issubset(set(n.get("source_ids") or [])) for n in authority_notes):
        raise BuildError(f"{sid}: missing apply-authority-audit receipt linking every errata source.")
    effects = record.get("effects", [])
    if not effects:
        raise BuildError(f"{sid}: at least one tool-composed typed effect is required.")
    for effect in effects:
        effect_id = effect.get("effect_id")
        matches = [
            n for n in notes
            if n.get("kind") == "research_note" and n.get("field") == "effects"
            and f"Typed effect {effect_id} composed with recipe " in str(n.get("text") or "")
            and primary_id in (n.get("source_ids") or [])
        ]
        if len(matches) != 1:
            raise BuildError(
                f"{sid}: effect {effect_id} must have exactly one spell_research_engine composition receipt "
                "linked to its primary_rule source."
            )
    return True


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
        source_rows=[s for s in r.get("sources",[]) if isinstance(s,dict)]
        source_ids=[s.get("source_id") for s in source_rows]
        if len(source_ids)!=len(set(source_ids)):
            raise BuildError(f"{r['id']}: sources içinde yinelenen source_id var.")
        roles=[s.get("role") for s in source_rows]
        for required_role in ("primary_rule","translation_reference"):
            if roles.count(required_role)!=1:
                raise BuildError(f"{r['id']}: {required_role} kaynak rolü tam bir kez bulunmalı.")
        errata_rows=[s for s in source_rows if s.get("role")=="errata"]
        if not errata_rows:
            raise BuildError(f"{r['id']}: en az bir resmi errata kaynağı gerekli.")
        translation_rows=[s for s in source_rows if s.get("role")=="translation_reference"]
        if not translation_rows[0].get("blob_sha"):
            raise BuildError(f"{r['id']}: translation_reference için snapshot blob_sha zorunlu.")
        if any(not s.get("blob_sha") for s in errata_rows):
            raise BuildError(f"{r['id']}: her errata kaynağı hash ile sabitlenmeli.")
        validate_research_toolchain_evidence(r)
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



def audit_save_outcomes(a):
    """Verify the versioned mechanical outcome overlay against canonical spell batches."""
    overlay = read(Path("SPELLS/extensions/spell-save-damage-outcomes.v1.json"))
    if overlay.get("schema_version") != "spell-save-damage-outcomes.v1" or overlay.get("ruleset") != "D&D 5e 2014":
        raise BuildError("Save outcome overlay yalnız D&D 5e 2014 / spell-save-damage-outcomes.v1 olabilir.")
    entries = overlay.get("entries")
    if not isinstance(entries, list) or not entries:
        raise BuildError("Save outcome overlay entries dizisi boş veya geçersiz.")

    canonical = {}
    for batch_path in sorted((ROOT / BATCHES).glob("batch-*.json")):
        batch = read(batch_path)
        if batch.get("ruleset") not in ("D&D 5e 2014", "D&D 5e (2014)"):
            raise BuildError(f"{batch_path.name}: 2014 dışı batch overlay denetimine giremez.")
        for spell in batch.get("spells", []):
            for effect in spell.get("effects", []):
                if effect.get("kind") == "damage" and isinstance(effect.get("save"), dict):
                    key = (spell.get("id"), effect.get("effect_id"))
                    if not all(key) or key in canonical:
                        raise BuildError(f"Kanonik damage/save effect kimliği boş veya yinelenmiş: {key}")
                    canonical[key] = (spell, effect)

    overlay_map = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise BuildError("Save outcome overlay entry nesne olmalı.")
        key = (entry.get("spell_id"), entry.get("effect_id"))
        if not all(key) or key in overlay_map:
            raise BuildError(f"Overlay büyü/effect kimliği boş veya yinelenmiş: {key}")
        if entry.get("status") not in ("verified", "needs_review"):
            raise BuildError(f"{key}: status verified veya needs_review olmalı.")
        if entry.get("damage_on_success") not in ("none", "half", "full") or entry.get("damage_on_failure") not in ("none", "half", "full"):
            raise BuildError(f"{key}: damage outcome none/half/full olmalı.")
        source = canonical.get(key)
        if source is None:
            raise BuildError(f"Overlay, kanonik katalogda bulunmayan etkiye işaret ediyor: {key}")
        spell, effect = source
        save = effect["save"]
        if entry.get("status") != spell.get("status"):
            raise BuildError(f"{key}: overlay status kanonik büyü status değerinden farklı.")
        if entry.get("ability") != save.get("ability"):
            raise BuildError(f"{key}: overlay kurtarma yeteneği kanonik kayıttan farklı.")
        if entry.get("success_text") != save.get("success") or entry.get("failure_text") != save.get("failure"):
            raise BuildError(f"{key}: overlay görünen metni 5eTürkçe kanonik metinle birebir eşleşmiyor.")
        overlay_map[key] = entry

    if set(overlay_map) != set(canonical):
        missing = set(canonical) - set(overlay_map)
        extra = set(overlay_map) - set(canonical)
        raise BuildError(f"Save outcome overlay kapsamı kanonik damage/save etkileriyle eşleşmiyor. Eksik={sorted(missing)}, fazla={sorted(extra)}")

    verified = sum(1 for entry in entries if entry["status"] == "verified")
    review = sum(1 for entry in entries if entry["status"] == "needs_review")
    if len(entries) != 22 or verified != 19 or review != 3:
        raise BuildError(f"Beklenen 22 kayıt / 19 verified / 3 needs_review; gelen {len(entries)}/{verified}/{review}")
    print(f"Typed save-damage overlay: {len(entries)}/{len(canonical)} canonical effect PASS | {verified} verified | {review} needs_review")
    print("5eTürkçe başarı/başarısızlık metni birebir parite: PASS; mevcut batch ve schema 1.2.0 dosyaları değişmeden kalır.")
    return 0


def research_dispatch(a):
    try:
        from spell_research_engine import add_research_commands, run as run_research
    except ImportError as e:
        print(f"RESEARCH ENGINE IMPORT ERROR: {e}", file=sys.stderr)
        return 2
    if getattr(a, "research_cmd", None) is None:
        print("Araştırma komutu gerekli. Yardım için: python SPELLS/tools/spell_batch_builder.py research -h", file=sys.stderr)
        return 2
    return run_research(a)


def main():
    p=argparse.ArgumentParser(description="Her seviye için genel D&D 5e 2014 spell batch aracı.")
    sub=p.add_subparsers(dest="cmd",required=True)
    q=sub.add_parser("fetch-kanguen"); q.add_argument("--output-dir",default="SPELLS/workpacks/cache/kanguen"); q.add_argument("--force",action="store_true"); q.set_defaults(fn=fetch_kanguen)
    q=sub.add_parser("audit-kanguen"); q.add_argument("--source-dir",default="SPELLS/workpacks/cache/kanguen"); q.set_defaults(fn=audit_kanguen)
    q=sub.add_parser("audit-hydration"); q.add_argument("--source-dir",default="SPELLS/workpacks/cache/kanguen"); q.set_defaults(fn=audit_hydration)
    q=sub.add_parser("audit-save-outcomes"); q.set_defaults(fn=audit_save_outcomes)
    q=sub.add_parser("hydrate"); q.add_argument("--input",required=True); q.add_argument("--source-dir",default="SPELLS/workpacks/cache/kanguen"); q.add_argument("--output",required=True); q.add_argument("--force",action="store_true"); q.set_defaults(fn=hydrate_batch)
    q=sub.add_parser("scaffold-automation"); q.add_argument("--input",required=True); q.add_argument("--output",required=True); q.add_argument("--force",action="store_true"); q.set_defaults(fn=scaffold_automation)
    q=sub.add_parser("research", help="Official source evidence, private primary-PDF indexing and typed-effect recipes")
    from spell_research_engine import add_research_commands
    add_research_commands(q)
    q=sub.add_parser("list"); q.add_argument("--level",type=int,choices=range(10),required=True); q.set_defaults(fn=list_cmd)
    q=sub.add_parser("prepare"); q.add_argument("--level",type=int,choices=range(10),required=True); q.add_argument("--batch-id",required=True)
    q.add_argument("--size",type=int,default=8); q.add_argument("--ids",nargs="+"); q.add_argument("--output")
    q.add_argument("--draft-batch-output"); q.add_argument("--no-draft-batch",action="store_true")
    q.add_argument("--force",action="store_true"); q.set_defaults(fn=prepare)
    q=sub.add_parser("finalize"); q.add_argument("--workpack",required=True); q.add_argument("--input",required=True); q.add_argument("--output",required=True); q.add_argument("--force",action="store_true"); q.set_defaults(fn=finalize)
    a=p.parse_args()
    if a.cmd=="prepare" and not 1<=a.size<=10: p.error("--size 1-10 olmalı.")
    if a.cmd=="research":
        if not getattr(a, "research_cmd", None):
            p.error("research komutlarından biri gerekli; yardım için research -h kullan.")
        from spell_research_engine import run as run_research
        return run_research(a)
    try: return a.fn(a)
    except BuildError as e: print(f"HATA: {e}",file=sys.stderr); return 2

if __name__=="__main__": raise SystemExit(main())
