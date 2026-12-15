#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [[ -z "${DATA_DIR:-}" && -f .env ]]; then
  DATA_DIR="$(sed -n 's/^DATA_DIR=//p' .env | tail -n 1)"
fi
data_dir="${DATA_DIR:-./data}"

if [[ $# -ne 1 || ! -d "$1" ]]; then
  echo "Usage: $0 backup/YYYYMMDD-HHMMSS" >&2
  exit 2
fi
backup="$(cd "$1" && pwd)"
[[ -s "$backup/postgres.dump" && -s "$backup/synapse-data.tar.gz" && -s "$backup/synapse-config.tar.gz" ]] || {
  echo "Backup must contain postgres.dump, synapse-config.tar.gz, and synapse-data.tar.gz." >&2
  exit 1
}

staging="$(mktemp -d)"
trap 'rm -rf -- "$staging"' EXIT
mkdir -p "$staging/config" "$staging/data"

tar -xzf "$backup/synapse-config.tar.gz" -C "$staging/config"
tar -xzf "$backup/synapse-data.tar.gz" -C "$staging/data"
[[ -s "$staging/config/synapse/homeserver.yaml" ]] || {
  echo "Synapse config archive is missing synapse/homeserver.yaml." >&2
  exit 1
}
[[ -d "$staging/data/synapse" ]] || {
  echo "Synapse data archive is missing the synapse directory." >&2
  exit 1
}

echo "This replaces the current Synapse config, data, and database from $backup."
read -r -p "Type RESTORE to continue: " answer
[[ "$answer" == RESTORE ]] || { echo "Restore cancelled."; exit 1; }

if [[ -n "$(docker compose ps -q synapse)" ]]; then
  docker compose stop synapse
fi
docker compose up -d --no-deps postgres
docker compose exec -T postgres sh -c \
  'pg_restore --clean --if-exists --exit-on-error --no-owner --role="$POSTGRES_USER" -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
  < "$backup/postgres.dump"

find config/synapse -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf -- {} +
cp -a "$staging/config/synapse/." config/synapse/
mkdir -p "$data_dir/synapse"
find "$data_dir/synapse" -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf -- {} +
cp -a "$staging/data/synapse/." "$data_dir/synapse/"
docker compose run --rm --no-deps --entrypoint bash init -c \
  'chown -R "$SYNAPSE_UID:$SYNAPSE_GID" /config /data'
docker compose up -d --force-recreate
echo "Restore complete. Check container health with: docker compose ps"
