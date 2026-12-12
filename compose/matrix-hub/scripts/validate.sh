#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
set -a
source .env
set +a

echo "Checking Compose configuration..."
docker compose config --quiet
echo "Checking container health..."
docker compose ps
for service in postgres synapse synapse-gateway element; do
  id="$(docker compose ps -q "$service")"
  state="missing"
  if [[ -n "$id" ]]; then
    state="$(docker inspect --format '{{.State.Health.Status}}' "$id")"
  fi
  [[ "$state" == healthy ]] || { echo "$service health is '$state'" >&2; exit 1; }
done

echo "Checking PostgreSQL connectivity..."
docker compose exec -T postgres pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"
echo "Checking Synapse health..."
curl --fail --silent --show-error "${SYNAPSE_PUBLIC_BASEURL%/}/health" >/dev/null
echo "Checking Matrix client versions..."
curl --fail --silent --show-error "${SYNAPSE_PUBLIC_BASEURL%/}/_matrix/client/versions" | python3 -c 'import json,sys; data=json.load(sys.stdin); assert data.get("versions"), data; print("Matrix versions:", ", ".join(data["versions"]))'
echo "Checking Element Web..."
curl --fail --silent --show-error --head "$ELEMENT_WEB_URL" >/dev/null
echo "All validation checks passed."
