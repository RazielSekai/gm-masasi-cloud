#!/usr/bin/env python3
"""Schema validation for canonical spell batches at levels 0-9."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
schema = json.loads((ROOT / "SPELLS/schema/spell.schema.1.2.0.json").read_text(encoding="utf-8"))
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)
required = set(schema["required"])
files = sorted((ROOT / "SPELLS/batches").glob("batch-*.json"))
assert files
seen = set()
total = 0
effect_total = 0
automation_total = 0
verified_total = 0
legacy_provenance_gaps = []
inventory = json.loads((ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
inventory_by_id = {spell["id"]: spell for spell in inventory["spells"]}
if len(inventory_by_id) != len(inventory["spells"]):
    raise SystemExit("Inventory contains duplicate spell IDs")
direct_access_total = 0
for path in files:
    batch = json.loads(path.read_text(encoding="utf-8"))
    records = batch["spells"]
    assert batch["schema_version"] == "1.2.0"
    assert batch["record_count"] == len(records)
    assert records, path.name + ": empty batch"
    levels = {record["level"] for record in records}
    assert len(levels) == 1, path.name + ": mixed spell levels"
    level = next(iter(levels))
    assert level in range(10)
    ids = [record["id"] for record in records]
    assert len(ids) == len(set(ids)), path.name + ": duplicate IDs"
    for record in records:
        errors = list(validator.iter_errors(record))
        if errors:
            detail = "\n".join(
                f"{record.get('id')}: /{'/'.join(map(str, error.path))}: {error.message}"
                for error in errors
            )
            raise SystemExit(path.name + "\n" + detail)
        assert set(record) == required and len(record) == 20, record["id"] + ": not exactly 20 fields"
        maps = [note for note in record["notes"] if note["kind"] == "field_status_map"]
        assert len(maps) == 1 and set(maps[0]["values"]) == required, record["id"] + ": evidence map incomplete"
        evidence = maps[0]["values"]
        assert not any("2024" in source["book"] or "UA" in source["book"] for source in record["sources"])
        assert record["id"] not in seen, "duplicate canonical ID across batches: " + record["id"]
        seen.add(record["id"])

        # Batch-independent semantic invariants: direct class-list access,
        # effect/automation bijection, source IDs, and verified evidence.
        inventory_record = inventory_by_id.get(record["id"])
        assert inventory_record is not None, record["id"] + ": missing from canonical inventory"
        direct_classes = [
            entry["class_id"] for entry in record["access"]
            if entry.get("scope") == "class" and entry.get("access_type") == "class_list"
        ]
        expected_classes = inventory_record.get("source_class_list_ids") or []
        assert len(direct_classes) == len(set(direct_classes)), record["id"] + ": duplicate direct class-list access"
        assert set(direct_classes) == set(expected_classes), (
            record["id"] + ": direct class-list access mismatch; "
            f"record={sorted(direct_classes)} inventory={sorted(expected_classes)}"
        )
        direct_access_total += 1

        effect_ids = [effect["effect_id"] for effect in record["effects"]]
        automation_ids = [entry["effect_id"] for entry in record["automation"]]
        assert len(effect_ids) == len(set(effect_ids)), record["id"] + ": duplicate effect_id"
        assert len(automation_ids) == len(set(automation_ids)), record["id"] + ": duplicate automation effect_id"
        assert set(effect_ids) == set(automation_ids), (
            record["id"] + ": effects/automation mismatch; "
            f"effects={sorted(effect_ids)} automation={sorted(automation_ids)}"
        )
        effect_total += len(effect_ids)
        automation_total += len(automation_ids)

        source_ids = [source["source_id"] for source in record["sources"]]
        assert len(source_ids) == len(set(source_ids)), record["id"] + ": duplicate source_id"
        roles = {source["role"] for source in record["sources"]}
        if not {"primary_rule", "translation_reference", "errata"}.issubset(roles):
            legacy_provenance_gaps.append((record["id"], path.name, record["status"]))
        if record["status"] == "verified":
            assert all(value != "unknown" for value in evidence.values()), (
                record["id"] + ": verified status contains unknown field evidence"
            )
            assert all(source["verified"] is True for source in record["sources"]), (
                record["id"] + ": verified status contains an unverified source"
            )
            verified_total += 1
        total += 1
    print(f"{path.name}: {len(records)}/{len(records)} JSON Schema PASS (level {level})")
print("Draft 2020-12 schema meta-validation: PASS")
print(f"Exact 20-field + status-map records: {total}/{total} PASS")
print(f"Direct inventory class-list access parity: {direct_access_total}/{total} PASS")
print(f"Effect/automation one-to-one parity: {effect_total}/{automation_total} PASS")
print(f"Verified status / evidence consistency: {verified_total} verified records PASS")
if legacy_provenance_gaps:
    print(
        f"WARNING: {len(legacy_provenance_gaps)} legacy records lack one or more separate "
        "primary_rule / translation_reference / errata source roles; see "
        "SPELLS/reviews/REVIEW_LEGACY_SOURCE_ROLE_GAPS_2026-12-23.md"
    )
else:
    print("Separate primary-rule / translation / errata source roles: all records PASS")
