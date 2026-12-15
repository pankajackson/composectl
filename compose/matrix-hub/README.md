# Local Matrix and Element stack

This Compose project runs Synapse, PostgreSQL, Element Web, and an Nginx gateway
for a private LAN Matrix deployment. Run `docker compose up` to start the
one-shot initializer and then the services. Run `docker compose down` to stop
them. Application data is stored under `${DATA_DIR:-./data}` on the host.

## Directory layout

```text
compose.yml
.env                         Local settings and credentials; ignored by Git
config/
  synapse/                   Generated homeserver config, signing key, secrets
  nginx/synapse.conf         LAN gateway and admin API blocks
  nginx/synapse-admin.conf   Separate API gateway for the admin UI
data/
  synapse/                   Synapse media and application data (default DATA_DIR)
  postgresql/                PostgreSQL database files (default DATA_DIR)
backup/                      Database/config/data backup sets; ignored by Git
scripts/
  init.sh                    Runs inside the one-shot init container
  bootstrap-admin.sh         Runs after Synapse is healthy
  create-admin.sh
  create-user.sh
  backup.sh
  restore.sh
```

Synapse's config directory is mounted at `/config` and its data directory at
`/data`. `DATA_DIR` is the host-side base directory for application data.
Synapse uses `${DATA_DIR:-./data}/synapse`; PostgreSQL uses
`${DATA_DIR:-./data}/postgresql`. Set `DATA_DIR` in `.env` to choose another
location. PostgreSQL's directory must be on a local POSIX filesystem; SMB/CIFS
shares do not support the permission changes PostgreSQL requires. These files
remain on the host after `docker compose down`. No PostgreSQL port is published
to the host. Element Web has no persistent data directory in this stack; its
runtime config is supplied directly by Compose.

## Startup and configuration

Create `.env` from the example if you have not already:

```sh
cp .env.example .env
```

Set a strong random password and copy the same value to `POSTGRES_PASSWORD` and
`SYNAPSE_DB_PASSWORD`. Set `SYNAPSE_UID` and `SYNAPSE_GID` to the owner IDs of
`config/synapse` and `${DATA_DIR:-./data}/synapse` on the Docker host; `1000:1000`
is common on Raspberry Pi installations.

Choose `MATRIX_SERVER_NAME` before the first initialization. It becomes part
of every Matrix user ID, such as `@alice:matrix.local`, and cannot easily be
changed later. Set `SYNAPSE_PUBLIC_BASEURL` to the URL clients use to reach
Synapse, for example `http://192.168.1.50:8008/`, and set `ELEMENT_WEB_URL` to
Element's LAN URL, for example `http://192.168.1.50:8080/`. Ports are
configurable with `SYNAPSE_HOST_PORT` and `ELEMENT_HOST_PORT`.

Synapse Admin is served at `http://<pi-lan-ip>:8081/`. Its separate API gateway
uses host port `8009`; set `SYNAPSE_ADMIN_API_URL` to a browser-reachable
address on that port, such as `http://192.168.1.50:8009` (without a trailing
slash). `localhost` works only when the browser is on the Docker host. The UI
restricts homeserver selection to this URL. Keep both ports on a trusted LAN.
`TZ` defaults to `Asia/Kolkata`.

The host ports and container ports are separate. Both Nginx gateway containers
listen on container port `8008`; the admin gateway forwards to Synapse at
`synapse:8008`. Compose publishes each gateway on a different host port:

| Host port | Service | Container port | Purpose |
| --- | --- | --- | --- |
| `8008` | `synapse-gateway` | `8008` | Matrix client API; admin paths blocked |
| `8009` | `synapse-admin-gateway` | `8008` | Matrix API used by Synapse Admin; forwards to `synapse:8008` |
| `8080` | `element` | `8080` | Element Web |
| `8081` | `synapse-admin` | `80` | Synapse Admin web UI |

In short, open `http://<host-ip>:8081/` for the admin UI. The UI then contacts
`SYNAPSE_ADMIN_API_URL`, normally `http://<host-ip>:8009`. Both addresses must
use an IP or hostname reachable from the browser.

Set `MATRIX_ADMIN_USERNAME` and `MATRIX_ADMIN_PASSWORD` in `.env`. The
one-shot `admin-bootstrap` service creates that account as a homeserver
administrator after Synapse is healthy, so `docker compose up` finishes with
the account ready to use. Choose a strong password and protect `.env` like a
credential file. The bootstrap skips an existing account without changing its
password or privileges; changing these `.env` values later does not update the
existing Matrix account.

Use Synapse Admin to manage users, rooms, and other homeserver settings. Sign
in with a Synapse administrator account, such as
`@admin:<MATRIX_SERVER_NAME>`. The regular Synapse gateway continues to block
admin API paths; the UI uses its separate API port.

Every required Compose variable has a missing-value error. Compose will stop
before creating services and identify any empty or missing setting.

Start the stack:

```sh
docker compose up
```

For detached operation:

```sh
docker compose up -d
docker compose ps
docker compose logs -f
```

Compose starts `init` first. It generates Synapse's config and signing key
only for a new database and applies the PostgreSQL/private-server settings.
It also sets ownership on the Synapse data directory when it does not match
`SYNAPSE_UID:SYNAPSE_GID`.
PostgreSQL, Synapse, the gateway, and Element wait for successful
initialization. The admin bootstrap waits for Synapse's health check. Existing
Synapse config is checked and kept unchanged. Element's runtime config is
provided directly by Compose from the required `.env` values.

The initializer checks the PostgreSQL data directory before generating a
homeserver config. If the database already has data but
`config/synapse/homeserver.yaml` is missing, it stops instead of creating a new
signing key against that database. Restore `config/synapse` from a matching
backup before starting.

Stop and remove containers and networks:

```sh
docker compose down
```

This leaves PostgreSQL files in `${DATA_DIR:-./data}/postgresql` and Synapse
data in `${DATA_DIR:-./data}/synapse`. Removing containers does not remove
these host files.

Useful Compose inspection commands:

```sh
docker compose config --quiet
docker compose ps -a
docker compose logs init
docker compose logs synapse
```

## Create additional users

The initial homeserver administrator is created automatically from `.env`.
Keep the existing scripts for additional administrator or regular accounts:

```sh
./scripts/create-admin.sh
```

Create regular, non-admin users:

```sh
./scripts/create-user.sh alice
./scripts/create-user.sh infra-agent
```

The regular-user script explicitly passes Synapse's `--no-admin` option.
Keep `infra-agent` non-admin and grant it only the access its future
integration needs.

## Connect clients

Open `http://<pi-lan-ip>:8080/` in a browser. Element is configured for
`SYNAPSE_PUBLIC_BASEURL`. Sign in as `@username:<MATRIX_SERVER_NAME>` using the
password entered during account creation.

In Element X on Android or iOS, choose a custom homeserver and enter the same
Synapse URL, such as `http://192.168.1.50:8008`. The phone must be on the LAN or
a trusted VPN with access to that address. This deployment uses HTTP; keep it
on a trusted network and configure TLS before allowing remote access.

## Backup and restore

Create a consistent backup. The script pauses Synapse while it dumps
PostgreSQL and archives both `config/synapse` and
`${DATA_DIR:-./data}/synapse`:

```sh
./scripts/backup.sh
ls -la backup/
```

Backups contain credentials, the signing key, media, and message history.
Protect them and store a copy offline.

Restore a matching backup. The script requires typing `RESTORE`, restores the
database and both Synapse directories, then starts the stack:

```sh
./scripts/restore.sh backup/YYYYMMDD-HHMMSS
docker compose ps
docker compose logs synapse
```

## Update images

Read Synapse upgrade notes and create a backup before changing image tags.
Then pull and recreate services:

```sh
./scripts/backup.sh
docker compose pull
docker compose up -d
```

Do not skip required intermediate Synapse upgrades. Keep a tested backup
before upgrading Synapse or PostgreSQL.

## Security and troubleshooting

- If startup stops at `init`, inspect `docker compose logs init`. It checks
  matching database passwords, verifies the permanent server name, and
  protects an existing database from accidental re-keying.
- Check service health and logs with `docker compose ps` and
  `docker compose logs <service>`.
- For LAN access, verify the configured address, host firewall, and ports.
  `http://<pi-lan-ip>:8008/_matrix/client/versions` should return JSON.
- Keep ports `8008`, `8009`, `8080`, and `8081` on a trusted LAN. HTTP is not
  encrypted.
- Synapse and PostgreSQL share a private Docker network. The regular gateway
  publishes the Synapse client API and blocks admin API paths. The admin UI
  uses a separate API gateway and web port; Element has its own web port.
- Federation, guest access, public registration, and 3PID lookup are disabled.
- `.env`, Synapse config and signing keys, data, and backups are excluded from
  Git. Restrict host and backup access.
