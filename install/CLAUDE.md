# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This is the **VoIPBin sandbox** - a Docker Compose development environment for running the complete VoIPBin CPaaS (Communications Platform as a Service) stack locally. It orchestrates 35 of VoIPBin's 36 backend Go microservices (`bin-sentinel-manager` is not part of this Compose-based install) along with the SIP/media stack and supporting infrastructure — about 55 containers total. See README.md's [System Requirements](README.md#system-requirements) for the full breakdown.

## Guardrails (Do Not)

- **Never modify the database directly.** Always use the CLIs/APIs (see
  "Test Data Setup" below).
- **Never change `AMI_USERNAME`/`AMI_PASSWORD` away from `asterisk`/
  `asterisk`** unless the Asterisk images themselves change what account
  they ship (VOIP-1329) — a random value breaks call control silently
  while SIP registration keeps working, which is easy to misdiagnose.
- **Never recreate `asterisk-call`/`-conference`/`-registrar` without also
  recreating its paired `-proxy` sidecar**, and vice versa — they share a
  network namespace; recreating one alone orphans the other.
- **Never hand-edit `docker-compose.yml`/`versions.lock` expecting a `git
  pull` to update them.** Both are untracked, operator-owned copies of
  `.dist` files by design (see "docker-compose.yml.dist vs
  docker-compose.yml" below) — edit the `.dist` file and run the sync
  scripts, or edit the live copy directly knowing `git pull` won't touch it.

## Quick Start

```bash
# First time only: generate .env and certificates, then the single sudo command.
# On an install that already has .env, "init.sh --yes" replaces its secrets.
./scripts/init.sh --yes
sudo ./scripts/setup-host.sh

# Start everything
./scripts/start.sh
```

The `start.sh` script handles everything after that:
- Environment checks (stops when `.env` is missing; in internal mode, unless `TLS_MODE=byo`, it replaces all certificates with mkcert ones when the API certificate is missing or not signed by an mkcert CA; a changed host IP rewrites only the API certificate)
- Database startup and schema migration
- Starting all services
- VoIP network interface check (run as root it calls `setup-host.sh` itself when something is missing; as a normal user it stops and names that command)
- Creating test account and extensions (opt-in, see [Test Data Setup](#test-data-setup))

### Step-by-Step Alternative

```bash
./scripts/init.sh              # 1. Generate .env, certificates, docker-compose.yml
nano .env                      # 2. Add your API keys (GCP, OpenAI, etc.)
sudo ./scripts/setup-host.sh   # 3. Host setup (mkcert, DNS, network interfaces)
./scripts/start.sh             # 4. Start all services (test data seeding is opt-in)
```

### docker-compose.yml.dist vs docker-compose.yml

`docker-compose.yml` is copied once from the committed `docker-compose.yml.dist`
on first `init.sh` run and is then untracked (`install/.gitignore`) — a later
`git pull` updates `docker-compose.yml.dist` but never rewrites the live
`docker-compose.yml`, so a repo update never silently changes a running
install's compose config. `init.sh` never overwrites an existing
`docker-compose.yml`, not even on `--force-reinit`; `clean.sh --purge`
removes it so the next `init.sh` re-copies a fresh one from `.dist`. To
adopt upstream changes (new services, image digest bumps), diff the two
files and merge deliberately, or run `scripts/sync-compose-images.sh` with
`COMPOSE_FILE=docker-compose.yml` to pull in just the image digest updates
from `versions.lock.dist`. See `docker-compose.yml.dist`'s own header comment
for the full rationale.

**Upgrading an install that predates this split (IMPORTANT, one-time):**
before this change `docker-compose.yml` was git-tracked. The first
`git pull` that introduces `docker-compose.yml.dist` deletes the tracked
`docker-compose.yml` from the working tree as an ordinary rename — no
warning, no conflict — and `docker compose` then fails ("no configuration
file provided") until it's recovered. Re-running `init.sh` is NOT the fix:
it copies whatever `docker-compose.yml.dist` is at the CURRENT commit,
which may differ from what was actually running. Recover the real
pre-pull file instead (run these from this `install/` directory):
`git log --all --oneline --diff-filter=D -- docker-compose.yml` finds the
commit that DELETED it (the split commit) - the file lived in that
commit's PARENT, so use `git show <commit>^:./docker-compose.yml >
docker-compose.yml`. Both the `^` and the leading `./` matter: `git show
<commit>:docker-compose.yml` without the `^` fails with "exists on disk,
but not in '<commit>'" (already gone there), and without the `./`, `git
show <rev>:<path>` resolves `<path>` from the repo ROOT rather than the
cwd (unlike `git log`/`git diff`'s pathspecs), so it fails from inside
`install/` with "exists, but not '<bare-name>'".
`init.sh` also detects this itself (existing `.env` + missing `docker-compose.yml`)
and prints this same guidance before it copies `.dist` as a placeholder, but
doing it proactively is safer than relying on that reminder firing at the
right time.

### versions.lock.dist vs versions.lock

Same split, same rationale, applied to `versions.lock`: `versions.lock` is
copied once from the committed `versions.lock.dist` on first `init.sh` run
and is then untracked (`install/.gitignore`) — a later `git pull` updates
`versions.lock.dist` but never rewrites the live `versions.lock`. The live
file is meant to be operator-owned from here on, updated on its own
schedule and independently of any automated deploy path (deploying a new
image and updating `versions.lock.dist` are two deliberately decoupled
things — see `versions.lock.dist`'s own `"_comment"` field). `init.sh`
never overwrites an existing `versions.lock`, not even on `--force-reinit`;
`clean.sh --purge` removes it so the next `init.sh` re-copies a fresh one
from `.dist`. To adopt upstream pin changes, diff the two files and merge
deliberately, or run `scripts/generate-versions-lock.sh`/
`scripts/bump-image-digest.sh` with `LOCK_FILE=versions.lock` to update the
live copy directly.

**Upgrading an install that predates this split (IMPORTANT, one-time):**
identical migration transition to `docker-compose.yml.dist` above, and for
the identical reason - `versions.lock` was git-tracked before this change.
Recover the real pre-pull file (run these from this `install/` directory):
`git log --all --oneline --diff-filter=D -- versions.lock` finds the
commit that DELETED it, then `git show <commit>^:./versions.lock >
versions.lock` (same `^`/`./` caveats as the `docker-compose.yml` recovery
above apply here too). `init.sh` also detects this itself (existing `.env`
+ missing `versions.lock`) and prints this same guidance before it copies `.dist` as a placeholder.

### Other Useful Commands

```bash
# Start everything
./scripts/start.sh

# Stop all services (preserves data)
./scripts/stop.sh

# Stop and remove volumes (deletes the databases and recordings). Add --purge
# --network if you install again afterwards. Without a terminal, --force is also needed.
sudo ./voipbin clean --volumes

# Tear down the VoIP network interfaces (also removes the containers)
sudo ./voipbin clean --network

# Remove the DNS configuration (also removes the containers)
sudo ./voipbin clean --dns

# Full cleanup, deletes all data: volumes, images, network, DNS and generated files.
# Kept, among others: backups/, mkcert and its CA, and, until a reboot, the addresses the
# install added to the network interface
sudo ./voipbin clean --all

# View logs for a specific service
docker compose logs -f api-manager

# Start specific services only (after a guided install run
# "export COMPOSE_ENV_FILES=.env,.env.komodo" before any docker compose command)
docker compose up -d db redis rabbitmq

# Verify .env.template and init.sh stayed in sync after editing either
./scripts/check-env-template-sync.sh
```

### Database Management

The database uses vanilla MySQL. The asterisk schema is managed by alembic migrations from the monorepo (`bin-dbscheme-manager/asterisk_config`). The bin_manager schema is owned by the services: each applies its own embedded migrations on start (version tables `<name>_schema_migrations`), and the installer never runs alembic against it. Installs that predate this are not supported (reinstall; see README).

```bash
# Initialize database (first time or after volume reset)
docker compose up -d db
./scripts/init_database.sh

# Re-run migrations (after schema updates)
./scripts/init_database.sh

# Access MySQL directly (for debugging only)
docker exec -it voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager'
```

The `init_database.sh` script's `main()`:
1. Provisions the dedicated `asterisk-registrar` realtime DB user (VOIP-1328, see below) — runs before the "already initialized?" check, so it's not skipped by answering "N" to the re-run-migrations prompt
2. Creates `bin_manager` and `asterisk` databases
3. Downloads schema from monorepo's `bin-dbscheme-manager` (the pin comes from `versions.lock.dist`, falling back to the live `versions.lock` only when the template is absent)
4. Runs the asterisk alembic stream (the `DBSCHEME_PIN` line in the output records the schema pin used); bin_manager tables are created by the services

**Note:** Migrations run inside a container (`scripts/migrate.sh`, python:3.11-slim
on the compose network). No host `alembic`/`mysqlclient` installation is needed.
`scripts/migrate.sh` and `scripts/start.sh` (Step 6.5, unconditional — not
gated on whether the DB was already initialized) provision the same
dedicated DB user independently via the shared `provision_asterisk_db_user()`
in `scripts/common.sh`, so all three entrypoints keep `asterisk-registrar`'s
realtime auth working.

**`DATABASE_ASTERISK_USERNAME`/`DATABASE_ASTERISK_PASSWORD` (VOIP-1328,
password-length fix VOIP-1332):**
`asterisk-registrar`'s `res_config_mysql` realtime client previously
authenticated as `root` (`DATABASE_ASTERISK_USERNAME=root` in
`docker-compose.yml`), which was observed to intermittently fail MySQL 8
auth. `init.sh` now generates a dedicated least-privilege user (`asterisk_rt`
by default, `SELECT/INSERT/UPDATE/DELETE` on `asterisk.*` only) and writes
it to `.env`. `docker-compose.yml` falls back to `root`/`MYSQL_ROOT_PASSWORD`
when these two vars are absent, so installs created before VOIP-1328 keep
the same fallback behavior until both variables are in `.env` - which, per the
VOIP-1332 note below, is itself broken by the same 49-char truncation
(`MYSQL_ROOT_PASSWORD` is also a 64-char `generate_random_key()` value).
There is no automatic self-heal for this fallback path specifically:
`provision_asterisk_db_user()` returns early for `DATABASE_ASTERISK_USERNAME=root`,
so a pre-VOIP-1328 install stays broken until it opts in. To opt an
EXISTING install in: add `DATABASE_ASTERISK_USERNAME=asterisk_rt` and a
`DATABASE_ASTERISK_PASSWORD` under 50 characters to `.env`, then simply
re-run `voipbin> start` — Step 6.5 provisions the user unconditionally, no
need to manually invoke `init_database.sh`/`migrate.sh`.

**Root cause finally confirmed (VOIP-1332, 2026-08-12):** the actual
failure, on VOIP-1328 and on any fresh MySQL data volume since, was the
generated `DATABASE_ASTERISK_PASSWORD` itself. `generate_random_key()`
produces a 64-char hex string, but Asterisk's `res_config_mysql.c` stores
the password in a fixed `char pass[50]` buffer and copies into it with
`ast_copy_string()`, which **silently truncates** at 49 usable chars
instead of erroring. The DB then holds the full 64-char password while
Asterisk only ever sends the truncated 49-char prefix — a genuine
credential mismatch, reported by MySQL as `err 1045` (Access Denied), which
is accurate but easy to misread as an account/permission problem since
nothing about the password itself looks wrong at a glance. (An earlier
version of this note attributed the symptom to MySQL 8's self-signed TLS
certificate; that theory did not survive reproducing `res_config_mysql`'s
actual `mysql_real_connect()` call path and is wrong — the raw C API
doesn't negotiate TLS the way the `mariadb` CLI client does by default.)

**Fix:** `init.sh` now generates `DATABASE_ASTERISK_PASSWORD` with
`generate_random_key_short()` (32 hex chars, well under the 49-char limit).
`provision_asterisk_db_user()` in `common.sh` additionally truncates
whatever value it reads from `.env` to 49 chars before granting it in
MySQL, so pre-VOIP-1332 installs (still holding a 64-char value) self-heal
on the next `start.sh` run without needing to touch `.env` by hand.

## Install Modes and AI-Install Contract (VOIP-1275)

The sandbox has two install modes, selected at init time and recorded in
`.env` as `DOMAIN_MODE`:

- **internal (default):** base domain `voipbin.test`, CoreDNS + resolv.conf
  managed by the sandbox, mkcert/self-signed TLS. Byte-for-byte the classic
  behavior.
- **external:** a real operator-owned domain, operator-managed DNS records,
  bring-your-own certificate (`install-certs.sh`). The sandbox never
  touches DNS or the trust store in this mode.

**Mode detection:** read `DOMAIN_MODE` from `.env`. A missing key (or a
missing `.env`) means internal; that is the legacy rule every mode gate
follows (`get_domain_mode` in `scripts/common.sh`).

### The 4-command unprivileged flow

An AI agent installs the sandbox with exactly one sudo command:

```bash
# internal mode
./scripts/init.sh --yes
sudo ./scripts/setup-host.sh     # the single sudo command
./scripts/start.sh
./scripts/check-install.sh

# external mode (real domain + BYO certificate)
./scripts/init.sh --mode external --domain example.com --tls byo \
  --cert fullchain.pem --key privkey.pem --yes
sudo ./scripts/setup-host.sh
./scripts/start.sh
./scripts/check-install.sh
```

If anything fails at any of these steps, run `./scripts/doctor.sh` as the
optional diagnostic step: it is read-only, works at any stage, and prints
the exact recovery command for every failure (see "Install doctor" below).

`setup-host.sh` owns every host mutation: mkcert package + CA trust
(internal only, with the two-pass CAROOT handoff), Corefile + DNS setup
(internal only), the compose default docker network on fresh hosts, and
the VoIP network interfaces (both modes: internal veth pairs, VOIP-1331,
plus secondary external addresses on the host's network interface; pinned
hosting-provider IPs are left to the operator). It is idempotent;
each step probes current state and logs a skip; the CA trust step and, with `WEB_REVERSE_PROXY=true`, the
Caddyfile step run every time.

### Result-line grammar

Every entry-point script ends with a machine-parseable result line, the
last line on stdout, on success and on failure (including `set -e` aborts):

| Script | Prefix | Success shape |
|--------|--------|---------------|
| `init.sh` | `VOIPBIN_INIT:` | `status=ok mode=<m> domain=<d> tls=<t> next="<command>"` |
| `setup-host.sh` | `VOIPBIN_SETUP_HOST:` | `status=ok mode=<m> steps=<name:done\|skipped,...>` |
| `start.sh` | `VOIPBIN_START:` | `status=ok services=<running>/<total>` |
| `check-install.sh` | `VOIPBIN_CHECK:` | `status=pass\|fail passed=N failed=M mode=<m>` |
| `install-certs.sh` | `VOIPBIN_CERTS:` | `status=ok domain=<d> expires=<date>` |
| `doctor.sh` | `VOIPBIN_DOCTOR:` | `status=pass\|fail passed=N failed=M warned=K mode=<internal\|external\|unknown>` |

Failure shape for the first, second, third and fifth:
`status=error reason="..."` (plus `next="..."` where a remedy exists).
`check-install.sh` uses `status=fail` with per-check
`CHECK <name>: pass|fail|skip <detail>` lines above it.

Exit codes: `0` success; `1` validation/user error; `2` environment error.
`check-install.sh` exits `0` only when no check fails (skips do not count).
On an install managed by Komodo, `start.sh` and `install-certs.sh` also exit
`21` when Komodo is unavailable.

### Install doctor (diagnose and prescribe)

`./scripts/doctor.sh` (or `sudo ./voipbin doctor`) is the read-only
diagnostic superset of `check-install.sh`. It runs at any stage
(pre-install, mid-install, running stack), never mutates anything, and
auto-skips whatever cannot be probed at the current stage.

Output grammar: one `DOCTOR <name>: pass|fail|warn|skip <detail>` line per
check; every fail (and every warn that has a remedy) is followed
immediately by a `FIX <name>: <exact command or action>` line. The agent
contract: `grep '^FIX '` on the output yields the ordered recovery
commands, each exactly once (the summary re-lists them indented, without
the FIX prefix). The last line is the `VOIPBIN_DOCTOR:` result line from
the table above; `mode=unknown` appears before an `.env` exists and when
`DOMAIN_MODE` holds an invalid value.

Exit codes: `0` only when `failed=0` (warns and skips never fail the
run); `1` when any check failed; `2` when the doctor cannot even start.
In that last case the result line takes the early-abort shape
`VOIPBIN_DOCTOR: status=error reason="..."` instead of the pass/fail
shape, so parsers must handle all three status values.

### Caveat: mode/domain switching

The base domain is baked into database state (extension SIP realms are
`{customer_id}.reg.<domain>`), so `init.sh` refuses a mode or domain
switch on an existing `.env`. Escape hatches: full reset
(`sudo ./voipbin clean --volumes --purge --network`, plus `--dns` when you switch
from internal to external mode; always combine `--volumes` and `--purge`. This also
removes the live `docker-compose.yml`/`versions.lock`, re-copied fresh from
`docker-compose.yml.dist`/`versions.lock.dist` on the next `init.sh` run) or
`init.sh --force-reinit` (rewrites `.env`; in internal mode also any missing certificates, and the
Corefile when it runs as root, otherwise `setup-host.sh` or `start.sh` writes it; in external mode it installs the `--cert`/`--key` certificate
over the existing files; never the database
and never `docker-compose.yml`/`versions.lock` — see "docker-compose.yml.dist
vs docker-compose.yml"/"versions.lock.dist vs versions.lock" above — and
prints the live-state follow-up: recreate extensions via the
API and recreate `registrar-manager`, `api-manager`, `hook-manager`,
`customer-manager`, `conversation-manager`, `square-*`; with `WEB_REVERSE_PROXY=true` also run
`setup-host.sh`, which writes the new Caddyfile, and restart `web-proxy`). Copy `.env` to a safe place before
`--force-reinit`: it writes new MySQL, RabbitMQ and PostgreSQL passwords and
keeps no copy, and the existing volumes need the old ones. Put the old
`MYSQL_ROOT_PASSWORD`, `RABBITMQ_DEFAULT_PASS` and `POSTGRES_PASSWORD` into the
new `.env` before you start the services. `--force-reinit` without an explicit
`--mode` is refused when it would silently target a different mode or
domain than the existing install. An internal-to-external `--force-reinit`
first requires a clean host (stack down under the old `.env`, then
`sudo ./scripts/setup-dns.sh --uninstall`). An install managed by Komodo (every
guided install) refuses to re-initialize, `--force-reinit` included, so there only
the full reset works. In automation `voipbin clean` with `--volumes`, `--images`,
`--purge` or `--all` needs `--force`: without it and without a terminal it removes
nothing and exits `1`.

### External-mode DNS records (operator runbook)

Mirrored from README.md "External Mode (Real Domain)". `<d>` is the base
domain; `voipbin dns` prints this table with actual values substituted, without the
`*.trunk` record:

| Record | Type | Target | Purpose |
|---|---|---|---|
| `api.<d>` | A | Host IP | REST API + WebSocket (:8443) |
| `admin.<d>` / `meet.<d>` / `talk.<d>` | A | Host IP | Web UIs (:3003/:3004/:3005) |
| `hook.<d>` | A | Host IP | LINE, WhatsApp and KakaoTalk webhooks (optional; README.md "Receiving Messages From Channels") |
| `sip.<d>` | A | Kamailio external IP | SIP signaling / WSS (:5060/:5061/:443) |
| `sip-service.<d>`, `conference.<d>`, `trunk.<d>`, `pstn.<d>` | A | Kamailio external IP | SIP surfaces |
| `reg.<d>` | A | Kamailio external IP | Apex reg name, **not** covered by the wildcard below |
| `*.reg.<d>` | A | Kamailio external IP | Per-customer SIP realm resolution and Talk WSS (:443) |
| `*.trunk.<d>` | A | Kamailio external IP | Address of each SIP trunk (`<domain_name>.trunk.<d>`), **not** covered by `trunk.<d>` |

Host IP and Kamailio IP are two distinct addresses on the same subnet;
external mode targets directly-routable hosts (single-public-IP NAT
environments are a documented limitation). The `admin`/`meet`/`talk` UIs
are plain HTTP on :3003-:3005; on a routable domain front them with a TLS
reverse proxy or restrict them to trusted networks — or use
`--web-reverse-proxy` (below) for a built-in one.

### Web reverse proxy: `--web-reverse-proxy` (VOIP-1325)

`init.sh --web-reverse-proxy` (external + `--tls byo` only) runs a Caddy
container that terminates TLS with the same BYO certificate and routes
`api`/`admin`/`meet`/`talk.<d>` by Host header to the internal service —
the standard 443 port, no `:8443`/`:3003`/`:3004`/`:3005` suffix. DNS
targets in the table above are unchanged (still the host IP); Caddy just
listens on that same host's 80/443.

`hook.<d>` is the fifth name: Caddy forwards only paths below
`/v1.0/conversation/` to hook-manager (HTTPS, verified under the `api.<d>`
name) and answers `404` to the rest, never requests certificates
(`auto_https disable_certs`) and cuts the rest of such paths from logged
request URIs (a KakaoTalk webhook URL carries a secret). conversation-manager
gets `HOOK_PUBLIC_BASE_URL=https://hook.<d>` from the compose file.
hook-manager is also published on `127.0.0.1:8480` for an operator's own proxy.
With Komodo, removing a service also removes the services that depend on it,
so `install-certs.sh` names `web-proxy` again when it recreates `api-manager`
and `hook-manager` on an install whose `COMPOSE_PROFILES` has `web-proxy`.
An install from before this change needs the compose lines before
`setup-host.sh` adds the site (CHANGELOG.md).

- Written to `.env` as `WEB_REVERSE_PROXY=true` and
  `COMPOSE_PROFILES=web-proxy` (mirrors internal mode's `internal-dns`
  profile for CoreDNS — see `generate_caddy_config()`/`step_setup_web_proxy()`
  in `scripts/common.sh`/`scripts/setup-host.sh`).
- The certificate must cover `admin`/`meet`/`talk.<d>` in addition to the
  six names `install-certs.sh` already requires (`REQUIRED_NAMES`); a
  wildcard satisfies both automatically. `install-certs.sh --web-reverse-proxy`
  (or `WEB_REVERSE_PROXY=true` already in `.env`, e.g. on a certbot
  `--deploy-hook` renewal) enforces those three names and only warns when
  `hook.<d>` is missing.
- The Caddyfile (`config/caddy/Caddyfile`) is generated once by
  `setup-host.sh`, not regenerated by `start.sh` — it depends only on
  `BASE_DOMAIN`, which `init.sh` refuses to change on an existing install
  without `--force-reinit` (run `setup-host.sh` again after that), unlike the
  CoreDNS Corefile's dependency on `HOST_EXTERNAL_IP`.
- Inside the Caddy container the BYO certificate is read from `/certs`
  (the container's mount point for `./certs`), not the host path — see the
  comment on `generate_caddy_config()`'s `certs_dir` parameter.

## Environment Setup

**Prerequisites:**
- Docker + Docker Compose v2, 2.24.4 or newer (`doctor` fails below it; the test
  override `docker-compose.test.yml` uses `!reset`/`!override` merge tags)
- `jq`, and `python3` with PyYAML (`start.sh` stops without `jq`, the `voipbin` CLI imports PyYAML)
- `mkcert` (required in internal mode) - for browser-trusted SSL certificates.
  `setup-host.sh` installs it; to install it yourself:
  ```bash
  sudo apt install mkcert && mkcert -install
  ```

The `./scripts/init.sh` script auto-generates `.env` with detected values. If `mkcert` is installed, it creates certificates signed by the mkcert CA; browsers trust them once that CA is in the trust store of your user (`setup-host.sh` or `mkcert -install`). Otherwise, it falls back to self-signed certificates, which `start.sh` replaces with mkcert ones in internal mode.

### Encryption keys for stored secrets

`MCP_SECRET_ENCRYPTION_KEYS` and `ENGINE_BASE_KEY_ENCRYPTION_KEYS` (both read by
ai-manager only) and `POPPY_ENCRYPTION_KEYS` (poppy-manager only) are generated by `init.sh` (`1:` plus `openssl rand -base64 32`,
one key each) and written to `.env`; the guided install then moves them to the
Komodo Variables `VOIPBIN__<name>` and `.env.komodo`. The repository never holds a value. They
are resolved by `ensure_encryption_keys` before `.env` is rewritten, so an
existing valid value survives `--yes` and `--force-reinit`, an empty one is
generated, and a malformed one is kept with a warning. A malformed value makes
the service that reads it refuse to start; an empty one lets it start, but MCP
server secrets and customer LLM keys then cannot be saved, and Poppy sign-in
cannot be turned on. poppy-manager also gets `API_PUBLIC_BASE_URL`, the same
value as api-manager: the Poppy issuers are below it and need port 443. Never print them:
log lines name the variable only. Losing a key makes what was stored under it
unreadable, which is why `.env`, and after a guided install also `.env.komodo`,
must be backed up. Tests generate their own
keys at run time; do not put a key in a fixture. The services no longer read
`AI_`, `EMAIL_`, `TTS_`, `TRANSCRIBE_`, `MESSAGE_`, `PIPECAT_` or
`BILLING_CONFIG_ENCRYPTION_KEYS` or `NUMBER_SECRET_ENCRYPTION_KEYS`: do not add
them back.

### Provider keys are environment variables

The platform provider keys (OpenAI, Gemini, SendGrid, Mailgun, MessageBird,
Telnyx, Twilio, AWS, ElevenLabs, xAI, Deepgram, Cartesia, OpenRouter, the MCP
OAuth apps) are read by the services from their container environment (the
monorepo's env-only model). `.env` holds the value (a key that was in `.env`
when Komodo was set up is now the Komodo Variable `VOIPBIN__<name>`) and
`docker-compose.yml.dist` passes it under the name the service reads, the same
name as the monorepo's production definition (`TWILIO_ACCOUNT_SID`,
`TWILIO_AUTH_TOKEN`, `TELNYX_API_KEY`, `MESSAGEBIRD_API_KEY`, `OPENAI_API_KEY`,
...), with an empty default. Nothing is stored in the database and there is no
`update keys` or key import step; to apply a changed key run `voipbin start`.
`tests/config.bats` lists the service and variable pairs; add a pair there when
a service gets a key. `OPTIONAL_PROVIDER_KEYS` in `scripts/voipbin-cli.py` only
drives the `status` rows (a value in `.env` is `set`, otherwise `empty`; a key
moved to a Komodo Variable also shows `empty`).

- The pipecat runner (`pipecat-script-runner`) is the reader of the voice AI
  platform keys and of `LOCAL_LLM_ENDPOINTS`; `pipecat-manager` gets none.
- Do not add a rename alias for an old name (`TWILIO_SID`, `TWILIO_TOKEN`,
  `AUTHTOKEN_TELNYX`, `ENGINE_KEY_CHATGPT`, ...): the install has no users on
  them and the services do not read them.
- `FCM_SERVICE_ACCOUNT_FILE` (push-manager) is a host path mounted read-only at
  `/run/secrets/fcm_service_account.json`; the default `/dev/null` is an empty
  file, which push-manager reads as "not configured" and still starts. Do not
  point it at the dummy GCP file: that parses as a service account.

### Call recording upload

`asterisk-call-proxy` and `asterisk-conference-proxy` (the `voip-asterisk-proxy` image) upload finished recordings to `recording/` in `RECORDING_BUCKET_NAME` (`GCP_BUCKET_NAME_MEDIA`). The key reaches them like it reaches the other Google services: the host file named by `GOOGLE_APPLICATION_CREDENTIALS` is mounted at `/tmp/google_service_account.json`. The proxy reads that file when `GOOGLE_APPLICATION_CREDENTIALS_JSON` is empty, and this install only uses the file. `asterisk-registrar-proxy` does not record. With the dummy key file only the upload fails. There is no new `.env` key. See the README section "Call recordings and file storage".

### Local speech sidecars

`localstt` and `localtts` are compose profiles (`local-stt`, `local-tts`), off
by default, pinned by digest to the version-tagged images of the monorepo's
`localstt` and `localtts` stacks (the `image_source_tags` value is
the version, not a commit). They have no `container_name`; services reach them
by service name, through `LOCAL_STT_ENDPOINT` and `LOCAL_TTS_ENDPOINT`. The
voice AI does not use them, and `tts-manager` and `transcribe-manager` still need
the Google key file. When each sidecar is used: see README.md "Local
speech-to-text and text-to-speech". The
`localtts` image carries GPL-3.0 components, which is why it stays opt-in and
only its own image is affected. Add a profile to `COMPOSE_PROFILES` by
appending, never by overwriting the existing value.

### `AMI_USERNAME`/`AMI_PASSWORD` are fixed, not random (VOIP-1329)

Unlike every other secret `init.sh` generates, `AMI_USERNAME`/`AMI_PASSWORD`
are always `asterisk`/`asterisk` — they must match the static account baked
into `voip-asterisk-call`/`-conference`/`-registrar`'s `manager.conf` (AMI)
and `ari.conf` (ARI). Nothing in those images' entrypoint scripts or
their deployment manifests templates AMI credentials from an env var, so
a randomly generated value here would authenticate as a user that doesn't
exist — breaking call origination/control via the `asterisk-*-proxy`
sidecars (AMI/ARI-to-RabbitMQ bridge) while SIP registration keeps working
fine (that path is pjsip + realtime MySQL, not AMI/ARI — `asterisk-registrar-proxy`
is just as broken by a credential mismatch as the other two).

Security note: AMI (port 5038) IS bound to `127.0.0.1` inside each asterisk
container's own namespace (`network_mode: "service:asterisk-*"` for the
proxy), but the same account is also the ARI credential, and ARI (port
8088, HTTP+websocket) listens on `0.0.0.0` in these images — reachable from
any other container on the internal `10.100.0.0/16` compose network, and
from the host. That exposure is a property of the images, not of this
value; randomizing `AMI_USERNAME`/`AMI_PASSWORD` cannot mitigate it and
only re-breaks authentication. Do not change these two values unless the
images themselves change what account they ship. Fixing the actual
exposure would mean the images shipping `http.conf` with
`bindaddr=127.0.0.1` (the proxy only ever reaches it via
`ARI_ADDRESS=localhost:8088` inside the shared network namespace, so this
would have zero functional impact) — out of scope for this repo (the
images are built and digest-pinned from `monorepo-voip`); track as a
follow-up ticket there rather than treating it as accepted forever.

**Existing installs**: an install created before VOIP-1329 has
`AMI_USERNAME=voipbin` plus a random `AMI_PASSWORD` sitting in `.env` and
stays silently broken (SIP registration works, calls fail) until manually
fixed — there is no automatic migration path like VOIP-1328's Step 6.5 (no
consumer of these two vars has a `${VAR:-asterisk}` fallback). To fix an
existing install: set `AMI_USERNAME=asterisk` and `AMI_PASSWORD=asterisk`
in `.env`, then `docker compose up -d --force-recreate asterisk-call-proxy
asterisk-conference-proxy asterisk-registrar-proxy` — only the three proxy
sidecars actually consume these vars (`asterisk-call`/`-conference`/`-registrar`
themselves don't), so recreating just the proxies is both sufficient and
avoids dropping active calls. The reverse direction is unsafe, though:
never recreate `asterisk-call`/`-conference`/`-registrar` alone without
also recreating its paired proxy — see the `network_mode: "service:"`
warning on `asterisk-call-proxy` in `docker-compose.yml`.

## DNS Configuration

> **Scope: internal mode (default).** This section describes the automatic
> `.voipbin.test` DNS the sandbox manages itself. In external mode DNS is
> operator-managed; see "Install Modes and AI-Install Contract" above.

VoIPBin uses the `.voipbin.test` domain (IANA reserved TLD per RFC 2606) for SIP routing. The setup scripts automatically configure DNS forwarding.

### Architecture

**Linux (CoreDNS on port 53, with fallback — VOIP-1275, VOIP-1285):**
```
Application / SIP Client
    ↓ DNS query
/etc/resolv.conf → 127.0.0.1 (primary), captured upstream(s) (fallback)
    ↓ (CoreDNS reachable)         ↓ (CoreDNS unreachable)
CoreDNS (Docker container,    original upstream DNS
port 53)                      (e.g. router/ISP resolver)
    ↓
api, admin, meet, talk → host IP; other *.voipbin.test names → Kamailio IP (from Corefile)
other queries  → 8.8.8.8 (forwarded)
```
`/etc/resolv.conf` is not a bare `nameserver 127.0.0.1` — a downed/
crashed CoreDNS container previously meant *all* host DNS resolution
failed, not just `*.voipbin.test` (VOIP-1285). It now also carries up to
two upstream nameservers captured at install time (from
`/run/systemd/resolve/resolv.conf` when systemd-resolved is active, else
the pre-existing `/etc/resolv.conf`, else a hardcoded `8.8.8.8`/`8.8.4.4`
fallback) plus `options timeout:1 attempts:2` to bound worst-case latency
if CoreDNS is up but unresponsive. **Known residual limitation**: on
systemd-resolved hosts, this script takes over `/etc/resolv.conf` from
systemd-resolved directly (not a scoped/cooperative handoff); a
systemd-resolved restart triggered by something unrelated to this script
(netplan/NetworkManager reconnect, suspend/resume) can still revert the
file. `sudo ./scripts/setup-dns.sh --uninstall` is the supported way back
to systemd-resolved-managed DNS.

**macOS (/etc/resolver):**
```
Application / SIP Client
    ↓ DNS query for *.voipbin.test
macOS resolver
    ↓ routes .voipbin.test queries (config: /etc/resolver/voipbin.test)
CoreDNS (Docker container, port 53)
    ↓ wildcard response
Returns the host IP for web names, the Kamailio IP for all others (from config/coredns/Corefile)
```

### Key Files

| File | Purpose |
|------|---------|
| `/etc/resolv.conf` | Linux: Points to 127.0.0.1 (CoreDNS), plus fallback nameservers |
| `/etc/resolv.conf.voipbin-backup` | Linux: Backup of original resolv.conf |
| `/etc/resolv.conf.voipbin-upstreams` | Linux: Captured fallback upstream nameservers (VOIP-1285) |
| `/etc/resolver/voipbin.test` | macOS: Routes .voipbin.test to CoreDNS |
| `config/coredns/Corefile` | CoreDNS config (wildcard + forwarding) |

### Troubleshooting DNS

```bash
# Check CoreDNS is running
docker ps | grep voipbin-dns

# Test CoreDNS directly
dig @127.0.0.1 voipbin.test

# Test system DNS resolution
dig voipbin.test
ping reg.voipbin.test

# Linux: Check resolv.conf
cat /etc/resolv.conf  # Should show nameserver 127.0.0.1 first, then fallback upstream(s)

# Linux: Check backup exists
cat /etc/resolv.conf.voipbin-backup

# Linux: Check captured fallback upstreams
cat /etc/resolv.conf.voipbin-upstreams

# macOS: Check config
cat /etc/resolver/voipbin.test

# Configure DNS forwarding again (does not write the Corefile)
sudo ./scripts/setup-dns.sh

# Rewrite the Corefile and restart CoreDNS if it is running
sudo ./scripts/setup-dns.sh --regenerate
```

### Configuring SIP Devices on Your Network

SIP phones and softphones on your LAN can use the sandbox's DNS server to resolve `*.voipbin.test` domains:

1. **Find your host IP** (`sudo grep -hs '^HOST_EXTERNAL_IP=' .env .env.komodo`, e.g., `192.168.45.152`)

2. **Configure your SIP device's DNS** to point to that IP:
   - DNS Server: `192.168.45.152` (your host IP)

3. **Configure SIP registration:**
   - SIP domain: `{customer_id}.reg.voipbin.test` (`sip.voipbin.test` can be the outbound proxy)
   - The device will resolve this to Kamailio's IP automatically

This works because CoreDNS listens on the host's LAN IP, not just localhost.

### Removing DNS Configuration

To completely remove the DNS configuration:
```bash
sudo ./scripts/setup-dns.sh --uninstall
# or
voipbin> clean --dns
```

This restores:
- Linux: Original `/etc/resolv.conf` from backup
- macOS: Removes `/etc/resolver/voipbin.test`

Key variables (after a guided install the ones the containers use are in the Komodo
Variables `VOIPBIN__<name>` and `.env.komodo`, not in `.env`):

| Variable | Purpose |
|----------|---------|
| `DOMAIN_MODE` | Install mode: `internal` (default) or `external`. Written by init.sh; a missing key means internal (legacy rule) |
| `COMPOSE_PROFILES` | Docker compose profile set read from `.env`: `internal-dns` in internal mode (enables coredns), `web-proxy` when `--web-reverse-proxy` was used (enables Caddy, VOIP-1325), empty otherwise. Always present; a shell-exported value that contradicts `.env` fails fast |
| `TLS_MODE` | `mkcert`, `selfsigned` or `byo`. Set by init.sh (`--tls`); `byo` certificates are managed only by `install-certs.sh` and never auto-regenerated |
| `WEB_REVERSE_PROXY` | `true` when `init.sh --web-reverse-proxy` was used (external + byo only, VOIP-1325); `false` otherwise. Gates the Caddy `web-proxy` compose profile and `install-certs.sh`'s admin/meet/talk SAN requirement (and hook warning) — see "Web reverse proxy" above |
| `BASE_DOMAIN` | The base domain the other 11 domain values are composed from. Set by `init.sh` (`--mode external --domain`); do not edit it by hand, and the derived ones only where README.md or .env.template tells you to; see "Caveat: mode/domain switching" above |
| `GOOGLE_APPLICATION_CREDENTIALS` | Path to GCP service account JSON; `tts-manager` and `transcribe-manager` need a key file from a real Google Cloud project |
| `API_SSL_CERT_BASE64` / `API_SSL_PRIVKEY_BASE64` | Base64-encoded TLS certs for API |
| `OPENAI_API_KEY` | AI/chatbot features |
| `TWILIO_ACCOUNT_SID` / `TWILIO_AUTH_TOKEN` | Twilio (number-manager, message-manager), passed to the services as environment variables |
| `TELNYX_API_KEY` / `TELNYX_CONNECTION_ID` / `TELNYX_PROFILE_ID` | Telnyx phone numbers (number-manager, all three) and SMS (message-manager, the API key only), passed to the services as environment variables |
| `SENDGRID_API_KEY` / `MAILGUN_API_KEY` | Email delivery |
| `AWS_ACCESS_KEY` / `AWS_SECRET_KEY` | AWS Transcribe (live transcription) and Polly (batch speech fallback); neither replaces the Google key file |
| `DOMAIN_NAME_EXTENSION` | SIP domain suffix for extensions (default: `reg.voipbin.test`) |
| `HOST_EXTERNAL_IP` | Host's LAN IP (auto-detected); web-facing domains (api/admin/meet/talk.voipbin.test) resolve here, Docker's published host ports route to the right service |
| `KAMAILIO_EXTERNAL_IP` | Kamailio's dedicated external IP for SIP signaling (auto-generated, MUST differ from host) |
| `RTPENGINE_EXTERNAL_IP` | RTPEngine's dedicated external IP for RTP media (auto-generated) |
| `EXTERNAL_IP_PINNED` | `true` when `KAMAILIO_EXTERNAL_IP`/`RTPENGINE_EXTERNAL_IP` were set explicitly via `init.sh --kamailio-ip`/`--rtpengine-ip` (hosting-provider-registered routed IPs — see README.md "Hosting-provider routed IPs"). `false` (default) means the classic host+8-offset auto-generation applies and is safe to recompute on host-IP change |
| `BASE_HOSTNAME` | Base hostname for frontend apps (default: `voipbin.test`) |
| `API_URL` | API endpoint URL for admin/talk (default: `https://api.voipbin.test:8443/`) |
| `WEBSOCKET_URL` | WebSocket URL for admin/talk (default: `wss://api.voipbin.test:8443/v1.0/ws`) |
| `REGISTRAR_URL` | SIP registrar WebSocket URL for talk (default: `wss://reg.voipbin.test`; a newer square-talk may connect to this host as is) |
| `REGISTRAR_DOMAIN` | SIP registrar domain for admin/talk (default: `reg.voipbin.test`) |
| `CONFERENCE_URL` | Conference WebSocket URL for meet (default: `wss://conference.voipbin.test`) |
| `CONFERENCE_DOMAIN` | Conference domain for meet (default: `conference.voipbin.test`) |

## VoIP Network Configuration

The VoIP stack uses a combination of Docker networks and host network interfaces for SIP/RTP traffic.

### Why Kamailio Needs a Different IP

**Important:** Kamailio MUST use a different IP than the host machine to avoid SIP loop detection. When you test SIP calls from the host:

- If Kamailio uses the same IP as the host → Kamailio sees the source IP matches its own → Drops the request as a "loop"
- If Kamailio uses a different IP → Request is processed normally

The `init` script derives the Kamailio IP from the host IP (last octet + 8) without checking that the address is free. If it is not yours to use, pass `--kamailio-ip` and `--rtpengine-ip`.

### Network Architecture

```
Docker Network:
└── default (10.100.0.0/16)         # All services
    ├── api-manager: service-name DNS (no fixed IP — removed in the
    │                 Phase 1 horizontal-scale change, 2026-07-05)
    ├── square-admin: service-name DNS (no fixed IP — removed Phase 1)
    ├── square-meet: service-name DNS (no fixed IP — removed Phase 1)
    ├── square-talk: service-name DNS (no fixed IP — removed Phase 1)
    ├── kamailio-int: 10.100.0.200
    ├── rtpengine-int: 10.100.0.201
    ├── ast-call: 10.100.0.210
    ├── ast-registrar: 10.100.0.211
    └── ast-conf: 10.100.0.212

Host Network (veth pairs, VOIP-1331 - see "Internal Interfaces" below):
├── kamailio-int (10.100.0.200)     # Kamailio internal communication
└── rtpengine-int (10.100.0.201)    # RTPEngine internal communication

External (host's physical interface):
├── HOST_EXTERNAL_IP (e.g., 192.168.45.152)        # Host's primary IP
├── KAMAILIO_EXTERNAL_IP (e.g., 192.168.45.160)    # Kamailio's dedicated IP (SIP signaling)
└── RTPENGINE_EXTERNAL_IP (e.g., 192.168.45.161)   # RTPEngine's dedicated IP (RTP media)

NOTE: api-manager/admin/meet/talk no longer have dedicated per-service
EXTERNAL_IP/iptables forwarding — they are reached directly via Docker's
published host ports (3003/3004/3005/8443) and resolve to HOST_EXTERNAL_IP
via CoreDNS, same as before this change but without the intermediate fixed
internal IP hop.
```

### DNS Resolution

| Domain | Resolves To | Purpose |
|--------|-------------|---------|
| api.voipbin.test | HOST_EXTERNAL_IP | API Manager (published host port 8443 → api-manager) |
| admin.voipbin.test | HOST_EXTERNAL_IP | Admin Console (published host port 3003 → square-admin) |
| meet.voipbin.test | HOST_EXTERNAL_IP | Meet (published host port 3004 → square-meet) |
| talk.voipbin.test | HOST_EXTERNAL_IP | Talk (published host port 3005 → square-talk) |
| sip.voipbin.test | KAMAILIO_EXTERNAL_IP | SIP proxy |
| pstn.voipbin.test | KAMAILIO_EXTERNAL_IP | PSTN gateway |
| trunk.voipbin.test | KAMAILIO_EXTERNAL_IP | SIP trunking |
| *.trunk.voipbin.test | KAMAILIO_EXTERNAL_IP | Address of each SIP trunk (`<domain_name>.trunk.voipbin.test`) |
| *.reg.voipbin.test | KAMAILIO_EXTERNAL_IP | SIP registration |

**External IP Architecture:**
```
Web client → HOST_EXTERNAL_IP:published port
                      ↓ Docker port publishing
                  service container:port

SIP client → KAMAILIO_EXTERNAL_IP:5060 (Kamailio, host network)

Examples:
  api.voipbin.test:8443   → api-manager:443
  admin.voipbin.test:3003 → square-admin:80
  meet.voipbin.test:3004  → square-meet:80
  talk.voipbin.test:3005  → square-talk:80
```

### Internal Interfaces

The `setup-voip-network.sh` script creates **veth pairs** (VOIP-1331) that
bridge Docker's internal network to the host, one end enslaved directly to
the compose bridge (`master` set to the bridge, same as any container's own
veth attachment) and the other kept in the host namespace with the static
IP:

- **kamailio-int** (10.100.0.200): Allows Kamailio to communicate with containerized services
- **rtpengine-int** (10.100.0.201): Allows RTPEngine to communicate with containerized services

**Not macvlan** (pre-VOIP-1331 design): these were originally macvlan
interfaces with the bridge itself as their parent. That has a kernel-level
asymmetry — new inbound TCP connections from other bridge ports (i.e. from
containers) to the macvlan child are silently dropped (frame reaches the
bridge, never arrives at the macvlan child; confirmed with tcpdump), while
macvlan-initiated traffic works fine. This silently broke `asterisk-call`'s
outbound INVITE to Kamailio: call-manager could create the ARI channel, but
the SIP packet never left the host, and the call would time out with no
error on the Asterisk side. A veth pair has no such asymmetry — from the
bridge's perspective it's indistinguishable from any other container's own
network attachment.

### Interactive CLI start screen (TUI)

`scripts/voipbin-cli.py` draws a start screen only in the no-argument REPL
and only when `tui_wanted()` is true: stdin and stdout are terminals,
`NO_COLOR` is unset, `TERM` is not `dumb`, stdout is UTF-8, and the terminal
has at least 8 rows (checked again for every prompt; a shorter terminal gets
the plain `voipbin> ` prompt for that prompt). Otherwise `show_welcome_dashboard()`
and the classic prompt run unchanged. Commands run with arguments never
touch the TUI code, so their output and exit codes are unchanged.

- Pure functions (unit-tested): `tui_wanted`, `visible_len`, `clip`,
  `read_release_version`, `render_header`, `render_notice`, `render_statusbar`,
  `render_frame`, `parse_slash`. `tui_collect_info()` reuses
  `detect_dashboard_state()` and `get_quick_status()` and adds only
  `DOMAIN_MODE` from `.env`; only state, counts, mode and directory are
  displayed, never a `.env` value such as a password or key.
- `tui_read_line()` draws the 5-line frame (rule, input, rule, two status
  lines), moves the cursor back to the input row with relative cursor
  movement (no alternate screen), and tidies the frame after Enter, Ctrl+C
  and Ctrl+D. The prompt keeps readline's `\001`/`\002` ANSI wrapping.
  A resize while typing can leave a stale rule in the scrollback; the next
  prompt is drawn at the new width.
- The header is pinned to the top of the terminal, like a
  fixed title bar: `tui_pin_start()` draws it and sets a scroll region
  (DECSTBM) below it, so command output and the input frame scroll under it
  and the header stays. The logo header is the six-line `TUI_ICON` phone (quadrant, half and full blocks) with
  the title, state, directory and tagline beside it (the plain welcome
  screen keeps `LOGO_LINES`/`get_logo()`); a closing rule separates it from
  the scrolling part. It needs `TUI_FULL_MIN_WIDTH` (60) columns and
  `len(TUI_ICON) + 1 + TUI_FRAME_ROWS + TUI_MIN_OUTPUT_ROWS` (17) rows; from
  14 rows only the three info lines are pinned; narrower or shorter
  terminals (and under `TUI_MIN_HEIGHT`) keep the old behavior, the three
  info lines printed once at start. The icon is the only drawing: change
  `TUI_ICON` (block characters and spaces, every row padded to one width) and every
  size follows. `█▄▀▌` are East Asian ambiguous-width characters, so a CJK
  locale may draw them two columns wide, and a font without the quadrant
  blocks (U+2596 to U+259F) can show them empty.
- Pinning lives in `_PIN` and the `tui_pin_*` functions. Nothing is written
  before `tui_pin_start()` (called only for the terminal REPL), so pipes,
  `NO_COLOR`, `TERM=dumb`, commands with arguments and the plain prompt never
  see the escape sequences. `repl_loop` calls `tui_pin_refresh()` before every
  prompt: a new terminal size clears the region and redraws (like `/clear`), the
  same size only repaints the header, which also repairs a region that an
  external tool reset. `/clear` (`cmd_clear`) erases only the region and not
  the scrollback. A resize while the prompt waits repaints the header in
  place (the input line is not touched); the rest is done at the next prompt.
  The region is released by `tui_pin_close()` from the REPL's `finally`,
  `atexit` and just before `update` re-executes the CLI; SIGTERM and SIGHUP
  become `SystemExit` (exit code 128+n, an `os.system` child may outlive it) so
  that the `finally` runs; an ignored SIGHUP stays ignored. SIGKILL cannot be
  caught: run `reset` if the terminal is left with a scroll region. When the
  region is released the header stays on screen and scrolls away with the
  shell's own output.
- Known limits: a tool that clears the whole screen and homes the cursor
  (none in this repo) can leave the next input frame over the header until the
  next prompt repaints it; a terminal may drop lines scrolled out of a
  region from its scrollback (tmux keeps them); a resize while the prompt waits (or a drop below the pinned height) can leave
  a piece of the old frame rule on screen until the next prompt; a SIGWINCH that
  arrives while a prompt is being redrawn is applied at the next prompt; libedit (macOS)
  readline was not tested.
- The status bar is refreshed once at start and after the commands in
  `TUI_STATE_CHANGING` (never polled). The header shows a version only when
  `CHANGELOG.md` has a released `## [vX.Y.Z]` section; `/version` is still the
  pinned-image table.
- Slash commands (`TUI_SLASH_COMMANDS`) are translated to the plain command
  by `parse_slash()` in `repl_loop()`; they are not interpreted when the TUI
  is off or inside a context (`ast`, `kam`, `db`, `api`). `cli.tui_on` makes
  `help` and Tab completion aware of them.
- Tests: `tests/test_cli_mode.py` (`test_tui_*`), including a pseudo-terminal
  session and a pipe/NO_COLOR/TERM=dumb fallback run.

### CLI Commands

```bash
# Show network configuration status (reads the addresses from .env only, so
# after a guided install they show as not set)
sudo ./voipbin network status

# Setup VoIP network interfaces
sudo ./voipbin network setup

# Also add this secondary address to the host. .env is not changed, so Kamailio
# does not use it until you follow "Manual IP Configuration" below
sudo ./voipbin network setup --external-ip 192.168.45.160

# Teardown network interfaces
sudo ./voipbin network teardown

# Check DNS resolution (expected addresses also come from .env only, so after a
# guided install these can report a mismatch although the names resolve)
sudo ./voipbin dns status
sudo ./voipbin dns test
```

### Manual IP Configuration

If you need to change external IPs after initialization:

```bash
# Edit .env (after a guided install: change the Komodo Variables
# VOIPBIN__<name> and the same lines in .env.komodo instead)
nano .env
# Change any of:
#   KAMAILIO_EXTERNAL_IP=192.168.45.xxx
#   RTPENGINE_EXTERNAL_IP=192.168.45.xxx

# Add the addresses to the host, regenerate the DNS configuration, and recreate
# Kamailio and RTPEngine (restart does not read the new values)
sudo ./voipbin network setup
sudo ./voipbin dns regenerate
sudo ./voipbin start
```

### Dynamic IP Detection (After Reboot/Network Change)

The sandbox automatically detects when your host IP changes (e.g., after reboot, hibernate, or network switch) and regenerates all necessary configurations.

**What gets updated automatically:**
- `HOST_EXTERNAL_IP`, `KAMAILIO_EXTERNAL_IP` and `RTPENGINE_EXTERNAL_IP` (in `.env`, or after a guided install in the Komodo Variables and `.env.komodo`; the last two stay as they are when `EXTERNAL_IP_PINNED=true`)
- CoreDNS Corefile with new IP addresses
- The API certificate with the new IP in SAN (Subject Alternative Name), not with `TLS_MODE=byo`
- Base64-encoded certificates in the same place (`API_SSL_CERT_BASE64`, etc.)
- api-manager container is recreated (not just restarted) to pick up new certificates

**When automatic detection happens:**
- `./scripts/start.sh` - checks at startup
- `sudo ./voipbin dns regenerate` - always rewrites the Corefile; updates the addresses and certificates only when the IP changed
- `sudo ./voipbin network setup` - checks during network setup

**Manual verification:**
```bash
# Compare the current IP with the configured one
ip route get 8.8.8.8 | grep -oP 'src \K\S+'              # Current IP
sudo grep -hs '^HOST_EXTERNAL_IP=' .env .env.komodo      # Configured IP

# After a host IP change (also when `start` already detected it): update the
# addresses and the DNS configuration, and the certificate if the new IP was not
# applied yet, add the new addresses to the host, then recreate the containers
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin network setup
sudo ./voipbin start

# Rewrite the Corefile and restart CoreDNS if it is running. If the IP changed, this also updates the
# addresses and the certificate, but does not add the addresses to the host
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin dns regenerate
```

**Note:** `CAROOT` makes mkcert sign with your own CA. With plain `sudo` it uses the CA of root, which your browser does not trust, and the browser shows `ERR_CERT_AUTHORITY_INVALID`. The commands need mkcert: without it they stop after the new addresses are saved, the certificate keeps the old IP, and running them again does not create it. To create the certificates again in both cases, install mkcert (`sudo ./scripts/setup-host.sh`), run `sudo rm certs/api/cert.pem`, `sudo ./voipbin network setup` (adds the new addresses to the host), `sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start` and `sudo ./voipbin restart kamailio`. Your own certificate (`TLS_MODE=byo`) is never replaced: do not delete it, renew it with `install-certs.sh`.

## Architecture

### Infrastructure Services

| Service | Container | Ports | Purpose |
|---------|-----------|-------|---------|
| `db` | voipbin-db | 3306 (127.0.0.1) | MySQL (`bin_manager` and `asterisk`) |
| `redis` | voipbin-redis | 6379 (127.0.0.1, `REDIS_PASSWORD`) | Cache and session storage |
| `rabbitmq` | (no container_name — use `docker compose ps rabbitmq`) | 5672 (`DATA_BIND_ADDRESS`, default 127.0.0.1), 15672 (127.0.0.1 only) | Message broker with delayed exchange plugin |
| `coredns` | voipbin-dns | 53 | DNS server (*.voipbin.test + forwarding) |
| `postgres` | voipbin-postgres | - (not published) | PostgreSQL + pgvector, rag-manager's vector store |
| `clickhouse` | voipbin-clickhouse | - (not published) | ClickHouse, timeline-manager's analytics backend |

`postgres` and `clickhouse` are deliberately not published to the host: each has
a single in-stack consumer, so keeping them internal shrinks the surface. Debug
them with `docker exec` instead:

```bash
docker exec -it voipbin-postgres psql -U voipbin -d bin_manager
docker exec -it voipbin-clickhouse clickhouse-client
```

Both services run their consumer's migrations at that consumer's startup
(rag-manager and timeline-manager each embed golang-migrate), so there is no
sandbox-side migration step for either. timeline-manager also applies its own
MySQL migrations to `bin_manager` (version table `timeline_schema_migrations`)
because its compose entry sets `DATABASE_DSN`; that table is deliberately not in
`SERVICE_SCHEMA_TABLES` (see the comment above that list in `scripts/common.sh`).

### VoIP Stack

| Service | Container | Ports | Purpose |
|---------|-----------|-------|---------|
| `kamailio` | voipbin-kamailio | 5060/udp+tcp | SIP proxy and routing |
| `asterisk-registrar` | voipbin-ast-registrar | 5060 on the compose network (10.100.0.211), 10200-10250/udp | SIP registration (realtime DB) |
| `asterisk-call` | voipbin-ast-call | 5060 on the compose network (10.100.0.210), 10000-10050/udp | Call server |
| `asterisk-call-proxy` | (no container_name — use `docker compose ps asterisk-call-proxy`) | - | ARI/AMI bridge to RabbitMQ |

### Manager Services

The manager services follow this pattern:
- Connect to MySQL via `DATABASE_DSN` (`registrar-manager` uses `DATABASE_DSN_BIN` and `DATABASE_DSN_ASTERISK`; `rag-manager` uses PostgreSQL via `POSTGRESQL_DSN` instead)
- Connect to RabbitMQ via `RABBITMQ_ADDRESS`
- Connect to Redis via `REDIS_ADDRESS` (password from `REDIS_PASSWORD`; Kamailio reads it as `REDIS_CACHE_PASSWORD`), except `hook-manager`, `push-manager`, `rag-manager` and `timeline-manager`
- Expose Prometheus metrics on `:2112/metrics`

Key services:
- `api-manager` (port 8443) - External REST API gateway
- `customer-manager` - Customer and access key management
- `call-manager` - Call routing and control
- `flow-manager` - Workflow execution engine
- `billing-manager` - Usage tracking
- `registrar-manager` - SIP registration, extensions and trunks
- `contact-manager` - Contact management
- `direct-manager` - Direct (per-entity addressable endpoint) records; agent-manager
  RPCs it during agent creation, so admin-agent bootstrap depends on it
- `poppy-manager` - Poppy configurations, signing keys and agent sign-in (RabbitMQ RPC only)
- `webchat-manager` - Webchat widgets and sessions (the user-facing websocket
  lives in api-manager)
- `rag-manager` - RAG (Retrieval Augmented Generation) knowledge base, backed by
  the local `postgres` (pgvector) service. **It runs with the placeholder GCP
  values init.sh writes, but RAG ingestion/query requires a real GCP project and
  service-account key** — embedding calls fail at Vertex AI / GCS until you
  replace `GCP_PROJECT_ID` / `GCP_BUCKET_NAME_MEDIA` and
  `GOOGLE_APPLICATION_CREDENTIALS` in `.env` (in the `VOIPBIN__` Komodo
  Variables on a Komodo install). Uploaded files also need `GCP_BUCKET_NAME_TMP`
  (empty by default; set it in `.env`, or in the Variable
  `VOIPBIN__GCP_BUCKET_NAME_TMP` if a Komodo install has it)
- `timeline-manager` - Call timeline analytics, backed by the local `clickhouse`
  service
- `schedule-manager` - Platform-internal cron (VOIP-1281): number renewal,
  execution-audit retention, and a nightly in-stack DB backup, all DB-scheduled
  and dispatched via RabbitMQ RPC like every other manager — no external
  CronJob or host crontab. See README.md "Scheduled Jobs" for the
  seeded schedules, `schedule-control` CLI, and the host-side gaps (offsite
  backup copy, host OS maintenance) that stay operator-owned by design.
  The scheduled DB backup runs via `mariadb-dump` (see `pkg/backuphandler`),
  hence the healthcheck now uses `curl` rather than `wget`.
- `pipecat-manager` - now ships with a `pipecat-script-runner` sidecar (the
  Python Pipecat pipeline process, `network_mode: "service:pipecat-manager"`)
  — always restarted together, see the VOIP-1237-style orphan-hazard comment
  on that service in `docker-compose.yml.dist` and `scripts/voipbin-cli.py`'s
  `SIDECAR_PAIRS`.
- `tts-manager` - now ships with a `tts-manager-http` sidecar (plain Python
  `http.server` over the `shared-data` volume) that serves the batch-TTS wav
  files Asterisk fetches. `tts-manager` needs a Google service-account key file
  at `GOOGLE_APPLICATION_CREDENTIALS`: with the dummy file `init.sh` writes it
  keeps restarting (on a Komodo install the path is the Variable
  `VOIPBIN__GOOGLE_APPLICATION_CREDENTIALS`, not `.env`). `transcribe-manager` starts with the dummy file, but
  transcription does not work. AWS Polly is a fallback for batch synthesis only
  once the service is up. See README.md "Known Limitations".

### Frontend

| Service | Container | Access | Purpose |
|---------|-----------|--------|---------|
| `square-admin` | (no container_name — use `docker compose ps square-admin`) | published host port 3003 | Admin dashboard UI |
| `square-meet` | (no container_name — use `docker compose ps square-meet`) | published host port 3004 | Voice conferencing |
| `square-talk` | voipbin-talk | published host port 3005 | Voice client |

**Note:** `square-admin`, `square-meet` and the asterisk proxy sidecars have no
container_name pin (removed in the horizontal-scale-architecture Phase 1
change, 2026-07-05); no other service refers to them by a fixed name.
Use `docker compose logs -f <service>` / `docker compose ps <service>`
(service name, not container name) for these going forward. `square-talk`
(`voipbin-talk`), `api-manager` (`voipbin-api-mgr`) and the services that
ops scripts reference (e.g. `voipbin-db`, `voipbin-customer-mgr`)
have a container_name.

Each frontend service is reached via its published Docker host port and
resolves through CoreDNS to HOST_EXTERNAL_IP (see DNS Resolution section).

## Web Access

Web services resolve to HOST_EXTERNAL_IP via CoreDNS; Docker's published
host ports route to the correct container (no per-service dedicated
external IP or iptables forwarding — removed in Phase 1, see DNS
Resolution section above):

| Service | URL | Published Host Port |
|---------|-----|---------------------|
| API Manager | https://api.voipbin.test:8443 | 8443 → api-manager:443 |
| Admin Console | http://admin.voipbin.test:3003 | 3003 → square-admin:80 |
| Meet | http://meet.voipbin.test:3004 | 3004 → square-meet:80 |
| Talk | http://talk.voipbin.test:3005 | 3005 → square-talk:80 |

SIP services (sip.voipbin.test, pstn.voipbin.test, etc.) resolve to KAMAILIO_EXTERNAL_IP.

**Check configured IPs** (run in `install/`; `network status` and `dns status` read `.env` only, so after a guided install they do not show the configured addresses):
```bash
sudo grep -hs '^[A-Z]*_EXTERNAL_IP=' .env .env.komodo
```

### SSL Certificate Trust (Important!)

When using self-signed certificates, browsers block API requests from the Admin Console because the certificate is not trusted. **You must manually accept the API certificate first:**

1. Open a new browser tab and navigate to: `https://api.voipbin.test:8443`
2. You'll see a "Your connection is not private" warning
3. Click **"Advanced"** → **"Proceed to api.voipbin.test (unsafe)"**
4. You should see a JSON response or error page from the API
5. Now go to `http://admin.voipbin.test:3003` and login will work

**Note:** This step is required because browser fetch/XHR requests don't show certificate acceptance prompts - they fail silently with `ERR_CERT_AUTHORITY_INVALID`.

### Browser-Trusted Certificates (Recommended)

To avoid the manual certificate acceptance step, use `mkcert` (internal mode; bring-your-own certificates are managed with `install-certs.sh`):

```bash
# Install mkcert and trust its CA for your user (internal mode, safe to repeat)
sudo ./scripts/setup-host.sh

# Replaces all certificates with mkcert ones when the API certificate is missing or
# not signed by an mkcert CA. To replace them in any other case: sudo rm certs/api/cert.pem first
./scripts/start.sh
sudo ./voipbin restart kamailio

# Restart browser
```

Do not delete `certs/` and re-run `init` for this: `init` creates a new `.env` with new secrets, and a Komodo-managed install refuses it.

After this, your browsers on this host trust `https://api.voipbin.test:8443`, provided your own CA signed the certificate (not the one of root, which a plain `sudo ./voipbin start` uses). A browser on another machine does not.

## Test Data Setup

The `start.sh` script creates a test account on first run when opted in via `VOIPBIN_SANDBOX_DEV_SEED=true` (off by default):
- **Customer:** admin@localhost (login: admin@localhost / admin@localhost)
- **Extensions:** 1000, 2000, 3000 (passwords: pass1000, pass2000, pass3000)

**IMPORTANT: Never modify the database directly. Always use CLIs and APIs.**

### Manual Setup (if needed)

If you need to recreate test data after a reset:

```bash
./scripts/setup_test_customer.sh
```

### Manual Setup Steps

#### 1. Create Customer

```bash
# List existing customers
docker exec voipbin-customer-mgr /app/bin/customer-control customer list

# Create new customer (agent-manager auto-creates admin agent with random password)
docker exec voipbin-customer-mgr /app/bin/customer-control customer create \
  --name "Test Customer" \
  --email "admin@localhost"
```

#### 2. Get Customer ID and Set Admin Password

The admin agent is created automatically by agent-manager with a random unusable password.
You must set the password explicitly using `agent-control`.

```bash
# Get customer ID
CUSTOMER_ID=$(docker exec voipbin-customer-mgr /app/bin/customer-control customer list 2>/dev/null \
  | jq -r '.[] | select(.email == "admin@localhost") | .id')

# Wait for agent-manager to process the event (takes a few seconds via RabbitMQ)
sleep 5

# Get admin agent ID
AGENT_ID=$(docker exec voipbin-agent-mgr /app/bin/agent-control agent list \
  --customer-id "$CUSTOMER_ID" 2>/dev/null | jq -r '.[0].id')

# Set admin password
docker exec voipbin-agent-mgr /app/bin/agent-control agent update-password \
  --id "$AGENT_ID" \
  --password "admin@localhost"
```

#### 3. Login to Get JWT Token

```bash
# Login with admin credentials
curl -sk -X POST https://localhost:8443/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username": "admin@localhost", "password": "admin@localhost"}'

# Response contains: {"username": "...", "token": "JWT_TOKEN_HERE"}
```

#### 4. Create Extensions via API

```bash
TOKEN="<jwt_token_from_step_3>"

# Create extension
curl -sk -X POST https://localhost:8443/v1.0/extensions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer $TOKEN" \
  -d '{"extension": "2000", "password": "pass2000", "name": "Extension 2000"}'
```

#### 5. Create API Key via CLI

```bash
docker exec voipbin-customer-mgr /app/bin/customer-control accesskey create \
  --customer-id "$CUSTOMER_ID" \
  --name "API Key" \
  --detail "For testing" \
  --expire 87600h
```

#### 6. Get Customer ID

```bash
curl -sk -X GET https://localhost:8443/v1.0/customer \
  -H "Authorization: Bearer $TOKEN"

# "id" in the response is the customer ID needed for the SIP domain
```

### SIP Domain Format

All SIP requests from external clients must use the correct domain for Kamailio routing:

```
{customer_id}.reg.voipbin.test
```

Example: `9e75d9a8-c289-4104-9ea6-8f6e238501f4.reg.voipbin.test`

**Important**: `init.sh` sets `DOMAIN_NAME_EXTENSION` to `reg.<base domain>`; do not edit it by hand. The registrar-manager uses this to generate the full domain `{customer_id}.reg.voipbin.test`.

**Troubleshooting**: If extensions are created with wrong domain (e.g., `.voipbin.test` instead of `.reg.voipbin.test`):
1. Check for shell environment variables overriding `.env`: `env | grep DOMAIN_NAME`
2. Unset any conflicting vars: `unset DOMAIN_NAME_EXTENSION DOMAIN_NAME_TRUNK`
3. Verify docker compose sees correct values: `docker compose config | grep DOMAIN`
4. Recreate registrar-manager: `docker compose rm -fsv registrar-manager && docker compose up -d registrar-manager`
5. Delete and recreate extensions via API to regenerate with correct domain

## Common Operations

```bash
# Recreate a specific service after you changed its image or environment
# (the compose file has no build section; images come from the registry)
sudo ./voipbin start api-manager

# Access MySQL (for debugging only - don't modify data directly)
docker exec -it voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager'

# Access RabbitMQ management UI
# Open http://localhost:15672 (credentials: RABBITMQ_DEFAULT_USER/RABBITMQ_DEFAULT_PASS in .env, or in .env.komodo after a guided install)
# The UI is bound to 127.0.0.1 only; from another machine use: ssh -L 15672:127.0.0.1:15672 <host>

# Check service health
docker compose ps
docker exec voipbin-ast-call asterisk -rx "core show help"

# View Asterisk CLI
docker exec -it voipbin-ast-call asterisk -rvvv

# View Kamailio logs
docker logs -f voipbin-kamailio

# Check PJSIP endpoints (asterisk-registrar uses realtime DB - no reload needed)
docker exec voipbin-ast-registrar asterisk -rx "pjsip show endpoints"
```

## Service Dependencies

```
db, redis, rabbitmq (infrastructure)
    └── Manager services depend on these (rag-manager: rabbitmq and postgres; push-manager and timeline-manager: no redis)
        └── asterisk-call-proxy depends on asterisk-call
            └── call-manager depends on asterisk-call-proxy
                └── square-admin depends on api-manager
```

## Volumes

| Volume | Purpose |
|--------|---------|
| `db_data` | MySQL data persistence |
| `postgres_data` | PostgreSQL/pgvector data persistence (rag-manager) |
| `clickhouse_data` | ClickHouse data persistence (timeline-manager) |
| `asterisk-call-recording` | Call recordings |
| `shared-data` | Batch-TTS wav files shared between `tts-manager` and its `tts-manager-http` sidecar |

## Running the Test Suite

`install/tests/` has an automated bats + plain-Python-assert suite
separate from the manual SIP call testing below — see
`install/tests/README.md` for the bats breakdown. Run it before touching
`init.sh`, `common.sh`, or `.env.template`:

```bash
bats tests/*.bats
python3 tests/test_cli_mode.py   # plain asserts, run directly — not via pytest
python3 tests/test_prepare_customer.py   # scripts/prepare-customer.py (also run by tests/prepare-customer.bats)
```

## Testing Extension-to-Extension Calls

### SIP Registration Test

```bash
# Register extension (use customer_id from setup)
python3 scripts/softphone.py 2000 pass2000 \
  --server sip.voipbin.test \
  --customer-id <customer_id>

# Verify registration in Asterisk
docker exec voipbin-ast-registrar asterisk -rx "pjsip show contacts"
```

### Test Call Script

```bash
# Run test call from 2000 to 3000 (without the variable a built-in example ID is used)
VOIPBIN_CUSTOMER_ID=<customer_id> python3 scripts/test_call.py
```

### SIP Routing Architecture

```
External SIP Client
    ↓
Kamailio (KAMAILIO_EXTERNAL_IP:5060)
    ↓ filters by domain: {customer_id}.reg.voipbin.test
Asterisk Registrar (10.100.0.211:5060) - for REGISTER
Asterisk Call (10.100.0.210:5060) - for INVITE
    ↓
Back through Kamailio to destination
```

### Known Limitations

**~~Flow Execution Timing Issue~~ (fixed 2026-07-01):** This section previously
documented the A-leg terminating a `confbridge_join`/`connect` call flow with
BYE/CANCEL before the B-leg could fully answer. Root cause was call-manager
never answering the master call-in channel while its peer joined the
conference bridge. Fixed in monorepo `bin-call-manager` by
`NOJIRA-Fix-call-bridge-auto-answer` (commit `f1dd2687a`, PR #1033): the join
channel's `ChannelStateChange` to `Up` now auto-answers non-Up peer channels
in the same call bridge. Covered by
`pkg/confbridgehandler/ari_event_test.go` (`Test_ARIChannelStateChangeTypeJoin`,
`Test_answerCallBridgePeers`). No further changes to this area since. Live
E2E re-verification with an actual conference call is still pending in this
sandbox (blocked on an unrelated Kamailio external-IP drift, see "Dynamic IP
Detection" above) — remove this note entirely once that's confirmed.

## API Reference

Base URL: `https://localhost:8443`

### Authentication
- `POST /auth/login` - Get JWT token (body: `{"username": "email", "password": "email"}`)

### Extensions
- `GET /v1.0/extensions` - List extensions
- `POST /v1.0/extensions` - Create extension
- `GET /v1.0/extensions/:id` - Get extension
- `DELETE /v1.0/extensions/:id` - Delete extension

### Access Keys
- `GET /v1.0/accesskeys` - List API keys
- `POST /v1.0/accesskeys` - Create API key (requires `expire`, the lifetime in seconds, at least 86400)
- `DELETE /v1.0/accesskeys/:id` - Delete API key

### Customer
- `GET /v1.0/customer` - Get current customer info

## Commit Message Format

This directory now lives inside the `voipbin/voipbin` repo. Use project prefix `voipbin:` for
changes (not `sandbox:` — that prefix belonged to the standalone `voipbin/sandbox` repo this
directory was copied from):

```
Summary of changes (max 72 chars)

- voipbin: Specific change description
```
