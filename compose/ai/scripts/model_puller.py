#!/usr/bin/env python3
"""Discover and download the Ollama and ComfyUI models configured for this stack."""

import hashlib
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

import yaml


class ModelPuller:
    PROVIDERS = ("ollama/", "ollama_chat/")

    def __init__(self):
        self.litellm_config = Path(os.getenv("LITELLM_CONFIG", "/app/config/litellm/config.yaml"))
        self.comfyui_config = Path(os.getenv("COMFYUI_CONFIG", "/app/config/comfyui/model_config.yaml"))
        self.comfyui_models_dir = Path(os.getenv("COMFYUI_MODELS_DIR", "/comfyui/models")).resolve()
        self.ollama_host = os.getenv("OLLAMA_HOST", "http://ollama:11434").rstrip("/")
        self.hangar_url = os.getenv("HANGAR_URL", "http://hangar.lxa.com").rstrip("/")
        self.hangar_token = os.getenv("HANGAR_TOKEN", "")
        self.huggingface_token = os.getenv("HUGGINGFACE_HUB_TOKEN", "")
        self.hangar_host = urllib.parse.urlparse(self.hangar_url).netloc.lower()
        self.results = []

    @staticmethod
    def _load_yaml(path):
        with path.open(encoding="utf-8") as file:
            return yaml.safe_load(file) or {}

    def discover_ollama_models(self):
        """Return Ollama models grouped by source, retaining Hangar repo metadata."""
        config = self._load_yaml(self.litellm_config)
        result = {"ollama": [], "hangar": []}
        seen = set()

        for entry in config.get("model_list", []):
            model = entry.get("litellm_params", {}).get("model", "")
            provider = next((item for item in self.PROVIDERS if model.startswith(item)), None)
            if provider is None:
                continue
            reference = model[len(provider):]
            first, separator, remainder = reference.partition("/")
            if separator and first.lower() == self.hangar_host:
                repo, colon, quant = remainder.rpartition(":")
                if not repo or not colon or not quant:
                    raise ValueError(f"Hangar model must be host/repo:quant: {model!r}")
                item = {"repo": repo, "quant": quant, "enabled": True}
                key = ("hangar", repo, quant)
                bucket = "hangar"
            else:
                item = {"name": reference}
                key = ("ollama", reference)
                bucket = "ollama"
            if key not in seen:
                seen.add(key)
                result[bucket].append(item)

        return result

    def discover_comfyui_models(self):
        """Return configured ComfyUI assets grouped by URL host/source."""
        config = self._load_yaml(self.comfyui_config)
        result = {"huggingface": [], "hangar": []}
        models = config.get("models", [])
        if not isinstance(models, list):
            raise ValueError("ComfyUI models must be a YAML list")
        for model in models:
            url = model.get("url", "")
            host = urllib.parse.urlparse(url).netloc.lower()
            source = "hangar" if host == self.hangar_host else "huggingface"
            result[source].append(model)
        return result

    def _run_hangar(self, arguments):
        if not self.hangar_token:
            raise RuntimeError("HANGAR_TOKEN is required to install Hangar models")
        command = ["hangar", *arguments, "--url", self.hangar_url, "--token", self.hangar_token]
        print(">>> " + " ".join(command[:-1]) + " [token]", flush=True)
        subprocess.run(command, check=True, env=os.environ.copy())

    def _run_model(self, provider, source, model, operation):
        label = f"{provider}/{source}: {model}"
        try:
            status = operation() or "DOWNLOADED"
        except Exception as error:
            self.results.append({"label": label, "status": "FAILED", "detail": str(error)})
            print(f"FAILED {label}: {error}", file=sys.stderr, flush=True)
        else:
            self.results.append({"label": label, "status": status, "detail": ""})

    def download_ollama_models(self, plan=None):
        """Download normal Ollama library models and install Hangar models."""
        plan = plan or self.discover_ollama_models()
        print("OLLAMA model plan:")
        print("  ollama library:", ", ".join(item["name"] for item in plan["ollama"]) or "none")
        print("  hangar:", ", ".join(f'{item["repo"]}:{item["quant"]}' for item in plan["hangar"]) or "none")

        for item in plan["ollama"]:
            model = item["name"]
            self._run_model("ollama", "library", model, lambda model=model: self._pull_ollama(model))

        registration_error = None
        if plan["hangar"]:
            try:
                self._register_ollama_key()
            except Exception as error:
                registration_error = error
                print(f"Hangar Ollama key registration failed: {error}", file=sys.stderr, flush=True)
        for item in plan["hangar"]:
            if item.get("enabled", True):
                model_id = f'{item["repo"]}:{item["quant"]}'
                if registration_error is not None:
                    label = f"ollama/hangar: {model_id}"
                    detail = f"key registration failed: {registration_error}"
                    self.results.append({"label": label, "status": "FAILED", "detail": detail})
                    print(f"FAILED {label}: {detail}", file=sys.stderr, flush=True)
                else:
                    self._run_model(
                        "ollama", "hangar", model_id,
                        lambda model_id=model_id: self._install_hangar_ollama_model(model_id),
                    )

    def _ollama_model_exists(self, model, aliases=()):
        request = urllib.request.Request(f"{self.ollama_host}/api/tags")
        with urllib.request.urlopen(request, timeout=30) as response:
            models = json.load(response).get("models", [])
        expected = {name.lower() for name in (model, *aliases)}
        return any(
            str(name).lower() in expected
            for item in models
            for name in (item.get("name"), item.get("model"))
            if name
        )

    def _install_hangar_ollama_model(self, model_id):
        host_model_id = f"{self.hangar_host}/{model_id}"
        if self._ollama_model_exists(model_id, aliases=(host_model_id,)):
            print(f"Ollama model already exists: {model_id}", flush=True)
            return "EXIST"
        self._run_hangar(["ollama", "install", model_id, "--yes", "--pull"])
        return "DOWNLOADED"

    def _pull_ollama(self, model):
        if self._ollama_model_exists(model):
            print(f"Ollama model already exists: {model}", flush=True)
            return "EXIST"
        print(f"\n>>> Pulling Ollama model: {model}", flush=True)
        payload = json.dumps({"name": model, "stream": True}).encode()
        request = urllib.request.Request(
            f"{self.ollama_host}/api/pull", data=payload,
            headers={"Content-Type": "application/json"}, method="POST",
        )
        with urllib.request.urlopen(request, timeout=3600) as response:
            for line in response:
                if line.strip():
                    result = json.loads(line)
                    if "error" in result:
                        raise RuntimeError(result["error"])
                    print("  " + result.get("status", ""), flush=True)
        print(f">>> Completed: {model}", flush=True)
        return "DOWNLOADED"

    def _register_ollama_key(self):
        key_path = Path("/root/.ollama/id_ed25519")
        if not key_path.is_file() or not Path(str(key_path) + ".pub").is_file():
            raise RuntimeError("Ollama key not found. Check the shared persistent volume.")
        self._run_hangar(["ollama", "key", "register"])

    @staticmethod
    def _safe_child(root, relative):
        path = (root / relative).resolve()
        if path != root and root not in path.parents:
            raise ValueError(f"Path must stay inside {root}: {relative}")
        return path

    @staticmethod
    def _valid_filename(name):
        if not name or name in (".", "..") or "/" in name or "\\" in name:
            raise ValueError(f"Invalid asset filename: {name!r}")
        return name

    @staticmethod
    def _looks_like_html(data):
        sample = data.lstrip(b"\xef\xbb\xbf \t\r\n").lower()
        return sample.startswith((b"<!doctype html", b"<html"))

    def _download_comfyui_asset(self, model):
        name, url, relative_dir = model.get("name", "unnamed model"), model.get("url"), model.get("path")
        if not url or not relative_dir:
            raise ValueError(f"Model {name!r} requires url and path")
        parsed = urllib.parse.urlparse(url)
        filename = self._valid_filename(model.get("filename") or urllib.parse.unquote(Path(parsed.path).name))
        destination = self._safe_child(self.comfyui_models_dir, relative_dir) / filename
        destination.parent.mkdir(parents=True, exist_ok=True)
        expected = model.get("sha256")
        if destination.is_file():
            if not expected:
                with destination.open("rb") as existing:
                    invalid_html = self._looks_like_html(existing.read(1024))
                if invalid_html:
                    print(f"Existing file is HTML; checking source again: {destination}", flush=True)
                else:
                    print(f"Skipping existing model: {destination}", flush=True)
                    return "EXIST"
            else:
                digest = hashlib.sha256()
                with destination.open("rb") as existing:
                    for chunk in iter(lambda: existing.read(1024 * 1024), b""):
                        digest.update(chunk)
                if digest.hexdigest().lower() == expected.lower():
                    print(f"Skipping verified model: {destination}", flush=True)
                    return "EXIST"

        headers = {}
        if parsed.netloc.lower() == self.hangar_host and self.hangar_token:
            headers["Authorization"] = f"Bearer {self.hangar_token}"
        elif parsed.hostname and parsed.hostname.endswith("huggingface.co") and self.huggingface_token:
            headers["Authorization"] = f"Bearer {self.huggingface_token}"

        partial = destination.with_name(destination.name + ".part")
        print(f"Downloading {name}: {url} -> {destination}", flush=True)
        digest = hashlib.sha256()
        try:
            request = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(request, timeout=120) as response, partial.open("wb") as output:
                content_type = response.headers.get_content_type().lower()
                first_chunk = response.read(1024 * 1024)
                if content_type in ("text/html", "application/xhtml+xml") or self._looks_like_html(first_chunk):
                    raise ValueError(
                        f"{name} URL returned {content_type}; the server returned a web page "
                        "instead of model data. Use that source's direct file download URL "
                        "(often /resolve/ rather than /blob/)."
                    )
                if first_chunk:
                    output.write(first_chunk)
                    digest.update(first_chunk)
                while chunk := response.read(1024 * 1024):
                    output.write(chunk)
                    digest.update(chunk)
            if expected and digest.hexdigest().lower() != expected.lower():
                raise ValueError(f"SHA-256 mismatch for {name}")
            partial.replace(destination)
        finally:
            partial.unlink(missing_ok=True)
        print(f"Downloaded: {destination}", flush=True)
        return "DOWNLOADED"

    def download_comfyui_models(self, plan=None):
        """Download ComfyUI assets from Hugging Face or Hangar."""
        plan = plan or self.discover_comfyui_models()
        print(f"COMFYUI model plan: {len(plan['huggingface'])} Hugging Face, {len(plan['hangar'])} Hangar")
        for source in ("huggingface", "hangar"):
            for model in plan[source]:
                name = model.get("name", model.get("filename", "unnamed model"))
                self._run_model("comfyui", source, name, lambda model=model: self._download_comfyui_asset(model))

    def print_summary(self):
        print("\nModel pull summary:")
        if not self.results:
            print("  No models were planned.")
            return
        for result in self.results:
            suffix = f' - {result["detail"]}' if result["detail"] else ""
            print(f'  - {result["label"]} [{result["status"]}]{suffix}')
        succeeded = sum(result["status"] != "FAILED" for result in self.results)
        failed = len(self.results) - succeeded
        print(f"Completed: {succeeded} succeeded, {failed} failed.")


def main():
    puller = ModelPuller()
    ollama_plan = puller.discover_ollama_models()
    comfyui_plan = puller.discover_comfyui_models()
    print("Planned models:")
    for source, models in ollama_plan.items():
        names = [
            item["name"] if "name" in item else f'{item["repo"]}:{item["quant"]}'
            for item in models
        ]
        print(f"  ollama/{source}: {', '.join(names) or 'none'}")
    for source, models in comfyui_plan.items():
        names = [item.get("name", item.get("filename", "unnamed model")) for item in models]
        print(f"  comfyui/{source}: {', '.join(names) or 'none'}")

    puller.download_ollama_models(ollama_plan)
    puller.download_comfyui_models(comfyui_plan)
    puller.print_summary()
    return any(result["status"] == "FAILED" for result in puller.results)


if __name__ == "__main__":
    try:
        failed = main()
        sys.exit(1 if failed else 0)
    except Exception as error:
        print(f"\nERROR: {error}", file=sys.stderr)
        sys.exit(1)
