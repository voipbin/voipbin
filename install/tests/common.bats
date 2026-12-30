#!/usr/bin/env bats
# Tests for scripts/common.sh

load 'test_helper'

setup() {
    setup_test_env
}

teardown() {
    teardown_test_env
}

# =============================================================================
# detect_host_ip() tests
# =============================================================================

@test "detect_host_ip returns IP from .env when HOST_EXTERNAL_IP is set" {
    create_env_file "HOST_EXTERNAL_IP=10.0.0.50"
    load_common

    result=$(detect_host_ip)

    assert_equal "$result" "10.0.0.50"
}

@test "detect_host_ip uses ip route when .env has no HOST_EXTERNAL_IP" {
    create_env_file "OTHER_VAR=something"
    mock_ip_route "192.168.1.100"
    load_common

    result=$(detect_host_ip)

    assert_equal "$result" "192.168.1.100"
}

@test "detect_host_ip uses ip route when .env is missing" {
    # No .env file created
    mock_ip_route "172.16.0.50"
    load_common

    result=$(detect_host_ip)

    assert_equal "$result" "172.16.0.50"
}

@test "detect_host_ip uses hostname -I when ip route fails" {
    create_env_file ""
    # Mock ip to fail
    mock_command "ip" "" 1
    mock_hostname "10.20.30.40"
    load_common

    result=$(detect_host_ip)

    assert_equal "$result" "10.20.30.40"
}

@test "detect_host_ip returns 127.0.0.1 as final fallback" {
    create_env_file ""
    # Mock all commands to fail
    mock_command "ip" "" 1
    mock_command "hostname" "" 1
    mock_command "ipconfig" "" 1
    load_common

    result=$(detect_host_ip)

    assert_equal "$result" "127.0.0.1"
}

@test "detect_host_ip returns valid IP format" {
    mock_ip_route "192.168.5.25"
    load_common

    result=$(detect_host_ip)

    assert_valid_ip "$result"
}

# =============================================================================
# generate_coredns_config() tests
# =============================================================================

@test "generate_coredns_config creates config directory if missing" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    [[ -d "$config_dir" ]]
}

@test "generate_coredns_config creates Corefile" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    [[ -f "$config_dir/Corefile" ]]
}

@test "generate_coredns_config removes Corefile if it's a directory" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"
    mkdir -p "$config_dir/Corefile"  # Create as directory (Docker mount issue)

    generate_coredns_config "192.168.1.100" "$config_dir"

    [[ -f "$config_dir/Corefile" ]]  # Should now be a file
    [[ ! -d "$config_dir/Corefile" ]]
}

@test "generate_coredns_config writes api.voipbin.test with host_ip" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'api.voipbin.test 60 IN A 10.0.0.100'
}

@test "generate_coredns_config writes admin.voipbin.test with host_ip" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'admin.voipbin.test 60 IN A 10.0.0.100'
}

@test "generate_coredns_config writes meet.voipbin.test with host_ip" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'meet.voipbin.test 60 IN A 10.0.0.100'
}

@test "generate_coredns_config writes talk.voipbin.test with host_ip" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'talk.voipbin.test 60 IN A 10.0.0.100'
}

@test "generate_coredns_config writes voipbin.test catch-all with kamailio_ip" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir" "10.0.0.200"

    # The catch-all uses template syntax with kamailio_ip
    assert_file_contains "$config_dir/Corefile" '60 IN A 10.0.0.200'
}

@test "generate_coredns_config uses host_ip as kamailio_ip when not specified" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "10.0.0.100" "$config_dir"

    # When kamailio_ip not specified, it defaults to host_ip
    # The voipbin.test block should have the host_ip
    grep -A5 '^voipbin.test {' "$config_dir/Corefile" | grep -q '10.0.0.100'
}

@test "generate_coredns_config includes forward zone with 8.8.8.8" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'forward . 8.8.8.8 8.8.4.4'
}

@test "generate_coredns_config includes cache directive" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" 'cache 30'
}

# =============================================================================
# generate_caddy_config() tests (VOIP-1325)
# =============================================================================

@test "generate_caddy_config creates config directory if missing" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    [[ -d "$config_dir" ]]
}

@test "generate_caddy_config creates Caddyfile" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    [[ -f "$config_dir/Caddyfile" ]]
}

@test "generate_caddy_config removes Caddyfile if it's a directory" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"
    mkdir -p "$config_dir/Caddyfile"  # Docker mount issue, same as coredns

    generate_caddy_config "example.com" "$config_dir" "/certs"

    [[ -f "$config_dir/Caddyfile" ]]
    [[ ! -d "$config_dir/Caddyfile" ]]
}

@test "generate_caddy_config writes an api.<domain> site block" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'api.example.com {'
}

@test "generate_caddy_config writes an admin.<domain> site block" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'admin.example.com {'
}

@test "generate_caddy_config writes a meet.<domain> site block" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'meet.example.com {'
}

@test "generate_caddy_config writes a talk.<domain> site block" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'talk.example.com {'
}

@test "generate_caddy_config proxies api.<domain> to api-manager over HTTPS with pinned name and trust" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'reverse_proxy https://api-manager:443'
    assert_file_contains "$config_dir/Caddyfile" 'tls_server_name api.example.com'
    # tls_trust_pool (not the public root store): a self-signed or
    # internal-CA BYO cert is a fully supported install (install-certs.sh's
    # validate_cert() never requires a publicly-trusted chain) — round 2
    # review HIGH-A found tls_server_name alone 502s every request for that
    # class of cert, since it only pins the verification NAME, not trust.
    # (round 3 review LOW: tls_trusted_ca_certs is deprecated in the pinned
    # caddy:2-alpine image in favor of this field.)
    assert_file_contains "$config_dir/Caddyfile" 'tls_trust_pool file /certs/api/cert.pem'
    assert_file_not_contains "$config_dir/Caddyfile" 'tls_insecure_skip_verify'
}

@test "generate_caddy_config proxies admin.<domain> to square-admin over plain HTTP" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'reverse_proxy http://square-admin:80'
}

@test "generate_caddy_config proxies meet.<domain> to square-meet over plain HTTP" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'reverse_proxy http://square-meet:80'
}

@test "generate_caddy_config proxies talk.<domain> to square-talk over plain HTTP" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'reverse_proxy http://square-talk:80'
}

@test "generate_caddy_config uses the given certs_dir for the tls directive" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    assert_file_contains "$config_dir/Caddyfile" 'tls /certs/api/cert.pem /certs/api/privkey.pem'
}

@test "generate_caddy_config defaults certs_dir to /certs (Caddy container mount point)" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir"

    assert_file_contains "$config_dir/Caddyfile" 'tls /certs/api/cert.pem /certs/api/privkey.pem'
}

# =============================================================================
# get_env_var() tests
# =============================================================================

@test "get_env_var returns empty for absent variable" {
    create_env_file "OTHER_VAR=value"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MISSING_VAR")

    assert_equal "$result" ""
}

@test "get_env_var returns empty for missing file" {
    load_common

    result=$(get_env_var "$PROJECT_DIR/does-not-exist" "ANY_VAR")

    assert_equal "$result" ""
}

@test "get_env_var last occurrence wins" {
    create_env_file "MY_VAR=first" "OTHER=x" "MY_VAR=second"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" "second"
}

@test "get_env_var preserves values containing equals signs" {
    create_env_file "MY_VAR=a=b=c"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" "a=b=c"
}

@test "get_env_var never executes command substitution content" {
    create_env_file 'EVIL_VAR=$(touch '"$TEST_TEMP_DIR"'/pwned)'
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "EVIL_VAR")

    # Value returned literally, side effect never executed
    assert_equal "$result" '$(touch '"$TEST_TEMP_DIR"'/pwned)'
    [[ ! -f "$TEST_TEMP_DIR/pwned" ]]
}

@test "get_env_var strips CRLF line endings and surrounding whitespace" {
    # CRLF-saved .env (e.g. edited on Windows): the trailing \r must never
    # leak into strict-equality mode/TLS comparisons.
    printf 'DOMAIN_MODE=external\r\nBASE_DOMAIN=example.com\r\nPADDED_VAR=  padded value  \r\n' \
        > "$PROJECT_DIR/.env"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "BASE_DOMAIN")
    assert_equal "$result" "example.com"

    result=$(get_env_var "$PROJECT_DIR/.env" "PADDED_VAR")
    assert_equal "$result" "padded value"

    result=$(get_domain_mode "$PROJECT_DIR/.env")
    assert_equal "$result" "external"
}

# VOIP-1328 review finding H1: `docker compose`'s own .env parsing strips a
# single matched pair of surrounding quotes; get_env_var previously did not,
# so a quoted DATABASE_ASTERISK_PASSWORD in .env would disagree with what
# the asterisk-registrar container actually received - silently recreating
# the exact realtime-auth failure the dedicated DB user was meant to fix.
@test "get_env_var strips a matched pair of surrounding double quotes" {
    create_env_file 'MY_VAR="quoted value"'
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" "quoted value"
}

@test "get_env_var strips a matched pair of surrounding single quotes" {
    create_env_file "MY_VAR='quoted value'"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" "quoted value"
}

@test "get_env_var leaves a single unmatched quote character alone" {
    create_env_file 'MY_VAR=has"onequote'
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" 'has"onequote'
}

@test "get_env_var leaves mismatched quote pairs (double...single) alone" {
    printf 'MY_VAR="mismatched%s\n' "'" > "$PROJECT_DIR/.env"
    load_common

    result=$(get_env_var "$PROJECT_DIR/.env" "MY_VAR")

    assert_equal "$result" "\"mismatched'"
}

# =============================================================================
# get_domain_mode() tests
# =============================================================================

@test "get_domain_mode returns internal when DOMAIN_MODE absent (legacy .env)" {
    create_env_file "BASE_DOMAIN=voipbin.test"
    load_common

    result=$(get_domain_mode "$PROJECT_DIR/.env")

    assert_equal "$result" "internal"
}

@test "get_domain_mode returns internal for missing .env" {
    load_common

    result=$(get_domain_mode "$PROJECT_DIR/does-not-exist")

    assert_equal "$result" "internal"
}

@test "get_domain_mode returns external when DOMAIN_MODE=external" {
    create_env_file "DOMAIN_MODE=external"
    load_common

    result=$(get_domain_mode "$PROJECT_DIR/.env")

    assert_equal "$result" "external"
}

# =============================================================================
# derive_domain_env() tests (mode-1 no-regression invariant, design §2.1)
# =============================================================================

@test "derive_domain_env voipbin.test is byte-identical to the historic literals" {
    load_common

    derive_domain_env "voipbin.test"

    assert_equal "$DERIVED_API_URL" "https://api.voipbin.test:8443/"
    assert_equal "$DERIVED_WEBSOCKET_URL" "wss://api.voipbin.test:8443/v1.0/ws"
    assert_equal "$DERIVED_REGISTRAR_URL" "wss://reg.voipbin.test"
    assert_equal "$DERIVED_REGISTRAR_DOMAIN" "reg.voipbin.test"
    assert_equal "$DERIVED_CONFERENCE_URL" "wss://conference.voipbin.test"
    assert_equal "$DERIVED_CONFERENCE_DOMAIN" "conference.voipbin.test"
    assert_equal "$DERIVED_DOMAIN_NAME_EXTENSION" "reg.voipbin.test"
    assert_equal "$DERIVED_DOMAIN_NAME_TRUNK" "trunk.voipbin.test"
    assert_equal "$DERIVED_EMAIL_VERIFY_BASE_URL" "https://api.voipbin.test:8443"
    assert_equal "$DERIVED_API_PUBLIC_BASE_URL" "https://api.voipbin.test:8443"
    assert_equal "$DERIVED_BASE_DOMAIN" "voipbin.test"
    assert_equal "$DERIVED_BASE_HOSTNAME" "voipbin.test"
}

@test "derive_domain_env example.com spot-checks" {
    load_common

    derive_domain_env "example.com"

    assert_equal "$DERIVED_API_URL" "https://api.example.com:8443/"
    assert_equal "$DERIVED_WEBSOCKET_URL" "wss://api.example.com:8443/v1.0/ws"
    assert_equal "$DERIVED_REGISTRAR_DOMAIN" "reg.example.com"
    assert_equal "$DERIVED_DOMAIN_NAME_EXTENSION" "reg.example.com"
    assert_equal "$DERIVED_EMAIL_VERIFY_BASE_URL" "https://api.example.com:8443"
    assert_equal "$DERIVED_API_PUBLIC_BASE_URL" "https://api.example.com:8443"
    assert_equal "$DERIVED_BASE_DOMAIN" "example.com"
}

@test "derive_domain_env with web_reverse_proxy=true drops the :8443 suffix from api URLs (VOIP-1325)" {
    load_common

    derive_domain_env "example.com" "true"

    assert_equal "$DERIVED_API_URL" "https://api.example.com/"
    assert_equal "$DERIVED_WEBSOCKET_URL" "wss://api.example.com/v1.0/ws"
    assert_equal "$DERIVED_EMAIL_VERIFY_BASE_URL" "https://api.example.com"
    assert_equal "$DERIVED_API_PUBLIC_BASE_URL" "https://api.example.com"
    # Unaffected: SIP/conference URLs never went through :8443 in the first place
    assert_equal "$DERIVED_REGISTRAR_URL" "wss://reg.example.com"
    assert_equal "$DERIVED_CONFERENCE_URL" "wss://conference.example.com"
}

@test "derive_domain_env with web_reverse_proxy omitted defaults to keeping :8443 (backward compatible)" {
    load_common

    derive_domain_env "example.com"

    assert_equal "$DERIVED_API_URL" "https://api.example.com:8443/"
    assert_equal "$DERIVED_API_PUBLIC_BASE_URL" "https://api.example.com:8443"
}

@test "derive_domain_env with web_reverse_proxy=false explicitly keeps :8443" {
    load_common

    derive_domain_env "example.com" "false"

    assert_equal "$DERIVED_API_URL" "https://api.example.com:8443/"
    assert_equal "$DERIVED_API_PUBLIC_BASE_URL" "https://api.example.com:8443"
}

# =============================================================================
# update_env_ips() mode gating (design §2.4)
# =============================================================================

@test "update_env_ips external mode: IPs updated, URLs untouched" {
    create_env_file \
        "DOMAIN_MODE=external" \
        "BASE_DOMAIN=example.com" \
        "HOST_EXTERNAL_IP=192.168.1.100" \
        "KAMAILIO_EXTERNAL_IP=192.168.1.108" \
        "RTPENGINE_EXTERNAL_IP=192.168.1.109" \
        "API_URL=https://api.example.com:8443/" \
        "WEBSOCKET_URL=wss://api.example.com:8443/v1.0/ws"
    load_common

    run update_env_ips "10.0.0.50"

    [[ "$status" -eq 0 ]]
    assert_file_contains "$PROJECT_DIR/.env" "HOST_EXTERNAL_IP=10.0.0.50"
    assert_file_contains "$PROJECT_DIR/.env" "KAMAILIO_EXTERNAL_IP=10.0.0.58"
    assert_file_contains "$PROJECT_DIR/.env" "RTPENGINE_EXTERNAL_IP=10.0.0.59"
    # URLs must NOT be rewritten in external mode
    assert_file_contains "$PROJECT_DIR/.env" "API_URL=https://api.example.com:8443/"
    assert_file_contains "$PROJECT_DIR/.env" "WEBSOCKET_URL=wss://api.example.com:8443/v1.0/ws"
    assert_file_not_contains "$PROJECT_DIR/.env" "voipbin.test"
}

@test "update_env_ips internal mode composes URLs from BASE_DOMAIN (non-default)" {
    create_env_file \
        "DOMAIN_MODE=internal" \
        "BASE_DOMAIN=lab.internal" \
        "HOST_EXTERNAL_IP=192.168.1.100" \
        "KAMAILIO_EXTERNAL_IP=192.168.1.108" \
        "RTPENGINE_EXTERNAL_IP=192.168.1.109" \
        "API_URL=https://api.stale.example:8443/" \
        "WEBSOCKET_URL=wss://api.stale.example:8443/v1.0/ws"
    load_common

    run update_env_ips "10.0.0.50"

    [[ "$status" -eq 0 ]]
    assert_file_contains "$PROJECT_DIR/.env" "API_URL=https://api.lab.internal:8443/"
    assert_file_contains "$PROJECT_DIR/.env" "WEBSOCKET_URL=wss://api.lab.internal:8443/v1.0/ws"
}

@test "update_env_ips leaves pinned Kamailio/RTPEngine IPs untouched, still updates host IP" {
    create_env_file \
        "DOMAIN_MODE=external" \
        "BASE_DOMAIN=example.com" \
        "HOST_EXTERNAL_IP=203.0.113.10" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" \
        "RTPENGINE_EXTERNAL_IP=198.51.100.134" \
        "EXTERNAL_IP_PINNED=true" \
        "API_URL=https://api.example.com:8443/" \
        "WEBSOCKET_URL=wss://api.example.com:8443/v1.0/ws"
    load_common

    run update_env_ips "203.0.113.20"

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'unchanged (EXTERNAL_IP_PINNED=true)'* ]]
    assert_file_contains "$PROJECT_DIR/.env" "HOST_EXTERNAL_IP=203.0.113.20"
    # provider-registered IPs must survive the host+8 offset recompute
    assert_file_contains "$PROJECT_DIR/.env" "KAMAILIO_EXTERNAL_IP=198.51.100.42"
    assert_file_contains "$PROJECT_DIR/.env" "RTPENGINE_EXTERNAL_IP=198.51.100.134"
}

@test "update_env_ips returns the pinned Kamailio IP as its actual value (not empty)" {
    # Regression test: the pinned branch previously never assigned
    # new_kamailio_ip, so the function's `echo "$new_kamailio_ip"` return
    # value (consumed by regenerate_ip_config() for CoreDNS regeneration in
    # internal mode) was empty instead of the real, unchanged IP.
    create_env_file \
        "DOMAIN_MODE=internal" \
        "BASE_DOMAIN=voipbin.test" \
        "HOST_EXTERNAL_IP=203.0.113.10" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" \
        "RTPENGINE_EXTERNAL_IP=198.51.100.134" \
        "EXTERNAL_IP_PINNED=true"
    load_common

    result="$(update_env_ips "203.0.113.20")"
    last_line="$(echo "$result" | tail -1)"

    [[ "$last_line" == "198.51.100.42" ]]
}

@test "update_env_ips's captured return value is the bare IP with no log noise (real caller pattern)" {
    # regenerate_ip_config() (common.sh) calls this exactly as:
    #   local new_kamailio_ip=$(update_env_ips "$current_ip")
    # then feeds $new_kamailio_ip straight into generate_coredns_config() as
    # a DNS answer value. Command substitution captures ALL of stdout, so
    # if update_env_ips's log_info calls aren't routed to stderr, this
    # variable ends up holding the entire multi-line log transcript instead
    # of an IP — which generate_coredns_config would then write verbatim
    # into the Corefile, producing invalid CoreDNS zone syntax. Assert on
    # the exact caller pattern, not a post-hoc `tail -1` of the raw output,
    # so a regression here is caught even if some other line happens to be
    # a bare IP too.
    create_env_file \
        "DOMAIN_MODE=internal" \
        "BASE_DOMAIN=voipbin.test" \
        "HOST_EXTERNAL_IP=203.0.113.10" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" \
        "RTPENGINE_EXTERNAL_IP=198.51.100.134" \
        "EXTERNAL_IP_PINNED=true"
    load_common

    local new_kamailio_ip
    new_kamailio_ip=$(update_env_ips "203.0.113.20")

    assert_equal "$new_kamailio_ip" "198.51.100.42"
}

@test "update_env_ips treats EXTERNAL_IP_PINNED=TRUE (uppercase) as pinned, not as unset/false" {
    # Safety guard must fail closed on unexpected casing: init.sh itself
    # only ever writes lowercase true/false, so this only matters for a
    # hand-edited .env, but the wrong default here would silently replace
    # a provider-registered IP with an auto-generated one nobody owns.
    create_env_file \
        "DOMAIN_MODE=external" \
        "BASE_DOMAIN=example.com" \
        "HOST_EXTERNAL_IP=203.0.113.10" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" \
        "RTPENGINE_EXTERNAL_IP=198.51.100.134" \
        "EXTERNAL_IP_PINNED=TRUE"
    load_common

    run update_env_ips "203.0.113.20"

    [[ "$output" == *'unchanged (EXTERNAL_IP_PINNED=true)'* ]]
    assert_file_contains "$PROJECT_DIR/.env" "KAMAILIO_EXTERNAL_IP=198.51.100.42"
}

@test "update_env_ips legacy .env (no mode, no BASE_DOMAIN) falls back to voipbin.test" {
    create_env_file \
        "HOST_EXTERNAL_IP=192.168.1.100" \
        "KAMAILIO_EXTERNAL_IP=192.168.1.108" \
        "RTPENGINE_EXTERNAL_IP=192.168.1.109" \
        "API_URL=https://api.stale.example:8443/" \
        "WEBSOCKET_URL=wss://api.stale.example:8443/v1.0/ws"
    load_common

    run update_env_ips "10.0.0.50"

    [[ "$status" -eq 0 ]]
    assert_file_contains "$PROJECT_DIR/.env" "API_URL=https://api.voipbin.test:8443/"
    assert_file_contains "$PROJECT_DIR/.env" "WEBSOCKET_URL=wss://api.voipbin.test:8443/v1.0/ws"
}

# =============================================================================
# regenerate_ssl_certs() TLS gating (design §2.4)
# =============================================================================

@test "regenerate_ssl_certs skips with return 0 when TLS_MODE=byo" {
    create_env_file \
        "TLS_MODE=byo" \
        "API_SSL_CERT_BASE64=original-cert-b64" \
        "API_SSL_PRIVKEY_BASE64=original-key-b64"
    mkdir -p "$PROJECT_DIR/certs/api"
    echo "REAL CA CERT - DO NOT TOUCH" > "$PROJECT_DIR/certs/api/cert.pem"
    # A mkcert invocation would prove the gate failed
    mock_command_script "mkcert" "touch '$TEST_TEMP_DIR/mkcert-was-called'; exit 0"
    load_common

    run regenerate_ssl_certs "10.0.0.50"

    # return 0, NOT 1: callers invoke this bare under set -e
    [[ "$status" -eq 0 ]]
    [[ "$output" == *'TLS_MODE=byo'* ]]
    [[ ! -f "$TEST_TEMP_DIR/mkcert-was-called" ]]
    [[ "$(cat "$PROJECT_DIR/certs/api/cert.pem")" == "REAL CA CERT - DO NOT TOUCH" ]]
    assert_file_contains "$PROJECT_DIR/.env" "API_SSL_CERT_BASE64=original-cert-b64"
}

# =============================================================================
# detect_os() tests
# =============================================================================

@test "detect_os returns linux on Linux" {
    mock_uname "Linux"
    load_common

    result=$(detect_os)

    assert_equal "$result" "linux"
}

@test "detect_os returns macos on Darwin" {
    mock_uname "Darwin"
    load_common

    result=$(detect_os)

    assert_equal "$result" "macos"
}

@test "detect_os returns unknown for other systems" {
    mock_uname "FreeBSD"
    load_common

    result=$(detect_os)

    assert_equal "$result" "unknown"
}

# =============================================================================
# provision_asterisk_db_user() tests (VOIP-1328)
#
# docker is stubbed via mock_command_script so these run with zero real
# containers. The mock records every stdin payload it receives to a file
# so tests can assert on the exact SQL sent, and on whether the password
# ever appears as a literal docker-exec ARGUMENT (which would leak through
# `ps aux` — the whole reason it's piped via stdin instead of on argv).
# =============================================================================

stub_docker_capturing_run() {
    local log_file="$1"
    mock_command_script "docker" "
echo \"ARGS: \$*\" >> '$log_file'
if [[ \"\$1\" == \"exec\" ]]; then
    cat >> '$log_file'
    echo '' >> '$log_file'
fi
exit 0
"
}

@test "provision_asterisk_db_user is a no-op when .env has no DATABASE_ASTERISK_USERNAME (backward compat)" {
    # No .env file at all - matches a pre-VOIP-1328 install.
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    [[ ! -f "$log_file" ]]
}

@test "provision_asterisk_db_user is a no-op when DATABASE_ASTERISK_USERNAME=root" {
    create_env_file "DATABASE_ASTERISK_USERNAME=root" "DATABASE_ASTERISK_PASSWORD=whatever"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    [[ ! -f "$log_file" ]]
}

@test "provision_asterisk_db_user creates/alters/grants the dedicated user via stdin, never on argv" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=deadbeefcafef00d"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    [[ -f "$log_file" ]]
    # The password must appear in the captured STDIN payload...
    grep -q "deadbeefcafef00d" "$log_file"
    # ...but never on the "ARGS: ..." line (the docker exec argv itself).
    ! grep "^ARGS:" "$log_file" | grep -q "deadbeefcafef00d"
    grep -q "CREATE USER IF NOT EXISTS 'asterisk_rt'@'%'" "$log_file"
    grep -q "ALTER USER 'asterisk_rt'@'%'" "$log_file"
    grep -q "GRANT SELECT, INSERT, UPDATE, DELETE ON asterisk\.\* TO 'asterisk_rt'@'%'" "$log_file"
    # docker exec targeted the container name passed as $1, not a hardcoded one.
    grep -q "^ARGS: exec -i voipbin-db" "$log_file"
}

@test "provision_asterisk_db_user strips a quoted password from .env before using it (H1 regression)" {
    create_env_file \
        'DATABASE_ASTERISK_USERNAME=asterisk_rt' \
        'DATABASE_ASTERISK_PASSWORD="deadbeefcafef00d"'
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    # The SQL must carry the UNQUOTED password (matching what docker-compose
    # would inject into the container) - not the literal value with quotes.
    grep -q "IDENTIFIED WITH mysql_native_password BY 'deadbeefcafef00d'" "$log_file"
    ! grep -q '\\"deadbeefcafef00d\\"' "$log_file"
}

@test "provision_asterisk_db_user truncates a password over 49 chars to match what Asterisk actually sends (VOIP-1332)" {
    # A 64-char value, as generate_random_key() used to produce for
    # DATABASE_ASTERISK_PASSWORD before VOIP-1332. Asterisk's
    # res_config_mysql.c stores the password in `char pass[50]` and copies
    # into it with ast_copy_string(), which silently truncates at 49 usable
    # chars - so provision_asterisk_db_user() must grant MySQL the SAME
    # truncated value, not the full 64 chars, or the DB and what Asterisk
    # actually sends over the wire permanently disagree.
    local full_pw="67d91bde6a21cd110fdcbb312fe838d632c31191784ce89cdc3c6db2e6028807"
    local truncated_pw="${full_pw:0:49}"
    [[ "${#full_pw}" -eq 64 ]]
    [[ "${#truncated_pw}" -eq 49 ]]

    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=$full_pw"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    grep -q "IDENTIFIED WITH mysql_native_password BY '${truncated_pw}'" "$log_file"
    # The full untruncated value must never appear - a stray occurrence
    # would mean the truncation only happened to LOOK right by coincidence.
    ! grep -q "$full_pw" "$log_file"
}

@test "provision_asterisk_db_user leaves a password well under 49 chars untouched" {
    # generate_random_key_short()'s 32-char output (and anything else safely
    # under 49 chars) must pass through byte-for-byte.
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=deadbeefcafef00ddeadbeefcafef00d"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    grep -q "IDENTIFIED WITH mysql_native_password BY 'deadbeefcafef00ddeadbeefcafef00d'" "$log_file"
}

@test "provision_asterisk_db_user leaves a password of exactly 49 chars untouched (boundary)" {
    local pw_49
    pw_49="$(printf 'a%.0s' $(seq 1 49))"
    [[ "${#pw_49}" -eq 49 ]]
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=$pw_49"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    grep -q "IDENTIFIED WITH mysql_native_password BY '${pw_49}'" "$log_file"
}

@test "provision_asterisk_db_user truncates a password of exactly 50 chars by exactly one char (boundary)" {
    local pw_50 pw_49_expected
    pw_50="$(printf 'a%.0s' $(seq 1 50))"
    pw_49_expected="${pw_50:0:49}"
    [[ "${#pw_50}" -eq 50 ]]
    [[ "${#pw_49_expected}" -eq 49 ]]
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=$pw_50"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    grep -q "IDENTIFIED WITH mysql_native_password BY '${pw_49_expected}'" "$log_file"
    ! grep -q "IDENTIFIED WITH mysql_native_password BY '${pw_50}'" "$log_file"
}

@test "provision_asterisk_db_user is idempotent: re-running twice both succeed with identical SQL" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=deadbeefcafef00d"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"
    [[ "$status" -eq 0 ]]
    local first_run
    first_run="$(cat "$log_file")"
    rm -f "$log_file"

    run provision_asterisk_db_user "voipbin-db"
    [[ "$status" -eq 0 ]]
    local second_run
    second_run="$(cat "$log_file")"

    # CREATE USER IF NOT EXISTS + ALTER USER means a second run is
    # side-effect-identical to the first (no error, no divergent SQL).
    [[ "$first_run" == "$second_run" ]]
    grep -q "CREATE USER IF NOT EXISTS 'asterisk_rt'@'%'" <<< "$second_run"
}

@test "provision_asterisk_db_user falls back to .env's MYSQL_ROOT_PASSWORD when DATABASE_ASTERISK_PASSWORD is unset" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "MYSQL_ROOT_PASSWORD=root-fallback-pw"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -eq 0 ]]
    grep -q "root-fallback-pw" "$log_file"
}

@test "provision_asterisk_db_user rejects a username with characters outside [A-Za-z0-9_]" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt'; DROP TABLE asterisk.ps_aors; --" \
        "DATABASE_ASTERISK_PASSWORD=deadbeefcafef00d"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"DATABASE_ASTERISK_USERNAME"* ]]
    [[ "$output" == *"Fix it (in .env; on a Komodo install in the Komodo Variable VOIPBIN__DATABASE_ASTERISK_USERNAME, not in .env)."* ]]
    [[ ! -f "$log_file" ]]
}

@test "provision_asterisk_db_user rejects a password containing a single quote" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=abc'; DROP TABLE asterisk.ps_aors; --"
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"DATABASE_ASTERISK_PASSWORD"* ]]
    [[ "$output" == *"Fix it (in .env; on a Komodo install in the Komodo Variable VOIPBIN__DATABASE_ASTERISK_PASSWORD, not in .env)."* ]]
    [[ ! -f "$log_file" ]]
}

@test "provision_asterisk_db_user rejects rather than silently defaulting when neither DATABASE_ASTERISK_PASSWORD nor MYSQL_ROOT_PASSWORD are set (H1/LOW-3)" {
    create_env_file "DATABASE_ASTERISK_USERNAME=asterisk_rt"
    # No DATABASE_ASTERISK_PASSWORD and no MYSQL_ROOT_PASSWORD in .env.
    # docker-compose.yml's own
    # ${DATABASE_ASTERISK_PASSWORD:-${MYSQL_ROOT_PASSWORD}} resolves to an
    # EMPTY string in this exact case - a hardcoded "root_password" literal
    # fallback here would silently diverge from what the container actually
    # authenticates with (VOIP-1328 review round 2, LOW-3), so this must be
    # rejected rather than provisioned with a guessed value.
    load_common
    local log_file="$TEST_TEMP_DIR/docker.log"
    stub_docker_capturing_run "$log_file"

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"DATABASE_ASTERISK_PASSWORD"* ]]
    [[ ! -f "$log_file" ]]
}

@test "provision_asterisk_db_user returns non-zero and prints MySQL's error output when the docker command fails" {
    create_env_file \
        "DATABASE_ASTERISK_USERNAME=asterisk_rt" \
        "DATABASE_ASTERISK_PASSWORD=deadbeefcafef00d"
    load_common
    mock_command_script "docker" '
if [[ "$1" == "exec" ]]; then
    cat > /dev/null
fi
echo "ERROR 1045 (28000): Access denied" >&2
exit 1
'

    run provision_asterisk_db_user "voipbin-db"

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"Failed to provision dedicated DB user"* ]]
    [[ "$output" == *"ERROR 1045"* ]]
}

# =============================================================================
# voip_internal_interfaces_ok() tests (VOIP-1331)
#
# Shared by doctor.sh/setup-host.sh/start.sh so their "already configured,
# skip" gates agree. An existence-only check would treat a host still
# running the legacy pre-VOIP-1331 macvlan interfaces as "done" and never
# route back through setup-voip-network.sh's migration logic.
# =============================================================================

stub_ip_for_voip_interfaces_check() {
    local kamailio_present="$1"    # "yes"/"no"
    local kamailio_type="$2"       # "macvlan"/"veth"/anything else = not macvlan
    local rtpengine_present="$3"
    local rtpengine_type="$4"
    local kamailio_enslaved="${5:-yes}"    # "yes"/"no" - "no" simulates an orphaned veth peer (VOIP-1331 review round 3)
    local rtpengine_enslaved="${6:-yes}"
    mock_command_script "ip" "
present() {
    case \"\$1\" in
        kamailio-int) [[ '$kamailio_present' == 'yes' ]] ;;
        rtpengine-int) [[ '$rtpengine_present' == 'yes' ]] ;;
        *) return 1 ;;
    esac
}
is_macvlan() {
    case \"\$1\" in
        kamailio-int) [[ '$kamailio_type' == 'macvlan' ]] ;;
        rtpengine-int) [[ '$rtpengine_type' == 'macvlan' ]] ;;
        *) return 1 ;;
    esac
}
is_enslaved() {
    case \"\$1\" in
        kamailio-br) [[ '$kamailio_enslaved' == 'yes' ]] ;;
        rtpengine-br) [[ '$rtpengine_enslaved' == 'yes' ]] ;;
        *) return 1 ;;
    esac
}
if [[ \"\$1\" == \"link\" && \"\$2\" == \"show\" ]]; then
    case \"\$3\" in
        kamailio-br|rtpengine-br)
            if is_enslaved \"\$3\"; then
                echo \"5: \$3@br-abc123: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue master br-abc123 state UP\"
            else
                echo \"5: \$3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP\"
            fi
            exit 0
            ;;
        *)
            present \"\$3\" && exit 0 || exit 1
            ;;
    esac
fi
if [[ \"\$1\" == \"-d\" && \"\$2\" == \"link\" && \"\$3\" == \"show\" ]]; then
    if is_macvlan \"\$4\"; then
        echo \"macvlan mode bridge\"
    fi
    exit 0
fi
exit 1
"
}

@test "voip_internal_interfaces_ok returns true when both interfaces exist as non-macvlan" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "veth" "yes" "veth"

    run voip_internal_interfaces_ok

    [[ "$status" -eq 0 ]]
}

@test "voip_internal_interfaces_ok returns false when an interface is missing" {
    load_common
    stub_ip_for_voip_interfaces_check "no" "" "yes" "veth"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

@test "voip_internal_interfaces_ok returns false when kamailio-int is still a legacy macvlan interface" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "macvlan" "yes" "veth"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

@test "voip_internal_interfaces_ok returns false when rtpengine-int is still a legacy macvlan interface" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "veth" "yes" "macvlan"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

@test "voip_internal_interfaces_ok returns false when both interfaces are still legacy macvlan" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "macvlan" "yes" "macvlan"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

# --- Orphaned veth peer (VOIP-1331 review round 3, HIGH) ---
#
# Unlike macvlan (destroyed by the kernel when its parent bridge
# disappears), a veth pair survives `docker compose down`/`voipbin> clean`
# orphaned, with the bridge-side "-br" peer's `master` cleared - reachable
# via this repo's own documented clean-then-start cycle (a recreated
# compose network gets a new bridge name). Presence + non-macvlan alone is
# not sufficient; the "-br" peer must still show a `master`.

@test "voip_internal_interfaces_ok returns false when kamailio-int's bridge peer is orphaned (no master)" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "veth" "yes" "veth" "no" "yes"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

@test "voip_internal_interfaces_ok returns false when rtpengine-int's bridge peer is orphaned (no master)" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "veth" "yes" "veth" "yes" "no"

    run voip_internal_interfaces_ok

    [[ "$status" -ne 0 ]]
}

@test "voip_internal_interfaces_ok returns true when both bridge peers are correctly enslaved" {
    load_common
    stub_ip_for_voip_interfaces_check "yes" "veth" "yes" "veth" "yes" "yes"

    run voip_internal_interfaces_ok

    [[ "$status" -eq 0 ]]
}

# =============================================================================
# wait_for_db(): the database wait shared by start.sh, migrate.sh and
# init_database.sh
# =============================================================================

# Fake docker and clock. Each probe/inspect call takes the next line of its
# file; the last line repeats. The counters live in files because the probe
# runs in a subshell.
setup_db_wait() {
    load_common
    NOW=1000
    SLEEPS=0
    db_wait_now() { echo "$NOW"; }
    db_wait_sleep() { NOW=$((NOW + $1)); SLEEPS=$((SLEEPS + 1)); }
    echo "running 0 healthy" > "$TEST_TEMP_DIR/inspect"
    echo "ok" > "$TEST_TEMP_DIR/tcp"
    echo "ok" > "$TEST_TEMP_DIR/sock"
    : > "$TEST_TEMP_DIR/argv"
    docker() {
        echo "$*" >> "$TEST_TEMP_DIR/argv"
        case "$1" in
            inspect)
                if [[ "$*" == *Config.Env* ]]; then
                    echo "MYSQL_ROOT_PASSWORD=container-secret-value"
                    return 0
                fi
                case "$(db_fake_next inspect)" in
                    NOSUCH) echo "Error: No such object: voipbin-db" >&2; return 1 ;;
                    nosuch) echo "error: no such object: voipbin-db" >&2; return 1 ;;
                    daemon) echo "failed to connect to the docker API: dial unix /x.sock: connect: no such file or directory" >&2; return 1 ;;
                    *) db_fake_last inspect ;;
                esac
                ;;
            exec)
                local which=sock
                [[ "$5" != *--protocol=TCP* ]] || which=tcp
                local r
                r="$(db_fake_next "$which")"
                case "$r" in
                    ok) echo 1 ;;
                    *) echo "mysql: [Warning] Using a password on the command line interface can be insecure." >&2
                       echo "ERROR $r (HY000): $which failure $r" >&2; return 1 ;;
                esac
                ;;
            logs)
                echo "boot line"
                echo 'env dump \n container-secret-value and env-file-secret'
                ;;
        esac
    }
}

db_fake_next() {
    local f="$TEST_TEMP_DIR/$1" line
    line="$(head -n 1 "$f")"
    [[ "$(wc -l < "$f")" -le 1 ]] || sed -i 1d "$f"
    echo "$line" > "$TEST_TEMP_DIR/$1.last"
    echo "$line"
}
db_fake_last() { cat "$TEST_TEMP_DIR/$1.last"; }
db_fake() { local f="$TEST_TEMP_DIR/$1"; shift; printf '%s\n' "$@" > "$f"; }

run_db_wait() {
    DB_RC=0
    wait_for_db voipbin-db > "$TEST_TEMP_DIR/wait.out" 2>&1 || DB_RC=$?
}

@test "db wait: a ready database returns at once, without sleeping" {
    setup_db_wait
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
    [[ "$SLEEPS" -eq 0 ]]
}

@test "db wait: the temporary server (socket only) never counts as ready" {
    setup_db_wait
    db_fake tcp 2003
    run_db_wait
    [[ "$DB_RC" -eq 1 ]]
    [[ "$DB_WAIT_FAILURE" == "timeout" ]]
    [[ $((NOW - 1000)) -ge 600 && $((NOW - 1000)) -le 602 ]]
    [[ "$DB_WAIT_SERVER_ANSWERED" == "0" ]]
}

@test "db wait: continues as soon as the real server answers" {
    setup_db_wait
    db_fake tcp 2003 2003 2003 ok
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
    [[ "$SLEEPS" -eq 3 ]]
    grep -qF "Still waiting for the database (limit 10 minutes). If this is the first start, it is being initialized, which can take several minutes." "$TEST_TEMP_DIR/wait.out"
    run grep -F "The first start initializes" "$TEST_TEMP_DIR/wait.out"
    [[ "$status" -eq 1 ]]
}

@test "db wait: root kept off TCP still passes through the socket (1045, 1130, 3118)" {
    setup_db_wait
    local code
    for code in 1045 1130 3118; do
        db_fake tcp "$code"
        run_db_wait
        [[ "$DB_RC" -eq 0 ]]
    done
    [[ "$SLEEPS" -eq 0 ]]
}

@test "db wait: a refused password fails after 3 checks (1045 and 1130)" {
    setup_db_wait
    local code
    for code in 1045 1130; do
        SLEEPS=0
        db_fake tcp "$code"
        db_fake sock "$code"
        run_db_wait
        [[ "$DB_RC" -eq 1 ]]
        [[ "$DB_WAIT_FAILURE" == "auth" ]]
        [[ "$SLEEPS" -eq 2 ]]
    done
}

@test "db wait: the refused-password count restarts after any other result" {
    setup_db_wait
    db_fake tcp 1045 1045 2003 1045 1045 ok
    db_fake sock 1045
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: a refused password over TCP alone is not enough, the socket has to refuse it too" {
    setup_db_wait
    db_fake tcp 1045 1045 1045 1045 ok
    db_fake sock 2002
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: another server error restarts the refused-password count" {
    setup_db_wait
    db_fake tcp 1045 1045 3118 1045 1045 ok
    db_fake sock 1045
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: a restart count that is not a number does not stop a script with set -u" {
    run bash -c 'set -euo pipefail
        source "$1"
        db_wait_sleep() { :; }
        docker() { case "$1" in inspect) echo "running x none" ;; exec) echo 1 ;; esac; }
        wait_for_db voipbin-db
        echo END' _ "$SCRIPTS_DIR/common.sh"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *END* ]]
}

@test "db wait: another server error is not a refused password, and the TCP error is kept" {
    setup_db_wait
    db_fake tcp 3118
    db_fake sock 1045
    run_db_wait
    [[ "$DB_WAIT_FAILURE" == "timeout" ]]
    [[ "$DB_WAIT_SERVER_ANSWERED" == "1" ]]
    [[ "$DB_WAIT_LAST_ERROR" == *"ERROR 3118"* ]]
}

@test "db wait: restarts during the wait fail early, an old restart count does not" {
    setup_db_wait
    db_fake tcp 2003
    db_fake inspect "running 7 starting" "running 8 starting" "running 9 starting" "running 10 starting"
    run_db_wait
    [[ "$DB_WAIT_FAILURE" == "container" ]]
    [[ "$SLEEPS" -eq 3 ]]

    db_fake inspect "running 40 healthy"
    db_fake tcp 2003 2003 ok
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: a container that is missing or not running for 5 checks fails" {
    setup_db_wait
    local state
    for state in NOSUCH nosuch "exited 0 none" "restarting 1 none" "created 0 none" "dead 0 none" "paused 0 none"; do
        SLEEPS=0
        db_fake inspect "$state"
        run_db_wait
        [[ "$DB_WAIT_FAILURE" == "container" ]]
        [[ "$SLEEPS" -eq 4 ]]
    done
}

@test "db wait: 4 checks not running, then running, passes" {
    setup_db_wait
    db_fake inspect "exited 0 none" "exited 0 none" "exited 0 none" "exited 0 none" "running 0 none"
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: docker daemon errors and unknown inspect output are not a container fault" {
    setup_db_wait
    local state
    for state in daemon stubnet "running x none"; do
        db_fake inspect "$state"
        db_fake tcp 2003 2003 2003 2003 2003 2003 2003 ok
        run_db_wait
        [[ "$DB_RC" -eq 0 ]]
    done
}

@test "db wait: the password never reaches the docker argv" {
    setup_db_wait
    export MYSQL_ROOT_PASSWORD=host-secret-value
    db_fake tcp 1045
    db_fake sock 1045
    run_db_wait
    db_wait_report voipbin-db > /dev/null 2>&1
    unset MYSQL_ROOT_PASSWORD
    run grep "host-secret-value\|container-secret-value" "$TEST_TEMP_DIR/argv"
    [[ "$status" -eq 1 ]]
}

@test "db healthy wait: nothing to wait for without an unhealthy mark" {
    setup_db_wait
    local state
    for state in "running 0 healthy" "running 0 starting" "running 0 none" NOSUCH; do
        db_fake inspect "$state"
        wait_for_db_healthy voipbin-db > /dev/null
    done
    [[ "$SLEEPS" -eq 0 ]]
}

@test "db healthy wait: waits for the mark to clear" {
    setup_db_wait
    db_fake inspect "running 0 unhealthy" "running 0 unhealthy" "running 0 healthy"
    wait_for_db_healthy voipbin-db > "$TEST_TEMP_DIR/h.out"
    [[ "$SLEEPS" -eq 2 ]]
    ! grep -q "Continuing" "$TEST_TEMP_DIR/h.out"
}

@test "db healthy wait: warns after 60s and carries on" {
    setup_db_wait
    db_fake inspect "running 0 unhealthy"
    wait_for_db_healthy voipbin-db > "$TEST_TEMP_DIR/h.out"
    [[ $((NOW - 1000)) -eq 60 ]]
    grep -q "still reports unhealthy" "$TEST_TEMP_DIR/h.out"
    ! grep -qi "initializ" "$TEST_TEMP_DIR/h.out"
}

@test "db wait report: timeout says whether the server answered" {
    setup_db_wait
    db_fake tcp 2003
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"may still be initializing"* ]]
    [[ "$output" == *"install --resume"* ]]

    db_fake tcp 3118
    db_fake sock 3118
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"answers but refuses"* ]]
    [[ "$output" == *"ERROR 3118"* ]]
    [[ "$output" != *"initializing"* ]]
}

@test "db wait report: a refused password warns that removing the volume deletes data" {
    setup_db_wait
    db_fake tcp 1045
    db_fake sock 1045
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"does not fix this"* ]]
    [[ "$output" == *"DELETES the MySQL, PostgreSQL and ClickHouse databases, call recordings, Redis and RabbitMQ data"* ]]
    [[ "$output" == *"set MYSQL_ROOT_PASSWORD back to it"* ]]
    [[ "$output" == *"Komodo Variable VOIPBIN__MYSQL_ROOT_PASSWORD, not in .env"* ]]
    [[ "$output" == *"sudo ./voipbin start (if the guided install did not finish: sudo ./voipbin install --resume)"* ]]
    [[ "$output" == *"run 'sudo ./voipbin update all' again after that"* ]]
    [[ "$output" == *"sudo ./voipbin clean --volumes"* ]]
    [[ "$output" != *"all volumes"* && "$output" != *"all data"* ]]
    [[ "$output" != *"initializing."* ]]
}

@test "db wait report: the log tail masks the root password, advice comes last" {
    setup_db_wait
    create_env_file "MYSQL_ROOT_PASSWORD=env-file-secret"
    db_fake inspect "restarting 3 none"
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"boot line"* ]]
    [[ "$output" != *"container-secret-value"* ]]
    [[ "$output" != *"env-file-secret"* ]]
    [[ "$output" == *'env dump \n *** and ***'* ]]
    [[ "${lines[-1]}" == *"docker logs voipbin-db"* ]]
}

@test "db wait report: docker failures do not cut the advice short under set -e" {
    run bash -c 'set -euo pipefail
        source "$1"
        docker() { return 1; }
        DB_WAIT_FAILURE=container
        db_wait_report voipbin-db
        echo END' _ "$SCRIPTS_DIR/common.sh"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"not staying up"* ]]
    [[ "$output" == *"END"* ]]
}

@test "db wait report: a stopped container is told how to start it" {
    setup_db_wait
    db_fake inspect "exited 0 none"
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"If it was only stopped, start it: "*"up -d db"* ]]

    db_fake inspect "restarting 3 none"
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" != *"only stopped"* ]]
}

@test "db wait report: a missing container is not told to read its log" {
    setup_db_wait
    db_fake inspect NOSUCH
    run_db_wait
    run db_wait_report voipbin-db
    [[ "$output" == *"does not exist"* ]]
    [[ "$output" != *"docker logs"* ]]
}

@test "db wait: not-running checks have to be consecutive" {
    setup_db_wait
    db_fake tcp 2003 2003 2003 ok
    db_fake inspect "exited 0 none" "exited 0 none" "exited 0 none" "exited 0 none" "running 0 none" \
        "exited 0 none" "exited 0 none" "exited 0 none" "exited 0 none" "running 0 none"
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: a check without a probe breaks the refused-password streak" {
    setup_db_wait
    db_fake tcp 1045 1045 1045 ok
    db_fake sock 1045
    db_fake inspect "running 0 none" "running 0 none" "exited 0 none" "running 0 none"
    run_db_wait
    [[ "$DB_RC" -eq 0 ]]
}

@test "db wait: the limit is wall clock time, not a number of checks" {
    setup_db_wait
    db_fake tcp 2003
    db_wait_sleep() { NOW=$((NOW + 100)); SLEEPS=$((SLEEPS + 1)); }
    run_db_wait
    [[ "$DB_WAIT_FAILURE" == "timeout" ]]
    [[ "$SLEEPS" -eq 6 ]]
}

@test "db wait report: a password exported on the host is masked in the log tail" {
    setup_db_wait
    export MYSQL_ROOT_PASSWORD=env-file-secret
    db_fake inspect "restarting 3 none"
    run_db_wait
    run db_wait_report voipbin-db
    unset MYSQL_ROOT_PASSWORD
    [[ "$output" != *"env-file-secret"* ]]
}

@test "db wait reasons differ per cause and carry no double quote" {
    load_common
    local f r seen=""
    for f in timeout container auth; do
        DB_WAIT_FAILURE="$f"
        r="$(db_wait_reason)"
        [[ "$r" != *'"'* ]]
        [[ "$seen" != *"|$r|"* ]]
        seen="$seen|$r|"
    done
}

@test "start.sh, migrate.sh and init_database.sh all use the shared database wait" {
    local f
    for f in start.sh migrate.sh init_database.sh; do
        grep -q 'wait_for_db "\?\(voipbin-db\|\$DB_CONTAINER\)' "$SCRIPTS_DIR/$f"
    done
}

@test "generate_caddy_config serves hook.<domain> only below /v1.0/conversation/" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    local block
    block=$(sed -n '/^hook.example.com {/,/^}/p' "$config_dir/Caddyfile")
    [[ "$block" == *'tls /certs/api/cert.pem /certs/api/privkey.pem'* ]]
    [[ "$block" == *'handle /v1.0/conversation/* {'* ]]
    [[ "$block" == *'reverse_proxy https://hook-manager:443'* ]]
    [[ "$block" == *'tls_server_name api.example.com'* ]]
    [[ "$block" == *'tls_trust_pool file /certs/api/cert.pem'* ]]
    [[ "$block" == *$'handle {\n\t\trespond 404'* ]]
    # one proxy target only: nothing else of hook-manager is reachable
    [[ $(grep -c 'reverse_proxy' <<< "$block") -eq 1 ]]
    assert_file_not_contains "$config_dir/Caddyfile" 'tls_insecure_skip_verify'
}

@test "generate_caddy_config never requests certificates and keeps webhook secrets out of logs" {
    load_common
    local config_dir="$TEST_TEMP_DIR/config/caddy"

    generate_caddy_config "example.com" "$config_dir" "/certs"

    local global
    global=$(sed -n '/^{/,/^}/p' "$config_dir/Caddyfile")
    [[ "$global" == *'auto_https disable_certs'* ]]
    [[ "$global" == *'log default {'* ]]
    [[ "$global" == *'request>uri regexp "(?i)(/+v1\.0/+conversation/+).*" "${1}REDACTED"'* ]]
}
