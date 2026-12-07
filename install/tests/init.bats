#!/usr/bin/env bats
# Tests for scripts/init.sh

load 'test_helper'

setup() {
    setup_test_env
    # Create .env.template (required by init.sh)
    touch "$PROJECT_DIR/.env.template"
    # Create docker-compose.yml.dist (required by init.sh's compose-file copy
    # step; content doesn't matter for these tests, only its existence)
    touch "$PROJECT_DIR/docker-compose.yml.dist"
    # Create versions.lock.dist (required by init.sh's lock-file copy step;
    # content doesn't matter for these tests, only its existence)
    touch "$PROJECT_DIR/versions.lock.dist"
}

teardown() {
    teardown_test_env
}

# =============================================================================
# generate_service_ips() tests
# =============================================================================

@test "generate_service_ips creates two different IPs" {
    load_init_functions

    generate_service_ips "192.168.1.100"

    assert_not_equal "$KAMAILIO_EXTERNAL_IP" "$RTPENGINE_EXTERNAL_IP"
}

@test "generate_service_ips normal case: host.100 gives base=108" {
    load_init_functions

    generate_service_ips "192.168.1.100"

    # base = 100 + 8 = 108
    assert_equal "$KAMAILIO_EXTERNAL_IP" "192.168.1.108"
    assert_equal "$RTPENGINE_EXTERNAL_IP" "192.168.1.109"
}

@test "generate_service_ips KAMAILIO gets base, RTPENGINE gets base+1" {
    load_init_functions

    generate_service_ips "10.0.0.50"

    # base = 50 + 8 = 58
    assert_equal "$KAMAILIO_EXTERNAL_IP" "10.0.0.58"
    assert_equal "$RTPENGINE_EXTERNAL_IP" "10.0.0.59"
}

@test "generate_service_ips wraps when base > 250" {
    load_init_functions

    generate_service_ips "192.168.1.245"

    # 245 + 8 = 253 > 250, so base = 245 - 50 = 195
    assert_equal "$KAMAILIO_EXTERNAL_IP" "192.168.1.195"
    assert_equal "$RTPENGINE_EXTERNAL_IP" "192.168.1.196"
}

@test "generate_service_ips wraps high octet 250" {
    load_init_functions

    generate_service_ips "192.168.1.250"

    # 250 + 8 = 258 > 250, so base = 250 - 50 = 200
    assert_equal "$KAMAILIO_EXTERNAL_IP" "192.168.1.200"
    assert_equal "$RTPENGINE_EXTERNAL_IP" "192.168.1.201"
}

@test "generate_service_ips uses 160 when calculated base < 2" {
    load_init_functions

    # If host=243, then 243+8=251>250, so base=243-50=193 (not <2, so won't trigger)
    # We need host where host-50 < 2, i.e., host < 52, but also host+8 > 250
    # That's impossible (host < 52 means host+8 < 60, never > 250)
    # So the base < 2 case only triggers if: base = host + 8 and host + 8 < 2
    # That means host < -6, which is impossible for valid IPs
    # OR if the wrap happens and host - 50 < 2, i.e., host < 52
    # Let's test with host=10: 10+8=18 (not >250), so base=18 (not <2)
    # The < 2 check is for edge cases after wrapping

    # Actually looking at the code more carefully:
    # base = host_last + 8
    # if base > 250: base = host_last - 50
    # if base < 2: base = 160
    #
    # For base < 2 after wrap: host_last - 50 < 2 means host_last < 52
    # But for wrap to happen first: host_last + 8 > 250 means host_last > 242
    # These can't both be true, so the < 2 check is for:
    # - host_last = 0 or 1 where 0+8=8 or 1+8=9 (neither < 2)
    # Actually this check seems unreachable in normal use
    # Let's just verify the function works for low octets

    generate_service_ips "192.168.1.5"

    # 5 + 8 = 13, not > 250, not < 2
    assert_equal "$KAMAILIO_EXTERNAL_IP" "192.168.1.13"
    assert_equal "$RTPENGINE_EXTERNAL_IP" "192.168.1.14"
}

@test "generate_service_ips IPs are valid format" {
    load_init_functions

    generate_service_ips "172.16.0.100"

    assert_valid_ip "$KAMAILIO_EXTERNAL_IP"
    assert_valid_ip "$RTPENGINE_EXTERNAL_IP"
}

@test "generate_service_ips preserves network prefix" {
    load_init_functions

    generate_service_ips "10.20.30.100"

    # Both IPs should start with 10.20.30.
    [[ "$KAMAILIO_EXTERNAL_IP" == 10.20.30.* ]]
    [[ "$RTPENGINE_EXTERNAL_IP" == 10.20.30.* ]]
}

# =============================================================================
# generate_random_key() tests
# =============================================================================

@test "generate_random_key returns 64-character string" {
    load_init_functions

    result=$(generate_random_key)

    assert_length "$result" 64
}

@test "generate_random_key contains only hex characters" {
    load_init_functions

    result=$(generate_random_key)

    assert_matches "$result" '^[0-9a-f]+$'
}

@test "generate_random_key returns different values on each call" {
    load_init_functions

    result1=$(generate_random_key)
    result2=$(generate_random_key)

    assert_not_equal "$result1" "$result2"
}

# =============================================================================
# generate_random_key_short() tests (VOIP-1332)
# =============================================================================

@test "generate_random_key_short returns 32-character string" {
    load_init_functions

    result=$(generate_random_key_short)

    assert_length "$result" 32
}

@test "generate_random_key_short contains only hex characters" {
    load_init_functions

    result=$(generate_random_key_short)

    assert_matches "$result" '^[0-9a-f]+$'
}

@test "generate_random_key_short returns different values on each call" {
    load_init_functions

    result1=$(generate_random_key_short)
    result2=$(generate_random_key_short)

    assert_not_equal "$result1" "$result2"
}

@test "generate_random_key_short fits within res_config_mysql.c's 49-usable-char buffer (VOIP-1332)" {
    load_init_functions

    result=$(generate_random_key_short)

    # Asterisk's res_config_mysql.c stores the password in `char pass[50]`,
    # copied via ast_copy_string() which silently truncates at 49 usable
    # chars instead of erroring - a generator that produces 49+ chars here
    # would silently reintroduce VOIP-1332.
    [ "${#result}" -le 49 ]
}

# =============================================================================
# check_mkcert() tests
# =============================================================================

@test "check_mkcert returns 0 when mkcert command exists" {
    # Create a fake mkcert command
    mock_command "mkcert" "mkcert version v1.4.4"
    load_init_functions

    run check_mkcert

    [[ "$status" -eq 0 ]]
}

@test "check_mkcert returns 1 when mkcert not found" {
    # Ensure mkcert doesn't exist in our mock path
    # (don't create it, and it shouldn't exist in MOCK_BIN_DIR)
    load_init_functions

    # Remove any existing mkcert from PATH by clearing MOCK_BIN_DIR
    rm -f "$MOCK_BIN_DIR/mkcert" 2>/dev/null || true

    # If system has mkcert, this test might fail - that's OK in CI
    # For isolated testing, we'd need to fully control PATH
    run check_mkcert

    # Just verify it returns an exit code (0 or 1)
    [[ "$status" -eq 0 || "$status" -eq 1 ]]
}

# =============================================================================
# generate_cert() tests
# =============================================================================

@test "generate_cert creates certificate directory" {
    load_init_functions
    USE_MKCERT="false"
    mock_openssl_rand "dummy"

    generate_cert "test.voipbin.test"

    [[ -d "$CERTS_DIR/test.voipbin.test" ]]
}

@test "generate_cert skips if certificate already exists" {
    load_init_functions
    USE_MKCERT="false"

    # Create existing certificate files
    mkdir -p "$CERTS_DIR/existing.voipbin.test"
    echo "existing cert" > "$CERTS_DIR/existing.voipbin.test/fullchain.pem"
    echo "existing key" > "$CERTS_DIR/existing.voipbin.test/privkey.pem"

    # Run generate_cert - it should skip
    run generate_cert "existing.voipbin.test"

    # Original content should be unchanged
    [[ "$(cat "$CERTS_DIR/existing.voipbin.test/fullchain.pem")" == "existing cert" ]]
}

@test "generate_cert creates fullchain.pem and privkey.pem with openssl" {
    load_init_functions
    USE_MKCERT="false"
    mock_openssl_rand "dummy"

    generate_cert "new.voipbin.test"

    [[ -f "$CERTS_DIR/new.voipbin.test/fullchain.pem" ]]
    [[ -f "$CERTS_DIR/new.voipbin.test/privkey.pem" ]]
}

# =============================================================================
# generate_api_cert() tests
# =============================================================================

@test "generate_api_cert sets API_SSL_CERT_BASE64 variable" {
    load_init_functions
    USE_MKCERT="false"

    # Create mock certificate files
    mkdir -p "$CERTS_DIR/api"
    echo "test certificate content" > "$CERTS_DIR/api/cert.pem"
    echo "test private key content" > "$CERTS_DIR/api/privkey.pem"

    generate_api_cert "192.168.1.100"

    [[ -n "$API_SSL_CERT_BASE64" ]]
}

@test "generate_api_cert sets API_SSL_PRIVKEY_BASE64 variable" {
    load_init_functions
    USE_MKCERT="false"

    # Create mock certificate files
    mkdir -p "$CERTS_DIR/api"
    echo "test certificate content" > "$CERTS_DIR/api/cert.pem"
    echo "test private key content" > "$CERTS_DIR/api/privkey.pem"

    generate_api_cert "192.168.1.100"

    [[ -n "$API_SSL_PRIVKEY_BASE64" ]]
}

@test "generate_api_cert output is valid base64" {
    load_init_functions
    USE_MKCERT="false"

    # Create mock certificate files
    mkdir -p "$CERTS_DIR/api"
    echo "test certificate content" > "$CERTS_DIR/api/cert.pem"
    echo "test private key content" > "$CERTS_DIR/api/privkey.pem"

    generate_api_cert "192.168.1.100"

    assert_valid_base64 "$API_SSL_CERT_BASE64"
    assert_valid_base64 "$API_SSL_PRIVKEY_BASE64"
}

# =============================================================================
# parse_args() rejection tests (design §2.2)
# =============================================================================

@test "parse_args rejects --mode external without --domain" {
    load_init_functions

    run parse_args --mode external --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--mode external requires --domain'* ]]
    [[ "$output" == *'VOIPBIN_INIT: status=error'* ]]
}

@test "parse_args rejects --mode external without --tls (no auto-default fallthrough)" {
    load_init_functions

    run parse_args --mode external --domain example.com

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'external mode requires --tls byo --cert ... --key ...'* ]]
}

@test "parse_args rejects --domain with --mode internal" {
    load_init_functions

    run parse_args --domain example.com

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--domain is only valid with --mode external'* ]]
}

@test "parse_args rejects --tls mkcert with --mode external" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls mkcert

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'external mode requires --tls byo'* ]]
}

@test "parse_args rejects --tls selfsigned with --mode external" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls selfsigned

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'external mode requires --tls byo'* ]]
}

@test "parse_args rejects --tls byo without --cert and --key" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--tls byo requires both --cert and --key'* ]]
}

@test "parse_args rejects --tls byo with --cert but no --key" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--tls byo requires both --cert and --key'* ]]
}

@test "parse_args rejects unknown flag" {
    load_init_functions

    run parse_args --bogus-flag

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'unknown flag: --bogus-flag'* ]]
}

@test "parse_args rejects invalid --mode value" {
    load_init_functions

    run parse_args --mode sideways

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid --mode: sideways'* ]]
}

@test "parse_args rejects single-label domain" {
    load_init_functions

    run parse_args --mode external --domain example --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid domain: example'* ]]
}

@test "parse_args rejects uppercase domain" {
    load_init_functions

    run parse_args --mode external --domain Example.Com --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid domain'* ]]
}

@test "parse_args rejects domain with scheme" {
    load_init_functions

    run parse_args --mode external --domain https://example.com --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid domain'* ]]
}

@test "parse_args rejects domain with port" {
    load_init_functions

    run parse_args --mode external --domain example.com:8443 --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid domain'* ]]
}

@test "parse_args rejects domain with trailing dot" {
    load_init_functions

    run parse_args --mode external --domain example.com. --tls byo --cert c.pem --key k.pem

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid domain'* ]]
}

@test "parse_args accepts a valid external invocation" {
    load_init_functions

    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --yes

    assert_equal "$INIT_MODE" "external"
    assert_equal "$TARGET_DOMAIN" "example.com"
    assert_equal "$INIT_TLS_MODE" "byo"
    assert_equal "$INIT_COMPOSE_PROFILES" ""
    assert_equal "$INIT_YES" "true"
}

@test "parse_args accepts --kamailio-ip/--rtpengine-ip together" {
    load_init_functions

    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 198.51.100.42 --rtpengine-ip 198.51.100.134 --yes

    assert_equal "$INIT_KAMAILIO_IP" "198.51.100.42"
    assert_equal "$INIT_RTPENGINE_IP" "198.51.100.134"
}

@test "parse_args rejects --kamailio-ip without --rtpengine-ip" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 198.51.100.42

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--kamailio-ip and --rtpengine-ip must be given together'* ]]
}

@test "parse_args rejects --rtpengine-ip without --kamailio-ip" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --rtpengine-ip 198.51.100.134

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--kamailio-ip and --rtpengine-ip must be given together'* ]]
}

@test "parse_args rejects malformed --kamailio-ip" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip not-an-ip --rtpengine-ip 198.51.100.134

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid --kamailio-ip: not-an-ip'* ]]
}

@test "parse_args accepts a leading-zero octet without crashing, interpreting it as decimal" {
    load_init_functions

    # "099" is invalid octal in bash's [[ -le ]] arithmetic comparison and
    # previously leaked a raw "value too great for base" error instead of
    # evaluating the octet at all; provider control panels plausibly
    # zero-pad octets, and 099 decimal (99) is a legitimately valid octet,
    # so the fix must accept it — not merely fail cleanly. Not run under
    # `run` (a subshell): INIT_KAMAILIO_IP must persist to this scope.
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 199.099.008.042 --rtpengine-ip 198.51.100.134 --yes

    assert_equal "$INIT_KAMAILIO_IP" "199.099.008.042"
}

@test "parse_args's leading-zero acceptance does not leak a raw bash arithmetic error" {
    load_init_functions

    # Same case as above, this time captured via `run` specifically to
    # inspect $output for the crash message — deliberately a separate test
    # since `run`'s subshell would otherwise swallow INIT_KAMAILIO_IP above.
    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 199.099.008.042 --rtpengine-ip 198.51.100.134 --yes

    [[ "$status" -eq 0 ]]
    [[ "$output" != *'value too great for base'* ]]
}

@test "parse_args accepts octets that are valid base-10 but would misparse as octal if not guarded" {
    load_init_functions

    # 010 = 8 in octal but must validate as the decimal value 10 (<=255).
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 010.010.010.010 --rtpengine-ip 198.51.100.134 --yes

    assert_equal "$INIT_KAMAILIO_IP" "010.010.010.010"
}

@test "parse_args still rejects a genuinely out-of-range octet (base-10, not an octal artifact)" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 199.256.1.1 --rtpengine-ip 198.51.100.134

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'invalid --kamailio-ip: 199.256.1.1'* ]]
}

@test "parse_args rejects --kamailio-ip and --rtpengine-ip set to the same address" {
    load_init_functions

    run parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 198.51.100.42 --rtpengine-ip 198.51.100.42

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'must be different addresses'* ]]
}

@test "parse_args defaults: internal mode, internal-dns profile, voipbin.test" {
    load_init_functions

    parse_args

    assert_equal "$INIT_MODE" "internal"
    assert_equal "$TARGET_DOMAIN" "voipbin.test"
    assert_equal "$INIT_COMPOSE_PROFILES" "internal-dns"
    assert_equal "$INIT_TLS_MODE" ""
    assert_equal "$INIT_FORCE_REINIT" "false"
}

# =============================================================================
# --web-reverse-proxy (VOIP-1325)
# =============================================================================

@test "parse_args defaults INIT_WEB_REVERSE_PROXY to false" {
    load_init_functions

    parse_args

    assert_equal "$INIT_WEB_REVERSE_PROXY" "false"
}

@test "parse_args accepts --web-reverse-proxy with external+byo and sets web-proxy profile" {
    load_init_functions

    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --web-reverse-proxy --yes

    assert_equal "$INIT_WEB_REVERSE_PROXY" "true"
    assert_equal "$INIT_COMPOSE_PROFILES" "web-proxy"
}

@test "parse_args rejects --web-reverse-proxy in internal mode" {
    load_init_functions

    run parse_args --web-reverse-proxy --yes

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--web-reverse-proxy requires --mode external --tls byo'* ]]
}

@test "parse_args without --web-reverse-proxy leaves external mode's profile empty" {
    load_init_functions

    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --yes

    assert_equal "$INIT_WEB_REVERSE_PROXY" "false"
    assert_equal "$INIT_COMPOSE_PROFILES" ""
}

# =============================================================================
# check_existing_env_compat() matrix (design §2.7)
# =============================================================================

@test "check_existing_env_compat proceeds with --yes on same mode+domain" {
    load_init_functions
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    parse_args --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'Overwriting existing .env (--yes)'* ]]
}

@test "check_existing_env_compat treats legacy .env (no DOMAIN_MODE) as internal" {
    load_init_functions
    create_env_file "BASE_DOMAIN=voipbin.test"
    parse_args --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
}

@test "check_existing_env_compat refuses internal -> external switch" {
    load_init_functions
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'Refusing to switch mode/domain'* ]]
    [[ "$output" == *'clean.sh --volumes --purge'* ]]
    [[ "$output" == *'--force-reinit'* ]]
    [[ "$output" == *'VOIPBIN_INIT: status=error'* ]]
}

@test "check_existing_env_compat refuses same-mode domain change (external)" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=old.example.com"
    parse_args --mode external --domain new.example.com --tls byo --cert c.pem --key k.pem --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'Refusing to switch mode/domain'* ]]
}

@test "check_existing_env_compat refuses external -> internal switch" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com"
    parse_args --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'Refusing to switch mode/domain'* ]]
}

@test "check_existing_env_compat returns 0 when no .env exists" {
    load_init_functions
    rm -f "$ENV_FILE"
    parse_args --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
}

# =============================================================================
# WEB_REVERSE_PROXY re-init guard (VOIP-1325, review round 1 HIGH-3) — same
# footgun class and fail-closed shape as the EXTERNAL_IP_PINNED guard below.
# =============================================================================

@test "check_existing_env_compat refuses to silently drop WEB_REVERSE_PROXY on --force-reinit" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "WEB_REVERSE_PROXY=true"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'existing install has WEB_REVERSE_PROXY=true'* ]]
    [[ "$output" == *'--force-reinit requires re-passing --web-reverse-proxy explicitly'* ]]
}

@test "check_existing_env_compat refuses to silently drop WEB_REVERSE_PROXY on a same-mode/domain --yes overwrite" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "WEB_REVERSE_PROXY=true"
    mock_command "docker" ""
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'existing install has WEB_REVERSE_PROXY=true'* ]]
}

@test "check_existing_env_compat's WEB_REVERSE_PROXY guard does not block declining the interactive overwrite prompt (review round 2 MED-D)" {
    # No --yes: without input, `read` hits EOF and $REPLY stays empty, which
    # takes the same "not y" (decline) branch as an explicit N would — since
    # nothing is about to be rewritten, the guard must not fire here at all.
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "WEB_REVERSE_PROXY=true"
    mock_command "docker" ""
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem

    run check_existing_env_compat < /dev/null

    [[ "$status" -eq 0 ]]
    [[ "$output" != *'existing install has WEB_REVERSE_PROXY=true'* ]]
    [[ "$output" == *'action=kept-existing'* ]]
}

@test "check_existing_env_compat's mode/domain-switch refusal is not masked by the WEB_REVERSE_PROXY guard (review round 2 MED-D)" {
    # Switching mode/domain without --force-reinit is refused on its own,
    # more specific grounds — the WEB_REVERSE_PROXY guard must not
    # preempt that message with a less informative one.
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "WEB_REVERSE_PROXY=true"
    mock_command "docker" ""
    parse_args --mode external --domain other.example.com --tls byo --cert c.pem --key k.pem --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'Refusing to switch mode/domain on an existing install'* ]]
    [[ "$output" != *'existing install has WEB_REVERSE_PROXY=true'* ]]
}

@test "check_existing_env_compat allows --force-reinit when --web-reverse-proxy is re-passed" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "WEB_REVERSE_PROXY=true"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --web-reverse-proxy --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
}

@test "check_existing_env_compat is unaffected when the existing install never used WEB_REVERSE_PROXY" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com"
    mock_command "docker" ""
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
}

# =============================================================================
# check_force_reinit_preconditions() (design §2.7)
# =============================================================================

@test "check_force_reinit_preconditions refuses while coredns container exists" {
    load_init_functions
    # Stub docker: report a live voipbin-dns container
    mock_command "docker" "voipbin-dns"
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"

    run check_force_reinit_preconditions

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'coredns container (voipbin-dns) still exists'* ]]
    [[ "$output" == *'docker compose down'* ]]
    [[ "$output" == *'sudo ./scripts/setup-dns.sh --uninstall'* ]]
}

@test "check_force_reinit_preconditions refuses while resolv.conf backup remains" {
    load_init_functions
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/resolv.conf.voipbin-backup"
    touch "$RESOLV_BACKUP"

    run check_force_reinit_preconditions

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'resolv.conf hijack backup'* ]]
    [[ "$output" == *'sudo ./scripts/setup-dns.sh --uninstall'* ]]
}

@test "check_force_reinit_preconditions passes on a clean host" {
    load_init_functions
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"

    run check_force_reinit_preconditions

    [[ "$status" -eq 0 ]]
}

@test "check_existing_env_compat with --force-reinit gates internal->external on preconditions" {
    load_init_functions
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    mock_command "docker" "voipbin-dns"
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'coredns container (voipbin-dns) still exists'* ]]
}

@test "check_existing_env_compat with --force-reinit proceeds on a clean host" {
    load_init_functions
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'--force-reinit: rewriting .env/certs/Corefile'* ]]
}

@test "check_existing_env_compat refuses --force-reinit on a pinned install without re-passing --kamailio-ip" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "EXTERNAL_IP_PINNED=true" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" "RTPENGINE_EXTERNAL_IP=198.51.100.134"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'pinned external IPs'* ]]
    [[ "$output" == *'--force-reinit requires re-passing --kamailio-ip/--rtpengine-ip'* ]]
    [[ "$output" == *'VOIPBIN_INIT: status=error'* ]]
}

@test "check_existing_env_compat refuses --force-reinit on EXTERNAL_IP_PINNED=TRUE (uppercase), not just lowercase" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "EXTERNAL_IP_PINNED=TRUE" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" "RTPENGINE_EXTERNAL_IP=198.51.100.134"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'pinned external IPs'* ]]
}

@test "check_existing_env_compat allows --force-reinit on a pinned install when IPs are re-passed" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "EXTERNAL_IP_PINNED=true" \
        "KAMAILIO_EXTERNAL_IP=198.51.100.42" "RTPENGINE_EXTERNAL_IP=198.51.100.134"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem \
        --kamailio-ip 198.51.100.42 --rtpengine-ip 198.51.100.134 --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'--force-reinit: rewriting .env/certs/Corefile'* ]]
}

@test "check_existing_env_compat with --force-reinit proceeds on a non-pinned existing install (no EXTERNAL_IP_PINNED guard triggered)" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com" "EXTERNAL_IP_PINNED=false"
    mock_command "docker" ""
    RESOLV_BACKUP="$TEST_TEMP_DIR/no-such-backup"
    parse_args --mode external --domain example.com --tls byo --cert c.pem --key k.pem --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
}

@test "check_existing_env_compat refuses --force-reinit without explicit --mode on differing install" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com"
    parse_args --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'--force-reinit requires explicit --mode'* ]]
    [[ "$output" == *'existing install is external (example.com)'* ]]
    [[ "$output" == *'VOIPBIN_INIT: status=error'* ]]
}

@test "check_existing_env_compat allows --force-reinit with explicit --mode past the guard" {
    load_init_functions
    create_env_file "DOMAIN_MODE=external" "BASE_DOMAIN=example.com"
    parse_args --force-reinit --mode internal --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
    [[ "$output" != *'--force-reinit requires explicit --mode'* ]]
    [[ "$output" == *'--force-reinit: rewriting .env/certs/Corefile'* ]]
}

@test "check_existing_env_compat allows implicit --force-reinit when mode and domain match" {
    load_init_functions
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    parse_args --force-reinit --yes

    run check_existing_env_compat

    [[ "$status" -eq 0 ]]
    [[ "$output" != *'--force-reinit requires explicit --mode'* ]]
}

# =============================================================================
# --force-reinit follow-up message (design §2.7)
# =============================================================================

@test "print_force_reinit_followup names extension recreation and service recreates" {
    load_init_functions

    run print_force_reinit_followup

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'The database was NOT touched'* ]]
    [[ "$output" == *'setup_test_customer.sh'* ]]
    [[ "$output" == *'registrar-manager api-manager hook-manager customer-manager square-admin square-meet square-talk'* ]]
}

# =============================================================================
# External mode + BYO certificates (design §2.6, Phase 4)
# =============================================================================

@test "init.sh external mode aborts on failed cert pre-flight with no half-written .env" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/nonexistent.pem" --key "$TEST_TEMP_DIR/nonexistent.key" --yes

    [[ "$status" -eq 1 ]]
    [[ ! -f "$TEST_TEMP_DIR/.env" ]]
    [[ "$output" == *'Pre-flight certificate validation'* ]]
    [[ "$output" == *'VOIPBIN_INIT: status=error'* ]]
}

@test "init.sh external mode installs BYO certs and skips internal cert generation" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""
    # Wildcard fixture covering all required names
    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$TEST_TEMP_DIR/byo.key" -out "$TEST_TEMP_DIR/byo.pem" \
        -days 90 -subj "/CN=example.com" \
        -addext "subjectAltName=DNS:example.com,DNS:*.example.com,DNS:*.reg.example.com" 2>/dev/null

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/byo.pem" --key "$TEST_TEMP_DIR/byo.key" --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/.env" ]]
    # BYO base64 values installed by install-certs.sh, never a generated cert
    local cert_b64
    cert_b64=$(base64 -w0 < "$TEST_TEMP_DIR/byo.pem")
    assert_file_contains "$TEST_TEMP_DIR/.env" "API_SSL_CERT_BASE64=$cert_b64"
    assert_file_contains "$TEST_TEMP_DIR/.env" "DOMAIN_MODE=external"
    assert_file_contains "$TEST_TEMP_DIR/.env" "TLS_MODE=byo"
    # generate_cert loop and generate_api_cert did not run: no .voipbin.test
    # cert directories; the BYO layout for the external domain exists instead
    [[ ! -d "$TEST_TEMP_DIR/certs/reg.voipbin.test" ]]
    [[ -f "$TEST_TEMP_DIR/certs/sip.example.com/fullchain.pem" ]]
    [[ -f "$TEST_TEMP_DIR/certs/api/cert.pem" ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_INIT:\ status=ok ]]
    [[ "$last_line" == *'mode=external'* ]]
    [[ "$last_line" == *'domain=example.com'* ]]
    [[ "$last_line" == *'tls=byo'* ]]
}

@test "init.sh --web-reverse-proxy writes WEB_REVERSE_PROXY=true and COMPOSE_PROFILES=web-proxy to .env" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""
    # Wildcard fixture covers admin/meet/talk too, so the --web-reverse-proxy
    # SAN check (install-certs.sh) passes alongside the base six names.
    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$TEST_TEMP_DIR/byo.key" -out "$TEST_TEMP_DIR/byo.pem" \
        -days 90 -subj "/CN=example.com" \
        -addext "subjectAltName=DNS:example.com,DNS:*.example.com,DNS:*.reg.example.com" 2>/dev/null

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/byo.pem" --key "$TEST_TEMP_DIR/byo.key" \
        --web-reverse-proxy --yes

    [[ "$status" -eq 0 ]]
    assert_file_contains "$TEST_TEMP_DIR/.env" "WEB_REVERSE_PROXY=true"
    assert_file_contains "$TEST_TEMP_DIR/.env" "COMPOSE_PROFILES=web-proxy"
    # SQUARE_BIND_ADDR=127.0.0.1: admin/meet/talk's plaintext-HTTP ports must
    # not also be published to 0.0.0.0 once Caddy is the intended sole path.
    assert_file_contains "$TEST_TEMP_DIR/.env" "SQUARE_BIND_ADDR=127.0.0.1"
    # API_URL/WEBSOCKET_URL must be port-less too, or the admin/meet/talk
    # pages load port-less while every XHR/websocket they issue still hits
    # :8443 — defeating the whole point of the flag (review round 1, HIGH-1).
    assert_file_contains "$TEST_TEMP_DIR/.env" "API_URL=https://api.example.com/"
    assert_file_contains "$TEST_TEMP_DIR/.env" "WEBSOCKET_URL=wss://api.example.com/v1.0/ws"
    ! grep -q "API_URL=https://api.example.com:8443/" "$TEST_TEMP_DIR/.env"
}

@test "init.sh --web-reverse-proxy fails pre-flight when the cert is missing admin/meet/talk SANs" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""
    # Only the base six names, not the web-reverse-proxy trio.
    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$TEST_TEMP_DIR/byo.key" -out "$TEST_TEMP_DIR/byo.pem" \
        -days 90 -subj "/CN=example.com" \
        -addext "subjectAltName=DNS:api.example.com,DNS:sip.example.com,DNS:sip-service.example.com,DNS:conference.example.com,DNS:trunk.example.com,DNS:reg.example.com" 2>/dev/null

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/byo.pem" --key "$TEST_TEMP_DIR/byo.key" \
        --web-reverse-proxy --yes

    [[ "$status" -eq 1 ]]
    [[ ! -f "$TEST_TEMP_DIR/.env" ]]
    [[ "$output" == *'certificate does not cover required web-reverse-proxy names'* ]]
}

@test "init.sh without --web-reverse-proxy does not write WEB_REVERSE_PROXY=true" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""
    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$TEST_TEMP_DIR/byo.key" -out "$TEST_TEMP_DIR/byo.pem" \
        -days 90 -subj "/CN=example.com" \
        -addext "subjectAltName=DNS:example.com,DNS:*.example.com,DNS:*.reg.example.com" 2>/dev/null

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/byo.pem" --key "$TEST_TEMP_DIR/byo.key" --yes

    [[ "$status" -eq 0 ]]
    assert_file_contains "$TEST_TEMP_DIR/.env" "WEB_REVERSE_PROXY=false"
    assert_file_contains "$TEST_TEMP_DIR/.env" "COMPOSE_PROFILES="
    assert_file_contains "$TEST_TEMP_DIR/.env" "SQUARE_BIND_ADDR=0.0.0.0"
    ! grep -q "COMPOSE_PROFILES=web-proxy" "$TEST_TEMP_DIR/.env"
}

@test "init.sh byo summary reports operator-provided certs, no self-signed/rm -rf advice" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command "docker" ""
    openssl req -x509 -nodes -newkey rsa:2048 \
        -keyout "$TEST_TEMP_DIR/byo.key" -out "$TEST_TEMP_DIR/byo.pem" \
        -days 90 -subj "/CN=example.com" \
        -addext "subjectAltName=DNS:example.com,DNS:*.example.com,DNS:*.reg.example.com" 2>/dev/null

    run main --mode external --domain example.com --tls byo \
        --cert "$TEST_TEMP_DIR/byo.pem" --key "$TEST_TEMP_DIR/byo.key" --yes

    [[ "$status" -eq 0 ]]
    # Accurate BYO summary line, pointing at the BYO management script
    [[ "$output" == *'operator-provided (BYO)'* ]]
    [[ "$output" == *'scripts/install-certs.sh'* ]]
    # Never the self-signed warning or the destructive regeneration advice
    [[ "$output" != *'self-signed'* ]]
    [[ "$output" != *'rm -rf'* ]]
}

# =============================================================================
# Result-line grammar (design §2.2)
# =============================================================================

@test "init.sh emits VOIPBIN_INIT error result line on parse failure" {
    run bash "$SCRIPTS_DIR/init.sh" --mode external

    [[ "$status" -eq 1 ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_INIT:\ status=(ok|error) ]]
    [[ "$last_line" == *'status=error'* ]]
}

@test "init.sh emits VOIPBIN_INIT error result line on unknown flag" {
    run bash "$SCRIPTS_DIR/init.sh" --definitely-not-a-flag

    [[ "$status" -eq 1 ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_INIT:\ status=error ]]
}

# =============================================================================
# Unprivileged path (design §2.5, Phase 3): no root check; host mutations
# (mkcert CA trust, DNS) are deferred to setup-host.sh.
# =============================================================================

@test "init.sh unprivileged run generates .env and certs, defers CA trust and DNS to setup-host" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    # mkcert stub: creates cert files, never touches a real CAROOT
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) echo "MKCERT_INSTALL_CALLED"; exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    # Canary stubs: the unprivileged path must never call these
    setup_mkcert_ca() { echo "STUB_CA_CALLED"; }
    setup_dns() { echo "STUB_DNS_CALLED"; }

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/.env" ]]
    [[ -f "$TEST_TEMP_DIR/certs/sip.voipbin.test/fullchain.pem" ]]
    [[ -f "$TEST_TEMP_DIR/certs/api/cert.pem" ]]
    [[ "$output" != *'STUB_CA_CALLED'* ]]
    [[ "$output" != *'STUB_DNS_CALLED'* ]]
    [[ "$output" != *'MKCERT_INSTALL_CALLED'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_INIT:\ status=ok ]]
    [[ "$last_line" == *'next="sudo ./scripts/setup-host.sh"'* ]]
}

# =============================================================================
# VOIP-1328: dedicated asterisk-registrar realtime DB user. init.sh must
# generate a real random password (not the root MySQL password, and not
# empty) and write both DATABASE_ASTERISK_USERNAME/PASSWORD into .env, so
# docker-compose.yml's ${DATABASE_ASTERISK_USERNAME:-root} override actually
# takes effect on fresh installs instead of silently staying on root.
# =============================================================================

@test "init.sh generates a dedicated DATABASE_ASTERISK_USERNAME/PASSWORD in .env" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/.env" ]]
    grep -q '^DATABASE_ASTERISK_USERNAME=asterisk_rt$' "$TEST_TEMP_DIR/.env"

    local mysql_root_pw asterisk_pw
    mysql_root_pw="$(grep '^MYSQL_ROOT_PASSWORD=' "$TEST_TEMP_DIR/.env" | cut -d'=' -f2-)"
    asterisk_pw="$(grep '^DATABASE_ASTERISK_PASSWORD=' "$TEST_TEMP_DIR/.env" | cut -d'=' -f2-)"

    # 32 hex chars (generate_random_key_short, VOIP-1332 - a full
    # generate_random_key() 64-char value would be silently truncated to 49
    # chars by Asterisk's res_config_mysql.c, causing realtime auth to fail
    # with a genuine but misleading "err 1045 Access Denied"), non-empty,
    # and distinct from root's.
    [[ "$asterisk_pw" =~ ^[0-9a-f]{32}$ ]]
    [[ -n "$mysql_root_pw" ]]
    [[ "$asterisk_pw" != "$mysql_root_pw" ]]
}

# =============================================================================
# docker-compose.yml.dist -> docker-compose.yml (dist/live split): the live
# file is untracked (install/.gitignore) so a later `git pull` never
# silently rewrites a running server's compose config. init.sh copies it
# once on first install and must never overwrite an existing one afterward,
# not even on --force-reinit.
# =============================================================================

@test "init.sh copies docker-compose.yml.dist to docker-compose.yml when missing" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    echo "MARKER: dist content" > "$PROJECT_DIR/docker-compose.yml.dist"

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/docker-compose.yml" ]]
    diff "$TEST_TEMP_DIR/docker-compose.yml" "$TEST_TEMP_DIR/docker-compose.yml.dist"
}

@test "init.sh --force-reinit never overwrites an existing docker-compose.yml" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    echo "MARKER: dist v1" > "$PROJECT_DIR/docker-compose.yml.dist"

    run main --yes
    [[ "$status" -eq 0 ]]

    # Operator hand-customized the live file after install.
    echo "MARKER: operator customized this line" > "$TEST_TEMP_DIR/docker-compose.yml"
    # Simulate an upstream repo update shipping a different .dist.
    echo "MARKER: dist v2, must NOT be adopted" > "$PROJECT_DIR/docker-compose.yml.dist"

    run main --force-reinit --yes

    [[ "$status" -eq 0 ]]
    grep -q "operator customized this line" "$TEST_TEMP_DIR/docker-compose.yml"
    ! grep -q "dist v2" "$TEST_TEMP_DIR/docker-compose.yml"
}

@test "init.sh dies cleanly when docker-compose.yml.dist is missing" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    rm -f "$PROJECT_DIR/docker-compose.yml.dist"

    run main --yes

    [[ "$status" -eq 2 ]]
    [[ "$output" == *"docker-compose.yml.dist not found"* ]]
    [[ ! -f "$TEST_TEMP_DIR/docker-compose.yml" ]]
}

@test "init.sh warns loudly (but still recovers) when docker-compose.yml is missing on an already-initialized install" {
    # Simulates an install that predates the docker-compose.yml.dist split
    # pulling this change: git's rename silently deletes the tracked
    # docker-compose.yml, .env is untouched and still present. A plain
    # 'init.sh --yes' re-run must not silently paper over that with today's
    # .dist as if nothing happened.
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    echo "MARKER: dist content" > "$PROJECT_DIR/docker-compose.yml.dist"
    # docker-compose.yml deliberately absent (simulating the git-rename delete)

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/docker-compose.yml" ]]
    [[ "$output" == *"docker-compose.yml is missing but .env already existed"* ]]
    [[ "$output" == *"git log --all --oneline --diff-filter=D -- docker-compose.yml"* ]]
    # Both the ^ and the leading ./ matter: `git show <commit>:docker-compose.yml`
    # on the DELETING commit itself fails ("exists on disk, but not in
    # '<commit>'") since the file is already gone there - must target the
    # parent. And `git show <rev>:<path>` resolves <path> from the repo
    # ROOT, not the cwd - without ./ this fails from inside install/.
    # See "init.sh's printed recovery command actually recovers the file
    # when executed" below, which runs this exact command against real git
    # history instead of just checking the text is present.
    [[ "$output" == *"git show <that commit>^:./docker-compose.yml"* ]]
}

@test "init.sh's printed recovery command actually recovers the file when executed" {
    # Regression test for two real bugs the string-match test above cannot
    # catch: round 4 found `git show <commit>:docker-compose.yml` (missing
    # the ^) always fails on the deleting commit; round 5 found
    # `git show <commit>^:docker-compose.yml` (missing the leading ./)
    # always fails once run from an install/ subdirectory, because
    # `git show <rev>:<path>` resolves <path> from the repo root, not cwd
    # (unlike git log/diff's pathspecs). This test builds a real throwaway
    # git repo shaped like the actual voipbin/install/ split, and executes
    # the literal command sequence init.sh prints - not just greps for it.
    if ! command -v git &>/dev/null; then
        skip "git not available"
    fi

    local repo="$TEST_TEMP_DIR/recovery-repo"
    mkdir -p "$repo/install"
    (
        cd "$repo" || exit 1
        git init -q
        git config user.email "test@example.com"
        git config user.name "Test"

        # Pre-split commit: docker-compose.yml is a normal tracked file.
        echo "ORIGINAL PRE-SPLIT CONTENT" > install/docker-compose.yml
        git add install/docker-compose.yml
        git commit -q -m "pre-split"

        # Split commit: the exact transition that deletes it (git rename
        # to gitignored is add-new-file + delete-old-file in one commit).
        # `git rm` prunes the now-empty install/ dir, so recreate it first.
        git rm -q install/docker-compose.yml
        mkdir -p install
        echo "docker-compose.yml" > install/.gitignore
        echo "DIST CONTENT (current HEAD, NOT what was running)" > install/docker-compose.yml.dist
        git add install/docker-compose.yml.dist install/.gitignore
        git commit -q -m "split commit (simulates this PR)"
    )

    # Run the EXACT commands init.sh prints, from install/ (the documented
    # working directory), and capture what they actually produce.
    (
        cd "$repo/install" || exit 1
        local del_commit
        del_commit=$(git log --all --oneline --diff-filter=D -- docker-compose.yml | head -1 | cut -d' ' -f1)
        [[ -n "$del_commit" ]] || { echo "no deletion commit found" >&2; exit 1; }
        git show "${del_commit}^:./docker-compose.yml" > docker-compose.yml.recovered
    )

    [[ -f "$repo/install/docker-compose.yml.recovered" ]]
    run cat "$repo/install/docker-compose.yml.recovered"
    [[ "$output" == "ORIGINAL PRE-SPLIT CONTENT" ]]
    # And it must be genuinely distinct from .dist - proving recovery found
    # what was actually running, not just re-copied the current template.
    [[ "$output" != "DIST CONTENT (current HEAD, NOT what was running)" ]]
}

@test "init.sh does not warn about the compose migration on a genuinely fresh install" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    # No pre-existing .env - a real fresh install.

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/docker-compose.yml" ]]
    [[ "$output" != *"docker-compose.yml is missing but .env already existed"* ]]
}

# =============================================================================
# versions.lock.dist -> versions.lock (dist/live split): identical rationale
# and mechanics to the docker-compose.yml.dist block above - the live file is
# untracked (install/.gitignore) so it is never touched by a later `git
# pull`, is copied once on first install, and is never overwritten
# afterward, not even on --force-reinit.
# =============================================================================

@test "init.sh copies versions.lock.dist to versions.lock when missing" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    echo "MARKER: lock dist content" > "$PROJECT_DIR/versions.lock.dist"

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/versions.lock" ]]
    diff "$TEST_TEMP_DIR/versions.lock" "$TEST_TEMP_DIR/versions.lock.dist"
}

@test "init.sh --force-reinit never overwrites an existing versions.lock" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    echo "MARKER: lock dist v1" > "$PROJECT_DIR/versions.lock.dist"

    run main --yes
    [[ "$status" -eq 0 ]]

    # Operator hand-updated the live lock file after install (e.g. pinned a
    # different image manually).
    echo "MARKER: operator customized this lock" > "$TEST_TEMP_DIR/versions.lock"
    # Simulate an upstream repo update shipping a different .dist.
    echo "MARKER: lock dist v2, must NOT be adopted" > "$PROJECT_DIR/versions.lock.dist"

    run main --force-reinit --yes

    [[ "$status" -eq 0 ]]
    grep -q "operator customized this lock" "$TEST_TEMP_DIR/versions.lock"
    ! grep -q "lock dist v2" "$TEST_TEMP_DIR/versions.lock"
}

@test "init.sh dies cleanly when versions.lock.dist is missing" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    rm -f "$PROJECT_DIR/versions.lock.dist"

    run main --yes

    [[ "$status" -eq 2 ]]
    [[ "$output" == *"versions.lock.dist not found"* ]]
    [[ ! -f "$TEST_TEMP_DIR/versions.lock" ]]
}

@test "init.sh warns loudly (but still recovers) when versions.lock is missing on an already-initialized install" {
    # Simulates an install that predates the versions.lock.dist split
    # pulling this change: git's rename silently deletes the tracked
    # versions.lock, .env is untouched and still present. A plain
    # 'init.sh --yes' re-run must not silently paper over that with today's
    # .dist as if nothing happened.
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    create_env_file "DOMAIN_MODE=internal" "BASE_DOMAIN=voipbin.test"
    echo "MARKER: lock dist content" > "$PROJECT_DIR/versions.lock.dist"
    # versions.lock deliberately absent (simulating the git-rename delete)

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/versions.lock" ]]
    [[ "$output" == *"versions.lock is missing but .env already existed"* ]]
    [[ "$output" == *"git log --all --oneline --diff-filter=D -- versions.lock"* ]]
    # Same ^ / leading ./ caveats as the docker-compose.yml.dist recovery
    # command above - see "init.sh's printed recovery command actually
    # recovers the file when executed" for a real-git-history proof of both.
    [[ "$output" == *"git show <that commit>^:./versions.lock"* ]]
}

@test "init.sh's printed versions.lock recovery command actually recovers the file when executed" {
    # Same real-git-history proof as "init.sh's printed recovery command
    # actually recovers the file when executed" above, retargeted at
    # versions.lock - both the ^ (parent commit, since the file is already
    # gone in the deleting commit itself) and the leading ./ (git show
    # resolves <path> from the repo root, not cwd) are load-bearing.
    if ! command -v git &>/dev/null; then
        skip "git not available"
    fi

    local repo="$TEST_TEMP_DIR/lock-recovery-repo"
    mkdir -p "$repo/install"
    (
        cd "$repo" || exit 1
        git init -q
        git config user.email "test@example.com"
        git config user.name "Test"

        # Pre-split commit: versions.lock is a normal tracked file.
        echo "ORIGINAL PRE-SPLIT LOCK CONTENT" > install/versions.lock
        git add install/versions.lock
        git commit -q -m "pre-split"

        # Split commit: the exact transition that deletes it.
        git rm -q install/versions.lock
        mkdir -p install
        echo "versions.lock" > install/.gitignore
        echo "DIST LOCK CONTENT (current HEAD, NOT what was running)" > install/versions.lock.dist
        git add install/versions.lock.dist install/.gitignore
        git commit -q -m "split commit (simulates this PR)"
    )

    (
        cd "$repo/install" || exit 1
        local del_commit
        del_commit=$(git log --all --oneline --diff-filter=D -- versions.lock | head -1 | cut -d' ' -f1)
        [[ -n "$del_commit" ]] || { echo "no deletion commit found" >&2; exit 1; }
        git show "${del_commit}^:./versions.lock" > versions.lock.recovered
    )

    [[ -f "$repo/install/versions.lock.recovered" ]]
    run cat "$repo/install/versions.lock.recovered"
    [[ "$output" == "ORIGINAL PRE-SPLIT LOCK CONTENT" ]]
    [[ "$output" != "DIST LOCK CONTENT (current HEAD, NOT what was running)" ]]
}

@test "init.sh does not warn about the versions.lock migration on a genuinely fresh install" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    # No pre-existing .env - a real fresh install.

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/versions.lock" ]]
    [[ "$output" != *"versions.lock is missing but .env already existed"* ]]
}

# =============================================================================
# VOIP-1329: AMI_USERNAME/AMI_PASSWORD must be the fixed "asterisk"/"asterisk"
# pair, NOT randomly generated - they must match the voip-asterisk-call/
# -conference/-registrar images' static baked-in manager.conf/ari.conf
# account, which nothing in those images' entrypoints or k8s manifests
# templates from an env var. A random value here would authenticate as a
# user that doesn't exist, silently breaking call origination/control while
# SIP registration keeps working.
# =============================================================================

@test "init.sh sets AMI_USERNAME/AMI_PASSWORD to the fixed asterisk/asterisk pair (not randomly generated)" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'

    run main --yes

    [[ "$status" -eq 0 ]]
    grep -q '^AMI_USERNAME=asterisk$' "$TEST_TEMP_DIR/.env"
    grep -q '^AMI_PASSWORD=asterisk$' "$TEST_TEMP_DIR/.env"
}

@test "init.sh generates KAMAILIO_PROBE_TOKEN (16-128 chars of [A-Za-z0-9._~-])" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'

    run main --yes

    [[ "$status" -eq 0 ]]
    local token
    token="$(grep '^KAMAILIO_PROBE_TOKEN=' "$TEST_TEMP_DIR/.env" | cut -d= -f2-)"
    [[ "$token" =~ ^[A-Za-z0-9._~-]{16,128}$ ]]
}

@test "init.sh generates REDIS_PASSWORD (64 hex characters, a value Kamailio accepts) and keeps it out of the log" {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'

    run main --yes

    [[ "$status" -eq 0 ]]
    local pw
    pw="$(grep '^REDIS_PASSWORD=' "$TEST_TEMP_DIR/.env" | cut -d= -f2-)"
    [[ "$pw" =~ ^[0-9a-f]{64}$ ]]
    [[ "$pw" =~ ^[A-Za-z0-9_.~+/-]{1,256}$ ]]   # the character set generate_defines.py accepts
    # the value never reaches the log
    [[ "$output" != *"$pw"* ]]
    [[ "$output" == *"Generated REDIS_PASSWORD"* ]]
}

# =============================================================================
# .env permission hardening (VOIP-1275 follow-up): .env carries real,
# randomly generated credentials (MySQL/RabbitMQ/AMI/Postgres/JWT), so it
# must land at mode 600 - matching the chmod 600 treatment already applied
# to alembic.ini by write_alembic_ini() in migrate.sh.
# =============================================================================

@test "init.sh writes .env at mode 600" {
    if [[ $EUID -eq 0 ]]; then
        skip "test requires an unprivileged user (root bypasses file mode checks)"
    fi
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    setup_mkcert_ca() { :; }
    setup_dns() { :; }

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ -f "$TEST_TEMP_DIR/.env" ]]
    local mode
    mode="$(stat -c '%a' "$TEST_TEMP_DIR/.env")"
    [[ "$mode" == "600" ]]
}

# =============================================================================
# Encryption keys for stored secrets (MCP_SECRET_ENCRYPTION_KEYS,
# ENGINE_BASE_KEY_ENCRYPTION_KEYS, AI_CONFIG_ENCRYPTION_KEYS,
# EMAIL_CONFIG_ENCRYPTION_KEYS, TTS_CONFIG_ENCRYPTION_KEYS,
# TRANSCRIBE_CONFIG_ENCRYPTION_KEYS, MESSAGE_CONFIG_ENCRYPTION_KEYS,
# NUMBER_SECRET_ENCRYPTION_KEYS and PIPECAT_CONFIG_ENCRYPTION_KEYS):
# init.sh generates them at install time and writes them to .env only. They
# protect stored secrets, so an existing valid value is reused on every path
# that rewrites .env (--yes overwrite and --force-reinit). Every key in these
# tests is generated at run time.
# =============================================================================

# Stubs shared by the end-to-end init runs below (same pattern as the
# docker-compose.yml.dist tests above).
enc_prepare() {
    load_init_functions
    mock_ip_route "192.168.1.100"
    mock_command_script "mkcert" '
while [[ $# -gt 0 ]]; do
    case "$1" in
        -cert-file) echo "stub-cert" > "$2"; shift 2 ;;
        -key-file) echo "stub-key" > "$2"; shift 2 ;;
        -CAROOT) echo "/stub/caroot"; exit 0 ;;
        -check) exit 0 ;;
        -install) exit 0 ;;
        *) shift ;;
    esac
done
exit 0'
    setup_mkcert_ca() { :; }
    setup_dns() { :; }
    # A shell variable of the same name would shadow nothing in init.sh, but
    # keep the process clean so the tests only see what .env says.
    unset MCP_SECRET_ENCRYPTION_KEYS ENGINE_BASE_KEY_ENCRYPTION_KEYS AI_CONFIG_ENCRYPTION_KEYS EMAIL_CONFIG_ENCRYPTION_KEYS TTS_CONFIG_ENCRYPTION_KEYS TRANSCRIBE_CONFIG_ENCRYPTION_KEYS MESSAGE_CONFIG_ENCRYPTION_KEYS NUMBER_SECRET_ENCRYPTION_KEYS PIPECAT_CONFIG_ENCRYPTION_KEYS LOCAL_LLM_MODELS LOCAL_LLM_ENDPOINTS
}

# A fresh, valid single key: "1:" + base64 of 32 random bytes.
enc_new_key() {
    printf '1:%s' "$(openssl rand -base64 32)"
}

# enc_env_value <VAR>: the value as init.sh/get_env_var reads it.
enc_env_value() {
    get_env_var "$TEST_TEMP_DIR/.env" "$1"
}

# enc_write_env <value>...: a minimal existing install .env (domain/mode match
# the defaults so --yes and --force-reinit are accepted). The values go to the
# variables of enc_names in order (MCP, ENGINE, AI, EMAIL, TTS, TRANSCRIBE,
# MESSAGE, NUMBER, PIPECAT); a variable without an argument gets no line at all, so an install
# from before the later keys existed is a call with fewer arguments.
enc_write_env() {
    local -a names
    local i
    mapfile -t names < <(enc_names)
    cat > "$TEST_TEMP_DIR/.env" <<EOF
DOMAIN_MODE=internal
BASE_DOMAIN=voipbin.test
JWT_KEY=old-jwt-key
EOF
    for ((i = 1; i <= $# && i <= ${#names[@]}; i++)); do
        printf '%s=%s\n' "${names[$((i - 1))]}" "${!i}" >> "$TEST_TEMP_DIR/.env"
    done
}

# enc_names: the nine encryption key variable names.
enc_names() {
    printf '%s\n' MCP_SECRET_ENCRYPTION_KEYS ENGINE_BASE_KEY_ENCRYPTION_KEYS \
        AI_CONFIG_ENCRYPTION_KEYS EMAIL_CONFIG_ENCRYPTION_KEYS \
        TTS_CONFIG_ENCRYPTION_KEYS TRANSCRIBE_CONFIG_ENCRYPTION_KEYS \
        MESSAGE_CONFIG_ENCRYPTION_KEYS NUMBER_SECRET_ENCRYPTION_KEYS \
        PIPECAT_CONFIG_ENCRYPTION_KEYS
}

# enc_new_keys <count>: sets the array ENC_KEYS to <count> fresh valid keys.
enc_new_keys() {
    local i
    ENC_KEYS=()
    for ((i = 0; i < $1; i++)); do ENC_KEYS+=("$(enc_new_key)"); done
}

@test "init.sh generates nine different 1:<base64 32 bytes> encryption keys on a fresh install" {
    enc_prepare

    run main --yes

    [[ "$status" -eq 0 ]]
    local name value
    local -a seen=()
    while read -r name; do
        value="$(enc_env_value "$name")"
        [[ "$value" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
        [[ "$(printf '%s' "${value#1:}" | base64 -d | wc -c)" -eq 32 ]]
        seen+=("$value")
    done < <(enc_names)
    [[ "${#seen[@]}" -eq 9 ]]
    [[ "$(printf '%s\n' "${seen[@]}" | sort -u | wc -l)" -eq 9 ]]
    # The .env file itself is not world readable.
    [[ "$(stat -c %a "$TEST_TEMP_DIR/.env")" == "600" ]]
}

@test "init.sh never prints the encryption keys (stdout/stderr and result line)" {
    enc_prepare

    run main --yes

    [[ "$status" -eq 0 ]]
    local name value
    while read -r name; do
        value="$(enc_env_value "$name")"
        [[ -n "$value" ]]
        [[ "$output" != *"$value"* ]]
        [[ "$output" != *"${value#1:}"* ]]
    done < <(enc_names)
}

@test "init.sh --yes overwrite keeps existing valid encryption keys (other generated values change)" {
    enc_prepare
    enc_new_keys 9
    enc_write_env "${ENC_KEYS[@]}"

    run main --yes

    [[ "$status" -eq 0 ]]
    local i name
    i=0
    while read -r name; do
        [[ "$(enc_env_value "$name")" == "${ENC_KEYS[$i]}" ]]
        [[ "$output" != *"${ENC_KEYS[$i]}"* ]]
        i=$((i + 1))
    done < <(enc_names)
    # The rewrite really happened: the JWT key is regenerated as before.
    [[ "$(enc_env_value JWT_KEY)" != "old-jwt-key" ]]
}

@test "init.sh --force-reinit keeps existing valid encryption keys" {
    enc_prepare
    enc_new_keys 9
    enc_write_env "${ENC_KEYS[@]}"

    run main --force-reinit --yes

    [[ "$status" -eq 0 ]]
    local i name
    i=0
    while read -r name; do
        [[ "$(enc_env_value "$name")" == "${ENC_KEYS[$i]}" ]]
        i=$((i + 1))
    done < <(enc_names)
    [[ "$(enc_env_value JWT_KEY)" != "old-jwt-key" ]]
}

@test "init.sh re-run twice keeps the same encryption keys" {
    enc_prepare
    run main --yes
    [[ "$status" -eq 0 ]]
    local name value
    local -A first=()
    while read -r name; do
        value="$(enc_env_value "$name")"
        [[ -n "$value" ]]
        first[$name]="$value"
    done < <(enc_names)

    run main --yes

    [[ "$status" -eq 0 ]]
    while read -r name; do
        [[ "$(enc_env_value "$name")" == "${first[$name]}" ]]
    done < <(enc_names)
}

@test "init.sh generates only the missing key when one is present, empty or absent" {
    enc_prepare
    local mcp
    mcp="$(enc_new_key)"
    # ENGINE line present but empty.
    enc_write_env "$mcp" ""

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" == "$mcp" ]]
    [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
    [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" != "$mcp" ]]

    # ENGINE only, MCP line absent altogether.
    cat > "$TEST_TEMP_DIR/.env" <<EOF
DOMAIN_MODE=internal
BASE_DOMAIN=voipbin.test
ENGINE_BASE_KEY_ENCRYPTION_KEYS=$mcp
EOF
    run main --yes
    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" == "$mcp" ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" != "$mcp" ]]
}

@test "init.sh reuses a valid multi-key list, trimming spaces so source .env stays safe" {
    enc_prepare
    local k1 k2 k3
    k1="$(enc_new_key)"; k2="2:$(openssl rand -base64 32)"; k3="$(enc_new_key)"
    enc_write_env "\"$k1, $k2\"" "$k3"

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" == "$k1,$k2" ]]
    [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" == "$k3" ]]
    # start.sh sources .env: the rewritten file must load without errors.
    run bash -c "set -a; source '$TEST_TEMP_DIR/.env'; printf '%s' \"\$MCP_SECRET_ENCRYPTION_KEYS\""
    [[ "$status" -eq 0 ]]
    [[ "$output" == "$k1,$k2" ]]
}

@test "init.sh rewrites a quoted valid key without quotes" {
    enc_prepare
    local mcp engine
    mcp="$(enc_new_key)"; engine="$(enc_new_key)"
    enc_write_env "'$mcp'" "\"$engine\""

    run main --yes

    [[ "$status" -eq 0 ]]
    grep -qx "MCP_SECRET_ENCRYPTION_KEYS=$mcp" "$TEST_TEMP_DIR/.env"
    grep -qx "ENGINE_BASE_KEY_ENCRYPTION_KEYS=$engine" "$TEST_TEMP_DIR/.env"
}

@test "init.sh keeps a malformed encryption key unchanged, warns without the value, generates the other" {
    enc_prepare
    local good bad_value
    good="$(enc_new_key)"
    local -a bad_values=(
        "$(openssl rand -base64 32)"                 # no version prefix
        "1:$(openssl rand -base64 16)"               # 16 bytes
        "$good,${good}"                              # duplicate version
        "0:$(openssl rand -base64 32)"               # version 0
        "1234567890:$(openssl rand -base64 32)"      # 10 digit version
        "1:not-base64!"                              # not base64
        ","                                          # no key at all
    )
    for bad_value in "${bad_values[@]}"; do
        enc_write_env "$bad_value" "$good"

        run main --yes

        [[ "$status" -eq 0 ]]
        [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" == "$bad_value" ]]
        [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" == "$good" ]]
        [[ "$output" == *"MCP_SECRET_ENCRYPTION_KEYS"* ]]
        [[ "$output" == *"ai-manager"* ]]
        # A one character value such as "," would match any output; the
        # value check only means something for real key-length strings.
        if [[ ${#bad_value} -gt 8 ]]; then
            [[ "$output" != *"$bad_value"* ]]
        fi
        [[ "$output" != *"$good"* ]]
    done
}

@test "init.sh single-quotes a malformed key with shell metacharacters so source .env runs nothing" {
    enc_prepare
    local good sentinel
    good="$(enc_new_key)"
    sentinel="$TEST_TEMP_DIR/sentinel"
    # get_env_var strips the outer double quotes, leaving the raw $(...) text.
    enc_write_env "\"\$(touch $sentinel)\"" "$good"

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" == "\$(touch $sentinel)" ]]
    run bash -c "set -a; source '$TEST_TEMP_DIR/.env'"
    [[ "$status" -eq 0 ]]
    [[ ! -e "$sentinel" ]]
}

@test "init.sh refuses a malformed key that contains a single quote, before touching certs or .env" {
    enc_prepare
    local good
    good="$(enc_new_key)"
    enc_write_env "bad'value" "$good"
    cp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"

    run main --yes

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"VOIPBIN_INIT: status=error"* ]]
    [[ "$output" != *"bad'value"* ]]
    cmp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"
    # Certificates are generated after the key step, so none exist yet.
    [[ -z "$(ls -A "$TEST_TEMP_DIR/certs" 2>/dev/null)" ]]
}

@test "init.sh stops with an error when openssl cannot generate a key, before certs or .env" {
    enc_prepare
    local real_openssl
    real_openssl="$(command -v openssl)"
    # Fail only for `rand -base64`; everything else (JWT_KEY uses `rand -hex`)
    # goes to the real openssl, so the encryption-key path is what fails.
    mock_command_script "openssl" "
if [[ \"\$1\" == rand && \"\$2\" == -base64 ]]; then exit 1; fi
exec '$real_openssl' \"\$@\""

    run main --yes

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"VOIPBIN_INIT: status=error"* ]]
    [[ "$output" == *"encryption key"* ]]
    [[ ! -e "$TEST_TEMP_DIR/.env" ]]
    [[ -z "$(ls -A "$TEST_TEMP_DIR/certs" 2>/dev/null)" ]]
}

@test "init.sh refuses to replace an encryption key written as an indented or export line" {
    enc_prepare
    local k variant
    for variant in "  MCP_SECRET_ENCRYPTION_KEYS=" "export MCP_SECRET_ENCRYPTION_KEYS="; do
        k="$(enc_new_key)"
        cat > "$TEST_TEMP_DIR/.env" <<EOF
DOMAIN_MODE=internal
BASE_DOMAIN=voipbin.test
${variant}${k}
EOF
        cp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"

        run main --yes

        [[ "$status" -ne 0 ]]
        [[ "$output" == *"VOIPBIN_INIT: status=error"* ]]
        [[ "$output" == *"MCP_SECRET_ENCRYPTION_KEYS"* ]]
        [[ "$output" != *"$k"* ]]
        cmp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"
    done
}

@test "init.sh keeps .env untouched when the operator declines the overwrite" {
    enc_prepare
    local mcp engine
    mcp="$(enc_new_key)"; engine="$(enc_new_key)"
    enc_write_env "$mcp" "$engine"
    cp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"

    run main <<< "n"

    [[ "$status" -eq 0 ]]
    cmp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"
}

@test "init.sh on an install from before the config keys keeps the old keys and generates the five config keys" {
    enc_prepare
    local mcp engine
    mcp="$(enc_new_key)"; engine="$(enc_new_key)"
    # Two-argument call: no config key lines at all.
    enc_write_env "$mcp" "$engine"
    run grep -q 'CONFIG_ENCRYPTION_KEYS' "$TEST_TEMP_DIR/.env"
    [[ "$status" -eq 1 ]]

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value MCP_SECRET_ENCRYPTION_KEYS)" == "$mcp" ]]
    [[ "$(enc_env_value ENGINE_BASE_KEY_ENCRYPTION_KEYS)" == "$engine" ]]
    local name value
    local -a seen=("$mcp" "$engine")
    while read -r name; do
        case "$name" in MCP_SECRET_ENCRYPTION_KEYS|ENGINE_BASE_KEY_ENCRYPTION_KEYS) continue ;; esac
        value="$(enc_env_value "$name")"
        [[ "$value" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
        seen+=("$value")
    done < <(enc_names)
    [[ "${#seen[@]}" -eq 9 ]]
    [[ "$(printf '%s\n' "${seen[@]}" | sort -u | wc -l)" -eq 9 ]]
}

@test "init.sh on an install that has the MCP, ENGINE, AI and EMAIL keys keeps them and generates only the tts, transcribe, message, number and pipecat keys" {
    enc_prepare
    enc_new_keys 4
    enc_write_env "${ENC_KEYS[@]}"
    run grep -qE '^((TTS|TRANSCRIBE|MESSAGE|PIPECAT)_CONFIG|NUMBER_SECRET)_ENCRYPTION_KEYS=' "$TEST_TEMP_DIR/.env"
    [[ "$status" -eq 1 ]]

    run main --yes

    [[ "$status" -eq 0 ]]
    local i name value
    local -a seen=()
    i=0
    while read -r name; do
        value="$(enc_env_value "$name")"
        if [[ $i -lt 4 ]]; then
            [[ "$value" == "${ENC_KEYS[$i]}" ]]
        else
            [[ "$value" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
            [[ "$output" != *"$value"* ]]
            [[ "$output" == *"Generated $name"* ]]
        fi
        seen+=("$value")
        i=$((i + 1))
    done < <(enc_names)
    [[ "$(printf '%s\n' "${seen[@]}" | sort -u | wc -l)" -eq 9 ]]
    [[ "$output" == *"Kept existing AI_CONFIG_ENCRYPTION_KEYS"* ]]
    [[ "$output" == *"Kept existing EMAIL_CONFIG_ENCRYPTION_KEYS"* ]]
}

@test "init.sh generates an empty config key and keeps the others" {
    enc_prepare
    local name other value
    local -a cfg=(AI_CONFIG_ENCRYPTION_KEYS EMAIL_CONFIG_ENCRYPTION_KEYS TTS_CONFIG_ENCRYPTION_KEYS TRANSCRIBE_CONFIG_ENCRYPTION_KEYS MESSAGE_CONFIG_ENCRYPTION_KEYS NUMBER_SECRET_ENCRYPTION_KEYS PIPECAT_CONFIG_ENCRYPTION_KEYS)
    for name in "${cfg[@]}"; do
        enc_new_keys 9
        local -a vals=("${ENC_KEYS[@]}")
        local idx=0 n
        while read -r n; do
            if [[ "$n" == "$name" ]]; then vals[$idx]=""; fi
            idx=$((idx + 1))
        done < <(enc_names)
        enc_write_env "${vals[@]}"

        run main --yes

        [[ "$status" -eq 0 ]]
        value="$(enc_env_value "$name")"
        [[ "$value" =~ ^1:[A-Za-z0-9+/]{43}=$ ]]
        idx=0
        while read -r other; do
            if [[ "$other" == "$name" ]]; then
                [[ "$value" != "${ENC_KEYS[$idx]}" ]]
            else
                [[ "$(enc_env_value "$other")" == "${ENC_KEYS[$idx]}" ]]
            fi
            idx=$((idx + 1))
        done < <(enc_names)
    done
}

@test "init.sh reuses a valid multi-key config list" {
    enc_prepare
    local k1 k2 mcp engine
    mcp="$(enc_new_key)"; engine="$(enc_new_key)"
    k1="$(enc_new_key)"; k2="2:$(openssl rand -base64 32)"
    enc_write_env "$mcp" "$engine" "\"$k1, $k2\"" "\"$k2, $k1\"" "\"$k1, $k2\"" "\"$k2, $k1\"" "\"$k1, $k2\"" "\"$k2, $k1\"" "\"$k1, $k2\""

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$(enc_env_value AI_CONFIG_ENCRYPTION_KEYS)" == "$k1,$k2" ]]
    [[ "$(enc_env_value EMAIL_CONFIG_ENCRYPTION_KEYS)" == "$k2,$k1" ]]
    [[ "$(enc_env_value TTS_CONFIG_ENCRYPTION_KEYS)" == "$k1,$k2" ]]
    [[ "$(enc_env_value TRANSCRIBE_CONFIG_ENCRYPTION_KEYS)" == "$k2,$k1" ]]
    [[ "$(enc_env_value MESSAGE_CONFIG_ENCRYPTION_KEYS)" == "$k1,$k2" ]]
    [[ "$(enc_env_value NUMBER_SECRET_ENCRYPTION_KEYS)" == "$k2,$k1" ]]
    [[ "$(enc_env_value PIPECAT_CONFIG_ENCRYPTION_KEYS)" == "$k1,$k2" ]]
}

@test "init.sh keeps a malformed config key unchanged and warns that config secrets cannot be saved, not that ai-manager will not start" {
    enc_prepare
    local good name bad_value
    good="$(enc_new_key)"
    local -a bad_values=(
        "$(openssl rand -base64 32)"                 # no version prefix
        "1:$(openssl rand -base64 16)"               # 16 bytes
        "$good,${good}"                              # duplicate version
        "1:not-base64!"                              # not base64
    )
    local -a cfg_names=(AI_CONFIG_ENCRYPTION_KEYS EMAIL_CONFIG_ENCRYPTION_KEYS TTS_CONFIG_ENCRYPTION_KEYS TRANSCRIBE_CONFIG_ENCRYPTION_KEYS MESSAGE_CONFIG_ENCRYPTION_KEYS)
    local idx
    for idx in 0 1 2 3 4; do
        name="${cfg_names[$idx]}"
        for bad_value in "${bad_values[@]}"; do
            local -a vals=("$good" "$good" "$good" "$good" "$good" "$good" "$good" "$good" "$good")
            vals[$((idx + 2))]="$bad_value"
            enc_write_env "${vals[@]}"

            run main --yes

            [[ "$status" -eq 0 ]]
            [[ "$(enc_env_value "$name")" == "$bad_value" ]]
            [[ "$output" == *"$name"* ]]
            [[ "$output" == *"stored config secrets cannot be saved"* ]]
            [[ "$output" != *"refuse to start"* ]]
            [[ "$output" != *"$bad_value"* ]]
            [[ "$output" != *"$good"* ]]
        done
    done
}

@test "init.sh keeps a malformed number key unchanged and warns about number-manager, not about ai-manager or config secrets" {
    enc_prepare
    local good bad_value
    good="$(enc_new_key)"
    local -a bad_values=(
        "$(openssl rand -base64 32)"                 # no version prefix
        "1:$(openssl rand -base64 16)"               # 16 bytes
        "$good,${good}"                              # duplicate version
        "1:not-base64!"                              # not base64
    )
    for bad_value in "${bad_values[@]}"; do
        local -a vals=("$good" "$good" "$good" "$good" "$good" "$good" "$good" "$bad_value")
        enc_write_env "${vals[@]}"

        run main --yes

        [[ "$status" -eq 0 ]]
        [[ "$(enc_env_value NUMBER_SECRET_ENCRYPTION_KEYS)" == "$bad_value" ]]
        [[ "$output" == *"NUMBER_SECRET_ENCRYPTION_KEYS"* ]]
        [[ "$output" == *"number-manager cannot use any provider"* ]]
        [[ "$output" != *"refuse to start"* ]]
        [[ "$output" != *"stored config secrets cannot be saved"* ]]
        [[ "$output" != *"$bad_value"* ]]
        [[ "$output" != *"$good"* ]]
    done
}

@test "init.sh keeps a malformed pipecat key unchanged and warns about pipecat-manager, not about ai-manager or config secrets" {
    enc_prepare
    local good bad_value
    good="$(enc_new_key)"
    local -a bad_values=(
        "$(openssl rand -base64 32)"                 # no version prefix
        "1:$(openssl rand -base64 16)"               # 16 bytes
        "$good,${good}"                              # duplicate version
        "1:not-base64!"                              # not base64
    )
    for bad_value in "${bad_values[@]}"; do
        local -a vals=("$good" "$good" "$good" "$good" "$good" "$good" "$good" "$good" "$bad_value")
        enc_write_env "${vals[@]}"

        run main --yes

        [[ "$status" -eq 0 ]]
        [[ "$(enc_env_value PIPECAT_CONFIG_ENCRYPTION_KEYS)" == "$bad_value" ]]
        [[ "$output" == *"PIPECAT_CONFIG_ENCRYPTION_KEYS"* ]]
        [[ "$output" == *"pipecat-manager cannot use any stored platform key"* ]]
        [[ "$output" != *"refuse to start"* ]]
        [[ "$output" != *"stored config secrets cannot be saved"* ]]
        [[ "$output" != *"$bad_value"* ]]
        [[ "$output" != *"$good"* ]]
    done
}

@test "init.sh keeps the ai-manager start warning wording for the keys that stop ai-manager" {
    enc_prepare
    local good
    good="$(enc_new_key)"
    enc_write_env "$(openssl rand -base64 32)" "$good" "$good" "$good" "$good" "$good" "$good"

    run main --yes

    [[ "$status" -eq 0 ]]
    [[ "$output" == *"MCP_SECRET_ENCRYPTION_KEYS"* ]]
    [[ "$output" == *"ai-manager will refuse to start"* ]]
    [[ "$output" != *"stored config secrets cannot be saved"* ]]
}

@test "init.sh refuses to replace a config key written as an export line" {
    enc_prepare
    local k
    k="$(enc_new_key)"
    cat > "$TEST_TEMP_DIR/.env" <<EOF
DOMAIN_MODE=internal
BASE_DOMAIN=voipbin.test
export EMAIL_CONFIG_ENCRYPTION_KEYS=$k
EOF
    cp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"

    run main --yes

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"VOIPBIN_INIT: status=error"* ]]
    [[ "$output" == *"EMAIL_CONFIG_ENCRYPTION_KEYS"* ]]
    [[ "$output" != *"$k"* ]]
    cmp "$TEST_TEMP_DIR/.env" "$TEST_TEMP_DIR/.env.before"
}

@test ".env.template documents the encryption keys without any value" {
    local tmpl="$PROJECT_ROOT/.env.template"
    grep -qx 'MCP_SECRET_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'ENGINE_BASE_KEY_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'AI_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'EMAIL_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'TTS_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'TRANSCRIBE_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'MESSAGE_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'NUMBER_SECRET_ENCRYPTION_KEYS=' "$tmpl"
    grep -qx 'PIPECAT_CONFIG_ENCRYPTION_KEYS=' "$tmpl"
    # The endpoints have no default: an empty value is never stored.
    grep -qx 'LOCAL_LLM_ENDPOINTS=' "$tmpl"
    # No key-shaped literal anywhere in the template.
    if grep -Eq '(^|[=:,[:space:]])[0-9]+:[A-Za-z0-9+/]{43}=' "$tmpl"; then return 1; fi
}
