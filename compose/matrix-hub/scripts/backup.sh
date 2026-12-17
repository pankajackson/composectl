#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [[ -z "${DATA_DIR:-}" && -f .env ]]; then
  DATA_DIR="$(sed -n 's/^DATA_DIR=//p' .env | tail -n 1)"
fi
data_dir="${DATA_DIR:-./data}"

stamp="$(date +%Y%m%d-%H%M%S)"
destination="backup/$stamp"
mkdir -m 700 "$destination"
was_running=0
if docker compose ps --status running --services | grep -qx synapse; then
  was_running=1
  docker compose stop synapse
fi
restart_synapse() {
  if [[ "$was_running" == 1 ]]; then docker compose start synapse >/dev/null; fi
}
trap restart_synapse EXIT

docker compose exec -T postgres sh -c \
  'pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > "$destination/postgres.dump"
tar -czf "$destination/synapse-config.tar.gz" -C config synapse
tar -czf "$destination/synapse-data.tar.gz" -C "$data_dir" synapse
printf 'Backup written to %s\n' "$destination"
