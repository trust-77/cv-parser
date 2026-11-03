#!/usr/bin/env bash
# Validates tests/fixtures/contract/: valid/*.json must pass the JSON Schema, invalid/*.json must fail.
# Usage: scripts/check_contract.sh   (creates .venv with check-jsonschema on first run)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEMA="$ROOT/n8n/schemas/cv_extraction.schema.json"
LLM_SCHEMA="$ROOT/n8n/schemas/cv_extraction.llm.json"   # generated, inlined (no $ref)
FIXTURES="$ROOT/tests/fixtures/contract"

if [ ! -x "$ROOT/.venv/bin/check-jsonschema" ]; then
    python3 -m venv "$ROOT/.venv"
    "$ROOT/.venv/bin/pip" install -q check-jsonschema
fi
CHECK="$ROOT/.venv/bin/check-jsonschema"

status=0

echo "== the generated LLM schema is in sync with the source"
python3 "$ROOT/scripts/build_llm_schema.py" --check || status=1

echo "== both schemas are valid JSON Schemas"
"$CHECK" --check-metaschema "$SCHEMA" "$LLM_SCHEMA" || status=1

# Every fixture is checked against BOTH schemas: inlining must not change what is accepted.
for schema in "$SCHEMA" "$LLM_SCHEMA"; do
    echo "== fixtures vs $(basename "$schema")"
    for f in "$FIXTURES"/valid/*.json "$ROOT"/tests/fixtures/expected/*.json; do
        [ -e "$f" ] || continue
        rel="${f#"$ROOT"/tests/fixtures/}"
        if "$CHECK" --schemafile "$schema" "$f" >/dev/null; then
            echo "OK   (accepted) $rel"
        else
            echo "FAIL $rel was rejected:"; "$CHECK" --schemafile "$schema" "$f" || true; status=1
        fi
    done
    for f in "$FIXTURES"/invalid/*.json; do
        rel="${f#"$ROOT"/tests/fixtures/}"
        if "$CHECK" --schemafile "$schema" "$f" >/dev/null 2>&1; then
            echo "FAIL $rel was accepted"; status=1
        else
            echo "OK   (rejected) $rel"
        fi
    done
done
exit $status
