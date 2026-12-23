#!/usr/bin/env python3
"""Prepare and validate D&D 5e (2014) canonical spell workpacks.

The tool packages inventory metadata and validates submitted records. It does
not invent spell mechanics or automatically approve uncertain evidence.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

SCHEMA_VERSION = "1.2.0"
RULESET = "D&D 5e 2014"
# Historical Batch 008 used this equivalent label; accept it without rewriting canonical data.
RULESET_ALIASES = {RULESET, "D&D 5e (2014)"}
BOOKS = {
    "PHB": "Player's Handbook (2014)",
    "XGE": "Xanathar's Guide to Everything (2017)",
    "SCAG": "Sword Coast Adventurer's Guide (2015)",
}
REVIEW_EVIDENCE = {"inferred", "unknown"}


def project_paths(root: Path) -> dict[str, Path]:
    spells = root / "SPELLS"
    return {
        "inventory": spells / "inventory/catalogue-inventory-2014-kanguen-1.44.0.json",
        "schema": spells / "schema/spell.schema.1.2.0.json",
        "batches": spells / "batches",
        "workpacks": spells / "workpacks",
    }


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ValueError(f"Required file not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid JSON in {path}: {exc}") from exc


def write_json(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def batch_files(directory: Path) -> list[Path]:
    return sorted(directory.glob("batch-*.json")) if directory.exists() else []


def canonical_ids(directory: Path, exclude: Path | None = None) -> set[str]:
    excluded = exclude.resolve() if exclude else None
    found: set[str] = set()
    for path in batch_files(directory):
        if excluded and path.resolve() == excluded:
            continue
        batch = load_json(path)
        for spell in batch.get("spells", []):
            if isinstance(spell.get("id"), str):
                found.add(spell["id"])
    return found


def reserved_ids(directory: Path) -> set[str]:
    """IDs in prepared workpacks that are not cancelled or completed."""
    reserved: set[str] = set()
    if not directory.exists():
        return reserved
    for path in sorted(directory.glob("workpack-*.json")):
        pack = load_json(path)
        if pack.get("status", "prepared") in {"completed", "cancelled"}:
            continue
        reserved.update(
            item["id"] for item in pack.get("items", [])
            if isinstance(item.get("id"), str)
        )
    return reserved


def next_batch_number(batches: Path, workpacks: Path) -> int:
    numbers = []
    for path in batch_files(batches):
        match = re.match(r"batch-(\d+)-", path.name)
        if match:
            numbers.append(int(match.group(1)))
    if workpacks.exists():
        for path in workpacks.glob("workpack-*.json"):
            match = re.match(r"batch_(\d+)_", str(load_json(path).get("target_batch_id", "")))
            if match:
                numbers.append(int(match.group(1)))
    return max(numbers, default=0) + 1


def next_workpack_path(directory: Path, level: int | None) -> Path:
    label = f"level-{level:02d}" if level is not None else "all-levels"
    index = 1
    while True:
        candidate = directory / f"workpack-{label}-{index:03d}.json"
        if not candidate.exists() and not candidate.with_suffix(".md").exists():
            return candidate
        index += 1


def prompt_text(pack: dict[str, Any]) -> str:
    rows = "\n".join(
        f"- {x['id']} — {x['name_original']} / {x.get('name_tr') or 'Türkçe ad kaynakta yok'} "
        f"(seviye {x['level']}, {x['primary_source']} s. {x.get('primary_page')}; "
        f"doğrudan sınıf listeleri: {', '.join(x.get('source_class_list_ids', [])) or 'yok'})"
        for x in pack["items"]
    )
    sources = "\n".join("- " + source for source in pack["source_boundary"])
    access_audit = ""
    audit = pack.get("access_audit_reference")
    if audit:
        access_audit = f"""## 1. seviye erişim denetimi — bağlayıcı sınır

- Ayrı araştırma kaynağı: `{audit['branch']}` dalı, `{audit['matrix_path']}`.
- Matris durumu: `{audit['proposal_status']}`; kanonik şema veya onaylanmış erişim kayıtları değildir.
- `access[]` alanında yalnızca envanterdeki `source_class_list_ids` doğrudan sınıf-listesi üyeliğini aynen koru.
- Alt sınıf, feat, ırk, Magical Secrets, expanded list veya başka feature-derived erişimleri `access[]` içine ekleme. Bunları yalnızca ayrı denetim matrisi referansı olarak not et.
- `SPELLS/access-features.json` mevcut hâliyle cantrip kapsamlıdır; 1. seviye büyüler için orada olmayan feature kayıtları veya `feature_id` uydurma.
- Denetim matrisini değiştirme. Bu işin kapsamı mekanik kanonik kayıt üretimidir; feature-access entegrasyonu ayrı iş olarak kalır.

"""
    return f"""# GM Masası — Kanonik Büyü Üretim Paketi

Kurallar: D&D 5e 2014. 2024 kuralları ve UA kullanılmayacak.
Şema: SPELLS/schema/spell.schema.1.2.0.json — şemayı değiştirme.
Hedef batch: {pack['target_batch_id']}
Kayıt sayısı: {pack['record_count']}

## Kaynak sınırı
{sources}

## Bu paketteki büyüler
{rows}

{access_audit}## Yapılacak iş

1. Her büyünün birincil 2014 kural kaynağını ve belirtilen sayfayı esas al. Kanguen 5eTürkçe 1.44.0 yalnızca Türkçe ad/metin karşılaştırması içindir; mekaniklerde birincil kaynağın yerine geçmez.
2. Her kaydı tam olarak 1.2.0 şemasındaki 20 üst düzey alanla üret. Ek alan ekleme veya şemayı değiştirme.
3. effects içindeki mekanik etkileri kaynak metne göre ayrı ve anlamlı kayıtlara böl. automation ile effect_id eşleşmesini koru; otomatikleştirilemeyen adımları manual_steps içinde açıkça bırak.
4. access alanında doğrudan sınıf listelerini envanterdeki source_class_list_ids ile tam eşleştir. {('Yukarıdaki 1. seviye erişim sınırına uy; feature-derived erişimi access[] içine yazma.' if audit else 'Alt sınıf, ırk ve yetenek erişimi için yalnızca kapsamı ve şeması onaylı kayıtları kullan; kanıtlanmayan erişim ekleme.')}
5. Her alan için tam 20 anahtarlı field_status_map ekle. inferred veya unknown olan alanları gizleme; kaydın status değerini needs_review yap. Birincil kaynakla çelişki varsa errata_conflict veya unresolved kullan ve not düş.
6. Kaynaklarda birincil kural kitabı, sayfa, çeviri referansı ve geçerli düzeltmeler ayrı ayrı belirtilsin. Kaynakta bulunmayan sayfa, URL veya kanıt uydurma.
7. Yalnızca aşağıdaki biçimde bir JSON batch üret: ruleset, schema_version, batch_id, batch_scope, record_count, source_boundary ve spells. Açıklama raporunu JSON'a karıştırma.

Çıktı yolu: SPELLS/batches/{pack['target_batch_id'].replace('_', '-')}.json

Bu iş paketindeki büyüleri eksiksiz üret. Bir büyü hakkında kaynak kanıtı yetersizse tahminle tamamlamak yerine inceleme durumuna al. Bir kayda özgü belirsizlik diğer kayıtların üretimini durdurmasın.
"""


def prepare_workpack(root: Path, level: int | None, size: int, output: Path | None = None):
    paths = project_paths(root)
    inventory = load_json(paths["inventory"])
    done = canonical_ids(paths["batches"])
    reserved = reserved_ids(paths["workpacks"])
    excluded = done | reserved
    selected = [
        row for row in inventory.get("spells", [])
        if row.get("id") not in excluded and (level is None or row.get("level") == level)
    ][:size]
    if not selected:
        raise ValueError("No uncanonicalized spells remain for this selection.")

    number = next_batch_number(paths["batches"], paths["workpacks"])
    codes = sorted({row.get("primary_source") for row in selected if row.get("primary_source")})
    source_boundary = [BOOKS.get(code, f"UNRESOLVED SOURCE: {code}") for code in codes]
    if any(source.startswith("UNRESOLVED SOURCE:") for source in source_boundary):
        raise ValueError("Unknown primary source code; refusing to prepare a workpack.")

    target_batch_id = f"batch_{number:03d}_" + (f"level_{level}" if level is not None else "mixed")
    pack = {
        "workpack_version": "1.0.0",
        "ruleset": RULESET,
        "schema_version": SCHEMA_VERSION,
        "workpack_id": f"spell-workpack-{number:03d}",
        "target_batch_id": target_batch_id,
        "status": "prepared",
        "record_count": len(selected),
        "source_boundary": source_boundary,
        "schema_path": "SPELLS/schema/spell.schema.1.2.0.json",
        "access_registry_path": "SPELLS/access-features.json",
        "inventory_version": f"{inventory.get('translation_source', 'translation')} {inventory.get('translation_version', 'unknown')}",
        "inventory_sha256": hashlib.sha256(paths["inventory"].read_bytes()).hexdigest(),
        "excluded_canonical_count": len(done),
        "excluded_reserved_count": len(reserved),
        "items": [
            {
                "id": row["id"],
                "name_original": row["name_original"],
                "name_tr": row.get("name_tr"),
                "level": row["level"],
                "primary_source": row["primary_source"],
                "primary_page": row.get("primary_page"),
                "source_class_list_ids": row.get("source_class_list_ids", []),
            }
            for row in selected
        ],
    }
    if level == 1:
        pack["access_audit_reference"] = {
            "branch": "research/level-01-access-audit",
            "matrix_path": "SPELLS/inventory/level-01-access-audit-matrix.1.0.0.json",
            "matrix_blob_sha": "9ed10455ff2f27f96a968313cf6a007f140d9f0c",
            "proposal_status": "research_audit_not_canonical_access_records",
            "instruction": "Use as reviewed access evidence only; keep feature-derived routes out of canonical access[] and do not modify the matrix.",
        }
        pack["constraints"] = [
            "Do not modify schema 1.2.0 or access-features.json.",
            "Canonical access[] preserves only direct class-list membership from source_class_list_ids.",
            "Feature-derived access remains in the separate level-01 research audit matrix and is not copied into canonical records.",
            "Keep source-provenance conflicts explicit and never silently mark them verified.",
        ]
    target = output or next_workpack_path(paths["workpacks"], level)
    if not target.is_absolute():
        target = root / target
    if target.exists() or target.with_suffix(".md").exists():
        raise ValueError(f"Refusing to overwrite existing workpack: {target}")
    write_json(target, pack)
    prompt_path = target.with_suffix(".md")
    prompt_path.parent.mkdir(parents=True, exist_ok=True)
    prompt_path.write_text(prompt_text(pack), encoding="utf-8")
    return target, prompt_path, pack


def review_reasons(spell: dict[str, Any], required: set[str]) -> list[str]:
    reasons = []
    if spell.get("status") != "verified":
        reasons.append(f"status={spell.get('status')!r}")
    maps = [n for n in spell.get("notes", []) if n.get("kind") == "field_status_map"]
    if len(maps) != 1:
        reasons.append("field_status_map missing or duplicated")
    else:
        values = maps[0].get("values", {})
        if set(values) != required:
            reasons.append("field_status_map does not cover exactly 20 fields")
        uncertain = sorted(k for k, v in values.items() if v in REVIEW_EVIDENCE)
        if uncertain:
            reasons.append("uncertain fields: " + ", ".join(uncertain))
    unverified = [s.get("source_id", "unknown") for s in spell.get("sources", []) if s.get("verified") is not True]
    if unverified:
        reasons.append("unverified sources: " + ", ".join(unverified))
    if any(n.get("kind") == "source_conflict" for n in spell.get("notes", [])):
        reasons.append("source conflict note present")
    return reasons


def validate_batch(root: Path, batch_path: Path, strict: bool = False) -> dict[str, Any]:
    paths = project_paths(root)
    inventory = load_json(paths["inventory"])
    schema = load_json(paths["schema"])
    batch = load_json(batch_path)
    errors: list[str] = []
    warnings: list[str] = []
    reviews: list[dict[str, Any]] = []

    if batch.get("ruleset") not in RULESET_ALIASES:
        errors.append(f"ruleset must identify D&D 5e 2014; accepted labels: {sorted(RULESET_ALIASES)!r}")
    if batch.get("schema_version") != SCHEMA_VERSION:
        errors.append(f"schema_version must be {SCHEMA_VERSION!r}")
    spells = batch.get("spells")
    if not isinstance(spells, list) or not spells:
        errors.append("spells must be a non-empty array")
        spells = []
    if batch.get("record_count") != len(spells):
        errors.append("record_count does not equal spells array length")

    try:
        from jsonschema import Draft202012Validator
    except ImportError as exc:
        raise ValueError("Install dependencies with: python -m pip install -r SPELLS/tests/requirements-validation.txt") from exc

    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema)
    required = set(schema.get("required", []))
    if len(required) != 20:
        errors.append(f"Expected 20 required schema fields; found {len(required)}")

    inventory_by_id = {row["id"]: row for row in inventory.get("spells", [])}
    existing = canonical_ids(paths["batches"], exclude=batch_path)
    seen: set[str] = set()

    for index, spell in enumerate(spells):
        if not isinstance(spell, dict):
            errors.append(f"item[{index}]: spell record must be an object")
            continue
        label = spell.get("id", f"item[{index}]")
        for err in validator.iter_errors(spell):
            pointer = "/" + "/".join(str(part) for part in err.absolute_path)
            errors.append(f"{label} {pointer}: {err.message}")

        spell_id = spell.get("id")
        if not isinstance(spell_id, str):
            continue
        if spell_id in seen:
            errors.append(f"{spell_id}: duplicate ID within submitted batch")
        seen.add(spell_id)
        if spell_id in existing:
            errors.append(f"{spell_id}: already canonicalized in another batch")

        source = inventory_by_id.get(spell_id)
        if not source:
            errors.append(f"{spell_id}: ID is absent from canonical inventory")
            continue
        if spell.get("name_original") != source.get("name_original"):
            errors.append(f"{spell_id}: original name differs from inventory")
        if spell.get("level") != source.get("level"):
            errors.append(f"{spell_id}: spell level differs from inventory")

        direct = [
            item.get("class_id") for item in spell.get("access", [])
            if item.get("scope") == "class" and item.get("access_type") == "class_list"
        ]
        if len(direct) != len(set(direct)):
            errors.append(f"{spell_id}: duplicate direct class-list access")
        if set(direct) != set(source.get("source_class_list_ids", [])):
            errors.append(f"{spell_id}: direct class-list access differs from inventory")

        effect_ids = [item.get("effect_id") for item in spell.get("effects", [])]
        automation_ids = [item.get("effect_id") for item in spell.get("automation", [])]
        if len(effect_ids) != len(set(effect_ids)):
            errors.append(f"{spell_id}: duplicate effects.effect_id")
        if len(automation_ids) != len(set(automation_ids)):
            errors.append(f"{spell_id}: duplicate automation.effect_id")
        if set(effect_ids) != set(automation_ids):
            errors.append(f"{spell_id}: effects and automation effect_id sets differ")

        sources = spell.get("sources", [])
        primary = next((s for s in sources if s.get("role") == "primary_rule"), None)
        translation = next((s for s in sources if s.get("role") == "translation_reference"), None)
        expected_book = BOOKS.get(source.get("primary_source"))
        if not primary:
            errors.append(f"{spell_id}: primary_rule source missing")
        else:
            if expected_book and primary.get("book") != expected_book:
                errors.append(f"{spell_id}: primary_rule book differs from inventory source")
            if primary.get("page") != source.get("primary_page"):
                errors.append(f"{spell_id}: primary_rule page differs from inventory")
        if not translation:
            errors.append(f"{spell_id}: translation_reference source missing")
        elif translation.get("source_version") != f"5eTürkçe {inventory.get('translation_version')}":
            errors.append(f"{spell_id}: translation version differs from inventory")

        for source_row in sources:
            book = str(source_row.get("book", ""))
            if "2024" in book or re.search(r"\bUA\b", book, flags=re.IGNORECASE):
                errors.append(f"{spell_id}: source outside approved 2014 scope: {book}")

        reasons = review_reasons(spell, required)
        if reasons:
            reviews.append({"id": spell_id, "reasons": reasons})

    warnings.extend(f"{row['id']}: REVIEW — {'; '.join(row['reasons'])}" for row in reviews)
    status = "BLOCKED" if errors else ("REVIEW" if reviews else "PASS")
    return {
        "batch": batch_path.name,
        "status": status,
        "record_count": len(spells),
        "pass_count": len(spells) - len(reviews) if not errors else 0,
        "review_count": len(reviews),
        "errors": errors,
        "warnings": warnings,
        "review_items": reviews,
        "strict_exit_code": 1 if errors else (2 if strict and reviews else 0),
    }


def progress_report(root: Path) -> dict[str, Any]:
    paths = project_paths(root)
    inventory = load_json(paths["inventory"])
    rows = inventory.get("spells", [])
    completed = canonical_ids(paths["batches"])
    reserved = reserved_ids(paths["workpacks"])
    totals = Counter(str(row.get("level")) for row in rows)
    done = Counter(str(row.get("level")) for row in rows if row.get("id") in completed)
    levels = [
        {
            "level": int(level),
            "total": total,
            "canonicalized": done[level],
            "remaining": total - done[level],
        }
        for level, total in sorted(totals.items(), key=lambda item: int(item[0]))
    ]
    return {
        "ruleset": RULESET,
        "inventory_total": len(rows),
        "canonicalized_total": len(completed),
        "remaining_total": len({row["id"] for row in rows} - completed),
        "reserved_workpack_total": len(reserved - completed),
        "by_level": levels,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="GM Masası canonical spell workpack factory")
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    sub = parser.add_subparsers(dest="command", required=True)

    prepare = sub.add_parser("prepare", help="Prepare a non-overlapping workpack")
    prepare.add_argument("--level", type=int, choices=range(0, 10))
    prepare.add_argument("--size", type=int, default=25)
    prepare.add_argument("--output", type=Path)

    validate = sub.add_parser("validate", help="Validate one submitted batch")
    validate.add_argument("--batch", type=Path, required=True)
    validate.add_argument("--strict", action="store_true")

    validate_all = sub.add_parser("validate-all", help="Validate all canonical batches")
    validate_all.add_argument("--strict", action="store_true")
    sub.add_parser("report", help="Show canonicalization progress")

    args = parser.parse_args(argv)
    root = args.root.resolve()
    try:
        if args.command == "prepare":
            if not 1 <= args.size <= 50:
                raise ValueError("--size must be between 1 and 50")
            json_path, prompt_path, pack = prepare_workpack(root, args.level, args.size, args.output)
            print(f"PREPARED: {pack['record_count']} spells")
            print(f"Workpack: {json_path}")
            print(f"Prompt:   {prompt_path}")
            print(f"Batch:    {pack['target_batch_id']}")
            return 0

        if args.command == "validate":
            batch_path = args.batch if args.batch.is_absolute() else root / args.batch
            result = validate_batch(root, batch_path, args.strict)
            print(json.dumps(result, ensure_ascii=False, indent=2))
            return result["strict_exit_code"]

        if args.command == "validate-all":
            results = [
                validate_batch(root, path, args.strict)
                for path in batch_files(project_paths(root)["batches"])
            ]
            overall = "BLOCKED" if any(x["status"] == "BLOCKED" for x in results) else (
                "REVIEW" if any(x["status"] == "REVIEW" for x in results) else "PASS"
            )
            print(json.dumps({"status": overall, "batch_count": len(results), "results": results}, ensure_ascii=False, indent=2))
            if overall == "BLOCKED":
                return 1
            if args.strict and overall == "REVIEW":
                return 2
            return 0

        if args.command == "report":
            print(json.dumps(progress_report(root), ensure_ascii=False, indent=2))
            return 0
    except (ValueError, OSError, KeyError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
