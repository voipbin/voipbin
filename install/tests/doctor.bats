#!/usr/bin/env bats
# Tests for scripts/doctor.sh (sandbox install doctor, VOIP-1280)
# Stage-aware check selection, DOCTOR/FIX line and VOIPBIN_DOCTOR grammar,
# docker-availability gating, and the identical-environment rule for every
# docker compose invocation.
#
# Isolation rule: docker / dig / ss / ip / df / id / mkcert are ALL stubbed via
# MOCK_BIN_DIR and PROJECT_DIR is $TEST_TEMP_DIR — every check runs against
# fixtures, never against the real tree, daemon, resolver or network. openssl
# is real (cert fixtures), stubbed only where a capability is missing.

load 'test_helper'

setup() {
    setup_test_env
    RESOLV_FIXTURE="$TEST_TEMP_DIR/resolv.conf"
}

teardown() {
    teardown_test_env
}

# run_doctor: invoke the script with the fixture resolv.conf path and a clean
# COMPOSE_PROFILES (tests that want the conflict set it explicitly).
run_doctor() {
    run env -u COMPOSE_PROFILES \
        RESOLV_CONF="$RESOLV_FIXTURE" \
        bash "$SCRIPTS_DIR/doctor.sh"
}

make_internal_env() {
    create_env_file \
        "DOMAIN_MODE=internal" \
        "COMPOSE_PROFILES=internal-dns" \
        "TLS_MODE=selfsigned" \
        "BASE_DOMAIN=voipbin.test" \
        "HOST_EXTERNAL_IP=192.168.1.100" \
        "KAMAILIO_EXTERNAL_IP=192.168.1.108" \
        "DOMAIN_NAME_EXTENSION=reg.voipbin.test"
}

make_external_env() {
    create_env_file \
        "DOMAIN_MODE=external" \
        "COMPOSE_PROFILES=" \
        "TLS_MODE=byo" \
        "BASE_DOMAIN=example.com" \
        "HOST_EXTERNAL_IP=203.0.113.10" \
        "KAMAILIO_EXTERNAL_IP=203.0.113.11" \
        "DOMAIN_NAME_EXTENSION=reg.example.com"
}

# =============================================================================
# Fixture builders (real openssl for cert fixtures)
# =============================================================================

# Append the four SSL base64 vars matching certs/api to .env (certs-env-sync).
sync_cert_env() {
    local cert_b64 key_b64
    cert_b64=$(base64 -w0 "$CERTS_DIR/api/cert.pem")
    key_b64=$(base64 -w0 "$CERTS_DIR/api/privkey.pem")
    {
        echo "API_SSL_CERT_BASE64=$cert_b64"
        echo "API_SSL_PRIVKEY_BASE64=$key_b64"
        echo "HOOK_SSL_CERT_BASE64=$cert_b64"
        echo "HOOK_SSL_PRIVKEY_BASE64=$key_b64"
    } >> "$PROJECT_DIR/.env"
}

# Self-signed CN-only cert (the init.sh selfsigned fallback shape) + env sync.
seed_selfsigned_cert() {
    local days="${1:-90}" cn="${2:-voipbin.test}"
    mkdir -p "$CERTS_DIR/api"
    openssl req -x509 -nodes -newkey rsa:2048 -days "$days" \
        -keyout "$CERTS_DIR/api/privkey.pem" -out "$CERTS_DIR/api/cert.pem" \
        -subj "/CN=$cn" 2>/dev/null
    sync_cert_env
}

# CA-signed BYO cert with wildcard SAN (issuer != subject) + env sync.
seed_byo_cert() {
    local d="${1:-example.com}"
    local ca_dir="$TEST_TEMP_DIR/byoca"
    mkdir -p "$ca_dir" "$CERTS_DIR/api"
    openssl req -x509 -nodes -newkey rsa:2048 -days 90 \
        -keyout "$ca_dir/ca.key" -out "$ca_dir/ca.pem" \
        -subj "/O=Test CA/CN=Test Root CA" 2>/dev/null
    openssl req -new -nodes -newkey rsa:2048 \
        -keyout "$CERTS_DIR/api/privkey.pem" -out "$ca_dir/cert.csr" \
        -subj "/CN=$d" 2>/dev/null
    printf 'subjectAltName=DNS:%s,DNS:*.%s\n' "$d" "$d" > "$ca_dir/ext.cnf"
    openssl x509 -req -in "$ca_dir/cert.csr" \
        -CA "$ca_dir/ca.pem" -CAkey "$ca_dir/ca.key" -CAcreateserial \
        -out "$CERTS_DIR/api/cert.pem" -days 90 -extfile "$ca_dir/ext.cnf" 2>/dev/null
    sync_cert_env
}

# mkcert-shaped fixture: CAROOT-style CA + leaf with the mkcert SAN set
# (`voipbin.test` + `*.voipbin.test`, never a literal api.voipbin.test) so the
# SAN clause must be wildcard-aware. mkcert stub answers -CAROOT.
seed_mkcert_cert() {
    local caroot="$TEST_TEMP_DIR/caroot"
    mkdir -p "$caroot" "$CERTS_DIR/api"
    openssl req -x509 -nodes -newkey rsa:2048 -days 90 \
        -keyout "$caroot/rootCA.key" -out "$caroot/rootCA.pem" \
        -subj "/O=mkcert development CA/CN=mkcert test CA" 2>/dev/null
    openssl req -new -nodes -newkey rsa:2048 \
        -keyout "$CERTS_DIR/api/privkey.pem" -out "$caroot/cert.csr" \
        -subj "/CN=voipbin.test" 2>/dev/null
    printf 'subjectAltName=DNS:voipbin.test,DNS:*.voipbin.test\n' > "$caroot/ext.cnf"
    openssl x509 -req -in "$caroot/cert.csr" \
        -CA "$caroot/rootCA.pem" -CAkey "$caroot/rootCA.key" -CAcreateserial \
        -out "$CERTS_DIR/api/cert.pem" -days 90 -extfile "$caroot/ext.cnf" 2>/dev/null
    sync_cert_env
    mock_command_script "mkcert" '
if [[ "$1" == "-CAROOT" ]]; then echo "'"$TEST_TEMP_DIR"'/caroot"; exit 0; fi
exit 0'
}

# =============================================================================
# Command stubs
# =============================================================================

# stub_ss <rows>: emits the given LISTEN rows (ss -tuln[p] shape) for any ss
# invocation. Rows go through a fixture file (they contain quotes).
stub_ss() {
    printf '%s\n' "$1" > "$TEST_TEMP_DIR/ss_rows.txt"
    mock_command_script "ss" '
echo "Netid State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process"
cat "'"$TEST_TEMP_DIR"'/ss_rows.txt"
exit 0'
}

# Baseline: only the whitelisted systemd-resolved stub listener (no conflicts).
stub_ss_quiet() {
    stub_ss 'udp   UNCONN 0      0      127.0.0.53%lo:53   0.0.0.0:*  users:(("systemd-resolve",pid=1,fd=1))'
}

# Healthy running internal stack: coredns on 127.0.0.1 + host IP, compose
# published ports on 0.0.0.0, kamailio on its dedicated IP.
stub_ss_running_internal() {
    stub_ss 'udp   UNCONN 0      0      127.0.0.53%lo:53   0.0.0.0:*  users:(("systemd-resolve",pid=1,fd=1))
udp   UNCONN 0      0      127.0.0.1:53       0.0.0.0:*  users:(("docker-proxy",pid=100,fd=4))
udp   UNCONN 0      0      192.168.1.100:53   0.0.0.0:*  users:(("docker-proxy",pid=101,fd=4))
tcp   LISTEN 0      511    0.0.0.0:8443       0.0.0.0:*  users:(("docker-proxy",pid=102,fd=4))
tcp   LISTEN 0      511    0.0.0.0:3003       0.0.0.0:*
tcp   LISTEN 0      511    0.0.0.0:3004       0.0.0.0:*
tcp   LISTEN 0      511    0.0.0.0:3005       0.0.0.0:*
udp   UNCONN 0      0      192.168.1.108:5060 0.0.0.0:*  users:(("kamailio",pid=103,fd=9))'
}

# stub_ip <host_ip> <yes|no>: 'ip route get' answers host_ip; 'ip link show'
# reports the VoIP macvlan interfaces present (yes) or missing (no).
stub_ip() {
    local host_ip="$1" ifaces="${2:-yes}"
    mock_command_script "ip" '
if [[ "$1" == "route" && "$2" == "get" ]]; then
    echo "8.8.8.8 via 192.168.1.1 dev eth0 src '"$host_ip"' uid 1000"
    exit 0
fi
if [[ "$1" == "link" && "$2" == "show" ]]; then
    if [[ "'"$ifaces"'" == "yes" ]]; then
        # VOIP-1331: the "-br" bridge-side veth peers must report a
        # `master` (voip_internal_interfaces_ok checks bridge enslavement,
        # not just presence) - otherwise this generic "everything is fine"
        # stub would make every caller of that check see an orphaned peer.
        case "$3" in
            *-br) echo "5: $3@br-abc123: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br-abc123 state UP" ;;
            *)    echo "5: $3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500" ;;
        esac
        exit 0
    fi
    echo "Device \"$3\" does not exist." >&2
    exit 1
fi
exit 0'
}

# stub_df <free_kb>: df -P output with the given Available column.
stub_df() {
    mock_command_script "df" '
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/sda1 976754616 100000000 '"$1"' 20% /"
exit 0'
}

# stub_id <groups>: id -nG answers the given group list.
stub_id() {
    mock_command_script "id" '
if [[ "$1" == "-nG" ]]; then echo "'"$1"'"; exit 0; fi
exit 0'
}

# dig stub for doctor: api/admin/meet/talk -> host IP, everything else -> the
# kamailio IP; scenario "broken" seeds two wrong records and one NXDOMAIN.
stub_dig_doctor() {
    local host_ip="$1" kam_ip="$2" scenario="${3:-ok}"
    mock_command_script "dig" '
echo "DIG:$*" >> "'"$TEST_TEMP_DIR"'/dig.log"
fqdn=""
for a in "$@"; do
    case "$a" in @*|+*|-*) ;; *) fqdn="$a" ;; esac
done
if [[ "'"$scenario"'" == "multi-ok" && "$fqdn" == api.* ]]; then
    printf "198.51.100.7\n203.0.113.10\n"
    exit 0
fi
if [[ "'"$scenario"'" == "multi-wrong" && "$fqdn" == api.* ]]; then
    printf "198.51.100.1\n198.51.100.2\n"
    exit 0
fi
if [[ "'"$scenario"'" == "broken" ]]; then
    case "$fqdn" in
        api.*) echo "198.51.100.99"; exit 0 ;;
        sip.example.com) echo "198.51.100.98"; exit 0 ;;
        conference.*) exit 0 ;;
    esac
fi
case "$fqdn" in
    api.*|admin.*|meet.*|talk.*) echo "'"$host_ip"'" ;;
    *) echo "'"$kam_ip"'" ;;
esac
exit 0'
}

# Parameterized docker stub covering every probe doctor.sh issues. Scenario
# branches diverge only where the scenario needs them; everything else answers
# healthy. Logs COMPOSE_PROFILES on every compose invocation
# (identical-environment assertion, design §8 item 10).
stub_docker_doctor() {
    local scenario="${1:-healthy}"
    local domain_ext="${2:-reg.voipbin.test}"
    # Healthy default: every service has applied its migrations. Tests that
    # need another state rewrite these files after calling this stub.
    write_service_owned_schema "" ""
    mock_command_script "docker" '
scenario="'"$scenario"'"

if [[ "$1" == "info" ]]; then
    [[ "$scenario" == "daemon-down" ]] && exit 1
    if [[ "$2" == "-f" ]]; then echo "/var/lib/docker"; fi
    exit 0
fi

if [[ "$1" == "logs" ]]; then
    echo "2026-08-02 ERROR: plugin download failed"
    exit 0
fi

if [[ "$1" == "network" && "$2" == "inspect" ]]; then
    [[ "$scenario" == "no-network" ]] && exit 1
    echo "sandboxproject"
    exit 0
fi

if [[ "$1" == "inspect" ]]; then
    args="$*"
    last=""
    for a in "$@"; do last="$a"; done
    if [[ "$args" == *"voipbin-registrar-mgr"* ]]; then
        if [[ "$scenario" == "realm-mismatch" ]]; then
            echo "DOMAIN_NAME_EXTENSION=voipbin.test"
        else
            echo "DOMAIN_NAME_EXTENSION='"$domain_ext"'"
        fi
        echo "PATH=/usr/bin"
        exit 0
    fi
    if [[ "$args" == *"HostConfig.NetworkMode"* ]]; then
        case "$last" in
            proxy_call) echo "container:owner_call" ;;
            proxy_conference) echo "container:owner_conference" ;;
            proxy_registrar) echo "container:owner_registrar" ;;
            *) echo "container:$last" ;;
        esac
        exit 0
    fi
    if [[ "$args" == *"StartedAt"* ]]; then
        case "$last" in
            owner_call)
                if [[ "$scenario" == "netns-owner-restarted" ]]; then
                    echo "2026-08-02T11:00:00.123456789Z"
                else
                    echo "2026-08-02T09:00:00.123456789Z"
                fi ;;
            owner_*) echo "2026-08-02T09:00:00.123456789Z" ;;
            proxy_*) echo "2026-08-02T10:00:00.123456789Z" ;;
            *) echo "2026-08-02T09:00:00.000000000Z" ;;
        esac
        exit 0
    fi
    exit 0
fi

if [[ "$1" == "exec" ]]; then
    body="$*"
    if [[ "$body" == *"mysqladmin"* ]]; then
        [[ "$scenario" == "db-noping" ]] && exit 1
        echo "mysqld is alive"
        exit 0
    fi
    # Schema probes (version-table listing, version-table rows). Each is
    # answered from a file written by the test; with no file the generic
    # answers below apply.
    if [[ "$body" == *"TABLE_NAME IN ("* && -f "'"$TEST_TEMP_DIR"'/schema_listing" ]]; then
        cat "'"$TEST_TEMP_DIR"'/schema_listing"
        exit 0
    fi
    if [[ "$body" == *"UNION ALL"* || "$body" == *" AS t, COUNT"* ]]; then
        [[ -f "'"$TEST_TEMP_DIR"'/schema_status_fail" ]] && exit 1
        [[ -f "'"$TEST_TEMP_DIR"'/schema_status" ]] && cat "'"$TEST_TEMP_DIR"'/schema_status"
        exit 0
    fi
    if [[ "$body" == *"information_schema.TABLES"* ]]; then
        if [[ "$scenario" == "db-empty" || "$scenario" == "marker-stale" ]]; then
            echo "0"
        else
            echo "42"
        fi
        exit 0
    fi
    if [[ "$body" == *"alembic_version"* ]]; then
        [[ "$scenario" == "db-empty" ]] && exit 1
        [[ "$scenario" == "asterisk-row-missing" && "$body" == *"asterisk.alembic_version"* ]] && exit 0
        echo "head123"
        exit 0
    fi
    exit 0
fi

# docker port <container id> prints the published bindings. The address
# comes from $TEST_TEMP_DIR/port_addr (default loopback); a wildcard also prints
# the IPv6 line the way docker does. The management UI follows port_ui_addr.
if [[ "$1" == "port" ]]; then
    addr="127.0.0.1"; ui="127.0.0.1"
    [[ -f "'"$TEST_TEMP_DIR"'/port_addr" ]] && addr=$(cat "'"$TEST_TEMP_DIR"'/port_addr")
    [[ -f "'"$TEST_TEMP_DIR"'/port_ui_addr" ]] && ui=$(cat "'"$TEST_TEMP_DIR"'/port_ui_addr")
    emit() { echo "$1/tcp -> $2:$1"; [[ "$2" == "0.0.0.0" ]] && echo "$1/tcp -> [::]:$1"; return 0; }
    case "$2" in
        dbcid) emit 3306 "$addr" ;;
        cid_redis) emit 6379 "$addr" ;;
        cid_rabbitmq) emit 5672 "$addr"; emit 15672 "$ui" ;;
    esac
    exit 0
fi

if [[ "$1" == "compose" ]]; then
    echo "COMPOSE_PROFILES=${COMPOSE_PROFILES-<unset>}" >> "'"$TEST_TEMP_DIR"'/compose_env.log"
    shift
    if [[ "$1" == "version" ]]; then
        if [[ "$scenario" == "old-compose" ]]; then echo "2.20.0"; else echo "2.39.1"; fi
        exit 0
    fi
    if [[ "$1" == "exec" ]]; then
        body="$*"
        if [[ "$body" == *"rabbitmq-plugins list -e"* ]]; then
            if [[ "$scenario" == "plugin-disabled" ]]; then
                printf "rabbitmq_management\nrabbitmq_prometheus\n"
            else
                printf "rabbitmq_delayed_message_exchange\nrabbitmq_management\n"
            fi
            exit 0
        fi
        if [[ "$body" == *"redis-cli ping"* ]]; then
            case "$scenario" in
                redis-noauth) echo "PONG" ;;
                redis-unreachable) echo "Error: no such container" >&2; exit 1 ;;
                *) echo "NOAUTH Authentication required." ;;
            esac
            exit 0
        fi
        if [[ "$body" == *"rabbitmqctl list_queues"* ]]; then
            if [[ "$scenario" == "queue-zero" ]]; then
                printf "asterisk.call.request\t0\nasterisk.conference.request\t1\nasterisk.registrar.request\t1\n"
            else
                printf "asterisk.call.request\t1\nasterisk.conference.request\t1\nasterisk.registrar.request\t1\n"
            fi
            exit 0
        fi
        exit 0
    fi
    if [[ "$1" == "ps" ]]; then
        shift
        args="$*"
        stack_down="false"
        [[ "$scenario" == "stack-down" ]] && stack_down="true"
        if [[ "$args" == "--status running -q" ]]; then
            [[ "$stack_down" == "true" ]] && exit 0
            printf "cid1\ncid2\ncid3\ncid4\n"
            exit 0
        fi
        if [[ "$args" == "--status running -q "* ]]; then
            svc="${args##* }"
            [[ "$stack_down" == "true" ]] && exit 0
            if [[ "$svc" == "coredns" && "$scenario" == "coredns-down" ]]; then exit 0; fi
            echo "cid_$svc"
            exit 0
        fi
        if [[ "$args" == *"{{.Service}}"* ]]; then
            [[ "$stack_down" == "true" ]] && exit 0
            printf "db\nredis\nrabbitmq\ncoredns\nkamailio\nrtpengine\napi-manager\nsquare-admin\nsquare-meet\nsquare-talk\nregistrar-manager\nasterisk-call\nasterisk-call-proxy\nasterisk-conference\nasterisk-conference-proxy\nasterisk-registrar\nasterisk-registrar-proxy\n"
            exit 0
        fi
        if [[ "$args" == "-a "* ]]; then
            if [[ "$scenario" == "containers-bad" ]]; then
                printf "voipbin-db\trunning\tUp 5 minutes (healthy)\nrabbitmq-1\texited\tExited (1) 2 minutes ago\nvoipbin-kamailio\trunning\tUp 5 minutes\n"
            else
                printf "voipbin-db\trunning\tUp 5 minutes (healthy)\nrabbitmq-1\trunning\tUp 5 minutes\nvoipbin-kamailio\trunning\tUp 5 minutes\nvoipbin-registrar-mgr\trunning\tUp 5 minutes\n"
            fi
            exit 0
        fi
        if [[ "$args" == "-q "* ]]; then
            svc="${args#-q }"
            case "$svc" in
                db) [[ "$scenario" == "db-missing" ]] && exit 0; echo "dbcid" ;;
                asterisk-call)
                    if [[ "$scenario" == "netns-owner-recreated" ]]; then
                        echo "owner_call_new"
                    else
                        echo "owner_call"
                    fi ;;
                asterisk-conference) echo "owner_conference" ;;
                asterisk-registrar) echo "owner_registrar" ;;
                asterisk-call-proxy) echo "proxy_call" ;;
                asterisk-conference-proxy) echo "proxy_conference" ;;
                asterisk-registrar-proxy) echo "proxy_registrar" ;;
                *) echo "cid_$svc" ;;
            esac
            exit 0
        fi
        exit 0
    fi
    exit 0
fi
exit 1'
}

# =============================================================================
# Healthy fixture bundles
# =============================================================================

setup_healthy_internal() {
    make_internal_env
    seed_selfsigned_cert 90 voipbin.test
    touch "$PROJECT_DIR/.test_data_initialized"
    echo "nameserver 127.0.0.1" > "$RESOLV_FIXTURE"
    stub_docker_doctor healthy
    stub_dig_doctor "192.168.1.100" "192.168.1.108"
    stub_ss_running_internal
    stub_ip "192.168.1.100" yes
    stub_df 209715200
    stub_id "tester adm docker"
}

setup_healthy_external() {
    make_external_env
    seed_byo_cert example.com
    touch "$PROJECT_DIR/.test_data_initialized"
    echo "nameserver 8.8.8.8" > "$RESOLV_FIXTURE"
    stub_docker_doctor healthy "reg.example.com"
    stub_dig_doctor "203.0.113.10" "203.0.113.11"
    stub_ss_quiet
    stub_ip "203.0.113.10" yes
    stub_df 209715200
    stub_id "tester adm docker"
    # the hook-webhook check must never reach the network from a test
    mock_command_script "curl" 'echo -n 500'
}

# =============================================================================
# Stage awareness + early abort (design §4, §6; §8 item 8)
# =============================================================================

@test "pre-install stage: prerequisites run, env-file fails with init FIX, later checks skip, exit 1" {
    rm -f "$PROJECT_DIR/.env"
    stub_docker_doctor healthy
    stub_ss_quiet
    stub_ip "192.168.1.100" yes
    stub_df 209715200
    stub_id "tester adm docker"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR docker: pass'* ]]
    [[ "$output" == *'DOCTOR env-file: fail'* ]]
    [[ "$output" == *'FIX env-file: ./scripts/init.sh --yes'* ]]
    [[ "$output" == *'DOCTOR domain-mode: skip no .env'* ]]
    [[ "$output" == *'DOCTOR certs: skip no .env'* ]]
    [[ "$output" == *'DOCTOR containers: skip no .env'* ]]
    # the summary references the external-mode init variant
    [[ "$output" == *'--mode external'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_DOCTOR:\ status=fail\ passed=[0-9]+\ failed=[1-9][0-9]*\ warned=[0-9]+\ mode=unknown$ ]]
}

@test "missing common.sh aborts with status=error reason and exit 2" {
    cp "$SCRIPTS_DIR/doctor.sh" "$TEST_TEMP_DIR/doctor.sh"

    run bash "$TEST_TEMP_DIR/doctor.sh"

    [[ "$status" -eq 2 ]]
    [[ "$output" == *'VOIPBIN_DOCTOR: status=error reason="common.sh missing"'* ]]
}

@test "pre-start stage: install state runs, every runtime check skips stack not running" {
    make_internal_env
    seed_selfsigned_cert
    echo "nameserver 127.0.0.1" > "$RESOLV_FIXTURE"
    stub_docker_doctor stack-down
    stub_dig_doctor "192.168.1.100" "192.168.1.108"
    stub_ss_quiet
    stub_ip "192.168.1.100" yes
    stub_df 209715200
    stub_id "tester adm docker"

    run_doctor

    [[ "$output" == *'DOCTOR env-file: pass'* ]]
    for name in containers exposure redis-auth rabbitmq-plugin queue-consumers proxy-netns database realm test-data; do
        [[ "$output" == *"DOCTOR $name: skip stack not running"* ]]
    done
    # coredns clause fails with the container-only remedy while resolv.conf is fine
    [[ "$output" == *'DOCTOR dns-internal: fail'* ]]
    [[ "$output" == *'FIX dns-internal: docker compose up -d coredns'* ]]
}

# =============================================================================
# All-pass runs + final-line grammar (design §8 items 1, 7b)
# =============================================================================

@test "healthy internal all-pass: every check passes, exit 0, only komodo-adoption warns, mode=internal" {
    setup_healthy_internal

    run_doctor

    [[ "$status" -eq 0 ]]
    for name in docker docker-group compose-version tools ports disk-space \
                env-file domain-mode compose-profiles dns-internal certs \
                certs-env-sync voip-interfaces compose-network containers \
                exposure redis-auth rabbitmq-plugin queue-consumers proxy-netns database realm test-data; do
        [[ "$output" == *"DOCTOR $name: pass"* ]]
    done
    # TLS_MODE=selfsigned: SAN/issuer clauses are skipped, noted in the detail
    [[ "$output" == *'selfsigned'* ]]
    [[ "$output" == *'DOCTOR dns-external: skip'* ]]
    # A pre-existing install (no Komodo files) gets the one adoption note
    [[ "$output" == *'DOCTOR komodo-adoption: warn'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_DOCTOR:\ status=pass\ passed=[0-9]+\ failed=0\ warned=1\ mode=internal$ ]]
}

@test "healthy external all-pass: mode-appropriate checks, exit 0, only komodo-adoption warns, mode=external" {
    setup_healthy_external

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR dns-external: pass'* ]]
    [[ "$output" == *'DOCTOR dns-internal: skip'* ]]
    [[ "$output" == *'DOCTOR certs: pass'* ]]
    [[ "$output" == *'DOCTOR komodo-adoption: warn'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ ^VOIPBIN_DOCTOR:\ status=pass\ passed=[0-9]+\ failed=0\ warned=1\ mode=external$ ]]
}

# =============================================================================
# Output grammar + counter semantics (design §3; §8 item 9)
# =============================================================================


# =============================================================================
# Data service exposure and Redis authentication
# =============================================================================

@test "exposure: ports published on all interfaces warn (IPv4 and IPv6 lines), exit stays 0" {
    setup_healthy_internal
    echo "0.0.0.0" > "$TEST_TEMP_DIR/port_addr"

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR exposure: warn listening beyond loopback: 0.0.0.0:3306'* ]]
    [[ "$output" == *'0.0.0.0:6379'* ]]
    [[ "$output" == *'0.0.0.0:5672'* ]]
    [[ "$output" == *'FIX exposure: see README.md'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" =~ failed=0\ warned=2\  ]]
}

@test "exposure: loopback is judged without ss (docker port decides, so a daemon without userland-proxy is covered)" {
    setup_healthy_internal   # the ss stub shows no data port at all

    run_doctor

    [[ "$output" == *'DOCTOR exposure: pass'* ]]
}

@test "exposure: a deliberate DATA_BIND_ADDRESS is not reported for db, redis and amqp, but the management UI still is" {
    setup_healthy_internal
    echo "DATA_BIND_ADDRESS=10.0.0.5" >> "$PROJECT_DIR/.env"
    echo "10.0.0.5" > "$TEST_TEMP_DIR/port_addr"
    run_doctor
    [[ "$output" == *'DOCTOR exposure: pass'* ]]

    echo "10.0.0.5" > "$TEST_TEMP_DIR/port_ui_addr"
    run_doctor
    [[ "$output" == *'DOCTOR exposure: warn listening beyond loopback: 10.0.0.5:15672'* ]]

    # a wildcard bind is not the configured address
    echo "0.0.0.0" > "$TEST_TEMP_DIR/port_addr"
    echo "127.0.0.1" > "$TEST_TEMP_DIR/port_ui_addr"
    run_doctor
    [[ "$output" == *'DOCTOR exposure: warn'* ]]
}

@test "exposure: DATA_BIND_ADDRESS=0.0.0.0 matches the wildcard IPv4 and IPv6 lines" {
    setup_healthy_internal
    echo "DATA_BIND_ADDRESS=0.0.0.0" >> "$PROJECT_DIR/.env"
    echo "0.0.0.0" > "$TEST_TEMP_DIR/port_addr"

    run_doctor

    [[ "$output" == *'DOCTOR exposure: pass'* ]]
}

@test "exposure: rtpengine control ports on the host network are judged from ss, by process name" {
    setup_healthy_internal
    stub_ss 'udp   UNCONN 0      0      0.0.0.0:22222      0.0.0.0:*  users:(("rtpengine",pid=7,fd=9))
tcp   LISTEN 0      128    0.0.0.0:9101       0.0.0.0:*  users:(("rtpengine",pid=7,fd=10))'

    run_doctor

    [[ "$output" == *'DOCTOR exposure: warn listening beyond loopback: 0.0.0.0:22222 0.0.0.0:9101'* ]]

    # the same ports held by a different process are not ours
    stub_ss 'tcp   LISTEN 0      128    0.0.0.0:9101       0.0.0.0:*  users:(("someotherd",pid=8,fd=3))'
    run_doctor
    [[ "$output" == *'DOCTOR exposure: pass'* ]]

    # loopback, including the IPv4-mapped spelling (built in two pieces: it is not typed as one literal), is fine
    local mapped='[::''ffff:127.0.0.1]'
    stub_ss "udp   UNCONN 0      0      127.0.0.1:22222    0.0.0.0:*  users:((\"rtpengine\",pid=7,fd=9))
tcp   LISTEN 0      128    ${mapped}:9101  [::]:*  users:((\"rtpengine\",pid=7,fd=10))"
    run_doctor
    [[ "$output" == *'DOCTOR exposure: pass'* ]]

    # IPv6 loopback
    stub_ss 'udp   UNCONN 0      0      [::1]:22222        [::]:*  users:(("rtpengine",pid=7,fd=9))
tcp   LISTEN 0      128    [::1]:9101         [::]:*  users:(("rtpengine",pid=7,fd=10))'
    run_doctor
    [[ "$output" == *'DOCTOR exposure: pass'* ]]

    # and an IPv6 wildcard is exposed
    stub_ss 'tcp   LISTEN 0      128    [::]:9101          [::]:*  users:(("rtpengine",pid=7,fd=10))'
    run_doctor
    [[ "$output" == *'DOCTOR exposure: warn listening beyond loopback: [::]:9101'* ]]
}

@test "exposure and redis-auth skip when the stack is not running" {
    setup_healthy_internal
    stub_docker_doctor stack-down

    run_doctor

    [[ "$output" == *'DOCTOR exposure: skip stack not running'* ]]
    [[ "$output" == *'DOCTOR redis-auth: skip stack not running'* ]]
}

@test "redis-auth: a redis that answers PING without credentials warns, one that answers NOAUTH passes" {
    setup_healthy_internal
    run_doctor
    [[ "$output" == *'DOCTOR redis-auth: pass'* ]]

    stub_docker_doctor redis-noauth
    run_doctor
    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR redis-auth: warn redis accepts unauthenticated commands'* ]]
    [[ "$output" == *'FIX redis-auth: add REDIS_PASSWORD to .env'* ]]

    stub_docker_doctor redis-unreachable
    run_doctor
    [[ "$output" == *'DOCTOR redis-auth: skip cannot ask redis'* ]]
}

@test "redis-auth: the probe runs without REDISCLI_AUTH so the container's own credentials cannot answer for it" {
    setup_healthy_internal
    cp "$MOCK_BIN_DIR/docker" "$MOCK_BIN_DIR/docker.real"
    mock_command_script "docker" 'echo "$*" >> "'"$TEST_TEMP_DIR"'/docker_calls.log"; exec "'"$MOCK_BIN_DIR"'/docker.real" "$@"'

    run_doctor

    grep -q "unset REDISCLI_AUTH; exec redis-cli ping" "$TEST_TEMP_DIR/docker_calls.log"
}

@test "grammar: every DOCTOR/FIX line matches the contract and counters exclude skips" {
    setup_healthy_internal

    run_doctor

    [[ "$status" -eq 0 ]]
    local bad="" line
    while IFS= read -r line; do
        if [[ "$line" == DOCTOR\ * ]] && \
           ! [[ "$line" =~ ^DOCTOR\ [a-z-]+:\ (pass|fail|warn|skip)($|\ ) ]]; then
            bad+="$line"$'\n'
        fi
        if [[ "$line" == FIX\ * ]] && ! [[ "$line" =~ ^FIX\ [a-z-]+:\ .+$ ]]; then
            bad+="$line"$'\n'
        fi
    done <<< "$output"
    [[ -z "$bad" ]]

    # skip lines exist and increment no counter: the final-line counts must
    # equal the per-status DOCTOR line counts exactly
    local n_pass n_fail n_warn n_skip last_line
    n_pass=$(grep -c '^DOCTOR [a-z-]*: pass' <<< "$output" || true)
    n_fail=$(grep -c '^DOCTOR [a-z-]*: fail' <<< "$output" || true)
    n_warn=$(grep -c '^DOCTOR [a-z-]*: warn' <<< "$output" || true)
    n_skip=$(grep -c '^DOCTOR [a-z-]*: skip' <<< "$output" || true)
    [[ "$n_skip" -gt 0 ]]
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" == *"passed=$n_pass "* ]]
    [[ "$last_line" == *"failed=$n_fail "* ]]
    [[ "$last_line" == *"warned=$n_warn "* ]]
}

@test "every compose invocation runs with the .env COMPOSE_PROFILES (identical env)" {
    setup_healthy_internal

    run_doctor

    [[ -f "$TEST_TEMP_DIR/compose_env.log" ]]
    [[ "$(sort -u "$TEST_TEMP_DIR/compose_env.log")" == "COMPOSE_PROFILES=internal-dns" ]]
}

# =============================================================================
# Docker-availability gating (design §4; §8 item 2)
# =============================================================================

@test "stopped docker daemon: docker fails with FIX, dependents skip instead of cascade-failing" {
    make_internal_env
    seed_selfsigned_cert
    echo "nameserver 127.0.0.1" > "$RESOLV_FIXTURE"
    stub_docker_doctor daemon-down
    stub_dig_doctor "192.168.1.100" "192.168.1.108"
    stub_ss_quiet
    stub_ip "192.168.1.100" yes
    stub_df 209715200
    stub_id "tester adm docker"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR docker: fail'* ]]
    [[ "$output" == *'FIX docker: sudo systemctl start docker'* ]]
    [[ "$output" == *'DOCTOR compose-version: skip docker unavailable'* ]]
    [[ "$output" == *'DOCTOR compose-network: skip docker unavailable'* ]]
    for name in containers exposure redis-auth rabbitmq-plugin queue-consumers proxy-netns database realm test-data; do
        [[ "$output" == *"DOCTOR $name: skip docker unavailable"* ]]
    done
    # FIX lines appear exactly once; the summary re-list is indented, non-FIX
    [[ "$(grep -c '^FIX docker: ' <<< "$output")" -eq 1 ]]
    [[ "$output" == *'  [docker] sudo systemctl start docker'* ]]
}

# =============================================================================
# macOS gating (design §4): Linux-only probes skip, everything else runs
# =============================================================================

@test "macos: ports, voip-interfaces and proxy-netns skip as unsupported, rest runs" {
    setup_healthy_internal
    mock_uname "Darwin"

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR ports: skip unsupported on macos'* ]]
    [[ "$output" == *'DOCTOR voip-interfaces: skip unsupported on macos'* ]]
    [[ "$output" == *'DOCTOR proxy-netns: skip unsupported on macos'* ]]
    [[ "$output" == *'DOCTOR dns-internal: pass'* ]]
    [[ "$output" == *'DOCTOR containers: pass'* ]]
}

# =============================================================================
# Category 1 - prerequisites (design §5)
# =============================================================================

@test "compose version below 2.24.4 fails with the upgrade prescription" {
    setup_healthy_internal
    stub_docker_doctor old-compose

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR compose-version: fail'* ]]
    [[ "$output" == *'FIX compose-version: upgrade docker compose to >= 2.24.4'* ]]
}

@test "pre-install foreign wildcard listener on port 53 fails ports with the lsof prescription" {
    rm -f "$PROJECT_DIR/.env"
    stub_docker_doctor healthy
    stub_ss 'udp   UNCONN 0      0      127.0.0.53%lo:53   0.0.0.0:*  users:(("systemd-resolve",pid=1,fd=1))
udp   UNCONN 0      0      0.0.0.0:53         0.0.0.0:*  users:(("dnsmasq",pid=5,fd=4))'
    stub_ip "192.168.1.100" yes
    stub_df 209715200
    stub_id "tester adm docker"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR ports: fail'* ]]
    [[ "$output" == *'dnsmasq'* ]]
    [[ "$output" == *'FIX ports: sudo lsof -i :53'* ]]
}

@test "external + WEB_REVERSE_PROXY=true: foreign listener on 443 fails ports (VOIP-1325)" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    stub_ss 'tcp   LISTEN 0      128    0.0.0.0:443        0.0.0.0:*  users:(("nginx",pid=5,fd=4))'

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR ports: fail'* ]]
    [[ "$output" == *'nginx'* ]]
    [[ "$output" == *'FIX ports: sudo lsof -i :443'* ]]
}

@test "external + WEB_REVERSE_PROXY=true: passes and lists 80/443 in the checked-ports message" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR ports: pass no conflicting listeners on 53 5060 5061 8443 3003-3005 80 443'* ]]
}

@test "external without WEB_REVERSE_PROXY: a listener on 443 is not our business, ports passes" {
    setup_healthy_external
    stub_ss 'tcp   LISTEN 0      128    0.0.0.0:443        0.0.0.0:*  users:(("nginx",pid=5,fd=4))'

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR ports: pass'* ]]
    [[ "$output" != *'DOCTOR ports: fail'* ]]
}

@test "external + WEB_REVERSE_PROXY=true: a foreign listener on HOST_EXTERNAL_IP:443 (not just wildcard) fails ports (review round 1 of NOJIRA-Fix-web-proxy-port-bind-conflict)" {
    # web-proxy binds \${HOST_EXTERNAL_IP:-0.0.0.0}:80/443 (docker-compose.yml),
    # not a hardcoded wildcard, so a foreign listener sitting specifically on
    # HOST_EXTERNAL_IP is the real conflict class post-fix and must be caught
    # exactly like the wildcard case already is.
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    # setup_healthy_external's HOST_EXTERNAL_IP is 203.0.113.10
    stub_ss 'tcp   LISTEN 0      128    203.0.113.10:443   0.0.0.0:*  users:(("nginx",pid=5,fd=4))'

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR ports: fail'* ]]
    [[ "$output" == *'nginx'* ]]
    [[ "$output" == *'FIX ports: sudo lsof -i :443'* ]]
}

@test "external + WEB_REVERSE_PROXY=true: a listener on KAMAILIO_EXTERNAL_IP:443 is not a conflict, ports passes (review round 1 of NOJIRA-Fix-web-proxy-port-bind-conflict)" {
    # This is the exact production scenario that caused the live outage this
    # fix addresses: Kamailio (network_mode: host) binds its own dedicated
    # KAMAILIO_EXTERNAL_IP:443 for WSS. After binding web-proxy to
    # HOST_EXTERNAL_IP instead of a 0.0.0.0 wildcard, that is a genuinely
    # different address and must NOT be flagged as a conflict.
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    # setup_healthy_external's KAMAILIO_EXTERNAL_IP is 203.0.113.11
    stub_ss 'tcp   LISTEN 0      128    203.0.113.11:443   0.0.0.0:*  users:(("kamailio",pid=5,fd=4))'

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR ports: pass'* ]]
    [[ "$output" != *'DOCTOR ports: fail'* ]]
}

@test "disk space below the warn threshold warns without failing the run" {
    setup_healthy_internal
    stub_df 10485760

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR disk-space: warn'* ]]
    [[ "$output" == *'FIX disk-space:'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" == *'status=pass'* ]]
    # disk-space plus the komodo-adoption note of a pre-existing install
    [[ "$last_line" == *'warned=2'* ]]
}

@test "disk space below the minimum fails with the prune prescription" {
    setup_healthy_internal
    stub_df 2097152

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR disk-space: fail'* ]]
    [[ "$output" == *'docker system prune'* ]]
}

# =============================================================================
# Category 2 - install state (design §5; §8 items 3, 4, 7)
# =============================================================================

@test "commented-out resolv.conf nameserver line fails dns-internal with the setup-host FIX" {
    setup_healthy_internal
    printf '#nameserver 127.0.0.1\nnameserver 8.8.8.8\n' > "$RESOLV_FIXTURE"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR dns-internal: fail'* ]]
    [[ "$output" == *'FIX dns-internal: sudo ./scripts/setup-host.sh'* ]]
}

@test "coredns container down with healthy resolv.conf prescribes only the container restart" {
    setup_healthy_internal
    stub_docker_doctor coredns-down

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR dns-internal: fail'* ]]
    [[ "$output" == *'FIX dns-internal: docker compose up -d coredns'* ]]
}

@test "expired certificate fails the certs check" {
    setup_healthy_internal
    rm -f "$CERTS_DIR/api/cert.pem" "$CERTS_DIR/api/privkey.pem"
    # Capability-probed expired-cert fixture (design §8 item 4): -not_after
    # (OpenSSL 3.4+, never version-gate it) or a PATH-stubbed openssl that
    # fails -checkend for this one test.
    if openssl req -help 2>&1 | grep -q not_after; then
        openssl req -x509 -nodes -newkey rsa:2048 \
            -not_before 20200101000000Z -not_after 20200201000000Z \
            -keyout "$CERTS_DIR/api/privkey.pem" -out "$CERTS_DIR/api/cert.pem" \
            -subj "/CN=voipbin.test" 2>/dev/null
    else
        openssl req -x509 -nodes -newkey rsa:2048 -days 90 \
            -keyout "$CERTS_DIR/api/privkey.pem" -out "$CERTS_DIR/api/cert.pem" \
            -subj "/CN=voipbin.test" 2>/dev/null
        local real_openssl
        real_openssl=$(command -v openssl)
        mock_command_script "openssl" '
if [[ "$*" == *"-checkend"* ]]; then exit 1; fi
exec "'"$real_openssl"'" "$@"'
    fi
    # re-sync the four env vars to the new fixture files
    sed -i '/_SSL_.*_BASE64=/d' "$PROJECT_DIR/.env"
    sync_cert_env

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR certs: fail'* ]]
    [[ "$output" == *'expired'* ]]
    [[ "$output" == *'FIX certs:'* ]]
}

@test "near-expiry certificate warns with a FIX and does not affect the exit code" {
    setup_healthy_internal
    rm -f "$CERTS_DIR/api/cert.pem" "$CERTS_DIR/api/privkey.pem"
    seed_selfsigned_cert 5 voipbin.test
    sed -i '/_SSL_.*_BASE64=/d' "$PROJECT_DIR/.env"
    sync_cert_env

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR certs: warn'* ]]
    [[ "$output" == *'FIX certs:'* ]]
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" == *'status=pass'* ]]
}

@test "mkcert wildcard SAN satisfies api.<domain> and the CAROOT issuer matches" {
    setup_healthy_internal
    rm -f "$CERTS_DIR/api/cert.pem" "$CERTS_DIR/api/privkey.pem"
    sed -i -e 's/^TLS_MODE=.*/TLS_MODE=mkcert/' -e '/_SSL_.*_BASE64=/d' "$PROJECT_DIR/.env"
    seed_mkcert_cert

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR certs: pass'* ]]
}

@test "certs-env-sync fails when the .env base64 vars drift from certs/api" {
    setup_healthy_internal
    sed -i 's/^API_SSL_CERT_BASE64=.*/API_SSL_CERT_BASE64=c3RhbGU=/' "$PROJECT_DIR/.env"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR certs-env-sync: fail'* ]]
    [[ "$output" == *'API_SSL_CERT_BASE64'* ]]
    [[ "$output" == *'FIX certs-env-sync:'* ]]
}

@test "stale internal .env without COMPOSE_PROFILES key fails domain-mode and compose-profiles" {
    setup_healthy_internal
    sed -i '/^COMPOSE_PROFILES=/d' "$PROJECT_DIR/.env"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR domain-mode: fail'* ]]
    [[ "$output" == *'DOCTOR compose-profiles: fail COMPOSE_PROFILES is missing from .env, add the line COMPOSE_PROFILES=internal-dns to it'* ]]
}

@test "invalid DOMAIN_MODE clamps the final line to mode=unknown and both dns checks skip truthfully" {
    setup_healthy_internal
    sed -i 's/^DOMAIN_MODE=.*/DOMAIN_MODE=garbage/' "$PROJECT_DIR/.env"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR domain-mode: fail'* ]]
    # neither mode-specific skip may claim the OTHER mode is active
    [[ "$output" == *'DOCTOR dns-internal: skip domain mode invalid'* ]]
    [[ "$output" == *'DOCTOR dns-external: skip domain mode invalid'* ]]
    # pinned grammar: mode=<internal|external|unknown>, never the garbage value
    local last_line
    last_line=$(echo "$output" | tail -1)
    [[ "$last_line" == *'mode=unknown'* ]]
    [[ "$last_line" != *'mode=garbage'* ]]
}

@test "empty TLS_MODE skips the SAN/issuer clauses instead of false-failing a legacy install" {
    setup_healthy_internal
    sed -i '/^TLS_MODE=/d' "$PROJECT_DIR/.env"

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR certs: pass'* ]]
    [[ "$output" == *'TLS_MODE unset'* ]]
    [[ "$output" != *'certificate is self-signed'* ]]
}

@test "missing voip macvlan interfaces fail with the setup-voip-network prescription" {
    setup_healthy_internal
    stub_ip "192.168.1.100" no

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR voip-interfaces: fail'* ]]
    [[ "$output" == *'FIX voip-interfaces: sudo ./scripts/setup-voip-network.sh'* ]]
}

# --- VOIP-1331 review round 4, MEDIUM: check_voip_interfaces() must
# distinguish its three distinct failure reasons (missing / still legacy
# macvlan / orphaned bridge peer) in the detail line, not default to
# "still legacy macvlan" for a case that isn't - the wrong diagnosis is
# what made the original VOIP-1331 bug take so long to track down. ---

@test "legacy macvlan voip interfaces fail with a macvlan-specific detail, not a generic message" {
    setup_healthy_internal
    mock_command_script "ip" '
if [[ "$1" == "route" && "$2" == "get" ]]; then
    echo "8.8.8.8 via 192.168.1.1 dev eth0 src 192.168.1.100 uid 1000"
    exit 0
fi
if [[ "$1" == "link" && "$2" == "show" ]]; then
    echo "5: $3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500"
    exit 0
fi
if [[ "$1" == "-d" && "$2" == "link" && "$3" == "show" ]]; then
    echo "macvlan mode bridge"
    exit 0
fi
exit 0'

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR voip-interfaces: fail still legacy macvlan interfaces (VOIP-1331): kamailio-int rtpengine-int'* ]]
    [[ "$output" != *'orphaned'* ]]
}

@test "orphaned veth bridge peer fails with an orphan-specific detail, not the legacy-macvlan message" {
    setup_healthy_internal
    mock_command_script "ip" '
if [[ "$1" == "route" && "$2" == "get" ]]; then
    echo "8.8.8.8 via 192.168.1.1 dev eth0 src 192.168.1.100 uid 1000"
    exit 0
fi
if [[ "$1" == "link" && "$2" == "show" ]]; then
    case "$3" in
        kamailio-br|rtpengine-br) echo "5: $3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500" ;;
        *) echo "5: $3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500" ;;
    esac
    exit 0
fi
if [[ "$1" == "-d" && "$2" == "link" && "$3" == "show" ]]; then
    exit 0
fi
exit 0'

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR voip-interfaces: fail bridge-side veth peer not enslaved'* ]]
    [[ "$output" != *'legacy macvlan'* ]]
}

@test "external DNS diff lists every missing or mismatched record" {
    setup_healthy_external
    stub_dig_doctor "203.0.113.10" "203.0.113.11" broken

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR dns-external: fail'* ]]
    [[ "$output" == *'api.example.com expected 203.0.113.10 got 198.51.100.99'* ]]
    [[ "$output" == *'sip.example.com expected 203.0.113.11 got 198.51.100.98'* ]]
    [[ "$output" == *'conference.example.com expected 203.0.113.11 got NXDOMAIN'* ]]
    [[ "$output" == *'DNS runbook'* ]]
    [[ "$output" == *'sudo ./voipbin dns'* ]]
    # diff lines attach to their check: they print AFTER the DOCTOR/FIX pair
    local doctor_ln first_diff_ln
    doctor_ln=$(grep -n '^DOCTOR dns-external: fail' <<< "$output" | head -1 | cut -d: -f1)
    first_diff_ln=$(grep -n 'api.example.com expected' <<< "$output" | head -1 | cut -d: -f1)
    [[ "$first_diff_ln" -gt "$doctor_ln" ]]
}

@test "external DNS record set containing the expected IP among extras counts as matched" {
    setup_healthy_external
    # expected IP is deliberately NOT the first answer (round-robin ordering)
    stub_dig_doctor "203.0.113.10" "203.0.113.11" multi-ok

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR dns-external: pass'* ]]
}

@test "external DNS mismatch with multiple wrong A records lists the full answer set" {
    setup_healthy_external
    stub_dig_doctor "203.0.113.10" "203.0.113.11" multi-wrong

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR dns-external: fail'* ]]
    [[ "$output" == *'api.example.com expected 203.0.113.10 got 198.51.100.1,198.51.100.2'* ]]
}

# =============================================================================
# Category 3 - runtime pathology (design §5; §8 items 5, 6)
# =============================================================================

@test "disabled rabbitmq delayed_message plugin fails with the restart prescription" {
    setup_healthy_internal
    stub_docker_doctor plugin-disabled

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR rabbitmq-plugin: fail'* ]]
    [[ "$output" == *'FIX rabbitmq-plugin: docker compose restart rabbitmq'* ]]
    [[ "$output" == *'docker compose logs rabbitmq'* ]]
}

@test "zero-consumer queue with Up proxy fails with the exact proxy-restart prescription" {
    setup_healthy_internal
    stub_docker_doctor queue-zero

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR queue-consumers: fail'* ]]
    [[ "$output" == *'asterisk.call.request'* ]]
    [[ "$output" == *'FIX queue-consumers: docker compose restart asterisk-call-proxy asterisk-conference-proxy asterisk-registrar-proxy'* ]]
}

@test "exited container fails the containers check naming it and surfacing the last error line" {
    setup_healthy_internal
    stub_docker_doctor containers-bad

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR containers: fail'* ]]
    [[ "$output" == *'rabbitmq-1'* ]]
    [[ "$output" == *'plugin download failed'* ]]
    [[ "$output" == *'FIX containers: docker compose logs --tail 50'* ]]
    # last-error lines attach to their check: they print AFTER the DOCTOR/FIX pair
    local doctor_ln err_ln
    doctor_ln=$(grep -n '^DOCTOR containers: fail' <<< "$output" | head -1 | cut -d: -f1)
    err_ln=$(grep -n 'plugin download failed' <<< "$output" | head -1 | cut -d: -f1)
    [[ "$err_ln" -gt "$doctor_ln" ]]
}

@test "proxy-netns fails when the owner was recreated under the proxy" {
    setup_healthy_internal
    stub_docker_doctor netns-owner-recreated

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR proxy-netns: fail'* ]]
    [[ "$output" == *'recreated'* ]]
    [[ "$output" == *'FIX proxy-netns: sudo ./voipbin restart asterisk-call'* ]]
}

@test "proxy-netns fails when the owner restarted after the proxy (epoch comparison)" {
    setup_healthy_internal
    stub_docker_doctor netns-owner-restarted

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR proxy-netns: fail'* ]]
    [[ "$output" == *'restarted after'* ]]
    [[ "$output" == *'FIX proxy-netns: sudo ./voipbin restart asterisk-call'* ]]
}

@test "empty schema fails the database check with the migrate prescription" {
    setup_healthy_internal
    stub_docker_doctor db-empty

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR database: fail'* ]]
    [[ "$output" == *'FIX database: ./scripts/start.sh'* ]]
}

# --- database check: service version tables (applied, missing, dirty) ---

# Writes the schema probe files for an install. $1 = comma list
# of services to leave unapplied, $2 = comma list of services to mark dirty.
write_service_owned_schema() {
    load_common
    local missing="$1" dirty="$2" e svc
    : > "$TEST_TEMP_DIR/schema_listing"
    : > "$TEST_TEMP_DIR/schema_status"
    for e in "${SERVICE_SCHEMA_TABLES[@]}"; do
        svc="${e#*:}"
        echo "${e%%:*}" >> "$TEST_TEMP_DIR/schema_listing"
        if [[ ",$missing," == *",$svc,"* ]]; then continue; fi
        if [[ ",$dirty," == *",$svc,"* ]]; then
            printf '%s\t1\t1\n' "${e%%:*}" >> "$TEST_TEMP_DIR/schema_status"
        else
            printf '%s\t1\t0\n' "${e%%:*}" >> "$TEST_TEMP_DIR/schema_status"
        fi
    done
}

@test "database check passes when all 29 services are applied" {
    setup_healthy_internal
    stub_docker_doctor healthy
    write_service_owned_schema "" ""

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR database: pass'* ]]
    [[ "$output" == *'service migrations applied for all 29 services'* ]]
}

@test "database check lists the services whose migrations are missing" {
    setup_healthy_internal
    stub_docker_doctor healthy
    write_service_owned_schema "tag-manager,billing-manager" ""

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR database: fail'* ]]
    [[ "$output" == *'services=billing-manager,tag-manager'* ]]
    [[ "$output" == *'FIX database: for each service in [billing-manager,tag-manager]'* ]]
    [[ "$output" == *'migrate status'* ]]
    [[ "$output" == *'docker compose logs'* ]]
}

@test "database check fails on a dirty version table and says it may be in progress" {
    setup_healthy_internal
    stub_docker_doctor healthy
    write_service_owned_schema "" "tag-manager"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR database: fail'* ]]
    [[ "$output" == *'dirty'* ]]
    [[ "$output" == *'services=tag-manager'* ]]
    [[ "$output" == *'retry shortly'* ]]
}

@test "database check fails when the asterisk alembic stream has no version row" {
    setup_healthy_internal
    stub_docker_doctor asterisk-row-missing
    write_service_owned_schema "" ""

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR database: fail'* ]]
    [[ "$output" == *'schema not initialized'* ]]
    [[ "$output" == *'asterisk alembic=none'* ]]
    [[ "$output" == *'FIX database: ./scripts/start.sh'* ]]
}

@test "database check reports 'cannot determine' (a failure) when the version-table query fails" {
    setup_healthy_internal
    stub_docker_doctor healthy
    write_service_owned_schema "" ""
    touch "$TEST_TEMP_DIR/schema_status_fail"

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR database: fail'* ]]
    [[ "$output" == *'cannot determine'* ]]
}

@test "database check still fails an empty schema first, whatever the version tables say" {
    setup_healthy_internal
    stub_docker_doctor db-empty
    write_service_owned_schema "" ""

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'schema not initialized'* ]]
    [[ "$output" == *'FIX database: ./scripts/start.sh'* ]]
}

@test "realm mismatch fails with the recreate remedy" {
    setup_healthy_internal
    stub_docker_doctor realm-mismatch

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR realm: fail'* ]]
    [[ "$output" == *'docker compose rm -fsv registrar-manager && docker compose up -d registrar-manager'* ]]
}

@test "stale test-data marker with an empty schema fails with the marker-removal prescription" {
    setup_healthy_internal
    stub_docker_doctor marker-stale

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'DOCTOR test-data: fail'* ]]
    [[ "$output" == *'FIX test-data: rm .test_data_initialized'* ]]
}

# =============================================================================
# Function-level tests via load_doctor_functions (design §6 helpers)
# =============================================================================

@test "load_doctor_functions: cert_san_covers matches wildcard SANs for single-label names only" {
    load_doctor_functions
    mkdir -p "$CERTS_DIR/api"
    openssl req -x509 -nodes -newkey rsa:2048 -days 90 \
        -keyout "$CERTS_DIR/api/privkey.pem" -out "$CERTS_DIR/api/cert.pem" \
        -subj "/CN=voipbin.test" \
        -addext 'subjectAltName=DNS:voipbin.test,DNS:*.voipbin.test' 2>/dev/null

    # wildcard *.voipbin.test satisfies the single-label api.voipbin.test
    cert_san_covers "$CERTS_DIR/api/cert.pem" "api.voipbin.test"
    # literal base name matches too
    cert_san_covers "$CERTS_DIR/api/cert.pem" "voipbin.test"
    # a two-label name under the wildcard is NOT satisfied
    run cert_san_covers "$CERTS_DIR/api/cert.pem" "a.b.voipbin.test"
    [[ "$status" -ne 0 ]]
}

@test "load_doctor_functions: doctor_result counters ignore skip, doctor_fix collects prescriptions" {
    load_doctor_functions
    CHECKS_PASSED=0; CHECKS_FAILED=0; CHECKS_WARNED=0; PRESCRIPTIONS=()

    run doctor_result demo skip "nothing to see"
    [[ "$output" == "DOCTOR demo: skip nothing to see" ]]

    doctor_result demo skip "nothing to see" > /dev/null
    doctor_result demo pass "fine" > /dev/null
    doctor_result demo warn "meh" > /dev/null
    doctor_result demo fail "broken" > /dev/null
    [[ "$CHECKS_PASSED" -eq 1 ]]
    [[ "$CHECKS_FAILED" -eq 1 ]]
    [[ "$CHECKS_WARNED" -eq 1 ]]

    run doctor_fix demo "run: something"
    [[ "$output" == "FIX demo: run: something" ]]
    doctor_fix demo "run: something" > /dev/null
    [[ "${#PRESCRIPTIONS[@]}" -eq 1 ]]
    [[ "${PRESCRIPTIONS[0]}" == "[demo] run: something" ]]
}

@test "load_doctor_functions: certs-env-sync skips when encoding fails instead of false-passing" {
    load_doctor_functions
    # .env has no *_SSL_*_BASE64 vars (all empty); if encoding also came back
    # empty, empty == empty would false-pass without the guard
    create_env_file "DOMAIN_MODE=internal" "COMPOSE_PROFILES=internal-dns"
    mkdir -p "$CERTS_DIR/api"
    printf 'dummy\n' > "$CERTS_DIR/api/cert.pem"
    printf 'dummy\n' > "$CERTS_DIR/api/privkey.pem"
    # openssl stub: base64 fails, everything else passes through (fall-through)
    local real_openssl
    real_openssl=$(command -v openssl)
    mock_command_script "openssl" '
if [[ "$1" == "base64" ]]; then exit 1; fi
exec "'"$real_openssl"'" "$@"'
    DOCTOR_STAGE="prestart"
    DOCTOR_MODE="internal"

    run check_certs_env_sync

    [[ "$output" == *'DOCTOR certs-env-sync: skip'* ]]
    [[ "$output" != *'DOCTOR certs-env-sync: pass'* ]]
}

@test "load_doctor_functions: certs-env-sync skips with an actionable detail when the key is unreadable" {
    # the root-owned 0600 privkey case on sudo-created installs; chmod 000
    # only blocks reads for non-root users
    [[ "$EUID" -eq 0 ]] && skip "requires a non-root test runner"
    load_doctor_functions
    create_env_file "DOMAIN_MODE=internal" "COMPOSE_PROFILES=internal-dns"
    mkdir -p "$CERTS_DIR/api"
    printf 'dummy\n' > "$CERTS_DIR/api/cert.pem"
    printf 'dummy\n' > "$CERTS_DIR/api/privkey.pem"
    chmod 000 "$CERTS_DIR/api/privkey.pem"
    DOCTOR_STAGE="prestart"
    DOCTOR_MODE="internal"

    run check_certs_env_sync

    [[ "$output" == *'DOCTOR certs-env-sync: skip'* ]]
    [[ "$output" == *'privkey.pem not readable unprivileged'* ]]
    [[ "$output" == *'sudo ./voipbin doctor'* ]]
    [[ "$output" != *'openssl base64 failed'* ]]
}

@test "load_doctor_functions: detect_stage distinguishes preinstall, prestart and running" {
    load_doctor_functions
    stub_docker_doctor healthy
    DOCTOR_DOCKER_OK=true
    DOCTOR_PROFILES="internal-dns"

    rm -f "$ENV_FILE"
    [[ "$(detect_stage)" == "preinstall" ]]

    create_env_file "DOMAIN_MODE=internal" "COMPOSE_PROFILES=internal-dns"
    [[ "$(detect_stage)" == "running" ]]

    stub_docker_doctor stack-down
    [[ "$(detect_stage)" == "prestart" ]]

    # docker unreachable: stage degrades to prestart, never errors
    DOCTOR_DOCKER_OK=false
    [[ "$(detect_stage)" == "prestart" ]]
}

# The marker only exists when the dev seed ran, so its absence is expected
# while VOIPBIN_SANDBOX_DEV_SEED is not true (start.sh skips the seed then).
# $1 is appended to .env as the VOIPBIN_SANDBOX_DEV_SEED line when non-empty.
test_data_without_marker() {
    setup_healthy_internal
    if [[ -n "${1:-}" ]]; then echo "VOIPBIN_SANDBOX_DEV_SEED=$1" >> "$PROJECT_DIR/.env"; fi
    rm -f "$PROJECT_DIR/.test_data_initialized"
    run_doctor
}

@test "schema present without the test-data marker warns without a FIX when the dev seed is on" {
    test_data_without_marker true

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR test-data: warn'* ]]
    [[ "$output" == *'start.sh will re-seed'* ]]
    ! grep -q '^FIX test-data:' <<< "$output"
}

@test "schema present without the test-data marker warns when the dev seed value is quoted true" {
    test_data_without_marker '"true"'

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR test-data: warn'* ]]
}

@test "schema present without the test-data marker passes when the dev seed is off" {
    local seed
    for seed in false True 1 ""; do
        test_data_without_marker "$seed"
        echo "dev seed value: '$seed'"

        [[ "$status" -eq 0 ]]
        [[ "$output" == *'DOCTOR test-data: pass dev seed is off'* ]]
        [[ "$output" != *'DOCTOR test-data: warn'* ]]
        [[ "$output" != *'start.sh will re-seed'* ]]
        ! grep -q '^FIX test-data:' <<< "$output"
    done
}

@test "load_doctor_functions: check_test_data passes with the dev seed off when .env is missing" {
    load_doctor_functions
    stub_docker_doctor healthy
    DOCTOR_DOCKER_OK=true
    DOCTOR_STAGE=running
    DOCTOR_PROFILES=""
    rm -f "$ENV_FILE" "$PROJECT_DIR/.test_data_initialized"

    run check_test_data

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR test-data: pass dev seed is off'* ]]
}

# =============================================================================
# Channel webhooks: port 8480 and the hook.<domain> check
# =============================================================================

stub_hook_curl() {
    mock_command_script "curl" '
echo "CURL:$*" >> "'"$TEST_TEMP_DIR"'/curl.log"
echo -n '"$1"
}

publish_hook_port() {
    printf 'services:\n  hook-manager:\n    ports:\n      - "127.0.0.1:8480:80"\n' > "$PROJECT_DIR/$1"
}

@test "hook-webhook passes on a 500 through web-proxy" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    stub_hook_curl 500

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR hook-webhook: pass https://hook.example.com/v1.0/conversation/ reaches hook-manager'* ]]
    local calls
    calls=$(cat "$TEST_TEMP_DIR/curl.log")
    run grep -E -- '(CURL:| )-[a-zA-Z]*k|--insecure' "$TEST_TEMP_DIR/curl.log"
    [[ "$status" -eq 1 ]]
}

@test "hook-webhook only warns when the address does not answer, exit status stays 0" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"

    local code
    for code in 000 200 404 502; do
        stub_hook_curl "$code"
        run_doctor
        [[ "$status" -eq 0 ]]
        [[ "$output" == *"DOCTOR hook-webhook: warn https://hook.example.com/v1.0/conversation/ -> $code"* ]]
        [[ "$output" == *'FIX hook-webhook: '* ]]
        [[ "$output" != *'DOCTOR hook-webhook: fail'* ]]
    done
}

@test "hook-webhook is skipped without the web reverse proxy" {
    setup_healthy_external
    stub_hook_curl 500

    run_doctor

    [[ "$output" == *'DOCTOR hook-webhook: skip WEB_REVERSE_PROXY is not enabled'* ]]
    [[ ! -f "$TEST_TEMP_DIR/curl.log" ]]
}

@test "a foreign listener on 127.0.0.1:8480 fails ports once the compose file publishes it" {
    setup_healthy_external
    publish_hook_port docker-compose.yml.dist
    stub_ss 'tcp   LISTEN 0      128    127.0.0.1:8480     0.0.0.0:*  users:(("nginx",pid=5,fd=4))'

    run_doctor

    [[ "$status" -eq 1 ]]
    [[ "$output" == *'FIX ports: sudo lsof -i :8480'* ]]
}

@test "port 8480 is not claimed when the live compose file does not publish it" {
    setup_healthy_external
    publish_hook_port docker-compose.yml.dist
    printf 'services:\n  hook-manager:\n    image: x\n' > "$PROJECT_DIR/docker-compose.yml"
    stub_ss 'tcp   LISTEN 0      128    127.0.0.1:8480     0.0.0.0:*  users:(("other",pid=5,fd=4))'

    run_doctor

    [[ "$output" == *'DOCTOR ports: pass'* ]]
    [[ "$output" != *' 8480'* ]]
}

@test "a listener on another address of port 8480 is not a conflict" {
    setup_healthy_external
    publish_hook_port docker-compose.yml
    stub_ss 'tcp   LISTEN 0      128    203.0.113.10:8480  0.0.0.0:*  users:(("other",pid=5,fd=4))'

    run_doctor

    [[ "$output" == *'DOCTOR ports: pass no conflicting listeners on'*' 8480'* ]]
}

@test "hook-webhook warns when the running conversation-manager has no webhook address" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    stub_hook_curl 500
    mv "$MOCK_BIN_DIR/docker" "$MOCK_BIN_DIR/docker.base"
    mock_command_script "docker" '
if [[ "$*" == *voipbin-conversation-mgr* && "$1" == inspect ]]; then echo "DATABASE_DSN=x"; exit 0; fi
exec "'"$MOCK_BIN_DIR"'/docker.base" "$@"'

    run_doctor

    [[ "$status" -eq 0 ]]
    [[ "$output" == *'DOCTOR hook-webhook: warn conversation-manager has no HOOK_PUBLIC_BASE_URL'* ]]
    [[ ! -f "$TEST_TEMP_DIR/curl.log" ]]
}

@test "hook-webhook passes when the running conversation-manager has the webhook address" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    stub_hook_curl 500
    mv "$MOCK_BIN_DIR/docker" "$MOCK_BIN_DIR/docker.base"
    mock_command_script "docker" '
if [[ "$*" == *voipbin-conversation-mgr* && "$1" == inspect ]]; then echo "HOOK_PUBLIC_BASE_URL=https://hook.example.com"; exit 0; fi
exec "'"$MOCK_BIN_DIR"'/docker.base" "$@"'

    run_doctor

    [[ "$output" == *'DOCTOR hook-webhook: pass'* ]]
}

@test "a commented out port line does not claim port 8480" {
    setup_healthy_external
    printf 'services:\n  hook-manager:\n    #  - "127.0.0.1:8480:80"\n' > "$PROJECT_DIR/docker-compose.yml"
    stub_ss 'tcp   LISTEN 0      128    127.0.0.1:8480     0.0.0.0:*  users:(("other",pid=5,fd=4))'

    run_doctor

    [[ "$output" == *'DOCTOR ports: pass'* ]]
    [[ "$output" != *' 8480'* ]]
}

@test "our running hook-manager holding port 8480 is not a conflict" {
    setup_healthy_external
    publish_hook_port docker-compose.yml
    stub_ss 'tcp   LISTEN 0      128    127.0.0.1:8480     0.0.0.0:*  users:(("docker-proxy",pid=5,fd=4))'
    mv "$MOCK_BIN_DIR/docker" "$MOCK_BIN_DIR/docker.base"
    mock_command_script "docker" '
if [[ "$*" == *"ps --status running --format"* ]]; then echo hook-manager; exit 0; fi
exec "'"$MOCK_BIN_DIR"'/docker.base" "$@"'

    run_doctor

    [[ "$output" == *'DOCTOR ports: pass'* ]]
}

@test "hook-webhook is skipped and not probed while the stack is not running" {
    setup_healthy_external
    echo "WEB_REVERSE_PROXY=true" >> "$PROJECT_DIR/.env"
    stub_docker_doctor stack-down
    stub_hook_curl 500

    run_doctor

    [[ "$output" == *'DOCTOR hook-webhook: skip stack not running'* ]]
    [[ ! -f "$TEST_TEMP_DIR/curl.log" ]] || ! grep -q 'hook.example.com' "$TEST_TEMP_DIR/curl.log"
}
