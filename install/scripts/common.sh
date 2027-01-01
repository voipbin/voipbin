#!/bin/bash
# VoIPBin Install - Common Functions
# Shared utilities used by all sandbox scripts

# =============================================================================
# Script Path Setup
# =============================================================================
# These should be set by the sourcing script before sourcing this file:
# SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# =============================================================================
# Colors
# =============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color
# NO_COLOR (https://no-color.org): any non-empty value disables color.
if [ -n "${NO_COLOR:-}" ]; then RED=''; GREEN=''; YELLOW=''; BLUE=''; NC=''; fi

# =============================================================================
# Logging Functions
# =============================================================================
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_step() {
    echo -e "\n${BLUE}==>${NC} $1"
}

# =============================================================================
# Root Check
# =============================================================================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo ""
        log_error "This script must be run with sudo"
        echo ""
        echo "  sudo $0"
        echo ""
        exit 1
    fi
}

# =============================================================================
# .env Access + Domain Mode (dual-mode DNS, VOIP-1275)
# =============================================================================

# get_env_var <env-file> <var-name>
# Prints the value of VAR= from the file (last occurrence wins). Pure text
# processing — the file is never sourced, so untrusted content (e.g. $(...))
# is returned literally, never executed. Empty output if the file or the
# variable is absent. Trailing \r (CRLF-saved .env) and surrounding
# whitespace are stripped so the strict-equality mode/TLS gates never
# silently mismatch on an invisible character. A single matched pair of
# surrounding quotes (VAR="value" or VAR='value') is also stripped (VOIP-1328
# review finding H1) — without this, a hand-quoted value here disagreed with
# what the container actually received, which for DATABASE_ASTERISK_PASSWORD
# silently recreated the exact realtime-auth failure the dedicated user was
# meant to fix. NOTE (VOIP-1328 review round 2, MEDIUM-2): this is NOT full
# parity with `docker compose`'s .env parsing — a `${VAR}` reference or a
# trailing ` # comment` in the value is returned literally here but expanded/
# stripped by compose. Do not rely on this function for values that might
# contain either of those.
#
# `|| true` on the pipeline (VOIP-1328 review round 2, LOW-2): under
# `set -o pipefail` (migrate.sh, this function's own caller
# provision_asterisk_db_user), `grep` finding no match exits 1, which without
# this would make the whole pipeline — and therefore the `value=$(...)`
# assignment — fail, silently aborting the calling script under `set -e`
# even though "variable absent" is an entirely normal, expected outcome here.
get_env_var() {
    local env_file="$1"
    local var_name="$2"
    local value

    [[ -n "$env_file" && -f "$env_file" ]] || return 0
    if [[ "${env_file##*/}" == ".env" && -f "${env_file}.komodo" ]]; then
        # A rendered copy sits next to .env: the two files together are the
        # compose input, the later file wins.
        value=$({ cat "$env_file" 2>/dev/null; echo; cat "${env_file}.komodo" 2>/dev/null; } | grep "^${var_name}=" 2>/dev/null | tail -1 | cut -d'=' -f2- || true)
    else
        value=$(grep "^${var_name}=" "$env_file" 2>/dev/null | tail -1 | cut -d'=' -f2- || true)
    fi
    value="${value%$'\r'}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    if [[ ${#value} -ge 2 && "$value" == \"*\" && "$value" == *\" ]]; then
        value="${value:1:-1}"
    elif [[ ${#value} -ge 2 && "$value" == \'*\' && "$value" == *\' ]]; then
        value="${value:1:-1}"
    fi
    printf '%s\n' "$value"
}

# get_domain_mode <env-file>
# Prints the install mode: internal | external. A missing file or missing
# DOMAIN_MODE key maps to "internal" (legacy .env rule, design §2.5) — all
# mode gates must call this, never get_env_var DOMAIN_MODE directly.
get_domain_mode() {
    local env_file="$1"
    local mode
    mode=$(get_env_var "$env_file" DOMAIN_MODE)

    if [[ -z "$mode" ]]; then
        echo "internal"
    else
        echo "$mode"
    fi
}

# derive_domain_env <base_domain> [web_reverse_proxy]
# Sets the DERIVED_* shell variables for the 12 domain-dependent .env values
# (design §2.1). This is the ONLY place domain values are composed. For
# <base_domain> = voipbin.test (and web_reverse_proxy omitted/false) the
# results are byte-identical to the historic literals (mode-1 no-regression
# invariant; asserted by tests/common.bats).
#
# web_reverse_proxy ("true"/anything else, default false): when true, the
# api.<d> URLs drop the :8443 suffix (VOIP-1325). The Caddy reverse proxy
# fronts api-manager on the standard 443 port precisely so browsers never
# need the internal port — leaving :8443 in here would mean the web UIs
# load port-less while every XHR/websocket they issue still targets
# :8443, defeating the whole point of the flag.
derive_domain_env() {
    local d="$1"
    local web_reverse_proxy="${2:-false}"

    local api_port_suffix=":8443"
    [[ "$web_reverse_proxy" == "true" ]] && api_port_suffix=""

    DERIVED_API_URL="https://api.${d}${api_port_suffix}/"
    DERIVED_WEBSOCKET_URL="wss://api.${d}${api_port_suffix}/v1.0/ws"
    DERIVED_REGISTRAR_URL="wss://reg.${d}"
    # reg.<d> matches the current Kamailio build's validate_authentication,
    # which no longer accepts the legacy registrar.<d> suffix.
    DERIVED_REGISTRAR_DOMAIN="reg.${d}"
    DERIVED_CONFERENCE_URL="wss://conference.${d}"
    DERIVED_CONFERENCE_DOMAIN="conference.${d}"
    DERIVED_DOMAIN_NAME_EXTENSION="reg.${d}"
    DERIVED_DOMAIN_NAME_TRUNK="trunk.${d}"
    # EMAIL_VERIFY_BASE_URL and API_PUBLIC_BASE_URL are byte-identical
    # computations by design, not duplication to collapse: they feed distinct
    # Go services' own env vars (customer-manager, and api-manager plus
    # poppy-manager respectively), each with its own compiled-in default.
    # Keep both lines.
    DERIVED_EMAIL_VERIFY_BASE_URL="https://api.${d}${api_port_suffix}"
    DERIVED_API_PUBLIC_BASE_URL="https://api.${d}${api_port_suffix}"
    DERIVED_BASE_DOMAIN="${d}"
    DERIVED_BASE_HOSTNAME="${d}"
}

# check_compose_profiles_conflict <env-file>
# Guards against (a) a shell-exported COMPOSE_PROFILES contradicting the
# project .env (shell wins in Compose precedence, silently changing the
# service set) and (b) a stale pre-dual-mode .env (internal mode, no
# COMPOSE_PROFILES key) that would silently drop coredns while resolv.conf
# still points at 127.0.0.1. Defined here (not in start.sh) because both
# start.sh and check-install.sh consume it.
# Returns 0 when consistent; on conflict sets COMPOSE_PROFILES_CONFLICT_REASON,
# logs the problem, and returns 1 (callers emit their own result line).
check_compose_profiles_conflict() {
    local env_file="$1"

    COMPOSE_PROFILES_CONFLICT_REASON=""
    [[ -n "$env_file" && -f "$env_file" ]] || return 0

    local env_profiles
    env_profiles=$(get_env_var "$env_file" COMPOSE_PROFILES)

    # (a) shell-exported COMPOSE_PROFILES contradicting .env
    if [[ -n "${COMPOSE_PROFILES+x}" && "$COMPOSE_PROFILES" != "$env_profiles" ]]; then
        COMPOSE_PROFILES_CONFLICT_REASON="COMPOSE_PROFILES is set in your shell ('${COMPOSE_PROFILES}') and contradicts .env ('${env_profiles}'); run: unset COMPOSE_PROFILES"
        log_error "$COMPOSE_PROFILES_CONFLICT_REASON"
        return 1
    fi

    # (b) internal mode with no COMPOSE_PROFILES key at all -> stale .env
    if ! grep -q '^COMPOSE_PROFILES=' "$env_file" 2>/dev/null; then
        if [[ "$(get_domain_mode "$env_file")" == "internal" ]]; then
            COMPOSE_PROFILES_CONFLICT_REASON="COMPOSE_PROFILES is missing from .env, add the line COMPOSE_PROFILES=internal-dns to it (do not re-run init.sh: it replaces the database passwords)"
            log_error "$COMPOSE_PROFILES_CONFLICT_REASON"
            return 1
        fi
    fi

    return 0
}

# =============================================================================
# Komodo bridge: install mode, compose entry, host .env writes
# =============================================================================
# The install mode is decided by files only (no docker, no network):
#   none     no Komodo files: every compose call runs directly on the host,
#            exactly as before (the default for a pre-existing install)
#   adopted  komodo/.adopted exists: state changes go through komodo_lib.py
#   broken   Komodo files without the marker (or the marker cannot be read):
#            state changes are refused with exit code 21
# `komodo_lib.py mode` answers the same question; tests keep the two equal.

KOMODO_WRITE_RC=0

# _komodo_path_state <path> <project-dir>
# 0 = exists, 1 = absent, 2 = cannot tell (a directory on the way is not
# searchable). Mirrors the lstat result classes used by komodo_lib.py.
_komodo_path_state() {
    local path="$1" pd="$2" parent
    if [[ -L "$path" || -e "$path" ]]; then
        return 0
    fi
    parent="${path%/*}"
    if [[ -d "$parent" && ! -x "$parent" ]]; then
        return 2
    fi
    if [[ -d "$pd" && ! -x "$pd" ]]; then
        return 2
    fi
    return 1
}

# komodo_mode -> none | adopted | broken
komodo_mode() {
    local pd="${PROJECT_DIR:-}" rel rc=0
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    _komodo_path_state "$pd/komodo/.adopted" "$pd" || rc=$?
    case "$rc" in
        0) echo "adopted"; return 0 ;;
        2) echo "broken"; return 0 ;;
    esac
    for rel in .env.komodo komodo/.env komodo/cli-key; do
        rc=0
        _komodo_path_state "$pd/$rel" "$pd" || rc=$?
        if [[ "$rc" -ne 1 ]]; then
            echo "broken"
            return 0
        fi
    done
    echo "none"
}

# Path of komodo_lib.py (VOIPBIN_KOMODO_LIB is a test-only override).
_komodo_lib_path() {
    printf '%s' "${VOIPBIN_KOMODO_LIB:-${SCRIPT_DIR:-$(dirname "${BASH_SOURCE[0]}")}/komodo_lib.py}"
}

# _komodo_run <sub-command> [args...]: run komodo_lib.py for this project.
_komodo_run() {
    local pd="${PROJECT_DIR:-}"
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    VOIPBIN_PROJECT_DIR="$pd" python3 "$(_komodo_lib_path)" "$@"
}

KOMODO_BROKEN_HINT="Komodo state is incomplete. Run: sudo ./voipbin komodo setup"

# compose_env_setup [--readonly]
# Points docker compose at the rendered Komodo copy when one exists. Without
# a copy and without a marker nothing is exported (the pre-existing install).
# Default: an unreadable copy, or a marker without a copy, is an error
# (return 21 with a message). --readonly (doctor) returns 1 for an
# unreadable copy and 2 for a marker without a copy and prints nothing.
compose_env_setup() {
    local readonly_mode=false
    [[ "${1:-}" == "--readonly" ]] && readonly_mode=true
    local pd="${PROJECT_DIR:-}" msg="" rc=0
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    local copy="$pd/.env.komodo"

    if [[ -e "$copy" || -L "$copy" ]]; then
        if [[ -r "$copy" ]]; then
            export COMPOSE_ENV_FILES=".env,.env.komodo"
            return 0
        fi
        rc=1
        msg=".env.komodo exists but cannot be read by this user. Run as the install owner or with sudo"
    else
        local state=0
        _komodo_path_state "$pd/komodo/.adopted" "$pd" || state=$?
        if [[ "$state" -ne 0 ]]; then
            return 0
        fi
        rc=2
        msg="Komodo is set up but .env.komodo is missing. Run: sudo ./voipbin komodo setup"
    fi
    if [[ "$readonly_mode" == "true" ]]; then
        return "$rc"
    fi
    log_error "$msg" >&2
    return 21
}

# compose_exec <verb> [args...]
# The only entry for compose calls that change state. none: the arguments go
# to `docker compose` unchanged. adopted: komodo_lib.py exec with the service
# names only (the value-less flags -d -f -s -v and their combinations are dropped, the verb
# fixes their meaning; any other option is refused with 1).
# broken: refused with 21.
compose_exec() {
    local verb="${1:-}"
    [[ $# -gt 0 ]] && shift
    local m
    m="$(komodo_mode)"
    case "$m" in
        adopted)
            local arg services=()
            for arg in "$@"; do
                case "$arg" in
                    # flags without a value: the verb fixes their meaning. -v is
                    # refused for down: Komodo does not remove volumes, so the
                    # caller would be told something that did not happen.
                    -v|-sv|-fsv)
                        if [[ "$verb" == "down" ]]; then
                            log_error "compose_exec: down -v is not supported with Komodo" >&2
                            return 1
                        fi
                        ;;
                    -d|-f|-s|-sf|-fs) ;;
                    -*)
                        log_error "compose_exec: option $arg is not supported with Komodo" >&2
                        return 1
                        ;;
                    *) services+=("$arg") ;;
                esac
            done
            _komodo_run exec "$verb" ${services[@]+"${services[@]}"}
            ;;
        broken)
            log_error "$KOMODO_BROKEN_HINT" >&2
            return 21
            ;;
        *)
            docker compose "$verb" "$@"
            ;;
    esac
}

# compose_ping: reachability check before anything is changed on the host.
# none: nothing to check. Prints nothing on stdout.
compose_ping() {
    local m
    m="$(komodo_mode)"
    if [[ "$m" == "none" ]]; then
        return 0
    fi
    _komodo_run ping 1>&2
}

# host_env_write KEY=VALUE...
# Writes host-derived keys. none: the historic in-place sed on .env (a key
# that is absent is left absent, failures are not fatal). adopted: the values
# go to komodo_lib.py var-set on stdin, never on a command line. broken: 21.
host_env_write() {
    local m
    m="$(komodo_mode)"
    case "$m" in
        adopted)
            local rc=0
            { printf '%s\n' "$@"; } | _komodo_run var-set 1>&2 || rc=${PIPESTATUS[1]}
            return "$rc"
            ;;
        broken)
            log_error "$KOMODO_BROKEN_HINT" >&2
            return 21
            ;;
        *)
            local pd="${PROJECT_DIR:-}" pair key val
            [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
            for pair in "$@"; do
                key="${pair%%=*}"
                val="${pair#*=}"
                sed -i "s|^${key}=.*|${key}=${val}|" "$pd/.env" || true
            done
            return 0
            ;;
    esac
}

# komodo_write_marker <name> <line>...
# Leaves a small state file next to .env (mode 600, owned by the install
# directory owner even when written by root). A failure is only a warning.
komodo_write_marker() {
    local name="$1"
    shift
    local pd="${PROJECT_DIR:-}" tmp owner
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    if ! tmp=$(umask 077 && mktemp "$pd/.${name#.}.XXXXXX" 2>/dev/null); then
        log_warn "could not record $name" >&2
        return 0
    fi
    if ! printf '%s\n' "$@" > "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        log_warn "could not record $name" >&2
        return 0
    fi
    chmod 600 "$tmp" 2>/dev/null || true
    owner=$(stat -c '%u:%g' "$pd" 2>/dev/null || true)
    if [[ -n "$owner" ]]; then
        chown "$owner" "$tmp" 2>/dev/null || true
    fi
    if ! mv -f "$tmp" "$pd/$name" 2>/dev/null; then
        rm -f "$tmp"
        log_warn "could not record $name" >&2
    fi
    return 0
}

komodo_clear_marker() {
    local pd="${PROJECT_DIR:-}"
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    rm -f "$pd/$1" 2>/dev/null || true
}

# sync_cert_vars
# The files in certs/api are the source of truth for the four certificate
# keys. Writes only the keys whose value differs from the rendered copy.
# none: nothing to do. A file this user cannot read skips all four keys with
# a warning and leaves .certs-sync-pending behind.
sync_cert_vars() {
    local m
    m="$(komodo_mode)"
    if [[ "$m" == "none" ]]; then
        return 0
    fi
    if [[ "$m" != "adopted" ]]; then
        log_error "$KOMODO_BROKEN_HINT" >&2
        return 21
    fi
    local pd="${PROJECT_DIR:-}"
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    local cert="$pd/certs/api/cert.pem" key="$pd/certs/api/privkey.pem"
    if [[ ! -f "$cert" || ! -f "$key" ]]; then
        return 0
    fi
    if [[ ! -r "$cert" || ! -r "$key" ]]; then
        log_warn "certs/api cannot be read by this user, certificate variables were not synced. Run: sudo ./voipbin start" >&2
        komodo_write_marker .certs-sync-pending "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        return 0
    fi
    local cert_b64 key_b64 pairs=() rc=0
    cert_b64=$(base64 -w0 "$cert") || return 1
    key_b64=$(base64 -w0 "$key") || return 1
    [[ "$(get_env_var "$pd/.env" API_SSL_CERT_BASE64)" == "$cert_b64" ]] || pairs+=("API_SSL_CERT_BASE64=$cert_b64")
    [[ "$(get_env_var "$pd/.env" API_SSL_PRIVKEY_BASE64)" == "$key_b64" ]] || pairs+=("API_SSL_PRIVKEY_BASE64=$key_b64")
    [[ "$(get_env_var "$pd/.env" HOOK_SSL_CERT_BASE64)" == "$cert_b64" ]] || pairs+=("HOOK_SSL_CERT_BASE64=$cert_b64")
    [[ "$(get_env_var "$pd/.env" HOOK_SSL_PRIVKEY_BASE64)" == "$key_b64" ]] || pairs+=("HOOK_SSL_PRIVKEY_BASE64=$key_b64")
    if [[ ${#pairs[@]} -eq 0 ]]; then
        komodo_clear_marker .certs-sync-pending
        return 0
    fi
    host_env_write "${pairs[@]}" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        # Rejected values (2) are not an unfinished sync: no marker.
        if [[ "$rc" -ne 2 ]]; then
            komodo_write_marker .certs-sync-pending "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        fi
        return "$rc"
    fi
    komodo_clear_marker .certs-sync-pending
    return 0
}

# komodo_write_rc_exit
# Scripts that defer a Komodo write failure (KOMODO_WRITE_RC) call this after
# their last step: a failure then ends the script with that code.
komodo_write_rc_exit() {
    if [[ "${KOMODO_WRITE_RC:-0}" -ne 0 ]]; then
        local rc="$KOMODO_WRITE_RC"
        if [[ "$rc" -eq 2 ]]; then
            log_error "A certificate value was rejected. Fix the certificate files, then run: sudo ./voipbin start" >&2
        else
            log_error "Komodo could not be updated. When Komodo is available again, run: sudo ./voipbin start" >&2
        fi
        exit "$rc"
    fi
    return 0
}

# komodo_warn_pending_markers: start-time notice for unfinished certificate
# work (see .certs-pending and .certs-sync-pending).
komodo_warn_pending_markers() {
    local pd="${PROJECT_DIR:-}"
    [[ -n "$pd" ]] || pd="$(dirname "${SCRIPT_DIR:-.}")"
    if [[ -e "$pd/.certs-pending" ]]; then
        log_warn "A certificate renewal was not applied (.certs-pending). Re-run: sudo ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>"
    fi
    if [[ -e "$pd/.certs-sync-pending" ]]; then
        log_warn "Certificate variables may be out of date (.certs-sync-pending). Run: sudo ./voipbin start"
    fi
}

# compose_hint <compose args...>
# Prints the command a user should run for a state change, for messages.
# none: the plain docker compose command line (unchanged text). Otherwise
# the CLI command, because a bare docker compose call would skip Komodo.
compose_hint() {
    local m
    m="$(komodo_mode)"
    if [[ "$m" == "none" ]]; then
        echo "docker compose $*"
        return 0
    fi
    local verb="${1:-}" arg services=()
    [[ $# -gt 0 ]] && shift
    for arg in "$@"; do
        [[ "$arg" == -* ]] || services+=("$arg")
    done
    case "$verb" in
        restart) echo "voipbin restart${services[*]:+ ${services[*]}}" ;;
        stop|down) echo "voipbin stop" ;;
        *) echo "voipbin start${services[*]:+ ${services[*]}}" ;;
    esac
}

# realm_recreate_hint: how to recreate registrar-manager. none: remove, then
# start (historic text). With Komodo one start applies the new value, so the
# two steps would print the same command twice.
realm_recreate_hint() {
    if [[ "$(komodo_mode)" == "none" ]]; then
        echo "$(compose_hint rm -fsv registrar-manager) && $(compose_hint up -d registrar-manager)"
    else
        compose_hint up -d registrar-manager
    fi
}

# host_env_read <KEY>
# Reads one host-derived key from the compose input. none: the historic
# first-match grep on .env. Otherwise the rendered copy is taken into account.
host_env_read() {
    local key="$1" m
    m="$(komodo_mode)"
    if [[ "$m" != "none" ]]; then
        get_env_var "${PROJECT_DIR}/.env" "$key"
    else
        grep "^${key}=" "$PROJECT_DIR/.env" 2>/dev/null | cut -d'=' -f2 | head -1
    fi
}

# =============================================================================
# Host IP Detection
# =============================================================================
detect_host_ip() {
    local ip=""

    # Try to get from .env first
    if [[ -n "$PROJECT_DIR" && -f "$PROJECT_DIR/.env" ]]; then
        ip=$(host_env_read HOST_EXTERNAL_IP)
    fi

    # Fallback: Try to get the IP of the default route interface
    if [[ -z "$ip" ]]; then
        if command -v ip &> /dev/null; then
            ip=$(ip route get 8.8.8.8 2>/dev/null | grep -oP 'src \K\S+' | head -1)
        fi
    fi

    # Fallback: get first non-localhost IP
    if [[ -z "$ip" ]]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    fi

    # macOS fallback
    if [[ -z "$ip" ]]; then
        ip=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)
    fi

    # Final fallback
    if [[ -z "$ip" ]]; then
        ip="127.0.0.1"
    fi

    echo "$ip"
}

# Detect current host IP (fresh detection, ignores .env)
detect_current_host_ip() {
    local ip=""

    # Try to get the IP of the default route interface
    if command -v ip &> /dev/null; then
        ip=$(ip route get 8.8.8.8 2>/dev/null | grep -oP 'src \K\S+' | head -1)
    fi

    # Fallback: get first non-localhost IP
    if [[ -z "$ip" ]]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    fi

    # macOS fallback
    if [[ -z "$ip" ]]; then
        ip=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)
    fi

    # Final fallback
    if [[ -z "$ip" ]]; then
        ip="127.0.0.1"
    fi

    echo "$ip"
}

# Get configured host IP from .env
get_configured_host_ip() {
    if [[ -n "$PROJECT_DIR" && -f "$PROJECT_DIR/.env" ]]; then
        host_env_read HOST_EXTERNAL_IP
    fi
}

# Check if host IP has changed from .env configuration
# Returns 0 if changed, 1 if same
check_ip_changed() {
    local current_ip=$(detect_current_host_ip)
    local configured_ip=$(get_configured_host_ip)

    if [[ -z "$configured_ip" ]]; then
        # No .env or no configured IP
        return 0
    fi

    if [[ "$current_ip" != "$configured_ip" ]]; then
        return 0  # Changed
    fi

    return 1  # Same
}

# Generate secondary IPs (Kamailio, RTPEngine) based on host IP
# Ensures they are in the same subnet but different from host
generate_secondary_ips() {
    local host_ip="$1"
    local prefix=$(echo "$host_ip" | cut -d'.' -f1-3)
    local host_last=$(echo "$host_ip" | cut -d'.' -f4)

    # Calculate base offset: host_last + 8 (with wrap-around)
    local base=$((host_last + 8))
    if [[ $base -gt 250 ]]; then
        base=$((host_last - 50))
        if [[ $base -lt 2 ]]; then
            base=160
        fi
    fi

    echo "KAMAILIO_EXTERNAL_IP=${prefix}.${base}"
    echo "RTPENGINE_EXTERNAL_IP=${prefix}.$((base + 1))"
}

# Update the host IP keys through the Komodo bridge (any mode but none).
# Everything but the final IP goes to stdout-free paths: the last line on
# stdout is the new Kamailio IP (the caller captures it with $(...)).
# HOST_EXTERNAL_IP is written last: the next start compares it with the
# current IP, so an interrupted write is detected and redone.
_komodo_update_env_ips() {
    local new_host_ip="$1"
    local env_file="${PROJECT_DIR}/.env"

    if [[ ! -f "$env_file" ]]; then
        log_error ".env file not found" >&2
        return 1
    fi

    # Nothing is written when Komodo cannot take the change.
    compose_ping || return $?

    local ip_pinned
    ip_pinned=$(get_env_var "$env_file" EXTERNAL_IP_PINNED)

    log_info "Updating .env with new IPs:" >&2
    log_info "  HOST_EXTERNAL_IP: $new_host_ip" >&2

    local new_kamailio_ip new_rtpengine_ip
    local pairs=()
    if [[ "${ip_pinned,,}" == "true" ]]; then
        new_kamailio_ip=$(get_env_var "$env_file" KAMAILIO_EXTERNAL_IP)
        new_rtpengine_ip=$(get_env_var "$env_file" RTPENGINE_EXTERNAL_IP)
        log_info "  KAMAILIO_EXTERNAL_IP / RTPENGINE_EXTERNAL_IP: unchanged (EXTERNAL_IP_PINNED=true)" >&2
    else
        local secondary_ips
        secondary_ips=$(generate_secondary_ips "$new_host_ip")
        new_kamailio_ip=$(echo "$secondary_ips" | grep KAMAILIO | cut -d'=' -f2)
        new_rtpengine_ip=$(echo "$secondary_ips" | grep RTPENGINE | cut -d'=' -f2)
        log_info "  KAMAILIO_EXTERNAL_IP: $new_kamailio_ip" >&2
        log_info "  RTPENGINE_EXTERNAL_IP: $new_rtpengine_ip" >&2
        pairs+=("KAMAILIO_EXTERNAL_IP=$new_kamailio_ip" "RTPENGINE_EXTERNAL_IP=$new_rtpengine_ip")
    fi

    local domain_mode
    domain_mode=$(get_domain_mode "$env_file")
    if [[ "$domain_mode" == "external" ]]; then
        log_info "External mode: skipping API_URL/WEBSOCKET_URL rewrite (operator-managed domain)" >&2
    else
        local base_domain
        base_domain=$(get_env_var "$env_file" BASE_DOMAIN)
        [[ -z "$base_domain" ]] && base_domain="voipbin.test"
        pairs+=("API_URL=https://api.${base_domain}:8443/" "WEBSOCKET_URL=wss://api.${base_domain}:8443/v1.0/ws")
    fi
    pairs+=("HOST_EXTERNAL_IP=$new_host_ip")

    host_env_write "${pairs[@]}" || return $?

    echo "$new_kamailio_ip"
}

# Update .env with new IPs
update_env_ips() {
    if [[ "$(komodo_mode)" != "none" ]]; then
        _komodo_update_env_ips "$@"
        return $?
    fi
    local new_host_ip="$1"
    local env_file="${PROJECT_DIR}/.env"

    if [[ ! -f "$env_file" ]]; then
        log_error ".env file not found"
        return 1
    fi

    # EXTERNAL_IP_PINNED=true means KAMAILIO_EXTERNAL_IP/RTPENGINE_EXTERNAL_IP
    # were set explicitly at init time (--kamailio-ip/--rtpengine-ip) —
    # typically hosting-provider-registered routed IPs, each with its own
    # gateway, that have no relationship to HOST_EXTERNAL_IP. Recomputing
    # them via the host+8 offset here would silently replace working,
    # provider-registered addresses with ones nobody owns. Only
    # HOST_EXTERNAL_IP tracks the actual host IP change in that case.
    local ip_pinned
    ip_pinned=$(get_env_var "$env_file" EXTERNAL_IP_PINNED)

    # Every log_* call in this function is redirected to stderr (>&2):
    # the final `echo "$new_kamailio_ip"` is this function's return-value
    # contract (regenerate_ip_config() captures it via command
    # substitution), and command substitution captures ALL of stdout, not
    # just the last line. Before this, regenerate_ip_config -> (this
    # function) -> generate_coredns_config fed the *entire* log transcript
    # into the CoreDNS Corefile as if it were the Kamailio IP, corrupting
    # the SIP zone on every host-IP-change regeneration — reproducible
    # against plain main, independent of EXTERNAL_IP_PINNED.
    log_info "Updating .env with new IPs:" >&2
    log_info "  HOST_EXTERNAL_IP: $new_host_ip" >&2

    # Declared here (not inside the branches below) so the function's
    # return-value contract (the final `echo "$new_kamailio_ip"`) holds on
    # both paths — bash `local` is function-scoped, not block-scoped, but a
    # variable only assigned inside a branch that never runs is simply
    # unset, not merely empty-string, which previously made the pinned
    # branch's return value leak whatever was left over from an unrelated
    # earlier variable instead of the actual (unchanged) Kamailio IP.
    local new_kamailio_ip new_rtpengine_ip

    # Case-insensitive for the same fail-closed reason as init.sh's
    # --force-reinit guard: an unexpected value must not be treated as
    # "not pinned" and silently recomputed.
    if [[ "${ip_pinned,,}" == "true" ]]; then
        # Unchanged by design (see comment above) — read the current values
        # back so callers relying on this function's return value (e.g.
        # regenerate_ip_config's CoreDNS regeneration) still get the real,
        # working IP instead of an empty string.
        new_kamailio_ip=$(get_env_var "$env_file" KAMAILIO_EXTERNAL_IP)
        new_rtpengine_ip=$(get_env_var "$env_file" RTPENGINE_EXTERNAL_IP)
        log_info "  KAMAILIO_EXTERNAL_IP / RTPENGINE_EXTERNAL_IP: unchanged (EXTERNAL_IP_PINNED=true)" >&2
    else
        # Generate new secondary IPs
        local secondary_ips=$(generate_secondary_ips "$new_host_ip")
        new_kamailio_ip=$(echo "$secondary_ips" | grep KAMAILIO | cut -d'=' -f2)
        new_rtpengine_ip=$(echo "$secondary_ips" | grep RTPENGINE | cut -d'=' -f2)
        log_info "  KAMAILIO_EXTERNAL_IP: $new_kamailio_ip" >&2
        log_info "  RTPENGINE_EXTERNAL_IP: $new_rtpengine_ip" >&2
        sed -i "s|^KAMAILIO_EXTERNAL_IP=.*|KAMAILIO_EXTERNAL_IP=$new_kamailio_ip|" "$env_file"
        sed -i "s|^RTPENGINE_EXTERNAL_IP=.*|RTPENGINE_EXTERNAL_IP=$new_rtpengine_ip|" "$env_file"
    fi

    # Update .env file (IP vars update in both modes)
    sed -i "s|^HOST_EXTERNAL_IP=.*|HOST_EXTERNAL_IP=$new_host_ip|" "$env_file"

    # Also update frontend URLs that use the host IP — composed from BASE_DOMAIN
    # (never a hardcoded literal), and skipped entirely in external mode:
    # external URLs never embed IPs, so an IP change must not clobber them.
    if [[ "$(get_domain_mode "$env_file")" == "external" ]]; then
        log_info "External mode: skipping API_URL/WEBSOCKET_URL rewrite (operator-managed domain)" >&2
    else
        local base_domain
        base_domain=$(get_env_var "$env_file" BASE_DOMAIN)
        [[ -z "$base_domain" ]] && base_domain="voipbin.test"
        sed -i "s|^API_URL=.*|API_URL=https://api.${base_domain}:8443/|" "$env_file"
        sed -i "s|^WEBSOCKET_URL=.*|WEBSOCKET_URL=wss://api.${base_domain}:8443/v1.0/ws|" "$env_file"
    fi

    echo "$new_kamailio_ip"
}

# Same as regenerate_ssl_certs for any mode but none: the four certificate
# keys go through the Komodo bridge. A failed write is not fatal here (the
# files are already new): it is remembered in KOMODO_WRITE_RC for the caller
# to end with, and .certs-sync-pending tells start to finish the sync.
_komodo_regenerate_ssl_certs() {
    local new_host_ip="$1"
    local env_file="${PROJECT_DIR}/.env"
    local cert_dir="${PROJECT_DIR}/certs/api"

    if [[ "$(get_env_var "$env_file" TLS_MODE)" == "byo" ]]; then
        log_info "TLS_MODE=byo: skipping certificate regeneration (manage certs with install-certs.sh)"
        return 0
    fi

    if ! command -v mkcert &> /dev/null; then
        log_warn "mkcert not installed, skipping certificate regeneration"
        log_warn "Install mkcert for automatic certificate updates: sudo apt install mkcert && mkcert -install"
        return 1
    fi

    mkdir -p "$cert_dir"

    log_info "Regenerating SSL certificate for IP: $new_host_ip"

    mkcert -cert-file "$cert_dir/cert.pem" -key-file "$cert_dir/privkey.pem" \
        "voipbin.test" "*.voipbin.test" "localhost" "127.0.0.1" "::1" "$new_host_ip" 2>/dev/null

    if [[ $? -ne 0 ]]; then
        log_error "Failed to generate certificate"
        return 1
    fi

    if [[ -f "$env_file" ]]; then
        local new_cert_b64 new_key_b64 write_rc=0
        new_cert_b64=$(base64 -w0 "$cert_dir/cert.pem") || return 1
        new_key_b64=$(base64 -w0 "$cert_dir/privkey.pem") || return 1

        # Hook certs use the same as API certs
        host_env_write \
            "API_SSL_CERT_BASE64=$new_cert_b64" \
            "API_SSL_PRIVKEY_BASE64=$new_key_b64" \
            "HOOK_SSL_CERT_BASE64=$new_cert_b64" \
            "HOOK_SSL_PRIVKEY_BASE64=$new_key_b64" || write_rc=$?
        if [[ "$write_rc" -ne 0 ]]; then
            komodo_write_marker .certs-sync-pending "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
            KOMODO_WRITE_RC="$write_rc"
            return 0
        fi

        log_info "SSL certificate regenerated and .env updated"
    fi

    return 0
}

# Regenerate SSL certificates with new IP and update .env
regenerate_ssl_certs() {
    if [[ "$(komodo_mode)" != "none" ]]; then
        _komodo_regenerate_ssl_certs "$@"
        return $?
    fi
    local new_host_ip="$1"
    local env_file="${PROJECT_DIR}/.env"
    local cert_dir="${PROJECT_DIR}/certs/api"

    # BYO certificates (TLS_MODE=byo) must never be overwritten by mkcert
    # regeneration. return 0, NOT 1: all call sites invoke this bare under
    # set -e, so a non-zero return would abort the caller mid-run on every
    # external-mode IP change. Same rule for every gate at a shared choke point.
    if [[ "$(get_env_var "$env_file" TLS_MODE)" == "byo" ]]; then
        log_info "TLS_MODE=byo: skipping certificate regeneration (manage certs with install-certs.sh)"
        return 0
    fi

    # Check if mkcert is available
    if ! command -v mkcert &> /dev/null; then
        log_warn "mkcert not installed, skipping certificate regeneration"
        log_warn "Install mkcert for automatic certificate updates: sudo apt install mkcert && mkcert -install"
        return 1
    fi

    # Create cert directory if needed
    mkdir -p "$cert_dir"

    log_info "Regenerating SSL certificate for IP: $new_host_ip"

    # Generate new certificate
    mkcert -cert-file "$cert_dir/cert.pem" -key-file "$cert_dir/privkey.pem" \
        "voipbin.test" "*.voipbin.test" "localhost" "127.0.0.1" "::1" "$new_host_ip" 2>/dev/null

    if [[ $? -ne 0 ]]; then
        log_error "Failed to generate certificate"
        return 1
    fi

    # Update base64-encoded certificates in .env
    if [[ -f "$env_file" ]]; then
        local new_cert_b64=$(base64 -w0 "$cert_dir/cert.pem")
        local new_key_b64=$(base64 -w0 "$cert_dir/privkey.pem")

        sed -i "s|^API_SSL_CERT_BASE64=.*|API_SSL_CERT_BASE64=$new_cert_b64|" "$env_file"
        sed -i "s|^API_SSL_PRIVKEY_BASE64=.*|API_SSL_PRIVKEY_BASE64=$new_key_b64|" "$env_file"
        # Hook certs use the same as API certs
        sed -i "s|^HOOK_SSL_CERT_BASE64=.*|HOOK_SSL_CERT_BASE64=$new_cert_b64|" "$env_file"
        sed -i "s|^HOOK_SSL_PRIVKEY_BASE64=.*|HOOK_SSL_PRIVKEY_BASE64=$new_key_b64|" "$env_file"

        log_info "SSL certificate regenerated and .env updated"
    fi

    return 0
}

# Same as regenerate_ip_config for any mode but none: declarations are split
# from assignments and each step passes its failure on, so an unavailable
# Komodo stops the run before the new IP is used anywhere.
_komodo_regenerate_ip_config() {
    local current_ip configured_ip new_kamailio_ip
    current_ip=$(detect_current_host_ip)
    configured_ip=$(get_configured_host_ip)

    if [[ "$current_ip" == "$configured_ip" ]]; then
        log_info "Host IP unchanged: $current_ip"
        return 1
    fi

    log_warn "Host IP changed: $configured_ip -> $current_ip"

    # Update the host keys and get the new Kamailio IP
    new_kamailio_ip=$(update_env_ips "$current_ip") || return $?

    if [[ "$(get_domain_mode "$PROJECT_DIR/.env")" == "internal" ]]; then
        generate_coredns_config "$current_ip" "$PROJECT_DIR/config/coredns" "$new_kamailio_ip" || return $?
        log_info "CoreDNS configuration regenerated"
    else
        log_info "External mode: operator DNS may need updating (HOST_EXTERNAL_IP changed)"
    fi

    regenerate_ssl_certs "$current_ip" || return $?

    return 0
}

# Full IP regeneration: detect current IP, update .env, regenerate CoreDNS and certs
regenerate_ip_config() {
    if [[ "$(komodo_mode)" != "none" ]]; then
        _komodo_regenerate_ip_config "$@"
        return $?
    fi
    local current_ip=$(detect_current_host_ip)
    local configured_ip=$(get_configured_host_ip)

    if [[ "$current_ip" == "$configured_ip" ]]; then
        log_info "Host IP unchanged: $current_ip"
        return 1
    fi

    log_warn "Host IP changed: $configured_ip -> $current_ip"

    # Update .env and get new Kamailio IP
    local new_kamailio_ip=$(update_env_ips "$current_ip")

    # Regenerate CoreDNS config (internal mode only — external mode deploys no
    # coredns, and writing .test zones onto an external tree is confusing residue)
    if [[ "$(get_domain_mode "$PROJECT_DIR/.env")" == "internal" ]]; then
        generate_coredns_config "$current_ip" "$PROJECT_DIR/config/coredns" "$new_kamailio_ip"
        log_info "CoreDNS configuration regenerated"
    else
        log_info "External mode: operator DNS may need updating (HOST_EXTERNAL_IP changed)"
    fi

    # Regenerate SSL certificates
    regenerate_ssl_certs "$current_ip"

    return 0
}

# =============================================================================
# CoreDNS Configuration
# =============================================================================
# NOTE: api-manager/square-admin/square-meet/square-talk no longer have fixed
# 10.100.0.x addresses (removed in Phase 1 of the horizontal-scale-architecture
# design, docs/plans/2026-07-05 in voipbin/sandbox) — DNS below resolves web-facing domains to the
# HOST's external IP; Docker port publishing (0.0.0.0:PORT:80/443) handles the
# routing to whichever container is currently running that service.

generate_coredns_config() {
    local host_ip="$1"
    local config_dir="${2:-$PROJECT_DIR/config/coredns}"
    local kamailio_ip="${3:-$host_ip}"  # Kamailio needs dedicated IP for SIP
    local corefile="$config_dir/Corefile"

    # Create directory
    mkdir -p "$config_dir"

    # Remove if it's a directory (Docker creates dir if file doesn't exist at mount time)
    if [[ -d "$corefile" ]]; then
        rm -rf "$corefile"
    fi

    cat > "$corefile" << EOF
# CoreDNS configuration for VoIPBin Install
# Auto-generated - do not edit directly
#
# Web Services (resolve to host IP, Docker port mapping handles routing):
#   http://admin.voipbin.test       -> $host_ip:80
#   https://api.voipbin.test        -> $host_ip:8443
#   http://meet.voipbin.test:3004   -> $host_ip:3004
#   http://talk.voipbin.test:3005   -> $host_ip:3005
#
# SIP Services (resolve to Kamailio's dedicated external IP):
#   sip.voipbin.test                -> $kamailio_ip
#   pstn.voipbin.test               -> $kamailio_ip
#   trunk.voipbin.test              -> $kamailio_ip
#   *.reg.voipbin.test               -> $kamailio_ip

# Web services - resolve to host IP (Docker handles port mapping)
api.voipbin.test {
    template IN A {
        answer "api.voipbin.test 60 IN A $host_ip"
    }
    template IN AAAA {
        rcode NOERROR
    }
}

admin.voipbin.test {
    template IN A {
        answer "admin.voipbin.test 60 IN A $host_ip"
    }
    template IN AAAA {
        rcode NOERROR
    }
}

meet.voipbin.test {
    template IN A {
        answer "meet.voipbin.test 60 IN A $host_ip"
    }
    template IN AAAA {
        rcode NOERROR
    }
}

talk.voipbin.test {
    template IN A {
        answer "talk.voipbin.test 60 IN A $host_ip"
    }
    template IN AAAA {
        rcode NOERROR
    }
}

# SIP services and catch-all - resolve to Kamailio's dedicated IP
voipbin.test {
    template IN A {
        answer "{{ .Name }} 60 IN A $kamailio_ip"
    }
    template IN AAAA {
        rcode NOERROR
    }
}

. {
    forward . 8.8.8.8 8.8.4.4
    cache 30
}
EOF
}

# =============================================================================
# Caddy Reverse Proxy Configuration (VOIP-1325)
# =============================================================================
# External mode's default (no reverse proxy) exposes admin/meet/talk/api via
# Docker's published host ports (:3003/:3004/:3005/:8443). That is a
# hard requirement for operators who front the stack with their own web
# proxy (design note, README.md), but it is the wrong shape for standing
# the sandbox in as a full production origin behind a plain DNS A record,
# where customers expect port-less https://admin.<domain> URLs. Caddy fills
# that gap for --web-reverse-proxy installs only; it is not part of the
# default install (design §2.6 does not gate on it, this function is only
# ever called when WEB_REVERSE_PROXY=true).
#
# api-manager already terminates TLS internally with the same operator
# certificate (API_SSL_CERT_BASE64/API_SSL_PRIVKEY_BASE64), so Caddy proxies
# to it over HTTPS with real verification rather than
# tls_insecure_skip_verify (which would let anything that can win a name
# race for api-manager on the shared compose network MITM every API
# request, including bearer tokens):
#   - tls_server_name pins the verification name to api.<domain>, since the
#     cert covers that name, not the Docker service name "api-manager".
#   - tls_trust_pool pins trust to the operator's own certificate
#     file instead of Caddy's public root store. install-certs.sh's
#     validate_cert() only checks key match/SAN coverage/expiry, not chain
#     of trust — a self-signed or internal-CA BYO cert is a fully
#     supported install (round 2 review, HIGH-A: tls_server_name alone
#     verifies against the public root store and 502s every request for
#     exactly that class of cert). A self-signed leaf works as its own
#     trusted root here; a publicly-issued fullchain supplies the
#     intermediate the leaf still needs to chain to.
# admin/meet/talk are plain HTTP internally (see docker-compose.yml), so
# those three proxy over HTTP with no TLS involved.
#
# hook.<domain> receives channel webhooks. Only /v1.0/conversation/ goes to
# hook-manager, over HTTPS like api-manager (it serves the same certificate,
# verified under the api name so a certificate without the hook name still
# works on the upstream side); every other path answers 404.
# auto_https disable_certs keeps Caddy from asking a public CA for a name the
# operator's certificate does not cover. The log filter cuts what follows
# /v1.0/conversation/ from logged request URIs, because a KakaoTalk webhook
# URL carries a secret and Caddy logs the request when the upstream fails.
generate_caddy_config() {
    local base_domain="$1"
    local config_dir="${2:-$PROJECT_DIR/config/caddy}"
    # certs_dir is a path AS SEEN INSIDE the Caddy container (docker-compose.yml
    # mounts ./certs at /certs there), not a host filesystem path - the
    # Caddyfile this writes is read by the containerized Caddy process.
    local certs_dir="${3:-/certs}"
    local caddyfile="$config_dir/Caddyfile"

    mkdir -p "$config_dir"

    if [[ -d "$caddyfile" ]]; then
        rm -rf "$caddyfile"
    fi

    # Indented with tabs (not spaces) to match `caddy fmt`'s expected style -
    # a space-indented Caddyfile is functionally fine but logs a spurious
    # "Caddyfile input is not formatted" warning on every container start.
    cat > "$caddyfile" << EOF
# Caddy reverse proxy for VoIPBin Install (VOIP-1325)
# Auto-generated - do not edit directly
#
# Terminates TLS with the operator-provided BYO certificate and routes by
# Host header to the internal service, so api/admin/meet/talk/hook are
# reachable on the standard 443 port with no per-service port suffix.
{
	auto_https disable_certs
	log default {
		format filter {
			wrap json
			fields {
				request>uri regexp "(?i)(/+v1\.0/+conversation/+).*" "\${1}REDACTED"
			}
		}
	}
}

api.$base_domain {
	tls $certs_dir/api/cert.pem $certs_dir/api/privkey.pem

	reverse_proxy https://api-manager:443 {
		transport http {
			tls_server_name api.$base_domain
			tls_trust_pool file $certs_dir/api/cert.pem
		}
	}
}

admin.$base_domain {
	tls $certs_dir/api/cert.pem $certs_dir/api/privkey.pem

	reverse_proxy http://square-admin:80
}

meet.$base_domain {
	tls $certs_dir/api/cert.pem $certs_dir/api/privkey.pem

	reverse_proxy http://square-meet:80
}

talk.$base_domain {
	tls $certs_dir/api/cert.pem $certs_dir/api/privkey.pem

	reverse_proxy http://square-talk:80
}

hook.$base_domain {
	tls $certs_dir/api/cert.pem $certs_dir/api/privkey.pem

	handle /v1.0/conversation/* {
		reverse_proxy https://hook-manager:443 {
			transport http {
				tls_server_name api.$base_domain
				tls_trust_pool file $certs_dir/api/cert.pem
			}
		}
	}

	handle {
		respond 404
	}
}
EOF
}

# =============================================================================
# DNS Fallback / Upstream Capture (VOIP-1285)
# =============================================================================
# Overridable so bats can point these at a temp dir instead of real /etc
# and /run (both normally require root to write).
RESOLV_CONF="${RESOLV_CONF:-/etc/resolv.conf}"
RESOLV_UPSTREAMS="${RESOLV_UPSTREAMS:-/etc/resolv.conf.voipbin-upstreams}"
SYSTEMD_RESOLVE_CONF="${SYSTEMD_RESOLVE_CONF:-/run/systemd/resolve/resolv.conf}"

# _filter_and_dedupe_nameservers: reads nameserver IPs on stdin (one per
# line), drops loopback/link-local/IPv6-loopback entries, dedupes, caps at 2.
_filter_and_dedupe_nameservers() {
    # fe[89ab] covers the full fe80::/10 link-local block (first 10 bits
    # fixed), not just the literal "fe80:" prefix.
    grep -viE '^(127\.|169\.254\.|::1$|fe[89ab])' | awk '!seen[$0]++' | head -n 2
}

# capture_dns_upstreams <initial|refresh>
# Captures upstream (non-CoreDNS) nameservers into $RESOLV_UPSTREAMS, for use
# as a fallback chain so a downed CoreDNS container doesn't take down all
# host DNS resolution.
#
# initial: systemd-resolved live file -> plain resolv.conf -> hardcoded
#          Corefile-forward targets. Only correct before this script has
#          ever rewritten $RESOLV_CONF.
# refresh: systemd-resolved live file -> hardcoded Corefile-forward targets.
#          Deliberately skips "read $RESOLV_CONF" — at refresh time that
#          file is our own previously-generated output, so re-reading it
#          would just recover the (possibly now-stale) previous fallback
#          instead of finding a new upstream.
capture_dns_upstreams() {
    local mode="$1"
    local upstreams=""

    if [[ -f "$SYSTEMD_RESOLVE_CONF" ]]; then
        upstreams=$(grep -E '^nameserver[[:space:]]+' "$SYSTEMD_RESOLVE_CONF" \
            | awk '{print $2}' | _filter_and_dedupe_nameservers)
    fi

    if [[ -z "$upstreams" && "$mode" == "initial" && -f "$RESOLV_CONF" ]]; then
        upstreams=$(grep -E '^nameserver[[:space:]]+' "$RESOLV_CONF" \
            | awk '{print $2}' | _filter_and_dedupe_nameservers)
    fi

    if [[ -z "$upstreams" ]]; then
        # Same trust boundary as generate_coredns_config's "forward" target —
        # a hardcoded literal, not a read-back of a generated Corefile.
        upstreams=$'8.8.8.8\n8.8.4.4'
    fi

    printf '%s\n' "$upstreams" > "$RESOLV_UPSTREAMS"
}

# write_resolv_conf_with_fallback: writes $RESOLV_CONF as
#   nameserver 127.0.0.1 (CoreDNS)
#   nameserver <upstream-1>      (from $RESOLV_UPSTREAMS, up to 2)
#   nameserver <upstream-2>
#   options timeout:1 attempts:2
# capture_dns_upstreams must have been called at least once before this
# (directly, or in an earlier run whose state file still exists).
write_resolv_conf_with_fallback() {
    local upstream_lines=""
    if [[ -f "$RESOLV_UPSTREAMS" ]]; then
        # Defense in depth: cap at 2 here too (not just at capture time in
        # _filter_and_dedupe_nameservers), so 127.0.0.1 + these never
        # exceeds glibc's MAXNS=3 even if $RESOLV_UPSTREAMS ever ends up
        # with extra lines (manual edit, future capture-path bug, etc.).
        upstream_lines=$(head -n 2 "$RESOLV_UPSTREAMS" | sed 's/^/nameserver /')
    fi

    # Cleanup/restart of systemd-resolved or NetworkManager (run by the
    # caller before this, see setup-dns.sh) can recreate $RESOLV_CONF as a
    # symlink (e.g. back to /run/systemd/resolve/stub-resolv.conf). Unlink
    # first so `cat >` replaces it instead of writing through the symlink.
    rm -f "$RESOLV_CONF"
    {
        echo "# VoIPBin Install - DNS via CoreDNS"
        echo "# CoreDNS handles *.voipbin.test locally and forwards others upstream."
        echo "# Fallback nameservers below are used if CoreDNS is unreachable."
        echo "# To restore: sudo ./scripts/setup-dns.sh --uninstall"
        echo "nameserver 127.0.0.1"
        [[ -n "$upstream_lines" ]] && echo "$upstream_lines"
        echo "options timeout:1 attempts:2"
    } > "$RESOLV_CONF"
}

# =============================================================================
# Compose Project Name Derivation
# =============================================================================
# Shared by setup-host.sh, setup-voip-network.sh, start.sh, and doctor.sh so a
# renamed checkout directory (e.g. sandbox -> install) derives a
# consistent Compose project name everywhere, instead of some places
# hardcoding the literal "sandbox".
#
# Mirrors docker compose's own derivation: COMPOSE_PROJECT_NAME when set
# (compose honors it too), else the project directory's basename. Real
# compose (v2) does NOT sanitize an explicit COMPOSE_PROJECT_NAME — it
# hard-errors on invalid values — so an override is validated and used as-is.
# Only the directory-basename derivation is normalized to compose's rules
# (lowercase, keep only [a-z0-9_-], strip leading chars until it starts with
# [a-z0-9]).
#
# Exit codes distinguish the two failure modes so callers can print an
# accurate message instead of guessing:
#   2 - an explicit COMPOSE_PROJECT_NAME is set but invalid
#   1 - no override is set and the directory basename filtered down to
#       nothing (e.g. "---" or "!!!"); still fails loudly rather than
#       silently producing an empty project name
derive_compose_project_name() {
    if [[ -n "${COMPOSE_PROJECT_NAME:-}" ]]; then
        [[ "$COMPOSE_PROJECT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || return 2
        printf '%s' "$COMPOSE_PROJECT_NAME"
        return 0
    fi
    local derived
    derived=$(basename "$PROJECT_DIR" \
        | tr '[:upper:]' '[:lower:]' \
        | tr -cd 'a-z0-9_-' \
        | sed 's/^[-_]*//')
    [[ -n "$derived" ]] || return 1
    printf '%s' "$derived"
}

# =============================================================================
# OS Detection
# =============================================================================
detect_os() {
    case "$(uname -s)" in
        Linux*)  echo "linux" ;;
        Darwin*) echo "macos" ;;
        *)       echo "unknown" ;;
    esac
}

# =============================================================================
# Dedicated asterisk-registrar realtime DB user (VOIP-1328)
# =============================================================================

# provision_asterisk_db_user <db-container>
# Idempotently creates/grants the dedicated MySQL user that
# asterisk-registrar's res_config_mysql realtime client authenticates as,
# configured via DATABASE_ASTERISK_USERNAME/PASSWORD in $PROJECT_DIR/.env.
# No-op (returns 0) when the configured username is absent or still "root" -
# matching docker-compose.yml's ${DATABASE_ASTERISK_USERNAME:-root} default,
# so pre-VOIP-1328 installs are unaffected until they opt in.
#
# This is the SINGLE implementation shared by init_database.sh, migrate.sh,
# and start.sh (VOIP-1328 review finding: three independently-written copies
# had already started drifting). Callers must set PROJECT_DIR before calling
# and must `source common.sh` for get_env_var()/log_error()/log_info().
# Safe to call on every run (start.sh calls it unconditionally, not gated on
# "was the DB already initialized", so an operator who adds these two vars
# to an EXISTING install's .env and re-runs `start` actually gets the user
# provisioned — a prior gap where it silently never ran).
#
# mysql_native_password (rather than MySQL 8's caching_sha2_password
# default) is deliberate: it was the original working theory for the
# VOIP-1328 realtime-auth failures. The actual root cause turned out to be
# unrelated (VOIP-1332: password truncation, see below), but keeping
# mysql_native_password is still reasonable defensive practice against
# caching_sha2's more complex handshake with older libmariadb3/libmysqlclient
# builds. Do not drop this clause in a future cleanup without re-verifying
# against a real asterisk-registrar first.
#
# The username/password are validated before being interpolated into
# single-quoted SQL: init.sh's generated default is a safe hex string, but
# a hand-edited .env is not guaranteed to be, and this runs as MySQL root.
# The SQL is piped via stdin to `docker exec -i`, never placed on the argv,
# so the password does not leak through `ps aux`.
provision_asterisk_db_user() {
    local db_container="$1"
    # VOIP-1328 review round 2, LOW-1: fail with a diagnosable message
    # instead of an opaque "unbound variable" abort under set -u if a
    # caller forgets to set PROJECT_DIR before calling this.
    local env_file="${PROJECT_DIR:?provision_asterisk_db_user requires PROJECT_DIR to be set}/.env"
    local mysql_in_db='exec mysql -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}"'

    local asterisk_db_user
    asterisk_db_user="$(get_env_var "$env_file" DATABASE_ASTERISK_USERNAME)"
    asterisk_db_user="${asterisk_db_user:-root}"
    if [ "$asterisk_db_user" == "root" ]; then
        return 0
    fi

    if [[ ! "$asterisk_db_user" =~ ^[A-Za-z0-9_]{1,32}$ ]]; then
        log_error "DATABASE_ASTERISK_USERNAME ('$asterisk_db_user') contains characters outside [A-Za-z0-9_] - refusing to run as MySQL root with an unvalidated value. Fix it (in .env; on a Komodo install in the Komodo Variable VOIPBIN__DATABASE_ASTERISK_USERNAME, not in .env)."
        return 1
    fi

    local root_password asterisk_db_password
    root_password="$(get_env_var "$env_file" MYSQL_ROOT_PASSWORD)"
    asterisk_db_password="$(get_env_var "$env_file" DATABASE_ASTERISK_PASSWORD)"
    # VOIP-1328 review round 2, LOW-3: no further fallback to a literal
    # "root_password" string here - docker-compose.yml's own
    # ${DATABASE_ASTERISK_PASSWORD:-${MYSQL_ROOT_PASSWORD}} resolves to an
    # EMPTY string in this same edge case (neither var set), not that
    # literal, so a hardcoded fallback here would silently diverge from
    # what the container actually authenticates with. An empty result falls
    # straight into the empty-password rejection below instead.
    asterisk_db_password="${asterisk_db_password:-$root_password}"
    if [[ -z "$asterisk_db_password" || "$asterisk_db_password" == *"'"* || "$asterisk_db_password" == *'\'* ]]; then
        log_error "DATABASE_ASTERISK_PASSWORD is empty or contains a quote/backslash character - refusing to run as MySQL root with an unvalidated value. Fix it (in .env; on a Komodo install in the Komodo Variable VOIPBIN__DATABASE_ASTERISK_PASSWORD, not in .env)."
        return 1
    fi

    # VOIP-1332: asterisk-registrar's res_config_mysql.c stores the password
    # in a fixed `char pass[50]` buffer and copies into it with
    # ast_copy_string(), which SILENTLY truncates (not an error) at 49
    # usable chars. init.sh now generates a short-enough password by
    # default (generate_random_key_short()), but this runs on every
    # `start.sh` for pre-VOIP-1332 installs too, whose .env may still hold
    # an old 64-char value (or the 64-char MYSQL_ROOT_PASSWORD fallback
    # above) - provision the DB with the SAME truncated value Asterisk will
    # actually send, so the two can never drift out of sync again. Already
    # confirmed safe post-quote-check: truncating a string with no quote/
    # backslash characters cannot introduce one.
    asterisk_db_password="${asterisk_db_password:0:49}"

    log_info "Provisioning dedicated realtime DB user: $asterisk_db_user"
    local sql="CREATE USER IF NOT EXISTS '${asterisk_db_user}'@'%' IDENTIFIED WITH mysql_native_password BY '${asterisk_db_password}'; ALTER USER '${asterisk_db_user}'@'%' IDENTIFIED WITH mysql_native_password BY '${asterisk_db_password}'; GRANT SELECT, INSERT, UPDATE, DELETE ON asterisk.* TO '${asterisk_db_user}'@'%'; FLUSH PRIVILEGES;"
    local sql_out
    if ! sql_out="$(printf '%s' "$sql" | docker exec -i "$db_container" sh -c "$mysql_in_db" root 2>&1)"; then
        log_error "Failed to provision dedicated DB user '$asterisk_db_user' - asterisk-registrar realtime auth WILL FAIL until this is fixed and re-run:"
        echo "$sql_out" | grep -v "Using a password" >&2 || true
        return 1
    fi
}

# =============================================================================
# Internal VoIP Network Interfaces (VOIP-1331)
# =============================================================================

# voip_internal_interfaces_ok
# True (0) only when BOTH kamailio-int and rtpengine-int exist, neither is a
# legacy pre-VOIP-1331 macvlan interface, AND each one's bridge-side "-br"
# veth peer is still enslaved to a bridge (has a `master`). kamailio-int/
# rtpengine-int used to be macvlan interfaces with the compose bridge itself
# as their parent - that has a kernel-level asymmetry where new inbound TCP
# connections from other bridge ports (containers) to the macvlan child are
# silently dropped (confirmed via tcpdump against a real bare-metal
# deployment), which broke asterisk-call's outbound INVITE to Kamailio
# while SIP registration kept working (opposite traffic direction). Fixed
# by switching to veth pairs (see setup-voip-network.sh's
# create_internal_interfaces()).
#
# The master check (VOIP-1331 review round 3, HIGH) matters because, unlike
# macvlan (destroyed automatically by the kernel when its parent bridge
# disappears), a veth pair survives `docker compose down`/`voipbin> clean`
# orphaned, with the bridge-side peer's `master` cleared - reachable via
# this repo's own documented clean-then-start cycle, since a recreated
# compose network gets a new bridge name. Without this check, an orphaned
# but still-present-with-correct-IP veth pair would report "ok" while
# Kamailio/RTPEngine are actually cut off from every container.
#
# Shared by doctor.sh/setup-host.sh/start.sh so their "already configured,
# skip" gates agree on what counts as configured - an existence-only check
# would treat a host that already ran the pre-VOIP-1331 script (or whose
# bridge was since recreated) as done and never call setup-voip-network.sh
# again, silently leaving the interface broken.
voip_internal_interfaces_ok() {
    local iface peer
    for iface in kamailio-int rtpengine-int; do
        ip link show "$iface" &>/dev/null || return 1
        ip -d link show "$iface" 2>/dev/null | grep -q 'macvlan' && return 1
        peer="${iface%-int}-br"
        ip link show "$peer" 2>/dev/null | grep -q 'master' || return 1
    done
    return 0
}

# Resolves a docker image ref (name:tag or name@digest) to its registry
# manifest digest ("sha256:<64hex>"), preferring linux/amd64 for a
# multi-platform manifest list. Extracted from generate-versions-lock.sh's
# original resolve_digest() (unchanged there - this is a new shared copy,
# not a refactor of that already-reviewed script) so other scripts (e.g.
# bump-image-digest.sh, used by CI to resolve the digest of an image it just
# pushed) don't duplicate the manifest-parsing logic. Returns non-zero and
# prints nothing on any failure (unreachable registry, unknown ref, no
# linux/amd64 platform in a multi-arch list).
resolve_image_digest() {
    local ref="$1"

    docker manifest inspect -v "$ref" 2>/dev/null | python3 -c '
import json, sys

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)

# Single-platform image: a dict with Descriptor. Multi-platform manifest list:
# a list of per-platform entries. Prefer linux/amd64 for the latter.
if isinstance(data, dict):
    digest = data.get("Descriptor", {}).get("digest", "")
else:
    digest = ""
    for entry in data:
        desc = entry.get("Descriptor", {})
        platform = desc.get("platform", {})
        if platform.get("os") == "linux" and platform.get("architecture") == "amd64":
            digest = desc.get("digest", "")
            break
    if not digest and data:
        digest = data[0].get("Descriptor", {}).get("digest", "")

if not digest.startswith("sha256:"):
    sys.exit(1)
print(digest)
'
}

# Acquires an exclusive flock on fd 9 (which the CALLER must already have
# open, via a subshell's closing-paren redirect - see usage below), so two
# concurrent invocations touching the SAME target file serialize instead of
# racing. Blocks up to <timeout> seconds; returns 0 once acquired.
#
# Why this exists (VOIP-1334): bump-image-digest.sh/sync-compose-images.sh
# each do read-JSON -> mutate in memory -> write to a FIXED-name temp file
# -> os.replace(), with no locking. That's safe against a killed/interrupted
# writer (the atomic rename), but NOT against two writers running at once:
# the second process can read stale data (before the first's write lands),
# then overwrite the first's change when it writes back its own full
# snapshot - a silent lost update, not a crash. This became a real risk
# once CircleCI started allowing many bin-*-manager services to each
# independently SSH-deploy (and thus bump-image-digest.sh) to the same
# production host, where a monorepo commit touching several services'
# directories can trigger several approvals/deploys close together.
#
# fd-based (not a "run this command under lock" wrapper) so the critical
# section can stay written exactly as it already is - a `python3 - ... <<
# 'PYEOF'` heredoc - rather than being extracted into a separate script
# file just to be exec'd under `flock command args...`; a heredoc's target
# command is fixed at parse time, so it can't be forwarded through a
# generic wrapper's "$@" the way a plain argv could.
#
# Locks a SEPARATE "<target-path>.flock" file, never the target itself -
# a lock file that failed to unlock (crash mid-hold) must never look like
# a stale/corrupt target to some future reader, and creating the lock file
# must not require the target to already exist.
#
# Usage (the subshell scopes a failure's `exit` to itself, not the whole
# script, and its own exit status still propagates out to trip the outer
# script's `set -e` on failure, same as any other failing command):
#   (
#       acquire_file_lock "$LOCK_FILE" 30 || exit $?
#       python3 - "$LOCK_FILE" ... <<'PYEOF'
#       ...
#       PYEOF
#   ) 9>"$LOCK_FILE.flock"
acquire_file_lock() {
    local target="$1"
    local timeout="$2"

    if ! command -v flock &> /dev/null; then
        log_warn "flock not found - proceeding WITHOUT concurrency protection for $target"
        return 0
    fi

    if ! flock -w "$timeout" 9; then
        log_error "Timed out after ${timeout}s waiting for a lock on $target"
        log_error "(held by a concurrent run against the same file - it should release on"
        log_error "its own; retry once it finishes, or investigate if this persists)"
        return 1
    fi
}

# =============================================================================
# Service-owned schema state (start.sh, doctor.sh, init_database.sh)
# =============================================================================
#
# The services own the bin_manager schema: each applies its own embedded
# migrations on start and records them in <prefix>_schema_migrations
# (golang-migrate: one row, columns version/dirty). The installer only
# creates the empty databases and runs the asterisk (PJSIP) Alembic stream.
#
# A service counts as "applied" when its version table exists, holds exactly
# one row and that row has dirty=0. A missing table, an empty table (created
# on open before anything is applied, or emptied by `force`) and dirty=1
# (in progress or failed) are all "not applied".
#
# Every function below returns explicit codes and is meant to be called from
# an `if` or `||` context so `set -e` callers never die on a "no" answer.

# timeline-manager is deliberately not listed, although it applies its own
# MySQL migrations (version table timeline_schema_migrations, set up only when
# its DATABASE_DSN is configured). This list is read by the start.sh schema
# gate and by doctor, and common.sh arrives with a git pull while an existing
# install's live docker-compose.yml does not (it is never rewritten). Listing
# timeline-manager would make the gate wait out SCHEMA_GATE_TIMEOUT_SECONDS on
# every start, and doctor report it as unapplied, on any install whose compose
# file has no DATABASE_DSN for it yet. A dirty timeline_schema_migrations table
# is still found: schema_table_status also reads every table ending in
# schema_migrations. Add it here (and extend check-schema-table-list.sh to read
# bin-timeline-manager/migrations/mysql/embed.go) once installs without the
# DSN no longer need to be supported. poppy-manager is listed although an older
# live compose file lacks it: 'update all' already refuses such a file (the lock
# pins an image it never references).
#
# "<version-table>:<compose-service>" for every service that ships embedded
# migrations. Plain array assignment (no declare) so that sourcing this file
# from inside a function (the bats loaders) still yields a global.
SERVICE_SCHEMA_TABLES=(
    "agent_schema_migrations:agent-manager"
    "ai_schema_migrations:ai-manager"
    "billing_schema_migrations:billing-manager"
    "call_schema_migrations:call-manager"
    "campaign_schema_migrations:campaign-manager"
    "contact_schema_migrations:contact-manager"
    "conference_schema_migrations:conference-manager"
    "conversation_schema_migrations:conversation-manager"
    "customer_schema_migrations:customer-manager"
    "direct_schema_migrations:direct-manager"
    "email_schema_migrations:email-manager"
    "flow_schema_migrations:flow-manager"
    "interpret_schema_migrations:interpret-manager"
    "message_schema_migrations:message-manager"
    "number_schema_migrations:number-manager"
    "outdial_schema_migrations:outdial-manager"
    "pipecat_schema_migrations:pipecat-manager"
    "poppy_schema_migrations:poppy-manager"
    "push_schema_migrations:push-manager"
    "queue_schema_migrations:queue-manager"
    "registrar_schema_migrations:registrar-manager"
    "route_schema_migrations:route-manager"
    "schedule_schema_migrations:schedule-manager"
    "storage_schema_migrations:storage-manager"
    "tag_schema_migrations:tag-manager"
    "talk_schema_migrations:talk-manager"
    "transcribe_schema_migrations:transcribe-manager"
    "tts_schema_migrations:tts-manager"
    "webchat_schema_migrations:webchat-manager"
)

# Matches log lines that show a service stopping because a credential or key
# is not configured (the only crash reason that ends the schema gate early).
SCHEMA_GATE_KEY_MISSING='Check TTS provider credentials|(credential|api[_ -]?key|token|secret).{0,80}(missing|not set|empty|required|invalid)'

# Matches log lines that show a migration or connection problem. A recent log
# window containing any of these never counts as a missing-key crash. Plain
# "migrations applied" / "no pending migrations" lines do not match.
SCHEMA_GATE_CRASH_EXCLUDE='migrat[a-z]*.{0,60}(fail|error|dirty)|could not (run|apply) migrat|dirty database|too many connections|error 1[0-9]{3}|connection refused'

# The mysql client reads the root password from the CONTAINER environment so
# it never appears on the host argv. The SQL text is passed as $1.
SCHEMA_MYSQL_IN_DB='exec mysql -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}" -N -e "$1"'

# schema_mysql <db-container> <sql>
# Prints the result rows (tab separated, no header). Non-zero when the query
# or the exec itself fails.
schema_mysql() {
    local container="$1" sql="$2"
    docker exec "$container" sh -c "$SCHEMA_MYSQL_IN_DB" root "$sql" 2>/dev/null
}

# schema_service_table_in_list
# Prints the quoted, comma separated table names for an SQL IN (...) list.
schema_service_table_in_list() {
    local entry out=""
    for entry in "${SERVICE_SCHEMA_TABLES[@]}"; do
        out+="${out:+,}'${entry%%:*}'"
    done
    printf '%s' "$out"
}

# schema_service_for_table <table>
# Prints the compose service that owns the table, or the table name itself
# when it is not in SERVICE_SCHEMA_TABLES.
schema_service_for_table() {
    local table="$1" entry
    for entry in "${SERVICE_SCHEMA_TABLES[@]}"; do
        if [ "${entry%%:*}" = "$table" ]; then
            printf '%s' "${entry#*:}"
            return 0
        fi
    done
    printf '%s' "$table"
}

# schema_table_status <db-container>
# Prints "<table>\t<rows>\t<dirty-rows>" for every existing version table: the
# exact names in SERVICE_SCHEMA_TABLES plus any other table ending in
# schema_migrations (so an unlisted dirty table is still seen). Existing
# tables are listed first and only those are SELECTed, because a session
# stops at the first error for a table that does not exist yet. Returns 1
# when a query fails.
schema_table_status() {
    local container="$1" listing name union="" part
    # Only tables that have a "dirty" column are listed, so an unrelated table
    # whose name merely ends in schema_migrations cannot break the combined
    # status query.
    listing="$(schema_mysql "$container" "SELECT DISTINCT TABLE_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='bin_manager' AND COLUMN_NAME='dirty' AND (TABLE_NAME IN ($(schema_service_table_in_list)) OR TABLE_NAME LIKE '%schema\\_migrations') ORDER BY TABLE_NAME;")" || return 1
    while IFS= read -r name; do
        [[ "$name" =~ ^[A-Za-z0-9_]+$ ]] || continue
        part="SELECT '$name' AS t, COUNT(*) AS c, COALESCE(SUM(dirty),0) AS d FROM bin_manager.\`$name\`"
        union+="${union:+ UNION ALL }$part"
    done <<< "$listing"
    [ -n "$union" ] || return 0
    schema_mysql "$container" "$union;" || return 1
}

# schema_table_applied <table> <status-text>
# 0 when the status text (schema_table_status output) shows the table with
# exactly one row and dirty=0.
schema_table_applied() {
    local want="$1" status="$2" t c d
    while IFS=$'\t' read -r t c d; do
        if [ "$t" = "$want" ] && [ "$c" = "1" ] && [ "$d" = "0" ]; then
            return 0
        fi
    done <<< "$status"
    return 1
}

# schema_unapplied_services <status-text>
# Prints the comma separated compose services that are not applied.
schema_unapplied_services() {
    local status="$1" entry out=""
    for entry in "${SERVICE_SCHEMA_TABLES[@]}"; do
        if ! schema_table_applied "${entry%%:*}" "$status"; then
            out+="${out:+,}${entry#*:}"
        fi
    done
    printf '%s' "$out"
}

# schema_dirty_services <status-text>
# Prints the comma separated owners (service, or table name when unlisted) of
# every version table with a dirty row.
schema_dirty_services() {
    local status="$1" t c d out=""
    while IFS=$'\t' read -r t c d; do
        [ -n "$t" ] || continue
        if [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -gt 0 ]; then
            out+="${out:+,}$(schema_service_for_table "$t")"
        fi
    done <<< "$status"
    printf '%s' "$out"
}

# db_schema_initialized <db-container>
# True when the database holds a complete first install: bin_manager has
# tables, asterisk.alembic_version has a row, and at least one service has
# created its *schema_migrations table. A half-migrated install (bin_manager
# tables but the asterisk stream never ran) is NOT initialized.
db_schema_initialized() {
    local container="$1" tables ast svc_tables
    tables="$(schema_mysql "$container" "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'bin_manager';")" || tables=0
    [[ "$tables" =~ ^[0-9]+$ ]] && [ "$tables" -gt 0 ] || return 1

    ast="$(schema_mysql "$container" "SELECT version_num FROM asterisk.alembic_version LIMIT 1;")" || ast=""
    [ -n "$ast" ] || return 1

    svc_tables="$(schema_mysql "$container" "SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA='bin_manager' AND TABLE_NAME LIKE '%schema\\_migrations';")" || svc_tables=0
    [[ "$svc_tables" =~ ^[0-9]+$ ]] && [ "$svc_tables" -gt 0 ] || return 1
    return 0
}

# --- database wait (start.sh, migrate.sh, init_database.sh) -----------------
# The first start of an empty volume initializes MySQL, which can take minutes.
# The image runs a temporary server without TCP for that, so only a server that
# answers on TCP counts as ready. A container that cannot stay up and a refused
# root password do not fix themselves and fail early.
DB_WAIT_LIMIT=600          # seconds, wall clock
DB_WAIT_HEALTH_LIMIT=60    # seconds an "unhealthy" mark may take to clear
DB_WAIT_RESTART_LIMIT=3    # restarts during the wait
DB_WAIT_DOWN_LIMIT=5       # consecutive checks with the container not running
DB_WAIT_AUTH_LIMIT=3       # consecutive checks with the password refused

# The password is read from the CONTAINER environment, so it never appears on
# the host argv.
DB_WAIT_MYSQL_TCP='exec mysql -h127.0.0.1 --protocol=TCP --connect-timeout=5 -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}" -N -e "SELECT 1"'
DB_WAIT_MYSQL_SOCKET='exec mysql --connect-timeout=5 -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}" -N -e "SELECT 1"'

# Seams the tests replace so the wait runs without real sleeping.
db_wait_sleep() { sleep "$1"; }
db_wait_now() { date +%s; }

# db_wait_probe <db-container> <script>
# 0: the query answered. 2: the server refused the password or the host
# (1045/1130). 3: the server answered with another error. 1: no server there
# (client errors 2xxx, docker errors). DB_WAIT_PROBE_ERROR holds the error line.
db_wait_probe() {
    local out rc=0
    DB_WAIT_PROBE_ERROR=""
    out="$(docker exec "$1" sh -c "$2" root 2>&1)" || rc=$?
    [[ $rc -ne 0 ]] || return 0
    DB_WAIT_PROBE_ERROR="$(printf '%s\n' "$out" | grep -v 'Using a password' | tail -n 1 || true)"
    case "$out" in
        *"ERROR 1045"*|*"ERROR 1130"*) return 2 ;;
    esac
    if [[ "$out" =~ ERROR\ ([0-9]+) ]]; then
        local code="${BASH_REMATCH[1]}"
        if (( code < 2000 || code > 2999 )); then
            return 3
        fi
    fi
    return 1
}

# db_wait_inspect <db-container>
# Sets DB_WAIT_STATUS ("missing" when there is no such container, "" when it
# cannot be told), DB_WAIT_RESTARTS and DB_WAIT_HEALTH.
db_wait_inspect() {
    local out rc=0 status="" restarts="" health="" rest=""
    DB_WAIT_STATUS=""
    DB_WAIT_RESTARTS=""
    DB_WAIT_HEALTH=""
    out="$(docker inspect -f '{{.State.Status}} {{.RestartCount}} {{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$1" 2>&1)" || rc=$?
    if [[ $rc -ne 0 ]]; then
        case "${out,,}" in
            *"no such object"*|*"no such container"*) DB_WAIT_STATUS="missing" ;;
        esac
        return 0
    fi
    read -r status restarts health rest <<< "$out" || true
    case "$status" in
        running|created|restarting|removing|exited|dead|paused)
            DB_WAIT_STATUS="$status"
            DB_WAIT_RESTARTS="$restarts"
            DB_WAIT_HEALTH="$health"
            ;;
    esac
    return 0
}

# wait_for_db <db-container>
# Returns 0 as soon as the database is ready. Otherwise returns 1 and sets
# DB_WAIT_FAILURE to "container", "auth" or "timeout".
wait_for_db() {
    local container="$1" start now base="" down=0 auth=0 tcp_rc sock_rc
    local tries=0 dots=false tcp_error=""
    DB_WAIT_FAILURE=""
    DB_WAIT_LAST_ERROR=""
    DB_WAIT_STATUS=""
    DB_WAIT_RESTARTS=""
    DB_WAIT_HEALTH=""
    DB_WAIT_SERVER_ANSWERED=0
    start="$(db_wait_now)"

    while true; do
        db_wait_inspect "$container"

        if [[ "$DB_WAIT_RESTARTS" =~ ^[0-9]+$ ]]; then
            [[ -n "$base" ]] || base="$DB_WAIT_RESTARTS"
            if (( DB_WAIT_RESTARTS - base >= DB_WAIT_RESTART_LIMIT )); then
                DB_WAIT_FAILURE="container"
                break
            fi
        fi

        case "$DB_WAIT_STATUS" in
            missing|created|restarting|removing|exited|dead|paused)
                auth=0
                down=$((down + 1))
                if (( down >= DB_WAIT_DOWN_LIMIT )); then
                    DB_WAIT_FAILURE="container"
                    break
                fi
                ;;
            *)
                down=0
                tcp_rc=0
                db_wait_probe "$container" "$DB_WAIT_MYSQL_TCP" || tcp_rc=$?
                [[ $tcp_rc -ne 0 ]] || break
                tcp_error="$DB_WAIT_PROBE_ERROR"
                DB_WAIT_LAST_ERROR="$tcp_error"
                if (( tcp_rc >= 2 )); then
                    # A real server answers. The socket decides whether this
                    # install only keeps root off TCP.
                    DB_WAIT_SERVER_ANSWERED=1
                    sock_rc=0
                    db_wait_probe "$container" "$DB_WAIT_MYSQL_SOCKET" || sock_rc=$?
                    [[ $sock_rc -ne 0 ]] || break
                    if (( tcp_rc == 2 && sock_rc == 2 )); then
                        auth=$((auth + 1))
                    else
                        auth=0
                    fi
                    if (( auth >= DB_WAIT_AUTH_LIMIT )); then
                        DB_WAIT_FAILURE="auth"
                        break
                    fi
                else
                    auth=0
                fi
                ;;
        esac

        now="$(db_wait_now)"
        if (( now - start >= DB_WAIT_LIMIT )); then
            DB_WAIT_FAILURE="timeout"
            break
        fi
        tries=$((tries + 1))
        if (( tries == 2 )); then
            [[ "$dots" != "true" ]] || echo ""
            log_info "Still waiting for the database (limit $((DB_WAIT_LIMIT / 60)) minutes). If this is the first start, it is being initialized, which can take several minutes."
        fi
        echo -n "."
        dots=true
        db_wait_sleep 2
    done

    [[ "$dots" != "true" ]] || echo ""
    [[ -z "$DB_WAIT_FAILURE" ]]
}

# wait_for_db_healthy <db-container>
# `docker compose up -d` refuses to start dependents while the database is
# marked unhealthy, and a long first initialization leaves that mark until the
# next healthcheck. Never fails.
wait_for_db_healthy() {
    local container="$1" start now
    db_wait_inspect "$container"
    [[ "$DB_WAIT_HEALTH" == "unhealthy" ]] || return 0
    log_info "Waiting for the database healthcheck to pass..."
    start="$(db_wait_now)"
    while [[ "$DB_WAIT_HEALTH" == "unhealthy" ]]; do
        now="$(db_wait_now)"
        if (( now - start >= DB_WAIT_HEALTH_LIMIT )); then
            log_warn "The database answers queries but its healthcheck still reports unhealthy. Continuing."
            log_warn "If the next step stops with 'dependency failed to start', check: docker inspect $container --format '{{json .State.Health}}'"
            return 0
        fi
        db_wait_sleep 2
        db_wait_inspect "$container"
    done
    return 0
}

# Short cause of the last wait_for_db failure (no double quotes: it goes into
# a result line).
db_wait_reason() {
    case "${DB_WAIT_FAILURE:-}" in
        container) echo "database container is not running properly" ;;
        auth) echo "database rejected the root password" ;;
        *) echo "database not ready after ${DB_WAIT_LIMIT}s" ;;
    esac
}

# The log tail can echo configuration back, so the root password is masked
# (bash substitution only, the value never goes on an argv).
_db_wait_log_tail() {
    local container="$1" line pw
    local -a secrets=()
    pw="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$container" 2>/dev/null | sed -n 's/^MYSQL_ROOT_PASSWORD=//p' | head -n 1)" || pw=""
    [[ -z "$pw" ]] || secrets+=("$pw")
    pw="$(get_env_var "${PROJECT_DIR:-.}/.env" MYSQL_ROOT_PASSWORD 2>/dev/null)" || pw=""
    [[ -z "$pw" ]] || secrets+=("$pw")
    [[ -z "${MYSQL_ROOT_PASSWORD:-}" ]] || secrets+=("$MYSQL_ROOT_PASSWORD")
    printf 'Last log lines of %s:\n' "$container"
    { docker logs --tail 20 "$container" 2>&1 || true; } | while IFS= read -r line || [[ -n "$line" ]]; do
        for pw in ${secrets[@]+"${secrets[@]}"}; do
            line="${line//"$pw"/***}"
        done
        printf '    %s\n' "$line"
    done
}

# db_wait_report <db-container>
# What happened and what to do next, after wait_for_db failed. The advice comes
# last, after any log lines.
db_wait_report() {
    local container="$1"
    case "${DB_WAIT_FAILURE:-}" in
        container)
            if [[ "${DB_WAIT_STATUS:-}" == "missing" ]]; then
                log_error "The database container $container does not exist."
                log_error "Check the output above for why it was not created, then run the same command again (guided install: sudo ./voipbin install --resume)."
                return 0
            fi
            _db_wait_log_tail "$container" || true
            log_error "The database container is not staying up (state: ${DB_WAIT_STATUS:-unknown}, restarts: ${DB_WAIT_RESTARTS:-unknown})."
            case "${DB_WAIT_STATUS:-}" in
                exited|created) log_error "If it was only stopped, start it: $(compose_hint up -d db)" ;;
            esac
            log_error "Read its log with 'docker logs $container', fix the cause, then run the same command again (guided install: sudo ./voipbin install --resume)."
            ;;
        auth)
            log_error "MySQL is running but refuses the root password. Running the command again does not fix this."
            log_error "Either MYSQL_ROOT_PASSWORD differs from the one the existing database volume was created with,"
            log_error "or the first initialization was interrupted. If you have the original password, set MYSQL_ROOT_PASSWORD back to it"
            log_error "(in .env; on a Komodo install in the Komodo Variable VOIPBIN__MYSQL_ROOT_PASSWORD, not in .env), then run: sudo ./voipbin start (if the guided install did not finish: sudo ./voipbin install --resume)"
            log_error "If this happened during 'update all', run 'sudo ./voipbin update all' again after that."
            log_error "Only if none of this install's data is needed (this DELETES the MySQL, PostgreSQL and ClickHouse databases, call recordings, Redis and RabbitMQ data):"
            log_error "sudo ./voipbin clean --volumes, then start again."
            ;;
        *)
            if [[ -n "${DB_WAIT_LAST_ERROR:-}" ]]; then
                printf 'Last MySQL error: %s\n' "$DB_WAIT_LAST_ERROR"
            fi
            if [[ "${DB_WAIT_SERVER_ANSWERED:-0}" == "1" ]]; then
                log_error "The server answers but refuses the check."
            else
                log_error "It may still be initializing."
            fi
            log_error "Check 'docker logs $container', then run the same command again (guided install: sudo ./voipbin install --resume)."
            ;;
    esac
}

# --- schema completion gate (start.sh) ---------------------------------------

# Seams the tests replace so the gate runs without real sleeping.
schema_gate_sleep() { sleep "$1"; }
schema_gate_now() { date +%s; }

# schema_gate_container_id <compose-service>
# First container id (running or not) of a compose service. Looked up by
# service, not by name: several services have no fixed container_name.
schema_gate_container_id() {
    local service="$1" out
    out="$(cd "${PROJECT_DIR:-.}" && docker compose ps -a -q "$service" 2>/dev/null)" || return 1
    printf '%s' "${out%%$'\n'*}"
}

# schema_gate_log_shows_missing_key <log-text>
# 0 when the text shows a missing credential/key and none of the migration or
# connection problem patterns.
schema_gate_log_shows_missing_key() {
    local text="$1"
    grep -Eiq -- "$SCHEMA_GATE_KEY_MISSING" <<< "$text" || return 1
    if grep -Eiq -- "$SCHEMA_GATE_CRASH_EXCLUDE" <<< "$text"; then
        return 1
    fi
    return 0
}

# schema_gate_service_missing_key <compose-service>
# Positive evidence that the service is crash looping on a missing key: it has
# a container, that container restarted at least 3 times, and its last 50 log
# lines pass schema_gate_log_shows_missing_key. Anything else is "unknown".
schema_gate_service_missing_key() {
    local id restarts logs
    id="$(schema_gate_container_id "$1")" || return 1
    [ -n "$id" ] || return 1
    restarts="$(docker inspect -f '{{.RestartCount}}' "$id" 2>/dev/null)" || return 1
    [[ "$restarts" =~ ^[0-9]+$ ]] && [ "$restarts" -ge 3 ] || return 1
    logs="$(docker logs --tail 50 "$id" 2>&1)" || return 1
    schema_gate_log_shows_missing_key "$logs"
}

# schema_gate_backup_listed
# 0 when schedule-manager lists the database-backup schedule.
schema_gate_backup_listed() {
    local id out
    id="$(schema_gate_container_id schedule-manager)" || return 1
    [ -n "$id" ] || return 1
    out="$(docker exec "$id" /app/bin/schedule-control schedule list 2>/dev/null)" || return 1
    [[ "$out" == *"database-backup"* ]]
}

# wait_for_service_schema <db-container>
# Waits until every service has applied its own migrations, then returns 0.
# Never fails the caller: on timeout or an early exit it prints a warning
# naming the services still missing and returns 0.
#
# Output (stdout, one line each):
#   SCHEMA_GATE waiting done=<n>/<total> missing=<service,...>   (every 10s)
#   SCHEMA_GATE complete elapsed=<seconds>
#   SCHEMA_GATE incomplete elapsed=<seconds> services=<service,...>[ schedule=pending]
#
# "Done" needs two consecutive polls (10s apart) with every service applied
# and the database-backup schedule listed; this is a time heuristic for
# services whose migrations are several files with a gap between them.
# The wait ends early only on positive evidence: every missing service has a
# container that restarted 3+ times with a missing-key log line (see
# schema_gate_service_missing_key) and the applied set did not change since
# the previous poll. The limit is SCHEMA_GATE_TIMEOUT_SECONDS (default 300;
# the last sleep is shortened so the wait does not run past it;
# a non-positive-integer value falls back to 300, it is not an off switch).
wait_for_service_schema() {
    local db="$1"
    local timeout="${SCHEMA_GATE_TIMEOUT_SECONDS:-300}"
    [[ "$timeout" =~ ^[1-9][0-9]*$ ]] || timeout=300
    local interval=10
    local total=${#SERVICE_SCHEMA_TABLES[@]}

    local start elapsed status entry svc nap
    local applied missing done_n backup_ok
    local prev_applied="" have_prev=0 streak=0
    start="$(schema_gate_now)"

    while true; do
        status=""
        if status="$(schema_table_status "$db")"; then
            applied=""
            missing=""
            done_n=0
            for entry in "${SERVICE_SCHEMA_TABLES[@]}"; do
                svc="${entry#*:}"
                if schema_table_applied "${entry%%:*}" "$status"; then
                    applied+="${applied:+,}$svc"
                    done_n=$((done_n + 1))
                else
                    missing+="${missing:+,}$svc"
                fi
            done
            backup_ok=0
            if schema_gate_backup_listed; then backup_ok=1; fi

            elapsed=$(( $(schema_gate_now) - start ))

            if [ -z "$missing" ] && [ "$backup_ok" = "1" ]; then
                streak=$((streak + 1))
            else
                streak=0
            fi
            # Everything applied on the very poll that reaches the limit counts
            # as complete: the limit only matters while something is missing.
            if [ "$streak" -ge 2 ] || { [ -z "$missing" ] && [ "$backup_ok" = "1" ] && [ "$elapsed" -ge "$timeout" ]; }; then
                echo "SCHEMA_GATE complete elapsed=$elapsed"
                return 0
            fi

            if [ -n "$missing" ] && [ "$have_prev" = "1" ] && [ "$applied" = "$prev_applied" ] \
                && schema_gate_all_missing_keys "$missing"; then
                echo "SCHEMA_GATE incomplete elapsed=$elapsed services=$missing"
                log_warn "Services crash-looping on a missing key do not block startup: $missing"
                return 0
            fi

            if [ "$elapsed" -ge "$timeout" ]; then
                echo "SCHEMA_GATE incomplete elapsed=$elapsed services=$missing$([ "$backup_ok" = "1" ] || printf ' schedule=pending')"
                log_warn "Schema gate gave up after ${elapsed}s. Services still without applied migrations: ${missing:-none (database-backup schedule not listed)}"
                return 0
            fi

            echo "SCHEMA_GATE waiting done=$done_n/$total missing=$missing$([ "$backup_ok" = "1" ] || printf ' schedule=pending')"
            prev_applied="$applied"
            have_prev=1
        else
            elapsed=$(( $(schema_gate_now) - start ))
            if [ "$elapsed" -ge "$timeout" ]; then
                echo "SCHEMA_GATE incomplete elapsed=$elapsed services=unknown"
                log_warn "Schema gate could not read the database state within ${elapsed}s; continuing."
                return 0
            fi
            # An unreadable poll breaks the "consecutive polls" requirement.
            streak=0
            echo "SCHEMA_GATE waiting state=unknown"
        fi

        # Never sleep past the limit: elapsed < timeout here, so the last nap
        # is shortened to the time that is left.
        nap=$((timeout - elapsed))
        if [ "$nap" -gt "$interval" ]; then nap=$interval; fi
        schema_gate_sleep "$nap"
    done
}

# schema_gate_all_missing_keys <service,service,...>
# 0 only when EVERY listed service shows positive missing-key evidence.
schema_gate_all_missing_keys() {
    local list="$1" svc
    local -a services=()
    [ -n "$list" ] || return 1
    IFS=',' read -ra services <<< "$list"
    for svc in "${services[@]}"; do
        schema_gate_service_missing_key "$svc" || return 1
    done
    return 0
}

# =============================================================================
# Container health classification (shared by check-install.sh, doctor.sh)
# =============================================================================

# Log line tts-manager exits with when no TTS provider credentials are set
# (the default install has none). It then restarts until a Google key file is
# set (.env, or the Variable on a Komodo install): an optional feature that is not configured, not a fault.
TTS_CREDENTIALS_MISSING_LOG="Check TTS provider credentials"

# container_issue_kind <container-name> <docker-compose-ps-Status>
# Prints one of:
#   ok                 running, not unhealthy
#   known-healthcheck  unhealthy only because the image has no healthcheck
#                      binary (the last health probe output says
#                      "executable file not found"); the service itself runs
#   optional-tts       tts-manager restarting because TTS credentials are
#                      not configured (its recent log has the line above)
#   fail               anything else (exited, other restarts, other unhealthy)
container_issue_kind() {
    local name="$1" status="$2" last_probe
    case "$status" in
        Restarting*|restarting*)
            if [ "$name" = "voipbin-tts-mgr" ] && \
               docker logs --tail 200 "$name" 2>&1 | grep -qF "$TTS_CREDENTIALS_MISSING_LOG"; then
                echo "optional-tts"
            else
                echo "fail"
            fi
            return 0
            ;;
        Up*|up*|running*) ;;
        *) echo "fail"; return 0 ;;
    esac
    if [[ "$status" != *"unhealthy"* ]]; then
        echo "ok"
        return 0
    fi
    # %q keeps each probe output on one line, so tail -1 is the last probe.
    last_probe=$(docker inspect --format '{{range .State.Health.Log}}{{printf "%q" .Output}}{{"\n"}}{{end}}' "$name" 2>/dev/null | grep -v '^$' | tail -1)
    if [[ "$last_probe" == *"executable file not found"* ]]; then
        echo "known-healthcheck"
    else
        echo "fail"
    fi
}
