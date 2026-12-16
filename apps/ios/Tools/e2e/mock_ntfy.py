#!/usr/bin/env python3
"""A tiny stand-in for ntfy.sh, for testing the phone protocol on one computer.

  POST /<topic>             stores the body as a message and answers with the message (including its "time")
  GET  /<topic>/json?since= streams the stored messages from that time on, then new ones as they arrive,
                            one JSON object per line, with a keepalive now and then (what ntfy.sh does)

Only what the app and the bridge use. Usage: mock_ntfy.py PORT
"""
import json
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

STORE = threading.Condition()
MESSAGES = {}          # topic -> [message dicts]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_POST(self):
        topic = urlparse(self.path).path.strip("/")
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length)
        if len(raw) > 4096:                      # ntfy.sh turns bigger bodies into attachments: the app must stay below
            self.reply(413, {"code": 41301, "http": 413, "error": "message too large"})
            return
        message = {"id": uuid.uuid4().hex[:12], "time": int(time.time()), "expires": int(time.time()) + 43200,
                   "event": "message", "topic": topic, "message": raw.decode("utf-8")}
        with STORE:
            MESSAGES.setdefault(topic, []).append(message)
            STORE.notify_all()
        self.reply(200, message)

    def reply(self, status, obj):
        data = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def chunk(self, obj):
        data = (json.dumps(obj) + "\n").encode()
        self.wfile.write(b"%x\r\n" % len(data) + data + b"\r\n")
        self.wfile.flush()

    def do_GET(self):
        url = urlparse(self.path)
        parts = url.path.strip("/").split("/")
        if len(parts) != 2 or parts[1] != "json":
            self.reply(404, {"error": "not found"})
            return
        topic = parts[0]
        since = int(parse_qs(url.query).get("since", ["0"])[0])
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        try:
            self.chunk({"id": uuid.uuid4().hex[:12], "time": int(time.time()), "event": "open", "topic": topic})
            sent = 0
            last = time.time()
            while True:
                with STORE:
                    fresh = MESSAGES.get(topic, [])[sent:]
                    sent += len(fresh)
                    if not fresh:
                        STORE.wait(timeout=1.0)
                for message in fresh:
                    if message["time"] >= since:
                        self.chunk(message)
                        last = time.time()
                if time.time() - last > 15:
                    self.chunk({"id": uuid.uuid4().hex[:12], "time": int(time.time()), "event": "keepalive", "topic": topic})
                    last = time.time()
        except (BrokenPipeError, ConnectionResetError):
            return


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler)
    server.daemon_threads = True
    print("mock ntfy on", server.server_address, flush=True)
    server.serve_forever()
