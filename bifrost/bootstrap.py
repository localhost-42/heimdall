"""Host initialization and end-to-end verification for Bifrost; stdlib only."""
import argparse
import fcntl
import http.client
import json
import os
import re
import secrets
import stat
import sys
import tempfile
import time
import urllib.request
from http.cookies import CookieError, SimpleCookie
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

def initialize(directory):
    directory = Path(directory)
    path = directory / ".env"
    # This lock is deliberately persistent to serialize simultaneous starts.
    lock_fd = os.open(directory / ".init.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except FileNotFoundError:
            value = ("HERCULES_DAEMON_TOKEN=" + secrets.token_hex(32) + "\n").encode()
            fd, temp = tempfile.mkstemp(prefix=".env.tmp-", dir=directory)
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(value)
                    f.flush()
                    os.fsync(f.fileno())
                # Do not overwrite an existing credential, even if another
                # process outside the initializer created it in the meantime.
                os.link(temp, path, follow_symlinks=False)
                directory_fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
                try:
                    os.fsync(directory_fd)
                finally:
                    os.close(directory_fd)
            finally:
                Path(temp).unlink(missing_ok=True)
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                raise ValueError("credential is not a regular file")
            os.fchmod(f.fileno(), 0o600)
            if not re.fullmatch(rb"HERCULES_DAEMON_TOKEN=[0-9a-f]{64}\n?", f.read(128)):
                raise ValueError("invalid credential format")
    finally:
        os.close(lock_fd)

VERSION = "2.3.1"


def probe(address, port, host):
    base = {"Host": f"{host}:{port}", "Accept": "text/html", "Sec-Fetch-Mode": "navigate"}

    def request(path, *, cookie=None, api=False, method="GET", read=False):
        connection = http.client.HTTPConnection(address, port, timeout=10)
        try:
            headers = dict(base)
            if api:
                headers.update({"Accept": "application/json", "Sec-Fetch-Mode": "same-origin"})
            if cookie:
                headers["Cookie"] = cookie
            connection.request(method, path, headers=headers)
            response = connection.getresponse()
            body = response.read(65537) if read else b""
            if len(body) > 65536:
                raise ValueError("diagnostic response is too large")
            return response.status, response.headers, body
        finally:
            connection.close()

    status, _, body = request("/_bifrost/ready", read=True)
    if status != 200 or body.strip() != b"ready":
        raise ValueError(f"Bifrost readiness check returned HTTP {status}")
    status, _, _ = request("/api/health", api=True)
    if status != 401:
        raise ValueError(f"Unauthenticated REST API returned HTTP {status}, expected 401")
    status, _, _ = request("/api/login-url", api=True, method="POST")
    if status != 404:
        raise ValueError(f"Private login API returned HTTP {status}, expected 404")
    status, headers, _ = request("/")
    if status != 303:
        raise ValueError(f"initial navigation returned HTTP {status}, expected 303")
    location = headers.get("Location", "")
    path = urlsplit(location)
    if path.scheme or path.netloc or path.path != "/login" or not parse_qs(path.query).get("code"):
        raise ValueError("Bifrost did not return a local login redirect")
    status, headers, _ = request(location)
    if status != 303 or headers.get("Location") != "/":
        raise ValueError(f"native login returned HTTP {status} or an unexpected redirect")
    jar = SimpleCookie()
    jar.load(headers.get("Set-Cookie", ""))
    session = jar.get("hercules_session")
    if not session or not session.value or not session["httponly"] or session["samesite"].lower() != "strict":
        raise ValueError("native login did not issue an HttpOnly SameSite=Strict session")
    cookie = "hercules_session=" + session.value
    status, headers, _ = request("/", cookie=cookie)
    if status != 200 or "text/html" not in headers.get("Content-Type", ""):
        raise ValueError(f"authenticated UI returned HTTP {status} or non-HTML content")
    status, _, body = request("/api/health", cookie=cookie, api=True, read=True)
    try:
        health = json.loads(body)
        valid = isinstance(health, dict) and health.get("status") == "ok" and health.get("version") == VERSION
    except (ValueError, UnicodeError):
        valid = False
    if status != 200 or not valid:
        raise ValueError(f"authenticated REST API returned HTTP {status} or unexpected daemon health")
    return {"ready": True, "anonymous_api": "denied", "login_api": "private",
            "session": "verified", "ui": "verified", "api": "verified", "version": VERSION}


def health():
    # Run only inside the Auth container. Do not follow host proxy settings.
    with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(
        "http://127.0.0.1:8081/readyz", timeout=10
    ) as response:
        if response.status != 200 or response.read(64).strip() != b"ready":
            raise ValueError("Bifrost is not ready")


def main():
    parser = argparse.ArgumentParser(description="Bifrost startup and health tools")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("init", help="Create or validate the private daemon credential")
    commands.add_parser("health", help="Check Auth readiness inside the container")
    check = commands.add_parser("probe", help="Verify public UI and native session")
    check.add_argument("address")
    check.add_argument("port", type=int)
    check.add_argument("host")
    args = parser.parse_args()
    if args.command == "init":
        try:
            initialize(Path(__file__).resolve().parent)
        except (OSError, ValueError):
            raise SystemExit("Bifrost credential initialization failed; check bifrost/.env and permissions. Existing credentials were not replaced.") from None
        print("Bifrost internal credential verified.")
    elif args.command == "health":
        try:
            health()
        except (OSError, ValueError):
            raise SystemExit(1) from None
    else:
        deadline = time.monotonic() + 60
        while True:
            try:
                print(json.dumps(probe(args.address, args.port, args.host), sort_keys=True))
                break
            except (OSError, http.client.HTTPException, ValueError, CookieError) as exc:
                if time.monotonic() >= deadline:
                    detail = str(exc) if type(exc) is ValueError else type(exc).__name__
                    print(json.dumps({"ready": False, "error": detail}), file=sys.stderr)
                    raise SystemExit(1) from None
                time.sleep(2)


if __name__ == "__main__":
    main()
