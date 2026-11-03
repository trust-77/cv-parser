#!/usr/bin/env bash
# Applies db/migrations/*.sql on a throwaway PostgreSQL container, then runs db/tests/*.sql.
# Usage: scripts/check_db.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="postgres:16"
NAME="cv-parser-schema-check-$$"

docker run -d --rm --name "$NAME" -e POSTGRES_PASSWORD=check -e POSTGRES_DB=cv_db \
    -v "$ROOT/db:/db:ro" -v "$ROOT/tests/fixtures:/fixtures:ro" "$IMAGE" >/dev/null
trap 'docker stop "$NAME" >/dev/null' EXIT

# wait for the server (the official image restarts once after init)
until docker exec "$NAME" pg_isready -U postgres -d cv_db -h 127.0.0.1 -q; do sleep 1; done

psql() { docker exec "$NAME" psql -U postgres -d cv_db -h 127.0.0.1 -X -v ON_ERROR_STOP=1 "$@"; }

for f in "$ROOT"/db/migrations/*.sql; do
    echo "== migration $(basename "$f")"
    psql -q -f "/db/migrations/$(basename "$f")"
done

echo "== tables"
psql -c '\dt'

for f in "$ROOT"/db/tests/[!_]*.sql; do   # files starting with '_' are included helpers
    echo "== test $(basename "$f")"
    # strip psql's "psql:file:line: NOTICE:" prefix so the OK/FAIL report stays readable
    psql -f "/db/tests/$(basename "$f")" 2>&1 | sed -E 's/^psql:[^ ]+ NOTICE:  //'
done
