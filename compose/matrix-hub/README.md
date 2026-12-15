# Local Matrix and Element stack

This Compose project runs Synapse, PostgreSQL, Element Web, and an Nginx gateway
for a private LAN Matrix deployment. Run `docker compose up` to start the
one-shot initializer and then the services. Run `docker compose down` to stop
them. The PostgreSQL database remains in its existing Compose named volume.

## Directory layout

```text
compose.yml
.env                         Local settings and credentials; ignored by Git
config/
  synapse/                   Generated homeserver config, signing key, secrets
  nginx/synapse.conf         LAN gateway and admin API blocks
  element/
    config.json.template     Element config template
    config.json              Rendered copy for review; ignored by Git
data/
  synapse/                   Synapse media and application data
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
`/data`. PostgreSQL stays in the Compose `postgres-data` named volume so the
existing database is preserved during this layout change. No PostgreSQL port is
published to the host.

## Startup and configuration

Create `.env` from the example if you have not already:

```sh
cp .env.example .env
```

Set a strong random password and copy the same value to `POSTGRES_PASSWORD` and
`SYNAPSE_DB_PASSWORD`. Set `SYNAPSE_UID` and `SYNAPSE_GID` to the owner IDs of
`config/synapse` and `data/synapse` on the Docker host; `1000:1000` is common on
Raspberry Pi installations.

Choose `MATRIX_SERVER_NAME` before the first initialization. It becomes part
of every Matrix user ID, such as `@alice:matrix.local`, and cannot easily be
changed later. Set `SYNAPSE_PUBLIC_BASEURL` to the URL clients use to reach
Synapse, for example `http://192.168.1.50:8008/`, and set `ELEMENT_WEB_URL` to
Element's LAN URL, for example `http://192.168.1.50:8080/`. Ports are
configurable with `SYNAPSE_HOST_PORT` and `ELEMENT_HOST_PORT`; `TZ` defaults to
`Asia/Kolkata`.

Set `MATRIX_ADMIN_USERNAME` and `MATRIX_ADMIN_PASSWORD` in `.env`. The
one-shot `admin-bootstrap` service creates that account as a homeserver
administrator after Synapse is healthy, so `docker compose up` finishes with
the account ready to use. Choose a strong password and protect `.env` like a
credential file. The bootstrap skips an existing account without changing its
password or privileges; changing these `.env` values later does not update the
existing Matrix account.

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
only for a new database, applies the PostgreSQL/private-server settings, then
renders an Element config copy in `config/element/config.json`. PostgreSQL,
Synapse, the gateway, and Element wait for successful initialization. The
admin bootstrap waits for Synapse's health check. Existing Synapse config is
checked and kept unchanged. Element's runtime config is
provided by Compose from the same required `.env` values; this avoids a bind
mount to a file that does not exist yet when Compose creates containers.

The initializer checks the existing PostgreSQL volume before generating a
homeserver config. If the database already has data but
`config/synapse/homeserver.yaml` is missing, it stops instead of creating a new
signing key against that database. Restore `config/synapse` from a matching
backup before starting.

Stop and remove containers and networks:

```sh
docker compose down
```

This keeps the PostgreSQL named volume and `data/synapse`. Do not add `-v`
unless you intend to delete the database volume.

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
PostgreSQL and archives both `config/synapse` and `data/synapse`:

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
- Keep ports `8008` and `8080` on a trusted LAN. HTTP is not encrypted.
- Synapse and PostgreSQL share a private Docker network. Only the gateway
  publishes the Synapse client API; it blocks admin API paths. Element has a
  separate published web port.
- Federation, guest access, public registration, and 3PID lookup are disabled.
- `.env`, Synapse config and signing keys, generated Element config, data, and
  backups are excluded from Git. Restrict host and backup access.
