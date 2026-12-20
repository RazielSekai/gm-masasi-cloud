#!/usr/bin/env python3
"""Actual JSON Schema Draft 2020-12 validation for the 1.2.0 proposal."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator, FormatChecker
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parents[2]
SPELLS = ROOT / "SPELLS"
SPELL_SCHEMA_PATH = SPELLS / "schema" / "spell.schema.1.2.0.proposal.json"
FEATURE_SCHEMA_PATH = SPELLS / "schema" / "access-feature.schema.1.0.0.json"
FEATURES_PATH = SPELLS / "access-features.json"
EXAMPLES_PATH = SPELLS / "examples" / "access-model-examples.1.2.0.json"
CASES_PATH = SPELLS / "tests" / "access-model-cases.1.2.0.json"

def load(path):
    with path.open(encoding="utf-8") as stream:
        return json.load(stream)

spell_schema = load(SPELL_SCHEMA_PATH)
feature_schema = load(FEATURE_SCHEMA_PATH)
features = load(FEATURES_PATH)
examples = load(EXAMPLES_PATH)
cases = load(CASES_PATH)

Draft202012Validator.check_schema(spell_schema)
Draft202012Validator.check_schema(feature_schema)
feature_validator = Draft202012Validator(feature_schema, format_checker=FormatChecker())
feature_errors = sorted(feature_validator.iter_errors(features), key=lambda e: list(e.path))
if feature_errors:
    raise SystemExit("Feature registry invalid: " + "; ".join(e.message for e in feature_errors))

# Validate access fragments against the exact accessEntry definition in the proposal schema.
container_schema = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "$id": "https://gm-masasi.invalid/schemas/access-entry-container.1.2.0.json",
    "type": "object",
    "additionalProperties": False,
    "required": ["access"],
    "properties": {
        "access": {
            "type": "array",
            "items": {"$ref": spell_schema["$id"] + "#/$defs/accessEntry"}
        }
    }
}
resources = Registry().with_resource(
    spell_schema["$id"], Resource.from_contents(spell_schema)
)
access_validator = Draft202012Validator(
    container_schema, registry=resources, format_checker=FormatChecker()
)

example_errors = []
for example in examples["examples"]:
    errors = list(access_validator.iter_errors({"access": example["access"]}))
    if errors:
        example_errors.append(example["case_id"] + ": " + "; ".join(e.message for e in errors))
if example_errors:
    raise SystemExit("Access examples invalid: " + " | ".join(example_errors))

passed_positive = 0
passed_negative = 0
fixture_failures = []
for case in cases["access_cases"]:
    errors = list(access_validator.iter_errors({"access": [case["entry"]]}))
    is_valid = not errors
    if case["expected_valid"]:
        if is_valid:
            passed_positive += 1
        else:
            fixture_failures.append(case["id"] + ": expected valid, got invalid: " + "; ".join(e.message for e in errors))
    else:
        if not is_valid:
            passed_negative += 1
        else:
            fixture_failures.append(case["id"] + ": expected invalid, got valid")
if fixture_failures:
    raise SystemExit("Access fixture failures: " + " | ".join(fixture_failures))

print("Draft 2020-12 meta-schema checks: PASS (2/2)")
print("Feature registry JSON Schema validation: PASS")
print("Access example JSON Schema validation: PASS (" + str(len(examples["examples"])) + "/" + str(len(examples["examples"])) + ")")
print("Access fixtures: PASS (" + str(passed_positive) + " positive, " + str(passed_negative) + " negative)")
print("JSON Schema validation: PASS")
