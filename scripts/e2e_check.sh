#!/usr/bin/env bash
# End-to-end check of the running stack (step 5 verification): drops the test CVs into $DATA_DIR/inbox
# and checks, in the database AND in the folders, what the n8n workflow did with each of them.
#
#   A. cv_01 + cv_02 dropped together → processed in parallel → done → processed/<id>_<name>
#   B. a copy of cv_01                → duplicate → file deleted, no new run
#   C. cv_04_scanned                  → failed · no_text_layer → failed/<id>_<name>
#   D. cv_05_corrupt                  → failed · unreadable_pdf → failed/<id>_<name>
#   E. cv_02 purged, then dropped     → purged → file deleted, no new run
#
# DEV TOOL: it first deletes the documents of the TEST CVs only (matched by SHA-256 of
# tests/fixtures/cvs/*.pdf) and their files, so that it can be re-run. It never touches other documents.
# Sends cv_01 and cv_02 (fictitious) to the LLM: 2 calls per run.
# TEST ENVIRONMENT ONLY (ADR-035): refuses to run on production.
# Usage: CV_ENV=test scripts/e2e_check.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh
require_test_env

FIXTURES=tests/fixtures/cvs
TIMEOUT=120
status=0

sql() { dc exec -T db sh -c 'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d cv_db -tA "$@"' sh -c "$1"; }
sha() { sha256sum "$FIXTURES/$1.pdf" | cut -d' ' -f1; }
ok()   { echo "OK   $1"; }
fail() { echo "FAIL $1"; status=1; }
check() { if [ "$(sql "$2")" = "t" ]; then ok "$1"; else fail "$1 → $(sql "${3:-SELECT 'n/a'}")"; fi; }

# waits until the SQL condition is true, or the timeout
wait_for() {
    local cond="$1" waited=0
    until [ "$(sql "SELECT ($cond)")" = "t" ]; do
        sleep 2; waited=$((waited + 2))
        [ "$waited" -ge "$TIMEOUT" ] && { echo "     (timeout after ${TIMEOUT}s waiting for: $cond)"; return 1; }
    done
    return 0   # explicit: a function returns the status of its LAST command (the failed test above)
}
wait_file_gone() {
    local f="$1" waited=0
    while [ -e "$f" ]; do
        sleep 2; waited=$((waited + 2)); [ "$waited" -ge "$TIMEOUT" ] && return 1
    done
    return 0
}
doc() { echo "(SELECT id FROM cv_documents WHERE file_sha256 = '$(sha "$1")')"; }

echo "== reset of the test documents (and only them)"
hashes="$(for f in "$FIXTURES"/*.pdf; do printf "'%s'," "$(sha256sum "$f" | cut -d' ' -f1)"; done)"
sql "DELETE FROM cv_documents WHERE file_sha256 IN (${hashes%,})" >/dev/null
# files of ALL test CVs, like the documents above (otherwise processed/ keeps orphans of cv_06…)
for f in "$FIXTURES"/*.pdf; do
    n="$(basename "$f" .pdf)"
    rm -f "$DATA_DIR/inbox/$n"*.pdf $DATA_DIR/processed/[0-9]*_"$n"*.pdf $DATA_DIR/failed/[0-9]*_"$n"*.pdf
done
sleep 3

echo "== A. two CVs at the same time"
cp "$FIXTURES/cv_01_single_column.pdf" "$FIXTURES/cv_02_two_columns.pdf" $DATA_DIR/inbox/
wait_for "(SELECT count(*) FROM cv_documents WHERE id IN ($(doc cv_01_single_column), $(doc cv_02_two_columns))
           AND status IN ('done', 'needs_review', 'failed')) = 2" || true
for n in cv_01_single_column cv_02_two_columns; do
    check "A. $n → done" "SELECT status = 'done' FROM cv_documents WHERE id = $(doc $n)" \
          "SELECT status || ' · ' || coalesce(status_reason, '') FROM cv_documents WHERE id = $(doc $n)"
    id="$(sql "SELECT $(doc $n)")"
    if [ -f "$DATA_DIR/processed/${id}_$n.pdf" ] && [ ! -e "$DATA_DIR/inbox/$n.pdf" ]; then ok "A. $n moved to processed/${id}_$n.pdf"
    else fail "A. $n not moved to processed/ (inbox: $(ls $DATA_DIR/inbox | tr '\n' ' '))"; fi
done
check "A. both runs overlapped in time (parallel processing)" \
      "SELECT a.started_at < b.finished_at AND b.started_at < a.finished_at
         FROM extraction_runs a, extraction_runs b
        WHERE a.document_id = $(doc cv_01_single_column) AND b.document_id = $(doc cv_02_two_columns)"

echo "== B. duplicate"
runs_before="$(sql "SELECT count(*) FROM extraction_runs")"
cp "$FIXTURES/cv_01_single_column.pdf" $DATA_DIR/inbox/cv_01_single_column_copy.pdf
if wait_file_gone $DATA_DIR/inbox/cv_01_single_column_copy.pdf; then ok "B. duplicate file deleted from inbox"
else fail "B. duplicate file still in inbox"; fi
check "B. no new document, no new run" \
      "SELECT (SELECT count(*) FROM cv_documents WHERE file_sha256 = '$(sha cv_01_single_column)') = 1
          AND (SELECT count(*) FROM extraction_runs) = $runs_before"

echo "== C. scanned PDF (no text layer)"
cp "$FIXTURES/cv_04_scanned.pdf" $DATA_DIR/inbox/
wait_for "EXISTS (SELECT 1 FROM cv_documents WHERE id = $(doc cv_04_scanned) AND status <> 'processing')" || true
check "C. failed · no_text_layer" \
      "SELECT status = 'failed' AND status_reason LIKE 'no_text_layer%' FROM cv_documents WHERE id = $(doc cv_04_scanned)" \
      "SELECT status || ' · ' || coalesce(status_reason, '') FROM cv_documents WHERE id = $(doc cv_04_scanned)"
id="$(sql "SELECT $(doc cv_04_scanned)")"
wait_file_gone $DATA_DIR/inbox/cv_04_scanned.pdf || true
[ -f "$DATA_DIR/failed/${id}_cv_04_scanned.pdf" ] && ok "C. moved to failed/${id}_cv_04_scanned.pdf" || fail "C. not moved to failed/"

echo "== D. corrupt PDF"
cp "$FIXTURES/cv_05_corrupt.pdf" $DATA_DIR/inbox/
wait_for "EXISTS (SELECT 1 FROM cv_documents WHERE id = $(doc cv_05_corrupt) AND status <> 'processing')" || true
check "D. failed · unreadable_pdf" \
      "SELECT status = 'failed' AND status_reason LIKE 'unreadable_pdf%' FROM cv_documents WHERE id = $(doc cv_05_corrupt)" \
      "SELECT coalesce((SELECT status || ' · ' || coalesce(status_reason, '') FROM cv_documents WHERE id = $(doc cv_05_corrupt)), 'no document')"
id="$(sql "SELECT coalesce($(doc cv_05_corrupt), 0)")"
wait_file_gone $DATA_DIR/inbox/cv_05_corrupt.pdf || true
[ -f "$DATA_DIR/failed/${id}_cv_05_corrupt.pdf" ] && ok "D. moved to failed/${id}_cv_05_corrupt.pdf" || fail "D. not moved to failed/"

echo "== E. purged document dropped again"
id="$(sql "SELECT $(doc cv_02_two_columns)")"
sql "SELECT document_id FROM purge_candidate($id, 'e2e test')" >/dev/null
rm -f "$DATA_DIR/processed/${id}_cv_02_two_columns.pdf"            # purge procedure: delete the file too
runs_before="$(sql "SELECT count(*) FROM extraction_runs")"
cp "$FIXTURES/cv_02_two_columns.pdf" $DATA_DIR/inbox/
if wait_file_gone $DATA_DIR/inbox/cv_02_two_columns.pdf; then ok "E. file of a purged document deleted"
else fail "E. file of a purged document still in inbox"; fi
check "E. still purged, no new run" \
      "SELECT (SELECT status FROM cv_documents WHERE id = $id) = 'purged'
          AND (SELECT count(*) FROM extraction_runs) = $runs_before"

echo
[ $status -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $status
