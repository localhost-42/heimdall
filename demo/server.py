from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs
from pathlib import Path
from threading import Lock
import json

ROOT = Path(__file__).resolve().parent
users = [
    {"id": 1, "name": "Alice"},
    {"id": 2, "name": "Bob"},
]
lock = Lock()


class Handler(BaseHTTPRequestHandler):
    def send_bytes(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def send_json(self, status, data):
        self.send_bytes(
            status,
            json.dumps(data).encode("utf-8"),
            "application/json; charset=utf-8",
        )

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path in ("/", "/users", "/settings"):
            self.send_bytes(
                200,
                (ROOT / "index.html").read_bytes(),
                "text/html; charset=utf-8",
            )
        elif url.path == "/api/health":
            self.send_json(200, {"status": "ok"})
        elif url.path == "/api/users":
            query = parse_qs(url.query).get("q", [""])[0]
            with lock:
                # BUG 2: search is case sensitive.
                items = [u.copy() for u in users if query in u["name"]]
            self.send_json(200, {"users": items})
        else:
            self.send_json(404, {"message": "Not found"})

    def do_POST(self):
        if urlsplit(self.path).path != "/api/users":
            self.send_json(404, {"message": "Not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 4096:
                raise ValueError("Invalid length")
            data = json.loads(self.rfile.read(length))
            if not isinstance(data, dict):
                raise ValueError("Expected object")
            name = data.get("name")
            if not isinstance(name, str):
                raise ValueError("Invalid name")
            name = name.strip()
        except (ValueError, TypeError, UnicodeError):
            self.send_json(400, {"message": "Invalid request"})
            return
        # BUG 1: an empty name should return 400, but is accepted.
        with lock:
            user = {"id": max(u["id"] for u in users) + 1, "name": name}
            users.append(user)
        self.send_json(201, user)


if __name__ == "__main__":
    print("HEIMDALL Demo running on port 8080", flush=True)
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
