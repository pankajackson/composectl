#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
set -a
source .env
set +a

if [[ $# -ne 1 || ! -d "$1" ]]; then
  echo "Usage: $0 backups/YYYYMMDD-HHMMSS" >&2
  exit 2
fi
backup="$(cd "$1" && pwd)"
[[ -s "$backup/postgres.dump" && -s "$backup/synapse-data.tar.gz" ]] || {
  echo "Backup directory must contain postgres.dump and synapse-data.tar.gz." >&2
  exit 1
}
echo "This replaces the current Synapse configuration/media and restores the database from $backup."
read -r -p "Type RESTORE to continue: " answer
[[ "$answer" == RESTORE ]] || { echo "Restore cancelled."; exit 1; }

docker compose stop synapse
docker compose exec -T postgres pg_restore --clean --if-exists --exit-on-error \
  --no-owner --role="$POSTGRES_USER" -U "$POSTGRES_USER" -d "$POSTGRES_DB" < "$backup/postgres.dump"
find synapse/data -mindepth 1 -maxdepth 1 ! -name .gitkeep -exec rm -rf -- {} +
tar -xzf "$backup/synapse-data.tar.gz" -C synapse
docker compose run --rm --no-deps --entrypoint chown synapse -R \
  "$SYNAPSE_UID:$SYNAPSE_GID" /data
docker compose start synapse
echo "Restore complete. Check ./scripts/status.sh and ./scripts/validate.sh."
