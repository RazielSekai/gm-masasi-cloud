#!/usr/bin/env python3
"""Keep the 2014 canonical backlog synchronized with inventory and committed batches."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
inventory = json.loads((ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
backlog = json.loads((ROOT / "SPELLS/inventory/canonical-backlog-2014.json").read_text(encoding="utf-8"))
inventory_rows = inventory["spells"]
inventory_by_id = {row["id"]: row for row in inventory_rows}
assert len(inventory_by_id) == len(inventory_rows), "duplicate inventory IDs"

batch_files = sorted((ROOT / "SPELLS/batches").glob("batch-*.json"))
assert batch_files, "no canonical batch files found"
canonical = {}
by_level = {}
totals = {"records": 0, "verified": 0, "needs_review": 0, "effects": 0, "automation": 0}
for path in batch_files:
    batch = json.loads(path.read_text(encoding="utf-8"))
    records = batch["spells"]
    assert batch["record_count"] == len(records) and records, path.name
    assert batch["schema_version"] == "1.2.0", path.name
    levels = {record["level"] for record in records}
    assert len(levels) == 1, path.name + ": mixed levels"
    for record in records:
        sid = record["id"]
        assert sid in inventory_by_id, sid + ": not in inventory"
        assert sid not in canonical, sid + ": duplicate canonical record"
        canonical[sid] = record
        level = record["level"]
        counts = by_level.setdefault(level, {"records": 0, "verified": 0, "needs_review": 0, "effects": 0})
        counts["records"] += 1
        status_key = record["status"] if record["status"] in ("verified", "needs_review") else None
        assert status_key, sid + ": unknown status"
        counts[status_key] += 1
        counts["effects"] += len(record["effects"])
        totals["records"] += 1
        totals[status_key] += 1
        totals["effects"] += len(record["effects"])
        totals["automation"] += len(record["automation"])

assert totals["effects"] == totals["automation"], "effect/automation totals differ"
assert len(canonical) == totals["records"]
remaining = [row for row in inventory_rows if row["id"] not in canonical]
expected_by_level = []
for level in range(1, 10):
    spells = [row for row in remaining if row["level"] == level]
    by_source = {}
    for row in spells:
        source = row["primary_source"]
        by_source[source] = by_source.get(source, 0) + 1
    expected_by_level.append({
        "level": level,
        "count": len(spells),
        "by_source": by_source,
        "spells": [{
            "id": row["id"],
            "name_original": row["name_original"],
            "name_tr": row["name_tr"],
            "primary_source": row["primary_source"],
            "primary_page": row["primary_page"],
            "source_class_list_ids": row["source_class_list_ids"],
        } for row in spells],
    })
expected_canonicalized_by_level = [{
    "level": level,
    "count": counts["records"],
    "verified": counts["verified"],
    "needs_review": counts["needs_review"],
    "effects": counts["effects"],
} for level, counts in sorted(by_level.items())]

assert backlog["inventory_total"] == len(inventory_rows)
assert backlog["canonicalized_total"] == totals["records"]
assert backlog["remaining_total"] == len(remaining)
assert backlog["verified_total"] == totals["verified"]
assert backlog["needs_review_total"] == totals["needs_review"]
assert backlog["canonical_effect_total"] == totals["effects"]
assert backlog["canonical_automation_total"] == totals["automation"]
assert backlog["status"] == "partial_canonical_batch_coverage_with_review_gates"
assert backlog["by_level"] == expected_by_level, "backlog remaining spell rows are stale"
assert backlog["canonicalized_by_level"] == expected_canonicalized_by_level, "canonical per-level counts are stale"
print(f"Inventory: {len(inventory_rows)} unique spells")
print(f"Canonical batch records: {totals['records']} ({totals['verified']} verified, {totals['needs_review']} needs_review)")
print(f"Effects/automation: {totals['effects']}/{totals['automation']} PASS")
print(f"Remaining canonical backlog: {len(remaining)}")
print("Canonical backlog snapshot parity: PASS")
