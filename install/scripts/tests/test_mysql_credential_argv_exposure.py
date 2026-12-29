#!/usr/bin/env python3
"""Regression test for 42b9d60: MySQL root password host-argv exposure.

f155290 introduced `docker exec voipbin-db mysql ... -p"${MYSQL_ROOT_PASSWORD:-root_password}"`
in scripts/start.sh and scripts/init_database.sh. That naive substitution
expands `${MYSQL_ROOT_PASSWORD}` in the HOST shell *before* `docker exec`
execs, so the real password lands in the `docker exec` process's argv --
visible to any local user on the box via `ps aux` / `ps -ef` / `/proc/<pid>/cmdline`
for as long as the command runs.

42b9d60 fixed this by wrapping the mysql invocation in `sh -c '...'`
(single-quoted at the point START_MYSQL_IN_DB is *defined*, so the
`${MYSQL_ROOT_PASSWORD:-root_password}` text stays literal on the host and
is only expanded by `sh` *inside the container*, against the container's
own env).

The database wait now lives in scripts/common.sh (wait_for_db). This test
does NOT hand-copy its invocation -- it sources common.sh and calls the real
db_wait_probe() with the real DB_WAIT_MYSQL_TCP and DB_WAIT_MYSQL_SOCKET
scripts, so it tracks the real code path and would reproduce a regression if
the password were ever expanded on the host. It:

  1. Starts a disposable, uniquely-named MySQL container (never the live
     stack's `voipbin-db`) with a freshly generated, non-literal test
     password.
  2. Runs each probe with MYSQL_ROOT_PASSWORD exported in the host env (as it
     realistically would be after `source .env`), substituting `SELECT 1` for
     a `SELECT SLEEP(N)` so there's a window to observe the running process.
  3. While that command is in flight, repeatedly scans every host
     process's /proc/<pid>/cmdline (falls back to `ps -eo args` if /proc
     is unavailable) and asserts the test password string never appears.
  4. Asserts the query actually completed successfully (return code 0),
     proving the fix doesn't "fix" the leak by quietly breaking auth.
"""
import glob
import os
import secrets
import subprocess
import sys
import time

WORKTREE = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
COMMON_SH = os.path.join(WORKTREE, "scripts", "common.sh")
CONTAINER = "voipbin-credtest-db"
IMAGE = "mysql:8.0"
SLEEP_SECONDS = 4

# Distinctive + generated (not a fixed literal), so this doesn't itself read
# as a hardcoded credential and can't collide with any real password.
TEST_PASSWORD = "credleaktest_" + secrets.token_hex(20)

results = []


def check(name, cond, detail=""):
    results.append((name, bool(cond)))
    print(f"  {'PASS' if cond else 'FAIL'}  {name}" + (f" ({detail})" if detail and not cond else ""))


def scan_host_processes_for(needle):
    """Return the first offending cmdline containing `needle`, or None."""
    for cmdline_path in glob.glob("/proc/[0-9]*/cmdline"):
        try:
            with open(cmdline_path, "rb") as fh:
                raw = fh.read()
        except OSError:
            continue
        text = raw.replace(b"\x00", b" ").decode("utf-8", "replace")
        if needle in text:
            return f"{cmdline_path}: {text.strip()}"
    # Fallback for environments without a readable /proc (unlikely on Linux CI).
    try:
        out = subprocess.run(["ps", "-eo", "args"], capture_output=True, text=True).stdout
        if needle in out:
            return "ps -eo args: <redacted match>"
    except FileNotFoundError:
        pass
    return None


def cleanup():
    subprocess.run(["docker", "rm", "-f", CONTAINER], capture_output=True)


cleanup()  # in case a previous run left the container behind

try:
    # --- start a disposable MySQL container with the generated test password ---
    run = subprocess.run(
        [
            "docker", "run", "-d", "--name", CONTAINER,
            "-e", f"MYSQL_ROOT_PASSWORD={TEST_PASSWORD}",
            IMAGE,
        ],
        capture_output=True, text=True,
    )
    check("test MySQL container started", run.returncode == 0, run.stderr.strip())

    # --- wait for it to accept connections ---
    # Over TCP: the entrypoint's temporary bootstrap server only listens on
    # the socket.
    ready = False
    for _ in range(180):
        p = subprocess.run(
            ["docker", "exec", CONTAINER, "mysql", "-h127.0.0.1", "-uroot", f"-p{TEST_PASSWORD}", "-e", "SELECT 1"],
            capture_output=True, text=True,
        )
        if p.returncode == 0:
            ready = True
            break
        time.sleep(1)
    check("test MySQL container became ready", ready)

    env = os.environ.copy()
    env["MYSQL_ROOT_PASSWORD"] = TEST_PASSWORD  # realistic: exported host-side after `source .env`

    # --- the real probe from common.sh, once per script it runs ---
    for name in ("DB_WAIT_MYSQL_TCP", "DB_WAIT_MYSQL_SOCKET"):
        shell = (
            'source "$1"; '
            f'db_wait_probe "$2" "${{{name}/SELECT 1/SELECT SLEEP({SLEEP_SECONDS})}}" '
            '|| { echo "$DB_WAIT_PROBE_ERROR" >&2; exit 1; }'
        )
        started = time.time()
        proc = subprocess.Popen(
            ["bash", "-c", shell, "_", COMMON_SH, CONTAINER],
            env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )

        leak = None
        deadline = time.time() + SLEEP_SECONDS + 10
        while proc.poll() is None and time.time() < deadline:
            found = scan_host_processes_for(TEST_PASSWORD)
            if found:
                leak = found
                break
            time.sleep(0.1)

        stdout, stderr = proc.communicate(timeout=30)

        check(
            f"{name}: test password never appears in any host process argv while "
            "the mysql invocation is running",
            leak is None,
            leak.replace(TEST_PASSWORD, "***") if leak else "",
        )
        check(
            f"{name}: the query still succeeds and really ran (fix doesn't just hide "
            "the leak by breaking auth)",
            proc.returncode == 0 and time.time() - started >= SLEEP_SECONDS,
            f"rc={proc.returncode} stderr={stderr!r}",
        )

finally:
    cleanup()

print()
failed = [r for r in results if not r[1]]
print(f"{len(results) - len(failed)}/{len(results)} passed")
sys.exit(1 if failed else 0)
