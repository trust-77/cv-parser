#!/usr/bin/env bash
# Exports every n8n workflow to n8n/workflows/<name>.json, keeping ONLY the definition.
# The raw export also contains instance data that must not be versioned: the owner's project
# (name + email = personal data), version ids, timestamps, counters. Run after every change in the UI.
# Usage: [CV_ENV=test] scripts/n8n_export_workflows.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh

KEEP='["id", "name", "description", "active", "nodes", "connections", "settings", "tags"]'

dc exec -T n8n sh -c 'd=$(mktemp -d); n8n export:workflow --all --output="$d/all.json" >/dev/null 2>&1; cat "$d/all.json"; rm -rf "$d"' \
| python3 -c "
import json, sys, pathlib
keep = json.loads('''$KEEP''')
for wf in json.load(sys.stdin):
    clean = {k: wf[k] for k in keep if k in wf}
    path = pathlib.Path('n8n/workflows') / (wf['name'] + '.json')
    path.write_text(json.dumps(clean, ensure_ascii=False, indent=2) + '\n')
    print(f'exported {path}  ({len(clean[\"nodes\"])} nodes, active={clean.get(\"active\")})')
"
