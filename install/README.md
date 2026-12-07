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

**Self-host the VoIPBin CPaaS stack on one server.** This directory is the Docker Compose installer for VoIPBin: the API, the backend services, the SIP and media servers (Kamailio, Asterisk, RTPEngine), the databases, and the three web apps, all on a single Linux or macOS host.

### What you get

- **Voice and messaging.** PSTN, SIP, and WebRTC calls, conferences, SMS, email, web chat, and social messaging behind one REST API.
- **Programmable flows.** Call and message handling built from actions in the visual flow editor or through the API.
- **AI voice agents.** AI assistants that join live calls, with your choice of LLM, speech-to-text, and text-to-speech provider.
- **Real-time transcription and text-to-speech.** Live transcription of calls and text-to-speech prompts, using the speech providers you configure.
- **Web applications.** Admin Console, Talk (agent workspace), and Meet (audio conferencing).
- **Operations built in.** Internal and external install modes, backup and restore, version pinning and rollback, and the `voipbin` CLI.

---

## Table of Contents

- [Quick Start](#quick-start)
- [Komodo (deployment control plane)](#komodo-deployment-control-plane)
- [Migrating from voipbin/sandbox](#migrating-from-voipbinsandbox)
- [Install Modes](#install-modes)
- [External Mode (Real Domain)](#external-mode-real-domain)
  - [Hosting-provider routed IPs](#hosting-provider-routed-ips)
- [Network Exposure and Security](#network-exposure-and-security)
- [Connecting a PSTN Carrier](#connecting-a-pstn-carrier)
- [Web Applications](#web-applications)
- [Technical Architecture](#technical-architecture)
- [System Requirements](#system-requirements)
- [Prerequisites](#prerequisites)
- [Networking & DNS](#networking--dns)
- [SSL Certificate Trust](#ssl-certificate-trust)
- [The Interactive CLI](#the-interactive-cli)
- [AI Voice Agents](#ai-voice-agents)
- [Developer's Playground](#developers-playground)
- [Service Reference](#service-reference)
- [Known Limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [Environment Variables Reference](#environment-variables-reference)

---

## Quick Start

```bash
# Clone the repository
git clone https://github.com/voipbin/voipbin.git
cd voipbin/install
```

### Guided Install (`sudo ./voipbin install`)

The shortest path from a fresh clone to a working admin console login:

```bash
sudo ./voipbin install
```

It runs six steps and prints one line per step: host checks (the same
prerequisite checks as `doctor`), configuration (`init.sh`), host setup
(`setup-host.sh`, shown and confirmed before anything changes), service
start (`start.sh`), verification (waits up to 3 minutes for health checks),
the first admin account and the preparation of that customer for PSTN
calls ([Connecting a PSTN Carrier](#connecting-a-pstn-carrier)). Nothing has to be edited by hand first: every
secret and certificate is generated, and AI/TTS/messaging provider keys are
optional (put them in `.env`: the install stores them in the services' stored
configs after the verification step, or add them later and run
`sudo ./voipbin update keys`; see [Provider keys](#provider-keys)). It ends
with the admin console URL, the admin email and a random password shown once.
Running `sudo ./voipbin` with no arguments on a new checkout offers the same
install.

Non-interactive (CI, automation):

```bash
sudo ./voipbin install --yes --admin-email admin@example.com \
    --admin-password-file ~/voipbin-admin-password   # new file, mode 0600, outside the checkout
```

The last output line is `VOIPBIN_INSTALL: status=ok ...` or
`VOIPBIN_INSTALL: status=error step=<n> reason="..." next="..."`; the exit
code is 0 on success, 1 for a usage or verification error and 2 for an
environment error. A finished install ends with `... url=<url> pstn=ok`. When
the install is complete but the PSTN preparation failed, the line is
`status=error step=7 reason="install finished, PSTN preparation failed: ..."`
with the `prepare-customer` command to run in `next=`; the install itself and
the admin account work, and running `install` again reports
`state=already-installed ... pstn=pending` until `prepare-customer` succeeds.
Without `--admin-password-file` the password is printed
once to stdout (with a warning, since logs keep it). `--admin-name <name>`
sets the account name, and `--reset-admin-password` sets a new password when
an account for that email already exists. External mode takes the
same flags as `init.sh` (`--mode external --domain <d> --tls byo --cert <f>
--key <f>`, `--web-reverse-proxy`).

Re-running `install` on a finished install changes nothing. If an install
stopped after the configuration step (for example a failed image pull), fix
the cause and continue with `sudo ./voipbin install --resume`; it keeps the
existing `.env` and starts again at host setup. Do not use `--resume` on a
server that was installed with `init`/`start` and is already running. If a
database volume exists but `.env` is missing, `install` stops instead of
generating new passwords that would not match the data.

### First-Time Install (unprivileged, AI-agent friendly)

This is the recommended path for a fresh install, since it isolates the one
step that actually needs root (`setup-host.sh`):

```bash
./scripts/init.sh --yes          # 1. Generate .env, certificates, docker-compose.yml
sudo ./scripts/setup-host.sh     # 2. The single sudo command (host mutations)
./scripts/start.sh               # 3. Start all services
./scripts/check-install.sh       # 4. Self-verify the install
```

`docker-compose.yml` is copied from the committed `docker-compose.yml.dist`
the first time `init.sh` runs, then left alone (untracked, `install/.gitignore`)
for the life of the install — a later `git pull` in this repo updates
`docker-compose.yml.dist` but never touches your live `docker-compose.yml`.
To adopt upstream changes (new services, image digest bumps), diff the two
files and merge deliberately, or run `scripts/sync-compose-images.sh` with
`COMPOSE_FILE=docker-compose.yml` to pull in just the image digest updates.

**Upgrading an install that predates this split:** before this change,
`docker-compose.yml` was a normal git-tracked file. The first `git pull`
that brings in `docker-compose.yml.dist` turns that path into an ordinary
git rename — your tracked `docker-compose.yml` is deleted from the working
tree with no warning or conflict, and `docker-compose.yml.dist` appears in
its place. `docker compose` commands fail ("no configuration file
provided") until you recover it. **Do not just re-run `init.sh`** — it will
copy whatever `docker-compose.yml.dist` is at the current commit, which may
not match what you were actually running. Instead, before or immediately
after that `git pull`, recover your actual pre-pull file (run these from
this `install/` directory):
```bash
git log --all --oneline --diff-filter=D -- docker-compose.yml
# ^ finds the commit that DELETED it (the split commit, e.g. this pull).
# The file lived in that commit's PARENT - use <commit>^, not the commit
# itself (`git show <commit>:docker-compose.yml` fails with "exists on
# disk, but not in '<commit>'" - it was already gone there). The leading
# ./ matters too: `git show <rev>:<path>` resolves <path> from the REPO
# ROOT, not the cwd (unlike git log/diff's pathspecs) - without it this
# fails from inside install/ with "exists, but not '<bare-name>'".
git show <that commit>^:./docker-compose.yml > docker-compose.yml
```
`init.sh` also detects this case itself (an existing `.env` plus a missing
`docker-compose.yml`) and prints this same recovery guidance rather than
silently copying `.dist` — but doing the recovery proactively, before
running any other command, is safer than relying on that reminder.

`versions.lock` gets the identical treatment for the identical reason:
copied once from `versions.lock.dist` on first install, then untracked and
left alone. Deploying a new image and updating `versions.lock.dist` are
deliberately decoupled — the live `versions.lock` is yours to manage on
your own schedule after install, not something an automated deploy path
touches. If you're upgrading an install that predates this split, the same
recovery applies: `git log --all --oneline --diff-filter=D -- versions.lock`
then `git show <that commit>^:./versions.lock > versions.lock`.

An install that predates this split also predates the service-owned database
schema, so it cannot be upgraded in place; see
[Upgrading an Existing Install](#upgrading-an-existing-install) for what to do.

See [Install Modes](#install-modes) for `external` mode (a real domain
instead of `voipbin.test`).

### Upgrading an Existing Install

**Installs created before the service-owned database schema are not
supported.** Earlier installs created the main database (`bin_manager`) with
a separate Alembic migration stream. Each service now creates and migrates its
own tables when it starts, and there is no migration path from the earlier
layout and no data transfer between the two. Do **not** run `update all` on an
earlier install: the services would try to create their tables on top of
tables the old stream created. Reinstall instead: the full reset is
`./scripts/clean.sh --volumes --purge` (it deletes all data), after which you
follow the install steps at the top of this README again. To check whether an
install is an earlier one, run:

```bash
docker exec voipbin-db sh -c "MYSQL_PWD=\"\$MYSQL_ROOT_PASSWORD\" mysql -uroot -N -e \"SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='bin_manager' AND TABLE_NAME='alembic_version'\""
```

`1` means an earlier install (reinstall); `0` means the steps below apply. The
command needs the `db` container to be running (`docker compose up -d db`).

The steps below are the normal procedure for moving an install that already
uses service-owned schemas to a later version.

`docker-compose.yml` and `.env` are yours: `git pull` never changes them and
the CLI never merges them automatically. Upstream changes arrive in
`docker-compose.yml.dist` and `.env.template`, and you merge them by hand.
Run the git steps as the user that owns the checkout (not with `sudo`), from
this `install/` directory. Use an `https://` remote: `sudo` does not forward
`SSH_AUTH_SOCK`, so an SSH remote can fail to fetch when the CLI runs
under `sudo`.

```bash
git fetch origin
git diff HEAD..origin/<branch> -- docker-compose.yml.dist .env.template   # what changed upstream
cp docker-compose.yml docker-compose.yml.pre-merge                         # keep copies before merging
cp .env .env.pre-merge
# Edit docker-compose.yml and .env by hand to adopt the changes shown above.
git pull --ff-only origin <branch>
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

`update all` takes a backup, updates the scripts, syncs image digests into
your `docker-compose.yml`, runs the database migrations, stores the provider
keys of `.env` in the services' stored configs (see
[Provider keys](#provider-keys)), pulls and recreates containers, then verifies
the stack. Containers are recreated, so expect a
brief service interruption (calls and API requests in flight can fail).

The full `docker-compose.yml.dist` and `.env.template` diff is authoritative:
re-read it for new services, healthchecks, volumes and settings instead of
relying on a summary.

For a file you edited, a 3-way merge can save work, for example:
`git show origin/<branch>:install/docker-compose.yml.dist > /tmp/new.dist; git show HEAD:install/docker-compose.yml.dist > /tmp/old.dist; git merge-file docker-compose.yml /tmp/old.dist /tmp/new.dist`
(adjust the paths to where your checkout keeps `install/`, and review any
conflict markers).

After the merge, `docker compose config -q` should print nothing.

#### Adopting the encryption keys, local LLM and timeline analysis settings

Newer `docker-compose.yml.dist` and `.env.template` files carry settings that an
older live `docker-compose.yml` does not have. The CLI never merges them (see
above), so add them by hand before running `update all`. Until you do,
everything keeps running as before, with these exceptions: ai-manager cannot
store MCP server secrets, the API keys customers keep for their own LLM
endpoints or the secrets of its stored configs, email-manager cannot store the
secrets of its stored configs, and timeline-manager serves no analysis
endpoints. The stored configs need the newer images of ai-manager,
email-manager, message-manager, transcribe-manager, tts-manager and
api-manager; `sudo ./voipbin update all` brings their digests from
`versions.lock.dist` into your `docker-compose.yml`, so run it after the steps
below. These five services, number-manager for its Telnyx account and
pipecat-manager for its platform keys, read their provider credentials from the
database only, so `update all` stops before
it changes any image when a service that has a key in `.env` is not given its
master key (see [Provider keys](#provider-keys)). The other services keep their
current images, except number-manager, whose image moves too.

Do **not** run `init.sh --yes` or `init.sh --force-reinit` to get the new
keys: they regenerate the database and RabbitMQ passwords, which no longer
match your existing volumes.

1. In `docker-compose.yml`, copy these from `docker-compose.yml.dist`:
   - `timeline-manager`: the `DATABASE_DSN` line (the same line other services
     use, with your `DB_HOST`/`DB_PORT` settings if you changed them) and `db` with `condition: service_healthy` under `depends_on`.
   - `pipecat-script-runner`: `GOOGLE_APPLICATION_CREDENTIALS` and the
     `volumes:` entry for the credentials file. It holds no platform key any
     more: remove its `CARTESIA_API_KEY`, `ELEVENLABS_API_KEY`, `OPENAI_API_KEY`,
     `DEEPGRAM_API_KEY`, `XAI_API_KEY`, `GOOGLE_API_KEY`, `OPENROUTER_API_KEY`
     and `LOCAL_LLM_ENDPOINTS` lines.
   - `pipecat-manager`: `PIPECAT_CONFIG_ENCRYPTION_KEYS`, `LOCAL_LLM_MODELS`,
     and the `GOOGLE_API_KEY`, `OPENROUTER_API_KEY` and `LOCAL_LLM_ENDPOINTS`
     lines (the other platform key lines are already there).
   - `ai-manager`: `MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS`,
     `AI_CONFIG_ENCRYPTION_KEYS` and `LOCAL_LLM_MODELS`.
   - `email-manager`: `EMAIL_CONFIG_ENCRYPTION_KEYS`.
   - `tts-manager`: `TTS_CONFIG_ENCRYPTION_KEYS`.
   - `transcribe-manager`: `TRANSCRIBE_CONFIG_ENCRYPTION_KEYS`.
   - `message-manager`: `MESSAGE_CONFIG_ENCRYPTION_KEYS`.
   - `number-manager`: `NUMBER_SECRET_ENCRYPTION_KEYS`.
2. Create the nine encryption keys in `.env` if they are not there yet (a line
   with an empty or quoted-empty value counts as not there). This appends
   them without printing them:

   ```bash
   for k in MCP_SECRET_ENCRYPTION_KEYS ENGINE_BASE_KEY_ENCRYPTION_KEYS AI_CONFIG_ENCRYPTION_KEYS EMAIL_CONFIG_ENCRYPTION_KEYS TTS_CONFIG_ENCRYPTION_KEYS TRANSCRIBE_CONFIG_ENCRYPTION_KEYS MESSAGE_CONFIG_ENCRYPTION_KEYS NUMBER_SECRET_ENCRYPTION_KEYS PIPECAT_CONFIG_ENCRYPTION_KEYS; do
     grep -Eq "^${k}=[^[:space:]\"']" .env || printf '\n%s=1:%s\n' "$k" "$(openssl rand -base64 32)" >> .env
   done
   ```

3. `docker compose config -q` should print nothing, then continue with
   `git pull --ff-only` and `sudo ./voipbin update all` as above.

Back up `.env` (`voipbin backup` includes it). A lost encryption key cannot be
recovered: whatever was stored under it becomes unreadable and has to be
entered again. A malformed `MCP_SECRET_ENCRYPTION_KEYS` or
`ENGINE_BASE_KEY_ENCRYPTION_KEYS` stops ai-manager from starting; a malformed or
empty config key (`AI_CONFIG_ENCRYPTION_KEYS`, `EMAIL_CONFIG_ENCRYPTION_KEYS`,
`TTS_CONFIG_ENCRYPTION_KEYS`, `TRANSCRIBE_CONFIG_ENCRYPTION_KEYS` or
`MESSAGE_CONFIG_ENCRYPTION_KEYS`) does not stop its service, but stored config
secrets cannot be saved until it is fixed; a malformed or empty
`NUMBER_SECRET_ENCRYPTION_KEYS` does not stop number-manager either, but no
phone number provider can be used and no provider secret can be stored; a
malformed or empty `PIPECAT_CONFIG_ENCRYPTION_KEYS` does not stop pipecat-manager
either, but no stored platform key can be used (AI sessions that need one are
rejected) and none can be stored. The format is
`<version>:<base64 of 32 random bytes>`, comma separated for several versions.
A fresh install gets all nine keys from `init.sh`, and re-running `init.sh`
keeps the values already in `.env`.

#### Provider keys

The provider keys of ai-manager, email-manager, message-manager,
transcribe-manager, tts-manager and pipecat-manager are stored settings of those services, kept
in the database and encrypted with the service's master key
(`*_CONFIG_ENCRYPTION_KEYS`, and `PIPECAT_CONFIG_ENCRYPTION_KEYS` for
pipecat-manager). The services no longer read the matching
variables from the environment. `.env` is where you enter a key the first time:

| `.env` variable | Service | Stored key |
|---|---|---|
| `OPENAI_API_KEY` | ai-manager | `llm.openai_compat.api_key` |
| `GOOGLE_API_KEY` | ai-manager | `llm.gemini.api_key` |
| `SENDGRID_API_KEY` | email-manager | `sendgrid.api_key` |
| `MAILGUN_API_KEY` | email-manager | `mailgun.api_key` |
| `MESSAGEBIRD_API_KEY` | message-manager | `provider.messagebird.auth_token` |
| `TELNYX_API_KEY` | message-manager | `provider.telnyx.auth_token` |
| `AWS_ACCESS_KEY`, `AWS_SECRET_KEY` | transcribe-manager and tts-manager | `aws.access_key`, `aws.secret_key` (stored together) |
| `ELEVENLABS_API_KEY` | tts-manager | `elevenlabs.api_key` |
| `OPENAI_API_KEY` | pipecat-manager (its own copy) | `openai.api_key` |
| `XAI_API_KEY` | pipecat-manager | `xai.api_key` |
| `GOOGLE_API_KEY` | pipecat-manager (its own copy, Gemini only) | `google.api_key` |
| `OPENROUTER_API_KEY` | pipecat-manager (platform OpenRouter key) | `openrouter.api_key` |
| `DEEPGRAM_API_KEY` | pipecat-manager | `deepgram.api_key` |
| `CARTESIA_API_KEY` | pipecat-manager | `cartesia.api_key` |
| `ELEVENLABS_API_KEY` | pipecat-manager (its own copy) | `elevenlabs.api_key` |
| `LOCAL_LLM_ENDPOINTS` | pipecat-manager | `local_llm.endpoints` (one line of JSON, at most 2020 bytes) |

`sudo ./voipbin install`, `sudo ./voipbin update all` and
`sudo ./voipbin update keys` copy each of these values into the stored config
of its service when that key is not stored yet. The value reaches the service
on standard input only; it is never printed, never on a command line and never
written anywhere. A key that is already stored is never touched, so running it
again is safe. `update all` does this after the database migrations and before
the containers are recreated, so the new services find their keys when they
start, and a failure leaves the running containers untouched (exit code 20).
`MAILGUN_WEBHOOK_SIGNING_KEY` is not in `.env`: store it with
`email-control config set --key mailgun.webhook_signing_key` (see CHANGELOG).

What this means for you:

- **A key in `.env` changes nothing once it is stored.** Rotate a stored key
  with `docker compose exec -T <service> /app/bin/<name>-control config set --key <key> --actor-id <uuid>`
  (`<name>` is `ai`, `email`, `message`, `transcribe`, `tts` or `pipecat`; the value is read from
  standard input) or with the admin API. A key that is not stored
  yet is stored by `sudo ./voipbin update keys` (no restart is needed).
- **`config clear` removes the key.** The service then has no key; it does not
  fall back to the environment. A value that is still in `.env` is stored
  again by the next `update all` or `update keys`, so remove it from `.env` as
  well when you want a key gone for good.
- **Some keys live in two services.** `OPENAI_API_KEY`, `GOOGLE_API_KEY` and
  `ELEVENLABS_API_KEY` are stored for pipecat-manager as well (its platform
  keys, used by AI voice sessions) and separately for ai-manager or
  tts-manager. pipecat-manager and pipecat-script-runner do not read them from
  `.env`; the daemon reads the stored keys when a session starts and hands them to
  the runner, so a rotated key is used by the next session without a restart.
  Rotate such a key in each service that holds it.
  `TELNYX_API_KEY` is stored by message-manager (SMS) and, separately, by
  number-manager (phone numbers, below): rotate it in both.
- **Before `update all` an existing install needs the master keys** in `.env`
  and in `docker-compose.yml` (the steps above). Without them `update all`
  stops (code 20, stage `keys-preflight`) before it changes any image; add
  them and run `update all` again.
- **Back up `.env`.** A lost master key makes every key stored under it
  unreadable; the key step then reports it. Roll back to an older
  image only together with `.env`: the older image reads its keys from the
  environment again, so keep `.env` and the database in step.
- **A key that cannot be used as stored** (unreadable after a master key
  change, or only one key of the AWS pair stored) is never overwritten. The
  command prints the line that replaces it (`update keys` exits 20, `update all`
  goes on). A stack on an old image without stored configs skips the step
  with a warning; update the image and run `update keys`.
- `voipbin start` and `update images` on a pinned install do not store keys; use
  `update keys` after editing `.env`. An install without `versions.lock` (the
  unpinned `update all` image path) tries after the restart, with no
  pre-flight and no exit code: it only prints a warning when storing fails.
- `sudo ./voipbin status` shows each key as `set` (stored in the database),
  `pending` (in `.env`, not stored yet), `incomplete` (only one key of the AWS
  pair is in `.env`) or `empty`. The AWS row is `set` when the pair is stored
  in tts-manager or in transcribe-manager. `OPENAI_API_KEY`, `GOOGLE_API_KEY` and
  `ELEVENLABS_API_KEY` are `set` only when every service that holds them has
  the key stored (ai-manager or tts-manager, and pipecat-manager); with the key
  in `.env` and one copy missing the row is `pending`, and with only one copy
  stored and `.env` empty it is `empty`. When the database cannot be asked
  (stack down), the row falls back to what `.env` has. Two rows show the phone
  numbers of number-manager: `TELNYX_CONNECTION_ID (numbers)` is `set` when the
  Telnyx provider has a stored secret, `pending` when `TELNYX_API_KEY` and
  `TELNYX_CONNECTION_ID` are in `.env` and not stored yet, `incomplete` with a
  connection id and no token; `TWILIO_SID + TWILIO_API_KEY` is `set` when Twilio
  is stored and `incomplete` when only `.env` has it (see below). A token
  without a connection id shows `empty` on the numbers row (it is the SMS-only
  setup). With the stack down the Telnyx row shows what `.env` has, which is not
  a check of the database, and the Twilio row shows `empty` (nothing of it is
  ever stored from `.env`).

#### Phone numbers (number-manager)

number-manager keeps the account it buys, searches, releases and updates phone
numbers with in the database too: the `telnyx` row of its providers holds an
encrypted secret (the Telnyx API key) and the non-secret `connection_id` and
optional `profile_id`. The secret is encrypted with `NUMBER_SECRET_ENCRYPTION_KEYS`
(generated by `init.sh`, see above). The service no longer reads `TELNYX_*` or
`TWILIO_*` from its environment. `sudo ./voipbin install`, `update all` and
`update keys` copy the Telnyx account of `.env` into that row:

| `.env` variable | Stored as |
|---|---|
| `TELNYX_API_KEY` | the secret of the `telnyx` provider |
| `TELNYX_CONNECTION_ID` | `connection_id` (required for a stored secret) |
| `TELNYX_PROFILE_ID` | `profile_id` (optional) |

- It only fills a provider that has no stored secret yet. A provider with a
  stored secret is never touched (also not when you disabled it). When the row
  already holds a different connection id than `.env`, the installer leaves it
  alone and prints the commands, so a token is never paired with another
  account's connection.
- The API key goes in on standard input only. The connection and profile ids are
  not secret and are passed as arguments of `number-control provider update`.
- `update all` stores before the containers are recreated, so number purchase,
  search and release have no gap. The unpinned `update` path (no
  `versions.lock`) stores after the restart and only warns when it fails.
- **Rotate** with
  `docker compose exec -T number-manager /app/bin/number-control provider secret set --name telnyx --actor-id <uuid>`
  (value on standard input) or the admin API; a change in `.env` alone does not
  reach the stored key. `provider secret delete` leaves the provider without a
  secret and does **not** go back to the environment; a value still in `.env`
  is stored again by the next `update all` or `update keys`.
- **A Telnyx key without `TELNYX_CONNECTION_ID`** cannot be stored (the service
  refuses a secret without it), so number search, release and update cannot use
  Telnyx. If you use Telnyx for SMS only, ignore the note the installer prints
  for it; otherwise put the connection id of your Telnyx account in `.env` and
  run `sudo ./voipbin update keys`.
- **Twilio is not copied from `.env`.** The service needs the account SID, a
  trunk SID and the account auth token (an API key SID starting with `SK` is not
  supported). Enter them with `number-control provider update --name twilio
  --actor-id <uuid> --config sid=<account SID> --config trunk_sid=<trunk SID>`
  and then `provider secret set --name twilio --actor-id <uuid>` (token on
  standard input); Twilio stays disabled until you enable it with the admin API.
  The previously pinned number-manager image could not use Twilio, so no
  existing Twilio setup is lost.
- Only non-secret values reach a command line. The API key never does.
- On a fresh install the number-manager log can show "No provider is usable for a
  number purchase" once at its start: the installer stores the account right
  after the containers start. The providers are read from the database on use,
  so the warning goes away at the next start and nothing has to be restarted.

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
| 17 | Verification: containers are starting, unhealthy or restarting (names are printed; the API ping is still attempted) |
| 18 | Verification: containers are healthy but the api-manager `/ping` failed |
| 19 | Verification: problem containers and a failed api-manager `/ping` |
| 20 | Provider keys could not be stored: the master key is missing for a service that has a key in `.env` (`stage=keys-preflight`, before any image changed), or storing failed (`stage=keys`, before `up -d`; running containers untouched). `update keys` also exits 20 when a service runs an old image without stored configs (its keys are skipped), or a key needs your attention |
| 21 | Komodo is not available (installs set up with Komodo only): the check before the backup (`stage=komodo-preflight`; no backup was taken and no image pulled yet), the pull, `up` or the later convergence could not reach it. The message names the part that failed; see the Komodo section. A certificate value that cannot be synced in that first check ends the run with its own code (2 rejected value, 1 other failure) |
| 64 | Unknown `update` subcommand |
| 130 | Interrupted by the user |

`update scripts` (including `--check`) also exits 11 on a failed script update,
and `update all` stops with 11 instead of continuing to the image update. `update all`
(only; not `update scripts` or `update images` on their own) ends with a
`UPDATE_RESULT rc=<n> stage=<name> ...` line that summarizes the outcome.

**17 is expected with these images.** Two things cause it, and both are
normal:

- The container healthchecks of many services call `wget`, which the minimal
  service images do not contain, so those containers report `unhealthy` even
  though they are running. This happens on every install, with or without
  provider API keys.
- Services that need external provider credentials keep restarting until the
  keys are set.

So an `update all` normally ends with 17 and a successful ping. In that case
the CLI still prints "Upgrade verification FAILED" with rollback options; do not
follow them just because of a 17 whose cause is one of the two above. Confirm
with `sudo ./voipbin doctor` and `sudo ./voipbin status`. To tell a missing
healthcheck binary from a real fault, inspect a listed container:
`docker inspect --format '{{.State.Status}} {{.RestartCount}} {{with .State.Health}}{{range .Log}}{{println .Output}}{{end}}{{end}}' <container>`
and read its recent logs with `docker compose logs --tail 50 <service>`.
A container that stays `running` with an unchanged restart count, whose health
output says `executable file not found` and whose logs show no migration or
database errors, is failing only its healthcheck. A container that is
restarting, or whose logs show migration or database errors, is a real
problem. A missing `wget` says nothing about whether the service itself
works. `doctor` also reports these containers as failed and suggests a
restart, which does not fix a missing `wget`. Run the inspect command twice,
a minute apart, and compare the restart count. Codes 18 and 19 mean the API itself is down and are never normal.
Services without a key can also delay the start, so `update all` may take
longer to settle on such installs.

#### Data services on loopback and the Redis password

This version publishes MySQL, Redis and RabbitMQ on `127.0.0.1` only, binds the RTPEngine
control sockets to `127.0.0.1`, and starts Redis with a password (`REDIS_PASSWORD`, read by
every service that uses Redis). `docker-compose.yml` is yours and is not rewritten, so an install
made before this change keeps listening on every interface and keeps an open Redis until you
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
image ignores it, so do step 3 together with `update all`, not before it. A password in `.env` with a
compose file that does not use it is harmless.

After `sudo ./voipbin restore` of a backup taken before this change the restored `.env` has no
`REDIS_PASSWORD` and `restore` says so: the previous `.env` is kept as `.env.pre-restore`, copy its
`REDIS_PASSWORD` line back. Redis starts without a password until you do.

An install deployed through Komodo keeps this value as a Komodo Variable instead of in `.env`. Add the
Variable `VOIPBIN__REDIS_PASSWORD` (mark it secret, a random value of 64 hex characters) in the Komodo
UI, do step 3, run `sudo ./voipbin komodo setup` so the stack environment lists it, then `sudo ./voipbin start`.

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

### Day-to-Day Operations: the `voipbin` CLI

Once installed, `sudo ./voipbin` is the interactive command center for
day-to-day operations: status, logs, restart, debug shells (`ast`, `kam`,
`db`, `api`), backup/restore, and version pinning/rollback (see
[The Interactive CLI](#the-interactive-cli)). It wraps the same
`scripts/*.sh` entry points used above.

```bash
sudo ./voipbin
```

This launches the **interactive CLI**. From there:

```
voipbin> status
voipbin> logs -f api-manager
```

Or run commands directly:

```bash
sudo ./voipbin status
sudo ./voipbin restart api-manager
```

**Note:** `sudo ./voipbin install` (above), or `sudo ./voipbin init` /
`sudo ./voipbin start` (the CLI wraps `scripts/init.sh` / `scripts/start.sh`
and passes their exit codes through), run the whole flow as root and hand
the generated files back to the invoking user. The unprivileged 4-command
flow above keeps root to `setup-host.sh` only.

The `start` command (either path) handles **everything** after initialization:

1. Generates `.env` with auto-detected network settings
2. Creates SSL certificates (browser-trusted if mkcert installed)
3. Starts infrastructure (MySQL, Redis, RabbitMQ, CoreDNS)
4. Runs database migrations
5. Configures DNS resolution for `*.voipbin.test`
6. Sets up VoIP network interfaces
7. Starts all services
8. Creates test account and extensions (opt-in, off by default — see below)

### What Gets Created

Test account seeding only runs when `VOIPBIN_SANDBOX_DEV_SEED=true` is set (off by
default). When enabled, `start` creates:

| Resource | Value |
|----------|-------|
| **Admin Account** | `admin@localhost` / `admin@localhost` |
| **Extension 1000** | Password: `pass1000` |
| **Extension 2000** | Password: `pass2000` |
| **Extension 3000** | Password: `pass3000` |
| **Initial Balance** | $100,000.00 |

### Interactive Shell Features

The CLI provides a powerful interactive environment:

- **Tab Completion** — Auto-complete commands and service names
- **Command History** — Use arrow keys to navigate previous commands
- **Context Modes** — Enter `ast`, `kam`, `db`, or `api` for specialized shells

```
voipbin> ast                        # Enter Asterisk context
voipbin(asterisk)> pjsip show endpoints
voipbin(asterisk)> exit             # Return to main shell

voipbin> api                        # Enter API context
voipbin(api)> login admin@localhost
voipbin(api)> get /v1.0/extensions
```

---

## Komodo (deployment control plane)

A new install made with `sudo ./voipbin install` deploys through [Komodo](https://komo.do). There is no switch to leave it out. Komodo runs next to the main stack, and every `voipbin` command that starts, stops, restarts, pulls or removes containers goes through it.

**What runs**

- Komodo core and its MongoDB, as the separate compose project `komodo` (`komodo/docker-compose.yml`). Core listens on `127.0.0.1:9120` only, self-registration is disabled and new users are not enabled.
- The Komodo agent (periphery) as the host systemd service `periphery` (`/usr/local/bin/periphery`), started on boot with `Restart=on-failure`. It connects out to core on the loopback address and its terminals are disabled. In this connection direction it opens no listening socket of its own (check with `sudo ss -ltnp | grep periphery`).
- Versions are pinned in `komodo/versions.env` (the agent binary by sha256, the images by digest). They are not part of `versions.lock`; to change a pin, edit that one file and run `sudo ./voipbin komodo setup`.
- Supported hosts: x86_64 with systemd (the agent binary is x86_64 only).

**What it does for you**

- The container variables of the main stack (49 of them, including the keys, passwords and certificates that `init.sh` generates) are stored as Komodo Variables, and the stack reads them from `.env.komodo`. `.env` keeps only the host-side values (for example the ones the host scripts read) and the empty ones.
- Writes that used to edit `.env` in place (IP changes, certificate renewal with `install-certs.sh`, `setup-dns.sh --regenerate`) now update the Komodo Variable first and then the copy `.env.komodo`. A Variable is limited to 10,000 characters; a longer certificate chain is refused before anything is written.
- `sudo ./voipbin doctor` fails when Komodo (core, database, authentication, agent, stack) is not healthy, like it does for the database, Redis and RabbitMQ; `sudo ./voipbin status` shows the same parts as a status list, and the check after `update all` counts a failed Komodo as a failed verification. `sudo ./voipbin komodo health` prints a one-line summary of the core, database, authentication, agent and stack state.
- `sudo ./voipbin env check` compares `.env` (and `.env.komodo`) with `.env.template` and lists the names of keys that are missing, unknown, empty or overridden, then a `VOIPBIN_ENV:` summary line. It only reports: it never prints a value and changes nothing. Exit code 0 means nothing to fix, 30 warnings or errors, 2 a file cannot be read.
- `sudo ./voipbin backup` also saves the Komodo database (`komodo-mongo.archive.gz`), `.env.komodo` and the API key file; `sudo ./voipbin restore` puts them back before it restores the rest. A backup taken with Komodo can only be restored on an install that runs under Komodo, and the other way round.

**Security notes**

- The Komodo database and `.env.komodo` hold the same secrets as `.env`, in plain text, and the Komodo admin account can run anything on this host as root. Treat the admin password (`komodo/admin-password`), the API key file (`komodo/cli-key`), `komodo/.env`, `.env.komodo` and the backups like `.env`: they are mode 600; the install files belong to the user who owns the install directory and the backups to the user who ran `voipbin backup` (root with `sudo`). The Komodo database also keeps the earlier values of changed Variables in its update history, so a backup holds old secrets too.
- Open the Komodo UI through an SSH tunnel (`ssh -L 9120:127.0.0.1:9120 <host>`, then `http://127.0.0.1:9120`); do not publish port 9120.
- The Komodo UI can redeploy the stack. Use it to apply a changed value; a hook installed at `/usr/local/lib/voipbin/komodo-hook.sh` refuses a UI deploy while a `voipbin` command is running, so it cannot overlap one. A value you change in a Komodo Variable is kept; it reaches the containers on the next `sudo ./voipbin start` or restart.

**If Komodo is down**

Every command that needs it stops with exit code 21 and tells you what failed. Repair with `sudo ./voipbin komodo setup` (safe to repeat; it needs the network only when the agent binary or an image is missing). If you cannot wait, run the commands yourself with both environment files, for example:

```bash
export COMPOSE_ENV_FILES=.env,.env.komodo
docker compose stop            # or: docker compose up -d
docker compose -p komodo -f komodo/docker-compose.yml --env-file komodo/versions.env --env-file komodo/.env up -d
sudo systemctl restart periphery
```

If the Komodo database was lost, remove `komodo/.adopted` and run `sudo ./voipbin komodo setup`: it rebuilds the Variables from `.env.komodo`.

**Existing installs are not migrated.** An install made before this change, or one set up with `init.sh` and `start.sh` only, keeps running the host `docker compose` directly; `update all` does not add Komodo. `komodo setup` refuses to run (exit code 2) on a host that already has the stack's containers, its database volume or the install marker and no Komodo files, or when docker cannot be queried. `doctor` shows a warning line for an install without Komodo.

**Removing it.** `sudo ./voipbin clean --purge` also removes `.env.komodo`, the Komodo variables (they are in the Komodo database), the periphery service and its files, the hook, and the Komodo containers and data. Without `--volumes` the main database volume stays, but its passwords are gone with the Variables, so keep a backup first.

## Migrating from voipbin/sandbox

If you have an existing `voipbin/sandbox` checkout that is already running
(a live install with real data: customers, extensions, call history), do
**not** just clone this repo and re-run `init.sh` in the new location. That
will generate a brand-new `.env` with fresh random credentials and, unless
you take the steps below, a different Docker Compose project name, which
changes the derived volume and network names Docker uses to find your
existing data.

### Why the project name matters

`scripts/common.sh`'s `derive_compose_project_name()` (shared by
`setup-host.sh`, `start.sh`, `doctor.sh`, and `setup-voip-network.sh`) picks
the Compose project name in this order:

1. the `COMPOSE_PROJECT_NAME` **shell environment variable**, if exported
2. otherwise, the checkout directory's basename (lowercased, sanitized)

This mirrors `docker compose`'s own resolution order, which also honors an
exported `COMPOSE_PROJECT_NAME` shell variable. **Neither of these reads
`COMPOSE_PROJECT_NAME` out of `.env`**, only an actual shell export
affects them. A checkout at `voipbin/sandbox/` implicitly used the project
name `sandbox`; Docker volumes (`sandbox_db_data`, etc.) and networks
(`sandbox_default`) are named from it. A fresh checkout at
`voipbin/install/` would default to the project name `install`
instead, and every script would look for (or create) `install_*`
volumes and networks, leaving your `sandbox_*` volumes untouched and
seemingly "gone," even though the data is still on disk.

**Fix: export `COMPOSE_PROJECT_NAME=sandbox` in your shell** (not just in
`.env`, since these scripts do not read it from there) before running anything
in the new checkout:

```bash
export COMPOSE_PROJECT_NAME=sandbox
```

Put this in your shell profile or re-export it in every session you run
`scripts/*.sh` or `docker compose` from, until you deliberately decide to
rename the project (which would require a one-time volume/network migration
of its own).

### Steps

1. **Clone the new repo** alongside (not on top of) your old checkout:

   ```bash
   git clone https://github.com/voipbin/voipbin.git
   ```

2. **Copy your existing state into `voipbin/install/` before running
   any script:**

   ```bash
   cp /path/to/old/sandbox/.env voipbin/install/.env
   cp -r /path/to/old/sandbox/certs voipbin/install/certs
   # If present in the old checkout:
   cp /path/to/old/sandbox/config/dummy-gcp-credentials.json voipbin/install/config/ 2>/dev/null || true
   cp /path/to/old/sandbox/.test_data_initialized voipbin/install/ 2>/dev/null || true
   ```

3. **Export `COMPOSE_PROJECT_NAME=sandbox`** in the shell you'll run the
   scripts from (see above).

4. **Do NOT run `./scripts/init.sh --yes`** on the copied `.env`. Reading
   `init.sh`'s `check_existing_env_compat()`: when the requested mode/domain
   match what's already in `.env`, `--yes` silently overwrites it, including
   regenerating `JWT_KEY`, `MYSQL_ROOT_PASSWORD`, `RABBITMQ_DEFAULT_PASS`,
   `DATABASE_ASTERISK_PASSWORD`, and `POSTGRES_PASSWORD` with brand-new
   random values (`AMI_PASSWORD` is the one exception since VOIP-1329 — it's
   always the fixed `asterisk`, never regenerated; an existing valid
   value of each of the nine encryption keys (`MCP_SECRET_ENCRYPTION_KEYS`,
   `ENGINE_BASE_KEY_ENCRYPTION_KEYS`, `AI_CONFIG_ENCRYPTION_KEYS`,
   `EMAIL_CONFIG_ENCRYPTION_KEYS`, `TTS_CONFIG_ENCRYPTION_KEYS`,
   `TRANSCRIBE_CONFIG_ENCRYPTION_KEYS`, `MESSAGE_CONFIG_ENCRYPTION_KEYS`,
   `NUMBER_SECRET_ENCRYPTION_KEYS`, `PIPECAT_CONFIG_ENCRYPTION_KEYS`) is also kept).
   Those new values will
   not match the credentials already baked into your existing database and
   RabbitMQ Docker volumes, so your services will fail to authenticate
   against your own (otherwise intact) data. There is no dedicated flag to
   skip credential rotation while still touching `.env`, so the correct
   move is to skip `init.sh` entirely once `.env` has been copied over.

5. **Skip straight to host setup, start, and verify:**

   ```bash
   sudo ./scripts/setup-host.sh
   ./scripts/start.sh
   ./scripts/check-install.sh
   ```

   `setup-host.sh` and `start.sh` are idempotent and probe existing state
   (mkcert CA, DNS, the Docker network, VoIP interfaces), so they will not
   duplicate work already done by your old checkout, as long as
   `COMPOSE_PROJECT_NAME` resolves to the same value (`sandbox`) it always
   did.

6. Run `./scripts/doctor.sh` if anything looks off (it is read-only and
   diagnoses install state at any stage, printing the exact recovery
   command for each failure).

Once you've confirmed the migrated checkout is healthy, you can retire the
old `voipbin/sandbox` directory (after your own backup of `.env`, `certs/`,
and volumes, per your own risk tolerance).

---

## Install Modes

VoIPBin installs in one of two modes, chosen at init time and recorded
in `.env` as `DOMAIN_MODE`:

| | Internal mode (default) | External mode |
|---|---|---|
| Base domain | `voipbin.test` (IANA reserved TLD, RFC 2606) | Your real domain (e.g. `example.com`) |
| DNS | Automatic. CoreDNS container plus `/etc/resolv.conf` forwarding | Operator-managed A records at your DNS provider |
| TLS | Automatic. mkcert (browser-trusted) or self-signed | Bring your own certificate (Let's Encrypt recipe below) |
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

### Unprivileged install flow (both modes)

Besides the classic `sudo ./voipbin` flow, the install supports a
4-command unprivileged flow with exactly one sudo command, designed so an
AI agent (or a human without standing root) can drive the install:

```bash
./scripts/init.sh --yes          # 1. Generate .env, certificates, docker-compose.yml (unprivileged)
sudo ./scripts/setup-host.sh     # 2. The single sudo command (host mutations)
./scripts/start.sh               # 3. Start all services (unprivileged)
./scripts/check-install.sh       # 4. Self-verify the install (unprivileged)
```

Every entry-point script ends with a machine-parseable result line
(`VOIPBIN_INIT:`, `VOIPBIN_SETUP_HOST:`, `VOIPBIN_START:`,
`VOIPBIN_CHECK:`, `VOIPBIN_CERTS:`, `VOIPBIN_DOCTOR:`). The full contract
is documented in [CLAUDE.md](CLAUDE.md).

If any step fails, `./scripts/doctor.sh` is the recovery entry point: a
read-only diagnostic that works at any stage (before init, mid-install,
or against a running stack) and prints a `FIX <name>: <command>` line
with the exact remedy for every failure it finds.

---

## External Mode (Real Domain)

External mode runs the install under a real domain with a real certificate.
The install never touches DNS or the trust store in this mode; you own both.

### Prerequisites

- **A directly-routable host.** The install binds two distinct IP addresses
  on the same subnet: `HOST_EXTERNAL_IP` (web/API) and
  `KAMAILIO_EXTERNAL_IP` (SIP signaling, a macvlan secondary address), plus
  `RTPENGINE_EXTERNAL_IP` for media. The deployment environment must route
  all of them. Supported targets: on-prem servers, corporate LANs with
  internal DNS, cloud environments with multiple routable IPs.
- **Known limitation:** single-public-IP NAT environments (a typical cloud
  VM) are not supported this cycle. Kamailio runs with host networking and
  binds its dedicated address directly, so there is no port mapping to
  remap behind a NAT. This is tracked as a follow-up.
- **A real domain** you control at a DNS provider.
- **A certificate** covering the required names (a wildcard is the easy
  path; see the recipe below).

### Step 1: Create DNS records

Create these records at your DNS provider (replace `example.com` with your
domain, and the targets with your actual IPs):

| Record | Type | Target | Purpose |
|---|---|---|---|
| `api.example.com` | A | Host IP | REST API + WebSocket (:8443) |
| `admin.example.com` | A | Host IP | Admin Console (:3003) |
| `meet.example.com` | A | Host IP | Meet (:3004) |
| `talk.example.com` | A | Host IP | Talk (:3005) |
| `sip.example.com` | A | Kamailio external IP | SIP signaling / WSS (:5060/:5061/:443) |
| `sip-service.example.com` | A | Kamailio external IP | SIP surface |
| `conference.example.com` | A | Kamailio external IP | SIP surface |
| `trunk.example.com` | A | Kamailio external IP | SIP trunking |
| `pstn.example.com` | A | Kamailio external IP | PSTN gateway |
| `reg.example.com` | A | Kamailio external IP | Apex reg name. Passed to the web clients as `REGISTRAR_DOMAIN` and **not** covered by the wildcard below |
| `*.reg.example.com` | A | Kamailio external IP | Per-customer SIP realm resolution (devices resolving the realm domain directly) and Talk WSS (:443) |

TTL guidance: a short TTL (300s or less) while setting up makes mistakes
cheap to fix; raise it once `check-install.sh` passes.

Remember that Host IP and Kamailio IP are **two different addresses**. The
`voipbin dns` CLI subcommands print this exact table with your configured
domain and IPs substituted.

> **Warning: the web UIs are plain HTTP.** The `admin`/`meet`/`talk` UIs
> are served over cleartext HTTP on ports 3003 to 3005 in both modes. On a
> routable domain this means login credentials and JWTs travel in the
> clear. Front them with a TLS-terminating reverse proxy (nginx, Caddy,
> Traefik) or restrict those ports to trusted networks — or use
> `--web-reverse-proxy` below, which sets up exactly that with the install's
> own certificate and no port suffixes at all.

### Step 2: Obtain a certificate (Let's Encrypt recipe)

VoIPBin installs whatever certificate you bring (`--tls byo`). The
certificate must cover `api.`, `sip.`, `sip-service.`, `conference.`,
`trunk.`, and `reg.` of your domain; a wildcard covers all six.
`*.reg.example.com` is also needed by the Talk web softphone (it connects
to `<customer-id>.reg.example.com`; `install-certs.sh` only warns when it
is missing) and recommended for SIP devices that resolve the realm domain
directly.

A wildcard requires the DNS-01 challenge (HTTP-01 cannot issue wildcards):

```bash
certbot certonly --preferred-challenges dns --manual \
  -d example.com -d '*.example.com' -d '*.reg.example.com'
```

DNS-provider certbot plugins (for example `certbot-dns-cloudflare` and
friends) make this non-interactive; the `--manual` form asks you to create
TXT records by hand.

### Step 3: Initialize (unprivileged)

```bash
./scripts/init.sh --mode external --domain example.com --tls byo \
  --cert /etc/letsencrypt/live/example.com/fullchain.pem \
  --key  /etc/letsencrypt/live/example.com/privkey.pem \
  --yes
```

The certificate is validated (key match, SAN coverage, expiry) before
`.env` is written; a bad certificate aborts cleanly. In external mode init
generates no Corefile and no self-signed certificates.

### Step 4: Host setup (the single sudo command)

```bash
sudo ./scripts/setup-host.sh
```

In external mode this only ensures the compose docker network exists
(fresh hosts have none until the first `docker compose up`) and creates
the VoIP network interfaces (internal veth pairs + external macvlan, see
"Internal Interfaces" in `install/CLAUDE.md`). mkcert and DNS steps are
skipped; TLS and DNS are operator-managed.

### Step 5: Start and verify (unprivileged)

```bash
./scripts/start.sh
./scripts/check-install.sh
```

`check-install.sh` verifies service counts, the TLS chain (strictly
without `-k`), DNS resolution against the system resolver, API liveness,
realm configuration, and that resolv.conf was left untouched. It prints
one `CHECK` line per check and a final `VOIPBIN_CHECK:` result line, and
exits 0 only when everything passes.

### Certificate renewal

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

### Web reverse proxy (port-less URLs, VOIP-1325)

By default, external mode's `api`/`admin`/`meet`/`talk` are reached at
`https://api.example.com:8443`, `http://admin.example.com:3003`, and so
on — the individual published host ports from the table in
[DNS Resolution](CLAUDE.md#dns-resolution). That is fine behind an
operator-owned proxy, but the wrong shape when the install is meant to be
the origin customers hit directly with a clean, port-less URL and TLS
everywhere (including `admin`/`meet`/`talk`, closing the plain-HTTP warning
above).

`init.sh --web-reverse-proxy` runs a Caddy container in front of the
stack, terminating TLS with the same BYO certificate and routing by Host
header to the right internal service — so `https://admin.example.com`
(no `:3003`) just works:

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
  otherwise — internal mode's mkcert/self-signed certificates only ever
  cover the individual port-suffixed URLs this flag exists to replace.
- **Certificate must additionally cover `admin`/`meet`/`talk`.** The
  Step 2 wildcard recipe already satisfies this (`*.example.com` covers
  every subdomain); a non-wildcard certificate needs those three names
  added explicitly, or `install-certs.sh` refuses it with the missing
  names listed.
- **DNS is unaffected.** `admin`/`meet`/`talk` still resolve to the host
  IP exactly as in the table in Step 1 — Caddy listens on the standard
  80/443 on that same host, it does not introduce a new address.
- Enabled via `.env`'s `WEB_REVERSE_PROXY=true` and
  `COMPOSE_PROFILES=web-proxy` (both written by `init.sh`, same pattern as
  internal mode's `internal-dns` profile for CoreDNS). The Caddyfile is
  generated by `setup-host.sh` at `config/caddy/Caddyfile` and is
  regenerated only when `setup-host.sh` reruns (it depends on
  `BASE_DOMAIN`, not on any IP, so it never needs an IP-change refresh the
  way the CoreDNS Corefile does).
- `sip`/`pstn`/other SIP-surface domains are untouched — Caddy only ever
  proxies the four web-facing names.
- **`admin`/`meet`/`talk`'s published `:3003`/`:3004`/`:3005` become
  loopback-only** (`SQUARE_BIND_ADDR=127.0.0.1` in `.env`, set by `init.sh`).
  Caddy's own `80`/`443` publish is the only externally-reachable path to
  them once the flag is active — this is intentional (it closes the
  cleartext-credential exposure the plain-HTTP warning above describes),
  but it means `http://admin.example.com:3003` stops working from
  anywhere except the host itself.
- **`API_URL`/`WEBSOCKET_URL`/the email-verification base URL in `.env`
  drop the `:8443` suffix.** Without this, the admin/meet/talk pages would
  load port-less while every request they issue still targeted `:8443` —
  defeating the point of the flag. `EMAIL_VERIFY_BASE_URL` follows the
  same rule.
- **A later `init.sh` re-run must restate `--web-reverse-proxy`.**
  `init.sh` refuses to rewrite `.env` (same-mode `--yes` overwrite or
  `--force-reinit`) without it, since silently dropping it would disable
  Caddy on the next `start.sh` with no error at any step. There is
  currently no `--no-web-reverse-proxy` to turn it back off on an existing
  install; do that by hand-editing `WEB_REVERSE_PROXY=false` and
  `COMPOSE_PROFILES=` in `.env`, or via `clean.sh --volumes --purge` and a
  fresh init (destroys the database).

### Changing mode or domain later

The base domain is baked into database state (extension SIP realms are
`{customer_id}.reg.<domain>`), so `init.sh` refuses a mode or domain
switch on an existing install. Two supported escape hatches:

1. **Full reset** (demo installs): `./scripts/clean.sh --volumes --purge`
   then re-run init. Always use the combined form; `--purge` alone keeps
   the database volume with the old-domain realms, which is the worst
   state.
2. **`init.sh --force-reinit`**: rewrites `.env`, certificates and (in
   internal mode) the Corefile for the new domain without touching the
   database, then prints the exact follow-up needed for live state: delete
   and recreate extensions via the API (or `setup_test_customer.sh` for
   the test customer) and recreate the `registrar-manager`, `api-manager`,
   `hook-manager`, `customer-manager` and `square-*` containers. Without
   an explicit `--mode`, `--force-reinit` is refused when it would silently
   target a different mode or domain than the existing install. Switching
   from internal to external additionally requires a clean host first
   (stack down under the old `.env`, then
   `sudo ./scripts/setup-dns.sh --uninstall`); the flag refuses and prints
   the exact commands while any internal-mode host state remains.

### Hosting-provider routed IPs

By default `init.sh` derives `KAMAILIO_EXTERNAL_IP`/`RTPENGINE_EXTERNAL_IP`
as `HOST_EXTERNAL_IP` + a fixed offset, on the assumption that nearby
addresses in the host's own subnet are free for you to use (true on a home
LAN or a cloud VM with a private subnet you control). **This does not hold
on most dedicated-server hosts**, where additional IPs are individually
allocated — often from a different subnet than your primary IP entirely,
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
recalculating these two addresses — they came from the provider's
allocation, not from your host IP, so nothing about a host IP change
should touch them. `setup-voip-network.sh` also skips its normal `ip addr
add` for pinned IPs, on the assumption the routing below is already wired
by the time you run it (order matters: wire the network first, then
`setup-host.sh`/`start.sh`).

**What "wired" means is provider-specific** — this project cannot automate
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
   assigned to that specific IP** — not `/32`, and not your primary
   interface's gateway. These frequently differ per IP even when the IPs
   look unrelated to your primary subnet.
4. Since each pinned IP's gateway differs, add source-based policy routing
   so return traffic exits via the right gateway:
   `ip rule add from <ip> table <N>` +
   `ip route add default via <its-gateway> dev <its-interface> table <N>`.
5. Make all of the above persistent (survives reboot) via your distro's
   network manager — e.g. systemd-networkd `.netdev`/`.network` units, one
   pair per pinned interface, plus a `[RoutingPolicyRule]` block for step 4.

**Known gap:** `setup-host.sh` also creates the two *internal* interfaces
(`kamailio-int`/`rtpengine-int`, veth pairs enslaved to the Docker bridge —
VOIP-1331, not macvlan; see `install/CLAUDE.md` "Internal Interfaces") via
plain `ip link add` — those are not made persistent by the script either,
on either code path. A reboot removes them, and Kamailio/RTPEngine (both
`network_mode: host`) then fail to bind and crash-loop until you re-run
`sudo ./scripts/setup-host.sh` (idempotent — safe to re-run any time).
Until this is fixed upstream, a systemd oneshot unit that runs
`setup-host.sh` after `docker.service` on every boot is a reasonable
operator-side workaround.

**Also verify your host firewall (if any) explicitly.** This project does
not configure one. Two firewall mistakes are easy to make together with
routed IPs and worth checking for directly: (1) a default-deny `forward`
chain blocks Docker's own container-to-internet NAT unless you explicitly
allow traffic to/from the Docker bridge interfaces (`docker0`, `br-*`) —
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

## Network Exposure and Security

What listens where in a default install (`docker-compose.yml.dist`):

| Port | Service | Bound to | Notes |
|------|---------|----------|-------|
| 3306 | MySQL (`db`) | `127.0.0.1` | `DATA_BIND_ADDRESS` in `.env` changes it |
| 6379 | Redis | `127.0.0.1` | password required (`REDIS_PASSWORD`); `DATA_BIND_ADDRESS` changes it |
| 5672 | RabbitMQ (AMQP) | `127.0.0.1` | `DATA_BIND_ADDRESS` changes it |
| 15672 | RabbitMQ management UI | `127.0.0.1` | always loopback only |
| 22222/udp, 9101 | RTPEngine control (ng protocol, HTTP) | `127.0.0.1` | only Kamailio and the healthcheck on this host use them |
| 8443 | REST API (`api-manager`) | all interfaces | HTTPS, this is the public API endpoint |
| 3003, 3004, 3005 | Admin, Meet and Talk web apps | all interfaces | plain HTTP, see below |
| 5060, 5061, 5066 and the RTP range | Kamailio and RTPEngine media | their own IPs | the SIP and media surface |

**Data services.** Nothing outside the host needs MySQL, Redis or RabbitMQ in a
single-node install, so they are not reachable from the network. Kamailio runs on
the host network and reaches them at `127.0.0.1`. Redis refuses commands without
the password in `REDIS_PASSWORD`, which `init.sh` generates (`.env` only, never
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
[the built-in web reverse proxy](#web-reverse-proxy-port-less-urls-voip-1325) (external mode, TLS
with your certificate on the standard port), and restrict `3003` to `3005` to trusted
addresses with a firewall; or keep them off the public interface entirely and reach them
through a VPN or an SSH tunnel. The API is HTTPS, but limit it to the clients that need it.

**Checking it.** `sudo ./voipbin doctor` has two checks for this: `exposure` warns when
the data ports or the RTPEngine control sockets listen beyond loopback, and `redis-auth`
warns when Redis answers without a password. Both are warnings, they never fail the run.
An install made before this change keeps its old `docker-compose.yml`; see
[Data services on loopback and the Redis password](#data-services-on-loopback-and-the-redis-password).

---

## Connecting a PSTN Carrier

This section takes a finished install to its first phone call over a carrier. The install itself does the preparation; what you add is your carrier trunk, your phone number and the network openings.

### What the install prepares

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
| Outbound config | created when missing, with every ISO 3166 country (251 lower-case codes, no wildcard) in `destination_whitelist`. An empty whitelist is filled the same way. A whitelist that already has entries is kept. |

Run it again and you get the same state. It is a declarative "ensure" command, so running it **also puts back** what you changed on purpose: it raises the admin permission again, fills a whitelist you emptied to block calls, and sets the plan back to `unlimited`. If you blocked outbound calls by emptying the whitelist, do not run it again.

A permission is part of the login token. After the permission changes, sign in again (admin console and API tokens) before you use the provider and route calls below; a token from before the change is answered with `403`.

**Security notes**

- **Calls to every country are allowed.** The whitelist holds all countries so that the first call works without another step. Anyone who holds the admin login (or an API token of it) can place calls to expensive destinations through your carrier account (toll fraud). Narrow the list to the countries you call, as soon as you can:

  ```bash
  curl -sk -X PUT "$API/v1.0/outbound_config" -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" -d '{"destination_whitelist": ["us", "ca", "kr"]}'
  ```

  Use lower-case ISO 3166 alpha-2 codes. An empty list `[]` blocks every PSTN call; block calls that way and do not delete the outbound config, because a deleted one cannot be created again (`prepare-customer` stops with `HTTP 409`). Also set limits and alerts at your carrier.
- **The admin account can see other customers.** Permission 33 includes ProjectSuperAdmin, which skips the customer check. If you create more customers on the same install, the first admin has access to their resources too: there is no tenant isolation between customers on one install.
- Calls placed through a provider are real calls that your carrier bills.
- The installer's start-screen development seed (`VOIPBIN_SANDBOX_DEV_SEED`) is for development only and does not run `prepare-customer`.

### Network, ports and DNS

PSTN carriers connect to the Kamailio address (`KAMAILIO_EXTERNAL_IP` in `.env`, shown by `sudo ./voipbin dns`); the media goes through the RTPEngine address (`RTPENGINE_EXTERNAL_IP`). Open these on the firewall in front of the host and forward them to those addresses:

| Port | Protocol | Address | Used for |
|---|---|---|---|
| 5060 | UDP and TCP | Kamailio | SIP signaling with the carrier (the provider side of the install sends over UDP) |
| 20000-30000 | UDP | RTPEngine | RTP media (the range is `RTPENGINE_PORT_MIN` and `RTPENGINE_PORT_MAX`) |

Kamailio also listens on 5061/tcp (TLS), 80 and 443 of the same address; the PSTN procedure in this section does not use them. This install connects carriers over plain SIP on UDP.

Carriers send calls for your numbers to the name `pstn.<BASE_DOMAIN>` (`pstn.voipbin.test` in the default internal mode), so that name must resolve to the Kamailio address from the carrier's side: in external mode it is the `pstn.<domain>` A record of [Step 1](#step-1-create-dns-records); in internal mode the install's own DNS answers it, which a carrier on the internet cannot reach, so use an external-mode install for real PSTN traffic.

Kamailio accepts an incoming PSTN call only from addresses in `PSTN_WHITELIST_IPS` (a comma-separated list in `.env`). The default is the host's own address, so add the source addresses of your carrier, then recreate Kamailio, because a plain `restart` does not read `.env` again:

```bash
# .env
PSTN_WHITELIST_IPS=203.0.113.10,203.0.113.11
sudo ./voipbin start kamailio
```

Calls from any other address are refused with `403`.

### Connect a trunk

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

An install that was created before this release does not have the gateway setting in its live `docker-compose.yml`; see the Upgrade notes of `CHANGELOG.md`.

**Check the trunk without a customer number.** `POST /v1.0/providercalls` places a call through one chosen provider and skips the source number check:

```bash
curl -sk -X POST "$API/v1.0/providercalls" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"provider_id":"<provider id>","source":{"type":"tel","target":"+<your caller id>"},"destinations":[{"type":"tel","target":"+<test number>"}],"actions":[{"type":"hangup"}]}'
```

**This dials the destination for real and your carrier bills it. Use a test number you own.** The provider diagnosis calls of the admin console that place a real call behave the same way. The call still needs a destination country in the whitelist and a positive plan (the `unlimited` plan passes). A response of `200` means the call was handed to Kamailio; `docker logs voipbin-kamailio` and the carrier's own call log show the rest.

### Your phone number and the first outgoing call

An outgoing call needs a source number that the customer owns. Register the number you already have at your carrier (this records it without buying anything or calling a provider; do not use `POST /v1.0/numbers`, which buys a number and is billed):

```bash
docker exec voipbin-number-mgr /app/bin/number-control number register \
  --customer-id <customer id> --number +<your number in E.164> --call-flow-id <flow id for incoming calls, optional>
```

Then the first call. Give the registered number as the `source` (a call without a `source`, or with a number that is not registered, is refused), and call a number you own, in a country of your whitelist. The call rings the destination and hangs up when it is answered; actions such as `talk` need the optional TTS provider keys, see [Provider keys](#provider-keys):

```bash
curl -sk -X POST "$API/v1.0/calls" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"source":{"type":"tel","target":"+<your registered number>"},"destinations":[{"type":"tel","target":"+<test number>"}],"actions":[{"type":"hangup"}]}'
```

When a call is refused, the response reason tells why (identity verification, destination not in the whitelist, no route, no source number, balance).

### Incoming calls

1. The number is registered (above), with `--call-flow-id` pointing at the flow that answers it (create the flow with `POST /v1.0/flows`). A call to a number that is not registered is answered `404`.
2. The carrier sends the call for your number to `pstn.<BASE_DOMAIN>` (the request URI) from an address in `PSTN_WHITELIST_IPS`.
3. DNS: `pstn.<BASE_DOMAIN>` resolves to the Kamailio address; firewall: 5060 and the RTP range are open (see above).

### Limits

- SIP to the provider is sent over UDP; TCP and TLS to a carrier are not supported.
- Only IP-based carrier authentication is supported. Carriers that require a username and password (digest authentication) cannot be used.
- A single public IP address for all services (a host behind one NAT address) is not supported for PSTN. The Kamailio and RTPEngine addresses are separate addresses on the host, see [External Mode](#external-mode-real-domain).
- Number purchase through a provider (`POST /v1.0/numbers`) is a billed carrier action and is not part of this procedure.

Questions: support@voipbin.net

---

## Web Applications

VoIPBin Install includes three web applications for managing and using the platform.

### Admin Console

**URL:** http://admin.voipbin.test:3003

![Admin Console](docs/images/admin-console.png)

The Admin Console is your central management hub:
- Manage customers, extensions, and agents
- Visual flow builder for IVR and call routing
- Real-time call monitoring and analytics
- Billing and usage tracking

### Talk (Agent Team Messenger)

**URL:** http://talk.voipbin.test:3005

![Talk](docs/images/talk.png)

Talk is a team collaboration platform for agents:
- Real-time messaging and team chat
- Integrated voice calling with WebRTC
- Agent presence and availability status
- Call history and conversation tracking

### Meet (Voice Conferencing)

**URL:** http://meet.voipbin.test:3004

![Meet](docs/images/meet.png)

Meet provides simple voice conferencing:
- Join audio conference rooms via browser
- WebRTC-powered for easy access
- Dial-in via SIP supported

**Default Credentials:** `admin@localhost` / `admin@localhost` (requires opt-in test-account seeding via `VOIPBIN_SANDBOX_DEV_SEED=true`)

---

## Technical Architecture

VoIPBin Install orchestrates a microservices architecture with four core layers:

| Layer | Components | Purpose |
|-------|------------|---------|
| **AI Engine** | Pipecat, AI Manager, Transcribe, TTS | Voice AI agents, real-time STT/TTS, LLM integration |
| **SIP Edge** | Kamailio, RTPEngine | SIP signaling proxy, RTP media relay, NAT traversal |
| **Media Servers** | Asterisk (Call, Registrar, Conference) | Call handling, SIP registration, conferencing |
| **API & Managers** | 32 backend Go services | REST API, call routing, billing, workflows |

### Technology Stack

| Category | Technology |
|----------|------------|
| **AI/LLM** | OpenAI GPT, Pipecat Framework |
| **Speech-to-Text** | Deepgram, AWS Transcribe, Google Speech |
| **Text-to-Speech** | ElevenLabs, Cartesia, AWS Polly |
| SIP Proxy | Kamailio 5.x |
| Media Server | Asterisk 20.x |
| RTP Proxy | RTPEngine |
| Database | MySQL 8.0 |
| Message Queue | RabbitMQ 3.x |
| Cache | Redis |
| Frontend | React (Admin, Talk, Meet) |

### Network Topology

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
                    │  │  │Asterisk │ │Asterisk │ │  32  │ │  │
                    │  │  │  Call   │ │Registrar│ │Mgrs  │ │  │
                    │  │  └─────────┘ └─────────┘ └──────┘ │  │
                    │  └───────────────────────────────────┘  │
                    └─────────────────────────────────────────┘
```

---

## System Requirements

- **OS**: Linux (Ubuntu/Debian tested) or macOS.
- **Docker Engine + Docker Compose v2** (2.24.4+ recommended).
- **Disk space**: `doctor.sh` enforces a hard minimum of 3 GiB free and warns
  under 15 GiB (configurable via `DOCTOR_DISK_MIN_GB`/`DOCTOR_DISK_WARN_GB`).
  Budget more over time for call recordings and DB growth.
- **CPU/RAM**: not automatically checked yet (tracked as a follow-up). The
  full stack is Docker Compose across ~50 containers depending on mode: 32
  of VoIPBin's 33 backend Go microservices (`bin-sentinel-manager` needs a
  Kubernetes API and isn't part of this Compose-based install), the
  SIP/media stack (Kamailio, RTPEngine, 3x Asterisk + their AMI/ARI proxy
  sidecars), supporting infrastructure (MySQL, Redis, RabbitMQ, PostgreSQL,
  ClickHouse, CoreDNS), and 3 frontend apps. A laptop-class multi-core
  machine with a few GB of RAM headroom works for development; a
  single-vCPU/1GB VM will not keep up.
- **Networking (external mode only)**: see the External Mode
  [Prerequisites](#prerequisites) section — a directly-routable host with
  distinct IPs for the host and Kamailio (RTPEngine needs one too; see the
  network diagram earlier in this doc).

---

## Prerequisites

### Ubuntu/Debian

```bash
# Docker & Docker Compose
sudo apt update && sudo apt install -y docker.io docker-compose-v2
sudo usermod -aG docker $USER && newgrp docker

# Docker Compose v2.24.4+ is recommended (developer test overrides use
# `!reset`/`!override` merge tags). Check with: docker compose version

# Database migrations run inside a container (scripts/migrate.sh) -
# no host alembic/mysqlclient installation is needed.

# mkcert (for browser-trusted SSL certificates)
sudo apt install -y mkcert
mkcert -install
```

### macOS

```bash
# Docker Desktop
brew install --cask docker

# Database migrations run inside a container - no host Python deps needed.

# mkcert
brew install mkcert
mkcert -install
```

> **Note:** The `mkcert -install` command adds a local Certificate Authority to your system trust store. This allows locally-generated certificates to be trusted by your browser without security warnings.

---

> **🔒 Security: credentials are generated per-install, not shipped as defaults**
>
> | Service | Credentials |
> |---------|-------------|
> | MySQL | Randomly generated per install, in `.env` (`MYSQL_ROOT_PASSWORD`) |
> | RabbitMQ | Randomly generated per install, in `.env` (`RABBITMQ_DEFAULT_USER` / `RABBITMQ_DEFAULT_PASS`) |
> | Admin Account (opt-in, `VOIPBIN_SANDBOX_DEV_SEED=true`) | `admin@localhost` / `admin@localhost` |
> | Extensions (opt-in, `VOIPBIN_SANDBOX_DEV_SEED=true`) | `1000` / `pass1000`, `2000` / `pass2000`, `3000` / `pass3000` |
> | JWT Secret | Auto-generated in `.env` |
> | Stored-secret encryption keys (ai-manager, email-manager, tts-manager, transcribe-manager, message-manager, number-manager, pipecat-manager) | Randomly generated per install, in `.env` (`MCP_SECRET_ENCRYPTION_KEYS`, `ENGINE_BASE_KEY_ENCRYPTION_KEYS`, `AI_CONFIG_ENCRYPTION_KEYS`, `EMAIL_CONFIG_ENCRYPTION_KEYS`, `TTS_CONFIG_ENCRYPTION_KEYS`, `TRANSCRIBE_CONFIG_ENCRYPTION_KEYS`, `MESSAGE_CONFIG_ENCRYPTION_KEYS`, `NUMBER_SECRET_ENCRYPTION_KEYS`, `PIPECAT_CONFIG_ENCRYPTION_KEYS`). Back up `.env`: a lost key cannot be recovered |
>
> The admin/extension credentials above are a dev/test seed account, off by default. It is only
> created if you explicitly set `VOIPBIN_SANDBOX_DEV_SEED=true` in `.env`. Never set this on an
> install reachable from the public internet.
>
> Before exposing this install beyond localhost, also review: TLS certificate mode (`TLS_MODE`),
> firewall/network exposure of the ports this stack opens, and that `VOIPBIN_SANDBOX_DEV_SEED` is
> unset or `false`.

---

## Networking & DNS

> **Scope: internal mode (default).** This section describes the automatic
> `.voipbin.test` DNS the install manages itself. In external mode DNS is
> operator-managed; see [External Mode (Real Domain)](#external-mode-real-domain).

### Why `.voipbin.test`?

VoIPBin uses the `.voipbin.test` domain (based on IANA reserved `.test` TLD per RFC 2606) instead of `localhost` for several critical reasons:

- **SIP Routing**: Kamailio routes calls based on domain names
- **Multi-tenant Support**: Customer domains like `{customer_id}.reg.voipbin.test`
- **TLS Certificates**: Valid certificates require proper domain names
- **Browser Security**: WebRTC and secure contexts require proper hostnames

### Domain Resolution Map

| Domain | Resolves To | Purpose |
|--------|-------------|---------|
| `api.voipbin.test` | HOST_EXTERNAL_IP | REST API (port 8443) |
| `admin.voipbin.test` | HOST_EXTERNAL_IP | Admin Console (port 3003) |
| `meet.voipbin.test` | HOST_EXTERNAL_IP | Video Conferencing (port 3004) |
| `talk.voipbin.test` | HOST_EXTERNAL_IP | Voice Client (port 3005) |
| `sip.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Proxy (port 5060) |
| `*.reg.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Registration |
| `trunk.voipbin.test` | KAMAILIO_EXTERNAL_IP | SIP Trunking |
| `pstn.voipbin.test` | KAMAILIO_EXTERNAL_IP | PSTN Gateway |

### Automatic DNS Setup

The CLI automatically configures DNS forwarding to CoreDNS:

```bash
# Check DNS status
sudo ./voipbin dns status

# Test domain resolution
sudo ./voipbin dns test

# Regenerate DNS configuration
sudo ./voipbin dns regenerate
```

### Dynamic IP Detection (After Reboot/Network Change)

If your host IP changes (e.g., after reboot, hibernate, or network change), the install automatically detects and regenerates all configurations:

**What gets updated automatically:**
- `.env` file with new `HOST_EXTERNAL_IP`, `KAMAILIO_EXTERNAL_IP`, `RTPENGINE_EXTERNAL_IP`
- CoreDNS configuration (`config/coredns/Corefile`)
- SSL certificates (regenerated with new IP in SAN)
- Base64-encoded certificates in `.env`
- API manager container (restarted to use new certificate)

**Automatic detection happens when running:**
- `sudo ./voipbin start` — Checks IP at startup
- `sudo ./voipbin dns regenerate` — Checks and updates if changed
- `sudo ./voipbin network setup` — Checks and updates if changed

**Manual verification:**
```bash
# Check if IP has changed
sudo ./voipbin network status

# Force regenerate everything
sudo ./voipbin dns regenerate
```

> **Note:** If you see `ERR_CERT_AUTHORITY_INVALID` after an IP change, run `sudo ./voipbin dns regenerate` to regenerate certificates and restart services.

**Linux**: Modifies `/etc/resolv.conf` to use `127.0.0.1` (CoreDNS) as the
primary nameserver, with captured upstream nameservers appended as
fallback lines (VOIP-1285) so a stopped/crashed CoreDNS container degrades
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
file — a known, disclosed limitation, not eliminated by VOIP-1285.
**macOS**: Creates `/etc/resolver/voipbin.test` for selective forwarding

### Manual Host Mapping (Alternative)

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
```

> **Tip:** Find your actual IPs with `sudo ./voipbin network status`

### Connecting SIP Devices on Your LAN

SIP phones and softphones on your network can use the install's DNS:

1. Find your host IP: `sudo ./voipbin network status` (look for `Host IP`)
2. Configure your SIP device's DNS server to point to the host IP
3. Register to: `sip.voipbin.test` or `{customer_id}.reg.voipbin.test`

---

## SSL Certificate Trust

> **Scope: internal mode (default).** This section covers the mkcert and
> self-signed certificates the install generates itself. In external mode
> certificates are bring-your-own via `./scripts/install-certs.sh`; never
> delete `certs/` on a BYO install. See
> [External Mode (Real Domain)](#external-mode-real-domain).

### Browser-Trusted Certificates (Recommended)

If `mkcert` is installed before initialization, all certificates are automatically trusted by your browser:

```bash
# Install mkcert and its CA
sudo apt install mkcert   # Ubuntu/Debian
brew install mkcert       # macOS

mkcert -install

# Verify CA is installed
sudo ./voipbin certs status
```

### Self-Signed Certificate Workaround

If using self-signed certificates, browsers block API requests silently. **You must manually accept the API certificate first**:

1. Open a new browser tab: `https://api.voipbin.test:8443`
2. Click **Advanced** → **Proceed to api.voipbin.test (unsafe)**
3. Now access `http://admin.voipbin.test:3003` — login will work

> **Why?** Browser fetch/XHR requests don't show certificate prompts — they fail silently with `ERR_CERT_AUTHORITY_INVALID`.

### Regenerate Certificates

```bash
# Check current certificate status
sudo ./voipbin certs status

# Trust mkcert CA (if not already trusted)
sudo ./voipbin certs trust

# Regenerate certificates (delete certs/ and reinitialize)
rm -rf certs/
sudo ./voipbin init
```

---

## The Interactive CLI

The `voipbin` CLI is your command center for the entire install. It provides an interactive shell with context-aware commands, tab completion, and history.

```bash
# Launch interactive mode
sudo ./voipbin

# Or run single commands
sudo ./voipbin status
sudo ./voipbin logs -f api-manager
```

### Start Screen and Slash Commands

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

### Command Categories

#### Service Control

| Command | Description |
|---------|-------------|
| `start [service]` | Start all services or a specific service |
| `stop [service] [--all]` | Stop services (keeps infrastructure by default) |
| `restart [service]` | Restart all or specific service. Restarting `asterisk-call` / `asterisk-conference` / `asterisk-registrar` automatically restarts its paired `-proxy` sidecar too (they share a network namespace; restarting the Asterisk container alone would leave the sidecar orphaned — see the VOIP-1237 orphan-hazard comment on that service in `docker-compose.yml.dist`). |
| `status` / `ps` | Display service status with endpoints |
| `logs [-f] <service>` | View service logs (`-f` for follow mode) |

#### Debug Shells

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
voipbin(api)> login admin@localhost
voipbin(api)> get /v1.0/extensions
voipbin(api)> post /v1.0/extensions {"extension": "5000", "password": "secret"}
voipbin(api)> exit
```

#### Extension Management

| Command | Description |
|---------|-------------|
| `ext list` | List all extensions |
| `ext create <ext> <pass> [name]` | Create new extension |
| `ext delete <id>` | Delete extension by ID |

#### Infrastructure Management

| Command | Description |
|---------|-------------|
| `dns status` | Check DNS configuration |
| `dns list` | List all DNS domains and their purposes |
| `dns test` | Test domain resolution |
| `dns setup` | Configure DNS forwarding |
| `dns regenerate` | Regenerate Corefile and restart CoreDNS |
| `network status` | Show network configuration |
| `network setup` | Create VoIP network interfaces |
| `network teardown` | Remove VoIP network interfaces |
| `certs status` | Check SSL certificate status |
| `certs trust` | Install mkcert CA |

#### Sidecar Management Commands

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
| `chat` | Chat room management (list/create/get/delete/participants) |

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

#### Maintenance

| Command | Description |
|---------|-------------|
| `install [options]` | Guided install: host checks, configuration, host setup, start, verification, first admin account (see [Guided Install](#guided-install-sudo-voipbin-install)) |
| `init` | Generate configuration only (.env, certs); `install` runs it for you |
| `version [--json]` | Show pinned image versions (table or JSON) |
| `update [images/scripts/all]` | Update Docker images or scripts (pinned repos: `update all` = full safe upgrade: backup, git pull, migrate, store provider keys, recreate, verify) |
| `update keys [--check]` | Store the provider keys of `.env` that are not stored yet in the services (safe to repeat, never overwrites a stored key) |
| `update --check` | Dry-run to preview updates |
| `backup` | Full data backup (MySQL + recordings + config) into `backups/<ts>/` |
| `restore <ts> --force` | Restore DATA from a backup (DESTRUCTIVE; services must be stopped except db/redis) |
| `rollback [timestamp]` | Roll back image versions from override history (UNPINNED repos only; for data recovery use `restore`) |
| `clean [options]` | Remove containers, data or generated files (asks for `yes`; `--force` when scripted) |
| `config [key] [value]` | View/set CLI configuration |

### Scheduled Jobs (VOIP-1281)

`schedule-manager` (container `voipbin-schedule-mgr`) is the platform's internal
cron: DB-stored schedule rows, dispatched via the same RabbitMQ RPC every other
manager uses, no external CronJob or host crontab anywhere. Three schedules
are seeded by the DB migration:

| Schedule | Cadence | Enabled by default? | What it does |
|----------|---------|----------------------|---------------|
| `number-renew` | daily | yes | Renews phone numbers via number-manager (`/v1/numbers/renew`) |
| `execution-retention` | daily | yes | Prunes the scheduler's own execution audit rows older than 90 days |
| `database-backup` | nightly | **no upstream** — `./scripts/start.sh` enables it | `mariadb-dump-only` + gzip of `bin_manager`/`asterisk`, written to `backups/scheduled-db/` on the host (retains the newest 7) |

`database-backup` ships disabled in the upstream seed migration.
`start.sh` enables it on every run (idempotent — a no-op once already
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
do not share retention or layout. `voipbin backup` (above) is a full,
manually-triggered snapshot — MySQL + call recordings + `.env`/certs/
`versions.lock` + a `manifest.json` — meant for disaster recovery and upgrades.
The scheduler's `database-backup` is a narrower, automatic
`mariadb-dump-only` backup that runs unattended every night as a safety net
between manual backups. They land in different subdirectories of `backups/` (`<ts>/` for the
manual CLI backup, `scheduled-db/` for the scheduler) precisely so neither
one's retention pruning touches the other.

`./scripts/check-install.sh` includes a `scheduler` check confirming
schedule-manager is running and all three schedules above are enabled — see
"Troubleshooting" if it fails.

#### Host-side gaps (operator runbook, out of scope for install automation)

Two maintenance tasks structurally cannot move inside the platform and stay
manual/operator-owned:

- **Offsite copy of backups.** Neither `voipbin backup` nor the scheduler's
  `database-backup` copies anything off the host. `backups/` is local disk —
  rsync or otherwise ship it to remote/object storage yourself on whatever
  cadence your recovery objective requires (e.g. a host cron job or a
  systemd timer running `rsync -a backups/ user@remote:/path`, entirely
  outside this repo).
- **Host-level maintenance.** OS package updates, Docker Engine upgrades,
  disk space/log rotation on the host, and kernel/security patching are the
  operator's responsibility; nothing in this install observes or manages
  host OS state.

### Configuration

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

---

## AI Voice Agents

VoIPBin Install includes a complete AI voice agent framework powered by **Pipecat** — enabling you to build conversational AI experiences over phone calls.

### Architecture

```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│  Incoming   │     │   Pipecat   │     │    LLM      │
│    Call     │────▶│   Manager   │────▶│  (OpenAI)   │
└─────────────┘     └──────┬──────┘     └─────────────┘
                           │
              ┌────────────┼────────────┐
              ▼            ▼            ▼
        ┌──────────┐ ┌──────────┐ ┌───────────┐
        │   STT    │ │   TTS    │ │ Transcribe│
        │(Deepgram)│ │(Eleven-  │ │  Manager  │
        │          │ │  Labs)   │ │           │
        └──────────┘ └──────────┘ └───────────┘
```

### Supported AI Providers

| Capability | Providers |
|------------|-----------|
| **LLM / Conversation** | OpenAI GPT-4, GPT-3.5 |
| **Speech-to-Text** | Deepgram, AWS Transcribe, Google Speech-to-Text |
| **Text-to-Speech** | ElevenLabs, Cartesia, AWS Polly |
| **Voice Cloning** | ElevenLabs |

### Configuration

Add your API keys to `.env` to enable AI features:

```bash
# LLM (Required for AI agents)
OPENAI_API_KEY=sk-...

# Speech-to-Text (choose one or more)
DEEPGRAM_API_KEY=...
AWS_ACCESS_KEY=...
AWS_SECRET_KEY=...

# Text-to-Speech (choose one or more)
ELEVENLABS_API_KEY=...
CARTESIA_API_KEY=...
```

Store the keys in the services (a key is stored once; see
[Provider keys](#provider-keys) for rotating one). pipecat-manager reads its
stored keys when a session starts, so no restart is needed:

```bash
sudo ./voipbin update keys
```

### AI Manager Services

| Service | Container | Purpose |
|---------|-----------|---------|
| `ai-manager` | (no container_name — use `docker compose ps ai-manager`) | LLM integration, chatbot logic |
| `pipecat-manager` | (no container_name — use `docker compose ps pipecat-manager`) | Real-time voice AI pipeline orchestration |
| `transcribe-manager` | (no container_name — use `docker compose ps transcribe-manager`) | Speech-to-text processing |
| `tts-manager` | voipbin-tts-mgr | Text-to-speech synthesis |

### Use Cases

- **AI Receptionist** — Answer calls, understand intent, route to the right department
- **Voice Assistants** — Natural conversations with customers using LLM
- **Call Transcription** — Real-time or post-call transcription for analytics
- **IVR Replacement** — Replace touch-tone menus with natural language
- **Outbound Campaigns** — AI-powered calling for surveys, reminders, notifications

---

## Developer's Playground

> The `admin@localhost` credentials and extensions 1000/2000/3000 used in the
> examples below only exist if the stack was started with
> `VOIPBIN_SANDBOX_DEV_SEED=true` (opt-in, off by default).

### REST API Access

The API Manager exposes a full REST API at `https://api.voipbin.test:8443`.

**Authentication:**

```bash
# Login and get JWT token
curl -sk -X POST https://api.voipbin.test:8443/auth/login \
  -H "Content-Type: application/json" \
  -d '{"username": "admin@localhost", "password": "admin@localhost"}'

# Response: {"token": "eyJhbGciOiJIUzI1NiIs..."}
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

### SIP Testing Workflow

#### 1. Verify Extensions Are Registered

```bash
voipbin> ast pjsip show endpoints
```

#### 2. Register a Softphone

Configure your SIP client with:

| Setting | Value |
|---------|-------|
| **Username** | `1000` (or 2000, 3000) |
| **Password** | `pass1000` (or pass2000, pass3000) |
| **Domain** | `{customer_id}.reg.voipbin.test` |
| **Proxy** | `sip.voipbin.test:5060` |

> **Tip:** Get your customer_id with `voipbin> api get /v1.0/customer`

#### 3. Verify Registration

```bash
# Check Asterisk registrations
voipbin> ast pjsip show contacts

# Check Kamailio location table
voipbin> kam ul.dump
```

#### 4. Make a Test Call

From extension 1000, dial `2000`. Monitor the call:

```bash
# Watch Kamailio logs
voipbin> logs -f kamailio

# Watch Asterisk call events
voipbin> ast core show channels
```

### Enabling External Integrations

Add API keys to your `.env` file to enable telephony and messaging features:

```bash
# Telephony Providers (for PSTN connectivity)
TELNYX_API_KEY=KEY...
TELNYX_CONNECTION_ID=...
# Twilio is not read from .env: see "Phone numbers (number-manager)" under Provider keys

# Email Providers
SENDGRID_API_KEY=SG...
MAILGUN_API_KEY=...
```

Then run `sudo ./voipbin update keys` to store them in the services
([Provider keys](#provider-keys)).

> **Tip:** For AI configuration (OpenAI, Deepgram, ElevenLabs), see the [AI Voice Agents](#ai-voice-agents) section.

### Web Interfaces

Admin/Talk/Meet credentials below require opt-in test-account seeding
(`VOIPBIN_SANDBOX_DEV_SEED=true`, off by default).

| Service | URL | Credentials |
|---------|-----|-------------|
| **Admin Console** | http://admin.voipbin.test:3003 | admin@localhost / admin@localhost |
| **Talk (Voice Client)** | http://talk.voipbin.test:3005 | admin@localhost / admin@localhost |
| **Meet (Conferencing)** | http://meet.voipbin.test:3004 | admin@localhost / admin@localhost |
| **RabbitMQ Management** (this host only, use an SSH tunnel from elsewhere) | http://localhost:15672 | Randomly generated per install, in `.env` (`RABBITMQ_DEFAULT_USER` / `RABBITMQ_DEFAULT_PASS`) |

---

## Service Reference

Backend source: [voipbin/monorepo](https://github.com/voipbin/monorepo). To list the services in this install, run
`docker compose config --services`.

### Infrastructure Services

| Service | Container | Ports | Purpose |
|---------|-----------|-------|---------|
| `db` | voipbin-db | 3306 (127.0.0.1) | MySQL database |
| `redis` | voipbin-redis | 6379 (127.0.0.1, password) | Cache and sessions |
| `rabbitmq` | (no container_name — use `docker compose ps rabbitmq`) | 5672, 15672 (127.0.0.1) | Message broker |
| `coredns` | voipbin-dns | 53 | DNS server for *.voipbin.test |
| `postgres` | voipbin-postgres | - (not published) | PostgreSQL + pgvector, rag-manager's vector store |
| `clickhouse` | voipbin-clickhouse | - (not published) | ClickHouse, timeline-manager's analytics backend |

### SIP/VoIP Stack

| Service | Container | Network | Purpose |
|---------|-----------|---------|---------|
| `kamailio` | voipbin-kamailio | host (5060) | SIP proxy and routing |
| `rtpengine` | (no container_name — use `docker compose ps rtpengine`) | host (20000-30000) | RTP media proxy |
| `asterisk-call` | voipbin-ast-call | 10.100.0.210 | Call handling |
| `asterisk-registrar` | voipbin-ast-registrar | 10.100.0.211 | SIP registration |
| `asterisk-conference` | (no container_name — use `docker compose ps asterisk-conference`) | 10.100.0.212 | Conferencing |

### Backend Managers

All managers connect to MySQL, Redis, and RabbitMQ. Key services:

| Service | Container | Purpose |
|---------|-----------|---------|
| `api-manager` | voipbin-api-mgr | REST API gateway (port 8443) |
| `call-manager` | voipbin-call-mgr | Call routing and control |
| `customer-manager` | voipbin-customer-mgr | Customer and extension management |
| `contact-manager` | (no container_name — use `docker compose ps contact-manager`) | Contact management |
| `direct-manager` | (no container_name — use `docker compose ps direct-manager`) | Direct (per-entity addressable endpoint) records; agent-manager depends on it during agent creation |
| `flow-manager` | voipbin-flow-mgr | Workflow execution engine |
| `billing-manager` | voipbin-billing-mgr | Usage tracking and billing |
| `registrar-manager` | voipbin-registrar-mgr | SIP registration management |
| `ai-manager` | (no container_name — use `docker compose ps ai-manager`) | AI/chatbot features |
| `rag-manager` | (no container_name — use `docker compose ps rag-manager`) | RAG knowledge base, backed by `postgres` — see [Known Limitations](#known-limitations) for the placeholder-GCP-credentials caveat |
| `timeline-manager` | (no container_name — use `docker compose ps timeline-manager`) | Call timeline analytics, backed by `clickhouse` |
| `transcribe-manager` | (no container_name — use `docker compose ps transcribe-manager`) | Speech-to-text |
| `talk-manager` | voipbin-talk-mgr | Talk app backend |
| `webchat-manager` | (no container_name — use `docker compose ps webchat-manager`) | Webchat widgets and sessions (the user-facing websocket lives in api-manager) |
| `schedule-manager` | voipbin-schedule-mgr | Platform internal cron (number renewal, execution retention, DB backup) — see [Scheduled Jobs](#scheduled-jobs-voip-1281) |

### Frontend Services

| Service | Container | Port | Purpose |
|---------|-----------|------|---------|
| `square-admin` | (no container_name — use `docker compose ps square-admin`) | 3003 | Admin dashboard |
| `square-meet` | (no container_name — use `docker compose ps square-meet`) | 3004 | Video conferencing |
| `square-talk` | voipbin-talk | 3005 | Voice client |

---

## Known Limitations

- **Single-public-IP NAT environments are not supported this cycle.**
  Kamailio runs with host networking and binds its dedicated address
  directly, so there is no port mapping to remap behind a NAT. See the
  External Mode [Prerequisites](#prerequisites) section for supported
  network topologies. Tracked as a follow-up.
- **`bin-sentinel-manager` is not part of this Compose stack.** It requires
  a Kubernetes API and stays out of scope for a pure Docker Compose
  install; see [System Requirements](#system-requirements).
- **`rag-manager` and `tts-manager` ship with placeholder GCP
  credentials.** Both start fine, but need real GCP credentials for real
  use: `rag-manager`'s RAG ingestion/query needs a real GCP project and
  service-account key — replace `GCP_PROJECT_ID`/`GCP_REGION`/
  `GCP_BUCKET_NAME_MEDIA`/`GOOGLE_APPLICATION_CREDENTIALS` in `.env`.
  `tts-manager` needs `GOOGLE_APPLICATION_CREDENTIALS` for GCP Cloud TTS,
  but has a working fallback without it: AWS Polly.
- **AMI/ARI credentials are fixed, not randomized** (`asterisk`/`asterisk`)
  because they're baked into the Asterisk images — do not change these two
  values, it will only break authentication, not improve security. See
  `install/CLAUDE.md` for the full rationale and network exposure notes.
- **`asterisk-call`/`-conference`/`-registrar` and their `-proxy` sidecars
  must be restarted together.** Recreating one without the other leaves
  the AMI/ARI bridge orphaned; `voipbin> restart <service>` already
  handles this pairing for you — avoid `docker compose restart` directly
  on just one side.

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

# Check network configuration
sudo ./voipbin network status

# Check certificate status
sudo ./voipbin certs status
```

### Common Issues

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

# Regenerate DNS configuration
sudo ./voipbin dns setup
```

#### SIP Registration Fails

```bash
# Check Kamailio is receiving requests
sudo ./voipbin logs -f kamailio

# Verify Asterisk endpoints
voipbin> ast pjsip show endpoints
```

**Fixed issue on fresh installs (VOIP-1332):** if `docker compose logs
asterisk-registrar` (or `voipbin> logs asterisk-registrar`) repeats
`res_config_mysql.c: mysql_reconnect: MySQL RealTime: Failed to connect
database server asterisk on db (err 1045)`, this used to be a genuine
credential mismatch: Asterisk's realtime module stores the DB password in a
fixed 50-byte buffer and silently truncates anything longer, so the 64-char
password `init.sh` used to generate never actually matched what got sent
over the wire. Fixed by generating a shorter password by default, plus a
self-healing truncation in `provision_asterisk_db_user()` for installs that
already have `DATABASE_ASTERISK_USERNAME` set to a dedicated user (VOIP-1328)
with an oversized password in `.env` — just re-run `voipbin> start`.

**If you have no `DATABASE_ASTERISK_USERNAME` in `.env` at all** (a
pre-VOIP-1328 install still on the `root`/`MYSQL_ROOT_PASSWORD` fallback),
`start` cannot self-heal this for you — `provision_asterisk_db_user()`
skips the `root` account entirely, and `MYSQL_ROOT_PASSWORD` is still a
64-char value used by every other service, so it can't be shortened
without breaking those. Add `DATABASE_ASTERISK_USERNAME=asterisk_rt` and a
`DATABASE_ASTERISK_PASSWORD` under 50 characters to `.env` yourself, then
re-run `voipbin> start`.

```bash
# Check the reg domain format
# Should be: {customer_id}.reg.voipbin.test
voipbin> api get /v1.0/customer
```

#### API Returns 401 Unauthorized

```bash
# Login to get fresh token
voipbin> api
voipbin(api)> login admin@localhost
```

#### Browser Shows Certificate Error

```bash
# Check if mkcert CA is installed
mkcert -check

# If not installed:
mkcert -install

# Regenerate certificates
rm -rf certs/
sudo ./voipbin init
sudo ./voipbin restart api-manager
```

#### Scheduler Not Firing (`CHECK scheduler: fail`)

```bash
# Confirm the container is up
docker compose ps schedule-manager

# List seeded schedules and their enabled/last-run state
docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule list

# Missing/disabled schedule rows usually mean the DB seed migration never
# ran (fresh volume + incomplete ./scripts/init_database.sh) — re-run it:
./scripts/init_database.sh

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

# Install again from scratch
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

Still stuck? [Join the Discord](https://discord.com/invite/waztvb63Yx) or
email [support@voipbin.net](mailto:support@voipbin.net).

---

## Environment Variables Reference

### Core Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `HOST_EXTERNAL_IP` | Auto-detected | Host's LAN IP address |
| `KAMAILIO_EXTERNAL_IP` | Auto-generated | Kamailio's dedicated IP (must differ from host) |
| `RTPENGINE_EXTERNAL_IP` | Auto-generated | RTPEngine's dedicated IP |
| `BASE_DOMAIN` | `voipbin.test` | Base domain for SIP routing |
| `API_PUBLIC_BASE_URL` | derived from `BASE_DOMAIN` | Public base URL of the API, used by api-manager to build absolute URLs handed to external clients |
| `DOMAIN_SHORT_LABEL_ENABLED` | `false` | Short 4-char customer SIP domain labels instead of the full UUID (VOIP-1385). Recommended `true` for long base domains to avoid UDP-MTU SIP registration failures — see note below |

> **`DOMAIN_SHORT_LABEL_ENABLED`:** a full-UUID customer label
> (`{customer_id}.reg.<domain>`) on a long `BASE_DOMAIN` can push SIP
> REGISTER messages over the UDP MTU and cause registration failures;
> flipping this to `true` shortens new customers' realm to a 4-character
> label instead. Left `false` here because install/'s own CLI tooling
> (`scripts/softphone.py`, `scripts/test_call.py`,
> `scripts/setup_test_customer.sh`) still assumes the long-form uuid realm —
> updating them to resolve the real short-label realm is tracked as a
> follow-up, not implemented in this change.

### SSL Certificates

| Variable | Description |
|----------|-------------|
| `API_SSL_CERT_BASE64` | Base64-encoded API SSL certificate |
| `API_SSL_PRIVKEY_BASE64` | Base64-encoded API SSL private key |
| `CERTS_PATH` | Path to SIP TLS certificates (default: `./certs`) |

### External Services (Optional)

The keys marked (stored) are copied into the services' stored configs by
`install`, `update all` and `update keys`; see [Provider keys](#provider-keys).

| Variable | Service |
|----------|---------|
| `OPENAI_API_KEY` | OpenAI (AI features) (stored for ai-manager and, separately, for pipecat-manager) |
| `GOOGLE_API_KEY` | Google AI (Gemini; stored for ai-manager and, separately, for pipecat-manager) |
| `OPENROUTER_API_KEY` | OpenRouter (platform-managed models such as Claude, Llama, DeepSeek, Qwen, Mistral; stored for pipecat-manager). Empty key: these models are rejected with `OpenRouter is not configured`. Invalid non-empty key: OpenRouter's 401 is classified as an authentication error. |
| `XAI_API_KEY`, `DEEPGRAM_API_KEY`, `CARTESIA_API_KEY` | xAI, Deepgram and Cartesia (stored for pipecat-manager) |
| `GOOGLE_APPLICATION_CREDENTIALS` | GCP service account JSON path |
| `LOCAL_LLM_ENDPOINTS`, `LOCAL_LLM_MODELS` | Self-hosted OpenAI-compatible LLM servers (off by default; the endpoints are stored for pipecat-manager like a provider key, the models are read from `.env`; format and enabling order in `.env.template`) |
| `TWILIO_SID`, `TWILIO_API_KEY` | Not stored from `.env`: Twilio is entered with `number-control` (see Provider keys, Phone numbers) |
| `TELNYX_API_KEY`, `TELNYX_CONNECTION_ID`, `TELNYX_PROFILE_ID` | Telnyx (phone numbers of number-manager and the SMS/MMS token of message-manager; both are stored) |
| `SENDGRID_API_KEY` | SendGrid (email) (stored) |
| `AWS_ACCESS_KEY`, `AWS_SECRET_KEY` | AWS (transcription, text-to-speech) (stored) |

---

## License

MIT License. See [LICENSE](LICENSE) for details.

---

*Built for developers who want to understand VoIP from the inside out.*
