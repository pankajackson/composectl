#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ ! -f .env ]]; then
  cp .env.example .env
  echo "Created .env from .env.example. Edit it and run this script again." >&2
  exit 1
fi

# The official image drops privileges to UID/GID. Match the owner of this
# bind-mounted directory by default; this also works on NAS filesystems where
# Docker cannot chown the mount to the image's default 991:991.
mkdir -p synapse/data
if ! grep -qE '^SYNAPSE_UID=' .env; then
  printf '\nSYNAPSE_UID=%s\n' "$(stat -c '%u' synapse/data)" >> .env
fi
if ! grep -qE '^SYNAPSE_GID=' .env; then
  printf 'SYNAPSE_GID=%s\n' "$(stat -c '%g' synapse/data)" >> .env
fi

set -a
# shellcheck disable=SC1091
source .env
set +a

for name in MATRIX_SERVER_NAME SYNAPSE_PUBLIC_BASEURL ELEMENT_WEB_URL POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD SYNAPSE_DB_PASSWORD SYNAPSE_HOST_PORT ELEMENT_HOST_PORT TZ SYNAPSE_UID SYNAPSE_GID; do
  if [[ -z "${!name:-}" ]]; then
    echo "Required .env value is empty: $name" >&2
    exit 1
  fi
done
[[ "$SYNAPSE_UID" =~ ^[0-9]+$ && "$SYNAPSE_GID" =~ ^[0-9]+$ ]] || {
  echo "SYNAPSE_UID and SYNAPSE_GID must be numeric IDs." >&2
  exit 1
}
if [[ "$POSTGRES_PASSWORD" != "$SYNAPSE_DB_PASSWORD" ]]; then
  echo "POSTGRES_PASSWORD and SYNAPSE_DB_PASSWORD must match for this single-role setup." >&2
  exit 1
fi
if [[ "$POSTGRES_PASSWORD" == "replace-with-a-long-random-password" ]]; then
  echo "Change the example database password in .env before continuing." >&2
  exit 1
fi

mkdir -p synapse/data backups
chmod 750 synapse/data
chmod 700 backups

if [[ ! -e synapse/data/homeserver.yaml ]]; then
  echo "Generating initial Synapse configuration for $MATRIX_SERVER_NAME..."
  touch synapse/data/.matrix-hub-init-pending
  docker compose run --rm --no-deps synapse generate
fi

if [[ ! -s synapse/data/homeserver.yaml ]]; then
  echo "Synapse did not create synapse/data/homeserver.yaml." >&2
  exit 1
fi

if [[ -e synapse/data/.matrix-hub-init-pending ]]; then
  docker compose run --rm --no-deps --entrypoint python synapse /opt/matrix/configure_synapse.py
  rm synapse/data/.matrix-hub-init-pending
else
  echo "Existing Synapse configuration found; leaving it unchanged."
fi

python3 - "$ROOT" "$MATRIX_SERVER_NAME" "$SYNAPSE_PUBLIC_BASEURL" <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
server_name, homeserver_url = sys.argv[2:]
template = (root / "element/config.json.template").read_text()
rendered = template.replace("__MATRIX_SERVER_NAME__", server_name)
rendered = rendered.replace("__SYNAPSE_PUBLIC_BASEURL__", homeserver_url)
json.loads(rendered)
(root / "element/config.json").write_text(rendered)
PY
chmod 640 synapse/data/homeserver.yaml element/config.json

echo "Initialization is ready. Generated Synapse configuration and secrets are ignored by Git."
echo "Review synapse/data/homeserver.yaml, then start with: ./scripts/start.sh"
