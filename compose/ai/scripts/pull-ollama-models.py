
#!/usr/bin/env python3

import json
import os
import sys
import urllib.request

import yaml

CONFIG_PATH = "/app/config.yaml"
OLLAMA_HOST = os.getenv("OLLAMA_HOST", "http://ollama:11434")

PROVIDERS = ("ollama/", "ollama_chat/")


def discover_models():
    with open(CONFIG_PATH, encoding="utf-8") as file:
        config = yaml.safe_load(file)

    models = set()

    for entry in config.get("model_list", []):
        model = entry.get("litellm_params", {}).get("model", "")

        for provider in PROVIDERS:
            if model.startswith(provider):
                models.add(model.removeprefix(provider))
                break

    return sorted(models)


def pull_model(model):
    print(f"\n>>> Pulling model: {model}", flush=True)

    payload = json.dumps({
        "name": model,
        "stream": True,
    }).encode()

    request = urllib.request.Request(
        f"{OLLAMA_HOST}/api/pull",
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )

    with urllib.request.urlopen(request, timeout=3600) as response:
        for line in response:
            if not line.strip():
                continue

            result = json.loads(line)

            if "error" in result:
                raise RuntimeError(result["error"])

            status = result.get("status", "")
            print(f"  {status}", flush=True)

    print(f">>> Completed: {model}", flush=True)


def main():
    models = discover_models()

    print(f"Discovered {len(models)} Ollama models:")
    for model in models:
        print(f"  - {model}")

    if not models:
        print("No Ollama models found.")
        return

    for model in models:
        pull_model(model)

    print("\nAll Ollama models downloaded successfully!")


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"\nERROR: {error}", file=sys.stderr)
        sys.exit(1)
