#!/usr/bin/env bash
# Runs the whole app on a fresh Debian or Ubuntu machine (a Claude cloud session, a Codespace, a VM).
# Needs Node 18 or newer, and root or sudo.
# It installs packages, starts a local Postgres, makes the tables and starts all three parts.
#
#   scripts/cloud-dev.sh           set up, then run until Ctrl+C (open http://localhost:5173)
#   scripts/cloud-dev.sh --setup   set up only
#
# To use a database of your own, set DATABASE_URL in the shell or in packages/db/.env.
set -euo pipefail
cd "$(dirname "$0")/.."

sudo=; [ "$(id -u)" = 0 ] || sudo=sudo

if [ -z "${DATABASE_URL:-}" ] && [ -f packages/db/.env ]; then
  set -a; . packages/db/.env; set +a
fi
local_url=postgresql://chess_dev:chess_dev@localhost:5432/chess_dev
export DATABASE_URL="${DATABASE_URL:-$local_url}"
if [ "$DATABASE_URL" = "$local_url" ]; then
  # Our own user and database, so an existing Postgres and its passwords stay as they are.
  compgen -G '/usr/lib/postgresql/*/bin/postgres' >/dev/null || { $sudo apt-get update -q >/dev/null; $sudo apt-get install -y -q postgresql >/dev/null; }
  pg_isready -q || $sudo service postgresql start >/dev/null
  for _ in $(seq 1 20); do pg_isready -q && break; sleep 0.5; done
  admin() { (cd / && $sudo su postgres -c "psql -qAtc \"$1\""); }
  [ "$(admin "SELECT 1 FROM pg_roles WHERE rolname = 'chess_dev'")" = 1 ] ||
    admin "CREATE ROLE chess_dev LOGIN PASSWORD 'chess_dev'"
  [ "$(admin "SELECT 1 FROM pg_database WHERE datname = 'chess_dev'")" = 1 ] ||
    admin "CREATE DATABASE chess_dev OWNER chess_dev"
fi

[ -f packages/db/.env ] || echo "DATABASE_URL=\"$DATABASE_URL\"" > packages/db/.env
for dir in apps/backend apps/frontend; do
  [ -f "$dir/.env" ] || cp "$dir/.env.example" "$dir/.env"
done

if command -v yarn >/dev/null; then yarn=(yarn); else yarn=(npx -y yarn@1.22.21); fi
"${yarn[@]}" install --frozen-lockfile --silent
# db push, not migrate: 20240508152337_remove_facebook_login drops the GUEST sign-in type that
# schema.prisma still has, so guest login crashes on a database made from the migrations.
(cd packages/db && npx prisma db push >/dev/null)
echo "Ready."
[ "${1:-}" = --setup ] && exit 0

# Each part gets its own process group, so stopping them never touches the caller's processes.
set -m
trap 'kill -- $(jobs -p | sed s/^/-/) 2>/dev/null || true' EXIT
for app in backend ws frontend; do (cd "apps/$app" && exec npm run dev) </dev/null & done
wait
