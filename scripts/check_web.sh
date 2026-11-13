#!/usr/bin/env bash
# Checks of the dashboard (step 8):
#   1. front types in sync with the API contract  (scripts/build_api_types.sh --check)
#   2. lint (0 warning) + strict typecheck + unit tests  (image target "test", no stack needed)
#   3. if the stack is running: smoke tests through HTTP, as a browser would
#      (Basic auth on every page, healthcheck, security headers, data rendered on the server,
#       no API key and no password in what the browser receives)
# Usage: scripts/check_web.sh
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
ok()   { echo "OK   $1"; }
fail() { echo "FAIL $1"; status=1; }

echo "== contract"
scripts/build_api_types.sh --check || status=1

echo "== lint, typecheck, unit tests"
docker build -q --target test -t cv-parser-web:test web >/dev/null
if docker run --rm -e NO_COLOR=1 cv-parser-web:test >/tmp/check_web_$$.log 2>&1; then
    ok "lint + typecheck + $(grep -o 'Tests  *[0-9]* passed' /tmp/check_web_$$.log | grep -o '[0-9]*') unit tests"
else
    cat /tmp/check_web_$$.log; fail "lint / typecheck / unit tests"
fi
rm -f /tmp/check_web_$$.log

echo "== smoke tests on the running stack"
if [ "$(docker compose ps --format '{{.Health}}' web 2>/dev/null)" != "healthy" ]; then
    echo "SKIP web is not running (docker compose up -d --wait web)"; exit $status
fi
set -a; . ./.env; set +a
W=http://127.0.0.1:3000
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
page() { curl -s -u "$DASHBOARD_USER:$DASHBOARD_PASSWORD" "$W$1" | sed 's/<!-- -->//g'; }   # React text separators
api()  { curl -s -H "X-API-Key: $CV_API_KEY" "http://127.0.0.1:8000$1"; }

for p in / /candidates "/candidates?skills=python" /candidates/1; do
    [ "$(code "$W$p")" = 401 ] && [ "$(code -u "$DASHBOARD_USER:wrong-password" "$W$p")" = 401 ] \
        && ok "401 without or with wrong credentials: $p" || fail "$p is not protected"
done
[ "$(curl -s "$W/healthz")" = '{"status":"ok"}' ] && ok "healthz is public" || fail "healthz"
curl -sI "$W/" | grep -qi '^www-authenticate: Basic' && ok "401 carries a Basic challenge" || fail "no Basic challenge"
headers="$(curl -sI -u "$DASHBOARD_USER:$DASHBOARD_PASSWORD" "$W/")"
for h in "x-frame-options: DENY" "referrer-policy: no-referrer" "x-content-type-options: nosniff"; do
    grep -qi "^$h" <<<"$headers" && ok "header $h" || fail "missing header $h"
done
grep -qi '^x-powered-by' <<<"$headers" && fail "x-powered-by is sent" || ok "no x-powered-by"

total="$(api '/api/v1/stats/overview' | python3 -c 'import json,sys; print(json.load(sys.stdin)["candidates_total"])')"
page / | grep -q ">$total<" && ok "overview shows the $total candidates of the API" || fail "overview total"
listed="$(api '/api/v1/candidates?skill=python' | python3 -c 'import json,sys; print(json.load(sys.stdin)["total"])')"
page "/candidates?skills=python" | grep -q "$listed candidat" && ok "list filtered on python: $listed, as the API" \
    || fail "list filter"
first="$(api '/api/v1/candidates?page_size=1&status=done' | python3 -c \
    'import json,sys; c=json.load(sys.stdin)["items"][0]; print(c["id"], c["last_name"])')"
page "/candidates/${first%% *}" | grep -q "${first#* }" && ok "detail page renders the candidate" || fail "detail page"
[ "$(code -u "$DASHBOARD_USER:$DASHBOARD_PASSWORD" "$W/candidates/999999999")" = 404 ] && ok "unknown candidate → 404" \
    || fail "unknown candidate"

# secrets: never in what the browser receives (pages and the static JavaScript bundles)
leak=0
for p in / /candidates "/candidates/${first%% *}"; do
    page "$p" | grep -qF -e "$CV_API_KEY" -e "$DASHBOARD_PASSWORD" && leak=1
done
docker compose exec -T web grep -rqF -e "$CV_API_KEY" -e "$DASHBOARD_PASSWORD" /app/.next/static && leak=1
[ $leak = 0 ] && ok "no API key nor password in pages or static bundles" || fail "SECRET LEAK"

echo
[ $status -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $status
