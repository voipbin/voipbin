# VoIPBin Install (Docker Compose)

```
          ████████          
   ██████████████████████    __     __   ___ ____  ____  _
  ██                    ██   \ \   / /__|_ _|  _ \| __ )(_)_ __
 ██████████████████████████   \ \ / / _ \| || |_) |  _ \| | '_ \
 ██                      ██    \ V / (_) | ||  __/| |_) | | | | |
  ██    ██   ██   ██    ██      \_/ \___/___|_|   |____/|_|_| |_|
  ██    ██   ██   ██    ██          Connect & Collaborate for all
  ██    ██   ██   ██    ██              S E L F - I N S T A L L
  ██    ██   ██   ██    ██  
   ██   ██   ██   ██   ██   
   ██████████████████████   
```

**Self-host the VoIPBin CPaaS stack on one server.** This directory is the Docker Compose installer for VoIPBin: the API, the backend services, the SIP and media servers (Kamailio, Asterisk, RTPEngine), the databases, and the three web apps, all on a single Linux host.

### What you get

- **Voice and messaging.** PSTN, SIP, and WebRTC calls, conferences, SMS, email, web chat, and social messaging behind one REST API.
- **Programmable flows.** Call and message handling built from actions in the visual flow editor or through the API.
- **AI voice agents.** AI assistants that join live calls, with your choice of LLM, speech-to-text, and text-to-speech provider.
- **Real-time transcription and text-to-speech.** Live transcription of calls and text-to-speech prompts, using the speech providers you configure. Both need a Google Cloud service-account key file (see [Provider keys](#provider-keys)).
- **Web applications.** Admin Console, Talk (agent workspace), and Meet (audio conferencing).
- **Operations built in.** Internal and external install modes, backup and restore, version pinning and rollback, and the `voipbin` CLI.

This file is the one detailed document for self-hosting VoIPBin. Read it in order for a first install: [Requirements](#requirements), then [Install](#install), then [After the Install](#after-the-install). The later parts cover [Operations and Upgrades](#operations-and-upgrades), [Connecting Carriers and Providers](#connecting-carriers-and-providers), [Reference](#reference) and [Troubleshooting](#troubleshooting).

---

## Table of Contents

- [Requirements](#requirements)
  - [System Requirements](#system-requirements)
  - [Prerequisites](#prerequisites)
  - [Credentials](#credentials)
- [Install](#install)
  - [Guided Install (`sudo ./voipbin install`)](#guided-install-sudo-voipbin-install)
  - [Install with the Scripts](#install-with-the-scripts)
  - [Install Modes](#install-modes)
  - [External Mode (Real Domain)](#external-mode-real-domain)
  - [Networking & DNS](#networking--dns)
  - [SSL Certificate Trust](#ssl-certificate-trust)
  - [Network Exposure and Security](#network-exposure-and-security)
- [After the Install](#after-the-install)
  - [First Login and Web Applications](#first-login-and-web-applications)
  - [What Gets Created](#what-gets-created)
  - [Poppy (personal agent sign-in)](#poppy-personal-agent-sign-in)
  - [Developer's Playground](#developers-playground)
- [Operations and Upgrades](#operations-and-upgrades)
  - [Day-to-Day Operations](#day-to-day-operations)
  - [The Interactive CLI](#the-interactive-cli)
  - [Komodo (deployment control plane)](#komodo-deployment-control-plane)
  - [Backup, Restore and Scheduled Jobs](#backup-restore-and-scheduled-jobs)
  - [Upgrading an Existing Install](#upgrading-an-existing-install)
  - [Migrating from voipbin/sandbox](#migrating-from-voipbinsandbox)
- [Connecting Carriers and Providers](#connecting-carriers-and-providers)
  - [Connecting a PSTN Carrier](#connecting-a-pstn-carrier)
  - [Receiving Messages From Channels](#receiving-messages-from-channels)
  - [Provider keys](#provider-keys)
  - [AI Voice Agents](#ai-voice-agents)
- [Reference](#reference)
  - [Technical Architecture](#technical-architecture)
  - [Service Reference](#service-reference)
  - [Environment Variables Reference](#environment-variables-reference)
  - [Known Limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [License](#license)

---

## Requirements

### System Requirements

- **OS**: Linux on x86_64 with systemd (Ubuntu and Debian are the tested distributions). The guided install needs this because the Komodo agent it sets up is x86_64 and systemd only. The [script install](#install-with-the-scripts) also has macOS code paths for DNS and certificates; macOS is not supported by the guided install.
- **Docker Engine and Docker Compose v2, version 2.24.4 or newer.** `doctor` fails below it (the stack needs Compose's `!reset` and `!override` merge tags) and the guided install stops at step 1. Check with `docker compose version`; the distribution package may be older than this.
- **Host tools**: `curl`, `openssl`, `jq` and `python3` with PyYAML (package `python3-yaml`; the `voipbin` CLI is a Python script that imports it). `start` stops with an error when `jq` is missing. `dig` (package `dnsutils`) is optional and only used by the DNS checks. In internal mode `setup-host.sh` installs mkcert with apt when it is missing.
- **Disk space**: `doctor.sh` enforces a hard minimum of 3 GiB free and warns under 15 GiB (configurable with `DOCTOR_DISK_MIN_GB` and `DOCTOR_DISK_WARN_GB`). The check looks at the Docker root directory. Budget more over time for call recordings and database growth.
- **Memory and CPU**: the guided install warns when the host has less than 4 GiB of memory. CPU is not checked. The stack is about 55 containers in the default internal mode (35 of VoIPBin's 36 backend Go services, the SIP and media stack with Kamailio, RTPEngine and three Asterisk instances plus their AMI/ARI proxy sidecars, MySQL, Redis, RabbitMQ, PostgreSQL, ClickHouse, CoreDNS, and the three web apps). `bin-sentinel-manager` is not part of this install. A multi-core machine with a few GB of free memory works for development; a single-vCPU, 1 GB VM will not keep up.
- **Network access**: Docker Hub and GitHub must be reachable (the guided install warns when they are not).
- **Free ports**: `doctor.sh` checks 53, 5060, 5061, 8443, 3003 to 3005 and `127.0.0.1:8480` and fails when something else holds them. It does not check the other ports the stack uses, for example 3306, 6379, 5672 and 15672 on `127.0.0.1`; they have to be free too (see [Network Exposure and Security](#network-exposure-and-security)).
- **External mode only**: a directly routable host with separate IP addresses for the host, Kamailio and RTPEngine, a real domain and a certificate. See [External Mode (Real Domain)](#external-mode-real-domain).

### Prerequisites

#### Ubuntu/Debian

```bash
# Docker and Docker Compose
sudo apt update && sudo apt install -y docker.io docker-compose-v2 curl openssl jq python3-yaml
sudo usermod -aG docker $USER && newgrp docker

# Docker Compose v2.24.4 or newer is required. Check with: docker compose version

# Optional: dig for the DNS checks
sudo apt install -y dnsutils

# Optional: mkcert for browser-trusted certificates (internal mode).
# If it is missing, setup-host.sh installs it with apt.
sudo apt install -y mkcert
mkcert -install
```

Database migrations run inside a `python:3.11-slim` container on the compose network (`scripts/migrate.sh`), so no host `alembic` or MySQL client library is needed.

#### macOS (script install only)

```bash
# Docker Desktop
brew install --cask docker

# mkcert
brew install mkcert
mkcert -install
```

> **Note:** `mkcert -install` adds a local Certificate Authority to your system trust store. This allows locally generated certificates to be trusted by your browser without security warnings.

### Credentials

Credentials are generated per install and are not shipped as defaults. After a script install the variables below are in `.env`. The guided install moves them out of `.env`: they are in `.env.komodo` and in the Komodo Variables `VOIPBIN__<name>` (see [Komodo](#komodo-deployment-control-plane)). Read [Network Exposure and Security](#network-exposure-and-security) before you expose an install beyond localhost.

| Item | Credentials |
|------|-------------|
| MySQL | Random per install (`MYSQL_ROOT_PASSWORD`) |
| RabbitMQ | User `voipbin` (`RABBITMQ_DEFAULT_USER`), password random per install (`RABBITMQ_DEFAULT_PASS`) |
| Redis | Random per install (`REDIS_PASSWORD`) |
| JWT secret | Random per install (`JWT_KEY`) |
| Stored-secret encryption keys (ai-manager, poppy-manager) | Random per install (`MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS`, `POPPY_ENCRYPTION_KEYS`). Back up `.env`, and after a guided install also `.env.komodo`, which holds the keys: a lost key cannot be recovered. `sudo ./voipbin backup` copies both files |
| Admin account | Created by the guided install with a random password shown once |
| Development seed account (opt-in, off by default) | see [What Gets Created](#what-gets-created) |

Before exposing an install beyond localhost, also review the TLS certificate mode (`TLS_MODE`), the firewall and network exposure of the ports this stack opens ([Network Exposure and Security](#network-exposure-and-security)), and that `VOIPBIN_SANDBOX_DEV_SEED` is unset or `false`.

---

## Install

There are two ways to install. The **guided install** (`sudo ./voipbin install`) is the recommended path and the one this README assumes. The [script install](#install-with-the-scripts) runs the same steps one by one, keeps root to a single command, and is meant for automation and AI agents that must not hold standing root.

### Guided Install (`sudo ./voipbin install`)

The shortest path from a fresh clone to a working admin console login:

```bash
git clone https://github.com/voipbin/voipbin.git
cd voipbin/install
sudo ./voipbin install
```

It runs seven steps and prints one block per step:

1. **Host checks.** The same prerequisite checks as `doctor` (Docker, Compose version, tools, ports, disk space), plus warnings for less than 4 GiB of memory and for an unreachable Docker Hub or GitHub.
2. **Configuration.** `init.sh` writes `.env` with generated secrets, creates the certificates, and copies `docker-compose.yml` and `versions.lock` from their `.dist` templates.
3. **Komodo.** Sets up [Komodo](#komodo-deployment-control-plane), the deployment control plane every later start, stop and update goes through.
4. **Host setup.** `setup-host.sh` (DNS, network interfaces, certificates). The changes are shown and confirmed before anything is applied.
5. **Start.** `start.sh` starts all services.
6. **Verification.** Waits up to 3 minutes for the health checks.
7. **Admin account.** Creates the first admin account and prepares that customer for PSTN calls ([Connecting a PSTN Carrier](#connecting-a-pstn-carrier)).

Nothing has to be edited by hand first: every secret and certificate is generated, and the AI, speech and messaging provider keys are optional (add them after the install and run `sudo ./voipbin start`; see [Provider keys](#provider-keys)). Do not create `.env` yourself before the install: `install` stops when the file exists. The text-to-speech and transcription services also need a service-account key file from your Google Cloud project. The install ends with the admin console URL, the admin email and a random password shown once. Running `sudo ./voipbin` with no arguments on a new checkout offers the same install.

Non-interactive (CI, automation):

```bash
sudo ./voipbin install --yes --admin-email admin@example.com \
    --admin-password-file ~/voipbin-admin-password   # new file, mode 0600, outside the checkout
```

Options of `install`:

| Option | Meaning |
|---|---|
| `--yes` | Do not ask (host changes are applied without a confirmation) |
| `--admin-email <email>` | The admin login (asked for on a terminal when missing) |
| `--admin-password-file <path>` | Write the generated password to a new file (mode 0600, must not exist) instead of printing it. Without it the password is printed once to stdout, with a warning, since logs keep it |
| `--admin-name <name>` | The account name |
| `--reset-admin-password` | Set a new password when an account for that email already exists. It works only while an install is being completed; on a finished install see [Other ways to get an account](#first-login-and-web-applications) |
| `--mode external --domain <d> --tls byo --cert <f> --key <f>`, `--web-reverse-proxy` | The same flags as `init.sh`; see [External Mode](#external-mode-real-domain) |
| `--kamailio-ip <ip> --rtpengine-ip <ip>` | Pin provider-assigned addresses (both together), see [Hosting-provider routed IPs](#hosting-provider-routed-ips) |
| `--resume` | Continue an install that stopped after the configuration step. It keeps the existing `.env`, so it cannot be combined with `--mode`, `--domain`, `--tls`, `--cert` or `--key` (usage error, exit 1) |

The last output line is `VOIPBIN_INSTALL: status=ok ...` or `VOIPBIN_INSTALL: status=error step=<n> reason="..." next="..."`. The exit code is 0 on success, 1 for a usage or verification error and 2 for an environment error. A finished install ends with `... url=<url> pstn=ok`. When the install is complete but the PSTN preparation failed, the line is `status=error step=7 reason="install finished, PSTN preparation failed: ..."` with the `prepare-customer` command to run in `next=`; the install itself and the admin account work, and running `install` again reports `state=already-installed ... pstn=pending` until `prepare-customer` succeeds.

Re-running `install` on a finished install changes nothing. If an install stopped after the configuration step (for example a failed image pull), fix the cause and continue with `sudo ./voipbin install --resume`; it keeps the existing `.env` and starts again at the Komodo step. Do not use `--resume` on a server that was installed with the script flow and is already running. If VoIP network interfaces (`kamailio-int`, `rtpengine-int`) are left from a removed install, step 1 stops with exit 2 and tells you to run `sudo ./voipbin clean --network --force` first, because next to a new compose network they cut container traffic. If a database volume exists but `.env` is missing, `install` stops instead of generating new passwords that would not match the data.

What `sudo ./voipbin clean --dns` and `--network` undo on the host, and what stays, is described in [Day-to-Day Operations](#day-to-day-operations).

### Install with the Scripts

The same flow as separate commands, with exactly one sudo command. Every step but `setup-host.sh` runs as your own user:

```bash
cd voipbin/install
./scripts/init.sh --yes          # 1. Generate .env, certificates, docker-compose.yml, versions.lock
sudo ./scripts/setup-host.sh     # 2. The single sudo command (host mutations)
./scripts/start.sh               # 3. Start all services
./scripts/check-install.sh       # 4. Self-verify the install
```

If any step fails, run `./scripts/doctor.sh`: it is read-only, works at any stage and prints the exact recovery command for every failure.

This flow runs Docker Compose directly, without Komodo, and creates no user account. The fifth step creates the first admin login on the running stack:

```bash
read -rs VOIPBIN_ADMIN_PASSWORD && export VOIPBIN_ADMIN_PASSWORD   # type a password, nothing is echoed
./scripts/create-admin.sh --email admin@example.com               # 5. Create the first admin login
```

`create-admin.sh` creates the customer for that email (skipped when it already exists), waits for its admin agent, sets the password, verifies it with `POST /auth/login` and sets the billing plan to `unlimited` (a self-hosted install has no metering). The password is read from the `VOIPBIN_ADMIN_PASSWORD` environment variable only, never from the command line. Options: `--name <name>` (account name), `--reset` (set a new password for an existing account; without it an existing email exits with code 3 and nothing changes) and `--wait <seconds>` (how long to wait for the admin agent). The last stdout line is `VOIPBIN_ADMIN: status=ok customer_id=<id> agent_id=<id>`, `status=exists` or `status=error reason="..."`. The guided install runs this same script for you. For PSTN calls, then run `sudo ./voipbin prepare-customer --admin-email <email>` ([Connecting a PSTN Carrier](#connecting-a-pstn-carrier)). On a local evaluation install you can use the [development seed](#what-gets-created) instead. The CLI wraps the same scripts: `sudo ./voipbin init` and `sudo ./voipbin start` run `scripts/init.sh` and `scripts/start.sh`, pass their exit codes through, and hand the generated files back to the invoking user.

Every entry point script ends with a machine-parseable result line (`VOIPBIN_INIT:`, `VOIPBIN_SETUP_HOST:`, `VOIPBIN_START:`, `VOIPBIN_CHECK:`, `VOIPBIN_CERTS:`, `VOIPBIN_DOCTOR:`). The full contract is in [CLAUDE.md](CLAUDE.md).

What `start` does after initialization (`start.sh`, also used by the guided install):

1. Checks dependencies and that `.env` exists. `start` does not create `.env`: without it the script stops with ".env file not found!" and asks you to run `init` first.
2. Checks the certificates and validates the configuration. Internal mode needs mkcert (`setup-host.sh` installs it): without it the script stops, and a self-signed certificate is replaced with an mkcert one.
3. Detects a changed host IP and regenerates the IP-dependent configuration.
4. Starts the infrastructure (MySQL, Redis, RabbitMQ) and creates the databases when needed.
5. Generates the CoreDNS configuration and starts all services.
6. Checks that `/etc/resolv.conf` points to CoreDNS and that the VoIP network interfaces exist (internal mode for the DNS part).
7. Waits for the services to apply their own schema migrations and for the API, and enables the scheduled database backup.
8. Creates the development seed account and extensions (opt-in, off by default, see [What Gets Created](#what-gets-created)).

`docker-compose.yml` and `versions.lock` are copied once from the committed `docker-compose.yml.dist` and `versions.lock.dist` the first time `init.sh` runs. After that they are untracked (`install/.gitignore`) and belong to you: a later `git pull` updates the `.dist` files but never rewrites your live copies, so a repository update never silently changes a running install. `init.sh` never overwrites them, not even with `--force-reinit`; `clean.sh --purge` removes them so the next `init.sh` copies fresh ones. How to adopt upstream changes is described in [Upgrading an Existing Install](#upgrading-an-existing-install).

See [Install Modes](#install-modes) for `external` mode (a real domain instead of `voipbin.test`).

---

### Install Modes

VoIPBin installs in one of two modes, chosen at init time and recorded
in `.env` as `DOMAIN_MODE`:

| | Internal mode (default) | External mode |
|---|---|---|
| Base domain | `voipbin.test` (IANA reserved TLD, RFC 2606) | Your real domain (e.g. `example.com`) |
| DNS | Automatic. CoreDNS container plus `/etc/resolv.conf` forwarding | Operator-managed A records at your DNS provider |
| TLS | Automatic. mkcert (trusted by browsers on this host) | Bring your own certificate (Let's Encrypt recipe below) |
| Reachable from | This machine and your LAN | Any host that can route to your IPs |
| Best for | Local development, demos, evaluation | An install shared under a real domain |

**Decision guidance:** use internal mode unless you specifically need the
install reachable under a real domain from machines you do not control.
Internal mode requires nothing from you (no domain, no certificate, no DNS
provider) and stays byte-for-byte the behavior this install always had.
External mode is for directly-routable hosts (on-prem, corporate LAN with
internal DNS, cloud with multiple routable IPs); see the prerequisites in
the next section.

**Mode selection is an init-time decision.** Extension SIP realms embed the
base domain in the database, so `init.sh` refuses to switch mode or domain
on an existing install. See
[Changing mode or domain later](#changing-mode-or-domain-later) for the two
supported escape hatches.

Both modes use the same [guided](#guided-install-sudo-voipbin-install) or [script](#install-with-the-scripts) flow; external mode adds the flags shown in [External Mode](#external-mode-real-domain).

---

### External Mode (Real Domain)

External mode runs the install under a real domain with a real certificate. With the guided install, create the DNS records (Step 1) and the certificate (Step 2) first, then pass the flags of Step 3 to `sudo ./voipbin install` (for example `sudo ./voipbin install --mode external --domain example.com --tls byo --cert <fullchain.pem> --key <privkey.pem> --admin-email <email>`); it then runs initialization, host setup, start and verification itself, so Steps 3 to 5 below are the script-install equivalent.
The install never touches DNS or the trust store in this mode; you own both.

#### Prerequisites for External Mode

- **A directly-routable host.** The install binds two distinct IP addresses
  on the same subnet: `HOST_EXTERNAL_IP` (web/API) and
  `KAMAILIO_EXTERNAL_IP` (SIP signaling, a secondary address on the host's network interface), plus
  `RTPENGINE_EXTERNAL_IP` for media. The deployment environment must route
  all of them. Supported targets: on-prem servers, corporate LANs with
  internal DNS, cloud environments with multiple routable IPs.
- **Known limitation:** single-public-IP NAT environments (a typical cloud
  VM) are not supported. Kamailio runs with host networking and
  binds its dedicated address directly, so there is no port mapping to
  remap behind a NAT.
- **A real domain** you control at a DNS provider.
- **A certificate** covering the required names (a wildcard is the easy
  path; see the recipe below).

#### Step 1: Create DNS records

Create these records at your DNS provider (replace `example.com` with your
domain, and the targets with your actual IPs):

| Record | Type | Target | Purpose |
|---|---|---|---|
| `api.example.com` | A | Host IP | REST API + WebSocket (:8443) |
| `admin.example.com` | A | Host IP | Admin Console (:3003) |
| `meet.example.com` | A | Host IP | Meet (:3004) |
| `talk.example.com` | A | Host IP | Talk (:3005) |
| `hook.example.com` | A | Host IP | Incoming channel messages ([Receiving Messages From Channels](#receiving-messages-from-channels)); only needed for LINE, WhatsApp and KakaoTalk |
| `sip.example.com` | A | Kamailio external IP | SIP signaling / WSS (:5060/:5061/:443) |
| `sip-service.example.com` | A | Kamailio external IP | SIP surface |
| `conference.example.com` | A | Kamailio external IP | SIP surface |
| `trunk.example.com` | A | Kamailio external IP | SIP trunking |
| `pstn.example.com` | A | Kamailio external IP | PSTN gateway |
| `reg.example.com` | A | Kamailio external IP | Apex reg name. Passed to the web clients as `REGISTRAR_DOMAIN` and **not** covered by the wildcard below |
| `*.reg.example.com` | A | Kamailio external IP | Per-customer SIP realm resolution (devices resolving the realm domain directly) and Talk WSS (:443) |
| `*.trunk.example.com` | A | Kamailio external IP | Address of each SIP trunk (`<domain_name>.trunk.example.com`). **Not** covered by the `trunk` record |

TTL guidance: a short TTL (300s or less) while setting up makes mistakes
cheap to fix; raise it once `check-install.sh` passes.

Remember that Host IP and Kamailio IP are **two different addresses**. The
`voipbin dns` CLI subcommands print this table with your configured
domain and IPs substituted, but without the `*.trunk` record.

> **Warning: the web UIs are plain HTTP.** The `admin`/`meet`/`talk` UIs
> are served over cleartext HTTP on ports 3003 to 3005 in both modes. On a
> routable domain this means login credentials and JWTs travel in the
> clear. Front them with a TLS-terminating reverse proxy (nginx, Caddy,
> Traefik) or restrict those ports to trusted networks, or use
> `--web-reverse-proxy` below, which sets up exactly that with the install's
> own certificate and no port suffixes at all.

#### Step 2: Obtain a certificate (Let's Encrypt recipe)

VoIPBin installs whatever certificate you bring (`--tls byo`). The
certificate must cover `api.`, `sip.`, `sip-service.`, `conference.`,
`trunk.`, and `reg.` of your domain; a wildcard covers all six.
`*.reg.example.com` is also needed by the Talk web softphone (it connects
to `<customer-id>.reg.example.com`; `install-certs.sh` only warns when it
is missing) and recommended for SIP devices that resolve the realm domain
directly. `*.trunk.example.com` is needed when a SIP device or PBX
connects to a trunk over TLS and checks the certificate name.

A wildcard requires the DNS-01 challenge (HTTP-01 cannot issue wildcards):

```bash
certbot certonly --preferred-challenges dns --manual \
  -d example.com -d '*.example.com' -d '*.reg.example.com' -d '*.trunk.example.com'
```

DNS-provider certbot plugins (for example `certbot-dns-cloudflare` and
friends) make this non-interactive; the `--manual` form asks you to create
TXT records by hand.

#### Step 3: Initialize (unprivileged)

```bash
./scripts/init.sh --mode external --domain example.com --tls byo \
  --cert /etc/letsencrypt/live/example.com/fullchain.pem \
  --key  /etc/letsencrypt/live/example.com/privkey.pem \
  --yes
```

The certificate is validated (key match, SAN coverage) before
`.env` is written; a bad certificate aborts cleanly. An expired certificate
only gives a warning here, and `start.sh` then refuses to start. In external mode init
generates no Corefile and no self-signed certificates.

#### Step 4: Host setup (the single sudo command)

```bash
sudo ./scripts/setup-host.sh
```

In external mode this ensures the compose docker network exists
(fresh hosts have none until the first `docker compose up`) and creates
the VoIP network interfaces (internal veth pairs, see "Internal Interfaces" in
`install/CLAUDE.md`). It also adds `KAMAILIO_EXTERNAL_IP` and
`RTPENGINE_EXTERNAL_IP` as secondary addresses to the network interface of the
default route, unless the host already has them or you pinned them with
`--kamailio-ip` and `--rtpengine-ip`. If you ran init with
`--web-reverse-proxy`, it also writes the Caddyfile (`config/caddy/Caddyfile`). mkcert and DNS steps are
skipped; TLS and DNS are operator-managed.

#### Step 5: Start and verify (unprivileged)

```bash
./scripts/start.sh
./scripts/check-install.sh
```

`check-install.sh` verifies service counts, the TLS chain (strictly
without `-k`), DNS resolution against the system resolver, API liveness,
realm configuration, and that resolv.conf was left untouched. It prints
one `CHECK` line per check and a final `VOIPBIN_CHECK:` result line, and
exits 0 only when no check fails (skips do not count).

#### Certificate renewal

`install-certs.sh` is idempotent and usable as a certbot deploy hook, so
renewal reinstalls the certificate and recreates the consuming services
automatically:

```bash
certbot renew --deploy-hook \
  '/path/to/voipbin/install/scripts/install-certs.sh /etc/letsencrypt/live/example.com/fullchain.pem /etc/letsencrypt/live/example.com/privkey.pem'
```

The deploy hook runs as root; the script preserves the ownership and mode
of `.env` and everything under `certs/`, so later unprivileged runs do not
hit root-owned files.

#### Web reverse proxy (port-less URLs)

By default, external mode's `api`/`admin`/`meet`/`talk` are reached at
`https://api.example.com:8443`, `http://admin.example.com:3003`, and so
on the individual published host ports (8443 for the API, 3003 to 3005 for the web apps). That is fine behind an
operator-owned proxy, but the wrong shape when the install is meant to be
the origin customers hit directly with a clean, port-less URL and TLS
everywhere (including `admin`/`meet`/`talk`, closing the plain-HTTP warning
above).

`init.sh --web-reverse-proxy` runs a Caddy container in front of the
stack, terminating TLS with the same BYO certificate and routing by Host
header to the right internal service, so `https://admin.example.com`
(no `:3003`) just works. It also serves `hook.example.com` for incoming channel
messages (only paths below `/v1.0/conversation/`, see
[Receiving Messages From Channels](#receiving-messages-from-channels)):

```bash
./scripts/init.sh --mode external --domain example.com --tls byo \
  --cert fullchain.pem --key privkey.pem \
  --web-reverse-proxy --yes
sudo ./scripts/setup-host.sh
./scripts/start.sh
./scripts/check-install.sh
```

Requirements and notes:

- **External mode + `--tls byo` only.** `init.sh` rejects the flag
  otherwise, internal mode's mkcert/self-signed certificates only ever
  cover the individual port-suffixed URLs this flag exists to replace.
- **Certificate must additionally cover `admin`/`meet`/`talk`.** The
  Step 2 wildcard recipe already satisfies this (`*.example.com` covers
  every subdomain); a non-wildcard certificate needs those three names
  added explicitly, or `install-certs.sh` refuses it with the missing
  names listed. `hook` is needed only to receive channel messages: a
  certificate without it is accepted with a warning.
- **DNS is unaffected.** `admin`/`meet`/`talk`/`hook` still resolve to the host
  IP exactly as in the table in Step 1, Caddy listens on the standard
  80/443 on that same host, it does not introduce a new address.
- Enabled via `.env`'s `WEB_REVERSE_PROXY=true` and
  `COMPOSE_PROFILES=web-proxy` (both written by `init.sh`, same pattern as
  internal mode's `internal-dns` profile for CoreDNS). The Caddyfile is
  generated by `setup-host.sh` at `config/caddy/Caddyfile` and is
  regenerated only when `setup-host.sh` reruns (it depends on
  `BASE_DOMAIN`, not on any IP, so it never needs an IP-change refresh the
  way the CoreDNS Corefile does).
- `sip`/`pstn`/other SIP-surface domains are untouched, Caddy only ever
  proxies these five web-facing names.
- **`admin`/`meet`/`talk`'s published `:3003`/`:3004`/`:3005` become
  loopback-only** (`SQUARE_BIND_ADDR=127.0.0.1`, set by `init.sh`).
  Caddy's own `80`/`443` publish is the only externally-reachable path to
  them once the flag is active, this is intentional (it closes the
  cleartext-credential exposure the plain-HTTP warning above describes),
  but it means `http://admin.example.com:3003` stops working from
  anywhere except the host itself.
- **`API_URL`/`WEBSOCKET_URL`/the email-verification base URL
  drop the `:8443` suffix.** Without this, the admin/meet/talk pages would
  load port-less while every request they issue still targeted `:8443`,
  defeating the point of the flag. `EMAIL_VERIFY_BASE_URL` follows the
  same rule.
- **A later `init.sh` re-run must restate `--web-reverse-proxy`.**
  `init.sh` refuses to rewrite `.env` (same-mode `--yes` overwrite or
  `--force-reinit`) without it, since silently dropping it would disable
  Caddy on the next `start.sh` with no error at any step. There is
  currently no `--no-web-reverse-proxy` to turn it back off on an existing
  install; do that by hand. First remove the proxy container with
  `docker compose rm -sf web-proxy` (on a Komodo install run
  `export COMPOSE_ENV_FILES=.env,.env.komodo` before it); otherwise it keeps
  running and holds ports 80 and 443. Then set `WEB_REVERSE_PROXY=false` and
  remove `web-proxy` from `COMPOSE_PROFILES` in `.env`, set `SQUARE_BIND_ADDR=0.0.0.0`, and put
  `:8443` back after the host name in `API_URL`, `WEBSOCKET_URL`,
  `EMAIL_VERIFY_BASE_URL` and `API_PUBLIC_BASE_URL` (these five are in `.env`,
  or after a guided install in the Komodo Variables `VOIPBIN__<name>`), and
  run `sudo ./voipbin start`. Or start over with
  `sudo ./voipbin clean --volumes --purge --network` and a new install
  (destroys the database).

#### Changing mode or domain later

The base domain is baked into database state (extension SIP realms are
`{customer_id}.reg.<domain>`), so `init.sh` refuses a mode or domain
switch on an existing install. Two supported escape hatches:

1. **Full reset** (demo installs): `sudo ./voipbin clean --volumes --purge --network`
   then install again. Add `--dns` when you switch from internal to external
   mode. Always combine `--volumes` and `--purge`; `--purge` alone keeps
   the database volume with the old-domain realms, which is the worst
   state.
2. **`init.sh --force-reinit`**: copy `.env` to a safe place first. This
   command writes new MySQL, RabbitMQ and PostgreSQL passwords and keeps no
   copy of the old file, and the existing volumes need the old passwords.
   Before you start the services, put the old values of
   `MYSQL_ROOT_PASSWORD`, `RABBITMQ_DEFAULT_PASS` and `POSTGRES_PASSWORD`
   into the new `.env`, and add your provider keys and other changed
   settings again. The command rewrites `.env` for the new domain and
   does not touch the database. In internal mode it keeps certificates that
   exist and creates missing ones, and the Corefile is rewritten too (by this
   command when it runs as root, otherwise by `setup-host.sh` or `start.sh`).
   In external mode it installs the certificate you pass with `--cert` and
   `--key` into `certs/` (it replaces `certs/api` and the files of the same
   domain), and writes no Corefile. It then prints the exact follow-up needed for live state: delete
   and recreate extensions via the API (or `setup_test_customer.sh` for
   the test customer) and recreate the `registrar-manager`, `api-manager`,
   `hook-manager`, `customer-manager`, `conversation-manager` and `square-*`
   containers. Save LINE accounts again afterwards. With
   `WEB_REVERSE_PROXY=true` also run `sudo ./scripts/setup-host.sh` (it writes
   the new Caddyfile) and restart `web-proxy`. Without
   an explicit `--mode`, `--force-reinit` is refused when it would silently
   target a different mode or domain than the existing install. Switching
   from internal to external additionally requires a clean host first
   (stack down under the old `.env`, then
   `sudo ./scripts/setup-dns.sh --uninstall`); the flag refuses and prints
   the exact commands while any internal-mode host state remains.

[Poppy](#poppy-personal-agent-sign-in) issuers are below the public API address, so after a change of domain publish the Poppy documents again: upload new copies, or, on a domain that proxies them, replace the proxy settings with new ones from the Admin console and reload the web server (see [Poppy](#poppy-personal-agent-sign-in)).

A Komodo-managed install (every install made with `sudo ./voipbin install`) refuses `init.sh --yes` and `--force-reinit` outright, because a new `.env` would replace secrets that Komodo holds. For such an install the only way to change the mode or domain is the full reset (`sudo ./voipbin clean --volumes --purge --network`, which deletes all data; add `--dns` when you switch from internal to external mode) and a new install.

#### Hosting-provider routed IPs

By default `init.sh` derives `KAMAILIO_EXTERNAL_IP`/`RTPENGINE_EXTERNAL_IP`
as `HOST_EXTERNAL_IP` + a fixed offset, on the assumption that nearby
addresses in the host's own subnet are free for you to use (true on a home
LAN or a cloud VM with a private subnet you control). **This does not hold
on most dedicated-server hosts**, where additional IPs are individually
allocated, often from a different subnet than your primary IP entirely,
each with its own gateway, and requiring the provider to bind the address
to a specific MAC before any traffic reaches it. Using the auto-generated
offset in that environment picks an address you don't own; it will not
work and may create ARP conflicts on the provider's network.

Pass the IPs the provider actually assigned you explicitly:

```bash
./scripts/init.sh --mode external --domain example.com --tls byo \
  --cert fullchain.pem --key privkey.pem \
  --kamailio-ip <provider-assigned-ip-1> \
  --rtpengine-ip <provider-assigned-ip-2> \
  --yes
```

Both flags are required together. This writes `EXTERNAL_IP_PINNED=true` to
`.env`, which stops `common.sh`'s host-IP-change handling from ever
recalculating these two addresses, they came from the provider's
allocation, not from your host IP, so nothing about a host IP change
should touch them. `setup-voip-network.sh` also skips its normal `ip addr
add` for pinned IPs, on the assumption the routing below is already wired
by the time you run it (order matters: wire the network first, then
`setup-host.sh`/`start.sh`).

**What "wired" means is provider-specific**, this project cannot automate
it in general. What worked against a typical dedicated-server provider
(model: each additional IP has its own gateway, and must be bound to a
specific MAC address via the provider's control panel before traffic is
delivered):

1. Create a macvlan sub-interface per pinned IP, off your primary NIC:
   `ip link add kamailio-ext link <primary-nic> type macvlan mode bridge`.
   This gets its own auto-generated MAC address.
2. Register that MAC against the provider-assigned IP in the provider's
   control panel (their "custom MAC" option, however it's exposed).
3. Address the interface with the **full netmask and gateway the provider
   assigned to that specific IP**, not `/32`, and not your primary
   interface's gateway. These frequently differ per IP even when the IPs
   look unrelated to your primary subnet.
4. Since each pinned IP's gateway differs, add source-based policy routing
   so return traffic exits via the right gateway:
   `ip rule add from <ip> table <N>` +
   `ip route add default via <its-gateway> dev <its-interface> table <N>`.
5. Make all of the above persistent (survives reboot) via your distro's
   network manager, e.g. systemd-networkd `.netdev`/`.network` units, one
   pair per pinned interface, plus a `[RoutingPolicyRule]` block for step 4.

**Known gap:** `setup-host.sh` also creates the two *internal* interfaces
(`kamailio-int`/`rtpengine-int`, veth pairs enslaved to the Docker bridge,
not macvlan; see `install/CLAUDE.md` "Internal Interfaces") via
plain `ip link add`. Those are not made persistent by the script either,
on either code path. A reboot removes them, and Kamailio/RTPEngine (both
`network_mode: host`) then fail to bind and crash-loop until you re-run
`sudo ./scripts/setup-host.sh` (idempotent, safe to re-run any time).
Until this is fixed upstream, a systemd oneshot unit that runs
`setup-host.sh` after `docker.service` on every boot is a reasonable
operator-side workaround.

**Also verify your host firewall (if any) explicitly.** This project does
not configure one. Two firewall mistakes are easy to make together with
routed IPs and worth checking for directly: (1) a default-deny `forward`
chain blocks Docker's own container-to-internet NAT unless you explicitly
allow traffic to/from the Docker bridge interfaces (`docker0`, `br-*`),
without it, image pulls and any outbound call from a container fail; (2) a
blanket bridge-allow rule added for that reason can just as easily expose
any Docker-published port to the entire internet, since published ports reach
containers via the same `forward` path. The database, Redis and RabbitMQ ports
(MySQL 3306, Redis 6379, RabbitMQ 5672/15672) are published on `127.0.0.1` only
by default, so this concerns an install that still has an older
`docker-compose.yml` (see [Network Exposure and Security](#network-exposure-and-security))
or one that sets `DATA_BIND_ADDRESS` to a routable address: block those specific
ports explicitly, before the bridge-allow rule, regardless of source.

---

### Networking & DNS

> **Scope: internal mode (default).** This section describes the automatic
> `.voipbin.test` DNS the install manages itself. In external mode DNS is
> operator-managed; see [External Mode (Real Domain)](#external-mode-real-domain).

#### Why `.voipbin.test`?

VoIPBin uses the `.voipbin.test` domain (based on IANA reserved `.test` TLD per RFC 2606) instead of `localhost` for several critical reasons:

- **SIP Routing**: Kamailio routes calls based on domain names
- **Multi-tenant Support**: Customer domains like `{customer_id}.reg.voipbin.test`
- **TLS Certificates**: Valid certificates require proper domain names
- **Browser Security**: WebRTC and secure contexts require proper hostnames

#### Domain Resolution Map

| Domain | Resolves To | Purpose |
|--------|-------------|---------|
| `api.voipbin.test` | HOST_EXTERNAL_IP | REST API (port 8443) |
| `admin.voipbin.test` | HOST_EXTERNAL_IP | Admin Console (port 3003) |
| `meet.voipbin.test` | HOST_EXTERNAL_IP | Voice Conferencing (port 3004) |
| `talk.voipbin.test` | HOST_EXTERNAL_IP | Talk (port 3005) |
| `sip.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Proxy (port 5060) |
| `*.reg.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Registration |
| `trunk.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Trunking |
| `*.trunk.voipbin.test` | KAMAILIO_EXTERNAL_IP | Address of each SIP trunk (`<domain_name>.trunk.voipbin.test`) |
| `pstn.voipbin.test` | KAMAILIO_EXTERNAL_IP | PSTN Gateway |

#### Automatic DNS Setup

The CLI automatically configures DNS forwarding to CoreDNS:

```bash
# Check DNS status
sudo ./voipbin dns status

# Test domain resolution
sudo ./voipbin dns test
# After a guided install these two compare with the addresses in .env only, so
# they can report a mismatch although the names resolve correctly.

# Regenerate DNS configuration
sudo ./voipbin dns regenerate
```

#### Dynamic IP Detection (After Reboot/Network Change)

If your host IP changes (e.g., after reboot, hibernate, or network change), the install automatically detects and regenerates all configurations:

**What gets updated automatically:**
- `HOST_EXTERNAL_IP`, `KAMAILIO_EXTERNAL_IP` and `RTPENGINE_EXTERNAL_IP` (in `.env`, or after a guided install in the Komodo Variables and `.env.komodo`; the last two stay as they are when `EXTERNAL_IP_PINNED=true`)
- CoreDNS configuration (`config/coredns/Corefile`)
- The API certificate (created again by mkcert with the new IP in SAN; not with `TLS_MODE=byo`)
- Base64-encoded certificates (in the same place)
- API manager container (recreated to use the new certificate)

**Automatic detection happens when running:**
- `sudo ./voipbin start`: Checks IP at startup
- `sudo ./voipbin dns regenerate`: Always rewrites the Corefile and restarts CoreDNS if it is running; updates the addresses and the certificate only when the IP changed
- `sudo ./voipbin network setup`: Checks and updates if changed

**Manual verification:**
```bash
# Compare the configured addresses with the current ones (run in install/)
sudo grep -hs '^[A-Z]*_EXTERNAL_IP=' .env .env.komodo
ip -4 addr

# After a host IP change (also when `start` already detected it): update the
# addresses and the DNS configuration, and the certificate if the new IP was not
# applied yet, add the new addresses to the host, then recreate the containers
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin network setup
sudo ./voipbin start

# Rewrite the Corefile and restart CoreDNS if it is running. If the IP changed, this also updates the
# addresses and the certificate, but does not add the addresses to the host
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin dns regenerate
```

> **Note:** `CAROOT` makes mkcert sign with your own CA. With plain `sudo` it uses the CA of root, which your browser does not trust, and the browser shows `ERR_CERT_AUTHORITY_INVALID`. The commands need mkcert: without it they stop after the new addresses are saved, the certificate keeps the old IP, and running them again does not create it. To create the certificates again in both cases, install mkcert (`sudo ./scripts/setup-host.sh`), run `sudo rm certs/api/cert.pem`, `sudo ./voipbin network setup` (adds the new addresses to the host), `sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start` and `sudo ./voipbin restart kamailio`. Your own certificate (`TLS_MODE=byo`) is never replaced: do not delete it, renew it with `install-certs.sh`.

**Linux**: Modifies `/etc/resolv.conf` to use `127.0.0.1` (CoreDNS) as the
primary nameserver, with captured upstream nameservers appended as
fallback lines so a stopped or crashed CoreDNS container degrades
to "voipbin.test stops resolving" instead of "all DNS resolution stops":
```
nameserver 127.0.0.1
nameserver 192.168.1.1
options timeout:1 attempts:2
```
On distros where `/etc/resolv.conf` is normally managed by
systemd-resolved (a symlink to `/run/systemd/resolve/stub-resolv.conf`),
this script takes over that file directly; systemd-resolved keeps running
but no longer owns it until `sudo ./scripts/setup-dns.sh --uninstall`
runs. A systemd-resolved restart triggered by something else on the host
(netplan/NetworkManager reconnect, suspend/resume) can still revert this
file. This is a known limitation.
**macOS**: Creates `/etc/resolver/voipbin.test` for selective forwarding

#### Manual Host Mapping (Alternative)

If you prefer not to modify system DNS, add these entries to your hosts file:

**Linux/macOS**: `/etc/hosts`
**Windows**: `C:\Windows\System32\drivers\etc\hosts`

```
# VoIPBin Install - Web Services (replace with your HOST_EXTERNAL_IP)
192.168.1.100  api.voipbin.test
192.168.1.100  admin.voipbin.test
192.168.1.100  meet.voipbin.test
192.168.1.100  talk.voipbin.test

# VoIPBin Install - SIP Services (replace with your KAMAILIO_EXTERNAL_IP)
192.168.1.108  sip.voipbin.test
192.168.1.108  pstn.voipbin.test
192.168.1.108  trunk.voipbin.test

# A hosts file has no wildcards: add one line per customer (Talk calls and SIP
# registration use this name) and one per trunk
192.168.1.108  reg.voipbin.test
192.168.1.108  <customer-id>.reg.voipbin.test
192.168.1.108  <domain_name>.trunk.voipbin.test
```

> **Tip:** Find your actual IPs with `sudo grep -hs '^[A-Z]*_EXTERNAL_IP=' .env .env.komodo` (run in `install/`)

#### Connecting SIP Devices on Your LAN

SIP phones and softphones on your network can use the install's DNS:

1. Find your host IP: `sudo grep -hs '^HOST_EXTERNAL_IP=' .env .env.komodo` (run in `install/`)
2. Configure your SIP device's DNS server to point to the host IP
3. Register to the domain `{customer_id}.reg.voipbin.test` (`sip.voipbin.test` can be the outbound proxy)

---

### SSL Certificate Trust

> **Scope: internal mode (default).** This section covers the mkcert and
> self-signed certificates the install generates itself. In external mode
> certificates are bring-your-own via `./scripts/install-certs.sh`; never
> delete `certs/` on a BYO install. See
> [External Mode (Real Domain)](#external-mode-real-domain).

#### Browser-Trusted Certificates (Recommended)

A browser trusts the certificates only when the mkcert CA that signed them is in the trust store of your user. `sudo ./scripts/setup-host.sh` (the guided install runs it too) installs mkcert when it is missing and adds the CA of the user who called `sudo`. A browser on another machine does not trust it. To install mkcert and its CA yourself before initialization:

```bash
# Install mkcert and its CA
sudo apt install mkcert   # Ubuntu/Debian
brew install mkcert       # macOS

mkcert -install

# List the certificate files (its CA line does not check the trust store)
sudo ./voipbin certs status
```

#### Self-Signed Certificate Workaround

If using self-signed certificates, browsers block API requests silently. **You must manually accept the API certificate first**:

1. Open a new browser tab: `https://api.voipbin.test:8443`
2. Click **Advanced** → **Proceed to api.voipbin.test (unsafe)**
3. Now access `http://admin.voipbin.test:3003`, login will work

> **Why?** Browser fetch/XHR requests don't show certificate prompts, they fail silently with `ERR_CERT_AUTHORITY_INVALID`.

#### Regenerate Certificates

```bash
# Check current certificate status
sudo ./voipbin certs status

# Trust your mkcert CA (run it as your own user; safe to repeat)
mkcert -install

# After a host IP change, follow "Dynamic IP Detection" above

# The new IP is already applied, but the browser still shows the error: create the
# certificates again (not with TLS_MODE=byo: never delete your own certificate)
sudo rm certs/api/cert.pem
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start
sudo ./voipbin restart kamailio
```

Do not delete `certs/` and re-run `init` to renew a certificate: `init` creates a new `.env` with new secrets (and a Komodo-managed install refuses it). Bring-your-own certificates are renewed with `install-certs.sh`, see [Certificate renewal](#certificate-renewal).

---

### Network Exposure and Security

What listens where in a default install (`docker-compose.yml.dist`):

| Port | Service | Bound to | Notes |
|------|---------|----------|-------|
| 3306 | MySQL (`db`) | `127.0.0.1` | `DATA_BIND_ADDRESS` in `.env` changes it |
| 6379 | Redis | `127.0.0.1` | password required (`REDIS_PASSWORD`); `DATA_BIND_ADDRESS` changes it |
| 5672 | RabbitMQ (AMQP) | `127.0.0.1` | `DATA_BIND_ADDRESS` changes it |
| 15672 | RabbitMQ management UI | `127.0.0.1` | always loopback only |
| 22222/udp, 9101 | RTPEngine control (ng protocol, HTTP) | `127.0.0.1` | only Kamailio and the healthcheck on this host use them |
| 8443 | REST API (`api-manager`) | all interfaces | HTTPS, this is the public API endpoint |
| 8480 | Webhook receiver (`hook-manager`) | `127.0.0.1` | only for your own reverse proxy, see [Receiving Messages From Channels](#receiving-messages-from-channels) |
| 3003, 3004, 3005 | Admin, Meet and Talk web apps | all interfaces | plain HTTP, see below |
| 5060, 5061, 443 and the RTP range | Kamailio and RTPEngine media | their own IPs | the SIP and media surface |
| 10000-10050, 10100-10150, 10200-10250 (udp) | Asterisk media | all interfaces | RTP of the three Asterisk instances |
| 53 | CoreDNS (internal mode) | `127.0.0.1` and the host IP | DNS for the `voipbin.test` names |

**Data services.** Nothing outside the host needs MySQL, Redis or RabbitMQ in a
single-node install, so they are not reachable from the network. Kamailio runs on
the host network and reaches them at `127.0.0.1`. Redis refuses commands without
the password in `REDIS_PASSWORD`, which `init.sh` generates (never
printed). Containers inside the stack get it through their environment, and
`docker exec voipbin-redis redis-cli ...` authenticates by itself because the
container carries it. From the host use `REDISCLI_AUTH=<password> redis-cli -h 127.0.0.1`
(the password is in `.env`, or in the `VOIPBIN__REDIS_PASSWORD` Komodo Variable on an
install deployed through Komodo). Anyone who can run `docker inspect` can read it, so treat
membership of the `docker` group as root access, which it is.

**RabbitMQ management UI.** It is on `127.0.0.1:15672` only. From another machine open
an SSH tunnel (`ssh -L 15672:127.0.0.1:15672 <host>`) and browse `http://127.0.0.1:15672`.

**Splitting the state layer onto its own host.** Only then set `DATA_BIND_ADDRESS` to a
routable address of that host (together with `KAMAILIO_DB_HOST`, `KAMAILIO_REDIS_HOST`,
`DB_HOST`, `REDIS_HOST` and `RABBITMQ_HOST` on the app hosts) and restrict 3306, 6379 and
5672 with a firewall to the app hosts. Docker publishes ports through its own `iptables`
rules, which a host firewall's ordinary input rules do not cover; put the restriction in
the `DOCKER-USER` chain.

**The admin web apps and the API.** The Admin, Meet and Talk apps (`3003`, `3004`, `3005`) are
served over plain HTTP on every interface, and the API (`8443`) listens on every
interface. Logins and tokens cross the network in clear text over the web apps, so do not
expose `3003` to `3005` to an untrusted network. Two recommended setups: run
[the built-in web reverse proxy](#web-reverse-proxy-port-less-urls) (external mode, TLS
with your certificate on the standard port), and restrict `3003` to `3005` to trusted
addresses with a firewall; or keep them off the public interface entirely and reach them
through a VPN or an SSH tunnel. The API is HTTPS, but limit it to the clients that need it.

**Checking it.** `sudo ./voipbin doctor` has two checks for this: `exposure` warns when
the data ports or the RTPEngine control sockets listen beyond loopback, and `redis-auth`
warns when Redis answers without a password. Both are warnings, they never fail the run.
An install made before the loopback binding keeps its old `docker-compose.yml`; see
[Data services on loopback and the Redis password](#data-services-on-loopback-and-the-redis-password).

---

## After the Install

### First Login and Web Applications

The guided install prints the admin console URL, the admin email and the one-time password. Internal mode serves the apps at these URLs (in external mode use your own `admin.`, `meet.`, `talk.` and `api.` names; see [External Mode](#external-mode-real-domain)):

| App | URL (internal mode) |
|---|---|
| Admin Console | http://admin.voipbin.test:3003 |
| Talk | http://talk.voipbin.test:3005 |
| Meet | http://meet.voipbin.test:3004 |
| REST API | https://api.voipbin.test:8443 |

Sign in to the Admin Console with the email and password from the install output. On a browser that does not trust the install's certificate authority, accept the API certificate first (see [Self-Signed Certificate Workaround](#self-signed-certificate-workaround)); to open the apps from another machine, map the `*.voipbin.test` names to the server first ([Networking & DNS](#networking--dns)).

**Other ways to get an account.** To set a new password for the admin email on a finished install, set `VOIPBIN_ADMIN_PASSWORD` as shown in [Install with the Scripts](#install-with-the-scripts) and run `./scripts/create-admin.sh --email <admin email> --reset`. On the script install, create the first login with `scripts/create-admin.sh` ([Install with the Scripts](#install-with-the-scripts)). When an email provider is configured ([Provider keys](#provider-keys)), the self-service signup `POST /auth/signup` also works against your own `api.<domain>:8443`, exactly like the hosted service. Without an email provider the account is created but its verification email cannot be sent, so it cannot be verified until a provider is configured. It sends a real verification email through your email provider, with a link built from `EMAIL_VERIFY_BASE_URL` (in `.env`, or after a guided install in the Komodo Variable `VOIPBIN__EMAIL_VERIFY_BASE_URL`). The request and response shape is in the signup page of the Quickstart on docs.voipbin.net; only the base URL differs.

#### Admin Console

![Admin Console with sample data](../docs/images/admin.gif)

The Admin Console is where you set up and watch the platform. What you see depends on the role of the signed-in agent; the first admin of a guided install sees everything below.
- Visual flow editor for call and message handling
- Numbers, channel connections (LINE, WhatsApp, and KakaoTalk), agents, extensions, trunks, contacts, and cases
- AI assistants, AI teams, knowledge bases, MCP servers, and the records of AI calls, summaries, audits, and prompt proposals
- Dashboards for voice, messaging, AI, and the platform, and the event timeline of each flow run
- For admins: the customer profile, outbound settings, billing, and access keys
- For project admin accounts, including the first admin of a guided install: customers, carrier providers with diagnostics, and routes

#### Talk (Agent Team Messenger)

![Talk with sample data](../docs/images/talk.gif)

Talk is the workspace for agents:
- Team channels, direct messages, threads, and mentions, with cases and calls shared as references in a message
- Cases with the linked customer conversation, and contacts
- Browser calls on your WebRTC extension: dialpad, call history, transfer, and recording
- During a call, live interpretation between two languages, or a live transcript (the transcript is off while interpretation runs); both are kept in the call details afterwards. Both need the Google key file described in [Provider keys](#provider-keys)
- Colleagues' online status in the Agents list
- Also on Android phones: see [voipbin/talk-release](https://github.com/voipbin/talk-release) for the APK (Android 8.0 or later). With a self-hosted server, version 0.0.2 or later receives calls only while the app is on the screen, with the screen on.

#### Meet (Voice Conferencing)

![Meet with sample data](../docs/images/meet.gif)

Meet provides voice conferencing in the browser:
- Join an audio conference with its link or ID
- Set the name others see
- Mute control and a speaking indicator

### What Gets Created

Test account seeding only runs when `VOIPBIN_SANDBOX_DEV_SEED=true` is set in `.env` (off by default, for local evaluation only; it needs `jq` on the host). When enabled, `start` creates:

| Resource | Value |
|----------|-------|
| **Admin Account** | `admin@localhost` / `admin@localhost` |
| **Extension 1000** | Password: `pass1000` |
| **Extension 2000** | Password: `pass2000` |
| **Extension 3000** | Password: `pass3000` |
| **Initial Balance** | $100,000.00 |

The seed does not run `prepare-customer`; see [Connecting a PSTN Carrier](#connecting-a-pstn-carrier) before you place carrier calls. Never enable it on a host reachable from the internet.

### Poppy (personal agent sign-in)

A Poppy lets the personal AI agents of your customers reach your company over the [Personal Agent Protocol](https://personalagentprotocol.org/). You create it in the Admin Console (or with `POST /v1.0/poppies`), and with sign-in turned on an agent can act for a customer who proved a mobile number with a code sent by text message, or an email address with a code sent by email. Each method has its own switch. Sign-in emails are sent through your email provider ([Provider keys](#provider-keys)) from a fixed voipbin.net sender address (with Mailgun, also through the fixed sending domain `mailgun.voipbin.net`). Your own provider account does not own these domains, so expect it to refuse the message. Delivery has not been verified on a self-hosted install, so test email sign-in before you offer it.

#### Public address

A Poppy needs the public API address to be `https://` with a host name on port **443**, without a path. **A default install serves the API on `:8443`, so it cannot offer Poppy.** On such an address turning sign-in on still succeeds, but generating the documents is refused with `409` (`POPPY_ISSUER_UNAVAILABLE`), and nothing is served to personal agents. On such an address poppy-manager also logs one error line when it starts (`The public address of Poppy can not carry issuers, no Poppy is served`); if you do not use Poppy you can ignore it. There are two ways to get port 443:

- On a **new** install, choose the built-in [web reverse proxy](#web-reverse-proxy-port-less-urls) (external mode with your own certificate). Do not run `init.sh` again on an existing install to get it: that replaces the database passwords, and a Komodo install refuses. Use your own proxy there.
- Put your own proxy with a trusted certificate in front of the API and set `API_PUBLIC_BASE_URL=https://<your API host>` (in `.env`; on a Komodo install in the Variable `VOIPBIN__API_PUBLIC_BASE_URL`), then run `sudo ./voipbin start` (an install made before `poppy-manager` first finishes [that upgrade](#poppy-manager-existing-installs), do not just add the service and start). The proxy has to connect to api-manager from a private address and send `X-Forwarded-For`; otherwise all visitors share one limit for sign-in codes (text message and email). On a host install a later `init.sh` run derives the address from the domain again and overwrites your value.

The issuer of every Poppy is `<public API address>/poppies/<Poppy id>`. A domain serves the two documents of a Poppy either as uploaded copies or through a proxy in its web server that fetches them from your API. The proxy verifies the certificate of your API, so it needs a publicly trusted one. Copy the proxy settings from the Admin console of your install (the Publish section of the Poppy, tab "Proxy with nginx"); the example in the public API documentation names the hosted VoIPBin host, which you have to replace with your own API host. If you change the public API address or the domain of your install after publishing: for uploaded copies, download the documents and upload them again; for a proxied domain, copy the proxy settings from the Admin console again, replace the old ones in your web server and reload it (nginx looks the name up only when it starts or reloads). After a full reset you create the Poppy again and it has a new id, so changing only the API host is not enough. Agents that signed in before may have to sign in again. Behind any reverse proxy, including the built-in one, the request rate limits of the public Poppy routes are counted by the proxy's address and so are shared by all visitors; `X-Forwarded-For` only separates visitors for the sign-in code limit (text message and email). Each sign-in code sent by text message is a message that your carrier charges for.

#### Signing key encryption

The signing keys of the Poppy issuers are stored encrypted by poppy-manager with `POPPY_ENCRYPTION_KEYS`, in the same format as the other stored-secret keys (`<version>:<base64 of 32 random bytes>`, comma separated). `init.sh` generates it on install. An empty value lets the service start but sign-in cannot be turned on (`409` `POPPY_SIGN_IN_NOT_CONFIGURED`); a **malformed value stops poppy-manager**.

**Back it up**: it is in `.env`, or after a guided install in `.env.komodo`. Without the key the stored signing keys cannot be read: turn sign-in off and on again (or rotate the signing key) to create new ones, and signed-in agents have to sign in again.

To replace the key:

1. Add the new key with a higher version and keep the old one: `POPPY_ENCRYPTION_KEYS=1:<old>,2:<new>` (on a Komodo install edit the Variable `VOIPBIN__POPPY_ENCRYPTION_KEYS`), then `sudo ./voipbin start`.
2. `docker compose exec poppy-manager /app/bin/poppy-control poppy-key reencrypt` (on a Komodo install run `export COMPOSE_ENV_FILES=.env,.env.komodo` first). It prints how many keys use each version.
3. Only when it reports `failed: 0` remove the old entry and run `sudo ./voipbin start` again. Keep the old key with any backup you may still restore, and as long as you may [go back to the release before Poppy manager](#going-back-to-the-release-before-poppy-manager): the old tables are encrypted with it.

### Developer's Playground

> The `admin@localhost` credentials and extensions 1000/2000/3000 used in the
> examples below only exist if the stack was started with
> `VOIPBIN_SANDBOX_DEV_SEED=true` (opt-in, off by default). With the guided
> install, log in with your own admin email instead.

#### REST API Access

The API Manager exposes a full REST API at `https://api.voipbin.test:8443`.

**Authentication:**

```bash
# Login and get JWT token
curl -sk -X POST https://api.voipbin.test:8443/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username": "admin@localhost", "password": "admin@localhost"}'

# Response: {"username": "admin@localhost", "token": "eyJhbGciOiJIUzI1NiIs..."}
```

**API Examples:**

```bash
TOKEN="your-jwt-token"

# List extensions
curl -sk https://api.voipbin.test:8443/v1.0/extensions \
  -H "Authorization: Bearer $TOKEN"

# Create extension
curl -sk -X POST https://api.voipbin.test:8443/v1.0/extensions \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"extension": "4000", "password": "pass4000", "name": "Extension 4000"}'

# Get customer info
curl -sk https://api.voipbin.test:8443/v1.0/customer \
  -H "Authorization: Bearer $TOKEN"
```

#### SIP Testing Workflow

##### 1. Verify Extensions Are Registered

```bash
docker exec voipbin-ast-registrar asterisk -rx "pjsip show endpoints"
```

##### 2. Register a Softphone

Configure your SIP client with:

| Setting | Value |
|---------|-------|
| **Username** | `1000` (or 2000, 3000) |
| **Password** | `pass1000` (or pass2000, pass3000) |
| **Domain** | `{customer_id}.reg.voipbin.test` |
| **Proxy** | `sip.voipbin.test:5060` |

> **Tip:** Get your customer_id with `voipbin> api login <your admin email>` and then `voipbin> api get /v1.0/customer`

##### 3. Verify Registration

```bash
# Check Asterisk registrations
docker exec voipbin-ast-registrar asterisk -rx "pjsip show contacts"

# Check Kamailio location table
voipbin> kam ul.dump
```

##### 4. Make a Test Call

From extension 1000, dial `2000`. Monitor the call:

```bash
# Watch Kamailio logs
voipbin> logs -f kamailio

# Watch Asterisk call events
voipbin> ast core show channels
```

### Other Web Interfaces

The RabbitMQ management UI is on `http://localhost:15672` of this host only (use an SSH tunnel from elsewhere). Its user is `voipbin` and its password is random per install (`RABBITMQ_DEFAULT_PASS` in `.env`, or in `.env.komodo` after a guided install). To enable telephony, messaging, email and AI features, add the provider keys described in [Provider keys](#provider-keys).

---

## Operations and Upgrades

### Day-to-Day Operations

Once installed, `sudo ./voipbin` is the interactive command center: status, logs, restart, debug shells (`ast`, `kam`, `db`, `api`), backup and restore, version pinning and updates. It wraps the same `scripts/*.sh` entry points used in the install.

```bash
sudo ./voipbin                       # interactive CLI
sudo ./voipbin status                # services and endpoints
sudo ./voipbin logs -f api-manager   # follow one service
sudo ./voipbin restart api-manager
sudo ./voipbin doctor                # read-only diagnosis with the exact fix per failure
sudo ./voipbin start                 # apply a changed .env (recreates containers whose environment changed)
```

`restart` does not read `.env` again; use `start` after you change a value in `.env`. On a Komodo install every command that starts, stops or removes containers goes through Komodo (see [Komodo](#komodo-deployment-control-plane)). Undo the host changes of the install with `sudo ./voipbin clean --dns` and `sudo ./voipbin clean --network`. The Kamailio and RTPEngine addresses that the install added to the network interface stay until a reboot; remove them earlier with `sudo ip addr del <address>/<prefix> dev <interface>`. In internal mode mkcert and its trusted CA stay too. `clean` with `--volumes`, `--images`, `--purge` or `--all` lists what it removes and asks for `yes` (`--force` skips the question).

### The Interactive CLI

The `voipbin` CLI is your command center for the entire install (it wraps the scripts in `scripts/`). It provides an interactive shell with context-aware commands, tab completion, and history.

```bash
# Launch interactive mode
sudo ./voipbin

# Or run single commands
sudo ./voipbin status
sudo ./voipbin logs -f api-manager
```

#### Start Screen and Slash Commands

On a UTF-8 terminal, `sudo ./voipbin` opens a start screen: a header (install
state, mode, current directory), a one-line notice, an input box between two
rules, and a two-line status bar below it:

```
Env: running | Services: 12/45 | DNS: ● | Net: ● | Mode: internal
Try "/status" or "/logs <service>" · /help for commands · /exit to quit
```

The status bar is read when the screen starts and again after commands that
change or report the state (`install`, `start`, `stop`, `restart`, `update`,
`status`, ...); it is not polled. Slash commands are aliases of the commands
above: `/help`, `/install`, `/status`, `/start`, `/stop`, `/restart`, `/logs`,
`/doctor`, `/update`, `/version`, `/clear`, `/exit` (`/` alone lists them, Tab
completes them). The plain words (`status`, `logs api-manager`, ...) and the
`ast`, `kam`, `db`, `api` contexts work as before. When input or output is
not a terminal (pipes, CI), or `NO_COLOR` is set, or `TERM=dumb`, or the
terminal is not UTF-8, the CLI keeps the classic `voipbin>` prompt and output.

#### Command Categories

##### Service Control

| Command | Description |
|---------|-------------|
| `start [service]` | Start all services or a specific service |
| `stop [service] [--all]` | Stop services (keeps infrastructure by default) |
| `restart [service]` | Restart all or specific service. Restarting `asterisk-call` / `asterisk-conference` / `asterisk-registrar` automatically restarts its paired `-proxy` sidecar too (they share a network namespace; restarting the Asterisk container alone would leave the sidecar orphaned; see the comment on that service in `docker-compose.yml.dist`). |
| `status` / `ps` | Display service status with endpoints |
| `logs [-f] <service>` | View service logs (`-f` for follow mode) |

##### Debug Shells

| Command | Context | Description |
|---------|---------|-------------|
| `ast` | Asterisk CLI | Enter Asterisk console for call debugging |
| `kam` | Kamailio kamcmd | Enter Kamailio command interface |
| `db` / `mysql` | MySQL | Execute SQL queries directly |
| `api` | REST Client | Make authenticated API requests |

**Example: Asterisk Debugging**

```bash
voipbin> ast
voipbin(asterisk)> pjsip show endpoints
voipbin(asterisk)> core show channels
voipbin(asterisk)> exit
voipbin>
```

**Example: API Requests**

```bash
voipbin> api
voipbin(api)> login <your admin email>
voipbin(api)> get /v1.0/extensions
voipbin(api)> post /v1.0/extensions {"extension": "5000", "password": "secret"}
voipbin(api)> exit
```

##### Extension Management

| Command | Description |
|---------|-------------|
| `ext list` | List all extensions. For all `ext` commands log in first in the same session (`api login <your admin email>`); without it the CLI tries the development seed account |
| `ext create <ext> <pass> [name]` | Create new extension |
| `ext delete <id>` | Delete extension by ID |

##### Infrastructure Management

| Command | Description |
|---------|-------------|
| `dns status` | Check DNS configuration |
| `dns list` | List all DNS domains and their purposes |
| `dns test` | Test domain resolution |
| `dns setup` | Configure DNS forwarding on the host and start CoreDNS when it is not running; does not write the Corefile |
| `dns regenerate` | Rewrite the Corefile and restart CoreDNS if it is running; when the host IP changed, also update the addresses and the certificate (see [Dynamic IP Detection](#dynamic-ip-detection-after-rebootnetwork-change)) |
| `network status` | Show network configuration |
| `network setup` | Create VoIP network interfaces |
| `network teardown` | Remove VoIP network interfaces |
| `certs status` | Check SSL certificate status |
| `certs trust` | Install mkcert CA (with `sudo` it is the CA of root; for your own CA run `mkcert -install`) |

##### Sidecar Management Commands

These commands use manager container CLIs for direct resource management:

**Core Resources:**

| Command | Description |
|---------|-------------|
| `customer` | Customer management (list/create/get/delete/update) |
| `agent` | Agent management (list/create/get/delete/login/update-*) |
| `billing` | Billing accounts and records |
| `number` | Phone number management |
| `registrar` | SIP extensions and trunks |

**Communication:**

| Command | Description |
|---------|-------------|
| `call` | Call management (list/get/hangup) |
| `conference` | Conference management |
| `conversation` | Conversation accounts and messages |
| `talk` | Talk chat and messages |

**Automation:**

| Command | Description |
|---------|-------------|
| `flow` | Flow/IVR management |
| `campaign` | Campaign management |
| `outdial` | Outdial management |
| `queue` | Queue management |
| `route` | Route management |

**Utilities:**

| Command | Description |
|---------|-------------|
| `tag` | Tag management |
| `storage` | Storage accounts and files |
| `transfer` | Transfer operations |
| `tts` | Text-to-speech |
| `webhook` | Webhook operations |
| `hook` | Test webhook operations |

> **Tip:** Run `voipbin> <command>` without arguments to see available subcommands.

##### Maintenance

| Command | Description |
|---------|-------------|
| `install [options]` | Guided install: host checks, configuration, host setup, start, verification, first admin account (see [Guided Install](#guided-install-sudo-voipbin-install)) |
| `init` | Generate configuration only (.env, certs); `install` runs it for you |
| `version [--json]` | Show pinned image versions (table or JSON) |
| `update [images\|scripts\|all]` | Update Docker images or scripts (pinned repos: `update all` = full safe upgrade: backup, git pull, migrate, recreate, verify) |
| `update --check` | Dry-run to preview updates |
| `backup` | Data backup (MySQL, PostgreSQL, recordings, config; not ClickHouse) into `backups/<ts>/`; the last 7 are kept. Exit code `0` only when the backup was made |
| `restore <ts> --force` | Restore DATA from a backup (DESTRUCTIVE; services must be stopped except db/redis/postgres/rabbitmq; postgres must run when the backup holds `postgres.dump`, rabbitmq when the backup's RabbitMQ password differs; for the commands see [Backup, Restore and Scheduled Jobs](#backup-restore-and-scheduled-jobs)). Exit code `0` only for the list and a completed restore |
| `rollback [N]`, `rollback --list` | Replay image override snapshots. Refused when `versions.lock` exists (the normal case); for data recovery use `restore` |
| `clean [options]` | Remove containers, data or generated files (asks for `yes`; `--force` when scripted) |
| `config [key] [value]` | View/set CLI configuration |
| `doctor` | Read-only diagnosis at any stage; one `DOCTOR` line per check and a `FIX` line per failure |
| `env check` | Compare `.env` (and `.env.komodo`) with `.env.template`; names only, never values (see [Komodo](#komodo-deployment-control-plane)) |
| `komodo setup \| health` | Install or repair Komodo, or print one health line |
| `prepare-customer` | Make the admin's customer ready for PSTN calls (see [Connecting a PSTN Carrier](#connecting-a-pstn-carrier)) |
| `help [command]`, `?` | Command list or the help of one command |

#### Interactive Shell Features

- **Tab Completion**: auto-complete commands and service names
- **Command History**: use the arrow keys to navigate previous commands
- **Context Modes**: enter `ast`, `kam`, `db`, or `api` for specialized shells

```
voipbin> ast                        # Enter Asterisk context
voipbin(asterisk)> pjsip show endpoints
voipbin(asterisk)> exit             # Return to main shell

voipbin> api                        # Enter API context
voipbin(api)> login <your admin email>
voipbin(api)> get /v1.0/extensions
```

#### Configuration

The CLI stores settings in `~/.voipbin-cli.conf`:

```bash
voipbin> config                    # Show all settings
voipbin> config log_lines 100      # Set log lines to 100
voipbin> config reset              # Reset to defaults
```

| Setting | Default | Description |
|---------|---------|-------------|
| `api_host` | localhost | API hostname |
| `api_port` | 8443 | API port |
| `log_lines` | 50 | Number of log lines to display |
| `colors` | True | Enable colored output |
| `asterisk_container` | voipbin-ast-call | Default Asterisk container |
| `history_size` | 1000 | Number of history entries kept |

---

### Komodo (deployment control plane)

A new install made with `sudo ./voipbin install` deploys through [Komodo](https://komo.do). There is no switch to leave it out. Komodo runs next to the main stack, and every `voipbin` command that starts, stops, restarts, pulls or removes containers goes through it.

**What runs**

- Komodo core and its MongoDB, as the separate compose project `komodo` (`komodo/docker-compose.yml`). Core listens on `127.0.0.1:9120` only, self-registration is disabled and new users are not enabled.
- The Komodo agent (periphery) as the host systemd service `periphery` (`/usr/local/bin/periphery`), started on boot with `Restart=on-failure`. It connects out to core on the loopback address and its terminals are disabled. In this connection direction it opens no listening socket of its own (check with `sudo ss -ltnp | grep periphery`).
- Versions are pinned in `komodo/versions.env` (the agent binary by sha256, the images by digest). They are not part of `versions.lock`; to change a pin, edit that one file and run `sudo ./voipbin komodo setup`.
- Supported hosts: x86_64 with systemd (the agent binary is x86_64 only).

**What it does for you**

- The container variables of the main stack (including the keys, passwords and certificates that `init.sh` generates) are stored as Komodo Variables, and the stack reads them from `.env.komodo`. `.env` keeps only the host-side values (for example the ones the host scripts read) and the empty ones.
- Writes that used to edit `.env` in place (IP changes, certificate renewal with `install-certs.sh`, `setup-dns.sh --regenerate`) now update the Komodo Variable first and then the copy `.env.komodo`. A Variable is limited to 10,000 characters; a longer certificate chain is refused before anything is written.
- `sudo ./voipbin doctor` fails when Komodo (core, database, authentication, agent, stack) is not healthy, like it does for the database, Redis and RabbitMQ; `sudo ./voipbin status` shows the same parts as a status list, and the check after `update all` counts a failed Komodo as a failed verification. `sudo ./voipbin komodo health` prints a one-line summary of the core, database, authentication, agent and stack state.
- `sudo ./voipbin env check` compares `.env` (and `.env.komodo`) with `.env.template` and lists the names of keys that are missing or unknown and an empty API certificate or key, reports when fewer than half of the template's keys are present, then prints a `VOIPBIN_ENV:` summary line. It only reports: it never prints a value and changes nothing. Exit code 0 means nothing to fix, 30 warnings or errors, 2 a file cannot be read.
- `sudo ./voipbin backup` also saves the Komodo database (`komodo-mongo.archive.gz`), `.env.komodo` and the API key file; `sudo ./voipbin restore` puts them back before it restores the rest. A backup taken with Komodo can only be restored on an install that runs under Komodo, and the other way round.

**Security notes**

- The Komodo database and `.env.komodo` hold the generated secrets (they are no longer in `.env`), in plain text, and the Komodo admin account can run anything on this host as root. Treat the admin password (`komodo/admin-password`), the API key file (`komodo/cli-key`), `komodo/.env`, `.env.komodo` and the backups like `.env`: they are mode 600; the install files belong to the user who owns the install directory and the backups to the user who ran `voipbin backup` (root with `sudo`). The Komodo database also keeps the earlier values of changed Variables in its update history, so a backup holds old secrets too.
- Open the Komodo UI through an SSH tunnel (`ssh -L 9120:127.0.0.1:9120 <host>`, then `http://127.0.0.1:9120`); do not publish port 9120.
- The Komodo UI can redeploy the stack. Use it to apply a changed value; a hook installed at `/usr/local/lib/voipbin/komodo-hook.sh` refuses a UI deploy while a `voipbin` command is running, so it cannot overlap one. A value you change in a Komodo Variable is kept; it reaches the containers on the next `sudo ./voipbin start` or deploy from the UI, not on a `restart`, which does not recreate them.

**If Komodo is down**

Every command that needs it stops with exit code 21 and tells you what failed. Repair with `sudo ./voipbin komodo setup` (safe to repeat; it needs the network only when the agent binary or an image is missing). If you cannot wait, run the commands yourself with both environment files, for example:

```bash
export COMPOSE_ENV_FILES=.env,.env.komodo
docker compose stop            # or: docker compose up -d
docker compose -p komodo -f komodo/docker-compose.yml --env-file komodo/versions.env --env-file komodo/.env up -d
sudo systemctl restart periphery
```

If the Komodo database was lost, remove `komodo/.adopted` and, when its Docker volume `komodo_mongo-data` is gone too, also `komodo/.env` and `komodo/cli-key`. Move every container value you added to `.env` (for example provider keys or `PSTN_WHITELIST_IPS`) to `.env.komodo` first: `komodo setup` stops with exit code 2 while `.env` still holds one. Then run `sudo ./voipbin komodo setup`: it rebuilds the Variables from `.env.komodo`. `POPPY_ENCRYPTION_KEYS` is one of the required Variables, so before you do that your `docker-compose.yml` has to pass it to poppy-manager (see [Poppy manager](#poppy-manager-existing-installs)) and `.env.komodo` has to hold its value; put it in `.env.komodo`, not in `.env`. An install that already used the key has both: do not create a new one, or the stored signing keys cannot be read.

**Existing installs are not migrated.** An install made before Komodo was added, or one set up with `init.sh` and `start.sh` only, keeps running the host `docker compose` directly; `update all` does not add Komodo. `komodo setup` refuses to run (exit code 2) on a host that already has the stack's containers, its database volume or the install marker and no Komodo files, or when docker cannot be queried. `doctor` shows a warning line for an install without Komodo.

**Removing it.** `sudo ./voipbin clean --purge` also removes `.env.komodo`, the Komodo variables (they are in the Komodo database), the periphery service and its files, the hook, and the Komodo containers and data. Without `--volumes` the main database volume stays, but its passwords are gone with the Variables, so keep a backup first.

---

### Backup, Restore and Scheduled Jobs

```bash
sudo ./voipbin backup                    # backup into backups/<timestamp>/ (the last 7 are kept)
sudo ./voipbin restore                   # list the available backups

# Restore on the same install: stop everything, then start only the data services
# (for another server see "Restoring on another install" below)
sudo ./voipbin stop --all
sudo ./voipbin start db
sudo ./voipbin start redis
sudo ./voipbin start postgres            # leave out if your docker-compose.yml has no postgres service
sudo ./voipbin start rabbitmq
sudo docker ps                           # repeat until all of them are healthy
sudo ./voipbin restore <timestamp> --force
sudo ./voipbin start                     # only after "Restore complete" and the steps for older backups below
```

**Restoring a backup made before `poppy-manager`, or before Poppy?** Follow [Restoring a backup made before Poppy manager](#restoring-a-backup-made-before-poppy-manager) and, for a backup older than Poppy, [Restoring a backup taken before Poppy](#restoring-a-backup-taken-before-poppy), before `voipbin start`.

`backup` dumps MySQL (all databases) and PostgreSQL (the knowledge bases, `postgres.dump`), archives the recording volumes and copies `.env`, `certs/` and `versions.lock` (plus the Komodo parts on a Komodo install). It does not include ClickHouse (timeline data) or `docker-compose.yml`. It runs while the services are up. **A backup holds your secrets and the text of your knowledge bases in plain text** (`.env`, on a Komodo install also `.env.komodo` and the Komodo database, and `postgres.dump`); copy it off the host. `restore` is destructive: it needs `--force` and all services stopped except `db`, `redis`, `postgres` and `rabbitmq`, overwrites current data and flushes Redis afterwards. `rollback` is a different thing (image override history, unpinned repositories only); use `restore` for data.

**PostgreSQL in backup and restore.**

- `backup` needs the `postgres` service running. `voipbin stop` (without `--all`) stops it too: start it again with `sudo ./voipbin start postgres`. When the dump fails the whole backup fails, so `update all` stops there as well. Only an install whose `docker-compose.yml` has no `postgres` service is backed up without it, and `backup` says so.
- For a backup that holds `postgres.dump`, `restore` needs `postgres` running. It loads the dump into a second database first and then renames it over the live one, so the knowledge bases stay as they were when anything fails before that, and tables that are not in the backup do not remain. While it runs the disk has to hold the knowledge bases twice, and a large one takes several minutes (the search index is built again). Database-level settings and grants you added by hand are not restored. If a restore is interrupted, run the same command again.
- The password of the database role is set when its volume is first created and is not part of the dump. `restore` sets it to the `POSTGRES_PASSWORD` of the restored configuration (when `postgres` is running), so a backup of one install can be restored on another. For RabbitMQ see "RabbitMQ password" below.
- A backup made without `postgres.dump` leaves the knowledge bases as they are.
- A dump that was taken before the current `rag-manager` build is converted again after the restore. With a real Google key that is at least one billed request per chunk (see [rag-manager embedding model](#rag-manager-embedding-model-existing-installs)).

**Exit codes.** `backup` exits `0` only when the backup was made. `restore` exits `0` only for the list (no arguments) and for a restore that printed `Restore complete`. A refusal, a wrong argument and a failed step exit `1`; on a Komodo install a failed Komodo step exits with its own code. A warning (for example a Redis flush that failed) does not change the code, so read the output of a restore. A script or a cron job can rely on this, for example in the crontab of `root` (use the path of your checkout):

```
0 3 * * * cd /path/to/voipbin/install && ./voipbin backup >>/var/log/voipbin-backup.log 2>&1 || logger -p user.err "voipbin backup failed"
```

**RabbitMQ password.** RabbitMQ keeps the password of the first start of its volume. `restore` sets it to the `RABBITMQ_DEFAULT_PASS` of the restored configuration, so the services can log in after a backup of another install is restored.

- When the RabbitMQ user and password of the backup are the current ones, `restore` also works with `rabbitmq` stopped or not answering, and says that the password was not checked. If the backup is from another install, or an earlier restore was interrupted, start `rabbitmq` and run the same restore again.
- When they differ, `rabbitmq` has to be running. Otherwise `restore` stops before anything changes and prints the command that starts it.
- When the RabbitMQ user of the backup does not exist in the broker (someone changed `RABBITMQ_DEFAULT_USER` before the first start), `restore` stops before anything changes and prints the commands that create it.
- A value that `.env` reads differently in a shell and in Docker Compose (for example a backslash without quotes) is not supported. The values that `init.sh` generates are letters and digits.

**Restoring on another install.** A backup taken on a Komodo install can only be restored on a Komodo install, and the other way round.

1. Install the new server the same way as the old one. For a backup of a Komodo install run `sudo ./voipbin install`. For a backup of a host install do not use `install`, which always sets up Komodo: follow [Install with the scripts](#install-with-the-scripts).
2. Copy the backup folder into `install/backups/`, so that `install/backups/<timestamp>/manifest.json` exists.
3. `sudo ./voipbin stop --all`
4. Start the data services. Komodo install: `sudo ./voipbin start db`, then the same for `redis`, `postgres` and `rabbitmq`. Host install: `sudo docker compose up -d db redis postgres rabbitmq`. Wait until `sudo docker ps` shows the `db`, `postgres` and `rabbitmq` containers as `(healthy)`.
5. `sudo ./voipbin restore <timestamp> --force`
6. `sudo ./voipbin start`

After the restore the admin password is the one of the backup, not the one the new install printed. If the restore fails after it imported MySQL, fix the problem and run the same restore again right away. Do not restart `db` first, and do not run `stop --all`: after a restart of `db` the MySQL root password of the configuration may no longer match the imported data.

#### Scheduled Jobs

`schedule-manager` (container `voipbin-schedule-mgr`) is the platform's internal
cron: DB-stored schedule rows, dispatched via the same RabbitMQ RPC every other
manager uses, no external CronJob or host crontab anywhere. The DB migration seeds schedules; the three below are the ones this install relies on (others may exist in newer service versions):

| Schedule | Cadence | Enabled by default? | What it does |
|----------|---------|----------------------|---------------|
| `number-renew` | daily | yes | Renews phone numbers via number-manager (`/v1/numbers/renew`) |
| `execution-retention` | daily | yes | Prunes the scheduler's own execution audit rows older than 90 days |
| `database-backup` | nightly | **no upstream**, `./scripts/start.sh` enables it | `mariadb-dump` plus gzip of `bin_manager` only (not `asterisk`), written to `backups/scheduled-db/` on the host (retains the newest 7) |

`database-backup` ships disabled in the upstream seed migration.
`start.sh` enables it on every run (idempotent, a no-op once already
enabled), so a normal `./scripts/start.sh` install ends up with all three
enabled. If you skip `start.sh` (e.g. `docker compose up -d` directly) or the
enable step logged a warning, enable it yourself:
```bash
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule enable database-backup
```

```bash
# Inspect schedule state and history (no RabbitMQ dependency, works even if the broker is down)
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule list
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule get number-renew
docker exec voipbin-schedule-mgr /app/bin/schedule-control execution list --schedule-id <uuid>

# Disable/enable a misbehaving schedule
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule disable number-renew
```

**`database-backup` vs `voipbin backup`:** these are deliberately separate and
do not share retention or layout. `voipbin backup` (above) is a
manually-triggered snapshot: MySQL (all databases) + PostgreSQL (knowledge bases) + call recordings + `.env`/certs/
`versions.lock` (plus the Komodo parts) + a `manifest.json`, meant for disaster recovery and upgrades.
The scheduler's `database-backup` is a narrower, automatic
`mariadb-dump` backup that runs unattended every night as a safety net
between manual backups. They land in different subdirectories of `backups/` (`<ts>/` for the
manual CLI backup, `scheduled-db/` for the scheduler) precisely so neither
one's retention pruning touches the other.

`./scripts/check-install.sh` includes a `scheduler` check confirming
schedule-manager is running and all three schedules above are enabled, see
"Troubleshooting" if it fails.

#### Host-side gaps (operator runbook, out of scope for install automation)

Two maintenance tasks structurally cannot move inside the platform and stay
manual/operator-owned:

- **Offsite copy of backups.** Neither `voipbin backup` nor the scheduler's
  `database-backup` copies anything off the host. `backups/` is local disk,
  rsync or otherwise ship it to remote/object storage yourself on whatever
  cadence your recovery objective requires (e.g. a host cron job or a
  systemd timer running `rsync -a backups/ user@remote:/path`, entirely
  outside this repo).
- **Host-level maintenance.** OS package updates, Docker Engine upgrades,
  disk space/log rotation on the host, and kernel/security patching are the
  operator's responsibility; nothing in this install observes or manages
  host OS state.

---

### Upgrading an Existing Install

**Installs created before the service-owned database schema are not
supported.** Earlier installs created the main database (`bin_manager`) with
a separate Alembic migration stream. Each service now creates and migrates its
own tables when it starts, and there is no migration path from the earlier
layout and no data transfer between the two. Do **not** run `update all` on an
earlier install: the services would try to create their tables on top of
tables the old stream created. Reinstall instead: the full reset is
`sudo ./voipbin clean --volumes --purge --network` (it deletes all data), after which you
follow [Install](#install) again. To check whether an
install is an earlier one, run:

```bash
docker exec voipbin-db sh -c "MYSQL_PWD=\"\$MYSQL_ROOT_PASSWORD\" mysql -uroot -N -e \"SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='bin_manager' AND TABLE_NAME='alembic_version'\""
```

`1` means an earlier install (reinstall); `0` means the steps below apply. The
command needs the `db` container to be running (`docker compose up -d db`).

The steps below are the normal procedure for moving an install that already
uses service-owned schemas to a later version.

**Before you change anything, read the Upgrade notes in [CHANGELOG.md](CHANGELOG.md)**
for every release newer than yours, `Unreleased` included. They start with an
ordered list of what to do before `update all`, then `update all`, then what to do
after it. Your local copy is the old one until you pull, so read the new one with
`git fetch origin` and `git show origin/<branch>:install/CHANGELOG.md`.

`docker-compose.yml` and `.env` are yours: `git pull` never changes them and
the CLI never merges them automatically. Upstream changes arrive in
`docker-compose.yml.dist` and `.env.template`, and you merge them by hand.
Run the git steps as the user that owns the checkout (not with `sudo`), from
this `install/` directory. Use an `https://` remote: `sudo` does not forward
`SSH_AUTH_SOCK`, so an SSH remote can fail to fetch when the CLI runs
under `sudo`.

The shape of an upgrade is below. The list in the Upgrade notes decides the order
and which of its steps apply to your install.

```bash
git fetch origin
git show origin/<branch>:install/CHANGELOG.md    # the ordered list; do its step 0 now
sudo ./voipbin backup                            # plus the copies and notes of step 1
git diff HEAD..origin/<branch> -- docker-compose.yml.dist .env.template   # what changed upstream; look before you pull
git pull --ff-only origin <branch>
```

Then finish the preparation (steps 3 to 8 of the list: certificate,
`docker-compose.yml`, `.env`, checks, Komodo Variables), and only then:

```bash
sudo ./voipbin update all
```

If the checkout is not owned by root and the CLI runs as root, the CLI runs its
git commands as the checkout owner, so file ownership is preserved. If your
environment drops variables under `sudo` (for example a local monorepo path
used for migrations), pass them explicitly:
`sudo VOIPBIN_MONOREPO_DIR=<path> ./voipbin update all` (a sudoers policy
that resets the environment can reject this; allow it with the `SETENV` tag
or set the variable in a root shell instead). Running the scripts
directly as root (the classic way) still works, but unprivileged git plus
`sudo ./voipbin` is the supported combination.

`update all` takes a backup, updates the scripts, syncs image digests into your `docker-compose.yml`, pulls the images, runs the database migrations, recreates containers, then verifies the stack. Containers are recreated, so expect a
brief service interruption (calls and API requests in flight can fail).

The full `docker-compose.yml.dist` and `.env.template` diff is authoritative:
re-read it for new services, healthchecks, volumes and settings instead of
relying on a summary.

For a file you edited, compare it directly with the new template, see
[Merging docker-compose.yml and .env](#merging-docker-composeyml-and-env). A 3-way
merge is safe only when you know the commit whose template your file already
reflects completely (after a pull, `HEAD` is not that commit):
`git show <that commit>:install/docker-compose.yml.dist > /tmp/old.dist; git show origin/<branch>:install/docker-compose.yml.dist > /tmp/new.dist; git merge-file docker-compose.yml /tmp/old.dist /tmp/new.dist`
(adjust the paths to where your checkout keeps `install/`, and review any
conflict markers).

After the merge, `docker compose config -q` should print nothing. On a Komodo install run it with `export COMPOSE_ENV_FILES=.env,.env.komodo` set, the same as in [Komodo](#komodo-deployment-control-plane), because the container variables are in `.env.komodo`.

To adopt only the image digest updates of `versions.lock.dist` without a full merge, run `COMPOSE_FILE=docker-compose.yml scripts/sync-compose-images.sh` (`update all` does this as one of its steps).

On a Komodo install the container variables live in Komodo (and its copy `.env.komodo`) rather than in `.env`. `sudo ./voipbin env check` compares both files with `.env.template` and lists, by name only, the keys that are missing or unknown after a merge and an empty API certificate or key.

#### Merging docker-compose.yml and .env

These are steps 4 to 6 of the ordered list in the Upgrade notes of
[CHANGELOG.md](CHANGELOG.md). The points below cover the changes from the first
installs with service-owned schemas up to the `poppy-manager` and
`gemini-embedding-001` `rag-manager` builds; for later changes, use the
difference itself and the Upgrade notes of those releases. Run the commands in
`install/`, after `git pull`.

**`docker-compose.yml`.** If you never edited it, copy the template over it:
`cp docker-compose.yml.dist docker-compose.yml`. If you edited it, or are not
sure, run `diff docker-compose.yml docker-compose.yml.dist` and bring every
difference over by hand. You are done when the difference shows only what you
changed on purpose. `image:` lines differ until `update all` has synced them;
once every service block is in your file you can sync them now with
`COMPOSE_FILE=docker-compose.yml scripts/sync-compose-images.sh`. The two Poppy
lines you may keep on `webchat-manager` (see
[Poppy manager](#poppy-manager-existing-installs)) are an allowed difference. Do
not use a git commit as the base of the comparison: `update all` pulls every
time but changes only the image digests of your file, so `HEAD` can be ahead of
what your file holds, and a merge from it drops changes without an error.

Easy to miss (this is not the whole difference):

- Whole service blocks your file does not have: `kamailio-proxy`,
  `interpret-manager`, `push-manager`, `localstt`, `localtts` and
  `poppy-manager`. Without them `update all` stops at the image sync. The
  `localstt` and `localtts` blocks have to be there although they run only when
  you turn their profiles on. If your file has no `x-logging` block at the top,
  leave out the `logging` line of the copied blocks.
- Provider key variables that were renamed: `ENGINE_KEY_CHATGPT` is now
  `OPENAI_API_KEY`, `AUTHTOKEN_MESSAGEBIRD` is now `MESSAGEBIRD_API_KEY`,
  `AUTHTOKEN_TELNYX` and `TELNYX_TOKEN` are now `TELNYX_API_KEY`, `TWILIO_SID` is
  now `TWILIO_ACCOUNT_SID` and `TWILIO_TOKEN` is now `TWILIO_AUTH_TOKEN`. A line
  left under an old name only makes that provider unavailable, and no check
  reports it.
- The voice AI provider keys of `pipecat-script-runner`.
- `MAILGUN_WEBHOOK_SIGNING_KEY` of `email-manager`.
- The Redis password, loopback ports and RTPEngine lines: step 3 of
  [Data services on loopback and the Redis password](#data-services-on-loopback-and-the-redis-password).
- `EXTERNAL_SIP_GATEWAY_FQDN_FOR_PSTN` of `route-manager`,
  `PROVIDER_PROBE_TOKEN` of `kamailio`, `KAMAILIO_INTERNAL_ADDR` of
  `asterisk-call`, and the `ulimits` blocks of `asterisk-call` and
  `asterisk-conference`.
- `HOOK_PUBLIC_BASE_URL` of `conversation-manager` and the `ports` entry of
  `hook-manager`, needed to
  [receive messages from channels](#receiving-messages-from-channels).

If you need a `rag-manager` embedding location
([rag-manager embedding model](#rag-manager-embedding-model-existing-installs)),
add that line after the merge: copying the template over your file removes it.

**`.env`.** A Komodo install keeps these values as Komodo Variables
`VOIPBIN__<name>` instead. Do **not** run `init.sh --yes` or `--force-reinit` to
add them: they also regenerate the database passwords. Make sure the file ends
with a newline before you append a line. Add or change what applies to you (edit the line of a key that is already there, do not add a second one):

| Key | When | Value |
|---|---|---|
| `DOMAIN_NAME_EXTENSION`, `REGISTRAR_DOMAIN` | the suffix was `registrar.` | `reg.<BASE_DOMAIN>` |
| `KAMAILIO_PROBE_TOKEN` | missing or empty | the output of `openssl rand -hex 16` |
| `POPPY_ENCRYPTION_KEYS` | missing or empty | `1:` followed by the output of `openssl rand -base64 32` |
| `MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS` | missing or empty | the same format, a different value for each |
| `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` | you use Twilio | the values of the old `TWILIO_SID` and `TWILIO_API_KEY` |
| provider keys, `MAILGUN_WEBHOOK_SIGNING_KEY` | you changed a key in the database only, or use Mailgun webhooks | the current value: the services now read the environment only |
| `REGISTRAR_URL` | still `wss://sip.<BASE_DOMAIN>:5066` | `wss://reg.<BASE_DOMAIN>` |
| `RTPENGINE_LISTEN_HTTP`, `RTPENGINE_LISTEN_NG` | a bare port number | `127.0.0.1:<port>`, or delete the line |
| `REDIS_PASSWORD` | only when the Redis lines of the template are in your `docker-compose.yml` | the output of `openssl rand -hex 32`; left empty, Redis stays without a password as before |

Then `docker compose config -q` should print nothing (on a Komodo install run
`export COMPOSE_ENV_FILES=.env,.env.komodo` first).

#### Installs from before the `.dist` split

Older checkouts tracked `docker-compose.yml` and `versions.lock` in git. The first `git pull` that brings in `docker-compose.yml.dist` turns that path into a plain rename: your tracked file disappears from the working tree and `docker compose` fails with "no configuration file provided". Such an install also predates the service-owned database schema, so it cannot be upgraded in place and the supported path is a reinstall (see the start of this section). If you only need the old file back (to read it or to export data), do not re-run `init.sh`, which would write a new file; recover it from git, from this `install/` directory:

```bash
git log --all --oneline --diff-filter=D -- docker-compose.yml     # the commit that deleted it
git show <that commit>^:./docker-compose.yml > docker-compose.yml  # the file lived in that commit's parent
```

Use `<commit>^`, not the commit itself, and keep the leading `./`: `git show <rev>:<path>` resolves the path from the repository root. The same two commands recover `versions.lock`. `init.sh` also detects this state (an existing `.env` and no `docker-compose.yml`) and prints this guidance.

#### Exit codes of `update all`

| Code | Meaning |
|------|---------|
| 0 | Success (also for `--check`) |
| 1 | Unexpected error |
| 2 | Precondition failed (another operation holds the lock) |
| 10 | Backup failed (nothing was changed) |
| 11 | Script update (git) failed: not a git repository, detached HEAD, remote branch missing, fetch or pull failed, remote branch not an ancestor of HEAD after pull, or local changes conflict |
| 12 | `versions.lock.dist` disappeared after the re-exec (pinning was removed upstream) |
| 13 | Compose image digest sync failed (including a missing script) |
| 14 | `docker compose pull` failed |
| 15 | `migrate.sh` failed (including a missing script) |
| 16 | `docker compose up -d` failed |
| 17 | Verification: a container is unhealthy, restarting, stopped or still starting, the containers could not be read, or Komodo is not healthy (names are printed; the API ping is still attempted) |
| 18 | Verification: no problem containers, but the api-manager `/ping` failed |
| 19 | Verification: problem containers and a failed api-manager `/ping` |
| 21 | Komodo is not available (installs set up with Komodo only): the check before the backup (`stage=komodo-preflight`; no backup was taken and no image pulled yet), the pull, `up` or the later convergence could not reach it. The message names the part that failed; see the Komodo section. A certificate value that cannot be synced in that first check ends the run with its own code (2 rejected value, 1 other failure) |
| 64 | Unknown `update` subcommand |
| 130 | Interrupted by the user |

`update scripts` (including `--check`) also exits 11 on a failed script update,
and `update all` stops with 11 instead of continuing to the image update. `update all`
(only; not `update scripts` or `update images` on their own) ends with a
`UPDATE_RESULT rc=<n> stage=<name> ...` line that summarizes the outcome.

**What the verification counts.** A healthy default install ends with 0. The
last step watches the containers of the services that are active in
`docker-compose.yml` and calls api-manager `/ping`, for at least 30 seconds and
at most about two minutes. The state at the end decides: a container that
restarted a few times right after the update and then stayed up for 30 seconds
is fine. Two things are printed as notices and are not faults:

- The healthchecks of many services call `wget`, which the minimal service
  images do not contain, so `docker ps` shows those containers as `unhealthy`
  although they are running (`no healthcheck binary (known, not a fault)`).
- `tts-manager` restarts until `GOOGLE_APPLICATION_CREDENTIALS`
  points at a Google Cloud service-account key file
  (`optional feature not configured`, see [Known Limitations](#known-limitations)).

So 17, 18 and 19 mean that something needs a look. Start with
`sudo ./voipbin doctor` and, for each listed service,
`docker compose logs --tail 50 <service>`. 18 and 19 mean the API did not answer.

The check has limits. A service without a working healthcheck that is running
but stuck is not noticed (only api-manager is called), and neither is one that
exits less often than every 30 seconds.

#### Data services on loopback and the Redis password

> **Upgrading now?** Follow the ordered list in the Upgrade notes of [CHANGELOG.md](CHANGELOG.md). While you prepare, skip the steps here that recreate the containers: `update all` does that.

This version publishes MySQL, Redis and RabbitMQ on `127.0.0.1` only, binds the RTPEngine
control sockets to `127.0.0.1`, and starts Redis with a password (`REDIS_PASSWORD`, read by
every service that uses Redis). `docker-compose.yml` is yours and is not rewritten, so an install
made before the data ports moved to loopback keeps listening on every interface and keeps an open Redis until you
merge the change. Nothing breaks in the meantime: an empty or missing `REDIS_PASSWORD` means no
password, as before. You will see the signs of the old state in three places:
`sudo ./voipbin env check` prints `WARN MISSING REDIS_PASSWORD`, `sudo ./voipbin doctor` warns on
`exposure` and `redis-auth`, and `start` prints a warning that Redis runs without authentication.

To move an install that runs `docker compose` on the host (an install deployed through
Komodo: see the last paragraph):

1. Take a backup: `sudo ./voipbin backup`.
2. Add the password to `.env`. Do **not** run `init.sh --yes` or `--force-reinit` for this: they
   also regenerate the database passwords. Without printing the value (the first command only adds a
   missing final newline): `[ -z "$(tail -c1 .env)" ] || echo >> .env` and then
   `printf 'REDIS_PASSWORD=%s\n' "$(openssl rand -hex 32)" >> .env`. If `.env` sets
   `RTPENGINE_LISTEN_HTTP` or `RTPENGINE_LISTEN_NG` to a bare port number (for example `9101`), change it to
   `127.0.0.1:<port>` or delete the line, otherwise RTPEngine keeps listening on every interface.
3. Bring `docker-compose.yml` in line with `docker-compose.yml.dist`. If you never edited it:
   `cp docker-compose.yml docker-compose.yml.pre-merge && cp docker-compose.yml.dist docker-compose.yml`
   (this also takes the image pins of this version). If you did edit it, merge by hand, see the diff
   of `docker-compose.yml.dist`: the `ports` of `db`, `redis` and `rabbitmq`; the `command`, `environment`
   and `healthcheck` of `redis`; one `REDIS_PASSWORD=${REDIS_PASSWORD:-}` line next to every `REDIS_ADDRESS`
   line (including the three asterisk proxies, which had an empty `REDIS_PASSWORD=`);
   `REDIS_CACHE_PASSWORD=${REDIS_PASSWORD:-}` on `kamailio`; the two `RTPENGINE_LISTEN_*` defaults.
   `docker compose config -q` should print nothing.
4. Recreate the containers: `sudo ./voipbin start` (no service name) or `docker compose up -d`.
   `sudo ./voipbin restart` does not read the file again and changes nothing here. Recreating drops
   calls in progress.
5. Check: `sudo ./voipbin doctor` should pass `exposure` and `redis-auth`, and `sudo ./voipbin env check`
   should no longer warn about `REDIS_PASSWORD`.

The Kamailio image of this version is the first that reads `REDIS_CACHE_PASSWORD`; an older Kamailio
image ignores it, so do step 3 together with `update all`, not before it. A password in `.env` is
harmless only while no service in `docker-compose.yml` sends it. The `poppy-manager` and
`interpret-manager` blocks of this version do send `REDIS_PASSWORD`, and a Redis started without one
refuses it, so add `REDIS_PASSWORD` only when the `redis` lines of step 3 are in your file too.

After `sudo ./voipbin restore` of a backup taken before the Redis password existed the restored `.env` has no
`REDIS_PASSWORD` and `restore` says so: the previous `.env` is kept as `.env.pre-restore`, copy its
`REDIS_PASSWORD` line back. Redis starts without a password until you do.

An install deployed through Komodo keeps this value as a Komodo Variable instead of in `.env`. Add the
Variable `VOIPBIN__REDIS_PASSWORD` (mark it secret, a random value of 64 hex characters) in the Komodo
UI, do step 3, run `sudo ./voipbin komodo setup` so the stack environment lists it, then `sudo ./voipbin start`.

#### rag-manager embedding model (existing installs)

> **Upgrading now?** Follow the ordered list in the Upgrade notes of [CHANGELOG.md](CHANGELOG.md). It places the location line and the dump below among the other steps.

`rag-manager` (knowledge bases) now embeds text with Google's `gemini-embedding-001` on Vertex AI, in `us-east4` unless you set another location. The previous build used `text-embedding-004`, which Google retires on 2027-04-01, in `us-central1` by default, and read `GCP_REGION`. The new build does not read `GCP_REGION`.

On its first start the new build migrates the PostgreSQL database, and **the previous build cannot start on it afterwards**, also when you do not use knowledge bases.

Before `update all`:

1. Location. Only if you set `GCP_REGION` to a location outside the US, or need a particular location: add this line to the `environment` list of `rag-manager` in your live `docker-compose.yml`, before the new image starts for the first time:

   ```yaml
         - GOOGLE_EMBEDDING_LOCATION=<location>
   ```

   Check in Google's documentation that the location serves `gemini-embedding-001`; not every location does. The line is only in your compose file: add it again if you later copy `docker-compose.yml.dist` over it. A `GCP_REGION` left in `.env` or in a Komodo Variable can stay (`env check` lists it as `INFO UNKNOWN`).
2. Recommended: have a dump of the PostgreSQL database. A backup holds one (`backups/<timestamp>/postgres.dump`; check with `sudo ls -l backups/<timestamp>/`) when `voipbin backup` or `update all` was started after a `git pull` that brought PostgreSQL into `backup`. There is none with `--skip-backup`, with `update all` on an install without `versions.lock`, in backups made before that pull, or with an `update all` started without pulling first: then dump it yourself. The dump holds the text of your knowledge bases, so keep it outside the checkout, readable only by you. The command has to end without an error and the file must not be empty:

   ```bash
   (umask 077; docker exec voipbin-postgres pg_dump -U voipbin -Fc -d bin_manager > "$HOME/rag-before-upgrade-$(date +%Y%m%d-%H%M%S).dump") && ls -l "$HOME"/rag-before-upgrade-*.dump
   ```

After the upgrade, knowledge base content that already exists is embedded again in the background. With a real Google key this is at least one Google embedding request per stored chunk, billed by Google. Until a knowledge base has been converted, searching it fails with `RAG_EMBEDDING_IN_PROGRESS`; without a working key nothing is converted. To see how far it is:

```bash
docker exec voipbin-postgres psql -U voipbin -d bin_manager -c "SELECT count(*) FILTER (WHERE c.embedding_v2_model IS DISTINCT FROM 'gemini-embedding-001') AS pending, count(*) FILTER (WHERE c.embedding_v2 IS NULL AND c.embedding_v2_model = 'gemini-embedding-001') AS failed FROM rag_chunks c JOIN rag_documents d ON d.id = c.document_id WHERE c.tm_delete IS NULL AND d.tm_delete IS NULL"
```

The conversion is finished when `pending` is 0. `failed` counts chunks that could not be embedded and are left out of search results. For the reason of an error see `docker compose logs rag-manager | grep -E 'Re-embed|Gave up embedding'` (on a Komodo install run `export COMPOSE_ENV_FILES=.env,.env.komodo` first).

##### Keeping the new rag-manager image when you go back

If you go back to a release from before this `rag-manager` build, keep only `rag-manager` on the new image. Syncing the earlier `versions.lock.dist` puts the previous `rag-manager` image back, which cannot start on the migrated database and restarts over and over. So set the image again after the sync and **before** you start the services.

1. Take the previous files and set the image (run in `install/`). `previous` is the state just before this `rag-manager` build; to go further back, set it to that commit instead.

   ```bash
   previous="$(git log --reverse --format=%H -S'sha256:bab07f76308fc0e0651fb58d23150a317b804b675353499a4d14695b52c3fbff' -- versions.lock.dist | head -n 1)^"
   git checkout "$previous" -- docker-compose.yml.dist versions.lock.dist scripts/ &&
     COMPOSE_FILE="$PWD/docker-compose.yml" bash scripts/sync-compose-images.sh
   sed -i 's|voipbin/bin-rag-manager@sha256:[0-9a-f]*|voipbin/bin-rag-manager@sha256:bab07f76308fc0e0651fb58d23150a317b804b675353499a4d14695b52c3fbff|' docker-compose.yml
   grep 'bin-rag-manager@' docker-compose.yml
   ```

2. Only when the sync succeeded and the `grep` shows the digest above, start the services:

   ```bash
   sudo ./voipbin start
   ```

Run the `sed` and `grep` lines again after every later sync. The other services run their earlier builds, and no data is lost. Going back past `poppy-manager` has further steps, see [Poppy manager](#going-back-to-the-release-before-poppy-manager). If the new image never started (for example `update all` stopped before it recreated the containers), this start is its first one: add the location line above if you need it, and take the dump first if you have none. To return to the current release afterwards, run `git checkout HEAD -- docker-compose.yml.dist versions.lock.dist scripts/` and `sudo ./voipbin update all`.

Running the previous `rag-manager` image instead needs a PostgreSQL dump taken before the upgrade and the `GCP_REGION` line in its `environment` list, and loses everything added to knowledge bases since the upgrade. A backup that holds `postgres.dump` of that time provides the dump: run `restore` **before** you check out the older `scripts/`, because older versions do not restore knowledge bases and still report the restore as complete. After such a restore, `SELECT version FROM schema_migrations` shows the schema of the dump (`docker exec voipbin-postgres psql -U voipbin -d bin_manager -c "SELECT version FROM schema_migrations"`). Only when it shows 2 and the `GCP_REGION` line is there is keeping the new image not needed.

#### Poppy manager (existing installs)

> **Upgrading now?** Follow the ordered list in the Upgrade notes of [CHANGELOG.md](CHANGELOG.md). Run `update all` once, after the preparation of every entry, not right after the steps below.

Poppy is now served by its own service, `poppy-manager`. **Every existing install has to add it to `docker-compose.yml` before the next `update all`, also when you do not use Poppy**: the version lock pins its image, so without the service `update all` stops at the image sync (`versions.lock pins voipbin/bin-poppy-manager, which docker-compose.yml never references`) and changes no container. The same happens for every other service the lock pins and your file lacks, see [Merging docker-compose.yml and .env](#merging-docker-composeyml-and-env).

On a Komodo install run `export COMPOSE_ENV_FILES=.env,.env.komodo` before any `docker compose` command here or in the restore sections below.

After `git pull`, and until the service is added, `doctor` and the start check report `poppy-manager` as not applied. That is expected: follow the steps below. To restore a backup, see [Restoring a backup made before Poppy manager](#restoring-a-backup-made-before-poppy-manager).

**If agents are signed in to a Poppy now**, a change they make while the containers are replaced can be lost. Check first:

```bash
docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "
  SELECT COUNT(*) AS live_grants FROM webchat_poppy_grants WHERE tm_revoke IS NULL AND tm_expire > UTC_TIMESTAMP(6);
  SELECT COUNT(*) AS live_refresh_tokens FROM webchat_poppy_refresh_tokens WHERE tm_used IS NULL AND tm_expire > UTC_TIMESTAMP(6);
  SELECT COUNT(*) AS recent_changes FROM webchat_poppies WHERE tm_create > UTC_TIMESTAMP(6) - INTERVAL 1 HOUR
    OR tm_update > UTC_TIMESTAMP(6) - INTERVAL 1 HOUR OR tm_delete > UTC_TIMESTAMP(6) - INTERVAL 1 HOUR"'
```

(The tables do not exist on an install made before Poppy: there is nothing to lose.) The periodic domain check also writes `tm_update`, so for `recent_changes` look whether a person changed something. When a grant or refresh token is live, or a person is changing a Poppy, stop the services that serve Poppy right before step 5: `docker compose stop api-manager conversation-manager webchat-manager`. The API is then down until the upgrade ends. If `update all` fails, start them again with `docker compose start api-manager conversation-manager webchat-manager`.

1. `sudo ./voipbin backup`, then `git pull --ff-only`.
2. Copy the whole `poppy-manager` block of `docker-compose.yml.dist` into the `services` of your `docker-compose.yml`. If your file has no `x-logging` block at the top, leave out the `logging` line. Keep the two Poppy lines your `webchat-manager` may have (they are unused now and needed to go back).
3. Make sure the key that encrypts the Poppy signing keys exists. On a host install the value is added to `.env` only when it is missing, and is not printed. Do **not** run `init.sh --yes` or `--force-reinit` for this: they also regenerate the database passwords.

   ```bash
   if ! grep -Eq '^POPPY_ENCRYPTION_KEYS=.+' .env; then
       [ -z "$(tail -c1 .env)" ] || echo >> .env
       printf 'POPPY_ENCRYPTION_KEYS=1:%s\n' "$(openssl rand -base64 32)" >> .env
   fi
   ```

   On a Komodo install add the Variable `VOIPBIN__POPPY_ENCRYPTION_KEYS` in the Komodo UI if it is not there, marked secret, with the value `1:` followed by the output of `openssl rand -base64 32`.
4. Komodo install only: `sudo ./voipbin komodo setup`.
5. `sudo ./voipbin update all`, right away. **Do not run `voipbin start` or `docker compose up` between step 2 and this one**: the new service would copy the Poppy data while the old services still serve it, and it copies only once.
6. Check that the data was copied. There has to be one row named `webchat`:

   ```bash
   docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "SELECT name, tm_complete FROM poppy_data_imports"'
   docker compose logs poppy-manager | grep -E 'Poppy data|signing keys'
   ```

   Until the copy is done Poppy requests are answered with `503`, and neither `update all` nor `doctor` reports it: the `poppy-manager` log says why. `Checked the signing keys.` has to show `failed` 0.

The old `webchat_poppy*` tables stay in the database.

**If the stack was started between step 2 and step 5** (or `update all` stopped while recreating the containers), see which `api-manager` runs:

```bash
docker inspect -f '{{.Config.Image}}' "$(docker compose ps -a -q api-manager)"
grep -o 'voipbin/bin-api-manager@sha256:[0-9a-f]*' docker-compose.yml.dist
```

Only when the two **differ** (the old services still own the data) remove the copy and then run `update all`. If the first command prints an error or nothing, do not drop anything.

```bash
docker compose rm -sf poppy-manager
docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "DROP TABLE IF EXISTS poppy_poppies, poppy_keys, poppy_grants, poppy_authorization_codes, poppy_device_codes, poppy_refresh_tokens, poppy_data_imports, poppy_schema_migrations"'
docker exec voipbin-redis sh -c 'for p in "poppy:poppy:*" "webchat:poppy:*"; do redis-cli -n 1 --scan --pattern "$p" | xargs -r redis-cli -n 1 del; done'
```

When they are the same, the new services already use the new tables: **do not drop them**. To see whether the old services wrote something after the copy, use the read-only queries of [Upgrading from a version in which both services served Poppy](https://github.com/voipbin/monorepo/blob/6eaf9be10fb3e62b33a2d9ee2360337500c7ecca/bin-poppy-manager/docs/operations.md#upgrading-from-a-version-in-which-both-services-served-poppy).

##### Going back to the release before Poppy manager

These steps return to the release just before this one and keep what changed in Poppy since the upgrade. To go further back, [restore the backup](#restoring-a-backup-made-before-poppy-manager) you made before upgrading. They need the old `webchat_poppy*` tables, so they are not possible after [dropping them](#dropping-the-old-poppy-tables).

1. `sudo ./voipbin backup`.
2. `docker compose rm -sf poppy-manager`.
3. Check for the copy marker: `docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "SELECT name FROM poppy_data_imports"'`. When it shows `webchat`, move the data back. Run it exactly like this, so that it stops at the first error:

   ```bash
   docker exec -i voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager' < scripts/poppy-rollback.sql
   ```

   Without the marker the copy never happened and the old tables are current: skip the script.
4. Clear the cached Poppies:

   ```bash
   docker exec voipbin-redis sh -c 'for p in "poppy:poppy:*" "webchat:poppy:*"; do redis-cli -n 1 --scan --pattern "$p" | xargs -r redis-cli -n 1 del; done'
   ```

5. Take the previous files (run in `install/`):

   ```bash
   previous="$(git log --reverse --format=%H -S'voipbin/bin-poppy-manager' -- versions.lock.dist | head -n 1)^"
   git checkout "$previous" -- docker-compose.yml.dist versions.lock.dist scripts/
   ```

6. Remove the `poppy-manager` block from `docker-compose.yml`, and make sure the `environment` list of `webchat-manager` has these two lines:

   ```yaml
         - API_PUBLIC_BASE_URL=${API_PUBLIC_BASE_URL:-https://api.voipbin.test:8443}
         - POPPY_ENCRYPTION_KEYS=${POPPY_ENCRYPTION_KEYS:-}
   ```

7. `COMPOSE_FILE="$PWD/docker-compose.yml" bash scripts/sync-compose-images.sh`.
8. Keep `rag-manager` on its new image, or it restarts over and over, unless you restored a schema 2 PostgreSQL dump and `rag-manager` has the `GCP_REGION` line (see [Keeping the new rag-manager image when you go back](#keeping-the-new-rag-manager-image-when-you-go-back)):

   ```bash
   sed -i 's|voipbin/bin-rag-manager@sha256:[0-9a-f]*|voipbin/bin-rag-manager@sha256:bab07f76308fc0e0651fb58d23150a317b804b675353499a4d14695b52c3fbff|' docker-compose.yml
   grep 'bin-rag-manager@' docker-compose.yml
   ```

9. `sudo ./voipbin start`.

Before you upgrade again, undo step 5 with `git checkout HEAD -- docker-compose.yml.dist versions.lock.dist scripts/` and follow the upgrade steps above; the data is copied again.

##### Dropping the old Poppy tables

Optional. Only after the copy marker exists, the signing key check shows `failed` 0, the row counts logged by the copy match the old tables (or you can explain the difference) and you have a backup. **After this you cannot go back to the previous release.**

```bash
docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "DROP TABLE webchat_poppy_refresh_tokens, webchat_poppy_device_codes, webchat_poppy_authorization_codes, webchat_poppy_grants, webchat_poppy_keys, webchat_poppies"'
```

#### Restoring a backup made before Poppy manager

`restore` does not remove tables that are not in the backup, so the newer Poppy tables and their copy marker would stay and the restored data would be ignored. Check the backup:

```bash
sudo zgrep -c 'CREATE TABLE `poppy_data_imports`' backups/<timestamp>/mysql.sql.gz
```

When it prints `0`, do this after `restore` has printed `Restore complete` (it refuses while services other than `db`, `redis`, `postgres` and `rabbitmq` run; do not drop anything then) and **before `voipbin start`**, whichever release you run afterwards (also in the recovery after a failed `update all`):

```bash
docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "DROP TABLE IF EXISTS poppy_poppies, poppy_keys, poppy_grants, poppy_authorization_codes, poppy_device_codes, poppy_refresh_tokens, poppy_data_imports, poppy_schema_migrations"'
```

**If you also go back to the previous release** (the recovery after a failed `update all`), remove the new service before you sync the previous files, or the sync stops because `docker-compose.yml` still names `poppy-manager`: run `docker compose rm -sf poppy-manager`, delete its block from `docker-compose.yml`, and make sure `webchat-manager` has the two Poppy lines of step 6 of [Going back](#going-back-to-the-release-before-poppy-manager). Do not start the stack before that. Also keep `rag-manager` on its new image: after the sync and before you start, run the `sed` and `grep` lines of [Keeping the new rag-manager image when you go back](#keeping-the-new-rag-manager-image-when-you-go-back) (not needed when the restore brought back a schema 2 dump and `rag-manager` has the `GCP_REGION` line, see [rag-manager embedding model](#rag-manager-embedding-model-existing-installs)).

Do **not** run `scripts/poppy-rollback.sql` after restoring such a backup: it would overwrite the restored data. On this release `poppy-manager` copies the restored data again. A newer backup needs none of this. If the backup is also older than Poppy, continue with the next section.

#### Restoring a backup taken before Poppy

`restore` imports the old data but does not remove the new Poppy tables, and it leaves your `docker-compose.yml` and `versions.lock` as they are. When the new services start on such a database, webchat-manager and conversation-manager stop on a failing migration. After `restore` and **before `voipbin start`** (also when you restored because `update all` failed and you go back to the older images), do this with the `db` container running. When you go back to older images, also run the `sed` and `grep` lines of [Keeping the new rag-manager image when you go back](#keeping-the-new-rag-manager-image-when-you-go-back) after the sync (not needed when the restore brought back a schema 2 dump and `rag-manager` has the `GCP_REGION` line); do not start the services before you finish the steps below:

1. Check the restored schema versions:

   ```bash
   docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "SELECT version, dirty FROM webchat_schema_migrations; SELECT version, dirty FROM conversation_schema_migrations"'
   ```

2. Decide for each service on its own version. Run a block only when its condition holds. A higher version that is not dirty means the backup already contains the Poppy data: do not drop anything.

   Only if `webchat` is at version 2 or lower:

   ```bash
   docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "DROP TABLE IF EXISTS webchat_poppies, webchat_poppy_keys, webchat_poppy_grants, webchat_poppy_authorization_codes, webchat_poppy_device_codes, webchat_poppy_refresh_tokens"'
   ```

   Only if `conversation` is at version 1:

   ```bash
   docker exec voipbin-db sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot bin_manager -e "DROP TABLE IF EXISTS conversation_poppy_conversations, conversation_poppy_events, conversation_poppy_requests"'
   ```

3. If you already started the new services after the restore, `webchat` shows version 4 or `conversation` version 5 with `dirty` 1. Do the block of a service only when that service is in this state: it stops the service, then run its `DROP TABLE` block from step 2, then set its version back. On a Komodo install run `export COMPOSE_ENV_FILES=.env,.env.komodo` first.

   Only if `webchat` is dirty at version 4:

   ```bash
   docker compose stop webchat-manager
   # run the webchat DROP TABLE block of step 2 here, then:
   docker compose run --rm --no-deps --entrypoint /app/bin/webchat-control webchat-manager migrate force 2
   ```

   Only if `conversation` is dirty at version 5:

   ```bash
   docker compose stop conversation-manager
   # run the conversation DROP TABLE block of step 2 here, then:
   docker compose run --rm --no-deps --entrypoint /app/bin/conversation-control conversation-manager migrate force 1
   ```

4. A backup from before the key existed also restores a configuration without it. `restore` kept the previous files as `*.pre-restore*`; they belong to root, so read them with `sudo`. List the copies that hold a key (a time stamp suffix marks a later copy):

   ```bash
   sudo sh -c "grep -l '^POPPY_ENCRYPTION_KEYS=.' .env*.pre-restore*"
   ```

   On a host install put the line of the newest one back into `.env` (replace the file name):

   ```bash
   [ -z "$(tail -c1 .env)" ] || echo >> .env
   sudo grep '^POPPY_ENCRYPTION_KEYS=' .env.pre-restore | tail -1 >> .env
   ```

   On a Komodo install create the Variable `VOIPBIN__POPPY_ENCRYPTION_KEYS` again with the value from the newest `.env.komodo.pre-restore*` copy, then run `sudo ./voipbin komodo setup`.
5. `sudo ./voipbin start`.

#### Troubleshooting an upgrade

- **Root-owned leftovers.** An earlier run as root can leave root-owned files
  in the checkout (`tmp/`, `.git`, tracked files). The update then stops with
  code 11 or an error naming the path. Fix with
  `sudo chown -R <your-user>: <path>` (for example `tmp`, or `.backup/` when a
  root-run backup created it) and rerun.
- **`Can't locate revision`.** The asterisk (PJSIP) schema in the database is
  at a revision that the pinned schema tree does not contain, for example
  after an older `versions.lock.dist` was checked out. Pull the latest
  `versions.lock.dist` (`git pull --ff-only`) before rerunning
  `sudo ./voipbin update all`.
- **Dirty migration state.** A service migration that was interrupted or failed
  leaves its version table with `dirty=1`, and `doctor` reports the service.
  Read the service's logs, then work out which version `N` is dirty and
  confirm that `N` was not actually applied. Set the version to `N-1` with
  `/app/bin/<name>-control migrate force <N-1>` (for `N=1` use
  `/app/bin/<name>-control migrate force -- -1` to clear the version), then restart
  the service. The schedule seed migration is a single idempotent statement,
  so `force 1` followed by a restart is also safe there.
  Run it with `docker compose exec <service> /app/bin/<name>-control migrate ...`,
  where `<name>` is the service name without `-manager` (for example
  `tts-manager` uses `/app/bin/tts-control`).
  If the service is stuck in a restart loop and `exec` fails, run the same
  command in a one-off container instead:
  `docker compose run --rm --no-deps --entrypoint /app/bin/<name>-control <service> migrate ...`.

---

### Migrating from voipbin/sandbox

The `voipbin/sandbox` repository is retired; its installer is the `install/` directory of this repository. This section is only for a **running** `voipbin/sandbox` checkout with real data (customers, extensions, call history). A new install skips it.

Do **not** just clone this repository and run `init.sh` in the new location. That generates a new `.env` with fresh random credentials and, unless you take the steps below, a different Docker Compose project name, which changes the volume and network names Docker uses to find your data. Only a checkout that already uses service-owned database schemas can be migrated; check with the command in [Upgrading an Existing Install](#upgrading-an-existing-install).

**The project name.** `scripts/common.sh` (`derive_compose_project_name()`, shared by `setup-host.sh`, `start.sh`, `doctor.sh` and `setup-voip-network.sh`) takes the Compose project name from the exported `COMPOSE_PROJECT_NAME` shell variable, otherwise from the checkout directory name. It never reads `COMPOSE_PROJECT_NAME` out of `.env`. A checkout in `voipbin/sandbox/` used the name `sandbox` (volumes such as `sandbox_db_data`, network `sandbox_default`); a checkout in `voipbin/install/` defaults to `install`, so your `sandbox_*` volumes would look gone although the data is still on disk.

**Before the first start (step 5).** While the old stack still runs, stop every campaign in `run`: do the steps under "Campaigns" in the Upgrade notes of [CHANGELOG.md](CHANGELOG.md). A campaign left in `run` can start dialing as soon as the new services are up, and your carrier bills those calls.

The new `rag-manager` migrates your PostgreSQL database when it starts, and the earlier image cannot start on it afterwards. Read [rag-manager embedding model (existing installs)](#rag-manager-embedding-model-existing-installs) and do its two preparation steps: dump PostgreSQL while the old stack still runs (a backup of the old checkout does not hold it, so this dump stays necessary), and, only if you need another location, add the location line to the new `voipbin/install/docker-compose.yml` after step 2.

1. Clone the new repository next to your old checkout, not on top of it:

   ```bash
   git clone https://github.com/voipbin/voipbin.git
   ```

2. Copy your state into `voipbin/install/` before you run any script:

   ```bash
   cp /path/to/old/sandbox/.env voipbin/install/.env
   cp -r /path/to/old/sandbox/certs voipbin/install/certs
   # init.sh normally creates these two files, but it is skipped here (step 4):
   cp voipbin/install/docker-compose.yml.dist voipbin/install/docker-compose.yml
   cp voipbin/install/versions.lock.dist voipbin/install/versions.lock
   # If present in the old checkout:
   cp /path/to/old/sandbox/config/dummy-gcp-credentials.json voipbin/install/config/ 2>/dev/null || true
   cp /path/to/old/sandbox/.test_data_initialized voipbin/install/ 2>/dev/null || true
   ```

3. Export the old project name in every shell from which you run `scripts/*.sh` or `docker compose` (put it in your shell profile):

   ```bash
   export COMPOSE_PROJECT_NAME=sandbox
   ```

   `sudo` normally does not pass this variable on, so give it on the command line of every `sudo` call, also in later operation, for example `sudo COMPOSE_PROJECT_NAME=sandbox ./voipbin start`. Without it the command works on a project named `install` and does not find your volumes.

4. **Do not run `./scripts/init.sh --yes`** on the copied `.env`. With the same mode and domain it overwrites `.env` and regenerates `JWT_KEY`, `MYSQL_ROOT_PASSWORD`, `RABBITMQ_DEFAULT_PASS`, `DATABASE_ASTERISK_PASSWORD` and `POSTGRES_PASSWORD`, which would no longer match the credentials stored in your existing database and RabbitMQ volumes. (`AMI_PASSWORD` is always the fixed `asterisk`, and an existing valid value of each of `MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS` and `POPPY_ENCRYPTION_KEYS` is kept.) Skip `init.sh` entirely.

5. Go straight to host setup, start and verify:

   ```bash
   sudo COMPOSE_PROJECT_NAME=sandbox ./scripts/setup-host.sh
   ./scripts/start.sh
   ./scripts/check-install.sh
   ```

   These scripts are idempotent and probe existing state, so they do not repeat what your old checkout did, as long as `COMPOSE_PROJECT_NAME` resolves to `sandbox`. Run `./scripts/doctor.sh` if anything looks off.

A migrated install runs Docker Compose directly (it is not managed by Komodo). Once it is healthy you can retire the old directory, after your own backup of `.env`, `certs/` and the volumes.

---

## Connecting Carriers and Providers

### Connecting a PSTN Carrier

This section takes a finished install to its first phone call over a carrier. The install itself does the preparation; what you add is your carrier trunk, your phone number and the network openings.

#### What the install prepares

`sudo ./voipbin install` ends by running `prepare-customer` for the admin account it just created. An install made before this step gets the same result with one command (the admin password is only used to log in and is never changed):

```bash
sudo ./voipbin prepare-customer --admin-email admin@example.com --admin-password-file ~/admin-password
# without --admin-password-file the command asks for the password on a terminal
```

It ensures the following for that customer and ends with a `VOIPBIN_PREPARE: status=ok customer_id=<id> changed=<list>` line (`changed=none` when nothing had to change; `status=error reason="..."` and exit code 1 when a step failed, with `changed=` listing what was already done):

| Setting | State after the command |
|---|---|
| Identity verification | `verified`. A `rejected` customer is not touched and the command stops with an error. |
| Admin agent permission | includes ProjectSuperAdmin and CustomerAdmin (permission value 33), needed to create providers, routes and the outbound config through the API. |
| Billing plan | `unlimited` (a self-hosted install has no metering). The command waits for the billing account and fails when it never appears. |
| Outbound config | created when missing, with every ISO 3166 country (251 lower-case codes, no wildcard) in `destination_whitelist`. An empty whitelist is filled the same way. A whitelist that already has entries is kept. The whitelist limits both outgoing PSTN calls and outgoing SMS/MMS messages. |

Run it again and you get the same state. It is a declarative "ensure" command, so running it **also puts back** what you changed on purpose: it raises the admin permission again, fills a whitelist you emptied to block calls and messages, and sets the plan back to `unlimited`. If you blocked outbound calls and SMS/MMS by emptying the whitelist, do not run it again.

A permission is part of the login token. After the permission changes, sign in again (admin console and API tokens) before you use the provider and route calls below; a token from before the change is answered with `403`.

**Security notes**

- **Calls and messages to every country are allowed.** The whitelist holds all countries so that the first call works without another step. Anyone who holds the admin login (or an API token of it) can place calls and send SMS/MMS to expensive destinations through your carrier account (toll fraud). Narrow the list to the countries you call, as soon as you can:

  ```bash
  curl -sk -X PUT "$API/v1.0/outbound_config" -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"destination_whitelist": ["us", "ca", "kr"]}'
  ```

  Use lower-case ISO 3166 alpha-2 codes. An empty list `[]` blocks every PSTN call and every outgoing SMS/MMS message (a refused message is answered with `403` and the reason `DESTINATION_NOT_WHITELISTED`; this also happens for a country outside the list and for a customer that has no outbound config); block them that way and do not delete the outbound config, because a deleted one cannot be created again (`prepare-customer` stops with `HTTP 409`). Also set limits and alerts at your carrier.
- **The admin account can see other customers.** Permission 33 includes ProjectSuperAdmin, which skips the customer check. If you create more customers on the same install, the first admin has access to their resources too: there is no tenant isolation between customers on one install.
- Calls placed through a provider are real calls that your carrier bills.
- The development seed (`VOIPBIN_SANDBOX_DEV_SEED`) is for development only and does not run `prepare-customer`.

#### Network, ports and DNS

PSTN carriers connect to the Kamailio address (`KAMAILIO_EXTERNAL_IP` in `.env`, or in `.env.komodo` on a Komodo install; in external mode `sudo ./voipbin dns` shows it); the media goes through the RTPEngine address (`RTPENGINE_EXTERNAL_IP`). Open these on the firewall in front of the host and forward them to those addresses:

| Port | Protocol | Address | Used for |
|---|---|---|---|
| 5060 | UDP and TCP | Kamailio | SIP signaling with the carrier (the provider side of the install sends over UDP) |
| 20000-30000 | UDP | RTPEngine | RTP media (the range is `RTPENGINE_PORT_MIN` and `RTPENGINE_PORT_MAX`) |

Kamailio also listens on 5061/tcp (TLS) and 443 (WSS) of the same address; the PSTN procedure in this section does not use them. This install connects carriers over plain SIP on UDP.

Carriers send calls for your numbers to the name `pstn.<BASE_DOMAIN>` (`pstn.voipbin.test` in the default internal mode), so that name must resolve to the Kamailio address from the carrier's side: in external mode it is the `pstn.<domain>` A record of [Step 1](#step-1-create-dns-records); in internal mode the install's own DNS answers it, which a carrier on the internet cannot reach, so use an external-mode install for real PSTN traffic.

Kamailio accepts an incoming PSTN call only from addresses in `PSTN_WHITELIST_IPS` (a comma-separated list in `.env`). The default is the host's own address, so add the source addresses of your carrier, then recreate Kamailio, because a plain `restart` does not read `.env` again:

```bash
# .env
PSTN_WHITELIST_IPS=203.0.113.10,203.0.113.11
sudo ./voipbin start kamailio
```

Calls from any other address are refused with `403`.

#### Connect a trunk

All calls below use the REST API with the admin login after the sign-in described above. Set these once (replace the domain in external mode):

```bash
API=https://api.voipbin.test:8443
read -rs ADMIN_PASSWORD     # type the admin password, nothing is echoed
TOKEN=$(printf '{"username":"admin@example.com","password":"%s"}' "$ADMIN_PASSWORD" \
  | curl -sk -X POST "$API/auth/login" -H "Content-Type: application/json" --data-binary @- \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
```

A trunk is a **provider** (where calls are sent) plus a **route** (which destinations use it). A provider without a route is not used: create both.

**Generic SIP trunk**

```bash
# 1. the provider: the carrier's SIP host, with an optional port
curl -sk -X POST "$API/v1.0/providers" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"type":"sip","hostname":"sip.carrier.example:5060","name":"my carrier","detail":"main trunk"}'
# 2. the route: customer_id comes from GET /v1.0/customer, target "all" means every destination
curl -sk -X POST "$API/v1.0/routes" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"customer_id":"<customer id>","name":"all","detail":"all destinations","provider_id":"<provider id>","priority":1,"target":"all"}'
```

The carrier must accept calls from the address your install sends from (the Kamailio address) without a password: this install does not send digest credentials to a carrier (see Limits).

**Telnyx** (supported carrier): one call validates your API key, creates the SIP trunk at the carrier and the provider here. It registers `pstn.<BASE_DOMAIN>:5060` (from `EXTERNAL_SIP_GATEWAY_FQDN_FOR_PSTN`, set in `docker-compose.yml.dist`) as the gateway, so the DNS name above must resolve before you place calls. It creates the provider only: create the route as above afterwards.

```bash
read -rs TELNYX_KEY
printf '{"carrier":"telnyx","name":"telnyx","credentials":{"api_key":"%s"}}' "$TELNYX_KEY" \
  | curl -sk -X POST "$API/v1.0/providers/setup" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" --data-binary @-
```

An install that was created before the gateway setting was added does not have it in its live `docker-compose.yml`; see the Upgrade notes of `CHANGELOG.md`.

**Check the trunk without a customer number.** `POST /v1.0/providercalls` places a call through one chosen provider and skips the source number check:

```bash
curl -sk -X POST "$API/v1.0/providercalls" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"provider_id":"<provider id>","source":{"type":"tel","target":"+<your caller id>"},"destinations":[{"type":"tel","target":"+<test number>"}],"actions":[{"type":"hangup"}]}'
```

**This dials the destination for real and your carrier bills it. Use a test number you own.** The provider diagnosis calls of the admin console that place a real call behave the same way. The call still needs a destination country in the whitelist and a positive plan (the `unlimited` plan passes). A response of `200` means the call was handed to Kamailio; `docker logs voipbin-kamailio` and the carrier's own call log show the rest.

#### Your phone number and the first outgoing call

An outgoing call needs a source number that the customer owns. Register the number you already have at your carrier (this records it without buying anything or calling a provider; do not use `POST /v1.0/numbers`, which buys a number and is billed):

```bash
docker exec voipbin-number-mgr /app/bin/number-control number register \
  --customer-id <customer id> --number +<your number in E.164> --call-flow-id <flow id for incoming calls, optional>
```

Then the first call. Give the registered number as the `source` (a call without a `source`, or with a number that is not registered, is refused), and call a number you own, in a country of your whitelist. The call rings the destination and hangs up when it is answered; actions such as `talk` need a Google Cloud service-account key file for text-to-speech, see [Provider keys](#provider-keys):

```bash
curl -sk -X POST "$API/v1.0/calls" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"source":{"type":"tel","target":"+<your registered number>"},"destinations":[{"type":"tel","target":"+<test number>"}],"actions":[{"type":"hangup"}]}'
```

When a call is refused, the response reason tells why (identity verification, destination not in the whitelist, no route, no source number, balance).

#### Incoming calls

1. The number is registered (above), with `--call-flow-id` pointing at the flow that answers it (create the flow with `POST /v1.0/flows`). A call to a number that is not registered is answered `404`.
2. The carrier sends the call for your number to `pstn.<BASE_DOMAIN>` (the request URI) from an address in `PSTN_WHITELIST_IPS`.
3. DNS: `pstn.<BASE_DOMAIN>` resolves to the Kamailio address; firewall: 5060 and the RTP range are open (see above).

#### Limits

- SIP to the provider is sent over UDP; TCP and TLS to a carrier are not supported.
- Only IP-based carrier authentication is supported. Carriers that require a username and password (digest authentication) cannot be used.
- A single public IP address for all services (a host behind one NAT address) is not supported for PSTN. The Kamailio and RTPEngine addresses are separate addresses on the host, see [External Mode](#external-mode-real-domain).
- Number purchase through a provider (`POST /v1.0/numbers`) is a billed carrier action and is not part of this procedure.

Questions: support@voipbin.net

---

### Receiving Messages From Channels

LINE, WhatsApp and KakaoTalk deliver incoming messages by calling your install at
`https://hook.<BASE_DOMAIN>`. That needs all of the following:

- [External mode](#external-mode-real-domain), with an A record `hook.<BASE_DOMAIN>`
  that points to the host address (`HOST_EXTERNAL_IP`).
- A certificate from a public certificate authority that covers
  `hook.<BASE_DOMAIN>` (a wildcard does). These providers do not accept
  self-signed certificates.
- Port 443 of that address reachable from the internet.

In internal mode and with a self-signed certificate these channels cannot
receive messages.

#### With the built-in web reverse proxy

[`--web-reverse-proxy`](#web-reverse-proxy-port-less-urls) serves
`hook.<BASE_DOMAIN>` for you. It forwards only paths below `/v1.0/conversation/`
and answers `404` to everything else. A new install needs only the DNS record
and the certificate. An existing install first needs the steps in the
[release notes](CHANGELOG.md), in that order.

#### With your own reverse proxy

On an existing install, first follow the steps in the
[release notes](CHANGELOG.md): the port and the webhook address come with the
lines that you add to your `docker-compose.yml`.

`hook-manager` listens on `127.0.0.1:8480`, so only a reverse proxy that runs
directly on this host can use it (not one on another machine, and not one in a
container with its own network). The port serves every path of `hook-manager`,
so forward only `/v1.0/conversation/`.

Kamailio uses ports 80 and 443 of its own address (`KAMAILIO_EXTERNAL_IP`), so
your proxy must listen on the host address only, never on all addresses. For
nginx, remove the default site of your distribution and use for example, in
`/etc/nginx/conf.d/voipbin-hook.conf`:

```nginx
server {
    listen <HOST_EXTERNAL_IP>:443 ssl;
    server_name hook.example.com;

    ssl_certificate     /path/to/fullchain.pem;
    ssl_certificate_key /path/to/privkey.pem;

    # A KakaoTalk webhook URL contains a secret: keep request URLs out of the logs.
    access_log off;
    error_log /dev/null crit;

    location /v1.0/conversation/ {
        proxy_pass http://127.0.0.1:8480;
    }

    location / {
        return 404;
    }
}
```

With any other proxy, follow the same rules: listen on the host address only,
forward only `/v1.0/conversation/`, and do not log request URLs for this name.

#### Connecting an account

Add the account in the Admin console and give the provider the webhook URL the
console shows. For LINE the install also registers
`https://hook.<BASE_DOMAIN>/v1.0/conversation/accounts/<account id>` at LINE
itself when you create or save the account. A LINE account that you connected
with an earlier release was registered with the VoIPBin Cloud address: after
updating, save its channel secret or token again.

To check that messages arrive, send a real message to the channel and look for it
in Conversations. The "Verify" button of the LINE console answers success also
for a wrong signature or an unknown account, so it only proves that the address
is reachable. If a LINE message does not show up, look for
`Rejected the LINE webhook` in `docker compose logs conversation-manager` (on a
Komodo install run `export COMPOSE_ENV_FILES=.env,.env.komodo` first). In internal
mode LINE may refuse the address: creating the account then fails, and a change
to it is saved but answered with an error.

---

### Provider keys

This is the one place that lists every provider variable: AI (LLM, speech-to-text, text-to-speech), carriers, messaging and email. All providers are optional for the install. The `tts-manager` and `transcribe-manager` services do need a Google key file, described below the table. For the other providers, until a key is set, the flow actions and features that need it return a "provider not configured" error; the rest of the platform stays healthy.

The services read their provider keys from their container environment. You enter a key once, in `.env` (on a Komodo install a key that was moved to a Variable is changed there, see below), and `docker-compose.yml` passes it to the service under the name the service reads. A key that is empty leaves its provider unavailable; nothing else is affected (the Google key file is different, see below the table). After you change a key in `.env`, run `sudo ./voipbin start` (it recreates the containers whose environment changed; a plain `restart` does not read `.env` again). On a Komodo install a key that was already in `.env` when Komodo was set up is now the Variable `VOIPBIN__<name>`: change it there, a value in `.env` has no effect for it. Nothing is stored in the VoIPBin database, so a rotated key is used as soon as the containers that read it are recreated. A variable that two services use has one name and one value. Back up `.env` (`voipbin backup` includes it). `init.sh` rewrites `.env` when you re-run it, so copy your provider keys back afterwards.

| `.env` variable | Read by | Provider |
|---|---|---|
| `OPENAI_API_KEY` | ai-manager, pipecat-script-runner | OpenAI (AI features, voice AI) |
| `GOOGLE_API_KEY` | ai-manager, interpret-manager, pipecat-script-runner | Google Gemini (summaries, assistant builder, call interpretation translation, voice AI). Not the same setting as `GOOGLE_APPLICATION_CREDENTIALS` |
| `XAI_API_KEY`, `DEEPGRAM_API_KEY`, `CARTESIA_API_KEY`, `OPENROUTER_API_KEY` | pipecat-script-runner | xAI, Deepgram, Cartesia, OpenRouter |
| `ELEVENLABS_API_KEY` | tts-manager, pipecat-script-runner | ElevenLabs |
| `AWS_ACCESS_KEY`, `AWS_SECRET_KEY` | transcribe-manager, tts-manager | AWS Transcribe and Polly (both keys of the pair are needed; with only one set the pair is refused) |
| `GOOGLE_APPLICATION_CREDENTIALS` | api-manager, rag-manager, storage-manager, transcribe-manager, tts-manager, pipecat-script-runner, asterisk-call-proxy, asterisk-conference-proxy | Path of a GCP service account JSON file: Google Cloud Speech-to-Text and Text-to-Speech, file storage, call and conference recording upload, RAG. `tts-manager` and `transcribe-manager` need it (below). `init.sh` writes a placeholder, see [Known Limitations](#known-limitations) |
| `LOCAL_LLM_ENDPOINTS`, `LOCAL_LLM_MODELS` | pipecat-script-runner (endpoints); ai-manager and pipecat-manager (models) | Self-hosted OpenAI-compatible LLM servers (below) |
| `LOCAL_STT_ENDPOINT`, `LOCAL_TTS_ENDPOINT` | transcribe-manager, tts-manager | Local speech sidecars (below) |
| `GITHUB_MCP_OAUTH_CLIENT_ID` and `_CLIENT_SECRET`, and the same pairs for `LINEAR_`, `ASANA_`, `HUBSPOT_` | ai-manager | MCP OAuth apps you registered at each vendor; empty disables the vendor |
| `SENDGRID_API_KEY`, `MAILGUN_API_KEY`, `MAILGUN_WEBHOOK_SIGNING_KEY` | email-manager | Email; the signing key verifies Mailgun webhooks, without it every Mailgun webhook is rejected |
| `MESSAGEBIRD_API_KEY` | message-manager | MessageBird |
| `TELNYX_API_KEY` | message-manager, number-manager | Telnyx (SMS and phone numbers) |
| `TELNYX_CONNECTION_ID`, `TELNYX_PROFILE_ID` | number-manager | Telnyx phone numbers (the connection id is needed to search, release and update numbers; the profile id is optional) |
| `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_STATUS_CALLBACK_URL` | message-manager (all three), number-manager (the first two) | Twilio. `TWILIO_STATUS_CALLBACK_URL` is the public URL Twilio posts message delivery reports to, for example `https://<hook-host>/v1.0/messages/twilio`. The `hook.<BASE_DOMAIN>` name of the built-in web reverse proxy does not forward this path |
| `FCM_SERVICE_ACCOUNT_FILE` | push-manager | Host path of a Firebase service account JSON file, for push notifications. The published VoIPBin Talk APK cannot receive them, because it is built for another Firebase project. Answering a call from a push notification is not supported on a self-hosted server. If the variable is empty, push-manager runs and reports push as not configured. The file must exist: a path that does not exist makes Docker create a directory there |

**Text-to-speech and transcription need a Google key file.** Set `GOOGLE_APPLICATION_CREDENTIALS` to the absolute path of a service-account key file from your Google Cloud project, even if another provider does the speech work, then run `sudo ./voipbin start`. Where you set it depends on the install. On a Komodo install (what `sudo ./voipbin install` makes), edit the Variable `VOIPBIN__GOOGLE_APPLICATION_CREDENTIALS` in the Komodo UI (see [Komodo](#komodo-deployment-control-plane)); a value in `.env` has no effect there. On an install made with the scripts, set it in `.env`. Without the key file:

- `tts-manager` keeps restarting, so nothing that goes through it works: the `talk` action, `/speakings` and the spoken translation of call interpretation.
- `transcribe-manager` starts, but transcription does not work: it stops when transcripts are saved or read.

AWS keys, an ElevenLabs key or the local speech sidecars do not replace the file. With the file in place, AWS Polly can take over when Google synthesis fails for batch speech such as `talk`, and AWS Transcribe or local speech recognition can be used for live transcription. Transcription of recordings uses Google only. The voice AI does not go through these two services, so its own speech-to-text and text-to-speech need the key file only when you choose Google for them.

#### Call recordings and file storage

Recordings are kept in Google Cloud Storage. Without a real key file and bucket, calls work but a recording is not uploaded.

| What you set | What works |
|---|---|
| `GOOGLE_APPLICATION_CREDENTIALS` (real key file) and `GCP_BUCKET_NAME_MEDIA` (your bucket; the default is a placeholder, so uploads fail until you change it) | Recording upload, the recording's file entry, playback in the Admin console, transcription of recordings (also enable the Speech-to-Text API), and the flow that runs when a recording ends (`on_end_flow_id`) |
| The above and `GCP_BUCKET_NAME_TMP` | ZIP download of recordings, and every file upload (including received MMS media) |

The service account of the key needs permission to read, write and delete objects in both buckets.

**Where to set them.** On an install made with the scripts, set all three in `.env`. On a Komodo install, edit the Variables `VOIPBIN__GOOGLE_APPLICATION_CREDENTIALS` and `VOIPBIN__GCP_BUCKET_NAME_MEDIA`. For `GCP_BUCKET_NAME_TMP`, edit the Variable `VOIPBIN__GCP_BUCKET_NAME_TMP` if it exists, and `.env` if it does not (an empty value is not moved to a Komodo Variable). If you have to rebuild the Komodo database, move the values you added to `.env` into `.env.komodo` first (see [Komodo](#komodo-deployment-control-plane)). Then run `sudo ./voipbin start`.

**Check the key file before you apply it**: `test -f <path of the key file> && echo ok` has to print `ok`. If the path does not exist, Docker creates a directory there. The asterisk proxies then start and only the uploads fail, but api-manager, storage-manager, rag-manager and tts-manager do not start, so the whole API is down. If that happened, remove the containers that use the key, remove the empty directory, put the key file in place and start again (calls are dropped):

```bash
export COMPOSE_ENV_FILES=.env,.env.komodo   # Komodo installs only
docker compose rm -sf api-manager storage-manager rag-manager tts-manager transcribe-manager pipecat-script-runner \
  asterisk-call asterisk-call-proxy asterisk-conference asterisk-conference-proxy
sudo rmdir <path of the key file>
# copy the key file to that path, then:
sudo ./voipbin start
```

`start` alone is not enough, because it does not recreate a container whose settings did not change. Changing the key path or the recording bucket recreates the proxies and these services, so do it while there are no calls.

**When an upload fails.** A recording that was not uploaded stays in the recording volume (`asterisk-call-recording` or `asterisk-conf-recording`) and is not uploaded again on its own. A call recording has two files, one per direction, uploaded one after the other, so one can be in the bucket while the other stays in the volume; a conference recording has one file. `call-manager` waits 30 seconds for the uploads of one recording together. When that is not enough, the files can still arrive in the bucket under `recording/` later, but the recording gets no file entry, cannot be played, and `on_end_flow_id` does not run. A one-hour call is about 115 MB for both directions, which needs about 31 Mbit/s of upload speed. The proxy log may mention `GOOGLE_APPLICATION_CREDENTIALS_JSON`; this install uses the file variable `GOOGLE_APPLICATION_CREDENTIALS` instead.

`MCP_SECRET_ENCRYPTION_KEYS` and `ENGINE_BASE_KEY_ENCRYPTION_KEYS` are not provider keys: they encrypt the MCP server secrets and the keys customers store for their own LLM endpoints inside ai-manager. `init.sh` generates them and keeps the values already in `.env`. A Komodo install holds them as the Variables `VOIPBIN__MCP_SECRET_ENCRYPTION_KEYS` and `VOIPBIN__ENGINE_BASE_KEY_ENCRYPTION_KEYS` (copied to `.env.komodo`) and not in `.env`: change them there. A malformed value stops ai-manager from starting; an empty one lets it start with a warning, but those secrets then cannot be saved. A lost key cannot be recovered. The format is `<version>:<base64 of 32 random bytes>`, comma separated for several versions. To create one by hand: `printf '1:%s\n' "$(openssl rand -base64 32)"`. To rotate, add an entry with a higher version to the list (`1:<key1>,2:<key2>`): new data is encrypted with the highest version, and the older versions stay in the list so that what was stored under them can still be read. `POPPY_ENCRYPTION_KEYS` of poppy-manager has the same format and is described in [Poppy](#poppy-personal-agent-sign-in).

`sudo ./voipbin status` shows each optional provider key as `set` (a value is in `.env`) or `empty` (never the value). A pair such as `AWS_ACCESS_KEY` with `AWS_SECRET_KEY` is `set` only when both are in `.env`. On a Komodo install a key that was moved to a Komodo Variable is shown as `empty`.

#### AI providers by capability

| Capability | Providers | Variables |
|---|---|---|
| **LLM, conversation** | OpenAI, Google Gemini, xAI | `OPENAI_API_KEY`, `GOOGLE_API_KEY`, `XAI_API_KEY` |
| **LLM, platform-managed models** | OpenRouter (serves the Claude, Llama, DeepSeek, Qwen and Mistral models that `GET /ai_models` lists with `platform_managed` set to `true`) | `OPENROUTER_API_KEY`. An empty key rejects these models with `OpenRouter is not configured` |
| **LLM, local models** | Self-hosted OpenAI-compatible servers (vLLM, llama.cpp, Ollama and similar) | `LOCAL_LLM_ENDPOINTS`, `LOCAL_LLM_MODELS` |
| **Speech-to-text** | Deepgram, AWS Transcribe, Google Cloud Speech-to-Text, local Moonshine | `DEEPGRAM_API_KEY`; `AWS_ACCESS_KEY` and `AWS_SECRET_KEY`; `GOOGLE_APPLICATION_CREDENTIALS`; `LOCAL_STT_ENDPOINT` |
| **Text-to-speech** | ElevenLabs, Cartesia, AWS Polly, Google Cloud Text-to-Speech, local Piper | `ELEVENLABS_API_KEY`; `CARTESIA_API_KEY`; `AWS_ACCESS_KEY` and `AWS_SECRET_KEY`; `GOOGLE_APPLICATION_CREDENTIALS`; `LOCAL_TTS_ENDPOINT` |

The voice AI has its own speech providers: Deepgram or Google for speech-to-text, and Cartesia, ElevenLabs or Google for text-to-speech. It does not use AWS or the local sidecars. Those serve transcription and `tts-manager`, which need the Google key file above; `talk` uses Google or AWS Polly only, and local Piper serves only streaming speech (see [Local speech-to-text and text-to-speech](#local-speech-to-text-and-text-to-speech-optional)).

A customer can also store a key for their own model in the AI settings (a "bring your own key" model); such keys are stored encrypted by ai-manager with the encryption keys above, not in `.env`. A customer-specified OpenAI-compatible endpoint is set per AI with `engine_model` `customendpoint.<model-id>` and `engine_base_url`; it needs nothing in `.env`. A local model from `LOCAL_LLM_MODELS` is addressed as `local.<endpoint>.<model id>`.

Example `.env` lines for a first voice agent (any one LLM and one speech provider each):

```bash
OPENAI_API_KEY=...
DEEPGRAM_API_KEY=...
ELEVENLABS_API_KEY=...
```

Then run `sudo ./voipbin start`. Telephony provider keys (Telnyx, Twilio, MessageBird) and email keys (SendGrid, Mailgun) are set the same way.

#### Self-hosted LLM servers (optional)

Both variables are off by default and `init.sh` does not write them. `LOCAL_LLM_ENDPOINTS` maps a short name (lowercase letters, digits, dashes) to the server's base URL and API key, as one line of JSON of at most 2020 bytes. `LOCAL_LLM_MODELS` lists the models offered under those names; ai-manager and pipecat-manager must have the same value. Set both and run `sudo ./voipbin start`. Use single quotes around the JSON (the server below is not real):

```bash
LOCAL_LLM_ENDPOINTS='{"lab":{"base_url":"http://llm.example.invalid:8000/v1","api_key":""}}'
LOCAL_LLM_MODELS='[{"endpoint":"lab","id":"example-model","label":"Example model"}]'
```

#### Local speech-to-text and text-to-speech (optional)

Two optional sidecars run speech recognition and synthesis on your own host, for
live transcription, call interpretation and streaming speech (`/speakings`). The
voice AI does not use them. They do not replace the Google key file:
`tts-manager` and `transcribe-manager` still need it (see
[Provider keys](#provider-keys)). Both sidecars are off by default; each is a
Docker Compose profile.

| Profile | Sidecar | Set in `.env` | Notes |
|---|---|---|---|
| `local-stt` | `localstt` (Moonshine, English and Spanish) | `LOCAL_STT_ENDPOINT=http://localstt:8080` | at most 4 real-time streams; a fifth is refused and transcribe-manager goes on to its other providers; about 2 CPUs and 1.5 GB of memory |
| `local-tts` | `localtts` (Piper through sherpa-onnx, English and Spanish) | `LOCAL_TTS_ENDPOINT=http://localtts:8080` | about 1 CPU and 1 GB of memory. The image contains GPL-3.0 licensed components in a process of its own; the notices are in `/usr/share/doc/localtts/THIRD_PARTY_NOTICES` inside the image. The VoIPBin service images do not contain them |

To turn one on, add its profile to `COMPOSE_PROFILES` in `.env` (keep the value
that is already there, for example `internal-dns`: `COMPOSE_PROFILES=internal-dns,local-stt`),
set the endpoint, and run `sudo ./voipbin start`. `init.sh --force-reinit`
rewrites `.env`, so add the profile and the endpoint again afterwards. The
endpoint is read when the service starts.

When each one is used (English and Spanish only):

- **Speech recognition** (`localstt`): only when a request or flow action names
  the `moonshine` provider, for example `"provider": "moonshine"` on
  `POST /v1.0/transcribes` or `"stt_provider": "moonshine"` on
  `POST /v1.0/interprets`. While the sidecar is down, live transcription goes on
  to the cloud providers you configured.
- **Synthesis** (`localtts`): when a `/speakings` or interpretation request, or a
  flow action, names the `piper` provider, and in call interpretation when no provider and no voice
  id are given and the listener's language is English or Spanish. While the
  sidecar is down, speech that was to be spoken by `piper` fails. The `talk`
  action never uses it.

The upstream Moonshine package prints a non-commercial notice when it downloads a
non-English model, while the upstream license text says the streaming models are
MIT; the sidecar uses the MIT streaming models. Check the terms for your own use.

---

### AI Voice Agents

VoIPBin Install includes an AI voice agent framework powered by **Pipecat**, which lets you build conversational AI experiences over phone calls. The providers and their keys are listed once, in [Provider keys](#provider-keys).

#### Architecture

```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│  Incoming   │     │   Pipecat   │     │     LLM     │
│    Call     │────▶│   Manager   │────▶│  provider   │
└─────────────┘     └──────┬──────┘     └─────────────┘
                           │
              ┌────────────┼────────────┐
              ▼            ▼            ▼
        ┌──────────┐ ┌──────────┐ ┌───────────┐
        │   STT    │ │   TTS    │ │ Transcribe│
        │ provider │ │ provider │ │  Manager  │
        └──────────┘ └──────────┘ └───────────┘
```

#### AI Manager Services

| Service | Container | Purpose |
|---------|-----------|---------|
| `ai-manager` | (none, use `docker compose ps ai-manager`) | LLM integration, chatbot logic |
| `pipecat-manager` | (none) | Real-time voice AI pipeline orchestration |
| `pipecat-script-runner` | (none) | Runs the voice AI pipeline; reads the LLM, speech and local endpoint keys |
| `transcribe-manager` | (none) | Speech-to-text processing |
| `tts-manager` | voipbin-tts-mgr | Text-to-speech synthesis |
| `interpret-manager` | (none) | Real-time call interpretation (translation) |
| `rag-manager` | (none) | Knowledge base (needs real GCP credentials, see [Known Limitations](#known-limitations)) |
| `push-manager` | (none) | Mobile push notifications (needs `FCM_SERVICE_ACCOUNT_FILE`; the published VoIPBin Talk APK cannot receive them) |

#### Use Cases

- **AI Receptionist**: answer calls, understand intent, route to the right department
- **Voice Assistants**: natural conversations with customers using an LLM
- **Call Transcription**: real-time or post-call transcription for analytics (needs the Google key file; post-call transcription of recordings uses Google only)
- **IVR Replacement**: replace touch-tone menus with natural language
- **Outbound Campaigns**: AI-powered calling for surveys, reminders, notifications

---

## Reference

### Technical Architecture

VoIPBin Install orchestrates a microservices architecture with four core layers:

| Layer | Components | Purpose |
|-------|------------|---------|
| **AI Engine** | Pipecat, AI Manager, Transcribe, TTS | Voice AI agents, real-time STT/TTS, LLM integration |
| **SIP Edge** | Kamailio, RTPEngine | SIP signaling proxy, RTP media relay, NAT traversal |
| **Media Servers** | Asterisk (Call, Registrar, Conference) | Call handling, SIP registration, conferencing |
| **API & Managers** | 35 backend Go services | REST API, call routing, billing, workflows |

#### Technology Stack

| Category | Technology |
|----------|------------|
| **AI, speech-to-text, text-to-speech** | Pipecat framework; the providers are listed in [Provider keys](#provider-keys) |
| SIP Proxy | Kamailio |
| Media Server | Asterisk |
| RTP Proxy | RTPEngine |
| Database | MySQL 8.0 (services), PostgreSQL 16 with pgvector (RAG), ClickHouse 24.8 (timeline analytics) |
| Message Queue | RabbitMQ 3 |
| Cache | Redis |
| Deployment control plane | Komodo (guided install) |
| Frontend | React (Admin, Talk, Meet) |

#### Network Topology

```
                    ┌─────────────────────────────────────────┐
                    │           External Network              │
                    │  HOST_IP:8443 (API)  KAMAILIO_IP:5060   │
                    └────────────┬───────────────┬────────────┘
                                 │               │
                    ┌────────────▼───────────────▼────────────┐
                    │         Docker Host (Linux/macOS)       │
                    │  ┌─────────────────────────────────────┐│
                    │  │   CoreDNS (*.voipbin.test → IPs)    ││
                    │  └─────────────────────────────────────┘│
                    │                                         │
                    │  ┌──────────┐  ┌──────────┐  ┌────────┐ │
                    │  │ Kamailio │  │RTPEngine │  │  API   │ │
                    │  │ (host)   │  │  (host)  │  │Manager │ │
                    │  └────┬─────┘  └────┬─────┘  └────────┘ │
                    │       │             │                   │
                    │  ┌────▼─────────────▼────────────────┐  │
                    │  │     Docker Network (10.100.0.0/16)│  │
                    │  │  ┌─────────┐ ┌─────────┐ ┌──────┐ │  │
                    │  │  │Asterisk │ │Asterisk │ │  34  │ │  │
                    │  │  │  Call   │ │Registrar│ │Mgrs  │ │  │
                    │  │  └─────────┘ └─────────┘ └──────┘ │  │
                    │  └───────────────────────────────────┘  │
                    └─────────────────────────────────────────┘
```

---

### Service Reference

Backend source: [voipbin/monorepo](https://github.com/voipbin/monorepo). To list the services in this install, run `docker compose config --services`. A container name of `(none)` means the compose file pins no name; use `docker compose ps <service>`.

#### Infrastructure Services

| Service | Container | Ports | Purpose |
|---------|-----------|-------|---------|
| `db` | voipbin-db | 3306 (127.0.0.1) | MySQL database |
| `redis` | voipbin-redis | 6379 (127.0.0.1, password) | Cache and sessions |
| `rabbitmq` | (none) | 5672, 15672 (127.0.0.1) | Message broker |
| `coredns` | voipbin-dns | 53 | DNS server for `*.voipbin.test` (profile `internal-dns`) |
| `web-proxy` | voipbin-web-proxy | 80, 443 | Caddy reverse proxy (profile `web-proxy`, external mode) |
| `postgres` | voipbin-postgres | not published | PostgreSQL + pgvector, rag-manager's vector store |
| `clickhouse` | voipbin-clickhouse | not published | ClickHouse, timeline-manager's analytics backend |
| `localstt`, `localtts` | (none) | not published | Optional local speech sidecars (profiles `local-stt`, `local-tts`) |

#### SIP/VoIP Stack

| Service | Container | Network | Purpose |
|---------|-----------|---------|---------|
| `kamailio` | voipbin-kamailio | host (5060) | SIP proxy and routing |
| `kamailio-proxy` | voipbin-kamailio-proxy | compose network | Provider health probes for Kamailio |
| `rtpengine` | (none) | host (20000-30000) | RTP media proxy |
| `asterisk-call` | voipbin-ast-call | 10.100.0.210 | Call handling |
| `asterisk-registrar` | voipbin-ast-registrar | 10.100.0.211 | SIP registration |
| `asterisk-conference` | (none) | 10.100.0.212 | Conferencing |
| `asterisk-call-proxy`, `asterisk-registrar-proxy`, `asterisk-conference-proxy` | (none) | share their Asterisk's network | AMI/ARI sidecars; always restart together with their Asterisk |

#### Backend Managers

All managers connect to RabbitMQ, and all but `rag-manager` to MySQL. All but `hook-manager`, `push-manager`, `rag-manager` and `timeline-manager` also connect to Redis.

| Service | Container | Purpose |
|---------|-----------|---------|
| `api-manager` | voipbin-api-mgr | REST API gateway (port 8443) |
| `agent-manager` | voipbin-agent-mgr | Agents and admin logins |
| `ai-manager` | (none) | AI/chatbot features |
| `billing-manager` | voipbin-billing-mgr | Usage tracking and billing |
| `call-manager` | voipbin-call-mgr | Call routing and control |
| `campaign-manager` | voipbin-campaign-mgr | Outbound campaigns |
| `conference-manager` | voipbin-conference-mgr | Conferences |
| `contact-manager` | (none) | Contact management |
| `conversation-manager` | voipbin-conversation-mgr | Conversation accounts and messages |
| `customer-manager` | voipbin-customer-mgr | Customer management |
| `direct-manager` | voipbin-direct-mgr | Direct (per-entity addressable endpoint) records; agent-manager depends on it during agent creation |
| `email-manager` | (none) | Email sending and provider webhooks |
| `flow-manager` | voipbin-flow-mgr | Workflow execution engine |
| `hook-manager` | voipbin-hook-mgr | Inbound webhooks (`127.0.0.1:8480`, see [Receiving Messages From Channels](#receiving-messages-from-channels)) |
| `interpret-manager` | (none) | Real-time call interpretation |
| `message-manager` | (none) | SMS and MMS |
| `number-manager` | voipbin-number-mgr | Phone numbers |
| `outdial-manager` | voipbin-outdial-mgr | Outdial targets |
| `pipecat-manager` | (none) | Voice AI pipeline orchestration (with `pipecat-script-runner`) |
| `push-manager` | (none) | Push notifications |
| `queue-manager` | voipbin-queue-mgr | Call queues |
| `rag-manager` | (none) | RAG knowledge base, backed by `postgres`; see [Known Limitations](#known-limitations) |
| `registrar-manager` | voipbin-registrar-mgr | SIP registration management |
| `route-manager` | voipbin-route-mgr | Providers and routes |
| `schedule-manager` | voipbin-schedule-mgr | Platform internal cron, see [Scheduled Jobs](#scheduled-jobs) |
| `storage-manager` | voipbin-storage-mgr | File storage |
| `tag-manager` | voipbin-tag-mgr | Tags |
| `talk-manager` | voipbin-talk-mgr | Talk app backend |
| `timeline-manager` | (none) | Call timeline analytics, backed by `clickhouse` |
| `transcribe-manager` | (none) | Speech-to-text |
| `transfer-manager` | voipbin-transfer-mgr | Transfers |
| `tts-manager` (and `tts-manager-http`) | voipbin-tts-mgr | Text-to-speech |
| `poppy-manager` | (none) | Poppy configurations, signing keys and agent sign-in |
| `webchat-manager` | (none) | Webchat widgets and sessions (the user-facing websocket lives in api-manager) |
| `webhook-manager` | voipbin-webhook-mgr | Outgoing webhooks |

#### Frontend Services

| Service | Container | Port | Purpose |
|---------|-----------|------|---------|
| `square-admin` | (none) | 3003 | Admin Console |
| `square-meet` | (none) | 3004 | Voice conferencing |
| `square-talk` | voipbin-talk | 3005 | Talk |

---

### Environment Variables Reference

`.env` is written by `init.sh`; `.env.template` documents the keys. On a Komodo install the container values in it, including the secrets and certificates below, are then moved to Komodo Variables and `.env.komodo`: change them in the Komodo UI, not in `.env` (see [Komodo](#komodo-deployment-control-plane)). Provider variables (AI, speech, carriers, email, push) are listed once, in [Provider keys](#provider-keys), and are not repeated here.

#### Core configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `DOMAIN_MODE` | `internal` | `internal` or `external`, see [Install Modes](#install-modes) |
| `BASE_DOMAIN` | `voipbin.test` | Base domain for SIP routing |
| `TLS_MODE` | `mkcert` | `mkcert`, `selfsigned` or `byo` |
| `COMPOSE_PROFILES` | `internal-dns` | Compose profiles (`web-proxy` in external mode with the reverse proxy; add `local-stt` or `local-tts` for the speech sidecars) |
| `HOST_EXTERNAL_IP` | Auto-detected | Host's LAN IP address |
| `KAMAILIO_EXTERNAL_IP` | Auto-generated | Kamailio's dedicated IP (must differ from the host's) |
| `RTPENGINE_EXTERNAL_IP` | Auto-generated | RTPEngine's dedicated IP |
| `EXTERNAL_IP_PINNED` | `false` | `true` when the two addresses above were given with `--kamailio-ip` and `--rtpengine-ip` |
| `RTPENGINE_PORT_MIN`, `RTPENGINE_PORT_MAX` | `20000`, `30000` | RTP port range |
| `API_PUBLIC_BASE_URL` | derived from `BASE_DOMAIN` | Public base URL of the API: api-manager builds absolute URLs for external clients with it and poppy-manager puts the [Poppy](#poppy-personal-agent-sign-in) issuers below it |
| `EMAIL_VERIFY_BASE_URL` | derived from `BASE_DOMAIN` | Base URL in the verification email links |
| `WEB_REVERSE_PROXY` | `false` | Caddy reverse proxy for api, admin, meet, talk and hook |
| `SQUARE_BIND_ADDR` | `0.0.0.0` | Bind address of ports 3003 to 3005 (`127.0.0.1` with the reverse proxy) |
| `DATA_BIND_ADDRESS` | `127.0.0.1` | Address on which MySQL, Redis and RabbitMQ are published |
| `PSTN_WHITELIST_IPS` | the host's address | Comma-separated source addresses Kamailio accepts PSTN calls from |
| `DOMAIN_SHORT_LABEL_ENABLED` | `false` | Short 4-character customer SIP domain labels instead of the full UUID. See the note below |
| `VOIPBIN_SANDBOX_DEV_SEED` | `false` | Development seed account and extensions, see [What Gets Created](#what-gets-created) |
| `DOMAIN_NAME_EXTENSION` | `reg.<BASE_DOMAIN>` | Realm suffix of extensions: an extension registers at `{customer_id}.{DOMAIN_NAME_EXTENSION}`. Derived by `init.sh`; do not edit alone |
| `DOMAIN_NAME_TRUNK` | `trunk.<BASE_DOMAIN>` | Domain suffix of trunks: the address of a trunk is `{domain_name}.{DOMAIN_NAME_TRUNK}`. Derived by `init.sh`; do not edit alone |
| `SCHEDULE_BACKUP_HOST_DIR` | `./backups/scheduled-db` | Where the scheduled database backup is written |

> **`DOMAIN_SHORT_LABEL_ENABLED`:** a full-UUID customer label (`{customer_id}.reg.<domain>`) on a long `BASE_DOMAIN` can push SIP REGISTER messages over the UDP MTU and cause registration failures; `true` gives new customers a 4-character label instead. It is `false` by default because the helper scripts in `scripts/` (`softphone.py`, `test_call.py`, `setup_test_customer.sh`) still assume the long-form UUID realm.

#### Secrets (generated by `init.sh`)

`JWT_KEY`, `MYSQL_ROOT_PASSWORD`, `DATABASE_ASTERISK_USERNAME` and `DATABASE_ASTERISK_PASSWORD`, `RABBITMQ_DEFAULT_USER` and `RABBITMQ_DEFAULT_PASS`, `REDIS_PASSWORD`, `POSTGRES_PASSWORD`, `KAMAILIO_PROBE_TOKEN`, `MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS` and `POPPY_ENCRYPTION_KEYS`. `AMI_USERNAME` and `AMI_PASSWORD` are the exception: they are fixed (`asterisk`/`asterisk`) because they are baked into the Asterisk images, and changing them only breaks authentication.

#### SSL certificates

| Variable | Description |
|----------|-------------|
| `API_SSL_CERT_BASE64` | Base64-encoded API SSL certificate |
| `API_SSL_PRIVKEY_BASE64` | Base64-encoded API SSL private key |
| `HOOK_SSL_CERT_BASE64`, `HOOK_SSL_PRIVKEY_BASE64` | The same for `hook-manager` (inbound webhooks) |
| `CERTS_PATH` | Path to SIP TLS certificates (default: `./certs`) |

#### Google Cloud placeholders

`GOOGLE_APPLICATION_CREDENTIALS` (see [Provider keys](#provider-keys)), `GCP_PROJECT_ID`, and `GCP_BUCKET_NAME_MEDIA` (rag-manager, storage-manager) hold non-empty placeholders so that services such as rag-manager pass their configuration check. `GCP_BUCKET_NAME_TMP` (api-manager, storage-manager) is empty by default. File uploads, received MMS media and ZIP downloads (recordings) are written to this bucket first and fail while it is empty. Set it to a bucket of your project and run `sudo ./voipbin start`; [Call recordings and file storage](#call-recordings-and-file-storage) says where to set it. Recording upload also needs `GCP_BUCKET_NAME_MEDIA` and the key file. The placeholder key file is not enough for `tts-manager` or `transcribe-manager`, and real values are needed for file storage, RAG, text-to-speech and transcription (see [Known Limitations](#known-limitations)).

#### Multi-host overrides (only when the state layer runs on its own host)

`DB_HOST`, `DB_PORT`, `REDIS_HOST`, `REDIS_PORT`, `RABBITMQ_HOST`, `RABBITMQ_PORT`, `KAMAILIO_DB_HOST` and `KAMAILIO_REDIS_HOST` default to the compose service names or `127.0.0.1`. Leave them alone on a single-node install.

---

### Known Limitations

- **Single-public-IP NAT environments are not supported.**
  Kamailio runs with host networking and binds its dedicated address
  directly, so there is no port mapping to remap behind a NAT. See the
  [External Mode](#external-mode-real-domain) section for supported
  network topologies.
- **`bin-sentinel-manager` is not part of this Compose stack.** It finds
  Asterisk containers by name, and this stack uses other names; see
  [System Requirements](#system-requirements).
- **`tts-manager` and `transcribe-manager` need a Google service-account key
  file.** The placeholder that `init.sh` writes is not a usable key:
  `tts-manager` keeps restarting and transcription does not work. Point
  `GOOGLE_APPLICATION_CREDENTIALS` at a key file from your Google Cloud project;
  [Provider keys](#provider-keys) says where to set it. Keys of other speech
  providers and the local speech sidecars do not replace it.
- **Call and conference recordings need a real key file and bucket.** The
  placeholders do not upload anything. Uploads that fail are not retried, and
  an upload that takes more than 30 seconds leaves the recording without a file
  entry. See [Call recordings and file storage](#call-recordings-and-file-storage).
- **`rag-manager` starts with placeholder GCP values.** RAG ingestion and query
  need a real GCP project and service-account key: replace `GCP_PROJECT_ID`,
  `GCP_BUCKET_NAME_MEDIA` and `GOOGLE_APPLICATION_CREDENTIALS`
  (in `.env`, or in the `VOIPBIN__` Variables of the same names on a Komodo
  install). Documents added as uploaded files also need `GCP_BUCKET_NAME_TMP`
  (empty by default, see [Call recordings and file storage](#call-recordings-and-file-storage) for where to set it). Text is embedded with `gemini-embedding-001` on Vertex AI in
  `us-east4`; for another location add `- GOOGLE_EMBEDDING_LOCATION=<location>`
  to the `environment` list of `rag-manager` in `docker-compose.yml` and run
  `sudo ./voipbin start` (not every location serves the model).
- **AMI/ARI credentials are fixed, not randomized** (`asterisk`/`asterisk`)
  because they're baked into the Asterisk images. Do not change these two
  values, it will only break authentication, not improve security. See
  `install/CLAUDE.md` for the full rationale and network exposure notes.
- **`asterisk-call`/`-conference`/`-registrar` and their `-proxy` sidecars
  must be restarted together.** Recreating one without the other leaves
  the AMI/ARI bridge orphaned; `voipbin> restart <service>` already
  handles this pairing for you, avoid `docker compose restart` directly
  on just one side.
- **No horizontal scaling.** The installer starts every backend service at one replica. To scale a single-server Compose install, raise the host's own CPU and memory and, for the SIP and media layer, the RTPEngine port range and the Asterisk channel limits. There is no horizontal-scale profile; scale the host vertically first.

---

## Troubleshooting

### Quick Diagnostics

```bash
# First thing to run: diagnose everything and get the exact fix per failure
# (read-only, works at any stage; unprivileged)
./scripts/doctor.sh
# or
sudo ./voipbin doctor

# Check overall status
sudo ./voipbin status

# Check DNS resolution
sudo ./voipbin dns test

# Check network configuration (on a Komodo install the configured addresses
# are in .env.komodo, and this command shows them as not set)
sudo ./voipbin network status

# Check certificate status
sudo ./voipbin certs status
```

### Common Issues

On a Komodo install, `docker compose` commands in this section need `export COMPOSE_ENV_FILES=.env,.env.komodo` first, and a plain `docker compose restart` bypasses Komodo; prefer `sudo ./voipbin restart <service>`.

#### Services Won't Start

```bash
# Check Docker is running
docker info

# Check for port conflicts
sudo lsof -i :5060    # SIP
sudo lsof -i :8443    # API
sudo lsof -i :3306    # MySQL

# View service logs
sudo ./voipbin logs api-manager
```

#### DNS Not Resolving

```bash
# Test DNS directly via CoreDNS
dig @127.0.0.1 api.voipbin.test

# Check resolv.conf (Linux)
cat /etc/resolv.conf    # Should show nameserver 127.0.0.1

# Check resolver (macOS)
cat /etc/resolver/voipbin.test

# Configure DNS forwarding again (starts CoreDNS when it is not running)
sudo ./voipbin dns setup

# Rewrite the Corefile and restart CoreDNS if it is running (names resolve to wrong
# addresses; after a host IP change follow "Dynamic IP Detection" above instead)
sudo ./voipbin dns regenerate
```

#### SIP Registration Fails

```bash
# Check Kamailio is receiving requests
sudo ./voipbin logs -f kamailio

# Verify Asterisk endpoints
docker exec voipbin-ast-registrar asterisk -rx "pjsip show endpoints"
```

If `docker compose logs asterisk-registrar` repeats `res_config_mysql.c: mysql_reconnect: MySQL RealTime: Failed to connect database server asterisk on db (err 1045)`, the realtime database password does not match. Asterisk's realtime module keeps the password in a fixed 50-byte buffer and silently truncates anything longer, so a password of more than 49 characters never matches what the database holds. `init.sh` generates a 32-character password for a dedicated user (`DATABASE_ASTERISK_USERNAME`), and `start` shortens an oversized value already in `.env`, so on such an install just run `sudo ./voipbin start` again.

If `.env` has no `DATABASE_ASTERISK_USERNAME` at all (an older install on the `root` fallback), `start` cannot heal this: it skips the `root` account, and `MYSQL_ROOT_PASSWORD` is long and used by every other service. Add `DATABASE_ASTERISK_USERNAME=asterisk_rt` and a `DATABASE_ASTERISK_PASSWORD` under 50 characters to `.env` yourself, then run `sudo ./voipbin start`.

```bash
# Check the reg domain format
# Should be: {customer_id}.reg.voipbin.test
voipbin> api login <your admin email>
voipbin> api get /v1.0/customer
```

#### Extensions Register but Calls Fail (AMI/ARI mismatch)

`AMI_USERNAME` and `AMI_PASSWORD` must stay `asterisk` and `asterisk`: they match the static account baked into the Asterisk images for AMI and ARI. A different value breaks call control while SIP registration keeps working, which is easy to misdiagnose. An Asterisk container recreated without its `-proxy` sidecar (or the other way round) gives the same symptom: restart them with `sudo ./voipbin restart <service>`, which restarts the pair.

#### API Returns 401 Unauthorized

```bash
# Login to get fresh token
voipbin> api
voipbin(api)> login <your admin email>
```

#### Browser Shows Certificate Error

```bash
# Install the mkcert CA (run it as your own user; safe to repeat)
mkcert -install

# After a host IP change, follow "Dynamic IP Detection" above

# The new IP is already applied, but the browser still shows the error: create the
# certificates again (not with TLS_MODE=byo: never delete your own certificate)
sudo rm certs/api/cert.pem
sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start
sudo ./voipbin restart kamailio
```

#### Scheduler Not Firing (`CHECK scheduler: fail`)

```bash
# Confirm the container is up
docker compose ps schedule-manager

# List seeded schedules and their enabled/last-run state
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule list

# Missing schedule rows: schedule-manager seeds them with its own migrations
# when it starts. Check their state, then the logs below:
docker exec voipbin-schedule-mgr /app/bin/schedule-control migrate status

# A disabled schedule: enable it
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule enable <name>

# Container not inspectable at all: check logs, restart
docker compose logs schedule-manager
docker compose restart schedule-manager
```

### Reset Everything

```bash
# Stop all services and remove volumes (lists what goes and asks for 'yes';
# --force skips the question)
sudo ./voipbin stop --all
sudo ./voipbin clean --all --force

# Install again from scratch (this also removes Komodo, see "Removing it" in the Komodo section)
sudo ./voipbin install
```

### Getting Help

```bash
# CLI help
sudo ./voipbin help
sudo ./voipbin help <command>

# View all available commands
sudo ./voipbin ?
```

Still stuck? Email [support@voipbin.net](mailto:support@voipbin.net).

---

## License

MIT License. See [LICENSE](LICENSE) for details.

---

*Built for developers who want to understand VoIP from the inside out.*
