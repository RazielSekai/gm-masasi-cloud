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

if __name__ == "__main__":
    unittest.main(verbosity=2)
