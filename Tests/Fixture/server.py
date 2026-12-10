#!/usr/bin/env python3
"""DeviceLab QA fixture website.

A small, self-contained test site (standard library only) that records exactly
what each emulated device sends and what its JavaScript can observe, plus a
fake account service (register / login / settings / logout), forms, links,
downloads and uploads. Everything is stored under RESULTS_DIR.

Run: RESULTS_DIR=out python3 server.py   (listens on 127.0.0.1:8765)
"""
import json, os, secrets, sys, threading, time, urllib.parse, html
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

RESULTS = os.environ.get("RESULTS_DIR", "fixture-results")
os.makedirs(RESULTS, exist_ok=True)
LOCK = threading.Lock()
REQUESTS = []          # every request: path, query, headers, client ip
COLLECTED = {}         # device tag -> list of JS fingerprint posts
USERS = {}             # username -> {password, display}
SESSIONS = {}          # sid -> username
EVENTS = []            # account / form / upload events

def _png():
    import struct, zlib
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    raw = b"".join(b"\x00" + bytes([40, 120, 220]) * 8 for _ in range(8))   # 8x8 blue square
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 8, 8, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
PNG = _png()

PROBE_JS = r"""
<script>
(async function () {
  const q = new URLSearchParams(location.search);
  const d = q.get('d') || '?';
  let geo = null;
  try { geo = await new Promise((ok, no) => { navigator.geolocation.getCurrentPosition(p => ok({lat: p.coords.latitude, lon: p.coords.longitude, acc: p.coords.accuracy}), e => ok({error: String(e && e.message)}), {timeout: 3000}); }); } catch (e) { geo = {error: String(e)}; }
  let webgl = null;
  try { const c = document.createElement('canvas').getContext('webgl'); const i = c.getExtension('WEBGL_debug_renderer_info'); webgl = i ? c.getParameter(i.UNMASKED_RENDERER_WEBGL) : c.getParameter(c.RENDERER); } catch (e) {}
  let trusted = null;
  document.addEventListener('click', e => { trusted = e.isTrusted; }, {once: true});
  document.body.click();
  const data = {
    d: d, href: location.href,
    userAgent: navigator.userAgent, platform: navigator.platform, vendor: navigator.vendor,
    language: navigator.language, languages: navigator.languages,
    timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    tzOffset: new Date().getTimezoneOffset(), dateString: new Date().toString(), localHour: new Date().getHours(),
    screen: {w: screen.width, h: screen.height, availW: screen.availWidth, availH: screen.availHeight},
    inner: {w: innerWidth, h: innerHeight}, dpr: devicePixelRatio,
    cssResolution: { dppx2: matchMedia('(min-resolution: 2dppx)').matches, dppx3: matchMedia('(min-resolution: 3dppx)').matches },
    pointerCoarse: matchMedia('(pointer: coarse)').matches, touch: 'ontouchstart' in window, maxTouchPoints: navigator.maxTouchPoints,
    hardwareConcurrency: navigator.hardwareConcurrency || null, deviceMemory: navigator.deviceMemory || null,
    webdriver: navigator.webdriver === true, hasChromeObject: typeof window.chrome !== 'undefined',
    userAgentData: navigator.userAgentData ? navigator.userAgentData.platform : null,
    cookieEnabled: navigator.cookieEnabled, cookies: document.cookie, localStorageKeys: Object.keys(localStorage),
    deviceLabFlag: window.__deviceLab || null, geolocation: geo, webglRenderer: webgl,
    syntheticClickIsTrusted: trusted, historyLength: history.length,
    javascript: true
  };
  document.cookie = 'probe_seen_' + d + '=1; path=/';
  await fetch('/collect?d=' + encodeURIComponent(d), {method: 'POST', headers: {'content-type': 'application/json'}, body: JSON.stringify(data)});
  document.getElementById('status').textContent = 'collected';
})();
</script>
"""

def page(title, body, viewport=True):
    meta = '<meta name="viewport" content="width=device-width, initial-scale=1">' if viewport else ''
    return f"<!doctype html><html><head><meta charset='utf-8'>{meta}<title>{html.escape(title)}</title>" \
           f"<style>body{{font:16px -apple-system,sans-serif;margin:16px}} input,button,select,textarea{{font-size:16px;min-height:44px;margin:4px 0;display:block}}</style>" \
           f"</head><body>{body}</body></html>"


class Handler(BaseHTTPRequestHandler):
    server_version = "DeviceLabFixture/1.0"

    def log_message(self, fmt, *args):
        pass

    # ---------- helpers ----------
    def _record(self, body=None):
        parsed = urllib.parse.urlparse(self.path)
        entry = {"t": time.time(), "method": self.command, "path": parsed.path,
                 "query": dict(urllib.parse.parse_qsl(parsed.query)),
                 "client_ip": self.client_address[0], "headers": {k: v for k, v in self.headers.items()}}
        if body is not None and len(body) < 4000:
            try: entry["body"] = body.decode("utf-8", "replace")
            except Exception: pass
        with LOCK:
            REQUESTS.append(entry)
        return parsed, entry["query"]

    def _cookies(self):
        out = {}
        for part in (self.headers.get("Cookie") or "").split(";"):
            if "=" in part:
                k, v = part.strip().split("=", 1); out[k] = v
        return out

    def _send(self, code, body, ctype="text/html; charset=utf-8", headers=None):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        for k, v in (headers or []):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def _json(self, obj, code=200):
        self._send(code, json.dumps(obj, indent=1), "application/json")

    def _user(self):
        return SESSIONS.get(self._cookies().get("sid", ""))

    def _form(self, body):
        return dict(urllib.parse.parse_qsl(body.decode()))

    # ---------- GET ----------
    def do_GET(self):
        parsed, q = self._record()
        p = parsed.path
        d = q.get("d", "?")
        if p in ("/", "/probe"):
            np = q.get("np", "")
            body = (f"<h1>Probe device {html.escape(d)}</h1><p id='status'>loading</p>"
                    f"<img id='img1' src='/img.png?d={d}&np={np}' width=40 height=40>"
                    f"<img id='img3p' src='http://localhost:8765/img.png?tp=1&d={d}&np={np}' width=40 height=40>"
                    f"<a href='/page2?d={d}'>next</a>" + PROBE_JS)
            return self._send(200, page("Probe " + d, body))
        if p == "/img.png":
            return self._send(200, PNG, "image/png")
        if p == "/state/set":
            v = q.get("v", "")
            js = f"""<script>localStorage.setItem('st', {json.dumps(v)}); sessionStorage.setItem('st', {json.dumps(v)});
            const r = indexedDB.open('qa', 1); r.onupgradeneeded = () => r.result.createObjectStore('kv');
            r.onsuccess = () => {{ const tx = r.result.transaction('kv', 'readwrite'); tx.objectStore('kv').put({json.dumps(v)}, 'st');
              tx.oncomplete = () => {{ document.getElementById('s').textContent = 'stored'; }}; }};</script>"""
            return self._send(200, page("State set", f"<p id='s'>storing {html.escape(v)}</p>" + js),
                              headers=[("Set-Cookie", f"st={urllib.parse.quote(v)}; Path=/; Max-Age=3600")])
        if p == "/state/get":
            return self._send(200, page("State get", f"<p>server saw cookie st={html.escape(self._cookies().get('st', '(none)'))}</p>"))
        if p == "/register":
            return self._send(200, page("Register", """<h1>Create account</h1><form method=post action=/register>
              <label>Username <input name=username id=username></label><label>Password <input type=password name=password id=password></label>
              <button id=submit type=submit>Create account</button></form>"""))
        if p == "/login":
            return self._send(200, page("Sign in", """<h1>Sign in</h1><form method=post action=/login>
              <label>Username <input name=username id=username></label><label>Password <input type=password name=password id=password></label>
              <button id=submit type=submit>Sign in</button></form>"""))
        if p == "/account":
            u = self._user()
            if not u:
                return self._send(200, page("Account", "<p id=who>Not signed in</p><a href=/login>Sign in</a>"))
            disp = html.escape(USERS[u]["display"])
            return self._send(200, page("Account", f"""<p id=who>Signed in as {html.escape(u)}</p><p id=display>Display name: {disp}</p>
              <form method=post action=/account><label>Display name <input name=display id=display_input value="{disp}"></label>
              <button id=save type=submit>Save settings</button></form>
              <form method=post action=/logout><button id=logout type=submit>Sign out</button></form>"""))
        if p == "/form":
            return self._send(200, page("Form", """<h1>Contact</h1><form method=post action=/form>
              <label>Name <input name=name id=name></label><label>Email <input type=email name=email id=email></label>
              <label>Topic <select name=topic id=topic><option>General</option><option>Billing</option><option>Bug</option></select></label>
              <label><input type=checkbox name=agree id=agree value=yes> I agree</label>
              <label>Message <textarea name=message id=message></textarea></label>
              <label>Attachment <input type=file name=file id=file></label>
              <button id=send type=submit>Send</button></form>
              <button id=alertbtn onclick="alert('Hello from the page')">Alert</button>
              <a id=newwin href="/page3" target="_blank">Open in new window</a>
              <div style="height:3000px">tall content</div><p id=bottom>bottom</p>"""))
        if p == "/links":
            return self._send(200, page("Links", "<h1>Links</h1><a href='/page2'>Two</a> <a href='/page3'>Three</a> <a href='/missing'>Missing</a>"))
        if p in ("/page2", "/page3"):
            return self._send(200, page(p[1:], f"<h1 id=h>{p[1:]}</h1><a href='/links'>back</a>"))
        if p == "/download.txt":
            return self._send(200, b"DeviceLab download test file\n", "text/plain",
                              headers=[("Content-Disposition", 'attachment; filename="report.txt"')])
        if p == "/results":
            with LOCK:
                reqs = [r for r in REQUESTS if r["query"].get("d") == d]
                return self._json({"collected": COLLECTED.get(d, []), "requests": reqs})
        if p == "/requests":
            with LOCK:
                return self._json(REQUESTS[-int(q.get("last", "500")):])
        if p == "/events":
            with LOCK:
                return self._json(EVENTS)
        if p == "/health":
            return self._json({"ok": True})
        return self._send(404, page("Not found", "<h1>404</h1>"))

    # ---------- POST ----------
    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        parsed, q = self._record(body)
        p = parsed.path
        if p == "/collect":
            d = q.get("d", "?")
            try: data = json.loads(body)
            except Exception: data = {"raw": body.decode("utf-8", "replace")}
            data["_server"] = {"client_ip": self.client_address[0], "headers": {k: v for k, v in self.headers.items()}}
            with LOCK: COLLECTED.setdefault(d, []).append(data)
            return self._json({"ok": True})
        if p == "/artifact":
            name = os.path.basename(q.get("name", "artifact.bin"))
            with open(os.path.join(RESULTS, name), "wb") as f: f.write(body)
            return self._json({"saved": name, "bytes": len(body)})
        if p == "/register":
            f = self._form(body); u = f.get("username", "")
            if not u or u in USERS:
                return self._send(400, page("Register", "<p id=msg>Username missing or taken</p>"))
            USERS[u] = {"password": f.get("password", ""), "display": u}
            sid = secrets.token_hex(12); SESSIONS[sid] = u
            with LOCK: EVENTS.append({"event": "register", "user": u, "ua": self.headers.get("User-Agent")})
            return self._send(200, page("Welcome", f"<p id=msg>Account created for {html.escape(u)}</p><a href=/account>Account</a>"),
                              headers=[("Set-Cookie", f"sid={sid}; Path=/; HttpOnly")])
        if p == "/login":
            f = self._form(body); u = f.get("username", "")
            if u in USERS and USERS[u]["password"] == f.get("password"):
                sid = secrets.token_hex(12); SESSIONS[sid] = u
                with LOCK: EVENTS.append({"event": "login", "user": u})
                return self._send(200, page("Signed in", f"<p id=msg>Signed in as {html.escape(u)}</p>"),
                                  headers=[("Set-Cookie", f"sid={sid}; Path=/; HttpOnly")])
            return self._send(401, page("Sign in", "<p id=msg>Wrong username or password</p>"))
        if p == "/account":
            u = self._user()
            if not u: return self._send(401, page("Account", "<p id=msg>Not signed in</p>"))
            USERS[u]["display"] = self._form(body).get("display", USERS[u]["display"])
            with LOCK: EVENTS.append({"event": "settings", "user": u, "display": USERS[u]["display"]})
            return self._send(200, page("Saved", f"<p id=msg>Saved display name {html.escape(USERS[u]['display'])}</p>"))
        if p == "/logout":
            sid = self._cookies().get("sid", ""); u = SESSIONS.pop(sid, None)
            with LOCK: EVENTS.append({"event": "logout", "user": u})
            return self._send(200, page("Signed out", "<p id=msg>Signed out</p>"),
                              headers=[("Set-Cookie", "sid=; Path=/; Max-Age=0")])
        if p == "/form":
            f = self._form(body) if not self.headers.get("Content-Type", "").startswith("multipart") else {"multipart": True}
            with LOCK: EVENTS.append({"event": "form", "fields": f})
            return self._send(200, page("Received", f"<p id=msg>Received {html.escape(json.dumps(f))}</p>"))
        if p == "/upload":
            ctype = self.headers.get("Content-Type", "")
            with LOCK: EVENTS.append({"event": "upload", "content_type": ctype.split(";")[0], "bytes": len(body),
                                      "contains_payload": b"DeviceLab upload payload" in body})
            return self._json({"ok": True, "bytes": len(body)})
        return self._send(404, "not found", "text/plain")


def dump():
    with LOCK:
        json.dump(REQUESTS, open(os.path.join(RESULTS, "fixture-requests.json"), "w"), indent=1)
        json.dump(COLLECTED, open(os.path.join(RESULTS, "fixture-collected.json"), "w"), indent=1)
        json.dump(EVENTS, open(os.path.join(RESULTS, "fixture-events.json"), "w"), indent=1)


if __name__ == "__main__":
    srv = ThreadingHTTPServer(("0.0.0.0", 8765), Handler)
    def periodic():
        while True:
            time.sleep(5); dump()
    threading.Thread(target=periodic, daemon=True).start()
    print("fixture listening on 8765", flush=True)
    try:
        srv.serve_forever()
    finally:
        dump()
