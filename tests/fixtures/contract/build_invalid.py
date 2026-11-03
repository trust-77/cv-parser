"""Regenerates invalid/*.json from valid/full.json: each file breaks exactly ONE rule of the contract.
Usage: python3 tests/fixtures/contract/build_invalid.py
"""
import copy
import json
from pathlib import Path

HERE = Path(__file__).parent
full = json.loads((HERE / "valid" / "full.json").read_text())

CASES = {
    # LLM invented a category outside the closed taxonomy
    "unknown_profile_category": lambda d: d["candidate"].__setitem__("profile_category", "web"),
    # free-form date instead of YYYY / YYYY-MM / YYYY-MM-DD
    "bad_date_format": lambda d: d["experiences"][0].__setitem__("start_date", "février 2023"),
    # extra field not in the contract
    "extra_property": lambda d: d["candidate"].__setitem__("age", 26),
    # required field missing (must be present, even if null)
    "missing_required_field": lambda d: d["candidate"].pop("email"),
    # country code must be ISO 3166-1 alpha-2, uppercase
    "bad_country_code": lambda d: d["candidate"]["location"].__setitem__("country_code", "mg"),
    # employment_type outside taxonomy (the raw value goes in employment_type_raw)
    "unknown_employment_type": lambda d: d["experiences"][0].__setitem__("employment_type", "cdi"),
    # warnings is required (empty array if no doubt)
    "missing_warnings": lambda d: d.pop("warnings"),
}

out = HERE / "invalid"
for old in out.glob("*.json"):
    old.unlink()
for name, mutate in CASES.items():
    doc = copy.deepcopy(full)
    mutate(doc)
    (out / f"{name}.json").write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n")
print(f"{len(CASES)} invalid fixtures written to {out}")
