# Environment selection shared by the scripts (ADR-035). Source it from the repository root:
#   CV_ENV=prod (default) → .env       Compose project "cv-parser"       ports 3000 / 8000 / 5678, ./data
#   CV_ENV=test           → .env.test  Compose project "cv-parser-test"  ports 3001 / 8001 / 5679, ./data-test
# Defines: ENV_FILE, every variable of that file, dc() = docker compose on that environment, require_test_env.
CV_ENV="${CV_ENV:-prod}"
case "$CV_ENV" in
    prod) ENV_FILE=.env ;;
    test) ENV_FILE=.env.test ;;
    *) echo "CV_ENV must be 'prod' or 'test' (got '$CV_ENV')" >&2; exit 2 ;;
esac
if [ ! -f "$ENV_FILE" ]; then
    echo "$ENV_FILE not found${CV_ENV:+ }$( [ "$CV_ENV" = test ] && echo '(create it: scripts/test_env.sh init)')" >&2; exit 2
fi
_requested_env="$CV_ENV"
set -a; . "./$ENV_FILE"; set +a
if [ "${CV_ENV:-}" != "$_requested_env" ]; then   # the file declares which environment it describes
    echo "$ENV_FILE declares CV_ENV=${CV_ENV:-<unset>}, expected $_requested_env" >&2; exit 2
fi
DATA_DIR="${DATA_DIR:-./data}"

dc() { docker compose --env-file "$ENV_FILE" "$@"; }

# Scripts that inject test CVs or delete documents must never touch the production data.
require_test_env() {
    if [ "$CV_ENV" != test ]; then
        echo "REFUSED on '$CV_ENV': this script injects test CVs and deletes documents." >&2
        echo "Run it on the test environment:  CV_ENV=test $0 $*" >&2
        exit 3
    fi
}
