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

if [[ ! -e /config/homeserver.yaml ]]; then
  if [[ -s /postgres-state/PG_VERSION ]]; then
    echo "PostgreSQL already has data but /config/homeserver.yaml is missing." >&2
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
import json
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

template_path = Path("/opt/matrix/element/config.json.template")
element_config_path = Path("/opt/matrix/element/config.json")
template = template_path.read_text(encoding="utf-8")
rendered = template.replace("__MATRIX_SERVER_NAME__", expected_server_name)
rendered = rendered.replace(
    "__SYNAPSE_PUBLIC_BASEURL__", os.environ["SYNAPSE_PUBLIC_BASEURL"]
)
json.loads(rendered)
element_config_path.write_text(rendered, encoding="utf-8")
print(f"Element Web will be available at {os.environ['ELEMENT_WEB_URL']}")
PY

echo "Initialization completed."
