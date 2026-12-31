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
    def test_prepare_skips_spells_reserved_by_open_authoring_workpacks(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            (root/"SPELLS/inventory").mkdir(parents=True)
            (root/"SPELLS/batches").mkdir(parents=True)
            drafts=root/"SPELLS/workpacks/drafts"; drafts.mkdir(parents=True)
            inventory={"spells":[
                {"id":"spell_reserved","name_original":"Reserved Spell","name_tr":"Rezerve","level":2,"school":"abjuration","primary_source":"PHB","primary_page":210,"source_class_list_ids":["Wizard"]},
                {"id":"spell_available_1","name_original":"Available One","name_tr":"Bir","level":2,"school":"abjuration","primary_source":"PHB","primary_page":211,"source_class_list_ids":["Wizard"]},
                {"id":"spell_available_2","name_original":"Available Two","name_tr":"İki","level":2,"school":"abjuration","primary_source":"PHB","primary_page":212,"source_class_list_ids":["Wizard"]}
            ]}
            (root/builder.INV).write_text(json.dumps(inventory),encoding="utf-8")
            (drafts/"batch-099-level-2.authoring.json").write_text(json.dumps({
                "format":"gm_masasi_spell_authoring_workpack_v1",
                "draft_only":True,
                "batch":{"batch_id":"batch-099-level-2"},
                "spells":[{"id":"spell_reserved"}]
            }),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                out=root/"SPELLS/workpacks/drafts/batch-013-level-2.authoring.json"
                args=type("Args",(),{"level":2,"ids":None,"size":2,"batch_id":"batch-013-level-2","output":str(out),"draft_batch_output":None,"no_draft_batch":False,"force":False})()
                self.assertEqual(builder.prepare(args),0)
                pack=json.loads(out.read_text(encoding="utf-8"))
                selected={x["id"] for x in pack["spells"]}
                self.assertEqual(selected,{"spell_available_1","spell_available_2"})
                self.assertNotIn("spell_reserved",selected)
            finally:
                builder.ROOT=old

    def test_prepare_rejects_explicit_ids_reserved_by_open_workpack(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            (root/"SPELLS/inventory").mkdir(parents=True)
            (root/"SPELLS/batches").mkdir(parents=True)
            drafts=root/"SPELLS/workpacks/drafts"; drafts.mkdir(parents=True)
            inventory={"spells":[
                {"id":"spell_reserved","name_original":"Reserved Spell","name_tr":"Rezerve","level":2,"school":"abjuration","primary_source":"PHB","primary_page":210,"source_class_list_ids":["Wizard"]}
            ]}
            (root/builder.INV).write_text(json.dumps(inventory),encoding="utf-8")
            (drafts/"batch-099-level-2.authoring.json").write_text(json.dumps({
                "format":"gm_masasi_spell_authoring_workpack_v1",
                "draft_only":True,
                "batch":{"batch_id":"batch-099-level-2"},
                "spells":[{"id":"spell_reserved"}]
            }),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                args=type("Args",(),{"level":2,"ids":["spell_reserved"],"size":1,"batch_id":"batch-013-level-2","output":str(root/"output.json"),"draft_batch_output":None,"no_draft_batch":False,"force":False})()
                with self.assertRaisesRegex(builder.BuildError,"açık_workpack_rezervasyonu"):
                    builder.prepare(args)
            finally:
                builder.ROOT=old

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


    def test_kanguen_hydration_maps_supported_fields_and_pins_translation_source(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            (root/"SPELLS/inventory").mkdir(parents=True)
            cache=root/"SPELLS/workpacks/cache/kanguen"
            cache.mkdir(parents=True)
            raw_record={
                "name":"Test Spell (Deneme Büyü)","source":"PHB","level":2,"school":"A",
                "time":[{"number":1,"unit":"eylem"}],
                "range":{"type":"point","distance":{"type":"feet","amount":30}},
                "components":{"v":True,"s":True,"m":{"text":"10 gp değerinde bir taş","cost":10,"consume":True}},
                "duration":[{"type":"timed","duration":{"type":"dakika","amount":1},"concentration":True}],
                "meta":{"ritual":True},
                "entries":["Bir hedefe {@dice 2d6} hasar verirsin.",{"type":"list","items":["İlk seçenek.","İkinci seçenek."]}],
                "entriesHigherLevel":[{"type":"entries","name":"Üst Seviyelerde","entries":["Yuva yükselince değişir."]}],
                "damageInflict":["force"],"savingThrow":["wisdom"],
                "page":225
            }
            source_payload={"spell":[raw_record]}
            raw_bytes=json.dumps(source_payload,ensure_ascii=False).encode("utf-8")
            (cache/"spells-phb.json").write_bytes(raw_bytes)
            item={"id":"test_spell","name_original":"Test Spell","name_tr":"Deneme Büyü","level":2,
                  "school":"abjuration","primary_source":"PHB","primary_page":225,
                  "source_class_list_ids":["Wizard"],"subclass_access":[]}
            inv_data={"translation_version":"5eTürkçe 1.44.0",
                "source_files":[{"file":"spells-phb.json","source":"PHB","record_count":1,
                    "raw_url":"https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-phb.json",
                    "blob_sha":builder.git_blob_sha(raw_bytes)}],
                "spells":[item]}
            (root/builder.INV).write_text(json.dumps(inv_data),encoding="utf-8")
            draft=builder.record_draft(item)
            batch={"ruleset":"D&D 5e 2014","schema_version":"1.2.0","batch_id":"batch-013-level-2",
                   "record_count":1,"spells":[draft]}
            inp=root/"draft.json"; inp.write_text(json.dumps(batch),encoding="utf-8")
            out=root/"hydrated.json"
            old=builder.ROOT; builder.ROOT=root
            try:
                args=type("Args",(),{"input":str(inp),"source_dir":str(cache),"output":str(out),"force":False})()
                self.assertEqual(builder.hydrate_batch(args),0)
                audit_args=type("Args",(),{"source_dir":str(cache)})()
                self.assertEqual(builder.audit_hydration(audit_args),0)
                result=json.loads(out.read_text(encoding="utf-8"))["spells"][0]
                self.assertEqual(result["name_tr"],"Deneme Büyü")
                self.assertEqual(result["school"],"abjuration")
                self.assertEqual(result["casting_time"]["kind"],"action")
                self.assertEqual(result["range"]["distance"],30)
                self.assertTrue(result["components"]["material"])
                self.assertEqual(result["material"]["cost_gp"],10)
                self.assertTrue(result["material"]["consumed"])
                self.assertEqual(result["duration"]["unit"],"minute")
                self.assertTrue(result["concentration"])
                self.assertTrue(result["ritual"])
                self.assertIn("2d6",result["description"])
                self.assertIn("İlk seçenek.",result["description"])
                self.assertIn("Üst Seviyelerde",result["higher_levels"])
                self.assertEqual(result["status"],"needs_review")
                roles={s["role"]:s for s in result["sources"]}
                self.assertEqual(set(roles),{"primary_rule","translation_reference","errata"})
                self.assertTrue(roles["translation_reference"]["verified"])
                self.assertEqual(roles["translation_reference"]["blob_sha"],builder.git_blob_sha(raw_bytes))
                self.assertFalse(roles["primary_rule"]["verified"])
                self.assertFalse(roles["errata"]["verified"])
                values=next(n["values"] for n in result["notes"] if n["kind"]=="field_status_map")
                self.assertEqual(values["casting_time"],"inferred")
                self.assertEqual(values["effects"],"unknown")
                hint=next(n for n in result["notes"] if n.get("field")=="effects")
                self.assertIn("hasar tipleri=force",hint["text"])
                self.assertIn("kurtulma zarları=wisdom",hint["text"])
                self.assertEqual(builder.audit_kanguen_sources(cache),1)
            finally:
                builder.ROOT=old

    def test_kanguen_hydration_rejects_source_hash_mismatch(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); (root/"SPELLS/inventory").mkdir(parents=True)
            cache=root/"cache"; cache.mkdir()
            (cache/"spells-phb.json").write_text('{"spell":[]}',encoding="utf-8")
            inv={"source_files":[{"file":"spells-phb.json","source":"PHB","record_count":0,
                "raw_url":"https://raw.githubusercontent.com/kanguen/kanguen.github.io/master/data/spells/spells-phb.json",
                "blob_sha":"0"*40}],"spells":[]}
            (root/builder.INV).write_text(json.dumps(inv),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                with self.assertRaises(builder.BuildError):
                    builder.load_kanguen_sources(cache)
            finally:
                builder.ROOT=old

    def test_kanguen_area_range_is_structured_but_special_range_stays_todo(self):
        area, area_ok=builder.map_kanguen_range({"type":"cone","distance":{"type":"feet","amount":15}})
        self.assertTrue(area_ok)
        self.assertEqual(area["kind"],"self")
        self.assertEqual(area["shape"],"cone")
        self.assertEqual(area["area_size"],{"length":15,"unit":"feet"})
        special, special_ok=builder.map_kanguen_range({"type":"special"})
        self.assertFalse(special_ok)
        self.assertEqual(special["kind"],"special")
        self.assertEqual(special["special_text"],"__TODO__")

    def test_kanguen_time_and_duration_ambiguous_forms_stay_todo(self):
        time_value, time_ok=builder.map_kanguen_time([{"number":1,"unit":"eylem"},{"number":8,"unit":"saat"}])
        duration_value, duration_ok=builder.map_kanguen_duration([
            {"type":"instant"},{"type":"timed","duration":{"type":"saat","amount":1}}
        ])
        self.assertFalse(time_ok)
        self.assertEqual(time_value["kind"],"__TODO__")
        self.assertFalse(duration_ok)
        self.assertEqual(duration_value["kind"],"__TODO__")

    def test_scaffold_automation_adds_missing_pairs_and_preserves_existing(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); inp=root/"draft.json"; out=root/"paired.json"
            existing={"effect_id":"effect_one","tier":"B","automated_steps":["Existing step"],
                      "required_inputs":["target_id"],"manual_steps":[],"reason":"Known deterministic rule."}
            batch={"ruleset":"D&D 5e 2014","schema_version":"1.2.0","spells":[{
                "id":"test_spell","effects":[{"effect_id":"effect_one"},{"effect_id":"effect_two"}],
                "automation":[existing]
            }]}
            inp.write_text(json.dumps(batch),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                args=type("Args",(),{"input":str(inp),"output":str(out),"force":False})()
                self.assertEqual(builder.scaffold_automation(args),0)
                result=json.loads(out.read_text(encoding="utf-8"))["spells"][0]["automation"]
                self.assertEqual(len(result),2)
                self.assertEqual(result[0],existing)
                self.assertEqual(result[1]["effect_id"],"effect_two")
                self.assertEqual(result[1]["tier"],"__TODO__")
            finally:
                builder.ROOT=old

    def test_scaffold_automation_rejects_orphaned_rows(self):
        with tempfile.TemporaryDirectory() as td:
            root=Path(td); inp=root/"draft.json"
            batch={"ruleset":"D&D 5e 2014","schema_version":"1.2.0","spells":[{
                "id":"test_spell","effects":[{"effect_id":"effect_one"}],
                "automation":[{"effect_id":"not_in_effects"}]
            }]}
            inp.write_text(json.dumps(batch),encoding="utf-8")
            old=builder.ROOT; builder.ROOT=root
            try:
                args=type("Args",(),{"input":str(inp),"output":str(root/"out.json"),"force":False})()
                with self.assertRaises(builder.BuildError):
                    builder.scaffold_automation(args)
            finally:
                builder.ROOT=old

    def toolchain_record(self):
        primary_id = "test_spell_primary_rule"
        translation_id = "test_spell_kanguen_translation"
        errata_id = "test_spell_official_errata_pdf"
        sha = "a" * 40
        return {
            "id": "test_spell",
            "sources": [
                {"source_id": primary_id, "book": "Player's Handbook (2014)", "page": 257,
                 "source_version": "PHB 2014; user manually inspected printed page 257; private PDF SHA256 " + "b" * 64 + "; local indexed PDF page 274",
                 "verified": True, "role": "primary_rule", "blob_sha": sha},
                {"source_id": translation_id, "book": "Kanguen 5eTürkçe 1.44.0 (PHB)", "page": 257,
                 "source_version": "5eTürkçe 1.44.0", "verified": True,
                 "role": "translation_reference", "blob_sha": "c" * 40},
                {"source_id": errata_id, "book": "Player's Handbook official errata PDF", "page": None,
                 "source_version": "Version 3.0; official Wizards PDF; Git blob SHA " + sha,
                 "verified": True, "role": "errata", "blob_sha": sha},
            ],
            "effects": [{"effect_id": "test_spell_damage", "kind": "damage"}],
            "notes": [
                {"kind": "research_note", "text": "Official errata PDF was fetched and SHA-pinned. Exact spell-name search result: no_direct_name_match.",
                 "field": "sources", "source_ids": [errata_id]},
                {"kind": "research_note", "text": "Typed effect test_spell_damage composed with recipe direct_damage from explicitly supplied parameters.",
                 "field": "effects", "source_ids": [primary_id]},
            ],
        }

    def test_finalizer_evidence_gate_accepts_complete_toolchain_receipts(self):
        self.assertTrue(builder.validate_research_toolchain_evidence(self.toolchain_record()))

    def test_finalizer_evidence_gate_rejects_unattested_primary_pdf(self):
        record = self.toolchain_record()
        record["sources"][0]["verified"] = False
        with self.assertRaises(builder.BuildError):
            builder.validate_research_toolchain_evidence(record)

    def test_finalizer_evidence_gate_rejects_missing_authority_audit_receipt(self):
        record = self.toolchain_record()
        record["notes"] = [n for n in record["notes"] if n.get("field") != "sources"]
        with self.assertRaises(builder.BuildError):
            builder.validate_research_toolchain_evidence(record)

    def test_finalizer_evidence_gate_rejects_effect_without_composer_receipt(self):
        record = self.toolchain_record()
        record["notes"] = [n for n in record["notes"] if n.get("field") != "effects"]
        with self.assertRaises(builder.BuildError):
            builder.validate_research_toolchain_evidence(record)

    def test_tracked_batch_011_012_workpacks_match_inventory_and_builder_contract(self):
        expected = {
            "batch-011-level-1": [
                "magic_missile", "purify_food_and_drink", "ray_of_sickness", "searing_smite",
                "silent_image", "sleep", "snare", "speak_with_animals",
            ],
            "batch-012-level-1": [
                "tasha_s_hideous_laughter", "tenser_s_floating_disc", "thunderous_smite",
                "thunderwave", "unseen_servant", "witch_bolt", "wrathful_smite", "zephyr_strike",
            ],
        }
        inv = builder.inventory()
        for batch_id, spell_ids in expected.items():
            pack_path = builder.ROOT / "SPELLS/workpacks/drafts" / f"{batch_id}.authoring.json"
            draft_path = builder.ROOT / "SPELLS/workpacks/drafts" / f"{batch_id}.draft-batch.json"
            self.assertTrue(pack_path.is_file(), f"Missing tracked authoring workpack: {pack_path}")
            self.assertTrue(draft_path.is_file(), f"Missing tracked 20-field draft batch: {draft_path}")
            pack = json.loads(pack_path.read_text(encoding="utf-8"))
            batch = json.loads(draft_path.read_text(encoding="utf-8"))
            self.assertEqual(pack["format"], "gm_masasi_spell_authoring_workpack_v1")
            self.assertTrue(pack["draft_only"])
            self.assertEqual(pack["schema_version"], "1.2.0")
            self.assertEqual(pack["tool"], "SPELLS/tools/spell_batch_builder.py")
            self.assertEqual(pack["batch"]["batch_id"], batch_id)
            self.assertEqual([x["id"] for x in pack["spells"]], spell_ids)
            self.assertEqual(batch["batch_id"], batch_id)
            self.assertEqual(batch["schema_version"], "1.2.0")
            self.assertEqual(batch["ruleset"], "D&D 5e 2014")
            self.assertEqual(batch["record_count"], 8)
            self.assertEqual([x["id"] for x in batch["spells"]], spell_ids)
            for record in batch["spells"]:
                self.assertEqual(set(record), set(builder.FIELDS))
                self.assertEqual({k for k in record["notes"][0]["values"]}, set(builder.FIELDS))
                self.assertEqual(record["status"], "needs_review")
                self.assertEqual(record["effects"], [])
                self.assertEqual(record["automation"], [])
                self.assertEqual(record["sources"], [])
                self.assertEqual(record["name_original"], inv[record["id"]]["name_original"])
                self.assertEqual(record["level"], 1)
                self.assertEqual(
                    [x["class_id"] for x in record["access"]],
                    inv[record["id"]]["source_class_list_ids"],
                )

    def test_placeholder_detection(self):
        self.assertEqual(len(list(builder.walk_strings({"x":"TODO: verify"}))),1)

    def test_typed_save_outcome_overlay_matches_all_canonical_damage_save_effects(self):
        args=type("Args",(),{})()
        self.assertEqual(builder.audit_save_outcomes(args),0)

if __name__=="__main__": unittest.main(verbosity=2)
