#!/usr/bin/env bats
# Tests for scripts/prepare-customer.py (first customer preparation for PSTN calls)
# and the compose wiring of the PSTN gateway address.
#
# The behaviour tests are plain-assert Python (tests/test_prepare_customer.py,
# fake docker + local http.server); this file runs them with the rest of the
# bats suite so they are not forgotten, and checks the static wiring.

load 'test_helper'

@test "prepare-customer.py behaviour tests pass" {
    run python3 "$BATS_TEST_DIRNAME/test_prepare_customer.py"
    [ "$status" -eq 0 ] || { echo "$output" >&2; false; }
    [[ "$output" == *"0 failed"* ]]
}

@test "prepare-customer.py --help works without docker and prints no result line" {
    run env PATH=/nonexistent "$(command -v python3)" "$PROJECT_ROOT/scripts/prepare-customer.py" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--email"* ]]
    [[ "$output" != *"VOIPBIN_PREPARE:"* ]]
}

@test "prepare-customer.py without docker ends with an error result line" {
    run env PATH=/nonexistent VOIPBIN_ADMIN_PASSWORD=x "$(command -v python3)" "$PROJECT_ROOT/scripts/prepare-customer.py" --email a@example.com
    [ "$status" -eq 1 ]
    [[ "${lines[-1]}" == 'VOIPBIN_PREPARE: status=error reason="docker is not available"'* ]]
}

@test "compose.dist gives route-manager the PSTN gateway address derived from BASE_DOMAIN" {
    run awk '/^  route-manager:/{f=1;next} f&&/^  [a-z-]+:$/{exit} f&&/EXTERNAL_SIP_GATEWAY_FQDN_FOR_PSTN/' "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$status" -eq 0 ]
    [[ "$output" == *'EXTERNAL_SIP_GATEWAY_FQDN_FOR_PSTN=pstn.${BASE_DOMAIN:-voipbin.test}:5060'* ]]
    # no other service gets it
    run grep -c "EXTERNAL_SIP_GATEWAY_FQDN_FOR_PSTN=" "$PROJECT_ROOT/docker-compose.yml.dist"
    [ "$output" = "1" ]
}
