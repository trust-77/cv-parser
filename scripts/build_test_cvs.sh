#!/usr/bin/env bash
# Builds the fictitious test CVs: tests/fixtures/cvs/src/*.html → tests/fixtures/cvs/*.pdf (Chrome headless),
# then checks that each PDF has a text layer containing the email of its expected JSON.
# PDFs embed a creation date: rebuilding changes their SHA-256. Only rebuild when a source changes.
# Usage: scripts/build_test_cvs.sh [--check-only]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CVS="$ROOT/tests/fixtures/cvs"
EXPECTED="$ROOT/tests/fixtures/expected"
CHROME="${CHROME:-google-chrome}"

if [ "${1:-}" != "--check-only" ]; then
    for src in "$CVS"/src/*.html; do
        name="$(basename "$src" .html)"
        "$CHROME" --headless=new --disable-gpu --no-pdf-header-footer --print-to-pdf-no-header \
            --print-to-pdf="$CVS/$name.pdf" "file://$src" 2>/dev/null
        echo "built   $name.pdf"
    done
fi

status=0
for pdf in "$CVS"/*.pdf; do
    name="$(basename "$pdf" .pdf)"
    text="$(pdftotext -layout "$pdf" -)"
    email="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['candidate']['email'])" "$EXPECTED/$name.json")"
    if [ "${#text}" -lt 200 ]; then
        echo "FAIL    $name.pdf: no text layer (${#text} characters)"; status=1
    elif ! grep -qF "$email" <<<"$text"; then
        echo "FAIL    $name.pdf: email $email not found in the extracted text"; status=1
    else
        echo "OK      $name.pdf: ${#text} characters, sha256 $(sha256sum "$pdf" | cut -c1-12)…"
    fi
done
exit $status
