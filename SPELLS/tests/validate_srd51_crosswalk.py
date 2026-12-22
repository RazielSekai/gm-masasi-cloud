from __future__ import annotations

import hashlib
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPELLS = ROOT / "SPELLS"
CROSSWALK = json.loads((SPELLS / "inventory" / "srd-5.1-460-spell-crosswalk.json").read_text(encoding="utf-8"))
INVENTORY = json.loads((SPELLS / "inventory" / "catalogue-inventory-2014-kanguen-1.44.0.json").read_text(encoding="utf-8"))
PREFLIGHT = json.loads((SPELLS / "inventory" / "level-01-access-audit-preflight.json").read_text(encoding="utf-8"))
MANIFEST = json.loads((SPELLS / "sources" / "srd-5.1" / "manifest.json").read_text(encoding="utf-8"))
ATTRIBUTION = (SPELLS / "sources" / "srd-5.1" / "ATTRIBUTION.md").read_text(encoding="utf-8")
LOCK = json.loads((SPELLS / "tests" / "srd51-protected-files.lock.json").read_text(encoding="utf-8"))

ROWS = CROSSWALK["records"]
BY_ID = {row["spell_id"]: row for row in ROWS}
EXPECTED_ALIASES = {
    "detect_good_and_evil": "Detect Evil and Good",
    "tasha_s_hideous_laughter": "Hideous Laughter",
    "melf_s_acid_arrow": "Acid Arrow",
    "nystul_s_magic_aura": "Arcanist's Magic Aura",
    "leomund_s_tiny_hut": "Tiny Hut",
    "evard_s_black_tentacles": "Black Tentacles",
    "leomund_s_secret_chest": "Secret Chest",
    "mordenkainen_s_faithful_hound": "Faithful Hound",
    "mordenkainen_s_private_sanctum": "Private Sanctum",
    "otiluke_s_resilient_sphere": "Resilient Sphere",
    "bigby_s_hand": "Arcane Hand",
    "rary_s_telepathic_bond": "Telepathic Bond",
    "mordenkainen_s_magnificent_mansion": "Magnificent Mansion",
    "mordenkainen_s_sword": "Arcane Sword",
    "tenser_s_floating_disc": "Floating Disk",
    "otiluke_s_freezing_sphere": "Freezing Sphere",
    "drawmij_s_instant_summons": "Instant Summons",
    "otto_s_irresistible_dance": "Irresistible Dance",
}


def git_blob_sha1(path: Path) -> str:
    data = path.read_bytes()
    header = b"blob " + str(len(data)).encode("ascii") + bytes([0])
    return hashlib.sha1(header + data).hexdigest()


class SRD51CrosswalkTests(unittest.TestCase):
    def test_01_exactly_460_inventory_rows(self):
        self.assertEqual(460, len(ROWS))
        self.assertEqual(460, len(INVENTORY["spells"]))

    def test_02_every_inventory_spell_id_occurs_once(self):
        ids = [row["spell_id"] for row in ROWS]
        expected = [row["id"] for row in INVENTORY["spells"]]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertEqual(set(expected), set(ids))

    def test_03_exact_alias_absent_distribution(self):
        self.assertEqual(301, sum(r["srd_5_1_status"] == "exact_match" for r in ROWS))
        self.assertEqual(18, sum(r["srd_5_1_status"] == "verified_alias_name_variant" for r in ROWS))
        self.assertEqual(141, sum(r["srd_5_1_status"] == "not_present_in_srd_5_1" for r in ROWS))
        self.assertEqual(0, sum(r["srd_5_1_status"] == "ambiguous_or_unresolved" for r in ROWS))

    def test_04_every_srd_spell_is_crosswalked_exactly_once(self):
        matched = [r for r in ROWS if r["srd_spell_id"]]
        ids = [r["srd_spell_id"] for r in matched]
        self.assertEqual(319, len(matched))
        self.assertEqual(319, len(set(ids)))
        self.assertEqual(0, len(CROSSWALK["srd_spells_not_in_catalogue"]))

    def test_05_every_match_has_a_description_heading_locator(self):
        for row in ROWS:
            if row["srd_5_1_status"] != "not_present_in_srd_5_1":
                loc = row["srd_description_locator"]
                self.assertEqual("Spell Descriptions", loc["section"])
                self.assertEqual(row["srd_spell_name"], loc["exact_heading"])

    def test_06_every_match_has_at_least_one_official_class_list_locator(self):
        for row in ROWS:
            if row["srd_spell_id"]:
                self.assertGreaterEqual(len(row["srd_class_list_locators"]), 1)
                for loc in row["srd_class_list_locators"]:
                    self.assertTrue(loc["pdf_pages"])
                    self.assertTrue(104 <= min(loc["pdf_pages"]) <= 113)
                    self.assertTrue(104 <= max(loc["pdf_pages"]) <= 113)

    def test_07_absent_spells_do_not_receive_srd_license(self):
        for row in ROWS:
            if row["srd_5_1_status"] == "not_present_in_srd_5_1":
                self.assertIsNone(row["srd_spell_id"])
                self.assertIsNone(row["srd_content_license"])
                self.assertEqual([], row["srd_class_list_ids"])

    def test_08_srd_matches_are_marked_cc_by_4_0_only_for_srd_content(self):
        for row in ROWS:
            if row["srd_spell_id"]:
                self.assertEqual("CC-BY-4.0", row["srd_content_license"])
            else:
                self.assertIsNone(row["srd_content_license"])

    def test_09_all_18_aliases_are_explicit_and_unique(self):
        aliases = {x["spell_id"]: x["srd_name"] for x in CROSSWALK["name_aliases"]}
        self.assertEqual(EXPECTED_ALIASES, aliases)
        self.assertEqual(18, len(aliases))

    def test_10_alias_records_resolve_to_the_declared_srd_title(self):
        for spell_id, srd_name in EXPECTED_ALIASES.items():
            row = BY_ID[spell_id]
            self.assertEqual("verified_alias_name_variant", row["srd_5_1_status"])
            self.assertEqual(srd_name, row["srd_spell_name"])

    def test_11_level_parity_has_no_mismatches(self):
        for row in ROWS:
            if row["srd_spell_id"]:
                self.assertEqual(row["level"], row["srd_level"])
                self.assertEqual("same", row["structural_comparison"]["level"])

    def test_12_school_parity_uses_official_pdf_corrections(self):
        for row in ROWS:
            if row["srd_spell_id"]:
                self.assertEqual(row["school"], row["srd_school"])
                self.assertEqual("same", row["structural_comparison"]["school"])

    def test_13_direct_class_list_parity_is_preserved(self):
        for row in ROWS:
            if row["srd_spell_id"]:
                self.assertEqual(sorted(row["catalogue_source_class_list_ids"]), sorted(row["srd_class_list_ids"]))
                self.assertEqual("same", row["structural_comparison"]["class_lists"])

    def test_14_secondary_helper_class_list_corrections_are_five(self):
        fixes = CROSSWALK["official_pdf_helper_corrections"]["class_lists"]
        self.assertEqual(5, len(fixes))
        self.assertEqual(
            {"faerie_fire", "create_food_and_water", "meld_into_stone", "arcane_eye", "divination"},
            {x["spell_id"] for x in fixes},
        )

    def test_15_secondary_helper_school_corrections_are_three(self):
        fixes = CROSSWALK["official_pdf_helper_corrections"]["schools"]
        self.assertEqual(3, len(fixes))
        self.assertEqual(
            {"revivify", "mass_cure_wounds", "mass_heal"},
            {x["spell_id"] for x in fixes},
        )

    def test_16_secondary_helper_is_not_declared_as_primary_authority(self):
        helper = CROSSWALK["secondary_structured_reference"]
        self.assertIn("not an authority", helper["purpose"])
        self.assertIn("official PDF", helper["note"])

    def test_17_source_manifest_uses_only_srd_5_1_and_cc_by_4_0(self):
        self.assertEqual("SRD 5.1", MANIFEST["published_document_version"])
        self.assertEqual("D&D 5e 2014", MANIFEST["ruleset"])
        self.assertEqual("CC-BY-4.0", MANIFEST["content_license"]["spdx_id"])
        self.assertIn("SRD 5.2.1", MANIFEST["excluded_sources"])
        self.assertIn("2024", " ".join(MANIFEST["excluded_sources"]))

    def test_18_required_attribution_text_is_exact_and_present(self):
        self.assertEqual("SPELLS/sources/srd-5.1/ATTRIBUTION.md", MANIFEST["attribution_document"])
        self.assertTrue(MANIFEST["attribution_required"])
        self.assertNotIn("required_attribution", MANIFEST)
        self.assertIn("This work includes material taken from the System Reference Document 5.1", ATTRIBUTION)
        self.assertIn("creativecommons.org/licenses/by/4.0/legalcode", ATTRIBUTION)
        self.assertEqual(1, ATTRIBUTION.count("This work includes material taken from the System Reference Document 5.1"))
        self.assertNotIn("required_attribution", CROSSWALK["srd_source"])
        self.assertEqual("SPELLS/sources/srd-5.1/ATTRIBUTION.md", CROSSWALK["srd_source"]["attribution_document"])

    def test_19_pdf_hash_is_a_real_sha256_reference_and_honestly_labelled(self):
        digest = MANIFEST["original_pdf_sha256"]["value"]
        self.assertEqual(64, len(digest))
        int(digest, 16)
        self.assertEqual("externally_pinned_not_locally_recomputed", MANIFEST["original_pdf_sha256"]["status"])
        self.assertIsNone(MANIFEST["local_pdf_file"])

    def test_20_first_level_preflight_still_has_72_records(self):
        self.assertEqual(72, len(PREFLIGHT["records"]))
        self.assertEqual(72, len([r for r in ROWS if r["level"] == 1]))

    def test_21_first_level_srd_distribution_is_46_3_23(self):
        dist = {}
        for row in PREFLIGHT["records"]:
            status = row["srd_5_1"]["status"]
            dist[status] = dist.get(status, 0) + 1
        self.assertEqual({"exact_match": 46, "verified_alias_name_variant": 3, "not_present_in_srd_5_1": 23}, dist)

    def test_22_first_level_preflight_still_preserves_56_subclass_hints(self):
        self.assertEqual(56, sum(len(r.get("kanguen_subclass_hints", [])) for r in PREFLIGHT["records"]))

    def test_23_first_level_srd_links_match_the_canonical_crosswalk(self):
        for pre in PREFLIGHT["records"]:
            row = BY_ID[pre["spell_id"]]
            self.assertEqual(row["srd_5_1_status"], pre["srd_5_1"]["status"])
            self.assertEqual(row["srd_spell_name"], pre["srd_5_1"]["spell_name"])
            self.assertEqual(row["srd_class_list_ids"], pre["srd_5_1"]["source_class_list_ids"])

    def test_24_ninety_srd_higher_level_clauses_are_present_in_kanguen(self):
        scan = CROSSWALK["summary"]["field_scan"]["higher_level_text"]
        self.assertEqual(90, scan["srd_count"])
        self.assertEqual(0, scan["srd_clauses_missing_from_kanguen"])

    def test_25_two_kanguen_higher_level_sections_are_non_srd_scope(self):
        extras = CROSSWALK["summary"]["field_scan"]["higher_level_text"]["kanguen_only_non_srd_spell_ids"]
        self.assertEqual({"animal_friendship", "heroism"}, set(extras))

    def test_26_43_cantrips_and_accepted_schema_are_byte_for_byte_unchanged(self):
        for relative_path, expected_sha in LOCK["protected_git_blob_sha1"].items():
            path = ROOT / relative_path
            self.assertTrue(path.is_file(), relative_path)
            self.assertEqual(expected_sha, git_blob_sha1(path), relative_path)

    def test_27_crosswalk_does_not_change_2014_catalogue_scope(self):
        self.assertEqual("D&D 5e 2014", CROSSWALK["ruleset"])
        self.assertEqual(460, CROSSWALK["source_catalogue"]["records"])
        self.assertEqual({"PHB", "XGE", "SCAG"}, set(CROSSWALK["summary"]["by_catalogue_source"].keys()))


if __name__ == "__main__":
    unittest.main(verbosity=2)
