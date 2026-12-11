#!/usr/bin/env python3
"""Asks Apple's safaridriver what it really offers, and writes the answers as JSON.

Standard library only. Used by the Mac test job; the output (safari-capabilities-*.json) is the
evidence behind what DeviceLab says Safari can and cannot report.
  safari_probe.py <driver-url> <site-url> <out.json> [capabilities-json]
"""
import base64, json, os, socket, struct, sys, time, urllib.request, urllib.error
from urllib.parse import urlparse

DRIVER, SITE, OUT = sys.argv[1].rstrip("/"), sys.argv[2].rstrip("/"), sys.argv[3]
CAPS = json.loads(sys.argv[4]) if len(sys.argv) > 4 else {"browserName": "safari"}
ELEMENT = "element-6066-11e4-a52e-4f735466cecf"
result = {"capabilities_asked": CAPS, "steps": {}}


def call(method, path, body=None, timeout=120):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(DRIVER + path, data=data, method=method, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read() or b"{}")
        except Exception: return e.code, {}
    except Exception as e:
        return 0, {"error": str(e)}


def step(name, fn):
    try: result["steps"][name] = fn()
    except Exception as e: result["steps"][name] = {"exception": repr(e)}
    print(name, "=>", json.dumps(result["steps"][name])[:600], flush=True)


class WebSocket:
    """A very small WebSocket client (text frames only), enough to listen to WebDriver BiDi events."""
    def __init__(self, url):
        u = urlparse(url)
        self.s = socket.create_connection((u.hostname, u.port or 80), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET {u.path or '/'} HTTP/1.1\r\nHost: {u.hostname}:{u.port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        head = b""
        while b"\r\n\r\n" not in head: head += self.s.recv(1)
        if b" 101 " not in head.split(b"\r\n")[0]: raise RuntimeError("no upgrade: " + head[:80].decode("latin1"))
    def send(self, obj):
        p = json.dumps(obj).encode(); mask = os.urandom(4)
        n = len(p)
        header = bytes([0x81]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n) if n < 65536 else bytes([0x80 | 127]) + struct.pack(">Q", n))
        self.s.sendall(header + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p)))
    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.s.recv(n - len(buf))
            if not chunk: raise EOFError()
            buf += chunk
        return buf
    def receive(self, seconds):
        out, end = [], time.time() + seconds
        while time.time() < end:
            self.s.settimeout(max(0.1, end - time.time()))
            try:
                b0, b1 = self._read(2); n = b1 & 0x7F
                if n == 126: n = struct.unpack(">H", self._read(2))[0]
                elif n == 127: n = struct.unpack(">Q", self._read(8))[0]
                payload = self._read(n)
                if b0 & 0x0F == 1:
                    try: out.append(json.loads(payload))
                    except Exception: pass
            except (socket.timeout, EOFError):
                break
        return out


status, made = call("POST", "/session", {"capabilities": {"alwaysMatch": dict(CAPS, webSocketUrl=True)}}, 240)
value = made.get("value", {})
asked_bidi = True
if "sessionId" not in value:
    result["session_with_webSocketUrl"] = {"http": status, "answer": value}
    asked_bidi = False
    status, made = call("POST", "/session", {"capabilities": {"alwaysMatch": CAPS}}, 240)
    value = made.get("value", {})
if "sessionId" not in value:
    result["session"] = {"http": status, "answer": value}
    json.dump(result, open(OUT, "w"), indent=1); sys.exit(0)
SID = value["sessionId"]
S = "/session/" + SID
result["reported_capabilities"] = value.get("capabilities", {})
ws_url = value.get("capabilities", {}).get("webSocketUrl")
result["bidi_offered"] = bool(asked_bidi and isinstance(ws_url, str))


def js(script, *args):
    return call("POST", S + "/execute/sync", {"script": script, "args": list(args)})[1].get("value")

ws = None
if result["bidi_offered"]:
    def bidi_subscribe():
        global ws
        ws = WebSocket(ws_url)
        answers = {}
        for i, event in enumerate(["network.beforeRequestSent", "network.responseStarted", "network.responseCompleted", "network.fetchError", "log.entryAdded"]):
            ws.send({"id": i + 1, "method": "session.subscribe", "params": {"events": [event]}})
            got = ws.receive(3)
            answers[event] = next((("ok" if m.get("type") == "success" else m.get("error", "error") + ": " + str(m.get("message", ""))[:120]) for m in got if m.get("id") == i + 1), "no answer")
        return answers
    step("bidi_subscribe", bidi_subscribe)

# Classic log endpoints.
step("log_types", lambda: call("GET", S + "/se/log/types")[1].get("value"))
step("log_browser", lambda: str(call("POST", S + "/se/log", {"type": "browser"})[1].get("value"))[:200])

call("POST", S + "/url", {"url": SITE + "/redirect?d=probe&to=%2Fnet-test%3Fd%3Dprobe"})
time.sleep(2.5)
if ws is not None:
    def bidi_events():
        events = ws.receive(4)
        kinds = {}
        for m in events:
            kinds[m.get("method", m.get("type", "?"))] = kinds.get(m.get("method", m.get("type", "?")), 0) + 1
        samples = {}
        for m in events:
            samples.setdefault(m.get("method", "?"), json.dumps(m.get("params", {}))[:700])
        return {"counts": kinds, "samples": samples}
    step("bidi_events_for_one_page_load", bidi_events)

step("page_timing_support", lambda: js("""
  const nav = performance.getEntriesByType('navigation')[0] || {};
  const res = performance.getEntriesByType('resource');
  return {userAgent: navigator.userAgent, supportedEntryTypes: (window.PerformanceObserver && PerformanceObserver.supportedEntryTypes) || null,
    navigation: {name: nav.name, responseStatus: nav.responseStatus === undefined ? 'not supported' : nav.responseStatus, redirectCount: nav.redirectCount,
                 redirectStart: nav.redirectStart, redirectEnd: nav.redirectEnd, transferSize: nav.transferSize === undefined ? 'not supported' : nav.transferSize,
                 nextHopProtocol: nav.nextHopProtocol, serverTiming: !!nav.serverTiming},
    resources: res.map(function (r) { return {name: r.name.slice(-60), type: r.initiatorType, responseStatus: r.responseStatus === undefined ? 'not supported' : r.responseStatus,
                 duration: Math.round(r.duration), transferSize: r.transferSize === undefined ? 'not supported' : r.transferSize}; }),
    failedImages: Array.from(document.images).filter(function (i) { return i.complete && i.naturalWidth === 0; }).map(function (i) { return i.src.slice(-50); }),
    reportingObserver: typeof ReportingObserver, navigationApi: typeof navigation}; """))


def element(css):
    return call("POST", S + "/element", {"using": "css selector", "value": css})[1].get("value", {}).get(ELEMENT)

WATCH = """
  window.__probe = [];
  ['pointerdown', 'touchstart', 'mousedown', 'click', 'keydown', 'input'].forEach(function (t) {
    document.addEventListener(t, function (e) { window.__probe.push({type: t, trusted: e.isTrusted, target: e.target.id || e.target.tagName,
      pointerType: e.pointerType || null, x: Math.round(e.clientX || (e.touches && e.touches[0] && e.touches[0].clientX) || 0),
      y: Math.round(e.clientY || (e.touches && e.touches[0] && e.touches[0].clientY) || 0)}); }, true); });
  return true; """

def driver_click():
    js(WATCH)
    code, answer = call("POST", S + "/element/" + element("#btn") + "/click", {})
    time.sleep(1)
    return {"http": code, "error": answer.get("value") if code != 200 else None, "state": js("return document.getElementById('state').textContent;"), "events": js("return window.__probe;")}
step("element_click", driver_click)

def actions_tap(pointer_type):
    js("document.getElementById('state').textContent = 'idle'; return true;"); js(WATCH)
    box = js("const r = document.getElementById('btn').getBoundingClientRect(); return [Math.round(r.left + r.width / 2), Math.round(r.top + r.height / 2), window.innerWidth, window.innerHeight, window.visualViewport ? window.visualViewport.offsetTop : null];")
    code, answer = call("POST", S + "/actions", {"actions": [{"type": "pointer", "id": "p1", "parameters": {"pointerType": pointer_type}, "actions": [
        {"type": "pointerMove", "duration": 0, "x": box[0], "y": box[1], "origin": "viewport"}, {"type": "pointerDown", "button": 0},
        {"type": "pause", "duration": 80}, {"type": "pointerUp", "button": 0}]}]})
    time.sleep(1)
    call("DELETE", S + "/actions")
    return {"http": code, "error": answer.get("value") if code != 200 else None, "target_point_and_viewport": box,
            "state": js("return document.getElementById('state').textContent;"), "events": js("return window.__probe;")}
step("actions_touch_tap", lambda: actions_tap("touch"))
step("actions_mouse_click", lambda: actions_tap("mouse"))

def typing():
    call("POST", S + "/url", {"url": SITE + "/form?d=probe"}); time.sleep(1.5); js(WATCH)
    code, answer = call("POST", S + "/element/" + element("#name") + "/value", {"text": "Ada", "value": ["A", "d", "a"]})
    time.sleep(1)
    return {"http": code, "error": answer.get("value") if code != 200 else None, "field_value": js("return document.getElementById('name').value;"), "events": js("return window.__probe;")}
step("element_send_keys", typing)

def wheel():
    code, answer = call("POST", S + "/actions", {"actions": [{"type": "wheel", "id": "w1", "actions": [{"type": "scroll", "x": 100, "y": 300, "deltaX": 0, "deltaY": 500, "duration": 100, "origin": "viewport"}]}]})
    time.sleep(1)
    return {"http": code, "error": answer.get("value") if code != 200 else None, "scrollY": js("return window.scrollY;")}
step("actions_wheel_scroll", wheel)
step("window_rect", lambda: call("GET", S + "/window/rect")[1].get("value"))

call("DELETE", S)
json.dump(result, open(OUT, "w"), indent=1)
print("written", OUT)
