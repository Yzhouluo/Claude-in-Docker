"""Run in a disposable desktop image with no network and tmpfs /run."""
import hashlib
import http.client
import os
from pathlib import Path
import secrets
import subprocess
import time

root = Path("/run/secrets")
root.mkdir()
token = secrets.token_hex(32)
for name in ("local_verify", "relay_verify"):
    (root / name).write_text(hashlib.sha256(token.encode()).hexdigest())
for key, shared, remote, allowed in [
    (False, False, True, True), (True, False, True, False),
    (False, True, True, False), (True, True, False, False), (True, True, True, True)
]:
    if key:
        (root / "worker_key").touch()
    else:
        (root / "worker_key").unlink(missing_ok=True)
    env = dict(os.environ, CID_SSH_RELAY=str(int(shared)), CID_RELAY_SAFE=str(int(remote)))
    proc = subprocess.Popen(["cid-gate"], env=env)
    try:
        for secret in ("wrong", token):
            for _ in range(60):
                c = http.client.HTTPConnection("127.0.0.1", 3000, timeout=3)
                try:
                    c.request("GET", "/cid/probe", headers={"Host":"127.0.0.1:13300","Authorization":"Bearer "+secret})
                    status = c.getresponse().status
                    break
                except ConnectionRefusedError:
                    time.sleep(0.05)
                finally:
                    c.close()
            else:
                raise RuntimeError("gate unavailable")
            assert (status == 204) == (allowed and secret == token), (key, shared, remote, status)
    finally:
        proc.terminate()
        proc.wait(timeout=5)
print("PASS: combined mode, missing opt-in, missing key, local-only and invalid credentials")
