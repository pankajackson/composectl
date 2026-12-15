#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ $# -ne 1 || ! -d "$1" ]]; then
  echo "Usage: $0 backup/YYYYMMDD-HHMMSS" >&2
  exit 2
fi
backup="$(cd "$1" && pwd)"
[[ -s "$backup/postgres.dump" && -s "$backup/synapse-data.tar.gz" ]] || {
  echo "Backup is missing postgres.dump or synapse-data.tar.gz." >&2
  exit 1
}

staging="$(mktemp -d)"
trap 'rm -rf -- "$staging"' EXIT
mkdir -p "$staging/config" "$staging/data"

if [[ -s "$backup/synapse-config.tar.gz" ]]; then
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
else
  # Older backups stored config, keys, and media together below data/.
  mkdir "$staging/legacy"
  tar -xzf "$backup/synapse-data.tar.gz" -C "$staging/legacy"
  [[ -s "$staging/legacy/data/homeserver.yaml" ]] || {
    echo "Legacy Synapse archive is missing data/homeserver.yaml." >&2
    exit 1
  }
  mkdir -p "$staging/config/synapse" "$staging/data/synapse"
  cp -a "$staging/legacy/data/." "$staging/data/synapse/"
  cp -a "$staging/legacy/data/homeserver.yaml" "$staging/config/synapse/"
fi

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
find data/synapse -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf -- {} +
cp -a "$staging/data/synapse/." data/synapse/
docker compose run --rm --no-deps --entrypoint bash init -c \
  'chown -R "$SYNAPSE_UID:$SYNAPSE_GID" /config /data'
docker compose up -d --force-recreate
echo "Restore complete. Check container health with: docker compose ps"
