#!/bin/bash
# First start of the db container only (docker-entrypoint-initdb.d runs on an EMPTY volume).
# Creates n8n_db and cv_db, applies db/migrations to cv_db, then the LOGIN users of the group roles
# defined in 004_roles.sql. Passwords come from the environment (.env), never from Git.
# Later migrations: scripts/migrate.sh. If this script fails, the volume is half-initialized:
# docker compose down -v && docker compose up -d
set -euo pipefail

: "${N8N_DB_USER:?}" "${N8N_DB_PASSWORD:?}" "${CV_N8N_PASSWORD:?}" "${CV_API_PASSWORD:?}"

psql_admin() { psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --no-password "$@"; }

echo "cv-parser init: databases"
# :'var' / :"var" = psql variables, quoted as literal / identifier (no SQL injection through .env)
psql_admin -d postgres -v n8n_user="$N8N_DB_USER" -v n8n_pass="$N8N_DB_PASSWORD" <<'SQL'
CREATE ROLE :"n8n_user" LOGIN PASSWORD :'n8n_pass';
CREATE DATABASE n8n_db OWNER :"n8n_user";
REVOKE ALL ON DATABASE n8n_db FROM PUBLIC;   -- cv_* users cannot even connect to n8n's metadata
CREATE DATABASE cv_db;
SQL

echo "cv-parser init: migrations"
for f in /migrations/*.sql; do
    echo "  - $(basename "$f")"
    psql_admin -d cv_db -q -f "$f"
done

echo "cv-parser init: login users"
psql_admin -d cv_db -v ingest_pass="$CV_N8N_PASSWORD" -v api_pass="$CV_API_PASSWORD" <<'SQL'
CREATE ROLE cv_n8n      LOGIN PASSWORD :'ingest_pass' IN ROLE cv_ingest;   -- used by n8n
CREATE ROLE cv_api_user LOGIN PASSWORD :'api_pass'    IN ROLE cv_api;      -- used by FastAPI (step 7)
SQL

echo "cv-parser init: done"
