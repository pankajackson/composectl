import os
import subprocess
import sys
import yaml

CONFIG_FILE = "/app/model_config.yaml"

HANGAR_URL = os.environ["HANGAR_URL"]
HANGAR_TOKEN = os.environ["HANGAR_TOKEN"]


def run(command):
    print(f"\n>>> {' '.join(command[:-1])} [model]", flush=True)

    subprocess.run(
        command,
        check=True,
        env=os.environ.copy(),
    )


def main():
    with open(CONFIG_FILE, encoding="utf-8") as file:
        config = yaml.safe_load(file)

    defaults = config.get("defaults", {})
    models = config.get("models", [])

    if not models:
        print("No models configured.")
        return

    # Ollama must have started and generated its persistent key.
    key_path = "/root/.ollama/id_ed25519"
    public_key_path = key_path + ".pub"

    if not os.path.exists(key_path) or not os.path.exists(public_key_path):
        raise RuntimeError(
            "Ollama key not found. Check the shared persistent volume."
        )

    # Register this Ollama installation's key with Hangar.
    if defaults.get("auto_register_key", True):
        run([
            "hangar",
            "ollama",
            "key",
            "register",
            "--url", HANGAR_URL,
            "--token", HANGAR_TOKEN,
        ])

    # Install enabled models.
    for model in models:
        if not model.get("enabled", True):
            continue

        repo = model["repo"]
        quant = model["quant"]
        model_id = f"{repo}:{quant}"

        command = [
            "hangar",
            "ollama",
            "install",
            model_id,
            "--url", HANGAR_URL,
            "--token", HANGAR_TOKEN,
            "--yes",
        ]

        if defaults.get("pull_from_upstream", False):
            command.append("--pull")

        print(f"\nInstalling {model_id}", flush=True)

        try:
            run(command)
            print(f"Successfully installed {model_id}", flush=True)
        except subprocess.CalledProcessError as error:
            print(
                f"Failed to install {model_id}: exit code {error.returncode}",
                file=sys.stderr,
                flush=True,
            )
            raise

    print("\nAll configured Ollama models processed.", flush=True)


if __name__ == "__main__":
    main()
