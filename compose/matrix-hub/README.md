# Local Matrix and Element stack

This Compose project runs a private Synapse homeserver, PostgreSQL, Element Web,
and a small Nginx gateway. It is self-contained and publishes only the
Synapse client endpoint and Element Web on configurable host ports. PostgreSQL
and Synapse's admin API remain reachable only on the private Docker network.

## Architecture

```text
LAN browser / Element mobile app
       |                         |
       | :8080                   | :8008 (client API)
       v                         v
Element Web                 Nginx gateway
                                  |
                           Synapse :8008
                                  |
                           PostgreSQL :5432
```

The `matrix-backend` Docker network is private and has no outbound route.
The host-published gateway and Element Web use separate regular bridge networks
so Docker can publish their configured ports. Federation and registration are
disabled. The gateway blocks Synapse admin API paths before forwarding client
traffic. Database and Synapse data persist across container recreation. All
images are version-pinned and publish ARM64
images: Synapse `v1.167.0`, PostgreSQL `17.12-alpine3.24`, Element Web
`v1.12.36`, and Nginx `1.30.9-alpine3.24`.

## Prerequisites

- Docker Engine with the Compose v2 plugin.
- Python 3 on the host for rendering Element configuration and validation.
- `curl` and Bash.
- A Raspberry Pi 5 or other ARM64 host is supported by all selected image tags.

Internet access is needed to pull the images initially and for later updates.
After images are present and the first configuration is generated, the stack
can run without Internet access.

## Directory structure

```text
compose.yml                    Services, networks, health checks, named DB volume
.env.example                   Documented local settings; copy to .env
.gitignore                     Excludes generated secrets and backups
synapse/data/                  Generated Synapse config, keys, media and data
element/config.json.template   Element configuration template
element/config.json            Rendered config, ignored by Git
nginx/synapse.conf             LAN gateway and admin endpoint blocks
scripts/                       Initialization and operations
backups/                       Local backup sets, ignored by Git
```

## Initial setup and environment

Run these commands from this directory:

```sh
cp .env.example .env
```

Edit `.env` before initialization. Set a long random database password and
copy the same value to both `POSTGRES_PASSWORD` and `SYNAPSE_DB_PASSWORD`.
Set `MATRIX_SERVER_NAME` before generating Synapse. It becomes part of every
Matrix ID, such as `@alice:matrix.local`, and cannot easily be changed later.
Choose a stable local name or domain and keep using it.

For LAN access, set `SYNAPSE_PUBLIC_BASEURL` to the Raspberry Pi's reserved LAN
IP or a LAN DNS name, for example `http://192.168.1.50:8008/`. Set
`ELEMENT_WEB_URL` to the corresponding Element address, such as
`http://192.168.1.50:8080/`. Ports default to `8008` and `8080`; change
`SYNAPSE_HOST_PORT` and `ELEMENT_HOST_PORT` if those ports are already used.
`TZ` defaults to `Asia/Kolkata`.

The server name and public base URL serve different purposes: the server name
forms Matrix IDs, while the public base URL is where clients reach the HTTP
client API. The port mappings listen on the host interfaces, so use the LAN IP
from other devices and allow the chosen ports in the host firewall for the
trusted LAN only.

## Initialize Synapse

Initialization invokes the official Synapse image's `generate` command only
when no generated configuration exists. For a fresh generation it configures
PostgreSQL, registration, guest access, and federation. Existing
`homeserver.yaml` files are left unchanged. The Element config is rendered
from `.env` on each run; generated signing keys and secrets remain in
`synapse/data`.

The initializer adds `SYNAPSE_UID` and `SYNAPSE_GID` to `.env` if they are
missing, using the owner of `synapse/data`. This lets Synapse write to bind
mounts on NAS filesystems that do not allow Docker to change ownership to the
image's default UID 991. If you intentionally use another owner, set both
values in `.env` before initialization.

```sh
./scripts/init.sh
```

Review `synapse/data/homeserver.yaml` before starting. The first initialization
requires the pinned Synapse image to be available locally or pullable.

## Start, stop, status, and logs

```sh
./scripts/start.sh
./scripts/status.sh
./scripts/logs.sh                 # follow all services
./scripts/logs.sh synapse         # follow one service
./scripts/stop.sh                 # stops containers; named volume is retained
```

Start waits for PostgreSQL and Synapse health before starting dependent
services. No command uses `down -v`; database data remains in the named volume.

## Create users

Create the first administrator. The Synapse utility prompts interactively for
the password, so it is not stored in shell history or this repository:

```sh
./scripts/create-admin.sh
```

Create ordinary accounts the same way:

```sh
./scripts/create-user.sh alice
```

Create the dedicated non-admin account for later infrastructure-agent use:

```sh
./scripts/create-user.sh infra-agent
```

Do not reuse an administrator password for `infra-agent`; grant that account
only the access needed by the integration that eventually uses it.

## Connect clients

Open `http://<pi-lan-ip>:8080/` in a browser. Element is preconfigured to use
the `SYNAPSE_PUBLIC_BASEURL` from `.env`. Sign in with the user ID
`@username:<MATRIX_SERVER_NAME>` and the password entered during creation.

In Element X on Android or iOS, choose the option to sign in to a custom
homeserver and enter the same `SYNAPSE_PUBLIC_BASEURL` (for example
`http://192.168.1.50:8008`). The phone must be on the LAN or connected through a
trusted VPN that can reach the configured address. This initial deployment
uses HTTP; do not expose it to untrusted networks. Configure TLS before
remote access.

## Validate

After starting the stack, run:

```sh
./scripts/validate.sh
```

The script validates Compose syntax, health states, PostgreSQL readiness,
Synapse `/health`, the Matrix client versions API, and Element's HTTP response.

## Backup and restore

Create a consistent backup. Synapse is paused while PostgreSQL is dumped and
the full Synapse data directory (including config, signing keys and media) is
archived. Backups contain secrets; protect the host and copy backups to secure
offline storage.

```sh
./scripts/backup.sh
ls -la backups/
```

Restore a backup by its directory name. This replaces the current database and
Synapse data. The script requires typing `RESTORE` before doing so:

```sh
./scripts/stop.sh
./scripts/start.sh
./scripts/restore.sh backups/YYYYMMDD-HHMMSS
./scripts/status.sh
./scripts/validate.sh
```

The database named volume is not removed during restore; `pg_restore` replaces
its database objects from the dump.

## Update images

Read Synapse upgrade notes before changing its pinned version. Back up first,
edit the image tags in `compose.yml`, then pull and recreate the stack:

```sh
./scripts/backup.sh
docker compose pull
docker compose up -d
./scripts/validate.sh
```

Do not skip intervening Synapse upgrade requirements when moving across
multiple releases. Keep a tested backup before every database or homeserver
upgrade.

## Troubleshooting

- `init.sh` says passwords must match: set `POSTGRES_PASSWORD` and
  `SYNAPSE_DB_PASSWORD` to the same value, then rerun it.
- Synapse stays unhealthy: inspect `./scripts/logs.sh synapse` and confirm the
  database is healthy with `./scripts/status.sh`.
- A config file is missing: run `./scripts/init.sh` and check permissions on
  `synapse/data`.
- Another device cannot sign in: verify it can reach the configured LAN IP and
  port, check the host firewall, and ensure `SYNAPSE_PUBLIC_BASEURL` points to
  that address.
- Element reports homeserver unavailable: open
  `http://<pi-lan-ip>:8008/_matrix/client/versions` from that device. It should
  return JSON.
- Port conflict: set `SYNAPSE_HOST_PORT` or `ELEMENT_HOST_PORT` in `.env`,
  rerun `docker compose up -d`, and update URLs on clients accordingly.

## Security considerations

- This starts as a LAN-only, non-federating deployment with open registration
  and guest access disabled. Only people with accounts created by an admin can
  log in.
- Synapse admin routes are denied by the published gateway and are not exposed
  as a separate host port. PostgreSQL has no host port mapping.
- HTTP provides no transport encryption. Keep the mapped ports on a trusted
  LAN; use a TLS reverse proxy before allowing remote or untrusted access.
- `.env`, generated Synapse config, signing keys, and backups are excluded from
  Git. Keep file and backup permissions restrictive.
- Registration is disabled; use the supplied registration utility to create
  accounts. Federation is disabled by an empty domain whitelist.
- Set up tested backups and review Synapse release notes before upgrades.
