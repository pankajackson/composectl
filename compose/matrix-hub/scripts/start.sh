#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[[ -s .env && -s synapse/data/homeserver.yaml && -s element/config.json ]] || {
  echo "Run ./scripts/init.sh first and configure .env." >&2
  exit 1
}
docker compose up -d
