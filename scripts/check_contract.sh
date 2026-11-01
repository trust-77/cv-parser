#!/usr/bin/env bash
# Validates tests/fixtures/contract/: valid/*.json must pass the JSON Schema, invalid/*.json must fail.
# Usage: scripts/check_contract.sh   (creates .venv with check-jsonschema on first run)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEMA="$ROOT/n8n/schemas/cv_extraction.schema.json"
FIXTURES="$ROOT/tests/fixtures/contract"

if [ ! -x "$ROOT/.venv/bin/check-jsonschema" ]; then
    python3 -m venv "$ROOT/.venv"
    "$ROOT/.venv/bin/pip" install -q check-jsonschema
fi
CHECK="$ROOT/.venv/bin/check-jsonschema"

echo "== the schema itself is a valid JSON Schema"
"$CHECK" --check-metaschema "$SCHEMA"

status=0
for f in "$FIXTURES"/valid/*.json; do
    if "$CHECK" --schemafile "$SCHEMA" "$f" >/dev/null; then
        echo "OK   (accepted) valid/$(basename "$f")"
    else
        echo "FAIL valid/$(basename "$f") was rejected:"; "$CHECK" --schemafile "$SCHEMA" "$f" || true; status=1
    fi
done
for f in "$FIXTURES"/invalid/*.json; do
    if "$CHECK" --schemafile "$SCHEMA" "$f" >/dev/null 2>&1; then
        echo "FAIL invalid/$(basename "$f") was accepted"; status=1
    else
        echo "OK   (rejected) invalid/$(basename "$f")"
    fi
done
exit $status
