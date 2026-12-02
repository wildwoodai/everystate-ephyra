#!/usr/bin/env python3
"""Deterministic Localhost HTTP Fault-Injection Proxy / Stub Server for Tier 2 UI Replay.

Allows Playwright (Web), XCUITest (iOS/macOS), and FlaUI (Windows) to deterministically
replay exact `everystate` network interleavings (out-of-order responses, mid-flight delays,
500s, dropped connections) without flaky `sleep()` calls.

Zero external dependencies (Python 3 stdlib only, multi-threaded HTTP server).

Usage:
  python3 fault_proxy.py --port 18080 [--upstream http://127.0.0.1:3000]

Control Plane API (called by the Tier 2 test runner):
  POST /__fault/reset                       Clear all rules & pending held requests
  POST /__fault/hold                        Hold matching requests until released
       Body: {"pathPrefix": "/api/pay", "method": "POST"}
  GET  /__fault/pending                     List currently held requests [{id, method, path, body}]
  POST /__fault/release/<id>                Release held request <id> (optional override status/body/delayMs)
       Body: {"status": 200, "body": {"ok": true}, "headers": {}, "delayMs": 0}
  POST /__fault/release-next                Release oldest (or index N) held request for deterministic reordering
       Body: {"index": 0, "status": 200, "body": {"ok": true}}
  POST /__fault/fail/<id>                   Fail held request <id> with error status (default 500) or abort ("abort": true)
  POST /__fault/respond                     Configure immediate canned response rule
       Body: {"pathPrefix": "/api/items", "status": 200, "body": {"items": []}}
  GET  /__fault/health                      Returns {"ok": true}
"""

from __future__ import annotations

import argparse
import json
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


class HeldRequest:
    def __init__(self, req_id: int, method: str, path: str, body: bytes) -> None:
        self.id = req_id
        self.method = method
        self.path = path
        self.body = body
        self.event = threading.Event()
        self.action: dict[str, Any] = {"status": 200, "body": {"ok": True}, "headers": {}, "abort": False}


class FaultState:
    def __init__(self, upstream: str | None) -> None:
        self.upstream = upstream.rstrip("/") if upstream else None
        self.lock = threading.Lock()
        self.next_id = 1
        self.hold_rules: list[dict[str, str]] = []
        self.response_rules: list[dict[str, Any]] = []
        self.pending: list[HeldRequest] = []

    def reset(self) -> None:
        with self.lock:
            for item in self.pending:
                item.action = {"status": 503, "body": {"error": "reset"}, "headers": {}, "abort": False}
                item.event.set()
            self.pending.clear()
            self.hold_rules.clear()
            self.response_rules.clear()

    def matches_hold(self, method: str, path: str) -> bool:
        with self.lock:
            for rule in self.hold_rules:
                m = rule.get("method", "*").upper()
                p = rule.get("pathPrefix", "/")
                if (m == "*" or m == method.upper()) and path.startswith(p):
                    return True
        return False

    def match_canned(self, method: str, path: str) -> dict[str, Any] | None:
        with self.lock:
            for rule in self.response_rules:
                m = rule.get("method", "*").upper()
                p = rule.get("pathPrefix", "/")
                if (m == "*" or m == method.upper()) and path.startswith(p):
                    return dict(rule)
        return None

    def enqueue(self, method: str, path: str, body: bytes) -> HeldRequest:
        with self.lock:
            req = HeldRequest(self.next_id, method, path, body)
            self.next_id += 1
            self.pending.append(req)
            return req

    def pop_by_id(self, req_id: int) -> HeldRequest | None:
        with self.lock:
            for i, item in enumerate(self.pending):
                if item.id == req_id:
                    return self.pending.pop(i)
        return None

    def pop_by_index(self, index: int) -> HeldRequest | None:
        with self.lock:
            if 0 <= index < len(self.pending):
                return self.pending.pop(index)
        return None

    def list_pending(self) -> list[dict[str, Any]]:
        with self.lock:
            return [
                {
                    "id": item.id,
                    "method": item.method,
                    "path": item.path,
                    "body": item.body.decode("utf-8", errors="replace"),
                }
                for item in self.pending
            ]


def make_handler(state: FaultState) -> type[BaseHTTPRequestHandler]:
    class FaultProxyHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args: Any) -> None:
            # Keep stdout/stderr quiet unless errors occur
            return

        def read_body(self) -> bytes:
            length = int(self.headers.get("Content-Length", "0") or "0")
            return self.rfile.read(length) if length > 0 else b""

        def send_json(self, status: int, payload: Any, extra_headers: dict[str, str] | None = None) -> None:
            raw = json.dumps(payload).encode("utf-8") if not isinstance(payload, (bytes, bytearray)) else bytes(payload)
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "*")
            for k, v in (extra_headers or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(raw)

        def handle_control(self, method: str) -> None:
            body = self.read_body()
            data = json.loads(body.decode("utf-8")) if body.strip() else {}

            if self.path == "/__fault/health":
                self.send_json(200, {"ok": True})
                return
            if self.path == "/__fault/reset" and method == "POST":
                state.reset()
                self.send_json(200, {"ok": True})
                return
            if self.path == "/__fault/hold" and method == "POST":
                with state.lock:
                    state.hold_rules.append(
                        {"method": str(data.get("method", "*")), "pathPrefix": str(data.get("pathPrefix", "/"))}
                    )
                self.send_json(200, {"ok": True, "holdRules": len(state.hold_rules)})
                return
            if self.path == "/__fault/respond" and method == "POST":
                with state.lock:
                    state.response_rules.append(data)
                self.send_json(200, {"ok": True, "responseRules": len(state.response_rules)})
                return
            if self.path == "/__fault/pending" and method == "GET":
                self.send_json(200, {"pending": state.list_pending()})
                return
            if self.path == "/__fault/release-next" and method == "POST":
                idx = int(data.get("index", 0))
                req = state.pop_by_index(idx)
                if req is None:
                    self.send_json(404, {"error": f"no held request at index {idx}"})
                    return
                req.action = {
                    "status": int(data.get("status", 200)),
                    "body": data.get("body", {"ok": True}),
                    "headers": data.get("headers", {}),
                    "delayMs": int(data.get("delayMs", 0)),
                    "abort": bool(data.get("abort", False)),
                }
                req.event.set()
                self.send_json(200, {"released": req.id, "path": req.path})
                return
            if self.path.startswith("/__fault/release/") and method == "POST":
                req_id = int(self.path.rsplit("/", 1)[1])
                req = state.pop_by_id(req_id)
                if req is None:
                    self.send_json(404, {"error": f"request {req_id} not found"})
                    return
                req.action = {
                    "status": int(data.get("status", 200)),
                    "body": data.get("body", {"ok": True}),
                    "headers": data.get("headers", {}),
                    "delayMs": int(data.get("delayMs", 0)),
                    "abort": bool(data.get("abort", False)),
                }
                req.event.set()
                self.send_json(200, {"released": req.id})
                return
            if self.path.startswith("/__fault/fail/") and method == "POST":
                req_id = int(self.path.rsplit("/", 1)[1])
                req = state.pop_by_id(req_id)
                if req is None:
                    self.send_json(404, {"error": f"request {req_id} not found"})
                    return
                req.action = {
                    "status": int(data.get("status", 500)),
                    "body": data.get("body", {"error": "injected failure"}),
                    "headers": data.get("headers", {}),
                    "delayMs": int(data.get("delayMs", 0)),
                    "abort": bool(data.get("abort", False)),
                }
                req.event.set()
                self.send_json(200, {"failed": req.id})
                return

            self.send_json(404, {"error": f"unknown control endpoint: {method} {self.path}"})

        def handle_app_request(self, method: str) -> None:
            if method == "OPTIONS":
                self.send_json(204, b"")
                return
            body = self.read_body()

            if state.matches_hold(method, self.path):
                held = state.enqueue(method, self.path, body)
                released = held.event.wait(timeout=30.0)
                if not released:
                    self.send_json(504, {"error": "fault_proxy hold timed out"})
                    return
                act = held.action
                if act.get("delayMs", 0) > 0:
                    time.sleep(act["delayMs"] / 1000.0)
                if act.get("abort"):
                    self.close_connection = True
                    return
                self.send_json(int(act.get("status", 200)), act.get("body", {"ok": True}), act.get("headers"))
                return

            canned = state.match_canned(method, self.path)
            if canned is not None:
                self.send_json(int(canned.get("status", 200)), canned.get("body", {"ok": True}), canned.get("headers"))
                return

            if state.upstream:
                url = state.upstream + self.path
                req = urllib.request.Request(url, data=body if body else None, method=method)
                if self.headers.get("Content-Type"):
                    req.add_header("Content-Type", self.headers["Content-Type"])
                try:
                    with urllib.request.urlopen(req, timeout=15.0) as resp:
                        raw = resp.read()
                        self.send_response(resp.status)
                        self.send_header("Content-Type", resp.headers.get("Content-Type", "application/json"))
                        self.send_header("Content-Length", str(len(raw)))
                        self.end_headers()
                        self.wfile.write(raw)
                except urllib.error.HTTPError as err:
                    raw = err.read()
                    self.send_response(err.code)
                    self.send_header("Content-Length", str(len(raw)))
                    self.end_headers()
                    self.wfile.write(raw)
                return

            self.send_json(200, {"ok": True, "stub": True, "method": method, "path": self.path})

        def dispatch(self, method: str) -> None:
            if self.path.startswith("/__fault/"):
                self.handle_control(method)
            else:
                self.handle_app_request(method)

        def do_GET(self) -> None: self.dispatch("GET")
        def do_POST(self) -> None: self.dispatch("POST")
        def do_PUT(self) -> None: self.dispatch("PUT")
        def do_PATCH(self) -> None: self.dispatch("PATCH")
        def do_DELETE(self) -> None: self.dispatch("DELETE")
        def do_OPTIONS(self) -> None: self.dispatch("OPTIONS")

    return FaultProxyHandler


def main() -> int:
    ap = argparse.ArgumentParser(description="Deterministic HTTP fault-injection proxy for Tier 2 UI replay")
    ap.add_argument("--host", default="127.0.0.1", help="Bind host (default: 127.0.0.1)")
    ap.add_argument("--port", type=int, default=18080, help="Bind port (0 for ephemeral; default: 18080)")
    ap.add_argument("--upstream", default=None, help="Optional upstream backend URL to forward non-held requests")
    args = ap.parse_args()

    state = FaultState(args.upstream)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(state))
    actual_port = server.server_address[1]
    print(json.dumps({"ready": True, "url": f"http://{args.host}:{actual_port}"}), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
