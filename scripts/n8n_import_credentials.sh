#!/usr/bin/env bash
# Creates (or updates) the n8n credentials from .env, with FIXED ids so that the versioned workflows
# (n8n/workflows/*.json) can reference them on any machine:
#   cvDbIngest   postgres       cv_db as cv_n8n (role cv_ingest: EXECUTE on the pipeline functions only)
#   geminiApi    googlePalmApi  Google Gemini, only if GEMINI_API_KEY is set
# Secrets go through stdin into the container and are encrypted by n8n (N8N_ENCRYPTION_KEY);
# they are never written to a file. Re-run after changing .env.
# Usage: [CV_ENV=test] scripts/n8n_import_credentials.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh

python3 - <<'PY' | dc exec -T n8n sh -c \
    'f=$(mktemp); cat > "$f"; n8n import:credentials --input="$f"; status=$?; rm -f "$f"; exit $status'
import json, os
creds = [{
    "id": "cvDbIngest",
    "name": "cv_db (cv_n8n)",
    "type": "postgres",
    "data": {"host": "db", "port": 5432, "database": "cv_db", "user": "cv_n8n",
             "password": os.environ["CV_N8N_PASSWORD"], "ssl": "disable"},
}]
if os.environ.get("GEMINI_API_KEY"):
    creds.append({
        "id": "geminiApi",
        "name": "Google Gemini",
        "type": "googlePalmApi",
        "data": {"host": "https://generativelanguage.googleapis.com", "apiKey": os.environ["GEMINI_API_KEY"]},
    })
print(json.dumps(creds))
PY

if [ -z "${GEMINI_API_KEY:-}" ]; then
    echo "note: GEMINI_API_KEY is empty in $ENV_FILE → Gemini credential not created (re-run once it is set)"
fi
