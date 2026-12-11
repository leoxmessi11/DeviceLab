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
    """A very small WebSocket client, enough to talk WebDriver BiDi (JSON text messages)."""
    def __init__(self, url):
        u = urlparse(url)
        self.s = socket.create_connection((u.hostname, u.port or 80), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET {u.path or '/'} HTTP/1.1\r\nHost: {u.hostname}:{u.port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
        head = b""
        while b"\r\n\r\n" not in head: head += self.s.recv(1)
        if b" 101 " not in head.split(b"\r\n")[0]: raise RuntimeError("no upgrade: " + head[:80].decode("latin1"))
        self.events, self.next_id, self.partial = [], 0, b""
    def _frame(self, opcode, p):
        mask = os.urandom(4); n = len(p)
        header = bytes([0x80 | opcode]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n) if n < 65536 else bytes([0x80 | 127]) + struct.pack(">Q", n))
        self.s.sendall(header + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(p)))
    def _read(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.s.recv(n - len(buf))
            if not chunk: raise EOFError()
            buf += chunk
        return buf
    def one(self, seconds):
        """The next complete JSON message, or None when nothing came in time."""
        end = time.time() + seconds
        while time.time() < end:
            self.s.settimeout(max(0.05, end - time.time()))
            try:
                b0, b1 = self._read(2)
                self.s.settimeout(10)
                n = b1 & 0x7F
                if n == 126: n = struct.unpack(">H", self._read(2))[0]
                elif n == 127: n = struct.unpack(">Q", self._read(8))[0]
                payload = self._read(n)
            except (socket.timeout, EOFError, OSError):
                return None
            opcode = b0 & 0x0F
            if opcode == 9: self._frame(10, payload); continue
            if opcode in (0, 1, 2):
                self.partial += payload
                if b0 & 0x80:
                    whole, self.partial = self.partial, b""
                    try: return json.loads(whole)
                    except Exception: continue
        return None
    def command(self, method, params, seconds=20):
        """Sends one BiDi command; returns its answer. Events that arrive meanwhile are kept in self.events."""
        self.next_id += 1
        mine = self.next_id
        self._frame(1, json.dumps({"id": mine, "method": method, "params": params}).encode())
        end = time.time() + seconds
        while time.time() < end:
            m = self.one(end - time.time())
            if m is None: break
            if m.get("id") == mine: return m
            self.events.append(m)
        return {"type": "no answer"}
    def listen(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            m = self.one(end - time.time())
            if m is not None: self.events.append(m)
    def take(self):
        got, self.events = self.events, []
        return got


def brief(answer):
    if answer.get("type") == "success": return "ok"
    return (str(answer.get("error", answer.get("type", "?"))) + ": " + str(answer.get("message", ""))[:160]).strip()


# Round 4: Safari's answer named a switch of its own, "safari:experimentalWebSocketUrl". Ask for it first.
status, made = call("POST", "/session", {"capabilities": {"alwaysMatch": dict(CAPS, **{"webSocketUrl": True, "safari:experimentalWebSocketUrl": True})}}, 240)
value = made.get("value", {})
asked_bidi = True
result["asked_experimental_switch"] = True
if "sessionId" not in value:
    result["session_with_experimental_switch"] = {"http": status, "answer": value}
    result["asked_experimental_switch"] = False
    status, made = call("POST", "/session", {"capabilities": {"alwaysMatch": dict(CAPS, webSocketUrl=True)}}, 240)
    value = made.get("value", {})
try:
    import subprocess
    result["listening_during_session"] = subprocess.run("lsof -nP -iTCP -sTCP:LISTEN | grep -i -E 'safari|com.apple|951'", shell=True, capture_output=True, text=True, timeout=20).stdout[-1500:]
except Exception as e:
    result["listening_during_session"] = repr(e)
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
result["webSocketUrl_answer"] = ws_url
if asked_bidi and not isinstance(ws_url, str) and os.environ.get("PROBE_BIDI_PORT"):
    # The driver did not say where its event stream is. Try the places the standard names.
    port = os.environ["PROBE_BIDI_PORT"]
    tried = {}
    for candidate in ["ws://127.0.0.1:%s/session/%s" % (port, SID), "ws://127.0.0.1:%s/session" % port, "ws://127.0.0.1:%s/" % port, "ws://localhost:%s/session/%s" % (port, SID)]:
        try:
            trial = WebSocket(candidate)
            answer = trial.command("session.status", {}, 6)
            tried[candidate] = "connected; session.status: " + json.dumps(answer)[:200]
            trial.s.close()
            if answer.get("type") in ("success", "error"):
                ws_url = candidate
                break
        except Exception as e:
            tried[candidate] = repr(e)[:160]
    result["bidi_places_tried"] = tried
    print("bidi places", json.dumps(tried), flush=True)
result["bidi_offered"] = bool(asked_bidi and isinstance(ws_url, str))


def js(script, *args):
    return call("POST", S + "/execute/sync", {"script": script, "args": list(args)})[1].get("value")

ws = None
CONTEXT = None
if result["bidi_offered"]:
    def bidi_subscribe():
        global ws, CONTEXT
        ws = WebSocket(ws_url)
        answers = {"session.status": ws.command("session.status", {}).get("result")}
        for event in ["network.beforeRequestSent", "network.responseStarted", "network.responseCompleted", "network.fetchError", "network.authRequired",
                      "log.entryAdded", "browsingContext.navigationStarted", "browsingContext.load", "browsingContext.domContentLoaded",
                      "browsingContext.fragmentNavigated", "browsingContext.userPromptOpened", "browsingContext.contextCreated", "script.message"]:
            answers[event] = brief(ws.command("session.subscribe", {"events": [event]}))
        tree = ws.command("browsingContext.getTree", {})
        contexts = (tree.get("result") or {}).get("contexts") or []
        CONTEXT = contexts[0]["context"] if contexts else None
        answers["browsingContext.getTree"] = brief(tree) + " (%d contexts)" % len(contexts)
        answers["script.addPreloadScript"] = brief(ws.command("script.addPreloadScript", {"functionDeclaration": "() => { window.__probePreload = 'ran before the page at ' + Date.now(); }"}))
        return answers
    step("bidi_subscribe", bidi_subscribe)

# Classic log endpoints.
step("log_types", lambda: call("GET", S + "/se/log/types")[1].get("value"))
step("log_browser", lambda: str(call("POST", S + "/se/log", {"type": "browser"})[1].get("value"))[:200])

call("POST", S + "/url", {"url": SITE + "/redirect?d=probe&to=%2Fnet-test%3Fd%3Dprobe"})
time.sleep(2.5)
if ws is not None:
    def compact(m):
        p = m.get("params", {}); req = p.get("request", {}); resp = p.get("response", {})
        return {"event": m.get("method"), "url": (req.get("url") or p.get("url") or "")[-70:], "method": req.get("method"), "status": resp.get("status"),
                "redirectCount": p.get("redirectCount"), "errorText": p.get("errorText"), "timestamp": p.get("timestamp"), "navigation": bool(p.get("navigation")),
                "timing_keys": sorted((req.get("timings") or {}).keys())[:20], "fromCache": resp.get("fromCache"), "bytes": resp.get("bytesReceived"),
                "mime": resp.get("mimeType"), "protocol": resp.get("protocol"), "initiator": (p.get("initiator") or {}).get("type")}
    def bidi_events():
        ws.listen(4)
        events = ws.take()
        kinds, samples = {}, {}
        for m in events:
            k = m.get("method", m.get("type", "?"))
            kinds[k] = kinds.get(k, 0) + 1
            if len(samples.setdefault(k, [])) < 2: samples[k].append(json.dumps(m.get("params", m))[:2600])
        return {"counts": kinds, "network_in_order": [compact(m) for m in events if str(m.get("method", "")).startswith("network.")],
                "log_entries": [m.get("params") for m in events if m.get("method") == "log.entryAdded"][:6], "samples": samples}
    step("bidi_events_for_one_page_load", bidi_events)

    def bidi_errors():
        out = {"preload_ran": js("return window.__probePreload || null;")}
        out["evaluate"] = brief(ws.command("script.evaluate", {"expression": """(function () {
            console.warn('probe warning', {a: 1}); console.log('probe log');
            setTimeout(function probeThrower() { throw new TypeError('probe uncaught error'); }, 0);
            Promise.reject(new Error('probe unhandled rejection'));
            fetch('/missing-by-fetch?d=probe').catch(function () {});
            fetch('http://127.0.0.1:9/refused-by-fetch').catch(function () {});
            return 1; })()""", "target": {"context": CONTEXT}, "awaitPromise": False}))
        ws.listen(4)
        events = ws.take()
        out["log_entries"] = [json.dumps(m.get("params"))[:1800] for m in events if m.get("method") == "log.entryAdded"]
        out["network"] = [compact(m) for m in events if str(m.get("method", "")).startswith("network.")]
        return out
    step("bidi_console_and_errors", bidi_errors)

    def bidi_commands():
        out = {}
        shot = ws.command("browsingContext.captureScreenshot", {"context": CONTEXT})
        out["browsingContext.captureScreenshot"] = brief(shot) + " (%d characters)" % len((shot.get("result") or {}).get("data", ""))
        for method, params in [
            ("network.setExtraHeaders", {"headers": [{"name": "X-DeviceLab-Probe", "value": {"type": "string", "value": "1"}}]}),
            ("network.addDataCollector", {"dataTypes": ["response"], "maxEncodedDataSize": 100000}),
            ("emulation.setGeolocationOverride", {"coordinates": {"latitude": 48.8566, "longitude": 2.3522, "accuracy": 10}, "contexts": [CONTEXT]}),
            ("emulation.setTimezoneOverride", {"timezone": "Europe/Paris", "contexts": [CONTEXT]}),
            ("emulation.setLocaleOverride", {"locale": "fr-FR", "contexts": [CONTEXT]}),
            ("browsingContext.setViewport", {"context": CONTEXT, "viewport": None}),
            ("storage.getCookies", {}),
        ]:
            out[method] = brief(ws.command(method, params))
        # Did the extra header really reach the website? Ask the website.
        call("POST", S + "/url", {"url": SITE + "/page2?d=probehdr"}); time.sleep(1.5)
        try:
            seen = json.loads(urllib.request.urlopen(SITE + "/results?d=probehdr", timeout=10).read())["requests"]
            out["extra_header_seen_by_website"] = [dict((k.lower(), v) for k, v in r.get("headers", {}).items()).get("x-devicelab-probe") for r in seen][-1:]
        except Exception as e:
            out["extra_header_seen_by_website"] = repr(e)
        out["timezone_now"] = js("return Intl.DateTimeFormat().resolvedOptions().timeZone;")
        out["language_now"] = js("return navigator.language;")
        ws.command("network.setExtraHeaders", {"headers": []})
        ws.take()
        call("POST", S + "/url", {"url": SITE + "/net-test?d=probe"}); time.sleep(2)
        return out
    step("bidi_other_commands", bidi_commands)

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
  if (window.__probeOn) { return true; }
  window.__probeOn = true;
  ['pointerdown', 'pointerup', 'pointercancel', 'touchstart', 'touchend', 'touchcancel', 'mousedown', 'mouseup', 'click', 'keydown', 'keypress', 'beforeinput', 'input', 'keyup', 'focusin'].forEach(function (t) {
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

def variant(name, actions, settle=1.5):
    js("document.getElementById('state').textContent = 'idle'; return true;"); js(WATCH)
    box = js("const r = document.getElementById('btn').getBoundingClientRect(); return [Math.round(r.left + r.width / 2), Math.round(r.top + r.height / 2)];")
    answers = []
    for group in actions(box):
        code, answer = call("POST", S + "/actions", {"actions": group})
        answers.append([code, answer.get("value") if code != 200 else None])
    time.sleep(settle)
    call("DELETE", S + "/actions")
    return {"answers": answers, "state": js("return document.getElementById('state').textContent;"), "events": [e["type"] for e in (js("return window.__probe;") or [])]}

def pointer(kind, steps): return [{"type": "pointer", "id": "p-" + kind, "parameters": {"pointerType": kind}, "actions": steps}]
move = lambda b: {"type": "pointerMove", "duration": 0, "x": b[0], "y": b[1], "origin": "viewport"}
down, up = {"type": "pointerDown", "button": 0}, {"type": "pointerUp", "button": 0}
step("tap_variant_mouse_no_pause", lambda: variant("a", lambda b: [pointer("mouse", [move(b), down, up])]))
step("tap_variant_mouse_long_pause", lambda: variant("b", lambda b: [pointer("mouse", [move(b), down, {"type": "pause", "duration": 600}, up])], 2.5))
step("tap_variant_touch_no_pause", lambda: variant("c", lambda b: [pointer("touch", [move(b), down, up])]))
step("tap_variant_pen", lambda: variant("d", lambda b: [pointer("pen", [move(b), down, {"type": "pause", "duration": 100}, up])]))
step("tap_variant_two_requests", lambda: variant("e", lambda b: [pointer("mouse", [move(b), down]), pointer("mouse", [up])]))
step("tap_variant_move_between", lambda: variant("f", lambda b: [pointer("mouse", [move(b), down, {"type": "pause", "duration": 100}, {"type": "pointerMove", "duration": 50, "x": b[0] + 1, "y": b[1], "origin": "viewport"}, up])]))
if ws is not None:
    def bidi_tap():
        js("document.getElementById('state').textContent = 'idle'; return true;"); js(WATCH)
        box = js("const r = document.getElementById('btn').getBoundingClientRect(); return [Math.round(r.left + r.width / 2), Math.round(r.top + r.height / 2)];")
        answer = ws.command("input.performActions", {"context": CONTEXT, "actions": [{"type": "pointer", "id": "bt", "parameters": {"pointerType": "touch"}, "actions": [
            {"type": "pointerMove", "x": box[0], "y": box[1], "origin": "viewport"}, {"type": "pointerDown", "button": 0}, {"type": "pause", "duration": 80}, {"type": "pointerUp", "button": 0}]}]})
        time.sleep(1.5)
        ws.command("input.releaseActions", {"context": CONTEXT})
        return {"answer": brief(answer), "state": js("return document.getElementById('state').textContent;"), "events": [e["type"] for e in (js("return window.__probe;") or [])]}
    step("bidi_input_touch_tap", bidi_tap)

def key_actions():
    call("POST", S + "/url", {"url": SITE + "/form?d=probe"}); time.sleep(1.5); js(WATCH)
    js("document.getElementById('name').focus(); return true;")
    keys = []
    for ch in "Bo":
        keys += [{"type": "keyDown", "value": ch}, {"type": "keyUp", "value": ch}]
    code, answer = call("POST", S + "/actions", {"actions": [{"type": "key", "id": "k1", "actions": keys}]})
    time.sleep(1)
    call("DELETE", S + "/actions")
    return {"http": code, "error": answer.get("value") if code != 200 else None, "field_value": js("return document.getElementById('name').value;"),
            "active": js("return document.activeElement && document.activeElement.id;"), "events": [e["type"] for e in (js("return window.__probe;") or [])]}
step("actions_keys_after_script_focus", key_actions)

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
