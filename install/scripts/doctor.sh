#!/bin/bash
# VoIPBin Install - Install Doctor (VOIP-1280)
# Unprivileged, read-only, any-stage diagnose-and-prescribe helper. Runs before
# init.sh has ever run, mid-install, or against a running stack; diagnoses
# everything it can and prints the exact recovery command for every failure.
# The doctor never mutates anything - it only diagnoses and prescribes.
#
# Usage: ./scripts/doctor.sh
# Output contract (voipbin/sandbox docs/plans/2026-08-02-sandbox-doctor-design.md §3):
#   DOCTOR <name>: pass|fail|warn|skip <detail>   (one line per check)
#   FIX <name>: <exact command or action>   (immediately after its DOCTOR fail/warn line)
# `grep '^FIX '` yields every prescription exactly once, in check order - the
# summary re-lists them as indented, non-FIX-prefixed lines.
# Final machine-parseable line (the last line of output):
#   VOIPBIN_DOCTOR: status=pass|fail passed=N failed=M warned=K mode=<internal|external|unknown>
#   early abort (cannot even start): VOIPBIN_DOCTOR: status=error reason="..."
# Exit codes: 0 only when failed=0 (warns and skips never fail the run); 1 when
# any check failed; 2 environment error. Counter semantics: pass/fail/warn
# increment their counters, skip increments nothing.
# Deliberately NO `set -e`: individual probes are expected to fail on a broken
# install, and the script's job is to keep going and report all of them.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Override-friendly for test isolation. Blast radius: an operator's exported
# PROJECT_DIR redirects which tree this script operates on - deliberate.
PROJECT_DIR="${PROJECT_DIR:-$(dirname "$SCRIPT_DIR")}"
ENV_FILE="${ENV_FILE:-$PROJECT_DIR/.env}"
CERTS_DIR="${CERTS_DIR:-$PROJECT_DIR/certs}"
# resolv.conf path (overridable so tests can stub host probes)
RESOLV_CONF="${RESOLV_CONF:-/etc/resolv.conf}"
# Disk thresholds in GiB (overridable so tests can exercise both edges)
DOCTOR_DISK_MIN_GB="${DOCTOR_DISK_MIN_GB:-3}"
DOCTOR_DISK_WARN_GB="${DOCTOR_DISK_WARN_GB:-15}"

# Guarded single-line source: the only exit-2 path, taken before any helper
# exists. The bats loader's sed substitution comments out this whole line,
# guard suffix included.
source "$SCRIPT_DIR/common.sh" || { echo 'VOIPBIN_DOCTOR: status=error reason="common.sh missing"'; exit 2; }

# =============================================================================
# Check bookkeeping
# =============================================================================
CHECKS_PASSED=0
CHECKS_FAILED=0
CHECKS_WARNED=0
PRESCRIPTIONS=()
DOCTOR_DOCKER_OK=false
DOCTOR_STAGE=""
DOCTOR_ENVFILE_FAILED=false
# All mysql invocations read the password from the CONTAINER's env
# (MYSQL_ROOT_PASSWORD), never the host argv (the migrate.sh MYSQL_IN_DB idiom).
DOCTOR_MYSQL_IN_DB='exec mysql -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}"'
DOCTOR_MYSQLADMIN_IN_DB='exec mysqladmin -u"$0" -p"${MYSQL_ROOT_PASSWORD:-root_password}" ping'

# doctor_result <name> <pass|fail|warn|skip> [detail...]
doctor_result() {
    local name="$1" result="$2"
    shift 2
    if [[ $# -gt 0 ]]; then echo "DOCTOR $name: $result $*"; else echo "DOCTOR $name: $result"; fi
    case "$result" in
        pass) CHECKS_PASSED=$((CHECKS_PASSED + 1)) ;;
        fail) CHECKS_FAILED=$((CHECKS_FAILED + 1)) ;;
        warn) CHECKS_WARNED=$((CHECKS_WARNED + 1)) ;;
    esac
    # skip increments nothing
}

# doctor_fix <name> <command...>: FIX line + collect for the summary re-list.
doctor_fix() { local name="$1"; shift; echo "FIX $name: $*"; PRESCRIPTIONS+=("[$name] $*"); }

# doctor_fail/doctor_warn <name> <detail> <fix>: result line + its FIX in one call.
doctor_fail() { doctor_result "$1" fail "$2"; doctor_fix "$1" "$3"; }
doctor_warn() { doctor_result "$1" warn "$2"; doctor_fix "$1" "$3"; }

doctor_join() {  # doctor_join <sep> <items...>
    local sep="$1" out="" x; shift
    for x in "$@"; do out+="${out:+$sep}$x"; done
    printf '%s' "$out"
}

# =============================================================================
# .env-derived values, stage detection, gates
# =============================================================================
load_doctor_env() {
    DOCTOR_MODE=$(get_domain_mode "$ENV_FILE")
    DOCTOR_TLS_MODE=$(get_env_var "$ENV_FILE" TLS_MODE)
    DOCTOR_BASE_DOMAIN=$(get_env_var "$ENV_FILE" BASE_DOMAIN)
    [[ -z "$DOCTOR_BASE_DOMAIN" ]] && DOCTOR_BASE_DOMAIN="voipbin.test"
    DOCTOR_HOST_IP=$(get_env_var "$ENV_FILE" HOST_EXTERNAL_IP)
    DOCTOR_KAMAILIO_IP=$(get_env_var "$ENV_FILE" KAMAILIO_EXTERNAL_IP)
    DOCTOR_DOMAIN_EXT=$(get_env_var "$ENV_FILE" DOMAIN_NAME_EXTENSION)
    DOCTOR_PROFILES=$(get_env_var "$ENV_FILE" COMPOSE_PROFILES)
    DOCTOR_WEB_REVERSE_PROXY=$(get_env_var "$ENV_FILE" WEB_REVERSE_PROXY)
    DOCTOR_OS=$(detect_os)
}

# detect_stage -> preinstall|prestart|running (design §4). Needs
# DOCTOR_DOCKER_OK, so it runs right after the docker check.
detect_stage() {
    if [[ ! -f "$ENV_FILE" ]]; then echo "preinstall"; return; fi
    local running=0
    if [[ "$DOCTOR_DOCKER_OK" == "true" ]]; then
        running=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps --status running -q 2>/dev/null | grep -c .)
    fi
    if [[ "$running" -gt 0 ]]; then echo "running"; else echo "prestart"; fi
}

# install_gate <name>: category-2 stage gate - skip + return 1 in pre-install.
install_gate() {
    if [[ "$DOCTOR_STAGE" == "preinstall" ]]; then doctor_result "$1" skip "no .env"; return 1; fi
    return 0
}

# runtime_gate <name>: category-3 gate. Docker gate first (design §4: skip,
# never cascade-fail), then stage gates.
runtime_gate() {
    local name="$1"
    if [[ "$DOCTOR_DOCKER_OK" != "true" ]]; then doctor_result "$name" skip "docker unavailable"; return 1; fi
    if [[ "$DOCTOR_STAGE" == "preinstall" ]]; then doctor_result "$name" skip "no .env"; return 1; fi
    if [[ "$DOCTOR_STAGE" != "running" ]]; then
        doctor_result "$name" skip "stack not running — run ./scripts/start.sh"
        return 1
    fi
    return 0
}

# =============================================================================
# Category 1 - prerequisites (always run, no .env needed)
# =============================================================================
check_docker() {
    DOCTOR_DOCKER_OK=false
    command -v docker &> /dev/null || { doctor_fail docker "docker not installed" "install docker (https://docs.docker.com/engine/install/)"; return; }
    docker info &> /dev/null || { doctor_fail docker "docker daemon unreachable" "sudo systemctl start docker"; return; }
    DOCTOR_DOCKER_OK=true
    doctor_result docker pass "docker installed and daemon reachable"
}

# Group membership matters only when the daemon is not reachable unprivileged.
# EUID=0: evaluate for SUDO_USER; real root login (SUDO_USER unset) skips (§7).
check_docker_group() {
    if [[ "$EUID" -eq 0 && -z "${SUDO_USER:-}" ]]; then doctor_result docker-group skip "running as root"; return; fi
    if [[ "$EUID" -eq 0 ]]; then
        if id -nG "$SUDO_USER" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
            doctor_result docker-group pass "$SUDO_USER is in the docker group"
        else
            doctor_warn docker-group "$SUDO_USER is not in the docker group" "sudo usermod -aG docker $SUDO_USER and re-login"
        fi
        return
    fi
    if id -nG 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
        doctor_result docker-group pass "current user is in the docker group"
    elif [[ "$DOCTOR_DOCKER_OK" == "true" ]]; then
        doctor_result docker-group pass "docker reachable unprivileged (group membership not required)"
    else
        doctor_warn docker-group "not in the docker group and the daemon is not reachable unprivileged" 'sudo usermod -aG docker $USER and re-login'
    fi
}

# >= 2.24.4: the docker-compose.test.yml !reset/!override merge tags need it.
check_compose_version() {
    if [[ "$DOCTOR_DOCKER_OK" != "true" ]]; then doctor_result compose-version skip "docker unavailable"; return; fi
    local ver min="2.24.4"
    ver=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose version --short 2>/dev/null); ver="${ver#v}"
    if [[ -z "$ver" ]]; then
        doctor_fail compose-version "docker compose v2 not available" "upgrade docker compose to >= $min"
    elif [[ "$(printf '%s\n%s\n' "$min" "$ver" | sort -V | head -1)" != "$min" ]]; then
        doctor_fail compose-version "docker compose $ver < $min (merge-tag support required)" "upgrade docker compose to >= $min"
    else
        doctor_result compose-version pass "docker compose $ver (>= $min)"
    fi
}

# openssl/curl missing -> fail; dig missing -> warn (dns checks will skip);
# mkcert -> fail only when mode=internal and TLS_MODE=mkcert.
check_tools() {
    local missing_fail=() t mkcert_required="false" dig_missing="false"
    for t in openssl curl; do command -v "$t" &> /dev/null || missing_fail+=("$t"); done
    if [[ "$DOCTOR_MODE" == "internal" && "$DOCTOR_TLS_MODE" == "mkcert" ]]; then
        mkcert_required="true"
        command -v mkcert &> /dev/null || missing_fail+=("mkcert")
    fi
    command -v dig &> /dev/null || dig_missing="true"
    if [[ ${#missing_fail[@]} -gt 0 ]]; then
        local nonmkcert=() m fix=""
        for m in "${missing_fail[@]}"; do [[ "$m" == "mkcert" ]] || nonmkcert+=("$m"); done
        [[ ${#nonmkcert[@]} -gt 0 ]] && fix="sudo apt install ${nonmkcert[*]} (or your distro equivalent)"
        if [[ " ${missing_fail[*]} " == *" mkcert "* ]]; then
            fix+="${fix:+; }mkcert: sudo ./scripts/setup-host.sh"
        fi
        local detail="missing: ${missing_fail[*]}"  # a missing dig is not swallowed by the fail path
        [[ "$dig_missing" == "true" ]] && detail+="; dig also missing (dns checks will skip)"
        doctor_fail tools "$detail" "$fix"
        return
    fi
    if [[ "$dig_missing" == "true" ]]; then
        doctor_warn tools "dig not installed (dns resolution checks will skip)" "sudo apt install dnsutils (or your distro equivalent)"
        return
    fi
    local present="openssl curl dig"
    [[ "$mkcert_required" == "true" ]] && present+=" mkcert"
    doctor_result tools pass "$present present"
}

# Bind-address-aware port scan (design §5 port policy). 53: only 127.0.0.1 +
# HOST_EXTERNAL_IP matter (pre-install: detect_current_host_ip), with the
# systemd-resolved stubs 127.0.0.53/127.0.0.54 whitelisted; external mode
# deploys no coredns so 53 is not ours to claim. 5060/5061: wildcard or
# the addresses kamailio needs. 8443/3003-3005: the published 0.0.0.0 bind
# only. 80/443: only claimed when WEB_REVERSE_PROXY=true (Caddy, VOIP-1325) -
# otherwise unowned and not our business - and, like coredns's 53 case,
# matched on HOST_EXTERNAL_IP as well as wildcard: web-proxy binds
# ${HOST_EXTERNAL_IP:-0.0.0.0}:80/443 (docker-compose.yml), not a hardcoded
# wildcard, specifically because a wildcard bind collides at the kernel
# level with Kamailio's own host-networked bind on its dedicated
# KAMAILIO_EXTERNAL_IP:80/443 (used for WSS) even though the addresses
# differ (confirmed live, review round 1 of NOJIRA-Fix-web-proxy-port-bind-conflict).
# Matching wildcard-only here would make this exact scan blind to a foreign
# listener sitting on HOST_EXTERNAL_IP itself, the single most likely real
# conflict post-fix. KAMAILIO_EXTERNAL_IP is correctly NOT matched: a
# listener there is no longer a conflict with web-proxy after this fix.
# Ports held by our own running services pass; anything else on a needed
# address fails (best-effort process name via ss -tulnp).
check_ports() {
    if [[ "$DOCTOR_OS" == "macos" ]]; then doctor_result ports skip "unsupported on macos"; return; fi
    if ! command -v ss &> /dev/null; then doctor_result ports skip "ss not available"; return; fi
    local host_ip="$DOCTOR_HOST_IP" kamailio_ip="$DOCTOR_KAMAILIO_IP"
    if [[ "$DOCTOR_STAGE" == "preinstall" ]]; then host_ip=$(detect_current_host_ip); kamailio_ip=""; fi
    local running_services=""
    [[ "$DOCTOR_DOCKER_OK" == "true" && "$DOCTOR_STAGE" == "running" ]] && running_services=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps --status running --format '{{.Service}}' 2>/dev/null)
    local conflicts=() seen=$'\n' addrport procfield addr port proc owner relevant wildcard key
    # 127.0.0.1:8480 (hook-manager) is ours only once the compose file
    # publishes it: an install whose live docker-compose.yml predates the line
    # must not start failing over another process on that port.
    local hook_port="false" compose_file="$PROJECT_DIR/docker-compose.yml"
    [[ -f "$compose_file" ]] || compose_file="$PROJECT_DIR/docker-compose.yml.dist"
    grep -Eq '^[[:space:]]*-[[:space:]]*"?127\.0\.0\.1:8480:80"?[[:space:]]*$' "$compose_file" 2>/dev/null && hook_port="true"
    while read -r addrport procfield; do
        [[ "$addrport" == *:* ]] || continue
        port="${addrport##*:}"
        addr="${addrport%:*}"
        addr="${addr%\%*}"
        proc=$(sed -n 's/.*users:((\"\([^"]*\)\".*/\1/p' <<< "$procfield")
        wildcard="false"
        case "$addr" in 0.0.0.0|\*|\[::\]|::) wildcard="true" ;; esac
        owner=""
        relevant="false"
        case "$port" in
            53)
                [[ "$DOCTOR_MODE" == "external" ]] && continue
                [[ "$addr" == "127.0.0.53" || "$addr" == "127.0.0.54" ]] && continue
                if [[ "$wildcard" == "true" || "$addr" == "127.0.0.1" ]] || [[ -n "$host_ip" && "$addr" == "$host_ip" ]]; then relevant="true"; owner="coredns"; fi
                ;;
            5060|5061)
                if [[ "$wildcard" == "true" || "$addr" == "10.100.0.200" ]] || [[ -n "$kamailio_ip" && "$addr" == "$kamailio_ip" ]]; then relevant="true"; owner="kamailio"; fi
                ;;
            8443) [[ "$wildcard" == "true" ]] && { relevant="true"; owner="api-manager"; } ;;
            3003) [[ "$wildcard" == "true" ]] && { relevant="true"; owner="square-admin"; } ;;
            3004) [[ "$wildcard" == "true" ]] && { relevant="true"; owner="square-meet"; } ;;
            3005) [[ "$wildcard" == "true" ]] && { relevant="true"; owner="square-talk"; } ;;
            80|443)
                # VOIP-1325: only claimed when the Caddy web-proxy is active
                # (external mode + --web-reverse-proxy) — otherwise these are
                # ordinary unclaimed ports and any listener there is none of
                # our business. Matches wildcard OR HOST_EXTERNAL_IP (web-proxy's
                # actual bind address, see header comment above) — mirrors the
                # port-53/coredns branch.
                if [[ "${DOCTOR_WEB_REVERSE_PROXY,,}" == "true" ]] \
                    && { [[ "$wildcard" == "true" ]] || [[ -n "$host_ip" && "$addr" == "$host_ip" ]]; }; then
                    relevant="true"; owner="web-proxy"
                fi
                ;;
            8480)
                if [[ "$hook_port" == "true" ]] && [[ "$wildcard" == "true" || "$addr" == "127.0.0.1" ]]; then relevant="true"; owner="hook-manager"; fi
                ;;
            *) continue ;;
        esac
        [[ "$relevant" == "true" ]] || continue
        # our own stack holding the port while running is a pass
        if [[ -n "$owner" ]] && grep -qx "$owner" <<< "$running_services"; then continue; fi
        key="$addr:$port"
        [[ "$seen" == *$'\n'"$key"$'\n'* ]] && continue
        seen+="$key"$'\n'
        conflicts+=("$addr:$port(${proc:-unknown})")
    done < <(ss -tulnp 2>/dev/null | awk 'NR>1 && $5 ~ /:/ {print $5, $7}')
    local checked_ports="53 5060 5061 8443 3003-3005"
    [[ "${DOCTOR_WEB_REVERSE_PROXY,,}" == "true" ]] && checked_ports+=" 80 443"
    [[ "$hook_port" == "true" ]] && checked_ports+=" 8480"
    if [[ ${#conflicts[@]} -gt 0 ]]; then
        local first="${conflicts[0]}"
        first="${first%%(*}"; first="${first##*:}"
        doctor_fail ports "conflicting listeners: ${conflicts[*]}" "sudo lsof -i :$first to identify, then stop the conflicting service"
    else
        doctor_result ports pass "no conflicting listeners on $checked_ports"
    fi
}

check_disk_space() {
    local root=""
    [[ "$DOCTOR_DOCKER_OK" == "true" ]] && root=$(docker info -f '{{.DockerRootDir}}' 2>/dev/null)
    [[ -z "$root" ]] && root="/var/lib/docker"
    [[ -d "$root" ]] || root="$PROJECT_DIR"
    local free_kb free_gb; free_kb=$(df -P "$root" 2>/dev/null | awk 'NR==2 {print $4}')
    if [[ ! "$free_kb" =~ ^[0-9]+$ ]]; then doctor_result disk-space skip "df failed for $root"; return; fi
    free_gb=$((free_kb / 1024 / 1024))
    if [[ "$free_gb" -lt "$DOCTOR_DISK_MIN_GB" ]]; then
        doctor_fail disk-space "free=${free_gb}GiB < ${DOCTOR_DISK_MIN_GB}GiB at $root" "free disk space at $root or run: docker system prune"
    elif [[ "$free_gb" -lt "$DOCTOR_DISK_WARN_GB" ]]; then
        doctor_warn disk-space "free=${free_gb}GiB < ${DOCTOR_DISK_WARN_GB}GiB at $root" "free disk space at $root or run: docker system prune"
    else
        doctor_result disk-space pass "free=${free_gb}GiB at $root"
    fi
}

# =============================================================================
# Category 2 - install state (needs .env; otherwise skip)
# =============================================================================
# The exception to the category's skip rule: this check itself fails (not
# skips) in the pre-install stage - it is the check that defines that stage.
check_env_file() {
    if [[ -f "$ENV_FILE" ]]; then doctor_result env-file pass ".env present at $ENV_FILE"; return; fi
    doctor_fail env-file "no .env at $ENV_FILE" "./scripts/init.sh --yes"
    DOCTOR_ENVFILE_FAILED=true
}

check_domain_mode() {
    install_gate domain-mode || return
    local raw; raw=$(get_env_var "$ENV_FILE" DOMAIN_MODE)
    if [[ -n "$raw" && "$raw" != "internal" && "$raw" != "external" ]]; then
        doctor_fail domain-mode "DOMAIN_MODE='$raw' invalid (expected internal or external)" "set DOMAIN_MODE in .env to the mode of this install (internal or external)"
    elif ! grep -q '^COMPOSE_PROFILES=' "$ENV_FILE" 2>/dev/null; then
        doctor_fail domain-mode "COMPOSE_PROFILES key missing from .env" "add the line COMPOSE_PROFILES=internal-dns to .env (external mode: COMPOSE_PROFILES= or, with WEB_REVERSE_PROXY=true, COMPOSE_PROFILES=web-proxy)"
    else
        doctor_result domain-mode pass "DOMAIN_MODE=$DOCTOR_MODE, COMPOSE_PROFILES key present"
    fi
}

# Shares check_compose_profiles_conflict with start.sh/check-install.sh
# (common.sh); the reason is emitted verbatim.
check_compose_profiles() {
    install_gate compose-profiles || return
    if check_compose_profiles_conflict "$ENV_FILE" > /dev/null 2>&1; then
        doctor_result compose-profiles pass "COMPOSE_PROFILES consistent with .env"
    elif [[ "$COMPOSE_PROFILES_CONFLICT_REASON" == *"unset COMPOSE_PROFILES"* ]]; then
        doctor_fail compose-profiles "$COMPOSE_PROFILES_CONFLICT_REASON" "unset COMPOSE_PROFILES"
    else
        doctor_fail compose-profiles "$COMPOSE_PROFILES_CONFLICT_REASON" "add the line COMPOSE_PROFILES=internal-dns to .env"
    fi
}

# Internal-mode DNS: active resolv.conf nameserver line (commented lines do
# not count), coredns container up (docker-gated clause), CoreDNS answers
# matching .env. macOS parity caveat: probes resolv.conf, exactly like
# check-install's check_resolv_conf (deliberately not improved here).
check_dns_internal() {
    install_gate dns-internal || return
    local mode_why="external mode"; [[ "$DOCTOR_MODE" == "external" ]] || mode_why="domain mode invalid"
    if [[ "$DOCTOR_MODE" != "internal" ]]; then doctor_result dns-internal skip "$mode_why"; return; fi
    local resolv_bad="false" coredns_down="false" dig_bad="false" problems=() notes=()
    if ! grep -qE "^[[:space:]]*nameserver[[:space:]]+127\.0\.0\.1" "$RESOLV_CONF" 2>/dev/null; then
        resolv_bad="true"
        problems+=("$RESOLV_CONF has no active nameserver 127.0.0.1 line")
    fi
    if [[ "$DOCTOR_DOCKER_OK" != "true" ]]; then
        notes+=("coredns clause skipped: docker unavailable")
    elif [[ -z "$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps --status running -q coredns 2>/dev/null)" ]]; then
        coredns_down="true"
        problems+=("coredns container not running")
    fi
    if command -v dig &> /dev/null; then
        local api_r sip_r
        api_r=$(dig +short +time=2 +tries=1 @127.0.0.1 "api.$DOCTOR_BASE_DOMAIN" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
        sip_r=$(dig +short +time=2 +tries=1 @127.0.0.1 "sip.$DOCTOR_BASE_DOMAIN" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
        if [[ "$api_r" != "$DOCTOR_HOST_IP" || "$sip_r" != "$DOCTOR_KAMAILIO_IP" ]]; then
            dig_bad="true"
            problems+=("api.$DOCTOR_BASE_DOMAIN=${api_r:-none} (want $DOCTOR_HOST_IP), sip.$DOCTOR_BASE_DOMAIN=${sip_r:-none} (want $DOCTOR_KAMAILIO_IP)")
        fi
    else
        notes+=("resolution clause skipped: dig not installed")
    fi
    if [[ ${#problems[@]} -eq 0 ]]; then
        local detail="resolv.conf -> 127.0.0.1, coredns running, api/sip resolve to .env IPs"
        [[ ${#notes[@]} -gt 0 ]] && detail+=" ($(doctor_join '; ' "${notes[@]}"))"
        doctor_result dns-internal pass "$detail"
        return
    fi
    # setup-host owns resolv.conf/dns; the container-only remedy applies when
    # only the container is down (a consequent dig failure included).
    if [[ "$resolv_bad" == "true" || ( "$coredns_down" != "true" && "$dig_bad" == "true" ) ]]; then
        doctor_fail dns-internal "$(doctor_join '; ' "${problems[@]}")" "sudo ./scripts/setup-host.sh"
    else
        doctor_fail dns-internal "$(doctor_join '; ' "${problems[@]}")" "$(compose_hint up -d coredns)"
    fi
}

# External-mode DNS: every runbook record via the system resolver, diffed
# against .env - one indented line per mismatch/missing record, one DOCTOR
# fail with the count. The synthetic doctor-probe label tests the *.reg
# wildcard (the only way to test one).
check_dns_external() {
    install_gate dns-external || return
    local mode_why="internal mode"; [[ "$DOCTOR_MODE" == "internal" ]] || mode_why="domain mode invalid"
    if [[ "$DOCTOR_MODE" != "external" ]]; then doctor_result dns-external skip "$mode_why"; return; fi
    if ! command -v dig &> /dev/null; then doctor_result dns-external skip "dig not installed"; return; fi
    local d="$DOCTOR_BASE_DOMAIN" mismatches=0 total=0 r fqdn expected got diff_lines=()
    for r in api admin meet talk sip sip-service conference trunk pstn reg doctor-probe.reg; do
        case "$r" in
            api|admin|meet|talk) expected="$DOCTOR_HOST_IP" ;;
            *) expected="$DOCTOR_KAMAILIO_IP" ;;
        esac
        fqdn="$r.$d"; total=$((total + 1))
        # ALL A records comma-joined: a round-robin set matches when the expected IP is among the answers; mismatches show the full set
        got=$(dig +short +time=2 +tries=1 "$fqdn" 2>/dev/null | grep -E '^[0-9.]+$' | paste -sd, -)
        if [[ ",$got," != *",$expected,"* ]]; then
            mismatches=$((mismatches + 1))
            diff_lines+=("  $fqdn expected $expected got ${got:-NXDOMAIN}")
        fi
    done
    if [[ "$mismatches" -eq 0 ]]; then
        doctor_result dns-external pass "all $total records resolve to the .env IPs"
        return
    fi
    # diff lines print AFTER the DOCTOR/FIX pair (they attach to this check)
    doctor_fail dns-external "$mismatches of $total records missing or mismatched (see the DNS runbook in README.md)" "sudo ./voipbin dns (prints the record table with real values); see the DNS runbook in README.md"
    printf '%s\n' "${diff_lines[@]}"
}

# cert_san_covers <cert> <fqdn>: literal SAN match, or wildcard-aware -
# a SAN entry *.<parent> satisfies any single-label name under <parent>
# (mkcert certs carry voipbin.test + *.voipbin.test, never api.voipbin.test).
cert_san_covers() {
    local cert="$1" fqdn="$2" sans parent san
    sans=$(openssl x509 -in "$cert" -noout -ext subjectAltName 2>/dev/null | grep -o 'DNS:[^, ]*' | sed 's/^DNS://'); parent="${fqdn#*.}"
    [[ -z "$sans" ]] && return 1
    while IFS= read -r san; do
        [[ "$san" == "$fqdn" || "$san" == "*.$parent" ]] && return 0
    done <<< "$sans"
    return 1
}

# Presence + expiry (-checkend 0) + near-expiry (-checkend 1209600 - the
# option takes SECONDS; 1209600 = 14 days) run for every TLS_MODE. SAN and
# issuer clauses are TLS_MODE-gated: selfsigned skips both (the init.sh
# fallback generates a CN-only cert with no subjectAltName at all); mkcert
# checks SAN + CAROOT issuer (EUID=0 rules from §7); external/byo checks
# SAN + issuer != subject (not self-signed).
check_certs() {
    install_gate certs || return
    local cert="$CERTS_DIR/api/cert.pem" key="$CERTS_DIR/api/privkey.pem"
    if [[ ! -f "$cert" || ! -f "$key" ]]; then
        local mfix='TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start, then sudo ./voipbin restart kamailio'
        [[ "$DOCTOR_MODE" == "external" ]] && mfix="./scripts/install-certs.sh <fullchain.pem> <privkey.pem>"
        doctor_fail certs "missing $cert and/or $key" "$mfix"
        return
    fi
    local problems=() warns=() notes=() fix=""
    if ! openssl x509 -in "$cert" -noout -checkend 0 &> /dev/null; then
        problems+=("certificate expired")
        if [[ "$DOCTOR_MODE" == "external" ]]; then fix="renew and re-run ./scripts/install-certs.sh"; else fix='TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start, then sudo ./voipbin restart kamailio'; fi
    elif ! openssl x509 -in "$cert" -noout -checkend 1209600 &> /dev/null; then
        warns+=("certificate expires within 14 days")
    fi
    if [[ -z "$DOCTOR_TLS_MODE" ]]; then
        # a legacy .env without TLS_MODE must not false-fail as BYO self-signed
        notes+=("TLS_MODE unset (add TLS_MODE=mkcert, selfsigned or byo to .env, matching your certificate): SAN/issuer clauses skipped")
    elif [[ "$DOCTOR_TLS_MODE" == "selfsigned" ]]; then
        notes+=("TLS_MODE=selfsigned: SAN/issuer clauses skipped (CN-only cert by design)")
    else
        cert_san_covers "$cert" "api.$DOCTOR_BASE_DOMAIN" || problems+=("SAN does not cover api.$DOCTOR_BASE_DOMAIN (wildcard-aware match)")
        if [[ "$DOCTOR_MODE" == "internal" && "$DOCTOR_TLS_MODE" == "mkcert" ]]; then
            # CAROOT belongs to the invoking user, not root (§7)
            local caroot=""
            if [[ "$EUID" -eq 0 && -n "${SUDO_USER:-}" ]]; then
                caroot=$(sudo -u "$SUDO_USER" mkcert -CAROOT 2>/dev/null)
            elif [[ "$EUID" -eq 0 ]]; then
                caroot="__skip__"
                notes+=("running as root without SUDO_USER: issuer clause skipped")
            elif command -v mkcert &> /dev/null; then
                caroot=$(mkcert -CAROOT 2>/dev/null)
            fi
            if [[ "$caroot" != "__skip__" ]]; then
                if [[ -z "$caroot" || ! -f "$caroot/rootCA.pem" ]]; then
                    problems+=("no mkcert root CA at ${caroot:-<unknown>}/rootCA.pem")
                else
                    local ca_subject cert_issuer
                    ca_subject=$(openssl x509 -in "$caroot/rootCA.pem" -noout -subject 2>/dev/null | sed 's/^subject= *//')
                    cert_issuer=$(openssl x509 -in "$cert" -noout -issuer 2>/dev/null | sed 's/^issuer= *//')
                    if [[ -z "$cert_issuer" || "$cert_issuer" != "$ca_subject" ]]; then
                        problems+=("cert issuer does not match the mkcert CA at $caroot (CAROOT mismatch?)")
                    fi
                fi
            fi
        else
            local subj iss
            subj=$(openssl x509 -in "$cert" -noout -subject 2>/dev/null | sed 's/^subject= *//')
            iss=$(openssl x509 -in "$cert" -noout -issuer 2>/dev/null | sed 's/^issuer= *//')
            [[ -n "$subj" && "$subj" == "$iss" ]] && problems+=("certificate is self-signed (issuer equals subject)")
        fi
    fi
    if [[ ${#problems[@]} -gt 0 ]]; then
        if [[ -z "$fix" ]]; then
            if [[ "$DOCTOR_MODE" == "external" ]]; then fix="./scripts/install-certs.sh <fullchain.pem> <privkey.pem>"; else fix='TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start, then sudo ./voipbin restart kamailio'; fi
        fi
        doctor_fail certs "$(doctor_join '; ' "${problems[@]}")" "$fix"
        return
    fi
    if [[ ${#warns[@]} -gt 0 ]]; then
        if [[ "$DOCTOR_MODE" == "external" ]]; then fix="renew and re-run ./scripts/install-certs.sh"; else fix='TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start, then sudo ./voipbin restart kamailio'; fi
        doctor_warn certs "$(doctor_join '; ' "${warns[@]}")" "$fix"
        return
    fi
    local detail="certificate valid >14 days"
    [[ ${#notes[@]} -gt 0 ]] && detail+=" ($(doctor_join '; ' "${notes[@]}"))"
    doctor_result certs pass "$detail"
}

# install-certs.sh rewrites the four vars; in internal mode start.sh does when it
# creates new certificates.
check_certs_env_sync() {
    install_gate certs-env-sync || return
    local cert="$CERTS_DIR/api/cert.pem" key="$CERTS_DIR/api/privkey.pem"
    if [[ ! -f "$cert" || ! -f "$key" ]]; then
        doctor_result certs-env-sync skip "no certs at $CERTS_DIR/api to compare (see certs)"
        return
    fi
    # Unreadable files (root-owned 0600 privkey on sudo-created installs) skip actionably.
    local cert_b64 key_b64 out_of_sync=() f
    for f in "$cert" "$key"; do [[ -r "$f" ]] || { doctor_result certs-env-sync skip "${f##*/} not readable unprivileged (run sudo ./voipbin doctor)"; return; }; done
    # openssl base64 -A: portable single-line encoding (BSD base64 lacks -w0);
    # empty encodings skip instead of false-passing against empty .env vars.
    cert_b64=$(openssl base64 -A -in "$cert" 2>/dev/null)
    key_b64=$(openssl base64 -A -in "$key" 2>/dev/null)
    [[ -z "$cert_b64" || -z "$key_b64" ]] && { doctor_result certs-env-sync skip "cannot base64-encode certs/api (openssl base64 failed)"; return; }
    [[ "$(get_env_var "$ENV_FILE" API_SSL_CERT_BASE64)" == "$cert_b64" ]] || out_of_sync+=(API_SSL_CERT_BASE64)
    [[ "$(get_env_var "$ENV_FILE" API_SSL_PRIVKEY_BASE64)" == "$key_b64" ]] || out_of_sync+=(API_SSL_PRIVKEY_BASE64)
    [[ "$(get_env_var "$ENV_FILE" HOOK_SSL_CERT_BASE64)" == "$cert_b64" ]] || out_of_sync+=(HOOK_SSL_CERT_BASE64)
    [[ "$(get_env_var "$ENV_FILE" HOOK_SSL_PRIVKEY_BASE64)" == "$key_b64" ]] || out_of_sync+=(HOOK_SSL_PRIVKEY_BASE64)
    if [[ ${#out_of_sync[@]} -eq 0 ]]; then
        doctor_result certs-env-sync pass "the four SSL base64 vars match certs/api"
    elif [[ "$(komodo_mode)" != "none" ]]; then
        # The variables live in Komodo: start syncs them from certs/api.
        if [[ "$DOCTOR_MODE" == "external" ]]; then
            doctor_fail certs-env-sync "out of sync with certs/api: ${out_of_sync[*]}" "./scripts/install-certs.sh <fullchain.pem> <privkey.pem>, then sudo ./voipbin start"
        else
            doctor_fail certs-env-sync "out of sync with certs/api: ${out_of_sync[*]}" "sudo ./voipbin start (writes the four SSL variables from certs/api)"
        fi
    elif [[ "$DOCTOR_MODE" == "external" ]]; then
        doctor_fail certs-env-sync "out of sync with certs/api: ${out_of_sync[*]}" "./scripts/install-certs.sh <fullchain.pem> <privkey.pem> (rewrites the four SSL vars)"
    else
        doctor_fail certs-env-sync "out of sync with certs/api: ${out_of_sync[*]}" 'TLS_MODE=byo: ./scripts/install-certs.sh <fullchain.pem> <privkey.pem>; otherwise: sudo ./scripts/setup-host.sh (safe to repeat), then sudo rm -f certs/api/cert.pem, then sudo CAROOT="$(mkcert -CAROOT)" ./voipbin start, then sudo ./voipbin restart kamailio (the four lines must exist in .env, they may be empty)'
    fi
}

# Same probe as start.sh's check_voip_interfaces (Linux-only: these are
# veth pairs created via `ip link`, VOIP-1331 - not available on macos).
# Delegates to common.sh's voip_internal_interfaces_ok() so a still-legacy
# macvlan interface is correctly flagged as needing the fix, rather than
# reporting a false "pass" just because something with that name exists.
check_voip_interfaces() {
    if [[ "$DOCTOR_OS" == "macos" ]]; then doctor_result voip-interfaces skip "unsupported on macos"; return; fi
    install_gate voip-interfaces || return
    if voip_internal_interfaces_ok; then
        doctor_result voip-interfaces pass "kamailio-int and rtpengine-int present"
    else
        # VOIP-1331 review round 4, MEDIUM: voip_internal_interfaces_ok()
        # fails for THREE distinct reasons (missing / still legacy macvlan /
        # bridge-side peer orphaned after a network recreate) - re-probe
        # each one explicitly so the FIX line's diagnosis is accurate rather
        # than defaulting to "still legacy macvlan" for a case that isn't.
        local missing=() legacy_macvlan=() orphaned=() iface peer
        for iface in kamailio-int rtpengine-int; do
            if ! ip link show "$iface" &> /dev/null; then
                missing+=("$iface")
            elif ip -d link show "$iface" 2>/dev/null | grep -q 'macvlan'; then
                legacy_macvlan+=("$iface")
            else
                peer="${iface%-int}-br"
                ip link show "$peer" 2>/dev/null | grep -q 'master' || orphaned+=("$iface")
            fi
        done
        if [[ ${#missing[@]} -gt 0 ]]; then
            doctor_fail voip-interfaces "missing internal VoIP network interfaces: ${missing[*]}" "sudo ./scripts/setup-voip-network.sh"
        elif [[ ${#legacy_macvlan[@]} -gt 0 ]]; then
            doctor_fail voip-interfaces "still legacy macvlan interfaces (VOIP-1331): ${legacy_macvlan[*]}" "sudo ./scripts/setup-voip-network.sh"
        else
            doctor_fail voip-interfaces "bridge-side veth peer not enslaved, likely orphaned after a network recreate (VOIP-1331): ${orphaned[*]}" "sudo ./scripts/setup-voip-network.sh"
        fi
    fi
}

# setup-host.sh's step_ensure_docker_network owns network creation with
# compose-compatible labels.
check_compose_network() {
    if [[ "$DOCTOR_DOCKER_OK" != "true" ]]; then doctor_result compose-network skip "docker unavailable"; return; fi
    install_gate compose-network || return
    local project network_name label derive_rc
    project=$(derive_compose_project_name)
    derive_rc=$?
    if [[ "$derive_rc" -ne 0 ]]; then
        if [[ "$derive_rc" -eq 2 ]]; then
            doctor_fail compose-network "invalid COMPOSE_PROJECT_NAME \"${COMPOSE_PROJECT_NAME:-}\"" "unset COMPOSE_PROJECT_NAME or set it to lowercase alphanumeric characters, hyphens, and underscores, starting with a letter or number"
        else
            doctor_result compose-network skip "could not derive a compose project name from $PROJECT_DIR"
        fi
        return
    fi
    network_name="${project}_default"
    label=$(docker network inspect -f '{{index .Labels "com.docker.compose.project"}}' "$network_name" 2>/dev/null)
    if [[ -n "$label" ]]; then
        doctor_result compose-network pass "$network_name exists with the compose project label"
    else
        doctor_fail compose-network "$network_name missing or lacks the com.docker.compose.project label" "sudo ./scripts/setup-host.sh"
    fi
}

# Certificate work that was left unfinished (files only, nothing is read from
# Komodo): .certs-pending from install-certs.sh, .certs-sync-pending from the
# start and regenerate paths.
check_komodo_markers() {
    local pending="$PROJECT_DIR/.certs-pending" cert_path key_path
    if [[ -e "$pending" ]]; then
        cert_path=$(sed -n 1p "$pending" 2>/dev/null)
        key_path=$(sed -n 2p "$pending" 2>/dev/null)
        doctor_fail certs-pending "a renewed certificate was not applied (.certs-pending)" "sudo ./scripts/install-certs.sh ${cert_path:-<fullchain.pem>} ${key_path:-<privkey.pem>}"
    else
        doctor_result certs-pending pass "no certificate install is waiting"
    fi
    if [[ -e "$PROJECT_DIR/.certs-sync-pending" ]]; then
        doctor_fail certs-sync-pending "the certificate variables may be out of date (.certs-sync-pending)" "sudo ./voipbin start"
    else
        doctor_result certs-sync-pending pass "no certificate sync is waiting"
    fi
}

# Komodo control plane. One probe (komodo_lib.py health) feeds every item; a
# core that is down makes the db, auth and stack items skip instead of
# repeating the same cause. Not checked here: the contents of the Komodo
# variables (an empty variable needs the authenticated API, which the single
# health line does not carry; env check covers it).
check_komodo() {
    install_gate komodo || return
    local m line kv
    m=$(komodo_mode)
    if [[ "$m" == "none" ]]; then
        doctor_result komodo-adoption warn "existing installs keep running docker compose directly on the host"
        return
    fi
    if [[ "$m" == "broken" ]]; then
        doctor_fail komodo-state "Komodo files are present but the adoption marker is missing or unreadable" "sudo ./voipbin komodo setup"
        check_komodo_markers
        return
    fi
    line=$(_komodo_run health 2>/dev/null | grep '^KOMODO_HEALTH:' | tail -1)
    if [[ -z "$line" ]]; then
        doctor_result komodo-core skip "the Komodo health probe returned nothing"
        check_komodo_markers
        return
    fi
    local -A h=()
    for kv in ${line#KOMODO_HEALTH: }; do h["${kv%%=*}"]="${kv#*=}"; done
    if [[ "${h[adopted]:-}" != "yes" ]]; then
        doctor_fail komodo-state "the adoption marker disappeared while checking" "sudo ./voipbin komodo setup"
        check_komodo_markers
        return
    fi

    local core="${h[core]:-down}" db="${h[db]:-unknown}" auth="${h[auth]:-unknown}"
    local unit="${h[periphery_unit]:-missing}" server="${h[server]:-unknown}" stack="${h[stack]:-unknown}" envfile="${h[envfile]:-missing}"

    if [[ "$core" == "ok" ]]; then
        doctor_result komodo-core pass "Komodo core answers"
    else
        doctor_fail komodo-core "Komodo core does not answer" "sudo ./voipbin komodo setup (starts core and mongo again)"
    fi

    if [[ "$core" != "ok" ]]; then
        doctor_result komodo-db skip "komodo-core is down"
        doctor_result komodo-auth skip "komodo-core is down"
    else
        case "$db" in
            ok) doctor_result komodo-db pass "Komodo database answers" ;;
            timeout) doctor_fail komodo-db "the Komodo database did not answer in time" "docker ps -a --filter name=voipbin-komodo-mongo, then sudo ./voipbin komodo setup" ;;
            *) doctor_result komodo-db skip "database state unknown" ;;
        esac
        case "$auth" in
            ok) doctor_result komodo-auth pass "the Komodo API key is accepted" ;;
            rejected) doctor_fail komodo-auth "the Komodo API key is rejected or cannot be read" "run as the install owner or with sudo, or run: sudo ./voipbin komodo setup (creates a new key)" ;;
            *) doctor_result komodo-auth skip "authentication state unknown" ;;
        esac
    fi

    if [[ "$unit" != "active" ]]; then
        doctor_fail komodo-periphery "periphery service is $unit" "sudo systemctl start periphery; journalctl -u periphery"
    elif [[ "$server" == "NotOk" ]]; then
        doctor_fail komodo-periphery "periphery runs but Komodo reports the server as not ok" "sudo systemctl restart periphery; journalctl -u periphery"
    else
        local restart_usec
        restart_usec=$(systemctl show periphery -p RestartUSec --value 2>/dev/null)
        if [[ "$restart_usec" =~ ^[0-9.]+(us|ms)$ || "$restart_usec" == "0" ]]; then
            doctor_warn komodo-periphery "periphery restarts after $restart_usec (a crash loop can leave it stopped)" "sudo ./voipbin komodo setup"
        else
            doctor_result komodo-periphery pass "periphery is active${server:+, server $server}"
        fi
    fi

    if [[ "$core" != "ok" || "$db" != "ok" || "$auth" != "ok" ]]; then
        doctor_result komodo-stack skip "Komodo cannot be queried (see komodo-core, komodo-db, komodo-auth)"
    else
        case "$stack" in
            present) doctor_result komodo-stack pass "stack voipbin is registered" ;;
            missing) doctor_fail komodo-stack "stack voipbin is missing or does not read .env.komodo" "sudo ./voipbin komodo setup" ;;
            *) doctor_result komodo-stack skip "stack state unknown" ;;
        esac
    fi

    if [[ "$envfile" == "ok" ]]; then
        doctor_result komodo-envfile pass ".env.komodo is readable, owned by the install owner, mode 600"
    else
        doctor_fail komodo-envfile ".env.komodo is $envfile" "sudo ./voipbin komodo setup (or give .env.komodo to the install owner with mode 600)"
    fi

    check_komodo_markers
}

# =============================================================================
# Category 3 - runtime pathology (needs a running stack; otherwise skip)
# =============================================================================
# `ps -a` is mandatory: since compose v2.21 plain `ps` hides exited
# containers, which are this check's primary target (stage detection elsewhere
# keeps the running-only default deliberately).
check_containers() {
    runtime_gate containers || return
    local rows fix="docker compose logs --tail 50 <service> then $(compose_hint restart '<service>')"
    rows=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -a --format '{{.Name}}\t{{.State}}\t{{.Status}}' 2>/dev/null)
    if [[ -z "$rows" ]]; then doctor_fail containers "docker compose ps -a returned nothing" "$fix"; return; fi
    local bad=() detail_lines=() total=0 known=0 optional=() name state status why lastlog kind
    while IFS=$'\t' read -r name state status; do
        [[ -z "$name" ]] && continue
        total=$((total + 1))
        if [[ "$state" != "running" || "$status" == *"unhealthy"* ]]; then
            # container_issue_kind (common.sh): a missing healthcheck binary
            # is a known non-fault; tts-manager without TTS credentials is an
            # optional feature that is not configured. Both stay out of the
            # failure list. compose ps -a reports a restarting container
            # with state "restarting".
            if [[ "$state" == "restarting" ]]; then
                kind=$(container_issue_kind "$name" "Restarting")
            elif [[ "$state" == "running" ]]; then
                kind=$(container_issue_kind "$name" "$status")
            else
                kind="fail"
            fi
            case "$kind" in
                known-healthcheck) known=$((known + 1)); continue ;;
                optional-tts) optional+=("$name"); continue ;;
            esac
            why="$state"
            [[ "$status" == *"unhealthy"* ]] && why="unhealthy"
            bad+=("$name($why)")
            # best-effort last error line, bounded to the (usually few) broken ones
            lastlog=$(docker logs --tail 20 "$name" 2>&1 | grep -iE 'error|fatal|panic' | tail -1 | head -c 200)
            [[ -n "$lastlog" ]] && detail_lines+=("  $name: $lastlog")
        fi
    done <<< "$rows"
    local notes=""
    [[ "$known" -gt 0 ]] && notes+="; $known with no healthcheck binary (known, not a fault)"
    if [[ ${#bad[@]} -gt 0 ]]; then
        # detail lines print AFTER the DOCTOR/FIX pair (they attach to this check)
        doctor_fail containers "not running/unhealthy: ${bad[*]}${notes}" "$fix"
        [[ ${#detail_lines[@]} -gt 0 ]] && printf '%s\n' "${detail_lines[@]}"
    elif [[ ${#optional[@]} -gt 0 ]]; then
        # Optional feature, not a fault: warn without a FIX line (FIX lines
        # are recovery commands).
        doctor_result containers warn "optional feature not configured: ${optional[*]} restarts until a Google Cloud key file is set (GOOGLE_APPLICATION_CREDENTIALS in .env; on a Komodo install in the Komodo Variable VOIPBIN__GOOGLE_APPLICATION_CREDENTIALS)${notes}"
    elif [[ "$known" -gt 0 ]]; then
        doctor_result containers pass "all $total containers running${notes}"
    else
        doctor_result containers pass "all $total containers running, none unhealthy"
    fi
}

# db, redis, rabbitmq and the rtpengine control sockets are meant to
# listen on loopback only (docker-compose.yml.dist). An install made before that
# keeps its live compose file (copy-once), so this check tells it apart. It
# only warns: nothing about the exposure stops the stack from working.
# db/redis/rabbitmq: judged from what docker published (`docker port`), not from
# ss, because a docker daemon with userland-proxy off has no docker-proxy
# listener for ss to show. rtpengine runs on the host network: judged from ss.
# A DATA_BIND_ADDRESS set in .env is a deliberate choice (state layer on its own
# host) and is not reported for the three services that follow it.
# Normalise one bind address to "loopback", "wildcard" or the address itself.
doctor_bind_class() {
    local a="$1"
    a="${a%\%*}"; a="${a#[}"; a="${a%]}"
    case "$a" in
        127.*|::1|::ffff:127.*) echo loopback ;;
        0.0.0.0|\*|::|"") echo wildcard ;;
        *) echo "$a" ;;
    esac
}

check_data_exposure() {
    if ! runtime_gate exposure; then runtime_gate redis-auth || true; return; fi
    if [[ "$DOCTOR_OS" == "macos" ]]; then
        doctor_result exposure skip "unsupported on macos"; doctor_result redis-auth skip "unsupported on macos"; return
    fi
    local running_services configured exposed=() judged=0 svc ports id line cport addr class line_addr
    running_services=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps --status running --format '{{.Service}}' 2>/dev/null)
    configured=$(get_env_var "$ENV_FILE" DATA_BIND_ADDRESS)
    if [[ -n "$configured" ]]; then configured=$(doctor_bind_class "$configured"); else configured="loopback"; fi  # unset means the compose default
    for svc in db:3306 redis:6379 rabbitmq:5672,15672; do
        ports="${svc#*:}"; svc="${svc%%:*}"
        grep -qx "$svc" <<< "$running_services" || continue
        id=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -q "$svc" 2>/dev/null | head -1)
        [[ -n "$id" ]] || continue
        while IFS= read -r line; do
            [[ "$line" == *"->"* ]] || continue
            cport="${line%%/*}"                                      # 6379 from "6379/tcp -> 127.0.0.1:6379"
            [[ ",$ports," == *",$cport,"* ]] || continue
            line_addr="${line##*-> }"; line_addr="${line_addr%:*}"   # last ':' separates the port, IPv6 stays intact
            class=$(doctor_bind_class "$line_addr")
            judged=$((judged + 1))
            [[ "$class" == "loopback" ]] && continue
            # a deliberate DATA_BIND_ADDRESS (not for the management UI, which is always loopback)
            if [[ "$cport" != "15672" && "$configured" != "loopback" && "$class" == "$configured" ]]; then continue; fi
            exposed+=("$line_addr:$cport")
        done < <(docker port "$id" 2>/dev/null)
    done
    if grep -qx rtpengine <<< "$running_services" && command -v ss &> /dev/null; then
        local addrport procfield port proc
        while read -r addrport procfield; do
            [[ "$addrport" == *:* ]] || continue
            port="${addrport##*:}"; addr="${addrport%:*}"
            [[ "$port" == "9101" || "$port" == "22222" ]] || continue
            proc=$(sed -n 's/.*users:((\"\([^"]*\)\".*/\1/p' <<< "$procfield")
            [[ -z "$proc" || "$proc" == "rtpengine" ]] || continue
            judged=$((judged + 1))
            class=$(doctor_bind_class "$addr")
            [[ "$class" == "loopback" ]] && continue
            exposed+=("$addr:$port")
        done < <(ss -tulnp 2>/dev/null | awk 'NR>1 && $5 ~ /:/ {print $5, $7}')
    fi
    if [[ ${#exposed[@]} -gt 0 ]]; then
        doctor_warn exposure "listening beyond loopback: ${exposed[*]}" "see README.md \"Data services on loopback and the Redis password\" (data services on 127.0.0.1); if DATA_BIND_ADDRESS is deliberate, restrict the ports with a firewall; run as root so the rtpengine ports can be attributed"
    elif [[ "$judged" -gt 0 ]]; then
        doctor_result exposure pass "db, redis, rabbitmq and rtpengine control ports listen on loopback only"
    else
        doctor_result exposure skip "no published data ports to inspect"
    fi

    # An empty answer to PING without credentials is the unauthenticated case; REDISCLI_AUTH is
    # removed so the container's own credentials do not answer for us. Text decides, not the exit code.
    if grep -qx redis <<< "$running_services"; then
        local ping
        ping=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose exec -T redis sh -c 'unset REDISCLI_AUTH; exec redis-cli ping' 2>&1)
        if grep -q NOAUTH <<< "$ping"; then
            doctor_result redis-auth pass "redis requires authentication"
        elif grep -q PONG <<< "$ping"; then
            doctor_warn redis-auth "redis accepts unauthenticated commands" "add REDIS_PASSWORD to .env and recreate the stack, see README.md \"Data services on loopback and the Redis password\""
        else
            doctor_result redis-auth skip "cannot ask redis"
        fi
    else
        doctor_result redis-auth skip "redis is not running"
    fi
}

# Mirrors t_infra T4b. VOIP-1278 failure mode: the first boot needs network
# access to fetch the delayed_message .ez.
check_rabbitmq_plugin() {
    runtime_gate rabbitmq-plugin || return
    local plugins; plugins=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose exec -T rabbitmq rabbitmq-plugins list -e 2>/dev/null)
    if grep -q delayed_message <<< "$plugins"; then
        doctor_result rabbitmq-plugin pass "delayed_message exchange plugin enabled"
    else
        doctor_fail rabbitmq-plugin "delayed_message exchange plugin not enabled" "$(compose_hint restart rabbitmq) and check docker compose logs rabbitmq for the plugin download failure"
    fi
}

# Zero consumers on an asterisk.*.request queue while the matching proxy is
# Up is the VOIP-1279 silent-death signature. Restarting the proxies alone is
# safe; the namespace hazard is owner-alone restarts (see proxy-netns).
check_queue_consumers() {
    runtime_gate queue-consumers || return
    local out; out=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose exec -T rabbitmq rabbitmqctl list_queues name consumers --no-table-headers 2>/dev/null)
    if [[ -z "$out" ]]; then doctor_result queue-consumers skip "cannot list queues (rabbitmq not responding)"; return; fi
    local issues=() t q count proxy_up name
    for t in call conference registrar; do
        q="asterisk.$t.request"
        # fallback parse: match the queue name column, skipping any header rows
        count=$(awk -v q="$q" '$1 == q {print $2}' <<< "$out" | head -1)
        if [[ -z "$count" ]]; then
            issues+=("$q not found")
        elif [[ "$count" == "0" ]]; then
            proxy_up=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps --status running -q "asterisk-$t-proxy" 2>/dev/null)
            if [[ -n "$proxy_up" ]]; then
                issues+=("$q consumers=0 while asterisk-$t-proxy is Up (silent proxy death)")
            else
                issues+=("$q consumers=0")
            fi
        fi
    done
    # additionally report every discovered asterisk.*.request queue at zero
    while read -r name count; do
        [[ "$name" == asterisk.*.request && "$count" == "0" ]] || continue
        case "$name" in
            asterisk.call.request|asterisk.conference.request|asterisk.registrar.request) continue ;;
        esac
        issues+=("$name consumers=0")
    done <<< "$out"
    if [[ ${#issues[@]} -gt 0 ]]; then
        doctor_fail queue-consumers "$(doctor_join '; ' "${issues[@]}")" "$(compose_hint restart asterisk-call-proxy asterisk-conference-proxy asterisk-registrar-proxy)"
    else
        doctor_result queue-consumers pass "all asterisk.*.request queues have consumers"
    fi
}

# For each {call,conference,registrar} pair: (a) the proxy's
# HostConfig.NetworkMode container:<id> must reference the CURRENT owner id
# from `docker compose ps -q` (mismatch = owner recreated under the proxy);
# (b) the owner starting AFTER the proxy = owner-alone restart, proxy attached
# to the orphaned old netns - compared as epoch seconds via `date -d`, never
# lexically (RFC3339Nano formatting varies). Ids always resolve via `docker
# compose ps -q <service>` (the proxies have no container_name);
# NetworkSettings.SandboxKey is empty on service-mode netns, must NOT be used.
check_proxy_netns() {
    if [[ "$DOCTOR_OS" == "macos" ]]; then doctor_result proxy-netns skip "unsupported on macos"; return; fi
    runtime_gate proxy-netns || return
    local bad=() targets_bad=() t proxy_id owner_id netmode ref owner_started proxy_started oe pe
    for t in call conference registrar; do
        proxy_id=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -q "asterisk-$t-proxy" 2>/dev/null | head -1)
        owner_id=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -q "asterisk-$t" 2>/dev/null | head -1)
        [[ -z "$proxy_id" || -z "$owner_id" ]] && continue
        netmode=$(docker inspect -f '{{.HostConfig.NetworkMode}}' "$proxy_id" 2>/dev/null)
        ref="${netmode#container:}"
        if [[ "$netmode" == container:* && "$ref" != "$owner_id" ]]; then
            bad+=("asterisk-$t-proxy attached to a stale netns: owner asterisk-$t was recreated under it")
            targets_bad+=("asterisk-$t")
            continue
        fi
        owner_started=$(docker inspect -f '{{.State.StartedAt}}' "$owner_id" 2>/dev/null)
        proxy_started=$(docker inspect -f '{{.State.StartedAt}}' "$proxy_id" 2>/dev/null)
        oe=$(date -d "$owner_started" +%s 2>/dev/null)
        pe=$(date -d "$proxy_started" +%s 2>/dev/null)
        if [[ -n "$oe" && -n "$pe" && "$oe" -gt "$pe" ]]; then
            bad+=("asterisk-$t restarted after asterisk-$t-proxy: proxy attached to the orphaned old netns")
            targets_bad+=("asterisk-$t")
        fi
    done
    if [[ ${#bad[@]} -gt 0 ]]; then
        local cmds=() b
        for b in "${targets_bad[@]}"; do cmds+=("sudo ./voipbin restart $b"); done
        doctor_fail proxy-netns "$(doctor_join '; ' "${bad[@]}")" "$(doctor_join '; ' "${cmds[@]}") (pair-ordered restart)"
    else
        doctor_result proxy-netns pass "proxy/owner netns pairs consistent (call conference registrar)"
    fi
}

check_database() {
    runtime_gate database || return
    local db_id; db_id=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -q db 2>/dev/null | head -1)
    if [[ -z "$db_id" ]]; then doctor_fail database "db container not running" "$(compose_hint up -d db)"; return; fi
    if ! docker exec "$db_id" sh -c "$DOCTOR_MYSQLADMIN_IN_DB" root &> /dev/null; then
        doctor_fail database "db not responding to mysqladmin ping" "$(compose_hint up -d db)"
        return
    fi
    local tables alembic_ast
    tables=$(docker exec "$db_id" sh -c "$DOCTOR_MYSQL_IN_DB -N -e \"SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'bin_manager';\"" root 2>/dev/null)
    alembic_ast=$(docker exec "$db_id" sh -c "$DOCTOR_MYSQL_IN_DB -N -e 'SELECT version_num FROM asterisk.alembic_version LIMIT 1;'" root 2>/dev/null)
    if [[ ! "$tables" =~ ^[0-9]+$ || "$tables" -eq 0 || -z "$alembic_ast" ]]; then
        doctor_fail database "schema not initialized (bin_manager tables=${tables:-unknown}, asterisk alembic=${alembic_ast:-none})" "./scripts/start.sh"
        return
    fi

    # The services own bin_manager (see the schema helpers in common.sh). A
    # failed lookup is "cannot tell", never a pass.
    local status
    if ! status=$(schema_table_status "$db_id"); then
        doctor_fail database "cannot determine the schema state (the database query failed)" "docker compose logs --tail=50 db; then re-run ./voipbin doctor"
        return
    fi

    # A dirty version table means a migration is running or failed halfway,
    # with a hint that it may just be in progress.
    local dirty
    dirty=$(schema_dirty_services "$status")
    if [[ -n "$dirty" ]]; then
        doctor_fail database "migration state is dirty, services=$dirty (a migration may still be in progress; retry shortly)" "$(schema_service_fix_hint "$dirty")"
        return
    fi

    local unapplied
    unapplied=$(schema_unapplied_services "$status")
    if [[ -n "$unapplied" ]]; then
        doctor_fail database "service migrations not applied, services=$unapplied" "$(schema_service_fix_hint "$unapplied")"
    else
        doctor_result database pass "db responding, bin_manager tables=$tables, service migrations applied for all ${#SERVICE_SCHEMA_TABLES[@]} services, asterisk alembic present"
    fi
}

# schema_service_fix_hint <service,service,...>
# One FIX line for a database failure that names services.
schema_service_fix_hint() {
    local first="${1%%,*}"
    echo "for each service in [$1]: docker compose logs --tail=50 <service>; docker compose exec <service> /app/bin/<name>-control migrate status (<name> = service name without -manager, e.g. ${first%-manager}-control); a dirty version needs the recovery steps in the README (Troubleshooting an upgrade, Dirty migration state), not a restart"
}

# The RUNNING registrar-manager's DOMAIN_NAME_EXTENSION must equal .env - a
# stale container keeps minting extensions with the old realm domain.
check_realm() {
    runtime_gate realm || return
    local running_ext
    running_ext=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' voipbin-registrar-mgr 2>/dev/null | grep '^DOMAIN_NAME_EXTENSION=' | head -1 | cut -d'=' -f2-)
    if [[ -z "$running_ext" ]]; then
        doctor_fail realm "registrar-manager not running or not inspectable (docker inspect voipbin-registrar-mgr)" "$(compose_hint up -d registrar-manager)"
    elif [[ "$running_ext" == "$DOCTOR_DOMAIN_EXT" ]]; then
        doctor_result realm pass "registrar-manager DOMAIN_NAME_EXTENSION=$running_ext matches .env"
    else
        doctor_fail realm "running=$running_ext .env=$DOCTOR_DOMAIN_EXT" "$(realm_recreate_hint)"
    fi
}

# Marker vs DB reality, deliberately at schema level (the start.sh
# check_database_initialized probe), NOT a data-row query: marker + zero
# schema tables = the volume-wipe-with-stale-marker case. Marker + schema +
# zero customer rows is explicitly out of scope.
# Channel webhooks through web-proxy: hook-manager answers 500 to an allowed
# path without an account id, which shows DNS, the certificate, the Caddy hook
# site and Caddy -> hook-manager TLS (not that conversation-manager is up).
# Only a warning: an install without hook DNS or certificate still works
# except for receiving channel messages. A reachable address is not enough:
# a conversation-manager without HOOK_PUBLIC_BASE_URL (a live compose file
# that lacks the line) still registers the VoIPBin Cloud address at LINE.
check_hook_webhook() {
    if [[ "${DOCTOR_WEB_REVERSE_PROXY,,}" != "true" ]]; then doctor_result hook-webhook skip "WEB_REVERSE_PROXY is not enabled"; return; fi
    runtime_gate hook-webhook || return
    if ! command -v curl &> /dev/null; then doctor_result hook-webhook skip "curl not installed"; return; fi
    local url="https://hook.$DOCTOR_BASE_DOMAIN/v1.0/conversation/" code env_list
    env_list=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' voipbin-conversation-mgr 2>/dev/null)
    if [[ -n "$env_list" ]] && ! grep -q '^HOOK_PUBLIC_BASE_URL=' <<< "$env_list"; then
        doctor_warn hook-webhook "conversation-manager has no HOOK_PUBLIC_BASE_URL: LINE gets the VoIPBin Cloud address" "add the HOOK_PUBLIC_BASE_URL line of docker-compose.yml.dist to conversation-manager in docker-compose.yml, then run sudo ./voipbin start"
        return
    fi
    code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 "$url" 2>/dev/null)
    if [[ "$code" == "500" ]]; then
        doctor_result hook-webhook pass "$url reaches hook-manager"
    else
        doctor_warn hook-webhook "$url -> ${code:-no response}: channel messages cannot arrive yet" "after sudo ./voipbin update all has succeeded: add the hook DNS record and a certificate that covers hook.$DOCTOR_BASE_DOMAIN, then run sudo ./scripts/setup-host.sh and sudo ./voipbin restart web-proxy (README.md \"Receiving Messages From Channels\")"
    fi
}

check_test_data() {
    runtime_gate test-data || return
    local marker="$PROJECT_DIR/.test_data_initialized" db_id tables seed
    db_id=$(cd "$PROJECT_DIR" && COMPOSE_PROFILES="$DOCTOR_PROFILES" docker compose ps -q db 2>/dev/null | head -1)
    if [[ -z "$db_id" ]]; then doctor_result test-data skip "db container not running (see database)"; return; fi
    tables=$(docker exec "$db_id" sh -c "$DOCTOR_MYSQL_IN_DB -N -e \"SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'bin_manager';\"" root 2>/dev/null)
    if [[ ! "$tables" =~ ^[0-9]+$ ]]; then doctor_result test-data skip "cannot query the db (see database)"; return; fi
    if [[ -f "$marker" && "$tables" -eq 0 ]]; then
        doctor_fail test-data "marker .test_data_initialized present but the bin_manager schema is empty (stale marker after a volume wipe)" "rm .test_data_initialized && ./scripts/start.sh (re-seeds the test data)"
    elif [[ ! -f "$marker" && "$tables" -gt 0 ]]; then
        # The marker exists only when the dev seed ran, so without it the
        # seed is expected to be off. Reads .env only (like start.sh's
        # dev_seed_enabled it needs the exact value true), so a seed enabled
        # only through the process environment, or a line with a trailing
        # comment or an export prefix, is not seen here.
        seed=$(get_env_var "$ENV_FILE" VOIPBIN_SANDBOX_DEV_SEED)
        if [[ "$seed" == "true" ]]; then
            doctor_result test-data warn "schema present but no .test_data_initialized marker (start.sh will re-seed test data on its next run)"
        else
            doctor_result test-data pass "dev seed is off, no marker expected"
        fi
    elif [[ -f "$marker" ]]; then
        doctor_result test-data pass "marker present and the bin_manager schema is populated"
    else
        doctor_result test-data pass "not initialized yet (no marker, empty schema)"
    fi
}

# =============================================================================
# Main
# =============================================================================
main() {
    echo ""
    echo "=============================================="
    echo "  VoIPBin Install - Install Doctor"
    echo "=============================================="
    echo ""
    load_doctor_env
    # Point compose at the rendered Komodo copy when there is one. Read-only:
    # a problem with the copy is reported by check_komodo, never fatal here.
    compose_env_setup --readonly || true

    # Category 1 - prerequisites. The docker check gates every docker-
    # dependent probe; the stage is detected right after it.
    check_docker
    DOCTOR_STAGE=$(detect_stage)
    if [[ "$DOCTOR_STAGE" == "preinstall" ]]; then
        log_info "Stage: pre-install (no .env yet)"
    else
        log_info "Stage: $DOCTOR_STAGE, mode: $DOCTOR_MODE (base domain: $DOCTOR_BASE_DOMAIN)"
    fi
    check_docker_group
    check_compose_version
    check_tools
    check_ports
    check_disk_space

    # Category 2 - install state
    check_env_file
    check_domain_mode
    check_compose_profiles
    check_dns_internal
    check_dns_external
    check_certs
    check_certs_env_sync
    check_voip_interfaces
    check_compose_network
    check_komodo

    # Category 3 - runtime pathology
    check_containers
    check_data_exposure
    check_rabbitmq_plugin
    check_queue_consumers
    check_proxy_netns
    check_database
    check_realm
    check_hook_webhook
    check_test_data

    # Summary: counts + the collected prescriptions in check order, re-listed
    # indented and non-FIX-prefixed so `grep '^FIX '` yields each exactly once.
    echo ""
    echo "=============================================="
    echo "  Doctor Summary"
    echo "=============================================="
    echo "  passed=$CHECKS_PASSED failed=$CHECKS_FAILED warned=$CHECKS_WARNED"
    if [[ ${#PRESCRIPTIONS[@]} -gt 0 ]]; then
        echo ""
        echo "  Prescriptions (in check order):"
        local p; for p in "${PRESCRIPTIONS[@]}"; do echo "  $p"; done
    fi
    if [[ "$DOCTOR_ENVFILE_FAILED" == "true" ]]; then
        echo ""
        echo "  External-mode installs instead run:"
        echo "    ./scripts/init.sh --mode external --domain <domain> --tls byo --cert <fullchain.pem> --key <privkey.pem> --yes"
    fi
    echo ""

    # mode=<internal|external|unknown> is pinned grammar: pre-install and an
    # invalid DOMAIN_MODE both clamp to unknown.
    local mode_out="$DOCTOR_MODE" status="pass"
    [[ "$DOCTOR_STAGE" == "preinstall" ]] && mode_out="unknown"
    [[ "$mode_out" == "internal" || "$mode_out" == "external" ]] || mode_out="unknown"
    [[ "$CHECKS_FAILED" -gt 0 ]] && status="fail"
    echo "VOIPBIN_DOCTOR: status=$status passed=$CHECKS_PASSED failed=$CHECKS_FAILED warned=$CHECKS_WARNED mode=$mode_out"
    [[ "$status" == "pass" ]] && exit 0
    exit 1
}

main "$@"
