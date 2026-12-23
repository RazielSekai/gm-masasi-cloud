#!/usr/bin/env python3
"""Fast stdlib tests for spell_batch_builder.py."""
import importlib.util, json, tempfile, unittest
from pathlib import Path
TOOL=Path(__file__).with_name("spell_batch_builder.py")
spec=importlib.util.spec_from_file_location("spell_batch_builder",TOOL)
builder=importlib.util.module_from_spec(spec); spec.loader.exec_module(builder)

class BuilderTests(unittest.TestCase):
    def test_access_seed_is_direct_class_lists_only(self):
        item={"id":"spell_x","primary_source":"PHB","source_class_list_ids":["Wizard","Bard"],"subclass_access":[{"id":"fake"}]}
        rows=builder.direct_access(item)
        self.assertEqual([x["class_id"] for x in rows],["Wizard","Bard"])
        self.assertTrue(all(x["scope"]=="class" and x["access_type"]=="class_list" for x in rows))
        self.assertTrue(all(x["feature_id"] is None and x["subclass_id"] is None and x["race_id"] is None for x in rows))
    def test_rejects_unknown_class(self):
        with self.assertRaises(builder.BuildError):
            builder.direct_access({"id":"spell_x","primary_source":"PHB","source_class_list_ids":["Artificer"]})
    def test_rejects_duplicate_class(self):
        with self.assertRaises(builder.BuildError):
            builder.direct_access({"id":"spell_x","primary_source":"PHB","source_class_list_ids":["Wizard","Wizard"]})
    def test_prepare_is_level_agnostic_and_emits_workpack(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); (root/"SPELLS/inventory").mkdir(parents=True); (root/"SPELLS/batches").mkdir(parents=True)
            inv={"spells":[{"id":"spell_level_two","name_original":"Test Spell","name_tr":"Deneme Büyüsü","level":2,"school":"abjuration","primary_source":"PHB","primary_page":210,"source_class_list_ids":["Cleric","Wizard"],"subclass_access":[{"id":"not-canonical"}]}]}
            (root/builder.INV).write_text(json.dumps(inv),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                out=root/"SPELLS/workpacks/drafts/test.json"
                args=type("Args",(),{"level":2,"ids":None,"size":8,"batch_id":"batch-013-level-2","output":str(out),"draft_batch_output":None,"no_draft_batch":False,"force":False})()
                self.assertEqual(builder.prepare(args),0)
                pack=json.loads(out.read_text(encoding="utf-8"))
                self.assertTrue(pack["draft_only"])
                self.assertEqual(pack["schema_version"],"1.2.0")
                self.assertEqual([x["class_id"] for x in pack["spells"][0]["access_seed_direct_class_lists_only"]],["Cleric","Wizard"])
                self.assertEqual(pack["spells"][0]["subclass_access_hints_not_canonical"][0]["id"],"not-canonical")
                draft_path=root/"SPELLS/workpacks/drafts/batch-013-level-2.draft-batch.json"
                batch=json.loads(draft_path.read_text(encoding="utf-8"))
                self.assertEqual(batch["schema_version"],"1.2.0")
                self.assertEqual(batch["batch_id"],"batch-013-level-2")
                self.assertEqual(batch["record_count"],1)
                self.assertEqual(len(batch["spells"]),1)
                self.assertEqual(set(batch["spells"][0]),set(builder.FIELDS))
            finally: builder.ROOT=old
    def test_record_draft_has_exact_20_fields_and_unknown_evidence_map(self):
        item={"id":"spell_draft","name_original":"Draft Spell","name_tr":"Taslak Büyü","level":2,
              "school":"abjuration","primary_source":"PHB","source_class_list_ids":["Wizard"],
              "subclass_access":[{"id":"not-canonical"}]}
        draft=builder.record_draft(item)
        self.assertEqual(set(draft),set(builder.FIELDS))
        maps=[n for n in draft["notes"] if n.get("kind")=="field_status_map"]
        self.assertEqual(len(maps),1)
        self.assertEqual(set(maps[0]["values"]),set(builder.FIELDS))
        self.assertEqual(maps[0]["values"]["id"],"normalized")
        self.assertTrue(all(v=="unknown" for k,v in maps[0]["values"].items() if k!="id"))
        self.assertEqual(draft["status"],"needs_review")
        self.assertEqual(draft["effects"],[])
        self.assertEqual(draft["automation"],[])
        self.assertEqual(draft["sources"],[])
        self.assertEqual([x["class_id"] for x in draft["access"]],["Wizard"])
        self.assertFalse(any(x.get("scope")!="class" for x in draft["access"]))

    def test_placeholder_detection(self):
        self.assertEqual(len(list(builder.walk_strings({"x":"TODO: verify"}))),1)

if __name__=="__main__": unittest.main(verbosity=2)
