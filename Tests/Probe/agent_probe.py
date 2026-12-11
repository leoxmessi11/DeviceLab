#!/usr/bin/env python3
"""Tries the DeviceLab Touch Agent (Apple XCUITest) on a simulator and writes what really happened.

The witness is the test website: the touch page reports every event it sees to the website, and this
script reads the website's record. Standard library only.
  agent_probe.py <agent-url> <site-url> <simulator-udid> <out.json> [safaridriver-url]
"""
import json, subprocess, sys, time, urllib.request, urllib.error

AGENT, SITE, UDID, OUT = sys.argv[1].rstrip("/"), sys.argv[2].rstrip("/"), sys.argv[3], sys.argv[4]
DRIVER = sys.argv[5].rstrip("/") if len(sys.argv) > 5 else None
result = {"steps": {}}


def http(method, url, body=None, timeout=90, raw=False):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            payload = r.read()
            return r.status, (payload if raw else json.loads(payload or b"{}"))
    except urllib.error.HTTPError as e:
        payload = e.read()
        try: return e.code, json.loads(payload or b"{}")
        except Exception: return e.code, {"raw": payload[:200].decode("latin1")}
    except Exception as e:
        return 0, {"error": repr(e)}


def agent(method, path, body=None, raw=False):
    return http(method, AGENT + path, body, raw=raw)


def seen(tag, kind=None):
    """What the website was told by the page with this tag."""
    code, answer = http("GET", SITE + "/results?d=" + tag)
    events = [e for e in answer.get("collected", []) if e.get("kind") == "touch-event"] if code == 200 else []
    return [e for e in events if kind is None or e.get("type") == kind]


def short(events):
    return [{k: e.get(k) for k in ("type", "trusted", "pointerType", "target", "x", "y", "value", "scrollY", "inputType") if e.get(k) is not None} for e in events]


def step(name, fn):
    try: result["steps"][name] = fn()
    except Exception as e: result["steps"][name] = {"exception": repr(e)}
    print(name, "=>", json.dumps(result["steps"][name])[:900], flush=True)


def wait_agent():
    for _ in range(90):
        code, answer = agent("GET", "/status")
        if code == 200: return answer
        time.sleep(2)
    return {"ready": False}
step("agent_status", wait_agent)
if not result["steps"]["agent_status"].get("ready"):
    json.dump(result, open(OUT, "w"), indent=1); sys.exit(0)

# ---------------- Safari opened the ordinary way (no driver): only native input ----------------
def open_page(tag):
    done = subprocess.run(["xcrun", "simctl", "openurl", UDID, SITE + "/touch-test?d=" + tag], capture_output=True, timeout=60)
    for _ in range(20):
        if seen(tag, "ready"): break
        time.sleep(1.5)
    ready = seen(tag, "ready")
    return {"openurl_exit": done.returncode, "page_ready": bool(ready), "page_says": {k: ready[-1].get(k) for k in ("innerWidth", "innerHeight", "dpr", "webdriver", "ua")} if ready else None,
            "agent": agent("GET", "/status")[1]}
step("native_open_page", lambda: open_page("agentA"))

def save_shot(name):
    code, png = agent("GET", "/screenshot", raw=True)
    if code == 200 and isinstance(png, bytes) and png[:4] == b"\x89PNG":
        open(OUT.rsplit("/", 1)[0] + "/" + name, "wb").write(png)
        return len(png)
    return 0
step("native_screenshot_bytes", lambda: save_shot("agent-native-before.png"))
step("native_tree_excerpt", lambda: agent("GET", "/tree")[1].get("tree", "")[:3000])

def tap_label():
    code, answer = agent("POST", "/tap", {"label": "Tap me"})
    time.sleep(1.5)
    return {"http": code, "agent": answer, "website_saw": short([e for e in seen("agentA") if e.get("target") == "tbtn"])}
step("native_tap_by_name", tap_label)

def tap_point():
    found = result["steps"].get("native_tap_by_name", {}).get("agent", {}).get("found")
    if not found: return {"skipped": "the button was not found by name"}
    before = len(seen("agentA", "click"))
    x, y = found["x"] + found["width"] / 2, found["y"] + found["height"] / 2
    code, answer = agent("POST", "/tap", {"x": x, "y": y})
    time.sleep(1.5)
    clicks = seen("agentA", "click")
    return {"http": code, "screen_point": [x, y], "new_clicks": len(clicks) - before, "website_saw_last": short(clicks[-1:])}
step("native_tap_by_screen_point", tap_point)

def type_text():
    code1, a1 = agent("POST", "/tap", {"label": "Name"})
    time.sleep(1.5)
    code2, a2 = agent("POST", "/type", {"text": "Ada L"})
    time.sleep(1.5)
    inputs = seen("agentA", "input")
    return {"tap_field": [code1, a1], "type": [code2, a2], "focus_seen": short(seen("agentA", "focus")[-1:]), "inputs_seen": len(inputs), "website_saw_last": short(inputs[-1:])}
step("native_typing", type_text)

def swipe():
    status = agent("GET", "/status")[1]
    w, h = status.get("screen", {}).get("width", 390), status.get("screen", {}).get("height", 844)
    code, answer = agent("POST", "/swipe", {"x1": w / 2, "y1": h * 0.70, "x2": w / 2, "y2": h * 0.25})
    time.sleep(2)
    scrolls = seen("agentA", "scroll")
    return {"http": code, "agent": answer, "scroll_events": len(scrolls), "website_saw_last": short(scrolls[-1:])}
step("native_swipe_scrolls", swipe)

def submit():
    # Scroll back up with small drags from the middle (a long drag at the top would reload the page).
    for _ in range(3):
        agent("POST", "/swipe", {"x1": 200, "y1": 380, "x2": 200, "y2": 640}); time.sleep(1.0)
    code0, a0 = agent("POST", "/tap", {"label": "Name"}); time.sleep(1.2)
    code1, a1 = agent("POST", "/type", {"text": "Eve"}); time.sleep(1.2)
    code, answer = agent("POST", "/tap", {"label": "Send touch form"})
    time.sleep(2.5)
    code2, all_requests = http("GET", SITE + "/requests?last=40")
    posts = [r for r in all_requests if r.get("method") == "POST" and r.get("path") == "/form"] if code2 == 200 else []
    return {"http": code, "agent": answer, "typed": [code1, a1], "submit_seen": short(seen("agentA", "submit")[-1:]), "form_posts_on_website": len(posts),
            "posted": posts[-1].get("body") if posts else None, "agent_alive_after": agent("GET", "/status")[0]}
step("native_form_submit", submit)
step("native_screenshot_after_bytes", lambda: save_shot("agent-native-after.png"))

# ---------------- With Apple's safaridriver session open: does a native touch still reach the page? ----------------
if DRIVER:
    caps = {"browserName": "safari", "platformName": "iOS", "safari:useSimulator": True, "safari:deviceUDID": UDID}
    code, made = http("POST", DRIVER + "/session", {"capabilities": {"alwaysMatch": caps}}, 240)
    sid = made.get("value", {}).get("sessionId")
    result["driver_session"] = bool(sid)
    if sid:
        S = DRIVER + "/session/" + sid
        js = lambda script, *args: http("POST", S + "/execute/sync", {"script": script, "args": list(args)})[1].get("value")
        http("POST", S + "/url", {"url": SITE + "/touch-test?d=agentB"})
        time.sleep(2.5)
        step("driver_agent_status", lambda: agent("GET", "/status")[1])
        step("driver_screenshot_bytes", lambda: save_shot("agent-driver-session.png"))
        step("driver_tree_excerpt", lambda: agent("GET", "/tree")[1].get("tree", "")[:2500])

        def tap_in_session():
            code, answer = agent("POST", "/tap", {"label": "Tap me"})
            time.sleep(1.5)
            return {"http": code, "agent": answer, "website_saw": short([e for e in seen("agentB") if e.get("target") == "tbtn"]),
                    "state_read_by_driver": js("return document.getElementById('tstate').textContent;")}
        step("driver_native_tap_by_name", tap_in_session)

        def calibrate():
            # A see-through layer over the page catches one real touch and says where the page saw it.
            js("""var o = document.createElement('div'); o.id = '__dl_cal'; o.style.cssText = 'position:fixed;left:0;top:0;right:0;bottom:0;z-index:2147483647;background:transparent';
                  window.__dl_cal = null;
                  o.addEventListener('pointerdown', function (e) { window.__dl_cal = {x: e.clientX, y: e.clientY, trusted: e.isTrusted, type: e.pointerType}; e.preventDefault(); e.stopPropagation(); }, true);
                  ['touchstart', 'touchend', 'click', 'pointerup', 'mousedown', 'mouseup'].forEach(function (t) { o.addEventListener(t, function (e) { e.preventDefault(); e.stopPropagation(); }, true); });
                  document.documentElement.appendChild(o); return true;""")
            status = agent("GET", "/status")[1]
            screen = status.get("screen", {})
            sx, sy = screen.get("width", 400) / 2, screen.get("height", 800) / 2
            code, answer = agent("POST", "/tap", {"x": sx, "y": sy}); time.sleep(1.2)
            got = js("return window.__dl_cal;")
            js("var o = document.getElementById('__dl_cal'); if (o) { o.remove(); } return true;")
            return {"screen_point": [sx, sy], "page_saw": got, "offset": [sx - got["x"], sy - got["y"]] if got else None, "agent": [code, answer], "status": status}
        step("driver_calibration_touch", calibrate)

        def tap_with_calibration():
            cal = result["steps"].get("driver_calibration_touch", {}).get("offset")
            if not cal: return {"skipped": "the calibration touch did not reach the page"}
            box = js("const r = document.getElementById('tbtn').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2];")
            before = len(seen("agentB", "click"))
            agent("POST", "/tap", {"x": box[0] + cal[0], "y": box[1] + cal[1]}); time.sleep(1.3)
            clicks = seen("agentB", "click")
            return {"box_in_page": box, "new_clicks": len(clicks) - before, "website_saw_last": short(clicks[-1:]), "state_read_by_driver": js("return document.getElementById('tstate').textContent;")}
        step("driver_native_tap_with_calibration", tap_with_calibration)

        def tap_by_page_coordinates():
            box = js("const r = document.getElementById('tbtn').getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2, window.innerWidth, window.innerHeight, window.visualViewport ? window.visualViewport.scale : 1];")
            status = agent("GET", "/status")[1]
            web, screen = status.get("web_area"), status.get("screen", {})
            if not box or not screen: return {"skipped": "no position", "box": box, "status": status}
            # The page is as wide as the screen; its top is wherever Safari put it. Try the web area's top first.
            tries = []
            for top in ([web["y"]] if web else []) + [screen.get("height", 0) - box[3], (screen.get("height", 0) - box[3]) / 2]:
                before = len(seen("agentB", "click"))
                x, y = box[0], top + box[1]
                agent("POST", "/tap", {"x": x, "y": y}); time.sleep(1.3)
                clicks = seen("agentB", "click")
                tries.append({"assumed_page_top": top, "screen_point": [x, y], "new_clicks": len(clicks) - before, "last": short(clicks[-1:])})
                if len(clicks) > before: break
            return {"box_in_page": box, "web_area": web, "screen": screen, "tries": tries}
        step("driver_native_tap_from_page_coordinates", tap_by_page_coordinates)

        def type_in_session():
            agent("POST", "/tap", {"label": "Name"}); time.sleep(1.5)
            code, answer = agent("POST", "/type", {"text": "Bo"}); time.sleep(1.5)
            return {"type": [code, answer], "value_read_by_driver": js("return document.getElementById('tname').value;"), "website_saw_last": short(seen("agentB", "input")[-1:])}
        step("driver_native_typing", type_in_session)
        http("DELETE", S)

agent("POST", "/stop", {})
json.dump(result, open(OUT, "w"), indent=1)
print("written", OUT)
