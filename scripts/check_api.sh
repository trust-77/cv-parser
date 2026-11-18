#!/usr/bin/env bash
# Tests of the API (step 7) on throwaway containers, without touching the running stack:
#   1. PostgreSQL 16 + all migrations + login user cv_api_user (role cv_api, as in db/init)
#   2. test data: the 10 ground-truth JSON ingested through the SQL API (db/seeds/ingest_expected.sql),
#      plus 1 failed document (no text layer) and 1 purged document — 0 LLM call
#   3. image target "test" of api/Dockerfile → pytest, connected as cv_api_user
# Usage: scripts/check_api.sh [pytest args, e.g. -k stats -x]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ID="cv-parser-api-check-$$"
NET="$ID-net"; DB="$ID-db"; IMAGE="cv-parser-api:ci"   # not ":test": that tag is the TEST ENVIRONMENT runtime image (ADR-035)

docker network create "$NET" >/dev/null
cleanup() { docker stop "$DB" >/dev/null 2>&1 || true; docker network rm "$NET" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker run -d --rm --name "$DB" --network "$NET" -e POSTGRES_PASSWORD=check -e POSTGRES_DB=cv_db \
    -v "$ROOT/db:/db:ro" -v "$ROOT/tests/fixtures:/fixtures:ro" postgres:16 >/dev/null
until docker exec "$DB" pg_isready -U postgres -d cv_db -h 127.0.0.1 -q; do sleep 1; done
psql() { docker exec -i "$DB" psql -U postgres -d cv_db -h 127.0.0.1 -X -q -v ON_ERROR_STOP=1 "$@"; }

echo "== migrations"
for f in "$ROOT"/db/migrations/*.sql; do psql -f "/db/migrations/$(basename "$f")"; done
psql -c "CREATE ROLE cv_api_user LOGIN PASSWORD 'check' IN ROLE cv_api"

echo "== test data (ground truth, no LLM)"
for f in "$ROOT"/tests/fixtures/expected/*.json; do
    psql -tA -v name="$(basename "$f" .json)" -f /db/seeds/ingest_expected.sql | sed 's/^/   /'
done
psql -tA <<'SQL' | sed 's/^/   /'
-- a scanned PDF (text too short → failed) and a purged CV (tombstone): visible in the statistics only
SELECT outcome FROM start_extraction((SELECT document_id FROM register_document('scan.pdf', repeat('a', 64), 1, 'seed-scan')),
                                     '', 'seed', 'm', 'p', '1.1.0', 'seed-scan');
SELECT document_id AS d FROM register_document('purged.pdf', repeat('b', 64), 1, 'seed-purged') \gset
SELECT run_id AS r FROM start_extraction(:d, repeat('texte ', 50), 'seed', 'm', 'p', '1.1.0', 'seed-purged') \gset
SELECT status FROM ingest_cv(:r, pg_read_file('/fixtures/expected/cv_01_single_column.json')::jsonb);
SELECT 'purged' FROM purge_candidate(:d, 'seed');
SQL

echo "== build api (target test)"
docker build -q --target test -t "$IMAGE" "$ROOT/api" >/dev/null

echo "== pytest"
docker run --rm --network "$NET" \
    -e CV_API_DB_HOST="$DB" -e CV_API_DB_PASSWORD=check \
    -e CV_API_KEY=test-key-0123456789abcdef0123456789abcdef \
    -v "$ROOT/tests/fixtures:/fixtures:ro" \
    "$IMAGE" pytest -q -p no:cacheprovider tests "$@"
