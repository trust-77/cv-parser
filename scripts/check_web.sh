#!/usr/bin/env bash
# Checks of the dashboard (step 8):
#   1. front types in sync with the API contract  (scripts/build_api_types.sh --check)
#   2. lint (0 warning) + strict typecheck + unit tests  (image target "test", no stack needed)
#   3. if the stack is running: smoke tests through HTTP, as a browser would
#      (login page and session cookie, CSRF and open-redirect protections, logout, security headers,
#       data rendered on the server, no secret in what the browser receives)
# Smoke tests are read-only (one login, one logout).
# Usage: scripts/check_web.sh
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib/env.sh
status=0
ok()   { echo "OK   $1"; }
fail() { echo "FAIL $1"; status=1; }

echo "== contract"
scripts/build_api_types.sh --check || status=1

echo "== lint, typecheck, unit tests"
# tag ":ci": the unit-test image, never the one Compose runs
docker build -q --target test -t cv-parser-web:ci web >/dev/null
if docker run --rm -e NO_COLOR=1 cv-parser-web:ci >/tmp/check_web_$$.log 2>&1; then
    ok "lint + typecheck + $(grep -o 'Tests  *[0-9]* passed' /tmp/check_web_$$.log | grep -o '[0-9]*') unit tests"
else
    cat /tmp/check_web_$$.log; fail "lint / typecheck / unit tests"
fi
rm -f /tmp/check_web_$$.log

echo "== smoke tests on the running stack"
if [ "$(dc ps --format '{{.Health}}' web 2>/dev/null)" != "healthy" ]; then
    echo "SKIP web is not running (docker compose up -d --wait web)"; exit $status
fi
W=http://127.0.0.1:3000
COOKIE=cvp_session
JAR="$(mktemp)"; trap 'rm -f "$JAR"' EXIT
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
loc()  { curl -s -o /dev/null -w '%{redirect_url}' "$@"; }
login() { curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -H "Origin: $W" \
            --data-urlencode "username=$1" --data-urlencode "password=$2" --data-urlencode "next=${3:-/}" "${@:4}" "$W/auth/login"; }
page() { curl -s -b "$JAR" "$W$1" | sed 's/<!-- -->//g'; }   # React text separators
api()  { curl -s -H "X-API-Key: $CV_API_KEY" "http://127.0.0.1:8000$1"; }

# --- the gate: no session → redirected to the login page, remembering where to come back
for p in / /candidates "/candidates?skills=python" /candidates/1; do
    l="$(loc "$W$p")"
    [ "$(code "$W$p")" = 307 ] && [[ "$l" == "$W/login"* ]] && ok "no session → /login: $p" || fail "$p is not protected ($l)"
done
[[ "$(loc "$W/candidates?skills=python")" == *"next=%2Fcandidates%3Fskills%3Dpython" ]] && ok "the redirect keeps the requested page" \
    || fail "next parameter lost"
[ "$(code -b "$COOKIE=forged.token" "$W/")" = 307 ] && ok "forged session cookie refused" || fail "forged cookie accepted"
[ "$(code "$W/login")" = 200 ] && ok "login page is public" || fail "login page"
[ "$(curl -s "$W/healthz")" = '{"status":"ok"}' ] && ok "healthz is public" || fail "healthz"

# --- the login form
[ "$(code -X POST -d 'username=x&password=y' "$W/auth/login")" = 403 ] && ok "login without Origin → 403 (CSRF)" || fail "CSRF check"
[ "$(code -X POST -H 'Origin: https://evil.example' -d 'username=x&password=y' "$W/auth/login")" = 403 ] \
    && ok "login from another site → 403" || fail "cross-site login accepted"
# what a browser really sends under a strict Referrer-Policy (the bug of step 8b): Origin "null" + Sec-Fetch-Site
r="$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -H 'Origin: null' -H 'Sec-Fetch-Site: same-origin' \
       --data-urlencode "username=$DASHBOARD_USER" --data-urlencode "password=$DASHBOARD_PASSWORD" "$W/auth/login")"
[ "$r" = "303 $W/" ] && ok "browser-like login (Origin: null, Sec-Fetch-Site: same-origin) accepted" || fail "browser-like login: $r"
[ "$(code -X POST -H 'Origin: null' -H 'Sec-Fetch-Site: cross-site' -d 'username=x&password=y' "$W/auth/login")" = 403 ] \
    && ok "Origin: null from another site → 403" || fail "cross-site null origin accepted"
r="$(login "$DASHBOARD_USER" wrong-password /candidates)"
[[ "$r" == "303 $W/login?error=invalid&next=%2Fcandidates" ]] && ok "wrong password → back to the form with an error" || fail "wrong password: $r"
r="$(login "$DASHBOARD_USER" "$DASHBOARD_PASSWORD" '//evil.example')"
[ "$r" = "303 $W/" ] && ok "open redirect blocked (next=//evil.example → /)" || fail "open redirect: $r"
cookie="$(curl -s -D - -o /dev/null -H "Origin: $W" --data-urlencode "username=$DASHBOARD_USER" \
            --data-urlencode "password=$DASHBOARD_PASSWORD" "$W/auth/login" | grep -i "^set-cookie: $COOKIE=")"
grep -qi 'HttpOnly' <<<"$cookie" && grep -qi 'SameSite=strict' <<<"$cookie" && grep -qi 'Max-Age=28800' <<<"$cookie" \
    && ok "session cookie: HttpOnly, SameSite=Strict, 8 h" || fail "session cookie flags: $cookie"
r="$(login "$DASHBOARD_USER" "$DASHBOARD_PASSWORD" '/candidates?skills=python' -c "$JAR")"
[ "$r" = "303 $W/candidates?skills=python" ] && ok "login → back to the requested page" || fail "login redirect: $r"
[ "$(code -b "$JAR" "$W/login")" = 307 ] && ok "/login with a session → redirected into the dashboard" || fail "/login with session"

headers="$(curl -sI -b "$JAR" "$W/")"
for h in "x-frame-options: DENY" "referrer-policy: same-origin" "x-content-type-options: nosniff"; do
    grep -qi "^$h" <<<"$headers" && ok "header $h" || fail "missing header $h"
done
grep -qi '^x-powered-by' <<<"$headers" && fail "x-powered-by is sent" || ok "no x-powered-by"

total="$(api '/api/v1/stats/overview' | python3 -c 'import json,sys; print(json.load(sys.stdin)["candidates_total"])')"
page / | grep -q ">$total<" && ok "overview shows the $total candidates of the API" || fail "overview total"
listed="$(api '/api/v1/candidates?skill=python' | python3 -c 'import json,sys; print(json.load(sys.stdin)["total"])')"
page "/candidates?skills=python" | grep -qE ">$listed</span> candidats?" && ok "list filtered on python: $listed, as the API" \
    || fail "list filter"
first="$(api '/api/v1/candidates?page_size=1' | python3 -c \
    'import json,sys; i=json.load(sys.stdin)["items"]; print(i[0]["id"], i[0]["last_name"]) if i else print()')"
if [ -n "$first" ]; then
    page "/candidates/${first%% *}" | grep -q "${first#* }" && ok "detail page renders the candidate" || fail "detail page"
else
    echo "SKIP detail page: no candidate yet"; first="0 none"
fi
[ "$(code -b "$JAR" "$W/candidates/999999999")" = 404 ] && ok "unknown candidate → 404" || fail "unknown candidate"
page /candidates | grep -q 'role="combobox"' && ok "candidate filters rendered (skills autocomplete)" || fail "filters"

# the page of the CVs to handle, and its write routes: refused without session or from another site
# (these checks never reach the API: nothing is approved or deleted)
page /review | grep -q "À vérifier" && ok "page « À traiter » rendered" || fail "review page"
[ "$(code -X POST -H "Origin: $W" "$W/actions/documents/1/delete")" = 401 ] && ok "delete action without session → 401" \
    || fail "delete action without session"
[ "$(code -b "$JAR" -X POST "$W/actions/documents/1/delete")" = 403 ] && ok "delete action without Origin → 403 (CSRF)" \
    || fail "delete action CSRF"
[ "$(code -b "$JAR" -X POST -H 'Origin: https://evil.example' "$W/actions/documents/1/approve")" = 403 ] \
    && ok "approve action from another site → 403" || fail "approve action CSRF"

# secrets: never in what the browser receives (pages and the static JavaScript bundles)
leak=0
for p in / /candidates "/candidates/${first%% *}"; do
    page "$p" | grep -qF -e "$CV_API_KEY" -e "$DASHBOARD_PASSWORD" -e "$SESSION_SECRET" && leak=1
done
dc exec -T web grep -rqF -e "$CV_API_KEY" -e "$DASHBOARD_PASSWORD" -e "$SESSION_SECRET" /app/.next/static && leak=1
[ $leak = 0 ] && ok "no API key, password nor session secret in pages or static bundles" || fail "SECRET LEAK"

# --- logout: POST only, then the session is gone
curl -s -b "$JAR" -c "$JAR" -o /dev/null -X POST -H "Origin: $W" "$W/auth/logout"
[ "$(code -b "$JAR" "$W/")" = 307 ] && ok "logout ends the session" || fail "still logged in after logout"

echo
[ $status -eq 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit $status
