#!/usr/bin/env python3
"""A small recording HTTP proxy: every request a browser sends through it is written down.

Each line of the log is JSON: start and end time, method, address, status code, bytes, failure.
HTTPS (CONNECT) is passed through unread: only its host and port and timing are known.
Python standard library only.

  record_proxy.py <port> <log.jsonl> [name=ip ...]

Names given as name=ip are reached at that address (for a test website on this computer, since
browsers never send their own computer's address 127.0.0.1 through a proxy).
"""
import http.client
import json
import select
import socket
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

PORT, LOG = int(sys.argv[1]), sys.argv[2]
NAMES = dict(arg.split("=", 1) for arg in sys.argv[3:])
lock = threading.Lock()


def write(entry):
    with lock, open(LOG, "a") as handle:
        handle.write(json.dumps(entry) + "\n")


class Proxy(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def relay(self):
        started = time.time()
        parts = urlsplit(self.path)
        entry = {"started": started, "method": self.command, "url": self.path, "via": "proxy"}
        try:
            host = NAMES.get(parts.hostname, parts.hostname)
            upstream = http.client.HTTPConnection(host, parts.port or 80, timeout=60)
            length = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(length) if length else None
            headers = {k: v for k, v in self.headers.items() if k.lower() not in ("proxy-connection", "connection", "keep-alive")}
            upstream.request(self.command, (parts.path or "/") + ("?" + parts.query if parts.query else ""), body, headers)
            response = upstream.getresponse()
            data = response.read()
            entry.update(status=response.status, bytes=len(data), location=response.getheader("Location"))
            self.send_response_only(response.status, response.reason)
            for key, value in response.getheaders():
                if key.lower() not in ("transfer-encoding", "connection", "keep-alive", "content-length"):
                    self.send_header(key, value)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)
        except Exception as error:  # noqa: BLE001 - the failure is the record
            entry["failure"] = repr(error)
            try:
                self.send_error(502, "proxy: " + repr(error)[:100])
            except OSError:
                pass
        entry["ended"] = time.time()
        write(entry)

    do_GET = do_POST = do_HEAD = do_PUT = do_DELETE = do_OPTIONS = do_PATCH = relay

    def do_CONNECT(self):
        started = time.time()
        host, _, port = self.path.partition(":")
        entry = {"started": started, "method": "CONNECT", "url": self.path, "via": "proxy (encrypted, contents not read)"}
        try:
            upstream = socket.create_connection((NAMES.get(host, host), int(port or 443)), timeout=30)
            self.send_response_only(200, "Connection Established")
            self.end_headers()
            sockets = [self.connection, upstream]
            sent = 0
            while True:
                ready, _, _ = select.select(sockets, [], [], 60)
                if not ready:
                    break
                for s in ready:
                    data = s.recv(65536)
                    if not data:
                        raise StopIteration
                    (upstream if s is self.connection else self.connection).sendall(data)
                    sent += len(data)
        except StopIteration:
            pass
        except Exception as error:  # noqa: BLE001
            entry["failure"] = repr(error)
        entry["ended"] = time.time()
        write(entry)


ThreadingHTTPServer(("127.0.0.1", PORT), Proxy).serve_forever()
