#!/usr/bin/env python3
"""VoIPBin Install - first customer preparation for PSTN calls.

Brings the install admin's customer to the state a first PSTN call needs:
  1. identity verification: verified (none and pending are raised; rejected is a
     human decision and stays untouched, the command stops with an error)
  2. admin agent permission: includes ProjectSuperAdmin + CustomerAdmin (33)
  3. billing plan: unlimited (waits for the billing account, fails when it never appears)
  4. a fresh login (the JWT is a snapshot of the permission at login time)
  5. OutboundConfig: created with every ISO country in the destination whitelist
     when missing, the whitelist is filled when it is empty, a non-empty
     whitelist (for example one you narrowed) is kept as it is

This command is declarative: running it again ensures the same state again, so
it also restores things you changed on purpose (admin permission lowered, an
emptied whitelist, billing plan). It changes nothing when the state already holds.
It never touches the admin password; the password is only used to log in.

Usage: VOIPBIN_ADMIN_PASSWORD=... ./scripts/prepare-customer.py --email <admin email> [--wait <seconds>]
(`sudo ./voipbin prepare-customer` is the way to run it: it reads the password from a file or a prompt.)

--wait applies to the admin agent wait and to the billing account wait separately.
The password is read from the VOIPBIN_ADMIN_PASSWORD environment variable only.
Neither the password nor the login token is printed or put on a command line.

Output: progress on stderr; the last stdout line is
  VOIPBIN_PREPARE: status=ok customer_id=<id> changed=<list|none>[ warnings=<list>]
  VOIPBIN_PREPARE: status=error reason="..."[ customer_id=<id>] changed=<list|none>
Exit codes: 0 ok; 1 failure.
"""

import argparse
import json
import os
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

# Same set as monorepo bin-call-manager/models/outboundconfig/iso.go ISOCountryCodes
# (251 lower-case ISO 3166 alpha-2 codes). The tests check the count.
ISO_CODES = tuple((
    "ac ad ae af ag ai al am ao aq ar as at au aw ax az ba bb bd be bf bg bh "
    "bi bj bl bm bn bo bq br bs bt bv bw by bz ca cc cd cf cg ch ci ck cl cm "
    "cn co cr cu cv cw cx cy cz de dj dk dm do dz ec ee eg eh er es et fi fj "
    "fk fm fo fr ga gb gd ge gf gg gh gi gl gm gn gp gq gr gs gt gu gw gy hk "
    "hm hn hr ht hu id ie il im in io iq ir is it je jm jo jp ke kg kh ki km "
    "kn kp kr kw ky kz la lb lc li lk lr ls lt lu lv ly ma mc md me mf mg mh "
    "mk ml mm mn mo mp mq mr ms mt mu mv mw mx my mz na nc ne nf ng ni nl no "
    "np nr nu nz om pa pe pf pg ph pk pl pm pn pr ps pt pw py qa re ro rs ru "
    "rw sa sb sc sd se sg sh si sj sk sl sm sn so sr ss st sv sx sy sz tc td "
    "tf tg th tj tk tl tm tn to tr tt tv tw tz ua ug um us uy uz va vc ve vg "
    "vi vn vu wf ws xk ye yt za zm zw"
).split())

PERMISSION_MASK = 33  # ProjectSuperAdmin (1) + CustomerAdmin (32)
CUSTOMER_CONTAINER = "voipbin-customer-mgr"
AGENT_CONTAINER = "voipbin-agent-mgr"
BILLING_CONTAINER = "voipbin-billing-mgr"
CUSTOMER_CONTROL = "/app/bin/customer-control"
AGENT_CONTROL = "/app/bin/agent-control"
BILLING_CONTROL = "/app/bin/billing-control"
ZERO_UUID = "00000000-0000-0000-0000-000000000000"
LIST_LIMIT = 1000
DOCKER_TIMEOUT = 60
HTTP_TIMEOUT = 15
LOGIN_ATTEMPTS = 5
LOCAL_HOSTS = ("localhost", "127.0.0.1", "::1")

changed = []
warnings = []


class PrepareError(Exception):
    pass


def log(msg):
    print("[prepare] " + msg, file=sys.stderr)


def poll_settings():
    raw = os.environ.get("VOIPBIN_ADMIN_POLL_INTERVAL", "2")
    interval = int(raw) if raw.isdigit() else 2
    # With interval 0 (tests) each poll still counts 2 seconds of the wait budget.
    return interval, (interval if interval > 0 else 2)


def docker_exec(container, binary, args):
    cmd = ["docker", "exec", container, binary] + list(args)
    try:
        return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                              timeout=DOCKER_TIMEOUT)
    except FileNotFoundError:
        raise PrepareError("docker is not available")
    except subprocess.TimeoutExpired:
        raise PrepareError("docker exec timed out")
    except OSError:
        raise PrepareError("docker could not be run")


def docker_json(container, binary, args):
    """Read-only control command; stdout must be JSON. The output is parsed and never printed."""
    proc = docker_exec(container, binary, args)
    if proc.returncode != 0:
        raise PrepareError("%s %s failed (docker logs %s)" % (os.path.basename(binary), args[1] if len(args) > 1 else args[0], container))
    try:
        return json.loads(proc.stdout)
    except ValueError:
        raise PrepareError("%s returned unreadable output" % os.path.basename(binary))


def docker_run(container, binary, args):
    """Changing control command; only the exit code is used, the output is dropped."""
    proc = docker_exec(container, binary, args)
    if proc.returncode != 0:
        raise PrepareError("%s %s failed (docker logs %s)" % (os.path.basename(binary), args[1], container))


def is_deleted(item):
    tm = item.get("tm_delete")
    return tm is not None and not str(tm).startswith("9999")


def as_list(data, what):
    if not isinstance(data, list) or not all(isinstance(i, dict) for i in data):
        raise PrepareError("%s list has an unexpected shape" % what)
    return data


def find_customer(email):
    data = as_list(docker_json(CUSTOMER_CONTAINER, CUSTOMER_CONTROL,
                               ["customer", "list", "--limit", str(LIST_LIMIT)]), "customer")
    if len(data) >= LIST_LIMIT:
        raise PrepareError("customer list reached the %d limit; cannot pick the customer safely" % LIST_LIMIT)
    found = [c for c in data if str(c.get("email", "")).casefold() == email.casefold() and not is_deleted(c)]
    if not found:
        raise PrepareError("no customer with that email (run the install or scripts/create-admin.sh first)")
    if len(found) > 1:
        raise PrepareError("more than one customer has that email")
    cid = found[0].get("id")
    if not isinstance(cid, str) or not cid:
        raise PrepareError("customer has no id")
    return cid


def get_customer(cid):
    data = docker_json(CUSTOMER_CONTAINER, CUSTOMER_CONTROL, ["customer", "get", "--id", cid])
    if not isinstance(data, dict):
        raise PrepareError("customer get returned an unexpected shape")
    return data


def ensure_identity(cid):
    status = get_customer(cid).get("identity_verification_status")
    if status == "verified":
        return
    if status == "rejected":
        raise PrepareError("identity verification is rejected; decide it yourself with customer-control customer set-identity-verification")
    if status not in ("none", "pending"):
        raise PrepareError("unknown identity status")
    log("Setting identity verification to verified.")
    docker_run(CUSTOMER_CONTAINER, CUSTOMER_CONTROL,
               ["customer", "set-identity-verification", "--id", cid, "--status", "verified"])
    if get_customer(cid).get("identity_verification_status") != "verified":
        raise PrepareError("identity verification did not change")
    changed.append("identity")


def valid_permission(value):
    return isinstance(value, int) and not isinstance(value, bool)


def list_admin_agents(cid, email):
    data = as_list(docker_json(AGENT_CONTAINER, AGENT_CONTROL,
                               ["agent", "list", "--customer-id", cid, "--limit", str(LIST_LIMIT)]), "agent")
    return [a for a in data if str(a.get("username", "")).casefold() == email.casefold() and not is_deleted(a)]


def ensure_agent_permission(cid, email, wait):
    interval, tick = poll_settings()
    waited = 0
    while True:
        agents = list_admin_agents(cid, email)
        if agents or waited >= wait:
            break
        time.sleep(interval)
        waited += tick
    if not agents:
        raise PrepareError("admin agent not found within %ds (docker logs %s)" % (wait, AGENT_CONTAINER))
    if len(agents) > 1:
        raise PrepareError("more than one admin agent has that username")
    agent = agents[0]
    perm = agent.get("permission")
    if not valid_permission(perm) or not isinstance(agent.get("id"), str):
        raise PrepareError("admin agent has an unexpected permission value")
    if perm & PERMISSION_MASK == PERMISSION_MASK:
        return
    log("Granting the admin agent permission %d." % (perm | PERMISSION_MASK))
    docker_run(AGENT_CONTAINER, AGENT_CONTROL,
               ["agent", "update-permission", "--id", agent["id"], "--permission", str(perm | PERMISSION_MASK)])
    after = list_admin_agents(cid, email)
    if len(after) != 1 or not valid_permission(after[0].get("permission")) \
            or after[0]["permission"] & PERMISSION_MASK != PERMISSION_MASK:
        raise PrepareError("admin agent permission did not change")
    changed.append("permission")


def billing_account_id(cid):
    value = get_customer(cid).get("billing_account_id")
    if isinstance(value, str) and value and value != ZERO_UUID:
        return value
    return ""


def get_plan(account_id):
    data = docker_json(BILLING_CONTAINER, BILLING_CONTROL, ["account", "get", "--id", account_id])
    if not isinstance(data, dict):
        raise PrepareError("billing account get returned an unexpected shape")
    return data.get("plan_type")


def ensure_billing(cid, wait):
    interval, tick = poll_settings()
    waited = 0
    account_id = ""
    while True:
        account_id = billing_account_id(cid)
        if account_id or waited >= wait:
            break
        time.sleep(interval)
        waited += tick
    if not account_id:
        raise PrepareError("billing account not ready within %ds (docker logs %s)" % (wait, BILLING_CONTAINER))
    if get_plan(account_id) == "unlimited":
        return
    log("Setting the billing plan to unlimited.")
    docker_run(BILLING_CONTAINER, BILLING_CONTROL,
               ["account", "update-plan-type", "--id", account_id, "--plan-type", "unlimited"])
    if get_plan(account_id) != "unlimited":
        raise PrepareError("billing plan did not change")
    changed.append("plan")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def make_opener():
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # the install API uses a local self-signed certificate
    return urllib.request.build_opener(urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=ctx),
                                       NoRedirect())


def rest(opener, base, method, path, token=None, body=None):
    """Returns (status, parsed JSON or None). status 0 means no HTTP response."""
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with opener.open(req, timeout=HTTP_TIMEOUT) as resp:
            status = resp.status
            raw = resp.read()
    except urllib.error.HTTPError as e:
        return e.code, None
    except Exception:  # URLError, socket errors, http.client errors: no usable response
        return 0, None
    try:
        return status, json.loads(raw) if raw else None
    except ValueError:
        return status, None


def login(opener, base, email, password):
    interval, _ = poll_settings()
    status = 0
    for attempt in range(LOGIN_ATTEMPTS):
        status, body = rest(opener, base, "POST", "/auth/login", None, {"username": email, "password": password})
        if status == 200:
            token = body.get("token") if isinstance(body, dict) else None
            if isinstance(token, str) and token:
                return token
            raise PrepareError("login response has no token")
        if 400 <= status < 500 and status != 429:
            raise PrepareError("login rejected (HTTP %d); check the admin password" % status)
        if attempt + 1 < LOGIN_ATTEMPTS:
            time.sleep(interval)
    raise PrepareError("login failed (%s)" % ("no response from the API" if status == 0 else "HTTP %d" % status))


def whitelist_state(body):
    wl = body.get("destination_whitelist") if isinstance(body, dict) else None
    if wl is None:
        return "empty", []
    if isinstance(wl, list) and all(isinstance(i, str) for i in wl):
        return ("empty" if not wl else "set"), wl
    return "bad", []


def ensure_outbound_config(opener, base, token):
    status, body = rest(opener, base, "GET", "/v1.0/outbound_config", token)
    if status == 404:
        log("Creating the outbound config (all countries allowed).")
        status, _ = rest(opener, base, "POST", "/v1.0/outbound_configs", token, {
            "name": "install default",
            "detail": "created by voipbin prepare-customer",
            "destination_whitelist": list(ISO_CODES),
        })
        if status == 409:
            raise PrepareError("outbound config create refused (HTTP 409): the customer already has an outbound config record that is not returned (for example a deleted one), or another run just created it; run the command again")
        if status != 200:
            raise PrepareError("outbound config create failed (HTTP %d)" % status)
        changed.append("outbound_config")
    elif status == 200 and isinstance(body, dict):
        kind, entries = whitelist_state(body)
        if kind == "bad":
            raise PrepareError("outbound config has an unexpected whitelist shape")
        if kind == "set":
            unknown = [e for e in entries if e not in ISO_CODES]
            if unknown:
                log("WARNING: the destination whitelist has entries that never match (use lower-case ISO codes).")
                warnings.append("whitelist_unknown_entries")
            return
        log("Filling the empty destination whitelist (all countries allowed).")
        status, _ = rest(opener, base, "PUT", "/v1.0/outbound_config", token, {"destination_whitelist": list(ISO_CODES)})
        if status != 200:
            raise PrepareError("outbound config update failed (HTTP %d)" % status)
        changed.append("outbound_whitelist")
    elif status == 403:
        raise PrepareError("outbound config read denied (HTTP 403); the token may predate the permission change, run it again")
    else:
        raise PrepareError("outbound config read failed (HTTP %d)" % status)
    status, body = rest(opener, base, "GET", "/v1.0/outbound_config", token)
    if status != 200 or whitelist_state(body)[0] != "set":
        raise PrepareError("outbound config whitelist is still empty after the change")


def emit(ok, customer_id="", reason=""):
    ch = ",".join(changed) if changed else "none"
    if ok:
        line = "VOIPBIN_PREPARE: status=ok customer_id=%s changed=%s" % (customer_id, ch)
        if warnings:
            line += " warnings=" + ",".join(warnings)
    else:
        reason = " ".join(reason.replace('"', "'").split())
        line = 'VOIPBIN_PREPARE: status=error reason="%s"' % reason
        if customer_id:
            line += " customer_id=" + customer_id
        line += " changed=" + ch
    print(line)
    sys.stdout.flush()


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise PrepareError("usage: " + message.replace("\n", " "))


def parse_args(argv):
    p = Parser(description="Prepare the install admin's customer for the first PSTN call (see the file header).",
               epilog="Set VOIPBIN_ADMIN_PASSWORD in the environment. --wait applies to the agent wait and the billing wait separately.")
    p.add_argument("--email", required=True, help="install admin email (the customer email)")
    p.add_argument("--wait", type=int, default=60, help="seconds to wait for the admin agent and for the billing account (each)")
    return p.parse_args(argv)


def main(argv=None):
    customer_id = ""
    try:
        try:
            args = parse_args(sys.argv[1:] if argv is None else argv)
        except SystemExit as e:
            if e.code in (0, None):
                return 0
            raise PrepareError("usage")
        password = os.environ.get("VOIPBIN_ADMIN_PASSWORD", "")
        if not password:
            raise PrepareError("VOIPBIN_ADMIN_PASSWORD is not set")
        if args.wait < 0:
            raise PrepareError("usage: --wait must not be negative")
        base = os.environ.get("VOIPBIN_ADMIN_API_URL", "https://localhost:8443").rstrip("/")
        host = urllib.parse.urlparse(base).hostname or ""
        if host not in LOCAL_HOSTS:
            log("WARNING: VOIPBIN_ADMIN_API_URL host is not a local address; the admin password and token are sent there.")
        customer_id = find_customer(args.email)
        log("Customer ID: " + customer_id)
        ensure_identity(customer_id)
        ensure_agent_permission(customer_id, args.email, args.wait)
        ensure_billing(customer_id, args.wait)
        opener = make_opener()
        token = login(opener, base, args.email, password)
        ensure_outbound_config(opener, base, token)
        emit(True, customer_id)
        return 0
    except PrepareError as e:
        emit(False, customer_id, str(e))
        return 1
    except Exception as e:  # never leak details: type name only
        emit(False, customer_id, "unexpected: " + type(e).__name__)
        return 1


if __name__ == "__main__":
    sys.exit(main())
