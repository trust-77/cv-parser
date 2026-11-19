# Shared by the scripts: loads .env and defines dc() = docker compose on the stack. Source it from the
# repository root. A single environment (ADR-037): tests that add data ask first, scripts/reset.sh empties it.
if [ ! -f .env ]; then echo ".env not found (cp .env.example .env, then set every value)" >&2; exit 2; fi
set -a; . ./.env; set +a

dc() { docker compose "$@"; }

# Scripts that add the fictitious test CVs to the dashboard ask before doing it (or take --yes).
confirm_test_data() {
    case " $* " in *" --yes "*) return 0 ;; esac
    echo "This adds the fictitious test CVs to the dashboard (remove them later with scripts/reset.sh)."
    read -r -p "Continue? [y/N] " answer
    [ "$answer" = y ] || [ "$answer" = Y ] || { echo "cancelled"; exit 1; }
}
