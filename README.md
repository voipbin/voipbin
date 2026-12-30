<p align="center">
  <a href="https://voipbin.net">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.png" />
      <img alt="VoIPBin" src="docs/images/logo-light.png" width="96" />
    </picture>
  </a>
</p>

<h1 align="center">VoIPBin</h1>

<p align="center">
  <b>Own your communications stack.</b><br />
  VoIPBin is an opensource communications platform (CPaaS) you run on your own server.<br />
  Voice, SMS, email, chat, and social messaging, programmable flows, and AI voice agents behind one API.
</p>

<p align="center">
  <b><a href="#self-host-voipbin">Install on your server</a></b> ·
  <b><a href="#try-the-hosted-demo">Try the hosted demo</a></b> ·
  <b><a href="https://api.voipbin.net/docs/">Read the API docs</a></b> ·
  <b><a href="https://discord.com/invite/waztvb63Yx">Join Discord</a></b>
</p>

<p align="center">
  <a href="https://github.com/voipbin/voipbin/blob/main/LICENSE"><img src="https://img.shields.io/github/license/voipbin/voipbin?color=blue" alt="License: MIT" /></a>
  <a href="https://github.com/voipbin/voipbin"><img src="https://img.shields.io/github/stars/voipbin/voipbin?style=flat" alt="GitHub stars" /></a>
  <a href="https://github.com/voipbin/monorepo/commits/main"><img src="https://img.shields.io/github/last-commit/voipbin/monorepo?label=last%20commit" alt="Backend last commit" /></a>
  <a href="https://discord.com/invite/waztvb63Yx"><img src="https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white" alt="Discord" /></a>
</p>

<p align="center">
  <img src="docs/images/hero.gif" alt="VoIPBin Admin Console with sample data: opening a call flow from the Flows menu, adding an AI Talk step between Answer and Queue Join, choosing the assistant, then opening an AI call from the AI Calls menu and reading its transcript" width="800" />
  <br />
  <sub>Admin Console, recorded with sample data.</sub>
</p>

## Why VoIPBin

Building communications into a product usually means stitching together a SIP stack, a media server, a messaging gateway, a workflow engine, and an AI pipeline, then keeping all of them in sync. VoIPBin ships those pieces as one platform with one REST API, one event stream, and one admin console, and you can run the whole stack on a server you control.

<table>
  <tr>
    <td width="33%" valign="top">
      <b>Own your stack</b><br />
      The backend services and the installer are MIT licensed. The API, backend services, web apps, and telephony layer install together on your own host with Docker Compose.
    </td>
    <td width="33%" valign="top">
      <b>One API for every channel</b><br />
      Calls, conferences, SMS, email, web chat, and social messaging share one REST API, one webhook model, and one event stream.
    </td>
    <td width="33%" valign="top">
      <b>Flows as the control plane</b><br />
      Describe call and message handling as a sequence of actions, then reuse the same flow across channels. Calls, SMS, web chat, and social messaging run on the same flows.
    </td>
  </tr>
  <tr>
    <td width="33%" valign="top">
      <b>AI where the conversation happens</b><br />
      Attach an AI assistant to a live call, ground it in your own documents, and let it act through tools.
    </td>
    <td width="33%" valign="top">
      <b>Built for multiple tenants</b><br />
      Customer resources belong to a customer account, with per-account billing, plan-based resource limits, and admin, manager, and agent roles.
    </td>
    <td width="33%" valign="top">
      <b>Operations included</b><br />
      Backup and restore, version pinning and rollback, scheduled jobs, and a <code>voipbin</code> CLI for everyday tasks.
    </td>
  </tr>
</table>

## Self-host VoIPBin

The installer in [`install/`](install/) brings up the full stack (API, backend services, SIP and media servers, databases, and the three web apps) on a single Linux host with Docker Compose.

```bash
git clone https://github.com/voipbin/voipbin.git
cd voipbin/install
sudo ./voipbin install
```

The [guided install](install/README.md#guided-install-sudo-voipbin-install) runs on Linux (x86_64 with systemd). It checks the host, generates the configuration and certificates, sets up [Komodo](install/README.md#komodo-deployment-control-plane) as the deployment control plane, prepares the host, starts the services, verifies them, creates the first admin account, and prepares that account for PSTN calls. It ends with the Admin Console URL, the admin email, and a random password shown once.

- **Open the apps.** Internal mode serves the Admin Console at `http://admin.voipbin.test:3003`, Talk at `http://talk.voipbin.test:3005`, Meet at `http://meet.voipbin.test:3004`, and the API at `https://api.voipbin.test:8443`.
- **Two modes.** An internal mode with a local test domain for development, and an external mode for a real domain with your own TLS certificate. See [Install Modes](install/README.md#install-modes).
- **Your keys, your providers.** Connect your own carriers, and bring your own AI and speech provider keys (see [Provider keys](install/README.md#provider-keys)).
- **Requirements in short.** Docker Engine with Docker Compose v2, and 15 GiB or more of free disk. Some features need your own Google Cloud service-account key, AWS credentials or other provider keys. The full list is below.

<details>
<summary><b>Requirements</b></summary>

- Docker Engine with Docker Compose v2 (2.24.4 or newer for the guided install), a multi-core machine with a few GB of free memory, and 15 GiB or more of free disk (3 GiB is the hard minimum).
- The installer also needs `curl`, `openssl`, `jq`, `python3` with PyYAML (`python3-yaml`), and `ss` (iproute2) on the host.
- Internal mode uses mkcert certificates; `setup-host.sh` installs mkcert with apt if it is missing. On a distribution without apt, install mkcert first.
- External mode needs a directly routable host (on-prem server, corporate LAN, or a cloud environment with multiple routable IPs) with separate IP addresses for the host, Kamailio, and RTPEngine. A single-public-IP cloud VM behind NAT is not supported yet.
- File storage, knowledge bases, text-to-speech playback and transcription need a Google Cloud project and service-account key; AWS credentials or local speech sidecars do not replace the key file for speech. Call interpretation needs the same key file, a Google API key for translation, and an ElevenLabs key for the translated speech by default; for English and Spanish listeners the translated speech can run on the optional local speech sidecar instead.

</details>

<details>
<summary><b>Install step by step with the scripts (one sudo command for the install)</b></summary>

```bash
./scripts/init.sh --yes          # generate .env, certificates, docker-compose.yml
sudo ./scripts/setup-host.sh     # the only step that needs root
./scripts/start.sh               # start all services
./scripts/check-install.sh       # verify the install
```

This script flow runs Docker Compose directly, without Komodo, and creates no user account. Create the first admin login with `scripts/create-admin.sh`, then run `sudo ./voipbin prepare-customer --admin-email <email>` to prepare it for PSTN calls (see [Install with the Scripts](install/README.md#install-with-the-scripts)). For a local evaluation install, add `VOIPBIN_SANDBOX_DEV_SEED=true` to `.env` before running `start.sh` to create a test account (see [What Gets Created](install/README.md#what-gets-created)) and an API access key (this step needs `jq` on the host). Never enable it on a host reachable from the internet.

</details>

<details>
<summary><b>Browsing from another machine</b></summary>

Map the `*.voipbin.test` names to the server first (see [Networking & DNS](install/README.md#networking--dns)), and accept the API certificate at `https://api.voipbin.test:8443` once, because the local certificate authority is trusted only on the server.

</details>

See [`install/README.md`](install/README.md) for the full guide, including DNS, certificates, upgrades, and troubleshooting.

Migrating an existing `voipbin/sandbox` checkout? Follow [Migrating from voipbin/sandbox](install/README.md#migrating-from-voipbinsandbox) before you install. A new install in a new location does not pick up your existing data on its own.

## Try the hosted demo

To look around before installing, use the hosted instance. It is meant for evaluation and development, not for production traffic. The Admin Console login page offers a demo account.

<p align="center">
  <b><a href="https://admin.voipbin.net">Admin Console</a></b> ·
  <b><a href="https://talk.voipbin.net">Talk</a></b> ·
  <b><a href="https://meet.voipbin.net">Meet</a></b>
</p>

Outbound PSTN calls and phone number purchases require an identity-verified customer account. On a self-hosted install you are the operator: the guided install verifies the first admin account and prepares it for PSTN calls (that admin can also access any other customer you create on the same install), you manage the verification of other accounts, and you connect your own carriers (see [Connecting a PSTN Carrier](install/README.md#connecting-a-pstn-carrier)).

<p align="center">
  <img src="docs/images/admin.gif" alt="Admin Console with sample data: opening an AI team graph with two assistants from the Teams menu, linking a knowledge base and an MCP server to an assistant from the Assistants menu, and the event timeline of a call's flow run from the Activeflows menu" width="800" />
  <br />
  <b>Admin Console</b>
  <br />
  <sub>Build flows, manage numbers, agents, AI assistants, and watch dashboards.<br />Shown with sample data: an AI team, assistant settings, and the event timeline of a flow run.</sub>
</p>

<p align="center">
  <img src="docs/images/talk.gif" alt="Talk with sample data: a team channel, a reply in a customer conversation, and a call where the agent picks the caller's language, starts interpretation, and reads the captions in both languages" width="800" />
  <br />
  <b>Talk</b>
  <br />
  <sub>Workspace for agents: channels and threads, calls, cases, and contacts.<br />Shown with sample data: a team channel, a customer conversation in a case, and live interpretation on a call.</sub>
</p>

<p align="center">
  <img src="docs/images/meet.gif" alt="Meet with sample data: a browser voice call with the participant avatar, the speaking indicator, and the mute control" width="800" />
  <br />
  <b>Meet</b>
  <br />
  <sub>Browser-based audio conferencing.<br />Shown with sample data: a voice call with the mute control.</sub>
</p>

## VoIPBin Talk for Android

<p align="center">
  <img src="docs/images/talk-android.png" alt="VoIPBin Talk on Android with sample data: the call history with colleagues and the Ready status, and a connected call with mute, hold, keypad, transfer, and record" width="520" />
  <br />
  <sub>VoIPBin Talk on Android, shown with sample data.</sub>
</p>

VoIPBin Talk is the agent app for Android phones. Sign in with a VoIPBin agent account to take and place calls on your extension, follow team channels and direct messages, and work on the cases assigned to you.

- **Calls.** While the app is on the screen, it registers your extension over secure WebSocket. From version 0.0.2, when the app is not on the screen, calls on voipbin.net arrive as push notifications. This covers calls dialed to your extension, calls that a flow connects to you, calls from a queue, transferred calls, calls that add you to an ongoing call, and calls placed to you through the API. If you decline or ignore a call that rings only as a push notification, the caller is not told and can wait for up to 60 seconds, or longer if the call came from a queue. The same applies while the app is ringing or in another call: a call that reaches you only as a push notification does not ring. Allow notifications for the app to receive these calls. If you force stop the app in Android settings, open it again. During a call: mute, hold, keypad, transfer, record, live interpretation, and a live transcript. If you answer from a push notification, live interpretation is not available when someone dialed your extension or when a flow connected the call to your extension alone. Interpretation works only on calls between two people.
- **Chats and cases.** Team channels, direct messages, and your cases with the linked customer conversation.
- **Insight.** When an Insight assistant is set up for your account, ask it to summarize a case or suggest a reply, and review the draft before it is sent.
- **Your own server.** The app signs in to voipbin.net unless you change it under Server settings. By default a self-hosted install serves its API on port 8443; in that case enter the full API URL under Advanced (for example `https://api.example.com:8443/`). The app connects only over HTTPS and WSS, with a certificate the phone trusts, so an internal-mode install with its local test domain is not reachable as installed. The published APK cannot receive push notifications from a self-hosted server. With version 0.0.2 or later, keep the app on the screen, with the screen on, to receive calls. [Version 0.0.1](https://github.com/voipbin/talk-release/releases/tag/v0.0.1) also receives calls in the background, because it stays registered, but it has no live interpretation. To go back from a later version to 0.0.1, uninstall the app first. Then install 0.0.1, enter your server under Server settings again, and sign in.

Download the latest APK from [voipbin/talk-release](https://github.com/voipbin/talk-release) ([direct link](https://github.com/voipbin/talk-release/releases/latest/download/voipbin-talk.apk)), and check its SHA-256 against the release notes before you install it (`sha256sum voipbin-talk.apk`). Requires Android 8.0 or later.

## What you get

<table>
<tr>
<td width="50%" valign="top">

### Voice

- Inbound and outbound calls over PSTN, SIP, and WebRTC, with SIP extensions and trunks
- Call transfer, group calls, recording, and real-time transcription
- Real-time voice interpretation on two-party calls, in one or both directions
- Audio conferences with recording and transcription, and participant removal from the API or Admin Console
- Text-to-speech playback in calls, plus streaming speech for live audio
- Outbound routing, provider selection, and outbound controls per account
- QR-code provisioning of Linphone softphones for extensions

</td>
<td width="50%" valign="top">

### Messaging and channels

- SMS
- Outbound email, with recordings or stored files as attachments
- Embeddable web chat widget
- Social messaging through LINE, WhatsApp, and KakaoTalk accounts (KakaoTalk connects through a provider)
- Conversations that group messages per peer address and channel

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Flows

- Programmable call and message handling built from actions such as `answer`, `talk`, `digits_receive`, `branch`, `queue_join`, `recording_start`, `ai_talk`, `message_send`, `webhook_send`, and `hangup`
- Visual flow editor and flow templates in the Admin Console
- Real-time events over WebSocket and webhooks

</td>
<td width="50%" valign="top">

### AI

- AI voice assistants that join live calls, with your choice of LLM, speech-to-text, and text-to-speech provider
- Your own OpenAI-compatible LLM endpoint, alongside the models listed in `GET /ai_models`
- Knowledge bases (RAG) that ground answers in your documents
- Tool calling, including tools from your own MCP servers
- Call summaries, AI call audits, and prompt improvement proposals
- Insight assistants that analyze existing contacts, cases, and conversations
- AI teams that connect multiple assistants in one conversation graph and hand the conversation between them
- An MCP server ([voipbin/mcp](https://github.com/voipbin/mcp)) so external AI agents can operate VoIPBin

</td>
</tr>
<tr>
<td width="50%" valign="top">

### Contact center

- Agents and queues with routing to available agents
- Outbound campaigns that run calls or flows against dial lists (outdials)
- Contacts with addresses, interaction history, and cases
- Talk, an agent workspace for channels, calls, cases, and contacts, in the browser and on Android
- Live interpretation or a live transcript in Talk calls (browser and Android), kept in the call details in the browser afterwards
- Tags for organizing agents, queues, and contacts

</td>
<td width="50%" valign="top">

### Platform

- Multi-tenant customer accounts with admin, manager, and agent roles
- Access keys for API authentication
- Billing accounts, usage records, and plan-based resource limits
- File storage for recordings and media
- Event timelines for calls, conferences, and flow runs, with SIP analysis and AI analysis
- Prometheus metrics from the backend services

</td>
</tr>
</table>

## Your first API calls

The REST API is documented at [api.voipbin.net/docs](https://api.voipbin.net/docs/). The examples below authenticate with an access key (create one in the Admin Console or with `POST /accesskeys`; a dev-seeded local install prints one at the end of its first `start.sh` run) passed as the `accesskey` query parameter. Keys in URLs can end up in proxy logs, so keep them out of shared logs. They work against a self-hosted install as well; replace the host with your own API domain, for example `https://api.voipbin.test:8443/v1.0` in internal mode.

```bash
export VOIPBIN_API="https://api.voipbin.net/v1.0"
export VOIPBIN_ACCESSKEY="<your access key>"
```

List your numbers:

```bash
curl "$VOIPBIN_API/numbers?accesskey=$VOIPBIN_ACCESSKEY"
```

Create an AI voice assistant. `engine_model` takes a model ID from `GET /ai_models`; for direct-provider models such as this one, `engine_key` is your key for that model's provider. On a self-hosted install, the speech providers used here also need their keys in `.env` (see [Provider keys](install/README.md#provider-keys)).

```bash
curl -X POST "$VOIPBIN_API/ais?accesskey=$VOIPBIN_ACCESSKEY" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "Support assistant",
    "detail": "Answers first-line support calls",
    "engine_model": "gemini.gemini-2.5-flash",
    "engine_key": "<your provider API key>",
    "parameter": {},
    "init_prompt": "You are a friendly support agent for Acme Inc. Keep replies under two sentences.",
    "tts_type": "elevenlabs",
    "tts_voice_id": "<voice ID>",
    "stt_type": "deepgram"
  }'
```

Create a flow that answers a call, greets the caller, and hands the call to that assistant. On a self-hosted install, the `talk` action needs a Google Cloud service-account key file (see [Provider keys](install/README.md#provider-keys)).

```bash
curl -X POST "$VOIPBIN_API/flows?accesskey=$VOIPBIN_ACCESSKEY" \
  -H "Content-Type: application/json" \
  -d '{
    "name": "AI front desk",
    "detail": "Greets callers and connects them to the support assistant",
    "actions": [
      {"type": "answer"},
      {"type": "talk", "option": {"text": "Thanks for calling Acme.", "language": "en-US"}},
      {"type": "ai_talk", "option": {"assistance_type": "ai", "assistance_id": "<id from the previous response>"}},
      {"type": "hangup"}
    ]
  }'
```

Set the flow as a number's `call_flow_id` (or `message_flow_id` for SMS), and incoming traffic to that number runs it. A Go SDK is available at [voipbin/voipbin-go](https://github.com/voipbin/voipbin-go) and a command-line client at [voipbin/vn](https://github.com/voipbin/vn).

## Architecture

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.svg" />
    <img alt="VoIPBin architecture. The web apps (Admin Console, Talk, Meet) and your code (REST API, event WebSocket) reach the API gateway (bin-api-manager). The gateway talks to the Go services over RabbitMQ. The Go services, alongside the AI voice pipeline that connects to your speech and LLM providers, exchange control and events with the SIP and media layer (Kamailio, Asterisk, RTPEngine) and use MySQL, Redis, PostgreSQL, and ClickHouse. Voice endpoints (SIP phones, carrier trunks, and the WebRTC audio of Talk and Meet) connect directly to the SIP and media layer, not through the API gateway." src="docs/images/architecture-light.svg" width="800" />
  </picture>
</p>

- The API gateway is the single entry point for the REST API and the event WebSocket. Backend services talk to each other over RabbitMQ.
- Kamailio handles SIP signaling, Asterisk handles call and conference media under control of the Go services, and RTPEngine relays media, including WebRTC.
- SIP phones, carrier trunks, and the WebRTC audio of Talk and Meet connect directly to Kamailio and RTPEngine, not through the API gateway.
- AI voice sessions run in a dedicated pipeline service that connects the call audio to the configured speech and LLM providers.

The backend source lives in [voipbin/monorepo](https://github.com/voipbin/monorepo).

## Data and security

- **Runs where you put it.** On a self-hosted install, the databases run on your own host, and file storage uses a bucket in your own Google Cloud project.
- **External services are your choice.** Carriers, LLM, speech, and email providers, and the Google Cloud project used for file storage, knowledge bases, and speech, are services you pick and connect with your own credentials.
- **Encrypted transport.** TLS for the API, TLS and WebSocket Secure for SIP signaling, and DTLS-SRTP for WebRTC media. The web apps are plain HTTP by default; put them behind TLS with `--web-reverse-proxy` in external mode or your own reverse proxy.
- **Per-customer isolation.** Customer resources are scoped to their customer account, API access is checked against the caller's account and role, and platform-wide settings such as carrier providers are limited to the operator.
- **Auditable.** The backend services, API definition, and installer are MIT licensed and public.

## Repositories

| Repository | What it contains |
|---|---|
| [voipbin/voipbin](https://github.com/voipbin/voipbin) | This overview and the Docker Compose installer ([`install/`](install/)) |
| [voipbin/monorepo](https://github.com/voipbin/monorepo) | Backend services, API definition, and API documentation |
| [voipbin/voipbin-go](https://github.com/voipbin/voipbin-go) | Go SDK |
| [voipbin/vn](https://github.com/voipbin/vn) | Command-line client |
| [voipbin/mcp](https://github.com/voipbin/mcp) | MCP server for AI agents |
| [voipbin/talk-release](https://github.com/voipbin/talk-release) | Android APK releases of VoIPBin Talk |

The former `voipbin/install` and `voipbin/sandbox` repositories are archived; the installer now lives in [`install/`](install/).

## Contributing

Bug reports, documentation fixes, and pull requests are welcome.

- Installer and this README: open an issue or PR in this repository.
- Backend services and API: [voipbin/monorepo](https://github.com/voipbin/monorepo).
- SDK, CLI, and MCP server: their own repositories listed above.

Questions are welcome on [Discord](https://discord.com/invite/waztvb63Yx). If VoIPBin is useful to you, a star on this repository helps other people find it.

## Contact

- Website: [voipbin.net](https://voipbin.net)
- Email: [support@voipbin.net](mailto:support@voipbin.net)
- Discord: [discord.com/invite/waztvb63Yx](https://discord.com/invite/waztvb63Yx)

## License

VoIPBin is opensource software released under the [MIT License](LICENSE). The VoIPBin Talk Android app is distributed under its own terms; see [voipbin/talk-release](https://github.com/voipbin/talk-release).
