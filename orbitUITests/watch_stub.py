"""A Hermes dashboard fixture that produces good-looking orbit screenshots.

Not a scenario fixture like `hermes_stub.py`: this one exists so the watch screenshots job in
`.github/workflows/screenshots.yml` can show real, populated screens — a session list, a
conversation and a pending approval — with no model, no API key and no network. Loopback only.

    python3 orbitUITests/watch_stub.py --port 8765

The approval session answers `session.resume` with an `open_requests` entry, which is exactly how a
real host replays a command that is still waiting, so the card on screen is the production path and
not a mock of it.
"""

import argparse
import base64
import hashlib
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

APPROVAL_KEY = "20261211_0845_aa01"
CHAT_KEY = "20261211_0712_bb02"
NOW = int(time.time())

SESSIONS = [
    {"id": APPROVAL_KEY, "title": "Clean up the shorts render folder", "last_active": NOW - 240},
    {"id": "20261210_1904_cc03", "title": "Flights to Munich in January", "last_active": NOW - 3600 * 5},
    {"id": CHAT_KEY, "title": "Weekly review, week 50", "last_active": NOW - 3600 * 19},
]

APPROVAL = {
    "id": "srq-shot00000001",
    "method": "approval",
    "params": {
        "session_id": "rt-shot",
        "request_id": "ap-shot-1",
        "command": "rm -rf /root/shorts/build",
        "description": "Delete the render output folder (1.2 GB of stale MP4s)",
        "choices": ["once", "always", "deny"],
        "allow_permanent": True,
        "allow_session": False,
        "tool_name": "terminal",
        "kind": "command",
        "risk": "removes 1.2 GB from disk",
    },
}

TRANSCRIPTS = {
    CHAT_KEY: [
        {"id": 1, "role": "user", "content": "Where did last week go? Give me the short version."},
        {"id": 2, "role": "assistant", "content": "Short version: three shipped things, one slipped.",
         "reasoning": "Read the week's sessions before summarising.",
         "tool_calls": [{"id": "call_1",
                         "function": {"name": "sessions_search", "arguments": "{\"since\": \"7d\"}"}}]},
        {"id": 3, "role": "assistant",
         "content": "Shipped the watch client, the monitor price sweep and the UNITBV poller fix. "
                    "The ski-trip PDF slipped to Monday."},
        {"id": 4, "role": "user", "content": "Move it to Monday, then tell me what is left."},
        {"id": 5, "role": "assistant",
         "content": "Moved. Only the supplier reply is still open."},
        {"id": 6, "role": "user", "content": "Good. Anything waiting on me right now?"},
        {"id": 7, "role": "assistant",
         "content": "Nothing. One thing in the other chat needs a yes."},
    ],
    APPROVAL_KEY: [
        {"id": 1, "role": "user", "content": "The shorts folder is full again, clear the build output."},
        {"id": 2, "role": "assistant", "content": "That deletes 1.2 GB, so it needs your say-so."},
    ],
}


class Stub(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):  # noqa: A002 - the base class names it `format`
        print("http:", format % args, file=sys.stderr, flush=True)

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/":
            return self.reply(b'<script>window.__HERMES_SESSION_TOKEN__ = "fixture";</script>', "text/html")
        if path == "/api/status":
            return self.json({"auth_required": False, "version": "0.23.4"})
        if path == "/api/profiles/active":
            return self.json({"current": "default"})
        if path == "/api/sessions":
            return self.json({"sessions": SESSIONS})
        if path.startswith("/api/sessions/") and path.endswith("/messages"):
            key = path.split("/")[3]
            return self.json({"messages": TRANSCRIPTS.get(key, [])})
        if path == "/api/ws":
            return self.websocket()
        self.send_error(404)

    def do_POST(self):
        if urlsplit(self.path).path == "/api/auth/ws-ticket":
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            return self.json({"ticket": "fixture-ticket"})
        self.send_error(404)

    def json(self, body):
        self.reply(json.dumps(body).encode(), "application/json")

    def reply(self, body, content_type):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    # MARK: gateway

    def websocket(self):
        print("ws: upgrade", self.path, file=sys.stderr, flush=True)
        key = self.headers.get("Sec-WebSocket-Key")
        if not key or self.headers.get("Upgrade", "").lower() != "websocket":
            return self.send_error(400)
        accept = base64.b64encode(hashlib.sha1(
            (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.close_connection = True
        self.write_lock = threading.Lock()
        # The host's first frame is the `gateway.ready` *event*; a bare method frame is not it and the
        # client will sit there waiting for the handshake.
        self.send_json({"jsonrpc": "2.0", "method": "event",
                        "params": {"type": "gateway.ready", "session_id": "", "payload": {"version": "0.23.4"}}})
        while (request := self.read_frame()) is not None:
            method = request.get("method", "")
            params = request.get("params") or {}
            print("ws:", method, file=sys.stderr, flush=True)
            if method == "client.capabilities":
                self.result(request, {"server_requests": ["approval", "clarify", "sudo", "secret"],
                                      "declines_not_shown": True})
            elif method == "session.resume":
                stored = params.get("session_id") or APPROVAL_KEY
                body = {"session_id": "rt-shot", "stored_session_id": stored, "open_requests": []}
                if stored == APPROVAL_KEY:
                    # A command still waiting: the host replays it on attach, the watch shows the card.
                    body["open_requests"] = [APPROVAL]
                self.result(request, body)
            elif method == "session.create":
                self.result(request, {"session_id": "rt-shot", "stored_session_id": APPROVAL_KEY})
            elif method == "prompt.submit":
                # No model here, so the turn simply never finishes: screenshots do not send anything.
                self.result(request, {})
            elif method == "approval.respond":
                self.result(request, {"resolved": 1})
            else:
                self.result(request, {})
            if method == "gateway.ping":
                continue

    def result(self, request, body):
        self.send_json({"jsonrpc": "2.0", "id": request.get("id"), "result": body})

    def read_frame(self):
        header = self.rfile.read(2)
        if len(header) < 2:
            return None
        opcode = header[0] & 0x0F
        length = header[1] & 0x7F
        if length == 126:
            length = int.from_bytes(self.rfile.read(2), "big")
        elif length == 127:
            length = int.from_bytes(self.rfile.read(8), "big")
        mask = self.rfile.read(4) if header[1] & 0x80 else b"\0\0\0\0"
        payload = bytearray(self.rfile.read(length))
        for index in range(len(payload)):
            payload[index] ^= mask[index % 4]
        if opcode == 0x8:
            return None
        if opcode == 0x9:
            self.send_frame(0xA, bytes(payload))
            return self.read_frame()
        try:
            return json.loads(payload.decode())
        except json.JSONDecodeError:
            return None

    def send_json(self, body):
        self.send_frame(0x1, json.dumps(body).encode())

    def send_frame(self, opcode, payload):
        header = bytearray([0x80 | opcode])
        if len(payload) < 126:
            header.append(len(payload))
        elif len(payload) < 65536:
            header.append(126)
            header += len(payload).to_bytes(2, "big")
        else:
            header.append(127)
            header += len(payload).to_bytes(8, "big")
        with self.write_lock:
            self.wfile.write(bytes(header) + payload)
            self.wfile.flush()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Stub)
    print(f"watch stub on http://127.0.0.1:{args.port}", flush=True)
    server.serve_forever()
