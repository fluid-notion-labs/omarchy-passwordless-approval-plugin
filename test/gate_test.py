#!/usr/bin/env python3
"""Integration test: run the real approve-gate binary against a scripted mock agent.

The only passing scenario (exit 0) is an exact `OK <cookie>` matching the COOKIE line.
Every other scenario must NOT exit 0 (fail closed).
Usage: test/gate_test.py [path/to/approve-gate]
"""
import os, socket, subprocess, sys, tempfile, threading, time

GATE = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(__file__), "..", "gate", "target", "release", "approve-gate")
GATE = os.path.abspath(GATE)
fails = 0


def scenario(name, steps, expect, args=(), dir_mode=0o700, serve=True, timeout=15,
             min_s=0.0, max_s=None, stderr_has=None, run_as=None, chown=None):
    """steps: list of bytes to send, or ('sleep', secs), or ('close',)."""
    global fails
    d = tempfile.mkdtemp(prefix="gt-")
    os.chmod(d, dir_mode)
    if chown is not None:
        os.chown(d, chown, chown)
    sock = os.path.join(d, "verdict.sock")
    srv = None
    if serve:
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(sock)
        if chown is not None:
            os.chmod(sock, 0o777)  # let the other uid connect so SO_PEERCRED is what stops it
        srv.listen(1)

        def agent():
            try:
                srv.settimeout(10)
                c, _ = srv.accept()
                for s in steps:
                    if isinstance(s, tuple):
                        if s[0] == "sleep":
                            time.sleep(s[1])
                        elif s[0] == "close":
                            break
                    else:
                        c.sendall(s)
                        time.sleep(0.05)
                time.sleep(0.2)
                c.close()
            except Exception:
                pass
        t = threading.Thread(target=agent, daemon=True)
        t.start()
    cmd = [GATE, "--socket", sock, *args]
    if run_as is not None:
        cmd = ["setpriv", f"--reuid={run_as}", f"--regid={run_as}", "--clear-groups", *cmd]
    t0 = time.time()
    p = subprocess.run(cmd, capture_output=True, timeout=timeout)
    el = time.time() - t0
    ok = p.returncode == expect
    if ok and el < min_s:
        ok = False
    if ok and max_s is not None and el > max_s:
        ok = False
    if ok and stderr_has and stderr_has not in p.stderr.decode():
        ok = False
    # hard invariant regardless of expectation: nothing but the approve scenario may be 0
    if expect != 0 and p.returncode == 0:
        ok = False
    print(("PASS" if ok else "FAIL"), f"{name:52s} exit={p.returncode} ({el:.2f}s) {p.stderr.decode().strip()[:70]}")
    if not ok:
        fails += 1
    if srv:
        srv.close()


C = b"COOKIE c-123\n"
# --- the single approving path
scenario("approve: COOKIE then OK <cookie>", [C, b"OK c-123\n"], 0)
# --- explicit denies
scenario("reject: DENY <cookie>", [C, b"DENY c-123\n"], 1)
scenario("no active flow: DENY -", [b"DENY -\n"], 1)
# --- verdict/cookie mismatches and malformed input (must be exit 2, never 0)
scenario("OK with different cookie", [C, b"OK other\n"], 2)
scenario("DENY with different cookie", [C, b"DENY other\n"], 2)
scenario("OK with trailing junk", [C, b"OK c-123 x\n"], 2)
scenario("lowercase ok", [C, b"ok c-123\n"], 2)
scenario("OK without cookie", [C, b"OK\n"], 2)
scenario("OK before COOKIE (no hello)", [b"OK c-123\n"], 2)
scenario("hello is not COOKIE", [b"HELLO x\n", b"OK x\n"], 2)
scenario("empty cookie", [b"COOKIE \n", b"OK \n"], 2)
scenario("cookie with space", [b"COOKIE a b\n", b"OK a b\n"], 2)
scenario("cookie too long", [b"COOKIE " + b"x" * 300 + b"\n", b"OK " + b"x" * 300 + b"\n"], 2)
scenario("over-long garbage line", [b"A" * 2000 + b"\n"], 2)
scenario("verdict with CR (CRLF)", [C, b"OK c-123\r\n"], 2)
scenario("OK with NUL appended", [C, b"OK c-123\x00\n"], 2)
scenario("approve without newline then close", [C, b"OK c-123", ("close",)], 2)
# --- agent misbehaviour
scenario("agent closes after hello (no verdict)", [C, ("close",)], 2)
scenario("agent closes immediately", [("close",)], 2)
scenario("silent after hello, --timeout 1", [C, ("sleep", 5)], 2, args=["--timeout", "1"], min_s=0.9, max_s=3, stderr_has="timeout")
scenario("silent before hello (5s hello timeout)", [("sleep", 9)], 2, min_s=4.5, max_s=7, stderr_has="timeout")
# --- environment / config failures
scenario("no socket listening", [], 2, serve=False, stderr_has="connect")
scenario("dir mode 0755 refused", [C, b"OK c-123\n"], 2, dir_mode=0o755, stderr_has="accessible")
scenario("dir mode 0770 refused", [C, b"OK c-123\n"], 2, dir_mode=0o770, stderr_has="accessible")
scenario("bad arg", [C, b"OK c-123\n"], 2, args=["--bogus"], stderr_has="unknown argument")
scenario("--timeout 0 refused", [C, b"OK c-123\n"], 2, args=["--timeout", "0"], stderr_has="out of range")
scenario("--timeout 99999 refused", [C, b"OK c-123\n"], 2, args=["--timeout", "99999"], stderr_has="out of range")
# --- peer credentials: gate runs as uid 65534, server (us, root) is a different uid
if os.geteuid() == 0:
    scenario("server is a different uid (SO_PEERCRED)", [C, b"OK c-123\n"], 2,
             run_as=65534, chown=65534, stderr_has="peer uid")
    scenario("dir owned by another uid refused", [C, b"OK c-123\n"], 2,
             run_as=65534, stderr_has="not owned")
else:
    print("SKIP peer-credential scenarios (need root to switch uid)")

print("\nFAILED:", fails) if fails else print("\nall gate scenarios passed")
sys.exit(1 if fails else 0)
