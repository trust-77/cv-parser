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
    # corrupt PDF = a valid PDF cut in the middle (header present, body and xref missing)
    head -c 4000 "$CVS/cv_02_two_columns.pdf" > "$CVS/cv_05_corrupt.pdf"
    echo "built   cv_05_corrupt.pdf (truncated copy of cv_02)"
fi

status=0
for pdf in "$CVS"/*.pdf; do
    name="$(basename "$pdf" .pdf)"
    sha="sha256 $(sha256sum "$pdf" | cut -c1-12)…"
    case "$name" in
        *_scanned)   # must have NO usable text layer
            text="$(pdftotext -layout "$pdf" - 2>/dev/null | tr -d '[:space:]')"
            if [ "${#text}" -lt 200 ]; then echo "OK      $name.pdf: no text layer (${#text} characters), $sha"
            else echo "FAIL    $name.pdf: has a text layer (${#text} characters)"; status=1; fi ;;
        *_corrupt)   # must be unreadable
            if pdftotext "$pdf" - >/dev/null 2>&1 && [ -n "$(pdftotext "$pdf" - 2>/dev/null | tr -d '[:space:]')" ]; then
                echo "FAIL    $name.pdf: is readable"; status=1
            else echo "OK      $name.pdf: unreadable as expected, $sha"; fi ;;
        *)           # must have a text layer containing the email of the expected JSON
            text="$(pdftotext -layout "$pdf" -)"
            email="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['candidate']['last_name'])" "$EXPECTED/$name.json")"   # last name: always printed
            if [ "${#text}" -lt 200 ]; then echo "FAIL    $name.pdf: no text layer (${#text} characters)"; status=1
            elif ! grep -qF "$email" <<<"$text"; then echo "FAIL    $name.pdf: \"$email\" not found in the text"; status=1
            else echo "OK      $name.pdf: ${#text} characters, $sha"; fi ;;
    esac
done
exit $status
