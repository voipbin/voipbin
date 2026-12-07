#!/usr/bin/env python3
"""Tests for scripts/prepare-customer.py (plain asserts, run directly: python3 tests/test_prepare_customer.py).

The script talks to the stack through `docker exec ... <service>-control` and
through the REST API. Both are replaced here: a fake `docker` executable and a
local http.server share one JSON state file, so a second run of the script sees
what the first run changed. All secrets in the fixtures are fake.
"""
import http.server
import importlib.util
import json
import os
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(os.path.dirname(HERE), "scripts", "prepare-customer.py")
EMAIL = "admin@voipbin.test"
# generated per run: no secret-like literal in the repository
PASSWORD = "pw-" + secrets.token_hex(12)
WEBHOOK_SECRET = "wh-" + secrets.token_hex(12)
ZERO_UUID = "00000000-0000-0000-0000-000000000000"

FAKE_DOCKER = r'''#!PYTHON
import json, os, sys
sf = os.environ["FAKE_STATE"]
st = json.load(open(sf))
argv = sys.argv[1:]
st["log"].append(["docker"] + argv)
knobs = st.get("knobs", {})

def save():
    json.dump(st, open(sf, "w"))

def out(obj):
    save()
    print(json.dumps(obj, indent=2))
    sys.exit(0)

def opt(name):
    return argv[argv.index(name) + 1]

if knobs.get("docker_empty"):
    save(); sys.exit(0)
if knobs.get("docker_garbage"):
    save(); print("not json"); sys.exit(0)
if argv[0] != "exec":
    save(); sys.exit(2)
binary = os.path.basename(argv[2])
rest = argv[3:]
sub = rest[1] if len(rest) > 1 else ""
if sub in knobs.get("fail_cmds", []):
    save(); sys.exit(1)
noop = sub in knobs.get("noop_cmds", [])

def cust(cid):
    return next(c for c in st["customers"] if c["id"] == cid)

if binary == "customer-control":
    if sub == "list":
        if knobs.get("customer_list_object"):
            out({"result": st["customers"]})
        out(st["customers"])
    if sub == "get":
        c = cust(opt("--id"))
        d = knobs.get("billing_delay", 0)
        if d > 0:
            knobs["billing_delay"] = d - 1
            c = dict(c, billing_account_id=ZERO)
        out(c)
    if sub == "set-identity-verification":
        c = cust(opt("--id"))
        if not noop:
            c["identity_verification_status"] = opt("--status")
        out(c)
if binary == "agent-control":
    if sub == "list":
        rows = [a for a in st["agents"] if a["customer_id"] == opt("--customer-id")]
        d = knobs.get("agent_delay", 0)
        if d > 0:
            knobs["agent_delay"] = d - 1
            rows = []
        out(rows)
    if sub == "update-permission":
        a = next(a for a in st["agents"] if a["id"] == opt("--id"))
        if not noop:
            a["permission"] = int(opt("--permission"))
        out(a)
if binary == "billing-control":
    acc = st["billing"][opt("--id")]
    if sub == "get":
        out(acc)
    if sub == "update-plan-type":
        if not noop:
            acc["plan_type"] = opt("--plan-type")
        out(acc)
save()
sys.exit(2)
'''.replace("ZERO", repr(ZERO_UUID))


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _state(self):
        with open(self.server.state_file) as f:
            return json.load(f)

    def _save(self, st):
        with open(self.server.state_file, "w") as f:
            json.dump(st, f)

    def _send(self, code, obj=None, headers=None):
        body = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code)
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw) if raw else {}
        except ValueError:
            return {}

    def _perm(self):
        auth = self.headers.get("Authorization", "")
        if auth.startswith("Bearer TOKEN-"):
            return int(auth.split("-")[1])
        return None

    def _handle(self, method):
        st = self._state()
        knobs = st.get("knobs", {})
        body = self._body()
        perm = self._perm()
        st["log"].append(["http", method, self.path, perm])
        key = method + " " + self.path
        forced = knobs.get("force", {}).get(key)
        if isinstance(forced, list):
            forced = forced.pop(0) if forced else None
            knobs["force"][key] = knobs["force"][key]
        if forced is not None:
            self._save(st)
            if forced == 302:
                return self._send(302, None, {"Location": "http://127.0.0.1:9/x"})
            return self._send(forced, {"error": "forced"})
        if key == "POST /auth/login":
            ag = next((a for a in st["agents"] if a["username"] == body.get("username")), None)
            if ag is None or body.get("password") != st["password"]:
                self._save(st)
                return self._send(401, {"error": "bad credentials"})
            self._save(st)
            if knobs.get("login_no_token"):
                return self._send(200, {"username": ag["username"]})
            return self._send(200, {"token": "TOKEN-%d-abc" % ag["permission"]})
        if perm is None:
            self._save(st)
            return self._send(401, {})
        if key == "GET /v1.0/outbound_config" or key == "PUT /v1.0/outbound_config":
            if not perm & 32:
                self._save(st)
                return self._send(403, {})
            if st["config"] is None:
                self._save(st)
                return self._send(404, {})
            if method == "PUT":
                for k, v in body.items():
                    st["config"][k] = v
                if knobs.get("put_ignored"):
                    st["config"]["destination_whitelist"] = []
            self._save(st)
            return self._send(200, st["config"])
        if key == "POST /v1.0/outbound_configs":
            if not perm & 1:
                self._save(st)
                return self._send(403, {})
            if st["config"] is not None:
                self._save(st)
                return self._send(409, {})
            st["config"] = dict(body, default_outgoing_source_number_id=ZERO_UUID)
            self._save(st)
            return self._send(200, st["config"])
        self._save(st)
        self._send(404, {})

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def do_PUT(self):
        self._handle("PUT")


def base_state():
    return {
        "password": PASSWORD,
        "customers": [{"id": "c1", "email": EMAIL, "identity_verification_status": "none",
                       "billing_account_id": "b1", "tm_delete": None, "webhook_secret": WEBHOOK_SECRET}],
        "agents": [{"id": "a1", "username": EMAIL, "customer_id": "c1", "permission": 32}],
        "billing": {"b1": {"plan_type": "free"}},
        "config": None,
        "knobs": {},
        "log": [],
    }


class Bench:
    def __init__(self, state=None):
        self.dir = tempfile.mkdtemp(prefix="prepcust-")
        self.state_file = os.path.join(self.dir, "state.json")
        self.bin = os.path.join(self.dir, "bin")
        os.makedirs(self.bin)
        path = os.path.join(self.bin, "docker")
        with open(path, "w") as f:
            f.write(FAKE_DOCKER.replace('#!PYTHON', '#!' + sys.executable, 1))
        os.chmod(path, 0o755)
        self.set_state(state or base_state())
        self.server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        self.server.state_file = self.state_file
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = "http://127.0.0.1:%d" % self.server.server_address[1]

    def set_state(self, st):
        with open(self.state_file, "w") as f:
            json.dump(st, f)

    def state(self):
        with open(self.state_file) as f:
            return json.load(f)

    def run(self, *args, password=PASSWORD, env_extra=None, path=None):
        env = {"PATH": path if path is not None else self.bin, "FAKE_STATE": self.state_file,
               "VOIPBIN_ADMIN_API_URL": self.url, "VOIPBIN_ADMIN_POLL_INTERVAL": "0"}
        if password is not None:
            env["VOIPBIN_ADMIN_PASSWORD"] = password
        env.update(env_extra or {})
        p = subprocess.run([sys.executable, SCRIPT] + list(args), env=env, capture_output=True, text=True, timeout=120)
        return p.returncode, p.stdout, p.stderr

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        shutil.rmtree(self.dir, ignore_errors=True)


def last_line(out):
    lines = [l for l in out.splitlines() if l.strip()]
    return lines[-1] if lines else ""


def mutations(st):
    """Calls that change state (docker changers and non-GET http), excluding login."""
    res = []
    for e in st["log"]:
        if e[0] == "docker":
            if any(x in e for x in ("set-identity-verification", "update-permission", "update-plan-type")):
                res.append(e)
        elif e[1] in ("POST", "PUT") and e[2] != "/auth/login":
            res.append(e)
    return res


def check_no_secrets(b, rc_out_err):
    blob = "\n".join(rc_out_err)
    st = b.state()
    blob += json.dumps([e for e in st["log"] if e[0] == "docker"])
    for secret in (PASSWORD, WEBHOOK_SECRET, "TOKEN-", "Bearer"):
        assert secret not in blob, "secret leaked: " + secret[:6]


FULL = None


def load_module():
    spec = importlib.util.spec_from_file_location("prepare_customer", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_fresh_install_state():
    b = Bench()
    try:
        rc, out, err = b.run("--email", EMAIL)
        assert rc == 0, (rc, out, err)
        ll = last_line(out)
        assert ll == "VOIPBIN_PREPARE: status=ok customer_id=c1 changed=identity,permission,plan,outbound_config", ll
        st = b.state()
        assert st["customers"][0]["identity_verification_status"] == "verified"
        assert st["agents"][0]["permission"] == 33
        assert st["billing"]["b1"]["plan_type"] == "unlimited"
        wl = st["config"]["destination_whitelist"]
        assert len(wl) == 251 and len(set(wl)) == 251 and all(c == c.lower() and len(c) == 2 for c in wl)
        assert "us" in wl and "kr" in wl and "*" not in wl
        # permission change happens before the login that creates the config
        log = st["log"]
        i_perm = next(i for i, e in enumerate(log) if e[0] == "docker" and "update-permission" in e)
        i_login = next(i for i, e in enumerate(log) if e[0] == "http" and e[2] == "/auth/login")
        i_post = next(i for i, e in enumerate(log) if e[0] == "http" and e[1] == "POST" and e[2] == "/v1.0/outbound_configs")
        assert i_perm < i_login < i_post
        assert [e for e in log if e[0] == "http" and e[1] == "POST" and e[2] == "/v1.0/outbound_configs"][0][3] == 33
        check_no_secrets(b, [out, err])
    finally:
        b.close()


def test_rerun_is_noop():
    b = Bench()
    try:
        assert b.run("--email", EMAIL)[0] == 0
        n = len(b.state()["log"])
        rc, out, err = b.run("--email", EMAIL)
        assert rc == 0, (rc, out, err)
        assert last_line(out) == "VOIPBIN_PREPARE: status=ok customer_id=c1 changed=none", last_line(out)
        again = b.state()["log"][n:]
        assert not mutations({"log": again}), again
        check_no_secrets(b, [out, err])
    finally:
        b.close()


def test_outbound_config_branches():
    # non-empty whitelist is preserved, other fields untouched
    st = base_state()
    st["customers"][0]["identity_verification_status"] = "verified"
    st["agents"][0]["permission"] = 33
    st["billing"]["b1"]["plan_type"] = "unlimited"
    st["config"] = {"destination_whitelist": ["us", "gb"], "default_outgoing_source_number_id": "num-1"}
    b = Bench(st)
    try:
        rc, out, err = b.run("--email", EMAIL)
        assert rc == 0 and last_line(out).endswith("changed=none"), out
        assert not mutations(b.state())
        assert b.state()["config"]["destination_whitelist"] == ["us", "gb"]
    finally:
        b.close()
    # empty / null whitelist -> PUT with whitelist only
    for empty in ([], None):
        st["config"] = {"destination_whitelist": empty, "default_outgoing_source_number_id": "num-1"}
        b = Bench(st)
        try:
            rc, out, err = b.run("--email", EMAIL)
            assert rc == 0 and last_line(out).endswith("changed=outbound_whitelist"), out
            cfg = b.state()["config"]
            assert len(cfg["destination_whitelist"]) == 251
            assert cfg["default_outgoing_source_number_id"] == "num-1"
            puts = [e for e in b.state()["log"] if e[0] == "http" and e[1] == "PUT"]
            assert len(puts) == 1 and not [e for e in b.state()["log"] if e[0] == "http" and e[1] == "POST" and "outbound" in e[2]]
        finally:
            b.close()
    # unknown entries (upper case) are kept and reported
    st["config"] = {"destination_whitelist": ["US", "gb"], "default_outgoing_source_number_id": "num-1"}
    b = Bench(st)
    try:
        rc, out, err = b.run("--email", EMAIL)
        assert rc == 0, out
        assert last_line(out) == "VOIPBIN_PREPARE: status=ok customer_id=c1 changed=none warnings=whitelist_unknown_entries", last_line(out)
        assert b.state()["config"]["destination_whitelist"] == ["US", "gb"]
    finally:
        b.close()


def err_run(mutate, *args, **kw):
    st = base_state()
    mutate(st)
    b = Bench(st)
    try:
        rc, out, err = b.run(*(args or ("--email", EMAIL)), **kw)
        return b, rc, out, err
    except Exception:
        b.close()
        raise


def test_customer_lookup():
    def two(st):
        st["customers"].append(dict(st["customers"][0], id="c2"))
    b, rc, out, err = err_run(two)
    try:
        assert rc == 1 and 'status=error reason="more than one customer' in last_line(out), out
        assert not mutations(b.state())
    finally:
        b.close()

    def none_(st):
        st["customers"][0]["email"] = "other@example.com"
    b, rc, out, err = err_run(none_)
    try:
        assert rc == 1 and 'reason="no customer with that email' in last_line(out), out
    finally:
        b.close()

    def deleted_dup(st):  # a deleted customer with the same email is ignored
        st["customers"].append(dict(st["customers"][0], id="c2", tm_delete="2026-01-01 00:00:00.000000"))
        st["customers"][0]["tm_delete"] = "9999-01-01 00:00:00.000000"
    b, rc, out, err = err_run(deleted_dup)
    try:
        assert rc == 0 and "customer_id=c1" in last_line(out), out
    finally:
        b.close()

    def case(st):
        st["customers"][0]["email"] = EMAIL.upper()
    b, rc, out, err = err_run(case)
    try:
        assert rc == 0, out
    finally:
        b.close()

    def limit(st):
        st["customers"] = [dict(st["customers"][0], id="x%d" % i, email="u%d@example.com" % i) for i in range(1000)]
    b, rc, out, err = err_run(limit)
    try:
        assert rc == 1 and "1000" in last_line(out), out
    finally:
        b.close()


def test_identity_states():
    for status, ok in (("none", True), ("pending", True), ("verified", True), ("rejected", False), ("weird", False), (None, False)):
        def m(st, status=status):
            if status is None:
                del st["customers"][0]["identity_verification_status"]
            else:
                st["customers"][0]["identity_verification_status"] = status
        b, rc, out, err = err_run(m)
        try:
            assert (rc == 0) == ok, (status, rc, out)
            if not ok:
                assert last_line(out).startswith("VOIPBIN_PREPARE: status=error reason="), out
                assert not [e for e in b.state()["log"] if e[0] == "docker" and "set-identity-verification" in e]
                assert b.state()["customers"][0].get("identity_verification_status") == status
        finally:
            b.close()
    # the changer succeeds but the value did not change -> error
    b, rc, out, err = err_run(lambda st: st["knobs"].update(noop_cmds=["set-identity-verification"]))
    try:
        assert rc == 1 and "changed=none" in last_line(out) and "identity" in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["knobs"].update(fail_cmds=["set-identity-verification"]))
    try:
        assert rc == 1 and last_line(out).startswith("VOIPBIN_PREPARE: status=error"), out
    finally:
        b.close()


def test_agent_permission():
    for perm, want, changed in ((32, 33, True), (33, 33, False), (0, 33, True), (1, 33, True), (97, 97, False), (4, 37, True), (64, 97, True)):
        def m(st, perm=perm):
            st["agents"][0]["permission"] = perm
        b, rc, out, err = err_run(m)
        try:
            assert rc == 0, out
            assert b.state()["agents"][0]["permission"] == want, (perm, want)
            has = "permission" in last_line(out).split("changed=")[1].split(" ")[0].split(",")
            assert has == changed, (perm, last_line(out))
        finally:
            b.close()
    # the changer succeeds but the permission did not change -> error
    b, rc, out, err = err_run(lambda st: st["knobs"].update(noop_cmds=["update-permission"]))
    try:
        assert rc == 1 and "permission did not change" in last_line(out), out
    finally:
        b.close()
    # no agent -> waits then errors, two agents -> error, bad permission type -> error
    b, rc, out, err = err_run(lambda st: st["agents"].clear())
    try:
        assert rc == 1 and 'reason="admin agent not found' in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["agents"].append(dict(st["agents"][0], id="a2")))
    try:
        assert rc == 1 and "more than one admin agent" in last_line(out), out
    finally:
        b.close()
    for bad in ("32", True, None):
        b, rc, out, err = err_run(lambda st, bad=bad: st["agents"][0].update(permission=bad))
        try:
            assert rc == 1 and "permission" in last_line(out), (bad, out)
        finally:
            b.close()
    # agent appears after a few polls
    b, rc, out, err = err_run(lambda st: st["knobs"].update(agent_delay=2))
    try:
        assert rc == 0, out
    finally:
        b.close()


def test_billing():
    b, rc, out, err = err_run(lambda st: st["knobs"].update(billing_delay=2))
    try:
        assert rc == 0 and b.state()["billing"]["b1"]["plan_type"] == "unlimited", out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["customers"][0].update(billing_account_id=ZERO_UUID))
    try:
        assert rc == 1 and 'reason="billing account not ready' in last_line(out), out
        assert "status=ok" not in out
        assert "changed=identity,permission" in last_line(out), last_line(out)
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["customers"][0].pop("billing_account_id"))
    try:
        assert rc == 1 and "billing account not ready" in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["knobs"].update(fail_cmds=["update-plan-type"]))
    try:
        assert rc == 1 and last_line(out).startswith("VOIPBIN_PREPARE: status=error"), out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["knobs"].update(noop_cmds=["update-plan-type"]))
    try:
        assert rc == 1 and "plan" in last_line(out), out
    finally:
        b.close()
    def unl(st):
        st["billing"]["b1"]["plan_type"] = "unlimited"
    b, rc, out, err = err_run(unl)
    try:
        assert rc == 0 and "plan" not in last_line(out), out
        assert not [e for e in b.state()["log"] if e[0] == "docker" and "update-plan-type" in e]
    finally:
        b.close()


def test_login_and_rest_errors():
    def force(key, codes):
        return lambda st: st["knobs"].update(force={key: codes})
    # 401 is not retried
    b, rc, out, err = err_run(lambda st: st.update(password="other"))
    try:
        assert rc == 1 and "login rejected (HTTP 401)" in last_line(out), out
        logins = [e for e in b.state()["log"] if e[0] == "http" and e[2] == "/auth/login"]
        assert len(logins) == 1, logins
    finally:
        b.close()
    # 503 is retried up to 5 times then fails
    b, rc, out, err = err_run(force("POST /auth/login", [503] * 9))
    try:
        assert rc == 1 and "login failed" in last_line(out), out
        logins = [e for e in b.state()["log"] if e[0] == "http" and e[2] == "/auth/login"]
        assert len(logins) == 5, len(logins)
    finally:
        b.close()
    # 429 (rate limit) is retried like a 5xx, not reported as a wrong password
    b, rc, out, err = err_run(force("POST /auth/login", [429] * 9))
    try:
        assert rc == 1 and "login failed (HTTP 429)" in last_line(out), out
        logins = [e for e in b.state()["log"] if e[0] == "http" and e[2] == "/auth/login"]
        assert len(logins) == 5, len(logins)
    finally:
        b.close()
    # a transient 503 then success
    b, rc, out, err = err_run(force("POST /auth/login", [503, 503]))
    try:
        assert rc == 0, out
    finally:
        b.close()
    b, rc, out, err = err_run(lambda st: st["knobs"].update(login_no_token=True))
    try:
        assert rc == 1 and "no token" in last_line(out), out
    finally:
        b.close()
    # GET 403 hint, GET 500, POST 500, PUT 500, redirect not followed
    b, rc, out, err = err_run(force("GET /v1.0/outbound_config", [403]))
    try:
        assert rc == 1 and "HTTP 403" in last_line(out) and "run it again" in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(force("GET /v1.0/outbound_config", [500]))
    try:
        assert rc == 1 and "HTTP 500" in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(force("POST /v1.0/outbound_configs", [500]))
    try:
        assert rc == 1 and "HTTP 500" in last_line(out), out
    finally:
        b.close()
    # GET answers 404 but the slot is taken (a deleted config): 409 gets its own reason
    b, rc, out, err = err_run(force("POST /v1.0/outbound_configs", [409]))
    try:
        assert rc == 1 and "create refused (HTTP 409)" in last_line(out) and "changed=identity,permission,plan" in last_line(out), out
    finally:
        b.close()
    def put_fail(st):
        st["config"] = {"destination_whitelist": []}
        st["knobs"]["force"] = {"PUT /v1.0/outbound_config": [500]}
    b, rc, out, err = err_run(put_fail)
    try:
        assert rc == 1 and "HTTP 500" in last_line(out), out
    finally:
        b.close()
    b, rc, out, err = err_run(force("GET /v1.0/outbound_config", [302]))
    try:
        assert rc == 1 and "HTTP 302" in last_line(out), out
        assert not [e for e in b.state()["log"] if e[0] == "http" and e[2] == "/x"]
    finally:
        b.close()
    # PUT accepted but the whitelist is still empty on re-read
    def ignored(st):
        st["config"] = {"destination_whitelist": []}
        st["knobs"]["put_ignored"] = True
    b, rc, out, err = err_run(ignored)
    try:
        assert rc == 1 and "whitelist is still empty" in last_line(out), out
    finally:
        b.close()


def test_docker_failures():
    b, rc, out, err = err_run(lambda st: None, path=tempfile.mkdtemp(prefix="nodocker-"))
    try:
        assert rc == 1 and 'reason="docker is not available' in last_line(out), out
    finally:
        b.close()
    for knob in ("docker_empty", "docker_garbage", "customer_list_object"):
        b, rc, out, err = err_run(lambda st, knob=knob: st["knobs"].update({knob: True}))
        try:
            assert rc == 1 and last_line(out).startswith("VOIPBIN_PREPARE: status=error reason="), (knob, out)
            assert WEBHOOK_SECRET not in out + err
        finally:
            b.close()
    # timeout and unexpected exception paths through the module
    mod = load_module()
    import subprocess as sp
    orig = sp.run
    try:
        def boom(*a, **k):
            raise sp.TimeoutExpired("docker", 1)
        mod.subprocess.run = boom
        try:
            mod.docker_json("c", "b", ["x"])
            assert False
        except mod.PrepareError as e:
            assert "timed out" in str(e)
    finally:
        mod.subprocess.run = orig


def test_arguments_and_env():
    b = Bench()
    try:
        rc, out, err = b.run()
        assert rc == 1 and last_line(out).startswith('VOIPBIN_PREPARE: status=error reason="usage') and out.endswith("changed=none\n"), (rc, out)
        rc, out, err = b.run("--email", EMAIL, "--wait", "x")
        assert rc == 1 and 'reason="usage' in last_line(out), out
        rc, out, err = b.run("--email", EMAIL, password=None)
        assert rc == 1 and "VOIPBIN_ADMIN_PASSWORD is not set" in last_line(out), out
        assert not b.state()["log"]
        rc, out, err = b.run("--help")
        assert rc == 0 and "VOIPBIN_PREPARE" not in out and "--email" in out, out
        rc, out, err = b.run("--email", EMAIL, "--bogus")
        assert rc == 1 and 'reason="usage' in last_line(out)
    finally:
        b.close()
    # a non-local API URL warns on stderr (the receiver is a local socket that records any request)
    b = Bench()
    sink = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    sink.state_file = b.state_file
    threading.Thread(target=sink.serve_forever, daemon=True).start()
    try:
        url = "http://localhost:%d" % sink.server_address[1]
        rc, out, err = b.run("--email", EMAIL, env_extra={"VOIPBIN_ADMIN_API_URL": "http://api.example.invalid:9"})
        assert "not a local address" in err, err
        rc, out, err = b.run("--email", EMAIL, env_extra={"VOIPBIN_ADMIN_API_URL": url})
        assert "not a local address" not in err, err
        rc, out, err = b.run("--email", EMAIL, env_extra={"VOIPBIN_ADMIN_API_URL": "http://[::1]:9"})
        assert "not a local address" not in err, err
    finally:
        sink.shutdown()
        sink.server_close()
        b.close()


def test_unexpected_exception():
    mod = load_module()
    import io
    buf = io.StringIO()
    old = sys.stdout
    mod.ensure_identity = lambda *a, **k: (_ for _ in ()).throw(KeyError("secret-detail"))
    mod.find_customer = lambda *a, **k: "c1"
    os.environ["VOIPBIN_ADMIN_PASSWORD"] = "x"
    try:
        sys.stdout = buf
        rc = mod.main(["--email", EMAIL])
    finally:
        sys.stdout = old
        os.environ.pop("VOIPBIN_ADMIN_PASSWORD", None)
    ll = last_line(buf.getvalue())
    assert rc == 1 and ll == 'VOIPBIN_PREPARE: status=error reason="unexpected: KeyError" customer_id=c1 changed=none', ll


ISO_SHA256 = "f7c5dcb12d118dd1a207cf2e668095eb9f70b7f6df3be1ae587e8dc0d4a441a4"


def test_iso_constant_matches_source():
    """The list is a copy of ISOCountryCodes (bin-call-manager/models/outboundconfig/iso.go).
    The hash is that list sorted and joined by single spaces; when the source list changes,
    regenerate the constant in prepare-customer.py and this hash together."""
    import hashlib
    mod = load_module()
    codes = list(mod.ISO_CODES)
    assert len(codes) == 251 and len(set(codes)) == 251
    assert all(len(c) == 2 and c == c.lower() and c.isalpha() for c in codes)
    assert hashlib.sha256(" ".join(sorted(codes)).encode()).hexdigest() == ISO_SHA256


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]

if __name__ == "__main__":
    failed = 0
    for t in TESTS:
        try:
            t()
            print("PASS", t.__name__)
        except Exception:
            failed += 1
            import traceback
            print("FAIL", t.__name__)
            traceback.print_exc()
    print("%d passed, %d failed" % (len(TESTS) - failed, failed))
    sys.exit(1 if failed else 0)
