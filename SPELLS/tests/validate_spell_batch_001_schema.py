#!/usr/bin/env python3
import json
from pathlib import Path
from jsonschema import Draft202012Validator
ROOT=Path(__file__).resolve().parents[2]
schema=json.loads((ROOT/"SPELLS/schema/spell.schema.1.2.0.json").read_text(encoding="utf-8"))
Draft202012Validator.check_schema(schema)
validator=Draft202012Validator(schema)
required=set(schema["required"])
files=sorted((ROOT/"SPELLS/batches").glob("batch-*.json"))
assert files
seen=set();total=0
for path in files:
 b=json.loads(path.read_text(encoding="utf-8"));rs=b["spells"]
 assert b["schema_version"]=="1.2.0" and b["record_count"]==len(rs)
 ids=[r["id"] for r in rs];assert len(ids)==len(set(ids)),path.name+": duplicate IDs"
 for r in rs:
  errors=list(validator.iter_errors(r))
  if errors: raise SystemExit(path.name+"\n"+"\n".join(f"{r.get('id')}: /{'/'.join(map(str,e.path))}: {e.message}" for e in errors))
  assert set(r)==required and len(r)==20,r["id"]+": not exactly 20 fields"
  maps=[n for n in r["notes"] if n["kind"]=="field_status_map"]
  assert len(maps)==1 and set(maps[0]["values"])==required,r["id"]+": evidence map incomplete"
  # Each batch is homogeneous by spell level; batches are no longer cantrip-only.
  assert len({x["level"] for x in rs})==1,path.name+": mixed spell levels"
  assert r["level"] in range(10)
  assert not any("2024" in s["book"] or "UA" in s["book"] for s in r["sources"])
  assert r["id"] not in seen,"duplicate canonical ID across batches: "+r["id"]
  seen.add(r["id"]);total+=1
 print(f"{path.name}: {len(rs)}/{len(rs)} JSON Schema PASS")
print("Draft 2020-12 schema meta-validation: PASS")
print(f"Exact 20-field + status-map records: {total}/{total} PASS")
