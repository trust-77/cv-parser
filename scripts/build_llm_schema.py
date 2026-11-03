#!/usr/bin/env python3
"""Builds n8n/schemas/cv_extraction.llm.json from the source contract cv_extraction.schema.json.

The source uses $defs / $ref to stay readable (DRY). Some LLM tooling (n8n Structured Output
Parser, provider "strict" modes) does not resolve references, so the generated file is fully
inlined: no $ref, no $defs. The source stays the single source of truth; never edit the output.

Usage:
    scripts/build_llm_schema.py           # (re)generate the file
    scripts/build_llm_schema.py --check   # exit 1 if the file is missing or out of date
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "n8n" / "schemas" / "cv_extraction.schema.json"
TARGET = ROOT / "n8n" / "schemas" / "cv_extraction.llm.json"


def inline(node, defs, stack=()):
    """Recursively replaces {"$ref": "#/$defs/x", ...siblings} by the definition merged with its siblings.

    Siblings win over the definition (e.g. a field-specific "description" overrides the generic one).
    """
    if isinstance(node, list):
        return [inline(item, defs, stack) for item in node]
    if not isinstance(node, dict):
        return node

    if "$ref" in node:
        ref = node["$ref"]
        prefix = "#/$defs/"
        if not ref.startswith(prefix):
            raise ValueError(f"unsupported $ref (only local {prefix}…): {ref}")
        name = ref[len(prefix):]
        if name in stack:
            raise ValueError(f"recursive $ref cannot be inlined: {' → '.join(stack + (name,))}")
        resolved = inline(defs[name], defs, stack + (name,))
        siblings = {k: inline(v, defs, stack) for k, v in node.items() if k != "$ref"}
        return {**resolved, **siblings}

    return {k: inline(v, defs, stack) for k, v in node.items() if k != "$defs"}


def build() -> str:
    source = json.loads(SOURCE.read_text())
    out = inline(source, source.get("$defs", {}))
    out["$id"] = source["$id"].replace("cv_extraction", "cv_extraction.llm", 1)
    out = {
        "$comment": "GENERATED from cv_extraction.schema.json by scripts/build_llm_schema.py. Do not edit.",
        **out,
    }
    return json.dumps(out, ensure_ascii=False, indent=2) + "\n"


def main() -> int:
    content = build()
    if "--check" in sys.argv[1:]:
        if not TARGET.exists() or TARGET.read_text() != content:
            print(f"OUT OF DATE: {TARGET.relative_to(ROOT)} → run scripts/build_llm_schema.py", file=sys.stderr)
            return 1
        print(f"OK   {TARGET.relative_to(ROOT)} is in sync with the source schema")
        return 0
    TARGET.write_text(content)
    print(f"written {TARGET.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
