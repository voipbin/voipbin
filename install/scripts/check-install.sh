#!/bin/bash
# VoIPBin Install - Post-Install Smoke Check (design §2.8, VOIP-1275)
# Unprivileged, read-only, mode-aware self-verification an agent (or human)
# runs after start.sh, replacing "eyeball the start.sh summary".
#
# Usage: ./scripts/check-install.sh
#
# Output contract: one "CHECK <name>: pass|fail|skip <detail>" line per check,
# then a final machine-parseable line:
#   VOIPBIN_CHECK: status=pass|fail passed=N failed=M mode=<internal|external>
# Exit 0 only when no check fails (skips do not fail the run).
#
# Deliberately NO `set -e`: individual probes are expected to fail on a broken
# install, and the script's job is to keep going and report all of them.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Override-friendly for test isolation. Blast radius: an operator's exported
# PROJECT_DIR redirects which tree this script operates on — deliberate.
PROJECT_DIR="${PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"
CERTS_DIR="${CERTS_DIR:-$PROJECT_DIR/certs}"
# resolv.conf paths (overridable so tests can stub host probes)
RESOLV_CONF="${RESOLV_CONF:-/etc/resolv.conf}"
RESOLV_BACKUP="${RESOLV_BACKUP:-/etc/resolv.conf.voipbin-backup}"

# Source common functions
source "$SCRIPT_DIR/common.sh"

# =============================================================================
# Check bookkeeping
# =============================================================================

CHECKS_PASSED=0
CHECKS_FAILED=0

# check_result <name> <pass|fail|skip> [detail...]
check_result() {
    local name="$1"
    local result="$2"
    shift 2

    if [[ $# -gt 0 ]]; then
        echo "CHECK $name: $result $*"
    else
        echo "CHECK $name: $result"
    fi

    case "$result" in
        pass) CHECKS_PASSED=$((CHECKS_PASSED + 1)) ;;
        fail) CHECKS_FAILED=$((CHECKS_FAILED + 1)) ;;
    esac
}

# =============================================================================
# .env-derived values (read once in main, used by the checks)
# =============================================================================

load_check_env() {
    CHECK_MODE=$(get_domain_mode "$ENV_FILE")
    CHECK_TLS_MODE=$(get_env_var "$ENV_FILE" TLS_MODE)
    CHECK_BASE_DOMAIN=$(get_env_var "$ENV_FILE" BASE_DOMAIN)
    [[ -z "$CHECK_BASE_DOMAIN" ]] && CHECK_BASE_DOMAIN="voipbin.test"
    CHECK_HOST_IP=$(get_env_var "$ENV_FILE" HOST_EXTERNAL_IP)
    CHECK_KAMAILIO_IP=$(get_env_var "$ENV_FILE" KAMAILIO_EXTERNAL_IP)
    CHECK_DOMAIN_EXT=$(get_env_var "$ENV_FILE" DOMAIN_NAME_EXTENSION)
    CHECK_WEB_REVERSE_PROXY=$(get_env_var "$ENV_FILE" WEB_REVERSE_PROXY)
    CHECK_PROFILES=$(get_env_var "$ENV_FILE" COMPOSE_PROFILES)
}

# =============================================================================
# Checks (design §2.8 table). Each emits exactly one CHECK line.
# =============================================================================

# COMPOSE_PROFILES shell-vs-.env conflict + stale pre-dual-mode .env (§2.5/§6).
# Shares check_compose_profiles_conflict with start.sh (defined in common.sh).
check_compose_profiles() {
    if check_compose_profiles_conflict "$ENV_FILE" > /dev/null 2>&1; then
        check_result compose-profiles pass "COMPOSE_PROFILES consistent with .env"
    else
        check_result compose-profiles fail "$COMPOSE_PROFILES_CONFLICT_REASON"
    fi
}

# Service count: `config --services` vs `ps --status running`, derived (not
# hardcoded) so it self-maintains as services are added. Both commands run
# with the identical environment and the .env-sourced COMPOSE_PROFILES —
# the count only means something if both apply the same profile filter.
check_services() {
    local expected running rows name status kind
    local bad=() known=0 optional=()
    expected=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$CHECK_PROFILES" docker compose config --services 2>/dev/null | grep -c .)
    running=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$CHECK_PROFILES" docker compose ps --status running -q 2>/dev/null | grep -c .)
    rows=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$CHECK_PROFILES" docker compose ps --format '{{.Name}}\t{{.Status}}' 2>/dev/null || true)

    if [[ "$expected" -eq 0 ]]; then
        check_result services fail "docker compose config --services returned nothing (docker unavailable?)"
        return
    fi
    # Classify every unhealthy/restarting/exited row (container_issue_kind,
    # common.sh): a missing healthcheck binary is a known non-fault, and
    # tts-manager without TTS credentials is an optional feature that is
    # not configured; it is also left out of the running-count comparison.
    while IFS=$'\t' read -r name status; do
        [[ -z "$name" ]] && continue
        echo "$status" | grep -qiE 'unhealthy|restarting|exited' || continue
        kind=$(container_issue_kind "$name" "$status")
        case "$kind" in
            known-healthcheck) known=$((known + 1)) ;;
            optional-tts) optional+=("$name") ;;
            ok) ;;
            *) bad+=("$name") ;;
        esac
    done <<< "$rows"
    if [[ ${#bad[@]} -gt 0 ]]; then
        check_result services fail "unhealthy/restarting/exited: ${bad[*]}"
        return
    fi
    expected=$((expected - ${#optional[@]}))
    if [[ "$running" -ne "$expected" ]]; then
        check_result services fail "running=$running expected=$expected (docker compose ps for details)"
        return
    fi
    local detail="running=$running/$expected, none unhealthy"
    [[ "$known" -gt 0 ]] && detail="running=$running/$expected, $known with no healthcheck binary (known, not a fault)"
    [[ ${#optional[@]} -gt 0 ]] && detail+="; optional feature not configured: ${optional[*]} (to enable, set GOOGLE_APPLICATION_CREDENTIALS to a Google Cloud key file in .env; on a Komodo install in the Komodo Variable VOIPBIN__GOOGLE_APPLICATION_CREDENTIALS)"
    check_result services pass "$detail"
}

# Cert trust chain.
# internal: the issuer of certs/api/cert.pem must be the mkcert CA actually
#   installed on this host (catches the CAROOT-under-sudo mismatch, §2.5).
# external: local expiry must be >14 days; the real chain validation is the
#   tls check below (curl without -k).
check_cert_trust() {
    local api_cert="$CERTS_DIR/api/cert.pem"

    if [[ "$CHECK_MODE" == "external" ]]; then
        if [[ ! -f "$api_cert" ]]; then
            check_result cert-trust fail "no $api_cert — install your certificate: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>"
            return
        fi
        if openssl x509 -in "$api_cert" -noout -checkend $((14 * 24 * 3600)) &> /dev/null; then
            local expires
            expires=$(openssl x509 -in "$api_cert" -noout -enddate 2>/dev/null | cut -d'=' -f2)
            check_result cert-trust pass "certificate valid >14 days (until $expires)"
        else
            check_result cert-trust fail "certificate expires within 14 days (or is expired) — renew and re-run ./scripts/install-certs.sh"
        fi
        return
    fi

    # internal: browser trust is only expected with mkcert-managed certs
    if [[ "$CHECK_TLS_MODE" == "selfsigned" ]]; then
        check_result cert-trust skip "TLS_MODE=selfsigned (browser trust not expected)"
        return
    fi
    if [[ ! -f "$api_cert" ]]; then
        check_result cert-trust fail "no $api_cert — TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise run: sudo ./scripts/setup-host.sh (safe to repeat), then sudo CAROOT=\"\$(mkcert -CAROOT)\" ./voipbin start, then sudo ./voipbin restart kamailio"
        return
    fi
    if ! command -v mkcert &> /dev/null; then
        check_result cert-trust fail "mkcert not installed — TLS_MODE=byo: ignore this check and run ./scripts/doctor.sh; otherwise run: sudo ./scripts/setup-host.sh"
        return
    fi

    local caroot ca_subject cert_issuer
    caroot=$(mkcert -CAROOT 2>/dev/null)
    if [[ -z "$caroot" || ! -f "$caroot/rootCA.pem" ]]; then
        check_result cert-trust fail "no mkcert root CA at ${caroot:-<unknown>}/rootCA.pem — TLS_MODE=byo: ignore this check (it compares with the mkcert CA, not with yours) and run ./scripts/doctor.sh; otherwise run: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT=\"\$(mkcert -CAROOT)\" ./voipbin start, then sudo ./voipbin restart kamailio"
        return
    fi

    ca_subject=$(openssl x509 -in "$caroot/rootCA.pem" -noout -subject 2>/dev/null | sed 's/^subject= *//')
    cert_issuer=$(openssl x509 -in "$api_cert" -noout -issuer 2>/dev/null | sed 's/^issuer= *//')
    if [[ -n "$cert_issuer" && "$cert_issuer" == "$ca_subject" ]]; then
        check_result cert-trust pass "cert issuer matches the mkcert CA at $caroot"
    else
        check_result cert-trust fail "cert issuer does not match the mkcert CA at $caroot (CAROOT mismatch?) — TLS_MODE=byo: ignore this check (it compares with the mkcert CA, not with yours) and run ./scripts/doctor.sh; otherwise run: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT=\"\$(mkcert -CAROOT)\" ./voipbin start, then sudo ./voipbin restart kamailio"
    fi
}

# DNS resolution: api.<d> -> HOST_EXTERNAL_IP, sip.<d> -> KAMAILIO_EXTERNAL_IP.
# internal: against CoreDNS directly (dig @127.0.0.1).
# external: against the system resolver; a mismatch fails and lists the
#   expected records (the operator owns them, §2.9 runbook).
check_dns() {
    if ! command -v dig &> /dev/null; then
        check_result dns skip "dig not installed"
        return
    fi

    local resolver=()
    if [[ "$CHECK_MODE" == "internal" ]]; then
        resolver=("@127.0.0.1")
    fi

    local api_result sip_result
    api_result=$(dig +short +time=2 +tries=1 "${resolver[@]}" "api.$CHECK_BASE_DOMAIN" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
    sip_result=$(dig +short +time=2 +tries=1 "${resolver[@]}" "sip.$CHECK_BASE_DOMAIN" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)

    if [[ "$api_result" == "$CHECK_HOST_IP" && "$sip_result" == "$CHECK_KAMAILIO_IP" ]]; then
        check_result dns pass "api.$CHECK_BASE_DOMAIN -> $api_result, sip.$CHECK_BASE_DOMAIN -> $sip_result"
        return
    fi

    if [[ "$CHECK_MODE" == "external" ]]; then
        check_result dns fail "expected records: api.$CHECK_BASE_DOMAIN A $CHECK_HOST_IP, sip.$CHECK_BASE_DOMAIN A $CHECK_KAMAILIO_IP (got api=${api_result:-none}, sip=${sip_result:-none}) — see the DNS runbook in README.md"
    else
        check_result dns fail "api.$CHECK_BASE_DOMAIN=${api_result:-none} (want $CHECK_HOST_IP), sip.$CHECK_BASE_DOMAIN=${sip_result:-none} (want $CHECK_KAMAILIO_IP) — run: sudo ./scripts/setup-host.sh"
    fi
}

# TLS chain to the API.
# internal: validate against the mkcert CA, falling back to -k (selfsigned).
# external: NO -k — the chain must validate with the system trust store.
check_tls() {
    local url="https://api.$CHECK_BASE_DOMAIN:8443/ping"

    if [[ "$CHECK_MODE" == "external" ]]; then
        if curl -fsS -o /dev/null --max-time 10 "$url" 2>/dev/null; then
            check_result tls pass "chain validates without -k for $url"
        else
            check_result tls fail "TLS chain did not validate for $url (without -k) — check DNS and ./scripts/install-certs.sh"
        fi
        return
    fi

    # internal: mkcert CA first, then -k fallback (selfsigned installs)
    local caroot=""
    if command -v mkcert &> /dev/null; then
        caroot=$(mkcert -CAROOT 2>/dev/null)
    fi
    if [[ -n "$caroot" && -f "$caroot/rootCA.pem" ]] && \
       curl -fsS -o /dev/null --max-time 10 --cacert "$caroot/rootCA.pem" "$url" 2>/dev/null; then
        check_result tls pass "chain validates against the mkcert CA for $url"
        return
    fi
    if curl -fsSk -o /dev/null --max-time 10 "$url" 2>/dev/null; then
        check_result tls pass "reachable with -k fallback (certificate not browser-trusted) for $url"
        return
    fi
    check_result tls fail "$url unreachable over TLS"
}

# API liveness: /ping responds (independent of chain validity).
check_api_ping() {
    local url="https://api.$CHECK_BASE_DOMAIN:8443/ping"
    local http_code
    http_code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null)

    if [[ "$http_code" == "200" ]]; then
        check_result api-ping pass "$url -> 200"
    else
        check_result api-ping fail "$url -> ${http_code:-no response}"
    fi
}

# VOIP-1325: the port-suffixed :8443 checks above (check_tls/check_api_ping)
# hit api-manager DIRECTLY, bypassing Caddy entirely — so a Caddy that is up
# but misconfigured (e.g. the round-2-review HIGH-A case: every proxied
# request 502s) passes both of them while the actual customer-facing,
# port-less path the whole flag exists for is completely broken. Only runs
# when the proxy is actually enabled; skipped otherwise.
check_web_proxy() {
    if [[ "${CHECK_WEB_REVERSE_PROXY,,}" != "true" ]]; then
        check_result web-proxy skip "WEB_REVERSE_PROXY is not enabled"
        return
    fi

    local url="https://api.$CHECK_BASE_DOMAIN/ping"
    local http_code
    # No -k: this is the real path a customer's browser takes, so the chain
    # must validate exactly like check_tls's external-mode branch does.
    http_code=$(curl -fsS -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null)

    if [[ "$http_code" == "200" ]]; then
        check_result web-proxy pass "$url -> 200 (via Caddy reverse proxy)"
    else
        check_result web-proxy fail "$url -> ${http_code:-no response} (Caddy reverse proxy — check: docker compose logs web-proxy)"
    fi
}

# Channel webhooks: GET an allowed path without an account id. hook-manager
# answers 500 ("no customer info"), which shows DNS, the certificate, the
# Caddy hook site and Caddy -> hook-manager TLS. It does not show that
# conversation-manager is up. Never a failure: an install that has no hook DNS
# or certificate only cannot receive channel messages.
check_hook_webhook() {
    if [[ "${CHECK_WEB_REVERSE_PROXY,,}" != "true" ]]; then
        check_result hook-webhook skip "WEB_REVERSE_PROXY is not enabled"
        return
    fi

    local url="https://hook.$CHECK_BASE_DOMAIN/v1.0/conversation/"
    local http_code
    # No -k: LINE and the other providers require a certificate they trust.
    http_code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null)

    if [[ "$http_code" == "500" ]]; then
        check_result hook-webhook pass "$url reaches hook-manager"
    else
        check_result hook-webhook skip "$url -> ${http_code:-no response}: channel messages cannot arrive yet (README.md \"Receiving Messages From Channels\")"
    fi
}

# Realm config sanity: the RUNNING registrar-manager's DOMAIN_NAME_EXTENSION
# must equal the .env value — a stale container keeps minting extensions with
# the old realm domain.
check_realm() {
    local running_ext
    running_ext=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' voipbin-registrar-mgr 2>/dev/null \
        | grep '^DOMAIN_NAME_EXTENSION=' | head -1 | cut -d'=' -f2-)

    if [[ -z "$running_ext" ]]; then
        check_result realm fail "registrar-manager not running or not inspectable (docker inspect voipbin-registrar-mgr)"
        return
    fi
    if [[ "$running_ext" == "$CHECK_DOMAIN_EXT" ]]; then
        check_result realm pass "registrar-manager DOMAIN_NAME_EXTENSION=$running_ext matches .env"
    else
        check_result realm fail "running=$running_ext .env=$CHECK_DOMAIN_EXT — recreate: $(realm_recreate_hint)"
    fi
}

# Scheduler present and firing (VOIP-1281): schedule-manager is running, and
# three of its seeded platform schedules (number-renew, execution-retention,
# database-backup) are enabled — proof the DB seed migration applied and the
# dispatch loop has something to fire. database-backup is seeded disabled and
# start.sh enables it. Does not assert a recent tm_last_run:
# right after a fresh install none of the daily/nightly jobs have had a slot
# yet, so that would false-fail a healthy install.
check_scheduler() {
    local list_json
    list_json=$(docker exec voipbin-schedule-mgr /app/bin/schedule-control schedule list 2>/dev/null)

    if [[ -z "$list_json" ]]; then
        check_result scheduler fail "schedule-manager not running or not inspectable (docker inspect voipbin-schedule-mgr)"
        return
    fi
    if ! command -v jq &> /dev/null; then
        check_result scheduler skip "jq not installed"
        return
    fi

    local missing enabled_count
    missing=""
    for name in number-renew execution-retention database-backup; do
        local enabled
        enabled=$(echo "$list_json" | jq -r --arg n "$name" '.[] | select(.name == $n) | .enabled')
        if [[ "$enabled" != "true" ]]; then
            missing="$missing $name"
        fi
    done
    enabled_count=$(echo "$list_json" | jq -r '[.[] | select(.enabled == true)] | length')

    if [[ -n "$missing" ]]; then
        check_result scheduler fail "schedule(s) missing or disabled:$missing — check the schedule_schedules seed migration and docker logs voipbin-schedule-mgr"
        return
    fi
    check_result scheduler pass "schedule-manager present, $enabled_count schedule(s) enabled (number-renew, execution-retention, database-backup)"
}

# resolv.conf state matches the mode.
# internal: must point at CoreDNS (127.0.0.1).
# external: must be untouched — no 127.0.0.1 hijack, no .voipbin-backup and no
#   .voipbin-upstreams.
check_resolv_conf() {
    local hijacked="false" backup_exists="false" upstreams_exists="false" fallback_count=0
    grep -qE "^[[:space:]]*nameserver[[:space:]]+127\.0\.0\.1" "$RESOLV_CONF" 2>/dev/null && hijacked="true"
    [[ -f "$RESOLV_BACKUP" ]] && backup_exists="true"
    if [[ -f "$RESOLV_UPSTREAMS" ]]; then
        upstreams_exists="true"
        # $RESOLV_UPSTREAMS stores bare IPs, one per line (no "nameserver "
        # prefix — that's added when write_resolv_conf_with_fallback
        # composes $RESOLV_CONF from this file).
        # `grep -c` exits 1 on a zero match, and `|| echo 0` inside a
        # command substitution would then capture BOTH grep's own "0"
        # stdout and the echo's "0" — a two-line result that corrupts the
        # single-line CHECK output contract. Split the fallback out.
        fallback_count=$(grep -c '.' "$RESOLV_UPSTREAMS" 2>/dev/null)
        fallback_count="${fallback_count:-0}"
    fi

    if [[ "$CHECK_MODE" == "internal" ]]; then
        if [[ "$hijacked" == "true" ]]; then
            check_result resolv-conf pass "$RESOLV_CONF points at CoreDNS (127.0.0.1), fallback: $fallback_count upstream(s)"
        else
            check_result resolv-conf fail "$RESOLV_CONF does not point at 127.0.0.1 — run: sudo ./scripts/setup-host.sh"
        fi
        return
    fi

    # external: leftover internal-mode DNS hijack state is a failure
    if [[ "$hijacked" == "true" || "$backup_exists" == "true" || "$upstreams_exists" == "true" ]]; then
        check_result resolv-conf fail "leftover internal-mode DNS state (hijacked=$hijacked backup=$backup_exists upstreams=$upstreams_exists) — run: sudo ./scripts/setup-dns.sh --uninstall"
    else
        check_result resolv-conf pass "resolv.conf untouched (no hijack, no backup, no upstreams state)"
    fi
}

# =============================================================================
# Main
# =============================================================================

main() {
    echo ""
    echo "=============================================="
    echo "  VoIPBin Install - Install Check"
    echo "=============================================="
    echo ""

    if [[ ! -f "$ENV_FILE" ]]; then
        log_error "no .env at $ENV_FILE — run ./scripts/init.sh first"
        echo "VOIPBIN_CHECK: status=fail passed=0 failed=1 mode=unknown reason=\"no .env — run ./scripts/init.sh first\""
        exit 1
    fi

    # Compose reads .env plus the rendered Komodo copy when there is one.
    if ! compose_env_setup; then
        echo "VOIPBIN_CHECK: status=fail passed=0 failed=1 mode=unknown reason=\"Komodo environment files unusable\""
        exit 1
    fi

    load_check_env
    log_info "Install mode: $CHECK_MODE (base domain: $CHECK_BASE_DOMAIN)"
    echo ""

    check_compose_profiles
    check_services
    check_cert_trust
    check_dns
    check_tls
    check_api_ping
    check_web_proxy
    check_hook_webhook
    check_realm
    check_scheduler
    check_resolv_conf

    echo ""
    local status="pass"
    [[ "$CHECKS_FAILED" -gt 0 ]] && status="fail"
    echo "VOIPBIN_CHECK: status=$status passed=$CHECKS_PASSED failed=$CHECKS_FAILED mode=$CHECK_MODE"

    [[ "$status" == "pass" ]] && exit 0
    exit 1
}

main "$@"
