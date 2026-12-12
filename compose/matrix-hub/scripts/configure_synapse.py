#!/usr/bin/env python3
"""Configure the generated Synapse file using PyYAML from the Synapse image."""

import os
from pathlib import Path

import yaml


config_path = Path("/data/homeserver.yaml")
with config_path.open(encoding="utf-8") as source:
    config = yaml.safe_load(source)

expected_server_name = os.environ["SYNAPSE_SERVER_NAME"]
actual_server_name = config.get("server_name")
if actual_server_name != expected_server_name:
    raise SystemExit(
        "Refusing to change initialized server_name "
        f"{actual_server_name!r} to {expected_server_name!r}; "
        "restore the original .env value."
    )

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
