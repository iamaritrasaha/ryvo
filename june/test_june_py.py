#!/usr/bin/env python3
"""june.py handler tests (R5b): malformed JSON must never crash the server.

Drives the Starlette route handlers with hand-built Request objects (no
TestClient/httpx dependency): non-object JSON bodies must return a clean
400, not an unhandled AttributeError traceback.

Run:  .\\.venv\\Scripts\\python.exe june\\test_june_py.py
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

spec = importlib.util.spec_from_file_location("june_mod", HERE / "june.py")
june = importlib.util.module_from_spec(spec)
spec.loader.exec_module(june)

from starlette.requests import Request  # noqa: E402


def make_request(payload: bytes, *, method: str = "POST", path: str = "/api/chat", cookie: str = "") -> Request:
    headers = [
        (b"content-type", b"application/json"),
        (b"content-length", str(len(payload)).encode()),
    ]
    if cookie:
        headers.append((b"cookie", cookie.encode()))
    scope = {
        "type": "http",
        "method": method,
        "path": path,
        "raw_path": path.encode(),
        "headers": headers,
        "query_string": b"",
        "server": ("testclient", 12345),
        "client": ("127.0.0.1", 12345),
        "scheme": "http",
        "root_path": "",
        "app": None,
    }

    async def receive():
        return {"type": "http.request", "body": payload, "more_body": False}

    return Request(scope, receive)


def build_app():
    class StubClient:
        base_url = "http://127.0.0.1"

        def get_entity(self, domain, name):
            return {"value": False, "state": "OFF"}

        def switch_action(self, name, action):
            raise RuntimeError("should not be reached in these tests")

        def get_status(self):
            raise RuntimeError("should not be reached in these tests")

    auth = june.AuthManager("user", "pass")
    return june.create_app(StubClient(), auth), auth


async def call_handler(app, path: str, payload: bytes, cookie: str = ""):
    # Route handlers are closures inside create_app; find them by calling
    # the app's routes with our Request and inspecting the response.
    for route in app.routes:
        if route.path == path and "POST" in route.methods:
            handler = route.endpoint
            return await handler(make_request(payload, path=path, cookie=cookie))
    raise AssertionError(f"route {path} not found")


async def main() -> int:
    app, auth = build_app()
    token, _sid = auth.create_session_token()
    cookie = f"{june.SESSION_COOKIE}={token}"

    checks = [
        # (path, payload, expected status, description)
        ("/api/login", b"[1,2,3]", 400, "login with a JSON list"),
        ("/api/login", b'"just a string"', 400, "login with a JSON string"),
        ("/api/login", b'{"username": "u", "password": "p"}', 401, "login with an object still auths normally"),
        ("/api/chat", b'["not", "an", "object"]', 400, "chat with a JSON list"),
        ("/api/chat", b'42', 400, "chat with a JSON number"),
        ("/api/confirm", b'{"approve": true}', 409, "confirm with object but no token is 409, not a crash"),
    ]

    failed = 0
    for path, payload, want, desc in checks:
        resp = await call_handler(app, path, payload, cookie=cookie)
        got = resp.status_code
        ok = got == want
        failed += 0 if ok else 1
        print(f"{'PASS' if ok else 'FAIL'}  {desc}: status {got} (expected {want})")

    # Regression: chat with a valid object body reaches the parser (stub
    # client raises only if the intent tries the node; "help" stays local).
    resp = await call_handler(app, "/api/chat", b'{"message": "help"}', cookie=cookie)
    ok = resp.status_code == 200
    failed += 0 if ok else 1
    print(f"{'PASS' if ok else 'FAIL'}  chat with object body reaches the parser: status {resp.status_code}")

    if failed:
        print(f"\n{failed} test(s) FAILED")
        return 1
    print("\nAll june.py handler tests passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
