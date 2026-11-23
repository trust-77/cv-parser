#!/usr/bin/env bash
# Empties the platform (ADR-037): back to an empty dashboard, configuration kept.
#   deleted : documents, candidates and everything derived (runs, skills of CVs, languages…), n8n execution
#             history (it holds CV texts), files of data/inbox, data/processed and data/failed
#   asked   : the skills created automatically at ingestion (not curated) — kept by default
#   kept    : schema and migrations, curated skill catalogue and aliases, n8n workflows and credentials, .env
# Asks to type VIDER. Refuses while a CV is being processed.
# Usage: scripts/reset.sh [--yes [--delete-skills]]     (--yes: no question; skills deleted only with --delete-skills)
# (CV_DATA_DIR=<dir> and COMPOSE_PROJECT_NAME=<project> let the destructive path be tested on a throwaway
#  stack, never on the real one)
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh

# </dev/null: "docker compose exec" reads stdin, it would swallow the answer typed at the confirmation prompt
psql_db() { dc exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$1" -tA -c "$2"' sh "$1" "$2" </dev/null; }
DATA="${CV_DATA_DIR:-data}"
files() { find "$DATA/inbox" "$DATA/processed" "$DATA/failed" -type f ! -name .gitkeep 2>/dev/null || true; }
# n8n creates its tables on its first start: a stack where n8n never ran has no execution history
n8n_has_history() { [ "$(psql_db n8n_db "SELECT to_regclass('execution_entity') IS NOT NULL")" = t ]; }

if [ "$(dc ps --format '{{.Health}}' db 2>/dev/null)" != healthy ]; then
    echo "the database is not running: docker compose up -d --wait" >&2; exit 2
fi

echo "== what will be deleted"
psql_db cv_db "SELECT format('   documents  : %s (%s)', (SELECT count(*) FROM cv_documents),
               coalesce((SELECT string_agg(n || ' ' || status, ', ' ORDER BY status)
                         FROM (SELECT status, count(*) AS n FROM cv_documents GROUP BY status) s), 'none'))"
psql_db cv_db "SELECT format('   candidates : %s · skills created automatically : %s',
                      (SELECT count(*) FROM candidates), (SELECT count(*) FROM skills WHERE NOT is_curated))"
n8n_has_history && psql_db n8n_db "SELECT format('   n8n executions : %s', count(*)) FROM execution_entity"
echo "   files in $DATA/ : $(files | wc -l)"
echo "== kept: schema, curated catalogue ($(psql_db cv_db "SELECT count(*) FROM skills WHERE is_curated") skills), n8n workflows and credentials, .env"

processing="$(psql_db cv_db "SELECT count(*) FROM cv_documents WHERE status = 'processing'")"
if [ "$processing" != 0 ]; then
    echo "REFUSED: $processing CV being processed; retry in a minute (or wait for n8n to finish)." >&2; exit 3
fi

# The skills created automatically keep the category the LLM chose; once their CVs are gone they are no longer
# shown anywhere, but they are reused by the next CVs. Keeping them is the default (deleting is the choice).
auto_skills="$(psql_db cv_db "SELECT count(*) FROM skills WHERE NOT is_curated")"
delete_skills=no
if [[ " $* " == *" --yes "* ]]; then
    [[ " $* " == *" --delete-skills "* ]] && delete_skills=yes
else
    if [ "$auto_skills" != 0 ]; then
        read -r -p "Also delete the $auto_skills skills created automatically (not curated)? [y/N] " answer
        { [ "$answer" = y ] || [ "$answer" = Y ]; } && delete_skills=yes
    fi
    echo "   skills created automatically: $([ $delete_skills = yes ] && echo "DELETED" || echo "kept")"
    read -r -p "Type VIDER to delete all of this: " answer
    [ "$answer" = VIDER ] || { echo "cancelled, nothing deleted"; exit 1; }
fi

# TRUNCATE … CASCADE empties cv_documents and every table that depends on it (runs, candidates and their
# children) in one statement; RESTART IDENTITY makes the next document n° 1 again.
psql_db cv_db "SET client_min_messages = warning;   -- no NOTICE per cascaded table
BEGIN;
  TRUNCATE cv_documents RESTART IDENTITY CASCADE;
COMMIT;" >/dev/null
if [ $delete_skills = yes ]; then
    psql_db cv_db "DELETE FROM skills WHERE NOT is_curated" >/dev/null   # their aliases follow (ON DELETE CASCADE)
fi
if n8n_has_history; then
    psql_db n8n_db "DELETE FROM execution_entity" >/dev/null   # execution data and metadata follow (CASCADE)
fi
files | while read -r f; do rm -f -- "$f"; done

echo "== done"
psql_db cv_db "SELECT format('   documents : %s · candidates : %s · curated skills : %s · skills created automatically : %s',
               (SELECT count(*) FROM cv_documents), (SELECT count(*) FROM candidates),
               (SELECT count(*) FROM skills WHERE is_curated), (SELECT count(*) FROM skills WHERE NOT is_curated))"
echo "   files in $DATA/ : $(files | wc -l)"
