#!/usr/bin/env bash
# Applies the migrations of db/migrations/ that are not yet recorded in cv_db.schema_migrations
# (db/init/00_init.sh only runs on an empty volume). Usage: [CV_ENV=test] scripts/migrate.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh

psql_admin() { dc exec -T db sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d cv_db "$@"' sh "$@"; }

for f in db/migrations/*.sql; do
    version="$(basename "$f" .sql)"
    if [ "$(psql_admin -tAc "SELECT 1 FROM schema_migrations WHERE version = '$version'")" = "1" ]; then
        echo "skip    $version (already applied)"
    else
        echo "apply   $version"
        psql_admin -q -f "/migrations/$version.sql"
    fi
done
