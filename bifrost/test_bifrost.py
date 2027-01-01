"""Local regression tests for Auth, credentials and the HTTP startup probe.

Run with Python 3.12/3.13 and requirements installed; no model or Docker needed.
"""
import asyncio
import concurrent.futures
import http.client
import json
import os
import socket
import shutil
import subprocess
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import httpx
import uvicorn
from app import BifrostApp, HerculesClient
from bootstrap import initialize, probe

TOKEN = "f" * 64
CODE = "a" * 32
NAV = {"X-Original-Method": "GET", "X-Original-Accept": "text/html", "X-Original-Fetch-Mode": "navigate"}


class AuthTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.calls = []
        self.status = 200
        self.payload = {"url": "http://127.0.0.1:7373/login?code=" + CODE}
        self.health = {"status": "ok", "version": "2.3.1"}

        def upstream(request):
            self.calls.append(request)
            assert request.headers["authorization"] == "Bearer " + TOKEN
            assert request.headers["host"] == "127.0.0.1:7373"
            assert request.url.host == "hercules"
            if request.url.path == "/api/health":
                return httpx.Response(self.status, json=self.health)
            return httpx.Response(self.status, json=self.payload)

        self.upstream = HerculesClient(TOKEN, httpx.MockTransport(upstream))
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=BifrostApp(self.upstream)), base_url="http://auth")

    async def asyncTearDown(self):
        await self.client.aclose()
        await self.upstream.close()

    async def test_native_redirect(self):
        r = await self.client.get("/internal/sign-in", headers=NAV)
        self.assertEqual(r.status_code, 303)
        self.assertEqual(r.headers["location"], "/login?code=" + CODE)
        self.assertEqual(r.headers["cache-control"], "no-store")
        self.assertNotIn(TOKEN, str(r.headers))
        self.assertEqual(self.calls[0].method, "POST")

    async def test_api_non_navigation_not_minted(self):
        for update in ({"X-Original-Accept": "application/json"},
                       {"X-Original-Fetch-Mode": "cors"},
                       {"X-Original-Method": "POST"}):
            r = await self.client.get("/internal/sign-in", headers=NAV | update)
            self.assertEqual(r.status_code, 401)
        self.assertEqual(self.calls, [])

    async def test_non_internal_paths(self):
        self.assertEqual((await self.client.get("/")).status_code, 404)
        self.assertEqual((await self.client.post("/internal/sign-in")).status_code, 405)
        self.assertEqual(self.calls, [])

    async def test_readiness_no_mint(self):
        self.assertEqual((await self.client.get("/healthz")).status_code, 200)
        self.assertEqual(self.calls, [])
        r = await self.client.get("/readyz")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(self.calls[0].url.path, "/api/health")
        self.assertEqual(r.text.strip(), "ready")

    async def test_readiness_wrong_version(self):
        self.health["version"] = "other"
        self.assertEqual((await self.client.get("/readyz")).status_code, 503)

    async def test_failure_and_recovery(self):
        self.status = 500
        r = await self.client.get("/internal/sign-in", headers=NAV)
        self.assertEqual(r.status_code, 503)
        self.assertEqual(r.headers["retry-after"], "5")
        self.status = 200
        self.assertEqual((await self.client.get("/internal/sign-in", headers=NAV)).status_code, 303)

    async def test_reject_invalid_urls(self):
        for payload in ({"url":"http://example.test/wrong?code="+CODE}, {"url":123},
                        {"url":"http://example.test/login?code=bad"},
                        {"url":"http://example.test/login?code="+CODE+"&code="+CODE},
                        {"url":"http://example.test/login?code="+CODE+"#fragment","oversize":"x"*17000}):
            self.payload = payload
            self.assertEqual((await self.client.get("/internal/sign-in", headers=NAV)).status_code, 503)

    async def test_upstream_redirect_never_followed(self):
        self.status = 302
        self.assertEqual((await self.client.get("/internal/sign-in", headers=NAV)).status_code, 503)
        self.assertEqual(len(self.calls), 1)

    async def test_timeout(self):
        async def fail(request):
            raise httpx.ReadTimeout("timeout")
        client = HerculesClient(TOKEN, httpx.MockTransport(fail))
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=BifrostApp(client)), base_url="http://auth") as browser:
            self.assertEqual((await browser.get("/internal/sign-in", headers=NAV)).status_code, 503)
        await client.close()

    async def test_concurrent_signins(self):
        responses = await asyncio.gather(*(self.client.get("/internal/sign-in", headers=NAV) for _ in range(20)))
        self.assertTrue(all(r.status_code == 303 for r in responses))
        self.assertEqual(len(self.calls), 20)


class FakeBifrost(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        self.send_response(404)
        self.end_headers()

    def do_GET(self):
        cookie = self.headers.get("Cookie") == "hercules_session=mock"
        if self.path == "/_bifrost/ready":
            self.send_response(200)
            body = b"ready\n"
        elif self.path == "/api/health":
            self.send_response(200 if cookie else 401)
            body = b'{"status":"ok","version":"2.3.1"}' if cookie else b""
        elif self.path == "/login?code=" + CODE:
            self.send_response(303)
            self.send_header("Location", "/")
            self.send_header("Set-Cookie", "hercules_session=mock; HttpOnly; SameSite=Strict; Path=/")
            body = b""
        elif self.path == "/" and cookie:
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            body = b"<html>test</html>"
        else:
            self.send_response(303)
            self.send_header("Location", "/login?code=" + CODE)
            body = b""
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class DeploymentProbeTests(unittest.TestCase):
    def test_full_probe(self):
        server = ThreadingHTTPServer(("127.0.0.1", 0), FakeBifrost)
        t = threading.Thread(target=server.serve_forever, daemon=True)
        t.start()
        try:
            self.assertTrue(probe("127.0.0.1", server.server_port, "localhost")["ready"])
        finally:
            server.shutdown()
            server.server_close()
            t.join()


class SecretTests(unittest.TestCase):
    def test_atomic_concurrent_and_private(self):
        with tempfile.TemporaryDirectory() as d:
            with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
                list(pool.map(initialize, [d] * 8))
            f = Path(d) / ".env"
            value = f.read_bytes()
            self.assertEqual(f.stat().st_mode & 0o777, 0o600)
            initialize(d)
            self.assertEqual(value, f.read_bytes())
            self.assertRegex(value, rb"^HERCULES_DAEMON_TOKEN=[0-9a-f]{64}\n$")
            self.assertEqual(list(Path(d).glob(".env.tmp-*")), [])

    def test_invalid_secret_not_overwritten(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / ".env"
            f.write_text("bad")
            with self.assertRaises(ValueError):
                initialize(d)
            self.assertEqual(f.read_text(), "bad")

    def test_symlink_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            other = Path(d) / "other"
            other.write_text("keep")
            (Path(d) / ".env").symlink_to(other)
            with self.assertRaises(OSError):
                initialize(d)
            self.assertEqual(other.read_text(), "keep")


class UvicornSocketTest(unittest.TestCase):
    def test_real_uvicorn_http(self):
        def upstream(request):
            return httpx.Response(200, json={"url": "http://localhost/login?code=" + CODE})
        app = BifrostApp(HerculesClient(TOKEN, httpx.MockTransport(upstream)))
        # Bind a real socket before starting the server; no race for a free port.
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        port = listener.getsockname()[1]
        config = uvicorn.Config(app, log_level="critical", access_log=False, ws="none", http="h11")
        server = uvicorn.Server(config)
        t = threading.Thread(target=server.run, kwargs={"sockets":[listener]}, daemon=True)
        t.start()
        try:
            until = time.monotonic() + 5
            while not server.started and time.monotonic() < until:
                time.sleep(0.02)
            self.assertTrue(server.started)
            con = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                con.request("GET", "/internal/sign-in", headers=NAV)
                res = con.getresponse()
                self.assertEqual(res.status, 303)
                self.assertEqual(res.getheader("Location"), "/login?code="+CODE)
                res.read()
            finally:
                con.close()
        finally:
            server.should_exit = True
            t.join(timeout=5)
            listener.close()
            self.assertFalse(t.is_alive())



ROOT = Path(__file__).resolve().parents[1]
MOCK = r'''#!/usr/bin/env python3
import os, sys
from pathlib import Path
a=sys.argv[1:]
with open(os.environ["MOCK_LOG"],"a") as f:
    f.write(" ".join(a)+"\n")
if a == ["info"] or a == ["compose","version"]:
    sys.exit(0)
if a == ["compose","up","--help"]:
    print("--wait --wait-timeout --pull --force-recreate --no-recreate --no-build")
    sys.exit(0)
if a[0]=="image" and a[1]=="inspect":
    sys.exit(0)
if a[0]=="inspect":
    if "config-hash" in a[2]:
        print("b"*64 if os.environ.get("MOCK_CHANGED")=="1" else "a"*64)
    elif "Health" in a[2]:
        print("healthy")
    else:
        print("running")
    sys.exit(0)
if a[0]=="compose":
    a=a[1:]
    if a[0]=="--profile": a=a[2:]
    if a[:2]==["config","--quiet"]: sys.exit(0)
    if a[:2]==["config","--hash"]:
        assert a[2:] == ["*"]
        for name in ("hercules","bifrost-auth","bifrost","qa-demo"): print(name,"a"*64)
        sys.exit(0)
    if a[:3]==["ps","--all","-q"]:
        print("mock-"+a[-1])
        sys.exit(0)
    if a[:2]==["ps","-q"]:
        print("mock-"+a[-1])
        sys.exit(0)
    if a[0] in ("ps","up","build"): sys.exit(0)
    if a[0]=="exec":
        if "doctor" in a:
            print("  ok    reachable  fake\n  ok    model fake\nResult: OK")
        elif "python" in a:
            sys.stdin.read()
        sys.exit(0)
sys.exit(99)
'''

class StartScriptTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        for f in ("start.sh", "compose.yaml"):
            shutil.copyfile(ROOT/f,self.root/f)
        shutil.copytree(ROOT/"bifrost",self.root/"bifrost",ignore=shutil.ignore_patterns("__pycache__", ".env", ".init.lock", ".start.lock"))
        # The real HTTP probe is covered separately; stub it only in this test.
        bootstrap = self.root / "bifrost" / "bootstrap.py"
        source = bootstrap.read_text()
        bootstrap.write_text(source.replace(
            '    main()\n', '    if sys.argv[1] == "probe":\n        print(' + repr('{"ready": true}') + ')\n    else:\n        main()\n'
        ))
        (self.root/".env").write_text(
            "LLM_PROVIDER=vllm\nLLM_BASE_URL=http://192.168.1.1:8000/v1\n"
            "LLM_MODEL=fake\nLLM_AUTH=none\nHEIMDALL_BIND=127.0.0.1\nHEIMDALL_PORT=7000\n"
        )
        (self.root/".env").chmod(0o600)
        self.config=self.root/"workspace/.hercules/config.yaml"
        self.config.parent.mkdir(parents=True)
        self.config.write_text("previous")
        self.bin=self.root/"bin"
        self.bin.mkdir()
        (self.bin/"docker").write_text(MOCK)
        (self.bin/"docker").chmod(0o755)
        self.log=self.root/"commands.log"
        self.env={**os.environ,"PATH":str(self.bin)+":"+os.environ["PATH"],"MOCK_LOG":str(self.log)}
        # No real model secrets or inherited settings in this simulation.
        for k in tuple(self.env):
            if k.startswith(("LLM_", "HEIMDALL_", "HERCULES_", "MODEL_API_KEY", "EGRESS_POLICY")):
                self.env.pop(k)
    def tearDown(self):
        self.tmp.cleanup()
    def run_start(self,*args,changed=False):
        env={**self.env,"MOCK_CHANGED":"1" if changed else "0"}
        return subprocess.run(["bash",str(self.root/"start.sh"),*args],env=env,capture_output=True,text=True,timeout=15)
    def test_mismatch_refuses_to_replace_configuration(self):
        r=self.run_start(changed=True)
        self.assertNotEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertIn("Configuration changed",r.stderr)
        self.assertEqual(self.config.read_text(),"previous")
        self.assertNotIn("compose up -d",self.log.read_text())
    def test_normal_start_preserves_containers(self):
        r=self.run_start("--offline")
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        commands=self.log.read_text()
        self.assertIn("--no-recreate",commands)
        self.assertIn("--pull never",commands)
        self.assertIn("HEIMDALL IS ONLINE",r.stdout)
        self.assertTrue(list((self.root/"workspace/reports").glob("*-bifrost.json")))
    def test_explicit_maintenance_allows_changes(self):
        r=self.run_start("--recreate",changed=True)
        self.assertEqual(r.returncode,0,r.stdout+r.stderr)
        self.assertIn("--force-recreate",self.log.read_text())
        self.assertNotEqual(self.config.read_text(),"previous")


if __name__ == "__main__":
    unittest.main()
