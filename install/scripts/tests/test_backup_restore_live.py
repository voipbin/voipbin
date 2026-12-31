#!/usr/bin/env python3
"""T7/T8: live backup/restore round-trip against the voipbin-test project.

Uses the real _do_backup / cmd_restore code paths (imported module, real
docker), with config pointed at the test containers. No root needed for
these paths (they only shell out to docker).

T7: seed a marker row -> backup -> verify artifacts + manifest + gunzip -t
T8: mutate DB (drop the marker) -> restore -> marker row is back, redis flushed
T9: the same backup restores PostgreSQL: rows are back, a table the backup does not have is
    gone, the role password matches the restored .env; a truncated dump, a backup without a
    dump and leftovers of an interrupted restore
T10: the same backup on "another install" (the data volumes are removed and created again with
    other passwords): RabbitMQ gets the backup's password, a stopped broker is refused or, with
    an unchanged configuration, reported; the broker is probed during its first start

Needs db, redis, rabbitmq and postgres of the project voipbin-test running on a disposable
volume (the knowledge base database is replaced, T10 removes and recreates the volumes), and
recording volumes of that project.
"""
import contextlib, importlib.util, io, os, sys, subprocess, json, glob, time, secrets

WORKTREE = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
CLI = os.path.join(WORKTREE, "scripts", "voipbin-cli.py")
DB = "voipbin-test-db-1"
MQ = "voipbin-test-rabbitmq-1"
REDIS = "voipbin-test-redis-1"
PG = "voipbin-test-postgres-1"

# cmd_restore's stopped-services guard runs `docker compose ps`; point compose
# at the SAME project the test containers belong to.
os.environ["COMPOSE_PROJECT_NAME"] = "voipbin-test"
os.environ["COMPOSE_FILE"] = (
    os.path.join(WORKTREE, "docker-compose.yml")
    + os.pathsep
    + os.path.join(WORKTREE, "docker-compose.test.yml")
)
os.chdir(WORKTREE)

sys.argv = ["voipbin", "__noop__"]
spec = importlib.util.spec_from_file_location("vbcli", CLI)
m = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(m)
except SystemExit:
    pass

cli = m.VoIPBinCLI.__new__(m.VoIPBinCLI)
cli.config = {
    "project_dir": WORKTREE,
    "db_container": DB,
    "redis_container": REDIS,
    "postgres_container": PG,  # the default name belongs to a real install
    "db_password": os.environ.get("MYSQL_ROOT_PASSWORD", "root_password"),
}

results = []
def check(name, cond, detail=""):
    results.append((name, bool(cond)))
    print(f"  {'PASS' if cond else 'FAIL'}  {name}" + (f" ({detail})" if detail and not cond else ""))

def mysql(q):
    # Password expands INSIDE the container from its own MYSQL_ROOT_PASSWORD
    # env var (injected via docker-compose.yml), never on this process's own
    # docker exec argv (visible to any local user on the host via `ps aux`) -
    # matches the idiom voipbin-cli.py's _do_backup/cmd_restore use (see
    # commit 42b9d60). $0 is a throwaway arg name; the query itself is passed
    # positionally as $1 rather than interpolated into the shell string.
    return subprocess.run(
        ["docker", "exec", DB, "sh", "-c",
         'exec mysql -uroot -p"${MYSQL_ROOT_PASSWORD:-root_password}" -N -e "$1"', "_", q],
        capture_output=True, text=True).stdout.strip()

def psql(q, db="bin_manager"):
    r = subprocess.run(["docker", "exec", "-i", PG, "psql", "-X", "-q", "-At", "-U", "voipbin", "-d", db,
                        "-v", "ON_ERROR_STOP=1"], input=q, capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else "ERR " + r.stderr.strip()

def login(password):
    """A network login (scram), not the trusted local socket."""
    r = subprocess.run(["docker", "exec", "-i", PG, "sh", "-c",
                        'IFS= read -r PGPASSWORD; export PGPASSWORD; '
                        'psql -X -At -h "$(hostname -i)" -U voipbin -d bin_manager -c "select 1"'],
                       input=password + "\n", capture_output=True, text=True)
    return r.stdout.strip() == "1"

def env_password(value=None):
    prefix = "_".join(("POSTGRES", "PASSWORD")) + chr(61)
    path = os.path.join(WORKTREE, ".env")
    lines = open(path).read().splitlines()
    if value is None:
        return [l.split(chr(61), 1)[1] for l in lines if l.startswith(prefix)][-1]
    lines = [prefix + value if l.startswith(prefix) else l for l in lines]
    open(path, "w").write("\n".join(lines) + "\n")

def restore(ts):
    """rabbitmq stays as it is (running, unless a check stopped it); the exit code is cli.last_rc."""
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        cli.cmd_restore([ts, "--force"])
    print(buf.getvalue())
    return buf.getvalue()

def compose(*argv):
    return subprocess.run(["docker", "compose", "-p", "voipbin-test", *argv], cwd=WORKTREE,
                          capture_output=True, text=True)

def env_set(**values):
    path = os.path.join(WORKTREE, ".env")
    lines = open(path).read().splitlines()
    for key, value in values.items():
        prefix = key + chr(61)
        lines = [x for x in lines if not x.startswith(prefix)] + [prefix + value]
    open(path, "w").write("\n".join(lines) + "\n")

def env_get(key):
    prefix = key + chr(61)
    return [x.split(chr(61), 1)[1] for x in open(os.path.join(WORKTREE, ".env")).read().splitlines()
            if x.startswith(prefix)][-1].strip("'")

def mq(argv, stdin=None, check_ok=False):
    r = subprocess.run(["docker", "exec"] + (["-i"] if stdin is not None else []) + ["-u", "rabbitmq", MQ] + argv,
                       input=stdin, capture_output=True, text=True, timeout=120)
    if check_ok:
        assert r.returncode == 0, (argv, r.returncode, r.stderr[-300:])
    return r.returncode

def mq_wait():
    for _ in range(90):
        if mq(["rabbitmq-diagnostics", "-q", "check_running"]) == 0:
            return True
        time.sleep(2)
    return False

def mq_login(password):
    # no -q: rabbitmqctl then does not read the password from stdin
    return mq(["rabbitmqctl", "authenticate_user", "voipbin"], stdin=password + "\n") == 0

def databases():
    return psql("select string_agg(datname, ',' order by datname) from pg_database where not datistemplate", "template1")

SIG = "select count(*), md5(string_agg(id || body, ',' order by id)) from kb"

# make the test project's compose ps see only db/redis running
# (cmd_restore checks 'docker compose ps' in project_dir — worktree compose
# project has no running containers, so the stopped-services gate passes)

# --- seed marker ---
mysql("CREATE TABLE IF NOT EXISTS bin_manager.t7_marker (id INT PRIMARY KEY, note VARCHAR(64));"
      "REPLACE INTO bin_manager.t7_marker VALUES (1,'pre-backup-state');")
subprocess.run(["docker", "exec", REDIS, "redis-cli", "SET", "t8stale", "should-be-flushed"],
               capture_output=True)
# with a password the container authenticates for us (REDISCLI_AUTH). A failed SET would make the
# "key was flushed" check below pass for the wrong reason, so the precondition is checked here.
_seeded = subprocess.run(["docker", "exec", REDIS, "redis-cli", "GET", "t8stale"],
                         capture_output=True, text=True).stdout.strip()
check("T8 precondition: the stale key is really set before the restore", _seeded == "should-be-flushed", repr(_seeded))
_noauth = subprocess.run(["docker", "exec", REDIS, "sh", "-c", "unset REDISCLI_AUTH; redis-cli ping"],
                         capture_output=True, text=True).stdout
_has_pw = subprocess.run(["docker", "exec", REDIS, "sh", "-c", 'test -n "$REDIS_PASSWORD"']).returncode == 0
check("T8 a redis with a password answers NOAUTH without credentials (skipped when the stack has no password)",
      (not _has_pw) or "NOAUTH" in _noauth, repr(_noauth))

# knowledge base content: unicode, a vector column (the extension has to come back)
psql("drop table if exists kb, later; create extension if not exists vector;"
     "create table kb(id int primary key, body text, v vector(3));"
     "insert into kb select g, 'chunk \u00e9\ud55c ' || g, '[1,2,3]' from generate_series(1,500) g;")
PG_SIG = psql(SIG)
ORIGINAL_PW = env_password()

# --- T7 backup ---
ts = cli._do_backup(WORKTREE)
check("T7 backup returned ts", bool(ts), str(ts))
bdir = os.path.join(WORKTREE, "backups", ts or "")
check("T7 mysql.sql.gz exists+nonempty",
      ts and os.path.getsize(os.path.join(bdir, "mysql.sql.gz")) > 10000)
rc = subprocess.run(["gunzip", "-t", os.path.join(bdir, "mysql.sql.gz")]).returncode
check("T7 gunzip -t passes", rc == 0)
man = json.load(open(os.path.join(bdir, "manifest.json")))
_lock = json.load(open(os.path.join(WORKTREE, "versions.lock")))
_man_commit = man.get("versions_lock_target_commit") or man.get("target_commit")
check("T7 manifest target_commit MATCHES versions.lock",
      bool(_man_commit) and _man_commit == _lock.get("target_commit"),
      f"manifest={_man_commit!r} lock={_lock.get('target_commit')!r}")
check("T7 dir mode 700", oct(os.stat(bdir).st_mode & 0o777) == "0o700", oct(os.stat(bdir).st_mode & 0o777))
gz = os.path.join(bdir, "mysql.sql.gz")
check("T7 file mode 600", oct(os.stat(gz).st_mode & 0o777) == "0o600", oct(os.stat(gz).st_mode & 0o777))
check("T7 config/.env or versions.lock copied",
      os.path.exists(os.path.join(bdir, "config", "versions.lock")))

pgd = os.path.join(bdir, "postgres.dump")
check("T9 postgres.dump is in the backup (600) and in the manifest",
      os.path.getsize(pgd) > 1000 and oct(os.stat(pgd).st_mode & 0o777) == "0o600" and "postgres.dump" in man["sizes"])

# --- mutate: simulate post-backup damage ---
psql("update kb set body = 'DAMAGED' where id <= 10; delete from kb where id > 400; create table later(id int);")
# as if this were another install: a volume initialized with another password
NEW_PW = secrets.token_hex(12)
psql("alter role voipbin password '%s'" % NEW_PW)
env_password(NEW_PW)
mysql("UPDATE bin_manager.t7_marker SET note='DAMAGED' WHERE id=1;")
assert mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;") == "DAMAGED"

# as if this were another install: the broker has another password too
check("T10 precondition: the broker answers", mq_wait())
MQ_ORIGINAL = env_get("RABBITMQ_DEFAULT_PASS")
DRIFTED = "drifted-" + secrets.token_hex(8)
mq(["rabbitmqctl", "change_password", "voipbin"], stdin=DRIFTED + "\n", check_ok=True)
env_set(RABBITMQ_DEFAULT_PASS=DRIFTED)

# --- T8a: the stopped-services guard FIRES for another container of the stack, not for rabbitmq ---
subprocess.run(["docker", "run", "-d", "--name", "voipbin-test-other-1", "--label",
                "com.docker.compose.project=voipbin-test", "alpine:3", "sleep", "600"], capture_output=True, check=True)
pre = mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;")
out = restore(ts)
post = mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;")
check("T8a guard refuses restore while another service runs (no import happened), rabbitmq is not listed, exit 1",
      pre == post == "DAMAGED" and "- voipbin-test-other-1" in out and "- " + MQ not in out and cli.last_rc == 1,
      f"pre={pre} post={post} rc={cli.last_rc}")
subprocess.run(["docker", "rm", "-f", "voipbin-test-other-1"], capture_output=True)

# --- T8 restore (needs --force; rabbitmq keeps running) ---
out = restore(ts)
check("T8 restore completes with rabbitmq running, exit 0", "Restore complete." in out and cli.last_rc == 0, cli.last_rc)
check("T8 the broker has the restored password again",
      mq_login(MQ_ORIGINAL) and not mq_login(DRIFTED))
note = mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;")
check("T8 marker row restored to pre-backup state", note == "pre-backup-state", note)
stale = subprocess.run(["docker", "exec", REDIS, "redis-cli", "GET", "t8stale"],
                       capture_output=True, text=True).stdout.strip()
check("T8 redis FLUSHALL removed stale key", stale == "", repr(stale))

check("T9 PostgreSQL rows are the backed up ones", psql(SIG) == PG_SIG, (psql(SIG), PG_SIG))
check("T9 a table the backup does not have is gone", psql("select to_regclass('public.later') is null") == "t")
check("T9 the role password matches the restored .env again",
      env_password() == ORIGINAL_PW and login(ORIGINAL_PW) and not login(NEW_PW))
logs = subprocess.run(["docker", "logs", PG], capture_output=True, text=True)
check("T9 the password is not in the server log", ORIGINAL_PW not in logs.stdout + logs.stderr)
check("T9 no temporary or previous database is left", databases() == "bin_manager,postgres", databases())

# a truncated dump is refused before anything changes
whole = open(pgd, "rb").read()
open(pgd, "wb").write(whole[:len(whole) * 6 // 10])
psql("update kb set body = 'LIVE' where id = 1")
mysql("UPDATE bin_manager.t7_marker SET note='LIVE' WHERE id=1;")
out = restore(ts)
check("T9 truncated dump: nothing changed (PostgreSQL, MySQL), temporary database removed, exit 1",
      cli.last_rc == 1 and "Nothing was changed" in out and psql("select body from kb where id = 1") == "LIVE"
      and mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;") == "LIVE" and databases() == "bin_manager,postgres",
      databases())
open(pgd, "wb").write(whole)

# leftovers of an interrupted restore, and the live database gone
psql("create database voipbin_restore; create database voipbin_restore_old;", "template1")
psql("drop database bin_manager with (force);", "template1")
with open(os.path.join(WORKTREE, ".voipbin-op.lock"), "w") as f:
    f.write("restore pid=999999 then\n")
out = restore(ts)
check("T9 rerun after an interruption (leftover databases and lock, no live database) completes",
      "Restore complete" in out and psql(SIG) == PG_SIG and "voipbin_restore," not in databases() + ",", (databases(), psql(SIG)))
psql("drop database if exists voipbin_restore_old with (force);", "template1")

# a backup made without PostgreSQL leaves the knowledge bases alone, running or not
os.remove(pgd)
man["sizes"].pop("postgres.dump")
json.dump(man, open(os.path.join(bdir, "manifest.json"), "w"))
psql("update kb set body = 'KEPT' where id = 1")
out = restore(ts)
check("T9 old backup: restored, knowledge bases kept", "Restore complete" in out
      and psql("select body from kb where id = 1") == "KEPT", out[-300:])
subprocess.run(["docker", "stop", PG], capture_output=True)
out = restore(ts)
subprocess.run(["docker", "start", PG], capture_output=True)
check("T9 old backup with postgres stopped: restored, says the password was not set",
      "Restore complete" in out and "its password was not set" in out, out[-400:])

# --- T10 the backup on another install (fresh volumes, other passwords) ---
ORIGINAL = {k: env_get(k) for k in ("MYSQL_ROOT_PASSWORD", "RABBITMQ_DEFAULT_PASS", "POSTGRES_PASSWORD")}
# the broker password holds a blank, a $ and double quotes
MARK = secrets.token_hex(8)
OTHER_MQ = 'mq $x "' + MARK + '"'
OTHER = {key: secrets.token_hex(12) for key in ORIGINAL}
OTHER["RABBITMQ_DEFAULT_PASS"] = "'" + OTHER_MQ + "'"
assert compose("down", "-v").returncode == 0
env_set(**OTHER)
cli.config["db_password"] = OTHER["MYSQL_ROOT_PASSWORD"]
r = compose("up", "-d", "--wait", "db", "redis", "postgres")
assert r.returncode == 0, r.stderr[-800:]
# the healthcheck also passes against the temporary server of the first start, which has no TCP
for _ in range(90):
    if subprocess.run(["docker", "exec", DB, "sh", "-c", 'mysqladmin ping -h 127.0.0.1 -uroot -p"$MYSQL_ROOT_PASSWORD"'],
                      capture_output=True).returncode == 0:
        break
    time.sleep(2)
mysql("CREATE DATABASE IF NOT EXISTS bin_manager; CREATE TABLE bin_manager.t7_marker (id INT PRIMARY KEY, note VARCHAR(64));"
      "INSERT INTO bin_manager.t7_marker VALUES (1,'new-install');")

out = restore(ts)
check("T10 broker stopped, other password: refused before anything changes, exit 1, names the start command",
      cli.last_rc == 1 and "Nothing was changed" in out and "docker compose up -d rabbitmq" in out
      and mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;") == "new-install"
      and env_get("MYSQL_ROOT_PASSWORD") == OTHER["MYSQL_ROOT_PASSWORD"],
      (cli.last_rc, mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;"), out[-600:]))

# started just now: the volume is being initialized while the restore asks for readiness
assert compose("up", "-d", "rabbitmq").returncode == 0
out = restore(ts)
state = subprocess.run(["docker", "inspect", "-f", "{{.State.Status}} {{.RestartCount}}", MQ],
                       capture_output=True, text=True).stdout.strip()
check("T10 broker in its first start: the restore waits, completes (exit 0) and does not kill the broker",
      cli.last_rc == 0 and "Restore complete." in out and "Waiting for RabbitMQ" in out and state == "running 0",
      (cli.last_rc, state, out[-600:]))
check("T10 data of the backup is there", mysql("SELECT note FROM bin_manager.t7_marker WHERE id=1;") == "pre-backup-state")
mq_wait()
check("T10 the broker logs in with the backup's password and no longer with the new install's",
      mq_login(ORIGINAL["RABBITMQ_DEFAULT_PASS"]) and not mq_login(OTHER_MQ))

# as after an interrupted restore: the configuration is the backup's, the broker still has the other
# password. The same restore once more (the db container still has the new install's root password).
LEFT_BEHIND = "left-behind-" + secrets.token_hex(8)
mq(["rabbitmqctl", "change_password", "voipbin"], stdin=LEFT_BEHIND + "\n", check_ok=True)
out = restore(ts)
check("T10 the same restore again completes, exit 0, and gives the broker the backup's password",
      cli.last_rc == 0 and "Restore complete." in out and mq_login(ORIGINAL["RABBITMQ_DEFAULT_PASS"])
      and not mq_login(LEFT_BEHIND), (cli.last_rc, out[-600:]))

subprocess.run(["docker", "stop", MQ], capture_output=True)
out = restore(ts)
check("T10 broker stopped, unchanged configuration: completes (exit 0) and says it was not checked",
      cli.last_rc == 0 and "was not checked. If this backup" in out and "docker compose up -d rabbitmq" in out,
      (cli.last_rc, out[-600:]))
subprocess.run(["docker", "start", MQ], capture_output=True)
mq_wait()

logs = subprocess.run(["docker", "logs", MQ], capture_output=True, text=True)
text = logs.stdout + logs.stderr
check("T10 the broker log shows the change and holds no password",
      "changed password for user" in text and ORIGINAL["RABBITMQ_DEFAULT_PASS"] not in text and MARK not in text)

print()
failed = [r for r in results if not r[1]]
print(f"{len(results)-len(failed)}/{len(results)} passed")
sys.exit(1 if failed else 0)
