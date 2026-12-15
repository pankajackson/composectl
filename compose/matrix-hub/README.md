# Local Matrix and Element stack

This Compose project runs Synapse, PostgreSQL, Element Web, and an Nginx gateway
for a private LAN Matrix deployment. Run `docker compose up` to start the
one-shot initializer and then the services. Run `docker compose down` to stop
them. PostgreSQL data is kept in a named volume.

## Architecture

```text
docker compose up
        |
        v
  init (one-shot)
        |
        +--> PostgreSQL (private network)
        |       |
        |       v
        +--> Synapse <---- Nginx gateway :8008
        |
        +--> Element Web :8080
```

Compose requires the initializer to complete successfully before starting
PostgreSQL, Synapse, the gateway, or Element. The initializer uses the official
Synapse image's `generate` command when no configuration exists, configures
PostgreSQL and the private-server settings, and renders Element's homeserver
configuration. It leaves an existing `homeserver.yaml` unchanged.

Synapse and PostgreSQL share the isolated `matrix-backend` network. Only the
gateway and Element use regular bridge networks for host port publishing.
Federation, guest access, public registration, and 3PID lookup are disabled.
The gateway denies Synapse admin API paths. Images are pinned: Synapse
`v1.167.0`, PostgreSQL `17.12-alpine3.24`, Element Web `v1.12.36`, and Nginx
`1.30.9-alpine3.24`. These image tags include ARM64 support.

## Prerequisites

- Docker Engine with Docker Compose v2.
- A Linux Docker host; ARM64, including Raspberry Pi 5, is supported.
- Internet access for initial image pulls and optional updates. The initialized
  services do not require Internet access to operate.

## Files and persistence

```text
compose.yml                    Services, startup dependencies, networks, volume
.env.example                   Required configuration template
.gitignore                     Excludes local config, secrets, and backups
synapse/data/                  Synapse config, signing key, media and data
element/config.json.template   Source for the generated Element config
element/config.json            Rendered by init, excluded from Git
nginx/synapse.conf             Gateway and admin API path blocks
scripts/init.sh                Runs inside the one-shot init container
scripts/create-admin.sh        Interactive administrator creation
scripts/create-user.sh         Interactive non-admin user creation
scripts/backup.sh              Consistent local backup
scripts/restore.sh             Interactive destructive restore
backups/                       Backup sets, excluded from Git
```

PostgreSQL persists in the `postgres-data` named volume. Synapse config,
signing keys, media, and application data persist in `synapse/data`. Keep
`.env`, `synapse/data`, and backups private; they include credentials and
signing secrets.

## Configure `.env`

Create the local environment file:

```sh
cp .env.example .env
```

Set a strong random password and copy it to both `POSTGRES_PASSWORD` and
`SYNAPSE_DB_PASSWORD`. The current single-role database setup requires them to
match. Set `SYNAPSE_UID` and `SYNAPSE_GID` to the owner IDs of `synapse/data` on
the Docker host; `1000:1000` is common on Raspberry Pi installations.

Choose `MATRIX_SERVER_NAME` before the first start. It becomes part of every
Matrix user ID, such as `@alice:matrix.local`, and cannot easily be changed
later. Keep it stable. `SYNAPSE_PUBLIC_BASEURL` is the URL clients use to reach
Synapse; set it to the Pi's reserved LAN IP or LAN DNS name before first start,
for example `http://192.168.1.50:8008/`. Set `ELEMENT_WEB_URL` similarly, for
example `http://192.168.1.50:8080/`. The default ports are configurable with
`SYNAPSE_HOST_PORT` and `ELEMENT_HOST_PORT`. `TZ` defaults to
`Asia/Kolkata`.

Every required Compose variable uses an explicit missing-value error. If a
required value is empty or absent, Compose stops before creating containers
and names the variable to add to `.env`.

## Start and stop

From this directory, start the whole deployment:

```sh
docker compose up
```

Use detached mode when you want the shell back:

```sh
docker compose up -d
docker compose ps
docker compose logs -f
```

Stop and remove the containers and project networks:

```sh
docker compose down
```

`docker compose down` keeps the PostgreSQL named volume and all bind-mounted
Synapse data. Do not add `-v` unless you intend to remove the database volume.

To inspect startup ordering and config without starting containers:

```sh
docker compose config --quiet
docker compose ps -a
docker compose logs init
```

## Create users

Start the stack first. Create the first administrator; Synapse asks for a
password interactively:

```sh
./scripts/create-admin.sh
```

Create ordinary non-admin users:

```sh
./scripts/create-user.sh alice
./scripts/create-user.sh infra-agent
```

The regular-user script passes Synapse's `--no-admin` option. Keep
`infra-agent` non-admin and grant it only the access its future integration
needs.

## Connect clients on the LAN

Open `http://<pi-lan-ip>:8080/` in a browser. Element is configured to use the
`SYNAPSE_PUBLIC_BASEURL` from `.env`. Sign in as
`@username:<MATRIX_SERVER_NAME>` with the password set during user creation.

In Element X on Android or iOS, select a custom homeserver and enter the same
Synapse URL, such as `http://192.168.1.50:8008`. The phone must be on the LAN or
a trusted VPN with access to that address. This deployment uses HTTP; keep it
on a trusted network and configure TLS before allowing remote access.

## Back up and restore

Create a consistent backup. The script briefly stops Synapse while it dumps the
database and archives the Synapse data directory:

```sh
./scripts/backup.sh
ls -la backups/
```

Backups include the homeserver config, signing key, media, and PostgreSQL
database. They contain secrets; copy them to secure offline storage.

Restore while Compose is up so PostgreSQL is available. The script stops
Synapse, replaces the database objects and Synapse data, and asks you to type
`RESTORE` before changing anything:

```sh
./scripts/restore.sh backups/YYYYMMDD-HHMMSS
docker compose ps
docker compose logs -f synapse
```

## Update images

Read Synapse upgrade notes and make a backup before changing its pinned image
tag. Then pull and recreate services:

```sh
./scripts/backup.sh
docker compose pull
docker compose up -d
```

Do not skip required intermediate Synapse upgrades. Keep a tested backup before
upgrading Synapse or PostgreSQL.

## Troubleshooting and security

- If startup stops at `init`, inspect `docker compose logs init`. It checks
  matching database passwords, generates config only when missing, and rejects
  a changed `MATRIX_SERVER_NAME`.
- Check service health and logs with `docker compose ps` and
  `docker compose logs <service>`.
- If another device cannot connect, verify the configured LAN IP, the mapped
  ports, and the host firewall. `http://<pi-lan-ip>:8008/_matrix/client/versions`
  should return JSON.
- Keep ports `8008` and `8080` on a trusted LAN. HTTP is not encrypted.
- PostgreSQL has no host port. Do not publish the Synapse container directly;
  use the gateway so admin API paths remain blocked.
- `.env`, generated config, signing keys, and backups are excluded from Git.
  Restrict access to the host and backup storage.
- Federation, public registration, guest access, and 3PID lookup are disabled.
