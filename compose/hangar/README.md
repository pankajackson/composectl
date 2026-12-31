# Hangar

Hangar is the model and dataset hub in this Compose stack. It keeps models on local storage and exposes a Hugging Face Hub compatible API for clients such as `huggingface_hub`, `transformers`, ComfyUI and the `hf` CLI.

## This deployment

- Web UI and Hub API: <http://localhost:7863/>
- Container port: `8080`; host port: `7863`
- Persistent state, SQLite database, generated secrets and filesystem blobs: `/opt/storage/hangar`
- Configuration: [`.env`](.env), with a shareable template in [`.env.example`](.env.example)

The default single-container setup uses SQLite and local filesystem storage. Keep `/opt/storage/hangar` backed up. If using S3 for blobs, back up the SQLite metadata and `secrets.yaml` as well; the bucket alone cannot restore an instance.

## Pull a model list into the Arsenal

The optional `hangar-model-puller` service reads [`model_config.yaml`](model_config.yaml) and pulls only the listed files into Hangar. It uses the Hangar CLI and needs a Hangar token with **write** access, because each pull creates or updates an Arsenal repo.

Create a token in Hangar under **Settings → Tokens**, then set `HANGAR_CLI_TOKEN` in the local `.env`. The default `HANGAR_CLI_URL=http://hangar:8080` uses the Hangar service on the shared Docker network. You can set it to another reachable instance URL in `.env`.

The puller starts automatically after Hangar is healthy whenever you run `docker compose up`. It exits after processing the manifest; running Compose up again runs it again and lets Hangar resolve any already-present files.

```bash
docker compose up -d
```

Add entries to `model_config.yaml` to pull more repos or files. The puller runs each repo pull with `--server-only`, so the files stay in Hangar and are not downloaded to the machine running the CLI.

## Install the CLI

The `hangar` binary is both the server and the client. For a Linux x86-64 machine, download a release archive, verify its checksum, and install it on your `PATH`:

```bash
VERSION=1.2.3
curl -LO "https://github.com/hangar-hub/hangar/releases/download/v${VERSION}/checksums.txt"
curl -LO "https://github.com/hangar-hub/hangar/releases/download/v${VERSION}/hangar_${VERSION}_linux_amd64.tar.gz"
sha256sum --ignore-missing -c checksums.txt
tar xzf "hangar_${VERSION}_linux_amd64.tar.gz" hangar
sudo install -m 0755 hangar /usr/local/bin/hangar
hangar version
```

Replace `1.2.3` with the release you want. Choose the matching OS and architecture archive for macOS, Windows or ARM. Other install methods and release assets are in the [official binary guide](https://hangar.page/latest/get-started/binary/).

## Sign in

Use browser-based device sign-in:

```bash
hangar login --url http://localhost:7863
```

Open the URL shown by the CLI, enter its code, and approve the requested access. For scripts, pass a Hangar token explicitly:

```bash
hangar login --url http://localhost:7863 --token hgr_REPLACE_WITH_HANGAR_TOKEN
hangar whoami
```

The CLI stores your login locally. Avoid putting a real token in shell history; use the interactive login where possible. See Hangar’s [CLI sign-in guide](https://hangar.page/latest/guides/hangar-cli/).

## Pull models into Hangar

Pull a complete Hugging Face repo into the server-side Arsenal:

```bash
hangar pull Lykon/DreamShaper --server-only
```

Pull only selected files:

```bash
hangar pull Lykon/DreamShaper \
  --include "DreamShaper_8_pruned.safetensors" \
  --include "README.md" \
  --server-only
```

Without `--server-only`, Hangar also downloads the selected files to your local Hugging Face cache:

```bash
hangar pull Lykon/DreamShaper \
  --include "DreamShaper_8_pruned.safetensors"
```

`--include` can be repeated and accepts patterns. For GGUF repos, pull one quantisation instead of every file:

```bash
hangar pull bartowski/Some-Model-GGUF:Q4_K_M
```

Pulls of gated or private Hugging Face repos require a Hugging Face token with access to that repo. Save it in Hangar under **Settings → Upstream tokens**. This is separate from the Hangar token used to sign in to your own instance.

## Download from Hangar

### Hangar CLI

After `hangar login`, pull a model into your local Hugging Face cache. Python Hub clients can then reuse those files:

```bash
hangar pull Lykon/DreamShaper \
  --include "DreamShaper_8_pruned.safetensors"
```

### Hugging Face CLI and libraries

Set the Hub endpoint to Hangar and authenticate with a Hangar token. The CLI can emit the environment needed by supported local tools:

```bash
eval "$(hangar env)"
hf download Lykon/DreamShaper DreamShaper_8_pruned.safetensors
```

Or set the values explicitly:

```bash
export HF_ENDPOINT=http://localhost:7863
export HF_TOKEN=hgr_REPLACE_WITH_HANGAR_TOKEN
hf download Lykon/DreamShaper DreamShaper_8_pruned.safetensors
```

The `HF_TOKEN` above is a Hangar access token, not a Hugging Face token. For gated upstream models, Hangar separately needs your Hugging Face token saved under **Settings → Upstream tokens**.

### Git clone

Repos can also be cloned over HTTPS:

```bash
git clone http://localhost:7863/Lykon/DreamShaper.git
```

For private repos, authenticate with a Hangar token using your Git credential helper. Don’t embed the token in the clone URL, since it can be saved in shell history and Git config.

### ComfyUI

ComfyUI reads models from its local `models` directories; Hangar stores and serves them but does not run or mount models into ComfyUI automatically. Use the Compose model puller configuration in `../ai/config/comfyui/model_config.yaml` to download chosen files into ComfyUI’s persistent model directory.

## Useful commands

```bash
hangar search DreamShaper --upstream
hangar info Lykon/DreamShaper
hangar jobs list
hangar logout
```

For more options, see the [Hangar CLI guide](https://hangar.page/latest/guides/hangar-cli/) and [first model pull guide](https://hangar.page/latest/get-started/first-pull/).
