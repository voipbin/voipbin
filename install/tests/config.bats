#!/usr/bin/env bats
# Configuration validation tests
# Validates docker-compose.yml.dist, .env.template, and generated configs.
#
# These tests run against a bare repo checkout (no init.sh run), so they
# target docker-compose.yml.dist — the committed file — not the live,
# untracked docker-compose.yml that only exists after init.sh runs. See
# init.bats for tests covering the .dist -> live copy behavior itself.

load 'test_helper'

setup() {
    setup_test_env
}

teardown() {
    teardown_test_env
}

# =============================================================================
# docker-compose.yml.dist - YAML Syntax Validation
# =============================================================================

@test "docker-compose.yml.dist exists" {
    [[ -f "$PROJECT_ROOT/docker-compose.yml.dist" ]]
}

@test "docker-compose.yml.dist is valid YAML" {
    # Use Python's yaml parser (more portable than requiring Docker)
    # Falls back to docker compose if python3/pyyaml not available
    if command -v python3 &>/dev/null && python3 -c "import yaml" 2>/dev/null; then
        run python3 -c "import yaml; yaml.safe_load(open('$PROJECT_ROOT/docker-compose.yml.dist'))"
    elif command -v docker &>/dev/null; then
        run docker compose -f "$PROJECT_ROOT/docker-compose.yml.dist" config --quiet 2>&1
    else
        skip "Neither python3+pyyaml nor docker available for YAML validation"
    fi

    if [[ "$status" -ne 0 ]]; then
        echo "YAML validation failed:" >&2
        echo "$output" >&2
    fi
    [[ "$status" -eq 0 ]]
}

# =============================================================================
# docker-compose.yml.dist - Required Services
# =============================================================================

@test "docker-compose.yml.dist defines db service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  db:"
}

@test "docker-compose.yml.dist defines redis service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  redis:"
}

@test "docker-compose.yml.dist defines rabbitmq service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  rabbitmq:"
}

@test "docker-compose.yml.dist defines coredns service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  coredns:"
}

@test "docker-compose.yml.dist defines kamailio service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  kamailio:"
}

@test "docker-compose.yml.dist defines kamailio-proxy and shares one probe token with kamailio" {
    f="$PROJECT_ROOT/docker-compose.yml.dist"
    assert_file_contains "$f" "  kamailio-proxy:"
    assert_file_contains "$f" 'KAMAILIO_PROBE_TOKEN=${KAMAILIO_PROBE_TOKEN}'
    assert_file_contains "$f" 'PROVIDER_PROBE_TOKEN=${KAMAILIO_PROBE_TOKEN}'
    assert_file_contains "$f" 'KAMAILIO_PROBE_URL=${KAMAILIO_PROBE_URL:-http://10.100.0.200:5060}'
}

@test "versions.lock.dist and docker-compose.yml.dist pin the same kamailio-proxy image" {
    lock="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['images']['voipbin/voip-kamailio-proxy'])" "$PROJECT_ROOT/versions.lock.dist")"
    [[ "$lock" =~ ^sha256:[0-9a-f]{64}$ ]]
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "image: voipbin/voip-kamailio-proxy@$lock"
}

@test "versions.lock.dist and docker-compose.yml.dist pin the same bin-rag-manager image" {
    lock="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['images']['voipbin/bin-rag-manager'])" "$PROJECT_ROOT/versions.lock.dist")"
    [[ "$lock" == sha256:* ]]
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "image: voipbin/bin-rag-manager@$lock"
}

@test "rag-manager gets no GCP_REGION" {
    run compose_service_block rag-manager
    [ "$status" -eq 0 ]
    echo "$output" | grep -q -- '- GCP_PROJECT_ID=' || return 1
    if echo "$output" | grep -q 'GCP_REGION'; then return 1; fi
}

@test "docker-compose.yml.dist defines api-manager service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  api-manager:"
}

@test "docker-compose.yml.dist defines square-admin service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  square-admin:"
}

@test "docker-compose.yml.dist defines square-meet service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  square-meet:"
}

@test "docker-compose.yml.dist defines square-talk service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  square-talk:"
}

# =============================================================================
# docker-compose.yml.dist - web-proxy (Caddy reverse proxy, VOIP-1325)
# =============================================================================

@test "docker-compose.yml.dist defines web-proxy service" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  web-proxy:"
}

@test "docker-compose.yml.dist gates web-proxy behind the web-proxy compose profile" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" 'profiles: ["web-proxy"]'
}

@test "docker-compose.yml.dist publishes web-proxy on HOST_EXTERNAL_IP's 80 and 443, not a 0.0.0.0 wildcard" {
    # Kamailio binds host ports 80/443 on its own dedicated
    # KAMAILIO_EXTERNAL_IP (network_mode: host, e.g. for WSS) — a wildcard
    # 0.0.0.0 publish for Caddy collides with that at the kernel bind layer
    # even though the IPs differ (confirmed live on production: "address
    # already in use" starting web-proxy). HOST_EXTERNAL_IP is also the
    # address every admin/meet/talk/api DNS record targets.
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" '"${HOST_EXTERNAL_IP:-0.0.0.0}:80:80"'
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" '"${HOST_EXTERNAL_IP:-0.0.0.0}:443:443"'
}

@test "docker-compose.yml.dist mounts the generated Caddyfile and certs into web-proxy" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "./config/caddy/Caddyfile:/etc/caddy/Caddyfile:ro"
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "./certs:/certs:ro"
}

@test "docker-compose.yml.dist has a healthcheck for web-proxy" {
    local block
    block=$(sed -n '/^  web-proxy:/,/^  [a-z]/p' "$PROJECT_ROOT/docker-compose.yml.dist")
    [[ "$block" == *"healthcheck:"* ]]
}

@test "docker-compose.yml.dist web-proxy depends on api-manager and the three square-* frontends" {
    local block
    block=$(sed -n '/^  web-proxy:/,/^  [a-z]/p' "$PROJECT_ROOT/docker-compose.yml.dist")
    [[ "$block" == *"- api-manager"* ]]
    [[ "$block" == *"- square-admin"* ]]
    [[ "$block" == *"- square-meet"* ]]
    [[ "$block" == *"- square-talk"* ]]
}

# =============================================================================
# docker-compose.yml.dist - Web Service Port Mappings
# =============================================================================

@test "docker-compose.yml.dist maps admin to port 3003" {
    # SQUARE_BIND_ADDR (VOIP-1325): host address is templated (defaults to
    # 0.0.0.0) so init.sh can bind it to 127.0.0.1 instead with
    # --web-reverse-proxy, since Caddy becomes the sole external path then.
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" 'SQUARE_BIND_ADDR:-0.0.0.0}:3003:80'
}

@test "docker-compose.yml.dist maps meet to port 3004" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" 'SQUARE_BIND_ADDR:-0.0.0.0}:3004:80'
}

@test "docker-compose.yml.dist maps talk to port 3005" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" 'SQUARE_BIND_ADDR:-0.0.0.0}:3005:80'
}

@test "docker-compose.yml.dist maps api-manager to port 8443" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "0.0.0.0:8443:443"
}

# =============================================================================
# docker-compose.yml.dist - Network Configuration
# =============================================================================

@test "docker-compose.yml.dist defines default network" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "networks:"
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "  default:"
}

@test "docker-compose.yml.dist default network uses 10.100.0.0/16 subnet" {
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "10.100.0.0/16"
}

# =============================================================================
# docker-compose.yml.dist - Container Fixed IPs
# =============================================================================
# NOTE: admin/meet/talk/api-manager static ipv4_address pins were removed in
# Phase 1 of the horizontal-scale-architecture design (docs/plans/2026-07-05 in voipbin/sandbox):
# these services are only reached via published host ports + DNS, never
# referenced by another service's hardcoded IP, so service-name DNS is safe
# and sufficient. Asterisk-call/registrar/conference static IPs remain (they
# ARE referenced by Kamailio's hardcoded routing) until Phase 3 replaces them
# with dispatcher-list generation.

@test "docker-compose.yml.dist does not assign a fixed IP to admin (removed Phase 1)" {
    # Capture the FULL square-admin service block (from its header to the next
    # top-level service key), not just a fixed line count — a fixed -A2/-A3
    # window can silently stop short of the networks: block if unrelated
    # lines are inserted above it, turning this into a false-pass guard.
    run sed -n '/^  square-admin:/,/^  [a-zA-Z_-]\+:/p' "$PROJECT_ROOT/docker-compose.yml.dist"
    [[ "$output" != *"ipv4_address: 10.100.0.101"* ]]
}

@test "docker-compose.yml.dist does not assign a fixed IP to meet (removed Phase 1)" {
    run sed -n '/^  square-meet:/,/^  [a-zA-Z_-]\+:/p' "$PROJECT_ROOT/docker-compose.yml.dist"
    [[ "$output" != *"ipv4_address: 10.100.0.102"* ]]
}

@test "docker-compose.yml.dist does not assign a fixed IP to talk (removed Phase 1)" {
    run sed -n '/^  square-talk:/,/^  [a-zA-Z_-]\+:/p' "$PROJECT_ROOT/docker-compose.yml.dist"
    [[ "$output" != *"ipv4_address: 10.100.0.103"* ]]
}

@test "docker-compose.yml.dist does not assign a fixed IP to api-manager (removed Phase 1)" {
    run sed -n '/^  api-manager:/,/^  [a-zA-Z_-]\+:/p' "$PROJECT_ROOT/docker-compose.yml.dist"
    [[ "$output" != *"ipv4_address: 10.100.0.100"* ]]
}

# =============================================================================
# docker-compose.yml.dist - State-layer address externalization (Phase 1)
# =============================================================================
# All bin-* app services must use ${DB_HOST:-db}/${REDIS_HOST:-redis}/
# ${RABBITMQ_HOST:-rabbitmq} instead of hardcoded compose service names, so
# an operator splitting the state layer onto a separate host only needs to
# change .env (no compose edits). Verifies zero hardcoded stragglers remain.

@test "docker-compose.yml.dist uses \${MYSQL_ROOT_PASSWORD} in DATABASE_DSN (not hardcoded root_password)" {
    run grep -c 'DATABASE_DSN=root:${MYSQL_ROOT_PASSWORD}@tcp' "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -ge 1 ]
    run grep -c "DATABASE_DSN=root:root_password@" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -eq 0 ]
}

@test "docker-compose.yml.dist uses \${MYSQL_ROOT_PASSWORD} in DATABASE_DSN_BIN/DATABASE_DSN_ASTERISK (registrar-manager, not hardcoded root_password)" {
    run grep -cE 'DATABASE_DSN_(BIN|ASTERISK)=root:\$\{MYSQL_ROOT_PASSWORD\}@tcp' "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -ge 1 ]
    run grep -cE "DATABASE_DSN_(BIN|ASTERISK)=root:root_password@" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -eq 0 ]
}

@test "docker-compose.yml.dist has no hardcoded RABBITMQ_ADDRESS (all externalized via RABBITMQ_HOST)" {
    run grep -c "RABBITMQ_ADDRESS=amqp://guest:guest@rabbitmq:5672" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -eq 0 ]
}

@test "docker-compose.yml.dist has no hardcoded REDIS_ADDRESS (all externalized via REDIS_HOST)" {
    run grep -c "REDIS_ADDRESS=redis:6379" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -eq 0 ]
}

@test "docker-compose.yml.dist has no hardcoded DATABASE_ASTERISK_HOST (externalized via DB_HOST)" {
    run grep -cE "DATABASE_ASTERISK_HOST=db$" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" -eq 0 ]
}

@test "docker compose config renders identical DB/Redis/RabbitMQ addresses at defaults (no behavior change)" {
    # Explicit -f: this runs against a bare checkout, where only
    # docker-compose.yml.dist exists (docker-compose.yml is the untracked
    # live copy init.sh creates, so implicit cwd discovery would fail here).
    run bash -c "cd '$PROJECT_ROOT' && docker compose -f docker-compose.yml.dist config 2>/dev/null | grep -m1 'DATABASE_DSN:'"
    [[ "$output" == *"tcp(db:3306)/bin_manager"* ]]
}

@test ".env.template documents DB_HOST/REDIS_HOST/RABBITMQ_HOST externalization vars" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "DB_HOST=db"
    assert_file_contains "$PROJECT_ROOT/.env.template" "REDIS_HOST=redis"
    assert_file_contains "$PROJECT_ROOT/.env.template" "RABBITMQ_HOST=rabbitmq"
}

# =============================================================================
# docker-compose.yml.dist - Port Conflict Detection
# =============================================================================

@test "docker-compose.yml.dist has no duplicate host port mappings" {
    # Extract all host ports from port mappings (format: "host:container" or "0.0.0.0:host:container")
    local ports=$(grep -oE '^\s*-\s*"[0-9.]*:?[0-9]+:[0-9]+"' "$PROJECT_ROOT/docker-compose.yml.dist" | \
                  grep -oE '[0-9]+:[0-9]+"' | \
                  cut -d: -f1 | \
                  sort)

    # Validate we found ports
    if [[ -z "$ports" ]]; then
        echo "No port mappings found in docker-compose.yml.dist" >&2
        return 1
    fi

    local unique_ports=$(echo "$ports" | sort -u)
    local port_count=$(echo "$ports" | wc -l)
    local unique_count=$(echo "$unique_ports" | wc -l)

    if [[ "$port_count" -ne "$unique_count" ]]; then
        echo "Duplicate ports found:" >&2
        echo "$ports" | uniq -d >&2
        return 1
    fi
}

# =============================================================================
# .env.template Validation
# =============================================================================

@test ".env.template exists" {
    [[ -f "$PROJECT_ROOT/.env.template" ]]
}

@test ".env.template has no duplicate keys" {
    # Extract all KEY= patterns (ignoring comments and empty lines)
    local keys=$(grep -E '^[A-Z_]+=' "$PROJECT_ROOT/.env.template" | cut -d= -f1 | sort)
    local unique_keys=$(echo "$keys" | sort -u)
    local key_count=$(echo "$keys" | wc -l)
    local unique_count=$(echo "$unique_keys" | wc -l)

    if [[ "$key_count" -ne "$unique_count" ]]; then
        echo "Duplicate keys found:" >&2
        echo "$keys" | uniq -d >&2
        return 1
    fi
}

@test ".env.template contains HOST_EXTERNAL_IP" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "HOST_EXTERNAL_IP="
}

@test ".env.template contains KAMAILIO_EXTERNAL_IP" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "KAMAILIO_EXTERNAL_IP="
}

@test ".env.template contains RTPENGINE_EXTERNAL_IP" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "RTPENGINE_EXTERNAL_IP="
}

@test ".env.template contains API_SSL_CERT_BASE64" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "API_SSL_CERT_BASE64="
}

@test ".env.template contains DOMAIN_NAME_EXTENSION" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "DOMAIN_NAME_EXTENSION="
}

@test ".env.template contains BASE_DOMAIN" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "BASE_DOMAIN="
}

# =============================================================================
# CoreDNS Corefile Validation (when generated)
# =============================================================================

@test "generate_coredns_config creates valid Corefile structure" {
    load_common
    local config_dir="$TEST_TEMP_DIR/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir" "192.168.1.200"

    # Check required blocks exist
    assert_file_contains "$config_dir/Corefile" "api.voipbin.test {"
    assert_file_contains "$config_dir/Corefile" "admin.voipbin.test {"
    assert_file_contains "$config_dir/Corefile" "meet.voipbin.test {"
    assert_file_contains "$config_dir/Corefile" "talk.voipbin.test {"
    assert_file_contains "$config_dir/Corefile" "voipbin.test {"
    assert_file_contains "$config_dir/Corefile" ". {"
}

@test "generate_coredns_config includes template directive for dynamic DNS" {
    load_common
    local config_dir="$TEST_TEMP_DIR/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    assert_file_contains "$config_dir/Corefile" "template IN A"
}

@test "generate_coredns_config includes AAAA handling" {
    load_common
    local config_dir="$TEST_TEMP_DIR/coredns"

    generate_coredns_config "192.168.1.100" "$config_dir"

    # Should handle AAAA queries (return NOERROR to prevent IPv6 failures)
    assert_file_contains "$config_dir/Corefile" "template IN AAAA"
    assert_file_contains "$config_dir/Corefile" "rcode NOERROR"
}

# =============================================================================
# Script Consistency Checks
# =============================================================================

@test "common.sh no longer defines removed static IP variables for admin/meet/talk/api" {
    # Phase 1 removed ADMIN_IP/MEET_IP/TALK_IP/API_MANAGER_IP entirely (dead vars
    # referencing addresses that no longer exist in docker-compose.yml) — assert
    # they're gone rather than leaving a vacuous/false-passing consistency check.
    run grep -E '^(API_MANAGER_IP|ADMIN_IP|MEET_IP|TALK_IP)=' "$SCRIPTS_DIR/common.sh"
    [ "$status" -ne 0 ]
}

@test "setup-voip-network.sh defines same internal IPs as expected" {
    # The internal network IPs should be consistent
    assert_file_contains "$SCRIPTS_DIR/setup-voip-network.sh" '["kamailio-int"]="10.100.0.200"'
    assert_file_contains "$SCRIPTS_DIR/setup-voip-network.sh" '["rtpengine-int"]="10.100.0.201"'
}

@test "docker-compose.yml.dist kamailio uses expected internal IP" {
    # Kamailio should reference the internal IP for the internal network
    assert_file_contains "$PROJECT_ROOT/docker-compose.yml.dist" "KAMAILIO_INTERNAL_ADDR=10.100.0.200"
}

# =============================================================================
# docker-compose.yml.dist - env keys the full stack needs
# (timeline-manager DSN, runner Google credentials, local LLM, encryption keys)
# =============================================================================

# compose_service_block <service>: the text of one top-level service block.
compose_service_block() {
    awk -v svc="$1" '
        $0 == "  " svc ":" { in_block = 1; print; next }
        in_block && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit }
        in_block && /^[^ #]/ { exit }
        in_block { print }
    ' "$PROJECT_ROOT/docker-compose.yml.dist"
}

@test "docker-compose.yml.dist asterisk-call gets the same KAMAILIO_INTERNAL_ADDR as kamailio" {
    local kam ast
    kam="$(compose_service_block kamailio | sed -n 's/^      - KAMAILIO_INTERNAL_ADDR=//p')"
    ast="$(compose_service_block asterisk-call | sed -n 's/^      - KAMAILIO_INTERNAL_ADDR=//p')"
    [[ -n "$kam" ]]
    [[ "$ast" == "$kam" ]]
}

@test "docker-compose.yml.dist timeline-manager has the shared DATABASE_DSN and waits for db" {
    local block
    block="$(compose_service_block timeline-manager)"
    [[ -n "$block" ]]
    grep -qF -- '- DATABASE_DSN=root:${MYSQL_ROOT_PASSWORD}@tcp(${DB_HOST:-db}:${DB_PORT:-3306})/bin_manager' <<< "$block"
    # depends_on db with service_healthy (alongside the existing rabbitmq and clickhouse gates)
    grep -Eq '^      db:$' <<< "$block"
    local after_db
    after_db="$(awk '/^      db:$/ {getline; print; exit}' <<< "$block")"
    [[ "$after_db" == "        condition: service_healthy" ]]
    grep -Eq '^      clickhouse:$' <<< "$block"
    grep -Eq '^      rabbitmq:$' <<< "$block"
}

@test "docker-compose.yml.dist pipecat-script-runner gets GOOGLE_APPLICATION_CREDENTIALS and the dummy-file mount" {
    local block
    block="$(compose_service_block pipecat-script-runner)"
    [[ -n "$block" ]]
    grep -qF -- '- GOOGLE_APPLICATION_CREDENTIALS=/tmp/google_service_account.json' <<< "$block"
    grep -qF -- '- ${GOOGLE_APPLICATION_CREDENTIALS:-./config/dummy-gcp-credentials.json}:/tmp/google_service_account.json:ro' <<< "$block"
}

@test "docker-compose.yml.dist local LLM variables default to disabled and sit on the right services" {
    grep -qF -- '- LOCAL_LLM_MODELS=${LOCAL_LLM_MODELS:-[]}' <<< "$(compose_service_block ai-manager)"
    grep -qF -- '- LOCAL_LLM_MODELS=${LOCAL_LLM_MODELS:-[]}' <<< "$(compose_service_block pipecat-manager)"
    # The endpoints carry URLs and keys: only the runner reads them, with an
    # empty default (empty means no self-hosted server).
    grep -qF -- '- LOCAL_LLM_ENDPOINTS=${LOCAL_LLM_ENDPOINTS:-}' <<< "$(compose_service_block pipecat-script-runner)"
    if grep -q 'LOCAL_LLM_ENDPOINTS' <<< "$(compose_service_block pipecat-manager)"; then return 1; fi
    if grep -q 'LOCAL_LLM_ENDPOINTS' <<< "$(compose_service_block ai-manager)"; then return 1; fi
    if grep -q 'LOCAL_LLM_MODELS' <<< "$(compose_service_block pipecat-script-runner)"; then return 1; fi
}

@test "docker-compose.yml.dist pipecat-script-runner reads the platform keys from its environment, pipecat-manager none" {
    local block var
    block="$(compose_service_block pipecat-script-runner)"
    for var in OPENAI_API_KEY XAI_API_KEY GOOGLE_API_KEY OPENROUTER_API_KEY DEEPGRAM_API_KEY CARTESIA_API_KEY ELEVENLABS_API_KEY; do
        grep -qF -- "- ${var}=\${${var}:-}" <<< "$block"
    done
    if grep -qE 'API_KEY' <<< "$(compose_service_block pipecat-manager)"; then return 1; fi
}

# The platform keys are passed to the services under the names the services read
# (the same names as the production definition), with an empty default.
@test "docker-compose.yml.dist passes the provider keys to the services under the names they read" {
    local pair svc var
    for pair in \
        ai-manager:OPENAI_API_KEY ai-manager:GOOGLE_API_KEY \
        ai-manager:GITHUB_MCP_OAUTH_CLIENT_ID ai-manager:GITHUB_MCP_OAUTH_CLIENT_SECRET \
        ai-manager:LINEAR_MCP_OAUTH_CLIENT_ID ai-manager:LINEAR_MCP_OAUTH_CLIENT_SECRET \
        ai-manager:ASANA_MCP_OAUTH_CLIENT_ID ai-manager:ASANA_MCP_OAUTH_CLIENT_SECRET \
        ai-manager:HUBSPOT_MCP_OAUTH_CLIENT_ID ai-manager:HUBSPOT_MCP_OAUTH_CLIENT_SECRET \
        email-manager:SENDGRID_API_KEY email-manager:MAILGUN_API_KEY email-manager:MAILGUN_WEBHOOK_SIGNING_KEY \
        message-manager:MESSAGEBIRD_API_KEY message-manager:TELNYX_API_KEY \
        message-manager:TWILIO_ACCOUNT_SID message-manager:TWILIO_AUTH_TOKEN message-manager:TWILIO_STATUS_CALLBACK_URL \
        number-manager:TELNYX_API_KEY number-manager:TELNYX_CONNECTION_ID number-manager:TELNYX_PROFILE_ID \
        number-manager:TWILIO_ACCOUNT_SID number-manager:TWILIO_AUTH_TOKEN \
        transcribe-manager:AWS_ACCESS_KEY transcribe-manager:AWS_SECRET_KEY transcribe-manager:LOCAL_STT_ENDPOINT \
        tts-manager:AWS_ACCESS_KEY tts-manager:AWS_SECRET_KEY tts-manager:ELEVENLABS_API_KEY tts-manager:LOCAL_TTS_ENDPOINT \
        interpret-manager:GOOGLE_API_KEY; do
        svc="${pair%%:*}"; var="${pair#*:}"
        grep -qF -- "- ${var}=\${${var}:-}" <<< "$(compose_service_block "$svc")" || { echo "missing ${var} in ${svc}"; return 1; }
    done
}

@test "docker-compose.yml.dist has no stored-config encryption keys and no old provider variable names" {
    local f="$PROJECT_ROOT/docker-compose.yml.dist"
    if grep -Eq '(AI|EMAIL|TTS|TRANSCRIBE|MESSAGE|PIPECAT|BILLING)_CONFIG_ENCRYPTION_KEYS|NUMBER_SECRET_ENCRYPTION_KEYS' "$f"; then return 1; fi
    if grep -Eq 'TWILIO_SID|TWILIO_TOKEN|TWILIO_API_KEY|AUTHTOKEN_|TELNYX_TOKEN|ENGINE_KEY_CHATGPT' "$f"; then return 1; fi
}

@test "docker-compose.yml.dist ai-manager reads MCP_SECRET and ENGINE_BASE_KEY encryption keys with an empty default, and only ai-manager does" {
    local block count
    block="$(compose_service_block ai-manager)"
    grep -qF -- '- MCP_SECRET_ENCRYPTION_KEYS=${MCP_SECRET_ENCRYPTION_KEYS:-}' <<< "$block"
    grep -qF -- '- ENGINE_BASE_KEY_ENCRYPTION_KEYS=${ENGINE_BASE_KEY_ENCRYPTION_KEYS:-}' <<< "$block"
    count="$(grep -cE 'MCP_SECRET_ENCRYPTION_KEYS|ENGINE_BASE_KEY_ENCRYPTION_KEYS' "$PROJECT_ROOT/docker-compose.yml.dist")"
    [[ "$count" -eq 2 ]]
}

@test "docker-compose.yml.dist poppy-manager reads the Poppy key and the same public API address as api-manager" {
    local block line
    block="$(compose_service_block poppy-manager)"
    grep -qF -- '- POPPY_ENCRYPTION_KEYS=${POPPY_ENCRYPTION_KEYS:-}' <<< "$block"
    line="$(grep -F -- '- API_PUBLIC_BASE_URL=' <<< "$(compose_service_block api-manager)")"
    [[ -n "$line" ]]
    grep -qxF -- "$line" <<< "$block"
    [[ "$(grep -c 'POPPY_ENCRYPTION_KEYS' "$PROJECT_ROOT/docker-compose.yml.dist")" -eq 1 ]]
    grep -qE '^    image: voipbin/bin-poppy-manager@sha256:[0-9a-f]{64}$' <<< "$block"
    grep -qF -- 'command: ./poppy-manager' <<< "$block"
    # webchat-manager no longer serves Poppy.
    if grep -Eq 'POPPY|API_PUBLIC_BASE_URL' <<< "$(compose_service_block webchat-manager)"; then return 1; fi
}

@test "poppy-rollback.sql changes nothing unless it removed the data import marker itself" {
    run python3 - "$SCRIPTS_DIR/poppy-rollback.sql" <<'PY'
import sys
body = "".join(l for l in open(sys.argv[1]) if not l.lstrip().startswith("--"))
st = [" ".join(s.split()) for s in body.split(";") if s.strip()]
assert st[0] == "START TRANSACTION", st[0]
assert st[1] == "DELETE FROM poppy_data_imports WHERE name = 'webchat'", st[1]
assert st[2] == "SET @n := ROW_COUNT()", st[2]
assert st[-1] == "COMMIT", st[-1]
rest = st[3:-1]
assert len(rest) == 18, len(rest)
bad = [s for s in rest if not s.endswith("WHERE @n = 1")]
assert not bad, bad
for t in ("poppies", "keys", "grants", "authorization_codes", "device_codes", "refresh_tokens"):
    old = "webchat_poppies" if t == "poppies" else "webchat_poppy_" + t
    assert any(s.startswith("INSERT INTO " + old + " (") and "FROM poppy_" + t + " " in s for s in rest), t
print("ok")
PY
    [[ "$output" == "ok" ]]
}

@test "docker-compose.yml.dist runs interpret-manager, the push service and the two local speech sidecars" {
    local f="$PROJECT_ROOT/docker-compose.yml.dist" svc="push-manager"
    grep -qE '^  interpret-manager:$' "$f"
    grep -qE "^  ${svc}:\$" "$f"
    # The push service mounts the FCM file read-only; the default is an empty file ("not configured").
    grep -qF -- '- ${FCM_SERVICE_ACCOUNT_FILE:-/dev/null}:/run/secrets/fcm_service_account.json:ro' <<< "$(compose_service_block "$svc")"
    grep -qF -- '- FCM_SERVICE_ACCOUNT_FILE=/run/secrets/fcm_service_account.json' <<< "$(compose_service_block "$svc")"
    # The sidecars are opt-in compose profiles, pinned by digest.
    grep -qF -- 'profiles: ["local-stt"]' <<< "$(compose_service_block localstt)"
    grep -qF -- 'profiles: ["local-tts"]' <<< "$(compose_service_block localtts)"
    grep -qE '^    image: voipbin/bin-transcribe-localstt@sha256:[0-9a-f]{64}$' <<< "$(compose_service_block localstt)"
    grep -qE '^    image: voipbin/bin-tts-localtts@sha256:[0-9a-f]{64}$' <<< "$(compose_service_block localtts)"
}

@test "docker-compose.yml.dist carries no key-shaped or URL-shaped literal for the key variables" {
    # Values must be \${...} references or the empty defaults, never a literal.
    if grep -E '(MCP_SECRET_ENCRYPTION_KEYS|ENGINE_BASE_KEY_ENCRYPTION_KEYS|POPPY_ENCRYPTION_KEYS)=[^$]' "$PROJECT_ROOT/docker-compose.yml.dist"; then return 1; fi
    if grep -E 'LOCAL_LLM_(MODELS|ENDPOINTS)=[^$]' "$PROJECT_ROOT/docker-compose.yml.dist"; then return 1; fi
    if grep -Eq '[0-9]+:[A-Za-z0-9+/]{43}=' "$PROJECT_ROOT/docker-compose.yml.dist"; then return 1; fi
}

# compose_render_new_keys <env-file>: render the .dist with the given env file
# and no same-named shell variables; stdout and stderr go to separate files.
compose_render_new_keys() {
    env -u MCP_SECRET_ENCRYPTION_KEYS -u ENGINE_BASE_KEY_ENCRYPTION_KEYS \
        -u POPPY_ENCRYPTION_KEYS -u API_PUBLIC_BASE_URL \
        -u LOCAL_LLM_MODELS -u LOCAL_LLM_ENDPOINTS \
        -u OPENAI_API_KEY -u TWILIO_ACCOUNT_SID -u TWILIO_AUTH_TOKEN -u TELNYX_API_KEY \
        docker compose --env-file "$1" -f "$PROJECT_ROOT/docker-compose.yml.dist" config \
        > "$TEST_TEMP_DIR/render.out" 2> "$TEST_TEMP_DIR/render.err"
}

# A fixture .env that fills every reference the .dist has no default for, with
# throwaway values generated here.
compose_write_fixture_env() {
    cat > "$TEST_TEMP_DIR/fixture.env" <<EOF
MYSQL_ROOT_PASSWORD=$(openssl rand -hex 8)
POSTGRES_PASSWORD=$(openssl rand -hex 8)
RABBITMQ_DEFAULT_USER=fixture
RABBITMQ_DEFAULT_PASS=$(openssl rand -hex 8)
AMI_USERNAME=fixture
AMI_PASSWORD=$(openssl rand -hex 8)
EOF
}

@test "docker compose config renders the key variables with disabled defaults and no warning when the .env lacks them" {
    if ! command -v docker &> /dev/null || ! docker compose version &> /dev/null; then
        skip "docker compose not available"
    fi
    compose_write_fixture_env

    run compose_render_new_keys "$TEST_TEMP_DIR/fixture.env"

    [[ "$status" -eq 0 ]]
    # No warning mentions any of the key variables (the older references
    # without defaults are filled by the fixture).
    if grep -Eq 'MCP_SECRET_ENCRYPTION_KEYS|ENGINE_BASE_KEY_ENCRYPTION_KEYS|POPPY|API_PUBLIC|API_KEY|TWILIO|TELNYX|LOCAL_LLM|LOCAL_STT|LOCAL_TTS|FCM' "$TEST_TEMP_DIR/render.err"; then return 1; fi
    [[ "$(grep -c 'LOCAL_LLM_MODELS:' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    grep -Eq "LOCAL_LLM_MODELS: '?\[\]'?$" "$TEST_TEMP_DIR/render.out"
    # The endpoints have no default of their own: empty means off.
    grep -Eq "LOCAL_LLM_ENDPOINTS: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    grep -Eq "LOCAL_STT_ENDPOINT: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    grep -Eq "LOCAL_TTS_ENDPOINT: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    # Empty keys render as an empty value, so ai-manager starts with its warning.
    grep -Eq "MCP_SECRET_ENCRYPTION_KEYS: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    grep -Eq "ENGINE_BASE_KEY_ENCRYPTION_KEYS: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    grep -Eq "POPPY_ENCRYPTION_KEYS: (\"\"|'')$" "$TEST_TEMP_DIR/render.out"
    # api-manager and poppy-manager resolve the same default address.
    [[ "$(grep -c 'API_PUBLIC_BASE_URL: https://api.voipbin.test:8443$' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    grep -q 'GOOGLE_APPLICATION_CREDENTIALS: /tmp/google_service_account.json' "$TEST_TEMP_DIR/render.out"
    grep -Eq 'DATABASE_DSN: root:.*@tcp\(db:3306\)/bin_manager' "$TEST_TEMP_DIR/render.out"
    # The sidecars are off by default.
    if grep -qE '^  (localstt|localtts):$' "$TEST_TEMP_DIR/render.out"; then return 1; fi
    grep -qE '^  interpret-manager:$' "$TEST_TEMP_DIR/render.out"
}

@test "docker compose config passes through values set in .env (keys, JSON models and endpoints) under the service names" {
    if ! command -v docker &> /dev/null || ! docker compose version &> /dev/null; then
        skip "docker compose not available"
    fi
    compose_write_fixture_env
    local mcp engine poppy
    mcp="1:$(openssl rand -base64 32)"; engine="1:$(openssl rand -base64 32)"
    poppy="1:$(openssl rand -base64 32)"
    {
        cat "$TEST_TEMP_DIR/fixture.env"
        echo "MCP_SECRET_ENCRYPTION_KEYS=$mcp"
        echo "ENGINE_BASE_KEY_ENCRYPTION_KEYS=$engine"
        echo "POPPY_ENCRYPTION_KEYS=$poppy"
        echo 'API_PUBLIC_BASE_URL=https://api.example.invalid'
        echo 'OPENAI_API_KEY=fake-openai-key-for-test'
        echo 'TWILIO_ACCOUNT_SID=ACfaketestsid'
        echo 'TWILIO_AUTH_TOKEN=fake-twilio-token-for-test'
        echo 'TELNYX_API_KEY=fake-telnyx-key-for-test'
        echo 'LOCAL_STT_ENDPOINT=http://localstt:8080'
        echo 'LOCAL_LLM_MODELS=[{"endpoint":"lab","id":"m1","label":"M1"}]'
        echo 'LOCAL_LLM_ENDPOINTS={"lab":{"base_url":"http://llm.example.invalid:8000/v1","api_key":""}}'
    } > "$TEST_TEMP_DIR/set.env"

    run compose_render_new_keys "$TEST_TEMP_DIR/set.env"

    [[ "$status" -eq 0 ]]
    grep -qF "$mcp" "$TEST_TEMP_DIR/render.out"
    grep -qF "$engine" "$TEST_TEMP_DIR/render.out"
    grep -qF "$poppy" "$TEST_TEMP_DIR/render.out"
    [[ "$(grep -c 'API_PUBLIC_BASE_URL: https://api.example.invalid$' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    # number-manager and message-manager both read the Twilio and Telnyx values;
    # ai-manager and the pipecat runner both read the OpenAI key.
    [[ "$(grep -c 'TWILIO_ACCOUNT_SID: ACfaketestsid' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    [[ "$(grep -c 'TWILIO_AUTH_TOKEN: fake-twilio-token-for-test' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    [[ "$(grep -c 'TELNYX_API_KEY: fake-telnyx-key-for-test' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    [[ "$(grep -c 'OPENAI_API_KEY: fake-openai-key-for-test' "$TEST_TEMP_DIR/render.out")" -eq 2 ]]
    grep -qF 'LOCAL_STT_ENDPOINT: http://localstt:8080' "$TEST_TEMP_DIR/render.out"
    grep -qF 'llm.example.invalid:8000/v1' "$TEST_TEMP_DIR/render.out"
    grep -qF '"endpoint":"lab"' "$TEST_TEMP_DIR/render.out"
}

@test "docker-compose.yml.dist raises the open files limit of asterisk-call and asterisk-conference" {
    command -v python3 &>/dev/null && python3 -c "import yaml" 2>/dev/null || skip "python3+pyyaml not available"
    run python3 -c "import yaml; sv=yaml.safe_load(open('$PROJECT_ROOT/docker-compose.yml.dist'))['services']; print(*[sv[k]['ulimits']['nofile'][b] for k in ('asterisk-call','asterisk-conference') for b in ('soft','hard')])"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "65536 65536 65536 65536" ]]
}

# =============================================================================
# Data services bound to loopback, Redis authentication
# =============================================================================

# compose_json [VAR=value ...]: the rendered default compose as JSON on stdout.
# No .env is read from the repo (docker compose runs in a scratch directory),
# so only the variables passed here are set.
compose_json() {
    mkdir -p "$TEST_TEMP_DIR/render"
    cp "$PROJECT_ROOT/docker-compose.yml.dist" "$TEST_TEMP_DIR/render/docker-compose.yml.dist"
    ( cd "$TEST_TEMP_DIR/render" && env -i PATH="$PATH" HOME="$TEST_TEMP_DIR" "$@" \
        docker compose -f docker-compose.yml.dist config --format json 2>/dev/null )
}

@test "docker-compose.yml.dist publishes db, redis and rabbitmq on loopback by default, management UI always" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json > "$TEST_TEMP_DIR/render.json"
    run python3 - "$TEST_TEMP_DIR/render.json" <<'PY'
import json, sys
sv = json.load(open(sys.argv[1]))["services"]
out = []
for name in ("db", "redis", "rabbitmq"):
    for p in sv[name]["ports"]:
        out.append("%s %s %s" % (name, p["target"], p.get("host_ip", "")))
print("\n".join(out))
PY
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"db 3306 127.0.0.1"* ]]
    [[ "$output" == *"redis 6379 127.0.0.1"* ]]
    [[ "$output" == *"rabbitmq 5672 127.0.0.1"* ]]
    [[ "$output" == *"rabbitmq 15672 127.0.0.1"* ]]
}

@test "DATA_BIND_ADDRESS moves db, redis and amqp (not the management UI)" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json DATA_BIND_ADDRESS=10.0.0.5 > "$TEST_TEMP_DIR/render.json"
    run python3 - "$TEST_TEMP_DIR/render.json" <<'PY'
import json, sys
sv = json.load(open(sys.argv[1]))["services"]
for name in ("db", "redis", "rabbitmq"):
    for p in sv[name]["ports"]:
        print("%s %s %s" % (name, p["target"], p.get("host_ip", "")))
PY
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"db 3306 10.0.0.5"* ]]
    [[ "$output" == *"redis 6379 10.0.0.5"* ]]
    [[ "$output" == *"rabbitmq 5672 10.0.0.5"* ]]
    [[ "$output" == *"rabbitmq 15672 127.0.0.1"* ]]
}

@test "docker-compose.yml.dist keeps no port published on all interfaces for the data services" {
    run grep -nE '^\s*- "(3306|6379|5672|15672):' "$PROJECT_ROOT/docker-compose.yml.dist"
    [[ "$status" -ne 0 ]]
}

@test "rtpengine control sockets default to 127.0.0.1" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json > "$TEST_TEMP_DIR/render.json"
    run python3 -c "
import json
e = json.load(open('$TEST_TEMP_DIR/render.json'))['services']['rtpengine']['environment']
print(e['RTPENGINE_LISTEN_HTTP'], e['RTPENGINE_LISTEN_NG'])"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "127.0.0.1:9101 127.0.0.1:22222" ]]
}

@test "redis requires the password through requirepass and authenticates its own healthcheck and CLI" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json REDIS_PASSWORD=fixturepass > "$TEST_TEMP_DIR/render.json"
    run python3 - "$TEST_TEMP_DIR/render.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["services"]["redis"]
cmd = r["command"]
assert cmd[0] == "redis-server", cmd  # the official entrypoint only drops privileges for redis-server
assert cmd[cmd.index("--requirepass") + 1] == "fixturepass", cmd
assert r["environment"]["REDISCLI_AUTH"] == "fixturepass"
assert r["environment"]["REDIS_PASSWORD"] == "fixturepass"
hc = " ".join(r["healthcheck"]["test"])
assert "PONG" in hc, hc  # NOAUTH also exits 0, so the exit code is not enough
print("ok")
PY
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok" ]]
}

@test "compose renders without REDIS_PASSWORD (empty value, no required-variable abort)" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json > "$TEST_TEMP_DIR/render.json"
    [[ -s "$TEST_TEMP_DIR/render.json" ]]
    run python3 -c "
import json
r = json.load(open('$TEST_TEMP_DIR/render.json'))['services']['redis']
c = r['command']
print(repr(c[c.index('--requirepass') + 1]))"
    [[ "$output" == "''" ]]
}

@test "every service that reads REDIS_ADDRESS gets REDIS_PASSWORD, kamailio gets REDIS_CACHE_PASSWORD" {
    command -v docker &>/dev/null || skip "docker not available"
    compose_json REDIS_PASSWORD=fixturepass > "$TEST_TEMP_DIR/render.json"
    run python3 - "$TEST_TEMP_DIR/render.json" <<'PY'
import json, sys
sv = json.load(open(sys.argv[1]))["services"]
users = sorted(n for n, s in sv.items() if "REDIS_ADDRESS" in s.get("environment", {}))
assert len(users) == 35, len(users)
bad = [n for n in users if sv[n]["environment"].get("REDIS_PASSWORD") != "fixturepass"]
assert not bad, bad
k = sv["kamailio"]["environment"]
assert k["REDIS_CACHE_PASSWORD"] == "fixturepass", sorted(k)
print("ok", len(users))
PY
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok 35" ]]
}

@test ".env.template documents REDIS_PASSWORD, DATA_BIND_ADDRESS and the loopback rtpengine listen address" {
    assert_file_contains "$PROJECT_ROOT/.env.template" "REDIS_PASSWORD="
    assert_file_contains "$PROJECT_ROOT/.env.template" "DATA_BIND_ADDRESS=127.0.0.1"
    assert_file_contains "$PROJECT_ROOT/.env.template" "RTPENGINE_LISTEN_HTTP=127.0.0.1:9101"
}

@test "versions.lock.dist and docker-compose.yml.dist pin the same voip-kamailio build, a build from after REDIS_CACHE_PASSWORD" {
    local lock tag compose
    lock="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['images']['voipbin/voip-kamailio'])" "$PROJECT_ROOT/versions.lock.dist")"
    tag="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['image_source_tags']['voipbin/voip-kamailio'])" "$PROJECT_ROOT/versions.lock.dist")"
    compose="$(grep -E '^[[:space:]]+image: voipbin/voip-kamailio@' "$PROJECT_ROOT/docker-compose.yml.dist" | sed 's/.*@//')"
    [[ "$lock" =~ ^sha256:[0-9a-f]{64}$ ]]
    [[ "$tag" =~ ^[0-9a-f]{40}$ ]]
    [[ "$compose" == "$lock" ]]
    # The build that first read REDIS_CACHE_PASSWORD was 6aa5dd9b3bb9; the pin
    # must not go back before it (the pin is a descendant of it).
    [[ "$tag" != 6aa5dd9b3bb96da4a235c629147966dc5f36ba51 ]]
}

# =============================================================================
# Channel webhooks
# =============================================================================

service_block() {
    awk -v svc="  $1:" '$0 == svc {on=1; next} on && /^  [a-zA-Z0-9_-]+:/ {exit} on' "$PROJECT_ROOT/$2"
}

@test "conversation-manager gets the public webhook address from BASE_DOMAIN, not from a new .env key" {
    local block
    block=$(service_block conversation-manager docker-compose.yml.dist)

    [[ "$block" == *'- HOOK_PUBLIC_BASE_URL=https://hook.${BASE_DOMAIN:-voipbin.test}'* ]]
    run grep -c 'HOOK_PUBLIC_BASE_URL' "$PROJECT_ROOT/.env.template"
    [[ "$output" == "0" ]]
}

@test "hook-manager is published on loopback port 8480 only" {
    local block
    block=$(service_block hook-manager docker-compose.yml.dist)

    [[ "$block" == *$'ports:\n'*'- "127.0.0.1:8480:80"'* ]]
    [[ $(grep -cE '^      - "?[0-9.]*:?[0-9]+:[0-9]+' <<< "$block") -eq 1 ]]
}

@test "web-proxy starts after hook-manager" {
    local block
    block=$(service_block web-proxy docker-compose.yml.dist)

    [[ "$block" == *'- hook-manager'* ]]
}

@test "the test override removes the hook-manager port" {
    local block
    block=$(service_block hook-manager docker-compose.test.yml)

    [[ "$block" == *'ports: !reset []'* ]]
}

# =============================================================================
# Recording upload and image pins
# =============================================================================

# The asterisk call and conference proxies upload recordings. Without the key
# file they cannot get a Google token and every upload fails.
@test "docker-compose.yml.dist gives the recording proxies GOOGLE_APPLICATION_CREDENTIALS and the key file mount" {
    for svc in asterisk-call-proxy asterisk-conference-proxy; do
        block="$(sed -n "/^  $svc:/,/^  [a-z]/p" "$PROJECT_ROOT/docker-compose.yml.dist")"
        grep -qxF -- '      - GOOGLE_APPLICATION_CREDENTIALS=/tmp/google_service_account.json' <<< "$block" || return 1
        grep -qxF -- '      - ${GOOGLE_APPLICATION_CREDENTIALS:-./config/dummy-gcp-credentials.json}:/tmp/google_service_account.json:ro' <<< "$block" || return 1
    done
}

# Fresh installs run the digests written in the compose file, updates sync them
# from the lock, so the two must not drift. bin-sentinel-manager is pinned in the
# lock only (LOCK_ONLY_IMAGES in scripts/sync-compose-images.sh).
@test "docker-compose.yml.dist and versions.lock.dist pin the same voipbin images" {
    run python3 - "$PROJECT_ROOT/versions.lock.dist" "$PROJECT_ROOT/docker-compose.yml.dist" <<'PY'
import json, re, sys
lock = json.load(open(sys.argv[1]))["images"]
pins = {}
for name, digest in re.findall(r"^\s*image:\s*(voipbin/[\w.-]+)@(sha256:[0-9a-f]{64})\s*$", open(sys.argv[2]).read(), re.M):
    pins.setdefault(name, set()).add(digest)
bad = [f"{n}: compose {sorted(d)} lock {lock.get(n)}" for n, d in pins.items() if d != {lock.get(n)}]
bad += [f"{n}: pinned in the lock, missing in compose" for n in lock if n not in pins and n != "voipbin/bin-sentinel-manager"]
print("\n".join(bad))
sys.exit(1 if bad or not pins else 0)
PY
    echo "$output"
    [[ "$status" -eq 0 ]]
}
