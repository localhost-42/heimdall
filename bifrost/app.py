"""Internal HEIMDALL Bifrost login service; ASGI + Uvicorn.

Only Nginx is intended to reach this service. The public access policy is
deliberately open for trusted networks. No user data or credential is logged.
"""
import asyncio
import json
import logging
import os
import re
from urllib.parse import parse_qs, urlencode, urlsplit

import httpx

LOG = logging.getLogger("uvicorn.error")
BASE = "http://hercules:7373"
MAX_JSON = 16_384
LOGIN_CODE = re.compile(r"[A-Za-z0-9_-]{16,128}")
EXPECTED_VERSION = "2.3.1"


class UpstreamFailure(Exception):
    pass


class HerculesClient:
    def __init__(self, token, transport=None):
        if not re.fullmatch(r"[0-9a-f]{64}", token or ""):
            raise ValueError("Missing or invalid internal service credential")
        self.client = httpx.AsyncClient(
            base_url=BASE,
            headers={"Authorization": "Bearer " + token, "Host": "127.0.0.1:7373",
                     "Accept": "application/json"},
            timeout=httpx.Timeout(5.0, connect=2.0, pool=1.0),
            limits=httpx.Limits(max_connections=16, max_keepalive_connections=8),
            trust_env=False, follow_redirects=False, transport=transport,
        )

    async def close(self):
        await self.client.aclose()

    async def request(self, method, path):
        try:
            async with asyncio.timeout(8):
                async with self.client.stream(method, path, **({"json": {}} if method == "POST" else {})) as r:
                    if r.status_code != 200:
                        raise UpstreamFailure("unexpected upstream status")
                    body = bytearray()
                    async for chunk in r.aiter_bytes(chunk_size=4096):
                        body.extend(chunk)
                        if len(body) > MAX_JSON:
                            raise UpstreamFailure("upstream reply too large")
            result = json.loads(body)
            if not isinstance(result, dict):
                raise UpstreamFailure("invalid upstream reply")
            return result
        except (httpx.HTTPError, TimeoutError, ValueError, UnicodeError) as exc:
            raise UpstreamFailure("upstream unavailable or invalid reply") from exc

    async def ready(self):
        data = await self.request("GET", "/api/health")
        if data.get("status") != "ok" or data.get("version") != EXPECTED_VERSION:
            raise UpstreamFailure("unexpected daemon health or version")

    async def login_path(self):
        data = await self.request("POST", "/api/login-url")
        try:
            url = urlsplit(data["url"])
            codes = parse_qs(url.query).get("code", [])
            if url.path != "/login" or len(codes) != 1 or not LOGIN_CODE.fullmatch(codes[0]):
                raise ValueError("invalid code")
        except (KeyError, TypeError, AttributeError, ValueError) as exc:
            raise UpstreamFailure("invalid login response") from exc
        return "/login?" + urlencode({"code": codes[0]})


class BifrostApp:
    def __init__(self, client=None):
        self.client = client

    async def __call__(self, scope, receive, send):
        if scope["type"] == "lifespan":
            while True:
                message = await receive()
                if message["type"] == "lifespan.startup":
                    try:
                        if self.client is None:
                            self.client = HerculesClient(os.environ.get("HERCULES_DAEMON_TOKEN"))
                    except ValueError:
                        await send({"type": "lifespan.startup.failed", "message": "Invalid internal credential"})
                        return
                    await send({"type": "lifespan.startup.complete"})
                elif message["type"] == "lifespan.shutdown":
                    if self.client:
                        await self.client.close()
                    await send({"type": "lifespan.shutdown.complete"})
                    return
        if scope["type"] != "http":
            return

        async def reply(status, body=b"", location=None, retry=False):
            headers = [(b"content-type", b"text/plain; charset=utf-8"),
                       (b"cache-control", b"no-store"), (b"referrer-policy", b"no-referrer"),
                       (b"x-content-type-options", b"nosniff"),
                       (b"content-length", str(len(body)).encode())]
            if location:
                headers.append((b"location", location.encode("ascii")))
            if retry:
                headers.append((b"retry-after", b"5"))
            await send({"type": "http.response.start", "status": status, "headers": headers})
            await send({"type": "http.response.body", "body": body})

        if scope["method"] != "GET":
            await reply(405, b"Method not allowed.\n")
            return
        path = scope["path"]
        if path == "/healthz":
            await reply(200, b"ok\n")
            return
        if path == "/readyz":
            try:
                await self.client.ready()
            except UpstreamFailure:
                await reply(503, b"Daemon unavailable.\n", retry=True)
                return
            await reply(200, b"ready\n")
            return
        if path != "/internal/sign-in":
            await reply(404, b"Not found.\n")
            return
        headers = {k.lower(): v for k, v in scope["headers"]}
        accept = headers.get(b"x-original-accept", b"").lower()
        if (headers.get(b"x-original-method") != b"GET"
                or b"text/html" not in accept
                or headers.get(b"x-original-fetch-mode", b"") not in (b"", b"navigate")):
            await reply(401, b"Open the HEIMDALL home page to start a session.\n")
            return
        try:
            location = await self.client.login_path()
        except UpstreamFailure:
            LOG.warning("bifrost_sign_in_failed upstream_unavailable")
            await reply(503, b"HEIMDALL login is temporarily unavailable. Reload in a few seconds.\n", retry=True)
            return
        await reply(303, location=location)


app = BifrostApp()
