#!/usr/bin/env python3

import hashlib
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

import yaml

CONFIG_PATH = Path("/app/model_config.yaml")
MODELS_DIR = Path("/app/models").resolve()
CUSTOM_NODES_DIR = Path("/app/custom_nodes").resolve()


def safe_child(root, relative):
    path = (root / relative).resolve()
    if path != root and root not in path.parents:
        raise ValueError(f"Path must stay inside {root}: {relative}")
    return path


def valid_name(name):
    if not name or name in (".", "..") or "/" in name or "\\" in name:
        raise ValueError(f"Invalid asset name: {name!r}")
    return name


def download_model(model):
    name = model.get("name", "unnamed model")
    url = model.get("url")
    relative_dir = model.get("path")
    filename = model.get("filename")
    if not url or not relative_dir:
        raise ValueError(f"Model {name!r} requires url and path")

    parsed = urllib.parse.urlparse(url)
    filename = filename or urllib.parse.unquote(Path(parsed.path).name)
    filename = valid_name(filename)
    destination = safe_child(MODELS_DIR, relative_dir) / filename
    destination.parent.mkdir(parents=True, exist_ok=True)

    expected = model.get("sha256")
    if destination.is_file():
        if not expected:
            print(f"Skipping existing model: {destination}", flush=True)
            return
        digest = hashlib.sha256()
        with destination.open("rb") as existing:
            for chunk in iter(lambda: existing.read(1024 * 1024), b""):
                digest.update(chunk)
        if digest.hexdigest().lower() == expected.lower():
            print(f"Skipping verified model: {destination}", flush=True)
            return

    headers = {}
    token = os.getenv("HUGGINGFACE_HUB_TOKEN")
    if token and parsed.hostname and parsed.hostname.endswith("huggingface.co"):
        headers["Authorization"] = f"Bearer {token}"

    partial = destination.with_name(destination.name + ".part")
    print(f"Downloading {name}: {url} -> {destination}", flush=True)
    request = urllib.request.Request(url, headers=headers)
    digest = hashlib.sha256()
    try:
        with urllib.request.urlopen(request, timeout=120) as response, partial.open("wb") as output:
            while chunk := response.read(1024 * 1024):
                output.write(chunk)
                digest.update(chunk)
        if expected and digest.hexdigest().lower() != expected.lower():
            raise ValueError(f"SHA-256 mismatch for {name}")
        partial.replace(destination)
    finally:
        partial.unlink(missing_ok=True)
    print(f"Downloaded: {destination}", flush=True)


def sync_custom_node(node):
    name = valid_name(node.get("name", ""))
    url = node.get("url")
    if not url:
        raise ValueError(f"Custom node {name!r} requires url")
    destination = safe_child(CUSTOM_NODES_DIR, name)
    CUSTOM_NODES_DIR.mkdir(parents=True, exist_ok=True)

    if (destination / ".git").is_dir():
        print(f"Updating custom node: {name}", flush=True)
        subprocess.run(["git", "-C", str(destination), "pull", "--ff-only"], check=True)
    elif destination.exists():
        raise ValueError(f"Custom node path exists but is not a git checkout: {destination}")
    else:
        print(f"Cloning custom node: {name}", flush=True)
        subprocess.run(["git", "clone", "--depth", "1", url, str(destination)], check=True)


def main():
    with CONFIG_PATH.open(encoding="utf-8") as file:
        config = yaml.safe_load(file) or {}

    models = config.get("models", [])
    nodes = config.get("custom_nodes", [])
    if not isinstance(models, list) or not isinstance(nodes, list):
        raise ValueError("models and custom_nodes must be YAML lists")

    print(f"Configured ComfyUI assets: {len(models)} models, {len(nodes)} custom nodes", flush=True)
    for model in models:
        download_model(model)
    for node in nodes:
        sync_custom_node(node)

    print("ComfyUI asset pull complete.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"\nERROR: {error}", file=sys.stderr)
        sys.exit(1)
