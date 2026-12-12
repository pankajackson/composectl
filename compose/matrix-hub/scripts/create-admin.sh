#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
username="${1:-}"
if [[ -z "$username" ]]; then
  read -r -p "Admin username: " username
fi
[[ "$username" =~ ^[A-Za-z0-9._=-]+$ ]] || { echo "Invalid username." >&2; exit 1; }
docker compose exec synapse register_new_matrix_user \
  -c /data/homeserver.yaml --admin --user "$username" http://localhost:8008
