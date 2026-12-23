#!/usr/bin/env python3
"""Unit tests for the official-source research and typed-effect recipe engine."""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

TOOL = Path(__file__).with_name("spell_research_engine.py")
spec = importlib.util.spec_from_file_location("spell_research_engine", TOOL)
engine = importlib.util.module_from_spec(spec)
spec.loader.exec_module(engine)

class ResearchEngineTests(unittest.TestCase):
    def test_exact_name_match_avoids_substrings_and_normalises_punctuation(self):
        variants = [("Tasha's Hideous Laughter", engine.normalise("Tasha's Hideous Laughter"))]
        self.assertEqual(engine.exact_mentions("Tasha's Hideous Laughter appears.", variants),
                         ["Tasha's Hideous Laughter"])
        self.assertEqual(engine.exact_mentions("The creature laughed.", variants), [])

    def test_official_errata_heading_detection(self):
        self.assertTrue(engine.errata_heading_hit("Find Familiar (p. 240). The text changes.", "Find Familiar"))
        self.assertFalse(engine.errata_heading_hit("Twinned Spell (p. 102). Magic missile is an example.", "Magic Missile"))

    def test_html_parser_skips_scripts_and_keeps_visible_heading_text(self):
        raw = b"<html><body><h1>Errata</h1><script>Magic Missile fake</script><p>Find Familiar (p. 240)</p></body></html>"
        text = engine.parse_html_text(raw)
        self.assertIn("Errata", text)
        self.assertIn("Find Familiar", text)
        self.assertNotIn("fake", text)

    def test_primary_source_attestation_requires_real_local_page_candidate(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            cache = root / "SPELLS" / "workpacks" / "cache"
            (root / "SPELLS" / "inventory").mkdir(parents=True)
            inv = {"spells": [{
                "id": "fireball", "name_original": "Fireball", "level": 3,
                "school": "evocation", "primary_source": "PHB", "primary_page": 241,
                "source_class_list_ids": ["Sorcerer", "Wizard"]
            }]}
            (root / "SPELLS" / "inventory" / "catalogue-inventory-2014-kanguen-1.44.0.json").write_text(
                json.dumps(inv), encoding="utf-8")
            index_dir = cache / "primary-pdf-index"
            index_dir.mkdir(parents=True)
            local_pdf_bytes = b"%PDF-test-fixture"
            index = {
                "book_code": "PHB", "printing_description": "PHB 2014 test printing",
                "file_sha256": engine.sha256(local_pdf_bytes),
                "git_blob_sha": engine.git_blob_sha(local_pdf_bytes),
                "page_count": 100, "pages": [{
                    "pdf_page": 10, "printed_page_candidate": 241,
                    "text": "Fireball. Each creature in a 20-foot-radius sphere."
                }]
            }
            (index_dir / "PHB.json").write_text(json.dumps(index), encoding="utf-8")
            batch = {
                "ruleset": "D&D 5e 2014", "schema_version": "1.2.0",
                "batch_id": "research-primary-attest", "record_count": 1,
                "spells": [{
                    "id": "fireball", "name_original": "Fireball", "status": "needs_review",
                    "sources": [{
                        "source_id": "fireball_primary_rule", "book": "Player's Handbook (2014)",
                        "page": None, "url": None, "source_version": "not attested",
                        "verified": False, "role": "primary_rule", "blob_sha": None
                    }],
                    "notes": []
                }]
            }
            source_path = root / "input.json"
            source_path.write_text(json.dumps(batch), encoding="utf-8")
            old_root, old_cache = engine.ROOT, engine.CACHE
            engine.ROOT, engine.CACHE = root, cache
            try:
                missing_confirmation = type("Args", (), {
                    "input": str(source_path), "spell_id": "fireball", "book": "PHB",
                    "printed_page": 241, "pdf_page": 10, "confirm_page_inspected": False, "allow_page_override": False,
                    "output": str(root / "unattested.json"), "force": False,
                })()
                with self.assertRaises(engine.ResearchError):
                    engine.attest_primary_source(missing_confirmation)
                args = type("Args", (), {
                    "input": str(source_path), "spell_id": "fireball", "book": "PHB",
                    "printed_page": 241, "pdf_page": 10, "confirm_page_inspected": True, "allow_page_override": False,
                    "output": str(root / "attested.json"), "force": False,
                })()
                self.assertEqual(engine.attest_primary_source(args), 0)
                result = json.loads((root / "attested.json").read_text(encoding="utf-8"))
                spell = result["spells"][0]
                source = next(s for s in spell["sources"] if s["role"] == "primary_rule")
                self.assertTrue(source["verified"])
                self.assertEqual(source["page"], 241)
                self.assertEqual(source["blob_sha"], index["git_blob_sha"])
                self.assertEqual(spell["status"], "needs_review")
            finally:
                engine.ROOT, engine.CACHE = old_root, old_cache

    def test_pdf_footer_page_candidate(self):
        self.assertEqual(engine.printed_page_from_footer("Page title\nSome text\n\n277"), 277)
        self.assertIsNone(engine.printed_page_from_footer("Page title\nSome text\n"))

    def test_damage_without_save_does_not_assume_attack_roll(self):
        item = {"source_class_list_ids": ["Wizard"]}
        raw = {"damageInflict": ["force"], "savingThrow": [],
               "entries": ["Üç büyülü ok oluşturursun. Her ok seçtiğin hedefe isabet eder."]}
        hint = engine.recipe_suggestions(item, raw)
        self.assertEqual(hint["candidate_recipes"], ["direct_damage"])
        self.assertFalse(hint["lexical_signals"]["attack_roll_language_found_in_translation"])

    def test_attack_roll_candidate_requires_explicit_lexical_signal_and_stays_a_hint(self):
        item = {"source_class_list_ids": ["Sorcerer"]}
        raw = {"damageInflict": ["fire"], "savingThrow": [],
               "entries": ["Hedefe karşı menzilli büyü saldırısı yaparsın."]}
        hint = engine.recipe_suggestions(item, raw)
        self.assertEqual(hint["candidate_recipes"], ["spell_attack_damage"])
        self.assertEqual(hint["classification"], "research_hints_only")
        self.assertTrue(hint["lexical_signals"]["attack_roll_language_found_in_translation"])

    def test_primary_page_override_requires_explicit_flag_and_records_review(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            cache = root / "SPELLS" / "workpacks" / "cache"
            (root / "SPELLS" / "inventory").mkdir(parents=True)
            inv = {"spells": [{
                "id": "fireball", "name_original": "Fireball", "level": 3,
                "school": "evocation", "primary_source": "PHB", "primary_page": 241,
                "source_class_list_ids": ["Sorcerer", "Wizard"]
            }]}
            (root / "SPELLS" / "inventory" / "catalogue-inventory-2014-kanguen-1.44.0.json").write_text(
                json.dumps(inv), encoding="utf-8")
            index_dir = cache / "primary-pdf-index"
            index_dir.mkdir(parents=True)
            local_pdf_bytes = b"%PDF-test-page-override"
            index = {
                "book_code": "PHB", "printing_description": "PHB 2014 alternate printing",
                "file_sha256": engine.sha256(local_pdf_bytes),
                "git_blob_sha": engine.git_blob_sha(local_pdf_bytes),
                "page_count": 100, "pages": [{
                    "pdf_page": 10, "printed_page_candidate": 242,
                    "text": "Fireball. Each creature in a 20-foot-radius sphere."
                }]
            }
            (index_dir / "PHB.json").write_text(json.dumps(index), encoding="utf-8")
            batch = {
                "ruleset": "D&D 5e 2014", "schema_version": "1.2.0",
                "batch_id": "research-primary-override", "record_count": 1,
                "spells": [{
                    "id": "fireball", "name_original": "Fireball", "status": "needs_review",
                    "sources": [{
                        "source_id": "fireball_primary_rule", "book": "Player's Handbook (2014)",
                        "page": None, "url": None, "source_version": "not attested",
                        "verified": False, "role": "primary_rule", "blob_sha": None
                    }],
                    "notes": []
                }]
            }
            batch_path = root / "input.json"
            batch_path.write_text(json.dumps(batch), encoding="utf-8")
            old_root, old_cache = engine.ROOT, engine.CACHE
            engine.ROOT, engine.CACHE = root, cache
            try:
                base = {
                    "input": str(batch_path), "spell_id": "fireball", "book": "PHB",
                    "printed_page": 242, "pdf_page": 10, "confirm_page_inspected": True,
                    "output": str(root / "disallowed.json"), "force": False
                }
                disallowed = type("Args", (), {**base, "allow_page_override": False})()
                with self.assertRaises(engine.ResearchError):
                    engine.attest_primary_source(disallowed)
                allowed = type("Args", (), {
                    **base, "allow_page_override": True, "output": str(root / "allowed.json")
                })()
                self.assertEqual(engine.attest_primary_source(allowed), 0)
                result = json.loads((root / "allowed.json").read_text(encoding="utf-8"))
                spell = result["spells"][0]
                source = next(s for s in spell["sources"] if s["role"] == "primary_rule")
                self.assertEqual(source["page"], 242)
                self.assertTrue(source["verified"])
                self.assertIn("inventory locator was 241", source["source_version"])
                self.assertIn("requires separate REVIEW", spell["notes"][-1]["text"])
            finally:
                engine.ROOT, engine.CACHE = old_root, old_cache

    def test_authority_apply_attaches_errata_and_separate_sage_advice_sources(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            batch = {
                "batch_id": "authority-apply-test",
                "spells": [{"id": "fireball", "status": "verified", "sources": [], "notes": []}]
            }
            sha_pdf = "a" * 40
            sha_web = "b" * 40
            sha_sage = "c" * 40
            audit = {
                "batch_id": "authority-apply-test",
                "documents": [
                    {"id": "phb_errata", "version": "Version 3.0", "url": "https://media.wizards.com/phb.pdf", "git_blob_sha": sha_pdf},
                    {"id": "phb_errata_current_page", "version": "posted date", "url": "https://www.dndbeyond.com/phb", "git_blob_sha": sha_web},
                    {"id": "sage_advice_current_page", "version": "current", "url": "https://www.dndbeyond.com/sage", "git_blob_sha": sha_sage},
                ],
                "spells": [{
                    "id": "fireball", "primary_book_code": "PHB",
                    "official_errata": {
                        "matches": [], "named_match_status": "no_direct_name_match",
                        "consolidated_dndbeyond_page": {
                            "document_id": "phb_errata_current_page", "matches": []
                        }
                    },
                    "sage_advice": {
                        "current_page_matches": [{"source_id": "sage_advice_current_page", "matched_variants": ["Fireball"]}],
                        "legacy_pdf_reference": {"matches": []}
                    }
                }]
            }
            batch_path, audit_path, out = root / "batch.json", root / "audit.json", root / "out.json"
            batch_path.write_text(json.dumps(batch), encoding="utf-8")
            audit_path.write_text(json.dumps(audit), encoding="utf-8")
            args = type("Args", (), {
                "input": str(batch_path), "audit": str(audit_path),
                "output": str(out), "force": False
            })()
            self.assertEqual(engine.apply_authority_audit(args), 0)
            result = json.loads(out.read_text(encoding="utf-8"))["spells"][0]
            roles = [s["role"] for s in result["sources"]]
            self.assertEqual(roles.count("errata"), 2)
            self.assertEqual(roles.count("rules_clarification"), 1)
            self.assertEqual(len({s["source_id"] for s in result["sources"]}), 3)
            self.assertEqual(result["status"], "needs_review")
            notes = [n for n in result["notes"] if n.get("field") == "sources"]
            self.assertEqual(len(notes), 2)
            self.assertEqual(notes[-1]["source_ids"], ["fireball_sage_advice_current"])

    def test_effect_pattern_examples_expose_nested_shapes_and_source_reference_only(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            batches = root / "SPELLS" / "batches"
            batches.mkdir(parents=True)
            fixture = {
                "spells": [{
                    "id": "known_spell", "status": "verified",
                    "sources": [{
                        "source_id": "known_spell_primary", "book": "Player's Handbook (2014)",
                        "page": 241, "verified": True, "role": "primary_rule"
                    }],
                    "effects": [{
                        "effect_id": "known_spell_damage", "kind": "damage",
                        "trigger": {"event_type": "spell_cast", "conditions": {"saving_throw_outcome": None}},
                        "target": {"entity_type": "creature", "role": "selected_target"},
                        "damage": {"dice": "9d99", "type": "fire"},
                    }]
                }]
            }
            (batches / "batch-001.json").write_text(json.dumps(fixture), encoding="utf-8")
            old_root = engine.ROOT
            engine.ROOT = root
            try:
                examples = engine.pattern_examples("damage")
                self.assertEqual(len(examples), 1)
                example = examples[0]
                self.assertEqual(example["primary_source"]["page"], 241)
                self.assertEqual(example["typed_field_shapes"]["damage"]["dice"], "string")
                self.assertEqual(example["typed_field_shapes"]["target"]["entity_type"], "string")
                self.assertFalse(example["copied_rule_values"])
                self.assertNotIn("9d99", json.dumps(example))
            finally:
                engine.ROOT = old_root

    def test_recipe_suggestions_are_hints_not_rules(self):
        item = {"source_class_list_ids": ["Sorcerer"]}
        raw = {"damageInflict": ["zehir"], "savingThrow": ["dayanıklılık"]}
        hint = engine.recipe_suggestions(item, raw)
        self.assertEqual(hint["candidate_recipes"], ["save_damage_half", "save_damage_none"])
        self.assertEqual(hint["classification"], "research_hints_only")
        self.assertIn("does not", hint["warning"].lower())

    def test_effect_composer_builds_and_schema_validates_typed_effect(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        batch = json.loads((fixture_dir / "effect-compose-sample.json").read_text(encoding="utf-8"))
        params = json.loads((fixture_dir / "effect-compose-save-damage-half.json").read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "composed.json"
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-sample.json"),
                "spell_id": "fireball",
                "recipe": "save_damage_half",
                "params": str(fixture_dir / "effect-compose-save-damage-half.json"),
                "output": str(out),
                "allow_unverified_source": False,
                "force": False,
            })()
            self.assertEqual(engine.compose_effect(args), 0)
            result = json.loads(out.read_text(encoding="utf-8"))
            effect = result["spells"][0]["effects"][0]
            self.assertEqual(effect["kind"], "damage")
            self.assertEqual(effect["effect_id"], "fireball_dexterity_save_fire_damage")
            self.assertEqual(effect["trigger"]["event_type"], "spell_cast")
            self.assertEqual(effect["save"]["ability"], "dexterity")
            self.assertEqual(effect["damage"]["dice"], "8d6")
            self.assertEqual(result["spells"][0]["status"], "needs_review")
            note = result["spells"][0]["notes"][-1]
            self.assertEqual(note["kind"], "research_note")
            self.assertEqual(note["field"], "effects")
            self.assertEqual(note["source_ids"], ["fireball_primary_rule"])

    def test_multi_effect_composer_commits_all_effects_atomically(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "multi.json"
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-sample.json"),
                "params": str(fixture_dir / "effect-compose-multi-fireball.json"),
                "output": str(out),
                "allow_unverified_source": False,
                "force": False,
            })()
            self.assertEqual(engine.compose_effects(args), 0)
            result = json.loads(out.read_text(encoding="utf-8"))
            spell = result["spells"][0]
            self.assertEqual(
                [x["effect_id"] for x in spell["effects"]],
                ["fireball_creature_save_damage", "fireball_ignite_unattended_flammable_objects"]
            )
            self.assertEqual(len(spell["notes"]), 2)
            self.assertEqual(spell["status"], "needs_review")

    def test_batch_effect_composer_handles_multiple_spells_in_one_atomic_run(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "whole-batch.json"
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-batch-sample.json"),
                "params": str(fixture_dir / "effect-compose-batch-params.json"),
                "output": str(out),
                "allow_unverified_source": False,
                "force": False,
            })()
            self.assertEqual(engine.compose_effects(args), 0)
            batch = json.loads(out.read_text(encoding="utf-8"))
            rows = {s["id"]: s for s in batch["spells"]}
            self.assertEqual(len(rows["fireball"]["effects"]), 2)
            self.assertEqual(len(rows["magic_missile"]["effects"]), 1)
            self.assertEqual(len(rows["fireball"]["notes"]), 2)
            self.assertEqual(len(rows["magic_missile"]["notes"]), 1)

    def test_batch_effect_composer_is_atomic_across_spells(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            params = json.loads((fixture_dir / "effect-compose-batch-params.json").read_text(encoding="utf-8"))
            params["spells"][1]["effects"][0]["fields"] = {"details": {"all_darts_hit_automatically": True}}
            params_path = Path(td) / "invalid-batch-params.json"
            params_path.write_text(json.dumps(params), encoding="utf-8")
            out = Path(td) / "must-not-exist.json"
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-batch-sample.json"),
                "params": str(params_path),
                "output": str(out),
                "allow_unverified_source": False,
                "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effects(args)
            self.assertFalse(out.exists())

    def test_multi_effect_composer_writes_nothing_if_any_effect_is_invalid(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            params = json.loads((fixture_dir / "effect-compose-multi-fireball.json").read_text(encoding="utf-8"))
            params["effects"][1]["fields"] = {"details": {"ignites_flammable_objects": True}}
            params_path = Path(td) / "broken-params.json"
            params_path.write_text(json.dumps(params), encoding="utf-8")
            out = Path(td) / "must-not-exist.json"
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-sample.json"),
                "params": str(params_path),
                "output": str(out),
                "allow_unverified_source": False,
                "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effects(args)
            self.assertFalse(out.exists())

    def test_composer_requires_explicit_trigger_semantics(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            params = json.loads((fixture_dir / "effect-compose-save-damage-half.json").read_text(encoding="utf-8"))
            params.pop("trigger", None)
            params_path = Path(td) / "missing-trigger.json"
            params_path.write_text(json.dumps(params), encoding="utf-8")
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-sample.json"), "spell_id": "fireball",
                "recipe": "save_damage_half", "params": str(params_path),
                "output": str(Path(td) / "out.json"), "allow_unverified_source": False, "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effect(args)

    def test_composer_rejects_dependency_on_nonexistent_effect(self):
        fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
        with tempfile.TemporaryDirectory() as td:
            params = json.loads((fixture_dir / "effect-compose-save-damage-half.json").read_text(encoding="utf-8"))
            params["trigger"]["armed_by_effect_id"] = "missing_preparation_effect"
            params_path = Path(td) / "orphan-trigger.json"
            params_path.write_text(json.dumps(params), encoding="utf-8")
            args = type("Args", (), {
                "input": str(fixture_dir / "effect-compose-sample.json"), "spell_id": "fireball",
                "recipe": "save_damage_half", "params": str(params_path),
                "output": str(Path(td) / "out.json"), "allow_unverified_source": False, "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effect(args)

    def test_composer_refuses_unknown_primary_source(self):
        with tempfile.TemporaryDirectory() as td:
            fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
            batch = json.loads((fixture_dir / "effect-compose-sample.json").read_text(encoding="utf-8"))
            batch["spells"][0]["sources"] = []
            batch_path = Path(td) / "batch.json"
            batch_path.write_text(json.dumps(batch), encoding="utf-8")
            args = type("Args", (), {
                "input": str(batch_path), "spell_id": "fireball", "recipe": "save_damage_half",
                "params": str(fixture_dir / "effect-compose-save-damage-half.json"),
                "output": str(Path(td) / "out.json"), "allow_unverified_source": True, "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effect(args)

    def test_composer_needs_explicit_permission_for_unverified_primary_source(self):
        with tempfile.TemporaryDirectory() as td:
            fixture_dir = TOOL.parents[1] / "tests" / "fixtures"
            batch = json.loads((fixture_dir / "effect-compose-sample.json").read_text(encoding="utf-8"))
            batch["spells"][0]["sources"][0]["verified"] = False
            batch_path = Path(td) / "batch.json"
            batch_path.write_text(json.dumps(batch), encoding="utf-8")
            args = type("Args", (), {
                "input": str(batch_path), "spell_id": "fireball", "recipe": "save_damage_half",
                "params": str(fixture_dir / "effect-compose-save-damage-half.json"),
                "output": str(Path(td) / "out.json"), "allow_unverified_source": False, "force": False,
            })()
            with self.assertRaises(engine.ResearchError):
                engine.compose_effect(args)


    def test_batch_011_012_recipe_coverage_exists(self):
        recipes = json.loads((TOOL.parents[1] / "research" / "effect-recipes-1.json").read_text(encoding="utf-8"))
        by_id = {item["id"]: item for item in recipes["recipes"]}
        for recipe_id in (
            "attack_roll", "condition_grant", "condition_save_escape",
            "utility_save_gate", "advantage_attack_once",
        ):
            self.assertIn(recipe_id, by_id)
        self.assertIn("movement", by_id["object_manipulation"]["optional"])
        self.assertEqual(by_id["attack_roll"]["kind"], "attack")
        self.assertEqual(by_id["condition_grant"]["kind"], "condition")
        self.assertEqual(by_id["advantage_attack_once"]["kind"], "advantage")

if __name__ == "__main__":
    unittest.main(verbosity=2)
