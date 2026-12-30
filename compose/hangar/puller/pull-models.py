#!/usr/bin/env python3

import os
import subprocess
import sys
from pathlib import Path

import yaml


CONFIG_PATH = Path("/app/model_config.yaml")


def load_models():
    with CONFIG_PATH.open(encoding="utf-8") as stream:
        config = yaml.safe_load(stream) or {}

    models = config.get("models", [])
    if not isinstance(models, list):
        raise ValueError("models must be a YAML list")

    for model in models:
        if not isinstance(model, dict):
            raise ValueError("each models entry must be a YAML object")
        if not model.get("repo"):
            raise ValueError(f"Model {model.get('name', '<unnamed>')!r} requires repo")
        files = model.get("files", [])
        if not isinstance(files, list) or not files:
            label = model.get("name", model["repo"])
            raise ValueError(f"Model {label!r} requires a non-empty files list")
        if any(not isinstance(file, str) or not file.strip() for file in files):
            raise ValueError(f"Model {model.get('name', model['repo'])!r} has an invalid file entry")

    return models


def pull_model(model):
    label = model.get("name", model["repo"])
    command = ["hangar", "pull", model["repo"], "--server-only"]
    for file in model["files"]:
        command.extend(["--include", file])

    print(f"\n>>> Pulling {label} ({model['repo']}) into Hangar", flush=True)
    subprocess.run(command, check=True)
    print(f">>> Completed: {label}", flush=True)


def main():
    if not os.getenv("HANGAR_CLI_TOKEN"):
        raise ValueError("Set HANGAR_CLI_TOKEN to a Hangar token with write access")
    if not os.getenv("HANGAR_CLI_URL"):
        raise ValueError("Set HANGAR_CLI_URL to the Hangar instance URL")

    models = load_models()
    print(f"Configured Hangar pulls: {len(models)}", flush=True)
    for model in models:
        pull_model(model)
    print("\nAll configured models are in Hangar.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"\nERROR: {error}", file=sys.stderr)
        sys.exit(1)
