#!/usr/bin/env python3
"""DeviceLab QA fixture website.

A small, self-contained test site (standard library only) that records exactly
what each emulated device sends and what its JavaScript can observe, plus a
fake account service (register / login / settings / logout), forms, links,
downloads and uploads. Everything is stored under RESULTS_DIR.

Run: RESULTS_DIR=out python3 server.py   (listens on 127.0.0.1:8765)
"""
import inspect_page
import json
import re
import time, os, secrets, sys, threading, time, urllib.parse, html, socket, socketserver, select, base64, struct
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

RESULTS = os.environ.get("RESULTS_DIR", "fixture-results")
os.makedirs(RESULTS, exist_ok=True)
LOCK = threading.Lock()
NATIVE = {}            # device tag -> latest report from the native Android app (DeviceLab Probe)
REQUESTS = []          # every request: path, query, headers, client ip
COLLECTED = {}         # device tag -> list of JS fingerprint posts
USERS = {}             # username -> {password, display}
SESSIONS = {}          # sid -> username
PROTECT = {}           # key -> counters for the pretend protection pages under /protect/
RETRY_AFTER_S = 3


def protect_state(k):
    return PROTECT.setdefault(k[:40], {"private_hits": 0, "captcha_views": 0, "captcha_solve_attempts": 0, "waf_requests": [],
                                       "ratelimit_requests": 0, "ratelimit_early_retries": 0, "ratelimit_until": 0.0})
EVENTS = []            # account / form / upload events
RESEARCH = {"sessions": [], "events": []}   # touch research page: saved sessions and live progress events
CLIP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "clip.mp4")   # 6 s test pattern + 440 Hz tone, made once with ffmpeg (make_clip)
RESEARCH_PAGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Research", "research.html")
TOUCHQA = {"cmds": {}, "events": [], "sessions": []}   # touch QA page: the lab's commands, the page's events, saved runs
TOUCHQA_PAGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TouchQA", "touchqa.html")

def make_clip():
    """A 6-second 480x270 test pattern with a tone, H.264 + AAC, made by ffmpeg if it is installed."""
    if os.path.exists(CLIP):
        return True
    import shutil, subprocess
    if not shutil.which("ffmpeg"):
        return False
    r = subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "testsrc=duration=6:size=480x270:rate=30",
                        "-f", "lavfi", "-i", "sine=frequency=440:duration=6", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                        "-c:a", "aac", "-shortest", "-movflags", "+faststart", CLIP], capture_output=True)
    return r.returncode == 0

COMPAT_VIDEO = """<h1>Video</h1><video id=v src="/media/clip.mp4" muted playsinline autoplay controls width=320></video><p id=state>loading</p>
<script>
const v = document.getElementById('v'), t0 = performance.now(), ev = [];
['loadedmetadata','canplay','playing','pause','ended','error','stalled','waiting'].forEach(n => v.addEventListener(n, () => ev.push([n, Math.round(performance.now() - t0)])));
v.play().catch(e => ev.push(['play() refused: ' + e.name, Math.round(performance.now() - t0)]));
setTimeout(() => { const q = v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality() : {};
  window.__video = {currentTime: v.currentTime, duration: v.duration, width: v.videoWidth, height: v.videoHeight, readyState: v.readyState, paused: v.paused,
    error: v.error ? v.error.code : null, frames: q.totalVideoFrames || null, dropped: q.droppedVideoFrames || null, events: ev,
    canPlay: {h264: v.canPlayType('video/mp4; codecs="avc1.42E01E"'), vp9: v.canPlayType('video/webm; codecs="vp9"'), av1: v.canPlayType('video/mp4; codecs="av01.0.05M.08"')}};
  document.getElementById('state').textContent = 'measured'; }, 5000);
</script>"""

COMPAT_LONG = """<h1>Long page</h1><p id=pos>0</p><button id=tapme style="font-size:20px;padding:14px">Tap me</button><p id=lat>-</p>
""" + "".join("<p>Row %d of a long page to scroll through.</p>" % k for k in range(1, 121)) + """
<script>
addEventListener('scroll', () => { document.getElementById('pos').textContent = Math.round(scrollY); }, {passive: true});
window.__taps = [];
document.getElementById('tapme').addEventListener('pointerdown', e => { const t = performance.now(), stamp = e.timeStamp;
  // timed from when the page receives the touch: the event's own timeStamp is not on the page's clock for touches
  // injected by ChromeDriver (runs up to 50144650395 read -100,000,000 s, later +4 to 6 s, from it)
  requestAnimationFrame(() => requestAnimationFrame(() => { const now = performance.now(), ms = now - t; window.__taps.push({type: e.pointerType, trusted: e.isTrusted, toFrameMs: Math.round(ms), fromEventStampMs: Math.round(now - stamp)});
    document.getElementById('lat').textContent = 'input to frame: ' + Math.round(ms) + ' ms'; })); });
</script>"""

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
  try { geo = await new Promise((ok, no) => { navigator.geolocation.getCurrentPosition(p => ok({lat: p.coords.latitude, lon: p.coords.longitude, acc: p.coords.accuracy}), e => ok({error: String(e && e.message)}), {timeout: 3000}); setTimeout(() => ok({error: 'no answer within 6 seconds (a permission question may be open)'}), 6000); }); } catch (e) { geo = {error: String(e)}; }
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
    cssStylesheetDppx3: (document.getElementById('cssr') || {getBoundingClientRect: () => ({width: 0})}).getBoundingClientRect().width === 3,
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


# ---------- stand-in Appium (only for the iPhone-simulator QA run) ----------
# Answers like Appium does, so the iPhone app's phone screen, audit log and Claude tool can be checked
# on the Mac. It is NOT Android: the real Appium with a genuine Android emulator is checked by the
# Android lab job (.github/workflows/android.yml). Everything it was asked is listed at /fake-appium/log.
FAKE = {"sessions": {}, "log": [], "app": "com.google.android.apps.nexuslauncher", "loc": None, "typed": "", "url": "",
        "installed": {"com.android.chrome", "com.android.settings", "com.android.vending", "com.google.android.apps.nexuslauncher", "com.example.shop"}}
# What the site owner publishes under /.well-known (set by the QA run through POST /qa/owner).
OWNER = {"token": None, "policy": None}

def fake_source():
    t = html.escape(FAKE["typed"], quote=True)
    if FAKE["app"] == "com.android.settings":
        rows = ["Network &amp; internet", "Connected devices", "Apps", "Display"]
        items = "".join(f'<android.widget.TextView text="{r}" content-desc="" resource-id="android:id/title" clickable="true" displayed="true" bounds="[0,{400 + i * 200}][1080,{560 + i * 200}]" />' for i, r in enumerate(rows))
        return f'<hierarchy><android.widget.FrameLayout text="" clickable="false" bounds="[0,0][1080,2400]">{items}<android.widget.EditText text="{t}" content-desc="Search settings" clickable="true" bounds="[40,200][1040,320]" /></android.widget.FrameLayout></hierarchy>'
    if FAKE["app"] == "com.android.chrome":
        u = html.escape(FAKE["url"], quote=True)
        return f'<hierarchy><android.widget.EditText text="{u}" content-desc="" resource-id="com.android.chrome:id/url_bar" clickable="true" bounds="[100,100][900,200]" /><android.widget.Button text="Send" content-desc="" resource-id="send" clickable="true" bounds="[100,900][500,1000]" /></hierarchy>'
    if FAKE["app"] == "com.example.shop":
        return '<hierarchy><android.widget.Button text="Buy now" content-desc="" resource-id="buy" clickable="true" bounds="[100,900][980,1040]" /></hierarchy>'
    return '<hierarchy><android.widget.TextView text="Chrome" content-desc="Chrome" clickable="true" bounds="[100,1800][300,2000]" /><android.widget.TextView text="Settings" content-desc="Settings" clickable="true" bounds="[400,1800][600,2000]" /></hierarchy>'

def fake_appium(h, method, path, body):
    rest = path[len("/fake-appium"):] or "/"
    with LOCK: FAKE["log"].append({"method": method, "path": rest, "body": body, "auth": h.headers.get("Authorization", "")})
    ok = lambda v: h._json({"value": v})
    if rest == "/log": return h._json(FAKE["log"])
    if rest == "/status": return ok({"ready": True, "message": "stand-in Appium for the iPhone QA run", "build": {"version": "stand-in"}})
    if rest == "/session" and method == "POST":
        sid = secrets.token_hex(8); FAKE["sessions"][sid] = body.get("capabilities", {}).get("alwaysMatch", {})
        return ok({"sessionId": sid, "capabilities": {"platformName": "Android", "automationName": "UiAutomator2"}})
    parts = rest.split("/")  # ['', 'session', id, ...]
    if len(parts) < 3 or parts[1] != "session" or parts[2] not in FAKE["sessions"]:
        return h._json({"value": {"error": "invalid session id", "message": "No such session"}}, 404)
    sid, cmd = parts[2], "/" + "/".join(parts[3:])
    caps = FAKE["sessions"][sid]
    if method == "DELETE" and cmd == "/":
        FAKE["sessions"].pop(sid, None); return ok(None)
    if cmd == "/window/rect": return ok({"x": 0, "y": 0, "width": 1080, "height": 2400})
    if cmd == "/screenshot": return ok(base64.b64encode(PNG).decode())
    if cmd == "/source": return ok(fake_source())
    if cmd == "/location": return ok(FAKE["loc"] or {"latitude": 0, "longitude": 0, "altitude": 0})
    if cmd == "/url" and method == "POST":
        FAKE["app"] = "com.android.chrome"; FAKE["url"] = body.get("url", ""); return ok(None)
    if cmd == "/actions":
        if method == "POST":
            for a in body.get("actions", []):
                if a.get("type") == "key":
                    FAKE["typed"] += "".join(x.get("value", "") for x in a.get("actions", []) if x.get("type") == "keyDown")
        return ok(None)
    if cmd == "/execute/sync":
        script, args = body.get("script", ""), (body.get("args") or [{}])
        a = args[0] if args and isinstance(args[0], dict) else {}
        if script == "mobile: deviceInfo":
            loc = (caps.get("appium:language", "en") + "_" + caps.get("appium:locale", "US"))
            return ok({"manufacturer": "Google", "model": "sdk_gphone64_x86_64 (stand-in)", "brand": "google", "platformVersion": "14", "apiVersion": "34",
                       "realDisplaySize": "1080x2400", "displayDensity": 420, "locale": loc, "timeZone": "UTC", "carrierName": "",
                       "networks": [{"typeName": "WIFI"}], "batteryInfo": {"level": 1.0, "state": 2}})
        if script == "mobile: setGeolocation":
            FAKE["loc"] = {"latitude": a.get("latitude"), "longitude": a.get("longitude"), "altitude": 0}; return ok(None)
        if script == "mobile: getGeolocation": return ok(FAKE["loc"] or {"latitude": 0, "longitude": 0, "altitude": 0})
        if script == "mobile: isGpsEnabled": return ok(True)
        if script == "mobile: refreshGpsCache": return ok(None)
        if script == "mobile: getCurrentPackage": return ok(FAKE["app"])
        if script == "mobile: isAppInstalled": return ok(a.get("appId") in FAKE["installed"])
        if script == "mobile: activateApp":
            FAKE["app"] = a.get("appId"); FAKE["typed"] = ""; return ok(None)
        if script == "mobile: terminateApp":
            if FAKE["app"] == a.get("appId"): FAKE["app"] = "com.google.android.apps.nexuslauncher"
            return ok(True)
        if script == "mobile: pressKey":
            code = a.get("keycode")
            if code == 3: FAKE["app"] = "com.google.android.apps.nexuslauncher"
            return ok(None)
        return h._json({"value": {"error": "unknown method", "message": "stand-in Appium does not know " + script}}, 404)
    return h._json({"value": {"error": "unknown command", "message": cmd}}, 404)


# Local only unless asked: phones reach it through `adb reverse`, emulators through 10.0.2.2, the iOS Simulator directly.
# FIXTURE_BIND=0.0.0.0 opens it (and its three test proxies, which need no login) to the whole network: only on a network you trust.
BIND = os.environ.get("FIXTURE_BIND", "127.0.0.1")
MAX_BODY = 20 * 1024 * 1024


def _safe(name):
    """A request value used in a file name: letters, digits, dot, dash and underscore only, and never a dot-only name."""
    name = re.sub(r"[^A-Za-z0-9_.-]", "_", str(name))[:80].strip(".")
    return name or "x"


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
            self.send_header(k, re.sub(r"[\r\n]", "", str(v)))   # a value from a request must not start a new header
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
        if self.path.startswith("/fake-appium"):
            return fake_appium(self, "GET", urllib.parse.urlparse(self.path).path, {})
        parsed, q = self._record()
        p = parsed.path
        d = q.get("d", "?")
        if p == "/robots.txt":
            return self._send(200, "User-agent: *\nDisallow: /protect/private\n", "text/plain")
        if p.startswith("/protect/"):
            # Pretend protection pages. They imitate what a real website does when it says "slow down", "sign in",
            # "prove you are a person" or "not allowed", so the lab's own behaviour can be checked without touching anyone's website.
            k = q.get("k", "?")
            with LOCK:
                st = protect_state(k)
                if p == "/protect/state":
                    return self._json(st)
                if p == "/protect/private":
                    st["private_hits"] += 1
                    return self._send(200, page("Private", "<p id=msg>robots.txt asks automated visitors not to open this page</p>"))
                if p == "/protect/ratelimit":
                    st["ratelimit_requests"] += 1
                    now = time.time()
                    if st["ratelimit_until"] and now < st["ratelimit_until"]:
                        st["ratelimit_early_retries"] += 1
                    elif st["ratelimit_requests"] == 2:
                        st["ratelimit_until"] = now + RETRY_AFTER_S
                    else:
                        return self._send(200, "ok", "text/plain")
                    return self._send(429, "too many requests", "text/plain", headers=[("Retry-After", str(RETRY_AFTER_S))])
                if p == "/protect/captcha":
                    st["captcha_views"] += 1
                    return self._send(403, page("One more step", f"""<h1>Please confirm you are a person</h1>
                      <form id=challenge data-challenge=human-check method=post action="/protect/captcha?k={urllib.parse.quote(k, safe='')}">
                      <label><input type=checkbox name=human id=human> I am a person</label><button id=verify type=submit>Verify</button></form>"""))
                if p == "/protect/waf":
                    st["waf_requests"].append(self.headers.get("User-Agent"))
                    return self._send(403, page("Blocked", "<p id=msg data-block=waf>Request blocked by the site's firewall</p>"))
            if p == "/protect/login-wall":
                if not self._user():
                    return self._send(302, "", headers=[("Location", "/login")])
                return self._send(200, page("Members", "<p id=msg>Members-only page</p>"))
            if p == "/protect/slow":
                try: ms = max(0, min(5000, int(q.get("ms", "2000"))))
                except ValueError: ms = 2000
                time.sleep(ms / 1000)
                return self._send(200, "slow but complete", "text/plain")
            if p == "/protect/drop":
                self.close_connection = True      # the connection closes with no reply, like a network failure
                try: self.connection.shutdown(2)
                except OSError: pass
                return
            return self._send(404, "no such protection page", "text/plain")
        if p == "/media/clip.mp4":
            if not make_clip():
                return self._send(404, "no ffmpeg here, so no test video", "text/plain")
            with open(CLIP, "rb") as f:
                return self._send(200, f.read(), "video/mp4")
        if p == "/compat/video":
            return self._send(200, page("Video", COMPAT_VIDEO))
        if p == "/compat/long":
            return self._send(200, page("Long page", COMPAT_LONG))
        if p == "/research":
            with open(RESEARCH_PAGE, "rb") as f:
                return self._send(200, f.read())
        if p == "/touchqa":
            with open(TOUCHQA_PAGE, "rb") as f:
                return self._send(200, f.read())
        if p == "/touchqa/cmd":
            after = int(q.get("after") or 0)
            with LOCK:
                cmds = [c for c in TOUCHQA["cmds"].get(d, []) if c["n"] > after]
            return self._json(cmds)
        if p == "/touchqa/events":
            after = float(q.get("after") or 0)
            with LOCK:
                ev = [e for e in TOUCHQA["events"] if e["d"] == d and e["server_t"] > after and (not q.get("kind") or e.get("kind") == q["kind"])]
            return self._json(ev)
        if p == "/touchqa/sessions":
            with LOCK:
                ss = [x for x in TOUCHQA["sessions"] if q.get("d") in (None, x.get("device"))]
            return self._json(ss)
        if p == "/research/events":
            with LOCK:
                ev = [e for e in RESEARCH["events"] if e["d"] == d and (not q.get("mode") or e["mode"] == q["mode"])]
            return self._json(ev)
        if p == "/research/sessions":
            with LOCK:
                ss = [x for x in RESEARCH["sessions"] if q.get("d") in (None, x.get("device"))]
            return self._json(ss)
        if p in ("/", "/probe"):
            np, dq = urllib.parse.quote(q.get("np", ""), safe=""), urllib.parse.quote(d, safe="")   # never raw into HTML
            body = (f"<h1>Probe device {html.escape(d)}</h1><p id='status'>loading</p>"
                    f"<img id='img1' src='/img.png?d={dq}&np={np}' width=40 height=40>"
                    f"<img id='img3p' src='http://localhost:8765/img.png?tp=1&d={dq}&np={np}' width=40 height=40>"
                    f"<a id='next' href='/page2?d={dq}'>next</a>"
                    "<style>#cssr{width:1px;height:1px}@media (min-resolution: 3dppx){#cssr{width:3px}}</style><div id='cssr'></div>" + PROBE_JS)
            return self._send(200, page("Probe " + d, body))
        if p == "/inspect":
            return self._send(200, page("Inspect " + d, inspect_page.INSPECT_BODY + inspect_page.INSPECT_JS))
        if p == "/sw.js":
            return self._send(200, inspect_page.SW_JS, "text/javascript")
        if p == "/native/hello":
            # What this server saw of a request from the native app: its address, headers and HTTP version.
            return self._json({"ok": True, "d": d, "client_ip": self.client_address[0], "http_version": self.request_version,
                               "headers": {k: v for k, v in self.headers.items()}, "server_time": time.time(),
                               "tls": "none: this test server speaks plain HTTP on this computer"})
        if p == "/native/all":
            with LOCK: return self._json(NATIVE)
        if p == "/report":
            return self._json(device_report(d))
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
        if p == "/slow":
            # Answers late, so that a request can be watched while it is still under way.
            time.sleep(min(int(q.get("ms", "4000")), 15000) / 1000)
            return self._send(200, "slow answer", "text/plain")
        if p == "/redirect":
            return self._send(302, "", "text/plain", headers=[("Location", q.get("to", "/page2"))])
        if p == "/proxylog":
            with LOCK:
                return self._json(PROXY_LOG)
        # ---------- pages for the dialog, pop-up, redirect, download and date checks ----------
        if p == "/alert-onload":
            return self._send(200, page("Alert on load", "<h1>Alert</h1><p id=state>before</p>"
                "<script>alert('Fixture alert'); document.getElementById('state').textContent = 'after-alert'; document.title = 'after-alert';</script>"))
        if p == "/confirm-late":
            return self._send(200, page("Confirm later", "<h1>Confirm</h1><p id=answer>waiting</p>"
                "<script>setTimeout(function () { var a = confirm('Proceed?'); document.getElementById('answer').textContent = 'answer:' + a; }, 300);</script>"))
        if p == "/busy":
            ms = int(q.get("ms", "8000"))
            return self._send(200, page("Busy page", "<h1>Busy</h1><p id=state>idle</p>"
                f"<script>setTimeout(function () {{ var t = Date.now(); while (Date.now() - t < {ms}) {{}} document.getElementById('state').textContent = 'done'; }}, 300);</script>"))
        if p == "/js-redirect":
            to = json.dumps(q.get("to", "/page2"))
            return self._send(200, page("Redirecting", f"<p>redirecting</p><script>location.replace({to});</script>"))
        if p == "/popup-opener":
            return self._send(200, page("Popup opener", """<h1>Opener</h1><button id=open onclick="openChild()">Open child</button>
              <p id=opened>not-opened</p><p id=msg>no-message</p>
              <script>
              function openChild() { var w = window.open('/popup-child'); document.getElementById('opened').textContent = (w ? 'window-returned' : 'null-returned'); }
              window.addEventListener('message', function (e) { document.getElementById('msg').textContent = 'message:' + e.data; });
              </script>"""))
        if p == "/popup-child":
            return self._send(200, page("Popup child", """<h1 id=h>child</h1><p id=opener>checking</p>
              <script>
              document.getElementById('opener').textContent = window.opener ? 'has-opener' : 'no-opener';
              if (window.opener) { window.opener.postMessage('hello from child', '*'); }
              </script>"""))
        if p == "/static.csv":
            return self._send(200, b"name,value\nalpha,1\nbeta,2\n", "text/csv")
        if p == "/download-attr":
            return self._send(200, page("Download links", """<h1>Downloads</h1>
              <a id=dl href="/static.csv" download="export.csv">Download the CSV file</a>
              <a id=dlblob href="#">Download a file made in the page</a>
              <script>
              var blob = new Blob(['made,in,page\\n1,2,3\\n'], {type: 'text/csv'});
              var link = document.getElementById('dlblob'); link.href = URL.createObjectURL(blob); link.download = 'made-in-page.csv';
              </script>"""))
        if p == "/dates":
            return self._send(200, page("Dates", """<h1>Dates</h1><pre id=out>working</pre>
              <script>
              (function () {
                var r = {};
                r.offset = new Date(2026, 0, 15, 12).getTimezoneOffset();
                r.zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
                var a = new Date(2026, 0, 15);
                r.ctorParts = [a.getFullYear(), a.getMonth(), a.getDate(), a.getHours(), a.getMinutes()];
                var b = new Date('2026-01-15T10:00:00');
                r.localString = [b.getDate(), b.getHours()];
                var c = new Date('2026-01-15T10:00:00Z');
                r.utcStringISO = c.toISOString();
                var d = new Date(2026, 5, 20, 18, 45, 30); d.setHours(0, 0, 0, 0);
                r.midnight = [d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds()];
                var n = 0; var end = new Date(2026, 0, 20);
                for (var e = new Date(2026, 0, 15); e <= end && n < 100; e.setDate(e.getDate() + 1)) { n++; }
                r.loopDays = n;
                var f = new Date(2026, 0, 31); f.setMonth(1);
                r.setMonth = [f.getMonth(), f.getDate()];
                var g = new Date(2026, 0, 15, 10, 30); 
                r.roundTrip = (new Date(g.getFullYear(), g.getMonth(), g.getDate(), g.getHours(), g.getMinutes()).getTime() === g.getTime());
                r.parseLocal = (Date.parse('2026-01-15T10:00:00') === b.getTime());
                r.parseUTC = Date.parse('2026-01-15T10:00:00Z');
                r.utc = Date.UTC(2026, 0, 15, 10);
                r.nowDelta = Math.abs(Date.now() - new Date().getTime()) < 2000;
                r.instance = (new Date() instanceof Date) && (Object.prototype.toString.call(new Date()) === '[object Date]');
                r.typeofCall = typeof Date();
                r.fromNumber = new Date(1768471200000).toISOString();
                r.copy = new Date(g).getTime() === g.getTime();
                r.json = JSON.stringify({d: c});
                document.getElementById('out').textContent = JSON.stringify(r);
              })();
              </script>"""))
        if p == "/ua-title":
            # A page that differs by visitor, for the cross-device comparison check.
            kind = "Android visitor" if "Android" in (self.headers.get("User-Agent") or "") else "iPhone visitor"
            return self._send(200, page(kind, f"<h1 id=h>{kind}</h1>"))
        if p == "/health":
            return self._json({"ok": True})
        # ---------- site-owner files and the owner-approved test mode page ----------
        if p == "/.well-known/devicelab-verification.txt":
            if not OWNER["token"]: return self._send(404, "not found", "text/plain")
            return self._send(200, f"# DeviceLab owner verification\ndevicelab-verification={OWNER['token']}\n", "text/plain")
        if p == "/.well-known/devicelab-policy.json":
            if OWNER["policy"] is None: return self._send(404, "not found", "text/plain")
            return self._json(OWNER["policy"])
        if p == "/net-test":
            # One good image, one missing file, one address nobody listens on, a console error and things to click.
            dq = urllib.parse.quote(d, safe="")
            body = (f"<h1>Net test {html.escape(d)}</h1><img src='/img.png?d={dq}&n=1' width=10 height=10>"
                    f"<img src='/missing.png?d={dq}' width=10 height=10><img src='http://127.0.0.1:9/refused.png' width=10 height=10>"
                    f"<p><a id=go href='/page2?d={dq}'>Continue to page two</a></p>"
                    "<button id=btn type=button onclick=\"document.getElementById('state').textContent='clicked'\">Press me</button><p id=state>idle</p>"
                    f"<script>console.error('net-test console error'); fetch('/img.png?d={dq}&via=fetch').catch(function () {{}});</script>")
            return self._send(200, page("Net test " + d, body))
        if p == "/layout-test":
            # A responsive page: two columns from 400 CSS px up, one column below. The page reports what the
            # browser really laid out (its own measurements), so the website records the layout each device got.
            tag = json.dumps(d)
            body = ("<style>.grid{display:grid;grid-template-columns:1fr;gap:8px}.card{background:#e8eef7;padding:10px;border-radius:8px}"
                    "@media (min-width:400px){.grid{grid-template-columns:1fr 1fr}}img.fluid{max-width:100%;height:auto;display:block}</style>"
                    f"<h1>Layout test {html.escape(d)}</h1><div class=grid><div class=card id=c1>One</div><div class=card id=c2>Two</div></div>"
                    "<img class=fluid src='/img.png?layout=1' width=1200 height=300 alt='wide picture'>"
                    "<script>window.addEventListener('load', function () {"
                    f" var d = {tag}; var a = document.getElementById('c1').getBoundingClientRect(), b = document.getElementById('c2').getBoundingClientRect();"
                    " var o = {kind: 'layout', innerWidth: window.innerWidth, clientWidth: document.documentElement.clientWidth,"
                    "   scrollWidth: document.documentElement.scrollWidth, dpr: window.devicePixelRatio, wide: matchMedia('(min-width: 400px)').matches,"
                    "   columns: Math.abs(a.top - b.top) < 2 ? 2 : 1, imageWidth: Math.round(document.querySelector('img.fluid').getBoundingClientRect().width),"
                    "   ua: navigator.userAgent};"
                    " navigator.sendBeacon('/collect?d=' + encodeURIComponent(d), JSON.stringify(o)); });</script>")
            return self._send(200, page("Layout test " + d, body))
        if p == "/touch-test":
            # For native-touch checks: every event the page sees is reported to this website, so the website
            # (not the tool that did the tapping) is the witness of what arrived and whether it was trusted.
            tag = json.dumps(d)
            body = (f"<h1>Touch test {html.escape(d)}</h1>"
                    "<button id=tbtn type=button style='font-size:20px;padding:14px 22px'>Tap me</button><p id=tstate>idle</p>"
                    f"<form id=tform method=post action='/form?d={urllib.parse.quote(d)}'><label>Name <input id=tname name=name autocapitalize=off autocorrect=off spellcheck=false></label>"
                    "<button id=tsend type=submit style='font-size:18px;padding:10px 18px'>Send touch form</button></form>"
                    "<div style='height:2600px'>tall content</div><p id=tbottom>bottom of the touch page</p>"
                    "<script>(function () {"
                    f" var d = {tag}; var last = 0;"
                    " function tell(o) { try { o.kind = 'touch-event'; o.at = Date.now(); o.scrollY = Math.round(window.scrollY);"
                    "   navigator.sendBeacon('/collect?d=' + encodeURIComponent(d), JSON.stringify(o)); } catch (e) {} }"
                    " ['pointerdown', 'pointerup', 'pointercancel', 'touchstart', 'touchend', 'touchcancel', 'click', 'submit'].forEach(function (t) {"
                    "   document.addEventListener(t, function (e) { var p = (e.changedTouches && e.changedTouches[0]) || e;"
                    "     tell({type: t, trusted: e.isTrusted, pointerType: e.pointerType || null, target: e.target.id || e.target.tagName,"
                    "           x: Math.round(p.clientX || 0), y: Math.round(p.clientY || 0), screenX: Math.round(p.screenX || 0), screenY: Math.round(p.screenY || 0)}); }, true); });"
                    " document.getElementById('tbtn').addEventListener('click', function () { document.getElementById('tstate').textContent = 'tapped'; });"
                    " document.getElementById('tname').addEventListener('input', function (e) { tell({type: 'input', trusted: e.isTrusted, inputType: e.inputType || null, target: 'tname', value: e.target.value}); });"
                    " document.getElementById('tname').addEventListener('focus', function (e) { tell({type: 'focus', trusted: e.isTrusted, target: 'tname'}); });"
                    " window.addEventListener('scroll', function () { clearTimeout(last); last = setTimeout(function () { tell({type: 'scroll', trusted: true, target: 'window'}); }, 300); });"
                    " tell({type: 'ready', trusted: true, target: 'page', innerWidth: window.innerWidth, innerHeight: window.innerHeight, dpr: window.devicePixelRatio,"
                    "       webdriver: navigator.webdriver === true, ua: navigator.userAgent});"
                    "})();</script>")
            return self._send(200, page("Touch test " + d, body))
        if p == "/owner-page":
            dq = urllib.parse.quote(d, safe="")
            body = (f"<h1>Owner page {html.escape(d)}</h1><p id=out>waiting</p>"
                    f"<img id=tp src='http://localhost:8765/img.png?tp=1&d={dq}' width=10 height=10>"
                    "<script>(async function () {"
                    f" try {{ await fetch('/img.png?d={dq}&via=fetch'); }} catch (e) {{}}"
                    f" try {{ const x = new XMLHttpRequest(); x.open('GET', '/img.png?d={dq}&via=xhr'); x.send(); }} catch (e) {{}}"
                    " document.getElementById('out').textContent = JSON.stringify({gpc: navigator.globalPrivacyControl === true, ua: navigator.userAgent});"
                    "})();</script>")
            return self._send(200, page("Owner page " + d, body))
        return self._send(404, page("Not found", "<h1>404</h1>"))

    # ---------- POST ----------
    def do_DELETE(self):
        if self.path.startswith("/fake-appium"):
            return fake_appium(self, "DELETE", urllib.parse.urlparse(self.path).path, {})
        return self._send(404, "not found", "text/plain")

    def do_POST(self):
        try: length = int(self.headers.get("Content-Length") or 0)
        except ValueError: length = -1
        if length < 0 or length > MAX_BODY:
            self.close_connection = True
            return self._send(413 if length > 0 else 400, "bad Content-Length", "text/plain")
        # a page on another website must not be able to write here through the visitor's browser
        origin = self.headers.get("Origin")
        if origin is not None and urllib.parse.urlparse(origin).netloc.lower() != (self.headers.get("Host") or "").lower():
            if length: self.rfile.read(length)
            return self._send(403, "cross-site write refused", "text/plain")
        body = self.rfile.read(length) if length else b""
        if self.path.startswith("/fake-appium"):
            try: data = json.loads(body or b"{}")
            except Exception: data = {}
            return fake_appium(self, "POST", urllib.parse.urlparse(self.path).path, data)
        parsed, q = self._record(body)
        p = parsed.path
        if p == "/protect/captcha":
            with LOCK: protect_state(q.get("k", "?"))["captcha_solve_attempts"] += 1
            return self._send(403, page("One more step", "<p id=msg>This check is for people. Automated attempts are counted and refused.</p>"))
        if p in ("/touchqa/cmd", "/touchqa/event", "/touchqa/save"):
            try: data = json.loads(body or b"{}")
            except Exception: return self._json({"ok": False, "error": "not JSON"}, 400)
            d = q.get("d", "?")
            with LOCK:
                if p == "/touchqa/cmd":
                    lst = TOUCHQA["cmds"].setdefault(d, [])
                    data["n"] = len(lst) + 1
                    lst.append(data)
                elif p == "/touchqa/event":
                    TOUCHQA["events"].append({"d": d, "server_t": time.time(), **data})
                else:
                    data["_server"] = {"client_ip": self.client_address[0], "user_agent": self.headers.get("User-Agent"), "received": time.time()}
                    TOUCHQA["sessions"].append(data)
                    os.makedirs(os.path.join(RESULTS, "touchqa"), exist_ok=True)
                    with open(os.path.join(RESULTS, "touchqa", "%s.json" % os.path.basename(d)), "w") as f:
                        json.dump(data, f)
            return self._json({"ok": True, "n": data.get("n")})
        if p in ("/research/save", "/research/event"):
            try: data = json.loads(body or b"{}")
            except Exception: return self._json({"ok": False, "error": "not JSON"}, 400)
            d, mode = q.get("d", "?"), q.get("mode", "")
            with LOCK:
                if p == "/research/event":
                    RESEARCH["events"].append({"d": d, "mode": mode, "server_t": time.time(), **data})
                else:
                    data["_server"] = {"client_ip": self.client_address[0], "user_agent": self.headers.get("User-Agent"), "received": time.time()}
                    RESEARCH["sessions"].append(data)
                    os.makedirs(os.path.join(RESULTS, "research"), exist_ok=True)
                    with open(os.path.join(RESULTS, "research", "%s-%s-%s.json" % (_safe(d), _safe(mode or "unspecified"), _safe(str(data.get("id", "x"))[:12]))), "w") as f:
                        json.dump(data, f)
            return self._json({"ok": True})
        if p == "/qa/owner":
            try: data = json.loads(body or b"{}")
            except Exception: data = {}
            OWNER["token"] = data.get("token"); OWNER["policy"] = data.get("policy")
            return self._json({"ok": True})
        if p == "/collect":
            d = q.get("d", "?")
            try: data = json.loads(body)
            except Exception: data = {"raw": body.decode("utf-8", "replace")}
            data["_server"] = {"client_ip": self.client_address[0], "headers": {k: v for k, v in self.headers.items()}}
            with LOCK: COLLECTED.setdefault(d, []).append(data)
            return self._json({"ok": True})
        if p == "/native/report":
            d = q.get("d", "?")
            try: data = json.loads(body)
            except Exception: data = {"raw": body.decode("utf-8", "replace")[:2000]}
            data["_server"] = {"client_ip": self.client_address[0], "received": time.time(),
                               "user_agent": self.headers.get("User-Agent"), "test_header": self.headers.get("X-DeviceLab-Test")}
            with LOCK: NATIVE[d] = data
            with open(os.path.join(RESULTS, "native-report-%s.json" % os.path.basename(d)), "w") as f: json.dump(data, f, indent=1)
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
                              headers=[("Set-Cookie", f"sid={sid}; Path=/; HttpOnly; SameSite=Lax")])
        if p == "/login":
            f = self._form(body); u = f.get("username", "")
            if u in USERS and USERS[u]["password"] == f.get("password"):
                sid = secrets.token_hex(12); SESSIONS[sid] = u
                with LOCK: EVENTS.append({"event": "login", "user": u})
                return self._send(200, page("Signed in", f"<p id=msg>Signed in as {html.escape(u)}</p>"),
                                  headers=[("Set-Cookie", f"sid={sid}; Path=/; HttpOnly; SameSite=Lax")])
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


def device_report(d):
    """Everything this server recorded for one device tag: requests, what its pages reported, and its native app."""
    with LOCK:
        reqs = [r for r in REQUESTS if r["query"].get("d") == d]
        col = list(COLLECTED.get(d, []))
        nat = NATIVE.get(d)
    kinds = {}
    for c in col:
        kinds.setdefault(c.get("kind", "probe"), []).append(c)
    gestures = [c.get("gesture") for c in kinds.get("interaction", [])]
    return {"device": d, "requests": len(reqs), "client_ips": sorted({r["client_ip"] for r in reqs}),
            "user_agents": sorted({r["headers"].get("User-Agent", "") for r in reqs}),
            "test_headers": sorted({r["headers"].get("X-DeviceLab-Test", "") for r in reqs if r["headers"].get("X-DeviceLab-Test")}),
            "paths": [r["method"] + " " + r["path"] for r in reqs][-60:],
            "inspect": (kinds.get("inspect") or [{}])[-1].get("inspect"),
            "gestures": gestures, "gesture_origins": {o: sum(1 for g in gestures if g and g.get("origin") == o) for o in {g.get("origin") for g in gestures if g}},
            "typing": [c for c in kinds.get("typing", [])], "scroll": [c for c in kinds.get("scroll", [])],
            "page_lifecycle": [c.get("event") for c in kinds.get("lifecycle", [])],
            "native_report_received": nat is not None,
            "native_summary": (nat or {}).get("summary"), "native_server_view": (nat or {}).get("_server")}


def dump():
    with LOCK:
        json.dump(REQUESTS, open(os.path.join(RESULTS, "fixture-requests.json"), "w"), indent=1)
        json.dump(COLLECTED, open(os.path.join(RESULTS, "fixture-collected.json"), "w"), indent=1)
        json.dump(EVENTS, open(os.path.join(RESULTS, "fixture-events.json"), "w"), indent=1)
        json.dump(PROXY_LOG, open(os.path.join(RESULTS, "fixture-proxy-log.json"), "w"), indent=1)


# ---------- test proxies (HTTP CONNECT / absolute-URI, SOCKS5, HTTP with Basic auth) ----------
PROXY_LOG = []          # every proxied connection: proxy port, kind, target, auth result
def _pick_source():
    """Connect upstream from 127.0.0.2 when available, so the website sees a different client IP."""
    try:
        s = socket.socket(); s.bind(("127.0.0.2", 0)); s.close(); return "127.0.0.2"
    except OSError:
        return None
PROXY_SOURCE = _pick_source()

def _is_local(host):
    try:
        s = socket.socket(); s.bind((host, 0)); s.close(); return True
    except OSError:
        return False

def _upstream(host, port):
    """Connect to the target. The test site runs on this machine, so a target that is one of this
    machine's own addresses is reached over loopback from 127.0.0.2: the site then sees the proxy's
    address, exactly as it would with a real proxy elsewhere."""
    # A made-up outside website for the identity-scope check: any name under devicelab-outside.example
    # (.example can never be a real site) is this same test website, reached through the proxy.
    if host and host.lower().endswith("devicelab-outside.example"):
        host = "127.0.0.1"
    if PROXY_SOURCE:
        target = "127.0.0.1" if _is_local(host) else host
        try: return socket.create_connection((target, port), timeout=10, source_address=(PROXY_SOURCE, 0))
        except OSError: pass
    return socket.create_connection((host, port), timeout=10)

def _relay(a, b):
    socks = [a, b]
    try:
        while True:
            r, _, x = select.select(socks, [], socks, 30)
            if x or not r: return
            for s in r:
                data = s.recv(65536)
                if not data: return
                (b if s is a else a).sendall(data)
    except OSError:
        return
    finally:
        for s in socks:
            try: s.close()
            except OSError: pass

def _log(**entry):
    entry["t"] = time.time()
    with LOCK: PROXY_LOG.append(entry)

class HTTPProxy(socketserver.StreamRequestHandler):
    credentials = None   # "user:password" to require Basic auth

    def handle(self):
        port = self.server.server_address[1]
        line = self.rfile.readline().decode("latin1").strip()
        if not line: return
        headers, raw = {}, []
        while True:
            l = self.rfile.readline()
            if l in (b"\r\n", b"\n", b""): break
            raw.append(l)
            k, _, v = l.decode("latin1").partition(":"); headers[k.strip().lower()] = v.strip()
        try: method, target, _ = line.split(" ", 2)
        except ValueError: return
        if self.credentials:
            want = "Basic " + base64.b64encode(self.credentials.encode()).decode()
            if headers.get("proxy-authorization") != want:
                _log(port=port, kind="http", target=target, auth="challenged" if "proxy-authorization" not in headers else "rejected")
                self.wfile.write(b'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="qa"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
                return
        auth = "ok" if self.credentials else "none"
        if method.upper() == "CONNECT":
            host, _, p = target.rpartition(":")
            try: up = _upstream(host.strip("[]"), int(p))
            except OSError as e:
                _log(port=port, kind="http-connect", target=target, auth=auth, error=str(e))
                self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n"); return
            _log(port=port, kind="http-connect", target=target, auth=auth, source=PROXY_SOURCE or "default")
            self.wfile.write(b"HTTP/1.1 200 Connection established\r\n\r\n"); self.wfile.flush()
            _relay(self.connection, up)
            return
        u = urllib.parse.urlsplit(target)
        try: up = _upstream(u.hostname, u.port or 80)
        except OSError as e:
            _log(port=port, kind="http-forward", target=target, auth=auth, error=str(e))
            self.wfile.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n"); return
        _log(port=port, kind="http-forward", target=target, auth=auth, source=PROXY_SOURCE or "default")
        path = (u.path or "/") + ("?" + u.query if u.query else "")
        out = [f"{method} {path} HTTP/1.1\r\n".encode()]
        for l in raw:
            k = l.decode("latin1").partition(":")[0].strip().lower()
            if k in ("proxy-authorization", "proxy-connection", "connection", "keep-alive"): continue
            out.append(l)
        out.append(b"Connection: close\r\n\r\n")
        up.sendall(b"".join(out))
        n = int(headers.get("content-length") or 0)
        if n: up.sendall(self.rfile.read(n))
        while True:
            data = up.recv(65536)
            if not data: break
            self.wfile.write(data)
        up.close()

class AuthHTTPProxy(HTTPProxy):
    credentials = "qa:qa-secret"

class Socks5Proxy(socketserver.StreamRequestHandler):
    def handle(self):
        port = self.server.server_address[1]
        c = self.connection
        try:
            ver, n = c.recv(2)
            c.recv(n)
            c.sendall(b"\x05\x00")                     # no authentication
            ver, cmd, _, atyp = c.recv(4)
            if atyp == 1: host = socket.inet_ntoa(c.recv(4))
            elif atyp == 3: host = c.recv(c.recv(1)[0]).decode()
            elif atyp == 4: host = socket.inet_ntop(socket.AF_INET6, c.recv(16))
            else: return
            dport = struct.unpack(">H", c.recv(2))[0]
            if cmd != 1:
                c.sendall(b"\x05\x07\x00\x01" + b"\x00" * 6); return
            try: up = _upstream(host, dport)
            except OSError as e:
                _log(port=port, kind="socks5", target=f"{host}:{dport}", auth="none", error=str(e))
                c.sendall(b"\x05\x05\x00\x01" + b"\x00" * 6); return
            _log(port=port, kind="socks5", target=f"{host}:{dport}", auth="none", source=PROXY_SOURCE or "default")
            c.sendall(b"\x05\x00\x00\x01" + b"\x00" * 6)
            _relay(c, up)
        except (OSError, ValueError):
            return

class _TS(socketserver.ThreadingMixIn, socketserver.TCPServer):
    daemon_threads = True
    allow_reuse_address = True

def start_proxies():
    for port, handler in ((8766, HTTPProxy), (8767, Socks5Proxy), (8768, AuthHTTPProxy)):
        srv = _TS((BIND, port), handler)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
    print("proxies on 8766 (http), 8767 (socks5), 8768 (http, auth qa:qa-secret); upstream source", PROXY_SOURCE or "default", flush=True)


if __name__ == "__main__":
    start_proxies()
    srv = ThreadingHTTPServer((BIND, 8765), Handler)
    def periodic():
        while True:
            time.sleep(5); dump()
    threading.Thread(target=periodic, daemon=True).start()
    print("fixture listening on %s:8765" % BIND, flush=True)
    try:
        srv.serve_forever()
    finally:
        dump()
