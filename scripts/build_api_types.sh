#!/usr/bin/env bash
# API contract → front types (step 8, ADR-031):
#   1. web/openapi.json        = OpenAPI document generated from the FastAPI code (api image, no database)
#   2. web/src/lib/api-types.ts = TypeScript types generated from it (openapi-typescript)
# --check: regenerates in a temp dir and fails if the committed files differ (API changed, front not updated).
# Usage: scripts/build_api_types.sh [--check]
set -euo pipefail
cd "$(dirname "$0")/.."

NODE_IMAGE="node:22.23.4-alpine3.24"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

docker build -q --target runtime -t cv-parser-api:local api >/dev/null
docker run --rm cv-parser-api:local python -c \
    "import json; from app.main import app; print(json.dumps(app.openapi(), indent=2, ensure_ascii=False))" \
    > "$TMP/openapi.json"
docker run --rm -v "$PWD/web:/app:ro" -v "$TMP:/out" -w /app "$NODE_IMAGE" \
    node_modules/.bin/openapi-typescript /out/openapi.json -o /out/api-types.ts >/dev/null 2>&1

if [ "${1:-}" = "--check" ]; then
    if cmp -s "$TMP/openapi.json" web/openapi.json && cmp -s "$TMP/api-types.ts" web/src/lib/api-types.ts; then
        echo "OK   front types are in sync with the API"
    else
        echo "FAIL the API contract changed: run scripts/build_api_types.sh and adapt the front"; exit 1
    fi
else
    cp "$TMP/openapi.json" web/openapi.json
    cp "$TMP/api-types.ts" web/src/lib/api-types.ts
    echo "written web/openapi.json and web/src/lib/api-types.ts"
fi
