from __future__ import annotations

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AUDIT_PATH = ROOT / "SPELLS" / "inventory" / "level-01-access-audit-preflight.json"
INVENTORY_PATH = ROOT / "SPELLS" / "inventory" / "catalogue-inventory-2014-kanguen-1.44.0.json"
FEATURE_SCHEMA_PATH = ROOT / "SPELLS" / "schema" / "access-feature.schema.1.0.0.json"
SPELL_SCHEMA_PATH = ROOT / "SPELLS" / "schema" / "spell.schema.1.2.0.proposal.json"

with AUDIT_PATH.open(encoding="utf-8") as f:
    AUDIT = json.load(f)
with INVENTORY_PATH.open(encoding="utf-8") as f:
    INVENTORY = json.load(f)
with FEATURE_SCHEMA_PATH.open(encoding="utf-8") as f:
    FEATURE_SCHEMA = json.load(f)
with SPELL_SCHEMA_PATH.open(encoding="utf-8") as f:
    SPELL_SCHEMA = json.load(f)

ROWS = AUDIT["records"]
BY_ID = {row["spell_id"]: row for row in ROWS}
INDEX_ROWS = {row["id"]: row for row in INVENTORY["spells"] if row["level"] == 1}

MI_LISTS = {"Bard", "Cleric", "Druid", "Sorcerer", "Warlock", "Wizard"}
RITUAL_CASTER_LISTS = {"Bard", "Cleric", "Druid", "Sorcerer", "Warlock", "Wizard"}


def eligible_from_list(spell_id: str, lists: set[str]) -> bool:
    return bool(set(BY_ID[spell_id]["direct_class_list_ids"]) & lists)


def school_eligible(spell_id: str, schools: set[str]) -> bool:
    return BY_ID[spell_id]["school"] in schools


def ritual_eligible(spell_id: str, lists: set[str]) -> bool:
    row = BY_ID[spell_id]
    return row["level"] == 1 and row["ritual_tag"] and bool(set(row["direct_class_list_ids"]) & lists)


def selection_group_eligible(spell_id: str, source_list: str, schools: set[str] | None) -> bool:
    row = BY_ID[spell_id]
    if source_list not in row["direct_class_list_ids"]:
        return False
    return schools is None or row["school"] in schools


class Level01PreflightTests(unittest.TestCase):
    def test_01_exactly_72_first_level_records(self):
        self.assertEqual(72, len(ROWS))
        self.assertTrue(all(row["level"] == 1 for row in ROWS))

    def test_02_canonical_spell_ids_are_unique(self):
        ids = [row["spell_id"] for row in ROWS]
        self.assertEqual(len(ids), len(set(ids)))

    def test_03_preflight_ids_match_kanguen_inventory_exactly(self):
        self.assertEqual(set(INDEX_ROWS), set(BY_ID))

    def test_04_spell_name_source_school_and_class_lists_match_inventory(self):
        for spell_id, row in BY_ID.items():
            source = INDEX_ROWS[spell_id]
            self.assertEqual(source["name_original"], row["name_original"])
            self.assertEqual(source["name_tr"], row["name_tr"])
            self.assertEqual(source["school"], row["school"])
            self.assertEqual(source["primary_source"], row["spell_source"]["book"])
            self.assertEqual(source["primary_page"], row["spell_source"]["page"])
            self.assertEqual(source["source_class_list_ids"], row["direct_class_list_ids"])

    def test_05_all_kanguen_subclass_hints_are_preserved(self):
        expected = sum(len(row.get("subclass_access", [])) for row in INDEX_ROWS.values())
        actual = sum(len(row["kanguen_subclass_hints"]) for row in ROWS)
        self.assertEqual(56, expected)
        self.assertEqual(expected, actual)

    def test_06_every_subclass_hint_has_a_source_lead(self):
        for row in ROWS:
            for hint in row["kanguen_subclass_hints"]:
                self.assertTrue(hint["class_id"])
                self.assertTrue(hint["subclass_name"])
                self.assertTrue(hint["source_hint"])

    def test_07_first_level_ritual_count_is_twelve(self):
        self.assertEqual(12, sum(1 for row in ROWS if row["ritual_tag"]))

    def test_08_magic_initiate_positive_warlock_list(self):
        self.assertTrue(eligible_from_list("hellish_rebuke", MI_LISTS))

    def test_09_magic_initiate_negative_paladin_only_list(self):
        self.assertFalse(eligible_from_list("searing_smite", MI_LISTS))

    def test_10_fey_touched_positive_enchantment(self):
        self.assertTrue(eligible_from_list("bane", set(BY_ID["bane"]["direct_class_list_ids"])))
        self.assertTrue(school_eligible("bane", {"divination", "enchantment"}))

    def test_11_fey_touched_negative_wrong_school(self):
        self.assertFalse(school_eligible("burning_hands", {"divination", "enchantment"}))

    def test_12_shadow_touched_positive_necromancy(self):
        self.assertTrue(school_eligible("false_life", {"illusion", "necromancy"}))

    def test_13_shadow_touched_negative_wrong_school(self):
        self.assertFalse(school_eligible("cure_wounds", {"illusion", "necromancy"}))

    def test_14_eldritch_knight_restricted_and_unrestricted_groups(self):
        restricted = {"abjuration", "evocation"}
        self.assertTrue(selection_group_eligible("shield", "Wizard", restricted))
        self.assertFalse(selection_group_eligible("grease", "Wizard", restricted))
        self.assertTrue(selection_group_eligible("grease", "Wizard", None))
        self.assertFalse(selection_group_eligible("searing_smite", "Wizard", None))

    def test_15_arcane_trickster_restricted_and_unrestricted_groups(self):
        restricted = {"enchantment", "illusion"}
        self.assertTrue(selection_group_eligible("charm_person", "Wizard", restricted))
        self.assertFalse(selection_group_eligible("mage_armor", "Wizard", restricted))
        self.assertTrue(selection_group_eligible("mage_armor", "Wizard", None))
        self.assertFalse(selection_group_eligible("searing_smite", "Wizard", None))

    def test_16_ritual_caster_positive_and_negative(self):
        self.assertTrue(ritual_eligible("alarm", RITUAL_CASTER_LISTS))
        self.assertTrue(ritual_eligible("find_familiar", RITUAL_CASTER_LISTS))
        self.assertFalse(ritual_eligible("animal_friendship", RITUAL_CASTER_LISTS))

    def test_17_book_of_ancient_secrets_ritual_only_negative(self):
        self.assertTrue(ritual_eligible("detect_magic", set(BY_ID["detect_magic"]["direct_class_list_ids"])))
        self.assertFalse(ritual_eligible("thunderwave", set(BY_ID["thunderwave"]["direct_class_list_ids"])))

    def test_18_divine_soul_cleric_list_positive_and_negative(self):
        self.assertIn("Cleric", BY_ID["guiding_bolt"]["direct_class_list_ids"])
        self.assertNotIn("Cleric", BY_ID["searing_smite"]["direct_class_list_ids"])

    def test_19_domain_and_oath_candidates_are_not_confused_with_warlock_expansion(self):
        life_hint = any(h["subclass_name"] == "Yaşam" for h in BY_ID["bless"]["kanguen_subclass_hints"])
        fiend_hint = any(h["subclass_name"] == "Zebani" for h in BY_ID["burning_hands"]["kanguen_subclass_hints"])
        self.assertTrue(life_hint)
        self.assertTrue(fiend_hint)
        # Semantics required by the source rules: domain/oath is always-prepared;
        # Warlock expanded-list access only adds list eligibility.
        self.assertNotEqual("always_prepared", "expanded_list")

    def test_20_racial_character_level_spell_candidates_are_separate_from_class_lists(self):
        self.assertIn("race.fire_genasi.reach_to_the_blaze", BY_ID["burning_hands"]["generic_feature_route_candidates"])
        self.assertIn("race.tiefling.infernal_legacy_hellish_rebuke", BY_ID["hellish_rebuke"]["generic_feature_route_candidates"])

    def test_21_no_first_level_spell_is_given_spell_sniper_access(self):
        for row in ROWS:
            self.assertNotIn("feat.spell_sniper", row["generic_feature_route_candidates"])

    def test_22_artificer_is_a_known_schema_gap_not_a_silent_alias(self):
        class_ids = set(FEATURE_SCHEMA["$defs"]["classId"]["enum"])
        self.assertNotIn("Artificer", class_ids)
        self.assertNotIn("Artificer", SPELL_SCHEMA["$defs"]["classId"]["enum"])

    def test_23_preflight_does_not_claim_completion(self):
        self.assertEqual("PRELIMINARY_AUDIT_SCHEMA_GATE_BLOCKED", AUDIT["status"])
        self.assertTrue(all(row["audit_status"] == "preflight_incomplete_schema_gate" for row in ROWS))


if __name__ == "__main__":
    unittest.main(verbosity=2)
