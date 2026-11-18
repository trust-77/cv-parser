#!/usr/bin/env bash
# Imports n8n/workflows/*.json into n8n (same ids → updates in place), publishes those marked
# "active": true, then restarts n8n so that the triggers are (re)registered.
# Run scripts/n8n_import_credentials.sh first on a fresh environment.
# Usage: [CV_ENV=test] scripts/n8n_import_workflows.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh

for f in n8n/workflows/*.json; do
    id="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['id'])" "$f")"
    active="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('active', False))" "$f")"
    python3 -c "import json,sys; print(json.dumps([json.load(open(sys.argv[1]))]))" "$f" \
    | dc exec -T n8n sh -c 'f=$(mktemp); cat > "$f"; n8n import:workflow --input="$f" >/dev/null 2>&1; s=$?; rm -f "$f"; exit $s'
    if [ "$active" = "True" ]; then
        dc exec -T n8n n8n publish:workflow --id="$id" >/dev/null 2>&1
    fi
    echo "imported $f (id=$id, published=$active)"
done
dc restart n8n >/dev/null && dc up -d --wait n8n >/dev/null 2>&1
echo "n8n restarted"

# Do not keep a workflow open in the n8n editor while importing: the editor autosaves its own state
# and can override the import. What really ran is recorded per CV in extraction_runs
# (llm_model, prompt_version) and per execution in n8n (workflowVersionId).
