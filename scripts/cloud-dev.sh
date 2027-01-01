#!/usr/bin/env bash
# Runs the whole app on a fresh Linux machine (a Claude cloud session, a Codespace, any VM).
# It installs packages, starts a local Postgres, makes the tables and starts all three parts.
#
#   scripts/cloud-dev.sh           set up, then run until Ctrl+C (open http://localhost:5173)
#   scripts/cloud-dev.sh --setup   set up only
set -euo pipefail
cd "$(dirname "$0")/.."

export DATABASE_URL="${DATABASE_URL:-postgresql://postgres:mysecretpassword@localhost:5432/postgres}"
sudo=; [ "$(id -u)" = 0 ] || sudo=sudo

command -v psql >/dev/null || { $sudo apt-get update -q >/dev/null; $sudo apt-get install -y -q postgresql >/dev/null; }
if ! psql "$DATABASE_URL" -qc 'select 1' >/dev/null 2>&1; then
  $sudo service postgresql start >/dev/null
  for _ in $(seq 1 20); do pg_isready -q && break; sleep 0.5; done
  # A throwaway local database, with the password from packages/db/.env.example.
  (cd / && $sudo su postgres -c "psql -qc \"ALTER USER postgres PASSWORD 'mysecretpassword'\"")
fi

for dir in packages/db apps/backend apps/frontend; do
  [ -f "$dir/.env" ] || cp "$dir/.env.example" "$dir/.env"
done

if command -v yarn >/dev/null; then yarn=(yarn); else yarn=(npx -y yarn@1.22.21); fi
"${yarn[@]}" install --frozen-lockfile --silent
# db push, not migrate: the migrations never add the GUEST sign-in type that schema.prisma has,
# so guest login crashes on a database made from them.
(cd packages/db && npx prisma db push >/dev/null)
echo "Ready."
[ "${1:-}" = --setup ] && exit 0

trap 'kill 0' EXIT
(cd apps/backend && npm run dev) &
(cd apps/ws && npm run dev) &
(cd apps/frontend && npm run dev) &
wait
