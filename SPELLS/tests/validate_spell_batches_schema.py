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
        assert not any("2024" in source["book"] or "UA" in source["book"] for source in record["sources"])
        assert record["id"] not in seen, "duplicate canonical ID across batches: " + record["id"]
        seen.add(record["id"])
        total += 1
    print(f"{path.name}: {len(records)}/{len(records)} JSON Schema PASS (level {level})")
print("Draft 2020-12 schema meta-validation: PASS")
print(f"Exact 20-field + status-map records: {total}/{total} PASS")
