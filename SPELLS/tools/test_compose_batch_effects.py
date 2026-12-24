#!/usr/bin/env python3
"""Regression tests for Batch 011/012/013 shared effect-composer receipt handling."""
from __future__ import annotations

import copy
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MODULE_PATH = ROOT / "SPELLS/tools/compose_batch_effects.py"
SPEC = importlib.util.spec_from_file_location("compose_batch_effects", MODULE_PATH)
composer = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(composer)


def sample_spell():
    primary_id = "magic_missile_primary_rule"
    effect = {
        "effect_id": "magic_missile_dart_damage",
        "kind": "damage",
        "trigger": {"event_type": "spell_cast", "actor_role": "caster", "activation": "automatic"},
        "target": {"entity_type": "creature", "role": "selected_target"},
        "trigger_text": None,
        "damage": {"dice": "1d4+1", "type": "force"},
    }
    old_receipt = {
        "kind": "research_note",
        "field": "effects",
        "source_ids": [primary_id],
        "text": "Typed effect magic_missile_dart_damage composed with recipe direct_damage from an earlier pass.",
    }
    manual_note = {
        "kind": "research_note",
        "field": "effects",
        "source_ids": [primary_id],
        "text": "Human-reviewed mechanical parameters remain source-gated.",
    }
    return {
        "id": "magic_missile",
        "sources": [{"source_id": primary_id, "role": "primary_rule"}],
        "effects": [effect],
        "notes": [old_receipt, manual_note],
    }


class ComposerReceiptTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write_json(self, name, value):
        path = self.root / name
        path.write_text(json.dumps(value, ensure_ascii=False), encoding="utf-8")
        return path

    def read_json(self, path):
        return json.loads(Path(path).read_text(encoding="utf-8"))

    def test_batch_013_effect_ids_have_explicit_recipe_mappings(self):
        expected = {
            "aganazzars_scorcher_line_damage": "save_damage_half",
            "aid_hit_point_maximum_and_current_increase": "healing",
            "alter_self_aquatic_adaptation": "speed_change",
            "alter_self_change_appearance": "illusion",
            "alter_self_natural_weapons": "spell_attack_damage",
            "animal_messenger_message_delivery": "communication",
            "arcane_lock_closed_entryway": "utility",
            "augury_omen_reading": "utility",
            "barkskin_ac_floor": "armor_class",
            "beast_sense_sensory_link": "utility",
        }
        for effect_id, recipe_id in expected.items():
            with self.subTest(effect_id=effect_id):
                self.assertEqual(composer.RECIPE_BY_EFFECT.get(effect_id), recipe_id)

    def test_prepare_strips_stale_effect_receipts_before_engine_composes(self):
        source = self.write_json("expected.json", {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "spells": [sample_spell()],
        })
        composer_input = self.root / "composer-input.json"
        params = self.root / "params.json"

        result = composer.prepare(type("Args", (), {
            "input": str(source),
            "composer_input": str(composer_input),
            "params": str(params),
        })())

        self.assertEqual(result, 0)
        prepared = self.read_json(composer_input)["spells"][0]
        self.assertEqual(prepared["effects"], [])
        texts = [note.get("text", "") for note in prepared["notes"]]
        self.assertFalse(any("Typed effect " in text for text in texts))
        self.assertTrue(any("Human-reviewed mechanical parameters" in text for text in texts))
        params_doc = self.read_json(params)
        self.assertEqual(
            params_doc["spells"][0]["effects"][0]["source_ids"],
            ["magic_missile_primary_rule"],
        )

    def test_merge_replaces_old_receipt_with_exactly_one_fresh_receipt(self):
        original = sample_spell()
        old_receipt = copy.deepcopy(original["notes"][0])
        manual_note = copy.deepcopy(original["notes"][1])
        fresh_receipt = {
            "kind": "research_note",
            "field": "effects",
            "source_ids": ["magic_missile_primary_rule"],
            "text": "Typed effect magic_missile_dart_damage composed with recipe direct_damage from the shared research engine.",
        }
        expected_path = self.write_json("expected.json", {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "spells": [original],
        })
        composed_spell = copy.deepcopy(original)
        # prepare() strips the old generated receipt but keeps the human note;
        # the shared research engine then appends one fresh receipt.
        composed_spell["notes"] = [copy.deepcopy(manual_note), copy.deepcopy(fresh_receipt)]
        composed_path = self.write_json("composed.json", {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "spells": [composed_spell],
        })
        output_path = self.root / "merged.json"

        result = composer.merge(type("Args", (), {
            "expected": str(expected_path),
            "composed": str(composed_path),
            "output": str(output_path),
        })())

        self.assertEqual(result, 0)
        notes = self.read_json(output_path)["spells"][0]["notes"]
        texts = [note.get("text", "") for note in notes]
        self.assertTrue(any("Human-reviewed mechanical parameters" in text for text in texts))
        receipts = [note for note in notes if "Typed effect " in note.get("text", "")]
        self.assertEqual(receipts, [fresh_receipt])

    def test_merge_rejects_duplicate_fresh_receipts(self):
        original = sample_spell()
        expected_path = self.write_json("expected.json", {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "spells": [original],
        })
        duplicate = {
            "kind": "research_note",
            "field": "effects",
            "source_ids": ["magic_missile_primary_rule"],
            "text": "Typed effect magic_missile_dart_damage composed with recipe direct_damage.",
        }
        composed_spell = copy.deepcopy(original)
        composed_spell["notes"] = [copy.deepcopy(duplicate), copy.deepcopy(duplicate)]
        composed_path = self.write_json("composed.json", {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "spells": [composed_spell],
        })
        with self.assertRaisesRegex(ValueError, "duplicate composer receipt"):
            composer.merge(type("Args", (), {
                "expected": str(expected_path),
                "composed": str(composed_path),
                "output": str(self.root / "out.json"),
            })())


if __name__ == "__main__":
    unittest.main(verbosity=2)
