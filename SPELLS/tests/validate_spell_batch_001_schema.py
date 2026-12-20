#!/usr/bin/env python3
"""Validate accepted canonical spell schema 1.2.0 and batch 001 records."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "SPELLS/schema/spell.schema.1.2.0.json"
BATCH_PATH = ROOT / "SPELLS/batches/batch-001-phb-cantrips.json"

schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
batch = json.loads(BATCH_PATH.read_text(encoding="utf-8"))
Draft202012Validator.check_schema(schema)
validator = Draft202012Validator(schema)
records = batch["spells"]
assert batch["schema_version"] == "1.2.0"
assert batch["record_count"] == 9
assert len(records) == 9
expected_ids = {
    "acid_splash", "blade_ward", "chill_touch", "dancing_lights", "druidcraft",
    "eldritch_blast", "fire_bolt", "friends", "guidance"
}
assert {r["id"] for r in records} == expected_ids
required = set(schema["required"])
for record in records:
    errors = sorted(validator.iter_errors(record), key=lambda e: list(e.path))
    if errors:
        details = "\n".join(
            f"{record.get('id')}: /{'/'.join(map(str, err.path))}: {err.message}"
            for err in errors
        )
        raise SystemExit(details)
    assert set(record) == required, f"{record['id']}: expected exactly 20 canonical fields"
    assert len(record) == 20, f"{record['id']}: top-level field count is not 20"
    assert record["level"] == 0
    maps = [n for n in record["notes"] if n["kind"] == "field_status_map"]
    assert len(maps) == 1, f"{record['id']}: expected exactly one field_status_map"
    assert set(maps[0]["values"]) == required
print(f"Schema 1.2.0 meta-validation: PASS")
print(f"Batch 001 JSON Schema validation: {len(records)}/{len(records)} PASS")
print(f"Exact 20-field contract and evidence map: {len(records)}/{len(records)} PASS")
