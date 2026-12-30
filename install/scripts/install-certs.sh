#!/bin/bash
# VoIPBin Install - BYO Certificate Installer (design §2.6, VOIP-1275)
# Validates and installs an operator-provided certificate (e.g. Let's Encrypt)
# into the layout kamailio and the sandbox scripts consume, rewrites the four
# base64 values in .env, and recreates the running services that consume them.
#
# Unprivileged and idempotent; usable as a certbot --deploy-hook. The deploy
# hook runs as root, so the owner/group/mode of .env and everything written
# under certs/ is preserved (captured before, restored after) and newly
# created cert directories inherit the owner of certs/ itself — the next
# unprivileged start.sh must not hit root-owned files.
#
# Usage: ./scripts/install-certs.sh [--check-only] [--domain <base-domain>] <fullchain.pem> <privkey.pem>
#
#   --check-only   Run validation only; install nothing, touch nothing.
#   --domain <d>   Validate against <d> instead of BASE_DOMAIN from .env
#                  (used by init.sh's pre-flight before .env exists).
#
# With Komodo (any mode but none) the four values are written through the
# Komodo bridge. When Komodo cannot take the change the run ends with exit
# code 21 before anything is installed, leaves .certs-pending, and the result
# line carries reason=komodo-unavailable and retry="<command to run again>".

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Override-friendly for test isolation. Blast radius: an operator's exported
# PROJECT_DIR redirects which tree this script operates on — deliberate.
PROJECT_DIR="${PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"
CERTS_DIR="${CERTS_DIR:-$PROJECT_DIR/certs}"

# Source common functions
source "$SCRIPT_DIR/common.sh"

# With Komodo (any mode but none) a failed pre-change check is retried a few
# times, because certbot runs this script unattended and does not retry a
# failed hook: 4 more attempts, 15 seconds apart. An authentication failure is
# not retried. VOIPBIN_KOMODO_RETRY_INTERVAL only shortens the wait in tests.
KOMODO_PRECHECK_RETRIES=4
KOMODO_PRECHECK_INTERVAL_DEFAULT=15
KOMODO_PRECHECK_INTERVAL="${VOIPBIN_KOMODO_RETRY_INTERVAL:-$KOMODO_PRECHECK_INTERVAL_DEFAULT}"
# Largest value Komodo accepts for one variable.
KOMODO_VALUE_MAX=10000

# The six first-level names the certificate is installed for (design §2.6):
# a non-wildcard cert missing any of these is a hard fail — kamailio would
# otherwise fail TLS silently at runtime.
REQUIRED_NAMES=(api sip sip-service conference trunk reg)

# =============================================================================
# Result line + exit helpers (design §2.2 pattern, shared with init.sh)
# Every exit path — including set -e aborts — must end with a
# VOIPBIN_CERTS: status=ok|error line on stdout.
# Exit codes: 0 success; 1 validation/user error; 2 environment error (with
# Komodo also a value that Komodo cannot hold); 21 Komodo unavailable.
# =============================================================================

# emit_result <status> [detail...]
emit_result() {
    local status="$1"
    shift
    if [[ $# -gt 0 ]]; then
        echo "VOIPBIN_CERTS: status=$status $*"
    else
        echo "VOIPBIN_CERTS: status=$status"
    fi
    CERTS_RESULT_EMITTED="true"
}

# die <exit-code> <reason>
die() {
    local code="$1"
    shift
    log_error "$*"
    emit_result error "reason=\"$*\""
    exit "$code"
}

# EXIT trap: registered inside main() (NOT at top level — the bats helper
# sources this file minus 'main "$@"', so a top-level trap would fire at
# every test-shell exit). The already-emitted flag prevents double printing.
certs_exit_trap() {
    local code=$?
    if [[ "${CERTS_RESULT_EMITTED:-false}" != "true" ]]; then
        if [[ $code -eq 0 ]]; then
            echo "VOIPBIN_CERTS: status=ok"
        else
            echo "VOIPBIN_CERTS: status=error reason=\"certificate install aborted (exit $code)\""
        fi
    fi
}

# =============================================================================
# CLI parsing
# =============================================================================

show_usage() {
    cat << 'USAGE'
Usage: ./scripts/install-certs.sh [OPTIONS] <fullchain.pem> <privkey.pem>

Options:
  --check-only        Validate only; install nothing
  --domain <d>        Base domain to validate against (default: BASE_DOMAIN
                      from .env)
  --web-reverse-proxy Also require SAN coverage for admin/meet/talk, and warn
                      when hook is missing (VOIP-1325 Caddy reverse proxy;
                      default: only checked when WEB_REVERSE_PROXY=true is
                      already in .env)
  -h, --help          Show this help
USAGE
}

parse_args() {
    CERTS_CHECK_ONLY="false"
    CERTS_DOMAIN=""
    CERTS_WEB_REVERSE_PROXY="false"
    CERT_FILE=""
    KEY_FILE=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --check-only)
                CERTS_CHECK_ONLY="true"
                shift
                ;;
            --domain)
                [[ $# -ge 2 ]] || die 1 "--domain requires a value"
                CERTS_DOMAIN="$2"
                shift 2
                ;;
            --web-reverse-proxy)
                CERTS_WEB_REVERSE_PROXY="true"
                shift
                ;;
            --help|-h)
                show_usage
                exit 0
                ;;
            -*)
                die 1 "unknown flag: $1"
                ;;
            *)
                if [[ -z "$CERT_FILE" ]]; then
                    CERT_FILE="$1"
                elif [[ -z "$KEY_FILE" ]]; then
                    KEY_FILE="$1"
                else
                    die 1 "unexpected argument: $1"
                fi
                shift
                ;;
        esac
    done

    if [[ -z "$CERT_FILE" || -z "$KEY_FILE" ]]; then
        show_usage
        die 1 "both <fullchain.pem> and <privkey.pem> are required"
    fi
    [[ -r "$CERT_FILE" ]] || die 1 "certificate file not readable: $CERT_FILE"
    [[ -r "$KEY_FILE" ]] || die 1 "private key file not readable: $KEY_FILE"

    return 0
}

# --domain wins; otherwise BASE_DOMAIN from .env (design §2.6).
resolve_domain() {
    if [[ -n "$CERTS_DOMAIN" ]]; then
        TARGET_DOMAIN="$CERTS_DOMAIN"
        return 0
    fi
    TARGET_DOMAIN=$(get_env_var "$ENV_FILE" BASE_DOMAIN)
    if [[ -z "$TARGET_DOMAIN" ]]; then
        die 1 "no --domain given and no BASE_DOMAIN in $ENV_FILE — pass --domain <base-domain>"
    fi
}

# --web-reverse-proxy on the CLI always wins. Otherwise, fall back to
# WEB_REVERSE_PROXY from .env — covers a standalone re-run (e.g. a certbot
# --deploy-hook renewal) that doesn't repeat init.sh's flags but must still
# enforce the same SAN requirement the original install used.
resolve_web_reverse_proxy() {
    if [[ "$CERTS_WEB_REVERSE_PROXY" == "true" ]]; then
        return 0
    fi
    if [[ "$(get_env_var "$ENV_FILE" WEB_REVERSE_PROXY)" == "true" ]]; then
        CERTS_WEB_REVERSE_PROXY="true"
    fi
}

# =============================================================================
# Validation (design §2.6 step 1)
# =============================================================================

# Print the certificate's SAN DNS entries, one per line.
get_cert_sans() {
    local cert="$1"
    openssl x509 -in "$cert" -noout -text 2>/dev/null \
        | grep -A1 'Subject Alternative Name' \
        | tail -1 \
        | tr ',' '\n' \
        | sed -n 's/.*DNS:\([^ ,]*\).*/\1/p'
}

# san_covers_name <name> <san-list> — exact match, or a wildcard on the
# name's immediate parent domain (*.example.com covers api.example.com but
# NOT x.reg.example.com).
san_covers_name() {
    local name="$1"
    local sans="$2"
    local parent="${name#*.}"

    if echo "$sans" | grep -qxF "$name"; then
        return 0
    fi
    if echo "$sans" | grep -qxF "*.${parent}"; then
        return 0
    fi
    return 1
}

validate_cert() {
    local d="$TARGET_DOMAIN"

    log_step "Validating certificate for base domain: $d"

    # Key matches cert (compare public keys)
    local cert_pub key_pub
    cert_pub=$(openssl x509 -in "$CERT_FILE" -noout -pubkey 2>/dev/null)
    key_pub=$(openssl pkey -in "$KEY_FILE" -pubout 2>/dev/null)
    if [[ -z "$cert_pub" || -z "$key_pub" || "$cert_pub" != "$key_pub" ]]; then
        die 1 "private key does not match certificate (or files are not valid PEM)"
    fi
    log_info "  Private key matches certificate"

    # SAN coverage of all six installed names — hard fail on any miss
    local sans
    sans=$(get_cert_sans "$CERT_FILE")
    if [[ -z "$sans" ]]; then
        die 1 "certificate has no subjectAltName DNS entries"
    fi

    local missing=()
    local name
    for name in "${REQUIRED_NAMES[@]}"; do
        if ! san_covers_name "${name}.${d}" "$sans"; then
            missing+=("${name}.${d}")
        fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        log_error "Certificate SAN does not cover: ${missing[*]}"
        log_error "All six names are required (kamailio would fail TLS silently at runtime)."
        log_error "Use a wildcard certificate for *.$d (see the external-mode runbook)."
        die 1 "certificate does not cover required names: ${missing[*]}"
    fi
    log_info "  SAN covers all required names (api/sip/sip-service/conference/trunk/reg).$d"

    # VOIP-1325: the Caddy reverse proxy additionally terminates TLS for
    # admin/meet/talk on the shared host IP — only enforced when it's active,
    # so installs that don't use it aren't forced onto a wider cert.
    if [[ "$CERTS_WEB_REVERSE_PROXY" == "true" ]]; then
        local proxy_missing=()
        local proxy_name
        for proxy_name in admin meet talk; do
            if ! san_covers_name "${proxy_name}.${d}" "$sans"; then
                proxy_missing+=("${proxy_name}.${d}")
            fi
        done
        if [[ ${#proxy_missing[@]} -gt 0 ]]; then
            log_error "Certificate SAN does not cover: ${proxy_missing[*]}"
            log_error "--web-reverse-proxy requires admin/meet/talk coverage too (a wildcard cert for *.$d satisfies this automatically)."
            die 1 "certificate does not cover required web-reverse-proxy names: ${proxy_missing[*]}"
        fi
        log_info "  SAN covers web-reverse-proxy names (admin/meet/talk.$d)"
        # hook.<d> is only needed to receive channel webhooks: warn, never refuse.
        if ! san_covers_name "hook.$d" "$sans"; then
            log_warn "  Certificate SAN does not cover hook.$d: LINE, WhatsApp and KakaoTalk cannot deliver messages to this install until it does."
        fi
    fi

    # Expiry: warn under 30 days (an already-expired cert also lands here)
    CERT_EXPIRES=$(openssl x509 -in "$CERT_FILE" -noout -enddate 2>/dev/null | cut -d'=' -f2)
    CERT_EXPIRES_DATE=$(date -d "$CERT_EXPIRES" '+%Y-%m-%d' 2>/dev/null || echo "unknown")
    if ! openssl x509 -in "$CERT_FILE" -noout -checkend $((30 * 24 * 3600)) &>/dev/null; then
        log_warn "  Certificate expires within 30 days (or is already expired): $CERT_EXPIRES"
        log_warn "  Renew it soon; the certbot --deploy-hook recipe automates reinstallation."
    else
        log_info "  Certificate valid until: $CERT_EXPIRES"
    fi

    # *.reg.<d> is needed by the Talk web softphone, which connects to
    # <customer-id>.reg.<d>, and by SIP devices that resolve the realm
    # domain directly instead of using the outbound proxy sip.<d>.
    if ! echo "$sans" | grep -qxF "*.reg.${d}"; then
        log_warn "  Certificate does not cover *.reg.$d"
        log_warn "  The Talk web softphone and SIP devices resolving {customer_id}.reg.$d directly will fail TLS;"
        log_warn "  devices using the outbound proxy sip.$d are unaffected."
    fi
}

# =============================================================================
# Install (design §2.6 steps 2-4)
# =============================================================================

# Layout kamailio and the scripts already consume: certs/api/{cert,privkey}.pem
# plus five certs/<name>.<d>/{fullchain,privkey}.pem copies of the same cert.
install_layout() {
    local d="$TARGET_DOMAIN"

    log_step "Installing certificates to $CERTS_DIR"

    # New paths inherit the owner/group of certs/ itself (design §2.6).
    mkdir -p "$CERTS_DIR"
    local certs_owner
    certs_owner=$(stat -c '%u:%g' "$CERTS_DIR" 2>/dev/null || stat -f '%u:%g' "$CERTS_DIR" 2>/dev/null || echo "")

    mkdir -p "$CERTS_DIR/api"
    cp "$CERT_FILE" "$CERTS_DIR/api/cert.pem"
    cp "$KEY_FILE" "$CERTS_DIR/api/privkey.pem"
    # Private keys: owner-only (cp inherits the source mode, which may be wider)
    chmod 600 "$CERTS_DIR/api/privkey.pem"
    log_info "  Installed certs/api/{cert,privkey}.pem"

    local name dir
    for name in reg conference sip sip-service trunk; do
        dir="$CERTS_DIR/${name}.${d}"
        mkdir -p "$dir"
        cp "$CERT_FILE" "$dir/fullchain.pem"
        cp "$KEY_FILE" "$dir/privkey.pem"
        chmod 600 "$dir/privkey.pem"
    done
    log_info "  Installed certs/{reg,conference,sip,sip-service,trunk}.$d/"

    # Ownership: a no-op when run unprivileged (files are already ours and
    # unprivileged chown fails silently); restores user ownership when run as
    # root, e.g. from a certbot --deploy-hook.
    if [[ -n "$certs_owner" ]]; then
        chown -R "$certs_owner" "$CERTS_DIR/api" 2>/dev/null || true
        for name in reg conference sip sip-service trunk; do
            chown -R "$certs_owner" "$CERTS_DIR/${name}.${d}" 2>/dev/null || true
        done
    fi
}

# With Komodo: refuse values Komodo cannot hold before anything is touched.
check_komodo_value_sizes() {
    local cert_b64 key_b64
    cert_b64=$(base64 -w0 < "$CERT_FILE")
    key_b64=$(base64 -w0 < "$KEY_FILE")
    if [[ ${#cert_b64} -gt $KOMODO_VALUE_MAX ]]; then
        die 2 "the certificate is too long for Komodo (API_SSL_CERT_BASE64 over $KOMODO_VALUE_MAX characters): shorten the chain, for example without the root certificate"
    fi
    if [[ ${#key_b64} -gt $KOMODO_VALUE_MAX ]]; then
        die 2 "the private key is too long for Komodo (API_SSL_PRIVKEY_BASE64 over $KOMODO_VALUE_MAX characters)"
    fi
}

# absolute_path <file>: the file's absolute path (the file need not be a link).
absolute_path() {
    local f="$1" d
    d="$(cd "$(dirname "$f")" 2>/dev/null && pwd)" || { printf '%s' "$f"; return 0; }
    printf '%s/%s' "$d" "$(basename "$f")"
}

# The command that finishes an install that could not reach Komodo.
retry_command() {
    printf 'sudo ./scripts/install-certs.sh %s %s' "$(absolute_path "$CERT_FILE")" "$(absolute_path "$KEY_FILE")"
}

# Leave .certs-pending (two paths and a time, no values) so start and doctor
# can tell that a renewed certificate was not applied.
mark_certs_pending() {
    komodo_write_marker .certs-pending "$(absolute_path "$CERT_FILE")" "$(absolute_path "$KEY_FILE")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

# komodo_precheck_failed <exit-code>: marker, result line, exit. Only 21 means
# that Komodo itself is unavailable; 2 is a value Komodo cannot hold, anything
# else is a failed write or service recreation.
komodo_precheck_failed() {
    local rc="$1" reason
    case "$rc" in
        21) reason="komodo-unavailable" ;;
        2) reason="komodo-rejected" ;;
        *) reason="komodo-write-failed" ;;
    esac
    mark_certs_pending
    emit_result error "reason=$reason retry=\"$(retry_command)\""
    exit "$rc"
}

# Change-free check that Komodo can take the change (before install_layout).
# Retries unless the state is incomplete or the key is rejected.
komodo_precheck() {
    local attempt=0 rc err
    local interval="$KOMODO_PRECHECK_INTERVAL"
    [[ "$interval" =~ ^[0-9]+([.][0-9]+)?$ ]] || interval="$KOMODO_PRECHECK_INTERVAL_DEFAULT"
    while true; do
        rc=0
        err=$(compose_ping 2>&1) || rc=$?
        [[ $rc -eq 0 ]] && return 0
        [[ -n "$err" ]] && echo "$err" >&2
        # broken state (no "not available" line) and rejected keys do not heal by waiting
        if [[ "$err" != *"not available ("* ]]; then
            komodo_precheck_failed "$rc"
        fi
        local parts="${err#*not available (}"
        parts="${parts%%)*}"
        if [[ ", $parts," == *", auth,"* ]]; then
            komodo_precheck_failed "$rc"
        fi
        attempt=$((attempt + 1))
        if [[ $attempt -gt $KOMODO_PRECHECK_RETRIES ]]; then
            komodo_precheck_failed "$rc"
        fi
        log_warn "Komodo is not available yet, retrying in ${interval}s ($attempt/$KOMODO_PRECHECK_RETRIES)"
        sleep "$interval"
    done
}

# Rewrite the four base64 values in .env atomically (temp file + move) while
# preserving the file's owner/group/mode across the inode replacement.
update_env_certs() {
    if [[ ! -f "$ENV_FILE" ]]; then
        die 2 ".env not found at $ENV_FILE — run ./scripts/init.sh first"
    fi

    log_step "Updating base64 certificates in .env"

    local cert_b64 key_b64
    cert_b64=$(base64 -w0 < "$CERT_FILE")
    key_b64=$(base64 -w0 < "$KEY_FILE")

    if [[ "$(komodo_mode)" != "none" ]]; then
        # an unreadable file would otherwise reach Komodo as an empty value
        # (this runs in a || context, where set -e does not stop the script)
        if [[ -z "$cert_b64" || -z "$key_b64" ]]; then
            log_error "could not read the certificate or key file" >&2
            return 1
        fi
        host_env_write \
            "API_SSL_CERT_BASE64=$cert_b64" \
            "API_SSL_PRIVKEY_BASE64=$key_b64" \
            "HOOK_SSL_CERT_BASE64=$cert_b64" \
            "HOOK_SSL_PRIVKEY_BASE64=$key_b64" || return $?
        log_info "  API_SSL_*/HOOK_SSL_* values updated in Komodo"
        return 0
    fi

    # Capture identity before replacing the inode
    local env_mode env_owner
    env_mode=$(stat -c '%a' "$ENV_FILE" 2>/dev/null || stat -f '%Lp' "$ENV_FILE" 2>/dev/null || echo "")
    env_owner=$(stat -c '%u:%g' "$ENV_FILE" 2>/dev/null || stat -f '%u:%g' "$ENV_FILE" 2>/dev/null || echo "")

    local tmp_env
    tmp_env="$(dirname "$ENV_FILE")/.env.install-certs.$$"
    sed -e "s|^API_SSL_CERT_BASE64=.*|API_SSL_CERT_BASE64=$cert_b64|" \
        -e "s|^API_SSL_PRIVKEY_BASE64=.*|API_SSL_PRIVKEY_BASE64=$key_b64|" \
        -e "s|^HOOK_SSL_CERT_BASE64=.*|HOOK_SSL_CERT_BASE64=$cert_b64|" \
        -e "s|^HOOK_SSL_PRIVKEY_BASE64=.*|HOOK_SSL_PRIVKEY_BASE64=$key_b64|" \
        "$ENV_FILE" > "$tmp_env"

    # Restore identity: chmod always; chown is a silent no-op unprivileged
    # and restores the original owner when run as root (deploy hook).
    if [[ -n "$env_mode" ]]; then
        chmod "$env_mode" "$tmp_env"
    fi
    if [[ -n "$env_owner" ]]; then
        chown "$env_owner" "$tmp_env" 2>/dev/null || true
    fi

    mv -f "$tmp_env" "$ENV_FILE"
    log_info "  API_SSL_*/HOOK_SSL_* base64 values updated (owner/mode preserved)"
}

# Recreate/restart the running consumers only (design §2.6 step 4):
# api-manager and hook-manager bake the certs from env (recreate); kamailio
# mounts the cert files (restart). Not running -> skip with a note.
recreate_services() {
    log_step "Applying certificates to running services"

    # Scope the "is it running" check to THIS project's compose. A global
    # `docker ps` name match (voipbin-api-mgr) would match any compose project
    # on the host and trigger recreates against a stack this .env doesn't own.
    local running_services
    running_services="$(cd "$PROJECT_DIR" && docker compose ps --services --status running 2>/dev/null || true)"

    local proxy_recreated="false"
    if grep -qx "api-manager" <<< "$running_services"; then
        log_info "  Recreating api-manager and hook-manager (env-baked certs)..."
        local recreate=(api-manager hook-manager)
        # Komodo removes a service together with the services that depend on
        # it, so this rm also takes web-proxy and the web apps. Naming
        # web-proxy in "up" creates them again (the web apps as its
        # dependencies), also on an install that lost them in an earlier run.
        local profiles
        profiles="$(get_env_var "$ENV_FILE" COMPOSE_PROFILES)"
        if [[ "$(komodo_mode)" == "adopted" && ",${profiles// /}," == *",web-proxy,"* ]]; then
            recreate+=(web-proxy)
            proxy_recreated="true"
        fi
        (cd "$PROJECT_DIR" && compose_exec rm -sf api-manager hook-manager && compose_exec up -d "${recreate[@]}") || return $?
    else
        log_info "  api-manager not running — skipping recreate (certs apply on next start)"
    fi

    if grep -qx "kamailio" <<< "$running_services"; then
        log_info "  Restarting kamailio (file-mounted certs)..."
        (cd "$PROJECT_DIR" && compose_exec restart kamailio) || return $?
    else
        log_info "  kamailio not running — skipping restart (certs apply on next start)"
    fi

    # VOIP-1325: Caddy (web-proxy) also reads the certificate from a file
    # mount (./certs), not env vars, and — unlike its ACME-managed certs —
    # never watches file-based ones for changes. Without this, a renewal
    # (e.g. via the certbot --deploy-hook recipe below) updates the files
    # and recreates api-manager/kamailio but leaves Caddy silently serving
    # the old certificate on 443 until something restarts it by hand.
    if [[ "$proxy_recreated" == "true" ]] || grep -qx "web-proxy" <<< "$running_services"; then
        log_info "  Restarting web-proxy (file-mounted certs)..."
        (cd "$PROJECT_DIR" && compose_exec restart web-proxy) || return $?
    else
        log_info "  web-proxy not running — skipping restart (certs apply on next start)"
    fi
}

# =============================================================================
# Main
# =============================================================================

main() {
    # Result-line guarantee: registered here, not at top level (§2.2 pattern).
    trap certs_exit_trap EXIT

    parse_args "$@"

    if ! command -v openssl &> /dev/null; then
        die 2 "openssl is required but not installed"
    fi

    resolve_domain
    resolve_web_reverse_proxy
    validate_cert

    if [[ "$(komodo_mode)" != "none" ]]; then
        check_komodo_value_sizes
    fi

    if [[ "$CERTS_CHECK_ONLY" == "true" ]]; then
        log_info "Check-only mode: nothing installed"
        emit_result ok "domain=$TARGET_DOMAIN expires=$CERT_EXPIRES_DATE action=check-only"
        return 0
    fi

    if [[ "$(komodo_mode)" != "none" ]]; then
        # Nothing has been changed yet: a Komodo that cannot take the change
        # ends the run here and leaves .certs-pending behind.
        compose_env_setup || komodo_precheck_failed 21
        komodo_precheck
        install_layout
        local step_rc=0
        update_env_certs || step_rc=$?
        if [[ $step_rc -ne 0 ]]; then
            komodo_precheck_failed "$step_rc"
        fi
        recreate_services || step_rc=$?
        if [[ $step_rc -ne 0 ]]; then
            komodo_precheck_failed "$step_rc"
        fi
        komodo_clear_marker .certs-pending
    else
        install_layout
        update_env_certs
        recreate_services
    fi

    echo ""
    log_info "Certificate installation complete."
    emit_result ok "domain=$TARGET_DOMAIN expires=$CERT_EXPIRES_DATE"
}

main "$@"
