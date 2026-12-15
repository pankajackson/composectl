#!/usr/bin/env bash
set -Eeuo pipefail

if [[ "$POSTGRES_PASSWORD" != "$SYNAPSE_DB_PASSWORD" ]]; then
  echo "POSTGRES_PASSWORD and SYNAPSE_DB_PASSWORD must match for this single-role setup." >&2
  exit 1
fi
if [[ "$POSTGRES_PASSWORD" == "replace-with-a-long-random-password" ]]; then
  echo "Set a real database password in .env before starting the stack." >&2
  exit 1
fi

mkdir -p /config /data

data_owner="$(stat -c '%u:%g' /data)"
target_data_owner="${SYNAPSE_DATA_OWNER:-$SYNAPSE_UID:$SYNAPSE_GID}"
if [[ "$data_owner" != "$target_data_owner" ]]; then
  echo "Setting ownership on Synapse data directory to $target_data_owner..."
  if ! chown -R "$target_data_owner" /data; then
    echo "Could not set ownership on /data. Check DATA_DIR/synapse permissions and use a filesystem that supports chown." >&2
    exit 1
  fi
fi

if [[ ! -e /config/homeserver.yaml ]]; then
  if [[ -s /postgres-state/PG_VERSION ]]; then
    echo "PostgreSQL data already exists but /config/homeserver.yaml is missing." >&2
    echo "Refusing to generate a new signing key over an existing Matrix database." >&2
    echo "Restore config/synapse from a backup before starting this stack." >&2
    exit 1
  fi
  echo "Generating initial Synapse configuration for $MATRIX_SERVER_NAME..."
  touch /config/.matrix-hub-init-pending
  env UID="$SYNAPSE_UID" GID="$SYNAPSE_GID" /start.py generate
fi

if [[ ! -s /config/homeserver.yaml ]]; then
  echo "Synapse did not create /config/homeserver.yaml." >&2
  exit 1
fi

python - <<'PY'
import os
from pathlib import Path

import yaml


config_path = Path("/config/homeserver.yaml")
pending_path = Path("/config/.matrix-hub-init-pending")
with config_path.open(encoding="utf-8") as source:
    config = yaml.safe_load(source)

expected_server_name = os.environ["MATRIX_SERVER_NAME"]
actual_server_name = config.get("server_name")
if actual_server_name != expected_server_name:
    raise SystemExit(
        f"Configured server_name is {actual_server_name!r}, but .env has "
        f"{expected_server_name!r}. Restore the original MATRIX_SERVER_NAME."
    )

signing_key_path = Path(config["signing_key_path"])
if not signing_key_path.is_absolute():
    signing_key_path = Path("/config") / signing_key_path
if not signing_key_path.is_file():
    raise SystemExit(
        f"Synapse signing key is missing at {signing_key_path}. "
        "Restore config/synapse from a matching backup."
    )

if pending_path.exists():
    config["public_baseurl"] = os.environ["SYNAPSE_PUBLIC_BASEURL"]
    config["enable_registration"] = False
    config["enable_registration_without_verification"] = False
    config["allow_guest_access"] = False
    config["enable_3pid_lookup"] = False
    config["federation_domain_whitelist"] = []
    for listener in config.get("listeners", []):
        if listener.get("port") == 8008:
            listener["x_forwarded"] = True

    config["database"] = {
        "name": "psycopg2",
        "args": {
            "user": os.environ["POSTGRES_USER"],
            "password": os.environ["SYNAPSE_DB_PASSWORD"],
            "database": os.environ["POSTGRES_DB"],
            "host": "postgres",
            "port": 5432,
            "cp_min": 5,
            "cp_max": 10,
        },
    }
    with config_path.open("w", encoding="utf-8") as destination:
        yaml.safe_dump(config, destination, sort_keys=False)
    pending_path.unlink()
else:
    print("Existing Synapse configuration found; leaving it unchanged.")
PY

echo "Element Web will be available at ${ELEMENT_WEB_URL}"
echo "Initialization completed."
