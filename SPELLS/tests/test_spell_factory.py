from __future__ import annotations

import copy
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "SPELLS" / "tools"))
import spell_factory  # noqa: E402


class SpellFactoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        paths = spell_factory.project_paths(self.root)
        paths["batches"].mkdir(parents=True)
        paths["workpacks"].mkdir(parents=True)
        paths["inventory"].parent.mkdir(parents=True)
        paths["schema"].parent.mkdir(parents=True)
        shutil.copy2(
            REPO_ROOT / "SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json",
            paths["inventory"],
        )
        shutil.copy2(
            REPO_ROOT / "SPELLS/schema/spell.schema.1.2.0.json",
            paths["schema"],
        )
        source_batch = json.loads(
            (REPO_ROOT / "SPELLS/batches/batch-001-phb-cantrips.json").read_text(encoding="utf-8")
        )
        self.sample = copy.deepcopy(source_batch["spells"][0])

    def tearDown(self):
        self.temp.cleanup()

    def write_batch(self, path: Path, spell: dict):
        batch = {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "batch_id": "test_batch",
            "batch_scope": "Unit test",
            "record_count": 1,
            "source_boundary": ["Player's Handbook (2014)"],
            "spells": [spell],
        }
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(batch, ensure_ascii=False, indent=2), encoding="utf-8")

    def test_prepare_creates_non_overlapping_reserved_workpacks(self):
        first_json, first_prompt, first = spell_factory.prepare_workpack(self.root, 0, 2)
        second_json, second_prompt, second = spell_factory.prepare_workpack(self.root, 0, 2)

        self.assertTrue(first_json.exists())
        self.assertTrue(first_prompt.exists())
        self.assertTrue(second_json.exists())
        self.assertTrue(second_prompt.exists())
        first_ids = {row["id"] for row in first["items"]}
        second_ids = {row["id"] for row in second["items"]}
        self.assertEqual(len(first_ids), 2)
        self.assertEqual(len(second_ids), 2)
        self.assertTrue(first_ids.isdisjoint(second_ids))
        self.assertEqual(first["target_batch_id"], "batch_001_level_0")
        self.assertEqual(second["target_batch_id"], "batch_002_level_0")

    def test_prepare_never_reissues_already_canonical_spell(self):
        batch_dir = spell_factory.project_paths(self.root)["batches"]
        already_done = self.sample["id"]
        (batch_dir / "batch-001-existing.json").write_text(
            json.dumps({"spells": [{"id": already_done}]}), encoding="utf-8"
        )
        _, _, pack = spell_factory.prepare_workpack(self.root, 0, 5)
        self.assertNotIn(already_done, {row["id"] for row in pack["items"]})

    def test_level_one_workpack_keeps_feature_access_outside_canonical_access(self):
        _, prompt_path, pack = spell_factory.prepare_workpack(self.root, 1, 25)
        prompt = prompt_path.read_text(encoding="utf-8")

        self.assertEqual(pack["access_audit_reference"]["branch"], "research/level-01-access-audit")
        self.assertEqual(pack["access_audit_reference"]["proposal_status"], "research_audit_not_canonical_access_records")
        self.assertEqual(pack["constraints"][1], "Canonical access[] preserves only direct class-list membership from source_class_list_ids.")
        self.assertIn("feature-derived erişimleri `access[]` içine ekleme", prompt)
        self.assertIn("mevcut hâliyle cantrip kapsamlıdır", prompt)
        self.assertIn("doğrudan sınıf listeleri: Druid, Ranger, Sorcerer, Wizard", prompt)

    def test_validate_passes_schema_and_inventory_consistency(self):
        incoming = self.root / "incoming" / "batch-test.json"
        self.write_batch(incoming, self.sample)
        result = spell_factory.validate_batch(self.root, incoming)
        self.assertEqual(result["status"], "PASS", result["errors"])
        self.assertEqual(result["record_count"], 1)
        self.assertEqual(result["review_count"], 0)

    def test_validate_accepts_parenthesized_2014_ruleset_alias(self):
        incoming = self.root / "incoming" / "batch-legacy-label.json"
        self.write_batch(incoming, self.sample)
        batch = json.loads(incoming.read_text(encoding="utf-8"))
        batch["ruleset"] = "D&D 5e (2014)"
        incoming.write_text(json.dumps(batch, ensure_ascii=False, indent=2), encoding="utf-8")

        result = spell_factory.validate_batch(self.root, incoming)
        self.assertEqual(result["status"], "PASS", result["errors"])
        self.assertEqual(result["record_count"], 1)

    def test_uncertain_evidence_is_review_not_pass(self):
        record = copy.deepcopy(self.sample)
        record["status"] = "needs_review"
        status = next(n for n in record["notes"] if n["kind"] == "field_status_map")
        status["values"]["effects"] = "inferred"
        incoming = self.root / "incoming" / "batch-review.json"
        self.write_batch(incoming, record)

        result = spell_factory.validate_batch(self.root, incoming, strict=True)
        self.assertEqual(result["status"], "REVIEW")
        self.assertEqual(result["strict_exit_code"], 2)
        self.assertEqual(result["review_count"], 1)

    def test_duplicate_submission_is_blocked(self):
        record = copy.deepcopy(self.sample)
        incoming = self.root / "incoming" / "batch-duplicate.json"
        batch = {
            "ruleset": "D&D 5e 2014",
            "schema_version": "1.2.0",
            "batch_id": "duplicate_test",
            "batch_scope": "Unit test",
            "record_count": 2,
            "source_boundary": ["Player's Handbook (2014)"],
            "spells": [record, copy.deepcopy(record)],
        }
        incoming.parent.mkdir(parents=True, exist_ok=True)
        incoming.write_text(json.dumps(batch, ensure_ascii=False), encoding="utf-8")
        result = spell_factory.validate_batch(self.root, incoming)
        self.assertEqual(result["status"], "BLOCKED")
        self.assertTrue(any("duplicate ID within submitted batch" in err for err in result["errors"]))


if __name__ == "__main__":
    unittest.main()
